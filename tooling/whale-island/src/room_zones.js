import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import { THEME_PRESETS, ACCENT_PALETTE_PRESETS } from './dna.js';
import {
  createWoodMaterial,
  createKnitMaterial,
  createCalendarTexture,
  createSteamMaterial,
  createSoftGlowMaterial,
  createBokehSpriteTexture,
  createEaselPaintingTexture,
  createCafeChalkboardTexture,
  mulberry32,
} from './materials.js';

function buildMiniFlipCalendar(daysTogether, darkWood, brassMat) {
  const cal = new THREE.Group();
  const calBlock = new THREE.Mesh(new RoundedBoxGeometry(0.24, 0.27, 0.14, 2, 0.012), darkWood);
  calBlock.position.y = 0.135; calBlock.castShadow = true;
  const calPad = new THREE.Mesh(
    new RoundedBoxGeometry(0.20, 0.23, 0.03, 2, 0.004),
    new THREE.MeshStandardMaterial({ color: '#f7f1e5', roughness: 0.85 }),
  );
  calPad.position.set(0, 0.135, 0.065); calPad.rotation.x = -0.14;
  const calFace = new THREE.Mesh(
    new THREE.PlaneGeometry(0.192, 0.222),
    new THREE.MeshStandardMaterial({ map: createCalendarTexture(daysTogether), roughness: 0.72 }),
  );
  calFace.position.set(0, 0.135, 0.082); calFace.rotation.x = -0.14;
  cal.add(calBlock, calPad, calFace);
  for (const rx of [-0.055, 0.055]) {
    const ring = new THREE.Mesh(new THREE.TorusGeometry(0.022, 0.005, 8, 16), brassMat);
    ring.rotation.y = Math.PI / 2;
    ring.position.set(rx, 0.258, 0.05);
    cal.add(ring);
  }
  return cal;
}

function buildBookRow(width, height, colors, seed = 42) {
  const grp = new THREE.Group();
  const rnd = mulberry32(seed);
  let x = -width / 2 + 0.03;
  let i = 0;
  while (x < width / 2 - 0.05) {
    const bw = 0.034 + rnd() * 0.026;
    const bh = height * (0.72 + rnd() * 0.25);
    const bd = 0.17 + rnd() * 0.05;
    const col = colors[i % colors.length];
    const book = new THREE.Mesh(
      new RoundedBoxGeometry(bw, bh, bd, 2, 0.004),
      new THREE.MeshStandardMaterial({ color: col, roughness: 0.76 }),
    );
    book.position.set(x + bw / 2, bh / 2, (rnd() - 0.5) * 0.025);
    book.castShadow = true;
    grp.add(book);
    x += bw + 0.006;
    i++;
  }
  return grp;
}

