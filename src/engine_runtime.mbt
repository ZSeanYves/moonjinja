///|
priv struct Context {
  scopes : Array[Map[String, Value]]
}

///|
fn Context::new(root : Map[String, Value]) -> Context {
  { scopes: [root], }
}

///|
fn Context::push_values(self : Context, values : Map[String, Value]) -> Unit {
  self.scopes.push(values)
}

///|
fn Context::pop(self : Context) -> Unit {
  if self.scopes.length() > 1 {
    ignore(self.scopes.pop())
  }
}

///|
fn Context::set(self : Context, name : String, value : Value) -> Unit {
  self.scopes[self.scopes.length() - 1][name] = value
}

///|
fn Context::resolve(
  self : Context,
  path : VarPath,
  state : EngineState,
) -> Value raise JinjaError {
  let key = path.parts[0]
  let mut current : Value = Undefined
  for i = self.scopes.length() - 1; i >= 0; i = i - 1 {
    if self.scopes[i].get(key) is Some(value) {
      current = value
      break
    }
  } nobreak {
    if state.environment.globals.get(key) is Some(value) {
      current = value
    } else if state.environment.functions.contains(key) {
      current = ObjectValue(FunctionRef(key))
    } else if path.parts.length() > 1 &&
      state.environment.functions.contains(path.parts.join(".")) {
      return ObjectValue(FunctionRef(path.parts.join(".")))
    }
  }
  for part in path.parts[1:] {
    current = get_attribute(state, current, part, items=true)
  }
  current
}

///|
fn Context::child(self : Context, with_context : Bool) -> Context {
  let scopes = if with_context { self.scopes.copy() } else { [] }
  scopes.push(Map([]))
  { scopes, }
}

///|
priv struct BlockFrame {
  name : String
  index : Int32
}

///|
// Values store just the handle. Captured scopes stay in the render state,
// so recursive macros cannot form reference cycles or escape to a later render.
priv struct MacroHandle {
  index : Int32
  name : String
  signature : MacroBody
}

///|
priv struct MacroDefinition {
  handle : MacroHandle
  source : String
  blocks : BlockContext
  captured : Array[Map[String, Value]]
}

///|
priv struct BlockContext {
  root : Context
  chains : Map[String, Array[(String, Array[Expr])]]
  stack : Array[BlockFrame]
}

///|
priv struct EngineState {
  decimal : DecimalRuntime
  environment : Environment
  mut options : RenderOptions
  mut fuel : Int32
  mut recursion : Int32
  mut output_size : Int32
  mut source_name : String
  mut blocks : BlockContext
  macros : Array[MacroDefinition]
  loops : Array[LoopFrame]
  local_lists : Array[Array[Value]]
  namespaces : Array[Map[String, Value]]
  template_stack : Array[String]
}

///|
#derive(Eq)
priv enum Flow {
  Normal
  BreakFlow
  ContinueFlow
}

///|
fn EngineState::consume(
  self : EngineState,
  amount : Int32,
) -> Unit raise JinjaError {
  if amount < 0 || amount > self.fuel {
    raise RenderError("Template fuel exhausted")
  }
  self.fuel -= amount
}

///|
priv enum RenderOutput {
  Buffered(StringBuilder)
  Streaming((String) -> Unit)
}

///|
fn RenderOutput::write(self : RenderOutput, text : String) -> Unit {
  match self {
    Buffered(buffer) => buffer.write_string(text)
    Streaming(write) => write(text)
  }
}

///|
fn RenderOutput::to_string(self : RenderOutput) -> String {
  match self {
    Buffered(buffer) => buffer.to_string()
    Streaming(_) => ""
  }
}

///|
fn EngineState::enter(self : EngineState) -> Unit raise JinjaError {
  if self.recursion >= self.options.max_recursion {
    raise RenderError("Template recursion limit exceeded")
  }
  self.recursion += 1
}

///|
fn EngineState::leave(self : EngineState) -> Unit {
  self.recursion -= 1
}

///|
fn write_checked(
  output : RenderOutput,
  text : String,
  state : EngineState,
) -> Unit raise JinjaError {
  let size = utf8_length(text)
  if state.output_size > state.options.max_output_size ||
    size > state.options.max_output_size - state.output_size {
    raise RenderError("Template output size limit exceeded")
  }
  state.output_size += size
  output.write(text)
}

