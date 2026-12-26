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
  split_text(state, value, text, Some(separator), -1)
}

///|
fn builtin_length(
  value : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  match value {
    StrValue(text) | SafeStr(text) => IntValue(text.char_length())
    Undefined | ObjectValue(SilentUndefined) => IntValue(0)
    ObjectValue(Record({ items: Some(v), .. })) => builtin_length(v, _args)
    ObjectValue(Tuple(items, _)) => IntValue(items.length())
    ListValue(items) => IntValue(items.length())
    MapValue(entries) => IntValue(entries.length())
    _ => raise RenderError("length expects a string, list, or map")
  }
}

///|
fn builtin_default(value : Value, args : Array[Value]) -> Value {
  if value is (Undefined | ObjectValue(SilentUndefined)) ||
    (is_truthy(args[1]) && !is_truthy(value)) {
    args[0]
  } else {
    value
  }
}

///|
fn builtin_capitalize(text : String) -> String {
  guard text.get_char(0) is Some(first) else { return text }
  let start = if first.to_int() > 0xffff { 2 } else { 1 }
  @ucd.to_titlecase(first) + change_case(text[start:].to_owned(), false)
}

///|
fn builtin_title(text : String) -> String {
  let output = StringBuilder()
  let mut start_word = true
  for char in text {
    if char.is_whitespace() || char is ('-' | '(' | '{' | '[' | '<') {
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
  output.to_string()
}

///|
fn builtin_wordcount(text : String) -> Int32 {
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
  count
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
      _ => result.push(ObjectValue(Tuple([StrValue(key), item], Plain)))
    }
  }
  ListValue(result)
}

///|
fn builtin_replace(
  state : EngineState,
  value : Value,
  args : Array[Value],
  markup : Bool,
) -> Value raise JinjaError {
  let (old, new, count) = (args[0], args[1], args[2])
  let mut remaining = match count {
    Null => -1
    IntValue(n) => n
    _ => raise RenderError("Expected integer count")
  }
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
    ObjectValue(Tuple(items, _)) | ListValue(items) =>
      items.get(0).unwrap_or(Undefined)
    _ => raise RenderError("first expects a list")
  }
}

///|
fn builtin_last(value : Value, _args : Array[Value]) -> Value raise JinjaError {
  match value {
    StrValue(_) | SafeStr(_) => lookup(value, IntValue(-1))
    ObjectValue(Tuple(items, _)) | ListValue(items) =>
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
    ObjectValue(Tuple(items, _)) | ListValue(items) => ListValue(items.rev())
    StrValue(text) => StrValue(String::from_array(text.to_array().rev()))
    SafeStr(text) => SafeStr(String::from_array(text.to_array().rev()))
    _ => raise RenderError("reverse expects a list")
  }
}

///|
fn builtin_abs(
  state : EngineState,
  value : Value,
  _args : Array[Value],
) -> Value raise JinjaError {
  match value {
    IntValue(number) =>
      if number < 0 {
        integer64(-number.to_int64())
      } else {
        value
      }
    DoubleValue(number) => DoubleValue(number.abs())
    ObjectValue(Wide(n)) => integer(n.abs())
    ObjectValue(Decimal(q)) => state.decimal.result(q.abs(state.decimal.math))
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
  // Widen before subtracting: the distance can span the entire Int32 domain.
  let stride = step.to_int64()
  let first = start.to_int64()
  let delta = stop.to_int64() - first
  if delta == 0 || (delta < 0) != (stride < 0) {
    return ListValue([])
  }
  let count = 1L + (delta.abs() - 1L) / stride.abs()
  if count > state.options.max_range_size.to_int64() {
    raise RenderError("range exceeds the configured item limit")
  }
  state.consume(count.to_int())
  ListValue(
    Array::makei(count.to_int(), i => {
      Value::IntValue((first + stride * i.to_int64()).to_int())
    }),
  )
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
          entries.copy()
        }
        [pairs] => {
          let result = Map([])
          for pair in iterable_items(pairs, state) {
            state.consume(1)
            guard iterable_items(pair, state) is [key, value] &&
              key.as_string() is Some(k) else {
              raise RenderError(name + " expects pairs with string keys")
            }
            result[k] = value
          }
          result
        }
        _ =>
          raise RenderError(name + " expects at most one positional argument")
      }
      if !args.is_empty() {
        for key, item in kwargs {
          fields[key] = item
        }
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
          if value is ObjectValue(Decimal(_)) {
            return values_equal(
              state,
              apply_binop(state, value, Mod, IntValue(2)),
              IntValue(if name == "even" { 0 } else { 1 }),
            )
          }
          if value is ObjectValue(Wide(n)) {
            return (n % 2N == 0N) == (name == "even")
          }
          guard value is IntValue(n) else {
            raise RenderError(name + " expects an integer")
          }
          (n % 2 == 0) == (name == "even")
        }
        "callable" =>
          value
          is (Undefined
          | ObjectValue(SilentUndefined)
          | ObjectValue(
            FunctionRef(_)
            | Joiner(_, _)
            | Method(_, _)
            | Loop(_, _)
            | Macro(_),
          ))
        "defined" => !(value is (Undefined | ObjectValue(SilentUndefined)))
        "undefined" => value is (Undefined | ObjectValue(SilentUndefined))
        "none" => value is Null
        "boolean" => value is BoolValue(_)
        "true" => value is BoolValue(true)
        "false" => value is BoolValue(false)
        "integer" => value is (IntValue(_) | ObjectValue(Wide(_)))
        "float" => value is DoubleValue(_)
        "string" => value.as_string() is Some(_)
        "mapping" =>
          value
          is (MapValue(_)
          | ObjectValue(Record({ items: Some(MapValue(_)), .. })))
        "number" =>
          value
          is (IntValue(_)
          | DoubleValue(_)
          | BoolValue(_)
          | ObjectValue(Wide(_) | Decimal(_)))
        "sequence" | "iterable" =>
          value
          is (MapValue(_)
          | ListValue(_)
          | SafeStr(_)
          | StrValue(_)
          | ObjectValue(Record({ items: Some(_), .. }) | Tuple(_, _)))
        "escaped" => value is SafeStr(_)
        "lower" | "upper" => {
          let text = render_text(value, false, state.options.max_output_size)
          case_test(text, name == "upper")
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
            (ObjectValue(Decimal(_)), _) | (_, ObjectValue(Decimal(_))) =>
              values_equal(
                state,
                apply_binop(state, value, Mod, other),
                IntValue(0),
              )
            (IntValue(n), IntValue(d)) if d != 0 =>
              n.to_int64() % d.to_int64() == 0
            (a, b) if a.as_bigint() is Some(n) &&
              b.as_bigint() is Some(d) &&
              d != 0N => n % d == 0N
            _ => raise RenderError("divisibleby expects an integer divisor")
          }
      }
    }
  }
}
