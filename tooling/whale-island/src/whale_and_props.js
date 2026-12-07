import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import {
  THEME_PRESETS,
  WHALE_PALETTE_PRESETS,
  ACCENT_PALETTE_PRESETS,
  deriveRoomTraits,
} from './dna.js';
import { ROOM_LAYOUTS } from './layouts.js';
import {
  buildHearthLibraryZone,
  buildTeaCoffeeBarZone,
  buildAtelierMusicZone,
} from './room_zones.js';
import {
  buildThemedRug,
  buildWhaleBedAndNightLamp,
  buildThemedFloorLamp,
} from './soft_furnishings.js';
import {
  mulberry32,
  makeCanvas,
  makeTex,
  createKayKitMaterial,
  createWoodMaterial,
  createKnitMaterial,
  createWhaleBodyMaterial,
  createStarryCapMaterial,
  createTerminalScreen,
  createChatScreen,
  createPolaroidTexture,
  createCalendarTexture,
  createLatteArtTexture,
  createNotebookTexture,
  createVinylLabelTexture,
  createContactShadowMaterial,
  createSoftGlowMaterial,
  createBokehSpriteTexture,
  createSteamMaterial,
} from './materials.js';
import { buildStarFacetedGeometry } from './architecture.js';
import { KAYKIT_ATLAS_URI, KAYKIT_MODELS } from '../.cache/kaykit_packed.js';

function loadPackedKayKitModel(loader, key, sharedMat) {
  return new Promise((resolve, reject) => {
    const jsonStr = JSON.stringify(KAYKIT_MODELS[key]);
    loader.parse(
      jsonStr,
      '',
      (gltf) => {
        const obj = gltf.scene;
        obj.traverse((child) => {
          if (child.isMesh) {
            child.material = sharedMat;
            child.castShadow = true;
            child.receiveShadow = true;
          }
        });
        resolve(obj);
      },
      reject,
    );
  });
}

// ── 1. Mochi Plush Sleeping Whale (8 Palettes × 5 Accessories, Verified Outward Winding) ──
function buildWhalePlush(whalePaletteKey, whaleAccessoryKey, accentKey) {
  const pal = WHALE_PALETTE_PRESETS[whalePaletteKey] || WHALE_PALETTE_PRESETS.deepy_royal;
  const accent = ACCENT_PALETTE_PRESETS[accentKey] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const root = new THREE.Group();
  root.name = 'deepy_whale_plush';

  const bodyMat = createWhaleBodyMaterial(whalePaletteKey);
  const finMat = new THREE.MeshPhysicalMaterial({
    color: pal.fin,
    roughness: 0.90,
    metalness: 0,
    sheen: 0.95,
    sheenRoughness: 0.78,
    sheenColor: new THREE.Color(pal.sheen),
  });
  const blushMat = new THREE.MeshPhysicalMaterial({
    color: pal.blush,
    roughness: 0.92,
    metalness: 0,
    sheen: 0.70,
    sheenColor: new THREE.Color(pal.blushSheen),
  });
  const stitchMat = new THREE.MeshStandardMaterial({
    color: pal.stitch,
    roughness: 0.82,
    metalness: 0,
  });

  // Parametric chubby mochi whale body loft
  function sliceProfile(u) {
    const z = 0.46 - u * 0.94;
    const front = Math.pow(Math.sin(Math.min(1, u / 0.24) * (Math.PI / 2)), 0.72);
    const tail = u < 0.5 ? 1 : Math.pow(Math.max(0.001, 1 - (u - 0.5) / 0.51), 0.76);
    const rx = Math.max(0.015, 0.41 * front * tail);
    const tailLift = u < 0.48 ? 0 : Math.pow((u - 0.48) / 0.52, 1.85) * 0.23;
    const noseLift = u < 0.14 ? Math.pow(1 - u / 0.14, 2) * 0.095 : 0;
    const botY = 0.01 + tailLift + noseLift;
    const h = 0.54 * Math.pow(Math.sin(Math.min(1, u / 0.27) * (Math.PI / 2)), 0.65)
      * (u < 0.36 ? 1 : 0.16 + 0.84 * Math.pow(Math.max(0, 1 - (u - 0.36) / 0.64), 1.15));
    const topY = botY + Math.max(0.03, h);
    return { z, rx, botY, topY, cy: (botY + topY) * 0.5, ry: (topY - botY) * 0.5 };
  }

  function bodyPoint(u, theta) {
    const s = sliceProfile(u);
    const ct = Math.cos(theta);
    const st = Math.sin(theta);
    const x = s.rx * Math.sign(ct) * Math.pow(Math.abs(ct), 0.88);
    const y = st >= 0
      ? s.cy + s.ry * Math.pow(st, 0.92)
      : s.cy - s.ry * Math.pow(Math.abs(st), 0.72);
    return new THREE.Vector3(x, y, s.z);
  }

  const segU = 64;
  const segV = 56;
  const positions = [];
  const uvs = [];
  const indices = [];

  for (let i = 0; i <= segU; i++) {
    const u = i / segU;
    for (let j = 0; j <= segV; j++) {
      const v = j / segV;
      const theta = -Math.PI / 2 + v * Math.PI * 2;
      const p = bodyPoint(u, theta);
      positions.push(p.x, p.y, p.z);
      const bellyCoord = (Math.sin(theta) + 1) * 0.5;
      const chinLift = u < 0.28 ? (1 - u / 0.28) * 0.06 : 0;
      uvs.push(u, Math.min(1, Math.max(0, bellyCoord - chinLift)));
    }
  }
  const stride = segV + 1;
  // Verified outward CCW winding: du points -Z, dTheta points CCW around +Z -> du x dTheta points OUTWARD
  for (let i = 0; i < segU; i++) {
    for (let j = 0; j < segV; j++) {
      const a = i * stride + j;
      const b = (i + 1) * stride + j;
      const c = (i + 1) * stride + (j + 1);
      const d = i * stride + (j + 1);
      indices.push(a, b, d, b, c, d);
    }
  }
  // Close nose tip (u=0) and tail tip (u=1) caps cleanly so no micro-pinhole can ever show!
  const noseCenterIdx = positions.length / 3;
  const noseP = sliceProfile(0);
  positions.push(0, noseP.cy, noseP.z + 0.004);
  uvs.push(0, 0.45);
  for (let j = 0; j < segV; j++) {
    indices.push(noseCenterIdx, j, j + 1);
  }

  const bodyGeo = new THREE.BufferGeometry();
  bodyGeo.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  bodyGeo.setAttribute('uv', new THREE.Float32BufferAttribute(uvs, 2));
  bodyGeo.setIndex(indices);
  bodyGeo.computeVertexNormals();

  const bodyMesh = new THREE.Mesh(bodyGeo, bodyMat);
  bodyMesh.castShadow = true;
  bodyMesh.receiveShadow = true;
  root.add(bodyMesh);

  // Sculpted plush tail fluke
  const flukeShape = new THREE.Shape();
  flukeShape.moveTo(0, 0);
  flukeShape.bezierCurveTo(0.06, 0.04, 0.24, 0.14, 0.29, 0.04);
  flukeShape.bezierCurveTo(0.32, -0.04, 0.20, -0.14, 0.04, -0.07);
  flukeShape.quadraticCurveTo(0, -0.04, -0.04, -0.07);
  flukeShape.bezierCurveTo(-0.20, -0.14, -0.32, -0.04, -0.29, 0.04);
  flukeShape.bezierCurveTo(-0.24, 0.14, -0.06, 0.04, 0, 0);
  const flukeGeo = new THREE.ExtrudeGeometry(flukeShape, {
    depth: 0.04,
    bevelEnabled: true,
    bevelThickness: 0.038,
    bevelSize: 0.032,
    bevelSegments: 8,
    curveSegments: 28,
  });
  flukeGeo.center();
  const fluke = new THREE.Mesh(flukeGeo, finMat);
  fluke.position.set(0, 0.34, -0.49);
  fluke.rotation.x = -0.68;
  fluke.castShadow = true;
  fluke.receiveShadow = true;
  root.add(fluke);

  // Side flippers
  for (const s of [-1, 1]) {
    const fGeo = new THREE.SphereGeometry(0.11, 20, 16);
    fGeo.scale(1.36, 0.40, 0.70);
    const fin = new THREE.Mesh(fGeo, finMat);
    fin.position.set(s * 0.36, 0.088, 0.13);
    fin.rotation.set(0.12, s * -0.38, s * -0.26);
    fin.castShadow = true;
    root.add(fin);
  }

  function surfaceNormal(u, theta) {
    const p = bodyPoint(u, theta);
    const pu = bodyPoint(Math.min(1, u + 0.005), theta);
    const pv = bodyPoint(u, theta + 0.01);
    const n = new THREE.Vector3().subVectors(pu, p).cross(new THREE.Vector3().subVectors(pv, p)).normalize();
    const s = sliceProfile(u);
    const out = new THREE.Vector3(p.x, p.y - s.cy, p.z - s.z * 0.5);
    if (n.dot(out) < 0) n.negate();
    return { p, n };
  }

  // Embroidered closed sleeping eyes + rosy blush pads (clean surface-conforming offset!)
  for (const s of [-1, 1]) {
    const eyePts = [];
    for (let k = 0; k <= 14; k++) {
      const t = k / 14;
      const u = 0.068 + t * 0.058;
      const baseAng = s > 0 ? 0.075 : Math.PI - 0.075;
      const arcDrop = -Math.sin(t * Math.PI) * 0.125;
      const { p, n } = surfaceNormal(u, baseAng + arcDrop);
      eyePts.push(p.addScaledVector(n, 0.013));
    }
    const eyeMesh = new THREE.Mesh(
      new THREE.TubeGeometry(new THREE.CatmullRomCurve3(eyePts), 18, 0.0125, 8, false),
      stitchMat,
    );
    root.add(eyeMesh);

    const cheekAng = s > 0 ? -0.145 : Math.PI + 0.145;
    const { p: cp, n: cn } = surfaceNormal(0.116, cheekAng);
    const blush = new THREE.Mesh(new THREE.SphereGeometry(0.056, 16, 12), blushMat);
    blush.scale.set(1.24, 0.70, 0.32);
    blush.position.copy(cp).addScaledVector(cn, 0.007);
    blush.lookAt(cp.clone().add(cn));
    root.add(blush);
  }

  // Gentle stitched smile cleanly sitting on front snout
  const mouthPts = [];
  for (let k = 0; k <= 10; k++) {
    const t = (k / 10) * 2 - 1;
    mouthPts.push(new THREE.Vector3(t * 0.044, 0.146 - Math.cos(t * Math.PI * 0.5) * 0.016, 0.456 - t * t * 0.012));
  }
  root.add(new THREE.Mesh(new THREE.TubeGeometry(new THREE.CatmullRomCurve3(mouthPts), 12, 0.008, 8, false), stitchMat));

  // ── 5 Head Accessories (`whaleAccessory`) ──
  const accessoryGroup = new THREE.Group();
  accessoryGroup.name = `accessory_${whaleAccessoryKey}`;
  root.add(accessoryGroup);

  if (whaleAccessoryKey === 'gold_crown') {
    accessoryGroup.position.set(0.02, 0.49, 0.08);
    accessoryGroup.rotation.set(-0.18, 0.08, -0.14);
    const goldMat = new THREE.MeshStandardMaterial({
      color: '#ffd76b',
      emissive: new THREE.Color('#cc8418'),
      emissiveIntensity: 0.25,
      roughness: 0.22,
      metalness: 0.92,
    });
    const band = new THREE.Mesh(new THREE.CylinderGeometry(0.155, 0.135, 0.075, 24, 1, true), goldMat);
    band.material.side = THREE.DoubleSide;
    band.position.y = 0.038;
    band.castShadow = true;
    accessoryGroup.add(band);

    const velvetCap = new THREE.Mesh(
      new THREE.SphereGeometry(0.132, 18, 12, 0, Math.PI * 2, 0, Math.PI * 0.55),
      new THREE.MeshPhysicalMaterial({ color: '#9e2a3b', roughness: 0.88, sheen: 0.8 }),
    );
    velvetCap.position.y = 0.035;
    accessoryGroup.add(velvetCap);

    const pearlMat = new THREE.MeshStandardMaterial({ color: '#fff8ea', roughness: 0.25, metalness: 0.15 });
    for (let k = 0; k < 5; k++) {
      const ang = (k / 5) * Math.PI * 2;
      const px = Math.sin(ang) * 0.148;
      const pz = Math.cos(ang) * 0.148;
      const prong = new THREE.Mesh(new THREE.ConeGeometry(0.044, 0.115, 4), goldMat);
      prong.position.set(px, 0.112, pz);
      prong.rotation.y = ang;
      prong.castShadow = true;
      const pearl = new THREE.Mesh(new THREE.SphereGeometry(0.021, 10, 8), pearlMat);
      pearl.position.set(px, 0.172, pz);
      accessoryGroup.add(prong, pearl);
    }
    const gem = new THREE.Mesh(
      new THREE.OctahedronGeometry(0.026, 0),
      new THREE.MeshPhysicalMaterial({ color: '#e63956', roughness: 0.12, clearcoat: 1.0 }),
    );
    gem.position.set(0, 0.042, 0.154);
    accessoryGroup.add(gem);
  } else if (whaleAccessoryKey === 'beret_artist') {
    accessoryGroup.position.set(0.03, 0.48, 0.06);
    accessoryGroup.rotation.set(-0.20, 0.12, -0.22);
    const beretMat = createKnitMaterial(accent.ceramicAccent, '#ffdfd5', [5, 5]);
    const rim = new THREE.Mesh(new THREE.TorusGeometry(0.185, 0.026, 12, 32), beretMat);
    rim.rotation.x = Math.PI / 2;
    rim.position.y = 0.015;
    // Bottom-to-top LatheGeometry profile so outward normals face positively!
    const domePts = [
      new THREE.Vector2(0.18, 0.012),
      new THREE.Vector2(0.23, 0.028),
      new THREE.Vector2(0.275, 0.072),
      new THREE.Vector2(0.24, 0.118),
      new THREE.Vector2(0.12, 0.148),
      new THREE.Vector2(0.001, 0.155),
    ];
    const dome = new THREE.Mesh(new THREE.LatheGeometry(domePts, 32), beretMat);
    dome.castShadow = true;
    const stemCurve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0, 0.15, 0),
      new THREE.Vector3(-0.015, 0.195, -0.01),
      new THREE.Vector3(-0.038, 0.21, -0.02),
    ]);
    const stem = new THREE.Mesh(new THREE.TubeGeometry(stemCurve, 10, 0.012, 8, false), beretMat);
    accessoryGroup.add(rim, dome, stem);
  } else if (whaleAccessoryKey === 'sprout_leaf') {
    accessoryGroup.position.set(0, 0.49, 0.08);
    const stemMat = new THREE.MeshStandardMaterial({ color: '#4d9652', roughness: 0.62 });
    const leafMat = new THREE.MeshPhysicalMaterial({
      color: '#6ec468',
      roughness: 0.48,
      clearcoat: 0.25,
      side: THREE.DoubleSide,
    });
    const stemCurve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0, 0, 0),
      new THREE.Vector3(0.01, 0.09, 0.01),
      new THREE.Vector3(0, 0.165, 0),
    ]);
    const stem = new THREE.Mesh(new THREE.TubeGeometry(stemCurve, 12, 0.015, 8, false), stemMat);
    stem.castShadow = true;
    accessoryGroup.add(stem);

    const leafShape = new THREE.Shape();
    leafShape.moveTo(0, 0);
    leafShape.bezierCurveTo(0.065, 0.025, 0.115, 0.105, 0.085, 0.165);
    leafShape.bezierCurveTo(0.045, 0.195, -0.015, 0.145, 0, 0);
    const leafGeo = new THREE.ShapeGeometry(leafShape, 14);
    const lp = leafGeo.attributes.position;
    for (let i = 0; i < lp.count; i++) {
      const lx = lp.getX(i);
      const ly = lp.getY(i);
      lp.setZ(i, -ly * ly * 0.45 + Math.abs(lx) * 0.12);
    }
    leafGeo.computeVertexNormals();

    for (const [sign, ry, rz] of [[-1, 0.35, 0.65], [1, -2.75, -0.55]]) {
      const leaf = new THREE.Mesh(leafGeo, leafMat);
      leaf.position.set(0, 0.155, 0);
      leaf.rotation.set(0.25, ry, rz);
      leaf.scale.setScalar(sign > 0 ? 1.05 : 0.88);
      leaf.castShadow = true;
      accessoryGroup.add(leaf);
    }
  } else if (whaleAccessoryKey === 'sleep_mask') {
    // Perched cleanly ON TOP of the whale's forehead surface (u≈0.14..0.18 -> y≈0.48, z≈0.34)
    accessoryGroup.position.set(0, 0.485, 0.335);
    accessoryGroup.rotation.set(-0.68, 0, 0);
    const satinMat = new THREE.MeshPhysicalMaterial({
      color: '#fbf1e3',
      roughness: 0.42,
      metalness: 0.04,
      sheen: 0.92,
      sheenColor: new THREE.Color('#ffffff'),
    });
    const innerPadMat = new THREE.MeshPhysicalMaterial({
      color: accent.primaryFabric,
      roughness: 0.48,
      sheen: 0.85,
      sheenColor: new THREE.Color('#fff5e6'),
    });
    const strapMat = new THREE.MeshStandardMaterial({ color: '#f2e8da', roughness: 0.85 });

    // Contoured cloud-like sleep mask cushion proud of the forehead curve
    const maskShape = new THREE.Shape();
    maskShape.moveTo(-0.21, 0.03);
    maskShape.bezierCurveTo(-0.20, 0.112, -0.055, 0.112, 0, 0.078);
    maskShape.bezierCurveTo(0.055, 0.112, 0.20, 0.112, 0.21, 0.03);
    maskShape.bezierCurveTo(0.21, -0.062, 0.078, -0.086, 0, -0.028);
    maskShape.bezierCurveTo(-0.078, -0.086, -0.21, -0.062, -0.21, 0.03);
    const maskGeo = new THREE.ExtrudeGeometry(maskShape, {
      depth: 0.030,
      bevelEnabled: true,
      bevelThickness: 0.018,
      bevelSize: 0.016,
      bevelSegments: 5,
    });
    maskGeo.center();
    const mp = maskGeo.attributes.position;
    for (let i = 0; i < mp.count; i++) {
      const mx = mp.getX(i);
      mp.setZ(i, mp.getZ(i) - mx * mx * 0.92);
    }
    maskGeo.computeVertexNormals();
    const maskMesh = new THREE.Mesh(maskGeo, satinMat);
    maskMesh.castShadow = true;
    accessoryGroup.add(maskMesh);

    const innerMesh = new THREE.Mesh(maskGeo, innerPadMat);
    innerMesh.scale.set(0.84, 0.80, 0.60);
    innerMesh.position.z = 0.018;
    accessoryGroup.add(innerMesh);

    // Golden star embroidery badge clearly visible on top of the mask pad
    const goldMat = new THREE.MeshStandardMaterial({ color: '#ffe38c', emissive: '#e0a534', emissiveIntensity: 0.55, roughness: 0.26 });
    const tinyStar = new THREE.Mesh(buildStarFacetedGeometry(0.044, 0.019, 0.012), goldMat);
    tinyStar.position.set(0, 0.022, 0.042);
    accessoryGroup.add(tinyStar);

    // Soft elastic strap hugging cleanly outside the plush head contour
    const strapCurve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(-0.20, 0.0, -0.03),
      new THREE.Vector3(-0.36, -0.08, -0.20),
      new THREE.Vector3(0, -0.14, -0.44),
      new THREE.Vector3(0.36, -0.08, -0.20),
      new THREE.Vector3(0.20, 0.0, -0.03),
    ]);
    accessoryGroup.add(new THREE.Mesh(new THREE.TubeGeometry(strapCurve, 28, 0.014, 8, false), strapMat));
  } else {
    // starry_cap (signature nightcap with verified outward winding!)
    accessoryGroup.position.set(0.01, 0.46, 0.06);
    accessoryGroup.rotation.set(-0.24, 0.12, 0.14);
    const cuffMat = createKnitMaterial('#f5efe4', '#ffffff', [5, 2]);
    const capMat = createStarryCapMaterial(whalePaletteKey);

    const cuff = new THREE.Mesh(new THREE.TorusGeometry(0.215, 0.058, 18, 36), cuffMat);
    cuff.rotation.x = Math.PI / 2;
    cuff.scale.set(1.06, 1.12, 0.92);
    cuff.castShadow = true;
    accessoryGroup.add(cuff);

    const spine = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0, 0.01, 0),
      new THREE.Vector3(-0.02, 0.16, -0.05),
      new THREE.Vector3(-0.10, 0.28, -0.18),
      new THREE.Vector3(-0.22, 0.25, -0.32),
      new THREE.Vector3(-0.30, 0.11, -0.40),
    ]);
    const sU = 28, sV = 28;
    const cPos = [], cUv = [], cIdx = [];
    const frames = spine.computeFrenetFrames(sU, false);
    for (let i = 0; i <= sU; i++) {
      const u = i / sU;
      const pt = spine.getPointAt(u);
      const N = frames.normals[i];
      const B = frames.binormals[i];
      const rad = Math.max(0.014, 0.225 * Math.pow(1 - u, 0.88));
      for (let j = 0; j <= sV; j++) {
        const ang = (j / sV) * Math.PI * 2;
        cPos.push(
          pt.x + (Math.cos(ang) * N.x + Math.sin(ang) * B.x) * rad,
          pt.y + (Math.cos(ang) * N.y + Math.sin(ang) * B.y) * rad,
          pt.z + (Math.cos(ang) * N.z + Math.sin(ang) * B.z) * rad,
        );
        cUv.push(j / sV, 1 - u);
      }
    }
    // Check winding using tangent T, N, B (right-handed T x N = B):
    // dU = T, dAng = -sin*N + cos*B -> at ang=0: T x B = -N (inward!), so reverse triangle winding (a, d, b) & (b, d, c)!
    for (let i = 0; i < sU; i++) {
      for (let j = 0; j < sV; j++) {
        const a = i * (sV + 1) + j;
        const b = (i + 1) * (sV + 1) + j;
        const c = (i + 1) * (sV + 1) + (j + 1);
        const d = i * (sV + 1) + (j + 1);
        cIdx.push(a, d, b, b, d, c);
      }
    }
    const coneGeo = new THREE.BufferGeometry();
    coneGeo.setAttribute('position', new THREE.Float32BufferAttribute(cPos, 3));
    coneGeo.setAttribute('uv', new THREE.Float32BufferAttribute(cUv, 2));
    coneGeo.setIndex(cIdx);
    coneGeo.computeVertexNormals();
    const cone = new THREE.Mesh(coneGeo, capMat);
    cone.castShadow = true;
    accessoryGroup.add(cone);

    // Fluffy cotton pom-pom at tip
    const pom = new THREE.Group();
    pom.position.set(-0.31, 0.085, -0.41);
    accessoryGroup.add(pom);
    pom.add(new THREE.Mesh(new THREE.SphereGeometry(0.068, 16, 12), cuffMat));
    const rnd = mulberry32(404);
    for (let k = 0; k < 10; k++) {
      const phi = Math.acos(1 - (2 * (k + 0.5)) / 10);
      const th = Math.PI * (1 + Math.sqrt(5)) * k;
      const puff = new THREE.Mesh(new THREE.SphereGeometry(0.032 + rnd() * 0.012, 10, 8), cuffMat);
      puff.position.set(
        Math.sin(phi) * Math.cos(th) * 0.052,
        Math.cos(phi) * 0.052,
        Math.sin(phi) * Math.sin(th) * 0.052,
      );
      pom.add(puff);
    }
  }

  // Iridescent sleeping nose bubble (single-pass physical transparency — zero heavy transmission!)
  const bubbleMat = new THREE.MeshPhysicalMaterial({
    color: pal.bubbleTint,
    emissive: new THREE.Color(pal.bubbleGlow),
    emissiveIntensity: 0.35,
    roughness: 0.05,
    metalness: 0.05,
    clearcoat: 1,
    clearcoatRoughness: 0.04,
    iridescence: 1,
    iridescenceIOR: 1.38,
    envMapIntensity: 2.0,
    transparent: true,
    opacity: 0.52,
    depthWrite: false,
  });
  const noseBubble = new THREE.Mesh(new THREE.SphereGeometry(0.088, 24, 18), bubbleMat);
  noseBubble.position.set(-0.08, 0.165, 0.515);
  root.add(noseBubble);
  const bSpec = new THREE.Mesh(
    new THREE.SphereGeometry(0.02, 10, 8),
    new THREE.MeshBasicMaterial({ color: '#ffffff', transparent: true, opacity: 0.85 }),
  );
  bSpec.position.set(0.032, 0.036, 0.045);
  noseBubble.add(bSpec);

  // Floating sleepy Zzz sprites
  const zSprites = [];
  for (let k = 0; k < 3; k++) {
    const c = makeCanvas(64, 64);
    const ctx = c.getContext('2d');
    ctx.fillStyle = '#fff0bf';
    ctx.font = '800 44px "Segoe UI", sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('z', 32, 34);
    const sp = new THREE.Sprite(
      new THREE.SpriteMaterial({ map: makeTex(c, { srgb: true }), transparent: true, opacity: 0, depthWrite: false }),
    );
    sp.scale.set(0.16, 0.16, 1);
    root.add(sp);
    zSprites.push({ sp, phase: k * 0.33 });
  }

  return {
    whaleRoot: root,
    noseBubble,
    zSprites,
    blushMat,
    baseBlushColor: new THREE.Color(pal.blush),
    accessoryGroup,
    baseAccRotZ: accessoryGroup.rotation.z,
  };
}

