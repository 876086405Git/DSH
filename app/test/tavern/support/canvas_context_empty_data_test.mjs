import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const script = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));

async function canvas(messages) {
  const chat = { addEventListener() {} };
  const page = vm.createContext({
    setTimeout, clearTimeout, document: { getElementById: () => chat },
    customElements: { get: () => true }, IntersectionObserver: class {},
    DshTavern: { postMessage(raw) {
      const { id, method } = JSON.parse(raw);
      if (method === 'snapshot') queueMicrotask(() => page.dsh.answer({
        id, ok: true, result: { lastSeq: 0, pathRevision: 'path', messages },
      }));
    } },
  });
  page.window = page;
  vm.runInContext(script, page);
  await page.dsh.scripts.ready();
  return page;
}

function message(id) {
  const ref = { chatId: 'chat', nodeId: 'node-' + id };
  const message = 'line ' + id;
  return {
    messageId: id, ref, name: id % 2 ? 'Reader' : 'Narrator', role: id % 2 ? 'user' : 'assistant',
    message, extra: {}, data: {}, swipeId: 0, swipes: [{ ref, text: message, data: {} }],
  };
}

for (const count of [500, 2000]) {
  test('reading one floor in a ' + count + '-row history copies empty fields without JSON round trips', async () => {
    const page = await canvas(Array.from({ length: count }, (_, i) => message(i)));
    // Only count copies made by the public history getter, after the snapshot has settled.
    const observed = vm.runInContext(`(() => {
      const encode = JSON.stringify, decode = JSON.parse;
      let writes = 0, reads = 0;
      JSON.stringify = (...args) => { writes++; return encode(...args); };
      JSON.parse = (...args) => { reads++; return decode(...args); };
      try {
        const history = SillyTavern.getContext().chat;
        return [history.length, history[history.length - 1].mes, writes, reads];
      } finally {
        JSON.stringify = encode;
        JSON.parse = decode;
      }
    })()`, page);
    assert.deepEqual(Array.from(observed), [count, 'line ' + (count - 1), 0, 0]);

    const context = page.SillyTavern.getContext();
    const first = context.chat, next = context.chat;
    first[0].extra.label = 'only this read';
    first[0].variables[0].score = 7;
    first[0].swipes[0] = 'temporary';
    assert.equal(next[0].extra.label, undefined);
    assert.equal(next[0].variables[0].score, undefined);
    assert.equal(next[0].swipes[0], 'line 0');
    assert.equal(first[1].variables[0].score, undefined);
  });
}

test('a nonempty extra or a variable on the last swipe stays detached', async () => {
  const a = message(0), b = message(1);
  a.extra = { ratings: [2] };
  b.swipes.push({ text: 'other', data: { flags: ['late'] } });
  const context = (await canvas([a, b])).SillyTavern.getContext();
  const copy = context.chat;
  copy[0].extra.ratings.push(3);
  copy[1].variables[1].flags.pop();
  assert.deepEqual(Array.from(context.chat[0].extra.ratings), [2]);
  assert.deepEqual(Array.from(context.chat[1].variables[1].flags), ['late']);
});
