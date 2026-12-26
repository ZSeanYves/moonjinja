///|
priv struct Context {
  scopes : Array[Map[String, Value]]
}

///|
fn Context::new(root : Map[String, Value]) -> Context {
  { scopes: [root.copy()], }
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
  let name = path.parts.join(".")
  if state.macros.contains(name) {
    return ObjectValue(FunctionRef(name))
  }
  for index = self.scopes.length() - 1; index >= 0; index = index - 1 {
    if self.scopes[index].get(path.parts[0]) is Some(value) {
      let mut current = value
      for part in path.parts[1:] {
        current = get_attribute(state, current, part, items=true)
      }
      return current
    }
  }
  if state.environment.functions.contains(name) {
    return ObjectValue(FunctionRef(name))
  }
  if path.parts.length() > 1 {
    raise RenderError("Undefined variable: " + path.parts[0])
  }
  Undefined
}

///|
fn Context::snapshot(self : Context) -> Array[Map[String, Value]] {
  self.scopes.map(scope => scope.copy())
}

///|
fn Context::copy(self : Context) -> Context {
  { scopes: self.snapshot(), }
}

///|
priv struct BlockFrame {
  name : String
  index : Int32
}

///|
priv struct MacroDefinition {
  name : String
  params : Array[MacroParam]
  body : Array[Expr]
  captured : Array[Map[String, Value]]
  library : Int32?
}