// ── 3. Four Sculpted Botanical Plants (ZERO Sphere-Blob Trees!) ──────────────
function buildBotanicalPlant(plantStyle, accentKey) {
  const accent = ACCENT_PALETTE_PRESETS[accentKey] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const group = new THREE.Group();
  group.name = `plant_${plantStyle}`;

  const soilMat = new THREE.MeshStandardMaterial({ color: '#2b2019', roughness: 0.96 });
  const terracottaMat = new THREE.MeshStandardMaterial({ color: accent.ceramicAccent, roughness: 0.78 });

  if (plantStyle === 'fiddle_cactus') {
    // Fluted terracotta planter + sculptural multi-arm ribbed columnar cactus with crown blossoms!
    const potPts = [
      new THREE.Vector2(0.18, 0), new THREE.Vector2(0.27, 0.14),
      new THREE.Vector2(0.29, 0.42), new THREE.Vector2(0.26, 0.46),
    ];
    const pot = new THREE.Mesh(new THREE.LatheGeometry(potPts, 28), terracottaMat);
    pot.castShadow = true; pot.receiveShadow = true;
    const rim = new THREE.Mesh(new THREE.TorusGeometry(0.275, 0.028, 12, 28), terracottaMat);
    rim.rotation.x = Math.PI / 2; rim.position.y = 0.46;
    const soil = new THREE.Mesh(new THREE.CylinderGeometry(0.24, 0.24, 0.05, 20), soilMat);
    soil.position.y = 0.43;
    group.add(pot, rim, soil);

    const cacMat = new THREE.MeshPhysicalMaterial({
      color: '#3f764b',
      roughness: 0.62,
      clearcoat: 0.18,
      sheen: 0.35,
      sheenColor: new THREE.Color('#b6e0b8'),
    });
    const ribShape = (rOuter, rInner, ribs = 8) => {
      const sh = new THREE.Shape();
      for (let i = 0; i < ribs * 2; i++) {
        const ang = (i / (ribs * 2)) * Math.PI * 2;
        const r = i % 2 === 0 ? rOuter : rInner;
        const x = Math.cos(ang) * r;
        const y = Math.sin(ang) * r;
        if (i === 0) sh.moveTo(x, y); else sh.lineTo(x, y);
      }
      sh.closePath();
      return sh;
    };

    const mainCol = new THREE.Mesh(
      new THREE.ExtrudeGeometry(ribShape(0.14, 0.105, 8), {
        depth: 1.02, bevelEnabled: true, bevelThickness: 0.04, bevelSize: 0.025, bevelSegments: 4,
      }),
      cacMat,
    );
    mainCol.rotation.x = -Math.PI / 2;
    mainCol.position.y = 0.44;
    mainCol.castShadow = true; mainCol.receiveShadow = true;
    group.add(mainCol);

    const mainCap = new THREE.Mesh(new THREE.SphereGeometry(0.125, 16, 12), cacMat);
    mainCap.scale.set(1, 0.65, 1); mainCap.position.y = 1.48;
    group.add(mainCap);

    // Two sculpted curving arms
    for (const [side, baseY, armH, yaw] of [[-1, 0.88, 0.48, 0.25], [1, 1.04, 0.38, -0.35]]) {
      const elbow = new THREE.CatmullRomCurve3([
        new THREE.Vector3(0, baseY, 0),
        new THREE.Vector3(side * 0.24, baseY + 0.04, Math.sin(yaw) * 0.12),
        new THREE.Vector3(side * 0.26, baseY + armH, Math.sin(yaw) * 0.14),
      ]);
      const arm = new THREE.Mesh(new THREE.TubeGeometry(elbow, 18, 0.078, 8, false), cacMat);
      arm.castShadow = true;
      const tip = new THREE.Mesh(new THREE.SphereGeometry(0.078, 12, 10), cacMat);
      tip.position.set(side * 0.26, baseY + armH, Math.sin(yaw) * 0.14);
      group.add(arm, tip);
    }

    // Blooming coral crown flowers on top
    const flowerMat = new THREE.MeshStandardMaterial({ color: '#f28482', roughness: 0.52 });
    const centerMat = new THREE.MeshStandardMaterial({ color: '#ffd97d', roughness: 0.45 });
    for (const [fx, fy, fz] of [[0, 1.56, 0.02], [-0.26, 1.44, 0.03], [0.26, 1.50, -0.04]]) {
      const fg = new THREE.Group();
      fg.position.set(fx, fy, fz);
      for (let p = 0; p < 6; p++) {
        const a = (p / 6) * Math.PI * 2;
        const pet = new THREE.Mesh(new THREE.SphereGeometry(0.032, 8, 6), flowerMat);
        pet.scale.set(1.2, 0.5, 0.75);
        pet.position.set(Math.cos(a) * 0.036, 0.008, Math.sin(a) * 0.036);
        fg.add(pet);
      }
      fg.add(new THREE.Mesh(new THREE.SphereGeometry(0.022, 8, 8), centerMat));
      group.add(fg);
    }
    return group;
  }

  if (plantStyle === 'olive_tree') {
    // Mediterranean matte stone urn + branching woody trunk + 52 individually sculpted slender olive leaves!
    const stoneMat = new THREE.MeshStandardMaterial({ color: '#d8d2c5', roughness: 0.88 });
    const urnPts = [
      new THREE.Vector2(0.18, 0), new THREE.Vector2(0.28, 0.18),
      new THREE.Vector2(0.30, 0.40), new THREE.Vector2(0.24, 0.50), new THREE.Vector2(0.26, 0.54),
    ];
    const urn = new THREE.Mesh(new THREE.LatheGeometry(urnPts, 28), stoneMat);
    urn.castShadow = true; urn.receiveShadow = true;
    const soil = new THREE.Mesh(new THREE.CylinderGeometry(0.22, 0.22, 0.05, 18), soilMat);
    soil.position.y = 0.49;
    group.add(urn, soil);

    const barkMat = new THREE.MeshStandardMaterial({ color: '#78624d', roughness: 0.90 });
    const trunkCurve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0, 0.48, 0),
      new THREE.Vector3(0.04, 0.82, 0.02),
      new THREE.Vector3(-0.02, 1.15, -0.01),
    ]);
    const trunk = new THREE.Mesh(new THREE.TubeGeometry(trunkCurve, 16, 0.042, 10, false), barkMat);
    trunk.castShadow = true;
    group.add(trunk);

    // Slender lance-shaped olive leaf blade
    const lShape = new THREE.Shape();
    lShape.moveTo(0, 0);
    lShape.bezierCurveTo(0.036, 0.05, 0.034, 0.13, 0, 0.19);
    lShape.bezierCurveTo(-0.034, 0.13, -0.036, 0.05, 0, 0);
    const lGeo = new THREE.ShapeGeometry(lShape, 8);
    const lp = lGeo.attributes.position;
    for (let i = 0; i < lp.count; i++) lp.setZ(i, -lp.getY(i) * lp.getY(i) * 0.45);
    lGeo.computeVertexNormals();

    const leafShades = ['#6d8c69', '#7d9c78', '#5c7a5a', '#8aa684'].map((c) => new THREE.MeshPhysicalMaterial({
      color: c, roughness: 0.58, sheen: 0.4, sheenColor: new THREE.Color('#dce8d8'), side: THREE.DoubleSide,
    }));
    const oliveMat = new THREE.MeshPhysicalMaterial({ color: '#455936', roughness: 0.32, clearcoat: 0.5 });

    const boughs = [
      [[0, 1.08, 0], [0.22, 1.32, 0.16], [0.34, 1.54, 0.24]],
      [[0, 1.12, 0], [-0.24, 1.36, 0.12], [-0.36, 1.58, 0.18]],
      [[0, 1.10, 0], [0.10, 1.38, -0.24], [0.16, 1.62, -0.34]],
      [[0, 1.14, 0], [-0.14, 1.44, -0.20], [-0.18, 1.72, -0.22]],
      [[0, 1.15, 0], [0.02, 1.48, 0.04], [0.04, 1.78, 0.02]],
    ];
    const rnd = mulberry32(8123);
    boughs.forEach((pts, bi) => {
      const bc = new THREE.CatmullRomCurve3(pts.map((p) => new THREE.Vector3(...p)));
      const bMesh = new THREE.Mesh(new THREE.TubeGeometry(bc, 12, 0.018, 7, false), barkMat);
      bMesh.castShadow = true;
      group.add(bMesh);
      for (let k = 0; k < 11; k++) {
        const u = 0.28 + (k / 10) * 0.72;
        const p = bc.getPoint(u);
        const leaf = new THREE.Mesh(lGeo, leafShades[(bi + k) % leafShades.length]);
        leaf.position.copy(p);
        leaf.rotation.set(0.35 + rnd() * 0.85, (k * 1.9) + bi, (rnd() - 0.5) * 0.7);
        leaf.scale.setScalar(0.85 + rnd() * 0.45);
        leaf.castShadow = true;
        group.add(leaf);
        if (k === 5 || k === 8) {
          const fruit = new THREE.Mesh(new THREE.SphereGeometry(0.022, 8, 6), oliveMat);
          fruit.scale.set(0.85, 1.25, 0.85);
          fruit.position.copy(p).add(new THREE.Vector3(0, -0.03, 0));
          group.add(fruit);
        }
      }
    });
    return group;
  }

  if (plantStyle === 'bonsai_pine') {
    // Shallow glazed ceramic bonsai tray + dramatic windswept S-trunk + tiered flat pine needle fan pads!
    const trayMat = new THREE.MeshPhysicalMaterial({ color: '#394b59', roughness: 0.34, clearcoat: 0.55 });
    const tray = new THREE.Mesh(new RoundedBoxGeometry(0.68, 0.16, 0.48, 3, 0.02), trayMat);
    tray.position.y = 0.11; tray.castShadow = true; tray.receiveShadow = true;
    group.add(tray);
    for (const [fx, fz] of [[-0.26, -0.17], [0.26, -0.17], [-0.26, 0.17], [0.26, 0.17]]) {
      const foot = new THREE.Mesh(new THREE.BoxGeometry(0.07, 0.04, 0.07), trayMat);
      foot.position.set(fx, 0.02, fz);
      group.add(foot);
    }
    // Moss mound & smooth river pebbles
    const moss = new THREE.Mesh(
      new THREE.SphereGeometry(0.28, 18, 12),
      new THREE.MeshStandardMaterial({ color: '#4c7344', roughness: 0.94 }),
    );
    moss.scale.set(1.05, 0.22, 0.72); moss.position.y = 0.18;
    group.add(moss);

    const barkMat = new THREE.MeshStandardMaterial({ color: '#614836', roughness: 0.92 });
    const sCurve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(-0.08, 0.18, 0.02),
      new THREE.Vector3(-0.18, 0.48, 0.06),
      new THREE.Vector3(0.08, 0.82, -0.04),
      new THREE.Vector3(-0.06, 1.12, 0.02),
      new THREE.Vector3(0.06, 1.32, 0),
    ]);
    // Tapered sculptural bonsai trunk
    const trunk = new THREE.Mesh(new THREE.TubeGeometry(sCurve, 26, 0.048, 10, false), barkMat);
    trunk.castShadow = true;
    group.add(trunk);

    // Sculpted layered pine needle frond fan (flat curved starburst blades, NOT spheres!)
    const frondShape = new THREE.Shape();
    frondShape.moveTo(0, 0);
    for (let i = 0; i <= 10; i++) {
      const a = -0.95 + (i / 10) * 1.90;
      const r = i % 2 === 0 ? 0.19 : 0.125;
      frondShape.lineTo(Math.sin(a) * r, Math.cos(a) * r);
    }
    frondShape.closePath();
    const frondGeo = new THREE.ShapeGeometry(frondShape, 4);
    frondGeo.rotateX(-Math.PI / 2);

    const pineMats = ['#2a5738', '#336942', '#234a30'].map((c) => new THREE.MeshStandardMaterial({
      color: c, roughness: 0.74, side: THREE.DoubleSide,
    }));

    const pads = [
      { branchFrom: [-0.14, 0.56, 0.04], pos: [-0.36, 0.68, 0.12], sc: 1.05 },
      { branchFrom: [0.06, 0.84, -0.03], pos: [0.34, 0.94, -0.08], sc: 1.12 },
      { branchFrom: [-0.04, 1.08, 0.02], pos: [-0.26, 1.18, -0.14], sc: 0.92 },
      { branchFrom: [0.05, 1.28, 0], pos: [0.08, 1.38, 0.02], sc: 1.18 },
    ];
    pads.forEach((pad, pi) => {
      const bc = new THREE.CatmullRomCurve3([
        new THREE.Vector3(...pad.branchFrom),
        new THREE.Vector3((pad.branchFrom[0] + pad.pos[0]) * 0.5, pad.pos[1] - 0.04, (pad.branchFrom[2] + pad.pos[2]) * 0.5),
        new THREE.Vector3(...pad.pos),
      ]);
      const br = new THREE.Mesh(new THREE.TubeGeometry(bc, 10, 0.018, 7, false), barkMat);
      br.castShadow = true;
      group.add(br);

      const cluster = new THREE.Group();
      cluster.position.set(...pad.pos);
      for (let layer = 0; layer < 3; layer++) {
        for (let k = 0; k < 5; k++) {
          const f = new THREE.Mesh(frondGeo, pineMats[(pi + layer + k) % pineMats.length]);
          f.rotation.y = (k / 5) * Math.PI * 2 + layer * 0.45;
          f.rotation.x = -0.14 - layer * 0.06;
          f.position.y = layer * 0.038;
          f.scale.setScalar(pad.sc * (1 - layer * 0.18));
          f.castShadow = true; f.receiveShadow = true;
          cluster.add(f);
        }
      }
      group.add(cluster);
    });
    return group;
  }

  // Default: sculpted Monstera deliciosa (exact masterpiece craftsmanship!)
  const basketMat = createKnitMaterial('#b8956a', '#ebd3b2', [8, 4]);
  const potPts = [
    new THREE.Vector2(0.22, 0), new THREE.Vector2(0.32, 0.16),
    new THREE.Vector2(0.34, 0.36), new THREE.Vector2(0.28, 0.50), new THREE.Vector2(0.25, 0.52),
  ];
  const basket = new THREE.Mesh(new THREE.LatheGeometry(potPts, 28), basketMat);
  basket.castShadow = true; basket.receiveShadow = true;
  const rim = new THREE.Mesh(new THREE.TorusGeometry(0.26, 0.032, 12, 28), terracottaMat);
  rim.rotation.x = Math.PI / 2; rim.position.y = 0.52;
  const soil = new THREE.Mesh(new THREE.CylinderGeometry(0.245, 0.245, 0.05, 20), soilMat);
  soil.position.y = 0.49;
  group.add(basket, rim, soil);

  function buildMonsteraLeafGeo(scale = 1) {
    const sh = new THREE.Shape();
    sh.moveTo(0, 0);
    sh.bezierCurveTo(0.14, -0.02, 0.26, 0.06, 0.28, 0.18);
    sh.lineTo(0.14, 0.21); sh.lineTo(0.29, 0.25);
    sh.bezierCurveTo(0.31, 0.34, 0.28, 0.43, 0.25, 0.48);
    sh.lineTo(0.13, 0.46); sh.lineTo(0.22, 0.53);
    sh.bezierCurveTo(0.16, 0.64, 0.06, 0.72, 0, 0.76);
    sh.bezierCurveTo(-0.06, 0.72, -0.16, 0.64, -0.22, 0.53);
    sh.lineTo(-0.13, 0.46); sh.lineTo(-0.25, 0.48);
    sh.bezierCurveTo(-0.28, 0.43, -0.31, 0.34, -0.29, 0.25);
    sh.lineTo(-0.14, 0.21); sh.lineTo(-0.28, 0.18);
    sh.bezierCurveTo(-0.26, 0.06, -0.14, -0.02, 0, 0);
    const geo = new THREE.ShapeGeometry(sh, 14);
    const p = geo.attributes.position;
    for (let i = 0; i < p.count; i++) {
      const gx = p.getX(i) * scale;
      const gy = p.getY(i) * scale;
      p.setXYZ(i, gx, -gy * gy * 0.46 + Math.abs(gx) * 0.22, gy);
    }
    geo.computeVertexNormals();
    return geo;
  }

  const stemMat = new THREE.MeshStandardMaterial({ color: '#39613a', roughness: 0.65 });
  const greens = ['#2c5935', '#34693e', '#264f30', '#3d7446'];
  const leaves = [
    { yaw: 0.2, h: 0.92, reach: 0.42, sc: 0.88, tilt: 0.28 },
    { yaw: 1.05, h: 1.18, reach: 0.34, sc: 0.96, tilt: 0.20 },
    { yaw: 1.95, h: 1.04, reach: 0.44, sc: 0.85, tilt: 0.32 },
    { yaw: 2.85, h: 0.84, reach: 0.46, sc: 0.80, tilt: 0.38 },
    { yaw: 3.72, h: 1.24, reach: 0.28, sc: 0.92, tilt: 0.16 },
    { yaw: 4.55, h: 0.96, reach: 0.42, sc: 0.84, tilt: 0.30 },
    { yaw: 5.45, h: 0.78, reach: 0.45, sc: 0.76, tilt: 0.40 },
    { yaw: 0.62, h: 1.38, reach: 0.18, sc: 0.78, tilt: 0.12 },
    { yaw: 3.25, h: 0.68, reach: 0.36, sc: 0.68, tilt: 0.44 },
  ];
  leaves.forEach((lf, idx) => {
    const cx = Math.cos(lf.yaw), cz = Math.sin(lf.yaw);
    const curve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(cx * 0.04, 0.48, cz * 0.04),
      new THREE.Vector3(cx * lf.reach * 0.45, 0.48 + lf.h * 0.58, cz * lf.reach * 0.45),
      new THREE.Vector3(cx * lf.reach, 0.48 + lf.h, cz * lf.reach),
    ]);
    const stem = new THREE.Mesh(new THREE.TubeGeometry(curve, 14, 0.014, 7, false), stemMat);
    stem.castShadow = true;
    group.add(stem);

    const leafMat = new THREE.MeshPhysicalMaterial({
      color: greens[idx % greens.length],
      roughness: 0.44,
      metalness: 0.02,
      clearcoat: 0.32,
      clearcoatRoughness: 0.45,
      side: THREE.DoubleSide,
    });
    const leaf = new THREE.Mesh(buildMonsteraLeafGeo(lf.sc), leafMat);
    leaf.position.set(cx * lf.reach, 0.48 + lf.h, cz * lf.reach);
    leaf.rotation.order = 'YXZ';
    leaf.rotation.y = Math.atan2(cx, cz);
    leaf.rotation.x = lf.tilt;
    leaf.castShadow = true; leaf.receiveShadow = true;
    group.add(leaf);
  });

  return group;
}

