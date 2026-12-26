# MoonJinja 维护与演进记录（2026 年 7 月归档）

本文记录当时的候选版本。当前状态请看[12 月审计](AUDIT_2026-12-26.md)
和[发布清单](RELEASE_CHECKLIST.md)。下文的工具版本、命令与发布状态仅作历史参考。

更新时间：2026-07-22

## 1. 当前状态

`0.2.0` 的代码、文档、接口、测试和打包改造已经完成，目前处于未发布候选状态。

- MoonBit：`moon 0.1.20260713`、`moonc 0.10.4`。
- 清单：只使用 `moon.mod` 和 `moon.pkg`；旧 JSON 清单已从模块和包目录删除。
- 运行时依赖：仅 MoonBit core。
- 支持目标：wasm、wasm-gc、JavaScript、native。
- 测试：57 个 MoonBit 测试，四个稳定后端执行同一套件。
- 覆盖率：2142/2488 行，约 86.1%。
- 差分验证：CI 使用 MiniJinja 2.21 运行共享语义 fixture。
- 发布审计：`moon package --list` 内容已收缩；mooncakes dry-run 服务端返回
  `202 Accepted`，但当前 `moon publish` CLI 随后错误地以 255 退出。

实际兼容边界、迁移方式、安全边界和性能基线分别见：

- `docs/COMPATIBILITY.md`
- `docs/MIGRATION_0.2.md`
- `docs/SECURITY.md`
- `docs/PERFORMANCE.md`

## 2. 当前架构

```text
模板源码
  -> lexer.mbt: TokenStream + UTF-8 source spans
  -> parser.mbt: private Expr / Template AST
  -> environment.mbt: registry / loader / cache / options
  -> engine_runtime.mbt: scope / inheritance / evaluator / writer
  -> String 或 render_to sink
```

| 文件 | 当前职责 |
| --- | --- |
| `src/environment.mbt` | 公共 Environment、CompiledTemplate、配置、loader、缓存和扩展 registry |
| `src/lexer.mbt` | 文本、表达式、控制标签、raw/comment 和带位置 token 流 |
| `src/parser.mbt` | 表达式优先级、语句 AST、结构校验和 feature flags |
| `src/engine_runtime.mbt` | scope、求值、宏、include/import、继承、资源限制和流式输出 |
| `src/value.mbt` | 动态 Value、真值、运算、字符串显示和 HTML 转义 |
| `src/builtins.mbt` | 内置 filters、functions、tests 和公开 Value 辅助方法 |
| `src/environment_test.mbt` | 公开 API、兼容语义、安全、加载器和错误回归 |
| `src/coverage_test.mbt` | 内建能力与错误分支覆盖 |
| `src/moonjinja_bench.mbt` | 冷编译、热渲染、继承、转义和错误路径基准 |

旧 `runtime.mbt`、`template.mbt`、`moonjinja_test.mbt` 和固定
`src/templates` fixture 已删除，不再代表当前架构。

## 3. 原任务符合度

| 原任务 | 当前状态 | 实现说明 |
| --- | --- | --- |
| 输入对象替换变量 | 完成 | `Environment::render` 接受任意 `ToJson` |
| `if` / `for` / `include` | 完成 | 支持 elif、for-else、loop metadata、context policy 和循环检测 |
| 内置函数和过滤器 | 完成 | 内建能力通过与用户扩展相同的 registry 安装 |
| HTML 安全模式 | 完成 | autoescape、escape/e、SafeStr 和 sandbox policy |
| 空白控制 | 完成 | 显式 `-`、trim_blocks、lstrip_blocks、raw/comment trim |
| 外部扩展 | 完成 | 普通和 context-aware filter/function/test，支持 keyword args |
| `set` / `with` / scope | 完成 | 输入、include、loop、with 和 macro scope 隔离 |
| `break` / `continue` | 完成 | 解析期校验只能用于循环体 |
| macro / call / import | 完成 | 默认/关键字参数、caller、namespace import、私有宏限制 |
| extends / block | 完成 | 多级继承、nested block、super、self.block、重复块校验 |
| 文档、示例、测试 | 完成 | 中英文 README、迁移/兼容/安全/性能文档和跨后端测试 |
| mooncakes 发布 | 待维护者执行 | 候选包通过服务端 dry-run，尚未创建 tag 或实际发布 |