///|
priv struct EngineState {
  environment : Environment
  mut options : RenderOptions
  mut fuel : Int32
  mut recursion : Int32
  mut output_size : Int32
  block_chains : Map[String, Array[Array[Expr]]]
  block_stack : Array[BlockFrame]
  mut macros : Map[String, MacroDefinition]
  libraries : Array[Map[String, MacroDefinition]]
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
fn render_compiled(
  template : Template,
  root : Map[String, Value],
  environment : Environment,
  name : String,
) -> String raise JinjaError {
  let output = RenderOutput::Buffered(StringBuilder())
  render_compiled_into(template, root, environment, name, output) catch {
    RenderError(message) =>
      raise RenderError("Template '" + name + "': " + message)
    error => raise error
  }
  output.to_string()
}

///|
fn render_compiled_to(
  template : Template,
  root : Map[String, Value],
  environment : Environment,
  name : String,
  write : (String) -> Unit,
) -> Unit raise JinjaError {
  render_compiled_into(
    template,
    root,
    environment,
    name,
    RenderOutput::Streaming(write),
  ) catch {
    RenderError(message) =>
      raise RenderError("Template '" + name + "': " + message)
    error => raise error
  }
}

///|
fn render_compiled_into(
  template : Template,
  root : Map[String, Value],
  environment : Environment,
  name : String,
  output : RenderOutput,
) -> Unit raise JinjaError {
  let (root_template, chains, prefixes) = resolve_inheritance(
    template, environment,
  )
  let options = environment.options_for(name)
  let state : EngineState = {
    environment,
    options,
    fuel: options.fuel,
    recursion: 0,
    output_size: 0,
    block_chains: chains,
    block_stack: [],
    macros: Map([]),
    libraries: [],
    namespaces: [],
    template_stack: [name],
  }
  let context = Context::new(root)
  for prefix in prefixes {
    ignore(render_engine_nodes(prefix, context, state, output))
  }
  ignore(render_engine_nodes(root_template.body, context, state, output))
}

///|
fn resolve_inheritance(
  template : Template,
  environment : Environment,
) -> (Template, Map[String, Array[Array[Expr]]], Array[Array[Expr]]) raise JinjaError {
  let templates : Array[Template] = [template]
  let mut current = template
  let seen : Map[String, Bool] = Map([])
  let mut inheritance_depth = 0
  while current.parent is Some(parent_name) {
    inheritance_depth += 1
    if inheritance_depth > environment.options().max_include_depth {
      raise RenderError("Template inheritance depth limit exceeded")
    }
    if seen.contains(parent_name) {
      raise RenderError("Template inheritance cycle at: " + parent_name)
    }
    seen[parent_name] = true
    current = environment.resolve_template(parent_name)
    templates.push(current)
  }
  let chains : Map[String, Array[Array[Expr]]] = Map([])
  let prefixes : Array[Array[Expr]] = []
  for item in templates {
    if !item.prefix.is_empty() {
      prefixes.push(item.prefix)
    }
    let blocks = collect_blocks(item.body)
    for name, body in blocks {
      match chains.get(name) {
        Some(chain) => chain.push(body)
        None => chains[name] = [body]
      }
    }
  }
  (current, chains, prefixes)
}

///|
fn collect_blocks(nodes : Array[Expr]) -> Map[String, Array[Expr]] {
  let blocks : Map[String, Array[Expr]] = Map([])
  collect_blocks_into(nodes, blocks)
  blocks
}

///|
fn collect_blocks_into(
  nodes : Array[Expr],
  blocks : Map[String, Array[Expr]],
) -> Unit {
  for node in nodes {
    match node {
      BlockNode(name, body) => {
        blocks[name] = body
        collect_blocks_into(body, blocks)
      }
      IfBlock(_, then_body, else_body) => {
        collect_blocks_into(then_body, blocks)
        collect_blocks_into(else_body, blocks)
      }
      ForBlock(_, _, _, body, else_body) => {
        collect_blocks_into(body, blocks)
        collect_blocks_into(else_body, blocks)
      }
      WithBlock(_, body)
      | Capture(_, _, body)
      | Autoescape(_, body)
      | MacroDef(_, _, body)
      | CallBlock(_, body) => collect_blocks_into(body, blocks)
      _ => ()
    }
  }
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
      TextNode(text, strip_start, strip_end) => {
        let mut rendered = text
        if strip_start {
          rendered = trim_ws_start(rendered)
        }
        if strip_end {
          rendered = trim_ws_end(rendered)
        }
        write_checked(output, rendered, state)
      }
      RawText(text) => write_checked(output, text, state)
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
      ForBlock(names, iterable, predicate, body, else_body) => {
        let sequence = eval_engine_expr(iterable, context, state)
        let all = iterable_items(sequence, state)
        let items = match predicate {
          None => all
          Some(condition) =>
            all.filter(item => {
              context.push_values(loop_bindings(names, item, state))
              let result = eval_engine_expr(condition, context, state)
              context.pop()
              reject_undefined(result, state, "loop condition")
              is_truthy(result)
            })
        }
        if items.is_empty() {
          let flow = render_nested_nodes(else_body, context, state, output)
          if flow != Normal {
            return flow
          }
        }
        for index, item in items {
          state.consume(1)
          let scope = loop_bindings(names, item, state)
          scope["loop"] = MapValue({
            "index": IntValue(index + 1),
            "index0": IntValue(index),
            "revindex": IntValue(items.length() - index),
            "revindex0": IntValue(items.length() - index - 1),
            "first": BoolValue(index == 0),
            "last": BoolValue(index == items.length() - 1),
            "length": IntValue(items.length()),
          })
          let flow = render_scope(scope, body, context, state, output)
          if flow == BreakFlow {
            break
          }
        }
      }
      IncludeNode(name, with_context, optional) => {
        if optional &&
          !state.environment.sources.contains(name) &&
          state.environment.loader.val is None &&
          state.environment.versioned_loader.val is None {
          validate_template_name(name)
          continue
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
        let included = state.environment.resolve_template(name)
        let (included_root, included_chains, included_prefixes) = resolve_inheritance(
          included,
          state.environment,
        )
        let nested : EngineState = {
          ..state,
          options: state.environment.options_for(name),
          macros: if with_context {
            state.macros.copy()
          } else {
            Map([])
          },
          block_chains: included_chains,
          block_stack: [],
        }
        let include_context = if with_context {
          context.copy()
        } else {
          Context::new(Map([]))
        }
        for prefix in included_prefixes {
          ignore(render_engine_nodes(prefix, include_context, nested, output))
        }
        let flow = render_engine_nodes(
          included_root.body,
          include_context,
          nested,
          output,
        ) catch {
          RenderError(message) => {
            ignore(state.template_stack.pop())
            state.leave()
            raise RenderError("Template '" + name + "': " + message)
          }
          error => {
            ignore(state.template_stack.pop())
            state.leave()
            raise error
          }
        }
        state.fuel = nested.fuel
        state.output_size = nested.output_size
        ignore(state.template_stack.pop())
        state.leave()
        if flow != Normal {
          return flow
        }
      }
      BlockNode(name, body) => {
        let chain = match state.block_chains.get(name) {
          Some(chain) => chain
          None => [body]
        }
        let flow = render_block(name, 0, chain, context, state, output)
        if flow != Normal {
          return flow
        }
      }
      SetStmt(name, value) =>
        context.set(name, eval_engine_expr(value, context, state))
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
      MacroDef(name, params, body) =>
        state.macros[name] = {
          name,
          params,
          body,
          captured: context.scopes.copy(),
          library: None,
        }
      CallBlock(call, body) => {
        let previous = state.macros.get("caller")
        state.macros["caller"] = {
          name: "caller",
          params: [],
          body,
          captured: context.scopes.copy(),
          library: None,
        }
        let rendered = eval_engine_function(call, context, state)
        match previous {
          Some(caller) => state.macros["caller"] = caller
          None => state.macros.remove("caller")
        }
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
      ImportNode(filename, import_name) =>
        register_imported_macros(filename, Some(import_name), None, state)
      FromImportNode(filename, names) =>
        register_imported_macros(filename, None, Some(names), state)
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
  let outer = state.macros
  state.macros = outer.copy()
  context.push_values(scope)
  let flow = render_nested_nodes(nodes, context, state, output)
  context.pop()
  state.macros = outer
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
  chain : Array[Array[Expr]],
  context : Context,
  state : EngineState,
  output : RenderOutput,
) -> Flow raise JinjaError {
  if index >= chain.length() {
    return Normal
  }
  state.block_stack.push({ name, index, })
  let flow = render_scope(Map([]), chain[index], context, state, output)
  ignore(state.block_stack.pop())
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
        (UnOp::Neg, IntValue(number)) => number_value(-number.to_double())
        (UnOp::Neg, DoubleValue(number)) => DoubleValue(-number)
        (UnOp::Pos, IntValue(_) | DoubleValue(_) as number) => number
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
          None => StrValue("")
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
    Index(base, key) =>
      lookup(
        eval_engine_expr(base, context, state),
        eval_engine_expr(key, context, state),
      )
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
    TestCall(subject, name, negated, argument_exprs, keyword_exprs) => {
      let value = eval_engine_expr(subject, context, state)
      let arguments = eval_engine_arguments(argument_exprs, context, state)
      let keywords = eval_engine_keywords(keyword_exprs, context, state)
      let passed = run_test(state, name, value, arguments, keywords)
      BoolValue(if negated { !passed } else { passed })
    }
    FunctionCall(call) => eval_engine_function(call, context, state)
    Invoke(base, args, kwargs) =>
      invoke_value(
        eval_engine_expr(base, context, state),
        eval_engine_arguments(args, context, state),
        eval_engine_keywords(kwargs, context, state),
        state,
      )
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
    let args = eval_engine_arguments(call.args, context, state)
    let kwargs = eval_engine_keywords(call.kwargs, context, state)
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
fn eval_engine_arguments(
  expressions : Array[Expr],
  context : Context,
  state : EngineState,
) -> Array[Value] raise JinjaError {
  let values : Array[Value] = []
  for expression in expressions {
    let value = eval_engine_expr(expression, context, state)
    reject_undefined(value, state, "function argument")
    values.push(value)
  }
  values
}

///|
fn eval_engine_keywords(
  expressions : Map[String, Expr],
  context : Context,
  state : EngineState,
) -> Map[String, Value] raise JinjaError {
  let values : Map[String, Value] = Map([])
  for name, expression in expressions {
    let value = eval_engine_expr(expression, context, state)
    reject_undefined(value, state, "keyword argument")
    values[name] = value
  }
  values
}

///|
fn extension_context(state : EngineState) -> ExtensionContext {
  {
    template_name: state.template_stack.last().unwrap_or(""),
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
        Pair(a, b, group) =>
          Pair(deep_clone_value(state, a), deep_clone_value(state, b), group)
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
) -> Value raise JinjaError {
  if call.name == "super" {
    if !call.args.is_empty() || !call.kwargs.is_empty() {
      raise RenderError("super does not accept arguments")
    }
    guard state.block_stack.last() is Some(frame) else {
      raise RenderError("super() can only be used inside a block")
    }
    guard state.block_chains.get(frame.name) is Some(chain) else {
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
    if !call.args.is_empty() || !call.kwargs.is_empty() {
      raise RenderError("self block calls do not accept arguments")
    }
    let block_name = call.name[5:].to_owned()
    guard state.block_chains.get(block_name) is Some(chain) else {
      raise RenderError("Unknown block: " + block_name)
    }
    let before_size = state.output_size
    let output = RenderOutput::Buffered(StringBuilder())
    ignore(render_block(block_name, 0, chain, context, state, output))
    state.output_size = before_size
    return SafeStr(output.to_string())
  }
  let arguments = eval_engine_arguments(call.args, context, state)
  let keywords = eval_engine_keywords(call.kwargs, context, state)
  let parts = call.name.split(".").map(s => s.to_owned()).to_array()
  let callee = context.resolve({ parts, }, state) catch {
    RenderError(_) => raise RenderError("Unknown function: " + call.name)
    e => raise e
  }
  if callee is Undefined {
    raise RenderError("Unknown function: " + call.name)
  }
  invoke_value(callee, arguments, keywords, state)
}

///|
fn invoke_macro(
  definition : MacroDefinition,
  arguments : Array[Value],
  keywords : Map[String, Value],
  state : EngineState,
) -> Value raise JinjaError {
  state.enter()
  let previous = state.macros
  if definition.library is Some(index) {
    state.macros = state.libraries[index].copy()
    if previous.get("caller") is Some(caller) {
      state.macros["caller"] = caller
    }
  } else {
    state.macros = previous.copy()
  }
  let scopes = definition.captured.copy()
  let context : Context = { scopes, }
  let parameters : Map[String, Value] = Map([])
  context.push_values(parameters)
  for index, parameter in definition.params {
    let value = if index < arguments.length() {
      if keywords.contains(parameter.name) {
        state.leave()
        raise RenderError("Duplicate macro argument: " + parameter.name)
      }
      arguments[index]
    } else {
      match keywords.get(parameter.name) {
        Some(value) => value
        None =>
          match parameter.default {
            Some(default) => eval_engine_expr(default, context, state)
            None => {
              state.leave()
              raise RenderError(
                "Missing argument '" +
                parameter.name +
                "' for macro " +
                definition.name,
              )
            }
          }
      }
    }
    context.set(parameter.name, value)
  }
  if arguments.length() > definition.params.length() {
    state.leave()
    raise RenderError("Too many arguments for macro " + definition.name)
  }
  for name, _ in keywords {
    if !definition.params.any(parameter => parameter.name == name) {
      state.leave()
      raise RenderError("Unknown macro argument: " + name)
    }
  }
  let before_size = state.output_size
  let output = RenderOutput::Buffered(StringBuilder())
  ignore(render_engine_nodes(definition.body, context, state, output))
  state.output_size = before_size
  state.macros = previous
  state.leave()
  if state.options.autoescape {
    SafeStr(output.to_string())
  } else {
    StrValue(output.to_string())
  }
}

///|
fn register_imported_macros(
  filename : String,
  import_name : String?,
  selected : Array[String]?,
  state : EngineState,
) -> Unit raise JinjaError {
  state.enter()
  let template = state.environment.resolve_template(filename)
  let index = state.libraries.length()
  let library : Map[String, MacroDefinition] = Map([])
  state.libraries.push(library)
  let library_context = Context::new(Map([]))
  let previous = state.macros
  state.macros = library
  for node in template.body {
    state.consume(1)
    match node {
      MacroDef(name, params, body) =>
        library[name] = {
          name,
          params,
          body,
          captured: library_context.scopes.copy(),
          library: Some(index),
        }
      SetStmt(name, expr) =>
        library_context.set(
          name,
          eval_engine_expr(expr, library_context, state),
        )
      _ => ()
    }
  }
  state.macros = previous
  for name, definition in library {
    if name.has_prefix("_") {
      continue
    }
    if selected is Some(names) && !names.contains(name) {
      continue
    }
    let exported = match import_name {
      Some(prefix) => prefix + "." + name
      None => name
    }
    state.macros[exported] = definition
  }
  match selected {
    Some(names) =>
      for name in names {
        if name.has_prefix("_") || !library.contains(name) {
          state.leave()
          raise RenderError(
            "Template '" + filename + "' does not export macro '" + name + "'",
          )
        }
      }
    None => ()
  }
  state.leave()
}
