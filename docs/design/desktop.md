# DSH Go 桌面版

装上就是一台主机：找到或装好这台电脑上的 DSH、Claude、Codex、agy 等 Agent，手机扫一下码就连上，几台设备上的 Agent 可以进同一个群（[蜂巢](agent-hive.md)）。和手机 App 是同一份 Flutter 代码，先做 Windows，macOS、Linux 之后跟上。

## 三块

| 块 | 在哪里 | 管什么 |
|---|---|---|
| 主机 | `runtime/agent-host`（[独立 Agent 主机](agent-host.md)），随桌面版带着 Node | 起 Agent、记会话；新增：找到并启动 DSH、网关 |
| 网关 | 主机里的 `lib/gateway/` | 配对、认设备、加密、把连接送到主机和 DSH |
| 界面 | `app/`，桌面部分在 `app/lib/desktop/` | 标题栏、托盘、宽屏布局、首次设置、配对 |

关掉窗口主机照跑；界面只是它的一个客户端，和手机一样。

## 一种电脑，两种到法

`HostKind.computer` 指一台有主机的电脑，`HostRef.computer(id)`。这台电脑的 id 是 `this`，配对过的电脑用它的公钥指纹。两者的区别只在怎样到达：

- 这台电脑：读 `~/.dsh-go/agents/host.json`，直接连 `127.0.0.1`。没装就从 App 自带的文件装上并启动。
- 配对的电脑：经过网关的加密连接，在本机开一个转发端口。

到达之后走的是同一套 HTTP 和 WebSocket 接口，所以对话、Agent、蜂巢不区分它们。

DSH 是可选的：`GET /dsh-go/v1/dsh` 说它在不在；`POST {"action":"start"}` 找到并启动（`dsh web --host 127.0.0.1 --port 0 --no-open`，已经在跑的就用它），回 `{v:1, installed, version, running, port, token}`；`{"action":"install"}` 装上。没有 DSH 的电脑照样能用其他 Agent。用户自己的 DSH 设置和密钥不改。

## 网关

### 连接

一条可靠的字节流（局域网 TCP、跨网自建零知识盲中继 [`dsh-go-relay/1`](gateway-relay.md)，或经中继带内协商升级的 WebRTC P2P 数据通道），里面是 `u16` 大端长度加一条 Noise 消息。握手用 `Noise_IK_25519_ChaChaPoly_SHA256`，prologue 是 `dsh-go-gateway/1`：发起方事先知道主机的公钥，双方的长期密钥就是身份，没有账号。普通重连时若同时配置了局域网地址与中继，发起方先给局域网短暂领先窗口再与中继竞速，只允许胜出路径发送激活 ping；一次性配对时严格先试局域网再回落中继，避免双路抢耗配对口令。

握手的两条消息各带一段 JSON：

| 方向 | 内容 |
|---|---|
| 发起 → 主机 | `{v:1, name, platform, pair?, caps?}`，`pair` 是配对口令，`caps` 为可选能力列表（如 `["p2p"]`） |
| 主机 → 发起 | `{v:1, name, id, platform, version, token, caps?, iceServers?}`，或 `{v:1, error}`，然后关闭 |

`error` 是 `unknown`（没配对过或已移除）、`expired`（口令过期或用过）、`version`。`token` 是主机 HTTP 接口的令牌，只在加密连接里给。

发起方握手一完成就发一个 ping；主机收到第一条能解开的传输消息后才把它当作已连上，所以重放录下的握手消息顶不掉在线的连接。

握手之后每条消息是 `u8 类型 + u32 大端流号 + 内容`：

| 类型 | 名字 | 内容 |
|---|---|---|
| 0 | open | `{service}`：`agents`（主机自己的端口）、`dsh`、`hive`、`p2p`（经中继连接时的带内 WebRTC 信令流） |
| 1 | data | 字节 |
| 2 | end | 这一侧写完了 |
| 3 | reset | 出错或不要了，内容是原因 |
| 4 | credit | `u32`，再允许对方在这条流上发这么多字节 |
| 5 / 6 | ping / pong | 流号 0 |

发起方开的流用奇数，主机开的用偶数。每条流起始额度 256 KB，收的一方消化后归还。20 秒没有任何消息就 ping，再过 20 秒没回应就断。一条慢的流不能拖住别的流。

### 配对

主机生成口令，5 分钟有效、只能用一次，二维码和可复制的链接是同一个东西：

`dshgo://pair?v=1&k=<公钥 base64url>&s=<口令 base64url>&n=<名字>&a=<ip:port>,<ip:port>[&r=<中继 URL>]`

`a` 与 `r` 至少存在其一：局域网配对只带 `a`，开启自建中继后附带规范化 `http(s)://` 地址 `r`（纯中继链接可省略 `a`）。扫码的一方先依次试局域网地址，不通再走 `r` 中继，把口令放进握手（若自建中继启用了 `RELAY_TOKEN`，客户端提示输入访问令牌并仅存于本机安全存储）。成功后双方互相记住公钥（以及可选中继地址），以后只认公钥。任何一方都能移除对方，移除后马上断开并清理对应中继令牌。

