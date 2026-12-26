# MoonJinja

[简体中文](README_CN.md) · [Changelog](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja renders Jinja-style templates in MoonBit from any value that implements
`ToJson`. It supports loops, filters, macros and template inheritance on Wasm,
Wasm GC, JavaScript and native targets.

## Install

```sh
moon add ZSeanYves/moonjinja@0.2.1
```

Add the import to your executable package’s `moon.pkg`.

```moonbit
import {
  "ZSeanYves/moonjinja",
}
```

## Render HTML

```moonbit
fn main {
  let env = @moonjinja.Environment::new()
  env.set_options(@moonjinja.RenderOptions::default().with_autoescape(true))
  env.add_template("hello.html", "<p>Hello, {{ name | upper }}!</p>")
  println(env.render("hello.html", { "name": "Tom & Jerry" }))
}
```

```html
<p>Hello, TOM &amp; JERRY!</p>
```

Reuse `env` to render the same template with different data. By default, missing
variables raise an error and HTML autoescaping is off. Use trusted templates
and pass user input as data. In 0.2.1, avoid using `replace` to insert user
input into HTML marked `safe`.

## Migrating Jinja templates on `main`

These APIs are [unreleased](CHANGELOG.md#unreleased). Use `@moonjinja.render(source, data)`
for a single render or compile once with `env.from_string(source)`.

```moonbit
let env = @moonjinja.Environment::new(options=@moonjinja.RenderOptions::jinja())
env.add_global("site", "Moon")
let page = env.from_string("{{ site }} / {{ name }}")
println(page.render({ "name": "Ada" })) // Moon / Ada
```

`jinja()` prints missing variables as empty strings and removes one final
newline. Set `with_autoescape(true)` for HTML. All 99 Jinja 3.1.6 built-in
names have test cases. Check output when templates rely on Python objects,
custom extensions or numeric precision.
