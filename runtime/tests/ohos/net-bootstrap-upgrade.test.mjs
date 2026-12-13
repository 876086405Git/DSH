// A new locked engine must bootstrap through the real Undici API without a release-number gate.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { resolve } from 'node:path';

const execute = promisify(execFile);
const prefix = resolve(process.env.OHOS_TEST_DSH_PREFIX);
const bootstrap = new URL('../../ohos/net/bootstrap.mjs', import.meta.url).href;

test('jitless bootstrap supports the installed engine and both native and external fetch', async () => {
  const source = `
    import assert from 'node:assert/strict';
    import http from 'node:http';
    import { once } from 'node:events';
    import { createRequire } from 'node:module';
    import { join } from 'node:path';
    import { bootstrapDshNetwork } from ${JSON.stringify(bootstrap)};
    globalThis[Symbol.for('dsh.go.ohos.sim')] = true;
    assert.equal(typeof WebAssembly, 'undefined');
    const entry = join(process.env.OHOS_TEST_DSH_PREFIX, 'node_modules/@deepseek-ai/dsh/lib/bin.js');
    const network = bootstrapDshNetwork(entry);
    const undici = createRequire(entry)('undici');
    const server = http.createServer((_request, response) => response.end('ready'));
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    try {
      const url = 'http://127.0.0.1:' + server.address().port;
      assert.equal(await (await fetch(url)).text(), 'ready');
      assert.equal(await (await undici.fetch(url)).text(), 'ready');
      assert.equal(bootstrapDshNetwork(entry), network);
      assert.equal(undici.getGlobalDispatcher(), network.dispatcher);
    } finally {
      await network.dispatcher.destroy();
      server.closeAllConnections();
      await new Promise(resolve => server.close(resolve));
    }
    console.log('PASS');
  `;
  const { stdout } = await execute(process.execPath, ['--jitless', '--input-type=module', '--eval', source], {
    env: { ...process.env, OHOS_TEST_DSH_PREFIX: prefix, NODE_USE_ENV_PROXY: '0', NODE_OPTIONS: '' },
    timeout: 15000,
  });
  assert.equal(stdout.trim(), 'PASS');
});
