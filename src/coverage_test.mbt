///|
fn render_source(source : String) -> String raise @moonjinja.JinjaError {
  let environment = @moonjinja.Environment::new()
  environment.add_template("test.html", source)
  environment.render("test.html", Json::empty_object())
}

///|
fn source_fails(source : String) -> Bool {
  try {
    ignore(render_source(source))
    false
  } catch {
    _ => true
  }
}

///|
test "builtins: all filters have representative successful values" {
  let output = render_source(
    "{{ \" Ab \" | trim | lower }}|{{ \"ab\" | upper }}|" +
    "{{ \"a,b\" | split(\",\") | length }}|" +
    "{{ [1, 2, 3] | join(\"-\") }}|{{ \"aba\" | replace(\"a\", \"x\") }}|" +
    "{{ [4, 5] | first }}|{{ [4, 5] | last }}|" +
    "{{ [1, 2, 3] | reverse | join(\"\") }}|" +
    "{{ (-4) | abs }}|{{ (-1.5) | abs }}|{{ 12 | string }}|" +
    "{{ {a: 1, b: 2} | length }}|{{ [] | first | default(\"none\") }}|" +
    "{{ [] | last | default(\"none\") }}|{{ null | default }}",
  )
  assert_eq(output, "ab|AB|2|1-2-3|xbx|4|5|321|4|1.5|12|2|none|none|None")
}

///|
test "builtins: safe escape aliases and safe-preserving filters" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_autoescape(true),
  )
  environment.add_template(
    "escape.html",
    "{{ \"<&>\\\"'\" }}|{{ \"<b>safe</b>\" | safe | upper }}|" +
    "{{ \"<i>x</i>\" | escape }}|{{ \"<u>x</u>\" | e }}|" +
    "{{ \" A \" | safe | trim }}|{{ \"ABC\" | safe | lower }}|" +
    "{{ \"a,b\" | safe | split(\",\") | join(\"/\") }}|" +
    "{{ \"aba\" | safe | replace(\"a\", \"x\") }}",
  )
  assert_eq(
    environment.render("escape.html", Json::empty_object()),
    "&lt;&amp;&gt;&#34;&#39;|<B>SAFE</B>|&lt;i&gt;x&lt;/i&gt;|" +
    "&lt;u&gt;x&lt;/u&gt;|A|abc|a/b|xbx",
  )
}

///|
test "builtins: range list and tests cover argument variants" {
  let output = render_source(
    "{{ range(2, 5) | join(\",\") }}|{{ range(5, 0, -2) | join(\",\") }}|" +
    "{{ list(1, \"x\", true) | length }}|" +
    "{{ 1 is number }}|{{ 1.5 is number }}|{{ \"x\" is string }}|" +
    "{{ [1] is iterable }}|{{ {a: 1} is mapping }}|{{ null is none }}|" +
    "{{ 4 is even }}|{{ missing is undefined }}",
  )
  assert_eq(output, "2,3,4|5,3,1|3|True|True|True|True|True|True|True|True")
}

///|
test "expressions: arithmetic comparison truthiness and membership variants" {
  let output = render_source(
    "{{ 7 + 2 }}|{{ 7 - 2 }}|{{ 7 * 2 }}|{{ 7 / 2 }}|{{ 7 // 2 }}|{{ 7 % 2 }}|" +
    "{{ 1 < 2 }}|{{ 1 <= 1 }}|{{ 2 > 1 }}|{{ 2 >= 2 }}|{{ 1 != 2 }}|" +
    "{{ 1.5 - 0.5 }}|{{ 1.5 * 2 }}|{{ 3.0 / 2 }}|{{ 3.0 // 2 }}|{{ 3.5 % 2 }}|" +
    "{{ 1 + 0.5 }}|{{ 0.5 + 1 }}|{{ \"a\" + \"b\" }}|" +
    "{{ true == true }}|{{ true != false }}|{{ null == null }}|" +
    "{{ null != null }}|{{ \"x\" in [null, true, \"x\"] }}|" +
    "{{ 1.0 in [1] }}|{{ \"oo\" in \"Moon\" }}|{{ \"x\" in {x: 1} }}",
  )
  assert_eq(
    output,
    "9|5|14|3.5|3|1|True|True|True|True|True|1.0|3.0|1.5|1.0|1.5|" +
    "1.5|1.5|ab|True|True|True|False|True|True|True|True",
  )
}

///|
test "control flow: with break continue explicit include context and strip markers" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("part.html", "{{ value }}")
  environment.add_template(
    "flow.html",
    "A  {{- \"B\" -}}  C|" +
    "{% with value=\"inner\", other=1 %}{{ value }}{{ other }}{% endwith %}|" +
    "{% for item in range(5) %}" +
    "{% if item == 1 %}{% continue %}{% endif %}" +
    "{% if item == 3 %}{% break %}{% endif %}{{ item }}{% endfor %}|" +
    "{% set value=\"outer\" %}{% include \"part.html\" with context %}",
  )
  assert_eq(
    environment.render("flow.html", Json::empty_object()),
    "ABC|inner1|02|outer",
  )
}

