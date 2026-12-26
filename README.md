# MoonJinja

[简体中文](README_CN.md)

MoonJinja is a runtime Jinja-style template engine for MoonBit. Version 0.2
uses an `Environment` registry, accepts any `ToJson` value, caches compiled
templates, and runs on wasm, wasm-gc, JavaScript, and native targets.

Start with trusted templates and JSON-shaped data. For an existing Jinja
project, check the [compatibility matrix](docs/COMPATIBILITY.md) and compare
rendered outputs before migrating. Strict undefined handling is on by default.
HTML autoescaping is off by default.

## Install
```bash
moon add ZSeanYves/moonjinja@0.2.1
```

This installs the July release. The fixes under [Unreleased](CHANGELOG.md)
are only in the source tree. In 0.2.1, avoid replacing placeholders in safe
HTML with untrusted values, even when autoescaping is enabled.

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
`add_template`. `reload_template` invalidates one entry. In this tree,
`clear_cache` and `set_options` discard parsed templates and loader results.
A capacity of zero disables both caches.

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

- Variables, chained lookup, negative indices, slices, list/map literals, arithmetic, `**`,
  `~`, chained comparisons, value-preserving `and`/`or`, inline conditionals,
  `in`, and `is` tests.
- `if`/`elif`/`else`, filtered loops, unpacking, loop metadata, `break`, and `continue`.
- `set` and block capture, namespace assignment, scoped `with`, static includes,
  `filter`, `autoescape`, and raw blocks.
- `macro`, default parameters, `call`/`caller`, `import`, and `from import`.
- Multi-level `extends`, `block`, `super()`, and `self.block()`.
- Explicit `-` whitespace markers plus environment-level `trim_blocks` and
  `lstrip_blocks`.

Built-in filters include `upper`, `lower`, `trim`, `split`, `safe`, `escape`
(`e`), `length`, `default`, `join`, `replace`, `first`, `last`, `reverse`,
`abs`, `string`, `capitalize`, `title`, `wordcount`, `sum`, `min`, `max`,
`unique`, `sort`, `keys`, `values`, `items`, `map`, `selectattr`, `rejectattr`,
`select`, `reject`, `list`, `format`, and `tojson`.

The source tree has an executable example for each of Jinja 3.1.6's 54 filter
names, 39 test names and 6 default globals. Use `groupby` for grouped loops,
`cycler` for alternating values and `joiner` for separators across calls.
See the [compatibility notes](docs/COMPATIBILITY.md) for limits on Python
object access, formatting and HTML handling. Extensions that exhaustively
match `Value` must handle the new opaque `ObjectValue` variant.

## Safety And Limits

Enable autoescape for HTML output. `escape` encodes unsafe text and returns a
safe string. Use `safe` only with trusted HTML. Review the
[security model](docs/SECURITY.md) before accepting external templates.

`RenderOptions` configures strict undefined values, whitespace behavior, fuel,
parser/renderer/include depth, UTF-8 output and source byte limits, cache
capacity, and maximum `range` allocation.
Template names reject absolute paths, drive-letter paths, and `..` segments.
Include and inheritance cycles are rejected.

`with_sandbox(true)` forces autoescape, rejects `safe`, and denies custom
extensions by default. Approve individual registrations using
`allow_filter_in_sandbox`, `allow_test_in_sandbox`, or `allow_function_in_sandbox`.
Host callbacks and loaders remain trusted application code and need an outer
process/container boundary when templates are fully untrusted.

`CompiledTemplate::render_to` streams output chunks to a callback without
building the complete result string.

## Validation

The source tree is tested with MoonBit 1.0.0-rc3. Unicode case mapping and
word counting use `moonbit-community/ucd@0.5.2`. The `striptags` filter decodes
entities with `Arcelyth/html_escape@0.3.6`. Python and Rust are only
needed to verify the upstream references.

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
