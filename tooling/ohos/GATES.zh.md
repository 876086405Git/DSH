# OHOS 单入口门禁

统一运行 HarmonyOS 离线完整门禁矩阵（不修改调用者源码、Android pristine 或 prepared 输入）：

```sh
bash tooling/ohos/run-gates.sh --config ../gate-inputs.json --out ../gate-run-001
```

配置模板见 `tooling/ohos/gate-inputs.example.json`（路径相对配置文件解析）；`--out` 必须是不存在于源码树外的新目录。入口默认以 `CI=true --suppress-analytics --no-version-check` 运行 Flutter，并将候选树隔离复制到独立 `flutter-source` 与 native/Android 对照树中执行。

## 结果合同

- 产物：每组保存原始 `stdout`/`stderr`/`argv`/`cwd`/时间/退出码；实时写 `progress.json`，最终输出 `summary.json`、`SUMMARY.md`、`plan.json` 与 `coverage.json`（核对两个 OHOS 测试目录无遗漏 `.test.mjs`/`.test.py`）。
- 状态定义：
  - `PASS`：退出码 0 且零 `skip`/`todo`（含 Flutter JSON reporter `testDone.skipped` 与受控 TAP 检查）。
  - `FAIL`：命令失败、超时或完整性/源码不变校验失败。
  - `INCOMPLETE`：退出 0 但存在 `skip`/`todo` 或桥接清单未全覆。
  - `BLOCKED_NOT_RUN`：必需输入/环境缺失或前置组失败。
- 硬规则：任何非 `PASS`、源码树出现意外修改、存在未映射测试或受保护树含 symlink 均导致总退出非 0；清除父环境继承的测试覆盖变量；`gate-coverage.json` 登记由外层脚本间接调用的测试。
- CI 中运行的是入口合同自测（`tooling/ohos/tests/run-gates.test.py`），不等价于携带完整本机输入的全量矩阵；合包与发布前须运行上述完整命令。

## 必需输入准备（`gate-inputs.json`）

先用官方准备器在仓库外新目录生成 OHOS 组成输入（Node 24.22.1 / npm 11.9.0，完整缓存时可加 `--offline`）：

```sh
python3 -I -B runtime/ohos/package/prepare-inputs.py \
  --target ohos --node "$GATE_NODE" --npm "$GATE_NPM" \
  --cache "$GATE_NPM_CACHE" --out "$GATE_PREPARED"
```

| 配置键 | 说明 |
|---|---|
| `node_root` / `fetch_node` | 固定 Node 24.22.1 完整发行目录（含 `include/node`）；`fetch_node` 为已编入 Undici 修复的专用 Node |
| `cxx` / `cc` | 本机 C++20/C 编译器，及 Python 3、Git、OpenSSL/zlib 开发库、`pdfinfo`/`pdftoppm` |
| `prepared` | 上述 `prepare-inputs.py` 产出的 OHOS 输入目录 |
| `android_pristine` / `android_baseline` | `runtime/locks/dsh-0.2.2-rc.1` 未补丁完整前缀（保留 optional）与基线源码，用于校验 Android 字节零漂移 |
| `pnpm_prefix` / `typescript_prefix` / `esbuild_prefix` | 锁定版本的独立 `npm ci` 前缀（含 `esbuild@0.27.3` 与 ETS 转译适配器） |
| `native_library_dir` / `ohos_headers` / `node_source` | Linux 夹具库（`libdsh_flock.so`、`libdsh_require_builtin.so`，禁入 HAP）、公开 OHOS NDK 头与官方 Node 源码 `src/node_version.h` + `deps/undici` |
| `lifecycle_before_route` / `image_size` / `market_modules` | 生命周期前像文件、图片尺寸依赖与 `market/` 独立 `node_modules` |
| `dart` / `flutter` / `app_fonts` / `secure_fork` / `picker_fork` | Linux Dart/Flutter SDK、应用字体（`DSH_TEST_FONT_DIR`）与可选固定 fork 覆盖 |
| `webview_original` / `fork_roots` / `path_provider_source` / `embedding_har` | WebView 原包、fork 根映射、固定源码及上游 Flutter 嵌入 HAR |
| `sdk` / `java_home` / `sdk_cache` / `sdk_resources` | OpenHarmony API 26 SDK、JDK 17、固定 hvigor/embedding 缓存与缺失编译资源 PNG |

环境须允许本机端口、子进程、编译及 procfs/降 UID 负控；缺少权限或接口时对应组标 `BLOCKED_NOT_RUN`。

## 覆盖矩阵

| 组族 | 覆盖内容 |
|---|---|
| `target/Android` | Android/OHOS 补丁目标隔离、三目标树逐字节对照、重复 apply/错误 target 拒绝、Android 两 ABI 配方对照 |
| 组成 | `compose-runtime.py`、manifest/archive/import 审计与组成 payload 过程矩阵 |
| Host | `Host::Start` 预检、profile、strict 回合、bridge/MCP 路由 |
| 网络 | `runtime/ohos/net` 矩阵、bootstrap、内置 Fetch/FormData/Abort |
| `process/Git/rg` | 虚拟 Shell、受限 Git、虚拟 rg oracle、标量比较、Linux 客体/9P/TinyEMU 门禁（`tooling/ohos/research/`） |
| `publication/lifecycle` | 原生锁与不覆盖发布、熔断、工具边界对账与崩溃/冻结恢复 |
| 删除/调度/上传 | 组成生成的 core/route、目录同步负控与独立前缀消费者 |
| ArkTS 通道 | 文件/媒体/PDF/语音/HMS 分享/链接/通知/运行时/剪贴板/WebView/islands 通道与静态 Dart 桥接审计、HAR 修补核验 |
| Dart/Flutter | `diagnostics`/`performance`、`secrets`/`attachments`、`share_hosted` 测试与相关数据层 `analyze` |
| native 协议 & SDK | Android/OHOS `run-native-tests` 与严格 `check-arkts.sh --hms-stubs`（HMS 恒标 `UNCOMPILED_HMS`） |

门禁仅证明 Linux 控制链、真实 Dart 消费者与公开 SDK 静态编译；真机权限、HUKS、官方 HMS、OHOS AOT 与完整签名 HAP 仍须在真机验收。
