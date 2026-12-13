import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js';
import {
  SCHEMA_VERSION,
  DEFAULT_DNA,
  normalizeDna,
  computeDnaHash,
  randomDna,
  THEME_PRESETS,
  WHALE_PALETTE_PRESETS,
  LAYOUT_LABELS,
  ACCESSORY_LABELS,
  ZONE_LABELS,
  BED_LABELS,
  deriveRoomTraits,
} from './dna.js';
import { getTimeOfDayBucket, createSoftGlowMaterial, mulberry32 } from './materials.js';
import { buildArchitecture } from './architecture.js';
import { buildPropsAndWhale } from './whale_and_props.js';

/**
 * Custom 3-mood Cinema Diorama PMREM Studio Environments (generated once at startup -> 0ms/frame!).
 * Replaces sterile white RoomEnvironment so brass, 3D embossed lettering, & waxed oak reflect cinema tones.
 */
function buildCinemaEnvMaps(renderer) {
  const pmrem = new THREE.PMREMGenerator(renderer);
  pmrem.compileEquirectangularShader();

  const specs = {
    night: {
      bg: '#0c1326',
      panels: [
        // Cool sapphire moonlight softbox on -X (window side)
        { pos: [-10, 4.5, -1], size: [9, 7], rotY: Math.PI / 2, color: '#6b9cff', mult: 3.2 },
        // Warm honey interior overhead & front-right cozy bounce panels
        { pos: [6, 7.5, 5], size: [9, 6], rotY: -Math.PI * 0.75, color: '#ffbd70', mult: 2.8 },
        { pos: [2, 2.5, 10], size: [10, 4], rotY: Math.PI, color: '#ffa858', mult: 1.9 },
        // Deep indigo zenith & warm walnut floor bounce
        { pos: [0, 12, 0], size: [18, 18], rotX: Math.PI / 2, color: '#273a6e', mult: 1.4 },
        { pos: [0, -8, 0], size: [18, 18], rotX: -Math.PI / 2, color: '#3b2416', mult: 1.1 },
      ],
    },
    sunset: {
      bg: '#1c1022',
      panels: [
        // Blazing low molten-apricot sunset softbox on -X
        { pos: [-10, 3.2, -1], size: [10, 7], rotY: Math.PI / 2, color: '#ff8e47', mult: 4.2 },
        // Warm rose-gold rim panel
        { pos: [7, 6.5, 6], size: [9, 6], rotY: -Math.PI * 0.75, color: '#ffc288', mult: 2.6 },
        // Cool twilight plum zenith
        { pos: [0, 12, 0], size: [18, 18], rotX: Math.PI / 2, color: '#6c5a9e', mult: 1.6 },
        // Warm amber floor bounce
        { pos: [0, -8, 0], size: [18, 18], rotX: -Math.PI / 2, color: '#4d281c', mult: 1.2 },
      ],
    },
    morning: {
      bg: '#8ab8df',
      panels: [
        // Crisp sunlit champagne softbox on -X
        { pos: [-10, 6.5, 1], size: [10, 8], rotY: Math.PI / 2, color: '#fff4d6', mult: 3.6 },
        // Airy sky-ivory fill panels
        { pos: [8, 7.5, 7], size: [10, 7], rotY: -Math.PI * 0.75, color: '#e6f3ff', mult: 2.3 },
        { pos: [0, 12, 0], size: [18, 18], rotX: Math.PI / 2, color: '#c4e3ff', mult: 2.0 },
        { pos: [0, -8, 0], size: [18, 18], rotX: -Math.PI / 2, color: '#7d624a', mult: 1.2 },
      ],
    },
  };

  const out = {};
  for (const [mood, spec] of Object.entries(specs)) {
    const envScene = new THREE.Scene();
    envScene.background = new THREE.Color(spec.bg);
    const geos = [];
    const mats = [];
    for (const p of spec.panels) {
      const geo = new THREE.PlaneGeometry(p.size[0], p.size[1]);
      const col = new THREE.Color(p.color).multiplyScalar(p.mult);
      const mat = new THREE.MeshBasicMaterial({ color: col, side: THREE.DoubleSide });
      const mesh = new THREE.Mesh(geo, mat);
      mesh.position.set(...p.pos);
      if (p.rotX) mesh.rotation.x = p.rotX;
      if (p.rotY) mesh.rotation.y = p.rotY;
      envScene.add(mesh);
      geos.push(geo);
      mats.push(mat);
    }
    out[mood] = pmrem.fromScene(envScene, 0.04);
    geos.forEach((g) => g.dispose());
    mats.forEach((m) => m.dispose());
  }
  pmrem.dispose();
  return out;
}

/**
 * Single-draw-call GPU outer floating-island atmospheric bokeh starfield (100% D3D11 NaN-safe, zero pow()!).
 */
function buildOuterAtmosphere(scene) {
  const count = 88;
  const positions = new Float32Array(count * 3);
  const scales = new Float32Array(count);
  const phases = new Float32Array(count);
  const mixes = new Float32Array(count);
  const rnd = mulberry32(884219);

  for (let i = 0; i < count; i++) {
    const angle = rnd() * Math.PI * 2;
    const radius = 6.2 + rnd() * 5.2;
    const y = -0.8 + rnd() * 5.8;
    positions[i * 3] = Math.cos(angle) * radius;
    positions[i * 3 + 1] = y;
    positions[i * 3 + 2] = Math.sin(angle) * radius;
    scales[i] = 8.0 + rnd() * 16.0;
    phases[i] = rnd() * Math.PI * 2;
    mixes[i] = rnd();
  }

  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(positions, 3));
  geo.setAttribute('aScale', new THREE.BufferAttribute(scales, 1));
  geo.setAttribute('aPhase', new THREE.BufferAttribute(phases, 1));
  geo.setAttribute('aMix', new THREE.BufferAttribute(mixes, 1));

  const mat = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
    uniforms: {
      uTime: { value: 0 },
      uPixelRatio: { value: 1 },
      uOpacity: { value: 0.65 },
      uColorA: { value: new THREE.Color('#ffe5a8') },
      uColorB: { value: new THREE.Color('#8cb8ff') },
    },
    vertexShader: `
      attribute float aScale;
      attribute float aPhase;
      attribute float aMix;
      uniform float uTime;
      uniform float uPixelRatio;
      varying float vTwinkle;
      varying float vMix;
      void main() {
        vec3 p = position;
        p.y += sin(uTime * 0.35 + aPhase) * 0.24;
        p.x += cos(uTime * 0.22 + aPhase * 1.3) * 0.16;
        vec4 mvPos = modelViewMatrix * vec4(p, 1.0);
        float dist = max(2.0, -mvPos.z);
        gl_PointSize = clamp(aScale * uPixelRatio * (11.0 / dist), 2.2, 26.0);
        vTwinkle = 0.45 + 0.55 * sin(uTime * 1.25 + aPhase * 2.1);
        vMix = aMix;
        gl_Position = projectionMatrix * mvPos;
      }
    `,
    fragmentShader: `
      uniform float uOpacity;
      uniform vec3 uColorA;
      uniform vec3 uColorB;
      varying float vTwinkle;
      varying float vMix;
      void main() {
        vec2 c = gl_PointCoord - vec2(0.5);
        float d = clamp(length(c) * 2.0, 0.0, 1.0);
        float inv = 1.0 - d;
        // Soft photographic bokeh profile: bright pin core + creamy falloff (zero pow() -> D3D11 NaN-safe!)
        float halo = inv * inv;
        float core = smoothstep(0.42, 0.0, d);
        float alpha = clamp((halo * 0.62 + core * 0.55) * vTwinkle * uOpacity, 0.0, 1.0);
        if (alpha < 0.008) discard;
        vec3 col = mix(uColorA, uColorB, vMix);
        gl_FragColor = vec4(col, alpha);
      }
    `,
  });

  const points = new THREE.Points(geo, mat);
  points.frustumCulled = false;
  scene.add(points);
  return { points, geo, mat };
}

