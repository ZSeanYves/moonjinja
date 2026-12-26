///|
test "sandbox enforces escaping independent of option order and callback" {
  let env = @moonjinja.Environment::new()
  env.set_options(
    @moonjinja.RenderOptions::default()
    .with_sandbox(true)
    .with_autoescape(false),
  )
  env.add_template("page", "{{ x }}")
  assert_eq(env.render("page", { "x": "<&" }), "&lt;&amp;")
  env.set_autoescape_callback(_ => false)
  assert_eq(env.render("page", { "x": "<&" }), "&lt;&amp;")
}

///|
test "safe markup does not confer trust on replacement text" {
  let env = @moonjinja.Environment::new()
  env.add_template(
    "page", "{{ '<b>X</b>'|safe|replace('X', x) }}|{{ '<b>X</b>'|safe|replace('X', x|e) }}",
  )
  assert_eq(env.render("page", { "x": "<&" }), "<b><&</b>|<b>&lt;&amp;</b>")
  env.set_options(@moonjinja.RenderOptions::default().with_autoescape(true))
  assert_eq(
    env.render("page", { "x": "<&" }),
    "<b>&lt;&amp;</b>|<b>&lt;&amp;</b>",
  )
}

///|
test "sandbox approval still isolates extension arguments" {
  let env = @moonjinja.Environment::new()
  env.set_options(@moonjinja.RenderOptions::default().with_sandbox(true))
  env.add_filter("edit", (v, _) => {
    guard v is ListValue(xs) else { return Err("expected list") }
    xs[0] = StrValue("new")
    Ok(v)
  })
  env.allow_extension_in_sandbox("edit")
  env.add_template("page", "{{ xs|edit|first }}|{{ xs|first }}")
  assert_eq(env.render("page", { "xs": ["old"] }), "new|old")
}

///|
test "loader receives only validated paths, including mixed separators" {
  let env = @moonjinja.Environment::new()
  let loads = Ref(0)
  env.set_loader(_ => {
    loads.val += 1
    Ok("ok")
  })
  for name in ["dir\\nested\\..\\file", "one/two\\..\\file"] {
    try env.get_template(name) catch {
      RenderError(_) => ()
      e => raise e
    } noraise {
      _ => fail("invalid logical name")
    }
  }
  assert_eq(loads.val, 0)
}

///|
test "turning off caching discards earlier loader snapshots" {
  let env = @moonjinja.Environment::new()
  let loads = Ref(0)
  env.set_loader(_ => {
    loads.val += 1
    Ok(loads.val.to_string())
  })
  assert_eq(env.render("a", 0), "1")
  env.set_options(@moonjinja.RenderOptions::default().with_cache_capacity(0))
  assert_eq(env.render("a", 0), "2")
  assert_eq(env.render("a", 0), "3")
}

///|
test "unmatched closing tags cannot silently discard the rest of a template" {
  for
    tag in [
      "else", "elif", "endif", "endfor", "endblock", "endwith", "endmacro", "endcall",
    ] {
    let env = @moonjinja.Environment::new()
    try env.add_template("page", "before{% " + tag + " %}after") catch {
      ParseError(_) => ()
      e => raise e
    } noraise {
      _ => fail("expected an unmatched tag error for " + tag)
    }
  }
}

///|
test "include has a local macro scope" {
  let env = @moonjinja.Environment::new()
  env.add_template(
    "page", "{% macro msg() %}outer{% endmacro %}{% include 'part' %}{{ msg() }}",
  )
  env.add_template("part", "{% macro msg() %}inner{% endmacro %}{{ msg() }}")
  assert_eq(env.render("page", 0), "innerouter")
  env.add_template(
    "page", "{% macro msg() %}outer{% endmacro %}{% include 'alone' without context %}",
  )
  env.add_template("alone", "{{ msg() }}")
  try env.render("page", 0) catch {
    RenderError(_) => ()
    e => raise e
  } noraise {
    _ => fail("a macro from the caller was visible without context")
  }
}

///|
test "strict output conversion rejects missing data unless explicitly defaulted" {
  let env = @moonjinja.Environment::new()
  for
    source in [
      "{{ missing|string }}", "{{ missing|e }}", "{{ missing|escape }}", "{{ missing|safe }}",
    ] {
    env.add_template("page", source)
    try env.render("page", 0) catch {
      RenderError(_) => ()
      e => raise e
    } noraise {
      _ => fail("expected missing data error")
    }
  }
  env.add_template("page", "{{ missing|default('ok')|e }}")
  assert_eq(env.render("page", 0), "ok")
}

