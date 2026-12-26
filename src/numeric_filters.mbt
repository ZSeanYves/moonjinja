///|
fn numeric_input(v : Value) -> Double? {
  match v {
    DoubleValue(n) => Some(n)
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
  if v.as_string() is Some(text) {
    guard args[1] is IntValue(radix) else {
      raise RenderError("Expected integer base argument")
    }
    if radix == 0 || (radix >= 2 && radix <= 36) {
      let s = text.trim()
      let prefix = s.trim_start(chars="+-").to_owned().to_lower()
      let prefixed = (radix == 2 && prefix.has_prefix("0b")) ||
        (radix == 8 && prefix.has_prefix("0o")) ||
        (radix == 16 && prefix.has_prefix("0x"))
      try @string.parse_int64(s, radix=if prefixed { 0 } else { radix }) catch {
        _ => ()
      } noraise {
        n => return number_value(n.to_double())
      }
    }
  }
  // Jinja retries as a decimal float, even when an explicit base was given.
  match numeric_input(v) {
    Some(n) if n.is_finite() => number_value(n.trunc())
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
    (_, v, args) => {
      guard args[0] is IntValue(precision) &&
        args[1].as_string() is Some("common" | "ceil" | "floor" as mode) &&
        v.as_string() is None &&
        numeric_input(v) is Some(n) else {
        raise RenderError("Invalid round argument")
      }
      if mode == "common" && v is IntValue(_) && precision >= 0 {
        return v
      }
      let result = round_decimal(n, precision, mode)
      if mode == "common" && v is IntValue(_) {
        number_value(result)
      } else {
        DoubleValue(result)
      }
    },
  )
  self.builtin("filesizeformat", [("binary", BoolValue(false))], (_, v, args) => {
    guard numeric_input(v) is Some(n) else {
      raise RenderError("Invalid filesizeformat argument")
    }
    StrValue(filesize(n, is_truthy(args[0])))
  })
}
