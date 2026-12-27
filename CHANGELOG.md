# Changelog

## 0.5.1 - 2026-12-27

Updated the repository link and installation instructions after the move to
[moonbit-community/moonjinja](https://github.com/moonbit-community/moonjinja).
The Mooncakes module name and import path remain `ZSeanYves/moonjinja`.
The API and runtime behavior are unchanged.

## 0.5.0 - 2026-12-27

### Upgrading from 0.4.0

Decimal arithmetic now uses [moonbit-community/decimal](https://github.com/moonbit-community/decimal)
with Python's default precision of 28 significant digits and half-even rounding.
Construction from text stays exact. Recurring division now rounds to the
current precision. Review snapshots for long coefficients, negative rounding
precision and decimals in containers. To serialize an amount as a JSON string,
use `{{ amount|string|tojson }}`. Applying `tojson` directly raises a type error.

### Decimal contexts

Set precision and traps with `with_decimal_context`. The default traps are
`InvalidOperation`, `DivisionByZero` and `Overflow`.

```moonbit
let options = @moonjinja.RenderOptions::default().with_decimal_context(precision=8)
let env = @moonjinja.Environment::new(options~)
env.add_decimal_globals()
let page = env.from_string(
  "{{ (total / 3).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP) }}",
)
let flags = []
let text = page.render_json(
  Json::empty_object(),
  values={ "total": @moonjinja.Value::decimal("100.00") },
  decimal_flags=flags,
)
println(text) // 33.33
println(flags.contains(Inexact)) // true
```

- Register the constructor, rounding constants, signals, `Context` and
  `getcontext` with `add_decimal_globals`. Typed inputs and instance methods
  also work without these globals. Extensions can use `Value::from_decimal`
  and `Value::as_decimal` to preserve the underlying value.
- Each render has independent flags and traps. Both JSON rendering methods
  accept an array for collecting signals, including on failure.
  `with_decimal_context(traps=[])` allows non-trapping results. The sandbox
  prevents templates from clearing flags or traps.
- Decimal inputs preserve signed zeros, exponents, NaN payloads and infinities.
  Context precision is limited to 1–1024 digits, with Emin from −999999 to 0
  and Emax from 0 to 999999. Input coefficients and integer results are limited
  to 4096 bits. Fractional powers follow the working precision of
  [64-bit CPython](https://github.com/python/cpython/blob/3.12/Modules/_decimal/libmpdec/mpdecimal.c#L6271-L6316).
  Extreme rounding boundaries may still differ. Mixed float arithmetic
  raises a type error.
- Templates can pass explicit contexts to methods. Python thread-local
  context managers and arbitrary writes to context fields are outside the
  template interface.
- The Jinja 3.1.6 differential suite includes 143 Decimal cases among 629
  templates. Both buffered and streaming rendering check exact output or the
  expected error category.

## 0.4.0 - 2026-12-26

### Upgrading from 0.3.0

- Use `render_json(data, values=...)` or `render_json_to(data, write, values=...)`
  for typed inputs. The values override matching JSON keys for one render.
  Existing calls without `values` still work.
- Integer literals, preserved JSON integers and integer arithmetic retain up to
  4096 bits of magnitude. Extensions can use `Value::as_bigint()` for both small
  and wide integers. A value already rounded to a double cannot recover lost digits.
- Use `Value::decimal` with signed fixed-point strings for amounts. Addition,
  subtraction, multiplication and terminating division preserve decimal scale.
  `round` and `quantize` use ties to even. The coefficient is limited to 4096 bits
  and the scale to 1024 places. Mixed float arithmetic and recurring quotients
  raise errors. The `float` filter and percent float formatting convert to binary.
- Bind host data with `Value::record`. Dot access prefers fields and methods.
  Brackets prefer optional list or map items. Each method names a registered
  function that receives the record first and reads fields with `Value::field`.
  Python classes, arbitrary extension parsers and Decimal contexts require porting.
- Register dotted filters and tests. Pass `capture=["lang"]` to a context-aware
  extension to read a copy of the root variable via `ctx.lookup("lang")`.
  Use `env.add_filter_tag("badge", "badge_html")` for single-expression tags.
  The filter and bound function retain their sandbox permissions.
- `{% do ... %}` discards an expression result. Outside the sandbox, lists
  created with `{% set xs = [] %}` support `xs.append(value)` by snapshot.
- Check output snapshots for signed zero, exponents, float floor division,
  remainder, compensated sums and `%e` / `%g` formatting. The Jinja 3.1.6
  differential suite now covers 486 cases.

## 0.3.0 - 2026-12-26

### Upgrading from 0.2.1

- Extensions that match every `Value` variant must handle the new
  `ObjectValue(TemplateObject)` variant for helpers, callables and tuples.
- Dot lookup now prefers map methods. Use brackets for keys named `items`,
  `keys`, `values` or `get`, for example `order['items']`.
- Review snapshots for changes to booleans, nulls, integral floats, container
  formatting, HTML escaping, whitespace, sorting and deduplication. Integers
  outside the Int32 range now use Double and may lose precision.
- Built-ins reject unknown, duplicate or excess arguments. Strict filters
  reject undefined input except for `default`, `d` and `items`. Parenthesize
  a filtered result before indexing it.

### Rendering and compatibility

- Render once with `@moonjinja.render` or `env.render_string`, compile with
  `env.from_string` and register shared data with `env.add_global`.
  `RenderOptions::jinja()` opts into permissive undefined handling and removes
  one trailing newline. Strict defaults remain unchanged.
- Resolve dynamic parents, context-aware imports and include lists. Use
  `set_optional_loader` to distinguish absence from errors in `select_template`
  and `ignore missing`. Support scoped, required and named blocks.
- Add recursive and filtered loops, neighboring items, `loop.changed()`,
  tuple unpacking, macro argument expansion, namespaces, captures, filter
  blocks and autoescape blocks.
- Support negative indices, slices, chained lookups, common string and
  sequence methods, attribute projections, HTML-safe JSON and fixed-point
  percent formatting. Correct unary precedence and macro scoping.
- Cover all 99 Jinja 3.1.6 built-in names, including 19 more filters, the
  `callable` test and the `cycler`, `joiner` and `lipsum` globals.

### Reliability and performance

- Escape replacement text in safe HTML with autoescaping enabled. Enforce
  sandbox escaping, isolate extension arguments and grant access separately
  for filters, functions and tests. Validate paths before invoking loaders.
- Limit intermediate output, collection work and recursion. Reject stray
  closing tags and preserve original source spans during whitespace trimming.
  Clear loader snapshots on `clear_cache` and `set_options`.
- Reuse built-in definitions, index blocks during parsing, resolve loop
  fields on demand and parse attribute paths once per filter call.
- Check 452 Jinja cases in buffered and streaming modes, plus 12 shared
  MiniJinja 3.1.0 cases. Run native release tests on Linux, macOS and Windows.
- Update to MoonBit 1.0.0-rc3, `moonbit-community/ucd@0.5.2` and
  `Arcelyth/html_escape@0.3.6`. Generate API docs with `moon doc` and control
  package contents with `.moonignore`.

## 0.2.1 - 2026-07-22

- Replace the public lexer/parser facade with `Environment`, `CompiledTemplate`,
  `RenderOptions`, and native `ToJson` rendering.
- Add injectable loaders, parsed-template caching, cache invalidation, and
  filter/function/test registries.
- Add Jinja-style macros, call/caller, imports, multi-level inheritance,
  `super()`, `self.block()`, loop metadata, `elif`, and `for else`.
- Add list/map/decimal literals, indexing, raw blocks, membership operators,
  and `is` tests.
- Correct comment handling, HTML escape semantics, invalid operations,
  undefined/default behavior, include scope, and path validation.
- Add strict resource limits for interpreter fuel, recursion, output, source
  size, parser/include depth, bounded caches, and `range` allocation, plus
  include/inheritance cycle detection. Size limits count UTF-8 bytes.
- Align true division, negative floor/modulo, truthiness, logical operand
  returns, concatenation, power, inline conditionals, and comparison chains.
- Add located token spans, structured diagnostics, keyword/context extensions,
  per-template autoescape, manual and versioned loader refresh, streaming
  output, and sandbox policy.
- Add a MiniJinja 2.21 differential oracle and reproducible generated-input
  property suite.
- Move output and HTML escaping to `StringBuilder`; add reproducible benchmark
  scenarios and improve large escaping by about 40% from the original baseline.
- Remove the fixed filesystem loader, public Token/AST types, write helpers,
  and the legacy `render_template` API.
- Expand black-box regression tests across wasm, wasm-gc, JavaScript, and
  native targets, including systematic truncated-template prefixes.

## 0.1.2 - 2026-07-21

- Migrate project manifests from legacy JSON files to `moon.mod` and `moon.pkg`.
- Upgrade `moonbitlang/x` from `0.4.38` to `0.4.46`.
- Adapt deprecated MoonBit syntax and APIs without changing template semantics.
- Validate check, build, and tests on wasm, wasm-gc, JavaScript, and native targets.
- Update CI actions and generate a real Cobertura coverage report.
- Correct installation and usage examples for the current MoonBit package system.

## 0.1.1

- Initial published implementation with variables, filters, control flow,
  includes, and basic inheritance.
