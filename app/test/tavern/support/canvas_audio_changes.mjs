import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const { html, initial, other } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const tag = '<script nonce="audio-merge">';
const script = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const events = [];
function open(room, restored) {
  const page = {
    setTimeout, clearTimeout,
    document: { getElementById: () => ({ addEventListener() {} }) },
    IntersectionObserver: class {},
    Audio: class { constructor() { this.dataset={}; } addEventListener() {} play() { return Promise.resolve(); } },
    customElements: { get: () => true },
    DshTavern: { postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.type === 'audio') events.push({ room, state: message.state });
    } },
  };
  page.window = page;
  vm.runInNewContext(script, page);
  page.dsh.setAudioState(restored);
  return page;
}

const first = open('first', initial), second = open('second', initial), third = open('other', other);
first.TavernHelper.replaceAudioList('bgm', [{ title:'A', url:'a.ogg' }]);
second.TavernHelper.setAudioSettings('ambient', {volume: 24});
second.TavernHelper.setAudioSettings('bgm', {muted: true});
first.TavernHelper.setAudioSettings('bgm', {volume: 54});
second.TavernHelper.appendAudioList('bgm', [{title:'old',url:'old.ogg'}, {title:'A',url:'duplicate-title.ogg'}, {title:'B',url:'b.ogg'}]);
first.dsh.audioControl({type:'bgm', append:[{title:'A',url:'different-url.ogg'}, {title:'B',url:'b.ogg'}]});
third.TavernHelper.replaceAudioList('ambient', [{title:'private',url:'other.ogg'}]);
second.TavernHelper.setAudioSettings('bgm',{volume: 80});
second.TavernHelper.replaceAudioList('ambient', []);
first.dsh.audioControl({type:'ambient',append:[{title:'rain',url:'rain.ogg'},{title:'rain',url:'rain.ogg'}]});
second.TavernHelper.replaceAudioList('ambient', []);
first.TavernHelper.playAudio('ambient',{url:'rain.ogg'});
second.TavernHelper.appendAudioList('ambient',[{title:'Forest Rain',url:'alternative.ogg'}]);
first.TavernHelper.setAudioSettings('ambient',{muted:true});
process.stdout.write(JSON.stringify(events));