///|
test "whole number conversion and arithmetic do not wrap at Int32 boundaries" {
  let env = @moonjinja.Environment::new()
  env.add_template(
    "page", "{{ x }}|{{ x|abs }}|{{ -x }}|{{ x // -1 }}|{{ x % -1 }}|{{ 2 ** 32 }}|{{ 65536 * 65536 }}|{{ x - 1 }}",
  )
  assert_eq(
    env.render("page", { "x": -2147483648 }),
    "-2147483648|2147483648|2147483648|2147483648|0|4294967296|4294967296|-2147483649",
  )
  env.add_template("range", "{{ range(2147483646,2147483647,2)|join(',') }}")
  assert_eq(env.render("range", 0), "2147483646")
}

///|
fn render_rejected(
  env : @moonjinja.Environment,
  source : String,
  reason : String,
) -> Unit raise {
  env.add_template("page", source)
  try env.render("page", Json::empty_object()) catch {
    RenderError(message) => assert_true(message.contains(reason), msg=message)
    error => raise error
  } noraise {
    result => fail("Expected rejection, got " + result)
  }
}

///|
test "parse depth bounds chains and nested captures but permits sibling arguments" {
  let env = @moonjinja.Environment::new()
  env.set_options(
    @moonjinja.RenderOptions::default().with_structural_limits(4, 8),
  )
  for
    source in [
      "{{ 1" + "+1".repeat(20) + " }}",
      "{{ x" + "[0]".repeat(20) + " }}",
      "{{ joiner" + "()".repeat(20) + " }}",
      "{{ " + "1 if false else ".repeat(20) + "2 }}",
      "{% if false %}" + "{% elif false %}".repeat(20) + "{% endif %}",
      "{% set x %}".repeat(20) + "{% endset %}".repeat(20),
      "{{ " + "not ".repeat(20) + "false }}",
    ] {
    try env.add_template("deep", source) catch {
      ParseError(message) => assert_true(message.contains("nesting limit"))
      error => raise error
    } noraise {
      _ => fail("Accepted " + source)
    }
  }
  env.add_template("wide", "{{ [1+2,3+4,5+6,7+8,9+10]|length }}")
  assert_eq(env.render("wide", 0), "5")
}

///|
test "temporary strings are bounded even when their only consumer is length" {
  let env = @moonjinja.Environment::new()
  env.set_options(@moonjinja.RenderOptions::default().with_limits(1000, 32, 8))
  for
    source in [
      "{{ 'a'|center(2147483647)|length }}", "{{ 'a'|indent(2147483647,true)|length }}",
      "{{ 'abc'|wordwrap(1,true,'12345678')|length }}", "{{ 'a😸'|urlencode|length }}",
      "{{ {'a':'&'}|xmlattr|length }}", "{{ 'a.com'|urlize|length }}", "{{ lipsum(2,true,2,3)|length }}",
      "{{ ('你好' ~ '你')|length }}", "{{ ['abc','def','ghi']|join|length }}",
      "{{ 'aaaa'|replace('a','aaa')|length }}", "{{ '<>'|e|length ~ '12345678' }}",
      "{{ ['😸']|tojson|length }}", "{{ [1]|tojson(indent=2147483647)|length }}",
      "{{ '%999999999d'|format(1)|length }}", "{% set x %}123456789{% endset %}{{ x|length }}",
    ] {
    render_rejected(env, source, "output size")
  }
  env.add_template("fits", "{{ ['😸','😸']|join }}")
  assert_eq(env.render("fits", 0), "😸😸")
}

///|
test "expression context and collection work are charged before use" {
  let env = @moonjinja.Environment::new()
  env.set_options(
    @moonjinja.RenderOptions::default().with_limits(1000, 3, 1024),
  )
  render_rejected(env, "{{ 1+2+3+4+5 }}", "recursion")
  env.add_template("data", "{{ value|length }}")
  try env.render("data", [[[[[1]]]]]) catch {
    RenderError(message) => assert_true(message.contains("recursion"))
    error => raise error
  } noraise {
    _ => fail("Expected context limit")
  }
  env.set_options(@moonjinja.RenderOptions::default().with_limits(20, 32, 1024))
  for
    source in [
      "{{ range(100)|length }}", "{{ [1]|batch(2147483647,0)|length }}", "{{ []|slice(2147483647)|length }}",
      "{{ lipsum(2147483647)|length }}", "{{ lipsum(1,true,100,101)|length }}",
    ] {
    render_rejected(env, source, "fuel")
  }
  env.add_template("items", "{{ value|unique|length }}")
  try env.render("items", Array::make(64, 1)) catch {
    RenderError(message) => assert_true(message.contains("fuel"))
    error => raise error
  } noraise {
    _ => fail("Expected collection fuel limit")
  }
}

