import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import { THEME_PRESETS, ACCENT_PALETTE_PRESETS } from './dna.js';
import {
  createKnitMaterial,
  createWoodMaterial,
  createRugMaterialByStyle,
  createSoftGlowMaterial,
  createBokehSpriteTexture,
  makeCanvas,
  makeTex,
} from './materials.js';

// ============================================================================
// 1. 4 Distinct Floor Rug Shapes (striped_woven / round_braided / cloud_plush / persian_vintage)
// ============================================================================
export function buildThemedRug(parent, whaleZone, rugStyle, accentKey) {
  const rugGroup = new THREE.Group();
  rugGroup.position.set(...whaleZone.rugPos);
  parent.add(rugGroup);

  const [rw, rd] = whaleZone.rugSize;
  const rugMat = createRugMaterialByStyle(rugStyle, accentKey);

  if (rugStyle === 'round_braided') {
    const rad = Math.min(rw, rd) * 0.56;
    const disc = new THREE.Mesh(new THREE.CylinderGeometry(rad, rad * 1.02, 0.028, 40), rugMat);
    disc.receiveShadow = true;
    rugGroup.add(disc);
    const rim = new THREE.Mesh(new THREE.TorusGeometry(rad, 0.018, 8, 40), rugMat);
    rim.rotation.x = Math.PI / 2;
    rugGroup.add(rim);
    return rugGroup;
  }

  if (rugStyle === 'cloud_plush') {
    // Organic scalloped 6-lobe cloud silhouette rug!
    const sh = new THREE.Shape();
    const lobes = [
      [0.0, 0.58, 0.56], [0.68, 0.38, 0.50], [0.92, -0.14, 0.48],
      [0.42, -0.58, 0.52], [-0.42, -0.56, 0.52], [-0.90, -0.08, 0.48], [-0.62, 0.42, 0.48],
    ];
    // Smooth closed organic spline tracing the outer cloud lobes
    const pts = [];
    for (let i = 0; i < 48; i++) {
      const a = (i / 48) * Math.PI * 2;
      const sc = 1.0 + 0.14 * Math.cos(a * 6) + 0.06 * Math.sin(a * 3);
      pts.push(new THREE.Vector2(Math.cos(a) * rw * 0.47 * sc, Math.sin(a) * rd * 0.48 * sc));
    }
    sh.moveTo(pts[0].x, pts[0].y);
    for (let i = 1; i < pts.length; i++) sh.lineTo(pts[i].x, pts[i].y);
    sh.closePath();
    const geo = new THREE.ExtrudeGeometry(sh, { depth: 0.022, bevelEnabled: true, bevelThickness: 0.012, bevelSize: 0.025, bevelSegments: 2 });
    geo.rotateX(-Math.PI / 2);
    const pos = geo.attributes.position;
    const uv = geo.attributes.uv;
    for (let i = 0; i < pos.count; i++) {
      uv.setXY(i, pos.getX(i) / rw + 0.5, pos.getZ(i) / rd + 0.5);
    }
    uv.needsUpdate = true;
    const cloudRug = new THREE.Mesh(geo, rugMat);
    cloudRug.receiveShadow = true;
    rugGroup.add(cloudRug);
    void lobes;
    return rugGroup;
  }

  // striped_woven & persian_vintage: rectangular heirloom rug + cream fringes
  const rugMesh = new THREE.Mesh(new RoundedBoxGeometry(rw, 0.024, rd, 2, 0.01), rugMat);
  rugMesh.receiveShadow = true;
  rugGroup.add(rugMesh);
  const fringeMat = new THREE.MeshStandardMaterial({ color: '#e6dcc9', roughness: 0.94 });
  for (const side of [-1, 1]) {
    for (let i = 0; i < 16; i++) {
      const fz = -(rd * 0.45) + (i / 15) * (rd * 0.90);
      const fr = new THREE.Mesh(new THREE.CylinderGeometry(0.008, 0.006, 0.12, 6), fringeMat);
      fr.rotation.z = Math.PI / 2;
      fr.position.set(side * (rw / 2 + 0.06), 0.005, fz);
      rugGroup.add(fr);
    }
  }
  return rugGroup;
}