主机默认不对外监听。第一次打开配对页才开始监听，配对过设备就一直开着；移除最后一台设备就关掉。

环境变量 `DSH_GO_GATEWAY_HOST` 改网关监听的地址（默认所有网卡）。自动化验收和测试设成 `127.0.0.1`：只在本机回环上监听，Windows 防火墙不会弹窗，也不会留下规则。设了它手机当然连不上，所以只用于不需要手机的运行（`tooling/desktop/run-real.ps1`、`app/test/desktop/`）。

### Windows 防火墙

网关第一次真的在局域网上监听时，Windows 会为没有规则的程序（随包带的 `node.exe`）弹出“允许通过防火墙”。放行要管理员确认；关掉或取消会留下阻止规则，从此手机在同一个 Wi-Fi 里找不到电脑，而电脑上一切正常，这是最难查的一种失败。回环地址不触发它。

方案（按程序加一条规则，不按端口：端口会变，程序规则也不把别的东西放进来）：

1. **别让系统来问。** 安装包（以后做）安装时加规则；没有安装包时，第一次打开配对页、监听之前，界面用一句话说明：“要让同一个 Wi-Fi 里的手机找到这台电脑，Windows 需要允许 DSH Go 的主机接入局域网，要你确认一次。”同意才提权执行 `netsh advfirewall firewall add rule name="DSH Go 主机" dir=in action=allow program="<安装目录>\data\node\node.exe" profile=private enable=yes`（程序规则同时覆盖 TCP 和 47115 的 UDP 发现）。只放“专用网络”，公用网络（咖啡馆）不放，手机在那里连不上，页面直说原因。
2. **探测不需要提权，已实现。** 主机在 Windows 上开始监听后读一次防火墙：`GET /dsh-go/v1/gateway` 多一个 `firewall`：`allowed`（有放行规则）、`blocked`（有阻止规则，它压过放行）、`missing`（没有规则）、`null`（不是 Windows、只在回环上监听或查不到）。界面据此：`missing` 显示第 1 点的那句话和按钮；`blocked` 说“Windows 里有一条阻止规则”，同一个提权步骤先删旧规则再加；`allowed` 什么都不说。
3. **拒绝了也能用。** 不同意提权，电脑照常用，只是手机连不上，配对页保留那句话，不反复弹。
4. **更新和卸载。** 规则按 `node.exe` 的路径，安装目录变了要重加；卸载删规则。
5. **没选的做法**：全局打开某个端口（范围更大）；让用户自己去防火墙设置里点（会点错）；总是监听回环加中转（局域网直连是这个产品的第一条路）。

待做：提权那一步（要界面上的同意和一个提权的小程序）、安装包里的规则、界面上的那句话。

### 找回来

电脑换了地址时，App 向局域网广播 `{"dshgo":1,"find":"<公钥 sha256 前 16 位 hex>"}`（UDP 47115），认得自己的主机单播回答 `{"dshgo":1,"here":"…","port":n}`。回答只是线索，身份仍由握手确认。拨号出去的电脑连不上时也这样问（子网广播地址和 255.255.255.255），握手成功后才记下新地址。

### 电脑之间

两台电脑配对后直接连一条 `hive` 流（每行一个 JSON 的蜂巢帧，放行规则和经手机时相同：`hive`、`t/…`、`to/…`），手机不在也能一起干活。手机连着两台电脑时可以替它们牵线：向一台要配对链接，交给另一台的 `POST /dsh-go/v1/gateway {"action":"join","link","relayToken?"}`。若对端通过自建中继可达，重连时同样先试局域网与 UDP 发现，失败后自动回落中继。

### 接口

`/dsh-go/v1/gateway`，只给持有主机令牌的一方：

- `GET` → `{v:1, id, name, listening, port, addresses, firewall, relay: {enabled, url, hasToken, status: "off"|"connecting"|"connected"|"error", error}, pairing: {link, expires}|null, devices: [{id, name, platform, kind: "app"|"computer", online, path: "lan"|"p2p"|"relay"|null, lastSeen}]}`（`relay` 永不回传令牌明文）
- `GET ?watch=1` → 同样内容的 SSE，变了就发
- `POST {"action":"pair"}`、`{"action":"cancel"}`、`{"action":"join","link","relayToken?"}`、`{"action":"rename","name"}`、`{"action":"remove","id"}`、`{"action":"firewall"}`、`{"action":"relay","enabled?","url?","token?"}`（`url`/`token` 传 `null` 或空串清空，省略则保持不变）

命令行（`dsh-go-agents`）：

- `dsh-go-agents pair [--relay <url>] [--relay-token <tok>] [--json]` — 生成配对链接（可同时配置中继）
- `dsh-go-agents join <link> [--relay-token <tok>] [--json]` — 加入另一台电脑（支持 `&r=` 中继链接）
- `dsh-go-agents relay status | set <url> [--token <tok>] | on | off [--json]` — 查看或配置自建中继
- `dsh-go-agents devices [--json]` — 列出已配对设备与当前连接路径（`lan` / `relay` / `offline`）

