# MoonJinja

[简体中文](README_CN.md)

MoonJinja is a runtime Jinja-style template engine for MoonBit. Version 0.2
uses an `Environment` registry, accepts any `ToJson` value, caches compiled
templates, and runs on wasm, wasm-gc, JavaScript, and native targets.

## Install

The command below becomes valid after the `0.2.0` release candidate is
published to mooncakes.io. The repository itself is currently the source of
truth for the unreleased version.

```bash
moon add ZSeanYves/moonjinja@0.2.0
```

Add the package to `moon.pkg`:

```moonbit
import {
  "ZSeanYves/moonjinja",
}
```

## Quick Start

```moonbit
fn render_page() -> String raise Error {
  let environment = @moonjinja.Environment::new()
  environment.set_options(
    @moonjinja.RenderOptions::default().with_autoescape(true),
  )
  environment.add_template(
    "hello.html",
    "Hello {{ user.name | upper }}!",
  )
  environment.render("hello.html", {
    "user": { "name": "MoonBit" },
  })
}
```

The complete executable example is in `src/examples/basic`:

```bash
moon run src/examples/basic
```

## Loading Templates

Templates can be registered directly or resolved by an application-owned
loader. The core package does not access the filesystem.

```moonbit
let environment = @moonjinja.Environment::new()
environment.set_loader(name => {
  match name {
    "layout.html" => Ok("<{% block body %}{% endblock %}>")
    "page.html" => Ok(
      "{% extends \"layout.html\" %}" +
      "{% block body %}{{ message }}{% endblock %}",
    )
    _ => Err("template not found: " + name)
  }
})
let output = environment.render("page.html", { "message": "Ready" })
```

Loader results and parsed templates are cached. Replacing the loader
invalidates loader-owned entries while preserving templates added with
`add_template`. `reload_template` refreshes one loader entry, `clear_cache`
reparses all registered sources, and a cache capacity of zero disables loader
source snapshots as well as parsed-template caching.

For development reloads, `set_versioned_loader` returns `(source, version)`;
the environment recompiles only when the version token changes.

## Extensions

Built-ins and user extensions use the same registry contracts:

```moonbit
environment.add_filter("surround", (value, args) => {
  let marker = match args {
    [first, ..] => first.to_display_string()
    [] => "*"
  }
  Ok(@moonjinja.Value::StrValue(
    marker + value.to_display_string() + marker,
  ))
})
environment.add_function("answer", _ =>
  Ok(@moonjinja.Value::IntValue(42)))
environment.add_test("positive", (value, _) =>
  match value {
    @moonjinja.Value::IntValue(number) => Ok(number > 0)
    _ => Err("positive expects an integer")
  })
```

Context-aware variants accept keyword arguments and receive the logical
template name, autoescape state, and sandbox state through
`ExtensionContext`. Values are deep-copied at the callback boundary.

## Supported Syntax

- Variables, dotted lookup, indexing, list/map literals, arithmetic, `**`,
  `~`, chained comparisons, value-preserving `and`/`or`, inline conditionals,
  `in`, and `is` tests.
- `if`/`elif`/`else`, `for`/`else`, loop metadata, `break`, and `continue`.
- `set`, scoped `with`, `include` with or without context, and raw blocks.
- `macro`, default parameters, `call`/`caller`, `import`, and `from import`.
- Multi-level `extends`, `block`, `super()`, and `self.block()`.
- Explicit `-` whitespace markers plus environment-level `trim_blocks` and
  `lstrip_blocks`.

Built-in filters include `upper`, `lower`, `trim`, `split`, `safe`, `escape`
(`e`), `length`, `default`, `join`, `replace`, `first`, `last`, `reverse`,
`abs`, `string`, `capitalize`, `title`, `wordcount`, `sum`, `min`, `max`,
`unique`, `sort`, `keys`, `values`, and `items`. Built-in functions include
`range`, `list`, `dict`, and `namespace`.

## Safety And Limits

Enable autoescape for HTML output. `escape` always encodes unsafe text and
returns a safe string; `safe` must only be used with trusted HTML.

`RenderOptions` configures strict undefined values, whitespace behavior, fuel,
parser/renderer/include depth, UTF-8 output and source byte limits, cache
capacity, and maximum `range` allocation.
Template names reject absolute paths, drive-letter paths, and `..` segments.
Include and inheritance cycles are rejected.

`with_sandbox(true)` forces autoescape, rejects `safe`, and denies custom
extensions unless explicitly admitted with `allow_extension_in_sandbox`.
Host callbacks and loaders remain trusted application code and need an outer
process/container boundary when templates are fully untrusted.

`CompiledTemplate::render_to` streams output chunks to a callback without
building the complete result string.

## Validation

```bash
moon fmt --check
moon check --target all --deny-warn
moon test --target all --deny-warn
moon bench --target native --release --deny-warn
```

See [compatibility](docs/COMPATIBILITY.md),
[0.2 migration](docs/MIGRATION_0.2.md), and
[performance](docs/PERFORMANCE.md) for detailed behavior.

## License

Apache-2.0.
