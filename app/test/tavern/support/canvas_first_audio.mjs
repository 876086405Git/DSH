// Run the generated page with the commands the real widget sent before its
// first draw. A card changes only the music volume as soon as it is drawn.
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const { html, commands, touched } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const start = html.indexOf('>', html.lastIndexOf('<script nonce=')) + 1;
const script = html.slice(start, html.lastIndexOf('</script></body>'));
const chat = { addEventListener() {} };
const messages = [];
const page = {
  document: { getElementById: () => chat },
  customElements: { get: () => true },
  IntersectionObserver: class {},
  setTimeout, clearTimeout,
  DshTavern: { postMessage: raw => messages.push(JSON.parse(raw)) },
};
page.window = page;
vm.createContext(page);
vm.runInContext(script, page);
if (touched) page.TavernHelper.setAudioSettings('bgm', { volume: 18 });
for (const command of commands) vm.runInContext(command, page);
page.TavernHelper.setAudioSettings('bgm', { volume: 20 });
process.stdout.write(JSON.stringify(messages.filter(m => m.type === 'audio').at(-1)));
