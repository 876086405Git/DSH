# DSH 运行时补丁

每个引擎包在所属目录中只有一个同名 `.diff`。顶层保存公共修补，`companion/` 保存伙伴扩展，`ohos/` 保存鸿蒙与 iOS 特化。`series` 每个文件一行，是唯一应用顺序，按顶层、`companion/`、`ohos/` 排列；同一目录内也按 `series`，不依赖文件名排序。Android 应用顶层和 `companion/`；OHOS/iOS 再应用 `ohos/`。目录决定目标，`pins.json` 的 `targetSets` 是记录时生成的元数据。

`pins.json` 只保存 `0.3.0-rc.1` 的 before/after SHA256。每个补丁头部用 `#` 说明功能、上游仍缺什么及对应测试。补丁器保留严格唯一上下文匹配和精确字节摘要，支持无末尾换行的标准 unified diff。已知链中间状态可以继续，完整状态可重复运行；Android 不接受带 OHOS 修改的输入，也不自动回退平台覆盖。JSONL 包的删除接缝与 `runtime/session-deletion/core.mjs` 一起安装，模块内容进入构建指纹。

在未打补丁的完整 npm 前缀上，用 `python3 -I runtime/lib/rtbuild.py patch-dsh --prefix <prefix> --dsh-version 0.3.0-rc.1 --target android --record` 记录公共链；用独立原始前缀和 `--target ohos` 记录完整平台链。正常应用省略 `--record`。两者都必须显式指定目标；`--out` 输出已应用名字，`--target-report` 输出选择结果和输入指纹。三线合并后需在完整应用顺序上重新记录，单片的原像摘要不能替代合并后的链。
