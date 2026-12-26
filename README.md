# MoonJinja

[简体中文](README_CN.md) · [Changelog](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja renders Jinja-style templates in MoonBit from any value that implements
`ToJson`. It supports loops, filters, macros and template inheritance on Wasm,
Wasm GC, JavaScript and native targets.

## Install

```sh
moon add ZSeanYves/moonjinja@0.4.0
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

## Porting from Python

Pass typed values with `page.render_json(data, values=...)`. Use
`Value::decimal("19.9900")` for money and `Value::integer("9007199254740993")`
for large IDs. When parsing JSON, set `preserve_number_repr=true` to keep integer
digits and distinguish `2` from `2.0`.

Expose fields and methods with `Value::record` and register extensions in
MoonBit. See the [migration notes](CHANGELOG.md#upgrading-from-030) for supported
operations and limits. MoonJinja does not execute Python code.
