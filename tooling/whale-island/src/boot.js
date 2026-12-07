import { mountWhaleIsland } from './main.js';
import { DEFAULT_DNA, normalizeDna } from './dna.js';

function parseBootConfig() {
  const params = new URLSearchParams(window.location.search);
  const cfg = {
    serialNo: params.has('serialNo') ? Number(params.get('serialNo')) : 42,
    handle: params.get('handle') || 'stargazer',
    daysTogether: params.has('days') ? Number(params.get('days')) : 108,
    starLit: params.has('starLit') ? params.get('starLit') !== '0' && params.get('starLit') !== 'false' : true,
    quality: params.get('quality') || 'auto',
    dna: { ...DEFAULT_DNA },
  };
  for (const key of [
    'theme', 'layout', 'windowStyle', 'whalePalette', 'whaleAccessory',
    'accentPalette', 'plantStyle', 'heroProp', 'defaultMood',
  ]) {
    if (params.has(key)) cfg.dna[key] = params.get(key);
  }
  cfg.dna = normalizeDna(cfg.dna);
  if (params.has('mood')) cfg.mood = params.get('mood');

  // Optional embedded mode hides standalone HUD when loaded inside Flutter WebView
  if (params.get('embed') === '1' || params.get('hud') === '0') {
    cfg.embedded = true;
    const hud = document.getElementById('hudLayer');
    if (hud) hud.style.display = 'none';
  }
  return cfg;
}

const stageEl = document.getElementById('stage');
mountWhaleIsland(stageEl, parseBootConfig()).catch((err) => {
  console.error('Whale Island boot error:', err);
  document.body.innerHTML = `<pre style="color:#ff9b9b;padding:24px;font-family:monospace;white-space:pre-wrap">${String(err && err.stack ? err.stack : err)}</pre>`;
});
