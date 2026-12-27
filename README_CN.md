# MoonJinja

[English](README.md) · [更新日志](CHANGELOG.md) · [Apache 2.0](LICENSE)

MoonJinja 是 MoonBit 的 Jinja 风格模板引擎。任何实现了 `ToJson` 的值都能作为模板数据。
支持循环、过滤器、宏和模板继承，可在 Wasm、Wasm GC、JavaScript 和原生后端运行。

## 安装

源码仓库已迁至 [moonbit-community/moonjinja](https://github.com/moonbit-community/moonjinja)。
Mooncakes 模块名和导入路径仍为 `ZSeanYves/moonjinja`。

```sh
moon add ZSeanYves/moonjinja@0.5.1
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

## 金额计算

用十进制字符串构造金额，保留原始精度。模板需要构造函数或舍入常量时，用
`env.add_decimal_globals()` 注册。

```moonbit
let env = @moonjinja.Environment::new()
env.add_decimal_globals()
let page = env.from_string(
  "{{ price.quantize(Decimal('0.01'), rounding=ROUND_HALF_UP) }}",
)
let price = @moonjinja.Value::decimal("2.665")
println(page.render_json(Json::empty_object(), values={ "price": price })) // 2.67
```

算术运算默认保留 28 位有效数字，遇到中点时向偶数舍入。
上下文、信号和数值限制见 [0.4.0 升级说明](CHANGELOG.md#upgrading-from-040)。

## 从 Python 迁移

用 `Value::integer("9007199254740993")` 表示大整数。解析 JSON 时设置
`preserve_number_repr=true`，可保留整数原文，并区分 `2` 和 `2.0`。
用 `Value::record` 暴露字段和方法，在 MoonBit 中注册[扩展](CHANGELOG.md#upgrading-from-030)。
引擎不会执行 Python 代码。
