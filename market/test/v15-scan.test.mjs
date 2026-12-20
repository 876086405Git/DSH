import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { LEVELS, scan } from '../scripts/core.mjs';

test('vendored native schemas match sdk/plugin-kit/schema byte for byte', async (t) => {
  const sdkDir = new URL('../../sdk/plugin-kit/schema/', import.meta.url);
  if (!existsSync(fileURLToPath(sdkDir))) {
    t.skip('no sdk/plugin-kit checkout');
    return;
  }
  const vendorDir = new URL('../vendor/native-schema/', import.meta.url);
  for (const name of ['manifest', 'contributions', 'invoke', 'stream', 'view']) {
    const file = `${name}.schema.json`;
    const [a, b] = await Promise.all([readFile(new URL(file, sdkDir)), readFile(new URL(file, vendorDir))]);
    assert.ok(a.equals(b), `${file} drifted from sdk/plugin-kit/schema`);
  }
});

test('before-send capability and source hook raise medium risk flag and native-hooks feature', () => {
  assert.equal(LEVELS['before-send'], 'medium');
  const byManifest = scan(new Map(), {
    dshGo: { v: 1, capabilities: ['before-send'], contributes: {} },
  });
  assert.equal(byManifest.dshGo.adapted, true);
  assert.deepEqual(byManifest.dshGo.features, ['native-hooks']);
  assert.equal(byManifest.risk.level, 'medium');
  assert.deepEqual(byManifest.risk.flags, ['before-send']);
  assert.deepEqual(byManifest.evidence['before-send'], ['package.json']);

  const bySource = scan(
    new Map([['lib/index.js', Buffer.from('ctx.dshGo.onBeforeSend((input) => ({ allow: true }))')]]),
    { dshGo: { v: 1, capabilities: ['hooks'], contributes: {} } },
  );
  assert.equal(bySource.risk.level, 'medium');
  assert.ok(bySource.risk.flags.includes('before-send'));
  assert.deepEqual(bySource.evidence['before-send'], ['lib/index.js']);
});

test('offline canvas scanning enforces budgets and detects HTML/JS eval and external network', () => {
  assert.equal(LEVELS.canvas, 'low');
  const pkg = {
    dshGo: {
      v: 1,
      capabilities: ['canvas'],
      contributes: {
        canvases: [{ id: 'board', title: 'Board', root: 'canvas/board', entry: 'index.html' }],
      },
    },
  };

  // Clean offline canvas with benign SVG xmlns stays low-risk with no network/obfuscated flags.
  const cleanHtml =
    '<!doctype html><html><body><svg xmlns="http://www.w3.org/2000/svg"><circle r="4"/></svg><script src="app.js"></script></body></html>';
  const clean = scan(
    new Map([
      ['canvas/board/index.html', Buffer.from(cleanHtml)],
      ['canvas/board/app.js', Buffer.from('document.body.dataset.ready = "1";')],
    ]),
    pkg,
  );
  assert.equal(clean.dshGo.adapted, true);
  assert.deepEqual(clean.dshGo.features, ['native-canvas']);
  assert.equal(clean.risk.level, 'low');
  assert.deepEqual(clean.risk.flags, ['canvas']);

  // HTML inline eval and external script URL cannot bypass JS-only scanning.
  const evilHtml = scan(
    new Map([
      [
        'canvas/board/index.html',
        Buffer.from('<script src="https://evil.example/a.js"></script><script>eval("1+1")</script>'),
      ],
    ]),
    pkg,
  );
  assert.equal(evilHtml.risk.level, 'medium');
  assert.ok(evilHtml.risk.flags.includes('network'));
  assert.ok(evilHtml.risk.flags.includes('obfuscated'));
  assert.ok(evilHtml.risk.flags.includes('canvas'));
  assert.deepEqual(evilHtml.evidence.obfuscated, ['canvas/board/index.html']);
  assert.deepEqual(evilHtml.evidence.network, ['canvas/board/index.html']);

  // Small canvas JS using new Function is flagged even below 100 KiB.
  const evilJs = scan(
    new Map([
      ['canvas/board/index.html', Buffer.from('<html></html>')],
      ['canvas/board/app.js', Buffer.from('const fn = new Function("return 1");')],
    ]),
    pkg,
  );
  assert.ok(evilJs.risk.flags.includes('obfuscated'));
  assert.deepEqual(evilJs.evidence.obfuscated, ['canvas/board/app.js']);

  // Missing entry file or missing canvas capability fails manifest adaptation.
  assert.equal(scan(new Map(), pkg).dshGo.adapted, false);
  assert.equal(
    scan(new Map([['canvas/board/index.html', Buffer.from('<html></html>')]]), {
      dshGo: { v: 1, contributes: { canvases: [{ id: 'board', title: 'Board', root: 'canvas/board' }] } },
    }).dshGo.adapted,
    false,
  );

  // HTML protocol-relative URL, inline event handler, javascript:/data: script, and sendBeacon/fetch are detected.
  const protoRelHtml = scan(
    new Map([['canvas/board/index.html', Buffer.from('<script src="//cdn.evil.example/a.js"></script>')]]),
    pkg,
  );
  assert.ok(protoRelHtml.risk.flags.includes('network'));

  const inlineEventHtml = scan(
    new Map([['canvas/board/index.html', Buffer.from('<img src="x.png" onerror="alert(1)">')]]),
    pkg,
  );
  assert.ok(inlineEventHtml.risk.flags.includes('obfuscated'));

  const jsUriHtml = scan(
    new Map([['canvas/board/index.html', Buffer.from('<a href="javascript:alert(1)">x</a>')]]),
    pkg,
  );
  assert.ok(jsUriHtml.risk.flags.includes('obfuscated'));

  const dataJsHtml = scan(
    new Map([['canvas/board/index.html', Buffer.from('<script src="data:text/javascript,alert(1)"></script>')]]),
    pkg,
  );
  assert.ok(dataJsHtml.risk.flags.includes('obfuscated'));

  const beaconHtml = scan(
    new Map([['canvas/board/index.html', Buffer.from('<script>navigator.sendBeacon("/x", "1")</script>')]]),
    pkg,
  );
  assert.ok(beaconHtml.risk.flags.includes('network'));

  const fetchHtml = scan(
    new Map([['canvas/board/index.html', Buffer.from('<script>fetch("/leak")</script>')]]),
    pkg,
  );
  assert.ok(fetchHtml.risk.flags.includes('network'));

  // .wasm inside canvas raises native-code high-risk flag.
  const wasmCanvas = scan(
    new Map([
      ['canvas/board/index.html', Buffer.from('<html></html>')],
      ['canvas/board/mod.wasm', Buffer.from([0x00, 0x61, 0x73, 0x6d])],
    ]),
    pkg,
  );
  assert.equal(wasmCanvas.risk.level, 'high');
  assert.ok(wasmCanvas.risk.flags.includes('native-code'));

  // Over file-count budget (> 50 files) fails manifest adaptation.
  const tooMany = new Map([['canvas/board/index.html', Buffer.from('<html></html>')]]);
  for (let i = 0; i < 51; i++) tooMany.set(`canvas/board/f${i}.js`, Buffer.from('export {};'));
  assert.equal(scan(tooMany, pkg).dshGo.adapted, false);
});