///|
fn CompiledTemplate::render_into(
  self : CompiledTemplate,
  value : Json,
  values : Map[String, Value],
  output : RenderOutput,
  decimal_flags : Array[DecimalSignal]?,
) -> Unit raise JinjaError {
  let environment = self.environment
  let name = self.name.unwrap_or("<string>")
  let options = environment.options_for(name)
  let root = context_from_json(value, options.max_recursion)
  let flags = []
  // A template may clear its own flags. Keep the caller's accumulated
  // diagnostics separate, including when a signal interrupts rendering.
  defer (if decimal_flags is Some(out) {
    for signal in flags {
      if !out.contains(signal) {
        out.push(signal)
      }
    }
  })
  let state : EngineState = {
    decimal: {
      math: options.decimal,
      traps: options.decimal_traps.copy(),
      flags,
      capitals: true,
    },
    environment,
    options,
    fuel: options.fuel,
    recursion: 0,
    output_size: 0,
    macros: [],
    loops: [],
    local_lists: [],
    namespaces: [],
    template_stack: match self.name {
      Some(key) => [key]
      None => []
    },
    source_name: name,
    blocks: { root: Context::new(root), chains: Map([]), stack: [], },
  }
  for key, v in values {
    root[key] = deep_clone_value(state, v)
  }
  ignore(render_document(self.template, Context::new(root), state, output)) catch {
    RenderError(message) =>
      raise RenderError("Template '" + name + "': " + message)
    error => raise error
  }
}

///|
fn template_name(
  expr : Expr,
  context : Context,
  state : EngineState,
) -> String raise JinjaError {
  let value = eval_engine_expr(expr, context, state)
  reject_undefined(value, state, "template name")
  guard value.as_string() is Some(name) else {
    raise RenderError("Expected template name")
  }
  name
}

///|
fn render_document(
  template : Template,
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  let mut current = template
  let mut parents = 0
  while true {
    for name, block in current.blocks {
      let body = (state.source_name, block.body)
      match state.blocks.chains.get(name) {
        Some(chain) => chain.push(body)
        None => state.blocks.chains[name] = [body]
      }
    }
    guard current.parent is Some(expr) else { break }
    if parents >= state.options.max_include_depth {
      raise RenderError("Template inheritance depth limit exceeded")
    }
    ignore(render_engine_nodes(current.prefix, context, state, output))
    let name = template_name(expr, context, state)
    if state.template_stack.contains(name) {
      raise RenderError("Template inheritance cycle at: " + name)
    }
    let parent = state.environment.resolve_template(name)
    ignore(render_engine_nodes(current.setup, context, state, output))
    state.template_stack.push(name)
    state.source_name = name
    parents += 1
    current = parent
  }
  let flow = render_engine_nodes(current.body, context, state, output)
  for _ in 0..<parents {
    ignore(state.template_stack.pop())
  }
  flow
}

///|
fn render_dependency(
  t : CompiledTemplate,
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  guard t.name is Some(name) else {
    raise RenderError("Expected a named dependency")
  }
  if state.template_stack.length() >= state.options.max_include_depth {
    raise RenderError("Template include depth limit exceeded")
  }
  if state.template_stack.contains(name) {
    raise RenderError(
      "Template include cycle: " +
      state.template_stack.join(" -> ") +
      " -> " +
      name,
    )
  }
  state.enter()
  state.template_stack.push(name)
  let nested : EngineState = {
    ..state,
    options: state.environment.options_for(name),
    blocks: {
      root: { scopes: context.scopes.copy(), },
      chains: Map([]),
      stack: [],
    },
    source_name: name,
  }
  let flow = render_document(t.template, context, nested, output) catch {
    RenderError(message) =>
      raise RenderError("Template '" + name + "': " + message)
    e => raise e
  }
  state.fuel = nested.fuel
  state.output_size = nested.output_size
  ignore(state.template_stack.pop())
  state.leave()
  flow
}

