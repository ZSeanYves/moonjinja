///|
fn signal_list(
  v : Value,
  defaults : Array[DecimalSignal],
) -> Array[DecimalSignal] raise JinjaError {
  if v is Null {
    return defaults.copy()
  }
  guard v is ListValue(items) else {
    raise RenderError("TypeError: expected a list of Decimal signals")
  }
  let signals = []
  for item in items {
    guard item.as_string() is Some(name) &&
      decimal_signals.get(name) is Some(signal) else {
      raise RenderError("TypeError: invalid Decimal signal")
    }
    if !signals.contains(signal) {
      signals.push(signal)
    }
  }
  signals
}

///|
fn new_decimal_context(
  options : RenderOptions,
  args : Array[Value],
  kwargs : Map[String, Value],
) -> Value raise JinjaError {
  let values = decimal_args(
    "Context",
    [
      ("prec", Null),
      ("rounding", Null),
      ("Emin", Null),
      ("Emax", Null),
      ("capitals", Null),
      ("clamp", Null),
      ("flags", Null),
      ("traps", Null),
    ],
    args,
    kwargs,
  )
  fn number(i : Int32, fallback : Int32) -> Int32 raise JinjaError {
    match decimal_int(values[i]) {
      Null => fallback
      IntValue(n) => n
      _ => raise RenderError("TypeError: expected an integer context parameter")
    }
  }
  let capitals = number(4, 1)
  let clamp = number(5, 0)
  guard capitals is (0 | 1) && clamp is (0 | 1) else {
    raise RenderError("ValueError: capitals and clamp must be 0 or 1")
  }
  let opts = options.with_decimal_context(
    precision=number(0, python_decimal_context.precision),
    rounding=decimal_rounding(values[1], python_decimal_context.rounding),
    emin=number(2, python_decimal_context.e_min),
    emax=number(3, python_decimal_context.e_max),
    clamp=clamp == 1,
    traps=signal_list(values[7], default_decimal_traps),
  )
  ObjectValue(
    DecimalContext({
      math: opts.decimal,
      traps: opts.decimal_traps,
      flags: signal_list(values[6], []),
      capitals: capitals == 1,
    }),
  )
}

///|
fn DecimalRuntime::text(self : DecimalRuntime, value : String) -> String {
  if self.capitals {
    value
  } else {
    value.replace_all(old="E", new="e")
  }
}

///|
fn DecimalRuntime::attribute(self : DecimalRuntime, name : String) -> Value {
  let c = self.math
  match name {
    "prec" => IntValue(c.precision)
    "rounding" => StrValue(rounding_name(c.rounding))
    "Emin" => IntValue(c.e_min)
    "Emax" => IntValue(c.e_max)
    "clamp" => IntValue(if c.clamp { 1 } else { 0 })
    "capitals" => IntValue(if self.capitals { 1 } else { 0 })
    "flags" | "traps" => {
      let signals = if name == "flags" { self.flags } else { self.traps }
      let fields : Map[String, Value] = Map([])
      for key, signal in decimal_signals {
        fields[key] = BoolValue(signals.contains(signal))
      }
      MapValue(fields)
    }
    "Etiny"
    | "Etop"
    | "clear_flags"
    | "clear_traps"
    | "copy"
    | "create_decimal"
    | "create_decimal_from_float"
    | "to_sci_string"
    | "abs"
    | "plus"
    | "minus"
    | "copy_decimal"
    | "add"
    | "subtract"
    | "multiply"
    | "divide"
    | "divide_int"
    | "remainder"
    | "divmod"
    | "power" => ObjectValue(Method(ObjectValue(DecimalContext(self)), name))
    _ if decimal_methods.contains(name) &&
      !(name
      is ("adjusted"
      | "as_integer_ratio"
      | "as_tuple"
      | "conjugate"
      | "from_float"
      | "from_number")) =>
      ObjectValue(Method(ObjectValue(DecimalContext(self)), name))
    _ => Undefined
  }
}

