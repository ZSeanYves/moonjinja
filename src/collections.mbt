///|
fn lookup(base : Value, key : Value) -> Value raise JinjaError {
  match (base, key) {
    (Undefined | ObjectValue(SilentUndefined), _) =>
      raise RenderError("Undefined value used in lookup")
    (MapValue(m), StrValue(k) | SafeStr(k)) => m.get(k).unwrap_or(Undefined)
    (ObjectValue(Record(r) as obj), _) => {
      let v = if r.items is Some(data) { lookup(data, key) } else { Undefined }
      if v is Undefined && key.as_string() is Some(name) {
        obj.attribute(name)
      } else {
        v
      }
    }
    (ObjectValue(obj), StrValue(name) | SafeStr(name)) => obj.attribute(name)
    (ListValue(items) | ObjectValue(Tuple(items, _)), IntValue(i)) =>
      items.get(if i < 0 { items.length() + i } else { i }).unwrap_or(Undefined)
    (StrValue(s) | SafeStr(s), IntValue(i)) => {
      guard s.offset_of_nth_char(i) is Some(offset) &&
        s.get_char(offset) is Some(ch) else {
        return Undefined
      }
      if base is SafeStr(_) {
        SafeStr(ch.to_string())
      } else {
        StrValue(ch.to_string())
      }
    }
    _ => Undefined
  }
}

///|
// Resolve dotted paths once per filter call rather than once per row.
fn attribute_path(attribute : Value) -> Array[Value] raise JinjaError {
  match attribute {
    Null => []
    IntValue(_) => [attribute]
    StrValue(path) | SafeStr(path) =>
      path
      .split(".")
      .map(part => {
        if !part.is_empty() && part.iter().all(c => c.is_ascii_digit()) {
          Value::IntValue(@string.parse_int(part)) catch {
            _ => StrValue(part.to_owned())
          }
        } else {
          StrValue(part.to_owned())
        }
      })
      .to_array()
    _ => raise RenderError("Expected string or integer attribute")
  }
}

///|
fn attribute_key(
  value : Value,
  path : Array[Value],
  fallback~ : Value = Undefined,
) -> Value raise JinjaError {
  let mut item = value
  for key in path {
    item = match lookup(item, key) {
      Undefined => fallback
      v => v
    }
  }
  item
}

///|
fn iterable_items(
  value : Value,
  state : EngineState,
) -> Array[Value] raise JinjaError {
  match value {
    ObjectValue(Record({ items: Some(v), .. })) => iterable_items(v, state)
    ObjectValue(Tuple(items, _)) => items
    ListValue(items) => items
    MapValue(entries) => {
      state.consume(entries.length())
      entries.keys().map(k => Value::StrValue(k)).to_array()
    }
    StrValue(text) | SafeStr(text) => {
      state.consume(text.char_length())
      text
      .iter()
      .map(c => {
        if value is SafeStr(_) {
          Value::SafeStr(c.to_string())
        } else {
          Value::StrValue(c.to_string())
        }
      })
      .to_array()
    }
    ObjectValue(SilentUndefined) => []
    Undefined if !state.options.strict_undefined => []
    _ => raise RenderError("Expected an iterable")
  }
}

///|
fn loop_bindings(
  names : Array[String],
  item : Value,
  state : EngineState,
) -> Map[String, Value] raise JinjaError {
  let scope : Map[String, Value] = Map([])
  if names.length() == 1 {
    scope[names[0]] = item
  } else {
    let fields = iterable_items(item, state)
    if fields.length() != names.length() {
      raise RenderError("Loop unpacking length mismatch")
    }
    for i, name in names {
      scope[name] = fields[i]
    }
  }
  scope
}

///|
fn slice_value(
  value : Value,
  start : Int32?,
  stop : Int32?,
  step : Int32,
  state : EngineState,
) -> Value raise JinjaError {
  if step == 0 {
    raise RenderError("Slice step cannot be zero")
  }
  guard value
    is (ListValue(_) | StrValue(_) | SafeStr(_) | ObjectValue(Tuple(_, _))) else {
    raise RenderError("Expected a sequence")
  }
  let items = iterable_items(value, state)
  let n = items.length()
  let normalize = fn(index : Int32) {
    let i = if index < 0 { n + index } else { index }
    if step < 0 {
      i.clamp(min=-1, max=n - 1)
    } else {
      i.clamp(min=0, max=n)
    }
  }
  let first = start.map(normalize).unwrap_or(if step < 0 { n - 1 } else { 0 })
  let last = stop
    .map(normalize)
    .unwrap_or(if step < 0 { -1 } else { n })
    .to_int64()
  let result = []
  for i = first.to_int64()
      (if step < 0 { i > last } else { i < last })
      i = i + step.to_int64() {
    state.consume(1)
    result.push(items[i.to_int()])
  }
  if value is ObjectValue(Tuple(_, _)) {
    ObjectValue(Tuple(result, Plain))
  } else if value.as_string() is None {
    ListValue(result)
  } else {
    let text = result.map(value_to_string).join("")
    if value is SafeStr(_) {
      SafeStr(text)
    } else {
      StrValue(text)
    }
  }
}

///|
/// Namespace mutation is the only template operation that can create a cycle.
fn check_assignment(
  value : Value,
  ns : Map[String, Value],
  state : EngineState,
) -> Unit raise JinjaError {
  state.consume(1)
  match value {
    ObjectValue(obj) => {
      state.enter()
      match obj {
        Method(base, _) | Joiner(base, _) => check_assignment(base, ns, state)
        Cycler(items, _) | Tuple(items, _) =>
          check_assignment(ListValue(items), ns, state)
        Record(r) => {
          check_assignment(MapValue(r.fields), ns, state)
          if r.items is Some(v) {
            check_assignment(v, ns, state)
          }
        }
        Module(exports) => check_assignment(MapValue(exports), ns, state)
        Loop(info, _) => check_assignment(ListValue(info.items), ns, state)
        Wide(_)
        | Decimal(_)
        | DecimalContext(_)
        | SilentUndefined
        | FunctionRef(_)
        | Macro(_) => ()
      }
      state.leave()
    }
    MapValue(fields) => {
      if physical_equal(fields, ns) {
        raise RenderError("Circular namespace assignment")
      }
      state.enter()
      for _, child in fields {
        check_assignment(child, ns, state)
      }
      state.leave()
    }
    ListValue(items) => {
      state.enter()
      for child in items {
        check_assignment(child, ns, state)
      }
      state.leave()
    }
    _ => ()
  }
}
