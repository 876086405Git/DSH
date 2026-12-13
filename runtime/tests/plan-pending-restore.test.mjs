// Successful queued choices survive JSONL resume; cancelled choices never revive.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, begin, end, modes, boundary } from './fixtures/plan-runtime.mjs';

for (const active of [false, true]) test(`successful queued ${!active} restores through JSONL and applies once`, async t => {
  const f = await fixture(t);
  const first = await f.open(); begin(first, active);
  const command = await first.command(active ? '/plan off' : '/plan');
  assert.equal(command.result.kind, 'success');
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active, pending: !active });
  end(first); await first.flush(); await first.close();
  const second = await f.open(true);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active, pending: !active });
  assert.equal(second.ctx.planMode.selectedActive(second.agent.session), !active);
  const count = modes(second).length;
  await boundary(second, { aborted: true });
  await boundary(second, { rejected: true });
  assert.equal(modes(second).length, count);
  await boundary(second);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: !active });
  assert.equal(modes(second).length, count + 1);
  await boundary(second);
  assert.equal(modes(second).length, count + 1);
  await second.flush(); await second.close();
  const third = await f.open(true);
  assert.deepEqual(third.ctx.planMode.get(third.agent), { active: !active });
});

for (const kind of ['running', 'error']) test(`${kind} command is not a successful selection on resume`, async t => {
  const f = await fixture(t); const first = await f.open(); begin(first, false);
  first.agent.session.append('command/run', { commandId: 'historical-plan', name: 'plan', args: '', source: { kind: 'user' } });
  if (kind === 'error') first.agent.session.append('command/done', { commandId: 'historical-plan', kind: 'error', text: 'Command did not succeed.' });
  end(first); await first.flush(); await first.close();
  const second = await f.open(true);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: false });
  assert.equal(second.ctx.planMode.selectedActive(second.agent.session), false);
  const count = modes(second).length;
  await boundary(second);
  assert.equal(modes(second).length, count);
});

test('idle opposite selection clears the persisted wanted before another reopen', async t => {
  const f = await fixture(t); const first = await f.open(); begin(first, false);
  await first.command('/plan'); end(first); await first.flush(); await first.close();
  const second = await f.open(true);
  assert.equal(second.ctx.planMode.set(second.agent, false), 'cancelled');
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: false });
  await second.flush(); await second.close();
  const third = await f.open(true);
  assert.deepEqual(third.ctx.planMode.get(third.agent), { active: false });
});

test('new in-memory selection wins and clears older durable wanted at the boundary', async t => {
  const f = await fixture(t); const first = await f.open(); begin(first, false);
  await first.command('/plan'); end(first); await first.flush(); await first.close();
  const second = await f.open(true);
  second.agent.session.append('turn/start', { turn: 2 });
  assert.equal(second.ctx.planMode.set(second.agent, false), 'cancelled');
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: false, pending: false });
  assert.equal(second.ctx.planMode.selectedActive(second.agent.session), false);
  await boundary(second);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: false });
  second.agent.session.append('turn/end', { turn: 2, reason: { kind: 'aborted' } });
  await second.flush(); await second.close();
  const third = await f.open(true);
  assert.deepEqual(third.ctx.planMode.get(third.agent), { active: false });
});

test('sequential on/off choices and no pending keep the same-instance boundary behavior', async t => {
  const f = await fixture(t); const first = await f.open(); begin(first, false);
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active: false });
  await first.command('/plan'); await first.command('/plan off');
  assert.equal(first.ctx.planMode.selectedActive(first.agent.session), false);
  await boundary(first);
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active: false });
  await first.command('/plan'); await boundary(first);
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active: true });
  end(first);
});

for (const active of [false, true]) test(`restored queued ${!active} reaches policy, status and offered tool before commit`, async t => {
  const f = await fixture(t);
  const first = await f.open(); begin(first, active);
  await first.command(active ? '/plan off' : '/plan');
  end(first); await first.flush(); await first.close();
  const second = await f.open(true);
  const count = modes(second).length;
  const assembly = await second.prompt();
  assert.match(assembly.sections.find(section => section.name === 'plan:policy')?.text ?? '', /Plan fixture guidance/);
  assert.equal(assembly.sections.find(section => section.name === 'plan:status')?.text,
    active ? 'Plan mode is inactive. The plan-mode instructions no longer apply.'
      : 'Plan mode is active. Follow the plan-mode instructions.');
  assert.ok(assembly.tools.some(tool => tool.name === 'exit_plan_mode'));
  assert.equal(modes(second).length, count, 'proposed prompt assembly does not commit a selection');
});