## 4. 本轮解决的主要问题

1. 对齐 Jinja 的真除法、负数 floor/modulo、非空字符串真值、逻辑操作数返回、
   `~`、`**`、行内条件和比较链。
2. 增加 fuel、解析/渲染/include/继承深度、UTF-8 源码/输出字节、range 和
   有界 LRU 缓存限制；sandbox 默认拒绝未放行扩展和 `safe`。
3. 加入 MiniJinja 差分 oracle、固定截断回归和 512 例可复现生成输入。
4. 修复 lstrip、extends 前输出、nested/duplicate block、raw/comment trim，避免
   环境空白预处理改写 raw 内容。
5. `CompiledTemplate` 持有根 AST 快照；环境覆盖、删除或 loader 刷新不会改变旧句柄。
6. TokenStream 保存行列和 UTF-8 byte span；`ErrorDiagnostic` 提供阶段、模板名、
   span 和 include 调用链。
7. 扩展 API 增加 ExtensionContext 和 keyword args；用户回调边界深拷贝 Value，
   防止共享 Array/Map 修改渲染上下文。
8. 增加同步流式 `render_to`、按模板名 autoescape、手动刷新和版本化 loader、
   缓存禁用模式及更多常用内建能力。
9. 迁移现代 MoonBit 清单，收缩发布包，更新 CI、coverage、benchmark、迁移指南、
   changelog 和发布门禁。

## 5. 成熟实现对比

### MiniJinja 2.21

MoonJinja 当前的 Environment、动态 Value、loader、autoescape callback、undefined
policy、fuel、递归限制、feature flags 和差分语义主要参考 MiniJinja。Rust crate 仅在
开发/CI 中作为 oracle，不进入 MoonBit 运行时，否则会破坏 wasm、wasm-gc 和 JS 支持。

参考：<https://docs.rs/minijinja/2.21.0/minijinja/>

### Jinja 3.1

表达式、模板继承、空白控制和 sandbox 边界以 Jinja 文档为最终语义参照。MoonJinja
不暴露 Python 对象反射，因此不会完整复制 Jinja 的属性和方法模型。

参考：

- <https://jinja.palletsprojects.com/en/stable/templates/>
- <https://jinja.palletsprojects.com/en/stable/api/>
- <https://jinja.palletsprojects.com/en/stable/sandbox/>

### Tera / Askama / Handlebars

- Tera 的 registry、按后缀 autoescape 和缓存失效模型适合运行时模板场景。
- Askama 的编译期类型安全可作为未来预编译模板层参考，不替代当前动态运行时目标。
- Handlebars 的 helper 扩展与受限控制流适合参考安全 API，但语法不兼容 Jinja。

参考：

- <https://docs.rs/tera/2.0.0/tera/struct.Tera.html>
- <https://docs.rs/askama/0.16.0/askama/derive.Template.html>
- <https://docs.rs/handlebars/6.4.2/handlebars/>

## 6. 依赖决策

| 候选 | 决策 |
| --- | --- |
| MoonBit core `Json` / `ToJson` | 采用，作为普通宿主数据入口 |
| `bobzhang/lexer` | 未采用；本地 scanner 已提供位置、错误质量和跨后端性能 |
| `bobzhang/liquid` | 仅参考 filters；Liquid 语义不能直接替代 Jinja |
| `justjavac/template` | 不采用；功能目标小于本项目运行时 Jinja 子集 |
| Rust MiniJinja | 仅作为 CI oracle，不作为 native FFI 运行时依赖 |

