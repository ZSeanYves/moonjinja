///|
test "environment: renders ToJson context and built-in functions" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "hello.html", "Hello {{ name | upper }}:{% for i in range(3) %}{{ i }}{% endfor %}",
  )
  let output = environment.render("hello.html", { "name": "MoonBit" })
  assert_eq(output, "Hello MOONBIT:012")
}

///|
test "environment: custom filters and functions are registered" {
  let environment = @moonjinja.Environment::new()
  environment.add_filter("surround", (value, args) => {
    let marker = match args {
      [marker, ..] => marker.to_display_string()
      [] => "*"
    }
    Ok(StrValue(marker + value.to_display_string() + marker))
  })
  environment.add_function("answer", _args => Ok(IntValue(42)))
  environment.add_template("custom.html", "{{ answer() | surround(\"!\") }}")
  let output = environment.render("custom.html", Json::empty_object())
  assert_eq(output, "!42!")
}

///|
test "environment: loader resolves include and caches parsed templates" {
  let loads : Ref[Int32] = { val: 0, }
  let environment = @moonjinja.Environment::new()
  environment.set_loader(name => {
    loads.val += 1
    match name {
      "page.html" => Ok("A{% include \"part.html\" %}B")
      "part.html" => Ok("{{ value }}")
      _ => Err("missing template: " + name)
    }
  })
  let first = environment.render("page.html", { "value": "X" })
  let second = environment.render("page.html", { "value": "Y" })
  assert_eq(first, "AXB")
  assert_eq(second, "AYB")
  assert_eq(loads.val, 2)
}

///|
test "environment: undefined policy can be lenient" {
  let environment = @moonjinja.Environment::new()
  let options = @moonjinja.RenderOptions::default().with_strict_undefined(false)
  environment.set_options(options)
  environment.add_template("undefined.html", "[{{ missing }}]")
  let output = environment.render("undefined.html", Json::empty_object())
  assert_eq(output, "[]")
}

///|
test "environment: multi-level inheritance and super" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("base.html", "<{% block body %}base{% endblock %}>")
  environment.add_template(
    "middle.html", "{% extends \"base.html\" %}{% block body %}middle({{ super() }}){% endblock %}",
  )
  environment.add_template(
    "child.html", "{% extends \"middle.html\" %}{% block body %}child({{ super() }}){% endblock %}",
  )
  let output = environment.render("child.html", Json::empty_object())
  assert_eq(output, "<child(middle(base))>")
}

///|
test "environment: loop metadata is scoped" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "loop.html", "{% for item in range(3) %}{{ loop.index }}={{ item }}{% if not loop.last %},{% endif %}{% endfor %}",
  )
  let output = environment.render("loop.html", Json::empty_object())
  assert_eq(output, "1=0,2=1,3=2")
}

///|
test "environment: output and recursion limits fail closed" {
  let output_limited = @moonjinja.Environment::new()
  output_limited.set_options(
    @moonjinja.RenderOptions::default().with_limits(1000, 8, 3),
  )
  output_limited.add_template("large.html", "1234")
  try output_limited.render("large.html", Json::empty_object()) catch {
    RenderError(message) => assert_true(message.contains("output size"))
    error => raise error
  } noraise {
    _ => fail("expected output limit")
  }

  let recursive = @moonjinja.Environment::new()
  recursive.set_options(
    @moonjinja.RenderOptions::default().with_limits(1000, 3, 1000),
  )
  recursive.add_template(
    "a", "{% macro again() %}{{ again() }}{% endmacro %}{{ again() }}",
  )
  try recursive.render("a", Json::empty_object()) catch {
    RenderError(message) => assert_true(message.contains("recursion"))
    error => raise error
  } noraise {
    _ => fail("expected recursion limit")
  }
}

