///|
/// Signals raised during Decimal operations. Pass an array as decimal_flags
/// to render_json or render_json_to to collect sticky signals, even on errors.
#derive(Eq, Debug)
pub(all) enum DecimalSignal {
  InvalidOperation
  DivisionByZero
  Overflow
  Underflow
  Subnormal
  Inexact
  Rounded
  Clamped
  FloatOperation
}

///|
let python_decimal_context : @decimal.Context = @decimal.Context::new(
  precision=28,
  e_min=-999999,
  e_max=999999,
)

///|
let default_decimal_traps : Array[DecimalSignal] = [
  InvalidOperation,
  DivisionByZero,
  Overflow,
]

///|
const MAX_DECIMAL_PRECISION = 1024

///|
const MAX_DECIMAL_EXPONENT = 999999

///|
/// Set the arithmetic context for each render. Decimal construction from text
/// remains exact. By default only invalid operations, division by zero and
/// overflow are trapped. An empty traps array enables non-trapping results.
///
/// Example: RenderOptions::default().with_decimal_context(precision=6, rounding=HalfUp)
pub fn RenderOptions::with_decimal_context(
  self : RenderOptions,
  precision~ : Int32 = python_decimal_context.precision,
  rounding~ : @decimal.Rounding = python_decimal_context.rounding,
  emin~ : Int32 = python_decimal_context.e_min,
  emax~ : Int32 = python_decimal_context.e_max,
  clamp~ : Bool = false,
  traps~ : Array[DecimalSignal] = default_decimal_traps,
) -> RenderOptions raise JinjaError {
  guard precision >= 1 &&
    precision <= MAX_DECIMAL_PRECISION &&
    emin >= -MAX_DECIMAL_EXPONENT &&
    emin <= 0 &&
    emax >= 0 &&
    emax <= MAX_DECIMAL_EXPONENT else {
    raise RenderError("ValueError: invalid decimal context bounds")
  }
  let decimal = @decimal.Context::new(
    precision~,
    rounding~,
    e_min=emin,
    e_max=emax,
    clamp~,
  )
  { ..self, decimal, decimal_traps: traps.copy(), }
}

///|
priv struct DecimalRuntime {
  math : @decimal.Context
  flags : Array[DecimalSignal]
  traps : Array[DecimalSignal]
  capitals : Bool
}

///|
fn DecimalRuntime::copy(self : DecimalRuntime) -> DecimalRuntime {
  { ..self, flags: self.flags.copy(), traps: self.traps.copy(), }
}

///|
let decimal_signals : Map[String, DecimalSignal] = {
  "InvalidOperation": InvalidOperation,
  "DivisionByZero": DivisionByZero,
  "Overflow": Overflow,
  "Underflow": Underflow,
  "Subnormal": Subnormal,
  "Inexact": Inexact,
  "Rounded": Rounded,
  "Clamped": Clamped,
  "FloatOperation": FloatOperation,
}

///|
fn DecimalRuntime::record_signal(
  self : DecimalRuntime,
  signal : DecimalSignal,
) -> Unit {
  if !self.flags.contains(signal) {
    self.flags.push(signal)
  }
}

///|
fn DecimalRuntime::signal(
  self : DecimalRuntime,
  signal : DecimalSignal,
  trap~ : Bool = true,
) -> Unit raise JinjaError {
  self.record_signal(signal)
  if trap && self.traps.contains(signal) {
    for name, kind in decimal_signals {
      if signal == kind {
        raise RenderError(name + ": Decimal operation")
      }
    }
  }
}

///|
// Python folds General Decimal Arithmetic's more specific invalid conditions
// into InvalidOperation. Record all signals before applying the first trap.
fn DecimalRuntime::apply_flags(
  self : DecimalRuntime,
  f : @decimal.Flags,
) -> Unit raise JinjaError {
  let mut trapped = None
  fn note(signal : DecimalSignal, raised : Bool) -> Unit {
    if raised {
      self.record_signal(signal)
      if trapped is None && self.traps.contains(signal) {
        trapped = Some(signal)
      }
    }
  }
  note(
    InvalidOperation,
    f.invalid_operation ||
    f.division_undefined ||
    f.division_impossible ||
    f.conversion_syntax ||
    f.invalid_context ||
    f.insufficient_storage,
  )
  note(DivisionByZero, f.division_by_zero)
  note(Overflow, f.overflow)
  note(Underflow, f.underflow)
  note(Subnormal, f.subnormal)
  note(Inexact, f.inexact)
  note(Rounded, f.rounded)
  note(Clamped, f.clamped)
  if trapped is Some(signal) {
    self.signal(signal)
  }
}

