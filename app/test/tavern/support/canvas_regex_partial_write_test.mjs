import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_REGEX_WRITE_PAGE, 'utf8');
const start = html.indexOf('>', html.lastIndexOf('<script nonce=')) + 1;
const script = html.slice(start, html.lastIndexOf('</script></body>'));
const managed = 'globalLibrary';
const inline = 'globalInline';
const rule = (id) => ({ id, scriptName: id, placement: [2], findRegex: '/dawn/g', replaceString: 'morning' });

function canvas() {
  const requests = [];
  const pending = [];
  const chat = { children: [], addEventListener() {} };
  const w = {
    setTimeout, clearTimeout, IntersectionObserver: class {}, customElements: { get: () => true },
    document: { getElementById: () => chat }, addEventListener() {},
    DshTavern: { postMessage(message) {
      const call = JSON.parse(message);
      if (call.type !== 'call') return;
      requests.push(call);
      pending.push(call);
    } },
  };
  w.window = w;
  vm.createContext(w);
  vm.runInContext(script, w);
  function answer(call, ok, data) {
    if (ok) {
      const kind = call.params.target.kind;
      const source = kind === managed
        ? { kind: 'managedGlobal', scope: 'global', field: 'scripts', present: true }
        : { kind: 'inlineGlobal', scope: 'global', field: 'globalRegexScripts', present: true, isNull: false };
      data = { target: { kind }, source, items: call.params.items, diagnostics: [], ...data };
    }
    w.dsh.answer({ id: call.id, ok, [ok ? 'result' : 'error']: structuredClone(data) });
  }
  async function next(method, kind) {
    await new Promise(resolve => setImmediate(resolve));
    const call = pending.shift();
    assert.equal(call?.method, method);
    assert.deepEqual(call.params.target, { kind });
    return call;
  }
  return { w, answer, next, requests };
}

async function readSources(local = { id: 'inline', replace_string: 'second' }, managedText = 'first') {
  const c = canvas();
  const result = c.w.replaceTavernRegexes([{ id: 'library', replace_string: managedText }, local], { type: 'global' });
  const settled = result.then(value => ({ value }), error => ({ error }));
  const libraryRead = await c.next('readTavernRegexesForWrite', managed);
  const inlineRead = await c.next('readTavernRegexesForWrite', inline);
  c.answer(inlineRead, true, { version: 'settings-1', items: [{ raw: rule('inline') }] });
  c.answer(libraryRead, true, { version: 'library-1', items: [{ engineId: 'managed-id', raw: rule('library') }] });
  return { ...c, settled };
}

async function startWrite(local, managedText = 'first') {
  const c = await readSources(local, managedText);
  const first = await c.next('replaceTavernRegexes', managed);
  assert.equal(first.params.expectedVersion, 'library-1');
  assert.deepEqual(first.params.items, [{ engineId: 'managed-id', raw: { ...rule('library'), replaceString: managedText } }]);
  assert.equal(c.requests.length, 3);
  return { ...c, first };
}

function failure(committed = false) {
  return committed
    ? { code: 'storage', message: 'The change was saved before notification failed.', committed, fieldPath: null }
    : { code: 'revisionConflict', message: 'The authoritative target changed.', committed, fieldPath: null };
}

for (const [version, inlineCommitted, expected] of [
  ['library-2', false, true], ['library-1', false, false], ['library-1', true, true],
]) {
  test(`inline rejection after ${version} with committed=${inlineCommitted}`, async () => {
    const c = await startWrite(undefined, version === 'library-1' ? 'morning' : 'first');
    c.answer(c.first, true, { version });
    const second = await c.next('replaceTavernRegexes', inline);
    assert.equal(second.params.expectedVersion, 'settings-1');
    assert.deepEqual(second.params.items, [{ raw: { ...rule('inline'), replaceString: 'second' } }]);
    const issue = failure(inlineCommitted);
    c.answer(second, false, issue);
    const { error } = await c.settled;
    assert.equal(error.committed, expected);
    assert.equal(error.code, issue.code);
    assert.equal(error.fieldPath, issue.fieldPath);
    assert.equal(error.message, issue.message);
    assert.equal(c.requests.length, 4);
  });
}

test('a managed rejection stops before writing inline settings', async () => {
  const c = await startWrite();
  c.answer(c.first, false, failure());
  assert.equal((await c.settled).error.committed, false);
  assert.equal(c.requests.length, 3);
});

for (const freeze of [false, true]) {
  test(`inline conversion fails before either source is written (frozen: ${freeze})`, async () => {
    const problem = Object.assign(new TypeError('The display label is unavailable'), {
      code: 'invalidArgument', fieldPath: 'label',
    });
    if (freeze) Object.freeze(problem);
    const local = { id: 'inline', get replace_string() { throw problem; } };
    const c = await readSources(local);
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(c.requests.length, 2);
    assert.equal((await c.settled).error, problem);
    assert.equal(problem.committed, undefined);
  });
}

test('both payloads are prepared before dispatch and inline still waits for managed success', async () => {
  const local = { id: 'inline', replace_string: 'before' };
  const c = await startWrite(local);
  local.replace_string = 'after';
  c.answer(c.first, true, { version: 'library-2' });
  const second = await c.next('replaceTavernRegexes', inline);
  assert.equal(second.params.items[0].raw.replaceString, 'before');
  c.answer(second, true, { version: 'settings-2' });
  assert.deepEqual(await c.settled, { value: undefined });
  assert.equal(c.requests.length, 4);
});

test('a failed inline RPC preserves its field path on a partial save', async () => {
  const c = await startWrite();
  c.answer(c.first, true, { version: 'library-2' });
  const second = await c.next('replaceTavernRegexes', inline);
  c.answer(second, false, { code: 'invalidArgument', message: 'Invalid rule.', fieldPath: 'items[0].raw', committed: false });
  const { error } = await c.settled;
  assert.equal(error.code, 'invalidArgument');
  assert.equal(error.message, 'Invalid rule.');
  assert.equal(error.fieldPath, 'items[0].raw');
  assert.equal(error.committed, true);
});
