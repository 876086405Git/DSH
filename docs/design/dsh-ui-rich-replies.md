# 可视化回复：流式出卡、图表、全屏与 HTML 小应用

[`dsh-ui-live-cards.md`](dsh-ui-live-cards.md) 讲交互卡本身（数据、公式、控件、题目、计时器、清单）。这一篇讲之后加上的：卡片边写边出、更多图表、点开全屏放大、长按保存与分享，以及 ```` ```dsh-app ```` 的 HTML 小应用。模型的写法分两层：三端系统提示里精简的「可视化回复」一节，和按需加载的 `dsh-go-visual` 技能（§5）；开关仍是设置里的「可视化回复」。

## 1. 流式：边写边出

围栏还没闭合时（`dsh_ui_partial.dart`），按 JSON 宽松地读到哪算哪，只把**写完整的**部分交给普通解析器，画进它最终会待的那张卡里：

- 根节点的已写完字段（`title` 等）和 `children` 里写完的组件；正在写的 `stack` / `form` / `grid` / `collapsible` 也这样递归（它们只往后加，前面的不动）。`tabs` / `accordion` / `carousel` / `timeline` 按 `items` 来：写完的分区照出，正在写的分区标题写完就出现，里面的组件再一个个出。`row`、图表等其他组件要整个写完才出现：半行会随格子到来反复重排，半张图是错的。
- `data`、`calc` 没写完前什么都不画（第一帧就要算对）；根节点还没写出 `type` 时仍是骨架。
- 正在写的组件画成一块呼吸的灰块（按它的半截源码猜形状）；组件之间显示一行灰条。整段 JSON 写完、只差闭合围栏时不再有灰块。
- 交互卡流式期间先按初始数据画出、输入是禁用的样子；写完才接上本地编辑。
- 同一张卡从头到尾（卡片内容挂在固定的 GlobalKey 上，交互卡写完换成交互宿主时原地挪过去）：写完时已在屏幕上的组件不重建、图表不再生长；新到的顶层组件淡入上移 8dp（`AppMotion.standard`，减少动态时直接出现）。
- 半截源码里不是 JSON 的东西（`NaN`、`1e999`、坏的 `\u` 转义）只会让读取停在那里，绝不抛到界面上。
- 开销：只有新写的文字里出现括号时才重读（什么都还没读出来时也一样）（不带括号的 token 不可能让任何东西写完）；读到的完整部分不变就不重新解析、复用同一个卡片 widget。7.5 KB 的源码重读一次约 0.25 ms（JIT）。

模型侧的约定：根节点用 `stack`（或 `form`），先写 `type`、`title`、`data`、`calc`，最后写 `children`，卡片才能边写边出（常驻提示和技能都写明）；根节点是 `row` 等其他组件时，写完前一直是骨架。

## 2. 图表

代码：`dsh_ui_chart.dart`（入口与共用的动效、缓存）+ part 文件 `dsh_ui_chart_xy.dart`（柱 / 横柱 / 折线 / 面积 / 堆叠 / 柱线组合）、`dsh_ui_chart_scatter.dart`、`dsh_ui_chart_radar.dart`、`dsh_ui_chart_gauge.dart`、`dsh_ui_chart_heatmap.dart`，第四批的 `dsh_ui_chart_gantt.dart` / `_funnel` / `_waterfall` / `_boxplot` / `_candle` 和共用的表头与坐标轴留白 `dsh_ui_chart_frame.dart`；模型在 `dsh_ui_chart_model.dart`。只给模型卡用：插件视图的 schema 不变，插件写了新字段一律忽略。

| kind | 写法 | 上限 |
|---|---|---|
| `scatter` | `series: [{name?, points: [[x,y] \| [x,y,size] \| {x,y,size?,label?}]}]`，`xLabel` / `yLabel` / `xUnit` / `unit`，`trend: true` 每组一条最小二乘虚线 | 6 组、共 300 点；带 size 是气泡图（按面积），≤16 个带名字的点直接标名 |
| `radar` | `categories`（轴）、`series`、`min` / `max` | 3–12 轴、4 组；轴数不对按柱状画并记一条问题 |
| `gauge` | `value`、`min`（默认 0）、`max`（默认 100）、`unit`、`label`、`target`、`bands: [{to, tone}]` | 6 段；240° 弧，数字滚动 |
| `heatmap` | `x`、`y`、`values: [[…]]`（null 空格） | 60 列、31 行、400 格（一年日历 7×53 放得下）；跨正负时以 0 为中心双向色阶 |
| `stacked: true` | bar / hbar / area（也认 `stackedBar` / `stackedArea`） | 提示里列各层和合计；写在 line 上忽略 |
| 柱线组合 | bar 里某组 `"kind": "line"`，`"axis": "right"` 用右轴（`unitRight`） | 只在 bar 里生效；右轴与左轴刻度数相同、共用网格线 |
| `gantt` | `tasks: [{name, start, end? \| days?, progress?, group?, milestone?}]`，`today`（默认当天在范围内就画，`false` 不画） | 40 个任务；只写日期的 `end` 含当天；结束早于开始时先对调；卡片里约 10 行，多了上下滚 |
| `funnel` | `stages: [{label, value}]` | 12 层；相邻层标转化率，点一层看「占首层」 |
| `waterfall` | `steps: [{label, value?, total?}]`；`total: true` 画合计（有 `value` 时从这个数重新累计） | 40 步；增绿减红，虚线连接 |
| `boxplot` | `boxes: [{label, values}]`（自动算四分位、1.5 IQR 须线和异常值）或 `{label, min, q1, median, q3, max, outliers?}`；`horizontal: true` | 20 个箱子、每箱 2000 个原始值 |
| `candlestick` | `candles: [{t, o, h, l, c, v?}]` 或数组；`rise: "red"`（默认，红涨）\| `"green"` | 250 根（保留最新）；有 `v` 就画成交量 |

- 色阶在 Oklab 里从卡片底色渐到主题主色，深色模式下也均匀；颜色全部来自主题，不写死。
- 文字测量和几何按「数据 + 尺寸 + 样式」缓存，数据变一次只算一次；生长和过渡由画笔按动画重绘，不重建组件树，刻度跟着平滑移动。减少动态时一律瞬时到位。
- 点按（或拖动）读数：散点读最近的点，雷达读一根轴上各组的值，热力图读「行 · 列」和数值。
- 行（`row`）里的最小宽度：仪表 150（两个能并排），其他图表 260。
- 数值轴两端留白不越过 0：全是正数的图，纵轴不会画到负数。
- 流式骨架：甘特和漏斗按横条猜（条数取已写出的任务或分层数，夹在 3–8），横向箱线图固定 4 条，K 线、瀑布和竖向箱线图按普通图表（仪表、热力图、环形另有自己的骨架）。

## 3. 全屏

代码：`dsh_ui_fullscreen.dart`（`DshUiExpandable`、`dshUiOpenFullscreen`、`dshUiExpands`）、`dsh_ui_fullscreen_plot.dart`（`dsh_ui_plot.dart` 的 part）、`dsh_ui_fullscreen_chart.dart`、`dsh_ui_fullscreen_table.dart`。函数图、图表、表格外面统一包 `DshUiPieceActions`（`dsh_ui_actions.dart`）：**模型卡**里的再加 `DshUiExpandable` 的全屏键；插件视图保持作者画的布局，不加键，改从长按菜单进全屏（§6）。

- **哪些有全屏键**：函数图都有；图表除环形和仪表都有；表格超过 3 列或 6 行。键在内容右上角上方一条 28dp 的带里（键整个在点击区内）（不压图例、单位、表头），44×44 只接点按，从键上开始的拖动照样进图表读数；无障碍标签「全屏查看」。
- **打开**：从卡片原位置展开成整页（根导航器），关闭时缩回；转屏会重新定位；减少动态时直接出现。全屏里是打开那一刻的快照，卡片之后的编辑不同步过去。
- **函数图**（`DshUiPlotZoom`）：双指横向只缩 x、竖向只缩 y、斜着一起缩；单指平移带惯性；双击或「复原」回到原范围；滚轮也能缩放。按当前视野两侧各多半屏重新采样（约一像素一个样本，拖动中最多每 32ms 一次，松手再精确采一次），渐近线照样断开；读数是公式在那一点的精确值。刻度和小数位随缩放重算。
- **图表**：铺满页面高度（先量出图例和轴标题再扣掉）。柱 / 折线 / 面积超过 12 个类别时放不下就单指左右滑、双指捏合调宽；横向柱状把行加高（最多 56），再多就上下滚。瀑布超过 12 步、K 线超过 60 根同样能横滑；甘特图跨度长时横滑，任务名钉在左边。横滑时图例、单位和纵轴刻度（包括右轴）钉住不动，只有绘图区在滑；双指捏合按绘图区（扣掉坐标轴留白）换算，手指下的类别不漂移，捏合中换手指会从当前宽度重新开始。
- **顶栏**：关闭之外有「保存到相册」和「分享」（函数图另有「复原」），存的是当前这一块按卡片画法重画的图。
- **表格**：上下左右都能滚，表头和第一列钉住（单元格先逐个量好，钉住部分和滚动部分严格对齐）；隔行底色、数字右对齐等宽；横滑后第一列右侧淡出一条边线。

## 4. HTML 小应用（```` ```dsh-app ````）

