// Verifies site/share/share.js profile rendering with and without `body.workshop`.
//   node site/share/test/share_test.mjs

import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';
import { deflateRawSync } from 'node:zlib';

const here = dirname(fileURLToPath(import.meta.url));
const shareSource = readFileSync(join(here, '..', 'share.js'), 'utf8');

const b64url = (bytes) => Buffer.from(bytes).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

function encodeShareCode(payload) {
  const raw = Buffer.from(JSON.stringify(payload), 'utf8');
  const packed = deflateRawSync(raw);
  const sum = createHash('sha256').update(raw).digest().subarray(0, 6);
  return `${b64url(packed)}.${b64url(sum)}`;
}

function makeEl(tag) {
  return {
    tag,
    className: '',
    textContent: '',
    innerHTML: '',
    hidden: false,
    href: '',
    children: [],
    appendChild(child) {
      this.children.push(child);
      return child;
    },
    getAttribute() { return null; },
  };
}

async function runSharePage(payload, language) {
  const code = encodeShareCode(payload);
  const nodes = {
    tile: makeEl('div'),
    title: makeEl('h1'),
    sub: makeEl('p'),
    summary: makeEl('p'),
    facts: makeEl('ul'),
    groups: makeEl('div'),
    open: makeEl('a'),
    note: makeEl('p'),
    'dv-root': makeEl('div'),
  };
  const document = {
    documentElement: { lang: '' },
    title: '',
    body: { className: '' },
    getElementById: (id) => nodes[id],
    createElement: (tag) => makeEl(tag),
    querySelector: () => makeEl('main'),
    querySelectorAll: () => [],
  };
  const sandbox = {
    document,
    navigator: { language, userAgent: 'test' },
    location: { hash: `#p=${code}` },
    window: { crypto: globalThis.crypto },
    crypto: globalThis.crypto,
    URLSearchParams,
    TextDecoder,
    Blob,
    DecompressionStream,
    Uint8Array,
    atob,
    btoa,
    fetch: () => { throw new Error('unexpected fetch'); },
  };
  runInNewContext(shareSource, sandbox);
  // Allow async decode() microtasks/streams to flush.
  for (let i = 0; i < 10; i++) await new Promise((r) => setTimeout(r, 10));
  return { document, nodes };
}

let passed = 0;
async function test(name, fn) {
  await fn();
  passed++;
  console.log('ok -', name);
}

await test('profile without workshop keeps existing subtitle and groups unchanged', async () => {
  const { nodes } = await runSharePage(
    {
      v: 1,
      kind: 'profile',
      name: '基础配置',
      plugins: [{ name: '@dsh-go/media', source: 'npm', spec: '@dsh-go/media@1.0.0', version: '1.0.0', title: '媒体' }],
    },
    'zh-CN',
  );
  assert.equal(nodes.title.textContent, '基础配置');
  assert.equal(nodes.sub.textContent, '1 个插件');
  assert.equal(nodes.groups.children.length, 1);
  assert.equal(nodes.groups.children[0].children[0].textContent, '插件');
});

await test('profile with workshop renders workshop items in zh with kind, title/id, and author', async () => {
  const { nodes } = await runSharePage(
    {
      v: 1,
      kind: 'profile',
      name: '桌搭合集',
      plugins: [{ name: '@dsh-go/media', source: 'npm', spec: '@dsh-go/media@1.0.0', version: '1.0.0', title: '媒体' }],
      workshop: [
        { kind: 'pet', id: 'deepy-whale', title: '大肥鱼', author: '林小满' },
        { kind: 'theme', id: 'claude-paper', author: 'YOUNG-FELIX' },
        { kind: 'companion', id: 'chtholly', title: '珂朵莉' },
      ],
    },
    'zh-CN',
  );
  assert.equal(nodes.sub.textContent, '1 个插件 · 3 个工坊作品');
  assert.equal(nodes.groups.children.length, 2);
  const wsGroup = nodes.groups.children[1];
  assert.equal(wsGroup.children[0].textContent, '创意工坊');
  const rows = wsGroup.children[1].children.map((li) => [li.children[0].textContent, li.children[1].textContent]);
  assert.deepEqual(rows, [
    ['大肥鱼', '像素宠物 · 林小满'],
    ['claude-paper', '主题包 · YOUNG-FELIX'],
    ['珂朵莉', '伙伴'],
  ]);
});

await test('profile with workshop renders singular/plural English labels', async () => {
  const { nodes } = await runSharePage(
    {
      v: 1,
      kind: 'profile',
      name: 'Desk Setup',
      workshop: [{ kind: 'theme', id: 'cobalt-codex', title: 'Cobalt Codex', author: 'FaustXL' }],
    },
    'en-US',
  );
  assert.equal(nodes.sub.textContent, '1 workshop item');
  const wsGroup = nodes.groups.children[0];
  assert.equal(wsGroup.children[0].textContent, 'Workshop');
  const rows = wsGroup.children[1].children.map((li) => [li.children[0].textContent, li.children[1].textContent]);
  assert.deepEqual(rows, [['Cobalt Codex', 'Theme · FaustXL']]);
});

console.log(`${passed} passed`);
