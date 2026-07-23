# Changelog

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
