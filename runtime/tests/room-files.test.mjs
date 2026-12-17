// What a person says in a room along with pictures and files: how each kind of member gets them,
// the limits, another host's copy of the record, and what goes away with a room.
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { mkdir, mkdtemp, readdir, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { Peers } from '../agent-host/lib/agents/peers.js';
import { FILE_LIMITS, fileName } from '../agent-host/lib/agents/room-files.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { mountDshPeer } from '../bridge/dsh-go-bridge/lib/agents/dsh-peer.js';
import { idOf, stage, tick } from './fixtures/room-stage.mjs';

// A valid 2 x 3 PNG, as agent-host-images.test.mjs has it.
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==', 'base64');
const wire = (name, mediaType, bytes) => ({ name, mediaType, data: Buffer.from(bytes).toString('base64') });
const picture = () => wire('pic.png', 'image/png', PNG);
const notes = () => wire('notes.txt', 'text/plain', 'remember the milk');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

/** A room on a host whose agents only pass: `ids` are the members. */
async function room(t, ids = ['a', 'b'], dataRoot) {
  const s = await stage(t, ids, async () => 'PASS', dataRoot);
  const id = await s.rooms.open({ agents: ids, cwd: '/work', text: 'go' });
  await s.settle();
  return { ...s, id, filesDir: join(s.dataRoot, 'rooms', id, 'files') };
}
/** The session of one member: keys are numbered over the whole host. */
const of = (s, agent) => [...s.sessions].find(([key]) => key.startsWith(`${agent}/`))?.[1];
const sent = s => s.room(s.id).all().filter(record => record.files);

test('a picture and a file go to everybody: the words say where they are, the picture also comes as an image', async t => {
  const s = await room(t);
  await s.rooms.say({ room: s.id, text: 'look at these', files: [picture(), notes()] });
  await s.settle();
  const [record] = sent(s);
  assert.deepEqual(record.files.map(({ name, mediaType, size, width, height, host }) => [name, mediaType, size, width, height, host]),
    [['pic.png', 'image/png', PNG.length, 2, 3, s.rooms.self], ['notes.txt', 'text/plain', 17, undefined, undefined, s.rooms.self]]);
  assert.equal(record.say, 'look at these');
  assert.doesNotMatch(JSON.stringify(record), /bytes|data/, 'the record describes, it does not carry');
  const [pic, text] = record.files;
  // The folder is the host's own, not the room's working folder, and the files are as they were sent.
  assert.deepEqual(await readdir(s.filesDir), [`${pic.id}-pic.png`, `${text.id}-notes.txt`].sort());
  assert.deepEqual(await readFile(join(s.filesDir, `${pic.id}-pic.png`)), PNG);
  for (const agent of ['a', 'b']) {
    const session = of(s, agent), heard = session.heard.at(-1);
    assert.match(heard, /The person says to everybody in room\/\w+:\n\nlook at these\n\nFiles that came with it:/);
    assert.match(heard, new RegExp(`- pic\\.png \\(image/png, ${PNG.length} bytes\\): .*${pic.id}-pic\\.png`));
    assert.match(heard, new RegExp(`- notes\\.txt \\(text/plain, 17 bytes\\): .*${text.id}-notes\\.txt`));
    assert.match(heard, /Pictures are also attached as images/);
    assert.deepEqual(session.pictures.at(-1).map(({ name, mediaType, bytes }) => [name, mediaType, Buffer.compare(bytes, PNG)]), [['pic.png', 'image/png', 0]], 'only the picture is an image');
  }
  assert.deepEqual(s.said(s.id).at(-1), 'you: look at these');
});

test('words to one member go to it alone, with their files', async t => {
  const s = await room(t);
  const turns = () => [of(s, 'a').turns, of(s, 'b')?.turns ?? 0];
  const before = turns();
  await s.rooms.say({ room: s.id, to: 'b', text: 'only you', files: [notes()] });
  await s.settle();
  assert.deepEqual(turns(), [before[0], before[1] + 1]);
  assert.match(of(s, 'b').heard.at(-1), /The person says to you in room[^]*Files that came with it:\n- notes\.txt/);
  assert.doesNotMatch(of(s, 'b').heard.at(-1), /Pictures are also attached/, 'no picture, no image');
  assert.deepEqual(of(s, 'b').pictures.at(-1), []);
  assert.deepEqual(sent(s)[0].to, ['b']);
});

test('words without files are as before', async t => {
  const s = await room(t);
  await s.rooms.say({ room: s.id, text: 'plain' });
  await s.settle();
  assert.doesNotMatch(s.sessions.get('a/1').heard.at(-1), /Files that came/);
  assert.equal(sent(s).length, 0);
  assert.equal(existsSync(s.filesDir), false);
});

test('names are made safe, and what is too many, too big or not what it says is refused whole', async t => {
  assert.deepEqual(['../../etc/passwd', 'C:\\Users\\me\\.secret.txt', '.hidden.txt', '', '  ', 'we<ir>d:na"me?.txt', 'a\u0000b.txt'].map(fileName),
    ['passwd', 'secret.txt', 'hidden.txt', 'file', 'file', 'weirdname.txt', 'ab.txt']);
  const long = fileName(`${'x'.repeat(300)}.pdf`);
  assert.equal(long.length, 100);
  assert(long.endsWith('.pdf'));

  const s = await room(t);
  const code = async (files, code) => assert.rejects(s.rooms.say({ room: s.id, text: 'x', files }), { code });
  await code(Array.from({ length: FILE_LIMITS.maxFiles + 1 }, notes), 'file-limit');
  await code([wire('big.bin', 'application/octet-stream', Buffer.alloc(FILE_LIMITS.maxFileBytes + 1, 1))], 'too-large');
  await code(Array.from({ length: 3 }, (_, n) => wire(`part${n}.bin`, 'application/octet-stream', Buffer.alloc(1024 * 1024, n + 1))), 'too-large');
  await code([wire('pic.jpg', 'image/jpeg', PNG)], 'bad-request');
  await code([wire('pic.png', 'image/png', 'not a picture at all, nothing like one')], 'bad-image');
  await code([{ name: 'a.txt', mediaType: 'text/plain', data: 'not base64!' }], 'bad-request');
  await code([wire('a.txt', 'nonsense', 'x')], 'bad-request');
  await code([{ name: 'a.txt', mediaType: 'text/plain' }], 'bad-request');
  await code({}, 'bad-request');
  assert.equal(sent(s).length, 0);
  assert.equal(existsSync(s.filesDir), false, 'nothing was written');
  // The exact limits are fine, and so is a picture type the agents cannot see: it is only a file.
  await s.rooms.say({ room: s.id, text: 'ok', files: [wire('edge.bin', 'application/octet-stream', Buffer.alloc(FILE_LIMITS.maxFileBytes, 1)), wire('logo.svg', 'image/svg+xml', '<svg/>')] });
  assert.deepEqual(sent(s)[0].files.map(({ name, width }) => [name, width]), [['edge.bin', undefined], ['logo.svg', undefined]]);

  await s.rooms.say({ room: s.id, text: 'names', files: [wire('../../x/.evil<>.txt', 'text/plain', 'x')] });
  assert.equal(sent(s)[1].files[0].name, 'evil.txt');
  const [one] = await readdir(s.filesDir).then(names => names.filter(name => name.endsWith('evil.txt')));
  assert(one, 'it is in the room folder');
});

test('what the host can take is told in its hive entry', async t => {
  const s = await room(t);
  for (let n = 0; n < 50 && ![...s.node.feed('hive').entries.values()].some(([, body]) => body.here); n++) await sleep(20);
  const here = [...s.node.feed('hive').entries.values()].map(([, body]) => body.here).filter(Boolean).at(-1);
  assert.deepEqual(here.files, { maxFiles: 6, maxFileBytes: 2 * 1024 * 1024, maxMessageBytes: 2.5 * 1024 * 1024 });
});

test('the bytes of a file are read back from the host that has them, and from no other', async t => {
  const s = await room(t);
  await s.rooms.say({ room: s.id, text: 'here', files: [picture()] });
  const [file] = sent(s)[0].files;
  const back = await s.rooms.file({ room: s.id, id: file.id });
  assert.deepEqual([back.name, back.mediaType, back.size], ['pic.png', 'image/png', PNG.length]);
  assert.deepEqual(Buffer.from(back.data, 'base64'), PNG);
  await assert.rejects(s.rooms.file({ room: s.id, id: 'fnope' }), { code: 'not-found' });
  await assert.rejects(s.rooms.file({ room: 'nope', id: file.id }), /no room/);
  // A record of another host, or an old record without files, names nothing that is here.
  await rm(join(s.filesDir, `${file.id}-pic.png`));
  await assert.rejects(s.rooms.file({ room: s.id, id: file.id }), { code: 'not-found' });
});

test('a second host holds the record, not the bytes: its members are told so and nothing breaks', async t => {
  const phone = new Node('phone');
  const join2 = (a, b) => {
    let up = true;
    const over = other => frame => { const text = JSON.stringify(frame); setImmediate(() => up && other().receive(JSON.parse(text))); };
    const here = a.link(b.id, over(() => there)), there = b.link(a.id, over(() => here));
    return () => { up = false; here.down(); there.down(); };
  };
  const [home, desk] = await Promise.all([stage(t, ['claude'], async () => 'PASS', undefined, 'n-home'), stage(t, ['codex'], async () => 'PASS', undefined, 'n-desk')]);
  join2(phone, home.node); join2(phone, desk.node);
  for (let n = 0; n < 400 && !(home.rooms.others.agents().length && desk.rooms.others.agents().length); n++) await sleep(5);
  // Between two hosts a step may be a file read or a timer away, not only a tick.
  const settle = async () => {
    for (let quiet = 0; quiet < 80;) {
      await tick(); quiet = home.running() || desk.running() ? 0 : quiet + 1;
      if (quiet === 80) { await sleep(40); if (home.running() || desk.running()) quiet = 0; }
    }
  };
  const id = await home.rooms.open({ agents: ['claude', home.rooms.others.agents()[0].id], cwd: '/work', text: 'go' });
  await settle();
  await home.rooms.say({ room: id, text: 'both of you', files: [picture(), notes()] });
  await settle();

  const [there] = desk.room(id).all().filter(record => record.files), [mine] = home.room(id).all().filter(record => record.files);
  assert.deepEqual(there.files, mine.files, 'the same record on both');
  assert(there.files.every(file => file.host === home.rooms.self && file.host !== desk.rooms.self));
  const claude = of(home, 'claude'), codex = of(desk, 'codex');
  assert.match(claude.heard.at(-1), /pic\.png \(image\/png, \d+ bytes\): .*rooms/);
  assert.equal(claude.pictures.at(-1).length, 1);
  assert.match(codex.heard.at(-1), /- pic\.png \(image\/png, \d+ bytes\): not on this device\n- notes\.txt \(text\/plain, 17 bytes\): not on this device/);
  assert.doesNotMatch(codex.heard.at(-1), /Pictures are also attached/);
  assert.deepEqual(codex.pictures.at(-1), []);
  assert.equal(existsSync(join(desk.dataRoot, 'rooms')), false, 'nothing was copied over');
  await assert.rejects(desk.rooms.file({ room: id, id: there.files[0].id }), { code: 'not-found' });
  assert.equal((await home.rooms.file({ room: id, id: there.files[0].id })).size, PNG.length);
});

test('a room that is forgotten takes its files; one that is kept keeps them', async t => {
  const root = await mkdtemp(join(tmpdir(), 'room-files-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const first = await room(t, ['a'], root);
  const other = await first.rooms.open({ agents: ['a'], cwd: '/work', text: 'second' });
  await first.settle();
  await first.rooms.say({ room: first.id, text: 'old', files: [notes()] });
  await first.rooms.say({ room: other, text: 'new', files: [notes()] });
  const [kept] = first.room(other).all().filter(record => record.files)[0].files;
  await first.rooms.dispose();
  // Thirty-one days of silence in the first room, and a folder of a room nobody knows.
  const log = join(root, 'hive', 'rooms.jsonl');
  const rows = (await readFile(log, 'utf8')).split('\n').filter(Boolean).map(line => JSON.parse(line));
  await writeFile(log, rows.map(row => JSON.stringify(row.room === first.id && row.record ? { ...row, record: { ...row.record, time: Date.now() - 31 * 24 * 3600_000 } } : row)).join('\n') + '\n');
  await mkdir(join(root, 'rooms', 'stray', 'files'), { recursive: true });

  const again = await stage(t, ['a'], async () => 'PASS', root, 'host2');
  assert.deepEqual(await readdir(join(root, 'rooms')), [other]);
  assert.equal((await again.rooms.file({ room: other, id: kept.id })).size, 17, 'what a restart kept can still be read');
  await assert.rejects(again.rooms.file({ room: first.id, id: 'x' }), /no room/);
});

test('commands: room-say passes files on, room-file reads one back; a host that ignores files is told by its hive entry', async () => {
  const calls = [];
  const commands = createAgentCommands({ rooms: {
    say: async args => { calls.push(['say', args]); },
    file: async args => { calls.push(['file', args]); return { name: 'a', mediaType: 'x/y', size: 1, data: 'AA==' }; },
  } });
  await commands['room-say']({ room: 'r1', text: 'hi' });
  await commands['room-say']({ room: 'r1', text: 'hi', files: [notes()] });
  await assert.rejects(commands['room-say']({ room: 'r1', text: ' ', files: [notes()] }), { code: 'bad-request' });
  assert.deepEqual(calls.map(([, args]) => 'files' in args), [false, true]);
  assert.equal((await commands['room-file']({ id: 7, room: 'r1', file: 'f1' })).size, 1);
  await assert.rejects(commands['room-file']({ room: 'r1' }), { code: 'bad-request' });
});

// ── members of each kind ────────────────────────────────────────────────────

/** A host whose backends keep what they are given; only `claude` takes pictures. */
function hubWith(t) {
  const inputs = [], limits = { mediaTypes: ['image/png', 'image/jpeg'], maxImageBytes: 5 * 1024 * 1024, maxImagesPerMessage: 1, maxMessageImageBytes: 20 * 1024 * 1024, maxImageDimension: 8000, maxImagePixels: 64_000_000 };
  let next = 0;
  const backend = (id, label, sees) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      return {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: { native: {}, ...(sees ? { images: { limits } } : {}) },
        history: async () => [], subscribe: () => () => {},
        submit: async input => { inputs.push([id, input]); return { accepted: true }; }, cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
    },
  });
  const module = { claudeBackend: backend('claude', 'Claude Code', true), codexBackend: backend('codex', 'Codex', false), ACP_PRESETS: [], createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label, false), useClaudeSdkModule() {}, closeAllCodexHubs() {} };
  const dataRoot = mkdtempSync(join(tmpdir(), 'room-files-hub-'));
  const hub = new AgentHub({ dataRoot, load: async () => module, peers: [] });
  t.after(async () => { await hub.dispose().catch(() => {}); rmSync(dataRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); });
  return { hub, inputs, dataRoot };
}
test('external agents on the host: one that takes images gets the picture as an image, the others only paths', async t => {
  const { hub, inputs, dataRoot } = hubWith(t), rooms = hub.peers.rooms;
  const id = await rooms.open({ agents: ['codex', 'claude', 'acp:dsh'], cwd: dataRoot, text: 'go' });
  for (let n = 0; n < 100 && inputs.length < 1; n++) await sleep(10);
  await rooms.say({ room: id, to: 'claude', text: 'see', files: [picture(), notes()] });
  await rooms.say({ room: id, to: 'dsh', text: 'see too', files: [picture()] });
  for (let n = 0; n < 200 && inputs.length < 3; n++) await sleep(10);
  const byAgent = Object.fromEntries(inputs.slice(1).map(([agent, input]) => [agent, input]));
  assert.match(byAgent.claude.text, /see\n\nFiles that came with it:\n- pic\.png[^]*rooms[\\/]\w+[\\/]files[\\/]f\w+-pic\.png[^]*- notes\.txt/);
  assert.equal(byAgent.claude.images.length, 1, 'only the picture');
  assert.deepEqual([byAgent.claude.images[0].mediaType, byAgent.claude.images[0].width, byAgent.claude.images[0].height], ['image/png', 2, 3]);
  assert.deepEqual(await byAgent.claude.images[0].read(), PNG);
  assert.match(byAgent['acp:dsh'].text, /see too[^]*- pic\.png[^]*files[\\/]f\w+-pic\.png/);
  assert.equal(byAgent['acp:dsh'].images, undefined, 'an agent that cannot see gets no image input');
  // The path in the words is a real file the agent can open.
  const path = /: (.*pic\.png)$/m.exec(byAgent['acp:dsh'].text)[1];
  assert.deepEqual(await readFile(path), PNG);
});

