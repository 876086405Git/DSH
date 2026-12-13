// Persist an actual failed driver boundary, then exit without graceful Agent
// disposal (which intentionally cancels inbox on 0.3). The parent resumes the
// same JSONL in a fresh Host. This is an abrupt process exit, not a power loss.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { createFixture } from './companion-recall-engine.mjs';
import { createCompanionScreenLines } from '../../bridge/dsh-go-bridge/lib/companion/screen-lines.js';

const f = await createFixture({ home: process.argv[2], keepHome: true, withRecall: false });
await f.ctx.plugin(await f.engine.load('dsh-session-persistence-jsonl'), {
  root: join(f.home, 'sessions'), compression: 'none', listConcurrency: 1,
}).await();
const { agent } = await f.createAgent('SCREEN_INPUT_RECOVERY');
const screen = createCompanionScreenLines({ ctx: f.ctx });
const reached = Promise.withResolvers(), release = Promise.withResolvers();
const append = agent.session.append;
let failRestore = false;
f.ctx.systemPrompt.assemble = async () => {
  reached.resolve(); await release.promise;
  throw Error('controlled screen test preparation failure');
};
agent.session.append = function(type, data, ...rest) {
  if (failRestore && type === 'agent/inbox/spliced' && data.inserted.length > 0)
    throw Error('controlled screen test input restore failure');
  return append.call(this, type, data, ...rest);
};
const input = f.input('这条真实输入必须留待恢复');
agent.followup(input);
await reached.promise;
const pending = { sessionId: agent.id, id: `screen:${agent.id}:${randomUUID()}`, text: '尚未写入的台词',
  saidAtUtc: Date.UTC(2026, 11, 1, 10), source: { provider: 'screen-provider', model: 'screen-model' } };
assert.equal((await screen.append(pending)).status, 'queued');
failRestore = true; release.resolve(); await agent.whenIdle();
const state = agent.session.readonlyView().getState('inbox');
assert(state); assert.equal(state.meta.error, false);
const claimed = [...state.value.claim.pending, ...state.value.claim.interrupted].map(message => message.id);
assert.deepEqual(claimed, [input.id]);
const events = await agent.session.readEvents();
assert.equal(events.filter(event => event.type === 'assistant/message').length, 0);
assert.equal(events.filter(event => event.type === 'turn/start').length, 1);
assert.equal(events.filter(event => event.type === 'user/message').length, 0);
assert.equal(f.requests.length, 0);
assert.equal(await f.ctx.sessions.flush(agent.session), true);
process.stdout.write(JSON.stringify({ sessionId: agent.id, inputId: input.id, claimed,
  screenEvents: 0, requests: f.requests.length }) + '\n', () => process.exit(0));
