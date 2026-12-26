///|
fn builtin_format(
  state : EngineState,
  value : Value,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  guard value.as_string() is Some(pattern) else {
    raise RenderError("format expects a string")
  }
  if !args.is_empty() && !kwargs.is_empty() {
    raise RenderError("Cannot mix positional and keyword formatting")
  }
  let chars = pattern.to_array()
  let buf = TextBuffer::new(state.options.max_output_size)
  let mut i = 0
  let mut next = 0
  while i < chars.length() {
    let current = chars[i]
    i += 1
    if current != '%' {
      buf.put(current)
      continue
    }
    if chars.get(i) == Some('%') {
      buf.put('%')
      i += 1
      continue
    }
    let arg = if chars.get(i) == Some('(') {
      i += 1
      let start = i
      while i < chars.length() && chars[i] != ')' {
        i += 1
      }
      let key = String::from_array(chars[start:i].to_owned())
      guard kwargs.get(key) is Some(v) else {
        raise RenderError("Missing format key: " + key)
      }
      i += 1
      v
    } else {
      guard args.get(next) is Some(v) else {
        raise RenderError("Missing format argument")
      }
      next += 1
      v
    }
    let mut zero = false
    let mut left = false
    let mut sign = ""
    let mut alternate = false
    while i < chars.length() {
      match chars[i] {
        '0' => zero = true
        '-' => left = true
        '+' => sign = "+"
        ' ' => if sign == "" { sign = " " }
        '#' => alternate = true
        _ => break
      }
      i += 1
    }
    let digits = fn() -> Int32 raise JinjaError {
      let mut size = 0
      while i < chars.length() && chars[i].is_ascii_digit() {
        let digit = chars[i].to_int() - 48
        if digit > buf.remaining || size > (buf.remaining - digit) / 10 {
          raise RenderError("Template output size limit exceeded")
        }
        size = size * 10 + digit
        i += 1
      }
      size
    }
    let width = digits()
    let precision = if chars.get(i) == Some('.') {
      i += 1
      Some(digits())
    } else {
      None
    }
    guard chars.get(i) is Some(kind) else {
      raise RenderError("Incomplete format conversion")
    }
    let text = match kind {
      's' | 'r' => {
        sign = ""
        zero = false
        let raw = if kind == 'r' {
          let repr = TextBuffer::new(state.options.max_output_size)
          repr.serialize(arg, false, None, 1)
          repr.out.to_string()
        } else {
          render_text(arg, false, state.options.max_output_size)
        }
        let converted = if value is SafeStr(_) && !(arg is SafeStr(_)) {
          render_text(StrValue(raw), true, state.options.max_output_size)
        } else {
          raw
        }
        if precision is Some(n) && converted.offset_of_nth_char(n) is Some(stop) {
          converted[:stop].to_owned()
        } else {
          converted
        }
      }
      'd' | 'i' | 'u' | 'o' | 'x' | 'X' => {
        let n = match arg {
          IntValue(v) => v.to_int64()
          BoolValue(flag) => if flag { 1L } else { 0L }
          DoubleValue(v) if kind is ('d' | 'i' | 'u') &&
            v.abs() < 9.223372036854776e18 => v.trunc().to_int64()
          _ => raise RenderError("Expected integer format argument")
        }
        if n < 0 {
          sign = "-"
        }
        let radix = match kind {
          'x' | 'X' => 16
          'o' => 8
          _ => 10
        }
        let body = (if n < 0 { -n } else { n }).to_string(radix~)
        if alternate && radix != 10 {
          sign += if kind == 'o' {
            "0o"
          } else if kind == 'X' {
            "0X"
          } else {
            "0x"
          }
        }
        let zeros = (precision.unwrap_or(0) - body.length()).max(0)
        "0".repeat(zeros) + (if kind == 'X' { body.to_upper() } else { body })
      }
      'f' | 'F' => {
        guard arg.as_string() is None && numeric_input(arg) is Some(n) else {
          raise RenderError("Expected numeric format argument")
        }
        if n.reinterpret_as_uint64() >> 63 != 0UL {
          sign = "-"
        }
        let p = precision.unwrap_or(6)
        let body = fixed_decimal(n.abs(), p, alternate)
        if kind == 'F' {
          body.to_upper()
        } else {
          body
        }
      }
      _ => raise RenderError("Unsupported format conversion")
    }
    let padding = (width - sign.length() - text.char_length()).max(0)
    if !left && !zero {
      buf.add(" ".repeat(padding))
    }
    buf.add(sign)
    if !left && zero {
      buf.add("0".repeat(padding))
    }
    buf.add(text)
    if left {
      buf.add(" ".repeat(padding))
    }
    i += 1
  }
  if next != args.length() {
    raise RenderError("Too many format arguments")
  }
  let text = buf.out.to_string()
  if value is SafeStr(_) {
    SafeStr(text)
  } else {
    StrValue(text)
  }
}

///|
/// Format a non-negative double exactly. Multiplying by 10^p in floating
/// point can introduce a false tie. Scale the significand by 5^p instead,
/// then round the remaining binary fraction to nearest, ties to even.
fn fixed_decimal(
  number : Double,
  precision : Int32,
  alternate : Bool,
) -> String {
  if !number.is_finite() {
    return if number.is_nan() { "nan" } else { "inf" }
  }
  // The smallest subnormal is 2^-1074. Later digits are necessarily zero.
  let p = precision.min(1074)
  let bits = number.reinterpret_as_uint64()
  let exponent = (bits >> 52).to_int()
  let fraction = bits & 0x000fffffffffffffUL
  let mantissa = if exponent == 0 { fraction } else { fraction | (1UL << 52) }
  let power = exponent.max(1) - 1023 - 52 + p
  let scaled = @bigint.BigInt::from_uint64(mantissa) *
    5N.pow(@bigint.BigInt::from_int(p))
  let whole = if power >= 0 {
    scaled << power
  } else {
    let q = scaled >> -power
    let remainder = scaled - (q << -power)
    let halfway = 1N << (-power - 1)
    if remainder > halfway || (remainder == halfway && (q & 1N) == 1N) {
      q + 1N
    } else {
      q
    }
  }
  let digits = whole.to_string()
  if p == 0 {
    return digits + (if alternate { "." } else { "" })
  }
  let cut = digits.length() - p
  let body = if cut > 0 {
    digits[:cut].to_owned() + "." + digits[cut:].to_owned()
  } else {
    "0." + "0".repeat(-cut) + digits
  }
  body + "0".repeat(precision - p)
}