test('an agent that takes only one picture still gets the rest as files', async t => {
  const { hub, inputs, dataRoot } = hubWith(t), rooms = hub.peers.rooms;
  const id = await rooms.open({ agents: ['codex', 'claude'], cwd: dataRoot, text: 'go' });
  for (let n = 0; n < 100 && inputs.length < 1; n++) await sleep(10);
  await rooms.say({ room: id, to: 'claude', text: 'two', files: [picture(), wire('two.png', 'image/png', PNG)] });
  for (let n = 0; n < 200 && inputs.length < 2; n++) await sleep(10);
  const [, input] = inputs.at(-1);
  assert.equal(input.images.length, 1, 'the limit of the backend is one per message');
  assert.match(input.text, /- pic\.png[^]*- two\.png/);
});

test('DSH on a phone: pictures go as image parts, and as words only when the model refuses them', async () => {
  const prompts = []; let refuse = false;
  const controller = { prompt: async (request) => { prompts.push(request.content); if (refuse && request.content.some(part => part.type === 'image')) throw new Error('this model takes no images'); }, cancel() {} };
  const ctx = { on() {}, get: name => (name === 'sessionController' ? controller : { get: () => undefined, list: () => [] }) };
  const { driver } = mountDshPeer(ctx, { getPeers: () => undefined, wanted: () => true });
  const pictures = [{ name: 'pic.png', mediaType: 'image/png', bytes: PNG }];
  assert.deepEqual(await driver.deliver('dsh/s1', 'r1', 'plain'), { accepted: true });
  assert.deepEqual(await driver.deliver('dsh/s1', 'r2', 'with', pictures), { accepted: true });
  assert.deepEqual(prompts[0], [{ type: 'text', text: 'plain' }]);
  assert.deepEqual(prompts[1], [{ type: 'text', text: 'with' }, { type: 'image', mediaType: 'image/png', data: PNG.toString('base64'), name: 'pic.png' }]);
  refuse = true;
  assert.deepEqual(await driver.deliver('dsh/s1', 'r3', 'again', pictures), { accepted: true });
  assert.deepEqual(prompts.slice(2), [[{ type: 'text', text: 'again' }, prompts[2][1]], [{ type: 'text', text: 'again' }]]);
});

