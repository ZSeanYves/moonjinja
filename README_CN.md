# MoonJinja

[English](README.md) · [更新日志](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja 是 MoonBit 的 Jinja 风格模板引擎。任何实现了 `ToJson` 的值都能作为模板数据。
支持循环、过滤器、宏和模板继承，可在 Wasm、Wasm GC、JavaScript 和原生后端运行。

## 安装

```sh
moon add ZSeanYves/moonjinja@0.2.1
```

在可执行包的 `moon.pkg` 中添加导入。

```moonbit
import {
  "ZSeanYves/moonjinja",
}
```

## 渲染 HTML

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

复用 `env` 即可用不同数据反复渲染同一模板。默认情况下，变量缺失会报错，HTML 自动转义关闭。
请使用可信模板，将用户输入作为数据传入。使用 0.2.1 时，避免用 `replace` 把用户输入插入已标记为 `safe` 的 HTML。

## 在 `main` 分支迁移 Jinja 模板

以下 API [尚未发布](CHANGELOG.md#unreleased)。只渲染一次可以用 `@moonjinja.render(source, data)`，
重复渲染可用 `env.from_string(source)` 预编译。

```moonbit
let env = @moonjinja.Environment::new(options=@moonjinja.RenderOptions::jinja())
env.add_global("site", "Moon")
let page = env.from_string("{{ site }} / {{ name }}")
println(page.render({ "name": "Ada" })) // Moon / Ada
```

`jinja()` 会将直接输出的缺失变量显示为空字符串，并去掉模板末尾的一个换行。
渲染 HTML 时请加上 `with_autoescape(true)`。Jinja 3.1.6 的 99 个内置名称均有调用测试。
依赖 Python 对象、自定义扩展或高精度数字的模板，迁移前请核对输出。