///|
test "environment: macros support defaults and call blocks" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "macros.html",
    "{% macro panel(title, kind=\"info\") %}" +
    "<section class=\"{{ kind }}\"><h1>{{ title }}</h1>{{ caller() }}</section>" +
    "{% endmacro %}" +
    "{% call panel(\"Notice\") %}<p>Body</p>{% endcall %}",
  )
  let output = environment.render("macros.html", Json::empty_object())
  assert_eq(
    output, "<section class=\"info\"><h1>Notice</h1><p>Body</p></section>",
  )
}

///|
test "environment: import and from import expose macros" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "forms.html", "{% macro input(name, kind=\"text\") %}<input type=\"{{ kind }}\" name=\"{{ name }}\">{% endmacro %}",
  )
  environment.add_template(
    "imports.html",
    "{% import \"forms.html\" as forms %}" +
    "{{ forms.input(\"user\") }}|" +
    "{% from \"forms.html\" import input %}" +
    "{{ input(\"password\", \"password\") }}",
  )
  let output = environment.render("imports.html", Json::empty_object())
  assert_eq(
    output, "<input type=\"text\" name=\"user\">|<input type=\"password\" name=\"password\">",
  )
}

///|
test "environment: elif and for else follow Jinja control flow" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "control.html",
    "{% if score > 90 %}A{% elif score > 60 %}B{% else %}C{% endif %}|" +
    "{% for item in range(0) %}{{ item }}{% else %}empty{% endfor %}",
  )
  assert_eq(environment.render("control.html", { "score": 70 }), "B|empty")
}

///|
test "environment: include can isolate the caller context" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("part.html", "[{{ value | default(\"missing\") }}]")
  environment.add_template(
    "include.html", "{% include \"part.html\" %}|{% include \"part.html\" without context %}",
  )
  assert_eq(
    environment.render("include.html", { "value": "visible" }),
    "[visible]|[missing]",
  )
}

///|
test "parser: break and continue require a loop" {
  let environment = @moonjinja.Environment::new()
  let mut failed = false
  environment.add_template("invalid.html", "{% break %}") catch {
    _ => failed = true
  }
  assert_true(failed)
}

///|
test "environment: configured block whitespace is applied before parsing" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_whitespace_control(true, true),
  )
  environment.add_template(
    "whitespace.html", "A\n  {% if true %}\n  B\n  {% endif %}\nC",
  )
  assert_eq(
    environment.render("whitespace.html", Json::empty_object()),
    "A\n  B\nC",
  )
}

///|
test "expressions: list map string indexing and decimal arithmetic" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "expressions.html",
    "{{ [\"zero\", \"one\"][1] }}|{{ {name: \"MoonBit\"}[\"name\"] }}|" +
    "{{ \"abc\"[2] }}|{{ 1.5 + 2.25 }}",
  )
  assert_eq(
    environment.render("expressions.html", Json::empty_object()),
    "one|MoonBit|c|3.75",
  )
}

///|
test "lexer: raw blocks preserve template syntax as text" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "raw.html", "A{% raw %}{{ untouched }}{% if hidden %}X{% endif %}{% endraw %}B",
  )
  assert_eq(
    environment.render("raw.html", Json::empty_object()),
    "A{{ untouched }}{% if hidden %}X{% endif %}B",
  )
}

///|
test "parser: every truncated template prefix returns or raises without panic" {
  let samples = [
    "{{ user.name | default(\"x\") }}", "{% if value %}yes{% elif other %}other{% else %}no{% endif %}",
    "{% for item in [1, 2] %}{{ item }}{% else %}empty{% endfor %}", "{% macro card(title=\"x\") %}{{ title }}{% endmacro %}",
  ]
  for sample_index, sample in samples {
    let chars = sample.to_array()
    for prefix_length in 0..<(chars.length() + 1) {
      let prefix_chars : Array[Char] = []
      for char_index in 0..<prefix_length {
        prefix_chars.push(chars[char_index])
      }
      let environment = @moonjinja.Environment::new()
      ignore(
        environment.add_template(
          "truncated-" + sample_index.to_string(),
          String::from_array(prefix_chars),
        ),
      ) catch {
        _ => ()
      }
    }
  }
}