// ============================================================================
// Zone 2: Hearth & Library Corner (Fireplace with live flames + bookshelves)
// ============================================================================
export function buildHearthLibraryZone(parent, deskSlot, chairSlot, config) {
  const { dna, daysTogether } = config;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;
  const accent = ACCENT_PALETTE_PRESETS[dna.accentPalette] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const isWindowWall = Math.abs(deskSlot.rotY) > 0.2;

  const group = new THREE.Group();
  group.position.set(...deskSlot.pos);
  group.rotation.y = deskSlot.rotY;
  parent.add(group);

  const midWood = createWoodMaterial(dna.theme, { dark: false, roughness: 0.38 });
  const darkWood = createWoodMaterial(dna.theme, { dark: true, roughness: 0.40 });
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.25, metalness: 0.90 });
  const stoneMat = new THREE.MeshStandardMaterial({ color: theme.wainscotMain, roughness: 0.78 });
  const brickMat = new THREE.MeshStandardMaterial({ color: '#5c3127', roughness: 0.88 });
  const sootMat = new THREE.MeshStandardMaterial({ color: '#1b1615', roughness: 0.95 });

  // Central sculpted fireplace surround, firebox & live flames (clickable stoke zone!)
  const fireplaceGroup = new THREE.Group();
  fireplaceGroup.name = 'hearth_fireplace';
  group.add(fireplaceGroup);

  const hearthSlab = new THREE.Mesh(new RoundedBoxGeometry(1.24, 0.075, 0.86, 3, 0.015), stoneMat);
  hearthSlab.position.set(0, 0.038, 0.04); hearthSlab.receiveShadow = true; hearthSlab.castShadow = true;
  fireplaceGroup.add(hearthSlab);

  const mantelH = 1.04;
  const surround = new THREE.Mesh(new RoundedBoxGeometry(1.10, mantelH - 0.07, 0.54, 3, 0.02), stoneMat);
  surround.position.set(0, 0.07 + (mantelH - 0.07) / 2, -0.14);
  surround.castShadow = true; surround.receiveShadow = true;
  fireplaceGroup.add(surround);

  // Dark recessed firebox opening + brick lining
  const fireboxBack = new THREE.Mesh(new THREE.BoxGeometry(0.68, 0.58, 0.08), sootMat);
  fireboxBack.position.set(0, 0.36, 0.11);
  const archTop = new THREE.Mesh(new RoundedBoxGeometry(0.76, 0.08, 0.09, 2, 0.012), brickMat);
  archTop.position.set(0, 0.66, 0.12);
  for (const sx of [-0.36, 0.36]) {
    const jamb = new THREE.Mesh(new THREE.BoxGeometry(0.08, 0.58, 0.09), brickMat);
    jamb.position.set(sx, 0.36, 0.12);
    fireplaceGroup.add(jamb);
  }
  fireplaceGroup.add(fireboxBack, archTop);

  // Stacked birch logs & glowing ember coals inside the firebox
  const logMat = new THREE.MeshStandardMaterial({ color: '#523422', roughness: 0.92 });
  for (const [lx, ly, lz, rz] of [[-0.10, 0.14, 0.19, 0.14], [0.09, 0.14, 0.20, -0.16], [0, 0.21, 0.18, 0.04]]) {
    const log = new THREE.Mesh(new THREE.CylinderGeometry(0.042, 0.046, 0.34, 10), logMat);
    log.rotation.z = Math.PI / 2 + rz;
    log.position.set(lx, ly, lz);
    fireplaceGroup.add(log);
  }
  const emberMat = new THREE.MeshStandardMaterial({
    color: '#ff6e24',
    emissive: new THREE.Color('#ff5a14'),
    emissiveIntensity: 2.2,
    toneMapped: false,
  });
  const emberBed = new THREE.Mesh(new THREE.SphereGeometry(0.18, 12, 8), emberMat);
  emberBed.scale.set(1.3, 0.36, 0.72);
  emberBed.position.set(0, 0.12, 0.21);
  fireplaceGroup.add(emberBed);

  // 3 Layered animated 3D hearth flames + warm halo sprite + hearth floor light pool
  const flameOuterMat = new THREE.MeshBasicMaterial({ color: '#ff7e29', transparent: true, opacity: 0.92, toneMapped: false });
  const flameInnerMat = new THREE.MeshBasicMaterial({ color: '#ffe384', transparent: true, opacity: 0.96, toneMapped: false });
  const flames = [];
  for (const [fx, fy, fz, r, h, mat, ph] of [
    [0, 0.30, 0.22, 0.105, 0.28, flameOuterMat, 0.0],
    [-0.08, 0.26, 0.23, 0.072, 0.21, flameOuterMat, 2.1],
    [0.08, 0.27, 0.22, 0.068, 0.22, flameOuterMat, 4.3],
    [0, 0.26, 0.24, 0.064, 0.19, flameInnerMat, 1.1],
  ]) {
    const f = new THREE.Mesh(new THREE.ConeGeometry(r, h, 10), mat);
    f.position.set(fx, fy, fz);
    fireplaceGroup.add(f);
    flames.push({ mesh: f, baseY: fy, ph });
  }

  const hearthAuraMat = new THREE.SpriteMaterial({
    map: createBokehSpriteTexture('rgba(255,220,148,0.92)', 'rgba(255,112,38,0.42)'),
    color: new THREE.Color('#ff9d42'),
    transparent: true,
    opacity: 0.68,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });
  const hearthAura = new THREE.Sprite(hearthAuraMat);
  hearthAura.position.set(0, 0.34, 0.26);
  hearthAura.scale.set(0.95, 0.85, 1);
  hearthAura.userData.nonInteractive = true;
  group.add(hearthAura);

  const hearthPoolMat = createSoftGlowMaterial('#ff8c38', 0.44);
  const hearthPool = new THREE.Mesh(new THREE.PlaneGeometry(1.85, 1.45), hearthPoolMat);
  hearthPool.rotation.x = -Math.PI / 2;
  hearthPool.position.set(0, 0.024, 0.66);
  hearthPool.userData.nonInteractive = true;
  group.add(hearthPool);

  // Thick carved oak mantelpiece shelf
  const mantelTop = new THREE.Mesh(new RoundedBoxGeometry(1.24, 0.085, 0.62, 3, 0.018), darkWood);
  mantelTop.position.set(0, mantelH + 0.02, -0.12);
  mantelTop.castShadow = true; mantelTop.receiveShadow = true;
  group.add(mantelTop);

  // Mantel keepsakes: flip calendar, brass candlestick, & steaming cocoa mug
  const cal = buildMiniFlipCalendar(daysTogether, darkWood, brassMat);
  cal.position.set(-0.36, mantelH + 0.06, -0.06);
  cal.rotation.y = 0.22;
  group.add(cal);

  const cocoaMug = new THREE.Mesh(
    new THREE.CylinderGeometry(0.065, 0.056, 0.12, 18),
    new THREE.MeshPhysicalMaterial({ color: accent.mugGlaze, roughness: 0.25, clearcoat: 0.6 }),
  );
  cocoaMug.position.set(0.36, mantelH + 0.12, -0.02);
  group.add(cocoaMug);
  const steamMats = [];
  for (let i = 0; i < 2; i++) {
    const sm = createSteamMaterial();
    sm.uniforms.uPhase.value = i * 2.4;
    const sp = new THREE.Mesh(new THREE.PlaneGeometry(0.055, 0.30, 4, 14), sm);
    sp.position.set(0.36, mantelH + 0.33, -0.02);
    sp.rotation.y = i * 1.1;
    group.add(sp);
    steamMats.push(sm);
  }

  // Flanking built-in bookcases (tall full library on solid back wall; waist-high beside window!)
  const bookColors = [...accent.vinylSleeves, '#e6d7bd', '#4f6d63', '#a65446', '#4c5c7a', '#d4a359'];
  const shelfLevels = isWindowWall ? [0.16, 0.56] : [0.16, 0.56, 0.96, 1.36, 1.76];
  const caseH = isWindowWall ? 1.00 : 2.18;

  for (const side of [-1, 1]) {
    const cx = side * 0.84;
    const caseGrp = new THREE.Group();
    caseGrp.position.set(cx, 0, -0.18);
    const back = new THREE.Mesh(new THREE.BoxGeometry(0.46, caseH, 0.03), darkWood);
    back.position.set(0, caseH / 2, -0.18);
    const sideL = new THREE.Mesh(new THREE.BoxGeometry(0.035, caseH, 0.38), midWood);
    sideL.position.set(-0.22, caseH / 2, 0);
    const sideR = sideL.clone(); sideR.position.x = 0.22;
    const cap = new THREE.Mesh(new RoundedBoxGeometry(0.49, 0.045, 0.41, 2, 0.01), darkWood);
    cap.position.set(0, caseH + 0.01, 0);
    caseGrp.add(back, sideL, sideR, cap);

    shelfLevels.forEach((sy, idx) => {
      const sh = new THREE.Mesh(new THREE.BoxGeometry(0.43, 0.028, 0.36), midWood);
      sh.position.set(0, sy, 0);
      sh.receiveShadow = true;
      caseGrp.add(sh);
      const row = buildBookRow(0.39, 0.32, bookColors, 100 + side * 37 + idx * 19);
      row.position.set(0, sy + 0.015, 0.02);
      caseGrp.add(row);
    });
    group.add(caseGrp);
  }

  // Upper brass arched mantel mirror + leaning brass library ladder (solid back wall only!)
  if (!isWindowWall) {
    const mirror = new THREE.Group();
    mirror.position.set(0, mantelH + 0.64, -0.34);
    const mRim = new THREE.Mesh(new THREE.TorusGeometry(0.36, 0.026, 12, 32), brassMat);
    const mGlass = new THREE.Mesh(
      new THREE.CircleGeometry(0.35, 32),
      new THREE.MeshPhysicalMaterial({ color: '#d8cfc0', roughness: 0.14, metalness: 0.65, clearcoat: 1.0 }),
    );
    mirror.add(mRim, mGlass);
    group.add(mirror);

    // Slender leaning brass library ladder on the right bookcase
    const ladder = new THREE.Group();
    ladder.position.set(0.84, 0, 0.14);
    ladder.rotation.x = -0.14;
    for (const rx of [-0.14, 0.14]) {
      const rail = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.012, 2.08, 8), brassMat);
      rail.position.set(rx, 1.04, 0);
      ladder.add(rail);
    }
    for (let r = 0; r < 6; r++) {
      const rung = new THREE.Mesh(new THREE.CylinderGeometry(0.009, 0.009, 0.28, 8), brassMat);
      rung.rotation.z = Math.PI / 2;
      rung.position.set(0, 0.24 + r * 0.32, 0);
      ladder.add(rung);
    }
    group.add(ladder);
  }

  // Braided knit reading pouf in the chairSlot instead of an office chair!
  const pouf = new THREE.Group();
  pouf.position.set(...chairSlot.pos);
  const poufMat = createKnitMaterial(accent.primaryFabric, accent.blanketSheen, [8, 3]);
  const poufMesh = new THREE.Mesh(new THREE.SphereGeometry(0.34, 24, 16), poufMat);
  poufMesh.scale.set(1.05, 0.64, 1.05);
  poufMesh.position.y = 0.21;
  poufMesh.castShadow = true; poufMesh.receiveShadow = true;
  const poufBtn = new THREE.Mesh(new THREE.CylinderGeometry(0.042, 0.042, 0.02, 12), brassMat);
  poufBtn.position.y = 0.425;
  pouf.add(poufMesh, poufBtn);
  parent.add(pouf);

  group.updateMatrixWorld(true);
  const deskLampWorld = new THREE.Vector3(0, 0.44, 0.36).applyMatrix4(group.matrixWorld);
  const monitorWorld = new THREE.Vector3(0, 0.35, 0.42).applyMatrix4(group.matrixWorld);
  const fireboxWorld = new THREE.Vector3(0, 0.30, 0.24).applyMatrix4(group.matrixWorld);

  const STOKE_DURATION = 1.4;
  let stokeTimer = 0;
  let baseEmberInt = 2.6;
  let baseAuraOp = 0.68;
  let basePoolOp = 0.44;

  function getStokeSurge() {
    if (stokeTimer <= 0) return 0;
    const elapsed = STOKE_DURATION - stokeTimer;
    const attack = Math.min(1, elapsed / 0.14);
    const decay = stokeTimer / STOKE_DURATION;
    return Math.sin(attack * Math.PI * 0.5) * decay;
  }

  return {
    zoneStyle: 'hearth_library',
    zoneGroup: group,
    trophySlot: { pos: [0, mantelH + 0.0625, 0.02], rotY: 0 },
    deskBulbMat: emberMat,
    deskLampWorld,
    monitorWorld,
    fireboxWorld,
    stokeFireplace() {
      stokeTimer = STOKE_DURATION;
      return fireboxWorld;
    },
    getStokeSurge,
    hasActiveFx() {
      return stokeTimer > 0;
    },
    applyMood(moodKey) {
      const s = moodKey === 'morning' ? 0.32 : (moodKey === 'sunset' ? 0.85 : 1.0);
      baseEmberInt = 1.2 + 1.4 * s;
      baseAuraOp = 0.68 * s;
      basePoolOp = 0.44 * s;
      const surge = getStokeSurge();
      emberMat.emissiveIntensity = baseEmberInt + surge * 2.8;
      hearthAuraMat.opacity = Math.min(1.0, baseAuraOp + surge * 0.34);
      hearthPoolMat.opacity = Math.min(0.86, basePoolOp + surge * 0.36);
    },
    animate(t, dt = 0.016) {
      if (stokeTimer > 0) stokeTimer = Math.max(0, stokeTimer - dt);
      const surge = getStokeSurge();
      for (const fl of flames) {
        const scY = (0.82 + Math.sin(t * (11.5 + surge * 6.0) + fl.ph) * (0.22 + surge * 0.14) + Math.cos(t * 7.2 + fl.ph) * 0.12) * (1 + surge * 0.55);
        const scX = (0.90 + Math.cos(t * 9.5 + fl.ph) * 0.14) * (1 + surge * 0.25);
        fl.mesh.scale.set(scX, scY, scX);
        fl.mesh.position.y = fl.baseY + (scY - 1) * 0.065;
      }
      emberMat.emissiveIntensity = baseEmberInt + surge * 2.8;
      hearthAuraMat.opacity = Math.min(1.0, baseAuraOp + surge * 0.34);
      hearthPoolMat.opacity = Math.min(0.86, basePoolOp + surge * 0.36);
      const ap = (0.92 + Math.sin(t * 8.4) * 0.10) * (1 + surge * 0.46);
      hearthAura.scale.set(0.95 * ap, 0.85 * ap, 1);
      for (const sm of steamMats) sm.uniforms.uTime.value = t;
    },
  };
}

