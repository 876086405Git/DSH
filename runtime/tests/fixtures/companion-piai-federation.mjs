// Real Cordis/Loader/Llm/PiAiAdapter and locked SDK federation-cache fixture.
// The only simulated parts are local credential values and loopback HTTP replies.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, realpath, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = resolve(process.argv[2]);
const expectedExchanges = Number(process.argv[3]);
assert([1, 2].includes(expectedExchanges));
// The parent test spawns this with an isolated environment and no provider secrets.
assert.equal(Object.keys(process.env).some(key => /^ANTHROPIC_|^CLAUDE_/.test(key)), false);
const require = createRequire(join(prefix, 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const sha = text => createHash('sha256').update(text).digest('hex');
const sourcePaths = [
  'node_modules/@deepseek-ai/dsh-llm-pi-ai/lib/index.js',
  'node_modules/@earendil-works/pi-ai/dist/api/anthropic-messages.js',
  'node_modules/@earendil-works/pi-ai/dist/providers/anthropic.js',
  'node_modules/@anthropic-ai/sdk/client.mjs',
  'node_modules/@anthropic-ai/sdk/lib/credentials/token-cache.mjs',
];
const sourceHashes = Object.fromEntries(await Promise.all(sourcePaths.map(async path => [path, sha(await readFile(join(prefix, path)))])));
const versions = Object.fromEntries(await Promise.all([
  '@deepseek-ai/dsh-llm-pi-ai', '@earendil-works/pi-ai', '@anthropic-ai/sdk',
].map(async name => [name, JSON.parse(await readFile(join(prefix, 'node_modules', name, 'package.json'), 'utf8')).version])));
assert.equal(versions['@earendil-works/pi-ai'], '1.9.1');
assert.equal(versions['@anthropic-ai/sdk'], '0.129.0');
const dir = await mkdtemp(join(tmpdir(), 'piai-federation-probe-'));
const identityPath = join(dir, 'synthetic-identity-token.jwt');
// Syntactically JWT-shaped, unsigned test assertion; accepted only by our fixture.
const syntheticIdentity = 'eyJhbGciOiJub25lIn0.eyJzdWIiOiJsb29wYmFjay1maXh0dXJlIn0.synthetic';
await writeFile(identityPath, syntheticIdentity + '\n', { mode: 0o600 });
const model = 'synthetic-federation-model';
const frame = value => 'event: ' + value.type + '\ndata: ' + JSON.stringify(value) + '\n\n';
const wire = [
  { type: 'message_start', message: { id: 'loopback-message', type: 'message', role: 'assistant', model,
    content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 0 } } },
  { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
  { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: 'synthetic loopback success' } },
  { type: 'content_block_stop', index: 0 },
  { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { output_tokens: 2 } },
  { type: 'message_stop' },
].map(frame).join('');
const traffic = [], tokens = [], errors = [];
const server = createServer(async (req, res) => {
  try {
    const raw = Buffer.concat(await Array.fromAsync(req)).toString();
    const body = JSON.parse(raw);
    const path = new URL(req.url, 'http://127.0.0.1').pathname;
    if (path === '/v1/oauth/token') {
      assert.equal(body.grant_type, 'urn:ietf:params:oauth:grant-type:jwt-bearer');
      assert.equal(body.assertion, syntheticIdentity);
      assert.equal(body.federation_rule_id, 'synthetic-federation-rule');
      assert.equal(body.organization_id, 'synthetic-organization');
      assert.equal(body.service_account_id, 'synthetic-service-account');
      assert.equal(body.workspace_id, 'synthetic-workspace');
      const token = 'synthetic-access-token-' + (tokens.length + 1);
      tokens.push(token);
      traffic.push({ type: 'exchange', method: req.method, path, sequence: tokens.length });
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ access_token: token, token_type: 'Bearer', expires_in: 3600 }));
    } else if (path === '/v1/messages') {
      assert(tokens.some(token => req.headers.authorization === 'Bearer ' + token));
      assert.equal(req.headers['x-api-key'], undefined);
      assert.equal(body.model, model);
      assert.equal(body.stream, true);
      traffic.push({ type: 'message', method: req.method, path,
        tokenSequence: tokens.findIndex(token => req.headers.authorization === 'Bearer ' + token) + 1 });
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      res.end(wire);
    } else {
      throw new Error('Unexpected path ' + path);
    }
  } catch (error) {
    errors.push(error.message);
    res.writeHead(500, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { type: 'fixture_error', message: 'Fixture validation failed' } }));
  }
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = 'http://127.0.0.1:' + server.address().port;
const nativeFetch = globalThis.fetch;
let nonLoopbackAttempts = 0;
globalThis.fetch = (input, init) => {
  const url = new URL(input instanceof Request ? input.url : input);
  if (url.origin !== origin) { nonLoopbackAttempts++; throw new Error('Probe refuses nonfixture network'); }
  return nativeFetch(input, init);
};
const { Context } = await load('cordis');
const ctx = new Context();
const mount = async (name, config, exported = 'default') => {
  const fiber = ctx.plugin((await load(name))[exported], config);
  await fiber.await();
  return fiber;
};
let outcome;
try {
  await mount('dsh-llm', undefined, 'LlmRuntime');
  await mount('cordis-plugin-loader');
  await mount('dsh-credentials-local', { path: join(dir, 'credentials.yaml'), watch: false }, 'LocalCredentialProvider');
  const { credentialRef } = await load('dsh-credentials');
  for (const [key, value] of Object.entries({
    ANTHROPIC_FEDERATION_RULE_ID: 'synthetic-federation-rule',
    ANTHROPIC_ORGANIZATION_ID: 'synthetic-organization',
    ANTHROPIC_IDENTITY_TOKEN_FILE: identityPath,
    ANTHROPIC_SERVICE_ACCOUNT_ID: 'synthetic-service-account',
    ANTHROPIC_WORKSPACE_ID: 'synthetic-workspace',
  })) await ctx.credentials.set(credentialRef(key), value);
  ctx.loader.builtins['piai-federation-fixture'] = await load('dsh-llm-pi-ai');
  const id = await ctx.loader.create({ id: 'piai-federation', name: 'cordis:piai-federation-fixture', config: {
    providers: { anthropic: { api: 'anthropic-messages', baseURL: origin,
      models: [{ id: model, input: ['text'], contextWindow: 8192, maxTokens: 1024 }],
      streamIdleTimeoutMs: 5000, retryPolicy: { mode: 'normal', maxRetries: 0 } } },
  } });
  await ctx.loader.resolve(id).fiber.await();
  const replies = [];
  for (let index = 0; index < 2; index++) {
    const chunks = await Array.fromAsync(ctx.llm.stream({ provider: 'anthropic', model,
      messages: [{ role: 'user', content: [{ type: 'text', text: 'same account consecutive call' }] }],
      tools: [], maxTokens: 64 }));
    assert.equal(chunks.at(-1).reason.kind, 'stop');
    replies.push({ kinds: chunks.map(chunk => chunk.type), reason: chunks.at(-1).reason.kind });
  }
  assert.deepEqual(errors, []);
  assert.equal(nonLoopbackAttempts, 0);
  assert.equal(traffic.filter(event => event.type === 'message').length, 2);
  assert.equal(tokens.length, expectedExchanges);
  for (const path of sourcePaths) assert.equal(sha(await readFile(join(prefix, path))), sourceHashes[path], 'Source must not change during probe: ' + path);
  outcome = { status: 'PASS', measurement: 'real-host-federation-consecutive-two', prefix: await realpath(prefix),
    node: process.version, versions, expectedExchanges, observedExchanges: tokens.length,
    observedMessages: 2, nonLoopbackAttempts, traffic, replies, sourceHashes };
} finally {
  await ctx.fiber.dispose();
  globalThis.fetch = nativeFetch;
  server.closeAllConnections();
  await new Promise(done => server.close(done));
  await rm(dir, { recursive: true, force: true });
}
console.log(JSON.stringify(outcome, null, 2));