const MOOD_RIGS = {
  night: {
    envIntensity: 0.30,
    exposure: 1.06,
    hemiSky: '#5078cc',
    hemiGnd: '#2b1a12',
    hemiInt: 0.28,
    keyColor: '#6f9eff',
    keyPos: [-8.8, 6.0, -1.2],
    keyInt: 1.05,
    fillColor: '#ffba7c',
    fillInt: 0.24,
    moonLampInt: 1.98,
    deskLampInt: 1.65,
    floorLampInt: 2.38,
    starSpotInt: 2.72,
    fairyAmbientInt: 0.94,
    monGlowInt: 0.56,
    rainAmount: 1.0,
    shaftColor: '#6f9eff',
    shaftOpacity: 0.22,
    shaftAngle: 0.64,
    goboColor: '#76aaff',
    goboOpacity: 0.21,
    goboPosX: -0.78,
    goboScaleY: 0.96,
    curtainEmissive: '#5888e0',
    curtainEmissiveInt: 0.20,
    fairyHaloOpacity: 0.58,
    plinthAuraColor: '#3f68b8',
    plinthAuraOpacity: 0.24,
    outerBokehColorA: '#ffe5a8',
    outerBokehColorB: '#8bb8ff',
    outerBokehOpacity: 0.68,
    bulbEmissive: 2.25,
    moonEmissive: 1.05,
    bloomStrength: 0.28,
    bloomThreshold: 0.90,
  },
  sunset: {
    envIntensity: 0.36,
    exposure: 1.04,
    hemiSky: '#ffaa76',
    hemiGnd: '#3b211c',
    hemiInt: 0.40,
    keyColor: '#ff8a42',
    keyPos: [-10.0, 3.3, -0.5],
    keyInt: 2.48,
    fillColor: '#7f89d9',
    fillInt: 0.30,
    moonLampInt: 1.38,
    deskLampInt: 1.28,
    floorLampInt: 1.68,
    starSpotInt: 2.25,
    fairyAmbientInt: 0.72,
    monGlowInt: 0.36,
    rainAmount: 0.0,
    shaftColor: '#ff9c4a',
    shaftOpacity: 0.28,
    shaftAngle: 0.82,
    goboColor: '#ff9c4a',
    goboOpacity: 0.29,
    goboPosX: -0.46,
    goboScaleY: 1.12,
    curtainEmissive: '#ff964c',
    curtainEmissiveInt: 0.32,
    fairyHaloOpacity: 0.46,
    plinthAuraColor: '#c96848',
    plinthAuraOpacity: 0.24,
    outerBokehColorA: '#ffd28c',
    outerBokehColorB: '#ff8da8',
    outerBokehOpacity: 0.62,
    bulbEmissive: 2.05,
    moonEmissive: 0.94,
    bloomStrength: 0.25,
    bloomThreshold: 0.92,
  },
  morning: {
    envIntensity: 0.42,
    exposure: 1.00,
    hemiSky: '#fff6ee',
    hemiGnd: '#8a725a',
    hemiInt: 0.58,
    keyColor: '#fff2d6',
    keyPos: [-8.2, 7.6, 1.5],
    keyInt: 2.15,
    fillColor: '#d4e4ff',
    fillInt: 0.36,
    moonLampInt: 0.20,
    deskLampInt: 0.28,
    floorLampInt: 0.24,
    starSpotInt: 1.05,
    fairyAmbientInt: 0.10,
    monGlowInt: 0.16,
    rainAmount: 0.0,
    shaftColor: '#fff2cc',
    shaftOpacity: 0.18,
    shaftAngle: 0.50,
    goboColor: '#fff0c4',
    goboOpacity: 0.22,
    goboPosX: -0.92,
    goboScaleY: 0.86,
    curtainEmissive: '#fff4dc',
    curtainEmissiveInt: 0.22,
    fairyHaloOpacity: 0.08,
    plinthAuraColor: '#d9ecff',
    plinthAuraOpacity: 0.20,
    outerBokehColorA: '#fff8e2',
    outerBokehColorB: '#cbe6ff',
    outerBokehOpacity: 0.46,
    bulbEmissive: 0.38,
    moonEmissive: 0.26,
    bloomStrength: 0.09,
    bloomThreshold: 1.24,
  },
};

function detectIsMobile() {
  if (typeof navigator === 'undefined') return false;
  const ua = navigator.userAgent || '';
  if (/Android|iPhone|iPad|iPod|HarmonyOS|OpenHarmony|Mobile/i.test(ua)) return true;
  return typeof window !== 'undefined' && window.innerWidth <= 768 && (navigator.maxTouchPoints || 0) > 1;
}

function resolveQualityMode(requested) {
  if (requested === 'high' || requested === 'balanced') return requested;
  return detectIsMobile() ? 'balanced' : 'high';
}

function postBridgeMessage(payload) {
  try {
    if (window.WhaleIslandBridge && typeof window.WhaleIslandBridge.postMessage === 'function') {
      window.WhaleIslandBridge.postMessage(JSON.stringify(payload));
    }
  } catch {
    // Host bridge unavailable in standalone browser mode
  }
}

function disposeObjectTree(root) {
  if (!root) return;
  const disposedGeos = new Set();
  const disposedMats = new Set();
  const disposedTexs = new Set();

  root.traverse((obj) => {
    if (obj.geometry && !disposedGeos.has(obj.geometry)) {
      obj.geometry.dispose();
      disposedGeos.add(obj.geometry);
    }
    if (obj.material) {
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      for (const m of mats) {
        if (!m || disposedMats.has(m)) continue;
        disposedMats.add(m);
        for (const k of ['map', 'bumpMap', 'normalMap', 'roughnessMap', 'metalnessMap', 'emissiveMap', 'alphaMap', 'aoMap']) {
          const tex = m[k];
          if (tex && typeof tex.dispose === 'function' && !disposedTexs.has(tex)) {
            tex.dispose();
            disposedTexs.add(tex);
          }
        }
        if (typeof m.dispose === 'function') m.dispose();
      }
    }
  });
}

function buildPetLines(cfg, timeBucket) {
  const themeLabel = (THEME_PRESETS[cfg.dna.theme] || THEME_PRESETS.cream_studio).labelZh;
  const serialText = cfg.starLit && cfg.serialNo
    ? `第 ${String(cfg.serialNo).padStart(5, '0')} 号鲸屿`
    : '这间鲸屿小屋';

  const byTime = {
    lateNight: [
      '🐋 这么晚还在忙呀，我把台灯调暖了一档，留着热拿铁陪你',
      `✨ ${serialText}的暖灯今晚一直为你亮着哦`,
      '☕ 桌上的心形拿铁还是 68°C 的，写完这段早点休息呀',
    ],
    morning: [
      '🐋 早安呀！窗外刚刚亮起来，今天也要顺顺利利',
      `✨ 欢迎回到${themeLabel}，小鲸鱼已经醒来等你啦`,
      '☕ 新鲜冲好的热拿铁在桌上，慢慢来不着急',
    ],
    afternoon: [
      '🐋 呼噜… 午后晒着柔光打盹最舒服了，要不要歇三分钟？',
      `✨ 在${themeLabel}里陪你度过第 ${cfg.daysTogether} 个温暖的日子`,
      '🍪 桌上有刚烤好的巧克力曲奇，犒劳一下自己吧',
    ],
    evening: [
      '🐋 辛苦一天回来啦，串灯已经提前为你点亮咯',
      `✨ ${serialText}的晚风好温柔，今晚也静静陪着你`,
      '☕ 歇口气喝口热拿铁，剩下的交给我守着吧',
    ],
  };
  return byTime[timeBucket] || byTime.lateNight;
}