///|
fn DecimalRuntime::result(
  self : DecimalRuntime,
  result : (@decimal.Decimal, @decimal.Flags),
) -> Value raise JinjaError {
  let (n, f) = result
  self.apply_flags(f)
  self.arithmetic_value(n)
}

///|
// Python reserves one digit for clamped NaNs. Context.create_decimal
// rejects longer payloads, while arithmetic keeps the low digits.
fn DecimalRuntime::payload_limit(self : DecimalRuntime) -> Int32 {
  self.math.precision - (if self.math.clamp { 1 } else { 0 })
}

///|
fn DecimalRuntime::excess_payload(
  self : DecimalRuntime,
  n : @decimal.Decimal,
) -> Bool {
  n.is_nan() &&
  n.coefficient != 0N &&
  n.coefficient.to_string().length() > self.payload_limit()
}

///|
fn DecimalRuntime::arithmetic_value(
  self : DecimalRuntime,
  n : @decimal.Decimal,
) -> Value raise JinjaError {
  if self.excess_payload(n) {
    return Value::from_decimal(
      @decimal.Decimal::nan(
        payload=n.coefficient % pow10(self.payload_limit()),
        negative=n.negative,
      ),
    )
  }
  Value::from_decimal(n)
}

///|
/// Wrap an existing decimal without converting through JSON or a binary float.
pub fn Value::from_decimal(n : @decimal.Decimal) -> Value raise JinjaError {
  if n.coefficient.bit_length() > MAX_INTEGER_BITS ||
    n.exponent > MAX_DECIMAL_EXPONENT ||
    n.exponent < -MAX_DECIMAL_EXPONENT - MAX_DECIMAL_PRECISION + 1 {
    raise RenderError("Decimal size limit exceeded")
  }
  ObjectValue(Decimal(n))
}

///|
/// Read a typed decimal from an extension argument.
pub fn Value::as_decimal(self : Value) -> @decimal.Decimal? {
  if self is ObjectValue(Decimal(n)) {
    Some(n)
  } else {
    None
  }
}

///|
fn parse_decimal(text : String) -> @decimal.Decimal? raise JinjaError {
  if text.length() > MAX_INTEGER_BITS + 2 {
    raise RenderError("Decimal size limit exceeded")
  }
  let out = StringBuilder()
  for c in text.trim() {
    if c == '_' {
      continue
    }
    if c.to_int() > 127 && @ucd.general_category(c) is Nd {
      // Unicode decimal digits occur in contiguous runs of ten.
      let mut first = c.to_int()
      while (first - 1).to_char() is Some(prev) &&
            @ucd.general_category(prev) is Nd {
        first -= 1
      }
      out.write_char((48 + (c.to_int() - first) % 10).unsafe_to_char())
    } else {
      out.write_char(c)
    }
  }
  let s = out.to_string()
  let n = @decimal.Decimal::parse(s) catch { _ => return None }
  Some(n)
}

///|
/// Construct a Decimal exactly, preserving signed zero, significant trailing
/// zeros, exponents and special values. For example, Value::decimal("1.20E-7").
pub fn Value::decimal(text : String) -> Value raise JinjaError {
  guard parse_decimal(text) is Some(n) else {
    raise RenderError("InvalidOperation: invalid decimal")
  }
  Value::from_decimal(n)
}

///|
let decimal_roundings : Map[String, @decimal.Rounding] = {
  "ROUND_HALF_EVEN": HalfEven,
  "ROUND_HALF_DOWN": HalfDown,
  "ROUND_HALF_UP": HalfUp,
  "ROUND_FLOOR": Floor,
  "ROUND_CEILING": Ceiling,
  "ROUND_UP": Up,
  "ROUND_DOWN": Down,
  "ROUND_05UP": ZeroFiveUp,
}

