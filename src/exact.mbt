///|
// Keep ordinary integers unboxed. Only integers outside Int32 and explicitly
// supplied decimals need storage beyond the public primitive variants.
#derive(Eq, Hash)
priv struct Fixed {
  units : @bigint.BigInt
  places : Int32
}

///|
// Cap growth independently of the output limit. A template can perform
// arithmetic without ever printing an intermediate result.
const MAX_INTEGER_BITS : Int32 = 4096

///|
const MAX_SCALE : Int32 = 1024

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
fn decimal_value(
  units : @bigint.BigInt,
  places : Int32,
) -> Value raise JinjaError {
  if places > MAX_SCALE || units.abs().bit_length() > MAX_INTEGER_BITS {
    raise RenderError("Decimal size limit exceeded")
  }
  ObjectValue(Decimal({ units, places, }))
}

///|
/// Construct a finite fixed-point decimal from a signed decimal string.
/// Trailing zeros are significant. The maximum scale is 1024 places.
pub fn Value::decimal(text : String) -> Value raise JinjaError {
  if text.length() > MAX_INTEGER_BITS + 2 {
    raise RenderError("Decimal size limit exceeded")
  }
  let sign = text.has_prefix("-")
  let body = if sign || text.has_prefix("+") { text[1:] } else { text[:] }
  let (digits, scale) = match body.split_once(".") {
    Some((a, b)) => (a.to_owned() + b.to_owned(), b.length())
    None => (body.to_owned(), 0)
  }
  guard !digits.is_empty() && digits.iter().all(c => c.is_ascii_digit()) else {
    raise RenderError("Invalid decimal")
  }
  let n = @string.parse_bigint(digits[:]) catch {
    _ => raise RenderError("Invalid decimal")
  }
  decimal_value(if sign { -n } else { n }, scale)
}

///|
fn Fixed::text(self : Fixed) -> String {
  if self.places == 0 {
    return self.units.to_string()
  }
  let digits = self.units.abs().to_string()
  let sign = if self.units < 0N { "-" } else { "" }
  let i = digits.length() - self.places
  if i <= 0 {
    sign + "0." + "0".repeat(-i) + digits
  } else {
    sign + digits[:i].to_owned() + "." + digits[i:].to_owned()
  }
}

///|
fn pow10(n : Int32) -> @bigint.BigInt {
  10N.pow(@bigint.BigInt::from_int(n))
}

///|
fn Fixed::at(self : Fixed, scale : Int32) -> @bigint.BigInt {
  if self.places == scale {
    self.units
  } else {
    self.units * pow10(scale - self.places)
  }
}

///|
fn Fixed::compare(self : Fixed, rhs : Fixed) -> Int32 {
  let scale = self.places.max(rhs.places)
  self.at(scale).compare(rhs.at(scale))
}