///|
fn import_module(
  source : Expr,
  with_context : Bool,
  context : Context,
  state : EngineState,
) -> Map[String, Value] raise JinjaError {
  let t = state.environment.get_template(template_name(source, context, state))
  let imported = context.child(with_context)
  let before = state.output_size
  ignore(render_dependency(t, imported, state, Streaming(_ => ())))
  state.output_size = before
  let exports = imported.scopes[imported.scopes.length() - 1]
  let public : Map[String, Value] = Map([])
  for key, value in exports {
    if !key.has_prefix("_") {
      public[key] = value
    }
  }
  public
}

///|
fn render_engine_nodes(
  nodes : Array[Expr],
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  for node in nodes {
    state.consume(1)
    match node {
      TextNode(text) => write_checked(output, text, state)
      Output(expr, span) =>
        try {
          let value = eval_engine_expr(expr, context, state)
          reject_undefined(value, state, "output")
          write_checked(
            output,
            render_text(
              value,
              state.options.autoescape,
              state.options.max_output_size,
            ),
            state,
          )
        } catch {
          RenderError(message) =>
            raise RenderError(
              if message.contains(" (bytes ") {
                message
              } else {
                message + span.location()
              },
            )
          e => raise e
        }
      IfBlock(condition, then_nodes, else_nodes) => {
        let condition_value = eval_engine_expr(condition, context, state)
        reject_undefined(condition_value, state, "condition")
        let selected = if is_truthy(condition_value) {
          then_nodes
        } else {
          else_nodes
        }
        let flow = render_nested_nodes(selected, context, state, output)
        if flow != Normal {
          return flow
        }
      }
      ForBlock(spec) => {
        let sequence = eval_engine_expr(spec.iterable, context, state)
        let flow = render_loop(spec, sequence, 0, context, state, output)
        if flow != Normal {
          return flow
        }
      }
      IncludeNode(source, with_context, optional) => {
        let value = eval_engine_expr(source, context, state)
        reject_undefined(value, state, "include")
        let names : Array[String] = match value {
          StrValue(s) | SafeStr(s) => [s]
          ListValue(items) | ObjectValue(Tuple(items, _)) => {
            state.consume(items.length())
            items.map(item => {
              match item {
                StrValue(name) | SafeStr(name) => name
                _ => raise RenderError("Expected template name in include list")
              }
            })
          }
          _ => raise RenderError("Expected template name or list")
        }
        guard state.environment.find_first(names) is Some(t) else {
          if optional {
            continue
          }
          raise RenderError("Template not found: " + names.join(", "))
        }
        let flow = render_dependency(
          t,
          context.child(with_context),
          state,
          output,
        )
        if flow != Normal {
          return flow
        }
      }
      BlockNode(name, block) => {
        guard state.blocks.chains.get(name) is Some(chain) else {
          raise RenderError("Unknown block: " + name)
        }
        if block.required && chain.length() == 1 {
          raise RenderError("Required block not overridden: " + name)
        }
        let scope : Context = if block.scoped {
          context
        } else {
          { scopes: state.blocks.root.scopes.copy(), }
        }
        let flow = render_block(name, 0, chain, scope, state, output)
        if flow != Normal {
          return flow
        }
      }
      Do(expr) => ignore(eval_engine_expr(expr, context, state))
      SetStmt(name, value) => {
        let v = eval_engine_expr(value, context, state)
        if value is ListLiteral(_) &&
          v is ListValue(items) &&
          !state.options.sandboxed {
          state.local_lists.push(items)
        }
        context.set(name, v)
      }
      Unpack(names, expr) => {
        let fields = loop_bindings(
          names,
          eval_engine_expr(expr, context, state),
          state,
        )
        for name, item in fields {
          context.set(name, item)
        }
      }
      SetAttribute(name, field, expr) => {
        guard context.resolve({ parts: [name], }, state) is MapValue(ns) &&
          state.namespaces.any(m => physical_equal(m, ns)) else {
          raise RenderError("Attribute assignment requires a namespace")
        }
        let value = eval_engine_expr(expr, context, state)
        check_assignment(value, ns, state)
        ns[field] = value
      }
      Capture(name, calls, body) => {
        let before = state.output_size
        let buffer = RenderOutput::Buffered(StringBuilder())
        let flow = render_scope(Map([]), body, context, state, buffer)
        state.output_size = before
        if flow != Normal {
          return flow
        }
        let captured : Value = if state.options.autoescape {
          SafeStr(buffer.to_string())
        } else {
          StrValue(buffer.to_string())
        }
        let result = apply_filters(captured, calls, context, state)
        match name {
          Some(key) => context.set(key, result)
          None => {
            reject_undefined(result, state, "filter block")
            write_checked(
              output,
              render_text(
                result,
                state.options.autoescape,
                state.options.max_output_size,
              ),
              state,
            )
          }
        }
      }
      Autoescape(expr, body) => {
        let flag = eval_engine_expr(expr, context, state)
        reject_undefined(flag, state, "autoescape")
        let previous = state.options
        state.options = previous.with_autoescape(
          previous.sandboxed || is_truthy(flag),
        )
        let flow = render_scope(Map([]), body, context, state, output)
        state.options = previous
        if flow != Normal {
          return flow
        }
      }
      WithBlock(assignments, body) => {
        let scope : Map[String, Value] = Map([])
        for name, value in assignments {
          scope[name] = eval_engine_expr(value, context, state)
        }
        let flow = render_scope(scope, body, context, state, output)
        if flow != Normal {
          return flow
        }
      }
      MacroDef(name, signature) =>
        context.set(name, register_macro(name, signature, context, state))
      CallBlock(call, signature) => {
        let caller = register_macro("caller", signature, context, state)
        let rendered = eval_engine_function(call, context, state, caller~)
        write_checked(
          output,
          render_text(
            rendered,
            state.options.autoescape,
            state.options.max_output_size,
          ),
          state,
        )
      }
      ImportNode(source, local_name, with_context) => {
        let exports = import_module(source, with_context, context, state)
        context.set(local_name, ObjectValue(Module(exports)))
      }
      FromImportNode(source, names, with_context) => {
        let exports = import_module(source, with_context, context, state)
        for (name, local_name) in names {
          guard exports.get(name) is Some(value) else {
            raise RenderError("Template does not export macro " + name)
          }
          context.set(local_name, value)
        }
      }
      Break => return BreakFlow
      Continue => return ContinueFlow
      ExtendsNode(_) =>
        raise RenderError("extends is only valid at template top level")
      _ => raise RenderError("Expected a statement")
    }
  }
  Normal
}