// ── 4. Geek Dual-Monitor Desk + Banker Lamp + Latte + Calendar ────────────────
function buildGeekDesk(parent, deskSlot, config) {
  const { dna, serialNo, handle, daysTogether, starLit } = config;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;
  const accent = ACCENT_PALETTE_PRESETS[dna.accentPalette] || ACCENT_PALETTE_PRESETS.terracotta_oat;

  const desk = new THREE.Group();
  desk.position.set(...deskSlot.pos);
  desk.rotation.y = deskSlot.rotY;
  parent.add(desk);

  const midWood = createWoodMaterial(dna.theme, { dark: false, roughness: 0.36 });
  const darkWood = createWoodMaterial(dna.theme, { dark: true, roughness: 0.40 });
  const drawerMat = new THREE.MeshStandardMaterial({ color: theme.deskDrawerColor, roughness: 0.65 });
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.25, metalness: 0.90 });
  const darkMetal = new THREE.MeshStandardMaterial({ color: '#1b1e26', roughness: 0.45, metalness: 0.35 });

  const deskH = 0.92;
  const top = new THREE.Mesh(new RoundedBoxGeometry(2.16, 0.068, 0.96, 4, 0.018), midWood);
  top.position.set(0, deskH - 0.034, 0);
  top.castShadow = true; top.receiveShadow = true;
  desk.add(top);

  for (const lz of [-0.36, 0.36]) {
    const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.036, 0.024, deskH - 0.06, 12), darkWood);
    leg.position.set(-0.92, (deskH - 0.06) / 2, lz);
    leg.castShadow = true;
    const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.027, 0.024, 0.10, 12), brassMat);
    cap.position.set(-0.92, 0.05, lz);
    desk.add(leg, cap);
  }
  const rail = new THREE.Mesh(new THREE.BoxGeometry(1.32, 0.08, 0.04), darkWood);
  rail.position.set(-0.30, deskH - 0.10, -0.36);
  desk.add(rail);

  const pedestal = new THREE.Mesh(new RoundedBoxGeometry(0.62, deskH - 0.07, 0.84, 3, 0.015), drawerMat);
  pedestal.position.set(0.70, (deskH - 0.07) / 2, 0);
  pedestal.castShadow = true; pedestal.receiveShadow = true;
  desk.add(pedestal);
  for (let i = 0; i < 3; i++) {
    const dy = 0.18 + i * 0.255;
    const face = new THREE.Mesh(new RoundedBoxGeometry(0.56, 0.22, 0.03, 2, 0.008), drawerMat);
    face.position.set(0.70, dy, 0.422);
    const pull = new THREE.Mesh(new RoundedBoxGeometry(0.14, 0.018, 0.028, 2, 0.005), brassMat);
    pull.position.set(0.70, dy + 0.01, 0.445);
    desk.add(face, pull);
  }

  // Desk mat
  const matMesh = new THREE.Mesh(
    new RoundedBoxGeometry(1.20, 0.012, 0.50, 2, 0.005),
    new THREE.MeshStandardMaterial({ color: accent.deskMat, roughness: 0.72, metalness: 0.05 }),
  );
  matMesh.position.set(-0.14, deskH + 0.006, 0.10);
  matMesh.receiveShadow = true;
  desk.add(matMesh);

  // Main horizontal DSH-Go terminal monitor
  const mainMonCtrl = createTerminalScreen({ serialNo, githubId: config.githubId, handle, daysTogether, starLit, themeKey: dna.theme });
  const mon1 = new THREE.Group();
  mon1.position.set(-0.16, deskH, -0.22);
  desk.add(mon1);
  const m1Base = new THREE.Mesh(new RoundedBoxGeometry(0.32, 0.016, 0.20, 2, 0.005), darkMetal);
  m1Base.position.y = 0.008;
  const m1Neck = new THREE.Mesh(new THREE.BoxGeometry(0.055, 0.26, 0.028), darkMetal);
  m1Neck.position.set(0, 0.14, -0.04);
  const m1Frame = new THREE.Mesh(new RoundedBoxGeometry(0.96, 0.56, 0.032, 3, 0.01), darkMetal);
  m1Frame.position.set(0, 0.44, 0); m1Frame.castShadow = true;
  const m1Screen = new THREE.Mesh(
    new THREE.PlaneGeometry(0.91, 0.51),
    new THREE.MeshStandardMaterial({
      map: mainMonCtrl.texture,
      emissiveMap: mainMonCtrl.texture,
      emissive: new THREE.Color('#ffffff'),
      emissiveIntensity: 0.90,
      roughness: 0.64,
      metalness: 0.02,
    }),
  );
  m1Screen.position.set(0, 0.44, 0.018);
  mon1.add(m1Base, m1Neck, m1Frame, m1Screen);

  // Vertical Deepy chat side-monitor
  const mon2 = new THREE.Group();
  mon2.position.set(0.49, deskH, -0.14);
  mon2.rotation.y = -0.34;
  desk.add(mon2);
  const m2Base = new THREE.Mesh(new RoundedBoxGeometry(0.18, 0.014, 0.15, 2, 0.004), darkMetal);
  m2Base.position.y = 0.007;
  const m2Neck = new THREE.Mesh(new THREE.BoxGeometry(0.036, 0.24, 0.022), darkMetal);
  m2Neck.position.set(0, 0.13, -0.025);
  const m2Frame = new THREE.Mesh(new RoundedBoxGeometry(0.35, 0.56, 0.028, 3, 0.008), darkMetal);
  m2Frame.position.set(0, 0.42, 0); m2Frame.castShadow = true;
  const chatTex = createChatScreen({ serialNo, handle, daysTogether, starLit });
  const m2Screen = new THREE.Mesh(
    new THREE.PlaneGeometry(0.315, 0.52),
    new THREE.MeshStandardMaterial({
      map: chatTex,
      emissiveMap: chatTex,
      emissive: new THREE.Color('#ffffff'),
      emissiveIntensity: 0.86,
      roughness: 0.64,
      metalness: 0.02,
    }),
  );
  m2Screen.position.set(0, 0.42, 0.016);
  mon2.add(m2Base, m2Neck, m2Frame, m2Screen);

  // 65% mechanical keyboard & mouse
  const kb = new THREE.Group();
  kb.position.set(-0.20, deskH + 0.012, 0.14);
  desk.add(kb);
  const kbBody = new THREE.Mesh(
    new RoundedBoxGeometry(0.50, 0.026, 0.175, 2, 0.006),
    new THREE.MeshStandardMaterial({ color: '#e5ddd0', roughness: 0.52 }),
  );
  kbBody.position.y = 0.013; kbBody.castShadow = true;
  const kbGlow = new THREE.Mesh(new THREE.BoxGeometry(0.49, 0.006, 0.17), new THREE.MeshBasicMaterial({ color: '#ffb86c' }));
  kbGlow.position.y = 0.004;
  kb.add(kbBody, kbGlow);

  const keyLight = new THREE.MeshStandardMaterial({ color: '#f6f1e8', roughness: 0.58 });
  const keyMod = new THREE.MeshStandardMaterial({ color: accent.secondaryFabric, roughness: 0.55 });
  const keyEsc = new THREE.MeshStandardMaterial({ color: accent.ceramicAccent, roughness: 0.52 });
  for (let row = 0; row < 5; row++) {
    const kz = -0.062 + row * 0.031;
    const cols = row === 4 ? 8 : 13;
    for (let col = 0; col < cols; col++) {
      let kw = 0.026;
      let kx = -0.215 + col * 0.0355;
      if (row === 4 && col === 3) { kw = 0.13; kx = -0.03; }
      else if (row === 4 && col > 3) kx += 0.10;
      const mat = row === 0 && col === 0 ? keyEsc : (col === 0 || col === cols - 1 ? keyMod : keyLight);
      const cap = new THREE.Mesh(new RoundedBoxGeometry(kw, 0.014, 0.024, 1, 0.003), mat);
      cap.position.set(kx, 0.03, kz);
      kb.add(cap);
    }
  }
  const mouse = new THREE.Mesh(new RoundedBoxGeometry(0.082, 0.032, 0.125, 3, 0.014), keyLight);
  mouse.position.set(0.24, deskH + 0.028, 0.15); mouse.castShadow = true;
  desk.add(mouse);

  // Banker desk lamp (shade dynamically colored by accentPalette!)
  const lamp = new THREE.Group();
  lamp.position.set(-0.84, deskH, -0.22);
  lamp.rotation.y = 0.48;
  desk.add(lamp);
  const lBase = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.13, 0.042, 22), brassMat);
  lBase.position.y = 0.021; lBase.castShadow = true;
  const lStem = new THREE.Mesh(new THREE.CylinderGeometry(0.015, 0.018, 0.36, 12), brassMat);
  lStem.position.set(0, 0.20, -0.03); lStem.rotation.x = -0.18;
  const lJoint = new THREE.Mesh(new THREE.SphereGeometry(0.028, 12, 10), brassMat);
  lJoint.position.set(0, 0.37, -0.06);
  const lArm = new THREE.Mesh(new THREE.CylinderGeometry(0.013, 0.015, 0.28, 12), brassMat);
  lArm.position.set(0, 0.44, 0.06); lArm.rotation.x = 1.05;
  const shadeMat = new THREE.MeshPhysicalMaterial({
    color: accent.lampShade,
    emissive: new THREE.Color(accent.lampShadeGlow),
    emissiveIntensity: 0.45,
    roughness: 0.16,
    metalness: 0.05,
    clearcoat: 0.85,
    side: THREE.DoubleSide,
  });
  const shade = new THREE.Mesh(new THREE.ConeGeometry(0.145, 0.14, 24, 1, true), shadeMat);
  shade.position.set(0, 0.47, 0.18); shade.rotation.x = 0.26; shade.castShadow = true;
  const deskBulbMat = new THREE.MeshStandardMaterial({
    color: '#fff4d2',
    emissive: new THREE.Color('#ffb54f'),
    emissiveIntensity: 1.9,
    toneMapped: false,
  });
  const bulb = new THREE.Mesh(new THREE.SphereGeometry(0.042, 14, 12), deskBulbMat);
  bulb.position.set(0, 0.425, 0.17);
  // Warm amber pool decal cast onto the desk directly beneath the banker lamp
  const deskPoolMat = createSoftGlowMaterial('#ffb04d', 0.34);
  const deskPool = new THREE.Mesh(new THREE.PlaneGeometry(1.12, 0.92), deskPoolMat);
  deskPool.rotation.x = -Math.PI / 2;
  deskPool.position.set(0, 0.015, 0.14);
  deskPool.userData.nonInteractive = true;
  lamp.add(lBase, lStem, lJoint, lArm, shade, bulb, deskPool);

  // Hot heart-latte mug + steam + chocolate chip cookies
  const coffee = new THREE.Group();
  coffee.position.set(0.64, deskH, 0.22);
  desk.add(coffee);
  const coaster = new THREE.Mesh(
    new THREE.CylinderGeometry(0.088, 0.088, 0.01, 20),
    new THREE.MeshStandardMaterial({ color: '#9c7149', roughness: 0.90 }),
  );
  coaster.position.y = 0.005;
  const mugMat = new THREE.MeshPhysicalMaterial({ color: accent.mugGlaze, roughness: 0.24, clearcoat: 0.6 });
  const mug = new THREE.Mesh(new THREE.CylinderGeometry(0.068, 0.058, 0.125, 22), mugMat);
  mug.position.y = 0.072; mug.castShadow = true;
  const handleMesh = new THREE.Mesh(new THREE.TorusGeometry(0.036, 0.011, 10, 18, Math.PI), mugMat);
  handleMesh.position.set(0.066, 0.072, 0); handleMesh.rotation.z = -Math.PI / 2;
  const latte = new THREE.Mesh(
    new THREE.CircleGeometry(0.061, 22),
    new THREE.MeshStandardMaterial({ map: createLatteArtTexture(), roughness: 0.32 }),
  );
  latte.rotation.x = -Math.PI / 2; latte.position.y = 0.128;
  coffee.add(coaster, mug, handleMesh, latte);

  const steamMats = [];
  for (let i = 0; i < 3; i++) {
    const sm = createSteamMaterial();
    sm.uniforms.uPhase.value = i * 2.1;
    const plane = new THREE.Mesh(new THREE.PlaneGeometry(0.058, 0.34, 4, 16), sm);
    plane.position.set((i - 1) * 0.018, 0.30, i === 1 ? 0.012 : -0.01);
    plane.rotation.y = i * 0.95;
    coffee.add(plane);
    steamMats.push(sm);
  }

  const plate = new THREE.Mesh(new THREE.CylinderGeometry(0.115, 0.085, 0.016, 22), mugMat);
  plate.position.set(0.22, 0.008, -0.04); plate.castShadow = true;
  coffee.add(plate);
  const cookieMat = new THREE.MeshStandardMaterial({ color: '#c4864b', roughness: 0.82 });
  const chipMat = new THREE.MeshStandardMaterial({ color: '#3b2012', roughness: 0.35 });
  for (const [cx, cy, cz, rz] of [[0.19, 0.025, -0.03, 0], [0.24, 0.036, -0.06, 0.22]]) {
    const ck = new THREE.Mesh(new THREE.CylinderGeometry(0.052, 0.056, 0.018, 16), cookieMat);
    ck.position.set(cx, cy, cz); ck.rotation.z = rz; ck.castShadow = true;
    for (const [dx, dz] of [[-0.02, -0.015], [0.018, -0.02], [0.005, 0.022], [-0.022, 0.018]]) {
      const ch = new THREE.Mesh(new THREE.SphereGeometry(0.008, 6, 6), chipMat);
      ch.position.set(dx, 0.009, dz);
      ck.add(ch);
    }
    coffee.add(ck);
  }

  // Flip calendar with real daysTogether & current date (never clipped by rings!)
  const cal = new THREE.Group();
  cal.position.set(0.86, deskH, -0.18);
  cal.rotation.y = -0.42;
  desk.add(cal);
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

  // Open dot-grid notebook & brass fountain pen
  const sidePage = new THREE.MeshStandardMaterial({ color: '#e6dccb', roughness: 0.85 });
  const notebook = new THREE.Mesh(new THREE.BoxGeometry(0.32, 0.018, 0.22), [
    sidePage, sidePage,
    new THREE.MeshStandardMaterial({ map: createNotebookTexture(), roughness: 0.82 }),
    new THREE.MeshStandardMaterial({ color: '#5c3c28', roughness: 0.75 }),
    sidePage, sidePage,
  ]);
  notebook.position.set(-0.86, deskH + 0.01, 0.22); notebook.rotation.y = 0.24; notebook.castShadow = true;
  const pen = new THREE.Mesh(new THREE.CylinderGeometry(0.007, 0.005, 0.20, 8), brassMat);
  pen.rotation.z = Math.PI / 2; pen.rotation.y = -0.35;
  pen.position.set(-0.78, deskH + 0.025, 0.24);
  desk.add(notebook, pen);

  // Compute world position of the desk lamp bulb & monitor glow so dynamic lights follow EVERY layout!
  desk.updateMatrixWorld(true);
  const deskLampWorld = new THREE.Vector3(-0.84, deskH + 0.42, -0.08).applyMatrix4(desk.matrixWorld);
  const monitorWorld = new THREE.Vector3(0.0, deskH + 0.36, 0.28).applyMatrix4(desk.matrixWorld);

  return {
    desk,
    zoneGroup: desk,
    trophySlot: { pos: [-0.58, deskH + 0.012, -0.02], rotY: 0.26 },
    mainMonCtrl,
    steamMats,
    deskBulbMat,
    shadeMat,
    deskPoolMat,
    deskLampWorld,
    monitorWorld,
  };
}

