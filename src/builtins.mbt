///|
pub fn Value::to_display_string(self : Value) -> String {
  value_to_string(self)
}

///|
pub fn Value::as_string(self : Value) -> String? {
  match self {
    StrValue(value) | SafeStr(value) => Some(value)
    _ => None
  }
}

///|
pub fn Value::as_int(self : Value) -> Int32? {
  match self {
    IntValue(value) => Some(value)
    _ => None
  }
}

///|
fn change_case(text : String, upper : Bool) -> String {
  if text.iter().all(c => c.is_ascii()) {
    return if upper { text.to_upper() } else { text.to_lower() }
  }
  let out = StringBuilder()
  for c in text {
    out.write_string(
      if upper {
        @ucd.to_uppercase(c)
      } else {
        @ucd.to_lowercase(c)
      },
    )
  }
  out.to_string()
}

///|
fn builtin_upper(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  match value {
    StrValue(text) => StrValue(change_case(text, true))
    SafeStr(text) => SafeStr(change_case(text, true))
    _ => raise RenderError("upper expects a string")
  }
}

///|
fn builtin_lower(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  match value {
    StrValue(text) => StrValue(change_case(text, false))
    SafeStr(text) => SafeStr(change_case(text, false))
    _ => raise RenderError("lower expects a string")
  }
}

///|
fn builtin_trim(value : Value, args : Array[Value]) -> Value raise JinjaError {
  guard value.as_string() is Some(text) else {
    raise RenderError("trim expects a string")
  }
  let result = match args[0] {
    Null => trim_ws(text)
    StrValue(chars) | SafeStr(chars) => text.trim(chars~).to_owned()
    _ => raise RenderError("trim expects a string for chars")
  }
  if value is SafeStr(_) {
    SafeStr(result)
  } else {
    StrValue(result)
  }
}

///|
fn builtin_split(
  state : EngineState,
  value : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  guard value.as_string() is Some(text) &&
    args[0].as_string() is Some(separator) &&
    !separator.is_empty() else {
    raise RenderError("split expects a string and a non-empty separator")
  }
  let result = []
  for part in text.split(separator) {
    state.consume(1)
    result.push(Value::StrValue(part.to_owned()))
  }
  ListValue(result)
}

///|
fn builtin_length(
  value : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  match value {
    StrValue(text) | SafeStr(text) => IntValue(text.char_length())
    ObjectValue(Pair(_, _, _)) => IntValue(2)
    ListValue(items) => IntValue(items.length())
    MapValue(entries) => IntValue(entries.length())
    _ => raise RenderError("length expects a string, list, or map")
  }
}

///|
fn builtin_default(value : Value, args : Array[Value]) -> Value {
  if value is Undefined || (is_truthy(args[1]) && !is_truthy(value)) {
    args[0]
  } else {
    value
  }
}

///|
fn builtin_capitalize(
  value : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  guard value.as_string() is Some(text) else {
    raise RenderError("capitalize expects a string")
  }
  let chars = text.to_array()
  if chars.is_empty() {
    return StrValue("")
  }
  StrValue(
    @ucd.to_titlecase(chars[0]) +
    change_case(String::from_array(chars[1:].to_owned()), false),
  )
}

///|
fn builtin_title(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  guard value.as_string() is Some(text) else {
    raise RenderError("title expects a string")
  }
  let output = StringBuilder()
  let mut start_word = true
  for char in text {
    if char == ' ' || char == '\t' || char == '\n' || char == '-' || char == '_' {
      output.write_char(char)
      start_word = true
    } else {
      output.write_string(
        if start_word {
          @ucd.to_uppercase(char)
        } else {
          @ucd.to_lowercase(char)
        },
      )
      start_word = false
    }
  }
  StrValue(output.to_string())
}

///|
fn builtin_wordcount(
  value : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  guard value.as_string() is Some(text) else {
    raise RenderError("wordcount expects a string")
  }
  let mut count = 0
  let mut in_word = false
  for char in text {
    if char != '_' && !(@ucd.general_category(char).group() is (L | N)) {
      in_word = false
    } else if !in_word {
      count += 1
      in_word = true
    }
  }
  IntValue(count)
}