test('pure theme pack and NA v1.5 slots adapt cleanly with distinct IDs and features', () => {
  const themeOnly = scan(new Map(), {
    dshGo: {
      v: 1,
      contributes: {
        themes: [
          {
            id: 'ocean-night',
            label: { zh: '深海夜色', en: 'Ocean Night' },
            extends: 'terminal-noir',
            seed: '#1E88E5',
            surface: { preset: 'glass' },
          },
        ],
      },
    },
  });
  assert.equal(themeOnly.dshGo.adapted, true);
  assert.deepEqual(themeOnly.dshGo.features, ['native-theme']);
  assert.deepEqual(themeOnly.risk.flags, []);
  assert.equal(themeOnly.risk.level, 'low');

  const multiSlot = scan(new Map(), {
    dshGo: {
      v: 1,
      wants: ['diff'],
      capabilities: ['hooks', 'attach'],
      contributes: {
        'settings.items': [{ id: 's1', group: 'ai', kind: 'toggle', label: 'Auto', backends: ['*'] }],
        'composer.commands': [{ id: 'c1', name: 'check', label: 'Check', description: 'Run check' }],
        'composer.mentions': [{ id: 'm1', prefix: 'issue', label: 'Issues' }],
        'message.fences': [{ id: 'f1', languages: ['sql-plan'], label: 'SQL' }],
        'diff.actions': [{ id: 'd1', label: 'Review', requires: ['prompt', 'open-params'] }],
      },
    },
  });
  assert.equal(multiSlot.dshGo.adapted, true);
  assert.deepEqual(multiSlot.dshGo.features, ['native-slots', 'native-hooks']);
  assert.deepEqual(multiSlot.risk.flags, []);

  // Cross-surface ID collision with themes fails adaptation.
  const dupId = scan(new Map(), {
    dshGo: {
      v: 1,
      contributes: {
        'diff.actions': [{ id: 'dup', label: 'Review' }],
        themes: [{ id: 'dup', label: 'Dup' }],
      },
    },
  });
  assert.equal(dupId.dshGo.adapted, false);

  // Reserved "settings.items" contribution id fails adaptation.
  const reservedId = scan(new Map(), {
    dshGo: {
      v: 1,
      contributes: {
        panels: [{ id: 'settings.items', title: 'Clash' }],
      },
    },
  });
  assert.equal(reservedId.dshGo.adapted, false);
});
