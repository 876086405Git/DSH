import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import vm from 'node:vm';

const { html, unnamed = false } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const tag = /<script nonce="[^"]+">/.exec(html);
assert(tag, 'canvas boot script');
const script = html.slice(tag.index + tag[0].length, html.lastIndexOf('</script></body>'));
const timers = new Map(), messages = [], players = [];
let nextTimer = 1;
const page = {
  setTimeout(fn) { const id = nextTimer++; timers.set(id, fn); return id; },
  clearTimeout(id) { timers.delete(id); },
  document: { getElementById: () => ({ addEventListener() {} }) },
  IntersectionObserver: class {},
  Audio: class {
    constructor() {
      this.dataset = {}; this.paused = true; this.ended = false;
      this.duration = 60; this.currentTime = 0; this.events = {};
      this.plays = 0; this.pauses = 0; players.push(this);
    }
    addEventListener(type, fn) { (this.events[type] ??= []).push(fn); }
    play() {
      this.plays++; this.paused = false;
      for (const fn of this.events.play || []) fn();
      return Promise.resolve();
    }
    pause() {
      this.pauses++; this.paused = true;
      for (const fn of this.events.pause || []) fn();
    }
  },
  customElements: { get: () => true },
  DshTavern: { postMessage(raw) { messages.push(JSON.parse(raw)); } },
};
page.window = page;
vm.runInNewContext(script, page);
function now() {
  for (let round = 0; timers.size; round++) {
    assert(round < 10, 'audio reporting settles');
    for (const [id, fn] of [...timers]) { timers.delete(id); fn(); }
  }
  return messages.filter(m => m.type === 'audioNow').at(-1).now;
}
const states = { empty: now() };
const track = unnamed ? { url: 'https://example.test/' } : { title: '雨声', url: 'rain.ogg' };
page.playAudio('bgm', track);
assert.equal(page.getCurrentAudio('bgm').playing, true);
page.replaceAudioList('bgm', []);
states.cleared = now();
assert.equal(page.getAudioList('bgm').length, 0);
assert.equal(page.getCurrentAudio('bgm').title, '');
assert.equal(page.getCurrentAudio('bgm').src, track.url);
assert.equal(states.cleared.bgm.playing, true);
page.dsh.audioControl({ type: 'bgm', action: 'toggle' });
states.paused = now();
assert.equal(page.getCurrentAudio('bgm').playing, false);
assert.equal(players[0].pauses, 1);
page.dsh.audioControl({ type: 'bgm', action: 'toggle' });
states.resumed = now();
assert.equal(page.getCurrentAudio('bgm').playing, true);
assert.equal(players.length, 1);
assert.equal(players[0].plays, 2);
assert.equal(players[0].src, track.url);
page.setAudioSettings('bgm', { enabled: false });
states.disabled = now();
assert.equal(page.getCurrentAudio('bgm').playing, false);
assert.equal(states.disabled.bgm.settings.enabled, false);
process.stdout.write(JSON.stringify({ states, plays: players[0].plays, pauses: players[0].pauses }));
