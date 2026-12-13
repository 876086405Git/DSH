# 小应用（```` ```dsh-app ````）

一段完整的单文件 HTML，App 在聊天里用一个隔离的 WebView 就地运行，可以点开全屏。

## 1. 什么时候用

**能用 dsh-ui 写的都用 dsh-ui**：图表、表格、选项、表单、带公式的计算器、函数图、计时器和清单。原生卡片边写边出、跟随主题、复制时是一行摘要，也更省 token。

dsh-ui 做不到时才用 dsh-app：

- 小游戏：2048、记忆翻牌、扫雷、拼图。
- 有动画的模拟：排序算法演示、弹球和碰撞、生命游戏、行星轨道。
- 画布和手势：签名板、取色、简单绘图。
- 需要公式以外的逻辑：文本处理（字数统计、正则测试、对比）、随机（抽签、骰子）、状态机、循环迭代。
- 图表种类里没有的定制可视化（D3、Chart.js、ECharts）。

不要用：只是展示数据或收集几项信息（用 dsh-ui）；需要用户的密钥、账号或本机文件；需要把结果发回给你（小应用没有回传通道）。

## 2. 写法

- 第一行单独写 ```` ```dsh-app ````，然后是完整 HTML，最后一行单独写 ```` ``` ````。一条回复最多一个，前面先用一两句话说明它是什么、怎么玩。
- 必写 `<title>`：它是卡片上显示的名字，复制时整段 HTML 也只换成一行「[小应用] 标题」。
- 样式和脚本都内联。库只从 https CDN 加载并写死版本：`cdn.jsdelivr.net`、`unpkg.com`、`registry.npmmirror.com`；不用 Google Fonts，用系统字体（`var(--dsh-font)`）。
- 整段 UTF-8 不超过 128 KB，超过就只显示源码、不运行。别把库或大段数据内联进来。
- 代码要一次就能跑：未捕获的错误会显示在卡片上（「N 个错误」），用户可以点「让 AI 修复」把错误发给你。

## 3. 沙箱：做不到的事

- **和 App、和你都不通**：页面不能调用工具、读文件、发消息；结果不会自动回到对话里。
- **网络只有 https / wss**：所有 http 都被拦（包括 localhost、127.0.0.1 和局域网）；`file:` 不行；表单提交（`<form action>`）被拦，表单用 JS 处理并 `preventDefault()`。
- **不能嵌别的网站**：跨站 iframe 被拦，只能用同源、`data:`、`blob:`。没有 `object` / `embed`。
- **没有弹窗**：`window.open` 什么都不做。外部链接只认公网 https 地址，而且要用户刚碰过卡片、再确认「在浏览器打开？」；别把功能建立在跳转上。
- **对话框**：`alert` / `confirm` / `prompt` 会变成 App 自己的对话框，连着弹会被静音。用页面里的提示代替。
- **设备能力**：相机、麦克风直接拒绝；没有定位、没有本机文件。
- **存储**：`localStorage` / IndexedDB 能用，每个小应用各自一份；但它按源码区分，改一个字就是新的应用、存储是空的。
- **控制台**：每秒最多 40 条，别在循环里打日志。

## 4. 尺寸、手势和暂停

- 卡片宽度约 360 CSS px（手机宽度减去边距）；高度按内容自动在 160–480 px 之间，超过就在卡片里滚动；用户可以点开全屏，切换时页面状态不丢。
- 页面自带 16 px 边距（`var(--dsh-pad)`）；全屏画布写 `body{padding:0}`。背景保持透明，别给 `body` 设背景色。
- **触屏优先**：点按区域至少 44 px；不依赖 hover，也不要只靠键盘操作；用 `flex`、百分比和 `max-width:100%` 适配宽度；画布按 `clientWidth × devicePixelRatio` 设尺寸。
- **卡片里竖着滑是滚动聊天**，横滑和点按才给应用；全屏时手势全归应用。需要上下拖动的（画板、拖拽排序）就在页面上提示「全屏玩更顺手」。
- **离屏会暂停**：卡片不在屏幕上、被别的页面盖住或 App 退到后台时，页面收到 `visibilitychange`（`document.hidden` 为真），定时器、`requestAnimationFrame` 和音视频都会停，回来接着跑（不会补跑攒下的那一串）。计时和动画按 `Date.now()` 的差值算，不要数 `setInterval` 的次数。同时运行的小应用数量有限，离得远的会被关掉。

## 5. 外观

