// Exercise the real specialized store and real disk I/O. Only directory-open
// permissions are restricted to model the iOS container boundary; no ImageIO runs.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../../../', import.meta.url));
const probe = `
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { constants, promises as fs } from 'node:fs';
import { syncBuiltinESMExports } from 'node:module';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

assert.equal(typeof WebAssembly, 'undefined');
const owner = process.env.IOS_TEST_HOME;
const scenario = process.env.IOS_TEST_SCENARIO;
const home = scenario === 'custom' ? join(owner, 'custom') : join(owner, '.dsh');
await fs.mkdir(owner, { recursive: true });
if (scenario === 'existing') await fs.mkdir(home);
const opened = [];
const originalOpen = fs.open;
let failOnce = scenario === 'retry';
fs.open = async (path, flags, ...rest) => {
  if (flags === constants.O_RDONLY) {
    opened.push(path);
    if (!(path === owner || path.startsWith(owner + '/')) || (failOnce && path === owner)) {
      failOnce = false;
      throw Object.assign(new Error('directory permission denied'), { code: 'EACCES' });
    }
  }
  return originalOpen(path, flags, ...rest);
};
syncBuiltinESMExports();
const { commitPreparedImageFile } = await import(pathToFileURL(process.env.IOS_TEST_STORE));
const data = Buffer.from('verified attachment publication bytes');
const digest = createHash('sha256').update(data).digest('hex');
const ref = { attachmentId: 'sha256:' + digest, bytes: data.length, mediaType: 'image/png', width: 1, height: 1 };
const root = join(home, 'attachments', 'v1');
const commit = () => commitPreparedImageFile(root, { data, ref });
const permissionFailure = error => error.code === 'ATTACHMENT_WRITE_FAILED' && error.cause?.code === 'EACCES';
if (scenario === 'retry') await assert.rejects(commit(), permissionFailure);
if (['custom', 'mismatched', 'noncanonical'].includes(scenario)) {
  await assert.rejects(commit(), permissionFailure);
  assert.ok(opened.some(path => !(path === owner || path.startsWith(owner + '/'))));
} else {
  assert.deepEqual(await commit(), ref);
  assert.deepEqual(await fs.readFile(join(root, 'objects', digest.slice(0, 2), digest)), data);
  assert.ok(opened.includes(owner), 'an existing home entry must still become durable');
  assert.ok(opened.every(path => path === owner || path.startsWith(owner + '/')));
  if (scenario === 'retry') assert.equal(opened.filter(path => path === owner).length, 2);
}
console.log(JSON.stringify({ scenario, pass: true, directories: opened.length }));
`;

test('attachment publication keeps only the canonical default home inside the iOS container', () => {
  assert.ok(process.env.IOS_GUEST_TEST_PREFIX, 'Set IOS_GUEST_TEST_PREFIX to the OHOS-patched engine prefix');
  const prefix = resolve(process.env.IOS_GUEST_TEST_PREFIX);
  const temporary = mkdtempSync(join(tmpdir(), 'ios-attachment-home-'));
  try {
    symlinkSync(join(prefix, 'node_modules'), join(temporary, 'node_modules'), 'dir');
    const store = join(temporary, 'store.mjs');
    const generation = spawnSync('python3', ['-I', '-B', '-c', `
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('ios', sys.argv[1])
ios = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ios)
pathlib.Path(sys.argv[3]).write_bytes(ios.attachments_for_ios(pathlib.Path(sys.argv[2]).read_bytes()))
`, join(repo, 'tooling/ios/specialize-runtime.py'),
    join(prefix, 'node_modules/@deepseek-ai/dsh-attachment-local/lib/index.js'), store], { encoding: 'utf8' });
    assert.equal(generation.status, 0, generation.stderr);
    for (const scenario of ['new', 'existing', 'retry', 'custom', 'mismatched', 'noncanonical']) {
      const owner = join(temporary, scenario);
      const env = { ...process.env, NODE_OPTIONS: '', IOS_TEST_HOME: owner, IOS_TEST_SCENARIO: scenario,
        IOS_TEST_STORE: store, HOME: scenario === 'noncanonical' ? owner + '/.' : owner,
        DSH_HOME: join(owner, scenario === 'mismatched' ? 'elsewhere' : scenario === 'custom' ? 'custom' : '.dsh') };
      delete env.NODE_TEST_CONTEXT;
      const result = spawnSync(process.execPath, ['--jitless', '--input-type=module', '--eval', probe],
        { encoding: 'utf8', timeout: 15000, env });
      assert.equal(result.status, 0, scenario + '\n' + result.stdout + result.stderr);
      assert.equal(JSON.parse(result.stdout).pass, true);
    }
  } finally { rmSync(temporary, { recursive: true, force: true }); }
});