// ── 5. Four Signature Hero Props (`heroProp`) ────────────────────────────────
function buildHeroProp(parent, layout, config) {
  const { dna, serialNo, starLit } = config;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;
  const accent = ACCENT_PALETTE_PRESETS[dna.accentPalette] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const midWood = createWoodMaterial(dna.theme, { dark: false, roughness: 0.38 });
  const darkWood = createWoodMaterial(dna.theme, { dark: true, roughness: 0.36 });
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.24, metalness: 0.90 });

  let vinylDisc = null;
  let arcadeScreenCtrl = null;
  let shipGroup = null;
  let scopeTube = null;

  if (dna.heroProp === 'vinyl_turntable') {
    const g = new THREE.Group();
    g.name = 'vinyl_turntable';
    g.position.set(...layout.heroTabletopSlot.pos);
    g.rotation.y = layout.heroTabletopSlot.rotY;
    parent.add(g);

    const aluMat = new THREE.MeshStandardMaterial({ color: '#d2d6de', roughness: 0.25, metalness: 0.88 });
    const acrylicMat = new THREE.MeshPhysicalMaterial({
      color: '#eef5ff', roughness: 0.06, metalness: 0.05, clearcoat: 1,
      envMapIntensity: 1.8, transparent: true, opacity: 0.24, depthWrite: false, side: THREE.DoubleSide,
    });

    const plinth = new THREE.Mesh(new RoundedBoxGeometry(0.62, 0.09, 0.48, 3, 0.012), midWood);
    plinth.position.y = 0.045; plinth.castShadow = true; plinth.receiveShadow = true;
    const platter = new THREE.Mesh(new THREE.CylinderGeometry(0.195, 0.20, 0.02, 32), aluMat);
    platter.position.set(-0.06, 0.098, 0.01);

    const labelTex = createVinylLabelTexture({ serialNo, starLit, accentKey: dna.accentPalette });
    const discSide = new THREE.MeshStandardMaterial({ color: '#111216', roughness: 0.30 });
    vinylDisc = new THREE.Mesh(new THREE.CylinderGeometry(0.188, 0.188, 0.008, 36), [
      discSide,
      new THREE.MeshStandardMaterial({ map: labelTex, roughness: 0.28, metalness: 0.18 }),
      discSide,
    ]);
    vinylDisc.position.set(-0.06, 0.112, 0.01);

    const pivot = new THREE.Mesh(new THREE.CylinderGeometry(0.036, 0.042, 0.05, 16), aluMat);
    pivot.position.set(0.21, 0.115, -0.14);
    const tonearmPivot = new THREE.Group();
    tonearmPivot.position.set(0.21, 0, -0.14);
    const arm = new THREE.Mesh(new THREE.CylinderGeometry(0.007, 0.007, 0.30, 8), aluMat);
    arm.rotation.x = Math.PI / 2; arm.rotation.z = 0.44; arm.position.set(-0.07, 0.138, 0.12);
    const cart = new THREE.Mesh(new THREE.BoxGeometry(0.026, 0.018, 0.042), new THREE.MeshStandardMaterial({ color: '#c44b3f', roughness: 0.4 }));
    cart.position.set(-0.135, 0.13, 0.235);
    tonearmPivot.add(arm, cart);
    const vinylLedMat = new THREE.MeshBasicMaterial({ color: '#ffae42' });
    const led = new THREE.Mesh(new THREE.SphereGeometry(0.011, 8, 8), vinylLedMat);
    led.position.set(0.24, 0.092, 0.18);
    const lid = new THREE.Mesh(new THREE.BoxGeometry(0.60, 0.014, 0.46), acrylicMat);
    lid.position.set(0, 0.29, -0.34); lid.rotation.x = -0.92;
    g.add(plinth, platter, vinylDisc, pivot, tonearmPivot, led, lid);

    // Leaning color-matched vinyl sleeves (only if cabinet is wide enough!)
    if (layout.primaryCabinet.model === 'cabinet_medium') {
      accent.vinylSleeves.forEach((col, i) => {
        const sl = new THREE.Mesh(
          new RoundedBoxGeometry(0.018, 0.34, 0.34, 1, 0.003),
          new THREE.MeshStandardMaterial({ color: col, roughness: 0.72 }),
        );
        sl.position.set(0.42 + i * 0.034, 0.168, -0.02);
        sl.rotation.z = -0.14; sl.castShadow = true;
        g.add(sl);
      });
    }
    g.updateMatrixWorld(true);
    const vinylWorldPos = new THREE.Vector3(-0.06, 0.20, 0.01).applyMatrix4(g.matrixWorld);
    return {
      isFloorHero: false,
      vinylDisc,
      vinylTonearm: tonearmPivot,
      vinylLedMat,
      vinylWorldPos,
      arcadeScreenCtrl,
      shipGroup,
      scopeTube,
    };
  }

  if (dna.heroProp === 'ship_bottle') {
    const g = new THREE.Group();
    g.name = 'hero_ship_bottle';
    g.position.set(...layout.heroTabletopSlot.pos);
    g.rotation.y = layout.heroTabletopSlot.rotY;
    parent.add(g);

    // Mahogany cradle stand
    const base = new THREE.Mesh(new RoundedBoxGeometry(0.56, 0.045, 0.26, 3, 0.01), darkWood);
    base.position.y = 0.022; base.castShadow = true; base.receiveShadow = true;
    g.add(base);
    for (const cx of [-0.18, 0.18]) {
      const cr = new THREE.Mesh(new RoundedBoxGeometry(0.045, 0.13, 0.20, 2, 0.008), darkWood);
      cr.position.set(cx, 0.09, 0); cr.castShadow = true;
      g.add(cr);
    }

    // Sea waves inside bottle
    const sea = new THREE.Mesh(
      new THREE.CylinderGeometry(0.125, 0.125, 0.44, 24, 1, false, 0, Math.PI),
      new THREE.MeshPhysicalMaterial({ color: '#1b5d85', roughness: 0.22, clearcoat: 0.8 }),
    );
    sea.rotation.z = Math.PI / 2;
    sea.rotation.x = Math.PI;
    sea.position.set(-0.02, 0.21, 0);
    g.add(sea);

    // Sculpted miniature 3-masted sailboat inside
    shipGroup = new THREE.Group();
    shipGroup.position.set(-0.02, 0.215, 0);
    g.add(shipGroup);
    const hull = new THREE.Mesh(new RoundedBoxGeometry(0.28, 0.055, 0.08, 3, 0.018), midWood);
    hull.position.y = 0.015;
    shipGroup.add(hull);
    const sailMat = new THREE.MeshStandardMaterial({ color: '#fbf4e4', roughness: 0.82, side: THREE.DoubleSide });
    for (const [mx, mh, sw] of [[-0.08, 0.12, 0.06], [0, 0.15, 0.075], [0.08, 0.11, 0.055]]) {
      const mast = new THREE.Mesh(new THREE.CylinderGeometry(0.005, 0.006, mh, 6), darkWood);
      mast.position.set(mx, 0.03 + mh / 2, 0);
      const sail = new THREE.Mesh(new THREE.PlaneGeometry(sw, mh * 0.65, 4, 4), sailMat);
      sail.position.set(mx + 0.008, 0.04 + mh * 0.55, 0);
      sail.rotation.y = Math.PI / 2;
      shipGroup.add(mast, sail);
    }

    // Clear physical glass bottle shell + cork stopper
    const bottleMat = new THREE.MeshPhysicalMaterial({
      color: '#d8f4f0', roughness: 0.06, metalness: 0.02, clearcoat: 1,
      envMapIntensity: 2.0, transparent: true, opacity: 0.30, depthWrite: false, side: THREE.DoubleSide,
    });
    const body = new THREE.Mesh(new THREE.CylinderGeometry(0.145, 0.145, 0.46, 28), bottleMat);
    body.rotation.z = Math.PI / 2; body.position.set(-0.02, 0.23, 0);
    const shoulder = new THREE.Mesh(new THREE.CylinderGeometry(0.052, 0.145, 0.10, 24), bottleMat);
    shoulder.rotation.z = -Math.PI / 2; shoulder.position.set(0.26, 0.23, 0);
    const neck = new THREE.Mesh(new THREE.CylinderGeometry(0.052, 0.052, 0.10, 20), bottleMat);
    neck.rotation.z = Math.PI / 2; neck.position.set(0.35, 0.23, 0);
    const cork = new THREE.Mesh(
      new THREE.CylinderGeometry(0.046, 0.040, 0.07, 16),
      new THREE.MeshStandardMaterial({ color: '#b58758', roughness: 0.92 }),
    );
    cork.rotation.z = Math.PI / 2; cork.position.set(0.41, 0.23, 0);
    const brassRing = new THREE.Mesh(new THREE.TorusGeometry(0.056, 0.009, 8, 20), brassMat);
    brassRing.rotation.y = Math.PI / 2; brassRing.position.set(0.39, 0.23, 0);
    g.add(body, shoulder, neck, cork, brassRing);

    return { isFloorHero: false, vinylDisc, arcadeScreenCtrl, shipGroup, scopeTube };
  }

  // For floor hero props (`brass_telescope` and `retro_arcade`), dress the tabletop slot nicely with a brass armillary + leather books
  const tabletopAcc = new THREE.Group();
  tabletopAcc.position.set(...layout.heroTabletopSlot.pos);
  tabletopAcc.rotation.y = layout.heroTabletopSlot.rotY;
  parent.add(tabletopAcc);
  const orbBase = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.14, 0.045, 20), darkWood);
  orbBase.position.y = 0.022;
  const ring1 = new THREE.Mesh(new THREE.TorusGeometry(0.14, 0.011, 10, 28), brassMat);
  ring1.position.y = 0.20;
  const ring2 = ring1.clone(); ring2.rotation.y = Math.PI / 2;
  const core = new THREE.Mesh(
    new THREE.IcosahedronGeometry(0.045, 0),
    new THREE.MeshStandardMaterial({ color: '#ffe18a', emissive: '#ffae38', emissiveIntensity: 1.2, toneMapped: false }),
  );
  core.position.y = 0.20;
  tabletopAcc.add(orbBase, ring1, ring2, core);

  if (dna.heroProp === 'brass_telescope') {
    const g = new THREE.Group();
    g.name = 'hero_brass_telescope';
    g.position.set(...layout.heroFloorSlot.pos);
    g.rotation.y = layout.heroFloorSlot.rotY;
    parent.add(g);

    // 3 mahogany-and-brass tripod legs
    for (let i = 0; i < 3; i++) {
      const a = (i * Math.PI * 2) / 3 + 0.35;
      const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.016, 1.18, 10), darkWood);
      leg.position.set(Math.cos(a) * 0.20, 0.56, Math.sin(a) * 0.20);
      leg.rotation.z = Math.cos(a) * 0.30;
      leg.rotation.x = -Math.sin(a) * 0.30;
      leg.castShadow = true;
      const tip = new THREE.Mesh(new THREE.CylinderGeometry(0.019, 0.012, 0.10, 10), brassMat);
      tip.position.set(Math.cos(a) * 0.36, 0.05, Math.sin(a) * 0.36);
      g.add(leg, tip);
    }
    const hub = new THREE.Mesh(new THREE.CylinderGeometry(0.075, 0.085, 0.08, 18), brassMat);
    hub.position.y = 1.12;
    const yoke = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.022, 0.18, 12), brassMat);
    yoke.position.y = 1.23;
    g.add(hub, yoke);

    // Stepped refractor brass optical tube angled sideways so its iconic silhouette reads from overview!
    scopeTube = new THREE.Group();
    scopeTube.position.set(0, 1.32, 0);
    scopeTube.rotation.set(-0.34, 1.08, 0);
    g.add(scopeTube);

    const mainTube = new THREE.Mesh(new THREE.CylinderGeometry(0.082, 0.056, 0.78, 24), brassMat);
    mainTube.rotation.x = Math.PI / 2; mainTube.castShadow = true;
    const dewShield = new THREE.Mesh(new THREE.CylinderGeometry(0.095, 0.086, 0.22, 24), brassMat);
    dewShield.rotation.x = Math.PI / 2; dewShield.position.z = -0.45;
    const lens = new THREE.Mesh(
      new THREE.CircleGeometry(0.082, 20),
      new THREE.MeshPhysicalMaterial({ color: '#4c88c4', roughness: 0.05, metalness: 0.2, clearcoat: 1 }),
    );
    lens.position.z = -0.55; lens.rotation.y = Math.PI;
    const eyepiece = new THREE.Mesh(new THREE.CylinderGeometry(0.032, 0.044, 0.22, 16), brassMat);
    eyepiece.rotation.x = Math.PI / 2; eyepiece.position.z = 0.46;
    const finder = new THREE.Mesh(new THREE.CylinderGeometry(0.020, 0.018, 0.34, 14), brassMat);
    finder.rotation.x = Math.PI / 2; finder.position.set(0, 0.115, -0.05);
    scopeTube.add(mainTube, dewShield, lens, eyepiece, finder);

    return { isFloorHero: true, vinylDisc, arcadeScreenCtrl, shipGroup, scopeTube, tabletopOrb: { ring1, ring2 } };
  }

  // retro_arcade: Boutique wood-and-brass miniature arcade cabinet with animated pixel whale CRT!
  const g = new THREE.Group();
  g.name = 'hero_retro_arcade';
  g.position.set(...layout.heroFloorSlot.pos);
  g.rotation.y = layout.heroFloorSlot.rotY;
  parent.add(g);

  const cabLower = new THREE.Mesh(new RoundedBoxGeometry(0.66, 0.84, 0.56, 3, 0.018), darkWood);
  cabLower.position.set(0, 0.42, 0); cabLower.castShadow = true; cabLower.receiveShadow = true;
  const cabUpper = new THREE.Mesh(new RoundedBoxGeometry(0.66, 0.68, 0.42, 3, 0.018), midWood);
  cabUpper.position.set(0, 1.16, -0.06); cabUpper.castShadow = true;
  const controlDeck = new THREE.Mesh(new RoundedBoxGeometry(0.68, 0.08, 0.28, 3, 0.015), darkWood);
  controlDeck.position.set(0, 0.82, 0.21); controlDeck.rotation.x = 0.16; controlDeck.castShadow = true;
  g.add(cabLower, cabUpper, controlDeck);

  // Brass side trim & coin slot
  const coinPanel = new THREE.Mesh(new RoundedBoxGeometry(0.26, 0.24, 0.025, 2, 0.006), brassMat);
  coinPanel.position.set(0, 0.44, 0.28);
  const coinLed = new THREE.Mesh(
    new THREE.BoxGeometry(0.045, 0.06, 0.015),
    new THREE.MeshBasicMaterial({ color: '#ff6e4a', toneMapped: false }),
  );
  coinLed.position.set(-0.05, 0.44, 0.295);
  const coinLed2 = coinLed.clone(); coinLed2.position.x = 0.05;
  g.add(coinPanel, coinLed, coinLed2);

  // Glowing illuminated marquee header
  const marCan = makeCanvas(256, 64);
  const mCtx = marCan.getContext('2d');
  mCtx.fillStyle = '#182442'; mCtx.fillRect(0, 0, 256, 64);
  mCtx.strokeStyle = '#ffd166'; mCtx.lineWidth = 4; mCtx.strokeRect(4, 4, 248, 56);
  mCtx.fillStyle = '#ffe599'; mCtx.font = '800 26px Consolas, sans-serif';
  mCtx.textAlign = 'center'; mCtx.textBaseline = 'middle';
  mCtx.fillText('DEEPY ARCADE', 128, 34);
  const marTex = makeTex(marCan, { srgb: true });
  const marquee = new THREE.Mesh(
    new THREE.PlaneGeometry(0.56, 0.13),
    new THREE.MeshStandardMaterial({ map: marTex, emissiveMap: marTex, emissive: '#ffffff', emissiveIntensity: 1.15 }),
  );
  marquee.position.set(0, 1.40, 0.156);
  g.add(marquee);

  // Framed CRT bezel sitting proud of cabUpper (front face at z = +0.15) so tilted screen never clips!
  const crtBezel = new THREE.Mesh(
    new RoundedBoxGeometry(0.56, 0.45, 0.045, 2, 0.010),
    new THREE.MeshStandardMaterial({ color: '#141822', roughness: 0.45, metalness: 0.35 }),
  );
  crtBezel.position.set(0, 1.12, 0.172);
  crtBezel.rotation.x = -0.06;
  g.add(crtBezel);

  // Animated CRT pixel whale screen
  const scrCan = makeCanvas(256, 224);
  const sCtx = scrCan.getContext('2d');
  const scrTex = makeTex(scrCan, { srgb: true });
  let lastTick = -1;
  arcadeScreenCtrl = {
    redraw(t) {
      const tick = Math.floor(t * 4);
      if (tick === lastTick) return;
      lastTick = tick;
      sCtx.fillStyle = '#091224'; sCtx.fillRect(0, 0, 256, 224);
      for (let i = 0; i < 18; i++) {
        const sx = (i * 53 + tick * 7) % 248;
        const sy = (i * 37) % 160 + 14;
        sCtx.fillStyle = i % 3 === 0 ? '#ffd166' : '#7ec8e3';
        sCtx.fillRect(sx, sy, 4, 4);
      }
      const wy = 84 + Math.round(Math.sin(tick * 0.5) * 12);
      sCtx.fillStyle = '#4f7cff';
      sCtx.fillRect(96, wy, 64, 34);
      sCtx.fillRect(104, wy - 8, 48, 8);
      sCtx.fillRect(156, wy - 10, 14, 16);
      sCtx.fillStyle = '#f6f2ea';
      sCtx.fillRect(102, wy + 24, 52, 10);
      sCtx.fillStyle = '#ffd166';
      sCtx.font = '700 18px Consolas, monospace';
      sCtx.textAlign = 'center';
      sCtx.fillText('HI-SCORE  00042', 128, 30);
      sCtx.fillStyle = '#5eead4';
      sCtx.fillText(tick % 2 === 0 ? 'INSERT ★ COIN' : 'READY PLAYER 1', 128, 178);
      scrTex.needsUpdate = true;
    },
  };
  arcadeScreenCtrl.redraw(0);
  const crt = new THREE.Mesh(
    new THREE.PlaneGeometry(0.50, 0.39),
    new THREE.MeshStandardMaterial({ map: scrTex, emissiveMap: scrTex, emissive: '#ffffff', emissiveIntensity: 0.95, roughness: 0.35 }),
  );
  crt.position.set(0, 1.12, 0.198); crt.rotation.x = -0.06;
  g.add(crt);

  // Joystick & arcade buttons positioned forward on controlDeck so they never block CRT text
  const stick = new THREE.Mesh(new THREE.CylinderGeometry(0.009, 0.009, 0.065, 8), brassMat);
  stick.position.set(-0.15, 0.875, 0.255);
  const ball = new THREE.Mesh(new THREE.SphereGeometry(0.024, 12, 10), new THREE.MeshStandardMaterial({ color: '#e6495c', roughness: 0.25 }));
  ball.position.set(-0.15, 0.915, 0.255);
  g.add(stick, ball);
  for (const [bx, bz, col] of [[0.06, 0.24, '#ffd166'], [0.13, 0.22, '#5eead4'], [0.19, 0.26, '#ff8fa3'], [0.12, 0.28, '#82aaff']]) {
    const btn = new THREE.Mesh(new THREE.CylinderGeometry(0.020, 0.022, 0.018, 12), new THREE.MeshStandardMaterial({ color: col, roughness: 0.3 }));
    btn.position.set(bx, 0.86, bz); btn.rotation.x = 0.16;
    g.add(btn);
  }

  return { isFloorHero: true, vinylDisc, arcadeScreenCtrl, shipGroup, scopeTube, tabletopOrb: { ring1, ring2 } };
}

