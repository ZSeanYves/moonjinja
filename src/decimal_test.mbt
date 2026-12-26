///|
test "decimal context signals and traps are per render in both output modes" {
  let traps : Array[@moonjinja.DecimalSignal] = [Inexact]
  let options = @moonjinja.RenderOptions::default().with_decimal_context(
    precision=6,
    traps~,
  )
  traps.clear()
  let env = @moonjinja.Environment::new(options~)
  let price = @moonjinja.Value::decimal("1.0000")
  let values = { "price": price }
  let page = env.from_string("{{ price / 3 }}")
  let flags = []
  try page.render_json(Json::null(), values~, decimal_flags=flags) catch {
    RenderError(m) => assert_true(m.contains("Inexact:"))
    e => raise e
  } noraise {
    v => fail(v)
  }
  assert_true(flags.contains(Inexact) && flags.contains(Rounded))
  env.add_decimal_globals()
  let check = env.from_string(
    "{{ getcontext().flags[Inexact] }}{% do getcontext().clear_flags() %}{{ price/2 }}",
  )
  let sink = StringBuilder()
  check.render_json_to(
    Json::null(),
    s => sink.write_string(s),
    values~,
    decimal_flags=flags,
  )
  assert_eq(sink.to_string(), "False0.5000")
  assert_eq(flags.length(), 2)
  let other = []
  let stream = env.from_string("{{ price / 0 }}")
  stream.render_json_to(Json::null(), _ => (), values~, decimal_flags=other)
  assert_true(other is [DivisionByZero])
}

///|
test "typed decimals cross host extensions without a float or JSON conversion" {
  let env = @moonjinja.Environment::new()
  let value = @moonjinja.Value::decimal("-0.000")
  let input = @moonjinja.Value::from_decimal(value.as_decimal().unwrap())
  assert_true(@moonjinja.Value::IntValue(1).as_decimal() is None)
  env.add_filter("refund", (v, _) => {
    guard v.as_decimal() is Some(n) else { return Err("expected a decimal") }
    let result = @moonjinja.Value::from_decimal(n.copy_negate()) catch {
      e => return Err(e.message())
    }
    Ok(result)
  })
  let page = env.from_string(
    "{{ n }}|{{ n|refund }}|{{ n.is_signed() }}|{{ Decimal is defined }}",
  )
  assert_eq(
    page.render_json(Json::null(), values={ "n": input }),
    "-0.000|0.000|True|False",
  )
  env.add_decimal_globals()
  assert_eq(
    page.render_json(Json::null(), values={ "n": input }),
    "-0.000|0.000|True|True",
  )
}

///|
test "float conversions distinguish explicit from_float and Python 3.14 from_number" {
  let env = @moonjinja.Environment::new()
  env.add_decimal_globals()
  let source = "{{ Decimal.from_number(1) }}|{{ Decimal.from_number(Decimal('-0.00')) }}|{{ Decimal.from_number(0.125) }}|{{ Decimal(2).from_number(3) }}|{{ getcontext().flags[FloatOperation] }}"
  assert_eq(env.from_string(source).render(0), "1|-0.00|0.125|3|True")
  render_rejected(env, "{{ Decimal.from_number('1') }}", "TypeError:")
  env.set_options(
    @moonjinja.RenderOptions::default().with_decimal_context(traps=[
      FloatOperation,
    ]),
  )
  render_rejected(env, "{{ Decimal.from_number(0.1) }}", "FloatOperation:")
  render_rejected(env, "{{ Decimal('0.1') < 0.1 }}", "FloatOperation:")
  let page = env.from_string(
    "{{ Decimal.from_float(0.25) }}|{{ Decimal('0.25') == 0.25 }}",
  )
  let flags = []
  assert_eq(page.render_json(Json::null(), decimal_flags=flags), "0.25|True")
  assert_true(flags is [FloatOperation])
}

///|
test "decimal context bounds and sandbox mutation fail without affecting later renders" {
  let env = @moonjinja.Environment::new(
    options=@moonjinja.RenderOptions::default().with_sandbox(true),
  )
  env.add_decimal_globals()
  render_rejected(env, "{% do getcontext().clear_traps() %}", "sandbox")
  render_rejected(env, "{{ Decimal('1')/0 }}", "DivisionByZero:")
  render_rejected(env, "{{ Decimal('1E+999999')|int }}", "size limit")
  render_rejected(
    env, "{{ Decimal('1E-999999').as_integer_ratio() }}", "size limit",
  )
  render_rejected(env, "{{ Decimal('1e99999999999999') }}", "size limit")
  for
    arg in [
      "prec=0", "prec=1025", "Emin=1", "Emax=-1", "Emax=1000000", "Emin=-1000000",
      "rounding='x'", "flags=['unknown']", "traps=42",
    ] {
    let page = env.from_string("{{ Context(" + arg + ") }}")
    assert_true(
      (Ok(page.render(0)) catch { e => Err(e) }) is Err(RenderError(_)),
      msg=arg,
    )
  }
  assert_eq(
    env
    .from_string("{{ Decimal('1e-999999')|int }}|{{ Decimal(6)/3 }}")
    .render(0),
    "0|2",
  )
}
