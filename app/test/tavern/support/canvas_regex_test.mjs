import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_REGEX, 'utf8');
const tag = '<script nonce="n0nce">';
const script = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
function rule(findRegex, replaceString, options = {}) {
  return { effective: true, source: 'character',
    raw: { placement: [2], markdownOnly: true, findRegex, replaceString, ...options } };
}

async function canvas(rules) {
  const chat = { addEventListener() {}, children: [] };
  const counts = { compilations: 0, templateScans: 0, variableCopies: 0 };
  const ctx = {
    counts, setTimeout, clearTimeout, customElements: { get: () => true }, IntersectionObserver: class {},
    document: { getElementById: () => chat }, addEventListener() {},
    DshTavern: { postMessage(raw) {
      const { id, method } = JSON.parse(raw);
      if (method !== 'snapshot') return;
      queueMicrotask(() => ctx.dsh.answer({ id, ok: true, result: { pathRevision: 'r', resourceRefs: { regex: { rules } },
        variables: [{ target: { scope: 'chat' }, value: { fixture: 'chat', key: 'cat' } }] } }));
    } },
  };
  ctx.window = ctx;
  vm.createContext(ctx);
  vm.runInContext(script, ctx);
  await ctx.dsh.scripts.ready();
  vm.runInContext(`
    RegExp = new Proxy(RegExp, {construct(ctor, args) {
      counts.compilations++; return Reflect.construct(ctor, args);
    }});
    const stringify = JSON.stringify, replace = String.prototype.replace;
    JSON.stringify = function(value, ...options) {
      if (value && value.fixture === 'chat') counts.variableCopies++;
      return stringify(value, ...options);
    };
    String.prototype.replace = function(...args) {
      if (this.startsWith('<section class="fixture-card">')) counts.templateScans++;
      return replace.apply(this,args);
    };
  `, ctx);
  let seq = 0;
  const deliver = (delta) => ctx.dsh.scripts.deliver({ kind: 'cache', seq: ++seq, delta: {
    baseRevision: 'r', newRevision: 'r', ...delta,
  } });
  return { format: (s) => ctx.formatAsTavernRegexedString(s, 'ai_output', 'display', { depth: 1 }), counts, deliver };
}

test('twenty non-matching floors leave large templates and chat variables untouched', async () => {
  const template = '<section class="fixture-card">' + 'x'.repeat(95000) + '{{match}}</section>';
  const rules = ['body', 'status', 'footer'].map((s) => rule('/' + s + '/g', template));
  const { format, counts } = await canvas(rules);
  for (let i = 0; i < 20; i++) assert.equal(format('narration ' + i), 'narration ' + i);
  assert.deepEqual(counts, { compilations: 3, templateScans: 0, variableCopies: 0 });
});

test('sticky positions, expanded patterns, changed rules and per-match macros are fresh', async () => {
  const dynamic = rule('/{{getvar::key}}/y', '{{match}}!{{getvar::key}}', { substituteRegex: 1 });
  const { format, counts, deliver } = await canvas([dynamic]);
  for (let i = 0; i < 3; i++) assert.equal(format('cat'), 'cat!cat');
  assert.equal(counts.compilations, 1);
  deliver({ variables: [{ target: { scope: 'chat' }, value: { fixture: 'chat', key: 'dog' } }] });
  assert.equal(format('cat'), 'cat');
  assert.equal(format('dog'), 'dog!dog');
  assert.equal(counts.compilations, 2);
  deliver({ resourceRefs: { regex: { rules: [rule('/(dog)/g', '$1?')] } } });
  assert.equal(format('dog dog'), 'dog? dog?');
});

test('plain capture replacements do not clone unrelated chat variables', async () => {
  const { format, counts } = await canvas([rule('/(cat)/g', '$1!')]);
  assert.equal(format('cat '.repeat(40)), 'cat! '.repeat(40));
  assert.equal(counts.variableCopies, 0);
});

test('a large literal without capture references or macros is prepared once', async () => {
  const template = '<section class="fixture-card">' + 'x'.repeat(95000) + '</section>';
  const { format, counts } = await canvas([rule('/#/g', template)]);
  const three = template.repeat(3);
  for (let i = 0; i < 20; i++) assert.ok(format('###') === three);
  assert.deepEqual(counts, { compilations: 1, templateScans: 1, variableCopies: 0 });
});

test('the existing ST oracle retains its capture, Unicode and trim outputs on repeated calls', async () => {
  const path = process.env.DSH_REGEX_ORACLE || new URL('../../../../packages/dsh_tavern/test/fixtures/regex-oracle.json', import.meta.url);
  const { cases } = JSON.parse(readFileSync(path, 'utf8'));
  const names = [
    'first-without-g', 'case-insensitive-global', 'multiline-crlf', 'dotall-crlf', 'dot-without-s',
    'empty-matches-utf16', 'empty-matches-unicode', 'empty-matches-end-boundary', 'empty-and-nonempty-matches',
    'emoji-code-units', 'emoji-code-points', 'unicode-property-han', 'unicode-ignore-case', 'cjk-lookbehind',
    'lookahead-captures', 'numbered-named-unmatched-groups', 'cjk-named-group', 'full-match-macro-case',
    'unsupported-replacement-tokens', 'dollar-prefix-before-capture', 'no-two-digit-fallback',
    'offset-zero-falsy', 'offset-and-input-slots', 'trim-order-is-literal', 'trim-cjk-emoji',
  ];
  for (const name of names) {
    const item = cases.find(c => c.name === name);
    const rules = item.global.map(raw => rule(raw.findRegex, raw.replaceString, { ...raw, markdownOnly: true }));
    const { format } = await canvas(rules);
    for (let i = 0; i < 2; i++) assert.equal(format(item.input), item.expected.output, name);
  }
});