模型做不到用原生卡片表达的东西（小游戏、模拟、D3 / Chart.js 可视化、小工具）时，写一段完整的单文件 HTML，聊天里就地跑在 WebView 卡片里。代码在 `dsh_ui_app_*.dart`，`MarkdownBody._buildCode` 按语言 `dsh-app` 分流；普通 ```` ```html ```` 仍是代码块。

- **隔离**：不开任何 JS 通道，页面没有办法调 App。每个应用一个假地址 `https://<源码哈希>.app.dsh-go.invalid/`，存储彼此隔开、同一个应用再开还能找回，相对链接无处可去。
- **能回报的只有三件事**：内容高度、「画好了」、未捕获的错误，经 `console` 带每次加载随机码的行传回。伪造它们最多改自己卡片的高度（有上下限）或出现时机。
- **文档的开头是固定的**：`<!doctype html>`、字符集、内容策略、viewport、基础样式、回报脚本，之后才是模型写的全部内容（连同它自己的 doctype 和注释），所以没有任何应用文字能跑在策略前面。
- **内容策略**：只放行 https / wss（CDN、API 能用）；所有 http（包括本机引擎和 127.0.0.1 上的 SSH 转发）、`file:` / `content:`、表单提交都拦下；`frame-src 'self' data: blob:`，不能嵌别的网站（跨域 iframe 有自己的策略，会绕开这里）。主框架开始加载本应用以外的 http(s) 页面时（安卓的 POST 不经导航回调）重新载入并提示一次，3 秒内第二次就停在空白页。安卓关掉文件访问和定位；内容访问留着给文件选择器。
- **链接**：页内锚点正常；外部网站只认 https 的公网地址（http、localhost、局域网和链路本地地址都拦），且只在用户碰过这张卡后 1.5 秒内才弹「在浏览器打开 example.com？」，拒绝一次后到重新载入前不再问；`intent:`、`javascript:` 等其他协议一律拦。相机、麦克风请求直接拒绝；alert / confirm / prompt 画成 App 自己的对话框，连弹会被静音（看不见时也算），静音后一秒才回答；console 每秒最多 40 条，错误去重、每次加载最多 10 条。
- **外观**：注入基础样式、深浅色 CSS 变量（`--dsh-bg`、`--dsh-accent` 等）和 viewport；换主题就地换样式不重载。字号与深浅色走现有 `WebViewGuard`，渲染进程崩了显示「小应用已停止 · 重新打开」。
- **预算**：同时跑几个按手机内存分档，和岛屿共用 `maxLiveIslands`：低内存或未知 1 个，约 6 GB 起 2 个，约 10 GB 起 3 个；手机答复内存前（几毫秒）只显示骨架、不先启动。离屏半屏内才建 WebView，约三屏外释放并记住高度（滚回来不跳）。点「点按运行」会挤掉最久没用的那个；系统报内存紧张时关掉屏幕外的；全屏中的从不被挤。
- **离屏真的停**：Android 的 `onPause` 只停动画帧、JS 定时器照跑，所以前缀脚本里有一段「安静」垫片：卡片滑出屏幕、被别的页面盖住或 App 退到后台时，App 通知页面隐藏——`document.hidden` 变真并派发 `visibilitychange`，动画帧暂停，`setInterval` 撤掉（回来时错过了就只补一拍），隐藏期间到点的 `setTimeout` 回来再跑，正在播的音视频先暂停。游戏状态都留着；时钟不停，按帧间隔算物理的游戏回来会看到一个长帧。Promise、Worker、Web Audio、网络请求不受影响。
- **主框架导航**：只放行应用自己的地址（含 `#锚点`）；`about:blank`、`about:srcdoc`、带查询参数的都拦，否则会把整个应用替换掉（鸿蒙 fork 有一处把 `isMainFrame` 写死为 true，安卓同样适用）。
- **高度与手势**：先在 480dp 的隐藏页里量高度，卡片在 160–480dp 之间自适应（每 120ms 最多变一次），超出就在卡内滚动（之后内容长高、变矮跨过这条线也会切换）。卡内竖滑归聊天列表，横滑和点按归应用；全屏时所有手势归应用。全屏把同一个 WebView 挪过去，游戏状态不丢。
- **什么时候自己跑**：只在聊天消息里（有 `DshUiScope`）自己启动；别处（如酒馆角色卡的作者备注）只显示「点按运行」，点了才跑。
- **出错**：卡片标题栏显示「N 个错误」，展开看错误、复制，或「让 AI 修复」（发一条带错误的消息；全屏页也有）。超过 128 KB 不运行，给出源码。没有 WebView（测试、桌面）时显示一句说明和源码。
- **复制 / 分享 / 导出**：整段 HTML 换成一行「[小应用] 标题」（`dshAppSummaryOf`）。