// ============================================================================
// 2. 4 Distinct Whale Beds & 4 Distinct Night Lamps
// ============================================================================
export function buildWhaleBedAndNightLamp(parent, whaleZone, kayKitPillows, themeKey, accentKey, bedStyle, lampStyle) {
  const accent = ACCENT_PALETTE_PRESETS[accentKey] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.25, metalness: 0.90 });

  const nestGroup = new THREE.Group();
  nestGroup.position.set(...whaleZone.nestPos);
  parent.add(nestGroup);

  const knitMat = createKnitMaterial(accent.nestYarn, '#fff8ed', [10, 2]);
  const innerMat = new THREE.MeshPhysicalMaterial({
    color: '#f5efe6', roughness: 0.95, sheen: 0.85, sheenColor: new THREE.Color('#fff5e6'),
  });

  if (bedStyle === 'cloud_cushion') {
    // Fluffy multi-puff marshmallow cloud plush bolster bed!
    const cloudMat = new THREE.MeshPhysicalMaterial({
      color: '#f9f5ee', roughness: 0.94, sheen: 0.95, sheenRoughness: 0.72, sheenColor: new THREE.Color('#fff9f0'),
    });
    const base = new THREE.Mesh(new THREE.CylinderGeometry(0.68, 0.72, 0.16, 32), cloudMat);
    base.position.y = 0.08; base.receiveShadow = true; base.castShadow = true;
    nestGroup.add(base);
    for (let i = 0; i < 10; i++) {
      const a = (i / 10) * Math.PI * 2;
      const puff = new THREE.Mesh(new THREE.SphereGeometry(0.24 + (i % 2) * 0.035, 16, 12), cloudMat);
      puff.scale.set(1.15, 0.78, 1.15);
      puff.position.set(Math.cos(a) * 0.62, 0.15, Math.sin(a) * 0.56);
      puff.castShadow = true; puff.receiveShadow = true;
      nestGroup.add(puff);
    }
  } else if (bedStyle === 'rattan_basket') {
    // Hand-woven warm rattan wicker pet basket with plaid flannel mini blanket!
    const rattanMat = createKnitMaterial('#b88954', '#f2d4a8', [14, 3]);
    const rimWood = createWoodMaterial(themeKey, { dark: false, roughness: 0.52 });
    const basketPts = [
      new THREE.Vector2(0.54, 0.0), new THREE.Vector2(0.68, 0.06),
      new THREE.Vector2(0.74, 0.24), new THREE.Vector2(0.76, 0.31), new THREE.Vector2(0.68, 0.31),
      new THREE.Vector2(0.64, 0.10),
    ];
    const basket = new THREE.Mesh(new THREE.LatheGeometry(basketPts, 32), rattanMat);
    basket.castShadow = true; basket.receiveShadow = true;
    const braidRim = new THREE.Mesh(new THREE.TorusGeometry(0.72, 0.042, 10, 32), rimWood);
    braidRim.rotation.x = Math.PI / 2; braidRim.position.y = 0.30;
    const cushion = new THREE.Mesh(new THREE.CylinderGeometry(0.63, 0.60, 0.14, 24), innerMat);
    cushion.position.y = 0.10; cushion.receiveShadow = true;
    nestGroup.add(basket, braidRim, cushion);
  } else if (bedStyle === 'shell_pillow') {
    // Scalloped giant velvet seashell bolster cushion with pearl trim!
    const shellMat = new THREE.MeshPhysicalMaterial({
      color: accent.blanket, roughness: 0.88, sheen: 0.90, sheenRoughness: 0.72, sheenColor: new THREE.Color(accent.blanketSheen),
    });
    const base = new THREE.Mesh(new THREE.CylinderGeometry(0.66, 0.72, 0.15, 28), innerMat);
    base.position.y = 0.075; base.receiveShadow = true; base.castShadow = true;
    nestGroup.add(base);
    // Curved fluted shell backrest behind the whale
    for (let i = -3; i <= 3; i++) {
      const ang = i * 0.28 + Math.PI;
      const rib = new THREE.Mesh(new THREE.CapsuleGeometry(0.11, 0.34, 8, 12), shellMat);
      rib.position.set(Math.sin(ang) * 0.58, 0.24, Math.cos(ang) * 0.54);
      rib.rotation.z = -Math.sin(ang) * 0.28;
      rib.rotation.x = Math.cos(ang) * 0.28;
      rib.castShadow = true;
      nestGroup.add(rib);
    }
    const pearlMat = new THREE.MeshPhysicalMaterial({ color: '#fff8ef', roughness: 0.12, clearcoat: 1.0, iridescence: 0.6 });
    for (let i = 0; i < 8; i++) {
      const a = (i / 8) * Math.PI * 2;
      const pearl = new THREE.Mesh(new THREE.SphereGeometry(0.036, 10, 8), pearlMat);
      pearl.position.set(Math.cos(a) * 0.70, 0.08, Math.sin(a) * 0.66);
      nestGroup.add(pearl);
    }
  } else {
    // Classic chunky 3-strand braided knit nest
    const mat = new THREE.Mesh(new THREE.CylinderGeometry(0.66, 0.70, 0.12, 32), innerMat);
    mat.position.y = 0.06; mat.receiveShadow = true; mat.castShadow = true;
    nestGroup.add(mat);
    for (let strand = 0; strand < 3; strand++) {
      const pts = [];
      for (let i = 0; i < 64; i++) {
        const a = (i / 64) * Math.PI * 2;
        const twist = a * 10 + (strand * Math.PI * 2) / 3;
        const R = 0.66 + Math.cos(twist) * 0.048;
        const y = 0.165 + Math.sin(twist) * 0.044;
        pts.push(new THREE.Vector3(Math.cos(a) * R, y, Math.sin(a) * R * 0.94));
      }
      const mesh = new THREE.Mesh(
        new THREE.TubeGeometry(new THREE.CatmullRomCurve3(pts, true), 96, 0.082, 10, true),
        knitMat,
      );
      mesh.castShadow = true; mesh.receiveShadow = true;
      nestGroup.add(mesh);
    }
  }

  // Folded accent knit blanket + KayKit throw pillows beside the bed
  const blanketMat = createKnitMaterial(accent.blanket, accent.blanketSheen, [5, 3]);
  const b1 = new THREE.Mesh(new RoundedBoxGeometry(0.32, 0.055, 0.22, 3, 0.022), blanketMat);
  b1.position.set(0.05, 0.03, 0.66); b1.rotation.y = 0.28; b1.castShadow = true;
  const b2 = new THREE.Mesh(new RoundedBoxGeometry(0.28, 0.05, 0.20, 3, 0.02), blanketMat);
  b2.position.set(0.06, 0.075, 0.65); b2.rotation.y = 0.24; b2.castShadow = true;
  nestGroup.add(b1, b2);

  if (kayKitPillows && kayKitPillows.length >= 2) {
    const p1 = kayKitPillows[0];
    p1.scale.setScalar(0.34);
    p1.position.set(-0.46, 0.14, -0.34);
    p1.rotation.set(0.18, 0.55, 0.26);
    nestGroup.add(p1);
    const p2 = kayKitPillows[1];
    p2.scale.setScalar(0.30);
    p2.position.set(0.42, 0.13, -0.32);
    p2.rotation.set(0.12, -0.62, -0.22);
    nestGroup.add(p2);
  }

  // ── 4 Distinct Whale Bedside Night Lamps ────────────────────────────────────
  const moonGroup = new THREE.Group();
  moonGroup.position.set(...whaleZone.moonPos);
  moonGroup.rotation.y = whaleZone.moonRotY;
  parent.add(moonGroup);

  const lampBase = new THREE.Mesh(
    new THREE.CylinderGeometry(0.14, 0.16, 0.045, 22),
    createWoodMaterial(themeKey, { dark: true }),
  );
  lampBase.position.y = 0.022; lampBase.castShadow = true;
  moonGroup.add(lampBase);

  const moonGlowMat = new THREE.MeshPhysicalMaterial({
    color: '#fff6de',
    emissive: new THREE.Color('#ffba52'),
    emissiveIntensity: 0.96,
    roughness: 0.34,
    metalness: 0.0,
    sheen: 0.45,
    sheenColor: new THREE.Color('#ffebc2'),
    clearcoat: 0.22,
  });

  if (lampStyle === 'mushroom_lamp') {
    // Murano glass striped cream-and-coral designer mushroom lamp!
    const stem = new THREE.Mesh(new THREE.CylinderGeometry(0.068, 0.105, 0.26, 20), moonGlowMat);
    stem.position.y = 0.17; stem.castShadow = true;
    const capMat = new THREE.MeshPhysicalMaterial({
      color: accent.ceramicAccent,
      emissive: new THREE.Color('#ff9d42'),
      emissiveIntensity: 0.72,
      roughness: 0.22,
      clearcoat: 0.85,
    });
    const cap = new THREE.Mesh(new THREE.SphereGeometry(0.21, 24, 14, 0, Math.PI * 2, 0, Math.PI * 0.56), capMat);
    cap.scale.set(1.05, 0.85, 1.05);
    cap.position.y = 0.28; cap.castShadow = true;
    const underGlow = new THREE.Mesh(new THREE.CircleGeometry(0.20, 20), moonGlowMat);
    underGlow.rotation.x = Math.PI / 2; underGlow.position.y = 0.28;
    moonGroup.add(stem, cap, underGlow);
  } else if (lampStyle === 'star_projector') {
    // Glowing miniature celestial star-globe projector on a brass cradle!
    const cradle = new THREE.Mesh(new THREE.TorusGeometry(0.16, 0.012, 8, 28, Math.PI * 1.15), brassMat);
    cradle.position.y = 0.22; cradle.rotation.z = Math.PI * 0.92;
    const globe = new THREE.Mesh(new THREE.SphereGeometry(0.145, 22, 16), moonGlowMat);
    globe.position.y = 0.22; globe.castShadow = true;
    const eqRing = new THREE.Mesh(new THREE.TorusGeometry(0.168, 0.008, 8, 28), brassMat);
    eqRing.position.y = 0.22; eqRing.rotation.x = Math.PI / 2 + 0.35;
    moonGroup.add(cradle, globe, eqRing);
  } else if (lampStyle === 'camp_lantern') {
    // Vintage brass camping oil lantern with glowing filament bulb & carry bail!
    const lowerCap = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.125, 0.06, 18), brassMat);
    lowerCap.position.y = 0.075;
    const glassCyl = new THREE.Mesh(
      new THREE.CylinderGeometry(0.095, 0.095, 0.20, 18),
      new THREE.MeshPhysicalMaterial({ color: '#fff4d4', roughness: 0.12, clearcoat: 1, transparent: true, opacity: 0.45 }),
    );
    glassCyl.position.y = 0.20;
    const filament = new THREE.Mesh(new THREE.CapsuleGeometry(0.036, 0.08, 8, 12), moonGlowMat);
    filament.position.y = 0.20;
    const topHood = new THREE.Mesh(new THREE.ConeGeometry(0.135, 0.08, 18), brassMat);
    topHood.position.y = 0.34;
    const bail = new THREE.Mesh(new THREE.TorusGeometry(0.085, 0.009, 8, 18, Math.PI), brassMat);
    bail.position.y = 0.38;
    for (let i = 0; i < 4; i++) {
      const a = (i / 4) * Math.PI * 2;
      const guard = new THREE.Mesh(new THREE.CylinderGeometry(0.006, 0.006, 0.21, 6), brassMat);
      guard.position.set(Math.cos(a) * 0.105, 0.20, Math.sin(a) * 0.105);
      moonGroup.add(guard);
    }
    moonGroup.add(lowerCap, glassCyl, filament, topHood, bail);
  } else {
    // Classic frosted silicone crescent moon tap-lamp
    const outerR = 0.22, innerR = 0.175, offX = 0.095;
    const ix = (outerR * outerR - innerR * innerR + offX * offX) / (2 * offX);
    const iy = Math.sqrt(Math.max(0.0001, outerR * outerR - ix * ix));
    const outerStart = Math.atan2(iy, ix);
    const outerEnd = Math.PI * 2 - outerStart;
    const innerStart = Math.atan2(-iy, ix - offX);
    const innerEnd = Math.atan2(iy, ix - offX);

    const mShape = new THREE.Shape();
    mShape.absarc(0, 0, outerR, outerStart, outerEnd, false);
    mShape.absarc(offX, 0, innerR, innerStart, innerEnd, true);
    mShape.closePath();

    const moonGeo = new THREE.ExtrudeGeometry(mShape, {
      depth: 0.075, bevelEnabled: true, bevelThickness: 0.036, bevelSize: 0.032, bevelSegments: 4, curveSegments: 32,
    });
    moonGeo.center();
    const moonMesh = new THREE.Mesh(moonGeo, moonGlowMat);
    moonMesh.position.set(0, 0.275, 0);
    moonMesh.castShadow = true;
    moonGroup.add(moonMesh);
  }

  return { nestGroup, moonGroup, moonGlowMat };
}

