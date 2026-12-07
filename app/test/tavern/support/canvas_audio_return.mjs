import fs from 'node:fs';
import vm from 'node:vm';

const { html, saved, restore, command } = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const start = html.indexOf('>', html.lastIndexOf('<script nonce=')) + 1;
const script = html.slice(start, html.lastIndexOf('</script></body>'));
function player() {
  const writes = [];
  const page = {
    setTimeout, clearTimeout,
    document: { getElementById: () => ({ addEventListener() {} }) },
    customElements: { get: () => true }, IntersectionObserver: class {},
    Audio: class {
      constructor() { this.dataset = {}; this.duration = 100; this.currentTime = 0; }
      addEventListener() {}
      play() { this.paused = false; this.currentTime = 43; return Promise.resolve(); }
    },
    DshTavern: { postMessage(raw) {
      const m = JSON.parse(raw);
      if (m.type === 'audio') writes.push(m);
    } },
  };
  page.window = page;
  vm.createContext(page);
  vm.runInContext(script, page);
  page.dsh.setAudioState(saved);
  return { page, writes };
}
const first = player(), second = player();
first.page.TavernHelper.playAudio('bgm', {url: 'rain.ogg'});
first.page.TavernHelper.setAudioSettings('bgm', {volume: 80});
second.page.dsh.audioControl({type:'bgm',append:[{title:'Forest',url:'forest.ogg'}]});
second.page.dsh.audioControl({type:'ambient',append:[{title:'Birds',url:'birds.ogg'}]});
// The lower card can edit its own player while the platform is restoring it.
first.page.TavernHelper.setAudioSettings('bgm', {volume: 37, muted: true});
const duringReturn = first.writes.at(-1);
if (restore) vm.runInContext(restore, first.page);
if (command) vm.runInContext(command, first.page);
process.stdout.write(JSON.stringify({
  newer:second.writes, duringReturn, returned:first.writes.at(-1),
  local:first.page.TavernHelper.getAudioList('bgm'), ambient:first.page.TavernHelper.getAudioList('ambient'), playing:first.page.TavernHelper.getCurrentAudio('bgm'),
}));
