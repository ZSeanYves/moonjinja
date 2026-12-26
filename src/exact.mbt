///|
// Cap growth independently of the output limit. A template can perform
// arithmetic without ever printing an intermediate result.
const MAX_INTEGER_BITS : Int32 = 4096

///|
fn integer64(n : Int64) -> Value {
  if n.to_int().to_int64() == n {
    IntValue(n.to_int())
  } else {
    ObjectValue(Wide(@bigint.BigInt::from_int64(n)))
  }
}

///|
fn integer(n : @bigint.BigInt) -> Value raise JinjaError {
  if n.abs().bit_length() > MAX_INTEGER_BITS {
    raise RenderError("Integer size limit exceeded")
  }
  if n.compare_int(@int.MIN_VALUE) >= 0 && n.compare_int(@int.MAX_VALUE) <= 0 {
    IntValue(n.to_int())
  } else {
    ObjectValue(Wide(n))
  }
}

///|
fn parse_whole(text : StringView, radix : Int32) -> Value? raise JinjaError {
  if text.length() > MAX_INTEGER_BITS + 3 {
    raise RenderError("Integer size limit exceeded")
  }
  let small = @string.parse_int64(text, radix~) catch {
    _ => {
      if radix == 0 {
        return None
      }
      let big = @string.parse_bigint(text, radix~) catch { _ => return None }
      return Some(integer(big))
    }
  }
  Some(integer64(small))
}

///|
/// Construct an integer from decimal digits without passing through Double.
pub fn Value::integer(text : String) -> Value raise JinjaError {
  guard parse_whole(text[:], 10) is Some(v) else {
    raise RenderError("Invalid integer")
  }
  v
}

///|
pub fn Value::as_bigint(self : Value) -> @bigint.BigInt? {
  match self {
    IntValue(n) => Some(@bigint.BigInt::from_int(n))
    ObjectValue(Wide(n)) => Some(n)
    _ => None
  }
}

///|
fn pow10(n : Int32) -> @bigint.BigInt {
  10N.pow(@bigint.BigInt::from_int(n))
}

///|
// Exact scaling used for percent formatting and rounding integer inputs.
fn rounded_coefficient(n : @decimal.Decimal, places : Int32) -> @bigint.BigInt {
  let scale = n.exponent + places
  let units = if scale >= 0 {
    n.coefficient * pow10(scale)
  } else {
    rounded_ratio(n.coefficient, pow10(-scale))
  }
  if n.negative {
    -units
  } else {
    units
  }
}

///|
fn rounded_ratio(n : @bigint.BigInt, d : @bigint.BigInt) -> @bigint.BigInt {
  let (q, r) = n.div_rem(d)
  let twice = r << 1
  if twice > d || (twice == d && (q & 1N) == 1N) {
    q + 1N
  } else {
    q
  }
}

// Work with the ratio itself. Converting both sides to doubles first
// loses low bits and can even produce infinity / infinity.

///|
fn integer_division(
  x : @bigint.BigInt,
  y : @bigint.BigInt,
) -> Value raise JinjaError {
  let n = x.abs()
  let d = y.abs()
  let bits = n.bit_length() - d.bit_length()
  let below = if bits >= 0 { n < d << bits } else { n << -bits < d }
  let exponent = (bits - (if below { 1 } else { 0 }) - 52).max(-1074)
  let rounded = if exponent < 0 {
    rounded_ratio(n << -exponent, d)
  } else {
    rounded_ratio(n, d << exponent)
  }
  let v = @math.scalbn(rounded.to_double(), exponent)
  if !v.is_finite() {
    raise RenderError("Integer division result too large")
  }
  DoubleValue(if (x < 0N) != (y < 0N) { -v } else { v })
}

///|
fn numeric_decimal(v : Value) -> @decimal.Decimal? {
  if v is DoubleValue(n) {
    Some(@decimal.Decimal::from_double(n))
  } else {
    decimal_operand(v)
  }
}

///|
fn compare_exact(
  state : EngineState,
  left : Value,
  right : Value,
  op : BinOp,
) -> Bool raise JinjaError {
  guard numeric_decimal(left) is Some(x) && numeric_decimal(right) is Some(y) else {
    if op == Eq {
      return false
    }
    raise RenderError("TypeError: invalid numeric comparison")
  }
  if (left is DoubleValue(_) && right is ObjectValue(Decimal(_))) ||
    (right is DoubleValue(_) && left is ObjectValue(Decimal(_))) {
    state.decimal.signal(FloatOperation, trap=op != Eq)
  }
  // The decimal library orders NaNs for hashing. Python's numeric comparisons
  // are unordered and signal on sNaN or an ordering predicate.
  if x.is_nan() || y.is_nan() {
    if x.is_signaling() ||
      y.is_signaling() ||
      (
        op != Eq &&
        (left is ObjectValue(Decimal(_)) || right is ObjectValue(Decimal(_)))
      ) {
      state.decimal.signal(InvalidOperation)
    }
    return false
  }
  match op {
    Eq => x == y
    Lt => x < y
    Le => x <= y
    Gt => x > y
    _ => x >= y
  }
}

///|
fn exact_operation(
  state : EngineState,
  left : Value,
  op : BinOp,
  right : Value,
) -> Value raise JinjaError {
  if is_comparison(op) {
    return BoolValue(compare_exact(state, left, right, op))
  }
  if left is ObjectValue(Decimal(_)) || right is ObjectValue(Decimal(_)) {
    return decimal_arithmetic(state.decimal, left, op, right)
  }
  if left is DoubleValue(_) || right is DoubleValue(_) {
    guard numeric_input(left) is Some(x) && numeric_input(right) is Some(y) else {
      raise RenderError("Expected numeric operands")
    }
    return apply_double_binop(x, op, y)
  }
  guard left.as_bigint() is Some(x) && right.as_bigint() is Some(y) else {
    raise RenderError("Expected numeric operands")
  }
  let result = match op {
    Add => x + y
    Sub => x - y
    Mul => x * y
    FloorDiv | Mod | Div => {
      if y == 0N {
        raise RenderError("Division by zero")
      }
      if op == Div {
        return integer_division(x, y)
      }
      let (q, r) = x.div_rem(y)
      let adjust = r != 0N && (x < 0N) != (y < 0N)
      if op == Mod {
        if adjust {
          r + y
        } else {
          r
        }
      } else if adjust {
        q - 1N
      } else {
        q
      }
    }
    Pow => {
      if y < 0N {
        raise RenderError("Expected nonnegative integer exponent")
      }
      let size = (x.abs().bit_length() - 1).max(1)
      if y.compare_int(MAX_INTEGER_BITS / size) > 0 {
        raise RenderError("Integer power limit exceeded")
      }
      x.pow(y)
    }
    _ => raise RenderError("Unsupported numeric operation")
  }
  integer(result)
}
