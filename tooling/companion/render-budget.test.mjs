import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const stage = readFileSync(new URL('../../app/assets/companion/stage.js', import.meta.url), 'utf8');
const float = readFileSync(new URL('../../app/assets/companion/float.js', import.meta.url), 'utf8');
const scene = readFileSync(new URL('../../app/assets/companion/scene.js', import.meta.url), 'utf8');

async function canvasAllocation(search, pixelRatio = 3, recording) {
  const options = [];
  const makeCanvas = () => ({
    clientWidth: 390, clientHeight: 844, width: 0, height: 0,
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 390, height: 844 }),
    addEventListener() {},
    getContext(type, attributes) {
      if (type === '2d') return { setTransform() {} };
      options.push(attributes);
      return { getContextAttributes: () => ({ alpha: true }), ...recording?.gl };
    },
  });
  const canvases = { stage: makeCanvas(), fx: makeCanvas() };
  const context = vm.createContext({
    URL, URLSearchParams, TextEncoder, AbortController, performance: recording?.clock ?? performance, Path2D: class {},
    setInterval: () => 0, requestAnimationFrame: recording?.schedule,
    location: { search, href: `http://127.0.0.1:1/fixture/app/index.html${search}` },
    document: {
      hidden: false, documentElement: { dataset: {} },
      getElementById: id => canvases[id] ?? {}, querySelector: () => ({}), addEventListener() {},
    },
    window: {
      devicePixelRatio: pixelRatio, addEventListener() {},
      CubismFw: {
        CubismUserModel: class { constructor() { if (recording) return recording.model; } },
        CubismMatrix44: class { setMatrix(m) { this.m = Array.from(m); } },
        Option: class {}, CubismFramework: { startUp() {}, initialize() {} },
      },
    },
    // Stop at the external model boundary, after the real context and resize
    // paths run. This fixture does not claim to render Cubism or emulate a GPU.
    fetch: async () => ({ ok: true, json: async () => ({}) }),
  });
  vm.runInContext(float, context);
  vm.runInContext(scene, context);
  vm.runInContext(stage, context);
  await new Promise(resolve => setImmediate(resolve));
  return { canvases, options, stage: context.window.stage, ready: context.document.documentElement.dataset.ready };
}

test('iPhone budget reaches both canvases before model allocation and disables MSAA', async () => {
  const { canvases, options } = await canvasAllocation('?dpr=1.5&antialias=0&maxTexture=2048');
  for (const canvas of Object.values(canvases)) {
    assert.equal(canvas.width, 585);
    assert.equal(canvas.height, 1266);
  }
  assert.equal(options[0].antialias, false);
  assert.equal(options[0].preserveDrawingBuffer, false);
  assert.equal(options[0].depth, false);
});

test('without a budget the model draws at the screen density up to 3x, its marks at 2x', async () => {
  const { canvases, options } = await canvasAllocation('');
  assert.equal(canvases.stage.width, 1170);
  assert.equal(canvases.stage.height, 2532);
  assert.equal(canvases.fx.width, 780);
  assert.equal(canvases.fx.height, 1688);
  assert.equal(options[0].antialias, false);
  const dense = await canvasAllocation('', 4);
  assert.equal(dense.canvases.stage.width, 1170);
  const lowDensity = await canvasAllocation('', 1);
  assert.equal(lowDensity.options[0].antialias, true);
});

test('she starts at the resolution her last visit settled on, never below half', async () => {
  for (const [given, width] of [['0.7', 819], ['0.1', 585], ['2', 1170], ['nope', 1170]]) {
    const { canvases } = await canvasAllocation(`?quality=${given}`);
    assert.equal(canvases.stage.width, width, `quality=${given}`);
    // Her marks keep their own density.
    assert.equal(canvases.fx.width, 780);
  }
});

