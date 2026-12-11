# 鸿蒙插件静态兼容性扫描

对实际 npm 原包或固定安装树做只读静态筛查（检查原生二进制/编译输入、`child_process`、Wasm、`bin` 与生命周期脚本），不执行任何包内 JS/脚本/二进制，拒绝符号链接，并沿用 tarball 大小与 SHA-512 校验。

## 判定边界（目标环境：OpenHarmony arm64 / Node 24.22.1 `--jitless` / 无 Wasm / 无外部进程）

| 状态 | 含义 | 非结论边界 |
|---|---|---|
| `usable` | 已扫描范围未命中五类阻断；安装树模式同时核对了全部必需依赖 | 不代表已真机通过或无动态加载 |
| `partial` | 存在功能受限、未核必需依赖或证据缺口 | 不保证必有可用子集 |
| `unavailable` | manifest 明确排除目标 `os`/`cpu`，或无替代入口且唯一 `main` 为原生/Wasm | 不代表已实测真机崩溃 |

- 所有报告固定带 `deviceValidated: false`、文件 SHA-256 与最多 12 处源码定位，并区分 `ownStatus` 与含依赖的最终 `status`。
- 单包模式如实列出未遍历的 `dependencies` / 必需 peers；安装树模式按 `node_modules` 向上规则遍历完整必需闭包（去重循环、校验 semver），不联网解析也不纳管可选依赖。
- 扫描结果由可信构建器写入 `dsh-go.json`（`plugins[name].platforms.ohos`）与格式 1 `index.json`（`metadata.platforms.ohos`）；作者提交的 `plugins/*.json` 不允许自填此字段。

## CLI 与测试命令

在 `market/` 下运行（先 `npm ci --ignore-scripts`，输出路径须尚不存在）：

```sh
# 单个已展开包（不遍历 node_modules）
node scripts/ohos-scan-cli.mjs --package /abs/package-dir --out /abs/package-report.json

# npm 原始 tarball（需提供精确 SHA-512 SRI）
node scripts/ohos-scan-cli.mjs --tarball /abs/package.tgz --integrity 'sha512-...' --out /abs/tarball-report.json

# 固定运行时安装树（输出 all-packages.json 与 bundled.json）
node scripts/ohos-scan-cli.mjs --installed /abs/runtime-root --out /abs/bundled-report

# 为既有 sidecar 应用版本与完整性绑定的平台数据补丁
node scripts/ohos-scan-cli.mjs --apply-sidecar /abs/dsh-go.json --data platforms/ohos-2026-11-02.json --out /abs/new-dsh-go.json

# 运行离线测试套件
node --test --test-isolation=none
```
