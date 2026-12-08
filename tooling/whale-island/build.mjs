import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import * as esbuild from 'esbuild';
import { packKayKit } from './pack_kaykit.mjs';
import { validateAllLayouts } from './src/layouts.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');
const PACKED_FILE = path.join(__dirname, '.cache', 'kaykit_packed.js');
const OUT_HTML = path.join(REPO_ROOT, 'app', 'assets', 'whale_island', 'index.html');

function buildHtmlShell(bundledJs) {
  // Escape </script> defensively so inline JS can never close the script tag prematurely
  const safeJs = bundledJs.replace(/<\/script>/gi, '<\\/script>');
  return `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=1.0,user-scalable=no" />
<title>鲸屿 · Whale Island 3D Diorama</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; -webkit-tap-highlight-color: transparent; }
  html, body { width: 100%; height: 100%; overflow: hidden; font-family: "Segoe UI", "Microsoft YaHei", system-ui, -apple-system, sans-serif; color: #f6efe4; background: #0a1020; user-select: none; }
  #stage { width: 100%; height: 100%; position: relative; touch-action: none; }
  #stage canvas { display: block; width: 100%; height: 100%; cursor: grab; }
  #stage canvas:active { cursor: grabbing; }
  #cinemaVignette {
    position: fixed; inset: 0; pointer-events: none; z-index: 4;
    background: radial-gradient(ellipse 76% 74% at 50% 48%, rgba(0,0,0,0) 54%, rgba(4,6,14,0.34) 100%);
  }

  /* Standalone-only chrome. The Flutter app draws its own, so the page keeps this
     hidden until boot.js opts in; otherwise it flashes over the phone status bar. */
  #hudLayer { display: none; }
  #hudLayer.standalone { display: block; }

  .hud-top {
    position: fixed; top: 16px; left: 18px; pointer-events: none; z-index: 10;
    display: flex; flex-direction: column; gap: 4px; max-width: calc(100vw - 36px);
  }
  .badge-pill {
    display: inline-flex; align-items: center; gap: 6px;
    padding: 7px 14px; border-radius: 999px;
    background: rgba(16, 22, 36, 0.66); backdrop-filter: blur(14px);
    border: 1px solid rgba(232, 194, 118, 0.38);
    font-size: 13px; letter-spacing: 0.4px; color: #f7dfaa;
    box-shadow: 0 8px 24px rgba(0,0,0,0.35);
    width: fit-content; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
  }
  .badge-pill strong { color: #fff3d1; font-weight: 700; }
  .hud-sub {
    padding-left: 6px; font-size: 11.5px; color: rgba(235, 226, 212, 0.78);
    text-shadow: 0 1px 6px rgba(0,0,0,0.65);
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
  }

  .hud-bar {
    position: fixed; bottom: 14px; left: 50%; transform: translateX(-50%); z-index: 10;
    display: flex; flex-wrap: nowrap; align-items: center; justify-content: flex-start; gap: 4px;
    padding: 6px 10px; border-radius: 14px;
    background: rgba(15, 20, 32, 0.74); backdrop-filter: blur(16px);
    border: 1px solid rgba(255, 240, 214, 0.16);
    box-shadow: 0 10px 30px rgba(0,0,0,0.45);
    max-width: 96vw; overflow-x: auto; scrollbar-width: none;
  }
  .hud-bar::-webkit-scrollbar { display: none; }
  .sep { width: 1px; height: 16px; background: rgba(255,255,255,0.16); margin: 0 3px; flex-shrink: 0; }
  .btn {
    border: 1px solid rgba(255,255,255,0.12); background: rgba(255,255,255,0.06);
    color: #efe7da; padding: 5px 9px; border-radius: 8px; font-size: 11px;
    cursor: pointer; transition: all 0.18s ease; white-space: nowrap; flex-shrink: 0;
  }
  .btn:hover { background: rgba(255,220,160,0.18); border-color: rgba(245,204,126,0.45); }
  .btn.active { background: rgba(240,185,96,0.28); border-color: #f3c472; color: #fff4d6; font-weight: 600; }
  .btn.accent { background: rgba(232,175,92,0.20); border-color: rgba(245,204,126,0.42); color: #ffebc2; }

  #toast {
    position: fixed; top: 24px; left: 50%; transform: translate(-50%, -12px); z-index: 20;
    padding: 10px 18px; border-radius: 999px; max-width: 90vw; text-align: center;
    background: rgba(20, 28, 46, 0.88); backdrop-filter: blur(12px);
    border: 1px solid rgba(242, 198, 118, 0.44); color: #fff1d0; font-size: 13px;
    opacity: 0; pointer-events: none; transition: all 0.28s ease;
    box-shadow: 0 10px 30px rgba(0,0,0,0.42);
  }
  #toast.show { opacity: 1; transform: translate(-50%, 0); }

  #letterModal {
    position: fixed; inset: 0; z-index: 30; display: none; align-items: center; justify-content: center;
    background: rgba(6, 10, 20, 0.72); backdrop-filter: blur(8px);
  }
  #letterModal.open { display: flex; }
  .letter-card {
    width: min(440px, 90vw); padding: 28px 30px; border-radius: 16px;
    background: linear-gradient(160deg, #fbf4e4, #efe2c8); color: #35281e;
    box-shadow: 0 24px 64px rgba(0,0,0,0.55); border: 1px solid #d7be92;
  }
  .letter-card h3 { font-size: 17px; margin-bottom: 12px; color: #7a2c24; }
  .letter-card p { font-size: 14px; line-height: 1.75; margin-bottom: 12px; }
  .letter-foot { display: flex; justify-content: space-between; align-items: center; margin-top: 18px; font-size: 12px; color: #7c6853; }
  .letter-close {
    background: #8f2a2a; color: #fff6e8; border: none; border-radius: 8px;
    padding: 7px 14px; cursor: pointer; font-size: 12px;
  }
</style>
</head>
<body>
  <div id="stage"></div>
  <div id="cinemaVignette"></div>
  <div id="hudLayer">
    <div class="hud-top">
      <div class="badge-pill" id="hudBadgeText">🐋 <strong>NO. 00042 · 第 42 号鲸屿</strong> · @stargazer</div>
      <div class="hud-sub" id="hudSubText">拖拽 360° 旋转 · 点击小鲸鱼撸一撸 / 点茶几红火漆信拆信 / 点墙上星章切换</div>
    </div>
    <div class="hud-bar">
      <button class="btn active" data-mood="night">🌙 深夜</button>
      <button class="btn" data-mood="sunset">🌇 落日</button>
      <button class="btn" data-mood="morning">☀️ 清晨</button>
      <div class="sep"></div>
      <button class="btn active" data-cam="overview">全览</button>
      <button class="btn" data-cam="whale">小鲸鱼</button>
      <button class="btn" data-cam="desk">核心区</button>
      <button class="btn" data-cam="wall">星章墙</button>
      <button class="btn" data-cam="plaque">浮雕铭牌</button>
      <button class="btn" data-cam="rear360">外墙 360°</button>
      <div class="sep"></div>
      <button class="btn accent" id="btnRandomize">🎲 随机漫游其他小屋</button>
      <button class="btn" id="btnPet">♥ 撸鲸</button>
      <button class="btn" id="btnLetter">✉️ 拆信</button>
      <button class="btn" id="btnStar">★ 星章已点亮</button>
    </div>
  </div>
  <div id="toast"></div>
  <div id="letterModal">
    <div class="letter-card">
      <h3 id="letterTitle">🐋 致鲸屿的主人</h3>
      <p id="letterBody1"></p>
      <p id="letterBody2"></p>
      <div class="letter-foot">
        <span id="letterFootTag">★ VERIFIED STARGAZER · DSH-Go</span>
        <button class="letter-close" id="closeLetter">收好信封</button>
      </div>
    </div>
  </div>
<script>${safeJs}</script>
</body>
</html>
`;
}

