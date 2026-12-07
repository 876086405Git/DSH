// Run the generated canvas and its bridge. Each front end has a separate
// vm global; the fixture delivers DOMContentLoaded and pagehide explicitly.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_FRAMES_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const script = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const turn = () => new Promise((resolve) => setTimeout(resolve, 0));

function canvas() {
  const messages = Array.from({ length: 5 }, (_, id) => ({
    ref: { chatId: 'chat', nodeId: 'node-' + id }, messageId: id,
    name: '角色', role: 'assistant', message: '正文' + id, data: { stat_data: { text: '楼' + id, flags: [id] } },
  }));
  const chat = { children: [], addEventListener() {}, querySelectorAll: () => [] };
  const host = {
    setTimeout, clearTimeout, addEventListener() {}, scrollTo() {},
    document: { body: {}, documentElement: {}, getElementById: () => chat, querySelectorAll: () => [] },
    IntersectionObserver: class {}, MutationObserver: class { observe() {} },
    customElements: { get: () => true },
    getComputedStyle: () => ({ getPropertyValue: () => '', fontSize: '16px', lineHeight: '24px', fontFamily: 'sans-serif' }),
    DshTavern: { postMessage(raw) {
      const call = JSON.parse(raw);
      if (call.type !== 'call') return;
      const result = call.method === 'snapshot' ? { lastSeq: 0, pathRevision: 'r1', messages,
        variables: ['global', 'character', 'chat'].map((scope) => ({
          target: { scope }, value: { stat_data: { [scope]: true, flags: [scope] } },
        })),
      } : {};
      queueMicrotask(() => host.dsh.answer({ id: call.id, ok: true, result }));
    } },
  };
  host.window = host;
  vm.runInNewContext(script, host);
  host.dsh.setPersonas({ list: [{ id: 'persona', name: '读者' }], current: 'persona' });
  host.dsh.render([]);
  return { host, messages };
}

function front(host, id, view = {}) {
  const app = { textContent: '' }, spinner = { hidden: false };
  const doc = Object.assign(new EventTarget(), {
    readyState: 'loading',
    head: { insertBefore() {} }, body: { scrollHeight: 64, getBoundingClientRect: () => ({ bottom: 64 }) },
    createElement: () => ({}), querySelectorAll: () => [], getElementById: (key) => key === 'app' ? app : spinner,
  });
  const message = {
    isConnected: true, dataset: { node: 'node-' + id },
    classList: { contains: (key) => key === 'mes' }, getAttribute: () => String(id),
  };
  const frame = {
    ownerDocument: host.document, parentNode: message, isConnected: true,
    hasAttribute: (key) => key === 'data-dsh-message', dataset: { dshMessage: '0' }, style: {},
  };
  const events = new EventTarget();
  const child = { document: doc, frameElement: frame, parent: host, scrollY: 0, setTimeout,
    addEventListener: events.addEventListener.bind(events), ...view };
  child.window = child;
  vm.createContext(child);
  host.dsh.openFront(child);
  return { doc, events, child, frame, app, spinner };
}

