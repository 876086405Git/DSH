import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import { THEME_PRESETS } from './dna.js';
import { createPlaqueSheenMaterial, mulberry32 } from './materials.js';

// ============================================================================
// Luxury Geometric Vector Glyph Strokes for True 3D Extruded Metal Relief!
// Coordinates in normalized [0..1] x [0..1] cell (x: left->right, y: bottom->top)
// Each glyph is an array of polylines (each polyline is [[x,y], ...]).
// ============================================================================
const GLYPH_STROKES = {
  '0': [[[0.18, 0.18], [0.18, 0.82], [0.34, 0.96], [0.66, 0.96], [0.82, 0.82], [0.82, 0.18], [0.66, 0.04], [0.34, 0.04], [0.18, 0.18]], [[0.32, 0.24], [0.68, 0.76]]],
  '1': [[[0.26, 0.78], [0.52, 0.96], [0.52, 0.04]], [[0.24, 0.04], [0.80, 0.04]]],
  '2': [[[0.18, 0.78], [0.34, 0.96], [0.68, 0.96], [0.82, 0.80], [0.82, 0.62], [0.18, 0.06], [0.18, 0.04], [0.84, 0.04]]],
  '3': [[[0.18, 0.84], [0.34, 0.96], [0.68, 0.96], [0.82, 0.80], [0.82, 0.62], [0.66, 0.52], [0.42, 0.52]], [[0.66, 0.52], [0.84, 0.38], [0.84, 0.18], [0.68, 0.04], [0.32, 0.04], [0.16, 0.18]]],
  '4': [[[0.70, 0.04], [0.70, 0.96], [0.16, 0.34], [0.86, 0.34]]],
  '5': [[[0.80, 0.96], [0.22, 0.96], [0.20, 0.56], [0.64, 0.56], [0.82, 0.42], [0.82, 0.18], [0.66, 0.04], [0.32, 0.04], [0.18, 0.16]]],
  '6': [[[0.76, 0.86], [0.60, 0.96], [0.34, 0.96], [0.18, 0.76], [0.18, 0.18], [0.34, 0.04], [0.68, 0.04], [0.82, 0.18], [0.82, 0.42], [0.66, 0.54], [0.20, 0.54]]],
  '7': [[[0.18, 0.96], [0.84, 0.96], [0.40, 0.04]]],
  '8': [[[0.34, 0.52], [0.20, 0.66], [0.20, 0.82], [0.34, 0.96], [0.66, 0.96], [0.80, 0.82], [0.80, 0.66], [0.66, 0.52], [0.34, 0.52], [0.18, 0.36], [0.18, 0.18], [0.34, 0.04], [0.66, 0.04], [0.82, 0.18], [0.82, 0.36], [0.66, 0.52]]],
  '9': [[[0.24, 0.14], [0.40, 0.04], [0.66, 0.04], [0.82, 0.24], [0.82, 0.82], [0.66, 0.96], [0.32, 0.96], [0.18, 0.82], [0.18, 0.58], [0.34, 0.46], [0.80, 0.46]]],
  'A': [[[0.14, 0.04], [0.50, 0.96], [0.86, 0.04]], [[0.27, 0.34], [0.73, 0.34]]],
  'B': [[[0.18, 0.04], [0.18, 0.96], [0.64, 0.96], [0.80, 0.82], [0.80, 0.64], [0.64, 0.52], [0.18, 0.52]], [[0.64, 0.52], [0.84, 0.38], [0.84, 0.18], [0.66, 0.04], [0.18, 0.04]]],
  'C': [[[0.82, 0.80], [0.66, 0.96], [0.34, 0.96], [0.18, 0.78], [0.18, 0.22], [0.34, 0.04], [0.66, 0.04], [0.82, 0.20]]],
  'D': [[[0.18, 0.04], [0.18, 0.96], [0.58, 0.96], [0.82, 0.76], [0.82, 0.24], [0.58, 0.04], [0.18, 0.04]]],
  'E': [[[0.80, 0.96], [0.20, 0.96], [0.20, 0.04], [0.82, 0.04]], [[0.20, 0.52], [0.70, 0.52]]],
  'F': [[[0.82, 0.96], [0.20, 0.96], [0.20, 0.04]], [[0.20, 0.52], [0.70, 0.52]]],
  'G': [[[0.82, 0.80], [0.66, 0.96], [0.34, 0.96], [0.18, 0.78], [0.18, 0.22], [0.34, 0.04], [0.68, 0.04], [0.82, 0.18], [0.82, 0.46], [0.54, 0.46]]],
  'H': [[[0.18, 0.04], [0.18, 0.96]], [[0.82, 0.04], [0.82, 0.96]], [[0.18, 0.52], [0.82, 0.52]]],
  'I': [[[0.26, 0.96], [0.74, 0.96]], [[0.50, 0.96], [0.50, 0.04]], [[0.26, 0.04], [0.74, 0.04]]],
  'J': [[[0.74, 0.96], [0.74, 0.24], [0.58, 0.04], [0.32, 0.04], [0.18, 0.20]]],
  'K': [[[0.18, 0.04], [0.18, 0.96]], [[0.82, 0.96], [0.20, 0.46], [0.84, 0.04]]],
  'L': [[[0.20, 0.96], [0.20, 0.04], [0.82, 0.04]]],
  'M': [[[0.14, 0.04], [0.14, 0.96], [0.50, 0.36], [0.86, 0.96], [0.86, 0.04]]],
  'N': [[[0.18, 0.04], [0.18, 0.96], [0.82, 0.04], [0.82, 0.96]]],
  'O': [[[0.34, 0.96], [0.66, 0.96], [0.82, 0.78], [0.82, 0.22], [0.66, 0.04], [0.34, 0.04], [0.18, 0.22], [0.18, 0.78], [0.34, 0.96]]],
  'P': [[[0.18, 0.04], [0.18, 0.96], [0.66, 0.96], [0.82, 0.80], [0.82, 0.60], [0.66, 0.46], [0.18, 0.46]]],
  'Q': [[[0.34, 0.96], [0.66, 0.96], [0.82, 0.78], [0.82, 0.22], [0.66, 0.04], [0.34, 0.04], [0.18, 0.22], [0.18, 0.78], [0.34, 0.96]], [[0.58, 0.28], [0.88, 0.02]]],
  'R': [[[0.18, 0.04], [0.18, 0.96], [0.66, 0.96], [0.82, 0.80], [0.82, 0.62], [0.66, 0.48], [0.18, 0.48]], [[0.56, 0.48], [0.84, 0.04]]],
  'S': [[[0.80, 0.82], [0.66, 0.96], [0.34, 0.96], [0.18, 0.82], [0.18, 0.66], [0.34, 0.54], [0.68, 0.44], [0.82, 0.32], [0.82, 0.16], [0.66, 0.04], [0.32, 0.04], [0.18, 0.18]]],
  'T': [[[0.14, 0.96], [0.86, 0.96]], [[0.50, 0.96], [0.50, 0.04]]],
  'U': [[[0.18, 0.96], [0.18, 0.22], [0.34, 0.04], [0.66, 0.04], [0.82, 0.22], [0.82, 0.96]]],
  'V': [[[0.14, 0.96], [0.50, 0.04], [0.86, 0.96]]],
  'W': [[[0.10, 0.96], [0.28, 0.04], [0.50, 0.58], [0.72, 0.04], [0.90, 0.96]]],
  'X': [[[0.16, 0.96], [0.84, 0.04]], [[0.84, 0.96], [0.16, 0.04]]],
  'Y': [[[0.14, 0.96], [0.50, 0.48], [0.86, 0.96]], [[0.50, 0.48], [0.50, 0.04]]],
  'Z': [[[0.18, 0.96], [0.82, 0.96], [0.18, 0.04], [0.84, 0.04]]],
  '@': [
    [[0.74, 0.08], [0.54, 0.04], [0.26, 0.08], [0.12, 0.28], [0.12, 0.72], [0.28, 0.94], [0.68, 0.94], [0.88, 0.74], [0.88, 0.34], [0.74, 0.26], [0.66, 0.36], [0.66, 0.68]],
    [[0.66, 0.62], [0.54, 0.72], [0.38, 0.66], [0.34, 0.46], [0.46, 0.32], [0.66, 0.40]],
  ],
  '#': [[[0.34, 0.08], [0.42, 0.92]], [[0.62, 0.08], [0.70, 0.92]], [[0.14, 0.66], [0.88, 0.66]], [[0.10, 0.34], [0.84, 0.34]]],
  '.': [[[0.44, 0.08], [0.56, 0.08], [0.56, 0.18], [0.44, 0.18], [0.44, 0.08]]],
  '-': [[[0.22, 0.50], [0.78, 0.50]]],
  '_': [[[0.14, 0.06], [0.86, 0.06]]],
  ':': [[[0.45, 0.66], [0.55, 0.66]], [[0.45, 0.26], [0.55, 0.26]]],
  '/': [[[0.22, 0.04], [0.78, 0.96]]],
  '?': [[[0.22, 0.76], [0.36, 0.94], [0.66, 0.94], [0.80, 0.80], [0.80, 0.64], [0.50, 0.46], [0.50, 0.34]], [[0.46, 0.10], [0.54, 0.10]]],
  '·': [[[0.44, 0.48], [0.56, 0.48], [0.56, 0.56], [0.44, 0.56], [0.44, 0.48]]],
  '◆': [[[0.50, 0.82], [0.78, 0.50], [0.50, 0.18], [0.22, 0.50], [0.50, 0.82]]],
};