- App 注入了基础样式：系统字体 15 px、标题、按钮（主色胶囊）、输入框、表格、代码。这些都在 `:where()` 里，你自己的规则总能覆盖。
- **颜色只用这些变量**，深浅色和换主题时会就地更新：`--dsh-bg` `--dsh-surface` `--dsh-text` `--dsh-text-2` `--dsh-text-3` `--dsh-accent` `--dsh-on-accent` `--dsh-border` `--dsh-success` `--dsh-warning` `--dsh-danger`；另有 `--dsh-radius`（12 px）、`--dsh-pad`（16 px）、`--dsh-font`、`--dsh-mono`。
- 颜色值是 `#rrggbb`（可能带透明度 `#rrggbbaa`）。画布和图表库读颜色用 `getComputedStyle(document.documentElement).getPropertyValue('--dsh-accent').trim()`。换主题时 App 原地替换 `<style data-dsh-app>` 的内容、不重载页面：用 `MutationObserver` 盯住它，变了就重新取色重画（见 §6 的例子）。
- 简单但精致：一个主色、留白充足；不加渐变、发光、阴影堆叠和 emoji 装饰；按钮文字短。照顾「减少动态效果」：`@media (prefers-reduced-motion: reduce)` 里关掉过渡和动画。

## 6. 起手模板与常用写法

下面三段可以直接改着用。写进回复时，围栏写 ```` ```dsh-app ````（这里用 `html` 只是为了在文档里显示）。

### 6.1 骨架：番茄钟

标题、一张卡、一组 44 px 高的按钮；时间按结束时刻算，暂停、离屏都不会走偏。

```html
<!doctype html>
<html lang="zh">
<head>
<title>番茄钟</title>
<style>
  header { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; margin-bottom: 12px; }
  header h1 { margin: 0; }
  header small { color: var(--dsh-text-3); }
  .card { background: var(--dsh-surface); border: 1px solid var(--dsh-border);
          border-radius: var(--dsh-radius); padding: var(--dsh-pad); }
  .big { font: 600 48px/1 var(--dsh-mono); font-variant-numeric: tabular-nums;
         text-align: center; margin: 12px 0 20px; letter-spacing: -.02em; }
  .row { display: flex; gap: 8px; }
  .row > button { flex: 1; min-height: 44px; }          /* 触控目标至少 44px */
  button.ghost { background: transparent; color: var(--dsh-text);
                 box-shadow: inset 0 0 0 1px var(--dsh-border); }
  .done .big { color: var(--dsh-success); }
  @media (prefers-reduced-motion: reduce) { * { transition: none !important; animation: none !important; } }
</style>
</head>
<body>
<header><h1>番茄钟</h1><small id="state">准备好了</small></header>
<main class="card" id="card">
  <div class="big" id="clock">25:00</div>
  <div class="row">
    <button id="go">开始</button>
    <button class="ghost" id="reset">重置</button>
  </div>
