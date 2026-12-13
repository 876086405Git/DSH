# 鸿蒙本机运行时架构与契约

汇总鸿蒙进程内 Node 引擎的宿主契约、符号隔离、单归档安装、固定目录、托管技能、能力协议、生命周期恢复及插件包管理边界。

## 1. 进程内 Node 宿主与启动契约

实现位于 `app/ohos/entry/src/main/cpp/` 与 `runtime/ohos/host/`；ArkTS 仅通过 `types/libdsh_host/index.d.ts` 导入类型，由 `NativeHost` 在首次 `start` 或安全文件 `openUserFile` 时按需动态加载 `.so`（纯远程主机、查询 `guestRoot`/`getStatus` 或未启动 `stop` 不得触发加载）。

### 1.1 调用面与一进程一次 Node

| 接口 | 行为与所有权 |
|---|---|
| `start(options)` | 同步校验 7 项固定输入（`runtimeRoot`/`guestRoot`/`dshHome`/`workspaceRoots[0]`/`cacheDir`/`nativeLibraryDir`/`env`）后起独立引擎线程；返回仅表示接收请求，就绪等状态/事件。 |
| `stop()` | 调用线程安全的 `dsh_node_stop()`（底层 `node::Stop`）；返回不等于已停止，完成以终态 `exited` 为准。 |
| `getState()` | 返回 `phase`/`consumed`/`baseUrl`/`token`/`exitCode`/`errorCode`/`errorMessage`，终态回收引擎线程。 |
| `drainEvents()` | 取走有界队列内的 `log`/`ready`/`exit`/`error`，不跨线程持有 `napi_env`/`napi_value` 或 Ark 回调。 |
| `openUserFile(root, relative)` | 逐层 `openat/O_NOFOLLOW` 打开可信 workspace/cache 下的普通文件并返回 FD（调用方必须在 `finally` 关闭）；禁止 Dart 自选根或授权 `DSH_HOME`。 |

- **退出与驻留**：`libnode.so` 仅导出 `dsh_node_start` / `dsh_node_stop`（不导出 `node::Start`），采用 Node 公开 C++ 嵌入 API（`InitializeOncePerProcess` / `MultiIsolatePlatform` / `CommonEnvironmentSetup` / `SpinEventLoop`），使常规退出、`process.exit` 与未捕获异常返回退出码而不终止 App 进程（native `abort`/内存破坏仍会结束进程）。参数验证通过后锁定一进程一次（再次 `start` 返回 `ERR_OHOS_HOST_ALREADY_STARTED`）；重启走公开 Ability 重启 `reopenApp`。宿主与 runner 以 `-z nodelete` 链接，防止卸载正在运行的库。
- **固定启动参数与唯一预加载**：强制 `--jitless`、`NODE_OPTIONS` 缺省或严格为空，拒绝调用方覆盖 `HOME`/`TMPDIR`/`DSH_HOME`/`DSH_AGENTS_HOME`/`NODE_*`/`UV_*`/`DSH_GO_*`/`NARB_*` 与动态加载器变量。产品唯一 `--import` 为 `runtime/ohos/preload.mjs`，按序动态等待 `net/dsh-preload.mjs` → `publication/preload.mjs`（Worker 仅执行网络步骤，不争抢主引擎账本）：

```text
dsh-node --jitless --import <RUNTIME>/runtime/ohos/preload.mjs \
  <RUNTIME>/node_modules/@deepseek-ai/dsh/lib/bin.js web \
  --patch <DSH_HOME>/ohos-host.patch.json --host 127.0.0.1 --port 0 --no-open
```

## 2. 原生符号隔离与 HAP 原生库映射

Ark 模块使用系统 `napi_*`，Node 引擎及自编 addon 使用改名后的 `dsh_napi_*` / `dsh_node_api_*`，两侧不交换 N-API/C++ 对象或回调；addon 自身导出的 `napi_register_module_v1` / `node_api_module_get_api_version_v1` 保持原名。`NARB_DISABLE_NATIVE_CACHE=1` 保持启用，ELF 不进入可写数据树。

| HAP `entry/libs/arm64-v8a/` 文件 | 来源 | 消费方式 |
|---|---|---|
| `libnode.so` | `runtime/ohos/node/BUILD.md`（内置 runner） | `libdsh_host.so` 的 ELF 依赖 |
| `libdsh_host.so` | `app/ohos/entry/src/main/cpp/` | ArkTS N-API 宿主模块 |
| `libdsh_flock.so` | `runtime/ohos/native/build-flock.py` | OH 专用 flock，显式 `process.dlopen` |
| `libdsh_require_builtin.so` | `runtime/ohos/native/loader/build-loader.py` | OH 专用 require-builtin，显式 `process.dlopen` |
| `libsqlite3.so` | `runtime/ohos/native/build-sqlite.py` | Dart `sqlite3`（酒馆）OHOS 原生库，由 `tooling/ohos/native_assets.py` 替换 AOT 钩子产出的 glibc 库并经 `audit-hap.py` 逐字节核对 |

## 3. 固定目录布局与单归档 `runtime.zip`

所有路径源自同一个 `ApplicationContext`（不从 `path_provider` 或不同 `AbilityContext` 混取）；`rootfs` 仅沿用客户端目录名，不代表 PRoot/chroot。