///|
fn rounding_name(rounding : @decimal.Rounding) -> String {
  for name, mode in decimal_roundings {
    if mode == rounding {
      return name
    }
  }
  "ROUND_HALF_EVEN"
}

///|
// Python bool is an int subclass, including in context and tuple inputs.
fn decimal_int(v : Value) -> Value {
  if v is BoolValue(b) {
    IntValue(if b { 1 } else { 0 })
  } else {
    v
  }
}

///|
fn decimal_operand(v : Value) -> @decimal.Decimal? {
  match decimal_int(v) {
    ObjectValue(Decimal(n)) => Some(n)
    IntValue(n) => Some(@decimal.Decimal::from_int(n))
    ObjectValue(Wide(n)) => Some(@decimal.Decimal::from_bigint(n))
    _ => None
  }
}

///|
fn require_decimal(v : Value) -> @decimal.Decimal raise JinjaError {
  guard decimal_operand(v) is Some(n) else {
    raise RenderError("TypeError: expected Decimal or integer")
  }
  n
}

///|
fn decimal_constructor(
  runtime : DecimalRuntime,
  v : Value,
  explicit_float~ : Bool = false,
) -> Value raise JinjaError {
  match v {
    DoubleValue(n) => {
      if !explicit_float {
        runtime.signal(FloatOperation)
      }
      Value::from_decimal(@decimal.Decimal::from_double(n))
    }
    StrValue(text) | SafeStr(text) if !explicit_float =>
      if parse_decimal(text) is Some(n) {
        Value::from_decimal(n)
      } else {
        runtime.signal(InvalidOperation)
        ObjectValue(Decimal(@decimal.Decimal::nan()))
      }
    ListValue(items) | ObjectValue(Tuple(items, _)) if !explicit_float =>
      decimal_from_tuple(items)
    _ => Value::from_decimal(require_decimal(v))
  }
}

///|
/// Opt in to Python's Decimal constructor, getcontext() and ROUND_* names.
/// Templates can also use decimals supplied directly through render_json.
pub fn Environment::add_decimal_globals(self : Environment) -> Unit {
  for key, _ in decimal_roundings {
    self.globals[key] = StrValue(key)
  }
  for key, _ in decimal_signals {
    self.globals[key] = StrValue(key)
  }
  self.functions["Decimal"] = (state, args, kwargs) => {
    let values = decimal_args(
      "Decimal",
      [("value", IntValue(0)), ("context", Null)],
      args,
      kwargs,
    )
    let runtime = if values[1] is ObjectValue(DecimalContext(c)) {
      c
    } else {
      state.decimal
    }
    decimal_constructor(runtime, values[0])
  }
  for name in ["from_float", "from_number"] {
    self.functions["Decimal." + name] = (state, args, kwargs) => {
      decimal_from_number(state.decimal, name, args, kwargs)
    }
  }
  self.functions["getcontext"] = (state, args, kwargs) => {
    ignore(decimal_args("getcontext", [], args, kwargs))
    ObjectValue(DecimalContext(state.decimal))
  }
  self.functions["Context"] = (state, args, kwargs) => {
    new_decimal_context(state.options, args, kwargs)
  }
}

///|
// Avoid expanding large exponents to giant integers before checking the limit.
fn decimal_truncate(n : @decimal.Decimal) -> @bigint.BigInt raise JinjaError {
  if n.is_nan() {
    raise RenderError("ValueError: cannot convert NaN to integer")
  }
  if n.is_infinite() {
    raise RenderError("OverflowError: cannot convert infinity to integer")
  }
  if n.is_zero() || n.exponent < -MAX_INTEGER_BITS {
    return 0N
  }
  if n.exponent > MAX_INTEGER_BITS {
    raise RenderError("Integer size limit exceeded")
  }
  let magnitude = if n.exponent >= 0 {
    n.coefficient * pow10(n.exponent)
  } else {
    n.coefficient / pow10(-n.exponent)
  }
  if magnitude.bit_length() > MAX_INTEGER_BITS {
    raise RenderError("Integer size limit exceeded")
  }
  if n.negative {
    -magnitude
  } else {
    magnitude
  }
}