// ── 6. Firefly Terrarium & Trailing Pothos ───────────────────────────────────
function buildTerrarium(parent, pos) {
  const g = new THREE.Group();
  g.position.set(...pos);
  parent.add(g);

  const glassMat = new THREE.MeshPhysicalMaterial({
    color: '#e8fff4', roughness: 0.06, clearcoat: 1, envMapIntensity: 1.8, transparent: true, opacity: 0.28, depthWrite: false,
  });
  const jar = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.115, 0.24, 20), glassMat);
  jar.position.y = 0.12;
  const cork = new THREE.Mesh(new THREE.CylinderGeometry(0.082, 0.072, 0.045, 16), new THREE.MeshStandardMaterial({ color: '#a87b52', roughness: 0.92 }));
  cork.position.y = 0.255;
  const moss = new THREE.Mesh(new THREE.SphereGeometry(0.10, 14, 10), new THREE.MeshStandardMaterial({ color: '#396b3d', roughness: 0.90 }));
  moss.scale.set(1, 0.45, 1); moss.position.y = 0.04;
  g.add(jar, cork, moss);

  const ffMat = new THREE.MeshBasicMaterial({ color: '#ffe57f', toneMapped: false });
  const fireflies = [];
  for (let i = 0; i < 7; i++) {
    const m = new THREE.Mesh(new THREE.SphereGeometry(0.011, 8, 8), ffMat);
    const base = new THREE.Vector3(Math.sin(i * 2.3) * 0.055, 0.09 + (i % 4) * 0.032, Math.cos(i * 1.9) * 0.055);
    m.position.copy(base);
    g.add(m);
    fireflies.push({ mesh: m, base, ph: i * 1.15 });
  }

  const vineMat = new THREE.MeshStandardMaterial({ color: '#3b6e42', roughness: 0.62 });
  const leafMat = new THREE.MeshStandardMaterial({ color: '#457f4b', roughness: 0.50, side: THREE.DoubleSide });
  for (let v = 0; v < 3; v++) {
    const c = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0.14 + v * 0.08, 0.02, 0.08),
      new THREE.Vector3(0.16 + v * 0.10, -0.22 - v * 0.06, 0.12),
      new THREE.Vector3(0.12 + v * 0.12, -0.48 - v * 0.10, 0.08),
      new THREE.Vector3(0.15 + v * 0.09, -0.72 - v * 0.12, 0.06),
    ]);
    g.add(new THREE.Mesh(new THREE.TubeGeometry(c, 16, 0.006, 6, false), vineMat));
    for (let k = 1; k <= 7; k++) {
      const lf = new THREE.Mesh(new THREE.CircleGeometry(0.044, 8), leafMat);
      lf.scale.set(0.85, 1.25, 1);
      lf.position.copy(c.getPoint(k / 7));
      lf.rotation.set(0.35 + (k % 2) * 0.25, k % 2 === 0 ? 0.6 : -0.6, ((k % 3) - 1) * 0.35);
      g.add(lf);
    }
  }
  return { group: g, fireflies };
}

// ── 7. Polaroid Memory Twine Wall & Star Shadowbox ───────────────────────────
function buildWallStories(parent, layout, config) {
  const { dna, serialNo, handle, starLit } = config;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.25, metalness: 0.90 });
  const darkWood = createWoodMaterial(dna.theme, { dark: true, roughness: 0.36 });

  // Twine + 4 personalized polaroids
  const p0 = new THREE.Vector3(...layout.polaroidLine.p0);
  const p1 = new THREE.Vector3(...layout.polaroidLine.p1);
  const pts = [];
  for (let i = 0; i <= 20; i++) {
    const u = i / 20;
    const p = new THREE.Vector3().lerpVectors(p0, p1, u);
    p.y -= Math.sin(u * Math.PI) * 0.22;
    pts.push(p);
  }
  const curve = new THREE.CatmullRomCurve3(pts);
  parent.add(new THREE.Mesh(new THREE.TubeGeometry(curve, 24, 0.008, 6, false), new THREE.MeshStandardMaterial({ color: '#a88c6c', roughness: 0.92 })));
  for (const pt of [p0, p1]) {
    const pin = new THREE.Mesh(new THREE.SphereGeometry(0.024, 10, 8), brassMat);
    pin.position.copy(pt);
    parent.add(pin);
  }

  const polaroids = [];
  const clipMat = new THREE.MeshStandardMaterial({ color: '#c49b6c', roughness: 0.78 });
  const paperMat = new THREE.MeshStandardMaterial({ color: '#f5efe3' });
  for (let i = 0; i < 4; i++) {
    const pt = curve.getPoint(0.14 + i * 0.24);
    const piv = new THREE.Group();
    piv.position.copy(pt);
    const baseZ = (i % 2 === 0 ? -1 : 1) * (0.06 + i * 0.015);
    piv.rotation.z = baseZ;
    const photo = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.43, 0.012), [
      paperMat, paperMat, paperMat, paperMat,
      new THREE.MeshStandardMaterial({ map: createPolaroidTexture(i, { serialNo, handle, starLit }), roughness: 0.42 }),
      paperMat,
    ]);
    photo.position.set(0, -0.22, 0.014); photo.castShadow = true;
    const clip = new THREE.Mesh(new THREE.BoxGeometry(0.032, 0.095, 0.032), clipMat);
    clip.position.set(0, -0.015, 0.022);
    piv.add(photo, clip);
    parent.add(piv);
    polaroids.push({ pivot: piv, baseZ, phase: i * 1.4 });
  }

  // Dedicated illuminated GitHub Star 3D faceted shadowbox
  const starBox = new THREE.Group();
  starBox.name = 'star_shadowbox';
  starBox.position.set(...layout.starBoxPos);
  parent.add(starBox);

  const w = 0.96, h = 1.24, d = 0.14, t = 0.075;
  const fTop = new THREE.Mesh(new RoundedBoxGeometry(w, t, d, 2, 0.012), darkWood);
  fTop.position.set(0, h / 2 - t / 2, 0.03);
  const fBot = fTop.clone(); fBot.position.y = -h / 2 + t / 2;
  const fLeft = new THREE.Mesh(new RoundedBoxGeometry(t, h, d, 2, 0.012), darkWood);
  fLeft.position.set(-w / 2 + t / 2, 0, 0.03);
  const fRight = fLeft.clone(); fRight.position.x = w / 2 - t / 2;
  fTop.castShadow = fBot.castShadow = fLeft.castShadow = fRight.castShadow = true;
  starBox.add(fTop, fBot, fLeft, fRight);

  const velvet = new THREE.Mesh(
    new THREE.BoxGeometry(w - t * 1.8, h - t * 1.8, 0.03),
    new THREE.MeshPhysicalMaterial({ color: '#111d36', roughness: 0.94, sheen: 0.85, sheenColor: new THREE.Color('#304c80') }),
  );
  velvet.position.set(0, 0, -0.01); velvet.receiveShadow = true;
  starBox.add(velvet);

  const halo = new THREE.Mesh(new THREE.TorusGeometry(0.32, 0.016, 12, 36), brassMat);
  halo.position.set(0, 0.09, 0.018);
  starBox.add(halo);

  const starGoldMat = new THREE.MeshStandardMaterial({
    color: starLit ? '#ffd66b' : '#707888',
    emissive: new THREE.Color(starLit ? '#ffaa2b' : '#000000'),
    emissiveIntensity: starLit ? 0.65 : 0,
    roughness: starLit ? 0.18 : 0.48,
    metalness: 0.92,
  });
  const starMesh = new THREE.Mesh(buildStarFacetedGeometry(0.28, 0.125, 0.085), starGoldMat);
  starMesh.position.set(0, 0.09, 0.032); starMesh.castShadow = true;
  starBox.add(starMesh);

  function buildStarPlateTex(lit, num) {
    const c = makeCanvas(512, 96);
    const ctx = c.getContext('2d');
    ctx.fillStyle = lit ? '#2d2215' : '#232832'; ctx.fillRect(0, 0, 512, 96);
    ctx.strokeStyle = lit ? '#dfb562' : '#7e8896'; ctx.lineWidth = 6; ctx.strokeRect(4, 4, 504, 88);
    ctx.fillStyle = lit ? '#ffe5a3' : '#bfc8d6';
    ctx.font = '700 30px Consolas, sans-serif';
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    const label = lit && num
      ? `★ STARGAZER · #${String(num).padStart(5, '0')}`
      : (lit ? '★ STARGAZER · SYNCING' : '☆ UNLIT · STAR TO CLAIM');
    ctx.fillText(label, 256, 48, 476);
    return makeTex(c, { srgb: true });
  }
  const plateMat = new THREE.MeshStandardMaterial({
    map: buildStarPlateTex(starLit, serialNo),
    roughness: 0.34,
    metalness: 0.65,
  });
  const plate = new THREE.Mesh(new THREE.BoxGeometry(0.64, 0.12, 0.02), plateMat);
  plate.position.set(0, -0.38, 0.015);
  starBox.add(plate);

  // Dedicated picture-light bar above shadowbox
  const arm = new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.04, 0.24), brassMat);
  arm.position.set(0, h / 2 + 0.07, 0.10);
  const bar = new THREE.Mesh(new THREE.CylinderGeometry(0.028, 0.028, 0.54, 14), brassMat);
  bar.rotation.z = Math.PI / 2; bar.position.set(0, h / 2 + 0.06, 0.22);
  const picLedMat = new THREE.MeshStandardMaterial({
    color: '#fff4d4',
    emissive: new THREE.Color('#ffc466'),
    emissiveIntensity: starLit ? 2.8 : 0.06,
    toneMapped: false,
  });
  const ledStrip = new THREE.Mesh(new THREE.BoxGeometry(0.46, 0.016, 0.018), picLedMat);
  ledStrip.position.set(0, h / 2 + 0.036, 0.215);
  // Soft museum gallery wall-wash glow beneath the picture light bar
  const starWashMat = createSoftGlowMaterial('#ffd170', starLit ? 0.34 : 0.0);
  const starWash = new THREE.Mesh(new THREE.PlaneGeometry(1.85, 2.05), starWashMat);
  starWash.position.set(0, 0.08, -0.025);
  starWash.userData.nonInteractive = true;
  starBox.add(arm, bar, ledStrip, starWash);

  return {
    polaroids,
    starBox,
    starMesh,
    starGoldMat,
    picLedMat,
    starWashMat,
    updateStarPlate(lit, num) {
      const old = plateMat.map;
      plateMat.map = buildStarPlateTex(lit, num);
      plateMat.needsUpdate = true;
      old?.dispose();
    },
  };
}