</main>
<script>
  const TOTAL = 25 * 60 * 1000;
  let end = null, left = TOTAL, tick = null;              // end：结束的时刻（按真实时间算）
  const $ = (id) => document.getElementById(id);
  function render() {
    const ms = Math.max(0, end ? end - Date.now() : left);
    const s = Math.ceil(ms / 1000);
    $('clock').textContent = `${String(s / 60 | 0).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
    $('card').classList.toggle('done', ms === 0);
    if (ms === 0 && end) { stop(); $('go').textContent = '再来一次'; $('state').textContent = '时间到'; }
  }
  function start() {
    if (left === 0) left = TOTAL;
    end = Date.now() + left; tick = setInterval(render, 250); $('go').textContent = '暂停'; $('state').textContent = '专注中';
  }
  function stop() { if (end) left = Math.max(0, end - Date.now()); end = null; clearInterval(tick); $('go').textContent = '继续'; }
  $('go').onclick = () => { end ? (stop(), $('state').textContent = '已暂停') : start(); render(); };
  $('reset').onclick = () => { stop(); left = TOTAL; $('go').textContent = '开始'; $('state').textContent = '准备好了'; render(); };
  render();
</script>
</body>
</html>
```

（只要一个倒计时的话，交互卡的 `timer` 更合适；这里示范的是页面骨架。）

### 6.2 画布小游戏：隐藏时停下循环、跟上主题色

画布按卡片宽度和像素密度定尺寸；`visibilitychange` 时停 / 启循环；一帧最多走 50 ms，切回来不会瞬移；换主题时重新取色。

```html
<title>弹球</title>
<style>
  canvas { display: block; width: 100%; aspect-ratio: 1; background: var(--dsh-surface);
           border-radius: var(--dsh-radius); touch-action: manipulation; }
  p { margin: 8px 0 0; color: var(--dsh-text-2); text-align: center; }
</style>
<canvas id="c"></canvas>
<p>点一下让球换方向 · 得分 <b id="score">0</b></p>
<script>
  const c = document.getElementById('c'), g = c.getContext('2d');
  const css = (n) => getComputedStyle(document.documentElement).getPropertyValue(n).trim();
  let W = 0, H = 0, colors = {}, raf = 0, last = 0, score = 0;
  const ball = { x: 40, y: 40, vx: 140, vy: 110, r: 12 };
  function fit() {                                         // 跟着卡片宽度和屏幕像素密度
    const r = c.getBoundingClientRect(), d = devicePixelRatio || 1;
    c.width = r.width * d; c.height = r.height * d; g.setTransform(d, 0, 0, d, 0, 0); W = r.width; H = r.height;
  }
  function theme() { colors = { ball: css('--dsh-accent'), line: css('--dsh-border') }; }
  function step(dt) {
    ball.x += ball.vx * dt; ball.y += ball.vy * dt;
    if (ball.x < ball.r || ball.x > W - ball.r) ball.vx *= -1;
    if (ball.y < ball.r || ball.y > H - ball.r) ball.vy *= -1;
    ball.x = Math.min(Math.max(ball.x, ball.r), W - ball.r); ball.y = Math.min(Math.max(ball.y, ball.r), H - ball.r);
  }
  function draw() {
    g.clearRect(0, 0, W, H);
    g.fillStyle = colors.ball; g.beginPath(); g.arc(ball.x, ball.y, ball.r, 0, Math.PI * 2); g.fill();
  }
  function frame(t) {
    const dt = Math.min((t - last) / 1000, 1 / 20); last = t; // 一帧最多走 50ms：切回来不会“瞬移”
    step(dt); draw(); raf = requestAnimationFrame(frame);
  }
  function play() { if (!raf) { last = performance.now(); raf = requestAnimationFrame(frame); } }
  function pause() { cancelAnimationFrame(raf); raf = 0; }
  document.addEventListener('visibilitychange', () => (document.hidden ? pause() : play()));
  c.addEventListener('pointerdown', () => { ball.vx *= -1; document.getElementById('score').textContent = ++score; });
  new ResizeObserver(() => { fit(); draw(); }).observe(c);
  // App 换主题时原地替换 <style data-dsh-app>：盯住它重新取色
  new MutationObserver(theme).observe(document.querySelector('style[data-dsh-app]'), { childList: true, characterData: true, subtree: true });
  theme(); fit(); if (!document.hidden) play();
</script>
```

### 6.3 接 CDN 图表库：颜色取自主题变量（Chart.js）

示范怎么从 CDN 加载写死版本的库、把主题变量交给它、换主题时重画。同样一张折线图用 dsh-ui 的 `line` 更好；只有图表种类不够用时才这样做。

```html
<title>本周步数</title>
<style>
  .chart { position: relative; height: 240px; }
  small { display: block; margin-top: 8px; }
</style>
<h1>本周步数</h1>
<div class="chart"><canvas id="chart" aria-label="本周每天的步数折线图" role="img"></canvas></div>
<small>平均 <b id="avg"></b> 步</small>
<script src="https://cdn.jsdelivr.net/npm/chart.js@4.4.4/dist/chart.umd.min.js"></script>
<script>
  const days = ['一', '二', '三', '四', '五', '六', '日'];
  const steps = [6200, 8400, 7100, 9800, 5600, 12000, 10300];
  const v = (n) => getComputedStyle(document.documentElement).getPropertyValue(n).trim();
  const alpha = (hex, a) => hex.slice(0, 7) + Math.round(a * 255).toString(16).padStart(2, '0');
  let chart;
  function draw() {
    chart?.destroy();
    const accent = v('--dsh-accent');
    Chart.defaults.font.family = v('--dsh-font');
    Chart.defaults.color = v('--dsh-text-2');
    Chart.defaults.borderColor = v('--dsh-border');
    chart = new Chart(document.getElementById('chart'), {
      type: 'line',
      data: { labels: days, datasets: [{ data: steps, borderColor: accent, backgroundColor: alpha(accent, 0.15),
              fill: true, tension: 0.35, pointRadius: 3, pointHoverRadius: 6 }] },
      options: {
        maintainAspectRatio: false,
        animation: matchMedia('(prefers-reduced-motion: reduce)').matches ? false : { duration: 500 },
        interaction: { mode: 'index', intersect: false },     // 手指扫过就出提示
        plugins: { legend: { display: false } },
        scales: { y: { beginAtZero: true, ticks: { maxTicksLimit: 5 } }, x: { grid: { display: false } } },
      },
    });
  }
  document.getElementById('avg').textContent = Math.round(steps.reduce((a, b) => a + b) / steps.length).toLocaleString();
  draw();
  new MutationObserver(draw).observe(document.querySelector('style[data-dsh-app]'), { childList: true, characterData: true, subtree: true });
</script>
```
