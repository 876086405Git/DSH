// Real ExecHostFiles decoders and serialized fileOperation; transport and daemon policy are fixture boundaries.
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import * as path from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import { runInNewContext } from 'node:vm';

const require = createRequire(path.join(path.resolve(process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX), 'package.json'));
const { ExecHostFiles } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-fs-exec-host')));

async function fixture(t, hooks = {}) {
  const root = await fs.mkdtemp(path.join(tmpdir(), 'dsh-exec-format-'));
  t.after(() => fs.rm(root, { recursive: true, force: true }));
  const limits = { maxMessageBytes: 1024 * 1024 };
  const registry = {
    limits,
    define(fn, { result }) {
      const isolated = runInNewContext(`(${fn.toString()})`, { Buffer, TextDecoder, Uint8Array, Error });
      return async (_handle, request, { signal }) => {
        let value;
        try {
          value = await isolated(structuredClone(request), {
            fs, path, platform: process.platform, cwd: root, signal, limits, hooks,
          });
        } catch (error) {
          throw Object.assign(new Error(error.message), {
            code: 'EXEC_HOST_RUN_FAILED', remote: { code: error.code, message: error.message },
          });
        }
        return result.parse(value);
      };
    },
  };
  return { root, files: new ExecHostFiles(registry).files('fixture-host') };
}

for (const operation of ['edit', 'patch', 'move', 'move-patch']) {
  test(`serialized exec-host ${operation} preserves BOM and long-line CRLF through result decoding`, async t => {
    const { root, files } = await fixture(t);
    const source = await files.resolve('source.txt');
    const before = '\ufeff' + 'a'.repeat(5000) + '\r\noriginal\r\n';
    const after = operation === 'move' ? before : before.replace('original', 'edited');
    await fs.writeFile(path.join(root, 'source.txt'), before);
    const expected = { version: (await files.stat(source)).version };
    const hunks = [{ lineNumber: 2, oldLines: ['original'], newLines: ['edited'], isEndOfFile: false }];
    let filename = 'source.txt';
    let outcome;
    if (operation.startsWith('move')) {
      filename = 'destination.txt';
      const destination = await files.resolve(filename);
      const moved = await files.moveFile(source, destination, {
        expectedSource: expected, expectedDestination: { kind: 'createIfAbsent' },
        ...(operation === 'move-patch' ? { hunks } : {}),
      });
      assert.equal(moved.sourceDeleted, true);
      await assert.rejects(fs.readFile(path.join(root, 'source.txt')), { code: 'ENOENT' });
      outcome = moved.destination;
    } else {
      outcome = operation === 'edit'
        ? await files.editText(source, { oldString: 'original', newString: 'edited', replaceAll: false }, expected)
        : await files.patchText(source, hunks, expected);
    }
    assert.deepEqual(await fs.readFile(path.join(root, filename)), Buffer.from(after));
    assert.equal(outcome.after, after.slice(1).replaceAll('\r\n', '\n'));
  });
}

test('serialized exec-host creation accepts a filesystem-supported 255-byte name', async t => {
  const { root, files } = await fixture(t);
  const name = 'a'.repeat(251) + '.txt';
  await fs.writeFile(path.join(root, name), 'supported');
  await fs.rm(path.join(root, name));
  const target = await files.resolve(name);
  await files.writeText(target, 'created', { kind: 'createIfAbsent' });
  assert.equal(await fs.readFile(path.join(root, name), 'utf8'), 'created');
  assert.deepEqual(await fs.readdir(root), [name]);
});

for (const code of ['EPERM', 'EACCES']) {
  test(`serialized exec-host binary creation survives link ${code} without changing bytes`, async t => {
    const { root, files } = await fixture(t, {
      linkFile() { throw Object.assign(new Error('hard link unavailable'), { code }); },
    });
    const target = await files.resolve('bytes.bin');
    const data = new Uint8Array([0, 255, 128, 13, 10, 1]);
    await files.writeBytes(target, data, { kind: 'createIfAbsent' });
    assert.deepEqual(await fs.readFile(path.join(root, 'bytes.bin')), Buffer.from(data));
    assert.deepEqual(await fs.readdir(root), ['bytes.bin']);
  });
}

test('exec-host sandbox refusal during exclusive creation remains typed and leaves no file', async t => {
  const { root, files } = await fixture(t, {
    linkFile() { throw Object.assign(new Error('hard link unavailable'), { code: 'EACCES' }); },
    async openPublicationFile() { throw Object.assign(new Error('write denied'), { code: 'SANDBOX_DENIED' }); },
  });
  const target = await files.resolve('denied.txt');
  await assert.rejects(files.writeText(target, 'ours', { kind: 'createIfAbsent' }), { code: 'FS_SANDBOX_DENIED' });
  assert.deepEqual(await fs.readdir(root), []);
});