// ── 8. Side Table + Red Wax Seal Welcome Letter + Scented Candle ─────────────
function buildLetterTable(parent, sideTableSlot, lowTableMesh, themeKey) {
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const g = new THREE.Group();
  g.position.set(...sideTableSlot.pos);
  parent.add(g);

  const midWood = createWoodMaterial(themeKey, { dark: false, roughness: 0.38 });
  const brassMat = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.26, metalness: 0.88 });

  if (sideTableSlot.style === 'low_kaykit' && lowTableMesh) {
    lowTableMesh.scale.setScalar(sideTableSlot.scale || 0.48);
    lowTableMesh.rotation.y = sideTableSlot.rotY || 0;
    g.add(lowTableMesh);
  } else {
    const top = new THREE.Mesh(new THREE.CylinderGeometry(0.40, 0.38, 0.045, 28), midWood);
    top.position.y = 0.54; top.castShadow = true; top.receiveShadow = true;
    const rim = new THREE.Mesh(new THREE.TorusGeometry(0.39, 0.012, 10, 32), brassMat);
    rim.rotation.x = Math.PI / 2; rim.position.y = 0.556;
    g.add(top, rim);
    for (let i = 0; i < 3; i++) {
      const a = (i * Math.PI * 2) / 3 + 0.4;
      const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.014, 0.55, 10), midWood);
      leg.position.set(Math.cos(a) * 0.21, 0.265, Math.sin(a) * 0.21);
      leg.rotation.z = -Math.cos(a) * 0.14;
      leg.rotation.x = Math.sin(a) * 0.14;
      leg.castShadow = true;
      g.add(leg);
    }
  }

  const ty = sideTableSlot.topY;
  // Red wax seal welcome letter
  const letterGroup = new THREE.Group();
  letterGroup.name = 'wax_welcome_letter';
  letterGroup.position.set(-0.04, ty + 0.012, 0.04);
  letterGroup.rotation.y = 0.38;
  g.add(letterGroup);

  const env = new THREE.Mesh(
    new RoundedBoxGeometry(0.34, 0.024, 0.23, 2, 0.005),
    new THREE.MeshStandardMaterial({ color: '#f8f0df', roughness: 0.82 }),
  );
  env.castShadow = true;
  const flap = new THREE.Mesh(
    new THREE.BoxGeometry(0.33, 0.006, 0.12),
    new THREE.MeshStandardMaterial({ color: '#e8dcc7', roughness: 0.86 }),
  );
  flap.position.set(0, 0.013, -0.052);
  const waxMat = new THREE.MeshPhysicalMaterial({ color: '#a8232c', roughness: 0.28, clearcoat: 0.65 });
  const seal = new THREE.Mesh(new THREE.CylinderGeometry(0.042, 0.048, 0.018, 16), waxMat);
  seal.position.set(0, 0.018, 0.012);
  const sealRim = new THREE.Mesh(new THREE.TorusGeometry(0.036, 0.008, 8, 18), waxMat);
  sealRim.rotation.x = Math.PI / 2; sealRim.position.set(0, 0.024, 0.012);
  letterGroup.add(env, flap, seal, sealRim);

  const opener = new THREE.Mesh(new THREE.BoxGeometry(0.24, 0.008, 0.022), brassMat);
  opener.position.set(0.02, ty + 0.004, 0.19); opener.rotation.y = 0.18;
  g.add(opener);

  // Scented glass jar candle
  const candle = new THREE.Group();
  candle.position.set(0.18, ty, -0.14);
  g.add(candle);
  const jar = new THREE.Mesh(
    new THREE.CylinderGeometry(0.056, 0.048, 0.105, 18),
    new THREE.MeshPhysicalMaterial({ color: '#ffebd2', roughness: 0.14, clearcoat: 0.9, transparent: true, opacity: 0.42, depthWrite: false }),
  );
  jar.position.y = 0.052;
  const wax = new THREE.Mesh(new THREE.CylinderGeometry(0.046, 0.044, 0.068, 16), new THREE.MeshStandardMaterial({ color: '#fff3de', roughness: 0.70 }));
  wax.position.y = 0.038;
  const flame = new THREE.Mesh(new THREE.ConeGeometry(0.014, 0.046, 10), new THREE.MeshBasicMaterial({ color: '#ffdf8e', toneMapped: false }));
  flame.position.y = 0.098;
  const flameHaloMat = new THREE.SpriteMaterial({
    map: createBokehSpriteTexture('rgba(255,244,205,0.95)', 'rgba(255,168,68,0.36)'),
    color: new THREE.Color('#ffbe66'),
    transparent: true,
    opacity: 0.62,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });
  const flameHalo = new THREE.Sprite(flameHaloMat);
  flameHalo.position.set(0, 0.102, 0);
  flameHalo.scale.set(0.28, 0.28, 1);
  flameHalo.userData.nonInteractive = true;
  candle.add(jar, wax, flame, flameHalo);

  // Subtle golden candlelit tabletop halo around the welcome letter
  const candlePoolMat = createSoftGlowMaterial('#ffae48', 0.26);
  const candlePool = new THREE.Mesh(new THREE.PlaneGeometry(0.68, 0.68), candlePoolMat);
  candlePool.rotation.x = -Math.PI / 2;
  candlePool.position.set(0.08, ty + 0.004, -0.05);
  candlePool.userData.nonInteractive = true;
  g.add(candlePool);

  return { group: g, letterGroup, flame, flameHalo, flameHaloMat, candlePoolMat };
}

// ── 8B. Days-Together Physical Growth Milestone Keepsakes (7d / 30d / 100d) ──
function createHundredDayEmblemTexture() {
  const can = makeCanvas(512, 512);
  const ctx = can.getContext('2d');
  const cx = 256;
  const cy = 256;

  // Brushed copper-gold metallic radial sheen disc
  const bg = ctx.createRadialGradient(cx - 54, cy - 64, 24, cx, cy, 248);
  bg.addColorStop(0, '#7c4f26');
  bg.addColorStop(0.45, '#4b2d15');
  bg.addColorStop(0.85, '#331d0d');
  bg.addColorStop(1, '#241308');
  ctx.fillStyle = bg;
  ctx.fillRect(0, 0, 512, 512);

  // Fine lathe-brushed concentric copper-gold micro-rings
  for (let r = 24; r < 246; r += 5) {
    ctx.strokeStyle = r % 10 === 0 ? 'rgba(255, 224, 162, 0.08)' : 'rgba(20, 10, 4, 0.14)';
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2);
    ctx.stroke();
  }

  // Stepped double champagne-copper rim + 36 beaded perimeter studs
  ctx.strokeStyle = '#eec274';
  ctx.lineWidth = 8;
  ctx.beginPath();
  ctx.arc(cx, cy, 232, 0, Math.PI * 2);
  ctx.stroke();

  ctx.strokeStyle = 'rgba(255, 232, 178, 0.52)';
  ctx.lineWidth = 2.5;
  ctx.beginPath();
  ctx.arc(cx, cy, 206, 0, Math.PI * 2);
  ctx.stroke();

  ctx.fillStyle = '#f8d994';
  for (let i = 0; i < 36; i++) {
    const a = (i / 36) * Math.PI * 2;
    ctx.beginPath();
    ctx.arc(cx + Math.cos(a) * 219, cy + Math.sin(a) * 219, 3.6, 0, Math.PI * 2);
    ctx.fill();
  }

  // Top star crest
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillStyle = '#ffe59c';
  ctx.font = '700 42px "Segoe UI", sans-serif';
  ctx.fillText('★', cx, 102);

  // Hero "100" numeral with metallic copper-gold gradient + carved shadow
  const numGrad = ctx.createLinearGradient(0, 136, 0, 260);
  numGrad.addColorStop(0, '#fff5d4');
  numGrad.addColorStop(0.5, '#f2c16b');
  numGrad.addColorStop(1, '#c58038');
  ctx.font = '800 124px Georgia, "Segoe UI", serif';
  ctx.fillStyle = 'rgba(14, 6, 2, 0.65)';
  ctx.fillText('100', cx, 206);
  ctx.fillStyle = numGrad;
  ctx.fillText('100', cx, 200);

  // "DAYS" register
  ctx.font = '700 42px Consolas, "Segoe UI", sans-serif';
  ctx.fillStyle = 'rgba(14, 6, 2, 0.65)';
  ctx.fillText('DAYS', cx, 286);
  ctx.fillStyle = '#f6d48b';
  ctx.fillText('DAYS', cx, 282);

  // Delicate horizontal divider
  ctx.strokeStyle = 'rgba(244, 204, 128, 0.65)';
  ctx.lineWidth = 2.5;
  ctx.beginPath();
  ctx.moveTo(cx - 102, 318);
  ctx.lineTo(cx + 102, 318);
  ctx.stroke();

  // Chinese subtitle "百日同行"
  ctx.font = '700 48px "Microsoft YaHei", "Segoe UI", system-ui, sans-serif';
  ctx.fillStyle = 'rgba(14, 6, 2, 0.72)';
  ctx.fillText('百日同行', cx, 366);
  ctx.fillStyle = '#fff0c7';
  ctx.fillText('百日同行', cx, 362);

  const tex = makeTex(can, { srgb: true });
  tex.wrapS = THREE.ClampToEdgeWrapping;
  tex.wrapT = THREE.ClampToEdgeWrapping;
  return tex;
}

function buildMilestoneVase7d(sideTableGroup, sideTableSlot, accentKey) {
  const accent = ACCENT_PALETTE_PRESETS[accentKey] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const g = new THREE.Group();
  g.name = 'milestone_7d_vase';
  const ty = sideTableSlot.topY;
  if (sideTableSlot.style === 'low_kaykit') {
    g.position.set(-0.12, ty, -0.34);
  } else {
    g.position.set(-0.18, ty, -0.20);
  }
  sideTableGroup.add(g);

  // Sculpted clear-tint glass bottle vase
  const vasePts = [
    new THREE.Vector2(0.001, 0.0),
    new THREE.Vector2(0.044, 0.0),
    new THREE.Vector2(0.056, 0.046),
    new THREE.Vector2(0.052, 0.105),
    new THREE.Vector2(0.023, 0.146),
    new THREE.Vector2(0.030, 0.174),
  ];
  const glassMat = new THREE.MeshPhysicalMaterial({
    color: '#eef8f4',
    roughness: 0.08,
    metalness: 0.02,
    clearcoat: 1.0,
    envMapIntensity: 1.8,
    transparent: true,
    opacity: 0.38,
    depthWrite: false,
    side: THREE.DoubleSide,
  });
  const vase = new THREE.Mesh(new THREE.LatheGeometry(vasePts, 22), glassMat);
  vase.castShadow = true;
  g.add(vase);

  // Twine collar ribbon tied around bottle neck
  const twineMat = new THREE.MeshStandardMaterial({ color: '#b89468', roughness: 0.90 });
  const neckTie = new THREE.Mesh(new THREE.TorusGeometry(0.027, 0.0045, 6, 18), twineMat);
  neckTie.rotation.x = Math.PI / 2;
  neckTie.position.y = 0.146;
  g.add(neckTie);

  // Dried botanical stems & bouquet (pampas plumes + dried strawflowers + golden eucalyptus)
  const stemMat = new THREE.MeshStandardMaterial({ color: '#9c7c52', roughness: 0.85 });
  const plumeMatA = new THREE.MeshPhysicalMaterial({ color: '#f5ead6', roughness: 0.94, sheen: 0.72, sheenColor: new THREE.Color('#fff9ed') });
  const plumeMatB = new THREE.MeshPhysicalMaterial({ color: '#e6d2b2', roughness: 0.92, sheen: 0.65 });
  const bloomMatA = new THREE.MeshStandardMaterial({ color: accent.ceramicAccent, roughness: 0.68 });
  const bloomMatB = new THREE.MeshStandardMaterial({ color: '#f0b0a4', roughness: 0.66 });
  const pollenMat = new THREE.MeshStandardMaterial({ color: '#f5cc66', roughness: 0.50 });
  const goldBudMat = new THREE.MeshStandardMaterial({ color: '#e2bc62', roughness: 0.42, metalness: 0.45 });

  const stems = [
    { tip: [-0.052, 0.335, -0.024], kind: 'plumeA' },
    { tip: [0.044, 0.315, -0.036], kind: 'plumeB' },
    { tip: [0.056, 0.270, 0.034], kind: 'bloomA' },
    { tip: [-0.048, 0.262, 0.042], kind: 'bloomB' },
    { tip: [0.004, 0.298, 0.012], kind: 'berries' },
  ];
  for (const st of stems) {
    const [tx, tyTip, tz] = st.tip;
    const curve = new THREE.CatmullRomCurve3([
      new THREE.Vector3(-tx * 0.22, 0.022, -tz * 0.22),
      new THREE.Vector3(tx * 0.22, 0.155, tz * 0.22),
      new THREE.Vector3(tx, tyTip, tz),
    ]);
    g.add(new THREE.Mesh(new THREE.TubeGeometry(curve, 12, 0.0032, 6, false), stemMat));

    if (st.kind === 'plumeA' || st.kind === 'plumeB') {
      const plume = new THREE.Mesh(
        new THREE.CapsuleGeometry(0.018, 0.056, 6, 10),
        st.kind === 'plumeA' ? plumeMatA : plumeMatB,
      );
      plume.position.set(tx, tyTip, tz);
      plume.rotation.set(tz * 4.2, 0, -tx * 4.2);
      g.add(plume);
    } else if (st.kind === 'bloomA' || st.kind === 'bloomB') {
      const bg = new THREE.Group();
      bg.position.set(tx, tyTip, tz);
      const pMat = st.kind === 'bloomA' ? bloomMatA : bloomMatB;
      for (let k = 0; k < 6; k++) {
        const a = (k / 6) * Math.PI * 2;
        const pet = new THREE.Mesh(new THREE.SphereGeometry(0.013, 7, 6), pMat);
        pet.scale.set(1.25, 0.55, 0.80);
        pet.position.set(Math.cos(a) * 0.015, 0.003, Math.sin(a) * 0.015);
        bg.add(pet);
      }
      bg.add(new THREE.Mesh(new THREE.SphereGeometry(0.009, 8, 6), pollenMat));
      bg.rotation.set(0.35, tx * 4, -tx * 3);
      g.add(bg);
    } else {
      for (let k = 0; k < 5; k++) {
        const u = 0.68 + k * 0.08;
        const p = curve.getPoint(Math.min(1, u));
        const bud = new THREE.Mesh(new THREE.SphereGeometry(0.0085, 7, 6), goldBudMat);
        bud.position.set(
          p.x + Math.cos(k * 2.1) * 0.018,
          p.y + 0.006,
          p.z + Math.sin(k * 2.1) * 0.018,
        );
        g.add(bud);
      }
    }
  }
  return g;
}

function buildMilestoneTrophy30d(zoneGroup, trophySlot, themeKey) {
  const theme = THEME_PRESETS[themeKey] || THEME_PRESETS.cream_studio;
  const g = new THREE.Group();
  g.name = 'milestone_30d_trophy';
  g.position.set(...trophySlot.pos);
  g.rotation.y = trophySlot.rotY || 0;
  zoneGroup.add(g);

  const darkWood = createWoodMaterial(themeKey, { dark: true, roughness: 0.36 });
  const brassMat = new THREE.MeshStandardMaterial({
    color: theme.metal.frameColor,
    roughness: 0.20,
    metalness: 0.92,
  });
  const starGoldMat = new THREE.MeshStandardMaterial({
    color: '#ffe285',
    emissive: new THREE.Color('#ffaa2b'),
    emissiveIntensity: 0.42,
    roughness: 0.18,
    metalness: 0.92,
  });

  // Stepped dark walnut trophy plinth + tiny brass front nameplate
  const plinth = new THREE.Mesh(new THREE.CylinderGeometry(0.056, 0.064, 0.036, 8), darkWood);
  plinth.position.y = 0.018;
  plinth.castShadow = true;
  const collar = new THREE.Mesh(new THREE.CylinderGeometry(0.048, 0.054, 0.010, 8), brassMat);
  collar.position.y = 0.041;
  const plate = new THREE.Mesh(new THREE.BoxGeometry(0.058, 0.018, 0.006), brassMat);
  plate.position.set(0, 0.018, 0.058);
  g.add(plinth, collar, plate);

  // Fluted turned brass chalice stem
  const stemPts = [
    new THREE.Vector2(0.040, 0.046),
    new THREE.Vector2(0.022, 0.062),
    new THREE.Vector2(0.013, 0.095),
    new THREE.Vector2(0.018, 0.118),
    new THREE.Vector2(0.046, 0.144),
    new THREE.Vector2(0.040, 0.150),
  ];
  const stem = new THREE.Mesh(new THREE.LatheGeometry(stemPts, 20), brassMat);
  stem.castShadow = true;
  g.add(stem);

  // Miniature 3D faceted starlight crown + celestial orbital ring
  const miniStar = new THREE.Mesh(buildStarFacetedGeometry(0.056, 0.024, 0.020), starGoldMat);
  miniStar.position.y = 0.194;
  miniStar.castShadow = true;
  const orbitRing = new THREE.Mesh(new THREE.TorusGeometry(0.066, 0.0055, 8, 28), brassMat);
  orbitRing.position.y = 0.194;
  orbitRing.rotation.set(0.36, 0.24, 0.18);
  g.add(miniStar, orbitRing);

  return g;
}

function buildMilestoneEmblem100d(parent, starBoxPos) {
  const g = new THREE.Group();
  g.name = 'milestone_100d_emblem';
  // Mounted flush on the back wall directly beneath the Star shadowbox (safe clearance above wainscot & cabinets!)
  g.position.set(starBoxPos[0], starBoxPos[1] - 0.84, -2.885);
  parent.add(g);

  const copperGoldMat = new THREE.MeshStandardMaterial({
    color: '#d99b5b',
    roughness: 0.24,
    metalness: 0.90,
  });
  const ribbonMat = new THREE.MeshStandardMaterial({
    color: '#6b2028',
    roughness: 0.86,
  });

  // Top suspension ribbon + brass bail ring linking visually to the Star shadowbox
  const ribbon = new THREE.Mesh(new THREE.BoxGeometry(0.036, 0.052, 0.008), ribbonMat);
  ribbon.position.set(0, 0.204, 0.004);
  const bail = new THREE.Mesh(new THREE.TorusGeometry(0.022, 0.005, 8, 18), copperGoldMat);
  bail.position.set(0, 0.184, 0.010);
  g.add(ribbon, bail);

  // Brushed copper-gold stepped medallion body + raised rim
  const body = new THREE.Mesh(new THREE.CylinderGeometry(0.174, 0.182, 0.022, 36), copperGoldMat);
  body.rotation.x = Math.PI / 2;
  body.position.z = 0.011;
  body.castShadow = true;
  const rim = new THREE.Mesh(new THREE.TorusGeometry(0.171, 0.013, 10, 36), copperGoldMat);
  rim.position.z = 0.017;
  g.add(body, rim);

  // Engraved "100 DAYS 百日同行" brushed metallic emblem face
  const faceMat = new THREE.MeshStandardMaterial({
    map: createHundredDayEmblemTexture(),
    emissive: new THREE.Color('#6b4118'),
    emissiveIntensity: 0.22,
    roughness: 0.28,
    metalness: 0.72,
  });
  const face = new THREE.Mesh(new THREE.CircleGeometry(0.164, 36), faceMat);
  face.position.z = 0.023;
  g.add(face);

  return g;
}