///|
test "invalid runtime operations return typed errors" {
  let invalid = [
    "{{ 1 | upper(1) }}", "{{ 1 | lower(1) }}", "{{ 1 | trim(1) }}", "{{ 1 | split }}",
    "{{ 1 | length }}", "{{ 1 | join }}", "{{ \"a\" | replace(\"a\") }}", "{{ 1 | replace('a', 'b', 'bad') }}",
    "{{ 1 | first }}", "{{ 1 | last }}", "{{ 1 | reverse }}", "{{ \"x\" | abs }}",
    "{{ range(\"x\") }}", "{{ range(0, 2, 0) }}", "{{ \"x\" is odd }}", "{{ 1 | missing_filter }}",
    "{{ missing_function() }}", "{{ 1 is missing_test }}", "{% for x in 1 %}x{% endfor %}",
    "{{ -\"x\" }}", "{{ 1 + \"x\" }}", "{{ 1 in 2 }}", "{{ 1 / 0 }}", "{{ 1 % 0 }}",
    "{{ 1.0 / 0.0 }}", "{{ 1.0 // 0.0 }}", "{{ 1.0 % 0.0 }}", "{{ super() }}", "{{ self.unknown() }}",
  ]
  for source in invalid {
    assert_true(source_fails(source))
  }
}

///|
test "invalid syntax returns lexer or parser errors" {
  let invalid = [
    "{{ @ }}", "{{ \"unterminated }}", "{% unknown %}", "{% if true %}x", "{% if true %}x{% else x %}",
    "{% for x true %}x{% endfor %}", "{% for x in [1] %}x{% else x %}", "{% include 1 %}",
    "{% include \"x\" without value %}", "{% block %}x{% endblock %}", "{% set x 1 %}",
    "{% with x 1 %}x{% endwith %}", "{% macro x(a b) %}x{% endmacro %}", "{% call 1 %}x{% endcall %}",
    "{% import \"x\" value n %}", "{% from \"x\" value n %}", "{% break %}", "{% continue %}",
    "{% raw %}open",
  ]
  for source in invalid {
    assert_true(source_fails(source))
  }
}

///|
test "public values and error metadata cover both conversion branches" {
  assert_eq(@moonjinja.Value::StrValue("x").as_string(), Some("x"))
  assert_eq(@moonjinja.Value::SafeStr("x").as_string(), Some("x"))
  assert_eq(@moonjinja.Value::IntValue(1).as_string(), None)
  assert_eq(@moonjinja.Value::IntValue(1).as_int(), Some(1))
  assert_eq(@moonjinja.Value::StrValue("1").as_int(), None)
  let parser_error = @moonjinja.JinjaError::ParseError("syntax")
  let render_error = @moonjinja.JinjaError::RenderError("runtime")
  assert_eq(parser_error.stage(), @moonjinja.ErrorStage::Parser)
  assert_eq(render_error.stage(), @moonjinja.ErrorStage::Render)
  assert_eq(render_error.message(), "runtime")
}

///|
test "environment: removed extensions and loader errors fail predictably" {
  let environment = @moonjinja.Environment::new()
  environment.add_filter("custom", (value, _args) => Ok(value))
  environment.add_function("custom", _args => Ok(IntValue(1)))
  environment.add_test("custom", (_value, _args) => Ok(true))
  environment.remove_filter("custom")
  environment.remove_function("custom")
  environment.remove_test("custom")
  for source in ["{{ 1 | custom }}", "{{ custom() }}", "{{ 1 is custom }}"] {
    assert_true(source_fails(source))
  }
  environment.set_loader(name => Err("missing: " + name))
  let mut failed = false
  ignore(environment.render("missing.html", Json::empty_object())) catch {
    _ => failed = true
  }
  assert_true(failed)
}

///|
test "environment: unsafe logical template names are rejected" {
  let environment = @moonjinja.Environment::new()
  for
    name in [
      "", "/absolute.html", "../parent.html", "a/../parent.html", "C:/drive.html",
    ] {
    let mut failed = false
    environment.add_template(name, "x") catch {
      _ => failed = true
    }
    assert_true(failed)
  }
}

///|
test "environment: inheritance cycles and fuel exhaustion fail closed" {
  let cyclic = @moonjinja.Environment::new()
  cyclic.add_template("a.html", "{% extends \"b.html\" %}")
  cyclic.add_template("b.html", "{% extends \"a.html\" %}")
  let mut cycle_failed = false
  ignore(cyclic.render("a.html", Json::empty_object())) catch {
    _ => cycle_failed = true
  }
  assert_true(cycle_failed)

  let fuel_limited = @moonjinja.Environment::new()
  fuel_limited.set_options(
    @moonjinja.RenderOptions::default().with_limits(1, 10, 100),
  )
  fuel_limited.add_template("fuel.html", "{{ 1 + 2 }}")
  let mut fuel_failed = false
  ignore(fuel_limited.render("fuel.html", Json::empty_object())) catch {
    _ => fuel_failed = true
  }
  assert_true(fuel_failed)
}