///|
fn DecimalRuntime::invoke(
  self : DecimalRuntime,
  name : String,
  args : Array[Value],
  kwargs : Map[String, Value],
  sandboxed : Bool,
) -> Value raise JinjaError {
  let ctx = self.math
  if name == "power" {
    let values = decimal_args(
      name,
      [("a", Undefined), ("b", Undefined), ("modulo", Null)],
      args,
      kwargs,
    )
    if values[2] is Null {
      return decimal_arithmetic(self, values[0], Pow, values[1])
    }
    return self.power_modulo(
      require_decimal(values[0]),
      require_decimal(values[1]),
      require_decimal(values[2]),
    )
  }
  if !kwargs.is_empty() {
    raise RenderError("TypeError: expected positional context arguments")
  }
  match (name, args) {
    ("Etiny", []) => return IntValue(ctx.e_min - ctx.precision + 1)
    ("Etop", []) => return IntValue(ctx.e_max - ctx.precision + 1)
    ("radix", []) => return ObjectValue(Decimal(@decimal.Decimal::from_int(10)))
    ("copy", []) => return ObjectValue(DecimalContext(self.copy()))
    ("clear_flags" | "clear_traps", []) => {
      if sandboxed {
        raise RenderError("Cannot mutate decimal context in sandbox mode")
      }
      if name == "clear_flags" {
        self.flags.clear()
      } else {
        self.traps.clear()
      }
      return Null
    }
    ("create_decimal", []) =>
      return ObjectValue(Decimal(@decimal.Decimal::zero()))
    ("create_decimal" | "create_decimal_from_float", [v]) => {
      let n = if name == "create_decimal_from_float" {
        require_decimal(decimal_from_number(self, "from_float", args, kwargs))
      } else {
        if v.as_string() is Some(s) &&
          (s.trim().length() != s.length() || s.contains("_")) {
          return self.result(invalid_decimal())
        }
        require_decimal(decimal_constructor(self, v))
      }
      if !n.is_finite() {
        if self.excess_payload(n) {
          return self.result(invalid_decimal())
        }
        return Value::from_decimal(n)
      }
      return self.result(n.finalize(ctx))
    }
    ("to_sci_string", [v]) =>
      return StrValue(self.text(require_decimal(v).to_sci_string()))
    ("abs", [v]) => return self.result(require_decimal(v).abs(ctx))
    ("plus", [v]) => return self.result(require_decimal(v).plus(ctx))
    ("minus", [v]) => return self.result(require_decimal(v).minus(ctx))
    ("copy_decimal", [v]) => return Value::from_decimal(require_decimal(v))
    ("canonical" | "is_canonical", [v]) if !(v is ObjectValue(Decimal(_))) =>
      raise RenderError("TypeError: expected a Decimal")
    ("divmod", [a, b]) => {
      let x = require_decimal(a)
      let y = require_decimal(b)
      let (q, qflags) = x.divide_int(y, ctx)
      let (r, rflags) = decimal_remainder(x, y, ctx)
      // Both results belong to one operation, including trap priority.
      self.apply_flags(qflags.combine(rflags))
      return ObjectValue(
        Tuple([self.arithmetic_value(q), self.arithmetic_value(r)], Plain),
      )
    }
    (
      "add"
      | "subtract"
      | "multiply"
      | "divide"
      | "divide_int"
      | "remainder",
      [x, y],
    ) => {
      let op : BinOp = match name {
        "add" => Add
        "subtract" => Sub
        "multiply" => Mul
        "divide" => Div
        "divide_int" => FloorDiv
        _ => Mod
      }
      return decimal_arithmetic(self, x, op, y)
    }
    _ => ()
  }
  guard decimal_methods.get(name) is Some(params) &&
    args.length() == 1 + params.filter(p => p.1 is Undefined).length() &&
    name != "radix" else {
    raise RenderError("TypeError: invalid context arguments for " + name)
  }
  decimal_method(
    self,
    require_decimal(args[0]),
    name,
    args[1:].to_owned(),
    kwargs,
  )
}

///|
// Context.power(a, b, modulo) is exact. All inputs must be integral and the
// absolute modulus must fit the current precision.
fn DecimalRuntime::power_modulo(
  self : DecimalRuntime,
  a : @decimal.Decimal,
  b : @decimal.Decimal,
  m : @decimal.Decimal,
) -> Value raise JinjaError {
  for n in [a, b, m] {
    if n.is_signaling() {
      return self.result(n.plus(self.math))
    }
  }
  for n in [a, b, m] {
    if n.is_nan() {
      return self.result(n.plus(self.math))
    }
    if !n.is_finite() {
      return self.result(invalid_decimal())
    }
  }
  if m.is_zero() ||
    decimal_adjusted(m) >= self.math.precision ||
    (a.is_zero() && b.is_zero()) ||
    (b.negative && !b.is_zero()) {
    return self.result(invalid_decimal())
  }
  let numbers = []
  for n in [a, b, m] {
    let i = decimal_truncate(n)
    if @decimal.Decimal::from_bigint(i) != n {
      return self.result(invalid_decimal())
    }
    numbers.push(i)
  }
  let coefficient = numbers[0].abs().pow(numbers[1], modulus=numbers[2].abs())
  let negative = a.negative && (numbers[1] & 1N) == 1N
  Value::from_decimal(
    @decimal.Decimal::unsafe_finite(coefficient, 0, negative~),
  )
}
