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
fn json_number(n : Double, repr : String?) -> Value raise JinjaError {
  if repr is Some(text) {
    if text.contains(".") || text.contains("e") || text.contains("E") {
      return DoubleValue(
        if n == 0.0 && text.has_prefix("-") {
          -0.0
        } else {
          n
        },
      )
    }
    return Value::integer(text)
  }
  if n == 0.0 && n.reinterpret_as_uint64() >> 63 != 0UL {
    return DoubleValue(n)
  }
  if n.abs() <= 9007199254740991.0 && n.trunc() == n {
    integer64(n.to_int64())
  } else {
    DoubleValue(n)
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
    ObjectValue(Record({ items: Some(v), .. })) => is_truthy(v)
    ObjectValue(Tuple(items, _)) => !items.is_empty()
    ObjectValue(SilentUndefined) => false
    ObjectValue(Decimal(q)) => !q.is_zero()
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
        ObjectValue(Tuple(a + b, Plain))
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
        ObjectValue(Tuple(repeated, Plain))
      }
    }
    (ObjectValue(Wide(_) | Decimal(_)), _)
    | (_, ObjectValue(Wide(_) | Decimal(_))) =>
      exact_operation(state, lhs, operator, rhs)
    (IntValue(left), IntValue(right)) =>
      match operator {
        Add => integer64(left.to_int64() + right.to_int64())
        Sub => integer64(left.to_int64() - right.to_int64())
        Mul => integer64(left.to_int64() * right.to_int64())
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
            integer64((left.to_double() / right.to_double()).floor().to_int64())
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
        Pow if right >= 0 => exact_operation(state, lhs, Pow, rhs)
        Pow => DoubleValue(@math.pow(left.to_double(), right.to_double()))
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
    (ObjectValue(Record({ items: Some(data), .. })), _) =>
      contains_value(state, data, needle)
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
    (ObjectValue(Wide(_) | Decimal(_)), _)
    | (_, ObjectValue(Wide(_) | Decimal(_))) =>
      compare_exact(state, left, right, Eq)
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
    FloorDiv | Mod => {
      if right == 0.0 {
        raise RenderError("Division by zero")
      }
      // Recover the quotient from the floating remainder, before rounding.
      // In particular, 1.0 / 0.1 rounds to 10 even though 1.0 // 0.1 is 9.
      let mut remainder = left % right
      let mut quotient = (left - remainder) / right
      if remainder == 0.0 {
        remainder = if right < 0.0 { -0.0 } else { 0.0 }
      } else if (remainder < 0.0) != (right < 0.0) {
        remainder += right
        quotient -= 1.0
      }
      if operator == Mod {
        return DoubleValue(remainder)
      }
      if quotient == 0.0 {
        return DoubleValue(
          if (left / right).reinterpret_as_uint64() >> 63 != 0UL {
            -0.0
          } else {
            0.0
          },
        )
      }
      let low = quotient.floor()
      DoubleValue(if quotient - low > 0.5 { low + 1.0 } else { low })
    }
    Pow => DoubleValue(@math.pow(left, right))
    Lt => BoolValue(left < right)
    Le => BoolValue(left <= right)
    Gt => BoolValue(left > right)
    Ge => BoolValue(left >= right)
    _ => raise RenderError("Unsupported numeric operation")
  }
}
