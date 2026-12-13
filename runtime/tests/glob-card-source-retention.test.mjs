import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;

test('glob 路径保留为独立 UTF-16 文本，复制量受展示条数上限约束', { skip: !prefix && '缺少引擎前缀' }, async t => {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const { applyGlobTool } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-tool-fs-search')));
  let glob;
  applyGlobTool({
    tools: { register(tool) { glob = tool; } },
    systemPrompt: { section() {}, getSectionOrder() { return 0; } },
    inject() {}, // No exec-host service in this presentation-only fixture.
    on() {},
  }, { maxResults: 3, maxMetaBytes: 1, sampleOverCapGlobResults: false });
  const original = Buffer.from;
  const copied = [];
  t.mock.method(Buffer, 'from', function(value, encoding, ...rest) {
    if (encoding === 'utf16le') copied.push(value);
    return Reflect.apply(original, this, [value, encoding, ...rest]);
  });
  const first = 'src/带空格 的文件\ud800.dart';
  for (const count of [1, 2, 200]) {
    const paths = [first, ...Array.from({ length: count - 1 }, (_, i) => `src/file-${i}.dart`)];
    copied.length = 0;
    const meta = glob.output.presentationMeta({}, { root: '.', paths: Object.freeze(paths) });
    assert.deepEqual(meta, { shape: 'paths', paths: [first], truncated: true, total: paths.length });
    assert.deepEqual(copied, paths.slice(0, 3));
    t.diagnostic(JSON.stringify({ paths: count, copied: copied.length }));
  }
});
