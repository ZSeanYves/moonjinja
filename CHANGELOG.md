# Changelog

## Unreleased

- Render inline with `render`, `env.render_string` or `env.from_string`.
  Register global data with `add_global`. Use `RenderOptions::jinja()` to
  opt into permissive undefined values and strip one trailing newline.
- Resolve dynamic parents, imports and include lists. `set_optional_loader`
  distinguishes missing templates from loading errors for `select_template`
  and `ignore missing`. Support scoped and required blocks.
- Support recursive loops, neighboring items, `loop.changed`, tuple unpacking,
  macro arguments and call expansion, common string and sequence methods,
  and fixed-point percent formatting. Preserve source offsets during trimming.
- Reduce compilation and rendering allocations by reusing built-in definitions,
  indexing blocks during parsing and resolving loop fields on demand.

- Add the remaining 19 Jinja filter names, the `callable` test and the
  `cycler`, `joiner` and `lipsum` globals. Check all three Jinja 3.1.6
  registries against successful template calls. Decode HTML entities with
  `Arcelyth/html_escape@0.3.6`.
- **Source compatibility**. Extensions that match every `Value` variant must
  handle `ObjectValue(TemplateObject)`. It represents helper objects, callable
  references and tuples. Map items now display as tuples. A dot lookup
  prefers map methods, so use brackets for keys named items, keys, values or get.

- **Output changes** affect booleans, nulls, integral floats, lists, maps,
  HTML quotes, safe-string concatenation, case-insensitive ordering and unique.
  Review generated files and snapshot expectations before upgrading.
- Add negative indices, slices, chained lookup, filtered loops, unpacking,
  namespace assignment, block capture, filter and autoescape blocks.
  Preserve later assignments in macros and resolve imported helpers locally.
- Validate built-in argument names, duplicates and arity. Add map, select,
  reject, attribute projections, HTML-safe JSON, limited percent formatting
  and Unicode character data from moonbit-community/ucd 0.5.2.
- Bound intermediate output and account for collection work and expression
  recursion. Add per-kind sandbox grants and spans for interpolation failures.
- Verify Python Jinja 3.1.6 outputs, error categories, spelling inventory and
  keyword mutations. Run native release tests on Linux, macOS and Windows in CI.
- Migrate to MoonBit 1.0.0-rc3 and native `moon doc`. Use `.moonignore` for
  packaging. Move the benchmark import out of the runtime package dependencies.
- Run shared fixtures through MoonJinja on all four targets and check the
  reference outputs against MiniJinja 3.1.0 with Rust 1.101.0.
- Enforce sandbox escaping regardless of option order. Keep host extensions
  isolated after approval. Check every path separator before invoking a loader.
- Escape replacement text in safe HTML and honor the optional replacement count.
  Respect sort direction and case sensitivity. Preserve built-in error messages.
- Reject stray block terminators, isolate included macros and correct unary
  operator precedence. Strict filters now reject undefined input except for
  `default`, `d` and `items`. Parenthesize a filtered result before indexing it.
- Promote whole numbers beyond Int32 to Double instead of wrapping or clamping.
  Larger numbers still have Double precision. Guard range stepping at Int32 limits.
- Clear loader snapshots together with parsed templates on `clear_cache` and
  `set_options`. The most recent registration for an extension kind and name
  replaces either callback variant.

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