///|
test "sandbox grants stay local to the kind and map dispatch honors them" {
  let env = @moonjinja.Environment::new()
  env.set_options(@moonjinja.RenderOptions::default().with_sandbox(true))
  env.add_filter("shared", (v, _) => Ok(v))
  env.add_function("shared", _ => Ok(IntValue(7)))
  env.add_test("shared", (_, _) => Ok(true))
  env.allow_filter_in_sandbox("shared")
  env.add_template(
    "allowed", "{{ [1,2]|map('shared')|join }}{% autoescape false %}{{ '<' }}{% endautoescape %}",
  )
  assert_eq(env.render("allowed", 0), "12&lt;")
  for
    source in [
      "{% set alias = shared %}{{ alias() }}", "{{ [shared][0]() }}", "{{ cycler(shared).current() }}",
      "{{ shared() }}", "{{ 1 is shared }}", "{{ [1]|select('shared')|list }}", "{{ ['<x>']|map('safe')|join }}",
    ] {
    render_rejected(env, source, "not allowed")
  }
  env.allow_test_in_sandbox("shared")
  env.allow_function_in_sandbox("shared")
  env.add_template("both", "{{ shared() is shared }}")
  assert_eq(env.render("both", 0), "True")
  env.add_filter("shared", (v, _) => Ok(v))
  render_rejected(env, "{{ 1|shared }}", "not allowed")
  assert_eq(env.render("both", 0), "True")
}

///|
test "namespaces do not mutate ordinary maps or form circular values" {
  let env = @moonjinja.Environment::new()
  render_rejected(env, "{% set x=dict(a=1) %}{% set x.a=2 %}", "namespace")
  for
    value in [
      "[x]", "cycler(x)", "joiner(x)", "cycler(x).next", "dict(k=x)|dictsort|first",
    ] {
    render_rejected(
      env,
      "{% set x=namespace() %}{% set x.a=" + value + " %}",
      "Circular",
    )
  }
  render_rejected(
    env, "{% set x=namespace() %}{% set y=namespace(x=x) %}{% set x.a=y %}", "Circular",
  )
  env.add_template(
    "ns", "{% set x=namespace() %}{% set x.a={'k':[1,2]} %}{{ x.a.k[-1] }}",
  )
  assert_eq(env.render("ns", 0), "2")
}

///|
test "import private helpers and module variables are isolated" {
  let env = @moonjinja.Environment::new()
  env.add_template(
    "lib", "{% set x='lib' %}{% macro _inner() %}{{ x }}{% endmacro %}{% macro get() %}{{ _inner() }}{% endmacro %}",
  )
  env.add_template(
    "entry", "{% set x='main' %}{% from 'lib' import get %}{{ get() }}|{{ x }}",
  )
  assert_eq(env.render("entry", 0), "lib|main")
  render_rejected(env, "{% from 'lib' import _inner %}", "does not export")
  render_rejected(
    env, "{% import 'lib' as m %}{{ m._inner() }}", "Unknown function",
  )
}

///|
test "optional include only ignores a missing source" {
  let env = @moonjinja.Environment::new()
  render_rejected(
    env, "{% include '../invalid' ignore missing %}", "Parent template",
  )
  env.set_loader(_ => Err("storage unavailable"))
  render_rejected(
    env, "{% include 'lib' ignore missing %}", "storage unavailable",
  )
  env.add_template("bad", "{{ missing }}")
  render_rejected(env, "{% include 'bad' ignore missing %}", "Undefined")
}

///|
test "runtime errors in included interpolations report exclusive UTF8 and scalar bounds" {
  let env = @moonjinja.Environment::new()
  env.add_template("root", "{% include 'part' %}")
  env.add_template("part", "前\n😸{{\n missing\n}}")
  try env.render("root", 0) catch {
    error => {
      let diagnostic = error.diagnostic()
      assert_eq(diagnostic.template_trace(), ["root", "part"])
      guard diagnostic.span() is Some(span) else { fail(diagnostic.message()) }
      assert_eq((span.start, span.end), (8, 22))
      assert_eq(
        (span.line, span.column, span.end_line, span.end_column),
        (2, 2, 4, 3),
      )
    }
  } noraise {
    _ => fail("Expected a missing variable")
  }
}

///|
test "invalid options fail before an empty sequence can conceal an unknown name" {
  let env = @moonjinja.Environment::new()
  render_rejected(env, "{{ []|map('uppre')|list }}", "Unknown filter")
  render_rejected(env, "{{ []|reject('evne')|list }}", "Unknown test")
  render_rejected(env, "{{ range(stop=1) }}", "argument")
  render_rejected(env, "{{ 'a'|split(seperator=',') }}", "argument")
  render_rejected(env, "{{ 1 is odd(typo=true) }}", "argument")
  render_rejected(env, "{{ 'x'|replace(new='y') }}", "Missing argument")
  render_rejected(env, "{{ 1 is equalto(1,2) }}", "argument")
  try
    env.add_template("duplicate", "{{ xs|sort(reverse=true,reverse=false) }}")
  catch {
    ParseError(message) => assert_true(message.contains("Duplicate keyword"))
    error => raise error
  } noraise {
    _ => fail("Expected duplicate keyword failure")
  }
}

