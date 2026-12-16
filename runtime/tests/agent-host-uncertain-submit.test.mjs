// A negative receipt without dropped:true does not prove the backend never ran.
// Codex can return this shape after losing a turn/start response.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands as hostCommands, runAgentCommand as hostRun } from '../agent-host/lib/agents/commands.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/dsh-go-bridge/lib/agents/commands.js';

const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==';
const limits = {
  mediaTypes: ['image/png'], maxImageBytes: 1024, maxImagesPerMessage: 1,
  maxMessageImageBytes: 1024, maxImageDimension: 10, maxImagePixels: 100,
};

for (const [name, Hub, commands, run] of [
  ['host', HostHub, hostCommands, hostRun], ['bridge', BridgeHub, bridgeCommands, bridgeRun],
]) {
  test(`${name}: an unconfirmed negative reply keeps delivery unknown and preserves staged input`, async t => {
    const root = mkdtempSync(join(tmpdir(), 'agent-uncertain-submit-'));
    let calls = 0, image;
    const session = {
      ref: { backendId: 'codex', sessionId: 'saved' }, cwd: root, status: 'idle',
      capabilities: { images: { limits } }, history: async () => [], subscribe: () => () => {},
      async submit(input) {
        calls += 1;
        image = input.images[0];
        return { accepted: false, reason: 'turn/start response was lost' };
      },
      async dispose() { session.status = 'disposed'; },
    };
    const hub = new Hub({ dataRoot: root, load: async () => ({
      claudeBackend: { id: 'claude' },
      codexBackend: { id: 'codex', open: async () => session }, ACP_PRESETS: [],
    }) });
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
    const key = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 'saved', cwd: root } });
    const ops = commands(hub);
    const input = { text: 'look', clientMessageId: 'uncertain', images: [{ mediaType: 'image/png', base64: PNG }] };
    const first = await run(ops, { op: 'submit', key, input });
    const second = await run(ops, { op: 'submit', key, input });
    const attachment = hub.attach(key, () => {});
    attachment.detach();
    const receipt = await run(ops, { op: 'submission', key, clientMessageId: input.clientMessageId });
    const bytes = await image.read().then(value => Buffer.from(value).toString('base64'), error => error.code);
    assert.deepEqual({
      firstError: first.error?.code, secondError: second.error?.code,
      state: receipt.result.state, replayState: attachment.submissions[0].state,
      events: attachment.events.filter(event => event.type === 'input.delivery').map(event => event.state),
      calls, bytes,
    }, {
      firstError: 'submission-unknown', secondError: 'submission-unknown',
      state: 'unknown', replayState: 'unknown', events: ['received', 'unknown'],
      calls: 1, bytes: PNG,
    });
    await hub.close(key);
    await assert.rejects(image.read(), { code: 'ENOENT' });
  });
}
