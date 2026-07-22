# 0.2.0 发布清单

## 自动门禁

- `moon fmt --check`
- `moon check --target all --deny-warn`
- `moon build --target all --deny-warn`
- `moon test --target all --deny-warn`
- MiniJinja 2.21 差分夹具与 `tests/differential_expected.json` 一致
- `moon bench --target native --release --deny-warn`
- `moon coverage report` 不低于项目门槛
- `moon info --target all` 与 `src/pkg.generated.mbti` 一致
- `bash tools/generate-docs.sh` 成功（兼容当前仍读取旧清单的 `moondoc`）
- `moon package --list` 不包含测试产物、缓存、凭据或本地路径

## 维护者确认

- 检查 `README.md` 和 `README_CN.md` 的安装声明
- 提交候选版本并创建签名 tag `v0.2.0`
- 使用维护者 mooncakes.io 凭据执行实际发布
- 从一个空白 MoonBit 项目安装 `ZSeanYves/moonjinja@0.2.0` 并运行 quick start
- 发布 release notes，链接 `CHANGELOG.md` 和 `docs/MIGRATION_0.2.md`

提交、tag 和 registry 发布属于外部持久状态，不由自动维护任务代替维护者确认。
