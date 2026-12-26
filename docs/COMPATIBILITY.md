# MoonJinja 与 Jinja 的兼容范围

本页描述当前工作树。Mooncakes 上的 0.2.1 尚未包含[这些变更](../CHANGELOG.md)。
建议先拿应用自己维护的模板做对照，再决定是否切换。

## 已验证的范围

| 能力 | 可使用的功能 | 迁移注意事项 |
| --- | --- | --- |
| 数据 | ToJson、对象、数组、数字、布尔、null。非对象根值通过 value 访问 | 不提供 Python 对象反射。整数由 Int32 和 Double 表示，超过 53 位有效二进制位的标识符请传字符串 |
| 显示 | True、False、None、带括号的列表和字典，4 / 2 显示为 2.0 | JSON 整数和整数值浮点数的原始类型可能丢失。大数、科学计数法、特殊浮点数和对象身份不保证与 Python 一致 |
| 查找 | 链式索引、负索引、切片和步长、Unicode 码点、映射的 items() / keys() / values() | 点访问优先取方法，同名键用方括号读取。过滤结果需要加括号再索引。缺失父对象继续取值会报错 |
| 未定义变量 | 默认严格，可用 default 或 d 接管最终缺失值。with_strict_undefined(false) 放宽输出和条件判断 | Python Jinja 默认较宽松。部分名称在运行到对应表达式时才检查 |
| 表达式 | 算术、负数 floor/mod、幂、拼接、比较链、短路、成员测试、三元表达式 | 类型转换、运算符重载、容器运算和 Python 可调用对象只覆盖子集 |
| 循环 | 列表、字符串、映射、range、解包、过滤、else、break、continue，loop 支持 index、index0、revindex、revindex0、first、last、length | 不支持递归循环。过滤结果会在循环前物化 |
| 作用域 | set、块捕获、filter 块、with、namespace 属性、静态 include、ignore missing | 只有 namespace 可赋属性。仅无 loader 且未注册的源可判定为缺失。loader 返回的错误会传递给调用方 |
| 宏和继承 | 默认参数、关键字、caller、import 和 from import、模块内宏互调、后续赋值可见、多级继承、super() 和 self.block() | 只导出公开顶层宏。模块支持顶层 set 和宏定义。宏可变参数、完整模块初始化、动态继承和导入上下文尚不完整 |
| 文本与 HTML | Unicode 大小写、转义、安全片段拼接、join、replace、autoescape 块和 tojson | HTML 自动转义默认关闭。Unicode 数据版本和上下文相关大小写可能与 Python 不同。tojson 进入双引号 HTML 属性前仍需额外编码 |
| 过滤器 | map、select、reject 及属性版本，sum、join、sort、min、max、unique 的 attribute 参数，点路径和数字索引 | 集合过滤器返回具体列表。排序限于单属性的同类数值或文本。format 支持 %s、%d、%i、%%、命名字段和宽度，不含完整 Python 格式语言 |
| 空白与运行时 | 减号标记、raw、注释、trim_blocks、lstrip_blocks、缓存、版本化 loader、同步输出回调 | 保留末尾换行。未实现自定义分隔符、异步渲染、扩展标签或加号标记。流式输出失败后可能已写出部分内容 |
| 诊断 | 词法、解析、渲染分阶段错误，插值失败时提供所在标签范围，支持 include 调用链 | 诊断仍由错误消息提取，部分控制语句没有位置。行列从 1 开始，字节按 UTF-8 从 0 开始，终点不包含在范围内。空白预处理可改变位置 |

## 如何理解拼写覆盖

核对基线为 [Jinja 3.1.6 的过滤器](https://github.com/pallets/jinja/blob/3.1.6/src/jinja2/filters.py)、[测试](https://github.com/pallets/jinja/blob/3.1.6/src/jinja2/tests.py)和[默认全局名称](https://github.com/pallets/jinja/blob/3.1.6/src/jinja2/defaults.py)。别名和符号分别计数。每个支持的名称都有实际调用样例，符号测试通过 select 调用。名称覆盖不能说明该功能的每一种类型、参数组合和异常行为都已兼容。

| 上游注册表 | 有正例 | 本轮新增 |
| --- | ---: | --- |
| filter | 54 / 54 | attr、batch、center、dictsort、filesizeformat、float、groupby、indent、int、pprint、random、round、slice、striptags、truncate、urlencode、urlize、wordwrap、xmlattr |
| test | 39 / 39 | callable |
| 默认全局名称 | 6 / 6 | cycler、joiner、lipsum |

方括号切片和过滤器 slice 是不同功能。MoonJinja 另有 split、keys、values 过滤器和 list 全局函数。
具体用法可对照 [Jinja 模板文档](https://jinja.palletsprojects.com/en/stable/templates/)。迁移时请特别关注以下差异。

- `attr` 只读取 namespace 字段、引擎公开的辅助对象属性和三种映射方法。读取 JSON 对象的普通键请用 `person.name` 或 `person['name']`。`callable` 识别全局函数、宏、绑定方法和 joiner 等可调用值，实际调用仍受沙箱限制。
- `dictsort` 和映射 items 产生二元组。`groupby` 同时支持解包和 `.grouper`、`.list`。宿主扩展若穷举匹配 `Value`，需处理新增的 `ObjectValue(TemplateObject)`。它也用于可调用值和有状态的辅助对象，后两者不能直接输出为 JSON。
- `random` 和 `lipsum` 使用 MoonBit 的伪随机源。差分检查候选集合、空序列、段落标记、转义和字数约束。具体词表及随机序列可与 Python 不同。
- `pprint` 按键排序，对长列表和字典按 80 列折行。超长字符串的分行、复杂连字符的 wordwrap 换行、极端精度的 round 以及 urlize 的域名识别仍可能与 Python 不同。资源上限也会拒绝部分上游接受的输入。

## 可复现的差分验证

- [共享语料](../tests/jinja.json)中有 315 项，含 272 个成功输出和 43 个拒绝用例。前 232 项保持原顺序。五个业务场景是模拟样例，未使用生产数据。
- [上游检查](../tools/check_jinja.mbtx)核对版本和三张注册表。每个上游名称必须恰好有一个标注拼写的调用正例，缺失、多余和重复登记都会失败。逐例用严格未定义模式和相同的自动转义配置调用 Jinja，成功时逐字比较 stdout，失败时核对退出状态和异常类。
- [MoonBit 测试](../src/differential/differential_test.mbt)在四个后端分别比较缓冲与流式输出。错误按阶段和原因归类，允许两侧异常阶段或消息不同。额外构造 99 个错误名称与 67 个关键字拼写反例，覆盖 46 个不同的关键字。dict 和 namespace 的任意字段名不会当作固定选项校验。
- 另有 12 项使用锁定的 MiniJinja 3.1.0 严格模式生成参考输出。没有大小写、空白或实体替换例外。

本地运行 MoonBit 测试只需要 MoonBit 和清单中的依赖。在 macOS 或 Linux 上可另用独立虚拟环境复核 Python 参考值。

~~~bash
moon update
moon test --target all --deny-warn
python3 -m venv /tmp/moonjinja-oracle
/tmp/moonjinja-oracle/bin/pip install jinja2-cli==1.0.1 Jinja2==3.1.6 MarkupSafe==3.0.4
PATH="/tmp/moonjinja-oracle/bin:$PATH" moonx tools/check_jinja.mbtx /tmp/moonjinja-oracle/lib/python*/site-packages/jinja2
~~~