### 经中继带内 P2P 直连升级

当连接通过中继建立且双方在握手 JSON 中均声明 `caps: ["p2p"]` 时，发起方在后台自动发起加密带内 WebRTC 升级，不阻塞中继会话的立即使用：

1. 在既有加密中继会话上打开 `p2p` 流，以按行分隔的 UTF-8 JSON（单行上限 128 KiB，每侧最多 64 条 trickle ICE，默认 15 秒超时）交换 `offer`（附合并后的 `iceServers`，来源依次为中继 `ready`、主机握手回包与默认公共 STUN）、`answer`、`ice` 与出错时的 `abort`。
2. 协商有序二进制 DataChannel **`dsh-gw`**；通道上采用与远程传输一致的 `RTCH` 12 字节大端分片协议（`<= 8 KiB` 透传，`> 8 KiB` 按 8 KiB 切块重组），将其封装为标准网关字节流。
3. `dsh-gw` 打开后，在其上重新执行完整的 `dsh-go-gateway/1` Noise IK 握手并发送激活 `ping`；客户端原子切换活跃会话至 `p2p` 并关闭旧中继会话，主机收到首条可解密传输帧后将路径切换为 `p2p`，上层本地转发端口与 `ComputerLink` 在线状态保持不断。
4. 任一环节失败、对方未声明 `p2p` 或超时（含无 `flutter_webrtc` 的鸿蒙端）均静默回退并关闭临时 Peer，不中断当前中继连接。

### 内置 DSH Remote 账号与同密钥统一路由

独立 Agent 主机内置 ds-harness-remote 支持（`/dsh-go/v1/remote-account` GET/POST 与 `?watch=1` SSE）：

- **同密钥统一身份**：主机默认复用网关的 32 字节 X25519 公钥注册 `role:'host'`（仅在 409 / 吊销时轮换），并注册伴随 `role:'client'`（配对受限模式自动降级为 `hostOnly`）。移动端按 `identityKey` 自动合并同一台电脑的已配对条目与 DSH Remote 列表，不再重复显示。
- **智能路由回落**：已配对电脑优先走网关路径（局域网 → 自建 `dsh-go-relay/1` + 带内 WebRTC P2P）；离线或离开局域网且未配自建中继返回 `unreachable` 时，若同账号下存在同密钥在线 DSH Remote 主机，自动核验相同 32 字节公钥并回落至 DSH Remote（不绕过 `keyChanged` 校验），且无 DSH 引擎时保持 `hasDsh: false`（agents-only 模式正常工作）。
- **多主机并发蜂巢**：客户端 `RemoteAccount` 按主机 ID 维护并发连接池；手机蜂巢可同时接入多台 DSH Remote 主机，桌面「设备」页登录后可一键让同账号下多台其他电脑并发「加入蜂巢 / 断开」。

## 界面

参考现有的设计系统（`AppMotion`、`AdaptiveLayout`、`docs/design/polish-guide.md`），克制、信息密度高、不花哨。

- **窗口**：自绘标题栏 40 高，和背景融为一体，右边是系统按钮；最小 880 × 600；记住大小和位置。关闭按钮默认收进托盘，主机继续跑。
- **左栏**（可折叠到 68）：`对话 · 蜂巢 · 设备 · Agent`，下面是会话列表，最底下是这台电脑的状态。选中的底色滑过去，不跳。
- **中间**：自己的导航栈，进设置、详情时左栏不动。阅读内容有最大宽度，蜂巢和看板用满。
- **右栏**：对话详情、群的看板。
- **蜂巢宽屏**：左边群列表，中间蜂巢图，右边动态，一屏看全。
- **鼠标和键盘**：悬停有反馈；右键等于长按；`Ctrl+K` 搜索、`Ctrl+N` 新对话、`Ctrl+1…4` 切换、`Ctrl+B` 左栏、`Ctrl+,` 设置、`Esc` 返回；Enter 发送、Shift+Enter 换行。
- **首次打开**三步：扫描这台电脑（Agent 一个个亮起来，已登录、要登录、可安装）→ 扫码连手机（可跳过）→ 开始。不要求先装 DSH 或填 Key。
- **设备页**：左边二维码，右边分两组排布——上方为已连设备、双操作条（加入另一台电脑 / 添加 SSH 主机）与 SSH 主机卡片（支持免装 DSH 的仅 Agent 模式与 TOFU 门禁蜂巢开关），下方以「跨网连接」分区展示免登录自建中继卡片（开关、自建中继地址、只写访问令牌与独立部署说明）及可选 DSH Remote 卡片（服务器地址、OAuth / 手机 8 位扫码配对 / 邮箱密码与 2FA 登录、主机上线状态、同账号多主机一键加入蜂巢）；扫上的一刻二维码化成那台设备。

手机专属的功能（手机操控、悬浮宠物、看屏、系统灵动岛、手机运行环境）在桌面上不出现。