///|
test "environment: include context is copied and include cycles are explicit" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "part.html", "{% set value = \"inside\" %}{{ value }}",
  )
  environment.add_template(
    "page.html", "{% set value = \"outside\" %}{% include \"part.html\" %}|{{ value }}",
  )
  assert_eq(
    environment.render("page.html", Json::empty_object()),
    "inside|outside",
  )
  environment.add_template("cycle-a.html", "{% include \"cycle-b.html\" %}")
  environment.add_template("cycle-b.html", "{% include \"cycle-a.html\" %}")
  let mut failed = false
  ignore(environment.render("cycle-a.html", Json::empty_object())) catch {
    _ => failed = true
  }
  assert_true(failed)
}

///|
test "environment: self renders the effective inherited block" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "layout.html", "{% block title %}Base{% endblock %}|{{ self.title() }}",
  )
  environment.add_template(
    "self-child.html", "{% extends \"layout.html\" %}{% block title %}Child{% endblock %}",
  )
  assert_eq(
    environment.render("self-child.html", Json::empty_object()),
    "Child|Child",
  )
}

///|
test "environment: loader replacement invalidates only loader-owned cache" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("registered.html", "registered")
  environment.set_loader(_ => Ok("first"))
  assert_eq(environment.render("loaded.html", Json::empty_object()), "first")
  environment.set_loader(_ => Ok("second"))
  assert_eq(environment.render("loaded.html", Json::empty_object()), "second")
  assert_eq(
    environment.render("registered.html", Json::empty_object()),
    "registered",
  )
}

///|
test "environment: empty templates and explicit cache invalidation are valid" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("empty.html", "")
  assert_eq(environment.render("empty.html", Json::empty_object()), "")
  environment.clear_cache()
  assert_eq(environment.render("empty.html", Json::empty_object()), "")
  environment.remove_template("empty.html")
  let mut failed = false
  ignore(environment.render("empty.html", Json::empty_object())) catch {
    _ => failed = true
  }
  assert_true(failed)
}

///|
test "expressions: built-in and custom tests plus membership operators" {
  let environment = @moonjinja.Environment::new()
  environment.add_test("positive", (value, _args) => {
    match value {
      IntValue(number) => Ok(number > 0)
      _ => Err("positive expects an integer")
    }
  })
  environment.add_template(
    "tests.html",
    "{{ missing is not defined }}|{{ 3 is odd }}|{{ 4 is positive }}|" +
    "{{ 3 in [1, 3] }}|{{ \"z\" not in \"MoonBit\" }}|" +
    "{{ \"name\" in {name: \"MoonBit\"} }}",
  )
  assert_eq(
    environment.render("tests.html", Json::empty_object()),
    "True|True|True|True|True|True",
  )
}

///|
test "environment: template and range allocation limits fail closed" {
  let source_limited = @moonjinja.Environment::new()
  source_limited.set_options(
    @moonjinja.RenderOptions::default().with_compile_limits(3, 100),
  )
  let mut source_failed = false
  source_limited.add_template("large.html", "1234") catch {
    _ => source_failed = true
  }
  assert_true(source_failed)

  let range_limited = @moonjinja.Environment::new()
  range_limited.set_options(
    @moonjinja.RenderOptions::default().with_compile_limits(1000, 3),
  )
  range_limited.add_template("range.html", "{{ range(4) | length }}")
  let mut range_failed = false
  ignore(range_limited.render("range.html", Json::empty_object())) catch {
    _ => range_failed = true
  }
  assert_true(range_failed)
}

///|
test "errors: public stage and diagnostic context are preserved" {
  let environment = @moonjinja.Environment::new()
  try
    environment.add_template("broken.html", "line one\n{{ \"unterminated }}")
  catch {
    LexerError(message) => {
      assert_eq(
        @moonjinja.JinjaError::LexerError(message).stage(),
        @moonjinja.ErrorStage::Lexer,
      )
      assert_true(message.contains("broken.html"))
      assert_true(message.contains("2:"))
    }
    _ => fail("expected LexerError")
  } noraise {
    _ => fail("expected lexer error")
  }
}