// ============================================================================
// 3. 4 Distinct Floor Lamp Silhouettes (linen_cone / arc_fishing / pleated_vintage / akari_lantern)
// ============================================================================
export function buildThemedFloorLamp(parent, floorLampSlot, kayKitLampStanding, themeKey, accentKey, floorLampStyle) {
  const accent = ACCENT_PALETTE_PRESETS[accentKey] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.24, metalness: 0.90 });
  const darkWood = createWoodMaterial(themeKey, { dark: true, roughness: 0.38 });

  // Vertical warm honey translucency gradient texture
  const shadeCan = makeCanvas(64, 128);
  const shadeCtx = shadeCan.getContext('2d');
  const shadeGrad = shadeCtx.createLinearGradient(0, 0, 0, 128);
  shadeGrad.addColorStop(0.0, '#c89b6e');
  shadeGrad.addColorStop(0.26, '#f6d8a8');
  shadeGrad.addColorStop(0.58, '#fff0cc');
  shadeGrad.addColorStop(0.84, '#f8d294');
  shadeGrad.addColorStop(1.0, '#d8a66a');
  shadeCtx.fillStyle = shadeGrad;
  shadeCtx.fillRect(0, 0, 64, 128);
  const shadeGlowTex = makeTex(shadeCan, { srgb: true });
  shadeGlowTex.wrapS = THREE.ClampToEdgeWrapping;
  shadeGlowTex.wrapT = THREE.ClampToEdgeWrapping;

  const floorLampBulbMat = new THREE.MeshStandardMaterial({
    color: '#fff2cc', emissive: new THREE.Color('#ffae48'), emissiveIntensity: 2.0, toneMapped: false,
  });
  const floorShadeMat = new THREE.MeshStandardMaterial({
    color: accent.floorShadeTint,
    map: shadeGlowTex,
    emissive: new THREE.Color('#ff9d3b'),
    emissiveMap: shadeGlowTex,
    emissiveIntensity: 0.90,
    roughness: 0.86,
    metalness: 0.0,
    transparent: true,
    opacity: 0.96,
    side: THREE.DoubleSide,
  });

  const floorLampAuraMat = new THREE.SpriteMaterial({
    map: createBokehSpriteTexture('rgba(255,238,196,0.62)', 'rgba(255,162,64,0.24)'),
    color: new THREE.Color('#ffb458'),
    transparent: true,
    opacity: 0.44,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });

  const lampGroup = new THREE.Group();
  lampGroup.name = 'floor_lamp_interactive';
  lampGroup.position.set(...floorLampSlot.pos);
  parent.add(lampGroup);

  let auraPos = [0, 1.72, 0];

  if (floorLampStyle === 'arc_fishing') {
    // Mid-century modern sweeping brass arc floor lamp with glowing opal glass globe!
    const marbleBase = new THREE.Mesh(
      new THREE.CylinderGeometry(0.18, 0.20, 0.09, 20),
      new THREE.MeshStandardMaterial({ color: '#e6e0d5', roughness: 0.35 }),
    );
    marbleBase.position.y = 0.045; marbleBase.castShadow = true;
    const dirX = floorLampSlot.pos[0] > 0 ? -1 : 1;
    const dirZ = floorLampSlot.pos[2] > 0 ? -0.4 : 0.4;
    const curve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0, 0.08, 0),
      new THREE.Vector3(0, 1.48, 0),
      new THREE.Vector3(dirX * 0.22, 2.08, dirZ * 0.22),
      new THREE.Vector3(dirX * 0.56, 2.02, dirZ * 0.45),
      new THREE.Vector3(dirX * 0.68, 1.80, dirZ * 0.54),
    ]);
    const arm = new THREE.Mesh(new THREE.TubeGeometry(curve, 28, 0.022, 10, false), brassMat);
    arm.castShadow = true;
    const socket = new THREE.Mesh(new THREE.CylinderGeometry(0.055, 0.075, 0.08, 16), brassMat);
    socket.position.set(dirX * 0.68, 1.76, dirZ * 0.54);
    const globe = new THREE.Mesh(new THREE.SphereGeometry(0.19, 22, 16), floorShadeMat);
    globe.position.set(dirX * 0.68, 1.62, dirZ * 0.54);
    lampGroup.add(marbleBase, arm, socket, globe);
    auraPos = [dirX * 0.68, 1.62, dirZ * 0.54];
  } else if (floorLampStyle === 'pleated_vintage') {
    // Sculpted scalloped pleated vintage fabric shade on a turned walnut column!
    const base = new THREE.Mesh(new THREE.CylinderGeometry(0.19, 0.22, 0.06, 22), darkWood);
    base.position.y = 0.03; base.castShadow = true;
    const pole = new THREE.Mesh(new THREE.CylinderGeometry(0.028, 0.038, 1.56, 12), darkWood);
    pole.position.y = 0.82; pole.castShadow = true;
    const brassCollar = new THREE.Mesh(new THREE.CylinderGeometry(0.048, 0.042, 0.09, 14), brassMat);
    brassCollar.position.y = 1.44;
    // 18-flute scalloped pleated drum/cone shade
    const pleatedGeo = new THREE.CylinderGeometry(0.22, 0.44, 0.48, 36, 1, true);
    const pPos = pleatedGeo.attributes.position;
    for (let i = 0; i < pPos.count; i++) {
      const x = pPos.getX(i), z = pPos.getZ(i);
      const ang = Math.atan2(z, x);
      const r = Math.hypot(x, z) * (1 + 0.055 * Math.cos(ang * 18));
      pPos.setX(i, Math.cos(ang) * r);
      pPos.setZ(i, Math.sin(ang) * r);
    }
    pleatedGeo.computeVertexNormals();
    const shade = new THREE.Mesh(pleatedGeo, floorShadeMat);
    shade.position.y = 1.68;
    const finial = new THREE.Mesh(new THREE.SphereGeometry(0.032, 10, 8), brassMat);
    finial.position.y = 1.96;
    const bulb = new THREE.Mesh(new THREE.SphereGeometry(0.09, 12, 10), floorLampBulbMat);
    bulb.position.y = 1.60;
    lampGroup.add(base, pole, brassCollar, shade, finial, bulb);
    auraPos = [0, 1.68, 0];
  } else if (floorLampStyle === 'akari_lantern') {
    // Japanese Noguchi-inspired sculptural ribbed Washi paper tower lamp!
    for (let i = 0; i < 3; i++) {
      const a = (i / 3) * Math.PI * 2;
      const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.010, 0.24, 8), darkWood);
      leg.position.set(Math.cos(a) * 0.16, 0.11, Math.sin(a) * 0.16);
      leg.rotation.z = -Math.cos(a) * 0.20;
      leg.rotation.x = Math.sin(a) * 0.20;
      lampGroup.add(leg);
    }
    const pts = [
      new THREE.Vector2(0.01, 0.18), new THREE.Vector2(0.22, 0.24),
      new THREE.Vector2(0.28, 0.62), new THREE.Vector2(0.25, 1.12),
      new THREE.Vector2(0.27, 1.56), new THREE.Vector2(0.18, 1.88), new THREE.Vector2(0.01, 1.94),
    ];
    const tower = new THREE.Mesh(new THREE.LatheGeometry(pts, 28), floorShadeMat);
    tower.castShadow = true;
    lampGroup.add(tower);
    for (let y = 0.36; y <= 1.78; y += 0.20) {
      const rad = y < 0.7 ? 0.275 : (y > 1.65 ? 0.22 : 0.265);
      const rib = new THREE.Mesh(new THREE.TorusGeometry(rad, 0.005, 6, 24), darkWood);
      rib.rotation.x = Math.PI / 2; rib.position.y = y;
      lampGroup.add(rib);
    }
    auraPos = [0, 1.12, 0];
  } else {
    // Classic backlit linen tapered shade on KayKit stand with brushed brass trim rings!
    kayKitLampStanding.scale.setScalar(floorLampSlot.scale);
    lampGroup.add(kayKitLampStanding);
    const flBulb = new THREE.Mesh(new THREE.SphereGeometry(0.14, 14, 12), floorLampBulbMat);
    flBulb.position.set(0, 2.02, 0);
    const flShade = new THREE.Mesh(new THREE.CylinderGeometry(0.385, 0.685, 0.81, 32, 1, true), floorShadeMat);
    flShade.position.set(0, 2.125, 0);
    const shadeTopRim = new THREE.Mesh(new THREE.TorusGeometry(0.385, 0.014, 10, 32), brassMat);
    shadeTopRim.rotation.x = Math.PI / 2; shadeTopRim.position.set(0, 2.528, 0);
    const shadeBotRim = new THREE.Mesh(new THREE.TorusGeometry(0.685, 0.015, 10, 32), brassMat);
    shadeBotRim.rotation.x = Math.PI / 2; shadeBotRim.position.set(0, 1.722, 0);
    kayKitLampStanding.add(flBulb, flShade, shadeTopRim, shadeBotRim);
    auraPos = [0, 2.12 * floorLampSlot.scale, 0];
  }

  const flAura = new THREE.Sprite(floorLampAuraMat);
  flAura.position.set(...auraPos);
  flAura.scale.set(1.85, 1.85, 1);
  flAura.userData.nonInteractive = true;
  lampGroup.add(flAura);

  const floorPoolMat = createSoftGlowMaterial('#ffa642', 0.32);
  const floorPool = new THREE.Mesh(new THREE.PlaneGeometry(2.40, 2.40), floorPoolMat);
  floorPool.rotation.x = -Math.PI / 2;
  floorPool.position.set(floorLampSlot.pos[0], 0.025, floorLampSlot.pos[2]);
  floorPool.userData.nonInteractive = true;
  parent.add(floorPool);

  return {
    lampGroup,
    flAura,
    floorLampBulbMat,
    floorShadeMat,
    floorLampAuraMat,
    floorPoolMat,
    baseShadeColor: new THREE.Color(accent.floorShadeTint),
    baseBulbColor: new THREE.Color('#fff2cc'),
  };
}
