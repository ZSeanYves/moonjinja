# MoonJinja

[English](README.md) · [更新日志](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja 是 MoonBit 的 Jinja 风格模板引擎。任何实现了 `ToJson` 的值都能作为模板数据。
支持循环、过滤器、宏和模板继承，可在 Wasm、Wasm GC、JavaScript 和原生后端运行。

## 安装

```sh
moon add ZSeanYves/moonjinja@0.4.0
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

默认情况下，变量缺失会报错，HTML 自动转义关闭。请使用可信模板，将用户输入作为数据传入。

## 复用模板

用 `env.from_string` 编译一次，再向 `page.render` 传入不同数据。

```moonbit
let env = @moonjinja.Environment::new(options=@moonjinja.RenderOptions::jinja())
env.add_global("site", "Moon")
let page = env.from_string("{{ site }} / {{ name }}")
println(page.render({ "name": "Ada" })) // Moon / Ada
```

`RenderOptions::jinja()` 会将直接输出的缺失变量显示为空字符串，并去掉模板末尾的一个换行。
Jinja 3.1.6 的 99 个内置名称均有调用测试。

## 从 Python 迁移

用 `page.render_json(data, values=...)` 传入带类型的值。金额用 `Value::decimal("19.9900")`，
大整数用 `Value::integer("9007199254740993")`。解析 JSON 时设置 `preserve_number_repr=true`，
可保留整数原文，并区分 `2` 和 `2.0`。

用 `Value::record` 暴露字段和方法，在 MoonBit 中注册扩展。引擎不会执行 Python 代码。
支持范围和限制见[升级说明](CHANGELOG.md#upgrading-from-030)。