///|
// Round the magnitude to nearest, ties to even, then restore the sign.
fn Fixed::rounded(self : Fixed, places : Int32) -> @bigint.BigInt {
  if self.places <= places {
    return self.at(places)
  }
  let divisor = pow10(self.places - places)
  let result = rounded_ratio(self.units.abs(), divisor)
  if self.units < 0N {
    -result
  } else {
    result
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
fn Fixed::normalized(self : Fixed, min_places : Int32) -> Fixed {
  let mut units = self.units
  let mut places = self.places
  while places > min_places && units % 10N == 0N {
    units = units / 10N
    places -= 1
  }
  { units, places, }
}

// Increase the scale geometrically so non-terminating quotients fail
// after a bounded number of divisions. Preserve significant trailing zeros.

///|
fn decimal_division(
  x : @bigint.BigInt,
  y : @bigint.BigInt,
  minimum : Int32,
) -> Value raise JinjaError {
  let mut places = minimum
  while places <= MAX_SCALE {
    let (units, r) = (x * pow10(places)).div_rem(y)
    if r == 0N {
      let v = Fixed::{ units, places, }.normalized(minimum)
      return decimal_value(v.units, v.places)
    }
    if places == MAX_SCALE {
      break
    }
    places = (places * 2).clamp(min=1, max=MAX_SCALE)
  }
  raise RenderError("Non-terminating decimal division or scale limit exceeded")
}

///|
fn Fixed::quantize(self : Fixed, places : Int32) -> Value raise JinjaError {
  if places < -MAX_SCALE || places > MAX_SCALE {
    raise RenderError("Decimal scale limit exceeded")
  }
  let n = self.rounded(places)
  if places < 0 {
    decimal_value(n * pow10(-places), 0)
  } else {
    decimal_value(n, places)
  }
}

///|
fn Value::as_fixed(self : Value) -> Fixed? {
  match self {
    ObjectValue(Decimal(v)) => Some(v)
    _ => self.as_bigint().map(n => Fixed::{ units: n, places: 0, })
  }
}

///|
// A binary float is a signed significand times a power of two.
// Its exact decimal expansion is finite, including for subnormals.
fn exact_float(n : Double) -> Fixed {
  let bits = n.abs().reinterpret_as_uint64()
  let exponent = (bits >> 52).to_int()
  let fraction = bits & 0x000fffffffffffffUL
  let mantissa = if exponent == 0 { fraction } else { fraction | (1UL << 52) }
  let power = exponent.max(1) - 1023 - 52
  let magnitude = @bigint.BigInt::from_uint64(mantissa)
  let units = if n < 0.0 { -magnitude } else { magnitude }
  if power >= 0 {
    return { units: units << power, places: 0, }
  }
  let drop = if mantissa == 0UL { -power } else { magnitude.ctz().min(-power) }
  let places = -power - drop
  { units: (units >> drop) * 5N.pow(@bigint.BigInt::from_int(places)), places, }
}

///|
fn compare_exact(left : Value, right : Value) -> Int32? {
  match (left, right) {
    (DoubleValue(n), _) if n.is_finite() =>
      right.as_fixed().map(b => exact_float(n).compare(b))
    (_, DoubleValue(n)) if n.is_finite() =>
      left.as_fixed().map(a => a.compare(exact_float(n)))
    _ => {
      guard left.as_fixed() is Some(a) && right.as_fixed() is Some(b) else {
        return None
      }
      Some(a.compare(b))
    }
  }
}

///|
fn exact_operation(
  left : Value,
  op : BinOp,
  right : Value,
) -> Value raise JinjaError {
  if is_comparison(op) {
    guard compare_exact(left, right) is Some(order) else {
      raise RenderError("Invalid numeric comparison")
    }
    return BoolValue(
      match op {
        Lt => order < 0
        Le => order <= 0
        Gt => order > 0
        _ => order >= 0
      },
    )
  }
  if left is DoubleValue(_) || right is DoubleValue(_) {
    if left is ObjectValue(Decimal(_)) || right is ObjectValue(Decimal(_)) {
      raise RenderError("Cannot mix decimal and float arithmetic")
    }
    guard numeric_input(left) is Some(x) && numeric_input(right) is Some(y) else {
      raise RenderError("Expected numeric operands")
    }
    return apply_double_binop(x, op, y)
  }
  guard left.as_fixed() is Some(a) && right.as_fixed() is Some(b) else {
    raise RenderError("Expected numeric operands")
  }
  let decimal = left is ObjectValue(Decimal(_)) ||
    right is ObjectValue(Decimal(_))
  let places = a.places.max(b.places)
  let x = a.at(places)
  let y = b.at(places)
  let result = match op {
    Add => x + y
    Sub => x - y
    Mul => {
      if decimal {
        return decimal_value(a.units * b.units, a.places + b.places)
      }
      x * y
    }
    FloorDiv | Mod | Div => {
      if y == 0N {
        raise RenderError("Division by zero")
      }
      if op == Div {
        return if decimal {
          decimal_division(x, y, (a.places - b.places).max(0))
        } else {
          integer_division(x, y)
        }
      }
      let (q, r) = x.div_rem(y)
      if decimal {
        return if op == Mod {
          decimal_value(r, places)
        } else {
          decimal_value(q, 0)
        }
      }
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
      if decimal || y < 0N {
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
  if decimal {
    decimal_value(result, places)
  } else {
    integer(result)
  }
}
