# 组件参考

字段后的 `?` 表示可省。括号里的数字是上限：超了不会报错，而是截断并在卡片上标出「已截断」，所以按上限写。图表的字段在 [charts.md](charts.md)。

## 1. 根节点与两种卡

```json
{"v":2,"type":"stack","title":"标题","data":{},"calc":{},"children":[]}
```

- `type`：根节点用 `stack`；交互卡收集信息时可以用 `form`。
- `title`（80 字）：卡片标题，也会出现在用户回复的第一行，让你认出答的是哪张卡。
- **静态卡**：只用下面 §2 的 10 种组件，没有 `v`、`data`、`calc`。上限：组件 40 个、嵌套 6 层、每个容器 16 个子组件。
- **交互卡**：根节点写 `"v":2`。上限：组件 80 个、嵌套 8 层、每个容器 24 个子组件、输入 32 个、`calc` 24 条。不写 `"v":2` 时，只要根节点有 `data` / `calc`、任何地方有公式 `{"=": …}`、或用到 §2 以外的组件，也按交互卡读；但请明确写上 `"v":2`。
- 源码：静态卡建议 ≤ 4 KB、交互卡 ≤ 8 KB；超过 16 KB 整块显示成源码。
- 宽松但别依赖：解析器会修注释和尾逗号（并在卡片上记一条）、把静态卡里的数字字符串当数字、把直接给的组件数组当 `stack`、忽略不认识的字段；坏掉的子组件画成一行灰色占位并写出路径。

## 2. 静态卡的 10 种组件

| type | 字段 | 说明 |
|---|---|---|
| `stack` | `children` | 竖排。 |
| `row` | `children` | 横排，窄屏自动换行。图表要约 260 宽（仪表 150），一行别放两个图表。交互卡里一行 2–4 个 `metric` 会并成一条数字带。 |
| `text` | `text`（2000 字），`tone?: "muted"` | Markdown。`muted` 是灰色小字，适合口径说明。 |
| `metric` | `label`（200），`value`，`tone?`，`caption?`（200） | `value` 可以是文字或数字；数字自动去掉多余的 `.0`，一万以上加千分位。`tone`：`good` / `warn` / `bad`。 |
| `chart` | 见 [charts.md](charts.md) | |
| `compare` | `items: [{title, badge?, rows}]` | 2–4 项；`title` 40 字，`badge` 12 字；`rows: [[名称, 值]]` 每项最多 8 行（名称 40 字、值 80 字），也可写成 `{名称: 值}`。 |
| `steps` | `items: [{label, status?, detail?}]` | 最多 12 步。`status`：`done` / `current` / `todo`（默认）/ `failed`。项也可以直接写文字（当作 `todo`）。 |
| `callout` | `text`（2000 字，Markdown），`tone?` | `tone`：`info`（默认）/ `good` / `warn` / `bad`。 |
| `options` | `id`，`options: [{label, description?}]`，`multi?`，`freetext?` | 最多 8 项；`label` 80 字，`description` 200 字；同名的项只留第一个。`multi: true` 可多选。`freetext: true` 或一句提示词（`"自己写一个"`）会在选项下加输入框。 |
| `confirm` | `id`，`confirmLabel?`，`cancelLabel?` | 按钮字各 12 字以内，默认「确认」「取消」。 |

别名（能读，但请写标准名）：`tone` 的 `success` / `positive` = `good`，`warning` / `caution` = `warn`，`danger` / `error` / `negative` = `bad`，callout 的 `note` = `info`、`tip` = `good`；`steps` 的 `completed` / `complete` / `success` = `done`，`active` / `doing` / `in_progress` / `running` = `current`，`pending` / `waiting` = `todo`，`error` / `blocked` = `failed`；`steps` 项的 `title` = `label`。

## 3. 交互卡：数据、派生值与公式

- `data`：初始值（数字、文字、`true` / `false`，可以嵌套对象）。名字用字母开头、只含字母数字下划线（`unit_price`）；有 `plot` 时别用 `x`（它是自变量），也别用 `pi`、`e` 和函数名。
- `calc`：`{名字: "公式"}`，按书写顺序算，后面的能用前面的；最多 24 条。**在初始数据下要算得出来**：算不出的项（除以 0、用到不存在的名字）会被拿掉并在卡片上记一条问题。
- `bind`：输入组件改哪个数据，写 `data` 里的名字（`"price"`，嵌套写 `"a.b"`）。两个输入不能绑同一个名字。不写 `bind` 的输入公式读不到。
- 输入没有初值时：开关是关、滑块在 `min`、步进器在 0（或离 0 最近的一端）。
- 选项（`segmented` / `select` / `chips`）的值一律当文字比较：`30` 和 `"30"` 是同一个选项；公式照样把 `"30"` 读成 30。
- 用户的编辑只在手机上重算，不会发消息给你；翻回历史还能用；重启 App 回到初值。