///|
fn decimal_arithmetic(
  runtime : DecimalRuntime,
  left : Value,
  op : BinOp,
  right : Value,
) -> Value raise JinjaError {
  let x = require_decimal(left)
  let y = require_decimal(right)
  let ctx = runtime.math
  runtime.result(
    match op {
      Add => x.add(y, ctx)
      Sub => x.subtract(y, ctx)
      Mul => x.multiply(y, ctx)
      Div => x.divide(y, ctx)
      FloorDiv => x.divide_int(y, ctx)
      Mod => decimal_remainder(x, y, ctx)
      Pow => decimal_power(x, y, ctx)
      _ => raise RenderError("TypeError: unsupported Decimal operation")
    },
  )
}

///|
// The underlying remainder implementation returns x verbatim for an
// infinite divisor. Python also applies the current context to that result.
fn decimal_remainder(
  x : @decimal.Decimal,
  y : @decimal.Decimal,
  ctx : @decimal.Context,
) -> (@decimal.Decimal, @decimal.Flags) {
  if x.is_finite() && y.is_infinite() {
    x.finalize(ctx)
  } else {
    x.remainder(y, ctx)
  }
}

///|
// The dependency's refinement loop can fail to terminate for exact fractional
// powers such as 4 ** 0.5. Match 64-bit libmpdec's _mpd_qpow_real working
// precision. Even one extra digit can change a directed rounding result.
fn decimal_power(
  x : @decimal.Decimal,
  y : @decimal.Decimal,
  ctx : @decimal.Context,
) -> (@decimal.Decimal, @decimal.Flags) {
  // A larger positive exponent cannot affect parity or the result given
  // our coefficient bit limit. Avoid materializing a million-digit integer.
  let y = if y.is_zero() {
    @decimal.Decimal::zero()
  } else if y.exponent > MAX_INTEGER_BITS {
    @decimal.Decimal::unsafe_finite(1N, MAX_INTEGER_BITS, negative=y.negative)
  } else {
    y
  }
  if !x.is_finite() ||
    x == @decimal.Decimal::one() ||
    x.negative ||
    x.is_zero() ||
    !y.is_finite() ||
    y.exponent >= 0 ||
    y.is_zero() ||
    (
      y.exponent >= -MAX_INTEGER_BITS &&
      y.coefficient % pow10(-y.exponent) == 0N
    ) {
    let (v, flags) = x.power(y, ctx)
    if flags.underflow && !v.is_zero() {
      // libmpdec evaluates integer powers in a half-even working context.
      // If that first rounding reaches zero, directed rounding cannot
      // revive a minimum subnormal during the final rounding.
      let guard_digits = decimal_adjusted(y) + (if y.negative { 4 } else { 3 })
      let work = @decimal.Context::new(
        precision=ctx.precision + guard_digits,
        e_min=ctx.e_min,
        e_max=ctx.e_max,
      )
      let (intermediate, _) = x.power(y, work)
      if intermediate.is_zero() {
        flags.clamped = true
        return (
          @decimal.Decimal::unsafe_finite(
            0N,
            ctx.e_min - ctx.precision + 1,
            negative=v.negative,
          ),
          flags,
        )
      }
    }
    return (v, flags)
  }
  // libmpdec uses 4 + MPD_EXPDIGITS extra digits on 64-bit CPython.
  let work = @decimal.Context::new(
    precision=ctx.precision.max(x.coefficient.to_string().length()) + 23,
    e_min=-MAX_DECIMAL_EXPONENT,
    e_max=MAX_DECIMAL_EXPONENT,
  )
  let (log, _) = x.ln(work)
  let (scaled, _) = log.multiply(y, work)
  let (v, flags) = scaled.exp(work)
  let (result, final_flags) = v.finalize(ctx)
  let combined = flags.combine(final_flags)
  combined.inexact = true
  combined.rounded = true
  (result, combined)
}
