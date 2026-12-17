// Hosts whose agents do what a test says, for rooms and for talk between hosts.
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Node } from '../../agent-host/lib/hive/node.js';
import { RoomLog } from '../../agent-host/lib/hive/room.js';
import { Neighbours } from '../../agent-host/lib/agents/neighbours.js';
import { Peers } from '../../agent-host/lib/agents/peers.js';
import { Rooms } from '../../agent-host/lib/agents/rooms.js';

export const tick = () => new Promise(resolve => setImmediate(resolve));

/** A host whose agents do what `play(turn)` says. */
export async function stage(t, agents, play, dataRoot, id = 'host') {
  dataRoot ??= await mkdtemp(join(tmpdir(), 'dsh-go-rooms-'));
  const sessions = new Map(), forgotten = new Set(), node = new Node(id, { journal: { push() {}, flat: () => [] } }); let peers, opened = 0, running = 0;
  const run = async (key, id, text) => {
    const session = sessions.get(key);
    running += 1; session.busy = true; session.heard.push(text); session.turns += 1; session.stop = false;
    peers.started(key); if (id) peers.took(key, id);
    await tick();
    const call = async (tool, args) => { if (session.stop) throw Object.assign(new Error('stopped'), { outcome: 'stopped' }); return peers.call(key, tool, args); };
    let outcome = 'completed', last;
    try { last = await play({ key, agent: session.agent, text, n: session.turns, call }); } catch (error) { outcome = session.stop ? 'stopped' : error.outcome ?? 'failed'; last = error.message; }
    if (outcome === 'completed') peers.said(key, last ?? '');
    session.busy = false; session.said.push(last);
    peers.ended(key, outcome, last);
    running -= 1;
    peers.rested(key);
  };
  const driver = {
    owns: () => true, agents: async () => agents.map(id => ({ id, label: id.toUpperCase() })),
    open: async (agent, cwd, session) => { if (forgotten.has(`${agent}/${session}`)) throw new Error('no such session'); const key = `${agent}/${session ?? ++opened}`; if (!sessions.has(key)) sessions.set(key, { agent, cwd, busy: false, heard: [], pictures: [], said: [], turns: 0, resumed: Boolean(session) }); return key; },
    deliver: async (key, id, text, pictures = []) => { if (sessions.get(key).agent === 'mute' || sessions.get(key).refuses) return { accepted: false, reason: sessions.get(key).refuses === true ? 'busy right now' : sessions.get(key).refuses || 'no model is chosen' }; sessions.get(key).pictures.push(pictures); void run(key, id, text); return { accepted: true }; },
    stop: async key => { sessions.get(key).stop = true; }, idle: key => sessions.has(key) && !sessions.get(key).busy,
    describe: key => sessions.has(key) ? { key, agent: sessions.get(key).agent, label: sessions.get(key).agent.toUpperCase(), cwd: sessions.get(key).cwd ?? '/work', busy: sessions.get(key).busy } : undefined,
    sessions: () => [...sessions.keys()].map(driver.describe), read: () => [],
  };
  peers = new Peers([driver]);
  const rooms = peers.rooms = new Rooms({ node, peers, dataRoot });
  const others = new Neighbours({ node, peers, rooms });
  t?.after(async () => { others.dispose(); await rooms.dispose(); await rm(dataRoot, { recursive: true, force: true }); });
  await rooms.ready;
  // Quiet for a while, and still quiet after a pause: on a busy machine a turn's next step may be a timer away.
  const settle = async () => {
    for (let quiet = 0; quiet < 40;) {
      await tick(); quiet = running ? 0 : quiet + 1;
      if (quiet === 40) { await new Promise(resolve => setTimeout(resolve, 25)); if (running) quiet = 0; }
    }
  };
  /** A room as its feed tells it, which is all a phone gets. */
  const room = id => { const log = new RoomLog('reader'); for (const [, record] of node.feed(`t/${id}`).entries.values()) log.know(record); return log; };
  const said = id => room(id).all().filter(record => record.say).map(({ by, say }) => `${by}: ${say}`);
  const tasks = id => [...room(id).board().values()].map(({ title, state, who, result }) => [title, state, who, result].filter(Boolean).join(' '));
  return { node, peers, rooms, sessions, forgotten, open: agent => driver.open(agent, "/work"), running: () => running, settle, room, said, tasks, dataRoot, talk: (key, text) => run(key, undefined, text), person: async (agent, text) => { const key = await driver.open(agent, '/work'); await run(key, undefined, text); return key; } };
}
export const idOf = (text, title) => new RegExp(`- (t\\w+) "${title}"`).exec(text)[1];
export const offered = text => /Take it \(work with take: "(t\w+)"\)/.exec(text)?.[1];
