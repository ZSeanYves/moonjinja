///|
fn register_macro(
  name : String,
  signature : MacroBody,
  context : Context,
  state : EngineState,
) -> Value raise JinjaError {
  state.consume(context.scopes.length())
  let handle : MacroHandle = { index: state.macros.length(), name, signature, }
  state.macros.push({
    handle,
    source: state.source_name,
    blocks: state.blocks,
    captured: context.scopes.copy(),
  })
  ObjectValue(Macro(handle))
}

///|
fn invoke_macro(
  handle : MacroHandle,
  arguments : Array[Value],
  keywords : Map[String, Value],
  state : EngineState,
) -> Value raise JinjaError {
  guard state.macros.get(handle.index) is Some(definition) &&
    physical_equal(handle, definition.handle) else {
    raise RenderError("Macro is outside its render scope")
  }
  state.enter()
  let previous = state.source_name
  let blocks = state.blocks
  state.source_name = definition.source
  state.blocks = definition.blocks
  let signature = handle.signature
  let context : Context = { scopes: definition.captured.copy(), }
  let params : Map[String, Value] = Map([])
  context.push_values(params)
  for i, param in signature.params {
    let value = if i < arguments.length() {
      if keywords.contains(param.name) {
        raise RenderError("Duplicate macro argument: " + param.name)
      }
      arguments[i]
    } else if keywords.get(param.name) is Some(v) {
      v
    } else if param.default is Some(expr) {
      eval_engine_expr(expr, context, state)
    } else {
      Undefined
    }
    params[param.name] = value
  }
  if signature.usage.varargs {
    let start = arguments.length().min(signature.params.length())
    params["varargs"] = ObjectValue(Tuple(arguments[start:].to_owned(), Plain))
  } else if arguments.length() > signature.params.length() {
    raise RenderError("Too many arguments for macro " + handle.name)
  }
  if signature.usage.caller {
    params["caller"] = keywords.get("caller").unwrap_or(Undefined)
  }
  let extra : Map[String, Value] = Map([])
  for name, value in keywords {
    if !params.contains(name) {
      if !signature.usage.kwargs {
        raise RenderError("Unknown macro argument: " + name)
      }
      extra[name] = value
    }
  }
  if signature.usage.kwargs {
    params["kwargs"] = MapValue(extra)
  }
  let before = state.output_size
  let out = RenderOutput::Buffered(StringBuilder())
  ignore(render_engine_nodes(signature.body, context, state, out))
  state.source_name = previous
  state.blocks = blocks
  state.output_size = before
  state.leave()
  if state.options.autoescape {
    SafeStr(out.to_string())
  } else {
    StrValue(out.to_string())
  }
}

///|
priv struct LoopInfo {
  items : Array[Value]
  depth0 : Int32
  slot : Int32
}

///|
// Keep execution state out of loop values. A saved outer loop may be used
// inside a nested loop, but cannot be invoked again after its frame returns.
priv struct LoopFrame {
  info : LoopInfo
  spec : LoopSpec
  context : Context
  mut last_changed : Value?
}

///|
fn render_loop(
  spec : LoopSpec,
  sequence : Value,
  depth0 : Int32,
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  let all = iterable_items(sequence, state)
  let items = match spec.predicate {
    None => all
    Some(condition) =>
      all.filter(item => {
        context.push_values(loop_bindings(spec.names, item, state))
        let result = eval_engine_expr(condition, context, state)
        context.pop()
        reject_undefined(result, state, "loop condition")
        is_truthy(result)
      })
  }
  if items.is_empty() {
    return render_scope(Map([]), spec.else_body, context, state, output)
  }
  let info : LoopInfo = { items, depth0, slot: state.loops.length(), }
  state.loops.push({ info, spec, context, last_changed: None, })
  for index, item in items {
    state.consume(1)
    let scope = loop_bindings(spec.names, item, state)
    scope["loop"] = ObjectValue(Loop(info, index))
    if render_scope(scope, spec.body, context, state, output) == BreakFlow {
      break
    }
  }
  ignore(state.loops.pop())
  Normal
}

///|
fn LoopInfo::field(self : LoopInfo, index : Int32, name : String) -> Value {
  let size = self.items.length()
  match name {
    "index" => IntValue(index + 1)
    "index0" => IntValue(index)
    "revindex" => IntValue(size - index)
    "revindex0" => IntValue(size - index - 1)
    "first" => BoolValue(index == 0)
    "last" => BoolValue(index + 1 == size)
    "length" => IntValue(size)
    "depth" => IntValue(self.depth0 + 1)
    "depth0" => IntValue(self.depth0)
    "previtem" => self.items.get(index - 1).unwrap_or(Undefined)
    "nextitem" => self.items.get(index + 1).unwrap_or(Undefined)
    "cycle" | "changed" =>
      ObjectValue(Method(ObjectValue(Loop(self, index)), name))
    _ => Undefined
  }
}

///|
fn LoopInfo::invoke(
  self : LoopInfo,
  index : Int32,
  operation : String,
  args : Array[Value],
  kwargs : Map[String, Value],
  state : EngineState,
) -> Value raise JinjaError {
  if !kwargs.is_empty() {
    raise RenderError("Loop methods take positional arguments")
  }
  if operation == "cycle" {
    if args.is_empty() {
      raise RenderError("loop.cycle needs at least one argument")
    }
    return args[index % args.length()]
  }
  guard state.loops.get(self.slot) is Some(frame) &&
    physical_equal(frame.info, self) else {
    raise RenderError("Loop is outside its render scope")
  }
  if operation == "changed" {
    let value = Value::ListValue(args)
    let same = frame.last_changed is Some(previous) &&
      values_equal(state, previous, value)
    frame.last_changed = Some(value)
    return BoolValue(!same)
  }
  guard frame.spec.recursive && args is [children] else {
    raise RenderError("loop() requires a recursive loop and one argument")
  }
  state.enter()
  let before = state.output_size
  let out = RenderOutput::Buffered(StringBuilder())
  ignore(
    render_loop(
      frame.spec,
      children,
      self.depth0 + 1,
      frame.context,
      state,
      out,
    ),
  )
  state.output_size = before
  state.leave()
  if state.options.autoescape {
    SafeStr(out.to_string())
  } else {
    StrValue(out.to_string())
  }
}
