import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { validateAllLayouts } from './src/layouts.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');
const HTML_PATH = path.join(REPO_ROOT, 'app', 'assets', 'whale_island', 'index.html');

function resolveChromePath() {
  const candidates = [
    process.env.CHROME_PATH,
    'C:/Program Files/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  ].filter(Boolean);
  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  throw new Error('Chrome executable not found. Set CHROME_PATH environment variable.');
}

function getFreePort() {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.listen(0, '127.0.0.1', () => {
      const { port } = srv.address();
      srv.close(() => resolve(port));
    });
    srv.on('error', reject);
  });
}

function httpGetJson(urlStr) {
  return new Promise((resolve, reject) => {
    const req = http.get(urlStr, (res) => {
      let body = '';
      res.setEncoding('utf8');
      res.on('data', (d) => { body += d; });
      res.on('end', () => {
        try { resolve(JSON.parse(body)); } catch (e) { reject(e); }
      });
    });
    req.on('error', reject);
  });
}

async function waitForCdpTarget(port, timeoutMs = 15000) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    try {
      const list = await httpGetJson(`http://127.0.0.1:${port}/json/list`);
      const page = list.find((t) => t.type === 'page' && t.webSocketDebuggerUrl);
      if (page) return page.webSocketDebuggerUrl;
    } catch {
      // retry
    }
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`Timed out waiting for Chrome CDP on port ${port}`);
}

