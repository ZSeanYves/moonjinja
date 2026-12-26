///|
// Attribute lookup and argument binding share the same whitelist. Exposing an
// arbitrary member of the host decimal library would bypass the render limits.
let decimal_methods : Map[String, Array[(String, Value)]] = {
  let methods : Map[String, Array[(String, Value)]] = Map([])
  for
    name in [
      "adjusted", "as_integer_ratio", "as_tuple", "canonical", "conjugate", "copy_abs",
      "copy_negate", "is_canonical", "is_finite", "is_infinite", "is_nan", "is_qnan",
      "is_signed", "is_snan", "is_zero", "radix",
    ] {
    methods[name] = []
  }
  for
    name in [
      "exp", "is_normal", "is_subnormal", "ln", "log10", "logb", "logical_invert",
      "next_minus", "next_plus", "normalize", "number_class", "sqrt", "to_eng_string",
    ] {
    methods[name] = [("context", Null)]
  }
  for
    name in [
      "compare", "compare_signal", "compare_total", "compare_total_mag", "copy_sign",
      "logical_and", "logical_or", "logical_xor", "max", "max_mag", "min", "min_mag",
      "next_toward", "remainder_near", "rotate", "same_quantum", "scaleb", "shift",
    ] {
    methods[name] = [("other", Undefined), ("context", Null)]
  }
  for name in ["to_integral", "to_integral_exact", "to_integral_value"] {
    methods[name] = [("rounding", Null), ("context", Null)]
  }
  methods["quantize"] = [
    ("exp", Undefined),
    ("rounding", Null),
    ("context", Null),
  ]
  methods["fma"] = [
    ("other", Undefined),
    ("third", Undefined),
    ("context", Null),
  ]
  methods["from_float"] = [("f", Undefined)]
  methods["from_number"] = [("number", Undefined)]
  methods
}

