///|
test "inline rendering keeps strict defaults and offers Jinja newline handling" {
  let opts = @moonjinja.RenderOptions::jinja()
  assert_eq(@moonjinja.render("{{ name }}\r\n", { "name": "Ada" }), "Ada\n")
  assert_eq(@moonjinja.render("{{ missing }}!\r\n\r\n", 0, options=opts), "!\n")
  assert_eq(@moonjinja.render("a\rb\r", 0, options=opts), "a\nb")
  let env = @moonjinja.Environment::new(
    options=opts.with_keep_trailing_newline(true),
  )
  assert_eq(env.render_string("{{ missing }}!\n", 0), "!\n")
  render_rejected(env, "{{ missing.attr }}", "Undefined")
  render_rejected(@moonjinja.Environment::new(), "{{ missing }}", "Undefined")
}

///|
test "anonymous templates keep compiled code but see fresh data and globals" {
  let env = @moonjinja.Environment::new()
  env.add_template("<string>", "named")
  env.add_global("site", "One")
  let template = env.from_string("{{ site|default('none') }}:{{ n }}")
  assert_eq(env.render("<string>", 0), "named")
  assert_eq(env.render_string("{% include '<string>' %}", 0), "named")
  assert_eq(template.render({ "n": 1 }), "One:1")
  env.add_global("site", "Two")
  assert_eq(template.render({ "n": 2 }), "Two:2")
  let data : Json = { "site": "local", "n": 3 }
  let out = StringBuilder()
  template.render_to(data, s => out.write_string(s))
  assert_eq(out.to_string(), "local:3")
  env.remove_global("site")
  assert_eq(template.render({ "n": 4 }), "none:4")
  env.remove_filter("upper")
  render_rejected(env, "{{ 'ok'|upper }}", "Unknown filter")
  assert_eq(@moonjinja.render("{{ 'ok'|upper }}", 0), "OK")
}

///|
test "candidate lookup only skips absent sources and preserves the loader cache" {
  let env = @moonjinja.Environment::new()
  let seen = []
  env.set_optional_loader(name => {
    seen.push(name)
    match name {
      "a" => Ok(Some("{{ site }}"))
      "broken" => Err("storage offline")
      _ => Ok(None)
    }
  })
  env.add_global("site", "moon")
  let first = env.select_template(["missing", "a", "broken"])
  assert_eq(first.render(0), "moon")
  assert_eq(env.render_string("{% include 'a' without context %}", 0), "moon")
  assert_eq(seen, ["missing", "a"])
  render_rejected(
    env, "{% include ['broken', 'a'] ignore missing %}", "storage offline",
  )
  render_rejected(
    env, "{% include ['../x', 'a'] ignore missing %}", "Parent template",
  )
  assert_eq(seen, ["missing", "a", "broken"])
  try env.select_template(["b", "c"]) catch {
    RenderError(message) => assert_true(message.contains("b, c"))
    e => raise e
  } noraise {
    _ => fail("missing candidates")
  }
}

///|
test "block and macro callbacks report their source template" {
  let env = @moonjinja.Environment::new()
  env.add_context_function("source", (ctx, _, _) => {
    Ok(StrValue(ctx.template_name()))
  })
  env.add_template(
    "base", "{{ source() }}{% block body %}{{ source() }}{% endblock %}",
  )
  env.add_template("library", "{% macro msg() %}{{ source() }}{% endmacro %}")
  env.add_template(
    "child", "{% extends 'base' %}{% import 'library' as m %}{% block body %}/{{ source() }}/{{ m.msg() }}/{{ super() }}/{{ source() }}{% endblock %}",
  )
  assert_eq(env.render("child", 0), "base/child/library/base/child")
}