///|
test "deep equality, structured extension arguments and macro scopes" {
  let env = @moonjinja.Environment::new()
  env.add_template(
    "values", "{{ {'a':[1]}=={'a':[1]} }}|{{ [1,2]!=[1,3] }}|{{ []==[0] }}|{{ '😸a'|first }}{{ '😸a'|last }}",
  )
  assert_eq(env.render("values", 0), "True|True|False|😸a")
  env.add_template(
    "scopes", "{% macro m() %}outer{% endmacro %}{% with n=1 %}{% macro m() %}inner{% endmacro %}{{ m() }}{% endwith %}{{ m() }}",
  )
  assert_eq(env.render("scopes", 0), "innerouter")
  env.add_context_filter("change", (_, _, _, kwargs) => {
    guard kwargs.get("obj") is Some(MapValue(m)) else {
      return Err("expected map")
    }
    m["n"] = IntValue(2)
    Ok(MapValue(m))
  })
  env.add_template(
    "copy", "{% set obj=dict(n=1) %}{{ (obj|change(obj=obj)).n }}{{ obj.n }}",
  )
  assert_eq(env.render("copy", 0), "21")
}

///|
test "aliases share render-local state while host callbacks get snapshots" {
  let env = @moonjinja.Environment::new()
  env.add_filter("copy", (v, _) => Ok(v))
  env.add_template(
    "helpers",
    (
      #|{% set c=cycler(1,2) %}{% set s=joiner('!') %}{% set a=c.next %}{{ a|copy()() }}{{ a() }}{{ (c|copy).next() }}{{ c.next() }}{{ s|copy()() }}{{ s() }}{{ s() }}
    ),
  )
  for _ in 0..<2 {
    assert_eq(env.render("helpers", 0), "1122!")
  }
  env.add_template(
    "pair", "{{ ({'a':1}|dictsort|first|copy)[1] }}{{ (range|copy)(3)|length }}",
  )
  assert_eq(env.render("pair", 0), "13")
  render_rejected(env, "{{ cycler('a')|tojson }}", "cannot be serialized")
  render_rejected(env, "{% set range=0 %}{{ range() }}", "not callable")
}

///|
test "template helpers keep attributes and generated markup within their boundaries" {
  let env = @moonjinja.Environment::new()
  env.set_options(@moonjinja.RenderOptions::default().with_sandbox(true))
  env.add_template(
    "attributes", "{{ v|attr('x')|default('missing') }}|{{ v.x }}|{{ cycler(v)|attr('unknown') is undefined }}",
  )
  assert_eq(
    env.render("attributes", { "v": { "x": "&" } }),
    "missing|&amp;|True",
  )
  for protocol in ["javascript:", "DATA:", "VbScript:"] {
    render_rejected(
      env,
      "{{ 'a'|urlize(extra_schemes=['" + protocol + "']) }}",
      "Unsafe extra_schemes",
    )
  }
  env.add_template("link", "{{ text|urlize(target=target) }}")
  assert_eq(
    env.render("link", { "text": "<www.example.com>", "target": "a\"b" }),
    "&lt;<a href=\"https://www.example.com\" rel=\"noopener\" target=\"a&#34;b\">www.example.com</a>&gt;",
  )
}

///|
test "invalid filter options never cause unbounded work or implicit defaults" {
  let env = @moonjinja.Environment::new()
  for
    source in [
      "{{ [1]|batch(0) }}", "{{ 'one'|int(base='x') }}", "{{ 'x'|filesizeformat }}",
      "{{ 'x'|urlize(trim_url_limit='bad') }}", "{{ 'x'|urlize(rel=1) }}", "{{ 'x'|wordwrap(wrapstring=1) }}",
      "{{ 'a'|indent(width=none) }}", "{{ 'x'|center(width=none) }}", "{{ none|attr(1) }}",
      "{{ 1|xmlattr }}", "{{ 1|indent }}", "{{ 1|random }}", "{{ joiner('a',sep='b') }}",
    ] {
    render_rejected(env, source, "argument")
  }
  render_rejected(env, "{{ [[1]]|urlencode }}", "pairs")
  render_rejected(
    env, "{{ [{'a':1},{'a':'b'}]|groupby('a') }}", "Cannot compare",
  )
}