// ── 9. Master Room Props & Whale Assembly ────────────────────────────────────
export async function buildPropsAndWhale(scene, arch, config) {
  const { dna, starLit } = config;
  const layout = ROOM_LAYOUTS[dna.layout] || ROOM_LAYOUTS.classic_studio;
  const accent = ACCENT_PALETTE_PRESETS[dna.accentPalette] || ACCENT_PALETTE_PRESETS.terracotta_oat;
  const theme = THEME_PRESETS[dna.theme] || THEME_PRESETS.cream_studio;

  const root = new THREE.Group();
  root.name = 'props_and_whale';
  scene.add(root);

  // Dynamically recolor KayKit CC0 atlas for this theme + accentPalette
  const kayMat = await createKayKitMaterial(KAYKIT_ATLAS_URI, dna.theme, dna.accentPalette);
  const loader = new GLTFLoader();

  const keysToLoad = [
    layout.seating.model,
    layout.primaryCabinet.model,
    layout.deskChair.model,
    'lamp_standing',
    'cactus_medium_A',
    'cactus_small_A',
    'book_set',
    'pillow_A',
    'pillow_B',
    'pictureframe_standing_A',
    ...layout.wallShelves.map((s) => s.model),
  ];
  if (layout.secondaryCabinet) keysToLoad.push(layout.secondaryCabinet.model);
  if (layout.sideTable.style === 'low_kaykit') keysToLoad.push('table_low');

  const uniqueKeys = [...new Set(keysToLoad)];
  const loadedEntries = await Promise.all(
    uniqueKeys.map(async (k) => [k, await loadPackedKayKitModel(loader, k, kayMat)]),
  );
  const catalog = Object.fromEntries(loadedEntries);
  const take = (k) => catalog[k].clone(true);

  // Seating (armchair_pillows or couch_pillows)
  const seating = take(layout.seating.model);
  seating.scale.setScalar(layout.seating.scale);
  seating.position.set(...layout.seating.pos);
  seating.rotation.y = layout.seating.rotY;
  root.add(seating);

  const traits = deriveRoomTraits(dna, config.traitOverrides || null);

  // Floor standing lamp (4 distinct silhouettes: linen_cone / arc_fishing / pleated_vintage / akari_lantern)
  const floorLampBundle = buildThemedFloorLamp(
    root,
    layout.floorLamp,
    take('lamp_standing'),
    dna.theme,
    dna.accentPalette,
    traits.floorLampStyle,
  );
  const {
    flAura,
    floorLampBulbMat,
    floorShadeMat,
    floorLampAuraMat,
    floorPoolMat,
    baseShadeColor,
    baseBulbColor,
  } = floorLampBundle;

  // Primary & optional secondary cabinet
  const primCab = take(layout.primaryCabinet.model);
  primCab.scale.setScalar(layout.primaryCabinet.scale);
  primCab.position.set(...layout.primaryCabinet.pos);
  primCab.rotation.y = layout.primaryCabinet.rotY;
  root.add(primCab);

  if (layout.secondaryCabinet) {
    const secCab = take(layout.secondaryCabinet.model);
    secCab.scale.setScalar(layout.secondaryCabinet.scale);
    secCab.position.set(...layout.secondaryCabinet.pos);
    secCab.rotation.y = layout.secondaryCabinet.rotY;
    root.add(secCab);
  }

  if (layout.frameOnCabinet) {
    const frame = take('pictureframe_standing_A');
    frame.scale.setScalar(layout.frameOnCabinet.scale);
    frame.position.set(...layout.frameOnCabinet.pos);
    frame.rotation.y = layout.frameOnCabinet.rotY;
    root.add(frame);
  }

  // Wall shelves
  for (const sh of layout.wallShelves) {
    const shelf = take(sh.model);
    shelf.scale.setScalar(sh.scale);
    shelf.position.set(...sh.pos);
    root.add(shelf);
  }

  // Desk chair (mounted only for geek_desk; other 3 core zones provide their own pouf/barstool/studio stool!)
  if (traits.zoneStyle === 'geek_desk') {
    const deskChair = take(layout.deskChair.model);
    deskChair.scale.setScalar(layout.deskChair.scale);
    deskChair.position.set(...layout.deskChair.pos);
    deskChair.rotation.y = layout.deskChair.rotY;
    root.add(deskChair);
  }

  // Window sill mini cactus & glowing fairy jar (aligned cleanly with each windowStyle's sill height!)
  const sillY = arch.sillInfo.y;
  const sillZ = arch.sillInfo.zCenter;
  const sillOff = Math.min(0.52, arch.sillInfo.halfSpan * 0.65);

  const sillCactus = take('cactus_small_A');
  sillCactus.scale.setScalar(0.54);
  sillCactus.position.set(-2.80, sillY + 0.01, sillZ - sillOff);
  root.add(sillCactus);

  const sillJar = new THREE.Group();
  sillJar.position.set(-2.79, sillY + 0.01, sillZ + sillOff);
  const sjGlass = new THREE.Mesh(
    new THREE.CylinderGeometry(0.075, 0.075, 0.16, 16),
    new THREE.MeshPhysicalMaterial({ color: '#fff3d6', roughness: 0.08, clearcoat: 1, transparent: true, opacity: 0.34, depthWrite: false }),
  );
  sjGlass.position.y = 0.08;
  const sjOrb = new THREE.Mesh(new THREE.SphereGeometry(0.042, 12, 10), new THREE.MeshBasicMaterial({ color: '#ffd478', toneMapped: false }));
  sjOrb.position.y = 0.075;
  const sjCap = new THREE.Mesh(new THREE.CylinderGeometry(0.062, 0.062, 0.025, 14), new THREE.MeshStandardMaterial({ color: '#b88b58', roughness: 0.80 }));
  sjCap.position.y = 0.17;
  sillJar.add(sjGlass, sjOrb, sjCap);
  root.add(sillJar);

  // 4 Distinct Floor Rug Styles (striped_woven / round_braided / cloud_plush / persian_vintage)
  buildThemedRug(root, layout.whaleZone, traits.rugStyle, dna.accentPalette);

  // 4 Distinct Whale Beds + 4 Distinct Night Lamps + Plush Whale
  const { nestGroup, moonGroup, moonGlowMat } = buildWhaleBedAndNightLamp(
    root,
    layout.whaleZone,
    [take('pillow_A'), take('pillow_B')],
    dna.theme,
    dna.accentPalette,
    traits.bedStyle,
    traits.nightLampStyle,
  );
  const whale = buildWhalePlush(dna.whalePalette, dna.whaleAccessory, dna.accentPalette);
  whale.whaleRoot.position.set(0, 0.125, 0.02);
  whale.whaleRoot.rotation.y = layout.whaleZone.whaleRotY;
  nestGroup.add(whale.whaleRoot);

  // Sculpted botanical plant
  const plant = buildBotanicalPlant(dna.plantStyle, dna.accentPalette);
  plant.scale.setScalar(layout.plantSlot.scale);
  plant.position.set(...layout.plantSlot.pos);
  plant.rotation.y = layout.plantSlot.rotY;
  root.add(plant);

  // 4 Distinct Core Functional Zones (geek_desk / hearth_library / tea_coffee_bar / atelier_music)
  let deskBundle;
  if (traits.zoneStyle === 'hearth_library') {
    deskBundle = buildHearthLibraryZone(root, layout.desk, layout.deskChair, config);
  } else if (traits.zoneStyle === 'tea_coffee_bar') {
    deskBundle = buildTeaCoffeeBarZone(root, layout.desk, layout.deskChair, config);
  } else if (traits.zoneStyle === 'atelier_music') {
    deskBundle = buildAtelierMusicZone(root, layout.desk, layout.deskChair, config);
  } else {
    deskBundle = buildGeekDesk(root, layout.desk, config);
    deskBundle.zoneStyle = 'geek_desk';
  }

  // Hero prop (tabletop or floor) + tasteful complementary floor vignette when heroProp is tabletop
  const heroBundle = buildHeroProp(root, layout, config);
  let floorArmillary = null;
  if (!heroBundle.isFloorHero) {
    const cornerVignette = new THREE.Group();
    cornerVignette.position.set(...layout.heroFloorSlot.pos);
    cornerVignette.rotation.y = layout.heroFloorSlot.rotY;
    root.add(cornerVignette);

    const floorCac = take('cactus_medium_A');
    floorCac.scale.setScalar(0.74);
    floorCac.position.set(0.14, 0, -0.05);
    cornerVignette.add(floorCac);

    const books = take('book_set');
    books.scale.setScalar(0.66);
    books.position.set(-0.36, 0.165, 0.12);
    books.rotation.y = 0.62;
    cornerVignette.add(books);

    const brass = new THREE.MeshStandardMaterial({ color: theme.metal.frameColor, roughness: 0.24, metalness: 0.90 });
    const aBase = new THREE.Mesh(new THREE.CylinderGeometry(0.10, 0.13, 0.042, 20), createWoodMaterial(dna.theme, { dark: true }));
    aBase.position.set(-0.08, 0.021, 0.34);
    const r1 = new THREE.Mesh(new THREE.TorusGeometry(0.13, 0.010, 10, 26), brass);
    r1.position.set(-0.08, 0.19, 0.34);
    const r2 = r1.clone(); r2.rotation.y = Math.PI / 2;
    const core = new THREE.Mesh(
      new THREE.IcosahedronGeometry(0.042, 0),
      new THREE.MeshStandardMaterial({ color: '#ffe18a', emissive: '#ffae38', emissiveIntensity: 1.4, toneMapped: false }),
    );
    core.position.set(-0.08, 0.19, 0.34);
    cornerVignette.add(aBase, r1, r2, core);
    floorArmillary = { ring1: r1, ring2: r2 };
  }

  // Firefly terrarium + polaroid memory wall + Star shadowbox + side table with red wax letter
  const terrarium = buildTerrarium(root, layout.terrariumPos);
  const wallStory = buildWallStories(root, layout, config);
  const sideTable = buildLetterTable(
    root,
    layout.sideTable,
    layout.sideTable.style === 'low_kaykit' ? take('table_low') : null,
    dna.theme,
  );

  // Days-together physical growth milestone keepsakes (hidden when unlit or daysTogether < 7)
  const daysTogether = Math.max(1, Math.floor(Number(config.daysTogether) || 1));
  const milestoneGroups = [];
  if (daysTogether >= 7) {
    const vase7d = buildMilestoneVase7d(sideTable.group, layout.sideTable, dna.accentPalette);
    vase7d.visible = !!starLit;
    milestoneGroups.push(vase7d);
  }
  if (daysTogether >= 30 && deskBundle.zoneGroup && deskBundle.trophySlot) {
    const trophy30d = buildMilestoneTrophy30d(deskBundle.zoneGroup, deskBundle.trophySlot, dna.theme);
    trophy30d.visible = !!starLit;
    milestoneGroups.push(trophy30d);
  }
  if (daysTogether >= 100) {
    const emblem100d = buildMilestoneEmblem100d(root, layout.starBoxPos);
    emblem100d.visible = !!starLit;
    milestoneGroups.push(emblem100d);
  }

  // Soft baked contact AO decals under every grounded furniture item (eliminates any floating look!)
  const aoStrong = createContactShadowMaterial(0.38);
  const aoSoft = createContactShadowMaterial(0.26);
  const aoSpots = [
    [layout.whaleZone.nestPos[0], layout.whaleZone.nestPos[2], 2.02, 2.02, aoStrong],
    [layout.seating.pos[0], layout.seating.pos[2], layout.seating.footprint[0] * 1.18, layout.seating.footprint[1] * 1.18, aoStrong],
    [layout.primaryCabinet.pos[0], layout.primaryCabinet.pos[2], layout.primaryCabinet.footprint[0] * 1.16, layout.primaryCabinet.footprint[1] * 1.24, aoStrong],
    [layout.desk.pos[0], layout.desk.pos[2], layout.desk.footprint[0] * 1.14, layout.desk.footprint[1] * 1.18, aoStrong],
    [layout.deskChair.pos[0], layout.deskChair.pos[2], 0.90, 0.90, aoSoft],
    [layout.plantSlot.pos[0], layout.plantSlot.pos[2], 1.02, 1.02, aoStrong],
    [layout.heroFloorSlot.pos[0], layout.heroFloorSlot.pos[2], 0.92, 0.92, aoSoft],
    [layout.sideTable.pos[0], layout.sideTable.pos[2], 0.96, 0.96, aoSoft],
    [layout.floorLamp.pos[0], layout.floorLamp.pos[2], 0.84, 0.84, aoSoft],
    [layout.whaleZone.moonPos[0], layout.whaleZone.moonPos[2], 0.54, 0.54, aoSoft],
  ];
  if (layout.secondaryCabinet) {
    aoSpots.push([layout.secondaryCabinet.pos[0], layout.secondaryCabinet.pos[2], 1.0, 1.0, aoStrong]);
  }
  for (const [ax, az, aw, ad, mat] of aoSpots) {
    const decal = new THREE.Mesh(new THREE.PlaneGeometry(aw, ad), mat);
    decal.rotation.x = -Math.PI / 2;
    decal.position.set(ax, 0.008, az);
    root.add(decal);
  }

  // Ambient floating golden dust motes (room-wide + extra shimmering motes inside the window beam!)
  const moonPoolMat = createSoftGlowMaterial('#ffb24c', 0.32);
  const moonPool = new THREE.Mesh(new THREE.PlaneGeometry(1.90, 1.90), moonPoolMat);
  moonPool.rotation.x = -Math.PI / 2;
  moonPool.position.set(layout.whaleZone.moonPos[0] + 0.14, 0.032, layout.whaleZone.moonPos[2] - 0.10);
  moonPool.userData.nonInteractive = true;
  root.add(moonPool);

  const moonAuraMat = new THREE.SpriteMaterial({
    map: createBokehSpriteTexture('rgba(255,244,210,0.85)', 'rgba(255,176,72,0.34)'),
    color: new THREE.Color('#ffc46b'),
    transparent: true,
    opacity: 0.52,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });
  const moonAura = new THREE.Sprite(moonAuraMat);
  moonAura.position.set(layout.whaleZone.moonPos[0], 0.34, layout.whaleZone.moonPos[2]);
  moonAura.scale.set(1.05, 1.05, 1);
  moonAura.userData.nonInteractive = true;
  root.add(moonAura);

  const dustCount = 68;
  const dustArr = new Float32Array(dustCount * 3);
  const dustMeta = [];
  const dRnd = mulberry32(202642);
  for (let i = 0; i < dustCount; i++) {
    const inShaft = i >= 42;
    const bx = inShaft ? (-2.55 + dRnd() * 2.85) : (-2.4 + dRnd() * 4.8);
    const by = inShaft ? (0.65 + dRnd() * 2.45) : (0.45 + dRnd() * 3.15);
    const bz = inShaft ? (-1.35 + dRnd() * 2.25) : (-2.4 + dRnd() * 4.8);
    dustArr[i * 3] = bx; dustArr[i * 3 + 1] = by; dustArr[i * 3 + 2] = bz;
    dustMeta.push({ bx, by, bz, ph: dRnd() * Math.PI * 2, sp: 0.28 + dRnd() * 0.44 });
  }
  const dustGeo = new THREE.BufferGeometry();
  dustGeo.setAttribute('position', new THREE.BufferAttribute(dustArr, 3));
  const dustMat = new THREE.PointsMaterial({
    map: createBokehSpriteTexture('rgba(255,248,224,1)', 'rgba(255,208,132,0.48)'),
    color: new THREE.Color('#ffe8b8'),
    size: 0.115,
    transparent: true,
    opacity: 0.78,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });
  root.add(new THREE.Points(dustGeo, dustMat));

  // Reusable 3D heart & mini star particle geometries for petting + unlock FX
  const hShape = new THREE.Shape();
  hShape.moveTo(0, 0);
  hShape.bezierCurveTo(-0.04, 0.04, -0.09, 0.01, -0.07, -0.04);
  hShape.bezierCurveTo(-0.05, -0.08, 0, -0.10, 0, -0.12);
  hShape.bezierCurveTo(0, -0.10, 0.05, -0.08, 0.07, -0.04);
  hShape.bezierCurveTo(0.09, 0.01, 0.04, 0.04, 0, 0);
  const heartGeo = new THREE.ExtrudeGeometry(hShape, {
    depth: 0.018, bevelEnabled: true, bevelSize: 0.006, bevelThickness: 0.006, bevelSegments: 2,
  });
  heartGeo.center();
  const sparkStarGeo = buildStarFacetedGeometry(0.055, 0.024, 0.018);
  const emberSparkGeo = new THREE.OctahedronGeometry(0.026, 0);

  // Cute 3D eighth-note geometry for vinyl turntable music burst
  const noteShape = new THREE.Shape();
  noteShape.absellipse(-0.016, -0.036, 0.024, 0.017, 0, Math.PI * 2, false, 0.25);
  const stemShape = new THREE.Shape();
  stemShape.moveTo(0.002, -0.032);
  stemShape.lineTo(0.012, -0.032);
  stemShape.lineTo(0.012, 0.052);
  stemShape.bezierCurveTo(0.034, 0.044, 0.044, 0.022, 0.036, 0.004);
  stemShape.bezierCurveTo(0.032, 0.018, 0.022, 0.028, 0.012, 0.032);
  stemShape.lineTo(0.002, 0.052);
  stemShape.closePath();
  const musicNoteGeo = new THREE.ExtrudeGeometry([noteShape, stemShape], {
    depth: 0.010,
    bevelEnabled: true,
    bevelSize: 0.003,
    bevelThickness: 0.003,
    bevelSegments: 2,
  });
  musicNoteGeo.center();

  const fxParticles = [];
  const [wx, , wz] = layout.whaleZone.nestPos;

  function spawnVinylNotes(origin) {
    if (!origin) return;
    const count = 5;
    for (let i = 0; i < count; i++) {
      const useNote = i % 2 === 0; // 3 music notes + 2 starlight sparkles
      const col = useNote ? '#ffe285' : '#fff3c2';
      const m = new THREE.Mesh(
        useNote ? musicNoteGeo : sparkStarGeo,
        new THREE.MeshBasicMaterial({ color: col, transparent: true, opacity: 1, toneMapped: false }),
      );
      const angle = (i / count) * Math.PI * 2 + Math.random() * 0.5;
      m.position.set(
        origin.x + Math.cos(angle) * 0.14,
        origin.y + 0.06 + i * 0.04,
        origin.z + Math.sin(angle) * 0.14,
      );
      m.scale.setScalar(useNote ? 0.95 : 0.65);
      m.rotation.y = Math.random() * Math.PI;
      root.add(m);
      fxParticles.push({
        mesh: m,
        vx: Math.cos(angle) * 0.18,
        vy: 0.42 + Math.random() * 0.22,
        vz: Math.sin(angle) * 0.18,
        swayAmp: 0.22,
        swayPh: i * 1.4,
        age: 0,
        life: 1.55 + Math.random() * 0.45,
      });
    }
  }

  function spawnFireplaceSparks(origin) {
    if (!origin) return;
    const colors = ['#fff3b0', '#ffc454', '#ff8229', '#ff4d14'];
    for (let i = 0; i < 20; i++) {
      const m = new THREE.Mesh(
        emberSparkGeo,
        new THREE.MeshBasicMaterial({
          color: colors[i % colors.length],
          transparent: true,
          opacity: 1,
          toneMapped: false,
        }),
      );
      m.position.set(
        origin.x + (Math.random() - 0.5) * 0.36,
        origin.y + (Math.random() - 0.15) * 0.18,
        origin.z + (Math.random() - 0.5) * 0.22,
      );
      m.scale.setScalar(0.65 + Math.random() * 0.85);
      root.add(m);
      fxParticles.push({
        mesh: m,
        vx: (Math.random() - 0.5) * 0.78,
        vy: 0.95 + Math.random() * 0.90,
        vz: (Math.random() - 0.5) * 0.78,
        drag: 1.4,
        age: 0,
        life: 0.95 + Math.random() * 0.55,
      });
    }
  }

  function spawnHeartBurst(count = 7, includeStars = false) {
    for (let i = 0; i < count; i++) {
      const useStar = includeStars && i % 2 === 1;
      const col = useStar ? '#ffe07d' : (i % 2 === 0 ? '#ff8fa3' : '#ffd166');
      const m = new THREE.Mesh(
        useStar ? sparkStarGeo : heartGeo,
        new THREE.MeshBasicMaterial({ color: col, transparent: true, opacity: 1, toneMapped: false }),
      );
      m.position.set(
        wx + (Math.random() - 0.5) * 0.65,
        0.74 + Math.random() * 0.18,
        wz + (Math.random() - 0.5) * 0.65,
      );
      m.rotation.y = Math.random() * Math.PI;
      root.add(m);
      fxParticles.push({
        mesh: m,
        vx: (Math.random() - 0.5) * (includeStars ? 0.55 : 0.24),
        vy: (includeStars ? 0.62 : 0.42) + Math.random() * 0.36,
        vz: (Math.random() - 0.5) * (includeStars ? 0.55 : 0.24),
        age: 0,
        life: 1.5 + Math.random() * 0.55,
      });
    }
  }

  function spawnStarUnlockFx() {
    // Golden stardust rising from the Star shadowbox, front collector plaque, and around the whale!
    const origins = [
      layout.starBoxPos,
      [-0.04, 0.0, 3.10],
      [wx, 0.55, wz],
    ];
    for (const [ox, oy, oz] of origins) {
      for (let i = 0; i < 12; i++) {
        const m = new THREE.Mesh(
          sparkStarGeo,
          new THREE.MeshBasicMaterial({
            color: i % 3 === 0 ? '#fff3c4' : '#ffc954',
            transparent: true,
            opacity: 1,
            toneMapped: false,
          }),
        );
        m.position.set(
          ox + (Math.random() - 0.5) * 1.1,
          oy + (Math.random() - 0.3) * 0.5,
          oz + (Math.random() - 0.5) * 0.5,
        );
        m.scale.setScalar(0.65 + Math.random() * 0.75);
        root.add(m);
        fxParticles.push({
          mesh: m,
          vx: (Math.random() - 0.5) * 0.45,
          vy: 0.55 + Math.random() * 0.55,
          vz: (Math.random() - 0.5) * 0.45,
          age: 0,
          life: 1.85 + Math.random() * 0.65,
        });
      }
    }
  }

  let petBounce = 0;
  let blushBoost = 0;
  let lastArcadeT = -10;
  let lastDustT = -10;
  let bubbleBurstCooldown = 0;
  let vinylSpinning = true;
  let vinylSpeed = 1.0;
  let floorLampOn = true;
  let floorLampFade = 1.0;
  let baseFloorShadeEmissive = 0.94;
  let baseFloorAuraOpacity = 0.44;
  let baseFloorPoolOpacity = 0.32;
  const offShadeColor = baseShadeColor.clone().multiplyScalar(0.68);
  const offBulbColor = new THREE.Color('#8c867c');
  let starPulse = 0;
  const happyBlush = new THREE.Color('#ff5d7a');

  function applyFloorLampVisuals(fade) {
    const f = Math.max(0, Math.min(1, fade));
    floorShadeMat.emissiveIntensity = baseFloorShadeEmissive * f;
    floorShadeMat.color.copy(offShadeColor).lerp(baseShadeColor, f);
    floorLampBulbMat.color.copy(offBulbColor).lerp(baseBulbColor, f);
    floorLampAuraMat.opacity = baseFloorAuraOpacity * f;
    flAura.visible = f > 0.01;
    floorPoolMat.opacity = baseFloorPoolOpacity * f;
  }

  // Anchor coordinates for dynamic lights matching this layout
  const lightAnchors = {
    moonPos: [layout.whaleZone.moonPos[0], 0.48, layout.whaleZone.moonPos[2]],
    deskLampPos: [deskBundle.deskLampWorld.x, deskBundle.deskLampWorld.y, deskBundle.deskLampWorld.z],
    floorLampPos: [layout.floorLamp.pos[0], 1.72, layout.floorLamp.pos[2]],
    starSpotPos: [layout.starBoxPos[0], layout.starBoxPos[1] + 0.44, layout.starBoxPos[2] + 0.48],
    monitorPos: [deskBundle.monitorWorld.x, deskBundle.monitorWorld.y, deskBundle.monitorWorld.z],
  };

  return {
    root,
    layout,
    traits,
    lightAnchors,
    whale,
    moonGroup,
    moonGlowMat,
    floorLampBulbMat,
    floorShadeMat,
    deskBulbMat: deskBundle.deskBulbMat,
    wallStory,
    sideTable,
    dustMat,
    applyAtmosphereMood(moodKey, starLitNow) {
      const warmScale = moodKey === 'morning' ? 0.14 : (moodKey === 'sunset' ? 0.76 : 1.0);
      baseFloorShadeEmissive = moodKey === 'morning' ? 0.08 : (moodKey === 'sunset' ? 0.68 : 0.94);
      baseFloorAuraOpacity = 0.44 * warmScale;
      baseFloorPoolOpacity = 0.32 * warmScale;
      applyFloorLampVisuals(floorLampFade);
      moonPoolMat.opacity = 0.32 * warmScale;
      moonAuraMat.opacity = 0.44 * warmScale;
      if (deskBundle.applyMood) {
        deskBundle.applyMood(moodKey);
      } else {
        deskBundle.deskPoolMat.opacity = 0.34 * warmScale;
        deskBundle.shadeMat.emissiveIntensity = moodKey === 'morning' ? 0.12 : (moodKey === 'sunset' ? 0.48 : 0.68);
      }
      sideTable.flameHaloMat.opacity = moodKey === 'morning' ? 0.18 : 0.64;
      sideTable.candlePoolMat.opacity = 0.26 * warmScale;
      wallStory.starWashMat.opacity = starLitNow ? (moodKey === 'morning' ? 0.14 : 0.36) : 0.0;
      dustMat.color.set(moodKey === 'morning' ? '#fff7e0' : (moodKey === 'sunset' ? '#ffd09c' : '#ffe6b0'));
      dustMat.opacity = moodKey === 'morning' ? 0.62 : (moodKey === 'sunset' ? 0.86 : 0.78);
    },
    hasActiveFx() {
      const lampTarget = floorLampOn ? 1.0 : 0.0;
      const vinylTarget = vinylSpinning ? 1.0 : 0.0;
      return petBounce > 0
        || starPulse > 0
        || fxParticles.length > 0
        || Math.abs(floorLampFade - lampTarget) > 0.002
        || Math.abs(vinylSpeed - vinylTarget) > 0.002
        || Boolean(deskBundle.hasActiveFx?.());
    },
    triggerPet(combo = 1) {
      petBounce = 1.0;
      blushBoost = 1.0;
      if (combo >= 3) {
        bubbleBurstCooldown = 2.6;
        spawnHeartBurst(16, true);
      } else {
        spawnHeartBurst(7, false);
      }
    },
    triggerStarUnlockCelebration() {
      petBounce = 1.1;
      blushBoost = 1.0;
      starPulse = 1.0;
      spawnStarUnlockFx();
    },
    toggleVinyl() {
      vinylSpinning = !vinylSpinning;
      if (heroBundle.vinylLedMat) {
        heroBundle.vinylLedMat.color.set(vinylSpinning ? '#ffae42' : '#4a3a2a');
      }
      if (vinylSpinning && heroBundle.vinylWorldPos) {
        spawnVinylNotes(heroBundle.vinylWorldPos);
      }
      return vinylSpinning;
    },
    stokeFireplace() {
      if (deskBundle.zoneStyle !== 'hearth_library' || !deskBundle.stokeFireplace) return false;
      const origin = deskBundle.stokeFireplace();
      spawnFireplaceSparks(origin);
      return true;
    },
    getFireplaceSurge() {
      return deskBundle.getStokeSurge ? deskBundle.getStokeSurge() : 0;
    },
    toggleFloorLamp() {
      floorLampOn = !floorLampOn;
      return floorLampOn;
    },
    getFloorLampFactor() {
      return floorLampFade;
    },
    isFloorLampOn() {
      return floorLampOn;
    },
    isVinylSpinning() {
      return vinylSpinning;
    },
    setStarLit(lit, serialNo) {
      const on = !!lit;
      wallStory.starGoldMat.color.set(on ? '#ffd66b' : '#707888');
      wallStory.starGoldMat.emissive.set(on ? '#ffaa2b' : '#000000');
      wallStory.starGoldMat.emissiveIntensity = on ? 0.65 : 0;
      wallStory.starGoldMat.roughness = on ? 0.18 : 0.48;
      wallStory.picLedMat.emissiveIntensity = on ? 2.8 : 0.06;
      wallStory.starWashMat.opacity = on ? 0.36 : 0.0;
      wallStory.updateStarPlate(on, serialNo);
      for (const mg of milestoneGroups) mg.visible = on;
    },
    animate(t, dt, isDragging = false) {
      if (petBounce > 0) petBounce = Math.max(0, petBounce - dt * 1.85);
      if (blushBoost > 0) {
        blushBoost = Math.max(0, blushBoost - dt * 0.7);
        whale.blushMat.color.copy(whale.baseBlushColor).lerp(happyBlush, blushBoost * 0.65);
      }
      if (bubbleBurstCooldown > 0) bubbleBurstCooldown = Math.max(0, bubbleBurstCooldown - dt);
      if (starPulse > 0) {
        starPulse = Math.max(0, starPulse - dt * 0.85);
        wallStory.starMesh.scale.setScalar(1 + Math.sin(starPulse * Math.PI) * 0.16);
      } else {
        wallStory.starMesh.scale.setScalar(1);
      }

      const jump = Math.sin(petBounce * Math.PI * 2.5) * 0.12 * petBounce;
      const breath = Math.sin(t * 1.75);
      whale.whaleRoot.scale.set(
        1 + breath * 0.022 + petBounce * 0.06,
        1 - breath * 0.018 + Math.max(0, jump) * 0.8,
        1 + breath * 0.02,
      );
      whale.whaleRoot.position.y = 0.125 + Math.max(0, jump);
      whale.accessoryGroup.rotation.z = whale.baseAccRotZ + Math.sin(t * 1.75 - 0.6) * 0.032;

      if (bubbleBurstCooldown > 0) {
        whale.noseBubble.visible = false;
      } else {
        const bCycle = (t * 0.25) % 1;
        if (bCycle < 0.84) {
          const bScale = 0.18 + 0.95 * Math.sin((bCycle / 0.84) * Math.PI * 0.5) + Math.sin(t * 5) * 0.04;
          whale.noseBubble.visible = true;
          whale.noseBubble.scale.setScalar(bScale);
        } else {
          whale.noseBubble.visible = false;
        }
      }

      for (const z of whale.zSprites) {
        const p = (t * 0.26 + z.phase) % 1;
        z.sp.position.set(0.18 + Math.sin(p * 5) * 0.06, 0.72 + p * 0.68, 0.05 - p * 0.12);
        z.sp.material.opacity = Math.sin(p * Math.PI) * 0.85;
        const sc = 0.11 + p * 0.10;
        z.sp.scale.set(sc, sc, 1);
      }

      const lampTarget = floorLampOn ? 1.0 : 0.0;
      if (Math.abs(floorLampFade - lampTarget) > 0.001) {
        floorLampFade += (lampTarget - floorLampFade) * Math.min(1, dt * 7.5);
        if (Math.abs(floorLampFade - lampTarget) <= 0.002) floorLampFade = lampTarget;
        applyFloorLampVisuals(floorLampFade);
      }

      const vinylTarget = vinylSpinning ? 1.0 : 0.0;
      if (Math.abs(vinylSpeed - vinylTarget) > 0.001) {
        vinylSpeed += (vinylTarget - vinylSpeed) * Math.min(1, dt * 5.2);
        if (Math.abs(vinylSpeed - vinylTarget) <= 0.002) vinylSpeed = vinylTarget;
      }
      if (heroBundle.vinylDisc && vinylSpeed > 0.001) {
        heroBundle.vinylDisc.rotation.y -= dt * 1.65 * vinylSpeed;
      }
      if (heroBundle.vinylTonearm) {
        const armTarget = vinylSpinning ? 0.0 : -0.24;
        heroBundle.vinylTonearm.rotation.y += (armTarget - heroBundle.vinylTonearm.rotation.y) * Math.min(1, dt * 7.0);
      }
      if (heroBundle.arcadeScreenCtrl && !isDragging && (t - lastArcadeT >= 0.10 || t < lastArcadeT)) {
        lastArcadeT = t;
        heroBundle.arcadeScreenCtrl.redraw(t);
      }
      if (heroBundle.shipGroup) {
        heroBundle.shipGroup.rotation.z = Math.sin(t * 1.4) * 0.045;
      }
      if (heroBundle.scopeTube) {
        heroBundle.scopeTube.rotation.y = 1.08 + Math.sin(t * 0.35) * 0.08;
      }
      const orb = floorArmillary || heroBundle.tabletopOrb;
      if (orb) {
        orb.ring1.rotation.y = t * 0.55;
        orb.ring2.rotation.x = t * 0.42;
      }

      if (deskBundle.animate) {
        deskBundle.animate(t, dt, isDragging);
      } else {
        for (const sm of deskBundle.steamMats) sm.uniforms.uTime.value = t;
        deskBundle.mainMonCtrl.redraw(t);
      }

      for (const ff of terrarium.fireflies) {
        ff.mesh.position.set(
          ff.base.x + Math.sin(t * 1.4 + ff.ph) * 0.022,
          ff.base.y + Math.cos(t * 1.8 + ff.ph) * 0.026,
          ff.base.z + Math.sin(t * 1.1 + ff.ph * 1.3) * 0.022,
        );
      }
      for (const pol of wallStory.polaroids) {
        pol.pivot.rotation.z = pol.baseZ + Math.sin(t * 1.2 + pol.phase) * 0.022;
      }
      sideTable.flame.scale.set(
        1 + Math.sin(t * 14) * 0.08,
        1 + Math.cos(t * 11.5) * 0.12,
        1 + Math.sin(t * 13) * 0.08,
      );
      const flamePulse = 0.27 + Math.sin(t * 10.5) * 0.025 + Math.cos(t * 6.8) * 0.015;
      sideTable.flameHalo.scale.set(flamePulse, flamePulse, 1);

      if (t - lastDustT >= 0.033 || t < lastDustT) {
        lastDustT = t;
        const dp = dustGeo.attributes.position;
        for (let i = 0; i < dustCount; i++) {
          const m = dustMeta[i];
          dp.setXYZ(
            i,
            m.bx + Math.sin(t * m.sp + m.ph) * 0.14,
            m.by + Math.cos(t * m.sp * 0.8 + m.ph) * 0.11,
            m.bz + Math.sin(t * m.sp * 0.6 + m.ph * 1.5) * 0.12,
          );
        }
        dp.needsUpdate = true;
      }

      for (let i = fxParticles.length - 1; i >= 0; i--) {
        const pt = fxParticles[i];
        pt.age += dt;
        if (pt.drag) {
          const damp = Math.max(0.2, 1 - pt.drag * dt);
          pt.vx *= damp;
          pt.vz *= damp;
          pt.vy *= Math.max(0.4, 1 - pt.drag * 0.45 * dt);
        }
        const sway = pt.swayAmp ? Math.sin(pt.age * 4.5 + (pt.swayPh || 0)) * pt.swayAmp : 0;
        pt.mesh.position.x += (pt.vx + sway) * dt;
        pt.mesh.position.y += pt.vy * dt;
        pt.mesh.position.z += pt.vz * dt;
        pt.mesh.rotation.y += dt * 2.6;
        pt.mesh.material.opacity = Math.max(0, 1 - pt.age / pt.life);
        if (pt.age >= pt.life) {
          root.remove(pt.mesh);
          pt.mesh.material.dispose();
          fxParticles.splice(i, 1);
        }
      }
    },
    disposeExtra() {
      heartGeo.dispose();
      sparkStarGeo.dispose();
      emberSparkGeo.dispose();
      musicNoteGeo.dispose();
    },
  };
}
