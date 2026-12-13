// Verifies site/share/share.js profile titles and optional workshop rendering.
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

async function runSharePage(payload, language, globals = {}) {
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
    ...globals,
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

await test('profile titles keep Unicode characters intact at the display limit', async () => {
  for (const language of ['zh-CN', 'en-US']) {
    for (const [name, expected] of [
      ['a'.repeat(38) + '😀x', 'a'.repeat(38) + '😀x'],
      ['a'.repeat(38) + '😀xy', 'a'.repeat(38) + '😀…'],
      ['a'.repeat(41), 'a'.repeat(39) + '…'],
    ]) {
      const { document, nodes } = await runSharePage({ v: 1, kind: 'profile', name }, language);
      assert.equal(nodes.title.textContent, expected, language);
      assert.equal(document.title, expected + ' · dsh-go', language);
    }
  }
});

class NoRawDecompressionStream {
  constructor(format) {
    if (format === 'deflate-raw') throw new TypeError('Unsupported compression format');
    return new DecompressionStream(format);
  }
}

await test('browsers without raw decompression retain the inline app link', async () => {
  const payload = { v: 1, kind: 'profile', name: '基础配置', settings: { locale: { language: 'zh' } } };
  for (const decompressionStream of [undefined, NoRawDecompressionStream]) {
    const { nodes } = await runSharePage(payload, 'zh-CN', { DecompressionStream: decompressionStream });
    assert.equal(nodes.title.textContent, 'dsh-go 分享');
    assert.equal(nodes.sub.textContent, '在 dsh-go 里查看内容');
    assert.equal(nodes.open.hidden, false);
    assert.equal(nodes.open.href, 'dshgo://share/plugin?p=' + encodeShareCode(payload));
  }
});

await test('browsers without raw decompression retain the Gist app link without fetching', async () => {
  const gist = '1234567890abcdef1234567890abcdef';
  const sum = 'AbCdEf12';
  const { nodes } = await runSharePage({}, 'en-US', {
    DecompressionStream: NoRawDecompressionStream,
    location: { hash: `#gist=${gist}&c=${sum}` },
  });
  assert.equal(nodes.title.textContent, 'dsh-go share');
  assert.equal(nodes.sub.textContent, 'View this in dsh-go');
  assert.equal(nodes.open.hidden, false);
  assert.equal(nodes.open.href, `dshgo://share/profile?gist=${gist}&c=${sum}`);
});

await test('a damaged checksum still hides the app link when raw decompression is supported', async () => {
  const code = encodeShareCode({ v: 1, kind: 'profile', name: 'Broken checksum' });
  const bad = code.slice(0, -1) + (code.endsWith('A') ? 'B' : 'A');
  const { nodes } = await runSharePage({}, 'en-US', { location: { hash: `#p=${bad}` } });
  assert.equal(nodes.title.textContent, 'This share code is incomplete or damaged');
  assert.equal(nodes.open.hidden, true);
});

await test('custom settings namespaces keep their names when they match object properties', async () => {
  const settings = JSON.parse('{"locale":{"language":"zh"},"custom-settings":{"level":1},"constructor":{"level":1},"toString":{"level":1},"__proto__":{"level":1}}');
  for (const [language, knownLabel, count] of [['zh-CN', '语言', '1 项'], ['en-US', 'Language', '1 item']]) {
    const { nodes } = await runSharePage({ v: 1, kind: 'profile', name: 'Custom settings', settings }, language);
    const rows = nodes.groups.children[0].children[1].children;
    assert.deepEqual(rows.map((li) => [li.children[0].textContent, li.children[0].className, li.children[1].textContent]), [
      [knownLabel, '', count],
      ['custom-settings', 'mono', count],
      ['constructor', 'mono', count],
      ['toString', 'mono', count],
      ['__proto__', 'mono', count],
    ]);
  }
});

const gistId = '1234567890abcdef1234567890abcdef';

await test('Gist request failures use the existing Gist message in both languages', async () => {
  for (const [language, message] of [
    ['zh-CN', '没能读取这个 Gist'],
    ['en-US', 'Couldn’t read this Gist'],
  ]) {
    for (const mode of ['http', 'network']) {
      const calls = [];
      const { nodes } = await runSharePage({}, language, {
        location: { hash: `#gist=${gistId}&c=AbCdEf12` },
        fetch: async (url) => {
          calls.push(url);
          if (mode === 'network') throw new TypeError('offline');
          return new Response(null, { status: 503 });
        },
      });
      assert.deepEqual(calls, [`https://api.github.com/gists/${gistId}`]);
      assert.equal(nodes.title.textContent, message, `${language}: ${mode}`);
      assert.equal(nodes.open.hidden, true);
      assert.equal(nodes.open.href, `dshgo://share/profile?gist=${gistId}&c=AbCdEf12`);
    }
  }
});

await test('Gist response and raw-file failures stay in the retrieval stage', async () => {
  const code = encodeShareCode({ v: 1, kind: 'profile', name: 'Raw Gist profile' });
  const sum = code.split('.')[1];
  const apiUrl = `https://api.github.com/gists/${gistId}`;
  const rawUrl = 'https://gist.githubusercontent.com/example/raw/share.dshgo';
  const brokenBody = () => new Response(new ReadableStream({
    start(controller) { controller.error(new TypeError('connection reset')); },
  }));
  for (const [language, message] of [
    ['zh-CN', '没能读取这个 Gist'],
    ['en-US', 'Couldn’t read this Gist'],
  ]) {
    for (const mode of ['metadata-body', 'metadata-json', 'raw-network', 'raw-body', 'raw-http', 'raw-ok']) {
      const calls = [];
      const { nodes } = await runSharePage({}, language, {
        location: { hash: `#gist=${gistId}&c=${sum}` },
        fetch: async (url) => {
          calls.push(url);
          if (url === apiUrl) {
            if (mode === 'metadata-body') return brokenBody();
            if (mode === 'metadata-json') return new Response('{');
            return Response.json({ files: {
              'share.dshgo': { filename: 'share.dshgo', truncated: true, raw_url: rawUrl },
            } });
          }
          if (mode === 'raw-network') throw new TypeError('offline');
          if (mode === 'raw-body') return brokenBody();
          if (mode === 'raw-http') return new Response('Unavailable', { status: 503 });
          return new Response(JSON.stringify({ dshgo: 1, code }));
        },
      });
      assert.deepEqual(calls, mode.startsWith('metadata-') ? [apiUrl] : [apiUrl, rawUrl]);
      assert.equal(nodes.title.textContent, mode === 'raw-ok' ? 'Raw Gist profile' : message, `${language}: ${mode}`);
      assert.equal(nodes.open.hidden, mode !== 'raw-ok');
      assert.equal(nodes.open.href, `dshgo://share/profile?gist=${gistId}&c=${sum}`);
    }
  }
});

await test('retrieved Gist codes keep their checksum and version classifications', async () => {
  const payload = { v: 1, kind: 'profile', name: 'Gist profile' };
  const valid = encodeShareCode(payload);
  const bad = valid.slice(0, -1) + (valid.endsWith('A') ? 'B' : 'A');
  for (const [code, title, hidden] of [
    [valid, 'Gist profile', false],
    [bad, 'This share code is incomplete or damaged', true],
    [encodeShareCode({ ...payload, v: 2 }), 'Update dsh-go to open this', true],
  ]) {
    const { nodes } = await runSharePage({}, 'en-US', {
      location: { hash: `#gist=${gistId}&c=${code.split('.')[1]}` },
      fetch: async () => Response.json({ files: {
        'share.dshgo': { filename: 'share.dshgo', content: JSON.stringify({ dshgo: 1, code }) },
      } }),
    });
    assert.equal(nodes.title.textContent, title);
    assert.equal(nodes.open.hidden, hidden);
  }
});

console.log(`${passed} passed`);