///|
test "multi-template: structural macro and extends rules are enforced" {
  assert_true(source_fails("{% macro x(a, a) %}x{% endmacro %}"))
  assert_true(source_fails("{% macro x(a=1, b) %}x{% endmacro %}"))

  let environment = @moonjinja.Environment::new()
  environment.add_template("base.html", "<{% block body %}base{% endblock %}>")
  environment.add_template(
    "child.html", "\n  {% extends \"base.html\" %}{% block body %}child{% endblock %}",
  )
  assert_eq(
    environment.render("child.html", Json::empty_object()),
    "\n  <child>",
  )

  environment.add_template(
    "macros.html", "{% macro existing() %}x{% endmacro %}",
  )
  environment.add_template(
    "missing-import.html", "{% from \"macros.html\" import missing %}{{ missing() }}",
  )
  let mut import_failed = false
  ignore(environment.render("missing-import.html", Json::empty_object())) catch {
    _ => import_failed = true
  }
  assert_true(import_failed)

  environment.add_template(
    "private-macros.html", "{% macro _private() %}hidden{% endmacro %}",
  )
  environment.add_template(
    "private-import.html", "{% from \"private-macros.html\" import _private %}{{ _private() }}",
  )
  let mut private_failed = false
  ignore(environment.render("private-import.html", Json::empty_object())) catch {
    _ => private_failed = true
  }
  assert_true(private_failed)
}

///|
test "builtins: collection text constructor and type helpers" {
  let output = render_source(
    "{{ \"hELLO\"|capitalize }}|{{ \"hello_world\"|title }}|" +
    "{{ \"one  two\\nthree\"|wordcount }}|{{ [3, 1, 3, 2]|unique|sort|join(\",\") }}|" +
    "{{ [3, 1, 2]|sum }}|{{ [3, 1, 2]|min }}|{{ [3, 1, 2]|max }}|" +
    "{{ null|default(\"fallback\") }}|{{ \"\"|default(\"fallback\", true) }}|" +
    "{{ dict(answer=42)[\"answer\"] }}|{{ namespace(enabled=true)[\"enabled\"] }}|" +
    "{{ true is boolean }}|{{ 1 is integer }}|{{ 1.5 is float }}|" +
    "{{ [1] is sequence }}|{{ 6 is divisibleby(3) }}",
  )
  assert_eq(
    output, "Hello|Hello_world|3|1,2,3|6|1|3|None|fallback|42|True|True|True|True|True|True",
  )
}

///|
test "builtins: map projections safe values and numeric variants" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_autoescape(true),
  )
  environment.add_template(
    "more-builtins.html",
    "{{ {a: 1, b: 2}|keys|length }}|{{ {a: 1, b: 2}|values|sum }}|" +
    "{{ {a: 1, b: 2}|items|length }}|{{ \"<x>\"|escape|escape }}|" +
    "{{ 2 ** -2 }}|{{ 2.0 ** 3 }}|{{ 2.0 == 2.0 }}|" +
    "{{ 2 is equalto(2) }}|{{ 2 is sameas(2) }}",
  )
  assert_eq(
    environment.render("more-builtins.html", Json::empty_object()),
    "2|3|2|&lt;x&gt;|0.25|8.0|True|True|True",
  )
}

///|
test "unary signs bind before filters and not binds after comparisons" {
  assert_eq(
    render_source(
      "{{ -5|abs }}|{{ -[2,3][1]|abs }}|{{ 'yes' if not 1 == 2 else 'no' }}|{{ not 2 in [2] and true }}",
    ),
    "5|3|yes|False",
  )
}

///|
test "sort honors direction and preserves relative order for equal keys" {
  assert_eq(
    render_source(
      "{{ [3,1,2.5]|sort(true)|join(',') }}|{{ ['Bob','ada','Ada']|sort|join(',') }}|{{ ['a','B']|sort(false,true)|join(',') }}",
    ),
    "3,2.5,1|ada,Ada,Bob|B,a",
  )
  assert_true(source_fails("{{ [1, '2']|sort }}"))
  assert_true(source_fails("{{ [1]|sort(1) }}"))
}

///|
test "replace limits honor zero, repeated matches and Unicode boundaries" {
  assert_eq(
    render_source(
      "{{ 'banana'|replace('a','A',1) }}|{{ 'aaa'|replace('a','b',2) }}|{{ 'x'|replace('x','y',0) }}|{{ '😸a'|replace('','.',2) }}|{{ 'aaa'|replace('a','b',-1) }}",
    ),
    "bAnana|bba|x|.😸.a|bbb",
  )
  assert_true(source_fails("{{ 'a'|replace('a','b','1') }}"))
}

///|
test "built-in errors retain the failed operation and its expected input" {
  try render_source("{{ 42|reverse }}") catch {
    RenderError(msg) => {
      assert_true(msg.contains("reverse"))
      assert_true(msg.contains("list"))
    }
    e => raise e
  } noraise {
    _ => fail("expected reverse to reject a number")
  }
  try render_source("{{ range(1, 3, 0) }}") catch {
    RenderError(msg) => assert_true(msg.contains("step"))
    e => raise e
  } noraise {
    _ => fail("expected an error for zero step")
  }
}
