# 图表参考（`"type": "chart"`）

静态卡和交互卡都能用。怎么按问题选种类见 SKILL.md §2；这里是每种的写法。片段只是一个组件，放进卡片的 `children` 里用。

## 1. 共用字段

| 字段 | 说明 |
|---|---|
| `kind` | 种类，见下面各节。不写是 `bar`；不认识的按 `bar` 画并记一条问题。 |
| `categories` | 类别 / 横轴（最多 60 个，每个 40 字）。 |
| `series` | `[{name?, values}]`：`name` 40 字；`values` 与 `categories` **一样长、一一对应**，空缺写 `null`。最多 6 组。 |
| `unit` | 纵轴单位（12 字），如 `"元"`、`"%"`、`"万元"`。 |
| `caption` | 图下的一行小字（200 字）：口径、来源、估算说明。 |

- 数值可以是数字，也可以是 `"1,280"`、`"12%"` 这样的字符串（逗号和末尾 % 会被去掉）；其他写法算坏值，画成空缺并记一条问题。
- 除了环形和仪表，图表都有全屏键；全屏里超过 12 个类别可以横滑和捏合。
- 交互卡里 `values` 等数字都可以写公式 `{"=": "…"}`，图表随数据平滑变化。

## 2. bar / hbar / line / area

```json
{"type":"chart","kind":"line","categories":["7月","8月","9月","10月"],"series":[{"name":"体重","values":[68.2,67.5,66.9,66.1]}],"unit":"kg"}
```

- `bar` 竖柱，`hbar` 横柱（类别名长、类别多时），`line` 折线，`area` 面积。
- 多组就是多个 `series`，各自带 `name`（会显示图例）。

**堆叠**：`bar` / `hbar` / `area` 加 `"stacked": true`，提示里会给每层和合计。至少要 2 组才会堆；写在 `line` 上无效。

```json
{"type":"chart","kind":"bar","stacked":true,"categories":["Q1","Q2","Q3"],"series":[{"name":"线上","values":[120,150,170]},{"name":"门店","values":[90,85,80]}],"unit":"万元"}
```

**柱线组合与右轴**：只在 `bar` 里有效。某一组写 `"kind":"line"` 画成线；再写 `"axis":"right"` 用右轴，右轴单位写 `unitRight`（12 字）。

```json
{"type":"chart","kind":"bar","categories":["7月","8月","9月"],"series":[{"name":"营收","values":[392,418,470]},{"name":"毛利率","kind":"line","axis":"right","values":[42.3,41.8,40.6]}],"unit":"万元","unitRight":"%"}
```

## 3. donut（环形）

```json
{"type":"chart","kind":"donut","categories":["房租","餐饮","交通","其他"],"series":[{"values":[2800,1650,420,1370]}],"unit":"元"}
```

- 只放一组（多的会被丢掉），4–6 块最好；各块加起来应当是一个整体，不要负数。

## 4. scatter（散点 / 气泡）

```json
{"type":"chart","kind":"scatter","series":[{"name":"同学","points":[[2,61],[3.5,70],[5,78],[6,74],[8,88]]}],"xLabel":"每周学习","xUnit":"小时","yLabel":"成绩","unit":"分","trend":true}
```

- `series: [{name?, points}]`；点写 `[x, y]`、`[x, y, 大小]`、`[x, y, 大小, 名字]` 或 `{x, y, size?, label?}`。带大小就是气泡图（按面积）。
- 最多 6 组、一共 300 个点；不超过 16 个带名字的点会直接标出名字。
- `xLabel` / `yLabel`（40 字）、`xUnit` / `unit`（12 字）；`trend: true` 给每组画一条最小二乘虚线。
- 散点不用 `categories`。

## 5. radar（雷达）

```json
{"type":"chart","kind":"radar","categories":["耐力","力量","柔韧","速度","核心"],"series":[{"name":"9月","values":[62,55,40,58,50]},{"name":"12月","values":[74,63,46,60,68]}],"max":100}
```