- **鸿蒙**（按 fork 源码核对）：console、对话框、`onPageStarted` 都有，高度和错误能回报；拿不到 console 时加载完 800ms 显示、卡片用满 480 在里面滚、不报错误。fork 的 `onWindowNew` 会建一个没有限制的 WebView 对话框，但主组件设了 `multiWindowAccess(false)`，`window.open` 又被置空，弹窗走不到那里。fork 没公开关闭文件访问和定位的接口，这两项在鸿蒙上没设。

**未验证**：以上都只在假 WebView 的测试里跑过；三端真机都还没试。鸿蒙上要看：iframe 会不会也走导航拦截（会的话 data:/blob: iframe 可能空白）、定位默认行为、`<input type=file>`、安静垫片配合后台暂停的实际耗电。

## 5. 模型怎么学会写：常驻提示 + dsh-go-visual 技能

写法分两层，按「每条回复都要的」和「用到才要的」切开：

- **常驻提示**：三端写进 `$DSH_HOME/AGENTS.md` 的「可视化回复（dsh-ui）」一节，每次请求都带，只在设置「可视化回复」开着时写（引擎下次启动生效）。只放：什么时候画、围栏格式、v1 常用组件一行、必守规则（一个对象、≤4 KB、真实数据、结论在前、回答组件放最后然后停、不收秘密、根节点 stack 与流式顺序）、一个例子，以及一句「写交互卡、题目 / 表单、plot、计时器 / 倒计时 / 清单、bar/hbar/line/area/donut 以外的图表或 dsh-app 前先加载 `dsh-go-visual`」。中文约 1.4k 字（拆分前 4.5k）。
- **技能** `app/assets/skills/dsh-go-visual/`：`SKILL.md`（要不要画、问题 → 图表、必守写法、审美、自查）+ `references/`（`components.md` 全部组件与上限、`charts.md` 全部图表、`examples.md` 10 张示例卡、`app.md` 小应用）。正文是中文（同其他内置技能），front matter 中英两句；卡片文字按用户的语言写。
- **安装**：和其他内置技能一样，本机引擎每次启动时 `uiSkillAutoInstallProvider` 按 `extraSkillLoadersProvider`（`app/lib/ui_config/ui_skill.dart`）经原生事务写进 `$DSH_HOME/skills/dsh-go-visual/`。它排在 `companion-adapt`、`pet-theme` 前面：iOS 和鸿蒙的白名单不收那两个，被拒后这一批可能就此结束。资产平铺在 assets 目录，`manifest.json` 把每个文件映射到技能文件夹里的位置（`ref-charts.md` → `references/charts.md`）；三端原生各有一份技能名白名单（`ManagedSkillInstaller.kt`、`EngineSkills.swift`、`ManagedSkillCore.ets`），加新技能三处都要加，`pubspec.yaml` 也要列目录。SKILL.md front matter 里有 `# dsh-go:managed` 时 App 逐文件比对、不同才覆盖；用户删掉这一行后整个文件夹归用户。远程主机不自动装。
- **开关**：技能总是安装（App 从不删除已写的技能文件夹，按开关装卸也收不回）。由两处管住：常驻一节只在开关打开时写，它是唯一叫模型加载技能的地方；技能的 `whenToUse` 写明全局指令里没有这一节就不用、也不写 dsh-ui。

