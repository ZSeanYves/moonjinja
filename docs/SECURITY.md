# 安全模型

## 默认边界

- `autoescape` 对普通字符串执行 HTML named-entity 编码；`SafeStr` 原样输出。
- 模板名拒绝空名称、绝对路径、Windows 盘符和任意 `..` path segment。
- caller context 会复制，模板赋值不能修改调用者的输入对象。
- include 和 extends 循环会失败。
- fuel、parser/renderer/include/继承深度、UTF-8 输出/源码字节数、缓存容量和
  `range` 项数均有默认上限。
- 除零、非法类型操作、未知扩展和 strict undefined 均返回错误，不静默降级。

## 可信边界

`safe` 会明确绕过转义，只能用于可信 HTML。用户注册的 loader、filter、function 和
test 是宿主应用代码，不受解释器 fuel 或副作用限制。不要向不可信模板开放具有文件、
网络、凭证或进程权限的扩展。

MoonJinja 不支持任意 MoonBit 对象反射，普通输入必须经过 `ToJson`。这减少了属性穿透
攻击面，但不等同完整 sandbox；需要执行不可信模板的应用仍应在进程/容器层设置 CPU、
内存和时间限制。

## Sandbox 模式

`RenderOptions::with_sandbox(true)` 会强制 HTML autoescape，拒绝模板使用 `safe`，
并默认拒绝用户注册的 filter/function/test。只有调用
`allow_extension_in_sandbox(name)` 后该扩展才可执行。回调参数和返回值在边界深拷贝，
避免扩展通过共享 `Array`/`Map` 修改渲染上下文。

这仍不是操作系统级隔离：loader 和显式放行的扩展是可信宿主代码。对于完全不可信的
模板，还应在进程或容器层限制 CPU、内存、时间和外部权限。