// ── what a finished task made ───────────────────────────────────────────────

test('a finished task lists the files it made: those that are there, and room-made reads only those', async t => {
  const base = mkdtempSync(join(tmpdir(), 'room-made-')), work = join(base, 'work'), outside = join(base, 'elsewhere');
  t.after(() => rmSync(base, { recursive: true, force: true }));
  await mkdir(join(work, 'out'), { recursive: true });
  await mkdir(outside);
  await writeFile(join(work, 'out', 'report.md'), '# done');
  await writeFile(join(outside, 'notes.txt'), 'elsewhere');
  await writeFile(join(work, 'secret.txt'), 'not listed');
  await writeFile(join(work, 'big.bin'), Buffer.alloc(FILE_LIMITS.maxFileBytes + 1));
  let reply;
  const s = await stage(t, ['a'], async ({ text, call }) => {
    if (!/opened a room/.test(text)) return 'PASS';
    const id = idOf(await call('work', { add: [{ title: 'write it' }] }), 'write it');
    await call('work', { take: id });
    reply = await call('work', { done: 'written', made: ['out/report.md', 'gone.md', join(outside, 'notes.txt'), './out/../out/report.md', 'big.bin', 'out'] });
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a'], cwd: work, text: 'write' });
  await s.settle();
  const [task] = s.room(id).board().values(), host = s.rooms.self;
  assert.equal(task.state, 'done');
  assert.deepEqual(task.made, [
    { path: 'out/report.md', size: 6, host },
    { path: join(outside, 'notes.txt'), size: 9, host },
    { path: 'big.bin', size: FILE_LIMITS.maxFileBytes + 1, host },
  ]);
  assert.match(reply, /t\w+ is done\./);
  assert.match(reply, /Not found, so not listed: gone\.md, out\./);
  assert.doesNotMatch(JSON.stringify(task.made), /"data"|# done/, 'the record carries no bytes');

  const commands = createAgentCommands({ rooms: s.rooms }), ask = path => commands['room-made']({ room: id, task: task.id, path });
  const report = await ask('out/report.md');
  assert.deepEqual([report.name, report.mediaType, report.size, Buffer.from(report.data, 'base64').toString()], ['report.md', 'text/markdown', 6, '# done']);
  const elsewhere = await ask(join(outside, 'notes.txt'));
  assert.deepEqual([elsewhere.mediaType, Buffer.from(elsewhere.data, 'base64').toString()], ['text/plain', 'elsewhere']);
  for (const path of ['secret.txt', '../work/secret.txt', 'big.bin', 'gone.md', 'out']) await assert.rejects(ask(path), { code: 'not-found' }, path);
  await assert.rejects(commands['room-made']({ room: id, task: 'nope', path: 'out/report.md' }), { code: 'not-found' });
  await assert.rejects(commands['room-made']({ room: id, task: task.id }), { code: 'bad-request' });
  await rm(join(work, 'out', 'report.md'));
  await assert.rejects(ask('out/report.md'), { code: 'not-found' }, 'a file that is gone');
});

test('a task finished without made has none', async t => {
  const s = await stage(t, ['a'], async ({ text, call }) => {
    if (/opened a room/.test(text)) { await call('work', { take: idOf(await call('work', { add: [{ title: 'x' }] }), 'x') }); await call('work', { done: 'ok', made: [] }); }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a'], cwd: tmpdir(), text: 'go' });
  await s.settle();
  assert.equal([...s.room(id).board().values()][0].made, undefined);
});