- `categories` 是 3–12 个维度（不在这个范围时按柱状图画）；最多 4 组；`min` / `max` 定圆环范围。

## 6. gauge（仪表）

```json
{"type":"chart","kind":"gauge","label":"年度目标","value":78,"max":100,"unit":"%","target":85,"bands":[{"to":60,"tone":"bad"},{"to":85,"tone":"warn"},{"to":100,"tone":"good"}]}
```

- `value`（必填），`min`（默认 0），`max`（默认 100；值超过 100 且没写 `max` 时取一个整齐的上限），`label`（40 字），`target` 画一根目标刻度。
- `bands: [{to, tone}]`：从上一段（或 `min`）到 `to` 的一段底色，`tone` 是 `good` / `warn` / `bad` / `info`；最多 6 段。
- 不用 `categories` 和 `series`。仪表很窄，一行可以并排两个。

## 7. heatmap（热力图）

```json
{"type":"chart","kind":"heatmap","x":["第1周","第2周","第3周"],"y":["一","二","三","四","五","六","日"],"values":[[30,45,0],[20,0,35],[40,50,45],[0,30,20],[25,40,60],[0,0,90],[60,0,30]],"unit":"分钟"}
```

- `x` 是列名，`y` 是行名，`values` 是每行一个数组（`values[行][列]`），`null` 是空格。
- 最多 60 列、31 行、400 格：一年的打卡日历（7 行 × 53 列）放得下。`min` / `max` 可定色阶范围；跨正负时以 0 为中心。
- 行名、列名各 24 字，可以留空字符串。

## 8. 别名

解析器认这些写法，但请写标准名：

| 标准 | 也认 |
|---|---|
| `bar` | `column`、`columns`，`combo`、`mixed`（柱线组合） |
| `hbar` | `barh`、`horizontal`、`horizontalBar` |
| `line` | `spline` |
| `donut` | `pie`、`doughnut`、`ring` |
| `scatter` | `bubble`、`points` |
| `radar` | `spider` |
| `gauge` | `meter`、`dial` |
| `heatmap` | `heat`、`calendar`、`matrix` |
| `gantt` | `timeline`、`schedule`、`roadmap` |
| `waterfall` | `bridge` |
| `boxplot` | `box`、`boxPlot`、`whisker` |
| `candlestick` | `candle`、`kline`、`ohlc` |
| `"stacked": true` | `kind`: `stacked` / `stackedBar` / `stackedColumn`、`stackedHbar` / `stackedHorizontal`、`stackedArea` |
| 组里 `"kind":"line"` | `"type":"line"`、`spline`、`area` |
| `"axis":"right"` | `y2`、`secondary`；`unitRight` 也可写 `rightUnit` |
| 散点的 `points` | `data`、`values`；点的 `size` 也可写 `r` / `z`，`label` 也可写 `name` |
| 仪表的 `bands` / `target` / `label` | `ranges` / `goal` / `name`；段的 `to` 也可写 `max`，`tone` 也可写 `color`（`green` / `yellow` / `orange` / `red` / `blue`） |
| 热力图的 `values` / `x` / `y` | `data` 或 `matrix` / `columns` 或 `categories` / `rows` |

## 9. 别这样

- 单个数字画成图表：用 `metric`。
- `values` 比 `categories` 少或多：对不上的位置会空着，还会记一条问题。
- 同一张图里放单位不同的两组却不开右轴。
- 6 块以上的环形、带负数的环形。
- 堆叠超过 4 层、堆叠只有 1 组。
- 为了好看把同一份数据再画一遍，或者编一个「趋势」。
- 根节点直接是 `chart` 又带 `data` 字段：会被当成别的格式。热力图的数据写 `values`。

## 10. 更多图表种类（甘特 / 漏斗 / 瀑布 / 箱线 / K 线）

只在模型卡片里有：插件视图不认识这些种类，会按 `bar` 画。

### 10.1 gantt（甘特图 / 排期）

