///|
let benchmark_template = "<ul>{% for item in range(100) %}<li>{{ item }}</li>{% endfor %}</ul>"

///|
test "cold compile" (bench : @bench.T) {
  let preflight = Environment::new()
  preflight.add_template("bench.html", benchmark_template)
  bench.bench(() => {
    try {
      let environment = Environment::new()
      environment.add_template("bench.html", benchmark_template)
      bench.keep(environment)
    } catch {
      _ => bench.keep(0)
    }
  })
}

///|
test "hot cached render" (bench : @bench.T) {
  let environment = Environment::new()
  environment.add_template("bench.html", benchmark_template)
  let template = environment.get_template("bench.html")
  assert_true(template.render(Json::empty_object()).contains("<li>99</li>"))
  bench.bench(() => {
    bench.keep(template.render(Json::empty_object())) catch {
      _ => bench.keep(0)
    }
  })
}

///|
test "three-level inheritance" (bench : @bench.T) {
  let environment = Environment::new()
  environment.add_template("base.html", "<{% block body %}base{% endblock %}>")
  environment.add_template(
    "middle.html", "{% extends \"base.html\" %}{% block body %}middle({{ super() }}){% endblock %}",
  )
  environment.add_template(
    "child.html", "{% extends \"middle.html\" %}{% block body %}child({{ super() }}){% endblock %}",
  )
  let template = environment.get_template("child.html")
  assert_eq(template.render(Json::empty_object()), "<child(middle(base))>")
  bench.bench(() => {
    bench.keep(template.render(Json::empty_object())) catch {
      _ => bench.keep(0)
    }
  })
}

///|
test "large HTML escape" (bench : @bench.T) {
  let environment = Environment::new()
  environment.set_options(RenderOptions::default().with_autoescape(true))
  environment.add_template(
    "escape.html", "{% for item in range(200) %}{{ value }}{% endfor %}",
  )
  let template = environment.get_template("escape.html")
  assert_true(
    template.render({ "value": "<div class=\"x\">&</div>" }).contains("&lt;div"),
  )
  bench.bench(() => {
    bench.keep(template.render({ "value": "<div class=\"x\">&</div>" })) catch {
      _ => bench.keep(0)
    }
  })
}

///|
test "strict undefined error path" (bench : @bench.T) {
  let environment = Environment::new()
  environment.add_template("error.html", "{{ missing }}")
  let template = environment.get_template("error.html")
  bench.bench(() => {
    bench.keep(template.render(Json::empty_object())) catch {
      _ => bench.keep(0)
    }
  })
}

///|
test "report filter pipeline on 100 rows" (bench : @bench.T) {
  let env = Environment::new()
  env.add_template(
    "report", "{{ value|selectattr('id','even')|sort(attribute='id')|map(attribute='name')|join(',') }}",
  )
  let data : Array[Json] = Array::makei(100, i => {
    "id": @json.to_json(99 - i),
    "name": @json.to_json(i.to_string()),
  })
  let rows = @json.to_json(data)
  let template = env.get_template("report")
  assert_true(template.render_json(rows).has_prefix("99,97,95,"))
  bench.bench(() => {
    bench.keep(template.render_json(rows)) catch {
      _ => bench.keep(0)
    }
  })
}

///|
test "unique on 1000 distinct values" (bench : @bench.T) {
  let env = Environment::new()
  env.add_template("unique", "{{ range(1000)|unique|length }}")
  let template = env.get_template("unique")
  assert_eq(template.render(0), "1000")
  bench.bench(() => bench.keep(template.render(0)) catch { _ => bench.keep(0) })
}