// ============================================================================
// Zone 3: Pour-Over Coffee & Matcha Tea Bar Counter
// ============================================================================
export function buildTeaCoffeeBarZone(parent, deskSlot, chairSlot, config) {
  const { dna, serialNo, handle, daysTogether, starLit } = config;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;
  const accent = ACCENT_PALETTE_PRESETS[dna.accentPalette] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const isWindowWall = Math.abs(deskSlot.rotY) > 0.2;

  const group = new THREE.Group();
  group.position.set(...deskSlot.pos);
  group.rotation.y = deskSlot.rotY;
  parent.add(group);

  const midWood = createWoodMaterial(dna.theme, { dark: false, roughness: 0.36 });
  const darkWood = createWoodMaterial(dna.theme, { dark: true, roughness: 0.38 });
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.22, metalness: 0.92 });
  const ceramicMat = new THREE.MeshPhysicalMaterial({ color: accent.mugGlaze, roughness: 0.24, clearcoat: 0.65 });
  const glassMat = new THREE.MeshPhysicalMaterial({
    color: '#f2f8ff', roughness: 0.08, clearcoat: 1.0, transparent: true, opacity: 0.44, depthWrite: false,
  });

  // Craftsman slatted timber bar counter (h = 0.92)
  const barH = 0.92;
  const body = new THREE.Mesh(new RoundedBoxGeometry(2.02, barH - 0.07, 0.78, 3, 0.015), darkWood);
  body.position.set(0, (barH - 0.07) / 2, -0.02);
  body.castShadow = true; body.receiveShadow = true;
  group.add(body);

  // Decorative vertical oak slats along the front apron
  for (let i = -11; i <= 11; i++) {
    const slat = new THREE.Mesh(new THREE.BoxGeometry(0.048, barH - 0.14, 0.024), midWood);
    slat.position.set(i * 0.084, (barH - 0.07) / 2, 0.38);
    group.add(slat);
  }
  const top = new THREE.Mesh(new RoundedBoxGeometry(2.14, 0.072, 0.92, 4, 0.018), midWood);
  top.position.set(0, barH - 0.036, 0.0);
  top.castShadow = true; top.receiveShadow = true;
  group.add(top);

  // Subtle warm under-counter glow strip
  const underLedMat = new THREE.MeshStandardMaterial({
    color: '#fff2cc', emissive: new THREE.Color('#ffad48'), emissiveIntensity: 1.8, toneMapped: false,
  });
  const underLed = new THREE.Mesh(new THREE.BoxGeometry(1.88, 0.018, 0.02), underLedMat);
  underLed.position.set(0, barH - 0.082, 0.40);
  group.add(underLed);

  // Brass gooseneck pour-over kettle + rising steam
  const kettle = new THREE.Group();
  kettle.position.set(-0.62, barH, 0.02);
  const kBody = new THREE.Mesh(new THREE.CylinderGeometry(0.078, 0.105, 0.16, 20), brassMat);
  kBody.position.y = 0.08; kBody.castShadow = true;
  const kLid = new THREE.Mesh(new THREE.CylinderGeometry(0.072, 0.078, 0.022, 18), brassMat);
  kLid.position.y = 0.168;
  const kKnob = new THREE.Mesh(new THREE.SphereGeometry(0.022, 10, 8), darkWood);
  kKnob.position.y = 0.19;
  const spoutCurve = new THREE.CatmullRomCurve3([
    new THREE.Vector3(0.08, 0.04, 0),
    new THREE.Vector3(0.15, 0.08, 0),
    new THREE.Vector3(0.18, 0.17, 0),
    new THREE.Vector3(0.22, 0.18, 0),
  ]);
  const spout = new THREE.Mesh(new THREE.TubeGeometry(spoutCurve, 14, 0.011, 8, false), brassMat);
  const kHandle = new THREE.Mesh(new THREE.TorusGeometry(0.062, 0.011, 8, 16, Math.PI), darkWood);
  kHandle.rotation.z = Math.PI / 2; kHandle.position.set(-0.095, 0.09, 0);
  kettle.add(kBody, kLid, kKnob, spout, kHandle);
  group.add(kettle);

  const steamMats = [];
  for (let i = 0; i < 3; i++) {
    const sm = createSteamMaterial();
    sm.uniforms.uPhase.value = i * 2.0;
    const sp = new THREE.Mesh(new THREE.PlaneGeometry(0.058, 0.34, 4, 16), sm);
    sp.position.set(-0.42 + i * 0.012, barH + 0.34, 0.02);
    sp.rotation.y = i * 0.9;
    group.add(sp);
    steamMats.push(sm);
  }

  // Wooden pour-over V60 dripper stand + glass carafe filled with amber coffee
  const drip = new THREE.Group();
  drip.position.set(-0.24, barH, 0.02);
  const dBase = new THREE.Mesh(new RoundedBoxGeometry(0.24, 0.022, 0.18, 2, 0.005), darkWood);
  dBase.position.y = 0.011;
  const dPost = new THREE.Mesh(new THREE.CylinderGeometry(0.014, 0.014, 0.26, 10), brassMat);
  dPost.position.set(-0.08, 0.14, -0.04);
  const dRing = new THREE.Mesh(new THREE.TorusGeometry(0.062, 0.009, 8, 20), brassMat);
  dRing.rotation.x = Math.PI / 2; dRing.position.set(0.02, 0.22, 0);
  const cone = new THREE.Mesh(new THREE.ConeGeometry(0.072, 0.10, 18, 1, true), ceramicMat);
  cone.rotation.x = Math.PI; cone.position.set(0.02, 0.25, 0);
  const carafe = new THREE.Mesh(new THREE.CylinderGeometry(0.052, 0.072, 0.13, 18), glassMat);
  carafe.position.set(0.02, 0.085, 0);
  const coffee = new THREE.Mesh(
    new THREE.CylinderGeometry(0.058, 0.068, 0.065, 16),
    new THREE.MeshStandardMaterial({ color: '#3b1c0e', roughness: 0.22 }),
  );
  coffee.position.set(0.02, 0.055, 0);
  drip.add(dBase, dPost, dRing, cone, carafe, coffee);
  group.add(drip);

  // Japanese Ceramic Matcha Bowl (chawan) + Bamboo Whisk (chasen) on wood tray
  const teaTray = new THREE.Group();
  teaTray.position.set(0.20, barH, 0.08);
  const tray = new THREE.Mesh(new RoundedBoxGeometry(0.44, 0.02, 0.30, 2, 0.005), darkWood);
  tray.position.y = 0.01;
  const bowl = new THREE.Mesh(
    new THREE.CylinderGeometry(0.088, 0.058, 0.092, 20),
    new THREE.MeshPhysicalMaterial({ color: '#2b3430', roughness: 0.52, clearcoat: 0.35 }),
  );
  bowl.position.set(-0.08, 0.066, 0); bowl.castShadow = true;
  const matcha = new THREE.Mesh(
    new THREE.CircleGeometry(0.078, 18),
    new THREE.MeshStandardMaterial({ color: '#5d994e', roughness: 0.65 }),
  );
  matcha.rotation.x = -Math.PI / 2; matcha.position.set(-0.08, 0.102, 0);
  const whisk = new THREE.Mesh(
    new THREE.CylinderGeometry(0.026, 0.014, 0.095, 12),
    new THREE.MeshStandardMaterial({ color: '#d8ba7c', roughness: 0.78 }),
  );
  whisk.position.set(0.11, 0.065, -0.02);
  teaTray.add(tray, bowl, matcha, whisk);
  group.add(teaTray);

  // Two-tier bakery pastry stand with wagashi mochi & croissants
  const stand = new THREE.Group();
  stand.position.set(0.72, barH, -0.02);
  const sPost = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.016, 0.26, 10), brassMat);
  sPost.position.y = 0.13;
  const tier1 = new THREE.Mesh(new THREE.CylinderGeometry(0.15, 0.13, 0.016, 20), ceramicMat);
  tier1.position.y = 0.08;
  const tier2 = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.095, 0.014, 20), ceramicMat);
  tier2.position.y = 0.21;
  stand.add(sPost, tier1, tier2);
  const sweetCols = ['#f4b5c4', '#a8d4a2', '#f0c478', '#f7ecd8'];
  for (let i = 0; i < 4; i++) {
    const ang = (i / 4) * Math.PI * 2;
    const mochi = new THREE.Mesh(
      new THREE.SphereGeometry(0.032, 12, 10),
      new THREE.MeshStandardMaterial({ color: sweetCols[i], roughness: 0.78 }),
    );
    mochi.scale.set(1.1, 0.72, 1.1);
    mochi.position.set(Math.cos(ang) * 0.072, 0.105, Math.sin(ang) * 0.072);
    stand.add(mochi);
  }
  const topCrois = new THREE.Mesh(
    new THREE.TorusGeometry(0.038, 0.018, 8, 16, Math.PI * 1.2),
    new THREE.MeshStandardMaterial({ color: '#cf8b46', roughness: 0.72 }),
  );
  topCrois.rotation.x = Math.PI / 2; topCrois.position.set(0, 0.235, 0);
  stand.add(topCrois);
  group.add(stand);

  // Wooden flip calendar on left corner
  const cal = buildMiniFlipCalendar(daysTogether, darkWood, brassMat);
  cal.position.set(-0.88, barH, -0.22);
  cal.rotation.y = 0.35;
  group.add(cal);

  // Warm café counter lamp & hanging chalkboard menu (chalkboard on solid back wall only!)
  const barPoolMat = createSoftGlowMaterial('#ffb24c', 0.34);
  const barPool = new THREE.Mesh(new THREE.PlaneGeometry(1.75, 0.85), barPoolMat);
  barPool.rotation.x = -Math.PI / 2;
  barPool.position.set(0, barH + 0.012, 0.04);
  group.add(barPool);

  if (!isWindowWall) {
    const board = new THREE.Group();
    board.position.set(0, barH + 0.78, -0.44);
    const bFrame = new THREE.Mesh(new RoundedBoxGeometry(1.26, 0.68, 0.045, 2, 0.01), darkWood);
    bFrame.castShadow = true;
    const bFace = new THREE.Mesh(
      new THREE.PlaneGeometry(1.18, 0.60),
      new THREE.MeshStandardMaterial({
        map: createCafeChalkboardTexture(serialNo, handle, starLit),
        roughness: 0.78,
      }),
    );
    bFace.position.z = 0.025;
    board.add(bFrame, bFace);
    group.add(board);
  }

  // Craftsman wooden café barstool in chairSlot
  const stool = new THREE.Group();
  stool.position.set(...chairSlot.pos);
  const seat = new THREE.Mesh(new THREE.CylinderGeometry(0.22, 0.21, 0.048, 22), midWood);
  seat.position.y = 0.56; seat.castShadow = true;
  stool.add(seat);
  for (let i = 0; i < 4; i++) {
    const a = (i / 4) * Math.PI * 2 + 0.4;
    const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.018, 0.013, 0.56, 8), darkWood);
    leg.position.set(Math.cos(a) * 0.14, 0.28, Math.sin(a) * 0.14);
    leg.rotation.z = -Math.cos(a) * 0.10;
    leg.rotation.x = Math.sin(a) * 0.10;
    leg.castShadow = true;
    stool.add(leg);
  }
  const footRing = new THREE.Mesh(new THREE.TorusGeometry(0.155, 0.010, 8, 22), brassMat);
  footRing.rotation.x = Math.PI / 2; footRing.position.y = 0.20;
  stool.add(footRing);
  parent.add(stool);

  group.updateMatrixWorld(true);
  const deskLampWorld = new THREE.Vector3(0, barH + 0.52, 0.12).applyMatrix4(group.matrixWorld);
  const monitorWorld = new THREE.Vector3(0, barH + 0.32, 0.26).applyMatrix4(group.matrixWorld);

  return {
    zoneStyle: 'tea_coffee_bar',
    zoneGroup: group,
    trophySlot: { pos: [0.90, barH, 0.28], rotY: -0.28 },
    deskBulbMat: underLedMat,
    deskLampWorld,
    monitorWorld,
    applyMood(moodKey) {
      const s = moodKey === 'morning' ? 0.16 : (moodKey === 'sunset' ? 0.78 : 1.0);
      underLedMat.emissiveIntensity = 0.4 + 1.8 * s;
      barPoolMat.opacity = 0.34 * s;
    },
    animate(t) {
      for (const sm of steamMats) sm.uniforms.uTime.value = t;
    },
  };
}

