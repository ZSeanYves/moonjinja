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

## Jinja compatibility

The current source tests all 99 built-in names from Jinja 3.1.6. Some features
are [unreleased](CHANGELOG.md#unreleased). Check your templates before migrating,
especially those that rely on Python object attributes or number formatting.
