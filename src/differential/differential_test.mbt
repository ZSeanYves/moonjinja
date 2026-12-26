///|
#derive(FromJson)
struct Case {
  name : String
  template : String
  context : Json
  autoescape : Bool
}

///|
#derive(FromJson)
struct Outcome {
  name : String
  output : String
}

///|
test "shared MiniJinja fixtures render through the public API" {
  let cases : Array[Case] = @json.from_json(@json.parse(cases_json))
  let expected : Array[Outcome] = @json.from_json(@json.parse(expected_json))
  assert_false(cases.is_empty())
  assert_eq(cases.length(), expected.length())
  for i, sample in cases {
    assert_eq(sample.name, expected[i].name)
    let env = @moonjinja.Environment::new()
    env.set_options(
      @moonjinja.RenderOptions::default().with_autoescape(sample.autoescape),
    )
    env.add_template(sample.name, sample.template)
    let result = env.get_template(sample.name).render_json(sample.context)
    assert_eq(result, expected[i].output, msg=sample.name)
  }
}

///|
#derive(FromJson)
struct Fixture {
  id : Int32
  group : String
  template : String
  autoescape : Bool
  output : String?
  error : String?
  context : Json?
  spelling : String?
  strict : Bool?
  trim_blocks : Bool?
  lstrip_blocks : Bool?
}

///|
#derive(FromJson)
struct Corpus {
  context : Json
  templates : Map[String, String]
  cases : Array[Fixture]
}

///|
fn compare_case(
  env : @moonjinja.Environment,
  case_data : Fixture,
  ctx : Json,
  stream : Bool,
) -> String raise @moonjinja.JinjaError {
  env.add_template("test.j2", case_data.template)
  let template = env.get_template("test.j2")
  if !stream {
    return template.render_json(ctx)
  }
  let buf = StringBuilder()
  template.render_json_to(ctx, s => buf.write_string(s))
  buf.to_string()
}

///|
test "Jinja exact output and typed rejection, buffered and streaming" {
  let corpus : Corpus = @json.from_json(
    @json.parse(jinja_json, preserve_number_repr=true),
  )
  assert_false(corpus.cases.is_empty())
  let failed = []
  for index, sample in corpus.cases {
    assert_eq(sample.id, index + 1)
    for stream in [false, true] {
      let label = "\{sample.group} #\{sample.id} stream=\{stream} "
      let env = @moonjinja.Environment::new()
      let defaults = @moonjinja.RenderOptions::default()
      if sample.group.has_prefix("decimal") {
        env.add_decimal_globals()
      }
      let options = match sample.group {
        "decimal-compact" =>
          defaults.with_decimal_context(
            precision=4,
            rounding=HalfUp,
            emin=-5,
            emax=5,
          )
        "decimal-untrapped" =>
          defaults.with_decimal_context(precision=4, emin=-5, emax=5, traps=[])
        _ => defaults
      }
      env.set_options(
        options
        .with_autoescape(sample.autoescape)
        .with_strict_undefined(sample.strict.unwrap_or(true))
        .with_whitespace_control(
          sample.trim_blocks.unwrap_or(false),
          sample.lstrip_blocks.unwrap_or(false),
        ),
      )
      env.set_optional_loader(name => Ok(corpus.templates.get(name)))
      let ctx = sample.context.unwrap_or(corpus.context)
      try compare_case(env, sample, ctx, stream) catch {
        error => {
          let expected = match sample.error {
            Some(kind) if sample.group.has_prefix("decimal") =>
              error.stage() == Render &&
              error.message().has_prefix("Template 'test.j2': " + kind + ":")
            Some("UndefinedError") =>
              error.stage() == Render &&
              (
                error.message().contains("Undefined") ||
                error.message().contains("Unknown function")
              )
            Some("ValueError") =>
              error.stage() == Render &&
              (
                error.message().contains("Slice step") ||
                error.message().contains("Invalid character in attribute name") ||
                error.message().contains("Invalid lipsum arguments") ||
                error.message().contains("Invalid wordwrap width")
              )
            Some("RuntimeError") =>
              error.stage() == Render &&
              error.message().contains("cycler requires")
            Some("AssertionError") =>
              error.stage() == Render &&
              error.message().contains("Invalid truncate arguments")
            Some("TemplateRuntimeError") =>
              error.stage() == Render &&
              (
                error.message().contains("Unknown test") ||
                error.message().contains("Required block not overridden")
              )
            Some("ZeroDivisionError") =>
              error.stage() == Render && error.message().contains("zero")
            Some("TemplateSyntaxError") =>
              error.stage() == Parser || error.stage() == Lexer
            Some("TemplateAssertionError") =>
              error.message().contains("Unknown filter") ||
              error.message().contains("Unknown test")
            Some("TypeError" | "FilterArgumentError") =>
              error.stage() == Render &&
              error.message().to_lower().contains("argument")
            _ => false
          }
          if !expected {
            failed.push(label + error.message())
          }
        }
      } noraise {
        result =>
          if sample.output != Some(result) {
            failed.push(
              label + "unexpected output " + @json.to_json(result).stringify(),
            )
          }
      }
    }
  }
  if !failed.is_empty() {
    fail(failed.join("\n"))
  }
}

///|
fn expect_rejection(
  env : @moonjinja.Environment,
  source : String,
  ctx : Json,
  reason : String,
) -> Unit raise {
  env.add_template("invalid", source)
  try env.get_template("invalid").render_json(ctx) catch {
    RenderError(msg) =>
      assert_true(msg.contains(reason), msg=source + " produced " + msg)
    e => raise e
  } noraise {
    _ => fail("Accepted " + source)
  }
}

///|
test "built-in spellings and keyword typos are checked by actual calls" {
  let corpus : Corpus = @json.from_json(
    @json.parse(jinja_json, preserve_number_repr=true),
  )
  let env = @moonjinja.Environment::new()
  let mut keywords = 0
  let mut names = 0
  for sample in corpus.cases {
    guard sample.spelling is Some(name) else { continue }
    names += 1
    let source = sample.template
    let unknown = name + "_typo"
    if sample.group == "test" || sample.group == "filter" {
      env.add_template(
        "available",
        "{{ '" + name + "' is " + sample.group + " }}",
      )
      assert_eq(env.render("available", 0), "True", msg=name)
    }
    match sample.group {
      "filter" => {
        assert_true(source.contains("|" + name))
        expect_rejection(
          env,
          "{{ 1|" + unknown + " }}",
          corpus.context,
          "Unknown filter",
        )
      }
      "test" => {
        assert_true(
          source.contains(" is " + name) ||
          source.contains("select('" + name + "'"),
        )
        expect_rejection(
          env,
          "{{ [1]|select('" + unknown + "')|list }}",
          corpus.context,
          "Unknown test",
        )
      }
      "function" => {
        assert_true(source.contains(name + "("))
        expect_rejection(
          env,
          "{{ " + unknown + "() }}",
          corpus.context,
          "Unknown function",
        )
        // dict and namespace accept arbitrary field names.
        if name == "dict" || name == "namespace" {
          continue
        }
      }
      _ => fail("Unexpected spelling group " + sample.group)
    }
    // Mutate one argument at a time. Replacing every "n=" also changes "min=".
    for word in re"[a-z_]+=".find(source) {
      let changed = word.before().to_owned() +
        "misspelled_" +
        word.content().to_owned() +
        word.after().to_owned()
      expect_rejection(env, changed, corpus.context, "argument")
      keywords += 1
    }
  }
  assert_true(names > 0 && keywords > 0)
}