// ============================================================================
// Zone 4: Artist Easel & Lo-Fi Music Atelier Corner
// ============================================================================
export function buildAtelierMusicZone(parent, deskSlot, chairSlot, config) {
  const { dna, daysTogether } = config;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;
  const accent = ACCENT_PALETTE_PRESETS[dna.accentPalette] || ACCENT_PALETTE_PRESETS.terracotta_oat;

  const group = new THREE.Group();
  group.position.set(...deskSlot.pos);
  group.rotation.y = deskSlot.rotY;
  parent.add(group);

  const midWood = createWoodMaterial(dna.theme, { dark: false, roughness: 0.38 });
  const darkWood = createWoodMaterial(dna.theme, { dark: true, roughness: 0.40 });
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.24, metalness: 0.90 });

  // Left half: Sculpted Wooden Tripod Painter's Easel + Framed Theme Oil Painting!
  const easel = new THREE.Group();
  easel.position.set(-0.66, 0, 0.04);
  easel.rotation.y = 0.28;
  group.add(easel);

  for (const [lx, rz] of [[-0.20, -0.14], [0.20, 0.14]]) {
    const leg = new THREE.Mesh(new THREE.BoxGeometry(0.036, 1.46, 0.036), midWood);
    leg.position.set(lx, 0.71, 0.08);
    leg.rotation.z = rz;
    leg.rotation.x = -0.10;
    leg.castShadow = true;
    easel.add(leg);
  }
  const backLeg = new THREE.Mesh(new THREE.BoxGeometry(0.036, 1.42, 0.036), darkWood);
  backLeg.position.set(0, 0.68, -0.22);
  backLeg.rotation.x = 0.30;
  easel.add(backLeg);

  const ledge = new THREE.Mesh(new RoundedBoxGeometry(0.68, 0.04, 0.09, 2, 0.008), darkWood);
  ledge.position.set(0, 0.62, 0.13);
  easel.add(ledge);

  // Framed oil canvas resting on the easel
  const canvasHolder = new THREE.Group();
  canvasHolder.position.set(0, 0.96, 0.09);
  canvasHolder.rotation.x = -0.10;
  const cFrame = new THREE.Mesh(new RoundedBoxGeometry(0.58, 0.68, 0.035, 2, 0.008), brassMat);
  cFrame.castShadow = true;
  const cPaint = new THREE.Mesh(
    new THREE.PlaneGeometry(0.52, 0.62),
    new THREE.MeshStandardMaterial({ map: createEaselPaintingTexture(dna.theme), roughness: 0.56 }),
  );
  cPaint.position.z = 0.02;
  canvasHolder.add(cFrame, cPaint);
  easel.add(canvasHolder);

  // Artist paint palette & brush jar resting on the easel ledge
  const pal = new THREE.Mesh(new THREE.CylinderGeometry(0.10, 0.10, 0.012, 16), midWood);
  pal.scale.set(1.25, 1, 0.85);
  pal.position.set(-0.20, 0.65, 0.14);
  easel.add(pal);
  const paintCols = ['#e05a54', '#f2bd4e', '#4c86e8', '#52a373', '#fff6e8'];
  paintCols.forEach((col, i) => {
    const dot = new THREE.Mesh(
      new THREE.SphereGeometry(0.015, 8, 6),
      new THREE.MeshStandardMaterial({ color: col, roughness: 0.35 }),
    );
    dot.scale.set(1, 0.4, 1);
    dot.position.set(-0.25 + i * 0.028, 0.66, 0.13 + (i % 2) * 0.025);
    easel.add(dot);
  });

  // Right half: Mid-century Wooden Studio Upright Electric Piano + Sheet Music + Warm Lamp!
  const piano = new THREE.Group();
  piano.position.set(0.36, 0, -0.06);
  group.add(piano);

  const pBody = new THREE.Mesh(new RoundedBoxGeometry(1.12, 0.20, 0.48, 3, 0.016), darkWood);
  pBody.position.set(0, 0.78, 0);
  pBody.castShadow = true; pBody.receiveShadow = true;
  piano.add(pBody);

  // 4 Tapered mid-century legs with brass ferrules
  for (const [lx, lz] of [[-0.48, -0.17], [0.48, -0.17], [-0.48, 0.17], [0.48, 0.17]]) {
    const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.024, 0.016, 0.70, 10), midWood);
    leg.position.set(lx, 0.35, lz);
    leg.castShadow = true;
    const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.018, 0.016, 0.08, 10), brassMat);
    cap.position.set(lx, 0.04, lz);
    piano.add(leg, cap);
  }

  // White & black piano keys
  const whiteMat = new THREE.MeshStandardMaterial({ color: '#faf6ec', roughness: 0.28 });
  const blackMat = new THREE.MeshStandardMaterial({ color: '#1b1d24', roughness: 0.35 });
  const keyBed = new THREE.Mesh(new THREE.BoxGeometry(0.96, 0.032, 0.17), whiteMat);
  keyBed.position.set(0, 0.80, 0.16);
  piano.add(keyBed);
  for (let k = 0; k < 12; k++) {
    if (k % 7 === 2 || k % 7 === 6) continue;
    const bk = new THREE.Mesh(new THREE.BoxGeometry(0.036, 0.028, 0.105), blackMat);
    bk.position.set(-0.42 + k * 0.076, 0.825, 0.12);
    piano.add(bk);
  }

  // Sheet music stand + pages + brass studio clip lamp
  const musicPage = new THREE.Mesh(
    new RoundedBoxGeometry(0.42, 0.28, 0.012, 2, 0.003),
    new THREE.MeshStandardMaterial({ color: '#f7f0e2', roughness: 0.86 }),
  );
  musicPage.position.set(-0.08, 1.01, -0.10);
  musicPage.rotation.x = -0.22;
  piano.add(musicPage);

  const lampStem = new THREE.Mesh(new THREE.CylinderGeometry(0.010, 0.012, 0.34, 8), brassMat);
  lampStem.position.set(0.42, 1.04, -0.12);
  const lampHood = new THREE.Mesh(new THREE.CylinderGeometry(0.032, 0.032, 0.22, 12), brassMat);
  lampHood.rotation.z = Math.PI / 2;
  lampHood.position.set(0.34, 1.21, -0.06);
  const studioBulbMat = new THREE.MeshStandardMaterial({
    color: '#fff4d4', emissive: new THREE.Color('#ffba58'), emissiveIntensity: 2.0, toneMapped: false,
  });
  const bulbStrip = new THREE.Mesh(new THREE.BoxGeometry(0.18, 0.016, 0.022), studioBulbMat);
  bulbStrip.position.set(0.34, 1.185, -0.06);
  piano.add(lampStem, lampHood, bulbStrip);

  const cal = buildMiniFlipCalendar(daysTogether, darkWood, brassMat);
  cal.position.set(-0.44, 0.88, -0.12);
  cal.rotation.y = 0.28;
  piano.add(cal);

  // Acoustic guitar resting beside the piano on right edge
  const guitar = new THREE.Group();
  guitar.position.set(0.96, 0.02, -0.04);
  guitar.rotation.set(-0.18, -0.45, 0.06);
  const gWood = new THREE.MeshPhysicalMaterial({ color: '#cf8e52', roughness: 0.34, clearcoat: 0.55 });
  const gLower = new THREE.Mesh(new THREE.CylinderGeometry(0.15, 0.15, 0.08, 18), gWood);
  gLower.rotation.x = Math.PI / 2; gLower.position.y = 0.20;
  const gUpper = new THREE.Mesh(new THREE.CylinderGeometry(0.115, 0.115, 0.08, 16), gWood);
  gUpper.rotation.x = Math.PI / 2; gUpper.position.y = 0.38;
  const gHole = new THREE.Mesh(new THREE.CircleGeometry(0.042, 14), blackMat);
  gHole.position.set(0, 0.30, 0.043);
  const gNeck = new THREE.Mesh(new THREE.BoxGeometry(0.044, 0.42, 0.026), darkWood);
  gNeck.position.set(0, 0.66, 0.01);
  guitar.add(gLower, gUpper, gHole, gNeck);
  group.add(guitar);

  const studioPoolMat = createSoftGlowMaterial('#ffba5c', 0.32);
  const studioPool = new THREE.Mesh(new THREE.PlaneGeometry(1.25, 0.72), studioPoolMat);
  studioPool.rotation.x = -Math.PI / 2;
  studioPool.position.set(0.32, 0.895, 0.02);
  group.add(studioPool);

  // Round swivel wooden artist/piano stool in chairSlot
  const stool = new THREE.Group();
  stool.position.set(...chairSlot.pos);
  const cushion = new THREE.Mesh(
    new THREE.CylinderGeometry(0.21, 0.20, 0.065, 22),
    new THREE.MeshPhysicalMaterial({ color: accent.secondaryFabric, roughness: 0.85, sheen: 0.55 }),
  );
  cushion.position.y = 0.50; cushion.castShadow = true;
  const screw = new THREE.Mesh(new THREE.CylinderGeometry(0.024, 0.024, 0.26, 12), brassMat);
  screw.position.y = 0.34;
  stool.add(cushion, screw);
  for (let i = 0; i < 3; i++) {
    const a = (i / 3) * Math.PI * 2;
    const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.014, 0.36, 8), darkWood);
    leg.position.set(Math.cos(a) * 0.13, 0.16, Math.sin(a) * 0.13);
    leg.rotation.z = -Math.cos(a) * 0.45;
    leg.rotation.x = Math.sin(a) * 0.45;
    stool.add(leg);
  }
  parent.add(stool);

  group.updateMatrixWorld(true);
  const deskLampWorld = new THREE.Vector3(0.68, 1.24, -0.02).applyMatrix4(group.matrixWorld);
  const monitorWorld = new THREE.Vector3(-0.35, 1.05, 0.24).applyMatrix4(group.matrixWorld);

  return {
    zoneStyle: 'atelier_music',
    zoneGroup: group,
    trophySlot: { pos: [0.62, 0.88, -0.14], rotY: -0.18 },
    deskBulbMat: studioBulbMat,
    deskLampWorld,
    monitorWorld,
    applyMood(moodKey) {
      const s = moodKey === 'morning' ? 0.16 : (moodKey === 'sunset' ? 0.78 : 1.0);
      studioBulbMat.emissiveIntensity = 0.35 + 1.85 * s;
      studioPoolMat.opacity = 0.32 * s;
    },
    animate() {
      // Static artisan studio craft
    },
  };
}