// Build a rounded-cap capsule 2D shape for one stroke segment
function makeCapsuleShape(x0, y0, x1, y1, halfW) {
  const dx = x1 - x0;
  const dy = y1 - y0;
  const len = Math.hypot(dx, dy);
  const s = new THREE.Shape();
  if (len < 1e-4) {
    s.absarc(x0, y0, halfW * 1.12, 0, Math.PI * 2, false);
    return s;
  }
  const ang = Math.atan2(dy, dx);
  const nx = -dy / len * halfW;
  const ny = dx / len * halfW;
  s.moveTo(x0 + nx, y0 + ny);
  s.lineTo(x1 + nx, y1 + ny);
  s.absarc(x1, y1, halfW, ang + Math.PI / 2, ang - Math.PI / 2, true);
  s.lineTo(x0 - nx, y0 - ny);
  s.absarc(x0, y0, halfW, ang - Math.PI / 2, ang + Math.PI / 2, true);
  s.closePath();
  return s;
}

// Merge an array of non-indexed BufferGeometries into ONE single draw-call geometry!
function mergeSimpleGeometries(geos) {
  let totalVerts = 0;
  const prepared = [];
  for (const g of geos) {
    const ng = g.index ? g.toNonIndexed() : g;
    if (!ng.attributes.normal) ng.computeVertexNormals();
    totalVerts += ng.attributes.position.count;
    prepared.push(ng);
  }
  const pos = new Float32Array(totalVerts * 3);
  const norm = new Float32Array(totalVerts * 3);
  let off = 0;
  for (const g of prepared) {
    const p = g.attributes.position.array;
    const n = g.attributes.normal.array;
    pos.set(p, off);
    norm.set(n, off);
    off += p.length;
    g.dispose();
  }
  const out = new THREE.BufferGeometry();
  out.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  out.setAttribute('normal', new THREE.BufferAttribute(norm, 3));
  return out;
}