///|
fn render_scope(
  scope : Map[String, Value],
  nodes : Array[Expr],
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  context.push_values(scope)
  let flow = render_nested_nodes(nodes, context, state, output)
  context.pop()
  flow
}

///|
fn render_nested_nodes(
  nodes : Array[Expr],
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  state.enter()
  let flow = render_engine_nodes(nodes, context, state, output)
  state.leave()
  flow
}

///|
fn render_block(
  name : String,
  index : Int32,
  chain : Array[(String, Array[Expr])],
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  if index >= chain.length() {
    return Normal
  }
  state.blocks.stack.push({ name, index, })
  let previous = state.source_name
  let (source, body) = chain[index]
  state.source_name = source
  let flow = render_scope(Map([]), body, context, state, output)
  state.source_name = previous
  ignore(state.blocks.stack.pop())
  flow
}

///|
fn eval_engine_expr(
  expression : Expr,
  context : Context,
  state : EngineState,
) -> Value raise JinjaError {
  state.consume(1)
  state.enter()
  let value = eval_expression(expression, context, state)
  state.leave()
  value
}

///|
fn eval_expression(
  expression : Expr,
  context : Context,
  state : EngineState,
) -> Value raise JinjaError {
  match expression {
    Literal(value) => value
    TupleLiteral(fields) =>
      ObjectValue(
        Tuple(fields.map(e => eval_engine_expr(e, context, state)), Plain),
      )
    ListLiteral(expressions) =>
      ListValue(
        expressions.map(expression => {
          eval_engine_expr(expression, context, state)
        }),
      )
    MapLiteral(entries) => {
      let values : Map[String, Value] = Map([])
      for entry in entries {
        let (key, expression) = entry
        values[key] = eval_engine_expr(expression, context, state)
      }
      MapValue(values)
    }
    Var(path) => context.resolve(path, state)
    Unary(operator, operand) => {
      let value = eval_engine_expr(operand, context, state)
      reject_undefined(value, state, "unary expression")
      match (operator, value) {
        (UnOp::Not, value) => BoolValue(!is_truthy(value))
        (UnOp::Neg, IntValue(number)) => integer64(-number.to_int64())
        (UnOp::Neg, DoubleValue(number)) => DoubleValue(-number)
        (UnOp::Neg, ObjectValue(Wide(n))) => integer(-n)
        (UnOp::Neg, ObjectValue(Decimal(q))) =>
          state.decimal.result(q.minus(state.decimal.math))
        (UnOp::Pos, ObjectValue(Decimal(q))) =>
          state.decimal.result(q.plus(state.decimal.math))
        (
          UnOp::Pos,
          IntValue(_)
          | DoubleValue(_)
          | ObjectValue(Wide(_)) as number,
        ) => number
        _ => raise RenderError("Invalid unary operation")
      }
    }
    Binary(left, operator, right) => {
      if is_comparison(operator) && is_comparison_expression(left) {
        return eval_comparison_chain(expression, context, state)
      }
      let lhs = eval_engine_expr(left, context, state)
      reject_undefined(lhs, state, "binary expression")
      if operator == BinOp::And && !is_truthy(lhs) {
        return lhs
      }
      if operator == BinOp::Or && is_truthy(lhs) {
        return lhs
      }
      let rhs = eval_engine_expr(right, context, state)
      reject_undefined(rhs, state, "binary expression")
      if operator == BinOp::And || operator == BinOp::Or {
        rhs
      } else if operator == Concat ||
        (
          operator == Add &&
          lhs.as_string() is Some(_) &&
          rhs.as_string() is Some(_)
        ) {
        join_values(
          [lhs, rhs],
          StrValue(""),
          operator == Add || state.options.autoescape,
          state.options.max_output_size,
        )
      } else {
        apply_binop(state, lhs, operator, rhs)
      }
    }
    Conditional(value, condition, fallback) => {
      let condition_value = eval_engine_expr(condition, context, state)
      reject_undefined(condition_value, state, "conditional expression")
      if is_truthy(condition_value) {
        eval_engine_expr(value, context, state)
      } else {
        match fallback {
          Some(otherwise) => eval_engine_expr(otherwise, context, state)
          None => ObjectValue(SilentUndefined)
        }
      }
    }
    Attribute(base, key) =>
      get_attribute(
        state,
        eval_engine_expr(base, context, state),
        key,
        items=true,
      )
    Index(base, key) => {
      let container = eval_engine_expr(base, context, state)
      let index = eval_engine_expr(key, context, state)
      let item = lookup(container, index)
      if item is Undefined && index.as_string() is Some(name) {
        get_attribute(state, container, name)
      } else {
        item
      }
    }
    Slice(base, start, stop, step) => {
      let value = eval_engine_expr(base, context, state)
      let bound = fn(expr : Expr?) -> Int32? raise JinjaError {
        guard expr is Some(e) else { return None }
        match eval_engine_expr(e, context, state) {
          Null => None
          IntValue(n) => Some(n)
          _ => raise RenderError("Expected integer slice bound")
        }
      }
      slice_value(
        value,
        bound(start),
        bound(stop),
        bound(step).unwrap_or(1),
        state,
      )
    }
    TestCall(subject, name, negated, argument_exprs) => {
      let value = eval_engine_expr(subject, context, state)
      let (arguments, keywords) = eval_arguments(argument_exprs, context, state)
      let passed = run_test(state, name, value, arguments, keywords)
      BoolValue(if negated { !passed } else { passed })
    }
    FunctionCall(call) => eval_engine_function(call, context, state)
    Invoke(base, args) => {
      let callee = eval_engine_expr(base, context, state)
      let (values, keywords) = eval_arguments(args, context, state)
      invoke_value(callee, values, keywords, state)
    }
    FilterChain(base, calls) =>
      apply_filters(
        eval_engine_expr(base, context, state),
        calls,
        context,
        state,
      )
    _ => raise RenderError("Expected an expression")
  }
}

