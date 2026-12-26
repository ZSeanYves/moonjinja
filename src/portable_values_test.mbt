///|
test "records separate attributes from items and bind each receiver" {
  let env = @moonjinja.Environment::new(
    options=@moonjinja.RenderOptions::default().with_autoescape(true),
  )
  env.add_context_function("hello", (_, args, kw) => {
    guard args is [user] && user.field("label") is Some(StrValue(label)) else {
      return Err("expected a user")
    }
    let prefix = kw.get("prefix").unwrap_or(StrValue("Hi"))
    Ok(StrValue(prefix.to_display_string() + " " + label))
  })
  let user = @moonjinja.Value::record(
    { "label": StrValue("<Ana>") },
    display="<Ana>",
    methods={ "greet": "hello" },
    items=MapValue({ "label": StrValue("id"), "key": IntValue(1) }),
  )
  let other = @moonjinja.Value::record({ "label": StrValue("Bo") }, methods={
    "greet": "hello",
  })
  let values : Map[String, @moonjinja.Value] = {
    "user": user,
    "other": other,
    "users": ListValue([user, other]),
  }
  let page = env.from_string(
    "{{ user }}|{{ user.label }}|{{ user['label'] }}|{{ user.key }}|{{ other['label'] }}|{{ user|attr('label') }}|" +
    "{{ user.greet(prefix='Dr') }}|{{ other.greet() }}|{{ users|map(attribute='label')|join('/') }}|" +
    "{{ user is mapping }}|{{ other is iterable }}|{{ 'key' in user }}|{{ user|length }}|{{ user|list|join('/') }}",
  )
  let want = "&lt;Ana&gt;|&lt;Ana&gt;|id|1|Bo|&lt;Ana&gt;|Dr &lt;Ana&gt;|Hi Bo|id/Bo|True|False|True|2|label/key"
  let json : Json = { "user": "wrong" }
  assert_eq(page.render_json(json, values~), want)
  let out = StringBuilder()
  page.render_json_to(json, s => out.write_string(s), values~)
  assert_eq(out.to_string(), want)
  let pos = @moonjinja.Value::record(
    { "x": IntValue(3) },
    items=ListValue([IntValue(3), IntValue(7)]),
  )
  assert_eq(
    env
    .from_string("{{ p.x }},{{ p[-1] }}|{{ p is iterable }}|{{ p|join(',') }}")
    .render_json(json, values={ "p": pos }),
    "3,7|True|3,7",
  )
  assert_true(@moonjinja.Value::Null.field("x") is None)
  assert_true(
    (Ok(@moonjinja.Value::record({}, items=Null)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "context captures are explicit, isolated, and independent of with scopes" {
  let env = @moonjinja.Environment::new()
  env.add_global("site", "S")
  env.add_context_filter(
    "shop.wrap",
    (ctx, v, _, _) => {
      guard ctx.lookup("lang") is Some(StrValue(lang)) &&
        ctx.lookup("site") is Some(StrValue(site)) &&
        ctx.lookup("missing") is None &&
        ctx.lookup("private") is None &&
        ctx.lookup("names") is Some(ListValue(names)) else {
        return Err("capture failed")
      }
      names.clear()
      Ok(StrValue(site + lang + v.to_display_string()))
    },
    capture=["site", "lang", "names", "missing"],
  )
  env.add_context_test(
    "shop.active",
    (ctx, v, _, _) => {
      Ok(
        ctx.lookup("lang") is Some(StrValue(key)) &&
        v.to_display_string() == key,
      )
    },
    capture=["lang"],
  )
  env.add_filter_tag("badge", "shop.wrap")
  let page = env.from_string(
    "{% with lang='fr' %}{% badge names[0] %}|{{ names[1]|shop.wrap }}|{{ 'zh' is shop.active }}{% endwith %}|{{ names|length }}",
  )
  let data : Json = {
    "lang": "zh",
    "private": "secret",
    "names": ["Ana", "Bo"],
  }
  assert_eq(page.render(data), "SzhAna|SzhBo|True|2")
  assert_true(
    (Ok(env.from_string("{{ 'x'|shop. }}")) catch { e => Err(e) }) is Err(_),
  )
  assert_true(
    (Ok(env.from_string("{% badge 'x' 'y' extra %}")) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "do discards return values and append only affects local lists" {
  let env = @moonjinja.Environment::new()
  let seen = []
  env.add_function("log", args => {
    seen.push(args[0].to_display_string())
    Ok(StrValue("discarded"))
  })
  let source = "{% set xs=[] %}{% for n in names %}{% do xs.append(n|upper) %}{% endfor %}{% do log(xs|length) %}{{ xs|join('/') }}"
  let page = env.from_string(source)
  assert_eq(page.render({ "names": ["Ana", "Bob"] }), "ANA/BOB")
  assert_eq(page.render({ "names": ["C"] }), "C")
  assert_eq(seen, ["2", "1"])
  env.add_global("shared", [1])
  render_rejected(env, "{% do shared.append(2) %}", "Unknown function")
  render_rejected(
    env, "{% set xs=[] %}{% do xs.append(1,2) %}", "one positional",
  )
  assert_eq(
    env
    .from_string("{% set xs=[] %}{% do xs.append(xs) %}{{ xs }}")
    .render(Json::null()),
    "[[]]",
  )
  assert_eq(env.from_string("{{ shared }}").render(Json::null()), "[1]")
  let mut saved = @moonjinja.Value::Undefined
  env.add_function("save", args => {
    saved = args[0]
    Ok(Null)
  })
  ignore(env.from_string("{% set xs=[] %}{% do save(xs.append) %}").render(0))
  env.set_options(@moonjinja.RenderOptions::default().with_sandbox(true))
  env.add_function("restore", _ => Ok(saved))
  env.allow_function_in_sandbox("restore")
  render_rejected(env, "{% do restore()(1) %}", "not allowed")
}

///|
test "bound methods and tag aliases preserve sandbox boundaries" {
  let env = @moonjinja.Environment::new(
    options=@moonjinja.RenderOptions::default().with_sandbox(true),
  )
  env.add_filter("markup", (x, _) => Ok(x))
  env.add_filter_tag("badge", "markup")
  env.add_function("read", args => Ok(args[0].field("label").unwrap_or(Null)))
  let values = {
    "r": @moonjinja.Value::record({ "label": StrValue("<b>") }, methods={
      "show": "read",
    }),
  }
  let page = env.from_string("{{ r.show() }}")
  assert_true(
    (Ok(page.render_json(Json::null(), values~)) catch { e => Err(e) })
    is Err(RenderError(_)),
  )
  render_rejected(env, "{% badge 'x' %}", "not allowed")
  render_rejected(
    env, "{% set xs=[] %}{% do xs.append(2) %}", "Unknown function",
  )
  env.allow_function_in_sandbox("read")
  env.allow_filter_in_sandbox("markup")
  assert_eq(page.render_json(Json::null(), values~), "&lt;b&gt;")
  assert_eq(
    env.from_string("{% badge '<b>' %}").render(Json::null()),
    "&lt;b&gt;",
  )
}

///|
test "fixed point preserves scale, signed operations, comparison and half-even ties" {
  let env = @moonjinja.Environment::new()
  let values = {
    "a": @moonjinja.Value::decimal("+19.9900"),
    "b": @moonjinja.Value::decimal(".10"),
    "c": @moonjinja.Value::decimal("0.1"),
    "d": @moonjinja.Value::decimal("-2.675"),
    "e": @moonjinja.Value::decimal("0.01"),
    "z": @moonjinja.Value::decimal("0"),
    "tie": @moonjinja.Value::decimal("2.685"),
  }
  fn check(s : String, want : String) -> Unit raise {
    assert_eq(env.from_string(s).render_json(Json::null(), values~), want)
  }
  check(
    "{{ a }}|{{ a*3 }}|{{ b+c }}|{{ (a-c)|round(2) }}|{{ [b,c]|sum }}", "19.9900|59.9700|0.20|19.89|0.20",
  )
  check(
    "{{ d.quantize(e) }}|{{ (-d)|round(2) }}|{{ tie|round(2) }}|{{ a|round(-1) }}|{{ e|round(4) }}",
    "-2.68|2.68|2.68|2E+1|0.0100",
  )
  check(
    "{{ d|int }}|{{ d|abs }}|{{ '%d %.2f'|format(d,d) }}|{{ not z }}|{{ b is number }}|{{ c is float }}",
    "-2|2.675|-2 -2.67|True|True|False",
  )
  check(
    "{{ d//1 }}|{{ d%1 }}|{{ a/2 }}|{{ b/8 }}|{{ 1/c }}|{{ z/2 }}", "-2|-0.675|9.9950|0.0125|1E+1|0",
  )
  check(
    "{{ b == c }}|{{ c == 0.1 }}|{{ c < 0.1 }}|{{ 0.1 > c }}|{{ 0.1 >= c }}|{{ c <= b }}",
    "True|False|True|True|True|True",
  )
  check(
    "{{ [b,c,0.1]|unique|list }}|{{ [b,0.1,c,e,1]|sort }}", "[Decimal('0.10'), 0.1]|[Decimal('0.01'), Decimal('0.10'), Decimal('0.1'), 0.1, 1]",
  )
  check(
    "{{ a/3 }}|{{ b.quantize(2) }}|{{ a**2 }}", "6.663333333333333333333333333|0|399.60010000",
  )
  for
    expr in [
      "a+0.1", "a/0", "b.quantize(0.1)", "a|round(1025)", "a < 'x'", "a + 'x'",
    ] {
    let page = env.from_string("{{ " + expr + " }}")
    assert_true(
      (Ok(page.render_json(Json::null(), values~)) catch { e => Err(e) })
      is Err(RenderError(_)),
      msg=expr,
    )
  }
  for
    invalid in [
      "",
      ".",
      "4.2.2",
      "nan!",
      "0." + "1".repeat(1250),
      "0".repeat(4100),
    ] {
    assert_true(
      (Ok(@moonjinja.Value::decimal(invalid)) catch { e => Err(e) })
      is Err(RenderError(_)),
    )
  }
}

///|
test "integer conversions, signed divmod and mixed sorting span Int32 and Double boundaries" {
  let env = @moonjinja.Environment::new()
  let n = @moonjinja.Value::integer("-9223372036854775809")
  assert_eq(n.as_bigint().unwrap().to_string(), "-9223372036854775809")
  let values = { "n": n }
  fn check(s : String, want : String) -> Unit raise {
    assert_eq(env.from_string(s).render_json(Json::null(), values~), want)
  }
  check(
    "{{ n|abs }}|{{ n is odd }}|{{ n is divisibleby(3) }}|{{ +n|int }}", "9223372036854775809|True|True|-9223372036854775809",
  )
  check(
    "{{ n//2 }}|{{ n%2 }}|{{ n//-2 }}|{{ n%-2 }}", "-4611686018427387905|1|4611686018427387904|-1",
  )
  check(
    "{{ n-n }}|{{ (n-n) is integer }}|{{ 2147483647*2 }}|{{ (-2147483648)|abs }}|{{ n|round(-2) }}",
    "0|True|4294967294|2147483648|-9223372036854775800",
  )
  check(
    "{{ 0xffffffffffffffff }}|{{ '0xffffffffffffffff'|int(base=16) }}|{{ '%#X'|format(-n) }}",
    "18446744073709551615|18446744073709551615|0X8000000000000001",
  )
  check(
    "{{ n/n }}|{{ (2**1500)/(2**1501) }}|{{ 1/(2**1074) }}|{{ n+0.0 }}|{{ 2**-2 }}",
    "1.0|0.5|5e-324|-9.223372036854776e+18|0.25",
  )
  check(
    "{{ [n, n+1, n+2, 0, n]|sort|unique|list }}", "[-9223372036854775809, -9223372036854775808, -9223372036854775807, 0]",
  )
  check(
    "{{ 0.0//-2 }}|{{ 2.0%-1 }}|{{ -1.0%0.3 }}|{{ [1e16,1.0,-1e16]|sum }}", "-0.0|-0.0|0.19999999999999996|1.0",
  )
  for invalid in ["bad", "1".repeat(4100), "-" + "9".repeat(1250)] {
    assert_true(
      (Ok(@moonjinja.Value::integer(invalid)) catch { e => Err(e) })
      is Err(RenderError(_)),
    )
  }
  render_rejected(env, "{{ 2**10000 }}", "power limit")
  render_rejected(env, "{{ (2**1100)/1 }}", "too large")
}

///|
test "general and exponential formatting round before choosing an exponent" {
  let env = @moonjinja.Environment::new()
  let page = env.from_string(
    "{{ '%.2e|%.2E|%.3g|%#.3G|%#.0f|%.1g|%.5g|%.2f'|format(9.999,0,999.9,12,3,0,0.000123,0.125) }}",
  )
  assert_eq(
    page.render(Json::null()),
    "1.00e+01|0.00E+00|1e+03|12.0|3.|0|0.000123|0.12",
  )
  let special : Map[String, @moonjinja.Value] = {
    "inf": DoubleValue(1.0 / 0.0),
    "nan": DoubleValue(0.0 / 0.0),
  }
  assert_eq(
    env
    .from_string("{{ inf }}|{{ nan }}|{{ '%g|%F'|format(-inf,nan) }}")
    .render_json(Json::null(), values=special),
    "inf|nan|-inf|NAN",
  )
  assert_eq(
    env
    .from_string("{{ [inf,-inf,nan]|tojson }}")
    .render_json(Json::null(), values=special),
    "[Infinity, -Infinity, NaN]",
  )
}