**怎么保持同步**：

- 常驻一节以 `GuestSetup.kt` 的 `DSH_UI_SECTION` 为准，`EngineChannel.swift`、`RuntimeController.ets` 逐字相同；英文 `DSH_UI_SECTION_EN` 只在安卓，内容与中文等价。
- 这个技能没有生成器：`app/assets/skills/dsh-go-visual/` 里的文件就是源文件，直接改（和 `dsh-go-support`、`dsh-go-ui`、`pet-theme` 一样；AGENTS.md「禁手改」指的是 `dsh-go-guide`、`dsh-go-plugin`、`companion-adapt` 这类由脚本生成的）。
- 解析器的字段、上限、别名一变，同步改源文件 `ref-components.md` 或 `ref-charts.md`（装到引擎里叫 `references/components.md`、`references/charts.md`）；新组件、新图表种类在那里补一节，常用的再补一张示例。只有每条回复都用得上的东西才进常驻一节；需要先加载技能的那类，在常驻最后一句的清单里点名。
- `app/test/chat/dsh_ui/dsh_ui_skill_examples_test.dart` 守着这些：技能清单与文件对得上、是受管技能；技能里每张 ```` ```dsh-ui ```` 卡都能解析且零问题（静态 ≤4 KB、交互 ≤8 KB，根节点 `type` 在前、`children` 在最后）；三端中文一节逐行相同；中英两节都指向技能、例子能解析、长度不超预算（中文 1600 字、英文 3200 字符）。片段（单个组件、公式）用 ```` ```json ```` 围栏；其中 `ref-charts.md` 里以 `{"type":"chart"` 开头的图表片段会套进一张卡解析、要求零问题，别的片段不解析。