///|
test "compatibility: Jinja arithmetic and boolean operators preserve values" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "operators.html", "{{ 7 / 2 }}|{{ -7 // 2 }}|{{ -7 % 2 }}|{{ \"left\" and \"right\" }}|{{ \"\" or \"fallback\" }}",
  )
  assert_eq(
    environment.render("operators.html", Json::empty_object()),
    "3.5|-4|1|right|fallback",
  )
}

///|
test "compatibility: every non-empty string is truthy" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "truthy.html", "{% if value %}yes{% else %}no{% endif %}",
  )
  assert_eq(environment.render("truthy.html", { "value": "false" }), "yes")
}

///|
test "whitespace: lstrip only removes indentation at the start of a line" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_whitespace_control(false, true),
  )
  environment.add_template(
    "lstrip.html", "prefix   {% if true %}A{% endif %}\n   {% if true %}B{% endif %}",
  )
  assert_eq(
    environment.render("lstrip.html", Json::empty_object()),
    "prefix   A\nB",
  )
}

///|
test "inheritance: leading output before extends is retained" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "base-leading.html", "<{% block body %}base{% endblock %}>",
  )
  environment.add_template(
    "child-leading.html", "lead{% extends \"base-leading.html\" %}{% block body %}child{% endblock %}",
  )
  assert_eq(
    environment.render("child-leading.html", Json::empty_object()),
    "lead<child>",
  )
}

///|
test "inheritance: nested blocks override and duplicate blocks are rejected" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "nested-base.html", "{% if true %}[{% block body %}base{% endblock %}]{% endif %}",
  )
  environment.add_template(
    "nested-child.html", "{% extends \"nested-base.html\" %}{% block body %}child{% endblock %}",
  )
  assert_eq(
    environment.render("nested-child.html", Json::empty_object()),
    "[child]",
  )
  let mut failed = false
  environment.add_template(
    "duplicate.html", "{% block body %}one{% endblock %}{% block body %}two{% endblock %}",
  ) catch {
    _ => failed = true
  }
  assert_true(failed)
}

///|
test "environment: compiled template keeps its parsed root after replacement" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("stable.html", "first")
  let compiled = environment.get_template("stable.html")
  environment.add_template("stable.html", "second")
  assert_eq(compiled.render(Json::empty_object()), "first")
  assert_eq(environment.render("stable.html", Json::empty_object()), "second")
}

///|
test "compatibility: concat power conditional and comparison chains" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "modern-expr.html", "{{ \"answer=\" ~ 42 }}|{{ 2 ** 3 ** 2 }}|{{ \"yes\" if enabled else \"no\" }}|{{ 1 < 2 < 3 }}|{{ 1 < 2 > 3 }}",
  )
  assert_eq(
    environment.render("modern-expr.html", { "enabled": true }),
    "answer=42|64|yes|True|False",
  )
}

///|
test "limits: source and output sizes count UTF-8 bytes" {
  let source_environment = @moonjinja.Environment::new()
  source_environment.set_options(
    @moonjinja.RenderOptions::default().with_compile_limits(3, 100),
  )
  let mut source_failed = false
  source_environment.add_template("unicode-source.html", "你好") catch {
    _ => source_failed = true
  }
  assert_true(source_failed)

  let output_environment = @moonjinja.Environment::new()
  output_environment.set_options(
    @moonjinja.RenderOptions::default().with_limits(100, 32, 3),
  )
  output_environment.add_template("unicode-output.html", "{{ value }}")
  let mut output_failed = false
  ignore(
    output_environment.render("unicode-output.html", { "value": "你好" }),
  ) catch {
    _ => output_failed = true
  }
  assert_true(output_failed)
}