/**
 * Builds ONE merged true 3D beveled ExtrudeGeometry for a centered metallic relief string!
 */
export function buildEmbossedTextGeometry(text, {
  charW = 0.088,
  charH = 0.13,
  spacing = 0.022,
  strokeRadius = 0.011,
  depth = 0.016,
  bevelThickness = 0.0045,
  bevelSize = 0.0026,
  maxWidth = 2.42,
} = {}) {
  const clean = String(text || '').toUpperCase().replace(/[^0-9A-Z@#.\-_:/?·◆ ]/g, '');
  if (!clean.trim()) return new THREE.BufferGeometry();

  // Compute per-character advance widths (narrow punctuation looks luxury & kerning-balanced!)
  const advances = [];
  let totalW = 0;
  for (const ch of clean) {
    const adv = ch === ' ' ? charW * 0.46
      : (ch === '.' || ch === ':' || ch === '·' ? charW * 0.38
        : (ch === 'I' ? charW * 0.56
          : (ch === '◆' ? charW * 0.85 : charW)));
    advances.push({ ch, adv });
    totalW += adv + spacing;
  }
  totalW = Math.max(0.01, totalW - spacing);
  const scaleX = totalW > maxWidth ? maxWidth / totalW : 1.0;

  const shapes = [];
  let cursorX = -totalW * 0.5;
  for (const { ch, adv } of advances) {
    const strokes = GLYPH_STROKES[ch];
    if (strokes) {
      const gx = cursorX;
      const gw = adv;
      for (const poly of strokes) {
        for (let i = 0; i < poly.length - 1; i++) {
          const x0 = (gx + poly[i][0] * gw) * scaleX;
          const y0 = (poly[i][1] - 0.5) * charH;
          const x1 = (gx + poly[i + 1][0] * gw) * scaleX;
          const y1 = (poly[i + 1][1] - 0.5) * charH;
          shapes.push(makeCapsuleShape(x0, y0, x1, y1, strokeRadius * Math.min(1, scaleX * 1.05)));
        }
      }
    }
    cursorX += adv + spacing;
  }

  if (shapes.length === 0) return new THREE.BufferGeometry();
  const geo = new THREE.ExtrudeGeometry(shapes, {
    depth,
    bevelEnabled: true,
    bevelThickness,
    bevelSize,
    bevelSegments: 2,
    curveSegments: 6,
  });
  geo.computeVertexNormals();
  return geo;
}

/**
 * Builds a true 3D multi-faceted 5-point Star relief crest.
 */
function buildStarCrestGeo(outerR = 0.082, innerR = 0.036, depth = 0.028) {
  const verts = [];
  const pts = [];
  for (let i = 0; i < 10; i++) {
    const a = Math.PI / 2 + (i * Math.PI) / 5;
    const r = i % 2 === 0 ? outerR : innerR;
    pts.push([Math.cos(a) * r, Math.sin(a) * r]);
  }
  const front = [0, 0, depth];
  const back = [0, 0, 0];
  for (let i = 0; i < 10; i++) {
    const p1 = pts[i];
    const p2 = pts[(i + 1) % 10];
    verts.push(...front, p1[0], p1[1], 0, p2[0], p2[1], 0);
    verts.push(...back, p2[0], p2[1], 0, p1[0], p1[1], 0);
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(verts, 3));
  g.computeVertexNormals();
  return g;
}

/**
 * Builds a true 3D embossed miniature deepy-whale medallion crest!
 */
function buildMiniWhaleCrestGeo() {
  const s = new THREE.Shape();
  // Cute round chubby whale body + upturned forked fluke silhouette!
  s.moveTo(-0.072, -0.022);
  s.bezierCurveTo(-0.078, 0.036, -0.036, 0.068, 0.012, 0.064);
  s.bezierCurveTo(0.044, 0.060, 0.056, 0.024, 0.064, 0.016);
  // Tail peduncle & upturned fluke
  s.bezierCurveTo(0.076, 0.028, 0.090, 0.056, 0.098, 0.052);
  s.bezierCurveTo(0.104, 0.046, 0.094, 0.024, 0.082, 0.010);
  s.bezierCurveTo(0.098, 0.016, 0.112, 0.008, 0.108, -0.004);
  s.bezierCurveTo(0.100, -0.018, 0.078, -0.014, 0.062, -0.018);
  // Smooth flat cozy belly back to snout
  s.bezierCurveTo(0.036, -0.044, -0.054, -0.046, -0.072, -0.022);
  s.closePath();

  const geo = new THREE.ExtrudeGeometry(s, {
    depth: 0.016,
    bevelEnabled: true,
    bevelThickness: 0.006,
    bevelSize: 0.004,
    bevelSegments: 3,
    curveSegments: 16,
  });
  geo.center();
  return geo;
}

/**
 * Converts a grayscale heightfield canvas into a true Tangent-Space Sobel Normal Map!
 * Gives micro-engraved Chinese/English text and guilloché waves crisp 3D metallic lighting.
 */
function heightCanvasToNormalMap(heightCanvas, strength = 2.6) {
  const w = heightCanvas.width;
  const h = heightCanvas.height;
  const src = heightCanvas.getContext('2d').getImageData(0, 0, w, h).data;
  const outCan = document.createElement('canvas');
  outCan.width = w;
  outCan.height = h;
  const outCtx = outCan.getContext('2d');
  const dstImg = outCtx.createImageData(w, h);
  const dst = dstImg.data;

  const sample = (x, y) => {
    const cx = x < 0 ? 0 : (x >= w ? w - 1 : x);
    const cy = y < 0 ? 0 : (y >= h ? h - 1 : y);
    return src[(cy * w + cx) * 4] / 255;
  };

  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const tl = sample(x - 1, y - 1);
      const t = sample(x, y - 1);
      const tr = sample(x + 1, y - 1);
      const l = sample(x - 1, y);
      const r = sample(x + 1, y);
      const bl = sample(x - 1, y + 1);
      const b = sample(x, y + 1);
      const br = sample(x + 1, y + 1);

      const dX = (tr + 2 * r + br) - (tl + 2 * l + bl);
      const dY = (bl + 2 * b + br) - (tl + 2 * t + tr);
      let nx = -dX * strength;
      let ny = dY * strength;
      let nz = 1.0;
      const invLen = 1 / Math.hypot(nx, ny, nz);
      nx *= invLen; ny *= invLen; nz *= invLen;

      const idx = (y * w + x) * 4;
      dst[idx] = Math.round((nx * 0.5 + 0.5) * 255);
      dst[idx + 1] = Math.round((ny * 0.5 + 0.5) * 255);
      dst[idx + 2] = Math.round((nz * 0.5 + 0.5) * 255);
      dst[idx + 3] = 255;
    }
  }
  outCtx.putImageData(dstImg, 0, 0);
  const tex = new THREE.CanvasTexture(outCan);
  tex.colorSpace = THREE.NoColorSpace;
  tex.anisotropy = 8;
  tex.needsUpdate = true;
  return tex;
}