export async function mountWhaleIsland(container, initialConfig = {}) {
  const params = new URLSearchParams(window.location.search);
  const isHeadless = params.get('headless') === '1';
  let isEmbeddedMode = initialConfig.embedded === true
    || params.get('embed') === '1'
    || params.get('hud') === '0';

  let qualitySetting = initialConfig.quality || 'auto';
  let activeQuality = isHeadless ? 'high' : resolveQualityMode(qualitySetting);

  let currentConfig = {
    serialNo: initialConfig.serialNo !== undefined ? initialConfig.serialNo : 42,
    githubId: initialConfig.githubId !== undefined ? initialConfig.githubId : 1048576,
    handle: initialConfig.handle || 'stargazer',
    daysTogether: Math.max(1, Math.floor(Number(initialConfig.daysTogether ?? initialConfig.days ?? 108) || 1)),
    starLit: initialConfig.starLit !== undefined ? !!initialConfig.starLit : true,
    dna: normalizeDna(initialConfig.dna || DEFAULT_DNA),
  };

  let currentMood = MOOD_RIGS[initialConfig.mood]
    ? initialConfig.mood
    : currentConfig.dna.defaultMood;
  let currentCam = 'overview';
  let simTime = 0;
  let paused = isHeadless;
  let disposed = false;
  let rafId = null;
  let camTween = null;
  let lastInteractionMs = performance.now();
  let lastRenderMs = 0;
  let petQuoteIdx = 0;
  let petComboCount = 0;
  let lastPetMs = 0;

  const w0 = container.clientWidth || window.innerWidth || 800;
  const h0 = container.clientHeight || window.innerHeight || 600;
  let lastAppliedAspect = w0 / Math.max(1, h0);

  const renderer = new THREE.WebGLRenderer({
    antialias: true,
    alpha: true,
    powerPreference: activeQuality === 'balanced' ? 'default' : 'high-performance',
    preserveDrawingBuffer: false,
  });

  // Detect integrated GPU (Intel UHD/Iris, AMD APU, mobile Adreno/Mali) to keep desktop & mobile silky 60fps!
  let isIntegratedGpu = false;
  try {
    const gl = renderer.getContext();
    const dbg = gl && gl.getExtension('WEBGL_debug_renderer_info');
    const gpuStr = dbg ? String(gl.getParameter(dbg.UNMASKED_RENDERER_WEBGL) || '') : '';
    isIntegratedGpu = /Intel|UHD|Iris|Radeon\(TM\) Graphics|SwiftShader|Adreno|Mali|Apple GPU/i.test(gpuStr);
  } catch {
    // Ignore restricted WebGL debug info
  }
  if (!isHeadless && qualitySetting === 'auto' && isIntegratedGpu) {
    activeQuality = 'balanced';
  }

  const getTargetDpr = () => {
    const dpr = window.devicePixelRatio || 1;
    if (isHeadless) return Math.min(dpr, 2);
    return activeQuality === 'balanced' ? Math.min(dpr, 1.5) : Math.min(dpr, 2);
  };
  renderer.setPixelRatio(getTargetDpr());
  renderer.setSize(w0, h0);
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  renderer.shadowMap.autoUpdate = false; // Static shadow map: re-bake only on rebuild/mood change -> 0 shadow passes during 60fps orbiting!
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.05;
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  container.appendChild(renderer.domElement);

  const scene = new THREE.Scene();
  const cinemaEnvs = buildCinemaEnvMaps(renderer);
  scene.environment = cinemaEnvs.night.texture;
  scene.environmentIntensity = 0.30;
  const outerAtmos = buildOuterAtmosphere(scene);
  outerAtmos.mat.uniforms.uPixelRatio.value = renderer.getPixelRatio();

  const camera = new THREE.PerspectiveCamera(31, w0 / h0, 0.1, 80);
  const controls = new OrbitControls(camera, renderer.domElement);
  controls.enableDamping = true;
  controls.dampingFactor = 0.065;
  controls.minDistance = 2.4;
  controls.maxDistance = 17.5;
  controls.maxPolarAngle = Math.PI * 0.495;

  // Post-processing with adaptive MSAA (4x desktop / 2x balanced mobile)
  const maxSamples = renderer.capabilities.maxSamples || 0;
  const getSamples = () => {
    const desired = activeQuality === 'balanced' ? 2 : 4;
    return Math.min(desired, maxSamples);
  };

  let composer = null;
  let renderTarget = null;
  let bloomPass = null;
  function buildComposer(width, height) {
    if (composer) composer.dispose();
    if (renderTarget) renderTarget.dispose();
    const pr = renderer.getPixelRatio();
    renderTarget = new THREE.WebGLRenderTarget(
      Math.max(1, Math.floor(width * pr)),
      Math.max(1, Math.floor(height * pr)),
      { type: THREE.HalfFloatType, samples: getSamples() },
    );
    composer = new EffectComposer(renderer, renderTarget);
    composer.addPass(new RenderPass(scene, camera));
    // Half-res Bloom cuts post-processing GPU fill-rate by 75% with identical soft halation!
    bloomPass = new UnrealBloomPass(
      new THREE.Vector2(Math.max(1, Math.floor(width * 0.5)), Math.max(1, Math.floor(height * 0.5))),
      0.24,
      0.56,
      0.96,
    );
    composer.addPass(bloomPass);
    composer.addPass(new OutputPass());
  }
  buildComposer(w0, h0);
  // Bloom size onResize set, or null while the composer's own sizing stands.
  let liveBloomSize = null;

  // Soft ground shadow below the wood diorama base
  const gShadowCan = document.createElement('canvas');
  gShadowCan.width = 256; gShadowCan.height = 256;
  const gsCtx = gShadowCan.getContext('2d');
  const gsGrad = gsCtx.createRadialGradient(128, 128, 20, 128, 128, 124);
  gsGrad.addColorStop(0, 'rgba(0,0,0,0.68)');
  gsGrad.addColorStop(0.62, 'rgba(0,0,0,0.30)');
  gsGrad.addColorStop(1, 'rgba(0,0,0,0)');
  gsCtx.fillStyle = gsGrad; gsCtx.fillRect(0, 0, 256, 256);
  const gShadowTex = new THREE.CanvasTexture(gShadowCan);
  const gShadowMesh = new THREE.Mesh(
    new THREE.PlaneGeometry(10.8, 10.8),
    new THREE.MeshBasicMaterial({ map: gShadowTex, transparent: true, depthWrite: false }),
  );
  gShadowMesh.rotation.x = -Math.PI / 2;
  gShadowMesh.position.set(-0.08, -0.585, -0.08);
  scene.add(gShadowMesh);

  // Subtle ethereal floating-island under-plinth rim aura (mood-tinted!)
  const plinthAuraMat = createSoftGlowMaterial('#3f68b8', 0.24);
  const plinthAuraMesh = new THREE.Mesh(new THREE.PlaneGeometry(12.2, 12.2), plinthAuraMat);
  plinthAuraMesh.rotation.x = -Math.PI / 2;
  plinthAuraMesh.position.set(-0.08, -0.592, -0.08);
  scene.add(plinthAuraMesh);

  // Adaptive Light Rig (positions dynamically follow each layout's anchors!)
  const hemiLight = new THREE.HemisphereLight('#6388d9', '#3a261a', 0.48);
  scene.add(hemiLight);

  const keyLight = new THREE.DirectionalLight('#7ca8ff', 1.48);
  keyLight.position.set(-8.5, 6.2, -1.2);
  keyLight.castShadow = true;
  keyLight.shadow.camera.near = 2;
  keyLight.shadow.camera.far = 24;
  keyLight.shadow.camera.left = -5.2;
  keyLight.shadow.camera.right = 5.2;
  keyLight.shadow.camera.top = 5.2;
  keyLight.shadow.camera.bottom = -4.5;
  keyLight.shadow.bias = -0.00035;
  keyLight.shadow.normalBias = 0.018;
  keyLight.shadow.radius = 2.6;
  scene.add(keyLight);

  const fillLight = new THREE.DirectionalLight('#ffbe82', 0.54);
  fillLight.position.set(5.2, 3.8, 8.2);
  scene.add(fillLight);

  const moonLight = new THREE.PointLight('#ffaa44', 1.38, 4.6, 1.6);
  moonLight.castShadow = false;
  scene.add(moonLight);

  const deskLight = new THREE.PointLight('#ffb85c', 1.32, 3.8, 1.7);
  deskLight.castShadow = false;
  scene.add(deskLight);

  const floorLight = new THREE.PointLight('#ffa848', 1.72, 4.8, 1.5);
  scene.add(floorLight);

  const starSpotLight = new THREE.PointLight('#ffd278', 2.35, 3.4, 1.6);
  scene.add(starSpotLight);

  const fairyLight = new THREE.PointLight('#ffbd6b', 0.64, 6.2, 1.6);
  fairyLight.position.set(-0.65, 3.35, -1.75);
  scene.add(fairyLight);

  const monGlowLight = new THREE.PointLight('#52c4ff', 0.42, 2.6, 1.9);
  scene.add(monGlowLight);

  function applyShadowQuality() {
    const keyRes = activeQuality === 'balanced' ? 1024 : 2048;
    if (keyLight.shadow.mapSize.x !== keyRes) {
      keyLight.shadow.mapSize.set(keyRes, keyRes);
      keyLight.shadow.map?.dispose();
      keyLight.shadow.map = null;
    }
    // Baked soft Contact AO decals replace expensive 6-face PointLight cube shadows (saves 12 full-scene passes/frame!)
    moonLight.castShadow = false;
    deskLight.castShadow = false;
    renderer.shadowMap.needsUpdate = true;
  }
  applyShadowQuality();

  let arch = null;
  let props = null;
  let buildQueue = Promise.resolve();

  function updateHudDom() {
    const theme = THEME_PRESETS[currentConfig.dna.theme] || THEME_PRESETS.cream_studio;
    const whalePal = WHALE_PALETTE_PRESETS[currentConfig.dna.whalePalette] || WHALE_PALETTE_PRESETS.deepy_royal;
    const layoutLbl = (LAYOUT_LABELS[currentConfig.dna.layout] || LAYOUT_LABELS.classic_studio).zh;
    const accLbl = (ACCESSORY_LABELS[currentConfig.dna.whaleAccessory] || ACCESSORY_LABELS.starry_cap).zh;

    const badgeEl = document.getElementById('hudBadgeText');
    if (badgeEl) {
      const ghIdPart = Number.isFinite(Number(currentConfig.githubId)) && Number(currentConfig.githubId) > 0
        ? ` · ID #${Math.floor(Number(currentConfig.githubId))}`
        : '';
      if (currentConfig.starLit && currentConfig.serialNo) {
        const pad = String(currentConfig.serialNo).padStart(5, '0');
        badgeEl.innerHTML = `🐋 <strong>NO. ${pad} · 第 ${currentConfig.serialNo} 号鲸屿</strong> · @${escapeHtml(currentConfig.handle)}${ghIdPart}`;
      } else {
        badgeEl.innerHTML = `🐋 <strong>NO. ????? · 鲸屿预览</strong> · 点亮 Star 领取专属编号`;
      }
    }

    const subEl = document.getElementById('hudSubText');
    if (subEl) {
      const tr = deriveRoomTraits(currentConfig.dna, currentConfig.traitOverrides || null);
      const zoneLbl = (ZONE_LABELS[tr.zoneStyle] || ZONE_LABELS.geek_desk).zh;
      const bedLbl = (BED_LABELS[tr.bedStyle] || BED_LABELS.knit_nest).zh;
      subEl.textContent = `${theme.labelZh} · ${zoneLbl} · ${bedLbl} · ${whalePal.labelZh} · 拖拽 360° / 点鲸鱼或家具互动`;
    }

    // Update personalized red-wax welcome letter modal copy
    const ltTitle = document.getElementById('letterTitle');
    const ltBody1 = document.getElementById('letterBody1');
    const ltBody2 = document.getElementById('letterBody2');
    const ltFoot = document.getElementById('letterFootTag');
    const handleClean = String(currentConfig.handle || 'stargazer').replace(/^@+/, '');
    if (ltTitle) {
      ltTitle.textContent = currentConfig.starLit && currentConfig.serialNo
        ? `🐋 致第 ${String(currentConfig.serialNo).padStart(5, '0')} 号鲸屿的主人 @${handleClean}`
        : `🐋 致远道而来的旅人 @${handleClean}`;
    }
    if (ltBody1) {
      ltBody1.textContent = currentConfig.starLit && currentConfig.serialNo
        ? `在数字世界的角落，这间第 ${currentConfig.serialNo} 号「${theme.labelZh}」（${layoutLbl}），已经陪你走过第 ${currentConfig.daysTogether} 个日夜。`
        : `在数字世界的角落，留着一间还没刻上你名字的「${theme.labelZh}」。点亮 GitHub Star，即可领取全球唯一顺序编号与永久基因小屋。`;
    }
    if (ltBody2) {
      ltBody2.textContent = `无论什么时候推门回来，桌上都会留着一杯 68°C 的心形热拿铁，戴着${accLbl}的${whalePal.labelZh}小鲸鱼也会一直在暖灯旁边等你回家。`;
    }
    if (ltFoot) {
      ltFoot.textContent = currentConfig.starLit
        ? `★ VERIFIED STARGAZER · DSH-Go`
        : `☆ PREVIEW EDITION · DSH-Go`;
    }

    document.querySelectorAll('[data-mood]').forEach((b) => b.classList.toggle('active', b.dataset.mood === currentMood));
    document.querySelectorAll('[data-cam]').forEach((b) => b.classList.toggle('active', b.dataset.cam === currentCam));
    const starBtn = document.getElementById('btnStar');
    if (starBtn) {
      starBtn.textContent = currentConfig.starLit ? '★ 星章已点亮' : '☆ 素体预览';
    }
  }

  function escapeHtml(str) {
    return String(str).replace(/[&<>"']/g, (m) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
  }

  function showToast(msg) {
    const el = document.getElementById('toast');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => el.classList.remove('show'), 2900);
  }

  function applyMood(moodKey) {
    currentMood = MOOD_RIGS[moodKey] ? moodKey : 'night';
    const rig = MOOD_RIGS[currentMood];
    const theme = THEME_PRESETS[currentConfig.dna.theme] || THEME_PRESETS.cream_studio;

    document.body.style.background = currentMood === 'morning'
      ? theme.bgMorning
      : (currentMood === 'sunset' ? theme.bgSunset : theme.bgNight);

    // Subtle ambient lift for dark-walled themes (midnight_galaxy, deepsea_cabin, forest_letter)
    // so velvet indigo/teal/pine wainscoting stays richly legible instead of crushing to black!
    const darkWallTheme = currentConfig.dna.theme === 'midnight_galaxy'
      || currentConfig.dna.theme === 'deepsea_cabin'
      || currentConfig.dna.theme === 'forest_letter';
    const darkLift = darkWallTheme && currentMood !== 'morning' ? 1.0 : 0.0;

    scene.environment = (cinemaEnvs[currentMood] || cinemaEnvs.night).texture;
    scene.environmentIntensity = rig.envIntensity + darkLift * 0.12;
    renderer.toneMappingExposure = rig.exposure + darkLift * 0.06;
    hemiLight.color.set(rig.hemiSky);
    hemiLight.groundColor.set(rig.hemiGnd);
    hemiLight.intensity = rig.hemiInt + darkLift * 0.24;
    keyLight.color.set(rig.keyColor);
    keyLight.position.set(...rig.keyPos);
    keyLight.intensity = rig.keyInt + darkLift * 0.30;
    fillLight.color.set(rig.fillColor);
    fillLight.intensity = rig.fillInt + darkLift * 0.18;
    const lampFactor = props?.getFloorLampFactor ? props.getFloorLampFactor() : 1.0;
    moonLight.intensity = rig.moonLampInt;
    deskLight.intensity = rig.deskLampInt;
    floorLight.intensity = rig.floorLampInt * lampFactor;
    starSpotLight.intensity = currentConfig.starLit ? rig.starSpotInt : 0.12;
    fairyLight.intensity = rig.fairyAmbientInt;
    monGlowLight.intensity = rig.monGlowInt;

    plinthAuraMat.color.set(rig.plinthAuraColor);
    plinthAuraMat.opacity = rig.plinthAuraOpacity;
    outerAtmos.mat.uniforms.uColorA.value.set(rig.outerBokehColorA);
    outerAtmos.mat.uniforms.uColorB.value.set(rig.outerBokehColorB);
    outerAtmos.mat.uniforms.uOpacity.value = rig.outerBokehOpacity;

    if (arch) {
      const noRainVista = theme.vista === 'deepsea_ocean' || theme.vista === 'nebula_stars' || theme.vista === 'sakura_hills';
      arch.rainGlassMat.uniforms.uRainAmount.value = noRainVista ? rig.rainAmount * 0.22 : rig.rainAmount;
      arch.shaftMat.uniforms.uColor.value.set(rig.shaftColor);
      arch.shaftMat.uniforms.uOpacity.value = rig.shaftOpacity;
      // Positive only: the shafts must tilt INTO the room (+X) so they land on the
      // floor gobo. A negative angle swings them through the wall and leaves a beam
      // hanging in the air behind the cabin.
      arch.shaftGroup.rotation.z = rig.shaftAngle;
      arch.windowGoboMat.color.set(rig.goboColor);
      arch.windowGoboMat.opacity = rig.goboOpacity;
      arch.windowGoboMesh.position.x = rig.goboPosX;
      arch.windowGoboMesh.scale.y = rig.goboScaleY;
      arch.curtainMat.emissive.set(rig.curtainEmissive);
      arch.curtainMat.emissiveIntensity = rig.curtainEmissiveInt;
      arch.fairyHaloMat.opacity = rig.fairyHaloOpacity;
      arch.fairyBulbMat.emissiveIntensity = rig.bulbEmissive;
      arch.lanternGlassMat.emissiveIntensity = rig.bulbEmissive;
      arch.vistaCtrl.redraw(currentMood, simTime);
    }
    if (props) {
      const zStyle = props.traits?.zoneStyle || 'geek_desk';
      monGlowLight.color.set(zStyle === 'hearth_library' ? '#ff7c2b' : (zStyle === 'geek_desk' ? '#52c4ff' : '#ffbd68'));
      monGlowLight.intensity = zStyle === 'hearth_library'
        ? (currentMood === 'morning' ? 0.45 : 1.75)
        : rig.monGlowInt;
      props.moonGlowMat.emissiveIntensity = rig.moonEmissive;
      props.floorLampBulbMat.emissiveIntensity = rig.bulbEmissive * lampFactor;
      props.deskBulbMat.emissiveIntensity = rig.bulbEmissive;
      props.applyAtmosphereMood?.(currentMood, currentConfig.starLit);
    }
    if (bloomPass) {
      bloomPass.strength = rig.bloomStrength;
      bloomPass.threshold = rig.bloomThreshold;
    }
    renderer.shadowMap.needsUpdate = true;
    updateHudDom();
  }

  function adaptCameraForViewport(preset, baseCam) {
    const aspect = camera.aspect || ((container.clientWidth || window.innerWidth || 800) / Math.max(1, container.clientHeight || window.innerHeight || 600));
    if (aspect >= 0.85) {
      return {
        pos: [...baseCam.pos],
        target: [...baseCam.target],
        fov: baseCam.fov,
        maxDistance: 17.5,
      };
    }

    // Portrait narrow viewport (e.g. mobile 390x844, aspect ~0.46):
    // Pull back gently along target -> pos and shift target.y downward so the full diorama sits
    // centered & unclipped inside the vertical safe zone above the 2-row frosted bottom dock.
    const clampedAspect = Math.max(0.42, aspect);
    let refAspect = 1.18;
    let maxScale = 2.55;
    let yShift = -0.22;
    if (preset === 'overview') {
      refAspect = 1.44;
      maxScale = 3.15;
      yShift = -0.58;
    } else if (preset === 'rear360') {
      refAspect = 1.40;
      maxScale = 3.05;
      yShift = -0.42;
    } else if (preset === 'plaque') {
      refAspect = 1.82;
      maxScale = 4.05;
      yShift = -0.22;
    }
    const scale = THREE.MathUtils.clamp(refAspect / clampedAspect, 1.0, maxScale);
    const tgt = [baseCam.target[0], baseCam.target[1] + yShift, baseCam.target[2]];
    const dx = baseCam.pos[0] - baseCam.target[0];
    const dy = baseCam.pos[1] - baseCam.target[1];
    const dz = baseCam.pos[2] - baseCam.target[2];
    const pos = [
      tgt[0] + dx * scale,
      tgt[1] + dy * scale,
      tgt[2] + dz * scale,
    ];
    const dist = Math.hypot(dx * scale, dy * scale, dz * scale);
    return {
      pos,
      target: tgt,
      fov: baseCam.fov,
      maxDistance: Math.max(17.5, dist * 1.45),
    };
  }

  function applyCamera(preset, instant = false) {
    const cams = props?.layout?.cameras || {
      overview: { pos: [8.3, 6.08, 8.3], target: [-0.04, 1.32, 0.04], fov: 31 },
    };
    const c = cams[preset] || cams.overview;
    currentCam = cams[preset] ? preset : 'overview';
    const adapted = adaptCameraForViewport(currentCam, c);
    controls.maxDistance = adapted.maxDistance;
    lastAppliedAspect = camera.aspect;
    lastInteractionMs = performance.now();
    if (instant) {
      camTween = null;
      // Flush any residual OrbitControls damping inertia before snapping to preset
      controls.enableDamping = false;
      controls.update();
      camera.fov = adapted.fov;
      camera.updateProjectionMatrix();
      camera.position.set(...adapted.pos);
      controls.target.set(...adapted.target);
      controls.update();
      controls.enableDamping = true;
    } else {
      camTween = {
        t: 0,
        dur: 0.72,
        fromPos: camera.position.clone(),
        toPos: new THREE.Vector3(...adapted.pos),
        fromTgt: controls.target.clone(),
        toTgt: new THREE.Vector3(...adapted.target),
        fromFov: camera.fov,
        toFov: adapted.fov,
      };
    }
    updateHudDom();
  }

  function setStarLit(lit, playFx = false) {
    currentConfig.starLit = !!lit;
    if (props) props.setStarLit(currentConfig.starLit, currentConfig.serialNo);
    if (arch) {
      arch.updatePlaque({
        serialNo: currentConfig.serialNo,
        githubId: currentConfig.githubId,
        handle: currentConfig.handle,
        daysTogether: currentConfig.daysTogether,
        starLit: currentConfig.starLit,
      });
    }
    starSpotLight.intensity = currentConfig.starLit ? MOOD_RIGS[currentMood].starSpotInt : 0.12;
    if (playFx && currentConfig.starLit) {
      playStarUnlockFx();
    }
    updateHudDom();
  }

  function playStarUnlockFx() {
    lastInteractionMs = performance.now();
    if (!currentConfig.starLit) {
      currentConfig.starLit = true;
      if (props) props.setStarLit(true, currentConfig.serialNo);
      if (arch) {
        arch.updatePlaque({
          serialNo: currentConfig.serialNo,
          githubId: currentConfig.githubId,
          handle: currentConfig.handle,
          daysTogether: currentConfig.daysTogether,
          starLit: true,
        });
      }
      starSpotLight.intensity = MOOD_RIGS[currentMood].starSpotInt;
      updateHudDom();
    }
    arch?.triggerPlaqueSweep();
    props?.triggerStarUnlockCelebration();
    const msg = currentConfig.serialNo
      ? `★ 欢迎回家，第 ${currentConfig.serialNo} 号鲸屿的主人！`
      : '★ GitHub Star 鎏金星章已点亮！';
    showToast(msg);
    postBridgeMessage({
      type: 'event',
      name: 'star_unlocked',
      serialNo: currentConfig.serialNo,
      dnaHash: computeDnaHash(currentConfig.dna),
    });
  }

  async function rebuildRoom(keepCamera = false) {
    if (disposed) return;

    // Cleanly dispose previous room geometry, materials & textures (0 memory leaks!)
    if (props) {
      props.disposeExtra?.();
      scene.remove(props.root);
      disposeObjectTree(props.root);
      props = null;
    }
    if (arch) {
      scene.remove(arch.root);
      disposeObjectTree(arch.root);
      arch = null;
    }

    arch = buildArchitecture(scene, currentConfig);
    props = await buildPropsAndWhale(scene, arch, currentConfig);

    // Move dynamic lights to exact anchors for this layout
    moonLight.position.set(...props.lightAnchors.moonPos);
    deskLight.position.set(...props.lightAnchors.deskLampPos);
    floorLight.position.set(...props.lightAnchors.floorLampPos);
    starSpotLight.position.set(...props.lightAnchors.starSpotPos);
    monGlowLight.position.set(...props.lightAnchors.monitorPos);

    applyMood(currentMood);
    if (!keepCamera) {
      applyCamera(currentCam, true);
    } else {
      updateHudDom();
    }
    stepFrame(0.016);
  }

  function stepFrame(dt) {
    if (disposed) return;
    if (camTween) {
      camTween.t = Math.min(1, camTween.t + dt / camTween.dur);
      const ease = 1 - Math.pow(1 - camTween.t, 3);
      camera.position.lerpVectors(camTween.fromPos, camTween.toPos, ease);
      controls.target.lerpVectors(camTween.fromTgt, camTween.toTgt, ease);
      camera.fov = THREE.MathUtils.lerp(camTween.fromFov, camTween.toFov, ease);
      camera.updateProjectionMatrix();
      if (camTween.t >= 1) camTween = null;
    }
    controls.update();
    outerAtmos.mat.uniforms.uTime.value = simTime;
    // Subtle organic breathing on warm practical lamps (0ms cost, adds living hearth warmth!)
    const rigNow = MOOD_RIGS[currentMood] || MOOD_RIGS.night;
    const hearthWave = 1.0 + Math.sin(simTime * 1.9) * 0.032 + Math.cos(simTime * 4.3) * 0.014;
    moonLight.intensity = rigNow.moonLampInt * hearthWave;
    fairyLight.intensity = rigNow.fairyAmbientInt * (1.0 + Math.sin(simTime * 1.3 + 0.8) * 0.04);
    arch?.animate(simTime, dt, currentMood, dragging);
    props?.animate(simTime, dt, dragging);
    // Modulate existing practical lights (floor lamp toggle & fireplace stoke surge — zero extra PointLights!)
    const lampFactor = props?.getFloorLampFactor ? props.getFloorLampFactor() : 1.0;
    floorLight.intensity = rigNow.floorLampInt * lampFactor;
    if (props?.floorLampBulbMat) {
      props.floorLampBulbMat.emissiveIntensity = rigNow.bulbEmissive * lampFactor;
    }
    if (props?.traits?.zoneStyle === 'hearth_library') {
      const surge = props.getFireplaceSurge ? props.getFireplaceSurge() : 0;
      const baseHearthInt = currentMood === 'morning' ? 0.45 : 1.75;
      const flicker = 1.0 + Math.sin(simTime * 10.2) * 0.05 + Math.cos(simTime * 16.4) * 0.03;
      monGlowLight.intensity = baseHearthInt * flicker * (1.0 + surge * 1.25);
      deskLight.intensity = rigNow.deskLampInt * (1.0 + surge * 0.65);
    }
    composer.render();
  }

  function handlePetAction() {
    lastInteractionMs = performance.now();
    const now = performance.now();
    if (now - lastPetMs < 2400) {
      petComboCount += 1;
    } else {
      petComboCount = 1;
    }
    lastPetMs = now;

    props?.triggerPet(petComboCount);
    if (petComboCount >= 3) {
      showToast('💖 小鲸鱼开心得吹散了星光泡泡！“最喜欢被你轻轻撸脑袋啦 ✧”');
      postBridgeMessage({ type: 'event', name: 'whale_pet', combo: petComboCount });
      petComboCount = 0;
    } else {
      const lines = buildPetLines(currentConfig, getTimeOfDayBucket());
      showToast(lines[petQuoteIdx++ % lines.length]);
      postBridgeMessage({ type: 'event', name: 'whale_pet', combo: petComboCount });
    }
  }

  function openWelcomeLetter() {
    document.getElementById('letterModal')?.classList.add('open');
    postBridgeMessage({ type: 'event', name: 'letter_open' });
  }

  function handleVinylToggle() {
    if (!props) return;
    lastInteractionMs = performance.now();
    const playing = props.toggleVinyl();
    showToast(playing
      ? '🎵 黑胶唱机继续旋转，温暖旋律重新流淌'
      : '⏸️ 黑胶唱机已轻停，小屋安静下来了');
    postBridgeMessage({ type: 'event', name: 'vinyl_toggle', playing });
  }

  function handleFireplaceStoke() {
    if (!props) return;
    lastInteractionMs = performance.now();
    if (!props.stokeFireplace()) return;
    showToast('🔥 添了一块松木柴，壁炉火苗噼啪旺起来了');
    postBridgeMessage({ type: 'event', name: 'fireplace_stoke' });
  }

  function handleFloorLampToggle() {
    if (!props) return;
    lastInteractionMs = performance.now();
    const on = props.toggleFloorLamp();
    showToast(on
      ? '💡 落地灯已点亮，暖橘光晕重新洒满角落'
      : '🌙 落地灯已轻熄，房间进入静谧柔光模式');
    postBridgeMessage({ type: 'event', name: 'lamp_toggle', on });
  }

  // Raycast click interactions (whale / welcome letter / vinyl / fireplace / floor lamp / Star shadowbox)
  const raycaster = new THREE.Raycaster();
  const pointerNdc = new THREE.Vector2();
  let downPos = null;
  let dragging = false;

  const onPointerDown = (e) => {
    downPos = { x: e.clientX, y: e.clientY };
    dragging = true;
    lastInteractionMs = performance.now();
  };
  const onPointerMove = () => {
    if (dragging) lastInteractionMs = performance.now();
  };
  const onWheel = () => {
    lastInteractionMs = performance.now();
  };
  const onPointerUp = (e) => {
    dragging = false;
    if (!downPos || !props) return;
    const dist = Math.hypot(e.clientX - downPos.x, e.clientY - downPos.y);
    downPos = null;
    if (dist > 6) return;

    const rect = renderer.domElement.getBoundingClientRect();
    pointerNdc.x = ((e.clientX - rect.left) / rect.width) * 2 - 1;
    pointerNdc.y = -((e.clientY - rect.top) / rect.height) * 2 + 1;
    raycaster.setFromCamera(pointerNdc, camera);
    const hits = raycaster.intersectObjects([props.root, arch.root], true);
    for (const hit of hits) {
      if (hit.object?.isSprite || hit.object?.userData?.nonInteractive) continue;
      let cur = hit.object;
      while (cur) {
        if (cur.name === 'deepy_whale_plush') {
          handlePetAction();
          return;
        }
        if (cur.name === 'wax_welcome_letter') {
          openWelcomeLetter();
          return;
        }
        if (cur.name === 'vinyl_turntable' || cur.name === 'hero_vinyl_turntable') {
          handleVinylToggle();
          return;
        }
        if (cur.name === 'hearth_fireplace') {
          handleFireplaceStoke();
          return;
        }
        if (cur.name === 'floor_lamp_interactive') {
          handleFloorLampToggle();
          return;
        }
        if (cur.name === 'star_shadowbox' || cur.name === 'collector_plaque') {
          if (isEmbeddedMode) {
            // In embedded Flutter app mode, never allow locally spoofing an unverified Star unlock
            showToast(currentConfig.starLit
              ? '★ 已认证 GitHub Star 鎏金星章'
              : '☆ 在应用内一键点亮 GitHub Star，即可领取专属编号与星章');
            postBridgeMessage({ type: 'event', name: 'plaque_tap', starLit: currentConfig.starLit });
            return;
          }
          const nextLit = !currentConfig.starLit;
          setStarLit(nextLit, nextLit);
          if (!nextLit) showToast('☆ 已切换为未点星素体预览（点击再次点亮）');
          return;
        }
        cur = cur.parent;
      }
    }
  };

  renderer.domElement.addEventListener('pointerdown', onPointerDown);
  window.addEventListener('pointermove', onPointerMove, { passive: true });
  renderer.domElement.addEventListener('pointerup', onPointerUp);
  renderer.domElement.addEventListener('wheel', onWheel, { passive: true });

  const onResize = () => {
    if (disposed) return;
    const w = container.clientWidth || window.innerWidth || 800;
    const h = container.clientHeight || window.innerHeight || 600;
    const nextAspect = w / Math.max(1, h);
    camera.aspect = nextAspect;
    camera.updateProjectionMatrix();
    const nextPr = getTargetDpr();
    renderer.setPixelRatio(nextPr);
    outerAtmos.mat.uniforms.uPixelRatio.value = nextPr;
    renderer.setSize(w, h);
    composer.setSize(w, h);
    liveBloomSize = [Math.max(1, Math.floor(w * 0.5)), Math.max(1, Math.floor(h * 0.5))];
    bloomPass?.setSize(...liveBloomSize);
    const wasPortrait = lastAppliedAspect < 0.85;
    const nowPortrait = nextAspect < 0.85;
    if (wasPortrait !== nowPortrait || (nowPortrait && Math.abs(nextAspect - lastAppliedAspect) > 0.04)) {
      applyCamera(currentCam, true);
    }
    lastInteractionMs = performance.now();
  };
  window.addEventListener('resize', onResize);

  // Wire standalone HUD buttons
  const hudCleanups = [];
  const bindClick = (el, fn) => {
    if (!el) return;
    el.addEventListener('click', fn);
    hudCleanups.push(() => el.removeEventListener('click', fn));
  };
  document.querySelectorAll('[data-mood]').forEach((b) => bindClick(b, () => {
    lastInteractionMs = performance.now();
    applyMood(b.dataset.mood);
    stepFrame(0.016);
  }));
  document.querySelectorAll('[data-cam]').forEach((b) => bindClick(b, () => applyCamera(b.dataset.cam, false)));
  bindClick(document.getElementById('btnPet'), handlePetAction);
  bindClick(document.getElementById('btnLetter'), openWelcomeLetter);
  bindClick(document.getElementById('closeLetter'), () => {
    document.getElementById('letterModal')?.classList.remove('open');
  });
  bindClick(document.getElementById('btnStar'), () => {
    const nextLit = !currentConfig.starLit;
    setStarLit(nextLit, nextLit);
    if (!nextLit) showToast('☆ 已切换为未点星素体预览');
  });
  bindClick(document.getElementById('btnRandomize'), () => {
    api.randomizePreview();
  });

  // Main animation loop with mobile-friendly idle 30fps throttling & instant 60fps interaction!
  let prevRafMs = performance.now();
  let externalPaused = false;
  function stopAnimationLoop() {
    if (rafId !== null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
  }
  function syncAnimationLoop() {
    if (disposed) return;
    if (externalPaused || document.hidden) {
      stopAnimationLoop();
      return;
    }
    if (api.ready && rafId === null) {
      const nowMs = performance.now();
      prevRafMs = nowMs;
      lastRenderMs = nowMs - 33;
      rafId = requestAnimationFrame(animateLoop);
    }
  }
  function setPaused(on) {
    externalPaused = !!on;
    syncAnimationLoop();
  }
  function onVisibilityChange() {
    syncAnimationLoop();
  }
  document.addEventListener('visibilitychange', onVisibilityChange);

  function animateLoop(nowMs) {
    if (disposed || externalPaused || document.hidden) {
      rafId = null;
      return;
    }
    rafId = requestAnimationFrame(animateLoop);
    if (paused) return;

    const isActive = dragging || camTween !== null || props?.hasActiveFx() || (nowMs - lastInteractionMs < 1500);
    const minInterval = isActive ? 0 : 33; // 60fps interactive, 30fps idle to prevent phone heat!
    if (nowMs - lastRenderMs < minInterval) return;

    const dt = Math.min(0.05, Math.max(0, (nowMs - prevRafMs) / 1000));
    prevRafMs = nowMs;
    lastRenderMs = nowMs;
    simTime += dt;
    stepFrame(dt);
  }

  // Points the overview angle at the whole diorama, base included, so that its
  // silhouette fills the frame up to `margin` (in NDC) on the tighter axis.
  function frameWholeDiorama(margin) {
    const box = new THREE.Box3();
    if (arch) box.expandByObject(arch.root);
    if (props) box.expandByObject(props.root);
    if (box.isEmpty()) return;
    const overview = props?.layout?.cameras?.overview || { pos: [8.3, 6.08, 8.3], target: [-0.04, 1.32, 0.04], fov: 31 };
    const dir = new THREE.Vector3(...overview.pos).sub(new THREE.Vector3(...overview.target)).normalize();
    const corners = [];
    for (const x of [box.min.x, box.max.x]) {
      for (const y of [box.min.y, box.max.y]) {
        for (const z of [box.min.z, box.max.z]) corners.push(new THREE.Vector3(x, y, z));
      }
    }
    const target = box.getCenter(new THREE.Vector3());
    const size = box.getSize(new THREE.Vector3());
    let dist = size.length() * 1.6;
    camera.fov = overview.fov;
    camera.updateProjectionMatrix();
    const right = new THREE.Vector3();
    const up = new THREE.Vector3();
    const p = new THREE.Vector3();
    // Perspective is not linear in distance, so recentre and rescale a few times.
    for (let i = 0; i < 6; i++) {
      camera.position.copy(target).addScaledVector(dir, dist);
      camera.lookAt(target);
      camera.updateMatrixWorld();
      let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
      for (const c of corners) {
        p.copy(c).project(camera);
        minX = Math.min(minX, p.x); maxX = Math.max(maxX, p.x);
        minY = Math.min(minY, p.y); maxY = Math.max(maxY, p.y);
      }
      const halfH = Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)) * dist;
      const halfW = halfH * camera.aspect;
      right.setFromMatrixColumn(camera.matrixWorld, 0);
      up.setFromMatrixColumn(camera.matrixWorld, 1);
      target.addScaledVector(right, ((minX + maxX) / 2) * halfW).addScaledVector(up, ((minY + maxY) / 2) * halfH);
      dist *= Math.max((maxX - minX) / 2, (maxY - minY) / 2) / (1 - margin);
    }
    camera.position.copy(target).addScaledVector(dir, dist);
    controls.target.copy(target);
    camera.lookAt(target);
  }

  // The poster's cut-out: the whole diorama on a transparent ground, rendered at
  // exactly w×h pixels rather than cropped from the on-screen canvas, so the card
  // can stand it on paper of any colour. The floating bokeh and the rim aura are
  // left out (they read as smudges off a dark backdrop); the soft contact shadow
  // under the base stays. Resizing, rendering and restoring happen inside this
  // one task, so the screen never shows the intermediate frame.
  function captureCutout(w, h) {
    const W = Math.max(64, Math.floor(w));
    const H = Math.max(64, Math.floor(h));
    const prev = {
      pr: renderer.getPixelRatio(),
      size: renderer.getSize(new THREE.Vector2()),
      aspect: camera.aspect,
      fov: camera.fov,
      pos: camera.position.clone(),
      target: controls.target.clone(),
      tween: camTween,
    };
    camTween = null;
    outerAtmos.points.visible = false;
    plinthAuraMesh.visible = false;
    renderer.setPixelRatio(1);
    renderer.setSize(W, H, false);
    composer.setPixelRatio(1);
    composer.setSize(W, H);
    camera.aspect = W / H;
    frameWholeDiorama(0.08);
    camera.updateProjectionMatrix();
    controls.update();
    stepFrame(0.001);

    const out = document.createElement('canvas');
    out.width = W;
    out.height = H;
    const ctx = out.getContext('2d');
    ctx.drawImage(renderer.domElement, 0, 0, W, H);
    // The contact shadow runs past the frame; fade the last few percent of every
    // edge so it never ends in a hard line on the card.
    ctx.globalCompositeOperation = 'destination-in';
    const feather = Math.round(Math.min(W, H) * 0.06);
    for (const [x0, y0, x1, y1] of [[0, 0, 0, feather], [0, H, 0, H - feather], [0, 0, feather, 0], [W, 0, W - feather, 0]]) {
      const g = ctx.createLinearGradient(x0, y0, x1, y1);
      g.addColorStop(0, 'rgba(0,0,0,0)');
      g.addColorStop(1, 'rgba(0,0,0,1)');
      ctx.fillStyle = g;
      ctx.fillRect(0, 0, W, H);
    }
    ctx.globalCompositeOperation = 'source-over';

    outerAtmos.points.visible = true;
    plinthAuraMesh.visible = true;
    renderer.setPixelRatio(prev.pr);
    renderer.setSize(prev.size.x, prev.size.y, false);
    composer.setPixelRatio(prev.pr);
    composer.setSize(prev.size.x, prev.size.y);
    // composer.setSize resizes bloom with it; put back the smaller buffers a
    // resize had chosen, so the live room does not keep the larger ones.
    if (liveBloomSize) bloomPass?.setSize(...liveBloomSize);
    camera.aspect = prev.aspect;
    camera.fov = prev.fov;
    camera.position.copy(prev.pos);
    controls.target.copy(prev.target);
    camera.updateProjectionMatrix();
    controls.update();
    camTween = prev.tween;
    stepFrame(0.001);

    let dataUrl = out.toDataURL('image/webp', 0.9);
    if (!dataUrl || !dataUrl.startsWith('data:image/webp')) {
      dataUrl = out.toDataURL('image/png');
    }
    return dataUrl;
  }

  // Synchronous high-quality WebP snapshot for Flutter static card cache (fallback to PNG if browser lacks WebP)
  // `cam` renders the shot from a preset instead of wherever the user has dragged to,
  // so a shared poster never freezes on a half-turned wall. Switching, rendering and
  // restoring all happen inside this one task, so nothing of it reaches the screen.
  // `cam === 'cutout'` takes the poster's transparent whole-diorama shot instead.
  function captureWebP(w = 640, h = 460, cam = null) {
    if (disposed) return '';
    if (cam === 'cutout') return captureCutout(w, h);
    const restore = cam
      ? {
        preset: currentCam,
        pos: camera.position.clone(),
        target: controls.target.clone(),
        fov: camera.fov,
        maxDistance: controls.maxDistance,
        tween: camTween,
      }
      : null;
    if (cam) applyCamera(cam, true);
    stepFrame(0.001);
    const src = renderer.domElement;
    const out = document.createElement('canvas');
    out.width = Math.max(64, Math.floor(w));
    out.height = Math.max(64, Math.floor(h));
    const ctx = out.getContext('2d');

    // Fill backdrop matching current theme + mood so transparent canvas edges look seamless
    const theme = THEME_PRESETS[currentConfig.dna.theme] || THEME_PRESETS.cream_studio;
    const bgHex = currentMood === 'morning' ? '#9cb9d6' : (currentMood === 'sunset' ? '#241628' : '#0b1224');
    ctx.fillStyle = bgHex;
    ctx.fillRect(0, 0, out.width, out.height);

    // Center-crop / cover fit
    const srcRatio = src.width / Math.max(1, src.height);
    const dstRatio = out.width / out.height;
    let sx = 0, sy = 0, sw = src.width, sh = src.height;
    if (srcRatio > dstRatio) {
      sw = src.height * dstRatio;
      sx = (src.width - sw) * 0.5;
    } else {
      sh = src.width / dstRatio;
      sy = (src.height - sh) * 0.5;
    }
    ctx.drawImage(src, sx, sy, sw, sh, 0, 0, out.width, out.height);

    if (restore) {
      currentCam = restore.preset;
      camera.position.copy(restore.pos);
      controls.target.copy(restore.target);
      camera.fov = restore.fov;
      // applyCamera() sets the zoom-out limit per preset; without this the room
      // keeps the overview's wider limit after a poster is taken from a close-up.
      controls.maxDistance = restore.maxDistance;
      camera.updateProjectionMatrix();
      controls.update();
      camTween = restore.tween;
      updateHudDom();
      stepFrame(0.001);
    }

    let dataUrl = out.toDataURL('image/webp', 0.88);
    if (!dataUrl || !dataUrl.startsWith('data:image/webp')) {
      dataUrl = out.toDataURL('image/png');
    }
    return dataUrl;
  }

  function applyConfig(next = {}) {
    buildQueue = buildQueue.then(async () => {
      if (disposed) return null;
      const incoming = next && typeof next === 'object' ? next : {};
      if (incoming.quality) {
        qualitySetting = incoming.quality;
        const resolved = isHeadless ? 'high' : resolveQualityMode(qualitySetting);
        if (resolved !== activeQuality) {
          activeQuality = resolved;
          renderer.setPixelRatio(getTargetDpr());
          applyShadowQuality();
          buildComposer(container.clientWidth || window.innerWidth, container.clientHeight || window.innerHeight);
        }
      }

      const prevLayout = currentConfig.dna.layout;
      const nextDna = incoming.dna ? normalizeDna({ ...currentConfig.dna, ...incoming.dna }) : currentConfig.dna;
      currentConfig = {
        serialNo: incoming.serialNo !== undefined ? incoming.serialNo : currentConfig.serialNo,
        githubId: incoming.githubId !== undefined ? incoming.githubId : currentConfig.githubId,
        handle: incoming.handle !== undefined ? incoming.handle : currentConfig.handle,
        daysTogether: incoming.daysTogether !== undefined
          ? Math.max(1, Math.floor(Number(incoming.daysTogether) || 1))
          : (incoming.days !== undefined ? Math.max(1, Math.floor(Number(incoming.days) || 1)) : currentConfig.daysTogether),
        starLit: incoming.starLit !== undefined ? !!incoming.starLit : currentConfig.starLit,
        dna: nextDna,
        traitOverrides: incoming.traitOverrides !== undefined ? incoming.traitOverrides : null,
      };
      if (incoming.mood && MOOD_RIGS[incoming.mood]) {
        currentMood = incoming.mood;
      } else if (incoming.dna && incoming.dna.defaultMood && MOOD_RIGS[incoming.dna.defaultMood] && !incoming.mood) {
        currentMood = incoming.dna.defaultMood;
      }

      const keepCam = prevLayout === currentConfig.dna.layout && incoming.resetCamera !== true;
      await rebuildRoom(keepCam);

      if (incoming.playUnlockFx) {
        playStarUnlockFx();
      }
      return {
        schemaVersion: SCHEMA_VERSION,
        serialNo: currentConfig.serialNo,
        starLit: currentConfig.starLit,
        dna: { ...currentConfig.dna },
        dnaHash: computeDnaHash(currentConfig.dna),
        mood: currentMood,
        quality: activeQuality,
      };
    });
    return buildQueue;
  }

  function dispose() {
    if (disposed) return;
    disposed = true;
    api.ready = false;
    if (rafId !== null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
    renderer.domElement.removeEventListener('pointerdown', onPointerDown);
    window.removeEventListener('pointermove', onPointerMove);
    renderer.domElement.removeEventListener('pointerup', onPointerUp);
    renderer.domElement.removeEventListener('wheel', onWheel);
    window.removeEventListener('resize', onResize);
    document.removeEventListener('visibilitychange', onVisibilityChange);
    for (const fn of hudCleanups) fn();
    hudCleanups.length = 0;

    if (props) {
      props.disposeExtra?.();
      scene.remove(props.root);
      disposeObjectTree(props.root);
      props = null;
    }
    if (arch) {
      scene.remove(arch.root);
      disposeObjectTree(arch.root);
      arch = null;
    }
    gShadowMesh.geometry.dispose();
    gShadowMesh.material.dispose();
    gShadowTex.dispose();
    for (const env of Object.values(cinemaEnvs)) env.dispose();
    outerAtmos.geo.dispose();
    outerAtmos.mat.dispose();
    plinthAuraMat.map?.dispose();
    plinthAuraMat.dispose();
    composer?.dispose();
    renderTarget?.dispose();
    controls.dispose();
    renderer.dispose();
    try {
      renderer.getContext()?.getExtension('WEBGL_lose_context')?.loseContext();
    } catch {
      // Ignore if context already lost
    }
    renderer.domElement.remove();
  }

  let randomSeedCounter = Date.now();
  const api = {
    ready: false,
    applyConfig,
    setMood: (m) => {
      lastInteractionMs = performance.now();
      applyMood(m);
      stepFrame(0.016);
    },
    setCamera: (preset, smooth = false) => {
      applyCamera(preset, !smooth);
      stepFrame(0.016);
    },
    setStarLit: (lit, playFx = false) => {
      buildQueue = buildQueue.then(() => {
        if (disposed) return;
        setStarLit(lit, playFx);
        stepFrame(0.016);
      });
      return buildQueue;
    },
    playStarUnlockFx: () => {
      buildQueue = buildQueue.then(() => {
        if (disposed) return;
        playStarUnlockFx();
        stepFrame(0.016);
      });
      return buildQueue;
    },
    setQuality: (q) => applyConfig({ quality: q }),
    setHudVisible: (visible) => {
      isEmbeddedMode = !visible;
      document.getElementById('hudLayer')?.classList.toggle('standalone', visible);
    },
    randomizePreview: async () => {
      randomSeedCounter += 7919;
      const next = randomDna(randomSeedCounter);
      const res = await applyConfig({ dna: next, mood: next.defaultMood, resetCamera: true });
      const themeLabel = (THEME_PRESETS[next.theme] || THEME_PRESETS.cream_studio).labelZh;
      const layoutLabel = (LAYOUT_LABELS[next.layout] || LAYOUT_LABELS.classic_studio).zh;
      showToast(`🎲 已漫游到「${themeLabel} · ${layoutLabel}」`);
      postBridgeMessage({
        type: 'preview',
        dna: res.dna,
        dnaHash: res.dnaHash,
        mood: res.mood,
      });
      return res;
    },
    triggerPet: handlePetAction,
    captureWebP,
    setPaused,
    renderAt: (t, dt = 0.06) => {
      paused = true;
      simTime = t;
      stepFrame(dt);
    },
    getState: () => ({
      schemaVersion: SCHEMA_VERSION,
      serialNo: currentConfig.serialNo,
      handle: currentConfig.handle,
      daysTogether: currentConfig.daysTogether,
      starLit: currentConfig.starLit,
      dna: { ...currentConfig.dna },
      dnaHash: computeDnaHash(currentConfig.dna),
      mood: currentMood,
      camera: currentCam,
      quality: activeQuality,
      memory: { ...renderer.info.memory },
    }),
    dispose,
  };

  window.__WHALE_API__ = api;

  await rebuildRoom(false);
  api.ready = true;
  syncAnimationLoop();

  postBridgeMessage({
    type: 'ready',
    schemaVersion: SCHEMA_VERSION,
    quality: activeQuality,
    dna: { ...currentConfig.dna },
    dnaHash: computeDnaHash(currentConfig.dna),
  });

  return api;
}