///|
test "limits: parser and multi-template depth fail closed" {
  let parser_environment = @moonjinja.Environment::new()
  parser_environment.set_options(
    @moonjinja.RenderOptions::default().with_structural_limits(2, 2),
  )
  let mut parser_failed = false
  parser_environment.add_template("deep-expression.html", "{{ [[[1]]] }}") catch {
    _ => parser_failed = true
  }
  assert_true(parser_failed)

  parser_environment.add_template("leaf.html", "leaf")
  parser_environment.add_template("middle.html", "{% include \"leaf.html\" %}")
  parser_environment.add_template("root.html", "{% include \"middle.html\" %}")
  let mut include_failed = false
  ignore(parser_environment.render("root.html", Json::empty_object())) catch {
    _ => include_failed = true
  }
  assert_true(include_failed)
}

///|
test "cache: zero capacity recompiles loader-owned templates" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_cache_capacity(0),
  )
  let loads : Ref[Int32] = { val: 0, }
  environment.set_loader(name => {
    loads.val += 1
    if name == "dynamic.html" {
      Ok("load-" + loads.val.to_string())
    } else {
      Err("missing")
    }
  })
  assert_eq(environment.render("dynamic.html", Json::empty_object()), "load-1")
  assert_eq(environment.render("dynamic.html", Json::empty_object()), "load-2")
}

///|
test "extensions: context keyword arguments and value isolation" {
  let environment = @moonjinja.Environment::new()
  environment.add_context_function("describe", (extension, _, keywords) => {
    let prefix = match keywords.get("prefix") {
      Some(StrValue(value)) => value
      _ => ""
    }
    Ok(
      StrValue(
        prefix +
        extension.template_name() +
        ":" +
        extension.autoescape().to_string(),
      ),
    )
  })
  environment.add_context_filter("mutate", (_, value, _, _) => {
    match value {
      ListValue(items) => {
        items[0] = StrValue("changed")
        Ok(items[0])
      }
      _ => Err("expected a list")
    }
  })
  environment.add_template(
    "extensions.txt", "{{ describe(prefix=\"at:\") }}|{{ values|mutate }}|{{ values[0] }}",
  )
  assert_eq(
    environment.render("extensions.txt", { "values": ["original"] }),
    "at:extensions.txt:false|changed|original",
  )
}

///|
test "environment: suffix autoescape reload and streaming output" {
  let environment = @moonjinja.Environment::new()
  environment.set_autoescape_callback(name => name.has_suffix(".html"))
  let source : Ref[String] = { val: "<{{ value }}>", }
  environment.set_loader(_ => Ok(source.val))
  let template = environment.get_template("page.html")
  let chunks : Array[String] = []
  template.render_to({ "value": "<unsafe>" }, chunk => chunks.push(chunk))
  assert_eq(chunks.join(""), "<&lt;unsafe&gt;>")

  source.val = "updated"
  assert_eq(environment.render("page.html", { "value": "" }), "<>")
  environment.reload_template("page.html")
  assert_eq(environment.render("page.html", Json::empty_object()), "updated")
  // Previously compiled handles remain immutable across loader refreshes.
  assert_eq(template.render({ "value": "safe" }), "<safe>")
}

///|
test "whitespace: raw tags honor explicit trim markers" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "raw-trim.html", "before   {%- raw -%}\n  {{ untouched }}  \n{%- endraw -%}   after",
  )
  assert_eq(
    environment.render("raw-trim.html", Json::empty_object()),
    "before{{ untouched }}after",
  )
}

///|
test "property: generated template text never panics" {
  let alphabet = [
    '{', '}', '%', '#', '[', ']', '(', ')', '\'', '"', '|', '~', 'a', '0', ' ', '\n',
    '你',
  ]
  let environment = @moonjinja.Environment::new()
  let mut state = 17
  for case_index in 0..<512 {
    let chars : Array[Char] = []
    let length = case_index % 48
    for _ in 0..<length {
      state = (state * 251 + 17) % 65521
      chars.push(alphabet[state % alphabet.length()])
    }
    let source = String::from_array(chars)
    environment.add_template("generated.html", source) catch {
      _ => continue
    }
    ignore(environment.render("generated.html", Json::empty_object())) catch {
      _ => ()
    }
  }
}