///|
fn apply_filters(
  base : Value,
  calls : Array[Call],
  context : Context,
  state : EngineState,
) -> Value raise JinjaError {
  let mut value = base
  for call in calls {
    let (args, kwargs) = eval_arguments(call.args, context, state)
    value = run_filter(state, call.name, value, args, kwargs)
  }
  value
}

///|
fn run_test(
  state : EngineState,
  name : String,
  value : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Bool raise JinjaError {
  ensure_extension_allowed(state, name, Test)
  guard state.environment.tests.get(name) is Some(f) else {
    raise RenderError("Unknown test: " + name)
  }
  f(state, value, args, kwargs)
}

///|
fn run_filter(
  state : EngineState,
  name : String,
  value : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  state.consume(1)
  ensure_extension_allowed(state, name, Filter)
  guard state.environment.filters.get(name) is Some(filter) else {
    raise RenderError("Unknown filter: " + name)
  }
  if (name != "default" && name != "d" && name != "items") ||
    state.environment.sandbox_permissions.contains((Filter, name)) {
    reject_undefined(value, state, "filter " + name)
  }
  state.enter()
  let result = filter(state, value, args, kwargs)
  state.leave()
  if result.as_string() is Some(text) {
    check_text_size(text, state.options.max_output_size)
  }
  result
}

///|
fn is_comparison(operator : BinOp) -> Bool {
  match operator {
    Eq | Ne | Lt | Le | Gt | Ge | In | NotIn => true
    _ => false
  }
}

///|
fn is_comparison_expression(expression : Expr) -> Bool {
  match expression {
    Binary(_, operator, _) => is_comparison(operator)
    _ => false
  }
}

///|
fn eval_comparison_chain(
  expression : Expr,
  context : Context,
  state : EngineState,
) -> Value raise JinjaError {
  let mut first = expression
  let rest = []
  while first is Binary(left, op, right) && is_comparison(op) {
    state.consume(1)
    rest.push((op, right))
    first = left
  }
  let mut previous = eval_engine_expr(first, context, state)
  reject_undefined(previous, state, "comparison")
  while rest.pop() is Some((operator, expr)) {
    let current = eval_engine_expr(expr, context, state)
    reject_undefined(current, state, "comparison")
    match apply_binop(state, previous, operator, current) {
      BoolValue(true) => previous = current
      BoolValue(false) => return BoolValue(false)
      _ => raise RenderError("Comparison did not return a boolean")
    }
  }
  BoolValue(true)
}

///|
fn eval_arguments(
  arguments : Array[Argument],
  context : Context,
  state : EngineState,
) -> (Array[Value], Map[String, Value]) raise JinjaError {
  let values = []
  let keywords = Map([])
  for argument in arguments {
    let expr = match argument {
      Positional(e) | Named(_, e) | Spread(e) | SpreadKeywords(e) => e
    }
    let value = eval_engine_expr(expr, context, state)
    reject_undefined(value, state, "function argument")
    match argument {
      Positional(_) => values.push(value)
      Named(key, _) => keywords[key] = value
      Spread(_) => {
        let items = iterable_items(value, state)
        state.consume(items.length())
        values.append(items)
      }
      SpreadKeywords(_) => {
        guard value is MapValue(fields) else {
          raise RenderError("Expected a mapping for ** arguments")
        }
        state.consume(fields.length())
        for key, item in fields {
          if keywords.contains(key) {
            raise RenderError("Duplicate keyword argument: " + key)
          }
          keywords[key] = item
        }
      }
    }
  }
  (values, keywords)
}

///|
fn extension_context(
  state : EngineState,
  capture : Array[String],
) -> ExtensionContext raise JinjaError {
  let variables : Map[String, Value] = Map([])
  for name in capture {
    let v = state.blocks.root.resolve({ parts: [name], }, state)
    if !(v is Undefined) {
      variables[name] = deep_clone_value(state, v)
    }
  }
  {
    variables,
    template_name: state.source_name,
    autoescape: state.options.autoescape,
    sandboxed: state.options.sandboxed,
  }
}

///|
fn ensure_extension_allowed(
  state : EngineState,
  name : String,
  kind : ExtensionKind,
) -> Unit raise JinjaError {
  if state.options.sandboxed &&
    (
      (kind == Filter && name == "safe") ||
      state.environment.sandbox_permissions.get((kind, name)) == Some(false)
    ) {
    raise RenderError("Extension is not allowed in sandbox mode: " + name)
  }
}

///|
fn deep_clone_map(
  state : EngineState,
  values : Map[String, Value],
) -> Map[String, Value] raise JinjaError {
  state.consume(values.length())
  let cloned : Map[String, Value] = Map([])
  for name, value in values {
    cloned[name] = deep_clone_value(state, value)
  }
  cloned
}

///|
fn deep_clone_value(
  state : EngineState,
  value : Value,
) -> Value raise JinjaError {
  match value {
    ListValue(items) => {
      state.enter()
      state.consume(items.length())
      let cloned = items.map(v => deep_clone_value(state, v))
      state.leave()
      ListValue(cloned)
    }
    MapValue(entries) => {
      state.enter()
      let cloned = deep_clone_map(state, entries)
      state.leave()
      MapValue(cloned)
    }
    ObjectValue(obj) => {
      state.enter()
      let cloned : TemplateObject = match obj {
        Tuple(items, kind) => {
          state.consume(items.length())
          Tuple(items.map(v => deep_clone_value(state, v)), kind)
        }
        Record(r) =>
          Record({
            ..r,
            fields: deep_clone_map(state, r.fields),
            methods: r.methods.copy(),
            items: r.items.map(v => deep_clone_value(state, v)),
          })
        Module(exports) => Module(deep_clone_map(state, exports))
        DecimalContext(c) => DecimalContext(c.copy())
        Wide(_) | Decimal(_) | SilentUndefined | Macro(_) => obj
        Loop(info, index) => {
          state.consume(info.items.length())
          Loop(
            { ..info, items: info.items.map(v => deep_clone_value(state, v)), },
            index,
          )
        }
        FunctionRef(_) => obj
        Method(base, key) => Method(deep_clone_value(state, base), key)
        Cycler(items, pos) => {
          state.consume(items.length())
          Cycler(items.map(v => deep_clone_value(state, v)), Ref(pos.val))
        }
        Joiner(sep, used) => Joiner(deep_clone_value(state, sep), Ref(used.val))
      }
      state.leave()
      ObjectValue(cloned)
    }
    _ => value
  }
}

///|
fn reject_undefined(
  value : Value,
  state : EngineState,
  usage : String,
) -> Unit raise JinjaError {
  match value {
    Undefined if state.options.strict_undefined =>
      raise RenderError("Undefined value used in " + usage)
    _ => ()
  }
}

///|
fn eval_engine_function(
  call : Call,
  context : Context,
  state : EngineState,
  caller? : Value,
) -> Value raise JinjaError {
  if call.name == "super" {
    if !call.args.is_empty() {
      raise RenderError("super does not accept arguments")
    }
    guard state.blocks.stack.last() is Some(frame) else {
      raise RenderError("super() can only be used inside a block")
    }
    guard state.blocks.chains.get(frame.name) is Some(chain) else {
      return SafeStr("")
    }
    let before_size = state.output_size
    let output = RenderOutput::Buffered(StringBuilder())
    ignore(
      render_block(frame.name, frame.index + 1, chain, context, state, output),
    )
    state.output_size = before_size
    return SafeStr(output.to_string())
  }
  if call.name.has_prefix("self.") {
    if !call.args.is_empty() {
      raise RenderError("self block calls do not accept arguments")
    }
    let block_name = call.name[5:].to_owned()
    guard state.blocks.chains.get(block_name) is Some(chain) else {
      raise RenderError("Unknown block: " + block_name)
    }
    let before_size = state.output_size
    let output = RenderOutput::Buffered(StringBuilder())
    ignore(render_block(block_name, 0, chain, context, state, output))
    state.output_size = before_size
    return SafeStr(output.to_string())
  }
  let (arguments, keywords) = eval_arguments(call.args, context, state)
  if caller is Some(v) {
    if keywords.contains("caller") {
      raise RenderError("Duplicate macro argument: caller")
    }
    keywords["caller"] = v
  }
  let parts = if call.name.contains(".") {
    call.name.split(".").map(s => s.to_owned()).to_array()
  } else {
    [call.name]
  }
  let callee = context.resolve({ parts, }, state) catch {
    RenderError(_) => raise RenderError("Unknown function: " + call.name)
    e => raise e
  }
  if callee is Undefined {
    raise RenderError("Unknown function: " + call.name)
  }
  invoke_value(callee, arguments, keywords, state)
}