| 用途 | 路径 |
|---|---|
| 运行时单归档（HAP 内） | `resources/rawfile/dsh-runtime/runtime.zip`（外层必须 Stored，不展开） |
| 展开的运行时树 | `<filesDir>/dsh-runtime/tree` |
| 持久脱敏引擎日志 | `<filesDir>/dsh-runtime/engine.log` 与 `.1` |
| `guestRoot`（`dsh/runtime` 返回值） | `<filesDir>/runtime/rootfs` |
| `HOME` / `DSH_HOME` / `DSH_AGENTS_HOME` | `<guestRoot>/root` / `root/.dsh` / `root/.agents` |
| 唯一工作区 / 用户交付目录 | `<guestRoot>/root/workspace` / `root/workspace/DSH-Go` |
| 托管技能目录 | `<guestRoot>/root/.dsh/skills/<name>` |
| 诊断 Markdown | `<DSH_HOME>/dsh-app/diagnostics.md` |

- **单归档 ZIP32 契约**：内层按词典序排布，首成员为 Stored `manifest.json`，其余 `files/<path>` 为 Deflate；禁止目录成员、加密、注释、extra、data descriptor、ZIP64 或多卷。安装器逐文件校验 size/SHA256/CRC 及 ELF 禁令（合法 `.node.js` 不误拒），未变文件跳过解压；活动或已消耗 Node 期间禁止更新运行树。必需六入口（DSH bin、`preload`、`process`、`sandbox`、`lifecycle`、`capabilities`）在启动前强制核验。

## 4. 托管技能安装（`dsh/runtime.installManagedSkill`）

复用 Android 协议与逐文件事务粒度，固定写入 `<guestRoot>/root/.dsh/skills/<name>`，允许名白名单为 `dsh-go-ui`、`dsh-go-plugin`、`dsh-go-guide`、`dsh-go-support`、`dsh-go-visual`。

- **参数与预算**：校验 `requestId`（≤200 UTF-16，未结束不可重名）、`expectedRoot`（IO 阶段 canonical path 校验）、`expectedToken`（内存比对）、`expectedGeneration`（正安全整数，须匹配当前许可）、`files`（1–64 项，必含 `SKILL.md`，路径 ≤512 且禁绝对路径/`.`/`..`）；单文件 ≤512 KiB、总计 ≤1 MiB（UTF-16 预检 + UTF-8 严检）。
- **返回**：`{result, current, reason}`，其中 `result` 为 `installed` / `updated` / `unchanged` / `userOwned` / `noHome` / `null`；旧 owner、旧 token 或旧 Node 世代均拒绝写入。

## 5. 能力清单协议（`GET /dsh-go/v1/runtime-capabilities`）

区分三层独立状态：**原生宿主存在性**（`LocalRuntimeState.available`）≠ **引擎连接状态**（HTTP 鉴权 + `$events` ready）≠ **引擎能力**（本只读端点，须经既有鉴权与 Host/Origin 守卫，`Cache-Control: no-store`，非 GET 返回 405）。

- 能力请求失败或 404 不得将 `available` 置为 false；能力缓存严格绑定当前连接与 `bootId`，不得以 App 运行在鸿蒙推断远程主机受限。
- 除 `v` 外客户端须容忍字段缺失，未核实值显式填 `unknown` 或 `null`；`supported` 仅表示当前引擎已装配且配置允许。执行命令数组与工具说明共用 `runtime/ohos/process/commands.mjs`（含私有 `just-bash`、纯 JS 搜索、`isomorphic-git`、专用 Worker `node <script>`，明确不支持 Python/Wasm）。

## 6. 生命周期、前后台控制与恢复原则

- **工具边界与恢复不变量**：有副作用工具执行前必须持久化调用前缀与分派记录；返回后先落盘再按模型顺序提交。已 `dispatch` 但无可靠结果的回合状态为 `result-unknown`（不是可安全重放的失败）；默认不重放，仅已证明未分派或具备幂等只读契约时才可重试；取消须等句柄与清理结算后方标 `terminated`。
- **Ark 前后台控制（`POST /dsh-go/v1/lifecycle`）**：`UIAbility` 的 `onForeground`/`onBackground`/`onDestroy` 驱动单调递增 `revision`，经既有 `BrowserAuth`（`/?token=...` 禁重定向取 `dsh-auth-*` cookie）发往固定 `http://127.0.0.1:<port>`（禁代理/缓存，连接 1s / 读取 3s / 响应 ≤64 KiB），后端按 `revision` 拒绝倒退。
- **双暂停原因隔离**：手动暂停（`manualPaused`，跨重启持久恢复）与宿主后台观察（每次重启待当前 Ability 重新上报）独立保存；仅当最新宿主处于前台且无手动暂停时才释放工具准入门。系统可能随时冻结进程，后台权限查询 `computePermission` 仅反映前置资格，策略始终保留 `may-freeze`。

## 7. 插件包管理的明确拒绝

鸿蒙本机无法运行 pnpm 或外部子进程。仅当 `process.platform === "openharmony"` 时（`runtime/patches/zzzzzzzzzzzzz-ohos-plugin-install-refusal.diff`，OHOS 专属），在任何副作用前以稳定前缀 `OHOS_PLUGIN_INSTALL_UNAVAILABLE` 拒绝安装、更新与卸载（可启停随包插件）：

- `installBundle` / `removeBundle` 返回已解决的 `ChangeResult`（`application: "failed", changed: false`）以兼容官方客户端 `settleInstall`；`inspect` 返回 `refused("unknown", reason)`；`registries` 将 `resolved` 置为 `null`；底层 `runProfilePnpm` / `runPluginCommand` 抛出 `ERR_OHOS_PLUGIN_INSTALL_UNAVAILABLE`。
