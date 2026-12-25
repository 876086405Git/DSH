# 任务进度条 · dsh-live-task-progress

简体中文 · [English](README.en.md) · [下载插件](https://github.com/HuanYuOWQ/dsh-live-task-progress/releases) · [MIT 许可](LICENSE)

**在 DeepSeek Harness（DSH）的输入框上方，看长任务跑到了哪一步。**

下载模型时，随时查看速度和预计剩余时间。要开视频会议了？点一下暂停，开完会再继续。打包项目时，展开实时日志就能看到当前步骤。默认只显示运行满 10 秒的任务。

![下载到 62% 时手动暂停，会后继续下载，再展开项目打包日志](docs/demo/progress.gif)

*演示使用示例数据并加快了播放速度。会议提醒用于说明场景，暂停和继续由用户手动操作。*

## 安装

1. 在 **dsh-market** 搜索 `dsh-live-task-progress`，点击「安装」并启用。也可以在 [Releases](https://github.com/HuanYuOWQ/dsh-live-task-progress/releases) 下载 `.tgz` 安装包，在 DSH 插件页安装。
2. **完全退出并重新启动 DSH**，让下载工具和任务面板都生效。

**v0.3.0** 适配 DSH 0.4.0-alpha.1：兼容新版工具调用快照（嵌套 `nodes` 与 `subCalls`）及响应式配置，并将 CONNECT 代理迁移到 undici 8 的 `proxyTunnel` 行为。v0.2.2 的动画、等待计时与日志控制全部保留。

**v0.2.2** 为任务行和日志面板加入进出动画。任务达到显示时长后平滑展开，结束时淡出并收起，其他任务会随之移动。退场期间操作按钮立即停用。开启系统的「减少动态效果」后会直接显示和隐藏。

沿用 v0.2.1 的默认设置，命令没有预计耗时也能直接运行。旧配置若明确写过 `requireEstimate: true`，请删除该项或改为 `false` 以使用新默认值。

## 怎么看进度

| 任务 | 进度条显示什么 | 可以做什么 |
| --- | --- | --- |
| 用 `download_file` 下载文件 | 按已接收的字节统计。总大小已知时，显示百分比、速度和预计剩余时间 | 临时需要带宽时点「暂停」，之后点「继续」 |
| 运行 `pwsh` 或 `bash` | 有预计耗时就显示带「估算」标记的斜纹条 | 点「查看」跟随或复制输出，排查任务停在哪一步 |
| 后台等待或休眠 | 识别到等待时长后，显示已用和剩余时间 | 需要提前结束这次等待时，点「停止」并确认 |

**跳过等待和停止任务有什么区别？** 当助手正在等待后台命令返回时，点「跳过等待」可以让助手先做别的事，原命令继续运行。点「停止」并确认会终止任务。

## 试试下载

把下面的链接换成实际的直链，发给 DSH。

> 请用 `download_file` 把 `https://example.org/model.bin` 下载到当前目录，保存为 `model.bin`。

如果任务已停止或下载失败，恢复前请保留 `.part` 和 `.part.resume.json`，并确认服务器支持分段请求。具体条件见[断点续传与校验](#断点续传与校验)。

## 任务识别与控制

每个任务在输入框上方占一行，详情放不下时可以悬停查看。默认只显示运行满 10 秒的任务，修改 `appearAfterMs` 即可调整。

### 查看输出和跳过等待

- 点「查看」展开实时输出。向上滚动会暂停跟随，重新勾选即可回到底部。「复制输出」只能复制 DSH 仍然保留的文本。
- 只有助手通过 `job_output(..., wait: true)` 等待后台 `pwsh` 或 `bash` 命令时，才会出现「跳过等待」。点击后，插件会以用户身份发送一条消息，让助手结束等待。原命令继续运行。
- 需要终止任务时，点「停止」再点「确认停止」。这也会终止正在前台等待的 `pwsh` 调用。

### 进度是怎么算的？

- **命令**依据 `description` 里的预计耗时绘制斜纹条，例如 `安装依赖（预计约 2 分钟）`。超时后会显示超出多久。没有估算时，只显示已用时间和不确定进度条。
- **等待**根据任务标题、描述或命令里的时长计时，例如 `等待 30 秒` 或 `Start-Sleep -Milliseconds 30000`。只有 DSH 注册的任务才会出现。模型思考和单独的 `job_output` 调用不会新增一行。
- **下载**按实际收到的字节计算百分比。总大小未知时，有预计耗时就显示「估算」，否则只显示已下载字节和不确定进度条。

默认只用一句提示建议助手为长命令提供预计耗时。即使超时上限设为 30 秒，命令实际只跑了 2 秒，也会直接完成，面板不会出现。

只有显式开启 `requireEstimate` 时才会检查 `pwsh` 和 `bash`。此时若 `timeoutMs` 大于 `appearAfterMs` 或 `run_in_background: true`，缺少有效估算的调用会被拒绝并要求助手重试。能识别出时长的纯等待描述除外。

### 并行下载和文件写入

- `download_file` 在后台下载 HTTP(S) 文件。服务器支持 `Range` 时默认使用 32 个连接，可用 `connections` 调整至最多 256 个。小于 4 MiB、总大小未知、压缩传输或服务器不支持分段时使用单连接。
- 每段失败最多重试 3 次。出现 HTTP 429 或限流时，请降低连接数。等待响应头有超时限制。超过 `stallAfterMs` 未收到新数据时，面板显示 `no data Ns`，任务会继续等待。
- 下载器独占创建 `.part` 临时文件。完成后优先通过硬链接创建目标文件，不支持时改用独占复制。复制期间目标可能尚未写完，请等待任务完成。只有 `overwrite: true` 才允许替换已有文件。

## 断点续传与校验

- 在下载任务上点击“暂停”或“继续”。同一会话也可用 `/tp-download pause <job-id>` 和 `/tp-download resume <job-id>`。可恢复的分段暂停时会断开请求，继续时从各自的写入位置重新请求。普通流暂停读取时，网络仍可能缓冲少量数据，服务器也可能超时。
- 文件大小已知时，只要服务器返回强 ETag，或你提供了预期的 SHA-256，插件就会自动记录 `.part.resume.json`。下载过程中每 5 秒更新，停止或失败时再保存一次。保留它和 `.part`，然后用相同的 URL、路径和可选校验值重新调用 `download_file`，加上 `resume: true`。没有局部文件时会新建下载。续传要求服务器支持 Range，不能同时指定 `overwrite: true`。
- 续传前会核对本地每段的已写入字节和服务端版本。检查点只保存 URL 的摘要。旧版遗留的单独 `.part`、过期签名导致的 URL 变化或版本不匹配都会拒绝续传。不要用预分配文件的大小判断进度。
- 传入可选的 `sha256`，值为可信来源提供的 64 位十六进制摘要。文件发布前会从磁盘重新计算校验值。校验失败会保留临时文件，原目标不变。请核对来源和摘要后重新下载。

例如，先下载文件，停止后用同样的参数继续。

```json
{"url":"https://example.org/model.bin","path":"model.bin","connections":4,"resume":true}
```

<details>
<summary>查看下载、等待和命令的原始截图</summary>

![下载任务进度条](docs/images/download-progress.png)
![等待任务进度条](docs/images/wait-progress.png)
![带估算的命令进度条](docs/images/eta-progress.png)

</details>

## 从源码打包

1. 在仓库根目录安装依赖并打包：

   ```sh
   pnpm install
   pnpm pack
   ```

2. 在 DSH 中安装生成的 `dsh-live-task-progress-*.tgz`。安装时请使用 tgz，不要直接把本目录当成插件绑定到 profile。
3. 安装后**完全重启 DSH**。Host 端模块改动只有在重启后加载；Client 侧界面注册通常会热更新。
4. 因为 Host 会从 profile 的 `node_modules` 解析依赖，如果是在 DSH 进程中运行，请安装安装包，不要把未安装在 profile 里的链接目录直接指向插件源码。

## 配置

在 profile 中覆盖本插件行的 `config`：

| 字段 | 默认 | 说明 |
|---|---:|---|
| `appearAfterMs` | 10000 | 任务运行满多久才出现在输入框上方；同步到浏览器，改动即时生效。 |
| `connections` | 32 | 默认并行连接数，1-256；实际数量还受文件大小（每段最少约 256 KiB）和服务器能力限制。 |
| `connectTimeoutMs` | 30000 | 等待响应头的超时；超过后该次请求失败（分段下载每段分别计时）。 |
| `stallAfterMs` | 15000 | 多久没有新数据就在进度行追加 `no data Ns`，不自动中止。 |
| `proxy` | 空 | 可选显式 HTTP(S) 代理，例如 `http://127.0.0.1:7890`。优先于环境变量和系统代理。 |
| `useSystemProxy` | true | 没有显式代理、环境变量代理时，Windows 上读取系统代理（仅 `http://`/`https://`，不支持 SOCKS/PAC）。 |
| `requireEstimate` | false | 严格检查命令预计耗时。开启后优先于 `suggestEstimate`，会向助手说明规则。 |
| `suggestEstimate` | true | 在系统提示中建议助手为长命令提供耗时估算。关闭后仍显示已有估算。 |
| `enableDownload` | true | 注册 `download_file` 工具和 `/tp-download` 控制命令。关闭后仍可查看命令进度和日志。 |

**只用任务面板**时，可将以下三项合并到现有 `config` 并完全重启 DSH。这样插件不会注册 ETA 提示、命令拦截器或下载工具。需要保留下载能力时，把 `enableDownload` 改为 `true` 即可。

```yaml
requireEstimate: false
suggestEstimate: false
enableDownload: false
```

环境变量代理由 DSH 启动器全局安装，下载工具直接复用；插件只额外处理显式配置和 Windows 系统代理。显式/系统代理使用插件依赖的 `undici`（`ProxyAgent` + 配套 fetch）建立隧道，主机名是本机回环地址时始终直连。进度文本与模型输出不会打印代理凭据。

## 限制

- 仅支持 HTTP(S) URL；不解析网页、不自动跟随登录或 DRM。
- 只有在总大小已知时才显示下载百分比。
- 分段下载会核对 `Content-Range`、响应长度和服务端提供的版本标识。缺少可靠的版本标识时，无法识别所有等长文件变更。对可能被原地替换的资源，建议设置 `connections: 1`。
- 前台 `pwsh` 等待中点击“跳过等待”无效（该按钮不显示）；这是 DSH 工具调用语义的限制。
- 独立的后台 wait 计时任务（例如 shell `sleep`）显示为时间条，但当前**不显示**“跳过等待”；停止该任务会提前结束等待。
- Windows `ProxyOverride` 绕过列表尚未实现；系统代理的完整实际链路（真实开启系统代理 + 下载）尚待人工验证。
- 插件写入使用 Host 进程文件权限，不经过 shell 沙箱。

## 开发与测试

需要 Node 22+ 与 pnpm；本地测试使用 DSH 自带 Node 24.22.3。

```sh
pnpm install
pnpm test
```

测试覆盖下载速度窗口、Range 分段与回退、取消与 `.part`、代理 CONNECT 隧道下载、Host 工具注册、Client 模块注册与预估/等待解析。测试使用随机本地端口，运行产物写入 `test/test-run/`（已忽略）。Host 测试需要 devDependency `@deepseek-ai/schemastery`；运行时该包由 DSH 提供。

如果 `pnpm test` 提示找不到 `node`（例如直接使用 DSH 自带 Node 且没有把它加入 PATH），可以在仓库根目录用该 Node 直接运行 `node test/run-tests.mjs`。

开发注意：

- Host 侧是 `lib/host.js` 与 `lib/downloader.js` / `lib/proxy.js`；Client 侧是 `lib/client.js`，无需构建步骤。
- 修改 Host 代码后，安装新版本并重启 DSH；Client 侧修改通常随插件重装热更新。
- 本地开发目录里的 `node_modules/@deepseek-ai/schemastery`、`node_modules/undici` 只是联调链接，不会进安装包；发布包通过 `package.json` 声明依赖。

## 目录

```text
lib/host.js            download_file 工具、DSH 任务注册、提示词约定
lib/transfer.js        断点检查、完整性验证与暂停控制
lib/downloader.js      流式下载、Range 分段、速度/ETA、重试、取消
lib/proxy.js           显式/环境/Windows 系统代理选择
lib/client.js          输入框上方任务面板（Host 工具 UI 与 wait/估算解析）
locale/                插件元数据
cordis.patch.yml       插件配置默认值
test/                  可独立运行的测试
docs/images/           README 截图
docs/demo/             首页演示动图（不随插件打包）
```