///|
fn builtin_map_entries(value : Value, mode : String) -> Value raise JinjaError {
  guard value is MapValue(entries) else {
    raise RenderError(mode + " expects a map")
  }
  let result : Array[Value] = []
  for key, item in entries {
    match mode {
      "keys" => result.push(StrValue(key))
      "values" => result.push(item)
      _ => result.push(ObjectValue(Pair(StrValue(key), item, false)))
    }
  }
  ListValue(result)
}

///|
fn builtin_replace(
  state : EngineState,
  value : Value,
  args : Array[Value],
) -> Value raise JinjaError {
  guard args is [old, new, count] && value.as_string() is Some(_) else {
    raise RenderError("replace expects a string, old and new")
  }
  let mut remaining = match count {
    Null => -1
    IntValue(n) => n
    _ => raise RenderError("Expected integer count")
  }
  let markup = state.options.autoescape &&
    (value is SafeStr(_) || new is SafeStr(_) || old is SafeStr(_))
  let limit = state.options.max_output_size
  let text = render_text(value, markup, limit)
  let replacement = render_text(new, markup, limit)
  let pattern = render_text(old, false, limit)
  let buf = TextBuffer::new(limit)
  if pattern == "" {
    if remaining != 0 {
      buf.add(replacement)
      remaining -= 1
    }
    for c in text {
      buf.put(c)
      if remaining != 0 {
        buf.add(replacement)
        remaining -= 1
      }
    }
  } else {
    let mut rest = text[:]
    while remaining != 0 {
      guard rest.split_once(pattern) is Some((prefix, suffix)) else { break }
      buf.add(prefix.to_owned())
      buf.add(replacement)
      rest = suffix
      remaining -= 1
    }
    buf.add(rest.to_owned())
  }
  let result = buf.out.to_string()
  if markup {
    SafeStr(result)
  } else {
    StrValue(result)
  }
}

///|
fn builtin_first(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  match value {
    StrValue(_) | SafeStr(_) => lookup(value, IntValue(0))
    ObjectValue(Pair(first, _, _)) | ListValue([first, ..]) => first
    ListValue([]) => Undefined
    _ => raise RenderError("first expects a list")
  }
}

///|
fn builtin_last(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  match value {
    StrValue(_) | SafeStr(_) => lookup(value, IntValue(-1))
    ObjectValue(Pair(_, last, _)) => last
    ListValue(items) =>
      match items.last() {
        Some(last) => last
        None => Undefined
      }
    _ => raise RenderError("last expects a list")
  }
}

///|
fn builtin_reverse(
  value : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  match value {
    ObjectValue(Pair(a, b, _)) => ListValue([b, a])
    ListValue(items) => ListValue(items.rev())
    StrValue(text) => StrValue(String::from_array(text.to_array().rev()))
    SafeStr(text) => SafeStr(String::from_array(text.to_array().rev()))
    _ => raise RenderError("reverse expects a list")
  }
}

///|
fn builtin_abs(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  match value {
    IntValue(number) =>
      if number < 0 {
        number_value(-number.to_double())
      } else {
        value
      }
    DoubleValue(number) =>
      DoubleValue(if number < 0.0 { -number } else { number })
    _ => raise RenderError("abs expects a number")
  }
}

///|
fn builtin_range(
  args : Array[Value],
  state : EngineState,
) -> Value raise JinjaError {
  let (start, stop, step) = match args {
    [IntValue(stop)] => (0, stop, 1)
    [IntValue(start), IntValue(stop)] => (start, stop, 1)
    [IntValue(start), IntValue(stop), IntValue(step)] => (start, stop, step)
    _ => raise RenderError("range expects one to three integer arguments")
  }
  if step == 0 {
    raise RenderError("range step cannot be zero")
  }
  let result : Array[Value] = []
  let end = stop.to_int64()
  let stride = step.to_int64()
  // The first position beyond the endpoint may be outside Int32.
  for current = start.to_int64()
      (if step > 0 { current < end } else { current > end })
      current = current + stride {
    if result.length() >= state.options.max_range_size {
      raise RenderError("range exceeds the configured item limit")
    }
    state.consume(1)
    result.push(IntValue(current.to_int()))
  }
  ListValue(result)
}