```json
{"type":"chart","kind":"gantt","tasks":[{"name":"需求评审","start":"2026-12-01","end":"2026-12-03","progress":1,"group":"设计"},{"name":"开发","start":"2026-12-04","days":10,"progress":0.4,"group":"开发"},{"name":"发版","start":"2026-12-20","milestone":true}]}
```

- `tasks: [{name, start, end?, days?, progress?, group?, milestone?}]`，最多 40 个，超过时只画前 40 个。
- 日期写 `"2026-12-01"`，要具体时间就写 `"2026-12-01 14:30"`。只写日期的 `end` 包含那一天。
- 没有 `end` 时可以写 `days`（天数，可以带小数）。既没有 `end` 也没有 `days`，或者写了 `milestone: true`，就画成里程碑（菱形）。
- `progress` 写 0–1 的小数或 `"40%"`；`group` 决定颜色并显示图例。
- `today` 写一个日期时，在那一天画一条「今天」线。不写时，如果当前日期在计划范围内，就自动画在当前日期。写 `false` 不画。
- 任务很多时，卡片里只显示约 10 行，其余上下滚动；在全屏里，时间跨度长就左右滑，任务名固定在左边。

### 10.2 funnel（漏斗）

```json
{"type":"chart","kind":"funnel","stages":[{"label":"访问","value":12800},{"label":"注册","value":4620},{"label":"付费","value":538}],"unit":"人"}
```

- `stages: [{label, value}]`（也可以写成 `["访问",12800]`），最多 12 层，从大到小排。
- 相邻两层之间会自动标出转化率，点一层可以看「占首层」的比例。不要写负数。

### 10.3 waterfall（瀑布 / 拆解）

```json
{"type":"chart","kind":"waterfall","steps":[{"label":"营收","value":860},{"label":"成本","value":-380},{"label":"毛利","total":true},{"label":"费用","value":-160},{"label":"净利","total":true}],"unit":"万元"}
```

- `steps: [{label, value?, total?}]`，最多 40 步。`value` 是这一步的增减（正数为增加，负数为减少）。
- `total: true` 的一步画成合计柱（灰色）：不写 `value` 就显示到这里的累计，写了 `value` 就从这个数重新开始累计。
- 增加用绿色，减少用红色，相邻柱子之间有虚线相连。

### 10.4 boxplot（箱线图）

```json
{"type":"chart","kind":"boxplot","boxes":[{"label":"一班","values":[62,71,75,78,80,83,88,95,43]},{"label":"二班","min":55,"q1":68,"median":76,"q3":84,"max":97}],"unit":"分"}
```

- `boxes: [{label, values}]`：给原始数据（每个箱子最多 2000 个），自动算出四分位，超出 1.5 倍四分位距的点画成异常值。
- 也可以直接给五个数 `{label, min, q1, median, q3, max, outliers?}`。
- 最多 20 个箱子。写 `"horizontal": true` 就横过来画，适合名字长或箱子多的时候。

### 10.5 candlestick（K 线）

```json
{"type":"chart","kind":"candlestick","candles":[{"t":"2026-12-01","o":20.1,"h":20.9,"l":19.8,"c":20.6,"v":12000},["2026-12-02",20.6,21.2,20.3,20.4,9800]],"unit":"元"}
```

- `candles: [{t, o, h, l, c, v?}]`，也可以写成数组 `[t, o, h, l, c, v?]`，或者省掉时间写成 `[o, h, l, c]`。
- 最多 250 根，超过时保留最新的 250 根。只要有一根带了 `v`，就在下方画成交量柱。
- 默认红涨绿跌；按欧美习惯要绿涨红跌时，写 `"rise": "green"`。
- 超过 60 根时，全屏里可以左右滑、双指缩放，价格刻度固定在左边。

**全屏里的长图**：柱、折线、面积、瀑布超过 12 个类别时（K 线超过 60 根），全屏可以左右滑。滑动时，图例、单位和纵轴刻度都固定不动。