**公式对象**：任何要数字的地方（`metric.value`、图表的 `values`、`progress.value`、`plot` 的范围、滑块的 `max`……）都可以写

```json
{"=": "price*qty*(1-off/100)", "prefix": "¥", "digits": 0, "suffix": ""}
```

- 只写 `"="` 时结果是数字；带了 `prefix` / `suffix`（各 12 字）或 `digits`（0–6 位小数）就显示成文字，千分位分组（`¥8,000`）。
- 不能放在 `type`、`bind`、`id` 上。

**公式语言**（每条 256 字、128 个词、括号 16 层以内）：

- 直接写 `data` 和 `calc` 的名字（也可以写 `data.a.b`、`data.rows[0]`）；数字；`+ - * / %`；`^`（右结合，`-x^2` 是 `-(x^2)`）；比较 `< <= > >= == !=`（真为 1、假为 0，不能连写）。
- `if(条件, 是, 否)`（只算走到的那边）；`min` / `max`（2–8 个参数）；`abs`、`clamp(x, 低, 高)`、`round(x)` / `round(x, 位数)`、`floor`、`ceil`、`sign`、`sqrt`、`pow`、`exp`、`ln`、`log`（以 10 为底）、`sin`、`cos`、`tan`、`asin`、`acos`、`atan`、`atan2`、`hypot`；常量 `pi`、`e`。三角函数用弧度。
- `true` / `false` 读成 1 / 0，数字字符串读成数。没有字符串运算、循环、数组函数和自定义函数。结果不是有限数（`1/0`、`sqrt(-1)`）时显示「—」。

## 4. 交互卡的输入

所有输入都要 `label`（200 字）；可加 `required?: true`、`readOnly?: true`。

| type | 字段 | 说明 |
|---|---|---|
| `slider` | `bind`，`min`（默认 0），`max`（默认 100），`step`（默认 1），`prefix?`，`unit?`，`range?` | `(max-min)/step` 必须是 1–1000 的整数，否则这个滑块画不出来。`range: true` 是区间，值为 `[低, 高]`。 |
| `stepper` | `bind`，`min?`，`max?`，`step?`，`prefix?`，`unit?` | 加减按钮。 |
| `number` | `bind`，`min?`，`max?`，`step?`，`prefix?`，`unit?`，`placeholder?` | 数字输入框。 |
| `rating` | `bind`，`max?`（1–10，默认 5） | 星级，从 0 起。 |
| `toggle` | `bind` | 开关，值是 `true` / `false`。 |
| `segmented` | `bind`，`options` | 2–4 个短选项并排。 |
| `select` | `bind`，`options` | 下拉，选项多时用。 |
| `chips` | `bind`，`options`，`multi?` | 标签片；`multi: true` 可多选，值是数组。 |
| `textField` | `bind`，`placeholder?`，`maxLength?`（1–2000，默认 256），`minLength?`，`multiline?`，`maxLines?`（1–8），`pattern?` | `pattern` 只认 `email` / `integer` / `decimal` / `alphanumeric` / `slug`。密码类输入会被拒绝。 |
| `date` | `bind`，`minDate?`，`maxDate?` | 值是 `"2026-05-01"`（1900–2100 年）。 |
| `time` | `bind` | 值是 `"08:30"`。 |

- `options`：文字，或 `{label, value?}`（`label` 80 字，`value` 200 字，彼此不重复）；最多 24 项。
- `prefix` / `unit` 各 8 字，写在数值两边（`¥5,000`、`20%`、`14 m`；文字单位前自动加空格）。

## 5. 交互卡的容器

| type | 字段 | 说明 |
|---|---|---|
| `form` | `children`，`submitLabel?`（80 字），`label?` | 表单。用户点提交才把里面各项发回给你；不能套表单。可以当根节点。 |
| `tabs` | `items: [{label, children}]` | 标签页，最多 8 页。 |
| `accordion` | `items: [{label, children}]` | 折叠的几节，最多 8 节。 |
| `collapsible` | `label?`，`children`，`expanded?` | 一节可折叠的内容（细节、推导过程）。 |
| `carousel` | `items: [{label, children}]` | 一次一页，左右翻，最多 8 页。 |
| `timeline` | `items: [{label, children?}]` | 带序号的时间线，最多 24 项。 |
| `grid` | `columns?`（1–4，默认 2），`children` | 等宽格子。 |