///|
test "whitespace control keeps original UTF8 offsets and line numbers" {
  let env = @moonjinja.Environment::new(
    options=@moonjinja.RenderOptions::default().with_whitespace_control(
      true, true,
    ),
  )
  let prefix = "猫\r\n  {# note #}\r\n😸"
  try env.render_string(prefix + "{{ missing }}\r\n", 0) catch {
    e => {
      let error = e.diagnostic()
      assert_eq("\{e}", error.message())
      assert_eq(error.template_name(), Some("<string>"))
      guard error.span() is Some(span) else { fail(error.message()) }
      assert_eq((span.line, span.column), (3, 2))
      assert_eq((span.start, span.end), (23, 36))
    }
  } noraise {
    _ => fail("missing data")
  }
}

///|
test "expansions and recursive calls respect execution budgets" {
  let env = @moonjinja.Environment::new(
    options=@moonjinja.RenderOptions::default().with_limits(500, 16, 64),
  )
  for
    source in [
      "{{ '😸' * 2147483647 }}", "{{ '%9999999999s'|format('a') }}", "{{ '%.200f'|format(1) }}",
    ] {
    render_rejected(env, source, "output size")
  }
  assert_eq(
    env.render_string("{{ '' * 2147483647 }}{{ [] * 2147483647 }}", 0),
    "[]",
  )
  render_rejected(env, "{{ [1] * 2147483647 }}", "fuel")
  render_rejected(
    env, "{% for item in [1] recursive %}{{ loop([item]) }}{% endfor %}", "recursion",
  )
  render_rejected(
    env, "{% macro f() %}{{ f() }}{% endmacro %}{{ f() }}", "recursion",
  )
  render_rejected(
    env, "{% for i in [1] %}{{ loop([1]) }}{% endfor %}", "recursive",
  )
  render_rejected(
    env, "{% for i in [1] %}{{ loop.cycle() }}{% endfor %}", "at least one",
  )
  render_rejected(env, "{% set a,b = (1,) %}", "unpacking")
  render_rejected(env, "{{ dict([('x',)]) }}", "pairs")
}

///|
test "captured values cannot form namespace cycles or reuse an expired macro" {
  let env = @moonjinja.Environment::new()
  for
    body in [
      "{% set n.a = (1,n) %}", "{% for x in [n] %}{% set n.a = loop %}{% endfor %}",
      "{% set n.a = [n].count %}",
    ] {
    render_rejected(
      env,
      "{% set n = namespace() %}" + body,
      "Circular namespace",
    )
  }
  let saved = Ref(@moonjinja.Value::Undefined)
  env.add_function("save", args => {
    saved.val = args[0]
    Ok(StrValue(""))
  })
  env.add_function("load", _ => Ok(saved.val))
  assert_eq(
    env.render_string("{% macro f() %}old{% endmacro %}{{ save(f) }}", 0),
    "",
  )
  render_rejected(
    env, "{% macro f() %}new{% endmacro %}{{ load()() }}", "outside its render scope",
  )
}

///|
test "only supported methods are exposed and sandbox registration stays explicit" {
  let env = @moonjinja.Environment::new(
    options=@moonjinja.RenderOptions::default().with_sandbox(true),
  )
  env.add_function("custom", _ => Ok(StrValue("private")))
  render_rejected(env, "{% set f = custom %}{{ f() }}", "not allowed")
  assert_eq(
    env.render_string("{{ text.strip().upper() }}", { "text": " <b> " }),
    "&lt;B&gt;",
  )
  assert_eq(
    env.render_string(
      "{{ 'x'.__class__ is defined }}|{{ 'x'|attr('format') is defined }}", 0,
    ),
    "False|False",
  )
  for
    source in [
      "{{ 'a'.split('') }}", "{{ 'a'.split(max_split=1) }}", "{{ 'a'.strip(3) }}",
      "{{ 'a'.startswith(1) }}", "{{ ','.join([1]) }}", "{{ 'a'.find(2) }}", "{{ [1].index(2) }}",
    ] {
    try env.render_string(source, 0) catch {
      RenderError(_) => ()
      e => raise e
    } noraise {
      _ => fail(source)
    }
  }
}
