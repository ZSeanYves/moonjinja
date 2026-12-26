///|
fn numeric_input(v : Value) -> Double? {
  match v {
    DoubleValue(n) => Some(n)
    ObjectValue(Wide(n)) => Some(n.to_double())
    ObjectValue(Decimal(v)) =>
      if v.is_signaling() {
        None
      } else {
        Some(v.to_double())
      }
    IntValue(n) => Some(n.to_double())
    BoolValue(b) => Some(if b { 1.0 } else { 0.0 })
    StrValue(text) | SafeStr(text) => {
      let n = @string.parse_double(text.trim()) catch { _ => return None }
      Some(n)
    }
    _ => None
  }
}

///|
fn builtin_int(v : Value, args : Array[Value]) -> Value raise JinjaError {
  if v is (IntValue(_) | ObjectValue(Wide(_))) {
    return v
  }
  if v is ObjectValue(Decimal(q)) {
    if q.is_nan() {
      return args[0]
    }
    return integer(decimal_truncate(q))
  }
  if v.as_string() is Some(text) {
    guard args[1] is IntValue(radix) else {
      raise RenderError("Expected integer base argument")
    }
    if radix == 0 || (radix >= 2 && radix <= 36) {
      let s = text.trim()
      let prefix = s.trim_start(chars="+-").to_owned().to_lower()
      let detected = match prefix[:prefix.length().min(2)].to_owned() {
        "0b" => 2
        "0o" => 8
        "0x" => 16
        _ => 0
      }
      if detected != 0 && (radix == 0 || detected == radix) {
        let sign = if s.has_prefix("-") { "-" } else { "" }
        let digits = sign + prefix[2:].to_owned()
        if parse_whole(digits[:], detected) is Some(n) {
          return n
        }
      }
      if parse_whole(s, radix) is Some(n) {
        return n
      }
    }
  }
  // Jinja retries as a decimal float, even when an explicit base was given.
  match numeric_input(v) {
    Some(n) if n.is_finite() =>
      integer(decimal_truncate(@decimal.Decimal::from_double(n)))
    _ => args[0]
  }
}

///|
fn round_decimal(n : Double, precision : Int32, mode : String) -> Double {
  if precision > 308 {
    return n
  }
  if precision < -308 {
    return 0.0
  }
  let divide = precision < 0 && mode == "common"
  let scale = @math.pow(
    10.0,
    if divide {
      -precision.to_double()
    } else {
      precision.to_double()
    },
  )
  let scaled = if divide { n / scale } else { n * scale }
  if !scaled.is_finite() {
    return n
  }
  let rounded = match mode {
    "ceil" => scaled.ceil()
    "floor" => scaled.floor()
    _ => {
      let lower = scaled.floor()
      let fraction = scaled - lower
      // Scaling can manufacture a tie, e.g. 2.675 * 100 rounds to 267.5.
      // Recover the sign of the residual before applying ties-to-even.
      if fraction == 0.5 {
        let residual = if divide {
          (-scaled).fma(scale, n)
        } else {
          n.fma(scale, -scaled)
        }
        if residual < 0.0 ||
          (residual == 0.0 && (lower / 2.0).trunc() == lower / 2.0) {
          lower
        } else {
          lower + 1.0
        }
      } else if fraction < 0.5 {
        lower
      } else {
        lower + 1.0
      }
    }
  }
  if rounded == 0.0 && n < 0.0 {
    return -0.0
  }
  if divide {
    rounded * scale
  } else {
    rounded / scale
  }
}

///|
fn filesize(n : Double, binary : Bool) -> String raise JinjaError {
  if !n.is_finite() {
    raise RenderError("Invalid filesizeformat argument")
  }
  if n == 1.0 {
    return "1 Byte"
  }
  let base = if binary { 1024.0 } else { 1000.0 }
  if n < base {
    return n.trunc().to_string() + " Bytes"
  }
  let units = if binary {
    ["KiB", "MiB", "GiB", "TiB", "PiB", "EiB", "ZiB", "YiB"]
  } else {
    ["kB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB"]
  }
  let mut size = n / base
  let mut index = 0
  while size >= base && index < units.length() - 1 {
    size = size / base
    index += 1
  }
  let fixed = round_decimal(size, 1, "common").to_string()
  fixed + (if fixed.contains(".") { "" } else { ".0" }) + " " + units[index]
}

///|
fn Environment::install_numeric_filters(self : Environment) -> Unit {
  self.builtin("int", [("default", IntValue(0)), ("base", IntValue(10))], (
    _,
    v,
    args,
  ) => builtin_int(v, args))
  self.builtin("float", [("default", DoubleValue(0.0))], (_, v, args) => {
    match numeric_input(v) {
      Some(n) => DoubleValue(n)
      None => args[0]
    }
  })
  self.builtin(
    "round",
    [("precision", IntValue(0)), ("method", StrValue("common"))],
    (state, v, args) => {
      guard args[0] is IntValue(precision) &&
        args[1].as_string() is Some("common" | "ceil" | "floor" as mode) &&
        v.as_string() is None else {
        raise RenderError("Invalid round argument")
      }
      if v is ObjectValue(Decimal(q)) {
        if mode == "common" {
          if precision < -MAX_DECIMAL_EXPONENT ||
            precision > MAX_DECIMAL_EXPONENT + MAX_DECIMAL_PRECISION - 1 {
            state.decimal.signal(InvalidOperation)
            return ObjectValue(Decimal(@decimal.Decimal::nan()))
          }
          let quantum = @decimal.Decimal::unsafe_finite(1N, -precision)
          return state.decimal.result(q.quantize(quantum, state.decimal.math))
        }
        if precision < 0 {
          raise RenderError("TypeError: cannot multiply Decimal by float")
        }
        if precision > MAX_DECIMAL_PRECISION {
          raise RenderError("Decimal size limit exceeded")
        }
        let scale = pow10(precision)
        let product = state.decimal.result(
          q.multiply(@decimal.Decimal::from_bigint(scale), state.decimal.math),
        )
        let rounding : @decimal.Rounding = if mode == "ceil" {
          Ceiling
        } else {
          Floor
        }
        let (rounded, _) = require_decimal(product).to_integral_value(
          @decimal.Context::new(rounding~),
        )
        return integer_division(decimal_truncate(rounded), scale)
      }
      guard numeric_input(v) is Some(n) else {
        raise RenderError("Invalid round argument")
      }
      if mode == "common" {
        if v.as_bigint() is Some(units) {
          if precision >= 0 {
            return v
          }
          if precision < -MAX_INTEGER_BITS {
            return IntValue(0)
          }
          let q = @decimal.Decimal::from_bigint(units)
          return integer(rounded_coefficient(q, precision) * pow10(-precision))
        }
      }
      DoubleValue(round_decimal(n, precision, mode))
    },
  )
  self.builtin("filesizeformat", [("binary", BoolValue(false))], (_, v, args) => {
    guard numeric_input(v) is Some(n) else {
      raise RenderError("Invalid filesizeformat argument")
    }
    StrValue(filesize(n, is_truthy(args[0])))
  })
}