test('a low GPU budget takes the blur and blend layers away before the first paint', () => {
  const css = readFileSync(new URL('../../app/assets/companion/stage.css', import.meta.url), 'utf8');
  const low = [...css.matchAll(/html\[data-gpu-budget='low'\][^{]*\{[^}]*\}/g)].map((m) => m[0]).join('\n');
  assert.match(low, /\.shafts\s*\{\s*mix-blend-mode:\s*normal;/);
  for (const part of ['.shafts i', '.whale', '.reef']) assert.ok(low.includes(part), part);
  assert.equal((low.match(/filter:\s*none/g) ?? []).length, 2);
});

test('nothing in the room animates on a clock of its own', () => {
  // A CSS animation keeps the page compositing at the screen's full rate, and
  // Flutter re-blurring its glass over it, while she idles at 30 (stage.js `water`).
  const css = readFileSync(new URL('../../app/assets/companion/stage.css', import.meta.url), 'utf8');
  assert.doesNotMatch(css, /@keyframes|\banimation\s*:/);
});


test('floating models keep native screen density while an explicit device budget still wins', async () => {
  const native = await canvasAllocation('?mode=float', 3);
  assert.equal(native.canvases.stage.width, 1170);
  assert.equal(native.canvases.stage.height, 2532);
  const capped = await canvasAllocation('?mode=float', 5);
  assert.equal(capped.canvases.stage.width, 1560);
  const budget = await canvasAllocation('?mode=float&dpr=1.5&antialias=0', 3);
  assert.equal(budget.canvases.stage.width, 585);
  assert.equal(budget.options[0].antialias, false);
});

async function mouthFrames() {
  let now = 0;
  let nextFrame;
  let mouth;
  const recorded = new Error('stop before GPU draw');
  const emptyModel = { parameters: { count: 0 }, drawables: { count: 0 }, parts: { count: 0 } };
  const model = {
    async load() {}, adapt() {}, setRenderTargetSize() {}, startExpression() {},
    getRenderer: () => ({ setModelColor() {} }), core: { getModel: () => emptyModel },
    expressions: new Map(), motions: new Map(), alias: new Map(), ruleAlias: new Map(),
    tailIds: [], hitZones: [], set() {},
    add(id, value) { if (id === 'ParamMouthOpenY') mouth = value; },
    tick(dt, animation) {
      animation.before(this, dt);
      throw recorded;
    },
  };
  const { stage, ready } = await canvasAllocation('?hour=12&reduceMotion=1', 2, {
    model, clock: { now: () => now }, schedule: (callback) => { nextFrame = callback; return 1; },
  });
  assert.equal(ready, '1');
  return {
    command: message => stage.command(message),
    frame() {
      now += 40;
      mouth = undefined;
      assert.throws(() => nextFrame(now), error => error === recorded);
      assert.equal(typeof mouth, 'number');
      return mouth;
    },
  };
}

test('a recorded silent clip replaces the previous text rhythm through its last frame', async () => {
  const room = await mouthFrames();
  room.command({ type: 'say', chars: 100 });
  room.command({ type: 'loudness', levels: [0, 0, 0, 0], frameMs: 40 });
  assert.deepEqual(Array.from({ length: 8 }, () => room.frame()), Array(8).fill(0));
  room.command({ type: 'say', chars: 8 });
  assert.ok(room.frame() > 0);
});

test('a measured voice fades the previous pose and still opens on its own sound', async () => {
  const room = await mouthFrames();
  room.command({ type: 'say', chars: 100 });
  const previous = room.frame();
  assert.ok(previous > 0);
  room.command({ type: 'loudness', levels: [0, 0, 0, 0.9, 0, 0], frameMs: 40 });
  const quiet = room.frame(), quieter = room.frame(), sound = room.frame();
  assert.ok(quiet > 0 && quiet < previous);
  assert.ok(quieter < quiet);
  assert.ok(sound > quieter);
});

test('an unreadable loudness sample leaves the text rhythm available', async () => {
  const room = await mouthFrames();
  room.command({ type: 'say', chars: 24 });
  room.command({ type: 'loudness', levels: [NaN], frameMs: 40 });
  assert.ok(room.frame() > 0);
});

test("settled in the full log's window she draws at thirty, even while she speaks", async () => {
  let now = 0;
  let nextFrame;
  const recorded = new Error('stop before GPU draw');
  const emptyModel = { parameters: { count: 0 }, drawables: { count: 0 }, parts: { count: 0 } };
  const model = {
    async load() {}, adapt() {}, setRenderTargetSize() {}, startExpression() {},
    getRenderer: () => ({ setModelColor() {} }), core: { getModel: () => emptyModel, getDrawableCount: () => 0 },
    expressions: new Map(), motions: new Map(), alias: new Map(), ruleAlias: new Map(),
    tailIds: [], hitZones: [], set() {}, add() {},
    tick() { throw recorded; },
  };
  const { stage, ready } = await canvasAllocation('?hour=12&reduceMotion=1', 2, {
    model, clock: { now: () => now }, schedule: (callback) => { nextFrame = callback; return 1; },
  });
  assert.equal(ready, '1');
  // Frames offered every 20 ms: how many of them she draws.
  const drawn = (offered) => {
    let count = 0;
    for (let i = 0; i < offered; i++) {
      now += 20;
      try {
        nextFrame(now);
      } catch (error) {
        if (error !== recorded) throw error;
        count++;
      }
    }
    return count;
  };
  stage.command({ type: 'say', chars: 100 });
  assert.equal(drawn(10), 10, 'speaking in her room: sixty');
  stage.command({ type: 'place', mode: 'portrait', cx: 195, cy: 82, r: 38 });
  assert.equal(drawn(10), 5, 'in the window: thirty');
  stage.command({ type: 'place', mode: 'room' });
  assert.equal(drawn(10), 10, 'back in her room: sixty again');
});

test("her ball centres on what it shows of her, then on where the person moved her", async () => {
  let now = 0;
  let nextFrame;
  const recorded = new Error('stop at the draw');
  const emptyModel = { parameters: { count: 0 }, drawables: { count: 0 }, parts: { count: 0 } };
  // Her body across -0.5…0.5 from her feet (-1) to the top of her head (1),
  // and a tail far out to one side near her feet, under what the ball shows.
  const drawables = [[-0.5, -1, 0.5, -1, 0.5, 1, -0.5, 1], [0.4, -0.95, 1.5, -0.9, 1.5, -0.8]];
  let view = null;
  const model = {
    async load() {}, adapt() {}, setRenderTargetSize() {}, startExpression() {},
    getRenderer: () => ({ setModelColor() {} }),
    core: {
      getModel: () => emptyModel,
      getDrawableCount: () => drawables.length,
      getDrawableOpacity: () => 1,
      getDrawableDynamicFlagIsVisible: () => true,
      getDrawableVertices: (i) => drawables[i],
    },
    matrix: { transformX: (x) => x, transformY: (y) => y },
    expressions: new Map(), motions: new Map(), alias: new Map(), ruleAlias: new Map(),
    tailIds: [], hitZones: [], set() {}, add() {}, tick() {},
    draw(projection) { view = projection.m; throw recorded; },
  };
  const gl = { viewport() {}, clearColor() {}, clear() {}, enable() {}, blendFunc() {}, isContextLost: () => false };
  const { stage } = await canvasAllocation('?hour=12&reduceMotion=1', 2, {
    model, gl, clock: { now: () => now }, schedule: (callback) => { nextFrame = callback; return 1; },
  });
  const frame = () => {
    view = null;
    for (let i = 0; i < 3 && !view; i++) {
      now += 40;
      try {
        nextFrame(now);
      } catch (error) {
        if (error !== recorded) throw error;
      }
    }
    assert.ok(view, 'a frame was drawn');
    // Model space to the stage's CSS pixels (390 x 844), for her centre line
    // and a point at the top of her head.
    const [sx, , , , , sy, , , , , , , tx, ty] = view;
    return { x: ((sx * 0 + tx + 1) / 2) * 390, top: ((1 - (sy * 1 + ty)) / 2) * 844, scale: sx };
  };
  stage.command({ type: 'place', mode: 'portrait', cx: 195, cy: 82, r: 38 });
  const own = frame();
  assert.ok(Math.abs(own.x - 195) < 1e-6, `her middle at the ball's, not pulled toward her tail: ${own.x}`);
  assert.ok(own.top > 82 - 38 && own.top < 82, `the top of her head just inside the ball: ${own.top}`);
  stage.command({ type: 'place', mode: 'portrait', cx: 195, cy: 82, r: 38, dx: 0.5, dy: -0.25, zoom: 2 });
  const moved = frame();
  assert.ok(Math.abs(moved.x - (195 + 19)) < 1e-6, `moved right half the ball's radius: ${moved.x}`);
  assert.ok(Math.abs(moved.scale / own.scale - 2) < 1e-9, 'twice her own framing');
  assert.ok(moved.top < own.top, 'grown, and moved up a quarter of it');
});
