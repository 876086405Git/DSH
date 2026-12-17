// What one node does with what reaches it, step by step, in random networks. The
// Dart node (packages/dsh_client/lib/src/hive) replays the same steps and must answer
// with the same frames. Run with UPDATE_HIVE_CONFORMANCE=1 after changing the kernel.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { test } from 'node:test';
import { Node } from '../agent-host/lib/hive/node.js';

const FIXTURE = new URL('../../packages/dsh_client/test/fixtures/hive_conformance.json', import.meta.url);
const tick = () => new Promise(resolve => setImmediate(resolve));

async function record(seed, steps) {
  let s = (seed * 2654435761 + 97) % 2147483646 + 1;
  const r = () => (s = (s * 48271) % 2147483647) / 2147483647, int = n => Math.floor(r() * n), pick = list => list[int(list.length)];
  const names = ['A', 'B', 'C'], watched = 'B', trace = [], peers = new Map(), wires = [];
  let at = 0, out = [];
  const boot = (name, journal = []) => {
    const old = peers.get(name), me = { name, journal, minted: old?.minted ?? 0, clock: old?.clock ?? 0 };
    peers.set(name, me);
    const told = name === watched ? (...what) => out.push(what) : () => {};
    me.node = new Node(name, { journal, now: () => at, clock: () => ++me.clock, mint: () => `${name}${++me.minted}`, onMessage: (from, body) => { told('message', from, body); return body; } });
    me.read = feed => me.node.subscribe(feed, {}, (entries, change) => told('entries', feed, entries, change.reset, change.head ?? null), { onGone: () => told('gone', feed) });
  };
  /** One step at one node, settled; what the watched one did and answered is kept. */
  const step = async (name, what, run) => {
    at += 1 + int(40); out = [];
    run(peers.get(name));
    await tick();
    if (name === watched) trace.push({ at, do: what, out: structuredClone(out) });
  };
  const write = (from, to) => frame => {
    if (from === watched) out.push(['frame', to, JSON.parse(JSON.stringify(frame))]);
    wires.find(w => w.up && w.names.includes(from) && w.names.includes(to))?.queue.push([to, from, JSON.stringify(frame)]);
  };
  const connect = async (x, y) => {
    wires.push({ names: [x, y], queue: [], up: true });
    for (const [me, peer] of [[x, y], [y, x]]) await step(me, ['link', peer], p => p.node.link(peer, write(me, peer)));
  };
  const cut = async wire => {
    wire.up = false; wires.splice(wires.indexOf(wire), 1);
    for (const [me, peer] of [wire.names, [...wire.names].reverse()]) await step(me, ['down', peer], p => p.node.links.get(peer)?.down());
  };
  for (const name of names) {
    boot(name);
    for (const other of names) if (other !== name) await step(name, ['listen', other], p => p.node.listen(other));
  }
  let backup;
  for (let n = 0; n < steps; n++) {
    const what = r(), name = pick(names);
    if (what < .64) { const wire = pick(wires.filter(w => w.queue.length)); if (wire) { const [to, from, text] = wire.queue.shift(), frame = JSON.parse(text); await step(to, ['receive', from, frame], p => p.node.links.get(from)?.receive(frame)); } }
    else if (what < .78) { const k = `d${int(2)}`, notes = pick([{ k }, { k }, { x: k }, undefined]), body = n; await step(name, ['put', 's/1', body, notes ?? null], p => p.node.feed('s/1', { maxEntries: 6 }).append(body, notes)); }
    else if (what < .86) { const to = pick(names.filter(x => x !== name)); await step(name, ['send', to, `m${n}`], p => p.node.send(to, `m${n}`)); }
    else if (what < .91) { const feed = `${pick(names.filter(x => x !== name))}/s/${pick([1, 1, 1, 2])}`; await step(name, ['read', feed], p => p.read(feed)); }
    else if (what < .95) { const other = pick(names.filter(x => x !== name)); if (!wires.some(w => w.names.includes(name) && w.names.includes(other))) await connect(name, other); }
    else if (what < .975) { if (wires.length) await cut(pick(wires)); }
    else {
      for (const wire of wires.filter(w => w.names.includes(name))) await cut(wire);
      const back = what > .99 && backup?.name === name;
      if (!back) backup = { name, journal: structuredClone(peers.get(name).journal) };
      const journal = structuredClone(back ? backup.journal : peers.get(name).journal);
      if (name === watched) trace.push({ at, do: ['restart', structuredClone(journal)], out: [] });
      out = []; boot(name, journal);
      for (const other of names) if (other !== name) await step(name, ['listen', other], p => p.node.listen(other));
    }
  }
  return { node: watched, steps: trace, journal: JSON.parse(JSON.stringify(peers.get(watched).journal)) };
}

test('the recorded steps are what this kernel does', async () => {
  const traces = [];
  for (let seed = 0; seed < 16; seed++) traces.push(await record(seed, 360));
  const text = `[\n${traces.map(trace => JSON.stringify(trace)).join(',\n')}\n]\n`;
  if (process.env.UPDATE_HIVE_CONFORMANCE) writeFileSync(FIXTURE, text);
  assert.equal(readFileSync(FIXTURE, 'utf8').replaceAll('\r\n', '\n'), text);
});
