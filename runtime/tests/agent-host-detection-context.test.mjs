import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'agent-detection-'));
  const contexts = [];
  const codexBackend = {
    id: 'codex', descriptor: { label: 'Codex' },
    async detect(host) {
      contexts.push([host.cwd, host.locale()]);
      return { installed: true, hint: `${host.cwd}|${host.locale()}` };
    },
  };
  const claudeBackend = { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: true }) };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({ claudeBackend, codexBackend, ACP_PRESETS: [] }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const detect = async options => (await hub.list(options)).find(row => row.id === 'codex');
  return { detect, contexts };
}

test('detection in another directory does not reuse the previous directory result', async t => {
  const { detect, contexts } = fixture(t);
  assert.equal((await detect({ cwd: '/first', locale: 'zh' })).hint, '/first|zh');
  assert.equal((await detect({ cwd: '/second', locale: 'zh' })).hint, '/second|zh');
  assert.deepEqual(contexts, [['/first', 'zh'], ['/second', 'zh']]);
});

test('a language change refreshes backend-authored detection text', async t => {
  const { detect, contexts } = fixture(t);
  assert.equal((await detect({ cwd: '/work', locale: 'zh' })).hint, '/work|zh');
  assert.equal((await detect({ cwd: '/work', locale: 'en' })).hint, '/work|en');
  assert.deepEqual(contexts, [['/work', 'zh'], ['/work', 'en']]);
});

test('the same effective host context retains the detection cache', async t => {
  const { detect, contexts } = fixture(t);
  await detect({ cwd: '/work' });
  await detect({ cwd: '/work', locale: 'zh' });
  await detect({ cwd: '/work', locale: 'unsupported' });
  assert.deepEqual(contexts, [['/work', 'zh']]);
  await detect({ cwd: '/work', locale: 'zh', refresh: true });
  assert.deepEqual(contexts, [['/work', 'zh'], ['/work', 'zh']]);
});
