# MoonJinja

[简体中文](README_CN.md) · [Changelog](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja renders Jinja-style templates in MoonBit from any value that implements
`ToJson`. It supports loops, filters, macros and template inheritance on Wasm,
Wasm GC, JavaScript and native targets.

## Install

The source repository has moved to [moonbit-community/moonjinja](https://github.com/moonbit-community/moonjinja).
The Mooncakes module name and import path remain `ZSeanYves/moonjinja`.

```sh
moon add ZSeanYves/moonjinja@0.5.1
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

## Decimal amounts

Pass amounts as decimal strings to preserve their digits. Enable the Decimal
globals when a template needs constructors or rounding constants.

```moonbit
let env = @moonjinja.Environment::new()
env.add_decimal_globals()
let page = env.from_string(
  "{{ price.quantize(Decimal('0.01'), rounding=ROUND_HALF_UP) }}",
)
let price = @moonjinja.Value::decimal("2.665")
println(page.render_json(Json::empty_object(), values={ "price": price })) // 2.67
```

Arithmetic defaults to 28 significant digits and half-even rounding.
See [upgrading from 0.4.0](CHANGELOG.md#upgrading-from-040) for context
settings, signals and limits.

## Porting from Python

Use `Value::integer("9007199254740993")` for large IDs. When parsing JSON,
set `preserve_number_repr=true` to keep integer digits and distinguish `2` from `2.0`.
Expose fields and methods with `Value::record` and register
[extensions](CHANGELOG.md#upgrading-from-030) in MoonBit. MoonJinja does not execute Python code.
