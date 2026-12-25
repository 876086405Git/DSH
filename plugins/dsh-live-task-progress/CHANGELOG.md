# 变更说明

## 0.3.0 — 适配 DSH 0.4.0-alpha.1（2026-12-25）

基于上游 v0.2.2，保留任务行/日志进出动画、等待与下载控制、断点续传及 SHA-256 校验。

### 依赖与引擎
- `package.json` 插件版本升至 `0.3.0`，`engines.dsh` 改为 `^0.4.0-alpha.1`。
- 运行时依赖 `undici` 从 `7.30.5` 升至 `8.12.4`，与 DSH 0.4.0-alpha.1 内置版本对齐；`pnpm-lock.yaml` 同步更新。
- 开发依赖 `@deepseek-ai/schemastery` 升至 `3.20.2-alpha.3`，与宿主版本对齐。

### 客户端快照兼容（lib/client.js）
- 新增 `extractChatToolData` / `sameChatToolData` / `EMPTY_CHAT_DATA`：优先读取旧版 `legacy.runningCalls` / `legacy.nodes`，同时支持 DSH 0.4 的 `snapshot.nodes`（按 `tool-call` 节点 `data.root` 收集根调用、递归展开 `subCalls`，保持先根后子顺序并去重）。
- 将 `tool-result` 节点与 `phase === 'start'` 调用分拣为 `nodes` / `runningCalls`，空快照或部分水合统一返回空列表，避免把 `undefined` 传入任务查找逻辑。
- `TaskProgressDock` 通过 `useChat(extractChatToolData, sameChatToolData)` 订阅提取结果，并用空列表兜底。
- 兼容 DSH 0.4 注入的响应式配置（`appearAfterMs` 带 `get` / `getSnapshot` / `subscribe`）；缺失时回退为 10000ms 默认值。

### 代理传输兼容（lib/proxy.js）
- `undici` 8 的 `ProxyAgent` 默认对 HTTP 目标走普通 forward 请求，不再默认建立 CONNECT 隧道，会导致现有 CONNECT 代理线路出现 HTTP 502。
- 显式传入 `proxyTunnel: true`，恢复原插件依赖的 CONNECT 隧道行为；配套 `undiciFetch` 仍绑定同一 undici 实例。

### 测试与文档
- `test/test-client.mjs` 增加新版嵌套工具快照、结果状态、同快照等值、部分水合、legacy 回退、响应式配置及 dock 渲染断言。
- `test/test-proxy-runtime.mjs` 覆盖真实代理隧道下载。
- `README.md` / `README.en.md` 增加 v0.3.0 兼容说明。

### 验证结果
- `node test/run-tests.mjs`：6 个测试文件全部通过，共 206 项检查（downloader 41、transfer 11、client 72、proxy 20、proxy-runtime 6、host 56），输出 `All 6 test files passed.`。
- 反向插桩：临时去掉 `lib/proxy.js` 的 `proxyTunnel: true`，`test-proxy-runtime.mjs` 失败并报 HTTP 502；临时删除 `lib/client.js` 的 `stack.reverse()`，`test-client.mjs` 的嵌套快照断言失败；恢复后均通过。
- 隔离 DSH 0.4.0-alpha.1 实例：临时 `DSH_HOME` + `e2e` profile，`dsh plugin --profile e2e add file:E:/kaifa/dsh-live-task-progress` 安装成功后启动 `--profile e2e --no-open --host 127.0.0.1 --port 49625`。页面正常渲染；插件管理页中 `dsh-live-task-progress` 条目为 `data-enabled="true"`、`data-plugin-status="running"`，`__DSH_BOOT__` 含该插件入口且客户端 bundle 请求正常，服务端无加载错误。
- 浏览器启动探针（CDP 包裹真实 `__ModuleLoader__.load`）：`entry.id = dsh-live-task-progress` 的工厂被调用，`inject` 为 `slots/jobs/sessions/locale`，`apply` 成功执行且收到响应式配置对象，无 console 异常。
- 未验证项：隔离 profile 未配置模型 API Key，因此没有在真实模型会话里运行带 ETA 的长任务并观察输入框上方进度条渲染；进度条 UI 行为由 `test-client.mjs` 的 dock 渲染断言覆盖。

### 修改文件清单
- `package.json`
- `pnpm-lock.yaml`
- `lib/client.js`
- `lib/proxy.js`
- `test/test-client.mjs`
- `README.md`
- `README.en.md`
- `CHANGELOG.md`