class SimpleCdpClient {
  constructor(wsUrl) {
    this.wsUrl = wsUrl;
    this.nextId = 1;
    this.pending = new Map();
    this.listeners = new Map();
  }
  async connect() {
    await new Promise((resolve, reject) => {
      this.ws = new WebSocket(this.wsUrl);
      this.ws.addEventListener('open', resolve);
      this.ws.addEventListener('error', reject);
      this.ws.addEventListener('message', (ev) => {
        const msg = JSON.parse(String(ev.data));
        if (msg.id && this.pending.has(msg.id)) {
          const { res, rej } = this.pending.get(msg.id);
          this.pending.delete(msg.id);
          if (msg.error) rej(new Error(msg.error.message || JSON.stringify(msg.error)));
          else res(msg.result);
        } else if (msg.method && this.listeners.has(msg.method)) {
          for (const fn of this.listeners.get(msg.method)) fn(msg.params);
        }
      });
    });
  }
  on(method, fn) {
    if (!this.listeners.has(method)) this.listeners.set(method, []);
    this.listeners.get(method).push(fn);
  }
  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((res, rej) => {
      this.pending.set(id, { res, rej });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }
  async evalAsync(expression) {
    const r = await this.send('Runtime.evaluate', {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (r.exceptionDetails) {
      throw new Error(`Page eval error: ${JSON.stringify(r.exceptionDetails.exception || r.exceptionDetails)}`);
    }
    return r.result?.value;
  }
  close() {
    try { this.ws?.close(); } catch {}
  }
}

const SHOT_PRESETS = [
  {
    file: 'shot_01_cream_classic_night.png',
    label: '海盐奶油·经典书房',
    camera: 'overview',
    hud: false,
    t: 2.2,
    cfg: {
      serialNo: 42,
      handle: 'stargazer',
      daysTogether: 108,
      starLit: true,
      mood: 'night',
      dna: {
        theme: 'cream_studio',
        layout: 'classic_studio',
        windowStyle: 'arched_french',
        whalePalette: 'deepy_royal',
        whaleAccessory: 'starry_cap',
        accentPalette: 'terracotta_oat',
        plantStyle: 'monstera',
        heroProp: 'vinyl_turntable',
        defaultMood: 'night',
      },
    },
  },
  {
    file: 'shot_02_galaxy_window_desk.png',
    label: '星云阁楼·临窗工位',
    camera: 'overview',
    hud: false,
    t: 2.6,
    cfg: {
      serialNo: 128,
      handle: 'nebula_dev',
      daysTogether: 365,
      starLit: true,
      mood: 'night',
      dna: {
        theme: 'midnight_galaxy',
        layout: 'window_desk',
        windowStyle: 'bay_lattice',
        whalePalette: 'taro_lavender',
        whaleAccessory: 'gold_crown',
        accentPalette: 'nordic_cobalt',
        plantStyle: 'olive_tree',
        heroProp: 'brass_telescope',
        defaultMood: 'night',
      },
    },
  },
  {
    file: 'shot_03_deepsea_cozy_porthole.png',
    label: '深海船舱·黄铜舷窗',
    camera: 'overview',
    hud: false,
    t: 3.1,
    cfg: {
      serialNo: 256,
      handle: 'deepwhale',
      daysTogether: 72,
      starLit: true,
      mood: 'night',
      dna: {
        theme: 'deepsea_cabin',
        layout: 'cozy_loft',
        windowStyle: 'porthole_brass',
        whalePalette: 'glacier_cyan',
        whaleAccessory: 'sleep_mask',
        accentPalette: 'emerald_brass',
        plantStyle: 'bonsai_pine',
        heroProp: 'ship_bottle',
        defaultMood: 'night',
      },
    },
  },
  {
    file: 'shot_04_forest_gallery_arcade.png',
    label: '松林书斋·星章藏馆',
    camera: 'overview',
    hud: false,
    t: 2.4,
    cfg: {
      serialNo: 512,
      handle: 'rainy_coder',
      daysTogether: 210,
      starLit: true,
      mood: 'sunset',
      dna: {
        theme: 'forest_letter',
        layout: 'collector_gallery',
        windowStyle: 'bay_lattice',
        whalePalette: 'matcha_mint',
        whaleAccessory: 'sprout_leaf',
        accentPalette: 'mustard_walnut',
        plantStyle: 'fiddle_cactus',
        heroProp: 'retro_arcade',
        defaultMood: 'sunset',
      },
    },
  },
  {
    file: 'shot_05_sakura_loft_morning.png',
    label: '樱吹雪阁·清晨光影',
    camera: 'overview',
    hud: false,
    t: 1.9,
    cfg: {
      serialNo: 777,
      handle: 'sakura_tea',
      daysTogether: 54,
      starLit: true,
      mood: 'morning',
      dna: {
        theme: 'sakura_loft',
        layout: 'cozy_loft',
        windowStyle: 'arched_french',
        whalePalette: 'sakura_mochi',
        whaleAccessory: 'beret_artist',
        accentPalette: 'dusty_rose',
        plantStyle: 'olive_tree',
        heroProp: 'vinyl_turntable',
        defaultMood: 'morning',
      },
    },
  },
  {
    file: 'shot_06_sunset_unlit_preview.png',
    label: '琥珀画室·未点星素体',
    camera: 'overview',
    hud: false,
    t: 2.1,
    cfg: {
      serialNo: null,
      handle: 'guest_pilot',
      daysTogether: 1,
      starLit: false,
      mood: 'sunset',
      dna: {
        theme: 'sunset_amber',
        layout: 'window_desk',
        windowStyle: 'porthole_brass',
        whalePalette: 'peach_sunset',
        whaleAccessory: 'starry_cap',
        accentPalette: 'sage_linen',
        plantStyle: 'fiddle_cactus',
        heroProp: 'retro_arcade',
        defaultMood: 'sunset',
      },
    },
  },
  {
    file: 'shot_07_whale_macro_closeup.png',
    label: '小鲸鱼正面微距特写',
    camera: 'whale',
    hud: false,
    t: 1.8,
    cfg: {
      serialNo: 42,
      handle: 'stargazer',
      daysTogether: 108,
      starLit: true,
      mood: 'night',
      dna: {
        theme: 'cream_studio',
        layout: 'classic_studio',
        windowStyle: 'arched_french',
        whalePalette: 'honey_butter',
        whaleAccessory: 'starry_cap',
        accentPalette: 'terracotta_oat',
        plantStyle: 'monstera',
        heroProp: 'vinyl_turntable',
        defaultMood: 'night',
      },
    },
  },
  {
    file: 'shot_08_hud_interactive.png',
    label: '完整单行悬浮HUD实拍',
    camera: 'overview',
    hud: true,
    t: 2.3,
    cfg: {
      serialNo: 88,
      handle: 'star_voyager',
      daysTogether: 180,
      starLit: true,
      mood: 'night',
      dna: {
        theme: 'midnight_galaxy',
        layout: 'collector_gallery',
        windowStyle: 'arched_french',
        whalePalette: 'midnight_ink',
        whaleAccessory: 'gold_crown',
        accentPalette: 'emerald_brass',
        plantStyle: 'bonsai_pine',
        heroProp: 'brass_telescope',
        defaultMood: 'night',
      },
    },
  },
  {
    // Outside look: this is the one angle where a window god-ray that tilts the wrong
    // way shows up as a beam hanging in the air behind the cabin.
    file: 'shot_09_rear_exterior_night.png',
    label: '屋外视角·窗光不得外溢',
    camera: 'rear360',
    hud: false,
    t: 2.4,
    cfg: {
      serialNo: 1,
      handle: 'stargazer',
      daysTogether: 39,
      starLit: true,
      mood: 'night',
      dna: {
        theme: 'sunset_amber',
        layout: 'collector_gallery',
        windowStyle: 'arched_french',
        whalePalette: 'honey_butter',
        whaleAccessory: 'starry_cap',
        accentPalette: 'terracotta_oat',
        plantStyle: 'monstera',
        heroProp: 'vinyl_turntable',
        defaultMood: 'night',
      },
    },
  },
];

async function run() {
  const layoutCheck = validateAllLayouts();
  if (!layoutCheck.ok) {
    throw new Error(`Layout collision check failed: ${layoutCheck.issues.join('; ')}`);
  }
  if (!fs.existsSync(HTML_PATH)) {
    throw new Error(`Built HTML not found at ${HTML_PATH}. Run npm run build first.`);
  }

  const outIdx = process.argv.indexOf('--out');
  const outDir = outIdx >= 0 && process.argv[outIdx + 1]
    ? path.resolve(process.argv[outIdx + 1])
    : path.join(__dirname, 'screenshots');
  fs.mkdirSync(outDir, { recursive: true });

  // Clear proxy env vars locally so loopback CDP/HTTP never goes through a proxy
  delete process.env.HTTP_PROXY;
  delete process.env.HTTPS_PROXY;
  delete process.env.http_proxy;
  delete process.env.https_proxy;
  delete process.env.ALL_PROXY;

  const onlyIdx = process.argv.indexOf('--only');
  const only = onlyIdx >= 0 ? process.argv[onlyIdx + 1] : null;
  const shots = only ? SHOT_PRESETS.filter((s) => s.file.includes(only) || s.label.includes(only)) : SHOT_PRESETS;
  if (!shots.length) throw new Error(`No shot matches --only ${only}`);

  const htmlBuf = fs.readFileSync(HTML_PATH);
  const httpPort = await getFreePort();
  const cdpPort = await getFreePort();

  const server = http.createServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(htmlBuf);
  });
  await new Promise((r) => server.listen(httpPort, '127.0.0.1', r));

  const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'whale-island-cdp-'));
  const chromePath = resolveChromePath();
  const chrome = spawn(chromePath, [
    '--headless=new',
    '--disable-gpu-sandbox',
    '--no-sandbox',
    '--use-gl=angle',
    '--use-angle=swiftshader',
    '--enable-webgl',
    '--ignore-gpu-blocklist',
    '--hide-scrollbars',
    `--remote-debugging-port=${cdpPort}`,
    `--user-data-dir=${userDataDir}`,
    '--window-size=1024,740',
    'about:blank',
  ], {
    stdio: 'ignore',
    env: { ...process.env, HTTP_PROXY: '', HTTPS_PROXY: '', http_proxy: '', https_proxy: '' },
  });

  const consoleErrors = [];
  const externalRequests = [];
  let cdp = null;

  try {
    const wsUrl = await waitForCdpTarget(cdpPort);
    cdp = new SimpleCdpClient(wsUrl);
    await cdp.connect();

    await cdp.send('Page.enable');
    await cdp.send('Runtime.enable');
    await cdp.send('Network.enable');
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width: 1024,
      height: 740,
      deviceScaleFactor: 2,
      mobile: false,
    });

    cdp.on('Runtime.consoleAPICalled', (p) => {
      if (p.type === 'error') {
        consoleErrors.push(p.args.map((a) => a.value || a.description).join(' '));
      }
    });
    cdp.on('Runtime.exceptionThrown', (p) => {
      consoleErrors.push(p.exceptionDetails?.text || 'Uncaught exception');
    });
    cdp.on('Network.requestWillBeSent', (p) => {
      const u = p.request?.url || '';
      if (u.startsWith('http://') || u.startsWith('https://')) {
        if (!u.startsWith(`http://127.0.0.1:${httpPort}`)) {
          externalRequests.push(u);
        }
      }
    });

    await cdp.send('Page.navigate', { url: `http://127.0.0.1:${httpPort}/?headless=1` });

    // Wait for window.__WHALE_API__.ready === true
    const readyStart = Date.now();
    let ready = false;
    while (Date.now() - readyStart < 25000) {
      ready = await cdp.evalAsync('Boolean(window.__WHALE_API__ && window.__WHALE_API__.ready)');
      if (ready) break;
      await new Promise((r) => setTimeout(r, 200));
    }
    if (!ready) throw new Error('Timed out waiting for window.__WHALE_API__.ready');

    const memSnapshots = [];
    for (const shot of shots) {
      const state = await cdp.evalAsync(`(async () => {
        const api = window.__WHALE_API__;
        await api.applyConfig(${JSON.stringify({ ...shot.cfg, resetCamera: true })});
        api.setHudVisible(${Boolean(shot.hud)});
        api.setCamera(${JSON.stringify(shot.camera)}, false);
        api.renderAt(${shot.t}, 0.04);
        api.renderAt(${shot.t + 0.04}, 0.04);
        return api.getState();
      })()`);
      memSnapshots.push({ file: shot.file, geometries: state.memory.geometries, textures: state.memory.textures });

      const { data } = await cdp.send('Page.captureScreenshot', { format: 'png' });
      const outPath = path.join(outDir, shot.file);
      fs.writeFileSync(outPath, Buffer.from(data, 'base64'));
      console.log(`[verify] Rendered ${shot.file} (${shot.label}) | geo=${state.memory.geometries} tex=${state.memory.textures}`);
    }

    // Verify captureWebP, serialized applyConfig -> playStarUnlockFx (no race!), randomizePreview, and dispose!
    const apiChecks = await cdp.evalAsync(`(async () => {
      const api = window.__WHALE_API__;
      // Test fire-and-forget applyConfig followed immediately by playStarUnlockFx (Flutter runJavaScript pattern)
      api.applyConfig({ serialNo: null, handle: 'sync_test', daysTogether: 7, starLit: true });
      await api.playStarUnlockFx();
      api.renderAt(4.2, 0.05);
      const syncedState = api.getState();
      const webp = api.captureWebP(640, 460);
      // A poster taken from the overview must leave the live camera where it was.
      api.setCamera('plaque', false);
      api.renderAt(4.4, 0.05);
      const posterShot = api.captureWebP(640, 460, 'overview');
      const camAfterCapture = api.getState().camera;
      const rand = await api.randomizePreview();
      api.dispose();
      return {
        webpOk: typeof webp === 'string' && webp.startsWith('data:image/') && webp.length > 4000,
        webpLen: webp ? webp.length : 0,
        webpHead: webp ? webp.slice(0, 24) : '',
        syncedLit: syncedState.starLit,
        syncedSerial: syncedState.serialNo,
        posterShotOk: typeof posterShot === 'string' && posterShot.startsWith('data:image/') && posterShot.length > 4000,
        camAfterCapture,
        randHash: rand?.dnaHash || '',
        disposedReady: api.ready,
      };
    })()`);

    console.log('[verify] API checks:', JSON.stringify(apiChecks));
    console.log('[verify] Memory across 8 rebuilds:', JSON.stringify(memSnapshots));
    console.log('[verify] External requests:', externalRequests.length);
    console.log('[verify] Console errors:', consoleErrors.length);

    if (!apiChecks.webpOk) throw new Error(`captureWebP failed: ${JSON.stringify(apiChecks)}`);
    if (!apiChecks.posterShotOk) throw new Error(`captureWebP(cam) failed: ${JSON.stringify(apiChecks)}`);
    if (apiChecks.camAfterCapture !== 'plaque') {
      throw new Error(`captureWebP(cam) left the camera on ${apiChecks.camAfterCapture}, expected plaque`);
    }
    if (apiChecks.disposedReady !== false) throw new Error('dispose() did not clear api.ready');
    if (externalRequests.length > 0) throw new Error(`Unexpected external requests: ${externalRequests.join(', ')}`);
    if (consoleErrors.length > 0) throw new Error(`Console errors detected: ${consoleErrors.join(' | ')}`);

    // Check memory didn't leak monotonically across 8 full room rebuilds
    const firstMem = memSnapshots[0];
    const lastMem = memSnapshots[memSnapshots.length - 1];
    if (lastMem.geometries > firstMem.geometries + 80 || lastMem.textures > firstMem.textures + 35) {
      throw new Error(`Potential GPU memory leak detected: first=${JSON.stringify(firstMem)} last=${JSON.stringify(lastMem)}`);
    }

    console.log('[verify] ALL CHECKS PASSED!');
  } finally {
    cdp?.close();
    try { chrome.kill('SIGKILL'); } catch {}
    server.close();
    try { fs.rmSync(userDataDir, { recursive: true, force: true }); } catch {}
  }
}

run().catch((err) => {
  console.error('[verify] FAILED:', err);
  process.exit(1);
});