## 7. 当前公共 API

公共表面围绕以下对象：

- `Environment`：配置、模板 registry、loader、缓存和扩展。
- `CompiledTemplate`：已解析的不可变根模板句柄。
- `RenderOptions`：undefined、autoescape、whitespace、features 和资源限制。
- `ExtensionContext`：扩展可读取的模板名、autoescape 和 sandbox 状态。
- `Value`：动态扩展值，普通应用数据优先从 `ToJson` 进入。
- `JinjaError` / `ErrorDiagnostic` / `SourceSpan`：类型化错误和定位信息。

Token、AST、parser 和内部 Context 均为私有实现。

## 8. 分阶段实施结果

### 阶段 A：兼容规范与安全基线

状态：完成。

- 修复注释、escape、路径、除零、非法操作和 panic 边界。
- 建立 valid/invalid、截断、生成式和 MiniJinja 差分用例。
- 当前 MoonBit 工具链未暴露 sanitizer/fuzzer 参数，因此使用四后端 property 回归；
  没有把未执行的 sanitizer 声明为已通过。

### 阶段 B：Environment 与 ToJson

状态：完成。

- Environment 已成为唯一公共渲染入口。
- 旧 lexer/parser/render facade 已删除，没有保留 deprecated adapter。
- loader 由应用注入，核心包不访问文件系统。

### 阶段 C：语法前端与诊断

状态：完成。

- 使用完整 precedence climbing 表达式解析。
- TokenStream 保存 UTF-8 byte span 和行列。
- AST 构造期校验 block、循环控制、feature flags 和重复定义。

### 阶段 D：宏与多模板语义

状态：完成。

- macro/call/import/from-import、include、extends、super 和 self.block 已实现。
- macros、multi-template 和 loop-controls 可独立禁用。

### 阶段 E：资源限制与性能

状态：完成核心门禁。

- 有界缓存、fuel、结构深度、UTF-8 字节上限和流式 sink 已实现。
- release native 基准已记录于 `docs/PERFORMANCE.md`。
- 尚未建立跨平台内存峰值采集；这是后续性能工程项，不影响当前语义和发布门禁。

### 阶段 F：API 收缩与发布准备

状态：代码和远端 CI 前置准备完成。

- 公共 Token/AST、固定文件 loader 和写文件工具已移除。
- `moon info --target all`、package list、迁移指南和 dry-run 已审核。
- `tools/generate-docs.sh` 临时提供旧 `moondoc` 所需 JSON 清单并自动清理；模块根目录
  不保留 deprecated 清单。
- commit、push、tag 和实际 registry 发布状态应以 Git/GitHub 和 mooncakes.io 为准。

## 9. 明确保留的边界

这些是已记录的设计边界，不是遗漏的现有功能：

- 无任意宿主对象反射、方法调用和 Python 对象模型。
- 无 async loader/render、可变参数、tuple unpacking、切片和递归 loop。
- 无 Jinja extension tags 或自定义 delimiter。
- 核心包不提供文件系统/glob adapter；应用通过 loader callback 决定存储与权限。
- sandbox 不替代进程或容器级 CPU、内存、时间和权限隔离。

## 10. 标准验证命令

```bash
moon fmt --check
moon check --target all --deny-warn
moon build --target all --deny-warn
moon test --target all --deny-warn
moon coverage clean
moon test --target wasm-gc --enable-coverage --deny-warn
moon coverage analyze -p ZSeanYves/moonjinja
moon coverage report -p ZSeanYves/moonjinja -f summary
moon info --target all
moon bench --target native --release --deny-warn
bash tools/generate-docs.sh
diff -u tests/differential_expected.json \
  <(cargo run --quiet --manifest-path tools/minijinja-oracle/Cargo.toml \
    < tests/differential_cases.json)
moon package --list
moon publish --dry-run
```