///|
test "sandbox: forces escaping and restricts extension execution" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_sandbox(true),
  )
  environment.add_function("secret", _ => Ok(StrValue("<secret>")))
  environment.add_template("sandbox.html", "{{ value }}|{{ secret() }}")
  let mut denied = false
  ignore(environment.render("sandbox.html", { "value": "<value>" })) catch {
    _ => denied = true
  }
  assert_true(denied)

  environment.allow_extension_in_sandbox("secret")
  assert_eq(
    environment.render("sandbox.html", { "value": "<value>" }),
    "&lt;value&gt;|&lt;secret&gt;",
  )
  environment.add_template("unsafe-filter.html", "{{ value|safe }}")
  let mut safe_denied = false
  ignore(environment.render("unsafe-filter.html", { "value": "<value>" })) catch {
    _ => safe_denied = true
  }
  assert_true(safe_denied)
}

///|
test "features: optional language groups fail during compilation" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_features(false, false, false),
  )
  for
    source in [
      "{% macro value() %}x{% endmacro %}", "{% include \"other.html\" %}", "{% for value in [1] %}{% break %}{% endfor %}",
    ] {
    let mut failed = false
    environment.add_template("disabled.html", source) catch {
      _ => failed = true
    }
    assert_true(failed)
  }
}

///|
test "errors: diagnostics expose source spans and include trace" {
  let environment = @moonjinja.Environment::new()
  environment.add_template("included-error.html", "{{ missing }}")
  environment.add_template(
    "root-error.html", "{% include \"included-error.html\" %}",
  )
  try environment.render("root-error.html", Json::empty_object()) catch {
    error => {
      let diagnostic = error.diagnostic()
      assert_eq(diagnostic.stage(), @moonjinja.ErrorStage::Render)
      assert_eq(diagnostic.template_trace(), [
        "root-error.html", "included-error.html",
      ])
      assert_eq(diagnostic.template_name(), Some("included-error.html"))
    }
  } noraise {
    _ => fail("expected an undefined variable error in the included template")
  }

  try
    environment.add_template("located-error.html", "line one\n{{ ( }}")
  catch {
    error => {
      guard error.diagnostic().span() is Some(span) else {
        fail("expected source span")
      }
      assert_eq(span.line, 2)
      assert_true(span.start > 0)
    }
  } noraise {
    _ => fail("expected an unmatched parenthesis error")
  }
}

///|
test "loader: version token automatically refreshes environment renders" {
  let environment = @moonjinja.Environment::new()
  let source : Ref[String] = { val: "first", }
  let version : Ref[String] = { val: "1", }
  let loads : Ref[Int32] = { val: 0, }
  environment.set_versioned_loader(_ => {
    loads.val += 1
    Ok((source.val, version.val))
  })
  let compiled = environment.get_template("versioned.html")
  assert_eq(environment.render("versioned.html", Json::empty_object()), "first")
  source.val = "second"
  // An unchanged token preserves the compiled source.
  assert_eq(environment.render("versioned.html", Json::empty_object()), "first")
  version.val = "2"
  assert_eq(
    environment.render("versioned.html", Json::empty_object()),
    "second",
  )
  assert_eq(compiled.render(Json::empty_object()), "first")
  assert_true(loads.val >= 4)
}

///|
test "whitespace: environment controls do not rewrite raw contents" {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_whitespace_control(true, true),
  )
  environment.add_template(
    "raw-environment.html", "{% raw %}\n  {% if true %}\nX\n{% endraw %}\nafter",
  )
  assert_eq(
    environment.render("raw-environment.html", Json::empty_object()),
    "\n  {% if true %}\nX\nafter",
  )
}

///|
test "whitespace: comment tags honor explicit trim markers" {
  let environment = @moonjinja.Environment::new()
  environment.add_template(
    "comment-trim.html", "before   {#- hidden -#}   after",
  )
  assert_eq(
    environment.render("comment-trim.html", Json::empty_object()),
    "beforeafter",
  )
}
