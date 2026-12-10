import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import { THEME_PRESETS } from './dna.js';
import {
  createThemeFloorMaterial,
  createWoodMaterial,
  createPlasterWallMaterial,
  createRainGlassMaterial,
  createLightShaftMaterial,
  createWindowVista,
  createWindowGoboMaterial,
  createBokehSpriteTexture,
  makeCanvas,
} from './materials.js';
import { buildCollectorPlaque3D } from './plaque_relief.js';

export function buildStarFacetedGeometry(outerR = 0.28, innerR = 0.125, depth = 0.08) {
  const verts = [];
  const pts = [];
  for (let i = 0; i < 10; i++) {
    const ang = Math.PI / 2 + (i * Math.PI) / 5;
    const r = i % 2 === 0 ? outerR : innerR;
    pts.push([Math.cos(ang) * r, Math.sin(ang) * r]);
  }
  const frontApex = [0, 0, depth];
  const backApex = [0, 0, -depth * 0.4];
  for (let i = 0; i < 10; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % 10];
    verts.push(...frontApex, a[0], a[1], 0, b[0], b[1], 0);
    verts.push(...backApex, b[0], b[1], 0, a[0], a[1], 0);
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(verts, 3));
  geo.computeVertexNormals();
  return geo;
}

function buildExteriorNumberTexture(serialNo, starLit, metal) {
  const can = makeCanvas(256, 160);
  const ctx = can.getContext('2d');
  ctx.fillStyle = starLit ? metal.plaqueBg[1] : '#2c313a';
  ctx.fillRect(0, 0, 256, 160);
  ctx.strokeStyle = starLit ? metal.borderHex : '#8d96a3';
  ctx.lineWidth = 10;
  ctx.beginPath();
  ctx.ellipse(128, 80, 114, 68, 0, 0, Math.PI * 2);
  ctx.stroke();
  ctx.fillStyle = starLit ? metal.inkTop : '#d5dce6';
  ctx.font = '800 66px Georgia, serif';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  const label = starLit && serialNo ? String(serialNo).padStart(3, '0') : '???';
  ctx.fillText(label, 128, 84, 190);
  const tex = new THREE.CanvasTexture(can);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

export function buildArchitecture(scene, config) {
  const { dna, serialNo = 42, githubId = null, handle = 'stargazer', daysTogether = 108, starLit = true } = config;
  const themeKey = dna.theme;
  const windowStyle = dna.windowStyle;
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const metal = theme.metal;

  const root = new THREE.Group();
  root.name = 'architecture';
  scene.add(root);

  const darkWoodMat = createWoodMaterial(themeKey, { dark: true, roughness: 0.36 });
  const midWoodMat = createWoodMaterial(themeKey, { dark: false, roughness: 0.42 });
  const floorMat = createThemeFloorMaterial(themeKey);
  const wallMat = createPlasterWallMaterial(themeKey);
  const wainscotMainMat = new THREE.MeshStandardMaterial({
    color: theme.wainscotMain,
    roughness: 0.62,
    metalness: 0.02,
  });
  const wainscotPanelMat = new THREE.MeshStandardMaterial({
    color: theme.wainscotPanel,
    roughness: 0.68,
    metalness: 0.01,
  });

  const brassMat = new THREE.MeshStandardMaterial({
    color: metal.frameColor,
    roughness: 0.26,
    metalness: 0.88,
  });
  const plaqueBezelMat = new THREE.MeshStandardMaterial({
    color: starLit ? metal.frameColor : '#7c8594',
    roughness: starLit ? 0.24 : 0.48,
    metalness: starLit ? 0.90 : 0.62,
  });
  const ironMat = new THREE.MeshStandardMaterial({
    color: '#23262e',
    roughness: 0.46,
    metalness: 0.72,
  });

  // ── 1. Dual-Tier Beveled Museum Wood Pedestal Base ─────────────────────────
  // Top of upperTier sits cleanly at y = -0.002, safely below floor top (y = +0.005) so all 6 theme floors show cleanly!
  const upperTier = new THREE.Mesh(new RoundedBoxGeometry(6.36, 0.24, 6.36, 4, 0.04), midWoodMat);
  upperTier.position.set(-0.08, -0.122, -0.08);
  upperTier.receiveShadow = true;
  upperTier.castShadow = true;
  root.add(upperTier);

  const lowerTier = new THREE.Mesh(new RoundedBoxGeometry(6.66, 0.30, 6.66, 4, 0.05), darkWoodMat);
  lowerTier.position.set(-0.08, -0.37, -0.08);
  lowerTier.receiveShadow = true;
  lowerTier.castShadow = true;
  root.add(lowerTier);

  const inlayBand = new THREE.Mesh(new THREE.BoxGeometry(6.46, 0.032, 6.46), brassMat);
  inlayBand.position.set(-0.08, -0.225, -0.08);
  root.add(inlayBand);

  for (const [fx, fz] of [[-3.18, -3.18], [3.02, -3.18], [-3.18, 3.02], [3.02, 3.02]]) {
    const foot = new THREE.Mesh(new THREE.CylinderGeometry(0.16, 0.19, 0.07, 16), brassMat);
    foot.position.set(fx, -0.545, fz);
    foot.castShadow = true;
    root.add(foot);
  }

  // ── 2. Collector-Grade True 3D Embossed Precious Metal Front Plaque ────────
  const collectorPlaque = buildCollectorPlaque3D({
    serialNo,
    githubId,
    handle,
    daysTogether,
    starLit,
    themeKey,
  });
  collectorPlaque.group.position.set(-0.04, -0.27, 3.26);
  root.add(collectorPlaque.group);
  const plaqueSheenMat = collectorPlaque.sheenMat;

  // ── 3. Herringbone Floor & Edge Trim ───────────────────────────────────────
  const floor = new THREE.Mesh(new THREE.BoxGeometry(5.8, 0.04, 5.8), floorMat);
  floor.position.set(0, -0.015, 0);
  floor.receiveShadow = true;
  root.add(floor);

  const edgeFront = new THREE.Mesh(new THREE.BoxGeometry(5.86, 0.045, 0.05), darkWoodMat);
  edgeFront.position.set(0, 0, 2.91);
  root.add(edgeFront);

  const edgeRight = new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.045, 5.86), darkWoodMat);
  edgeRight.position.set(2.91, 0, 0);
  root.add(edgeRight);

  // ── 4. Back Wall & Left Window Wall (Real Extruded Cutout!) ────────────────
  const wallH = 4.12;
  const wallT = 0.34;
  const backWall = new THREE.Mesh(new THREE.BoxGeometry(6.14, wallH, wallT), wallMat);
  backWall.position.set(-0.17, wallH / 2, -2.9 - wallT / 2);
  backWall.receiveShadow = true;
  backWall.castShadow = true;
  root.add(backWall);

  const backCap = new THREE.Mesh(new RoundedBoxGeometry(6.18, 0.07, wallT + 0.04, 2, 0.015), midWoodMat);
  backCap.position.set(-0.17, wallH + 0.03, -2.9 - wallT / 2);
  backCap.castShadow = true;
  root.add(backCap);

  const backEdge = new THREE.Mesh(new THREE.BoxGeometry(0.04, wallH + 0.04, wallT + 0.02), midWoodMat);
  backEdge.position.set(2.91, wallH / 2, -2.9 - wallT / 2);
  root.add(backEdge);

  const winZ = -0.25;
  const holeX = -winZ; // because left wall is rotated Y = +PI/2 so local +X maps to world -Z

  const leftShape = new THREE.Shape();
  leftShape.moveTo(-2.9, 0);
  leftShape.lineTo(3.24, 0);
  leftShape.lineTo(3.24, wallH);
  leftShape.lineTo(-2.9, wallH);
  leftShape.closePath();

  const hole = new THREE.Path();
  if (windowStyle === 'porthole_brass') {
    const portholeR = 0.94;
    const portholeY = 2.26;
    hole.absarc(holeX, portholeY, portholeR, 0, Math.PI * 2, false);
  } else if (windowStyle === 'bay_lattice') {
    const halfW = 1.22;
    const botY = 1.08;
    const topY = 3.36;
    hole.moveTo(holeX - halfW, botY);
    hole.lineTo(holeX + halfW, botY);
    hole.lineTo(holeX + halfW, topY);
    hole.lineTo(holeX - halfW, topY);
    hole.closePath();
  } else {
    // arched_french
    const halfW = 1.04;
    const botY = 1.12;
    const springY = 2.50;
    hole.moveTo(holeX - halfW, botY);
    hole.lineTo(holeX + halfW, botY);
    hole.lineTo(holeX + halfW, springY);
    hole.absarc(holeX, springY, halfW, 0, Math.PI, false);
    hole.lineTo(holeX - halfW, botY);
  }
  leftShape.holes.push(hole);

  const leftGeo = new THREE.ExtrudeGeometry(leftShape, {
    depth: wallT,
    bevelEnabled: false,
    curveSegments: 36,
  });
  const lPos = leftGeo.attributes.position;
  const lUv = leftGeo.attributes.uv;
  for (let i = 0; i < lPos.count; i++) {
    lUv.setXY(i, (lPos.getX(i) + 3) / 6.2, lPos.getY(i) / wallH);
  }
  lUv.needsUpdate = true;

  const leftWall = new THREE.Mesh(leftGeo, wallMat);
  leftWall.rotation.y = Math.PI / 2;
  leftWall.position.set(-2.9 - wallT, 0, 0);
  leftWall.receiveShadow = true;
  leftWall.castShadow = true;
  root.add(leftWall);

  const leftCap = new THREE.Mesh(new RoundedBoxGeometry(wallT + 0.04, 0.07, 6.18, 2, 0.015), midWoodMat);
  leftCap.position.set(-2.9 - wallT / 2, wallH + 0.03, -0.17);
  leftCap.castShadow = true;
  root.add(leftCap);

  const leftEdge = new THREE.Mesh(new THREE.BoxGeometry(wallT + 0.02, wallH + 0.04, 0.04), midWoodMat);
  leftEdge.position.set(-2.9 - wallT / 2, wallH / 2, 2.91);
  root.add(leftEdge);

  // Subtle architectural inner-corner AO crease strips (Cycles-like corner depth at 0ms cost)
  const aoCan = makeCanvas(64, 16);
  const aoCtx = aoCan.getContext('2d');
  const aoGrad = aoCtx.createLinearGradient(0, 0, 64, 0);
  aoGrad.addColorStop(0, 'rgba(10,8,16,0.34)');
  aoGrad.addColorStop(0.42, 'rgba(10,8,16,0.10)');
  aoGrad.addColorStop(1, 'rgba(10,8,16,0.0)');
  aoCtx.fillStyle = aoGrad;
  aoCtx.fillRect(0, 0, 64, 16);
  const cornerAoTex = new THREE.CanvasTexture(aoCan);
  cornerAoTex.colorSpace = THREE.SRGBColorSpace;
  const cornerAoMat = new THREE.MeshBasicMaterial({
    map: cornerAoTex,
    transparent: true,
    depthWrite: false,
    polygonOffset: true,
    polygonOffsetFactor: -1,
  });
  const backCornerAo = new THREE.Mesh(new THREE.PlaneGeometry(0.62, wallH - 0.14), cornerAoMat);
  backCornerAo.position.set(-2.59, wallH / 2, -2.892);
  const leftCornerAo = new THREE.Mesh(new THREE.PlaneGeometry(0.62, wallH - 0.14), cornerAoMat);
  leftCornerAo.rotation.y = Math.PI / 2;
  leftCornerAo.scale.x = -1;
  leftCornerAo.position.set(-2.892, wallH / 2, -2.59);
  root.add(backCornerAo, leftCornerAo);

  // ── 5. Theme-Distinct Architectural Wainscoting & Crown Craft (6 Styles!) ──
  const copperMat = new THREE.MeshStandardMaterial({ color: '#c87c4b', roughness: 0.28, metalness: 0.88 });
  const steelMat = new THREE.MeshStandardMaterial({ color: '#273c4d', roughness: 0.46, metalness: 0.62 });
  const valveRedMat = new THREE.MeshStandardMaterial({ color: '#b83830', roughness: 0.38, metalness: 0.32 });

  function buildWainscot(width, height, isBack) {
    const g = new THREE.Group();
    const baseMat = themeKey === 'deepsea_cabin' ? steelMat
      : (themeKey === 'forest_letter' || themeKey === 'sakura_loft' ? midWoodMat : wainscotMainMat);
    const base = new THREE.Mesh(new THREE.BoxGeometry(width, 0.16, 0.05), baseMat);
    base.position.set(0, 0.08, 0.025);
    base.receiveShadow = true;
    g.add(base);

    const panelBgMat = themeKey === 'deepsea_cabin'
      ? new THREE.MeshStandardMaterial({ color: '#1b3547', roughness: 0.52, metalness: 0.48 })
      : (themeKey === 'forest_letter' ? darkWoodMat : wainscotPanelMat);
    const panelBg = new THREE.Mesh(new THREE.BoxGeometry(width, height - 0.16, 0.024), panelBgMat);
    panelBg.position.set(0, 0.16 + (height - 0.16) / 2, 0.012);
    panelBg.receiveShadow = true;
    g.add(panelBg);

    const rail = new THREE.Mesh(new RoundedBoxGeometry(width, 0.065, 0.068, 2, 0.012), baseMat);
    rail.position.set(0, height, 0.032);
    rail.castShadow = true;
    rail.receiveShadow = true;
    g.add(rail);

    const crown = new THREE.Mesh(new THREE.BoxGeometry(width, 0.12, 0.08), baseMat);
    crown.position.set(0, wallH - 0.06, 0.04);
    crown.receiveShadow = true;
    g.add(crown);

    if (themeKey === 'sakura_loft') {
      // Kyoto Japanese cedar Kumiko vertical shoji lattice slats + upper cedar nageshi rail
      const slatCount = 16;
      const step = width / slatCount;
      for (let i = 0; i <= slatCount; i++) {
        const sx = -width / 2 + i * step;
        const slat = new THREE.Mesh(new THREE.BoxGeometry(0.036, height - 0.16, 0.028), midWoodMat);
        slat.position.set(sx, 0.16 + (height - 0.16) / 2, 0.026);
        g.add(slat);
      }
      const midRail = new THREE.Mesh(new THREE.BoxGeometry(width, 0.032, 0.032), midWoodMat);
      midRail.position.set(0, 0.60, 0.028);
      g.add(midRail);
      // Traditional Japanese upper wooden kamoi beam across top plaster
      const kamoi = new THREE.Mesh(new THREE.BoxGeometry(width, 0.055, 0.048), midWoodMat);
      kamoi.position.set(0, 3.52, 0.024);
      g.add(kamoi);
    } else if (themeKey === 'deepsea_cabin') {
      // Nautilus riveted steel bulkhead panels with chunky ribs & brass bolt heads
      const count = 5;
      const step = width / count;
      for (let i = 0; i <= count; i++) {
        const rx = -width / 2 + i * step;
        const rib = new THREE.Mesh(new THREE.BoxGeometry(0.068, height - 0.12, 0.044), steelMat);
        rib.position.set(rx, 0.14 + (height - 0.14) / 2, 0.028);
        g.add(rib);
        for (const ry of [0.28, 0.58, 0.86]) {
          const rivet = new THREE.Mesh(new THREE.CylinderGeometry(0.016, 0.016, 0.02, 6), brassMat);
          rivet.rotation.x = Math.PI / 2;
          rivet.position.set(rx, ry, 0.052);
          g.add(rivet);
        }
      }
      // Exposed twin copper steam pipes running cleanly along upper bulkhead!
      for (const py of [3.56, 3.68]) {
        const pipe = new THREE.Mesh(new THREE.CylinderGeometry(0.026, 0.026, width - 0.16, 12), copperMat);
        pipe.rotation.z = Math.PI / 2;
        pipe.position.set(0, py, 0.055);
        g.add(pipe);
        for (const cx of [-2.1, -0.7, 0.7, 2.1]) {
          const collar = new THREE.Mesh(new THREE.CylinderGeometry(0.040, 0.040, 0.055, 12), brassMat);
          collar.rotation.z = Math.PI / 2;
          collar.position.set(cx, py, 0.055);
          g.add(collar);
        }
      }
      if (isBack) {
        // Nautical circular pressure gauge & red wheel valve on upper-left back wall!
        const gaugeRim = new THREE.Mesh(new THREE.CylinderGeometry(0.14, 0.14, 0.05, 20), brassMat);
        gaugeRim.rotation.x = Math.PI / 2;
        gaugeRim.position.set(-2.22, 3.44, 0.06);
        const gaugeFace = new THREE.Mesh(
          new THREE.CircleGeometry(0.11, 20),
          new THREE.MeshStandardMaterial({ color: '#f2e8cf', roughness: 0.4 }),
        );
        gaugeFace.position.set(-2.22, 3.44, 0.088);
        const needle = new THREE.Mesh(new THREE.BoxGeometry(0.014, 0.09, 0.008), valveRedMat);
        needle.position.set(-2.20, 3.46, 0.094);
        needle.rotation.z = -0.55;
        const valveWheel = new THREE.Mesh(new THREE.TorusGeometry(0.11, 0.018, 10, 20), valveRedMat);
        valveWheel.position.set(-1.68, 3.56, 0.095);
        const spoke1 = new THREE.Mesh(new THREE.BoxGeometry(0.20, 0.018, 0.016), valveRedMat);
        spoke1.position.set(-1.68, 3.56, 0.095);
        const spoke2 = spoke1.clone(); spoke2.rotation.z = Math.PI / 2;
        g.add(gaugeRim, gaugeFace, needle, valveWheel, spoke1, spoke2);
      }
    } else if (themeKey === 'forest_letter') {
      // Rustic cabin vertical tongue-and-groove timber beadboard
      const slats = 22;
      const step = width / slats;
      for (let i = 0; i < slats; i++) {
        const cx = -width / 2 + step * (i + 0.5);
        const plank = new THREE.Mesh(new THREE.BoxGeometry(step - 0.025, height - 0.18, 0.028), i % 2 === 0 ? midWoodMat : darkWoodMat);
        plank.position.set(cx, 0.16 + (height - 0.18) / 2, 0.024);
        plank.receiveShadow = true;
        g.add(plank);
      }
    } else if (themeKey === 'sunset_amber') {
      // Mediterranean stucco dado with warm terracotta inlaid band & sculpted mini arches
      const terraMat = new THREE.MeshStandardMaterial({ color: '#bd6845', roughness: 0.72 });
      const dadoBand = new THREE.Mesh(new THREE.BoxGeometry(width, 0.09, 0.036), terraMat);
      dadoBand.position.set(0, height - 0.09, 0.022);
      g.add(dadoBand);
      const count = 5;
      const step = width / count;
      for (let i = 0; i < count; i++) {
        const cx = -width / 2 + step * (i + 0.5);
        const archFrame = new THREE.Mesh(new THREE.TorusGeometry(0.28, 0.024, 8, 20, Math.PI), wainscotMainMat);
        archFrame.position.set(cx, 0.54, 0.026);
        const pilL = new THREE.Mesh(new THREE.BoxGeometry(0.036, 0.36, 0.026), wainscotMainMat);
        pilL.position.set(cx - 0.28, 0.36, 0.026);
        const pilR = pilL.clone(); pilR.position.x = cx + 0.28;
        g.add(archFrame, pilL, pilR);
      }
    } else {
      // cream_studio (French paneled wainscoting) & midnight_galaxy (observatory brass-trimmed wainscoting)
      const count = 6;
      const step = width / count;
      for (let i = 0; i < count; i++) {
        const cx = -width / 2 + step * (i + 0.5);
        const pw = step - 0.18;
        const ph = 0.70;
        const cy = 0.62;
        const t = 0.032;
        const frameMat = themeKey === 'midnight_galaxy' ? brassMat : wainscotMainMat;
        const topBar = new THREE.Mesh(new THREE.BoxGeometry(pw, t, 0.025), frameMat);
        topBar.position.set(cx, cy + ph / 2, 0.026);
        const botBar = topBar.clone();
        botBar.position.y = cy - ph / 2;
        const leftBar = new THREE.Mesh(new THREE.BoxGeometry(t, ph, 0.025), frameMat);
        leftBar.position.set(cx - pw / 2, cy, 0.026);
        const rightBar = leftBar.clone();
        rightBar.position.x = cx + pw / 2;
        g.add(topBar, botBar, leftBar, rightBar);
      }
      if (themeKey === 'midnight_galaxy') {
        // Gilded Art-Deco vertical observatory pilasters & brass dado inlay line
        const inlay = new THREE.Mesh(new THREE.BoxGeometry(width, 0.022, 0.072), brassMat);
        inlay.position.set(0, height + 0.032, 0.032);
        g.add(inlay);
        for (const px of [-width / 2 + 0.12, width / 2 - 0.12]) {
          const pilaster = new THREE.Mesh(new THREE.BoxGeometry(0.052, wallH - 0.18, 0.042), brassMat);
          pilaster.position.set(px, wallH / 2, 0.022);
          g.add(pilaster);
        }
      }
    }

    if (isBack) {
      g.position.set(0, 0, -2.9);
    } else {
      g.rotation.y = Math.PI / 2;
      g.position.set(-2.9, 0, 0);
    }
    root.add(g);
  }
  buildWainscot(5.8, 1.04, true);
  buildWainscot(5.8, 1.04, false);

  // ── 6. Exposed Roof Beams & 6 Theme-Distinct Ceiling Fixtures / Ornaments ───
  const beamMat = themeKey === 'deepsea_cabin' ? steelMat
    : (themeKey === 'sakura_loft' ? midWoodMat : darkWoodMat);
  const backBeam = new THREE.Mesh(new RoundedBoxGeometry(5.84, 0.19, 0.2, 2, 0.02), beamMat);
  backBeam.position.set(0, 3.86, -2.76);
  backBeam.castShadow = true;
  root.add(backBeam);

  const leftBeam = new THREE.Mesh(new RoundedBoxGeometry(0.2, 0.19, 5.84, 2, 0.02), beamMat);
  leftBeam.position.set(-2.76, 3.86, 0);
  leftBeam.castShadow = true;
  root.add(leftBeam);

  for (const bx of [-1.75, -0.35, 1.15]) {
    const stub = new THREE.Mesh(new RoundedBoxGeometry(0.14, 0.16, 0.72, 2, 0.015), beamMat);
    stub.position.set(bx, 3.92, -2.52);
    stub.castShadow = true;
    root.add(stub);
  }

  const fairyBulbMat = new THREE.MeshStandardMaterial({
    color: '#fff3d4',
    emissive: new THREE.Color('#ffb552'),
    emissiveIntensity: 2.0,
    roughness: 0.18,
    toneMapped: false,
  });
  const wireMat = new THREE.MeshStandardMaterial({ color: '#3b2b20', roughness: 0.6, metalness: 0.5 });

  const fairyBulbCoords = [];
  const swayLanterns = [];
  let orreryGroup = null;

  function addStringLight(p0, p1, sag, bulbs) {
    const pts = [];
    for (let i = 0; i <= 24; i++) {
      const u = i / 24;
      const p = new THREE.Vector3().lerpVectors(p0, p1, u);
      p.y -= Math.sin(u * Math.PI) * sag;
      pts.push(p);
    }
    const curve = new THREE.CatmullRomCurve3(pts);
    root.add(new THREE.Mesh(new THREE.TubeGeometry(curve, 32, 0.009, 6, false), wireMat));
    for (let i = 1; i < bulbs; i++) {
      const pt = curve.getPoint(i / bulbs);
      const sock = new THREE.Mesh(new THREE.CylinderGeometry(0.016, 0.018, 0.032, 8), brassMat);
      sock.position.set(pt.x, pt.y - 0.018, pt.z);
      root.add(sock);
      const bulb = new THREE.Mesh(new THREE.SphereGeometry(0.036, 12, 10), fairyBulbMat);
      bulb.scale.set(0.88, 1.18, 0.88);
      bulb.position.set(pt.x, pt.y - 0.056, pt.z);
      root.add(bulb);
      fairyBulbCoords.push(pt.x, pt.y - 0.056, pt.z);
    }
  }

  if (themeKey === 'sakura_loft') {
    // 3 Glowing Pleated Japanese Washi Paper Globe Lanterns hanging gracefully from cedar rafters!
    const washiMat = new THREE.MeshStandardMaterial({
      color: '#fff4e8',
      emissive: new THREE.Color('#ffbe78'),
      emissiveIntensity: 1.35,
      roughness: 0.82,
      toneMapped: false,
    });
    const lanternSpecs = [
      { pos: [-2.42, 3.84, -1.75], drop: 0.28, rad: 0.19, ph: 0.0 },
      { pos: [0.95, 3.84, -2.42], drop: 0.26, rad: 0.19, ph: 1.6 },
      { pos: [-2.48, 3.84, 1.32], drop: 0.34, rad: 0.18, ph: 3.1 },
    ];
    for (const ls of lanternSpecs) {
      const piv = new THREE.Group();
      piv.position.set(...ls.pos);
      const cord = new THREE.Mesh(new THREE.CylinderGeometry(0.007, 0.007, ls.drop, 6), wireMat);
      cord.position.y = -ls.drop / 2;
      const capT = new THREE.Mesh(new THREE.CylinderGeometry(ls.rad * 0.44, ls.rad * 0.48, 0.035, 14), darkWoodMat);
      capT.position.y = -ls.drop;
      const globe = new THREE.Mesh(new THREE.SphereGeometry(ls.rad, 20, 14), washiMat);
      globe.scale.set(1.0, 0.84, 1.0);
      globe.position.y = -ls.drop - ls.rad * 0.82;
      const capB = new THREE.Mesh(new THREE.CylinderGeometry(ls.rad * 0.36, ls.rad * 0.32, 0.03, 14), darkWoodMat);
      capB.position.y = -ls.drop - ls.rad * 1.64;
      const tassel = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.022, 0.14, 8), new THREE.MeshStandardMaterial({ color: '#d4687c', roughness: 0.85 }));
      tassel.position.y = -ls.drop - ls.rad * 1.64 - 0.08;
      // Horizontal bamboo ribs around washi lantern
      for (const fy of [-0.36, 0, 0.36]) {
        const rr = Math.sqrt(Math.max(0.1, 1 - fy * fy)) * ls.rad * 1.01;
        const rib = new THREE.Mesh(new THREE.TorusGeometry(rr, 0.005, 6, 20), midWoodMat);
        rib.rotation.x = Math.PI / 2;
        rib.position.y = -ls.drop - ls.rad * 0.82 + fy * ls.rad * 0.84;
        piv.add(rib);
      }
      piv.add(cord, capT, globe, capB, tassel);
      root.add(piv);
      swayLanterns.push({ piv, ph: ls.ph });
      fairyBulbCoords.push(ls.pos[0], ls.pos[1] - ls.drop - ls.rad * 0.82, ls.pos[2]);
    }
  } else if (themeKey === 'deepsea_cabin') {
    // 3 Nautical Brass-Caged Industrial Bulkhead Pendant Lamps!
    const cageSpots = [
      [-1.55, 3.74, -2.56],
      [0.85, 3.74, -2.56],
      [-2.56, 3.74, 1.20],
    ];
    for (const [cx, cy, cz] of cageSpots) {
      const grp = new THREE.Group();
      grp.position.set(cx, cy, cz);
      const stem = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.02, 0.18, 10), brassMat);
      stem.position.y = -0.09;
      const dome = new THREE.Mesh(new THREE.ConeGeometry(0.16, 0.11, 16), steelMat);
      dome.position.y = -0.19;
      const glass = new THREE.Mesh(new THREE.CylinderGeometry(0.085, 0.075, 0.18, 14), fairyBulbMat);
      glass.position.y = -0.32;
      const ring1 = new THREE.Mesh(new THREE.TorusGeometry(0.098, 0.010, 8, 18), brassMat);
      ring1.rotation.x = Math.PI / 2; ring1.position.y = -0.26;
      const ring2 = ring1.clone(); ring2.position.y = -0.38;
      grp.add(stem, dome, glass, ring1, ring2);
      root.add(grp);
      fairyBulbCoords.push(cx, cy - 0.32, cz);
    }
  } else if (themeKey === 'sunset_amber') {
    // Mediterranean Boho Woven Rattan Dome Pendant Lanterns + warm fairy strand
    addStringLight(new THREE.Vector3(-2.68, 3.76, -2.68), new THREE.Vector3(2.45, 3.76, -2.68), 0.34, 12);
    const rattanMat = new THREE.MeshStandardMaterial({ color: '#c48f56', roughness: 0.86, wireframe: false });
    const pendants = [
      { pos: [0.92, 3.84, -2.42], drop: 0.30, ph: 0.4 },
      { pos: [-2.48, 3.84, 1.48], drop: 0.36, ph: 2.1 },
    ];
    for (const pd of pendants) {
      const piv = new THREE.Group();
      piv.position.set(...pd.pos);
      const cord = new THREE.Mesh(new THREE.CylinderGeometry(0.007, 0.007, pd.drop, 6), wireMat);
      cord.position.y = -pd.drop / 2;
      const bell = new THREE.Mesh(new THREE.CylinderGeometry(0.09, 0.24, 0.24, 14, 1, true), rattanMat);
      bell.position.y = -pd.drop - 0.12;
      const core = new THREE.Mesh(new THREE.SphereGeometry(0.072, 12, 10), fairyBulbMat);
      core.position.y = -pd.drop - 0.15;
      for (let k = 0; k < 3; k++) {
        const hoop = new THREE.Mesh(new THREE.TorusGeometry(0.11 + k * 0.06, 0.009, 6, 16), darkWoodMat);
        hoop.rotation.x = Math.PI / 2;
        hoop.position.y = -pd.drop - 0.04 - k * 0.09;
        piv.add(hoop);
      }
      piv.add(cord, bell, core);
      root.add(piv);
      swayLanterns.push({ piv, ph: pd.ph });
      fairyBulbCoords.push(pd.pos[0], pd.pos[1] - pd.drop - 0.15, pd.pos[2]);
    }
  } else {
    // Classic warm fairy string lights for cream_studio, midnight_galaxy, forest_letter
    addStringLight(new THREE.Vector3(-2.68, 3.76, -2.68), new THREE.Vector3(-0.35, 3.76, -2.68), 0.34, 9);
    addStringLight(new THREE.Vector3(-0.35, 3.76, -2.68), new THREE.Vector3(2.45, 3.76, -2.68), 0.36, 10);
    addStringLight(new THREE.Vector3(-2.68, 3.76, -2.68), new THREE.Vector3(-2.68, 3.76, 1.95), 0.38, 11);

    if (themeKey === 'midnight_galaxy') {
      // Suspended Revolving Golden Brass Solar-System Orrery Mobile hanging from the rafters!
      orreryGroup = new THREE.Group();
      orreryGroup.position.set(-1.35, 3.36, -1.65);
      const hanger = new THREE.Mesh(new THREE.CylinderGeometry(0.008, 0.008, 0.56, 8), brassMat);
      hanger.position.y = 0.28;
      const sun = new THREE.Mesh(new THREE.SphereGeometry(0.095, 16, 12), fairyBulbMat);
      const ringA = new THREE.Mesh(new THREE.TorusGeometry(0.28, 0.008, 8, 32), brassMat);
      ringA.rotation.x = Math.PI / 2 + 0.22;
      const planetA = new THREE.Mesh(
        new THREE.SphereGeometry(0.042, 12, 10),
        new THREE.MeshStandardMaterial({ color: '#7ea8ff', roughness: 0.35, metalness: 0.2 }),
      );
      planetA.position.set(0.28, 0, 0);
      ringA.add(planetA);

      const ringB = new THREE.Mesh(new THREE.TorusGeometry(0.46, 0.008, 8, 36), brassMat);
      ringB.rotation.x = Math.PI / 2 - 0.18;
      const saturn = new THREE.Group();
      saturn.position.set(-0.46, 0, 0);
      saturn.add(new THREE.Mesh(
        new THREE.SphereGeometry(0.052, 12, 10),
        new THREE.MeshStandardMaterial({ color: '#f2c77c', roughness: 0.35 }),
      ));
      const satRing = new THREE.Mesh(new THREE.TorusGeometry(0.088, 0.008, 6, 18), brassMat);
      satRing.rotation.x = Math.PI / 2 + 0.4;
      saturn.add(satRing);
      ringB.add(saturn);

      orreryGroup.add(hanger, sun, ringA, ringB);
      orreryGroup.userData = { ringA, ringB };
      root.add(orreryGroup);
      fairyBulbCoords.push(-1.35, 3.36, -1.65);
    }

    if (themeKey === 'forest_letter') {
      // Lush cascading ivy vines draped across the exposed dark roof rafters!
      const ivyMatA = new THREE.MeshStandardMaterial({ color: '#3b6e44', roughness: 0.65 });
      const ivyMatB = new THREE.MeshStandardMaterial({ color: '#4d8753', roughness: 0.62 });
      const vineAnchors = [
        [-2.30, 3.78, -2.68], [-1.35, 3.78, -2.68], [0.25, 3.78, -2.68], [1.65, 3.78, -2.68],
        [-2.68, 3.78, -1.90], [-2.68, 3.78, 0.95], [-2.68, 3.78, 1.95],
      ];
      vineAnchors.forEach(([vx, vy, vz], vi) => {
        const len = 5 + (vi % 3) * 2;
        for (let k = 0; k < len; k++) {
          const lf = new THREE.Mesh(new THREE.DodecahedronGeometry(0.052 - k * 0.003, 0), k % 2 === 0 ? ivyMatA : ivyMatB);
          lf.scale.set(1.2, 0.55, 1.0);
          lf.position.set(
            vx + Math.sin(k * 0.9 + vi) * 0.055,
            vy - 0.08 - k * 0.095,
            vz + Math.cos(k * 0.8 + vi) * 0.055,
          );
          lf.rotation.set(k * 0.5, vi * 0.7, k * 0.3);
          root.add(lf);
        }
      });
    }
  }

  // Single-draw-call dreamy golden bokeh halos around every glowing ceiling bulb/lantern!
  const fairyHaloGeo = new THREE.BufferGeometry();
  fairyHaloGeo.setAttribute('position', new THREE.Float32BufferAttribute(fairyBulbCoords, 3));
  const fairyHaloMat = new THREE.PointsMaterial({
    map: createBokehSpriteTexture('rgba(255,244,212,0.95)', 'rgba(255,182,82,0.38)'),
    color: new THREE.Color('#ffcf78'),
    size: themeKey === 'sakura_loft' || themeKey === 'deepsea_cabin' ? 0.92 : 0.44,
    sizeAttenuation: true,
    transparent: true,
    opacity: 0.56,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });
  root.add(new THREE.Points(fairyHaloGeo, fairyHaloMat));

  // ── 7. Window Assembly (3 Distinct Real Architectural Window Styles) ───────
  const winGroup = new THREE.Group();
  winGroup.position.set(-2.9, 0, winZ);
  root.add(winGroup);

  const rainGlassMat = createRainGlassMaterial();
  const vistaCtrl = createWindowVista(theme.vista);
  const vistaMat = new THREE.MeshBasicMaterial({ map: vistaCtrl.texture });
  const boxInnerMat = new THREE.MeshStandardMaterial({ color: '#1b202b', roughness: 0.85, side: THREE.DoubleSide });
  const curtainMat = new THREE.MeshPhysicalMaterial({
    color: theme.curtainColor,
    emissive: new THREE.Color('#6b9eff'),
    emissiveIntensity: 0.16,
    roughness: 0.90,
    metalness: 0,
    sheen: 0.85,
    sheenRoughness: 0.78,
    sheenColor: new THREE.Color(theme.curtainSheen),
    transparent: true,
    opacity: 0.84,
    side: THREE.DoubleSide,
  });

  const curtains = [];
  let sillY = 1.12;
  let sillZSpan = 0.85;

  function buildCurtain(sideSign, zOffset, width = 0.56, height = 2.62, yCenter = 2.36) {
    const geo = new THREE.PlaneGeometry(width, height, 18, 28);
    const pos = geo.attributes.position;
    const basePos = new Float32Array(pos.array);
    for (let i = 0; i < pos.count; i++) {
      const gx = pos.getX(i);
      const gy = pos.getY(i);
      const t = (height / 2 - gy) / height;
      const pinch = Math.exp(-Math.pow((t - 0.62) / 0.22, 2));
      const nx = gx * (1 - 0.44 * pinch) + sideSign * pinch * 0.14;
      const nz = Math.sin(gx * 26) * (0.048 - 0.015 * pinch);
      pos.setXYZ(i, nx, gy, nz);
      basePos[i * 3] = nx;
      basePos[i * 3 + 1] = gy;
      basePos[i * 3 + 2] = nz;
    }
    geo.computeVertexNormals();
    geo.userData.basePos = basePos;
    geo.userData.curtainH = height;

    const mesh = new THREE.Mesh(geo, curtainMat);
    mesh.rotation.y = Math.PI / 2;
    mesh.position.set(0.11, yCenter, sideSign * zOffset);
    mesh.castShadow = true;
    winGroup.add(mesh);

    const clasp = new THREE.Mesh(new THREE.CylinderGeometry(0.088, 0.092, 0.036, 16), brassMat);
    clasp.scale.set(0.62, 1, 1.35);
    clasp.position.set(0.10, yCenter - 0.34, sideSign * (zOffset + 0.12));
    winGroup.add(clasp);

    curtains.push(mesh);
  }

  if (windowStyle === 'porthole_brass') {
    const R = 0.94;
    const cy = 2.26;
    sillY = 1.15;
    sillZSpan = 0.62;

    // Deep brass cylindrical sleeve through the wall thickness
    const sleeve = new THREE.Mesh(
      new THREE.CylinderGeometry(R + 0.03, R + 0.03, wallT + 0.06, 40, 1, true),
      brassMat,
    );
    sleeve.rotation.z = Math.PI / 2;
    sleeve.position.set(-wallT / 2, cy, 0);
    winGroup.add(sleeve);

    // Heavy stepped brass inner & outer flange rings
    const outerRing = new THREE.Mesh(new THREE.TorusGeometry(R + 0.055, 0.085, 16, 48), brassMat);
    outerRing.rotation.y = Math.PI / 2;
    outerRing.position.set(0.02, cy, 0);
    outerRing.castShadow = true;
    winGroup.add(outerRing);

    const innerRim = new THREE.Mesh(new THREE.TorusGeometry(R - 0.015, 0.032, 12, 48), darkWoodMat);
    innerRim.rotation.y = Math.PI / 2;
    innerRim.position.set(-0.04, cy, 0);
    winGroup.add(innerRim);

    // 12 nautical brass hex rivets + 2 locking dogs
    for (let i = 0; i < 12; i++) {
      const ang = (i / 12) * Math.PI * 2;
      const bolt = new THREE.Mesh(new THREE.CylinderGeometry(0.028, 0.032, 0.055, 6), brassMat);
      bolt.rotation.z = Math.PI / 2;
      bolt.position.set(0.085, cy + Math.sin(ang) * (R + 0.06), Math.cos(ang) * (R + 0.06));
      winGroup.add(bolt);
    }
    for (const s of [-1, 1]) {
      const dog = new THREE.Mesh(new RoundedBoxGeometry(0.08, 0.05, 0.16, 2, 0.01), brassMat);
      dog.position.set(0.09, cy, s * (R + 0.12));
      winGroup.add(dog);
    }

    // Fine brass nautical cross-mullions
    const hBar = new THREE.Mesh(new THREE.BoxGeometry(0.04, 0.036, R * 1.96), brassMat);
    hBar.position.set(-0.14, cy, 0);
    const vBar = new THREE.Mesh(new THREE.BoxGeometry(0.04, R * 1.96, 0.036), brassMat);
    vBar.position.set(-0.14, cy, 0);
    winGroup.add(hBar, vBar);

    // Compact brass-bracket wooden sill ledge below the porthole for sill props
    const ledge = new THREE.Mesh(new RoundedBoxGeometry(0.32, 0.075, 1.56, 3, 0.018), midWoodMat);
    ledge.position.set(0.10, sillY - 0.035, 0);
    ledge.castShadow = true;
    ledge.receiveShadow = true;
    winGroup.add(ledge);
    for (const sz of [-0.52, 0.52]) {
      const br = new THREE.Mesh(new THREE.BoxGeometry(0.22, 0.12, 0.04), brassMat);
      br.position.set(0.08, sillY - 0.11, sz);
      winGroup.add(br);
    }

    // Circular rain glass disc
    const glassMesh = new THREE.Mesh(new THREE.CircleGeometry(R, 40), rainGlassMat);
    glassMesh.rotation.y = Math.PI / 2;
    glassMesh.position.set(-0.18, cy, 0);
    winGroup.add(glassMesh);

    // Recessed vista box behind porthole
    const vistaPlane = new THREE.Mesh(new THREE.PlaneGeometry(2.4, 2.5), vistaMat);
    vistaPlane.rotation.y = Math.PI / 2;
    vistaPlane.position.set(-0.62, cy, 0);
    winGroup.add(vistaPlane);

    const backPlate = new THREE.Mesh(new THREE.BoxGeometry(0.06, 2.56, 2.46), darkWoodMat);
    backPlate.position.set(-0.66, cy, 0);
    const topB = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.06, 2.46), boxInnerMat);
    topB.position.set(-0.5, cy + 1.25, 0);
    const botB = topB.clone(); botB.position.y = cy - 1.25;
    const sB1 = new THREE.Mesh(new THREE.BoxGeometry(0.36, 2.56, 0.06), boxInnerMat);
    sB1.position.set(-0.5, cy, -1.20);
    const sB2 = sB1.clone(); sB2.position.z = 1.20;
    winGroup.add(backPlate, topB, botB, sB1, sB2);
  } else if (windowStyle === 'bay_lattice') {
    const halfW = 1.22;
    const botY = 1.08;
    const topY = 3.36;
    const h = topY - botY;
    const cy = (botY + topY) / 2;
    sillY = botY;
    sillZSpan = 1.02;

    // Deep projecting bay sill (clearance tested against window_desk!)
    const sill = new THREE.Mesh(new RoundedBoxGeometry(0.46, 0.09, halfW * 2 + 0.32, 3, 0.022), midWoodMat);
    sill.position.set(0.06, botY - 0.035, 0);
    sill.castShadow = true;
    sill.receiveShadow = true;
    winGroup.add(sill);

    // Crisp outer wooden box casing & pediment cornice
    const leftJam = new THREE.Mesh(new RoundedBoxGeometry(0.11, h + 0.06, 0.095, 2, 0.015), wainscotMainMat);
    leftJam.position.set(0.015, cy, -halfW - 0.025);
    const rightJam = leftJam.clone();
    rightJam.position.z = halfW + 0.025;
    const header = new THREE.Mesh(new RoundedBoxGeometry(0.14, 0.12, halfW * 2 + 0.28, 2, 0.018), wainscotMainMat);
    header.position.set(0.025, topY + 0.04, 0);
    header.castShadow = true;
    winGroup.add(leftJam, rightJam, header);

    // 3x3 fine timber lattice grid mullions
    for (const mz of [-halfW / 3, halfW / 3]) {
      const m = new THREE.Mesh(new THREE.BoxGeometry(0.055, h, 0.04), midWoodMat);
      m.position.set(-0.14, cy, mz);
      winGroup.add(m);
    }
    for (const frac of [0.33, 0.67]) {
      const m = new THREE.Mesh(new THREE.BoxGeometry(0.055, 0.04, halfW * 2), midWoodMat);
      m.position.set(-0.14, botY + h * frac, 0);
      winGroup.add(m);
    }
    const latch = new THREE.Mesh(new THREE.BoxGeometry(0.032, 0.09, 0.032), brassMat);
    latch.position.set(-0.10, botY + h * 0.33, halfW / 3 + 0.04);
    winGroup.add(latch);

    // Rectangular rain glass
    const glassMesh = new THREE.Mesh(new THREE.PlaneGeometry(halfW * 2, h), rainGlassMat);
    glassMesh.rotation.y = Math.PI / 2;
    glassMesh.position.set(-0.18, cy, 0);
    winGroup.add(glassMesh);

    // Recessed wide vista box
    const vistaPlane = new THREE.Mesh(new THREE.PlaneGeometry(2.86, 2.66), vistaMat);
    vistaPlane.rotation.y = Math.PI / 2;
    vistaPlane.position.set(-0.62, cy, 0);
    winGroup.add(vistaPlane);

    const backPlate = new THREE.Mesh(new THREE.BoxGeometry(0.06, 2.72, 2.92), darkWoodMat);
    backPlate.position.set(-0.66, cy, 0);
    const topB = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.06, 2.92), boxInnerMat);
    topB.position.set(-0.5, cy + 1.33, 0);
    const botB = topB.clone(); botB.position.y = cy - 1.33;
    const sB1 = new THREE.Mesh(new THREE.BoxGeometry(0.36, 2.72, 0.06), boxInnerMat);
    sB1.position.set(-0.5, cy, -1.43);
    const sB2 = sB1.clone(); sB2.position.z = 1.43;
    winGroup.add(backPlate, topB, botB, sB1, sB2);

    // Brass rod + wide-framed sheer curtains
    const rod = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.022, 3.06, 12), brassMat);
    rod.rotation.x = Math.PI / 2;
    rod.position.set(0.11, 3.58, 0);
    winGroup.add(rod);
    for (const rz of [-1.56, 1.56]) {
      const finial = new THREE.Mesh(new THREE.SphereGeometry(0.048, 12, 10), brassMat);
      finial.position.set(0.11, 3.58, rz);
      winGroup.add(finial);
    }
    buildCurtain(-1, 1.30, 0.50, 2.52, 2.31);
    buildCurtain(1, 1.30, 0.50, 2.52, 2.31);
  } else {
    // arched_french (signature masterpiece arch!)
    const halfW = 1.04;
    const botY = 1.12;
    const springY = 2.50;
    sillY = botY;
    sillZSpan = 0.85;

    const sill = new THREE.Mesh(new RoundedBoxGeometry(0.46, 0.09, halfW * 2 + 0.3, 3, 0.022), midWoodMat);
    sill.position.set(0.06, botY - 0.035, 0);
    sill.castShadow = true;
    sill.receiveShadow = true;
    winGroup.add(sill);

    const jamL = new THREE.Mesh(new RoundedBoxGeometry(0.1, springY - botY, 0.09, 2, 0.015), wainscotMainMat);
    jamL.position.set(0.01, (botY + springY) / 2, -halfW - 0.02);
    const jamR = jamL.clone();
    jamR.position.z = halfW + 0.02;
    winGroup.add(jamL, jamR);

    const archPts = [];
    for (let i = 0; i <= 28; i++) {
      const ang = (i / 28) * Math.PI;
      archPts.push(new THREE.Vector3(0.01, springY + Math.sin(ang) * (halfW + 0.02), -Math.cos(ang) * (halfW + 0.02)));
    }
    const archTrim = new THREE.Mesh(
      new THREE.TubeGeometry(new THREE.CatmullRomCurve3(archPts), 32, 0.052, 10, false),
      wainscotMainMat,
    );
    archTrim.castShadow = true;
    winGroup.add(archTrim);

    // Mullions & arched sunburst bars
    const vCenter = new THREE.Mesh(new THREE.BoxGeometry(0.055, springY - botY + halfW, 0.042), midWoodMat);
    vCenter.position.set(-0.15, botY + (springY - botY + halfW) / 2, 0);
    const hSpring = new THREE.Mesh(new THREE.BoxGeometry(0.055, 0.048, halfW * 2), midWoodMat);
    hSpring.position.set(-0.15, springY, 0);
    const hMid = new THREE.Mesh(new THREE.BoxGeometry(0.055, 0.038, halfW * 2), midWoodMat);
    hMid.position.set(-0.15, botY + (springY - botY) * 0.48, 0);
    winGroup.add(vCenter, hSpring, hMid);

    for (const ang of [Math.PI * 0.25, Math.PI * 0.75]) {
      const ray = new THREE.Mesh(new THREE.BoxGeometry(0.04, halfW, 0.03), midWoodMat);
      ray.position.set(-0.15, springY + Math.sin(ang) * halfW * 0.5, -Math.cos(ang) * halfW * 0.5);
      ray.rotation.x = Math.PI / 2 - ang;
      winGroup.add(ray);
    }
    const latch = new THREE.Mesh(new THREE.BoxGeometry(0.03, 0.07, 0.03), brassMat);
    latch.position.set(-0.11, botY + (springY - botY) * 0.48, 0.04);
    winGroup.add(latch);

    // Arched rain glass
    const gShape = new THREE.Shape();
    gShape.moveTo(-halfW, botY);
    gShape.lineTo(halfW, botY);
    gShape.lineTo(halfW, springY);
    gShape.absarc(0, springY, halfW, 0, Math.PI, false);
    gShape.closePath();
    const gGeo = new THREE.ShapeGeometry(gShape, 32);
    const gp = gGeo.attributes.position;
    const gu = gGeo.attributes.uv;
    for (let i = 0; i < gp.count; i++) {
      gu.setXY(i, (gp.getX(i) + halfW) / (halfW * 2), (gp.getY(i) - botY) / (springY + halfW - botY));
    }
    gu.needsUpdate = true;
    const glassMesh = new THREE.Mesh(gGeo, rainGlassMat);
    glassMesh.rotation.y = Math.PI / 2;
    glassMesh.position.set(-0.18, 0, 0);
    winGroup.add(glassMesh);

    const vistaPlane = new THREE.Mesh(new THREE.PlaneGeometry(2.5, 2.86), vistaMat);
    vistaPlane.rotation.y = Math.PI / 2;
    vistaPlane.position.set(-0.62, botY + 1.28, 0);
    winGroup.add(vistaPlane);

    const backPlate = new THREE.Mesh(new THREE.BoxGeometry(0.06, 2.9, 2.54), darkWoodMat);
    backPlate.position.set(-0.66, botY + 1.28, 0);
    const topB = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.06, 2.54), boxInnerMat);
    topB.position.set(-0.5, botY + 2.71, 0);
    const botB = topB.clone(); botB.position.y = botY - 0.14;
    const sB1 = new THREE.Mesh(new THREE.BoxGeometry(0.36, 2.9, 0.06), boxInnerMat);
    sB1.position.set(-0.5, botY + 1.28, -1.25);
    const sB2 = sB1.clone(); sB2.position.z = 1.25;
    winGroup.add(backPlate, topB, botB, sB1, sB2);

    const rod = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.022, 2.78, 12), brassMat);
    rod.rotation.x = Math.PI / 2;
    rod.position.set(0.11, 3.68, 0);
    winGroup.add(rod);
    for (const rz of [-1.42, 1.42]) {
      const finial = new THREE.Mesh(new THREE.SphereGeometry(0.048, 12, 10), brassMat);
      finial.position.set(0.11, 3.68, rz);
      winGroup.add(finial);
    }
    buildCurtain(-1, 1.12);
    buildCurtain(1, 1.12);
  }

  // ── 8. Multi-Layered Volumetric Window God-Rays & Projected Window Light Gobo ──
  const shaftMat = createLightShaftMaterial();
  const shaftGroup = new THREE.Group();
  shaftGroup.position.set(-2.78, windowStyle === 'porthole_brass' ? 2.34 : 2.54, winZ);
  // Tilt the shafts INTO the room (+X) so they land on the window gobo patch on
  // the floor. A negative tilt swings them through the wall and leaves a beam
  // hanging in the air behind the cabin.
  shaftGroup.rotation.z = 0.64;
  root.add(shaftGroup);
  const shaftW = windowStyle === 'bay_lattice' ? 2.25 : (windowStyle === 'porthole_brass' ? 1.56 : 1.88);
  const sh1 = new THREE.Mesh(new THREE.PlaneGeometry(shaftW, 4.35), shaftMat);
  sh1.position.set(0, -2.05, 0);
  sh1.rotation.y = Math.PI / 2;
  const sh2 = new THREE.Mesh(new THREE.PlaneGeometry(shaftW * 0.90, 4.35), shaftMat);
  sh2.position.set(0, -2.05, 0);
  sh2.rotation.y = Math.PI / 2 + 0.46;
  const sh3 = new THREE.Mesh(new THREE.PlaneGeometry(shaftW * 0.88, 4.35), shaftMat);
  sh3.position.set(0, -2.05, 0);
  sh3.rotation.y = Math.PI / 2 - 0.44;
  shaftGroup.add(sh1, sh2, sh3);

  // Projected windowpane light patch resting diagonally across the floor & rug!
  const windowGoboMat = createWindowGoboMaterial(windowStyle);
  const goboW = windowStyle === 'bay_lattice' ? 2.65 : (windowStyle === 'porthole_brass' ? 2.15 : 2.35);
  const goboLen = 3.55;
  const windowGoboMesh = new THREE.Mesh(new THREE.PlaneGeometry(goboW, goboLen), windowGoboMat);
  windowGoboMesh.rotation.order = 'YXZ';
  windowGoboMesh.rotation.x = -Math.PI / 2;
  windowGoboMesh.rotation.y = -Math.PI / 2 + 0.14;
  windowGoboMesh.position.set(-0.62, 0.030, winZ + 0.34);
  root.add(windowGoboMesh);

  // ── 9. Exterior 360° Section Craft (Warm Sconce, Dynamic Number Plate & Flower Box) ──
  const lanternGroup = new THREE.Group();
  lanternGroup.position.set(-3.26, 2.82, 1.55);
  root.add(lanternGroup);
  const arm = new THREE.Mesh(new THREE.BoxGeometry(0.32, 0.035, 0.035), ironMat);
  arm.position.set(-0.16, 0.14, 0);
  const hood = new THREE.Mesh(new THREE.ConeGeometry(0.13, 0.10, 6), ironMat);
  hood.position.set(-0.28, 0.05, 0);
  const lanternGlassMat = new THREE.MeshStandardMaterial({
    color: '#ffe5b0',
    emissive: new THREE.Color('#ffad42'),
    emissiveIntensity: 2.6,
    roughness: 0.2,
    toneMapped: false,
  });
  const lanternBody = new THREE.Mesh(new THREE.CylinderGeometry(0.085, 0.07, 0.18, 6), lanternGlassMat);
  lanternBody.position.set(-0.28, -0.08, 0);
  const lanternBase = new THREE.Mesh(new THREE.CylinderGeometry(0.08, 0.04, 0.05, 6), ironMat);
  lanternBase.position.set(-0.28, -0.19, 0);
  lanternGroup.add(arm, hood, lanternBody, lanternBase);

  const extNumTex = buildExteriorNumberTexture(serialNo, starLit, metal);
  const extPlateRim = new THREE.Mesh(new THREE.CylinderGeometry(0.19, 0.19, 0.035, 24), plaqueBezelMat);
  extPlateRim.rotation.z = Math.PI / 2;
  extPlateRim.scale.set(0.7, 1, 1.15);
  extPlateRim.position.set(-3.255, 2.22, 1.55);
  root.add(extPlateRim);

  const extPlateFaceMat = new THREE.MeshStandardMaterial({
    map: extNumTex,
    roughness: 0.35,
    metalness: 0.55,
  });
  const extPlateFace = new THREE.Mesh(new THREE.CircleGeometry(0.17, 24), extPlateFaceMat);
  extPlateFace.rotation.y = -Math.PI / 2;
  extPlateFace.scale.set(1.15, 0.7, 1);
  extPlateFace.position.set(-3.276, 2.22, 1.55);
  root.add(extPlateFace);

  const flowerBox = new THREE.Mesh(new RoundedBoxGeometry(0.36, 0.24, 1.85, 2, 0.02), midWoodMat);
  flowerBox.position.set(-3.46, 0.76, winZ);
  flowerBox.castShadow = true;
  root.add(flowerBox);

  const leafMat = new THREE.MeshStandardMaterial({ color: '#3b6b45', roughness: 0.65 });
  const bloomMat = new THREE.MeshStandardMaterial({ color: theme.exteriorFlower, roughness: 0.55 });
  for (let i = 0; i < 18; i++) {
    const fz = winZ - 0.78 + (i / 17) * 1.56;
    const bush = new THREE.Mesh(new THREE.DodecahedronGeometry(0.085 + (i % 3) * 0.022, 1), leafMat);
    bush.position.set(-3.52 - (i % 2) * 0.05, 0.90 + (i % 3) * 0.028, fz);
    root.add(bush);
    if (i % 2 === 0) {
      const fl = new THREE.Mesh(new THREE.SphereGeometry(0.036, 8, 8), bloomMat);
      fl.position.set(-3.60, 0.97 + (i % 2) * 0.02, fz + 0.03);
      root.add(fl);
    }
  }

  let plaqueSweepBoost = 0;
  let lastVistaDrawT = -10;
  let lastCurtainT = -10;

  return {
    root,
    sillInfo: { y: sillY, zCenter: winZ, halfSpan: sillZSpan },
    rainGlassMat,
    shaftMat,
    shaftGroup,
    windowGoboMat,
    windowGoboMesh,
    curtainMat,
    fairyHaloMat,
    vistaCtrl,
    fairyBulbMat,
    lanternGlassMat,
    triggerPlaqueSweep() {
      plaqueSweepBoost = 1.0;
    },
    updatePlaque(nextCfg) {
      collectorPlaque.update(nextCfg);
      const lit = !!nextCfg.starLit;
      const oldExt = extPlateFaceMat.map;
      extPlateFaceMat.map = buildExteriorNumberTexture(nextCfg.serialNo, lit, metal);
      extPlateFaceMat.needsUpdate = true;
      oldExt?.dispose();
    },
    animate(t, dt, mood, isDragging = false) {
      rainGlassMat.uniforms.uTime.value = t;
      shaftMat.uniforms.uTime.value = t;
      plaqueSheenMat.uniforms.uTime.value = t;
      if (plaqueSweepBoost > 0) {
        plaqueSweepBoost = Math.max(0, plaqueSweepBoost - dt * 0.9);
      }
      plaqueSheenMat.uniforms.uBoost.value = plaqueSweepBoost;

      // Gentle motion on suspended solar-system orrery & hanging paper/rattan lanterns
      if (orreryGroup) {
        orreryGroup.userData.ringA.rotation.z = t * 0.55;
        orreryGroup.userData.ringB.rotation.z = -t * 0.34;
        orreryGroup.rotation.y = t * 0.18;
      }
      for (const ln of swayLanterns) {
        ln.piv.rotation.z = Math.sin(t * 1.15 + ln.ph) * 0.045;
        ln.piv.rotation.x = Math.cos(t * 0.92 + ln.ph) * 0.025;
      }

      // Throttle CPU curtain sway (20Hz) & skip during active orbit drag for locked 60fps!
      if (!isDragging && (t - lastCurtainT >= 0.05 || t < lastCurtainT)) {
        lastCurtainT = t;
        for (let i = 0; i < curtains.length; i++) {
          const c = curtains[i];
          const pos = c.geometry.attributes.position;
          const base = c.geometry.userData.basePos;
          const h = c.geometry.userData.curtainH || 2.62;
          for (let k = 0; k < pos.count; k++) {
            const frac = (h / 2 - base[k * 3 + 1]) / h;
            const sway = Math.sin(t * 1.45 + frac * 2.8 + i * 1.3) * 0.045 * frac * frac;
            pos.setZ(k, base[k * 3 + 2] + sway);
          }
          pos.needsUpdate = true;
        }
      }
      // Throttle 512x640 vista canvas upload (12Hz) & pause during drag to save PCIe bandwidth!
      if (!isDragging && (t - lastVistaDrawT >= 0.082 || t < lastVistaDrawT)) {
        lastVistaDrawT = t;
        vistaCtrl.redraw(mood, t);
      }
    },
  };
}