/**
 * Generates high-resolution 1536x320 luxury guilloché enamel bed + Sobel normal map + roughness map.
 * The big hero serial number, GitHub ID, and @handle float physically in TRUE 3D extruded metal above this bed!
 */
function createLuxuryPlaqueBedMaps({ serialNo, githubId, handle, daysTogether, starLit, themeKey }) {
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const metal = theme.metal;
  const W = 1536;
  const H = 320;
  const colCan = document.createElement('canvas');
  colCan.width = W; colCan.height = H;
  const c = colCan.getContext('2d');

  const hCan = document.createElement('canvas');
  hCan.width = W; hCan.height = H;
  const hc = hCan.getContext('2d');

  const rCan = document.createElement('canvas');
  rCan.width = W; rCan.height = H;
  const rc = rCan.getContext('2d');

  const rnd = mulberry32(4242 + (Number(serialNo) || 0));

  // 1. Deep satin-enamel dark luxury metal bed
  const bg = c.createLinearGradient(0, 0, W, H);
  if (starLit) {
    bg.addColorStop(0, metal.plaqueBg[0]);
    bg.addColorStop(0.5, metal.plaqueBg[1]);
    bg.addColorStop(1, metal.plaqueBg[2]);
  } else {
    bg.addColorStop(0, '#1e232c');
    bg.addColorStop(0.5, '#29303b');
    bg.addColorStop(1, '#1b2029');
  }
  c.fillStyle = bg;
  c.fillRect(0, 0, W, H);

  hc.fillStyle = '#505050';
  hc.fillRect(0, 0, W, H);

  rc.fillStyle = starLit ? '#929292' : '#b8b8b8'; // matte-satin recessed bed
  rc.fillRect(0, 0, W, H);

  // 2. Swiss-watch guilloché subtle diamond wave texture across enamel bed
  c.strokeStyle = starLit ? 'rgba(255, 224, 158, 0.042)' : 'rgba(200, 214, 232, 0.028)';
  c.lineWidth = 1.4;
  hc.strokeStyle = '#626262';
  hc.lineWidth = 1.4;
  for (let row = 32; row < H - 24; row += 16) {
    c.beginPath();
    hc.beginPath();
    for (let x = 180; x <= W - 180; x += 24) {
      const y = row + Math.sin(x * 0.042 + row * 0.25) * 4.5;
      if (x === 180) { c.moveTo(x, y); hc.moveTo(x, y); }
      else { c.lineTo(x, y); hc.lineTo(x, y); }
    }
    c.stroke();
    hc.stroke();
  }

  // Fine hairline horizontal metal brush strokes
  for (let y = 0; y < H; y += 3) {
    c.fillStyle = rnd() > 0.5 ? 'rgba(255,240,210,0.024)' : 'rgba(0,0,0,0.05)';
    c.fillRect(0, y, W, 1);
  }

  // 3. Double engraved ornamental border with notched Art-Deco inner corners
  const frameCol = starLit ? metal.borderHex : '#8994a4';
  c.strokeStyle = frameCol;
  c.lineWidth = 5;
  c.strokeRect(14, 14, W - 28, H - 28);
  c.strokeStyle = starLit ? 'rgba(244,212,144,0.45)' : 'rgba(176,188,205,0.30)';
  c.lineWidth = 2;
  c.strokeRect(26, 26, W - 52, H - 52);

  hc.strokeStyle = '#e0e0e0';
  hc.lineWidth = 6;
  hc.strokeRect(14, 14, W - 28, H - 28);
  rc.strokeStyle = '#303030';
  rc.lineWidth = 7;
  rc.strokeRect(14, 14, W - 28, H - 28);

  // Subtle top & bottom micro-engraved Chinese & collector captions (framing the 3D extruded metal text!)
  const validSerial = Number.isFinite(Number(serialNo)) && Number(serialNo) > 0
    ? Math.floor(Number(serialNo))
    : null;
  const safeDays = Math.max(1, Math.floor(Number(daysTogether) || 1));

  const topMicro = starLit && validSerial
    ? `第 ${validSerial} 号鲸屿   ·   WHALE ISLAND COLLECTOR EDITION`
    : (starLit ? '星章已点亮 · 正在同步专属编号   ·   WHALE ISLAND' : 'WHALE ISLAND COLLECTOR EDITION   ·   点亮 STAR 铭刻专属浮雕编号');

  const botMicro = starLit
    ? `★ VERIFIED STARGAZER   ·   ${safeDays} DAYS TOGETHER   ·   DSH-GO`
    : `☆ PREVIEW EDITION   ·   STAR CCCH1MNEYYY/DSH-GO TO CLAIM`;

  c.textAlign = 'center';
  c.textBaseline = 'middle';
  hc.textAlign = 'center';
  hc.textBaseline = 'middle';
  rc.textAlign = 'center';
  rc.textBaseline = 'middle';

  const drawMicroRelief = (txt, y, fontSize) => {
    const font = `700 ${fontSize}px "Segoe UI", "Microsoft YaHei", system-ui, sans-serif`;
    c.font = font;
    hc.font = font;
    rc.font = font;
    // Soft carved contact shadow on enamel bed
    c.fillStyle = 'rgba(0,0,0,0.65)';
    c.fillText(txt, W / 2, y + 2, W - 400);
    c.fillStyle = starLit ? metal.subInk : '#aeb7c6';
    c.fillText(txt, W / 2, y, W - 400);

    // Heightfield & mirror-polished roughness on micro-engraved letters
    hc.fillStyle = '#dadada';
    hc.fillText(txt, W / 2, y, W - 400);
    rc.fillStyle = '#383838';
    rc.fillText(txt, W / 2, y, W - 400);
  };

  drawMicroRelief(topMicro, 46, 22);
  drawMicroRelief(botMicro, H - 38, 20);

  const map = new THREE.CanvasTexture(colCan);
  map.colorSpace = THREE.SRGBColorSpace;
  map.anisotropy = 8;
  map.needsUpdate = true;

  const normalMap = heightCanvasToNormalMap(hCan, 2.8);
  const roughnessMap = new THREE.CanvasTexture(rCan);
  roughnessMap.colorSpace = THREE.NoColorSpace;
  roughnessMap.anisotropy = 8;
  roughnessMap.needsUpdate = true;

  return { map, normalMap, roughnessMap };
}

