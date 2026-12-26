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
          BoolValue(flag) => if flag { 1N } else { 0N }
          DoubleValue(v) if kind is ('d' | 'i' | 'u') && v.is_finite() =>
            decimal_truncate(@decimal.Decimal::from_double(v))
          ObjectValue(Decimal(v)) if kind is ('d' | 'i' | 'u') =>
            decimal_truncate(v)
          _ if arg.as_bigint() is Some(n) => n
          _ => raise RenderError("Expected integer format argument")
        }
        if n < 0N {
          sign = "-"
        }
        let radix = match kind {
          'x' | 'X' => 16
          'o' => 8
          _ => 10
        }
        let body = n.abs().to_string(radix~)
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
      'f' | 'F' | 'e' | 'E' | 'g' | 'G' => {
        guard arg.as_string() is None && numeric_input(arg) is Some(n) else {
          raise RenderError("Expected numeric format argument")
        }
        if !n.is_nan() && n.reinterpret_as_uint64() >> 63 != 0UL {
          sign = "-"
        }
        let p = precision.unwrap_or(6)
        let body = if !n.is_finite() || kind is ('f' | 'F') {
          fixed_decimal(n.abs(), p, alternate)
        } else {
          scientific_decimal(n.abs(), p, alternate, kind is ('g' | 'G'))
        }
        if kind is ('F' | 'G' | 'E') {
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
fn exponent_text(e : Int32) -> String {
  (if e < 0 { "e-" } else { "e+" }) +
  (if e.abs() < 10 { "0" } else { "" }) +
  e.abs().to_string()
}

// Render significant digits with the decimal point after 'point' digits.

///|
fn point_text(digits : String, point : Int32, alternate : Bool) -> String {
  if point <= 0 {
    return "0." + "0".repeat(-point) + digits
  }
  if point >= digits.length() {
    return digits +
      "0".repeat(point - digits.length()) +
      (if alternate { "." } else { "" })
  }
  digits[:point].to_owned() + "." + digits[point:].to_owned()
}

///|
fn float_text(n : Double) -> String {
  if n.is_nan() {
    return "nan"
  }
  let sign = if n.reinterpret_as_uint64() >> 63 != 0UL { "-" } else { "" }
  if !n.is_finite() {
    return sign + "inf"
  }
  if n == 0.0 {
    return sign + "0.0"
  }
  let raw = n.abs().to_string()
  if n.abs() >= 0.0001 && n.abs() < 1.0e16 && !raw.contains("e") {
    return sign + raw + (if raw.contains(".") { "" } else { ".0" })
  }
  let (body, exp) = match raw.split_once("e") {
    Some((mantissa, e)) =>
      (mantissa.to_owned(), @string.parse_int(e) catch { _ => 0 })
    None => (raw, 0)
  }
  let point = body.find(".").unwrap_or(body.length())
  let full = body.replace_all(old=".", new="")
  let trimmed = full.trim_start(chars="0")
  let e = exp + point - 1 - (full.length() - trimmed.length())
  let digits = trimmed.trim_end(chars="0").to_owned()
  if e < -4 || e >= 16 {
    return sign + point_text(digits, 1, false) + exponent_text(e)
  }
  sign +
  point_text(digits, e + 1, false) +
  (if e >= digits.length() - 1 { ".0" } else { "" })
}

// Round the exact binary value once before choosing the exponent for %g.

///|
fn scientific_decimal(
  n : Double,
  p : Int32,
  alternate : Bool,
  general : Bool,
) -> String {
  let f = @decimal.Decimal::from_double(n)
  let precision = if general { p.max(1) } else { p + 1 }
  let mut e = if n == 0.0 {
    0
  } else {
    f.coefficient.to_string().length() - 1 + f.exponent
  }
  let used = precision.min(1075)
  let mut raw = rounded_coefficient(f, used - 1 - e).to_string()
  if raw.length() > used {
    e += 1
    raw = raw[:used].to_owned()
  }
  let digits = if general && !alternate {
    if n == 0.0 {
      "0"
    } else {
      raw.trim_end(chars="0").to_owned()
    }
  } else {
    raw + "0".repeat(precision - raw.length())
  }
  if general && e >= -4 && e < precision {
    point_text(digits, e + 1, alternate)
  } else {
    point_text(digits, 1, alternate) + exponent_text(e)
  }
}

///|
fn fixed_decimal(
  number : Double,
  precision : Int32,
  alternate : Bool,
) -> String {
  if !number.is_finite() {
    return if number.is_nan() { "nan" } else { "inf" }
  }
  let p = precision.min(1074)
  let digits = rounded_coefficient(@decimal.Decimal::from_double(number), p).to_string()
  point_text(digits, digits.length() - p, alternate) + "0".repeat(precision - p)
}
