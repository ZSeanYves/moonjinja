///|
/// Dynamic values exposed to custom functions and filters.
pub(all) enum Value {
  Undefined
  Null
  IntValue(Int32)
  DoubleValue(Double)
  BoolValue(Bool)
  StrValue(String)
  SafeStr(String)
  ListValue(Array[Value])
  MapValue(Map[String, Value])
  ObjectValue(TemplateObject)
}

///|
// Keep the public Int32 representation only when narrowing is lossless.
fn number_value(number : Double) -> Value {
  if number >= @int.MIN_VALUE.to_double() &&
    number <= @int.MAX_VALUE.to_double() &&
    number == number.trunc() {
    IntValue(number.to_int())
  } else {
    DoubleValue(number)
  }
}

///|
fn utf8_length(source : String) -> Int32 {
  let mut length = 0
  for char in source {
    length += utf8_char_size(char)
  }
  length
}

///|
fn is_ws(char : Char) -> Bool {
  char == ' ' || char == '\t' || char == '\n' || char == '\r'
}

///|
fn value_to_string(value : Value) -> String {
  render_text(value, false, @int.MAX_VALUE) catch {
    _ => "<unprintable>"
  }
}

///|
fn is_truthy(value : Value) -> Bool {
  match value {
    ObjectValue(Tuple(items, _)) => !items.is_empty()
    ObjectValue(SilentUndefined) => false
    ObjectValue(_) => true
    Null | Undefined => false
    BoolValue(flag) => flag
    StrValue(text) | SafeStr(text) => text != ""
    IntValue(number) => number != 0
    DoubleValue(number) => number != 0.0
    ListValue(items) => !items.is_empty()
    MapValue(entries) => !entries.is_empty()
  }
}

///|
// Core's String ordering compares lengths first. Jinja compares Unicode scalars.
fn compare_text(a : String, b : String) -> Int32 {
  let right = b.iter()
  for c in a {
    guard right.next() is Some(d) else { return 1 }
    if c != d {
      return c.compare(d)
    }
  }
  if right.next() is None {
    0
  } else {
    -1
  }
}

///|
fn apply_binop(
  state : EngineState,
  lhs : Value,
  operator : BinOp,
  rhs : Value,
) -> Value raise JinjaError {
  if operator == Mod && lhs.as_string() is Some(pattern) {
    return match rhs {
      ObjectValue(Tuple(args, _)) => builtin_format(state, lhs, args, Map([]))
      MapValue(kw) if pattern.contains("%(") =>
        builtin_format(state, lhs, [], kw)
      _ => builtin_format(state, lhs, [rhs], Map([]))
    }
  }
  if operator == In || operator == NotIn {
    let included = contains_value(state, rhs, lhs)
    return BoolValue(if operator == NotIn { !included } else { included })
  }
  if operator == Eq || operator == Ne {
    return BoolValue(values_equal(state, lhs, rhs) == (operator == Eq))
  }
  match (lhs, rhs) {
    (BoolValue(flag), right) =>
      apply_binop(state, IntValue(if flag { 1 } else { 0 }), operator, right)
    (left, BoolValue(flag)) =>
      apply_binop(state, left, operator, IntValue(if flag { 1 } else { 0 }))
    (ListValue(a), ListValue(b))
    | (ObjectValue(Tuple(a, _)), ObjectValue(Tuple(b, _))) if operator == Add => {
      state.consume(a.length())
      state.consume(b.length())
      if lhs is ListValue(_) {
        ListValue(a + b)
      } else {
        ObjectValue(Tuple(a + b, false))
      }
    }
    (IntValue(n), StrValue(text) | SafeStr(text) as source)
    | (StrValue(text) | SafeStr(text) as source, IntValue(n)) if operator == Mul => {
      if n <= 0 || text.is_empty() {
        return text_like(source, "")
      }
      if utf8_length(text) > state.options.max_output_size / n {
        raise RenderError("Template output size limit exceeded")
      }
      text_like(source, text.repeat(n))
    }
    (IntValue(n), ListValue(items) | ObjectValue(Tuple(items, _)) as source)
    | (ListValue(items) | ObjectValue(Tuple(items, _)) as source, IntValue(n)) if operator ==
      Mul => {
      let size = items.length().to_int64() * n.max(0).to_int64()
      if size > state.fuel.to_int64() {
        raise RenderError("Template fuel exhausted")
      }
      state.consume(size.to_int())
      let repeated = Array::makei(size.to_int(), i => items[i % items.length()])
      if source is ListValue(_) {
        ListValue(repeated)
      } else {
        ObjectValue(Tuple(repeated, false))
      }
    }
    (IntValue(left), IntValue(right)) =>
      match operator {
        Add => number_value(left.to_double() + right.to_double())
        Sub => number_value(left.to_double() - right.to_double())
        Mul => number_value(left.to_double() * right.to_double())
        Div =>
          if right == 0 {
            raise RenderError("Division by zero")
          } else {
            DoubleValue(left.to_double() / right.to_double())
          }
        FloorDiv =>
          if right == 0 {
            raise RenderError("Division by zero")
          } else {
            number_value((left.to_double() / right.to_double()).floor())
          }
        Mod =>
          if right == 0 {
            raise RenderError("Modulo by zero")
          } else {
            let remainder = (left.to_int64() % right.to_int64()).to_int()
            IntValue(
              if remainder != 0 && (remainder < 0) != (right < 0) {
                remainder + right
              } else {
                remainder
              },
            )
          }
        Pow => number_value(@math.pow(left.to_double(), right.to_double()))
        Lt => BoolValue(left < right)
        Le => BoolValue(left <= right)
        Gt => BoolValue(left > right)
        Ge => BoolValue(left >= right)
        _ => raise RenderError("Unsupported numeric operation")
      }
    (DoubleValue(left), DoubleValue(right)) =>
      apply_double_binop(left, operator, right)
    (IntValue(left), DoubleValue(right)) =>
      apply_double_binop(left.to_double(), operator, right)
    (DoubleValue(left), IntValue(right)) =>
      apply_double_binop(left, operator, right.to_double())
    (StrValue(left) | SafeStr(left), StrValue(right) | SafeStr(right)) =>
      match operator {
        Lt => BoolValue(compare_text(left, right) < 0)
        Le => BoolValue(compare_text(left, right) <= 0)
        Gt => BoolValue(compare_text(left, right) > 0)
        Ge => BoolValue(compare_text(left, right) >= 0)
        _ => raise RenderError("Unsupported string operation")
      }
    _ => raise RenderError("Type mismatch in binary expression")
  }
}