///|
fn Environment::install_builtins(self : Environment) -> Unit {
  self.install_filters()
  self.install_tests()
  self.install_helpers()
  self.functions["range"] = (state, args, kwargs) => {
    if !kwargs.is_empty() {
      raise RenderError("range does not accept keyword arguments")
    }
    builtin_range(args, state)
  }
  self.functions["list"] = (_, args, kwargs) => {
    if !kwargs.is_empty() {
      raise RenderError("list does not accept keyword arguments")
    }
    ListValue(args)
  }
  for name in ["dict", "namespace"] {
    self.functions[name] = (state, args, kwargs) => {
      let fields = match args {
        [] => kwargs
        [MapValue(entries)] => {
          state.consume(entries.length())
          let result = entries.copy()
          for key, item in kwargs {
            result[key] = item
          }
          result
        }
        _ => raise RenderError(name + " expects zero arguments or one map")
      }
      if name == "namespace" {
        state.namespaces.push(fields)
      }
      MapValue(fields)
    }
  }
}

///|
fn Environment::install_tests(self : Environment) -> Unit {
  for
    name in [
      "odd", "even", "defined", "undefined", "none", "boolean", "true", "false",
      "integer", "float", "string", "mapping", "number", "sequence", "iterable",
      "callable", "escaped", "lower", "upper", "filter", "test",
    ] {
    self.tests[name] = (state, value, args, kwargs) => {
      if !args.is_empty() || !kwargs.is_empty() {
        raise RenderError("Unexpected arguments for " + name)
      }
      match name {
        "odd" | "even" => {
          guard value is IntValue(n) else {
            raise RenderError(name + " expects an integer")
          }
          (n % 2 == 0) == (name == "even")
        }
        "callable" =>
          value
          is (Undefined
          | ObjectValue(FunctionRef(_) | Joiner(_, _) | Method(_, _)))
        "defined" => !(value is Undefined)
        "undefined" => value is Undefined
        "none" => value is Null
        "boolean" => value is BoolValue(_)
        "true" => value is BoolValue(true)
        "false" => value is BoolValue(false)
        "integer" => value is IntValue(_)
        "float" => value is DoubleValue(_)
        "string" => value.as_string() is Some(_)
        "mapping" => value is MapValue(_)
        "number" => value is (IntValue(_) | DoubleValue(_) | BoolValue(_))
        "sequence" | "iterable" =>
          value
          is (MapValue(_)
          | ListValue(_)
          | SafeStr(_)
          | StrValue(_)
          | ObjectValue(Pair(_, _, _)))
        "escaped" => value is SafeStr(_)
        "lower" | "upper" => {
          let text = render_text(value, false, state.options.max_output_size)
          let lower = change_case(text, false)
          let upper = change_case(text, true)
          lower != upper &&
          text == (if name == "lower" { lower } else { upper })
        }
        "filter" =>
          value.as_string() is Some(key) &&
          state.environment.filters.contains(key)
        _ =>
          value.as_string() is Some(key) &&
          state.environment.tests.contains(key)
      }
    }
  }
  for
    (name, op) in [
      ("eq", BinOp::Eq),
      ("==", Eq),
      ("equalto", Eq),
      ("!=", Ne),
      ("ne", Ne),
      ("lt", Lt),
      ("<", Lt),
      ("lessthan", Lt),
      ("le", Le),
      ("<=", Le),
      ("gt", Gt),
      (">", Gt),
      ("greaterthan", Gt),
      ("ge", Ge),
      (">=", Ge),
    ] {
    self.tests[name] = (state, value, args, kwargs) => {
      guard args is [other] && kwargs.is_empty() else {
        raise RenderError(name + " expects one argument")
      }
      reject_undefined(value, state, name)
      apply_binop(state, value, op, other) is BoolValue(true)
    }
  }
  for
    (name, key) in [("sameas", "other"), ("divisibleby", "num"), ("in", "seq")] {
    self.tests[name] = (state, value, args, kwargs) => {
      let bound = bind_options(name, [(key, Undefined)], args, kwargs)
      let other = bound[0]
      match name {
        "sameas" =>
          match (value, other) {
            (BoolValue(a), BoolValue(b)) => a == b
            (Null, Null) => true
            (IntValue(a), IntValue(b)) => a == b
            (ListValue(a), ListValue(b)) => physical_equal(a, b)
            (MapValue(a), MapValue(b)) => physical_equal(a, b)
            _ => physical_equal(value, other)
          }
        "in" => contains_value(state, other, value)
        _ =>
          match (value, other) {
            (IntValue(n), IntValue(d)) if d != 0 =>
              n.to_int64() % d.to_int64() == 0
            _ => raise RenderError("divisibleby expects an integer divisor")
          }
      }
    }
  }
}