/**
 * Creates the full Museum-Grade True 3D Embossed Collector Metal Plaque!
 */
export function buildCollectorPlaque3D({
  serialNo = 42,
  githubId = 1048576,
  handle = 'stargazer',
  daysTogether = 108,
  starLit = true,
  themeKey = 'cream_studio',
}) {
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const metal = theme.metal;

  const group = new THREE.Group();
  group.name = 'collector_plaque';

  const bezelMat = new THREE.MeshStandardMaterial({
    color: starLit ? metal.frameColor : '#7c8594',
    roughness: starLit ? 0.22 : 0.48,
    metalness: starLit ? 0.92 : 0.62,
  });
  const reliefGoldMat = new THREE.MeshStandardMaterial({
    color: starLit ? metal.inkTop : '#d4dce8',
    emissive: new THREE.Color(starLit ? metal.inkBot : '#1d2430'),
    emissiveIntensity: starLit ? 0.22 : 0.04,
    roughness: starLit ? 0.16 : 0.42,
    metalness: starLit ? 0.94 : 0.68,
  });
  const darkRecessMat = new THREE.MeshStandardMaterial({
    color: '#1b202a',
    roughness: 0.52,
    metalness: 0.65,
  });

  // 1. Stepped Double-Beveled Heavy Collector Frame (3.56 x 0.56 x 0.10)
  const W = 3.56;
  const H = 0.56;
  const outerBezel = new THREE.Mesh(new RoundedBoxGeometry(W, H, 0.095, 4, 0.026), bezelMat);
  outerBezel.castShadow = true;
  group.add(outerBezel);

  // Inner stepped recessed shadow channel
  const innerChannel = new THREE.Mesh(new RoundedBoxGeometry(W - 0.14, H - 0.10, 0.088, 3, 0.012), darkRecessMat);
  innerChannel.position.z = 0.009;
  group.add(innerChannel);

  // 4 Physical Raised Beveled Metal Frame Rails framing the recessed enamel bed!
  const railD = 0.024;
  const railT = 0.026;
  const topRail = new THREE.Mesh(new RoundedBoxGeometry(W - 0.14, railT, railD, 2, 0.006), bezelMat);
  topRail.position.set(0, H / 2 - 0.048, 0.056);
  const botRail = topRail.clone();
  botRail.position.y = -(H / 2 - 0.048);
  const leftRail = new THREE.Mesh(new RoundedBoxGeometry(railT, H - 0.08, railD, 2, 0.006), bezelMat);
  leftRail.position.set(-(W / 2 - 0.068), 0, 0.056);
  const rightRail = leftRail.clone();
  rightRail.position.x = W / 2 - 0.068;
  group.add(topRail, botRail, leftRail, rightRail);

  // 4 Precision Slotted 3D Dome Corner Screws
  const slotMat = new THREE.MeshStandardMaterial({ color: '#1b140d', roughness: 0.65 });
  for (const [sx, sy] of [[-1.67, 0.205], [1.67, 0.205], [-1.67, -0.205], [1.67, -0.205]]) {
    const screw = new THREE.Mesh(new THREE.CylinderGeometry(0.025, 0.028, 0.018, 16), bezelMat);
    screw.rotation.x = Math.PI / 2;
    screw.position.set(sx, sy, 0.052);
    const slot = new THREE.Mesh(new THREE.BoxGeometry(0.036, 0.006, 0.008), slotMat);
    slot.position.set(sx, sy, 0.060);
    slot.rotation.z = sx * sy > 0 ? 0.55 : -0.55;
    group.add(screw, slot);
  }

  // 2. Left 3D Coin Medallion: Multi-Faceted Raised Gold Star Crest!
  const starCrestMat = new THREE.MeshStandardMaterial({
    color: starLit ? '#ffe28a' : '#8d97a8',
    emissive: new THREE.Color(starLit ? '#ffaa2e' : '#000000'),
    emissiveIntensity: starLit ? 0.55 : 0.0,
    roughness: starLit ? 0.16 : 0.48,
    metalness: 0.94,
  });
  const leftCoinRing = new THREE.Mesh(new THREE.TorusGeometry(0.122, 0.014, 10, 28), bezelMat);
  leftCoinRing.position.set(-1.42, 0, 0.056);
  const leftCoinBase = new THREE.Mesh(new THREE.CylinderGeometry(0.116, 0.116, 0.012, 24), darkRecessMat);
  leftCoinBase.rotation.x = Math.PI / 2;
  leftCoinBase.position.set(-1.42, 0, 0.052);
  const starCrest = new THREE.Mesh(buildStarCrestGeo(0.088, 0.039, 0.030), starCrestMat);
  starCrest.position.set(-1.42, 0, 0.058);
  group.add(leftCoinRing, leftCoinBase, starCrest);

  // 3. Right 3D Coin Medallion: Embossed Miniature Deepy-Whale Silhouette Crest!
  const rightCoinRing = leftCoinRing.clone();
  rightCoinRing.position.set(1.42, 0, 0.056);
  const rightCoinBase = leftCoinBase.clone();
  rightCoinBase.position.set(1.42, 0, 0.052);
  const whaleCrest = new THREE.Mesh(buildMiniWhaleCrestGeo(), reliefGoldMat);
  whaleCrest.position.set(1.42, 0.002, 0.064);
  group.add(rightCoinRing, rightCoinBase, whaleCrest);

  // 4. Recessed Luxury Guilloché Enamel Bed with True Sobel Normal Map + Roughness Map!
  const bedW = 3.36;
  const bedH = 0.46;
  const initBed = createLuxuryPlaqueBedMaps({ serialNo, githubId, handle, daysTogether, starLit, themeKey });
  const bedMat = new THREE.MeshStandardMaterial({
    map: initBed.map,
    normalMap: initBed.normalMap,
    normalScale: new THREE.Vector2(1.4, 1.4),
    roughnessMap: initBed.roughnessMap,
    roughness: 1.0,
    metalness: starLit ? 0.72 : 0.44,
  });
  const bedMesh = new THREE.Mesh(new THREE.PlaneGeometry(bedW, bedH), bedMat);
  bedMesh.position.z = 0.053;
  group.add(bedMesh);

  // 5. Physical Raised 3D Metallic Hairline Divider Bar between top & bottom 3D embossed registers!
  const dividerBar = new THREE.Mesh(new THREE.BoxGeometry(2.18, 0.008, 0.014), bezelMat);
  dividerBar.position.set(0, -0.018, 0.058);
  group.add(dividerBar);

  // 6. TRUE PHYSICAL 3D EXTRUDED EMBOSSED TYPOGRAPHY (Hero Serial + GitHub ID + @Handle!)
  const reliefTextHolder = new THREE.Group();
  reliefTextHolder.position.z = 0.054;
  group.add(reliefTextHolder);

  let topReliefMesh = null;
  let botReliefMesh = null;

  function rebuildEmbossedLetters(cfg) {
    if (topReliefMesh) {
      reliefTextHolder.remove(topReliefMesh);
      topReliefMesh.geometry.dispose();
      topReliefMesh = null;
    }
    if (botReliefMesh) {
      reliefTextHolder.remove(botReliefMesh);
      botReliefMesh.geometry.dispose();
      botReliefMesh = null;
    }

    const lit = !!cfg.starLit;
    const validSerial = Number.isFinite(Number(cfg.serialNo)) && Number(cfg.serialNo) > 0
      ? Math.floor(Number(cfg.serialNo))
      : null;
    const validGhId = Number.isFinite(Number(cfg.githubId)) && Number(cfg.githubId) > 0
      ? Math.floor(Number(cfg.githubId))
      : null;
    const cleanHandle = String(cfg.handle || 'STARGAZER').replace(/^@+/, '').trim().slice(0, 18) || 'STARGAZER';

    // Top 3D Embossed Register: NO. 00042  ◆  ID #1048576
    const serialPart = lit && validSerial
      ? `NO. ${String(validSerial).padStart(5, '0')}`
      : 'NO. ?????';
    const idPart = validGhId
      ? `ID #${validGhId}`
      : (lit ? 'VERIFIED' : 'STAR TO CLAIM');
    const topStr = `${serialPart}  ◆  ${idPart}`;

    const topGeo = buildEmbossedTextGeometry(topStr, {
      charW: 0.080,
      charH: 0.112,
      spacing: 0.018,
      strokeRadius: 0.0096,
      depth: 0.017,
      bevelThickness: 0.0046,
      bevelSize: 0.0026,
      maxWidth: 2.16,
    });
    topReliefMesh = new THREE.Mesh(topGeo, reliefGoldMat);
    topReliefMesh.position.set(0, 0.056, 0);
    reliefTextHolder.add(topReliefMesh);

    // Bottom 3D Embossed Register: @HANDLE
    const botStr = `@${cleanHandle}`;
    const botGeo = buildEmbossedTextGeometry(botStr, {
      charW: 0.064,
      charH: 0.082,
      spacing: 0.016,
      strokeRadius: 0.0080,
      depth: 0.013,
      bevelThickness: 0.0036,
      bevelSize: 0.0021,
      maxWidth: 2.12,
    });
    botReliefMesh = new THREE.Mesh(botGeo, reliefGoldMat);
    botReliefMesh.position.set(0, -0.088, 0);
    reliefTextHolder.add(botReliefMesh);
  }

  rebuildEmbossedLetters({ serialNo, githubId, handle, starLit });

  // 7. Subtle animated metallic diagonal sheen overlay across the enamel bed
  const sheenMat = createPlaqueSheenMaterial();
  sheenMat.uniforms.uColor.value.set(metal.rimHighlight);
  sheenMat.uniforms.uLit.value = starLit ? 1.0 : 0.18;
  const sheenMesh = new THREE.Mesh(new THREE.PlaneGeometry(bedW, bedH), sheenMat);
  sheenMesh.position.z = 0.0545;
  group.add(sheenMesh);

  function update(nextCfg) {
    const lit = !!nextCfg.starLit;
    const oldMap = bedMat.map;
    const oldNorm = bedMat.normalMap;
    const oldRough = bedMat.roughnessMap;
    const nextBed = createLuxuryPlaqueBedMaps({ ...nextCfg, themeKey });
    bedMat.map = nextBed.map;
    bedMat.normalMap = nextBed.normalMap;
    bedMat.roughnessMap = nextBed.roughnessMap;
    bedMat.metalness = lit ? 0.72 : 0.44;
    bedMat.needsUpdate = true;
    oldMap?.dispose();
    oldNorm?.dispose();
    oldRough?.dispose();

    bezelMat.color.set(lit ? metal.frameColor : '#7c8594');
    bezelMat.roughness = lit ? 0.22 : 0.48;
    bezelMat.metalness = lit ? 0.92 : 0.62;

    reliefGoldMat.color.set(lit ? metal.inkTop : '#d4dce8');
    reliefGoldMat.emissive.set(lit ? metal.inkBot : '#1d2430');
    reliefGoldMat.emissiveIntensity = lit ? 0.22 : 0.04;
    reliefGoldMat.roughness = lit ? 0.16 : 0.42;
    reliefGoldMat.metalness = lit ? 0.94 : 0.68;

    starCrestMat.color.set(lit ? '#ffe28a' : '#8d97a8');
    starCrestMat.emissive.set(lit ? '#ffaa2e' : '#000000');
    starCrestMat.emissiveIntensity = lit ? 0.55 : 0.0;
    starCrestMat.roughness = lit ? 0.16 : 0.48;

    sheenMat.uniforms.uLit.value = lit ? 1.0 : 0.18;

    rebuildEmbossedLetters(nextCfg);
  }

  return { group, sheenMat, update };
}