**未验证**：引擎是否在该加载时真的加载技能、加载后是否照着写，只能在真机上看；离线测试只证明文字和示例本身是对的。

## 6. 长按：保存、分享、复制

代码：`dsh_ui_actions.dart`（手势与菜单）、`dsh_ui_actions_image.dart`（离屏重画成图）、`dsh_ui_actions_csv.dart`。

- **卡片**：在模型卡里没有控件的地方长按，弹「保存图片 / 分享图片 / 复制文字」（文字是卡片的一行摘要）。按下时先做命中测试：落在 `Listener` / `GestureDetector`、手形光标的 `MouseRegion`（Material 滑块只能这样认出）或可点链接上，卡片的长按不参与，滑块按住再拖照常。卡片在树里更深，长按比消息的选词先到；代价是卡片里的文字不能再长按选词，用「复制文字」或消息菜单的「选择文字」。卡片外面消息的长按不变。
- **图表、函数图、表格**：长按总是弹这一块的菜单：全屏查看（有全屏键的才有）/ 保存图片 / 分享图片 / 复制数据（CSV：表格按行列；柱 / 横柱 / 折线 / 面积（含堆叠和柱线组合）、环形、雷达、漏斗、瀑布按类别 × 组；热力图按网格。散点、仪表、甘特、箱线、K 线和函数图没有）/ 复制文字（只在模型卡）。手指停住后，图表的读数和横滑让位。插件视图一样有这个菜单（不加全屏键，排版不变）。
- **复制出去的 CSV**：以 `=`、`+`、`-`、`@`、制表符或回车开头的文字前面加 `'`，粘进表格软件不会被当成公式；真正的数（含负数、百分数）保持是数。
- **出图**：经 `OverlayPortal` 在卡片自己的上下文里离屏重画一份静止的副本（没有动画、没有全屏键），交互卡的编辑、已作答状态、插件配色、深浅色都和屏幕上一致；3 倍清晰度，长边不超过 4096 px；卡片底色、20dp 边距，底部一行很淡的「DSH Go」（`DshUiPicture.footer`，设成 null 就去掉）。整张卡出图和屏幕上一样，宽表格在卡片边缘截断；单独存表格是完整宽度。已勾选但还没发送的选项也画进图里。
- **存和分享**：复用 `image_actions.dart` 的 `saveImageToGallery` / `shareImageFile`（`dsh/media` 通道和 `share_plus`）和 `MenuSheet`；存相册被拒时用现有的带「去设置」的提示。
- 长按不进无障碍语义（不抢消息的读屏长按），所以读屏用户拿不到这些菜单。

**未验证**：写相册（MediaStore / 鸿蒙相册）、系统分享面板、真机上长按的手感，以及卡片里长按能否真的压住安卓的选词，都要真机看。