///|
fn contains_value(
  state : EngineState,
  container : Value,
  needle : Value,
) -> Bool raise JinjaError {
  match (container, needle) {
    (StrValue(text) | SafeStr(text), StrValue(part) | SafeStr(part)) =>
      text.contains(part)
    (MapValue(entries), StrValue(key) | SafeStr(key)) => entries.contains(key)
    (ObjectValue(Tuple(items, _)) | ListValue(items), value) =>
      items.any(item => values_equal(state, item, value))
    _ => raise RenderError("Right operand of 'in' is not iterable")
  }
}

///|
fn values_equal(
  state : EngineState,
  left : Value,
  right : Value,
) -> Bool raise JinjaError {
  state.consume(1)
  match (left, right) {
    (Undefined, Undefined) | (Null, Null) => true
    (IntValue(a), IntValue(b)) => a == b
    (DoubleValue(a), DoubleValue(b)) => a == b
    (IntValue(a), DoubleValue(b)) => a.to_double() == b
    (DoubleValue(a), IntValue(b)) => a == b.to_double()
    (BoolValue(a), BoolValue(b)) => a == b
    (BoolValue(a), b) | (b, BoolValue(a)) =>
      values_equal(state, IntValue(if a { 1 } else { 0 }), b)
    (ObjectValue(Tuple(a, _)), ObjectValue(Tuple(b, _))) =>
      values_equal(state, ListValue(a), ListValue(b))
    (ObjectValue(a), ObjectValue(b)) => physical_equal(a, b)
    (ListValue(a), ListValue(b)) => {
      if a.length() != b.length() {
        return false
      }
      state.enter()
      let mut same = true
      for i, item in a {
        if !values_equal(state, item, b[i]) {
          same = false
          break
        }
      }
      state.leave()
      same
    }
    (MapValue(a), MapValue(b)) => {
      if a.length() != b.length() {
        return false
      }
      state.enter()
      let same = a
        .keys()
        .all(key => {
          b.get(key) is Some(other) && values_equal(state, a[key], other)
        })
      state.leave()
      same
    }
    (StrValue(a) | SafeStr(a), StrValue(b) | SafeStr(b)) => a == b
    _ => false
  }
}

///|
fn apply_double_binop(
  left : Double,
  operator : BinOp,
  right : Double,
) -> Value raise JinjaError {
  match operator {
    Add => DoubleValue(left + right)
    Sub => DoubleValue(left - right)
    Mul => DoubleValue(left * right)
    Div =>
      if right == 0.0 {
        raise RenderError("Division by zero")
      } else {
        DoubleValue(left / right)
      }
    FloorDiv =>
      if right == 0.0 {
        raise RenderError("Division by zero")
      } else {
        DoubleValue((left / right).floor())
      }
    Mod =>
      if right == 0.0 {
        raise RenderError("Modulo by zero")
      } else {
        DoubleValue(left - (left / right).floor() * right)
      }
    Pow => DoubleValue(@math.pow(left, right))
    Lt => BoolValue(left < right)
    Le => BoolValue(left <= right)
    Gt => BoolValue(left > right)
    Ge => BoolValue(left >= right)
    _ => raise RenderError("Unsupported numeric operation")
  }
}