test('the generated canvas can load on WebKit versions without regexp lookbehind', () => {
  // One unsupported regexp literal prevents even the first bridge call.
  assert.equal(/\(\?<[=!]/.test(script), false);
});

test('five independent front ends read and update their own floor after ready, a timer and a Promise', async () => {
  const { host, messages } = canvas();
  await host.waitGlobalInitialized('Mvu');
  const rows = messages.map((_, i) => front(host, i));
  const card = `
    const app=document.getElementById('app'), spinner=document.getElementById('loading');
    function draw(){
      const floor=getCurrentMessageId(), scope={type:'message',message_id:floor};
      app.textContent=[getIframeName(),TavernHelper.getVariables(scope).stat_data.text,
        Mvu.getMvuData(scope).stat_data.text,Mvu.getCurrentMvuData().stat_data.text].join('|');
      spinner.hidden=true;
    }
    document.addEventListener('DOMContentLoaded',()=>setTimeout(()=>Promise.resolve().then(draw),0));
    getContext().eventSource.on('st-changed',draw);
    TavernHelper.eventOn('changed',draw);
  `;
  for (const row of rows) {
    vm.runInContext(card, row.child);
    row.doc.dispatchEvent(new Event('DOMContentLoaded'));
  }
  await turn();
  function expected(id, text) { return ['TH-message--' + id + '--0', text, text, text].join('|'); }
  for (const [id, row] of rows.entries()) {
    assert.equal(row.app.textContent, expected(id, '楼' + id));
    assert.equal(row.spinner.hidden, true);
    assert.equal(row.frame.style.height, '64px');
    const w = row.child, combined = w.TavernHelper.getAllVariables();
    assert.deepEqual(JSON.parse(JSON.stringify(combined.stat_data)), {
      global: true, character: true, chat: true, text: '楼' + id, flags: [id],
    });
    combined.stat_data.text = 'local';
    assert.equal(w.getAllVariables().stat_data.text, '楼' + id);
    assert.equal(w.name1, '读者');
    assert.equal(w.name2, host.SillyTavern.name2);
    assert.equal(w.getContext(), w.SillyTavern.getContext());
    assert.equal(w.getContext().chat[id].mes, '正文' + id);
    assert.equal(w.getChatMessages(id)[0].message, '正文' + id);
  }
  rows[1].events.dispatchEvent(new Event('pagehide'));
  host.dsh.scripts.deliver({ kind: 'cache', seq: 1, delta: {
    baseRevision: 'r1', newRevision: 'r1', variables: messages.map((m) => ({
      target: { scope: 'message', messageRef: m.ref }, value: { stat_data: { text: '更新' + m.messageId } },
    })),
  } });
  await host.eventEmit('changed');
  await host.eventEmit('st-changed');
  for (const [id, row] of rows.entries()) {
    assert.equal(row.app.textContent, expected(id, (id === 1 ? '楼' : '更新') + id));
  }
});

test('growing front ends keep a bottom reader attached and leave a reader of earlier rows alone', async () => {
  const { host } = canvas();
  await host.waitGlobalInitialized('Mvu');
  host.innerHeight = 600;
  host.scrollY = 400;
  host.scrollTo = (x, y) => { const top = typeof x === 'object' ? x.top : y; host.scrollY = Math.max(0, top - host.innerHeight); };
  let resize;
  const { doc, frame } = front(host, 4, {
    ResizeObserver: class { constructor(callback) { resize = callback; } observe() {} },
    requestAnimationFrame: (fn) => fn(),
  });
  Object.defineProperty(host.document.body, 'scrollHeight', {
    get: () => 936 + (parseFloat(frame.style.height) || 64),
  });
  doc.dispatchEvent(new Event('DOMContentLoaded'));
  doc.body.scrollHeight = 640;
  resize();
  assert.equal(host.scrollY, 976);
  host.scrollY = 100;
  doc.body.scrollHeight = 840;
  resize();
  assert.equal(host.scrollY, 100);
});

test('jQuery selectors and ready handlers stay in each real frame', { skip: !process.env.CHROME_BIN }, async () => {
  const { checkBrowser } = await import('./canvas_frames_browser.mjs');
  await checkBrowser(html, process.env.CHROME_BIN);
});

test('visible front ends subscribe with TavernHelper event names until their own page closes', async () => {
  const {host} = canvas();
  await host.waitGlobalInitialized('Mvu');
  const first = front(host, 1), second = front(host, 2);
  for (const row of [first, second]) {
    vm.runInContext(
      'window.seen=[];TavernHelper.eventOn(TavernHelper.tavern_events.MESSAGE_RECEIVED,id=>seen.push(id))',
      row.child,
    );
  }
  await host.eventEmit(host.tavern_events.MESSAGE_RECEIVED, 3);
  first.events.dispatchEvent(new Event('pagehide'));
  await host.eventEmit(host.tavern_events.MESSAGE_RECEIVED, 4);
  assert.deepEqual([...first.child.seen], [3]);
  assert.deepEqual([...second.child.seen], [3, 4]);
});