///|
fn decimal_args(
  name : String,
  params : Array[(String, Value)],
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Array[Value] raise JinjaError {
  let values = bind_options(name, params, args, kwargs) catch {
    RenderError(msg) => raise RenderError("TypeError: " + msg)
    e => raise e
  }
  if params.last() is Some(("context", _)) &&
    !(values.last() is Some(Null | ObjectValue(DecimalContext(_)))) {
    raise RenderError("TypeError: expected a decimal context")
  }
  values
}

///|
fn decimal_rounding(
  value : Value,
  default_mode : @decimal.Rounding,
) -> @decimal.Rounding raise JinjaError {
  if value is Null {
    return default_mode
  }
  guard value.as_string() is Some(s) && decimal_roundings.get(s) is Some(mode) else {
    raise RenderError("TypeError: invalid decimal rounding mode")
  }
  mode
}

///|
fn decimal_method(
  default_context : DecimalRuntime,
  x : @decimal.Decimal,
  name : String,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  if name is ("from_float" | "from_number") {
    return decimal_from_number(default_context, name, args, kwargs)
  }
  let params = decimal_methods[name]
  let a = decimal_args(name, params, args, kwargs)
  let runtime = if params.last() is Some(("context", _)) &&
    a.last() is Some(ObjectValue(DecimalContext(c))) {
    c
  } else {
    default_context
  }
  let ctx = runtime.math
  fn other() -> @decimal.Decimal raise JinjaError {
    require_decimal(a[0])
  }
  let result = match name {
    "is_canonical" => return BoolValue(x.is_canonical())
    "is_finite" => return BoolValue(x.is_finite())
    "is_infinite" => return BoolValue(x.is_infinite())
    "is_nan" => return BoolValue(x.is_nan())
    "is_qnan" => return BoolValue(x.class is QNaN)
    "is_snan" => return BoolValue(x.is_signaling())
    "is_signed" => return BoolValue(x.negative)
    "is_zero" => return BoolValue(x.is_zero())
    "is_normal" => return BoolValue(x.is_normal(ctx))
    "is_subnormal" => return BoolValue(x.is_subnormal(ctx))
    "number_class" => return StrValue(x.number_class(ctx))
    "adjusted" =>
      return IntValue(if x.is_finite() { decimal_adjusted(x) } else { 0 })
    "radix" => return ObjectValue(Decimal(@decimal.Decimal::from_int(10)))
    "as_integer_ratio" => return decimal_ratio(x)
    "as_tuple" => return decimal_tuple(x)
    "to_eng_string" => return StrValue(runtime.text(x.to_eng_string()))
    "canonical" | "conjugate" => return ObjectValue(Decimal(x))
    "copy_abs" => return ObjectValue(Decimal(x.copy_abs()))
    "copy_negate" => return ObjectValue(Decimal(x.copy_negate()))
    "copy_sign" => return ObjectValue(Decimal(x.copy_sign(other())))
    "compare_total" => return ObjectValue(Decimal(x.compare_total(other())))
    "compare_total_mag" =>
      return ObjectValue(Decimal(x.compare_total_magnitude(other())))
    "same_quantum" => return BoolValue(!x.same_quantum(other()).is_zero())
    "compare" => x.compare(other(), ctx)
    "compare_signal" => x.compare_signal(other(), ctx)
    "quantize" | "to_integral" | "to_integral_exact" | "to_integral_value" => {
      let rounding = decimal_rounding(a[a.length() - 2], ctx.rounding)
      let c = @decimal.Context::new(
        precision=ctx.precision,
        rounding~,
        e_min=ctx.e_min,
        e_max=ctx.e_max,
        clamp=ctx.clamp,
      )
      match name {
        "quantize" => x.quantize(other(), c)
        "to_integral_exact" => x.to_integral_exact(c)
        _ => x.to_integral_value(c)
      }
    }
    "normalize" => x.reduce(ctx)
    "max" => x.max(other(), ctx)
    "min" => x.min(other(), ctx)
    "max_mag" => x.max_magnitude(other(), ctx)
    "min_mag" => x.min_magnitude(other(), ctx)
    "scaleb" => x.scaleb(other(), ctx)
    "exp" => x.exp(ctx)
    "ln" => x.ln(ctx)
    "log10" => x.log10(ctx)
    "sqrt" => x.sqrt(ctx)
    "logb" => {
      if x.is_zero() {
        runtime.signal(DivisionByZero)
        return ObjectValue(Decimal(@decimal.Decimal::neg_infinity()))
      }
      if x.is_infinite() {
        return ObjectValue(Decimal(@decimal.Decimal::infinity()))
      }
      if x.is_nan() {
        x.plus(ctx)
      } else {
        @decimal.Decimal::from_int(decimal_adjusted(x)).plus(ctx)
      }
    }
    "logical_and" => x.logical_and(other(), ctx)
    "logical_or" => x.logical_or(other(), ctx)
    "logical_xor" => x.logical_xor(other(), ctx)
    "logical_invert" => x.logical_invert(ctx)
    "rotate" => x.rotate(other(), ctx)
    "shift" => x.shift(other(), ctx)
    "fma" => x.fma(other(), require_decimal(a[1]), ctx)
    "next_toward" => x.next_toward(other(), ctx)
    "next_minus" => x.next_minus(ctx)
    "next_plus" => x.next_plus(ctx)
    "remainder_near" => decimal_remainder_near(x, other(), ctx)
    _ => raise RenderError("Unknown Decimal method: " + name)
  }
  runtime.result(result)
}

///|
fn decimal_adjusted(n : @decimal.Decimal) -> Int32 {
  n.exponent + n.coefficient.to_string().length() - 1
}

///|
// Choose the nearest quotient, breaking exact ties by parity. Ordinary
// remainder uses truncation, which differs even for positive operands.
fn decimal_remainder_near(
  x : @decimal.Decimal,
  y : @decimal.Decimal,
  ctx : @decimal.Context,
) -> (@decimal.Decimal, @decimal.Flags) {
  if !x.is_finite() ||
    !y.is_finite() ||
    y.is_zero() ||
    x.is_zero() ||
    decimal_adjusted(x) < decimal_adjusted(y) - 1 {
    return decimal_remainder(x, y, ctx)
  }
  let exponent = x.exponent.min(y.exponent)
  if decimal_adjusted(x) - decimal_adjusted(y) > ctx.precision {
    return invalid_decimal()
  }
  let a = x.coefficient * pow10(x.exponent - exponent)
  let b = y.coefficient * pow10(y.exponent - exponent)
  let q = rounded_ratio(a, b)
  if q.to_string().length() > ctx.precision {
    return invalid_decimal()
  }
  let r = a - q * b
  @decimal.Decimal::unsafe_finite(
    r.abs(),
    exponent,
    negative=x.negative != (r < 0N),
  ).finalize(ctx)
}

///|
fn invalid_decimal() -> (@decimal.Decimal, @decimal.Flags) {
  let flags = @decimal.Flags::new()
  flags.invalid_operation = true
  (@decimal.Decimal::nan(), flags)
}

///|
fn decimal_ratio(x : @decimal.Decimal) -> Value raise JinjaError {
  if !x.is_finite() || x.exponent >= 0 || x.is_zero() {
    return ObjectValue(
      Tuple([integer(decimal_truncate(x)), IntValue(1)], Plain),
    )
  }
  guard x.exponent >= -MAX_INTEGER_BITS else {
    raise RenderError("Integer size limit exceeded")
  }
  let mut numerator = x.coefficient
  let mut denominator = pow10(-x.exponent)
  let mut a = numerator
  let mut b = denominator
  while b != 0N {
    let r = a % b
    a = b
    b = r
  }
  numerator = numerator / a
  denominator = denominator / a
  ObjectValue(
    Tuple(
      [
        integer(if x.negative { -numerator } else { numerator }),
        integer(denominator),
      ],
      Plain,
    ),
  )
}

///|
fn decimal_tuple(x : @decimal.Decimal) -> Value {
  let sign : Value = IntValue(if x.negative { 1 } else { 0 })
  let exponent : Value = match x.class {
    Finite => IntValue(x.exponent)
    Infinity => StrValue("F")
    QNaN => StrValue("n")
    SNaN => StrValue("N")
  }
  let raw = if x.is_nan() && x.coefficient == 0N {
    ""
  } else {
    x.coefficient.to_string()
  }
  let digits : Value = ObjectValue(
    Tuple(
      raw.iter().map(c => Value::IntValue(c.to_int() - 48)).to_array(),
      Plain,
    ),
  )
  ObjectValue(Tuple([sign, digits, exponent], DecimalTuple))
}

///|
fn decimal_from_number(
  runtime : DecimalRuntime,
  name : String,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  guard args is [v] &&
    kwargs.is_empty() &&
    !(v is ObjectValue(Decimal(_)) && name == "from_float") else {
    raise RenderError("TypeError: expected one numeric positional argument")
  }
  if name == "from_number" && v is DoubleValue(_) {
    runtime.signal(FloatOperation)
  }
  decimal_constructor(runtime, v, explicit_float=true)
}

///|
fn decimal_from_tuple(items : Array[Value]) -> Value raise JinjaError {
  guard items
    is [raw_sign, ListValue(digits) | ObjectValue(Tuple(digits, _)), exponent] &&
    decimal_int(raw_sign) is IntValue(0 | 1 as sign) else {
    raise RenderError("ValueError: invalid Decimal tuple")
  }
  if digits.length() > MAX_INTEGER_BITS {
    raise RenderError("Decimal size limit exceeded")
  }
  let number = StringBuilder()
  for digit in digits {
    guard decimal_int(digit) is IntValue(d) && d >= 0 && d <= 9 else {
      raise RenderError("ValueError: expected decimal digits")
    }
    number.write_char((48 + d).unsafe_to_char())
  }
  let coefficient = number.to_string()
  let body = match decimal_int(exponent) {
    IntValue(e) =>
      (if coefficient == "" { "0" } else { coefficient }) + "E" + e.to_string()
    StrValue("F") => "Infinity"
    StrValue("n") => "NaN" + coefficient
    StrValue("N") => "sNaN" + coefficient
    _ => raise RenderError("ValueError: invalid Decimal exponent")
  }
  Value::decimal((if sign == 1 { "-" } else { "" }) + body)
}
