import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { mkdtemp, mkdir, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { generateMedia } from '../src/media-engine.js';
import { CATALOG, HARD_LIMITS } from '../src/config.js';
import { createHttpTransport } from '../src/http.js';

const enabled = Boolean(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aZ6sAAAAASUVORK5CYII=', 'base64');

async function filesBelow(directory) {
  const files = [];
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const path = join(directory, entry.name);
    if (entry.isDirectory()) files.push(...await filesBelow(path));
    else files.push(path);
  }
  return files;
}

async function fixture(t, secret, id) {
  const { Context } = await load('cordis');
  const legacySession = (await load('dsh-session')).Session;
  const Session = legacySession ?? (await load('dsh-session-store')).Session;
  const ctx = new Context();
  const root = await mkdtemp(join(tmpdir(), 'media-index-identity-'));
  const workspace = join(root, 'workspace'), hostStateDir = join(root, 'state');
  await mkdir(workspace);
  if (!legacySession) await ctx.plugin((await load('dsh-session-data-persisted')).PersistedSessionDataService);
  // The marker goes through the host's public Session construction, not a forged record.
  const session = legacySession ? Session.create(id)
    : Session.fromData(await ctx.sessionData.create(id), { mode: 'create' });
  assert.equal(session.id, id);
  let creates = 0;
  const server = createServer((request, response) => {
    creates++;
    assert.equal(request.method, 'POST');
    assert.equal(request.url, '/v1/images/generations');
    assert.equal(request.headers.authorization, 'Bearer ' + secret);
    request.resume();
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ data: [{ b64_json: PNG.toString('base64') }] }));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const origin = 'http://127.0.0.1:' + server.address().port;
  const local = createHttpTransport({ allowLoopback: true });
  t.after(async () => {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    await ctx.fiber.dispose();
    await rm(root, { recursive: true, force: true });
  });
  const model = CATALOG.models.find(model => model.profile === 'openai-gpt-image');
  const request = { prompt: 'synthetic index identity', n: 1, refs: [], model,
    service: { id: 'fixture', provider: 'fixture', profile: model.profile, baseUrl: 'https://api.openai.com/v1' } };
  const context = { hostStateDir, sessionId: session.id,
    signal: new AbortController().signal, limits: { ...HARD_LIMITS },
    resolveCredential: async () => secret,
    authorizeWorkspace: async () => ({ cwd: workspace, workspaceRoot: workspace, mode: 'workspace-write' }),
    transport(url, options) {
      // Only a loopback fixture receives these synthetic bytes; no provider account is used.
      assert.equal(url, 'https://api.openai.com/v1/images/generations');
      return local(origin + '/v1/images/generations', options);
    },
  };
  return { request, context, workspace, hostStateDir, creates: () => creates };
}

for (const [label, secret] of [
  ['quote', 'MOCK_ONLY_KEY_"_QUOTE'],
  ['backslash', 'MOCK_ONLY_KEY_\\_SLASH'],
  ['ordinary', 'MOCK_ONLY_INDEX_KEY'],
]) {
  test(`private index identity preflight: ${label}`, { skip: !enabled, timeout: 10000 }, async t => {
    const rejected = label !== 'ordinary';
    const id = rejected ? 'session-' + secret : 'media-index-ordinary-session';
    const f = await fixture(t, secret, id);
    const outcome = await generateMedia(f.request, f.context).then(value => ({ value }), error => ({ error }));
    const paths = await filesBelow(f.hostStateDir);
    const indexPaths = paths.filter(path => path.endsWith('.json'));
    const indexes = await Promise.all(indexPaths.map(async path => JSON.parse(await readFile(path, 'utf8'))));
    t.diagnostic(JSON.stringify({ label, creates: f.creates(), indexes: indexes.length,
      status: outcome.value?.meta.status, error: outcome.error?.code,
      indexContainsMarker: indexes.some(index => index.sessionId.includes(secret)) }));
    if (rejected) {
      assert.equal(outcome.error?.code, 'credential');
      assert.equal(f.creates(), 0);
      assert.deepEqual(paths, []);
      assert.deepEqual(await filesBelow(f.workspace), []);
    } else {
      assert.equal(outcome.error, undefined);
      assert.equal(f.creates(), 1);
      assert.equal(indexes.length, 1);
      assert.equal(indexes[0].sessionId, id);
      assert.deepEqual(indexes[0].media, outcome.value.meta);
      assert.deepEqual(await readFile(outcome.value.meta.items[0].path), PNG);
      assert.equal(JSON.stringify(indexes).includes(secret), false);
    }
  });
}
