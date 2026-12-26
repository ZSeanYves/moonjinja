# MoonJinja 发布清单

## 自动门禁

- `moon fmt --check`
- `moon fmt --check tools/check_jinja.mbtx` 与 `actionlint`
- `moon check --target all --deny-warn`
- `moon build --target all --deny-warn`
- `moon test --target all --deny-warn`
- `moon test --target all --release --deny-warn`
- 执行[上游注册表和 Python 差分检查](COMPATIBILITY.md#可复现的差分验证)，确认每个名称已归类、无跳过、无差异。检查三平台 native 作业及差分报告。
- 在 `tools/minijinja-oracle` 下执行 `cargo run --quiet --locked < ../../tests/differential_cases.json`，确认 MiniJinja 3.1.0 输出与 `tests/differential_expected.json` 一致。进入该目录后 rustup 会选用项目指定的 Rust 版本。
- `moon bench --target native --release --deny-warn`
- 确认 wasm-gc 覆盖率与 Codecov 的项目、变更门槛（85%），区分本地 summary 和上传的 Cobertura 统计
- 复核 `moon info --target all` 生成的 `src/pkg.generated.mbti` 变更
- `moon doc` 成功
- `moon package --list` 不包含测试产物、缓存、凭据或本地路径

## 维护者确认

- 检查 `README.md` 和 `README_CN.md` 的安装声明
- 确认 `moon.mod` 版本、安装命令和变更日志一致，提交候选版本并创建对应的签名 tag
- 使用维护者 mooncakes.io 凭据执行实际发布
- 从一个空白 MoonBit 项目安装新发布的版本并运行 quick start
- 发布 release notes，链接 `CHANGELOG.md` 和 `docs/MIGRATION_0.2.md`

提交、tag 和 registry 发布属于外部持久状态，不由自动维护任务代替维护者确认。
