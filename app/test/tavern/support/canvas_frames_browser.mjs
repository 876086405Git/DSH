// An opt-in browser check of native srcdoc parsing, bundled jQuery and the
// real browsing contexts. The Dart test supplies the same generated page
// used by the vm checks; CHROME_BIN can point to a headless Chrome binary.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

function engine() {
  window.mounts = [];
  window.rows = Array.from({ length: 5 }, (_, i) => ({
    messageId: i, ref: { chatId: 'c', nodeId: 'n' + i }, role: 'assistant', name: '角色',
    message: '正文' + i, data: { stat_data: { value: i } },
  }));
  window.DshTavern = { postMessage(raw) {
    const c = JSON.parse(raw);
    if (c.type === 'call') queueMicrotask(() => dsh.answer({ id: c.id, ok: true, result: c.method === 'snapshot'
      ? { pathRevision: 'r0', lastSeq: 0, messages: rows } : {} }));
  } };
}

async function exercise(cards) {
  const escape = (s) => s.split('&').join('&amp;').split('<').join('&lt;').split('>').join('&gt;');
  const list = rows.map(({ ref }, i) => ({ mesid: i, node: ref.nodeId, name: '角色',
    html: '<template data-dsh-front>' + escape(cards[i % cards.length]) + '</template>' }));
  const wait = () => new Promise((resolve) => setTimeout(resolve, 10));
  async function until(fn) {
    for (let i = 0; i < 200; i++) { if (fn()) return; await wait(); }
    throw Error('frame initialization timed out: ' + mounts.join(','));
  }
  function check(value, message) { if (!value) throw Error(message); }
  try {
    dsh.render(list);
    await until(() => mounts.length === 5);
    const frames = [...document.querySelectorAll('iframe[data-dsh-message]')];
    for (const [i, f] of frames.entries()) {
      const w = f.contentWindow, id = i, part = i % 2;
      check(w.$('#mt-content')[0].ownerDocument === f.contentDocument, 'selector leaked ' + i);
      check(w.$('#mt-content').text() === '正文' + id + '/' + id, 'spinner ' + i);
      check(w.$('#id-' + (part ? 22 : 9)).length === 1, 'missing local id ' + i);
      w.$(w.document).trigger('local-tap');
      check(w.taps === 1, 'listener leaked ' + i);
    }
    check(!document.getElementById('mt-content'), 'parent contains card ids');
    for (const f of frames.slice(-2)) {
      const height = parseFloat(f.style.height);
      check(height >= innerHeight && height < innerHeight + 160, 'viewport unit feedback ' + height);
    }
    const retained = frames.slice(1);
    dsh.render([{ ...list[0], name: '编辑' }, ...list.slice(1)]);
    await until(() => mounts.length === 6);
    dsh.render(list.slice(1));
    await wait();
    check(mounts.length === 6, 'unaffected frame restarted');
    check(retained.every((f) => f.isConnected && f.contentWindow.taps === 1), 'unaffected frame lost state');
    window.scriptOrder = [];
    dsh.render([
      { mesid: 0, node: rows[0].ref.nodeId, html: '<script type="module">import "data:text/javascript,window.scriptOrder.push(0)";scriptOrder.push(1)</scr' + 'ipt>' },
      { mesid: 1, node: rows[1].ref.nodeId, html: '<script type="module">throw Error("fixture")</scr' + 'ipt><script>scriptOrder.push(2)</scr' + 'ipt>' },
    ]);
    await until(() => scriptOrder.length === 3);
    check(scriptOrder.join() === '0,1,2', 'message script order ' + scriptOrder);
    document.documentElement.setAttribute('data-dsh-result', 'pass');
  } catch (error) {
    document.documentElement.setAttribute('data-dsh-result', 'failed: ' + error.message);
  }
}

const code = `
  const content = document.getElementById('mt-content');
  window.taps = 0;
  $(document).on('local-tap', function(){ window.taps++; });
  function init(){
    setTimeout(() => Promise.resolve().then(() => {
      const id = getCurrentMessageId();
      const text = getContext().chat[id].mes;
      const data = TavernHelper.getAllVariables().stat_data;
      if (getChatMessages(id)[0].message === text && Mvu.getCurrentMvuData().stat_data.value === data.value) {
        $('#mt-content').text(text + '/' + data.value);
      }
      parent.mounts.push(getIframeName());
    }), 0);
  }
  $(init);`;
export function browserFixture(page) {
  const cards = [10, 23].map((count, i) => '<!DOCTYPE html><html><head><style>body{min-height:100' +
    (i ? 'dvh' : 'svh') + ';padding:12px}</style></head><body><div id="mt-content">spinner</div>' +
    Array.from({ length: count }, (_, n) => '<i id="id-' + n + '"></i>').join('') +
    '<script' + (i ? ' type="module"' : '') + '>' + code + '</script></body></html>');
  const data = JSON.stringify(cards).replaceAll('<', '\\u003c');
  return page.replace('<head>', '<head><script>(' + engine.toString() + ')()</script>')
    .replace('</script></body></html>', '</script><script>(' + exercise.toString() + ')(' + data + ')</script></body></html>');
}

export async function checkBrowser(page, executable) {
  const dir = await mkdtemp(join(tmpdir(), 'dsh-frame-browser-'));
  try {
    const file = join(dir, 'canvas.html');
    await writeFile(file, browserFixture(page));
    const { stdout } = await promisify(execFile)(executable, ['--headless', '--disable-gpu', '--window-size=1024,1600',
      ...(process.getuid?.() === 0 ? ['--no-sandbox'] : []),
      '--user-data-dir=' + dir, '--virtual-time-budget=5000', '--dump-dom', pathToFileURL(file).href],
      { timeout: 20000, maxBuffer: 4 * 1024 * 1024 });
    assert.equal(stdout.match(/<html[^>]*data-dsh-result="([^"]+)"/)?.[1], 'pass');
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
