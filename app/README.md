# app

DSH Go 的 Flutter 应用：Dart 界面加 Kotlin 原生运行时层。

构建、测试和许可见仓库根目录的 [README.md](../README.md)。

## 手工串门文字评测

[评测入口](tool/social_visit_eval.dart) 使用真实模型，生成外出名片和串门文字，供人工评分。它位于 `tool/`，普通 CI 测试不运行此入口。先准备仓库要求的 Flutter/Dart 环境，确保 `flutter` 在 PATH 中，并通过本地环境配置 `DEEPSEEK_API_KEY`；密钥由子进程继承，不作为命令行参数。

以下为 Bash 命令，从仓库根目录进入 `app/`，准备依赖后先运行一组：

```bash
cd app
flutter pub get
SOCIAL_VISIT_CASE=rain-tea dart tool/social_visit_eval.dart
```

仍在 `app/` 目录，比较整段与逐轮生成：

```bash
SOCIAL_VISIT_CASE=rain-tea SOCIAL_VISIT_COMPARE=1 dart tool/social_visit_eval.dart
```

入口读取以下环境变量，没有 `--case`、`--compare` 或 `--model` 参数：

| 环境变量 | 含义 |
|---|---|
| `DEEPSEEK_API_KEY` | 必需；缺失或仅有空白时打印“已跳过”并以 0 退出，没有执行评测。 |
| `SOCIAL_VISIT_CASE` | 精确匹配[夹具文件](test/companion/social/fixtures/visit_cases.json)的 `id`，首尾空白会去除；未设置或为空时运行全部夹具。无匹配编号会在模型调用前失败。 |
| `SOCIAL_VISIT_COMPARE` | 只有值恰为 `1` 才启用比较；其他值使用单次串门模式。 |

模型取 `AppSettings` 的默认 `companionLightModel`，实际名称写入报告首部；每组使用夹具的 `locale`，不是开发机的系统语言。入口会从 `app/` 启动 `flutter test --no-pub --reporter expanded tool/social_visit_eval_test.dart`，并转交子进程退出码。

### 调用与评分产物

无纠正或失败时，普通模式每组调用模型 3 次：草拟一次、对白一次、收尾一次。比较模式先共用一次草拟，再运行整段和逐轮两种写法；若整段实际产生 `k` 对 guest/host 发言，逐轮就生成同样的 `k` 对，每次生成一对，随后独立收尾。因此正常比较合计 `k + 4` 次，四对发言时为 8 次。格式或口吻纠正会增加调用；逐轮对白纠正会从第一对重新生成，实际次数以报告的逐条“模型调用”记录为准。

产物写入 `app/build/social-visit-eval/`，文件名使用 UTC 时间戳：

| 产物 | 内容 |
|---|---|
| `<时间戳>.md` | 名片、对话、礼物、两份报告及人工评分空栏；普通模式还包含调用记录。 |
| `<时间戳>-reveal.md` | 仅比较模式生成，保存每组 A/B 对应的方法、调用记录及失败分类。 |

比较模式每组独立打乱 A/B，先在主报告完成评分与偏好，再打开同名 reveal 文件。两种写法都成功才生成该组 A/B；任一种出现已捕获的生成失败，主报告标记“跳过评分”，具体阶段和失败分类放在 reveal 中。

每条调用记录对应生成器对模型接口的一次调用尝试，包含纠正及失败尝试；“已返回”表示接口返回了文字，不表示后续 JSON 和字段验收已经通过。用量来自归一化回执，总输入为未缓存输入、读缓存与写缓存之和；缺失分量写 `?`，明确为零写 `0`，输出上限是请求预算。

### 失败与退出

工具按组记录捕获到的 `SocialException` 并继续余下夹具，已完成的组和失败记录仍会写入文件；比较失败组的调用记录保存在 reveal 文件。最终打印失败组数，只要有一组失败，Flutter 测试及入口就以非零状态退出。无效夹具、文件读写或工具自身错误会直接使执行中断，不能依赖该组已经写出完整报告。

缺密钥的 0 退出表示跳过；实际运行后的成功退出表示生成检查完成，人工文字质量评分仍需填写。完整实现见 [评测脚本](tool/social_visit_eval_test.dart)与[比较器](tool/social_visit_comparison.dart)。