## 6. 交互卡的展示组件

| type | 字段 | 说明 |
|---|---|---|
| `table` | `columns: [名称 或 {label, align?}]`，`rows: [[格, …]]` | 最多 8 列、50 行；列名 40 字、格 80 字。全是数字的列自动右对齐；`align`：`start` / `end`。超过 3 列或 6 行会有全屏键。 |
| `keyValue` | `items: [[名称, 值]]` 或 `[{label, value, tone?}]` 或 `{名称: 值}` | 「名称 …… 值」，最多 24 行；名称 80 字、值 200 字。 |
| `list` | `items: [{title, subtitle?, trailing?, tone?}]` | 一组行，最多 50 行；`trailing`（40 字）在行尾。 |
| `progress` | `value`，`max?`（默认 100），`label?`，`caption?`（40 字，代替百分比），`tone?`，`shape?` | 进度条；`shape: "ring"` 画成圆环。 |
| `badge` / `tag` | `text`（200 字），`tone?` | 小标签。`tone`：`good` / `warn` / `bad` / `info` / `muted`。 |
| `codeBlock` | `code`（8000 字），`language?` | 代码块。 |
| `divider` / `spacer` | `size?`：`S` / `M` / `L` | 分隔线 / 空白。 |
| `metric` | 另有 `trend: [数, …]` | 交互卡里 `metric` 可以带 2–30 个数的小走势线（`null` 留空）。 |

## 7. plot、quiz、timer、countdown、checklist

这些只在交互卡里有（写了就自动是交互卡）。

**`plot`**：函数图。

- `x: [最小, 最大]`：横轴（默认 -10 到 10）；`y: [最小, 最大]` 可省，省了按画出的内容自动定范围。
- `fn`：一条公式或公式数组，自变量是 `x`，可以用 `data` / `calc` 的名字；每条可写成 `{fn, name?, x?: [定义域]}`（`name` 40 字；定义域外不画，比如抛物线到落点为止）。最多 4 条曲线，每条采样 161 点；跨过渐近线自动断开。
- `points: [[x, y]]`（200 个）、`marks: [{x, y, label?}]`（8 个，`label` 24 字）。`xLabel` / `yLabel` 各 12 字；`caption?`。
- 范围和标注的坐标都可以是公式，跟着滑块动。
- 别名：`domain` = `x`；`yRange` = `y`；`fns` / `functions` = `fn`；曲线里的 `y` / `expr` = `fn`。

**`quiz`**：自己判对错的题。

- `question`（2000 字），`options`（2–8 个文字），`answer`：从 0 数的序号或选项原文；多个正确答案写数组（变成多选，选好后点「核对答案」）。`explain?`（Markdown）在作答后显示。
- 判题只在手机上，不发消息给你。一张卡放 1–5 道题。
- 别名：`text` / `title` = `question`，`answers` / `correct` = `answer`，`explanation` = `explain`。

**`timer`**：`label?`，`seconds` 或 `minutes`（1 秒到 24 小时）：倒计时，用户自己开始 / 暂停 / 重来，到点震动并显示「时间到」。都不写是秒表。时长可以是公式（`"seconds": {"=": "rest*60"}`），数据变了、又没在计时，就按新时长重来。`label` 写清是什么在计时（「一组 40 秒」「泡面 3 分钟」）。别名：`duration` = `seconds`，`title` = `label`。

**`countdown`**：`label?`，`until`：带时区的 ISO 时间（`"2026-06-07T09:00:00+08:00"`），一直显示还剩几天几时几分；过了就显示已过多久。别名：`to` / `date` = `until`。

**`checklist`**：`label?`，`items`：文字或 `{label, detail?, done?}`，最多 30 项。用户在手机上勾掉，勾完震一下；不会发回给你（要回传用 `form`）。

## 8. 用户点了之后你会收到什么

第一行是 `[dsh-ui reply]` 加卡片标题，第二行是动作（英文界面是 `Select:` / `Confirm:` / `Cancel:` / `Submit:` / `Other:`）：

```text
[dsh-ui reply] 上海 → 杭州：高铁最省心
选择：高铁
其他：最好是早上的车
```

- `options`：`选择：A`（多选用「、」连接）；用户自己填的另起一行 `其他：…`。
- `confirm`：`确认` / `确认：去订票`，或 `取消` / `取消：再想想`。
- `form`：`提交：日期=2026-12-20；人数=8；口味=川菜、火锅`。值照卡片上显示的写：带单位、选项写标签、开关写「是 / 否」。
- 回答组件只在**最新一条回复**里能点，而且要等这一轮输出结束。所以写完就停，别在卡片后面再接一大段。