async function build() {
  const layoutCheck = validateAllLayouts();
  if (!layoutCheck.ok) {
    console.error('[build] Layout validation failed:\n' + layoutCheck.issues.join('\n'));
    process.exit(1);
  }
  console.log('[build] All 4 spatial layouts passed AABB zero-collision check.');

  if (!fs.existsSync(PACKED_FILE)) {
    packKayKit();
  }

  const result = await esbuild.build({
    entryPoints: [path.join(__dirname, 'src', 'boot.js')],
    bundle: true,
    write: false,
    format: 'iife',
    minify: true,
    target: ['es2020', 'chrome90', 'safari15'],
    legalComments: 'eof',
  });

  const bundledJs = result.outputFiles[0].text;
  const html = buildHtmlShell(bundledJs);

  fs.mkdirSync(path.dirname(OUT_HTML), { recursive: true });
  fs.writeFileSync(OUT_HTML, html, 'utf8');

  const sizeBytes = Buffer.byteLength(html, 'utf8');
  const sizeMb = (sizeBytes / (1024 * 1024)).toFixed(2);
  console.log(`[build] Built pure-offline bundle -> app/assets/whale_island/index.html (${sizeMb} MB, ${sizeBytes} bytes)`);

  // Verify zero external HTTP/CDN URLs in the built HTML
  const extUrls = [...html.matchAll(/https?:\/\/[^\s"'<>]+/g)]
    .map((m) => m[0])
    .filter((u) => !u.includes('creativecommons.org') && !u.includes('w3.org') && !u.includes('khronos'));
  if (extUrls.length > 0) {
    console.warn('[build] WARNING: Found URLs in bundle:', extUrls.slice(0, 5));
  } else {
    console.log('[build] Verified: 0 external CDN / network asset URLs.');
  }
}

build().catch((err) => {
  console.error(err);
  process.exit(1);
});
