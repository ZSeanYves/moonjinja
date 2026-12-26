# MoonJinja

[简体中文](README_CN.md) · [Changelog](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja renders Jinja-style templates in MoonBit from any value that implements
`ToJson`. It supports loops, filters, macros and template inheritance on Wasm,
Wasm GC, JavaScript and native targets.

## Install

```sh
moon add ZSeanYves/moonjinja@0.3.0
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
  let html = @moonjinja.render(
    "<p>Hello, {{ name | upper }}!</p>",
    { "name": "Tom & Jerry" },
    options=@moonjinja.RenderOptions::default().with_autoescape(true),
  )
  println(html)
}
```

```html
<p>Hello, TOM &amp; JERRY!</p>
```

By default, missing variables raise an error and HTML autoescaping is off.
Use trusted templates and pass user input as data.

## Reuse a template

Compile once with `env.from_string` and call `page.render` with different data.

```moonbit
let env = @moonjinja.Environment::new(options=@moonjinja.RenderOptions::jinja())
env.add_global("site", "Moon")
let page = env.from_string("{{ site }} / {{ name }}")
println(page.render({ "name": "Ada" })) // Moon / Ada
```

`RenderOptions::jinja()` prints missing variables as empty strings and strips
one trailing newline. All 99 Jinja 3.1.6 built-in names have test cases.
When [upgrading from 0.2.1](CHANGELOG.md#upgrading-from-021), check templates
that rely on Python objects, custom extensions or numeric precision.
