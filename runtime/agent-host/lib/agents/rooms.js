// Rooms on this host (hive/room.js says what a room is), and what people see of the hive.
//
// Nobody runs a room. Whoever opens it, or is there first, says how the job splits; the
// tasks are then anybody's to take. This host only does what costs no model to do:
//  - a task that is free is offered to one idle member at a time, once each, and kept for
//    it until it has had its turn;
//  - who rests with a task in hand is reminded once, and then the task is free again;
//  - what the person says wakes those it is for; what agents say to everybody wakes nobody
//    and is told at the next thing they do;
//  - who cannot go on says why in the room, and what it had goes to another;
//  - when everything is done, the first member is asked to look at the whole.
// So every task ends up done, waiting for the person, or offered to all and free.
//
// Members may be on several hosts (neighbours.js). Each host keeps the whole room, reads what
// the others have of it, and wakes only its own members. What is free is given out by the
// host of the first member that can be reached, so whoever goes away is simply followed by
// the next. Hosts tell each other two things beside the records:
//   {id, after, wake: {seat, text, reply, offer}}   wake a member of yours
//   {id, after, passed: seat}                       it had its turn for what it was offered
// `after` is the last record the sender had: what is told is not acted on before it.
//
// Feeds people follow (hive/node.js): `hive`, who is here and which rooms there are;
// `talk`, what agents say to each other outside rooms; `t/<room>`, a room's records.
import { randomBytes } from 'node:crypto';
import { appendFile, mkdir, open, readFile, rename, stat, writeFile } from 'node:fs/promises';
import { hostname } from 'node:os';
import { isAbsolute, join, relative, resolve } from 'node:path';
import { before, RoomLog } from '../hive/room.js';
import { AgentError } from './errors.js';
import { PeerError, STILL } from './peers.js';
import { decodeAttachments, FILE_LIMITS, madeType, RoomFiles } from './room-files.js';
import { seatName } from './room-names.js';

const BUDGET = 60; // wakes and asks a room may lead to before the person speaks again
const TALK_KEPT = 500, TEXT_KEPT = 4_000;
const KEEP_ROOMS = 30 * 24 * 3600_000;
const JOIN_WAIT_MS = 5_000;
const YOU = 'you';

const shortId = () => [...randomBytes(5)].map(byte => (byte % 36).toString(36)).join('');
/** A 5-character task id that does not collide with any task already on `board`. */
export function nextTaskId(board, make = shortId) {
  let id;
  do id = `t${make().slice(0, 5)}`; while (board.has(id));
  return id;
}
const stripHost = value => (typeof value === 'string' ? value.split('@')[0] : value);
const hostOf = value => (typeof value === 'string' && value.includes('@') ? value.slice(value.lastIndexOf('@') + 1) : undefined);
const escapeRegex = value => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const findSeat = (seats, ref) => {
  if (typeof ref !== 'string') return undefined;
  const exact = ref.trim();
  if (!exact) return undefined;
  const direct = seats.get(exact) ?? [...seats.values()].find(seat => seat.name === exact);
  if (direct) return direct;
  const clean = stripHost(exact);
  if (!clean) return undefined;
  const folded = foldAscii(clean);
  return seats.get(clean)
    ?? [...seats.values()].find(seat => seat.name === clean)
    ?? [...seats.values()].find(seat => seat.name && foldAscii(seat.name) === folded);
};
const mentionsOf = (text, seats, selfId) => {
  const raw = String(text ?? '');
  const found = [];
  const spans = [];
  const overlaps = (start, end) => spans.some(([s, e]) => start < e && end > s);
  // Match multi-word custom names longest-first so shorter prefixes (e.g. `@Code` vs `@Code Reviewer`) do not double-wake.
  const spaced = [...seats.values()]
    .filter(seat => seat.id !== selfId && seat.name && /\s/.test(seat.name))
    .sort((a, b) => b.name.length - a.name.length);
  if (spaced.length > 0) {
    const foldedRaw = foldAscii(raw);
    for (const seat of spaced) {
      const pattern = new RegExp(`(?<![A-Za-z0-9_./-])@${escapeRegex(foldAscii(seat.name))}(?![\\p{L}\\p{N}_/-])`, 'gu');
      for (const match of foldedRaw.matchAll(pattern)) {
        const start = match.index ?? 0;
        const end = start + match[0].length;
        if (overlaps(start, end)) continue;
        spans.push([start, end]);
        if (!found.includes(seat.id)) found.push(seat.id);
      }
    }
  }
  for (const match of raw.matchAll(/(?<![A-Za-z0-9_./-])@([\p{L}\p{N}_-]+)(?![A-Za-z0-9_/-])/gu)) {
    const start = match.index ?? 0;
    const end = start + match[0].length;
    if (overlaps(start, end)) continue;
    const token = match[1];
    const seat = findSeat(seats, token)
      ?? [...seats.values()].find(each => each.name && /[^\x00-\x7f]/.test(each.name) && token.startsWith(each.name));
    if (seat && seat.id !== selfId && !found.includes(seat.id)) found.push(seat.id);
  }
  return found;
};
const headline = text => {
  const line = String(text ?? '').split('\n').find(each => each.trim())?.trim() ?? '';
  return line.length > 160 ? `${line.slice(0, 160)}…` : line;
};
const kept = text => (text.length > TEXT_KEPT ? `${text.slice(0, TEXT_KEPT)}… (cut here: it was ${text.length} characters)` : text);
/** Whether `headline` leaves some of it out. */
const more = text => { const whole = String(text ?? '').trim(); return whole.includes('\n') || whole.length > 160; };
const str = value => (typeof value === 'string' ? value.trim() : '');
const foldAscii = value => value.replace(/[A-Z]/g, ch => String.fromCharCode(ch.charCodeAt(0) + 32));
const CONTROL_CHARS = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/;
const isDeadSessionError = why => /\bsession\b[\s\S]*\bnot found\b/i.test(String(why ?? ''));
/** The file is what it was or what it is to be, never some of each. */
const replace = async (file, text) => { await writeFile(`${file}.new`, text, { mode: 0o600 }); await rename(`${file}.new`, file); };
const lines = list => list.map(row => `${JSON.stringify(row)}\n`).join('');
const rows = text => {
  const parsed = [];
  const committed = new Set();
  for (const line of text.split('\n')) {
    if (!line) continue;
    try {
      const entry = JSON.parse(line);
      if (typeof entry?.commit === 'string') committed.add(entry.commit);
      else if (entry && typeof entry === 'object') parsed.push(entry);
    } catch { /* ignore truncated or corrupt line */ }
  }
  const out = [];
  for (const entry of parsed) {
    if (entry.tx !== undefined) {
      if (!committed.has(entry.tx)) continue;
      const { tx: _tx, ...clean } = entry;
      out.push(clean);
    } else {
      out.push(entry);
    }
  }
  return out;
};
async function appendBatch(file, list) {
  let payload;
  if (list.length > 1) {
    const tx = shortId();
    payload = lines([...list.map(row => ({ ...row, tx })), { commit: tx }]);
  } else {
    payload = lines(list);
  }
  const fh = await open(file, 'a+', 0o600);
  try {
    const { size: before } = await fh.stat();
    try {
      await fh.writeFile(payload, 'utf8');
    } catch (error) {
      await fh.truncate(before).catch(() => {});
      throw error;
    }
  } finally {
    await fh.close();
  }
}
function cloneLog(log) {
  const copy = new RoomLog(log.node);
  copy.clock = log.clock;
  copy.records = new Map(log.records);
  return copy;
}

export class Rooms {
  #node;
  #peers;
  #dir;
  #files;
  #logger;
  #loaded;
  #rooms = new Map(); // id -> { id, log, seats: Map(id -> seat), ctx, tried, nudged, told }
  #writing = Promise.resolve();
  #stateWriting = Promise.resolve();
  #stateDirty = false;
  #disposed = false;
  /** The other hosts (neighbours.js), when there can be any. */
  others;
  #self;
  #phone;
  #here = '';
  #looking;
  #discover = false;
  #again;

  constructor({ node, peers, dataRoot, logger, phone = false }) {
    this.#node = node;
    this.#peers = peers;
    this.#dir = join(dataRoot, 'hive');
    this.#files = new RoomFiles(join(dataRoot, 'rooms'));
    this.#logger = logger;
    this.#phone = Boolean(phone);
    node.feed('talk', { maxEntries: TALK_KEPT });
    node.feed('hive');
    // The host can still shut down normally, but commands must not use a partial restore.
    this.#loaded = this.#load();
    this.ready = this.#loaded.catch(error => logger?.warn?.(`rooms: what was kept cannot be read (${error.message})`));
  }

  // ── what is kept ───────────────────────────────────────────────────────────

  async #load() {
    await mkdir(this.#dir, { recursive: true, mode: 0o700 });
    const read = name => readFile(join(this.#dir, name), 'utf8').catch(error => {
      if (error?.code === 'ENOENT') return '';
      throw Object.assign(new Error(`${name}: ${error.message}`, { cause: error }), { code: error.code });
    });
    // Read everything before replacing any log or deciding which attachments are orphaned.
    const [self, history, stored, state] = await Promise.all(['id', 'talk.jsonl', 'rooms.jsonl', 'state.json'].map(read));
    this.#self = str(self);
    if (!this.#self) await replace(join(this.#dir, 'id'), this.#self = shortId());
    const talk = rows(history).slice(-TALK_KEPT);
    for (const entry of talk) this.#node.feed('talk').append(entry);
    await replace(join(this.#dir, 'talk.jsonl'), lines(talk));
    const rooms = new Map();
    for (const row of rows(stored)) (rooms.get(row.room) ?? rooms.set(row.room, []).get(row.room)).push(row);
    const live = [...rooms].filter(([, list]) => list.some(({ record }) => record?.time > Date.now() - KEEP_ROOMS));
    const rawCount = [...rooms.values()].reduce((sum, list) => sum + list.length, 0);
    // Deduplicate records by id and keep only the latest seat binding per seat so restarts compact rooms.jsonl.
    const compacted = live.map(([id, list]) => {
      const seen = new Set(), records = [], bindings = new Map();
      let deletedRow;
      for (const row of list) {
        if (row.record) {
          if (seen.has(row.record.id)) continue;
          seen.add(row.record.id);
          if (row.record.deleted === true && (!deletedRow || before(row.record, deletedRow.record) < 0)) deletedRow = row;
          records.push(row);
        } else if (row.seat) {
          if (row.handle) bindings.set(row.seat, row);
          else bindings.delete(row.seat);
        }
      }
      // Keep only the single deletion tombstone so remote hosts syncing later still learn the room is gone.
      if (deletedRow) return [id, [deletedRow]];
      return [id, [...records, ...bindings.values()]];
    });
    const compactCount = compacted.reduce((sum, [, list]) => sum + list.length, 0);
    let savedState = {};
    try { savedState = JSON.parse(state) || {}; } catch { /* absent or corrupt: start fresh */ }
    const liveIds = new Set();
    for (const [id, list] of compacted) {
      const room = this.#room(id);
      for (const { record, seat, handle, cwd } of list) {
        if (record) this.#take(room, record);
        else if (room.seats.has(seat)) Object.assign(room.seats.get(seat), handle ? { handle, at: cwd } : { handle: undefined, at: undefined });
      }
      if (room.log.deleted) {
        for (const seat of room.seats.values()) Object.assign(seat, { key: undefined, handle: undefined, at: undefined });
        room.told.clear();
        room.resting = true;
        this.#index(room);
        continue;
      }
      liveIds.add(id);
      const told = savedState.rooms?.[id]?.told;
      if (told && typeof told === 'object') {
        for (const [seatId, ids] of Object.entries(told)) {
          if (!room.seats.has(seatId) || !Array.isArray(ids)) continue;
          const kept = ids.filter(recId => typeof recId === 'string' && room.log.records.has(recId));
          if (kept.length > 0) room.told.set(seatId, new Set(kept));
        }
      }
      // What ran when the host went away does not run now: it starts again when somebody speaks.
      room.resting = true;
      this.#index(room);
    }
    await this.#files.keepOnly(liveIds)
      .catch(error => this.#logger?.warn?.(`rooms: cannot clean up attachments (${error.message})`));
    // A line the host was cut off in would take the next one written with it.
    if (live.length < rooms.size || compactCount < rawCount || (stored && !stored.endsWith('\n'))) {
      await replace(join(this.#dir, 'rooms.jsonl'), lines(compacted.flatMap(([, list]) => list)));
      if (savedState.rooms && Object.keys(savedState.rooms).length > 0) this.#saveState();
    }
    if (liveIds.size > 0) this.look();
  }

  #store(name, rows) {
    if (this.#disposed) return Promise.resolve();
    const writing = this.#writing.then(async () => {
      await this.#loaded;
      await appendFile(join(this.#dir, name), lines(rows), { mode: 0o600 });
    });
    this.#writing = writing.catch(error => this.#logger?.warn?.(`rooms: ${name} not kept (${error.message})`));
    return writing;
  }

  /**
   * Stage a command against a cloned RoomLog and seat snapshot so validation and async disk
   * persistence finish before in-memory state, feeds, or agent wakes observe the mutation.
   */
  #stage(roomId, baseRoom) {
    const log = baseRoom ? cloneLog(baseRoom.log) : new RoomLog(this.#self);
    const seats = baseRoom ? new Map([...baseRoom.seats].map(([id, seat]) => [id, { ...seat }])) : new Map();
    const rows = [];
    const steps = [];
    const syncSeats = () => {
      const ordered = new Map();
      for (const [id, spec] of log.seats()) {
        const prev = seats.get(id);
        ordered.set(id, prev ? Object.assign(prev, spec) : { ...spec, key: undefined, handle: undefined });
      }
      seats.clear();
      for (const [id, seat] of ordered) seats.set(id, seat);
    };
    const put = (by, body, options) => {
      const record = log.draft({ by, ...body });
      log.know(record);
      if (record.seat || record.seatMode || record.seatRebind || record.seatRemove) syncSeats();
      rows.push({ room: roomId, record });
      steps.push({ kind: 'record', record, options });
      return record;
    };
    const say = (by, text, to = [], more = {}) => (str(text) ? put(by, { say: kept(text.trim()), to, ...more }) : undefined);
    const change = (by, task, delta) => put(by, { task: task.id, on: task.rev, change: delta });
    const effect = fn => { steps.push({ kind: 'effect', fn }); };
    const bind = (seat, key) => {
      const desc = this.#peers.describe(key);
      const cwd = desc?.cwd;
      Object.assign(seat, { key: desc ? key : undefined, handle: key, at: cwd, lost: false, out: false });
      rows.push({ room: roomId, seat: seat.id, handle: key, cwd });
      steps.push({ kind: 'bind', seatId: seat.id, key, cwd });
    };
    const sit = (by, { agent, label, key, host = this.#self, cwd, mode }) => {
      let id = agent.replace(/^acp:/, '').replace(/[^\w-]/g, '-');
      const used = new Set([...seats.keys(), ...log.all().map(record => record.seat?.id).filter(Boolean)]);
      for (let n = 2; used.has(id) || id === YOU; n++) id = `${id.replace(/-\d+$/, '')}-${n}`;
      const named = map => new Set([...map.values()].map(seat => seat.name));
      const taken = new Set([...this.#rooms.values()].filter(each => !each.log.deleted).flatMap(each => [...named(each.seats)]));
      const name = seatName(log.about?.title, named(seats), taken);
      put(by, { seat: { id, agent, node: host, label, ...(name ? { name } : {}), ...(cwd ? { cwd } : {}), ...(mode ? { mode } : {}) } });
      const seat = seats.get(id);
      if (key) bind(seat, key);
      return seat;
    };
    const resume = () => {
      effect(live => this.#afresh(live));
      if (log.paused) put(YOU, { paused: false });
    };
    const pause = by => {
      if (!log.paused) put(by, { paused: true });
    };
    const holds = seat => [...log.board().values()].filter(task => task.who === seat.id && (task.state === 'doing' || task.state === 'need'));
    const held = seat => {
      const list = holds(seat);
      return list.find(task => task.state === 'doing') ?? list[0];
    };
    return { id: roomId, log, seats, rows, steps, put, say, change, effect, bind, sit, resume, pause, holds, held };
  }

  /**
   * Serialize command validation, async journal append, and in-memory commit on `#writing`.
   * Holding `room.committing` across the async append defers `#offer` until follow-up calls
   * queued in the same microtask turn (such as `work(add)` followed immediately by `work(take)`)
   * finish committing.
   */
  #transact(room, prepare) {
    if (this.#disposed) return Promise.reject(new AgentError('disposed', 'rooms are closed'));
    if (room) room.committing += 1;
    const op = this.#writing.then(async () => {
      await this.#loaded;
      if (this.#disposed) throw new AgentError('disposed', 'rooms are closed');
      const { target, tx, result } = prepare();
      if (tx.rows.length > 0) {
        await appendBatch(join(this.#dir, 'rooms.jsonl'), tx.rows);
      }
      if (this.#disposed) throw new AgentError('disposed', 'rooms are closed');
      const live = target ?? this.#room(tx.id);
      for (const step of tx.steps) {
        if (step.kind === 'record') this.#write(live, step.record, { ...step.options, persist: false });
        else if (step.kind === 'bind') {
          const seat = live.seats.get(step.seatId);
          const liveNow = Boolean(this.#peers.describe(step.key));
          if (seat) Object.assign(seat, { key: liveNow ? step.key : undefined, handle: step.key, at: step.cwd, lost: false, out: false });
          this.look();
        } else if (step.kind === 'effect') {
          step.fn(live);
        }
      }
      return { room: live, result };
    });
    this.#writing = op.then(
      () => {},
      error => {
        if (!(error instanceof PeerError) && !(error instanceof AgentError)) {
          this.#logger?.warn?.(`rooms: rooms.jsonl not kept (${error.message})`);
        }
      },
    );
    return op.finally(() => {
      if (!room) return;
      room.committing -= 1;
      if (room.committing === 0) {
        while (!this.#disposed && room.committing === 0 && room.deferred.length > 0) {
          room.deferred.shift()();
        }
        if (!this.#disposed && room.committing === 0 && room.offerPending) {
          room.offerPending = false;
          this.#offerSoon(room);
        }
      }
    });
  }

  /** Persist per-seat read cursors atomically so a host restart does not replay old messages as New:. */
  #saveState() {
    if (this.#disposed || this.#stateDirty) return;
    this.#stateDirty = true;
    this.#stateWriting = Promise.all([this.#stateWriting, this.#writing, this.#loaded]).then(async () => {
      this.#stateDirty = false;
      const rooms = {};
      for (const [id, room] of this.#rooms) {
        if (room.log.deleted) continue;
        const told = {};
        for (const [seatId, seen] of room.told) if (seen.size > 0) told[seatId] = [...seen];
        if (Object.keys(told).length > 0) rooms[id] = { told };
      }
      await replace(join(this.#dir, 'state.json'), JSON.stringify({ rooms }));
    }).catch(error => this.#logger?.warn?.(`rooms: state not kept (${error.message})`));
  }

  /** Called by peers.js once a queued delivery is accepted, confirming the read cursors it advanced. */
  delivered() {
    this.#saveState();
  }

  feedOf(name) {
    return this.#node.feed(name);
  }

  async dispose() {
    this.#disposed = true;
    clearTimeout(this.#looking);
    clearTimeout(this.#again);
    for (const room of this.#rooms.values()) {
      clearImmediate(room.offering);
      room.offering = undefined;
      room.deferred.length = 0;
      for (const sub of room.read.values()) sub.close?.();
      room.read.clear();
    }
    await this.ready;
    await Promise.all([this.#writing, this.#stateWriting]);
  }

  // ── records ────────────────────────────────────────────────────────────────

  #room(id) {
    const room = { id, log: new RoomLog(this.#self), seats: new Map(), ctx: { spent: 0, lent: 0, limit: BUDGET, room: id },
      haltSeq: 0, chatSeq: 0, committing: 0, offerPending: false, deferred: [], tried: new Set(), passed: new Set(), started: new Set(), offers: new Map(), nudged: new Set(), told: new Map(), finishing: undefined, openingDone: false, read: new Map(), later: [], waiters: [] };
    this.#rooms.set(id, room);
    return room;
  }

  /** False when it was known. */
  #take(room, record) {
    if (!room.log.know(record)) return false;
    // Keep room.seats in RoomLog.seats() deterministic before() order so all hosts agree on #leads/#finish.
    if (record.seat || record.seatMode || record.seatRebind || record.seatRemove) {
      const prevSeats = room.seats;
      const prevMeta = new Map([...prevSeats].map(([id, seat]) => [id, { agent: seat.agent, node: seat.node }]));
      const ordered = new Map();
      for (const [id, spec] of room.log.seats()) {
        const prev = prevSeats.get(id);
        ordered.set(id, prev ? Object.assign(prev, spec) : { ...spec, key: undefined, handle: undefined });
      }
      for (const id of prevSeats.keys()) {
        if (ordered.has(id)) continue;
        room.told.delete(id);
        room.started.delete(id);
        for (const [task, to] of room.offers) if (to === id) room.offers.delete(task);
        if (room.finishing?.seat === id) room.finishing = undefined;
      }
      if (record.seatRebind) {
        const seat = ordered.get(record.seatRebind.seat);
        const beforeMeta = prevMeta.get(record.seatRebind.seat);
        if (seat && (record.seatRebind.reset || beforeMeta?.agent !== seat.agent || beforeMeta?.node !== seat.node)) {
          Object.assign(seat, {
            key: undefined,
            handle: undefined,
            at: undefined,
            out: false,
            opening: undefined,
            rebindSeq: (seat.rebindSeq ?? 0) + 1,
          });
          if (seat.node === this.#self) seat.lost = true;
          room.told.delete(seat.id);
        }
      }
      room.seats = ordered;
      const localIds = new Set([...room.seats.values()].filter(seat => seat.node === this.#self).map(seat => seat.id));
      room.since = localIds.size > 0
        ? room.log.all().find(entry =>
          (entry.seat?.node === this.#self && localIds.has(entry.seat.id))
          || (entry.seatRebind?.node === this.#self && localIds.has(entry.seatRebind.seat)))
        : undefined;
    }
    if (record.deleted === true) {
      room.haltSeq++;
      room.offers.clear();
      room.finishing = undefined;
      clearImmediate(room.offering);
      room.offering = undefined;
      room.told.clear();
    }
    if (record.finished && room.finishing?.count === record.finished) room.finishing = undefined;
    // Rotate only ordinary chat: a new reader needs every task branch. The full log
    // still serves read-back, deduplication and the other hosts' 'after' references.
    const chat = record.say && !record.start && !record.about && !record.files?.length;
    const slot = chat ? `say/${room.chatSeq++ % TALK_KEPT}` : undefined;
    this.#node.feed(`t/${room.id}`).append(record, chat ? { k: slot, x: slot } : undefined);
    this.#notifyWaiters(room);
    return true;
  }

  #put(room, by, body, options) {
    const record = room.log.draft({ by, ...body });
    this.#write(room, record, options);
    return record;
  }

  /** A new record, ours or another host's: kept, passed on and acted on. */
  #write(room, record, { applyMode = true, persist = true } = {}) {
    if (this.#disposed) return;
    const wasDeleted = room.log.deleted;
    const prevLocal = new Map(
      [...room.seats.values()]
        .filter(seat => seat.node === this.#self)
        .map(seat => [seat.id, { key: seat.key, handle: seat.handle, agent: seat.agent, mode: seat.mode }]),
    );
    const here = [...room.seats.values()].filter(seat => seat.node === this.#self).map(seat => [seat, this.#holds(room, seat)]);
    const prevMode = record.seatMode ? room.seats.get(record.seatMode.seat)?.mode : undefined;
    if (!this.#take(room, record)) return;
    if (persist) this.#store('rooms.jsonl', [{ room: room.id, record }]);
    if (record.deleted === true) {
      for (const { key } of prevLocal.values()) if (key) this.#peers.halt(key, room.ctx);
      const cleared = [];
      for (const seat of room.seats.values()) {
        if (seat.node === this.#self && (seat.key || seat.handle)) {
          Object.assign(seat, { key: undefined, handle: undefined, at: undefined });
          if (persist) cleared.push({ room: room.id, seat: seat.id, handle: null, cwd: null });
        }
      }
      if (cleared.length > 0) this.#store('rooms.jsonl', cleared);
      void this.#files.remove(room.id).catch(error => this.#logger?.warn?.(`rooms: cannot remove attachments for ${room.id} (${error.message})`));
      this.#index(room);
      this.look();
      this.#saveState();
      return;
    }
    if (wasDeleted || room.log.deleted) return;
    if (record.seat || record.open || record.seatRebind || record.seatRemove) this.#index(room);
    if (record.seatRemove) {
      const removedId = typeof record.seatRemove === 'string' ? record.seatRemove : record.seatRemove.seat;
      const prev = prevLocal.get(removedId);
      if (prev?.key) this.#peers.halt(prev.key, room.ctx);
      if (persist && (prev?.key || prev?.handle)) this.#store('rooms.jsonl', [{ room: room.id, seat: removedId, handle: null, cwd: null }]);
      this.look();
      this.#saveState();
    }
    if (record.seatRebind) {
      const id = record.seatRebind.seat;
      const prev = prevLocal.get(id);
      const seat = room.seats.get(id);
      const reset = Boolean(record.seatRebind.reset || !seat || seat.node !== this.#self || prev?.agent !== seat.agent);
      if (prev?.key && reset) this.#peers.halt(prev.key, room.ctx);
      if (persist && reset && (prev?.key || prev?.handle)) {
        this.#store('rooms.jsonl', [{ room: room.id, seat: id, handle: null, cwd: null }]);
      }
      this.look();
      this.#saveState();
      if (applyMode && seat?.node === this.#self && seat.key && seat.mode && seat.mode !== prev?.mode) {
        void Promise.resolve(this.#peers.setMode(seat.key, seat.mode))
          .then(() => this.look(), error => this.#logger?.warn?.(`rooms: ${seat.id} did not take mode ${seat.mode} (${error?.message ?? error})`));
      }
    }
    if (record.seatMode) {
      const seat = room.seats.get(record.seatMode.seat);
      if (seat && seat.mode !== prevMode) {
        this.look();
        if (applyMode && seat.node === this.#self && seat.key && seat.mode) {
          void Promise.resolve(this.#peers.setMode(seat.key, seat.mode))
            .then(() => this.look(), error => this.#logger?.warn?.(`rooms: ${seat.id} did not take mode ${seat.mode} (${error?.message ?? error})`));
        }
      }
    }
    // What a room was before one of ours was in it is only read.
    if (room.since && before(record, room.since) >= 0) this.#heed(room, record, here);
  }

  /** What a record means for the members here, whichever host it was written on. */
  #heed(room, { id, by, say, to, kind, start, about, files, change, task: taskId, add, paused, trouble, seatRemove }, here) {
    if (this.#disposed || room.log.deleted) return;
    const mine = [...room.seats.values()].filter(seat => seat.node === this.#self);
    if (room.resting && !paused && !room.log.paused && (add || change || (say && !start))) room.resting = false;
    if (seatRemove && this.#leads(room) && this.#openingPending(room)) this.#start(room);
    if (trouble && room.seats.has(by)) {
      const seat = room.seats.get(by);
      seat.out = true;
      this.#passed(room, seat);
      if (room.finishing?.seat === seat.id) room.finishing = undefined;
      if (this.#leads(room) && this.#openingPending(room)) this.#start(room);
    }
    if (change?.state === 'doing') room.offers.delete(taskId);
    if (room.finishing && this.#finishRev(room) !== room.finishing.rev) room.finishing = undefined;
    if (paused) {
      room.haltSeq++;
      room.offers.clear();
      room.finishing = undefined;
      for (const seat of mine) if (seat.key) this.#peers.halt(seat.key, room.ctx);
    }
    if (by === YOU && !start && (say || change || add || paused === false)) this.#afresh(room);
    if (by === YOU && say && !start && !about) {
      for (const seat of mine) {
        if (to.length > 0 && !to.includes(seat.id)) continue;
        this.#tell(room, seat, id);
        this.#wake(room, seat, to.length > 0
          ? `The person says to you in ${this.#address(room)}:\n\n${say}${this.#filesNote(room, files)}\n\nWhat you say last goes back to the person.`
          : `The person says to everybody in ${this.#address(room)}:\n\n${say}${this.#filesNote(room, files)}\n\nIf it is for you, act on it, and what you say last goes back to the person. If it is not, say only PASS.`, { reply: true, direct: id, files });
      }
    }
    if (by !== YOU && say && !kind && to.length > 0) {
      for (const seat of mine) {
        if (!to.includes(seat.id) || seat.id === by) continue;
        this.#tell(room, seat, id);
        this.#wake(room, seat, `${by} says to you in ${this.#address(room)}:\n\n${say}\n\nIf it needs an answer, reply in ${this.#address(room)} or send to ${this.#address(room)}/${by}; otherwise say only PASS.`, { direct: id });
      }
    }
    if (taskId) {
      const task = room.log.board().get(taskId), seat = mine.find(each => each.id === task?.who);
      if (by === YOU && seat && task.state === 'doing') {
        this.#wake(room, seat, change.answer === undefined && room.log.about.each
          ? `The person asks everybody in ${this.#address(room)} the same, each on their own. Work it out by yourself: do not ask the others, and change no files unless you are asked to. What they come to is kept from you until all are done. Finish with work (done): your conclusion in one sentence, then what it rests on.`
          : change.answer === undefined
          ? `The person gives you ${task.id} "${task.title}" in ${this.#address(room)}. It is yours: do it, and finish it (work with done).`
          : `You asked the person about ${task.id} "${task.title}": ${headline(task.question)}\nThe answer: ${change.answer}\n\nGo on with it.`);
      }
      for (const [other, heldList] of here) {
        const lost = heldList.find(held => held.id === taskId);
        if (!lost || other.id === by || this.#holds(room, other).some(held => held.id === taskId)) continue;
        this.#wake(room, other, `${lost.id} "${lost.title}" in ${this.#address(room)} is ${task.state === 'done' ? 'done, by' : 'now with'} ${task.who}. Leave it as it is.`);
      }
    }
    this.#offerSoon(room);
  }

  #index(room) {
    if (room.log.deleted) {
      this.#node.feed('hive').append({ room: room.id, deleted: true }, { k: `r/${room.id}`, x: `r/${room.id}` });
      return;
    }
    const { title, cwd } = room.log.about ?? {}, nodes = [...new Set([...room.seats.values()].map(seat => seat.node))];
    this.#node.feed('hive').append({ room: room.id, title, cwd, nodes }, { k: `r/${room.id}`, x: `r/${room.id}` });
  }

  #change(room, by, task, change) {
    return this.#put(room, by, { task: task.id, on: task.rev, change });
  }

  #say(room, by, text, to = [], more = {}) {
    if (str(text)) return this.#put(room, by, { say: kept(text.trim()), to, ...more });
  }

  /** These words reach this member some other way than as news. */
  #tell(room, seat, id) {
    (room.told.get(seat.id) ?? room.told.set(seat.id, new Set()).get(seat.id)).add(id);
    seat.direct = id;
  }

  // ── other hosts ────────────────────────────────────────────────────────────

  get self() {
    return this.#self;
  }

  /** Subscribe to another host's feed for a room this host already knows (e.g. to pull a delete tombstone after reconnect). */
  joinIfKnown(id, node) {
    if (this.#disposed) return;
    const joinKnown = () => {
      if (this.#disposed) return;
      const room = this.#rooms.get(id);
      if (room && !room.log.deleted) this.join(id, node);
    };
    if (this.#rooms.has(id)) joinKnown();
    else void this.#loaded.then(joinKnown, () => {});
  }

  /** The host at `node` keeps a room one of ours is in: read what it has of it. */
  join(id, node) {
    if (this.#disposed) return;
    const room = this.#rooms.get(id) ?? this.#room(id);
    if (room.read.has(node)) return;
    let head;
    const sub = this.#node.subscribe(`${node}/t/${id}`, {}, (entries, info) => {
      const apply = () => {
        if (info.head !== undefined) head = info.head;
        for (const [, record] of entries) this.#write(room, record);
        room.later = room.later.filter(told => !this.#follow(room, told));
        if (head !== undefined && (entries.at(-1)?.[0] ?? 0) >= head) sub.synced = true;
        this.#notifyWaiters(room);
      };
      if (room.committing > 0) room.deferred.push(apply);
      else apply();
    }, { onGone: () => { room.read.delete(node); this.#notifyWaiters(room); } });
    room.read.set(node, sub);
  }

  #notifyWaiters(room) {
    if (room.waiters.length === 0) return;
    const pending = room.waiters;
    room.waiters = [];
    for (const check of pending) if (!check()) room.waiters.push(check);
  }

  /** Pull a room's feed on demand when a direct message overtakes `hive` discovery. */
  async #ensure(id, seatId, host) {
    const node = host && host !== this.#self ? this.others?.nodeOf(host) : undefined;
    if (node) this.join(id, node);
    const room = this.#rooms.get(id);
    if (!room) return;
    const ready = () => (seatId ? Boolean(findSeat(room.seats, seatId)) : room.log.records.size > 0);
    const settled = () => {
      if (node) { const sub = room.read.get(node); return !sub || Boolean(sub.synced); }
      return room.read.size === 0 || [...room.read.values()].every(sub => sub.synced);
    };
    if (ready() || settled()) {
      if (room.log.records.size === 0 && room.later.length === 0 && room.read.size === 0) this.#rooms.delete(id);
      return;
    }
    await new Promise(resolve => {
      const done = () => { clearTimeout(timer); resolve(); return true; };
      const check = () => (ready() || settled() ? done() : false);
      const timer = setTimeout(() => { room.waiters = room.waiters.filter(each => each !== check); resolve(); }, JOIN_WAIT_MS);
      timer.unref?.();
      room.waiters.push(check);
    });
    if (room.log.records.size === 0 && room.later.length === 0 && room.read.size === 0) this.#rooms.delete(id);
  }

  #toHost(room, host, body) {
    this.others.tell(host, { room: { id: room.id, after: room.log.all().at(-1).id, ...body } });
  }

  /** Another host about a room both keep. */
  told(host, body) {
    if (this.#disposed) return;
    const node = this.others?.nodeOf(host);
    if (node) this.join(body.id, node);
    const room = this.#rooms.get(body.id) ?? this.#room(body.id), told = { host, ...body };
    if (!this.#follow(room, told)) room.later.push(told);
  }

  /** False while a record it is about has yet to arrive. */
  #follow(room, { host, after, wake, passed }) {
    if (room.log.deleted) return true;
    if (!room.log.records.has(after)) return false;
    if (!wake && !passed) return true;
    const seat = room.seats.get(wake?.seat ?? passed);
    if (!seat) return true;
    if (passed) { this.#passed(room, seat); this.#offer(room); return true; }
    if (wake.offer) {
      const task = room.log.board().get(wake.offer);
      if (task?.state !== 'open' || seat.out || room.log.paused) {
        this.#toHost(room, host, { passed: seat.id });
        return true;
      }
      room.offers.set(wake.offer, seat.id);
      seat.offeredBy = host;
    }
    if (wake.finish) {
      if (this.#finishRev(room) !== wake.finish.rev || this.#isFinished(room) || seat.out || room.log.paused) return true;
      room.finishing = { seat: seat.id, ...wake.finish };
    }
    this.#wake(room, seat, wake.text, wake);
    return true;
  }

  /** A neighbour's node disappeared: close and drop its room feed subscriptions so restarts do not leak them. */
  nodeGone(node) {
    for (const room of this.#rooms.values()) {
      const sub = room.read.get(node);
      if (!sub) continue;
      sub.close?.();
      room.read.delete(node);
      this.#notifyWaiters(room);
    }
  }

  /** A host stayed gone past the grace window: free any `doing` tasks its seats still hold. */
  hostLost(host, why = 'its device is out of reach') {
    if (this.#disposed) return;
    for (const room of this.#rooms.values()) {
      if (room.log.deleted) continue;
      const there = [...room.seats.values()].filter(seat => seat.node === host);
      if (there.length === 0) continue;
      for (const seat of there) {
        this.#passed(room, seat);
        if (room.finishing?.seat === seat.id) room.finishing = undefined;
      }
      if (!room.log.paused && this.#leads(room)) {
        for (const seat of there) {
          for (const task of this.#holds(room, seat)) {
            if (task.state !== 'doing') continue;
            if (room.log.about?.each) this.#change(room, seat.id, task, { state: 'done', result: why });
            else this.#change(room, seat.id, task, { state: 'open', who: null, why, question: null, options: [], answer: null });
          }
        }
      }
      this.#offerSoon(room);
    }
    this.look();
  }

  /** A remote seat became idle in `hive`: retry offering free tasks on rooms it shares. */
  hostIdle(host) {
    if (this.#disposed) return;
    for (const room of this.#rooms.values()) {
      if (room.log.deleted) continue;
      if ([...room.seats.values()].some(seat => seat.node === host)) this.#offerSoon(room);
    }
  }

  reachChanged(host, reached) {
    if (this.#disposed) return;
    for (const room of this.#rooms.values()) {
      if (room.log.deleted) continue;
      const there = [...room.seats.values()].filter(seat => seat.node === host);
      if (there.length === 0) continue;
      if (!reached) {
        for (const seat of there) {
          // A brief disconnect did not let the seat decline an in-flight offer; undo `passed` so reconnect does not force-assign.
          for (const [task, to] of room.offers) if (to === seat.id) room.passed.delete(`${task} ${seat.id}`);
          this.#passed(room, seat);
        }
        if (room.finishing && room.seats.get(room.finishing.seat)?.node === host) room.finishing = undefined;
        if (this.#leads(room) && this.#openingPending(room)) this.#start(room);
      }
      this.#offerSoon(room);
    }
    this.look();
  }

  /** The host that gives out what is free: that of the first member that can be reached. */
  #leads(room) {
    return [...room.seats.values()].find(seat => this.#reached(seat))?.node === this.#self;
  }

  #reached(seat) {
    return seat.node === this.#self || Boolean(this.others?.reaches(seat.node));
  }

  // ── who is here ────────────────────────────────────────────────────────────

  /** Somebody came, went, started or stopped: tell whoever follows `hive`, once it settles. */
  look({ discover = false } = {}) {
    if (this.#disposed) return;
    if (discover) this.#discover = true;
    this.#looking ??= setTimeout(() => {
      const runDiscover = this.#discover;
      this.#discover = false;
      this.#looking = undefined;
      if (this.#disposed) return;
      void this.#tellHere(runDiscover).catch(error => this.#logger?.debug?.(`rooms: ${error.message}`));
    }, 120);
    this.#looking.unref?.();
  }

  async #tellHere(discover = false) {
    await this.#loaded;
    if (this.#disposed) return;
    const { agents, sessions } = await this.#peers.around({ passive: !discover });
    if (this.#disposed) return;
    // A seat's session is its own while it sleeps too: closed to make room, or not opened since the host came back.
    const seats = [...this.#rooms.values()].filter(room => !room.log.deleted).flatMap(room => [...room.seats.values()].filter(seat => seat.node === this.#self && (seat.key ?? seat.handle)).map(seat => ({ key: seat.key ?? seat.handle, room, seat })));
    const seatOf = key => seats.filter(each => each.key === key).map(({ room, seat }) => ({ room: room.id, seat: seat.id }))[0] ?? {};
    const asleep = seats.filter(({ key }) => !sessions.some(session => session.key === key))
      .map(({ key, room, seat }) => ({ key, agent: seat.agent, label: seat.label, cwd: seat.at ?? seat.cwd ?? room.log.about?.cwd, busy: false, ...(seat.mode ? { mode: seat.mode } : {}), room: room.id, seat: seat.id }));
    // A phone knows itself as localhost, which tells the others nothing.
    const host = hostname().trim();
    const here = { id: this.#self, name: !host || /^localhost\b/i.test(host) ? `device ${this.#self}` : host, ...(this.#phone ? { phone: true } : {}), files: FILE_LIMITS, agents, sessions: [...sessions.map(session => ({ ...session, ...seatOf(session.key) })), ...asleep] }, text = JSON.stringify(here);
    // Who falls silent says nothing that would make anybody look.
    clearTimeout(this.#again);
    if (sessions.some(({ busy }) => busy)) (this.#again = setTimeout(() => this.look(), STILL / 3)).unref?.();
    if (text === this.#here) return;
    this.#here = text;
    this.#node.feed('hive').append({ here }, { k: 'here', x: 'here' });
  }

  // ── what peers.js tells ────────────────────────────────────────────────────

  /** Something one agent said to another: in their room when both work there, else in `talk`. */
  heard({ from, to, kind, ask, text, room: preferredRoom }) {
    if (this.#disposed) return;
    this.look();
    const body = kept(String(text ?? '').trim());
    // Each host counts its own asks.
    if (ask) ask = ask.host ? `${ask.id}@${ask.host}` : this.others?.owns(to) ? `${ask}@${this.#self}` : ask;
    for (const room of this.#roomsByActivity(preferredRoom)) {
      const a = this.#seatOf(room, from), b = this.#seatOf(room, to);
      if (a && b) return void this.#put(room, a.id, { say: body, to: [b.id], kind, ...(ask ? { ask } : {}) });
    }
    const entry = { time: Date.now(), from, to, kind, text: body, ...(ask ? { ask } : {}) };
    this.#node.feed('talk').append(entry);
    this.#store('talk.jsonl', [entry]);
  }

  /** A turn is over. What an agent says last to a person who spoke in the room belongs there. */
  ended(key, { outcome, text, wakes, why }) {
    if (this.#disposed) return;
    this.look();
    for (const [room, seat] of this.#seatsOf(key)) {
      const replyWake = wakes.some(wake => wake.room === room.id && wake.reply);
      const finished = wakes.find(wake => wake.room === room.id && wake.finish);
      // A finish review always delivers its closing summary to the person even if the reviewer posted a note mid-turn.
      if (outcome === 'completed' && replyWake && (finished || !seat.spoke) && !/^\W*pass\W*$/i.test(str(text))) this.#say(room, seat.id, text, [YOU]);
      seat.spoke = false;
      seat.refused = outcome === 'refused';
      if (outcome === 'completed') { room.opening = undefined; room.openingDone = true; }
      this.#passed(room, seat);
      if (finished) {
        if (room.finishing?.seat === seat.id && room.finishing.rev === finished.finish.rev) room.finishing = undefined;
        if (outcome === 'completed' && this.#finishRev(room) === finished.finish.rev && !this.#isFinished(room)) {
          this.#put(room, seat.id, { finished: finished.finish.count });
        }
      }
      if (outcome === 'failed' && (wakes.some(wake => wake.room === room.id) || this.#held(room, seat))) this.#trouble(room, seat, why);
      // Who stops one of them wants a say in what happens next.
      if (outcome === 'stopped' && (wakes.some(wake => wake.room === room.id) || this.#held(room, seat))) this.#pause(room, YOU);
    }
  }

  /** Its session would not take what it was woken with. */
  refused(key, wake, why) {
    if (this.#disposed) return;
    this.#saveState();
    const room = this.#rooms.get(wake.room), seat = room && !room.log.deleted && this.#seatOf(room, key);
    if (!seat) return;
    if (isDeadSessionError(why) && !wake.retriedAfresh && seat.node === this.#self) {
      this.#logger?.warn?.(`rooms: ${seat.id} session ${key} was missing (${why}); opening fresh session`);
      this.#unbind(room, seat, { markLost: true });
      room.ctx.spent = Math.max(0, room.ctx.spent - 1);
      this.#wake(room, seat, wake.promptText ?? '', {
        reply: Boolean(wake.reply),
        offer: wake.offer,
        finish: wake.finish,
        direct: wake.direct,
        files: wake.files,
        retriedAfresh: true,
      });
      return;
    }
    if (wake.finish && room.finishing?.seat === seat.id && room.finishing.rev === wake.finish.rev) room.finishing = undefined;
    this.#trouble(room, seat, why);
  }

  /** Level-triggered patrol: a local idle seat still holding a `doing` task is nudged once, then freed. */
  #checkHeld(room, seat) {
    if (this.#disposed || room.log.deleted || seat.node !== this.#self || seat.waking || seat.opening || room.resting || room.log.paused || room.committing > 0) return false;
    const key = seat.key ?? seat.handle;
    if (key && this.#peers.expects(key)) return false;
    if (seat.key && !this.#peers.free(seat.key)) return false;
    const mine = this.#holds(room, seat).filter(task => task.state === 'doing');
    if (mine.length === 0) return false;
    const held = mine.find(task => !room.nudged.has(task.rev));
    if (!held) this.#letGo(room, seat, 'it stopped without finishing');
    else {
      room.nudged.add(held.rev);
      this.#wake(room, seat, `${seat.refused ? 'The person did not allow what you wanted to do. Find another way, or ask them (work with ask). ' : ''}You still have ${held.id} "${held.title}" in ${this.#address(room)}. Go on with it and finish it (work with done), or give it back (work with drop).`);
    }
    return true;
  }

  /** An agent has nothing to do and nothing coming. */
  rested(key) {
    if (this.#disposed) return;
    this.look();
    for (const [room, seat] of this.#seatsOf(key)) {
      if (!this.#checkHeld(room, seat)) this.#offer(room);
    }
  }

  /** What a member ought to do instead of waiting, when nobody owes it an answer. */
  waiting(key) {
    const ought = this.#seatsOf(key).flatMap(([room, seat]) => {
      const held = this.#held(room, seat), free = room.log.ready().find(task => !room.offers.has(task.id) && this.#may(room, task, seat));
      return [
        ...held?.state === 'doing' ? [`${held.id} "${held.title}" is still yours: if your part is finished, say so (work with done).`] : [],
        ...free ? [`${free.id} "${free.title}" is free${held ? ' to take after that' : ': take it'} (work with take).`] : [],
        'Do not wait for the others: end your turn, and you are woken when there is something for you.',
      ];
    });
    return [...new Set(ought)].join(' ');
  }

  /** Its to-do list while it has a task is how far that task is. */
  planned(key, items) {
    if (this.#disposed) return;
    const steps = (Array.isArray(items) ? items : []).map(({ content }) => str(content).slice(0, 80)).filter(Boolean).slice(0, 12);
    if (steps.length < 2) return;
    const step = items.filter(({ status }) => status === 'completed').length;
    for (const [room, seat] of this.#seatsOf(key)) {
      const apply = () => {
        const liveSeat = room.seats.get(seat.id);
        const task = liveSeat ? this.#held(room, liveSeat) : undefined;
        if (task?.state === 'doing' && (task.step !== step || String(task.steps) !== String(steps))) {
          this.#change(room, liveSeat.id, task, { steps, step: Math.min(step, steps.length) });
        }
      };
      if (room.committing > 0) room.deferred.push(apply);
      else apply();
    }
  }

  gone(key) {
    if (this.#disposed) return;
    this.look();
    for (const [room, seat] of this.#seatsOf(key)) {
      seat.key = undefined;
      this.#passed(room, seat);
      if (room.finishing?.seat === seat.id) { room.finishing = undefined; this.#offerSoon(room); }
    }
  }

  /** Whether a local seat bound to `key` is mid-wake (opening/delivering). */
  waking(key) {
    return this.#seatsOf(key).some(([, seat]) => seat.waking > 0);
  }

  /** A closed or parked session is live again: reattach its local room seats. */
  resumed(key) {
    let reattached = false;
    for (const room of this.#rooms.values()) {
      if (room.log.deleted) continue;
      for (const seat of room.seats.values()) {
        if (seat.node === this.#self && seat.handle === key && seat.key !== key) {
          seat.key = key;
          reattached = true;
        }
      }
    }
    if (reattached) this.look();
  }

  /** Clear local seat handles referencing a deleted session so the seat starts afresh on next wake. */
  async forgetSession(key) {
    if (this.#disposed || !key) return 0;
    await this.#loaded;
    if (this.#disposed) return 0;
    const targets = [];
    for (const room of this.#rooms.values()) {
      if (room.log.deleted) continue;
      for (const seat of room.seats.values()) {
        if (seat.node === this.#self && (seat.handle === key || seat.key === key)) {
          targets.push([room, seat]);
        }
      }
    }
    if (targets.length === 0) return 0;
    const rows = [];
    for (const [room, seat] of targets) {
      if (seat.key) this.#peers.halt(seat.key, room.ctx);
      const hadHistory = room.log.all().some(record => record.say || record.add || record.task);
      Object.assign(seat, { key: undefined, handle: undefined, at: undefined, out: false, ...(hadHistory ? { lost: true } : {}) });
      this.#passed(room, seat);
      if (room.finishing?.seat === seat.id) room.finishing = undefined;
      room.told.delete(seat.id);
      rows.push({ room: room.id, seat: seat.id, handle: null, cwd: null });
    }
    await this.#store('rooms.jsonl', rows);
    this.#saveState();
    this.look();
    return targets.length;
  }

  // ── seats ──────────────────────────────────────────────────────────────────

  #address = (room, seat) => `room/${room.id}${seat ? `/${seat.id}` : ''}`;

  #roomsByActivity(preferredRoom) {
    return [...this.#rooms.values()].filter(room => !room.log.deleted).sort((a, b) => {
      if (a.id === preferredRoom) return -1;
      if (b.id === preferredRoom) return 1;
      return (b.log.all().at(-1)?.time ?? 0) - (a.log.all().at(-1)?.time ?? 0);
    });
  }

  #seatOf(room, key) {
    if (key?.startsWith(`room/${room.id}/`)) return findSeat(room.seats, key.slice(room.id.length + 6));
    return key === undefined ? undefined : [...room.seats.values()].find(seat => seat.key === key);
  }

  #seatsOf(key, preferredRoom) {
    return this.#roomsByActivity(preferredRoom).map(room => [room, this.#seatOf(room, key)]).filter(([, seat]) => seat);
  }

  /** One task as a rule; two when two hosts gave it one at the same moment. */
  #holds(room, seat) {
    return [...room.log.board().values()].filter(task => task.who === seat.id && (task.state === 'doing' || task.state === 'need'));
  }

  #held(room, seat) {
    const holds = this.#holds(room, seat);
    return holds.find(task => task.state === 'doing') ?? holds[0];
  }

  /** Its session is lost and it goes on in a new one, which knows of the room only what it is told now: everybody may know. */
  #lost(room, seat) {
    seat.lost = true;
    this.#put(room, seat.id, { afresh: true });
  }

  #bind(room, seat, key) {
    // Where it works goes with it: a session is opened again in its folder.
    const cwd = this.#peers.describe(key)?.cwd;
    Object.assign(seat, { key, handle: key, at: cwd });
    this.#store('rooms.jsonl', [{ room: room.id, seat: seat.id, handle: key, cwd }]);
    this.look();
  }

  #unbind(room, seat, { markLost = true, persist = true } = {}) {
    Object.assign(seat, { key: undefined, handle: undefined, at: undefined, out: false, ...(markLost ? { lost: true } : {}) });
    room.told.delete(seat.id);
    if (persist) this.#store('rooms.jsonl', [{ room: room.id, seat: seat.id, handle: null, cwd: null }]);
    this.#saveState();
    this.look();
  }

  /** The session behind a seat, opened or opened again when there is none. */
  async #session(room, seat) {
    if (seat.key) return seat.key;
    if (!seat.opening) {
      const seq = seat.rebindSeq ?? 0;
      const pending = (async () => {
        const cwd = await Promise.resolve(seat.at ?? seat.cwd ?? this.#peers.folder?.(room.log.about?.cwd) ?? room.log.about?.cwd);
        const initialMode = seat.mode;
        const prevHandle = seat.handle;
        const wasLost = Boolean(seat.lost);
        const key = await this.#peers.open(seat.agent, cwd, prevHandle, () => this.#lost(room, seat), initialMode ? { mode: initialMode } : undefined);
        if (this.#disposed || room.log.deleted || room.seats.get(seat.id) !== seat || (seat.rebindSeq ?? 0) !== seq) {
          throw new PeerError('seat changed while opening');
        }
        this.#bind(room, seat, key);
        if (wasLost && !prevHandle) this.#put(room, seat.id, { afresh: true });
        if (seat.mode && seat.mode !== initialMode) {
          await Promise.resolve(this.#peers.setMode(key, seat.mode))
            .then(() => this.look(), error => this.#logger?.warn?.(`rooms: ${seat.id} did not take mode ${seat.mode} (${error?.message ?? error})`));
        }
        return key;
      })().finally(() => { if (seat.opening === pending) seat.opening = undefined; });
      seat.opening = pending;
    }
    return seat.opening;
  }

  // ── keeping it going ───────────────────────────────────────────────────────

  #wake(room, seat, text, { reply = false, offer, finish, direct, files, retriedAfresh = false } = {}) {
    if (this.#disposed || room.log.paused || room.log.deleted || !room.seats.has(seat.id)) return;
    if (room.ctx.spent >= BUDGET) {
      this.#pause(room, seat.id);
      this.#say(room, seat.id, `This has gone back and forth ${BUDGET} times since you last spoke. Shall we go on?`, [YOU]);
      return;
    }
    room.ctx.spent += 1;
    const directId = direct ?? seat.direct;
    if (direct === undefined) seat.direct = undefined;
    if (seat.node !== this.#self) return void this.#toHost(room, seat.node, { wake: { seat: seat.id, text, reply, offer, finish } });
    const { haltSeq } = room;
    const seatSeq = seat.rebindSeq ?? 0;
    const halted = () => this.#disposed || room.log.deleted || room.seats.get(seat.id) !== seat || (seat.rebindSeq ?? 0) !== seatSeq || room.haltSeq !== haltSeq || room.log.paused;
    seat.waking = (seat.waking ?? 0) + 1;
    this.#session(room, seat)
      .then(async key => {
        // The room as it is when this is read, not when it was sent: the member may be busy till then.
        // An offer or finish review that no longer stands by then is dropped before delivery.
        const stale = offer !== undefined
          ? () => seat.out || room.log.paused || room.log.deleted || !room.seats.has(seat.id) || room.offers.get(offer) !== seat.id || room.log.board().get(offer)?.state !== 'open'
          : finish !== undefined
          ? () => seat.out || room.log.paused || room.log.deleted || !room.seats.has(seat.id) || this.#finishRev(room) !== finish.rev || this.#isFinished(room) || room.finishing?.rev !== finish.rev || room.finishing?.seat !== seat.id
          : () => room.log.deleted || !room.seats.has(seat.id);
        const textOf = undo => {
          const wasLost = seat.lost;
          const lost = wasLost ? 'The session you worked in here could not be opened again: this one is new. Of the room you know what follows, and what is in its folder.\n\n' : '';
          // Push directId deletion before prevTold restore so LIFO rollback restores prevTold first, then deletes directId from it.
          if (directId) undo?.push(() => room.told.get(seat.id)?.delete(directId));
          if (wasLost) {
            const prevTold = room.told.get(seat.id);
            room.told.set(seat.id, new Set(directId ? [directId] : []));
            seat.lost = false;
            undo?.push(() => { seat.lost = true; if (prevTold) room.told.set(seat.id, prevTold); else room.told.delete(seat.id); });
          }
          const body = `${lost}${text}\n\n${this.#view(room, seat, undo)}`;
          if (!undo && (wasLost || directId)) this.#saveState();
          return body;
        };
        const images = await this.#pictures(room, files);
        if (halted()) return;
        return this.#peers.wake(key, {
          text: textOf,
          promptText: text,
          stale,
          ctx: room.ctx,
          room: room.id,
          reply,
          offer,
          direct: directId,
          files,
          retriedAfresh,
          ...(finish ? { finish } : {}),
          images,
        });
      })
      .catch(error => {
        if (halted()) return;
        if (seat.key) this.#peers.unclaim?.(seat.key);
        if (directId) room.told.get(seat.id)?.delete(directId);
        if (finish && room.finishing?.seat === seat.id && room.finishing.rev === finish.rev) room.finishing = undefined;
        if ((isDeadSessionError(error?.message) || error?.code === 'not-found') && (seat.key || seat.handle) && !retriedAfresh) {
          this.#logger?.warn?.(`rooms: ${seat.id} session could not be opened (${error.message}); opening fresh session`);
          this.#unbind(room, seat, { markLost: true });
          room.ctx.spent = Math.max(0, room.ctx.spent - 1);
          this.#wake(room, seat, text, { reply, offer, finish, direct: directId, files, retriedAfresh: true });
          return;
        }
        this.#logger?.warn?.(`rooms: ${seat.id} cannot be reached (${error.message})`);
        this.#trouble(room, seat, error.message);
      })
      .finally(() => {
        seat.waking -= 1;
        if (!seat.waking && seat.key && halted()) this.#peers.unclaim?.(seat.key);
        this.#offer(room);
      });
  }

  #offerSoon(room) {
    if (this.#disposed || room.log.deleted) return;
    room.offering ??= setImmediate(() => { room.offering = undefined; this.#offer(room); });
  }

  /** A task meant for one member is that one's, unless it cannot be had: then anybody's. */
  #may(room, task, seat) {
    const owner = task.for && task.for !== seat.id ? room.seats.get(task.for) : undefined;
    return !owner || owner.out || !this.#reached(owner);
  }

  #idleSeat(room, seat) {
    if (seat.node === this.#self) {
      if (seat.waking || seat.opening) return false;
      const key = seat.key ?? seat.handle;
      if (key && this.#peers.expects(key)) return false;
      return !seat.key || this.#peers.free(seat.key);
    }
    const info = this.others?.describe(`${this.#address(room, seat)}@${seat.node}`);
    return !info?.busy && !info?.waiting;
  }

  /** Every free task to one member with nothing to do, who has not had it offered. */
  #offer(room) {
    if (this.#disposed || room.log.deleted || room.resting || room.log.paused) return;
    if (room.committing > 0) { room.offerPending = true; return; }
    for (const seat of room.seats.values()) if (seat.node === this.#self) this.#checkHeld(room, seat);
    if (!this.#leads(room)) return;
    const able = [...room.seats.values()].filter(seat => this.#reached(seat) && !seat.out), asked = new Set(room.offers.values());
    const idle = able.filter(seat => !asked.has(seat.id) && !this.#held(room, seat) && this.#idleSeat(room, seat));
    for (const task of room.log.ready()) {
      if (room.offers.has(task.id)) continue;
      const can = seat => this.#may(room, task, seat) && !room.tried.has(`${task.id} ${seat.id}`);
      const at = idle.findIndex(seat => can(seat) && !room.passed.has(`${task.id} ${seat.id}`));
      if (at < 0) {
        // Everybody let it go by and nobody is at anything: one of them has to try. If it
        // cannot either, it is the person's turn.
        const seat = idle.length === able.length && room.offers.size === 0 && !room.passed.has(task.id) ? idle.find(can) : undefined;
        if (!seat) continue;
        room.passed.add(task.id);
        this.#change(room, seat.id, task, { state: 'doing', who: seat.id });
        this.#wake(room, seat, `Nobody took ${task.id} "${task.title}" in ${this.#address(room)}, so it is yours: do it and finish it (work with done). If it cannot be done, give it back and say why (work with drop).`);
        return;
      }
      const [seat] = idle.splice(at, 1);
      room.passed.add(`${task.id} ${seat.id}`);
      room.offers.set(task.id, seat.id);
      this.#wake(room, seat, `${this.#address(room)} has work nobody is doing: ${task.id} "${task.title}". Take it (work with take: "${task.id}") and do it, or end your turn and it goes to another.`, { offer: task.id });
    }
    this.#finish(room);
  }

  #finishRev(room) {
    const tasks = [...room.log.board().values()];
    if (tasks.length === 0 || tasks.some(task => task.state !== 'done')) return undefined;
    return tasks.map(task => `${task.id}:${task.rev}`).join(',');
  }

  #isFinished(room) {
    const tasks = [...room.log.board().values()];
    if (tasks.length === 0 || tasks.some(task => task.state !== 'done')) return false;
    const fin = room.log.all().findLast(record => record.finished);
    if (!fin || fin.finished !== tasks.length) return false;
    return tasks.every(task => {
      const last = room.log.records.get(task.rev);
      return last !== undefined && before(last, fin) < 0;
    });
  }

  /** Everything is done: the first member looks at the whole and says what came of it. */
  #finish(room) {
    const rev = this.#finishRev(room);
    if (!rev || this.#isFinished(room) || room.finishing?.rev === rev) return;
    const first = [...room.seats.values()].find(seat => this.#reached(seat) && !seat.out);
    if (!first) return;
    const tasks = [...room.log.board().values()], finish = { count: tasks.length, rev };
    room.finishing = { seat: first.id, ...finish };
    const each = room.log.about.each && tasks.map(task => `## ${task.title}\n${task.result}`).join('\n\n');
    if (each) return this.#wake(room, first, `Everybody in ${this.#address(room)} has an answer of their own:\n\n${each}\n\nPut them together for the person: the conclusion in one short sentence on a line of its own, then where you all agree, where not and who is right there (check it), and what you advise.`, { reply: true, finish });
    this.#wake(room, first, `Every task in ${this.#address(room)} is done. Check that the whole holds together, put right what does not, and say last what came of it: the point in one short sentence on a line of its own, then what the person has to know.`, { reply: true, finish });
  }

  /** It cannot go on until the person speaks again: what it had is another's. */
  #trouble(room, seat, why) {
    const reason = headline(why) || 'it could not go on';
    if (room.finishing?.seat === seat.id) room.finishing = undefined;
    this.#put(room, seat.id, { trouble: reason });
    this.#letGo(room, seat, reason);
    if (this.#leads(room) && this.#openingPending(room)) this.#start(room);
  }

  #openingText(room) {
    return room.opening ?? room.log.all().find(record => record.say && record.start)?.say;
  }

  #openingPending(room) {
    return Boolean(this.#openingText(room)) && !room.resting && !room.log.paused && !room.openingDone
      && !room.log.about?.each && room.log.board().size === 0 && !room.log.all().some(record => record.say && !record.start);
  }

  /**
   * The room is told what it was opened for. Those the person has start on it are all woken
   * at once: the first of them works out the parts, the rest read up on it meanwhile and take
   * a part as soon as there is one. Without any named it is the first member alone. Whoever
   * of them cannot go on leaves it to the next, and nobody is told twice.
   */
  #start(room) {
    const openingText = this.#openingText(room);
    if (!openingText || room.log.board().size > 0 || room.log.paused) return;
    const able = [...room.seats.values()].filter(seat => this.#reached(seat) && !seat.out);
    const [first = able[0], ...along] = able.filter(seat => room.starters?.includes(seat.id));
    if (!first) return;
    const fresh = [first, ...along].filter(seat => !room.started.has(seat.id));
    const startRecord = room.log.all().find(record => record.say && record.start);
    for (const seat of fresh) {
      room.started.add(seat.id);
      if (startRecord && seat.node === this.#self) this.#tell(room, seat, startRecord.id);
    }
    const others = able.filter(seat => seat !== first).map(({ id }) => id), opening = `The person opened a room and wants this:\n\n${openingText}\n\n`;
    const also = along.length > 0 ? ` ${along.map(({ id }) => id).join(' and ')} ${along.length > 1 ? 'start' : 'starts'} on it with you and will take parts as soon as the list has some, so put them there first thing.` : '';
    const split = others.length > 0 ? ` If it splits into parts that touch different files, put them on the list (work with add) and take one; ${others.join(' and ')} will be woken for the rest.${also} If it does not, do it yourself, and before you finish have one of them look over what you did (send to ${this.#address(room)}/${others[0]}): fresh eyes see more.` : '';
    if (fresh.includes(first)) this.#wake(room, first, `${opening}Start on it.${split} Say last how you go about it or what came of it: the point in one short sentence on a line of its own, then what the person has to know.`, { reply: true });
    for (const seat of fresh) {
      if (seat !== first) this.#wake(room, seat, `${opening}${first.id} works out its parts and puts them on the list. You start on it at the same time: read up on it now, and take a part as soon as the list has one for you (work), or add one that is missing. Change no files before you have taken a part. Say last what you took and what came of it; if there was nothing for you, say only PASS.`, { reply: true });
    }
  }

  /** The turn it had for what it was offered is over. */
  #passed(room, seat) {
    for (const [task, to] of room.offers) if (to === seat.id) room.offers.delete(task);
    if (seat.offeredBy) this.#toHost(room, seat.offeredBy, { passed: seat.id });
    seat.offeredBy = undefined;
  }

  #letGo(room, seat, why) {
    for (const task of this.#holds(room, seat)) {
      // Its view is nobody else's to give.
      if (room.log.about.each) { this.#change(room, seat.id, task, { state: 'done', result: why }); continue; }
      this.#change(room, seat.id, task, { state: 'open', who: null, why, question: null, options: [], answer: null });
      room.tried.add(`${task.id} ${seat.id}`);
    }
  }

  #pause(room, by) {
    if (!room.log.paused) this.#put(room, by, { paused: true });
  }

  /** The person spoke: whatever stood still may go on. */
  #afresh(room) {
    room.ctx.spent = 0;
    room.resting = false;
    room.tried.clear();
    room.passed.clear();
    for (const seat of room.seats.values()) seat.out = false;
  }

  // ── for agents: the tool `work`, and `send` to a room ──────────────────────

  /** What `to` names in a room: undefined for the room itself, else that member's session or its address on another host. */
  async reach(to, from) {
    await this.#loaded;
    // A member is told the others' addresses with their device (`room/x/dsh@k3f9a`): the seat is the same.
    const [, rawId, named] = to.split('/'), id = stripHost(rawId), seatRef = stripHost(named);
    if (!this.#rooms.has(id) || (seatRef && !findSeat(this.#rooms.get(id).seats, seatRef))) {
      await this.#ensure(id, seatRef, hostOf(to) ?? hostOf(from));
    }
    const room = this.#known(id, from);
    if (!seatRef) return undefined;
    const seat = findSeat(room.seats, seatRef);
    if (!seat) throw new PeerError(`${this.#address(room)} has no ${seatRef}; there are ${[...room.seats.keys()].join(', ')}`);
    if (seat.node === this.#self) {
      if (room.log.paused) throw new PeerError('this room is paused');
      const { haltSeq } = room;
      const key = await this.#session(room, seat);
      if (room.haltSeq !== haltSeq || room.log.paused) {
        this.#peers.unclaim(key);
        throw new PeerError('this room was stopped');
      }
      return key;
    }
    if (!this.#reached(seat)) throw new PeerError(`${seat.id} is on ${this.others?.nameOf(seat.node) ?? 'another device'}, which is out of reach now`);
    return `${this.#address(room, seat)}@${seat.node}`;
  }

  /** The address of the member `name` means to somebody in a room with it: an agent, seat id, display name or its session handle. */
  member(key, name, preferredRoom) {
    for (const [room, me] of this.#seatsOf(key, preferredRoom)) {
      const seat = [...room.seats.values()].find(each => each !== me && (
        each.id === name || `${each.id}@${each.node}` === name
        || (each.name && (each.name === name || `${each.name}@${each.node}` === name))
        || each.agent === name || `${each.agent}@${each.node}` === name
        || each.key === name || each.handle === name
      ));
      if (seat) return this.#address(room, seat);
    }
    return undefined;
  }

  /** Local room seats whose session is closed/asleep and can be resumed by handle. */
  asleep(me) {
    const seen = new Set(), out = [];
    for (const room of this.#roomsByActivity()) {
      for (const seat of room.seats.values()) {
        if (seat.node !== this.#self || !seat.handle || seat.handle === me || seat.key === me || seen.has(seat.handle)) continue;
        seen.add(seat.handle);
        out.push({ key: seat.handle, label: seat.label, cwd: seat.at ?? seat.cwd ?? room.log.about?.cwd, room: room.id, seat: seat.id });
      }
    }
    return out;
  }

  /** How the others in the room `to` is about know this session; undefined when it is not in it. */
  nameIn(to, key) {
    const room = this.#rooms.get(stripHost(to.split('/')[1])), seat = room && this.#seatOf(room, key);
    return seat && this.#address(room, seat);
  }

  agentOf(address) {
    const [, rawId, named] = address.split('/');
    const room = this.#rooms.get(stripHost(rawId));
    return room && findSeat(room.seats, named)?.agent;
  }

  labelOf(address) {
    const [, rawId, named] = address.split('/');
    const room = this.#rooms.get(stripHost(rawId));
    return room && findSeat(room.seats, named)?.label;
  }

  async post(key, to, text, { wake = true } = {}) {
    await this.#loaded;
    const room = this.#known(stripHost(to.split('/')[1]), key);
    const { result: mentioned } = await this.#transact(room, () => {
      const seat = this.#seatOf(room, key);
      if (!seat) throw new PeerError(`you are not in ${this.#address(room)}`);
      const list = wake ? mentionsOf(text, room.seats, seat.id) : [];
      const tx = this.#stage(room.id, room);
      tx.say(seat.id, text, list);
      tx.effect(live => { const s = live.seats.get(seat.id); if (s) s.spoke = true; });
      return { target: room, tx, result: list };
    });
    if (mentioned.length > 0) return `Said. Woke ${mentioned.join(', ')} (the rest see it with the next thing they do).`;
    return 'Said. It wakes nobody; they see it with the next thing they do. To wake one, mention @<seat> or send to its address.';
  }

  #known(id, key) {
    const room = this.#rooms.get(id);
    if (!room || room.log.deleted) throw new PeerError(`there is no room/${id}${key ? '; call work to see yours' : ''}`);
    return room;
  }

  async work(key, args) {
    await this.#loaded;
    if (!str(args.room) && str(args.title)) {
      const begin = await this.#prepareBegin(key, args);
      const { room, result: { said, seatId } } = await this.#transact(null, () => {
        const tx = this.#stage(shortId());
        tx.put(begin.agent, { open: { title: begin.title.slice(0, 120), cwd: begin.cwd } });
        const me = tx.sit(begin.agent, { agent: begin.agent, label: begin.label, key: begin.key });
        for (const spec of begin.specs) tx.sit(begin.agent, spec);
        const said = this.#stageAct(tx, undefined, me, args);
        return { tx, result: { said, seatId: me.id } };
      });
      setImmediate(() => this.#offer(room));
      return `${said ? `${said}\n\n` : ''}${this.#view(room, room.seats.get(seatId))}`;
    }
    let room;
    if (str(args.room)) room = this.#known(stripHost(str(args.room).replace(/^room\//, '').split('/')[0]), key);
    else {
      const mine = this.#seatsOf(key).map(([each]) => each);
      if (mine.length === 0) return 'You are in no room. Open one with `title` and `with`.';
      if (mine.length > 1) return `You are in ${mine.map(each => `${this.#address(each)} "${each.log.about?.title}"`).join(', ')}. Say which with \`room\`.`;
      [room] = mine;
    }
    const seat = this.#seatOf(room, key);
    if (!seat) throw new PeerError(`you are not in ${this.#address(room)}`);
    let made, checked;
    if (args.done !== undefined && Array.isArray(args.made)) {
      if (args.take !== undefined) {
        const takeId = str(args.take);
        const taking = takeId ? room.log.board().get(takeId) : undefined;
        if (taking?.state === 'open' && !this.#held(room, seat)) {
          checked = { taking: true, id: taking.id, rev: taking.rev };
          made = await this.#madeOf(room, seat, args.made);
        }
      } else {
        const held = this.#held(room, seat);
        if (!held) throw new PeerError('you have no task here to finish; take one first');
        checked = { taking: false, id: held.id, rev: held.rev };
        made = await this.#madeOf(room, seat, args.made);
      }
    }
    const { result: { said, seatId } } = await this.#transact(room, () => {
      const currentSeat = this.#seatOf(room, key);
      if (!currentSeat) throw new PeerError(`you are not in ${this.#address(room)}`);
      if (checked) {
        if (checked.taking) {
          const current = room.log.board().get(checked.id);
          if (!current || current.rev !== checked.rev || current.state !== 'open' || this.#held(room, currentSeat)) {
            throw new PeerError(`${checked.id} changed while checking files; check your task before finishing`);
          }
        } else {
          const current = this.#held(room, currentSeat);
          if (current?.id !== checked.id || current.rev !== checked.rev || current.state !== 'doing') {
            throw new PeerError(`${checked.id} changed while checking files; check your task before finishing`);
          }
        }
      }
      const tx = this.#stage(room.id, room);
      const said = this.#stageAct(tx, room, currentSeat, { ...args, made });
      if (room.resting) tx.resume();
      return { target: room, tx, result: { said, seatId: currentSeat.id } };
    });
    // Its own turn goes on: the others get what is free once this call is over.
    setImmediate(() => this.#offer(room));
    return `${said ? `${said}\n\n` : ''}${this.#view(room, room.seats.get(seatId))}`;
  }

  async #prepareBegin(key, { title, with: others = [] }) {
    const { cwd, agent, label } = this.#peers.describe(key), agents = await this.#agents();
    const names = (Array.isArray(others) ? others : [others]).map(str).filter(Boolean);
    const liveKeys = new Set([key]);
    const specs = names.map(name => {
      const open = this.#peers.describe(name);
      if (open?.agent && !open.out) {
        if (open.host && open.host !== this.#self) {
          const rawLabel = agents.find(each => each.agent === open.agent && each.host === open.host)?.label ?? open.label;
          return { agent: open.agent, label: rawLabel, host: open.host };
        }
        if (liveKeys.has(name)) throw new PeerError(`${name} is already in this room`);
        liveKeys.add(name);
        return { agent: open.agent, label: open.label, key: name };
      }
      if (!agents.some(({ id }) => id === name)) throw new PeerError(`there is no ${name}; call peers to see who is here`);
      return this.#seatFor(agents, name);
    });
    return { title: str(title), cwd, agent, label, key, specs };
  }

  /** Agents that can have a seat, here and on other hosts. */
  async #agents() {
    return [...(await this.#peers.around()).agents, ...this.others?.agents() ?? []];
  }

  #seatFor(agents, name) {
    const { id, agent = id, label, host } = agents.find(each => each.id === name);
    return { agent, label, host };
  }

  #stageAct(tx, room, seat, { add = [], take, step, done, made, drop, ask, options }) {
    const said = [], board = () => tx.log.board(), address = `room/${tx.id}`;
    const mine = what => {
      const task = tx.held(seat);
      if (!task) throw new PeerError(`you have no task here to ${what}; take one first`);
      return task;
    };
    const adds = Array.isArray(add) ? add : add ? [add] : [];
    if (adds.length > 0) {
      const existing = board(), taken = new Set(existing.keys());
      const batch = adds.map(item => {
        const title = str(item?.title).slice(0, 200);
        if (!title) throw new PeerError('a task needs a title');
        const target = item.for !== undefined ? findSeat(tx.seats, item.for) : undefined;
        if (item.for !== undefined && !target) throw new PeerError(`${address} has no ${item.for}`);
        const id = nextTaskId(taken);
        taken.add(id);
        return {
          id, title,
          details: str(item.details) ? kept(str(item.details)) : undefined,
          steps: [].concat(item.steps ?? []).map(each => str(each).slice(0, 80)).filter(Boolean).slice(0, 12),
          rawNeeds: [].concat(item.needs ?? []).map(str).filter(Boolean),
          whom: target?.id,
        };
      });
      const resolveNeed = need => {
        if (existing.has(need)) return need;
        const fromBoard = [...existing.values()].find(task => task.title === need);
        if (fromBoard) return fromBoard.id;
        const fromBatch = batch.find(task => task.id === need || task.title === need);
        if (fromBatch) return fromBatch.id;
        throw new PeerError(`there is no task ${need} to wait for`);
      };
      const deps = new Map([...existing.entries()].map(([id, task]) => [id, task.needs]));
      for (const item of batch) {
        item.needs = [...new Set(item.rawNeeds.map(resolveNeed))];
        deps.set(item.id, item.needs);
      }
      // Reject dependency cycles (self or mutual forward refs) before writing any task in the batch.
      const mark = new Map();
      const visit = id => {
        const state = mark.get(id);
        if (state === 1) throw new PeerError(`task dependencies form a cycle at ${id}`);
        if (state === 2) return;
        mark.set(id, 1);
        for (const dep of deps.get(id) ?? []) visit(dep);
        mark.set(id, 2);
      };
      for (const item of batch) visit(item.id);
      for (const { id, title, details, steps, needs, whom } of batch) {
        tx.put(seat.id, { add: { id, title, ...(details ? { details } : {}), steps, needs, ...(whom ? { for: whom } : {}) } });
        said.push(`${id} is on the list.`);
      }
    }
    if (take !== undefined) {
      const task = board().get(take), held = tx.held(seat);
      if (!task) throw new PeerError(`there is no task ${take}`);
      if (held) throw new PeerError(`finish or drop ${held.id} first`);
      if (task.state !== 'open') throw new PeerError(`${take} is ${task.state === 'done' ? 'done' : `with ${task.who}`}`);
      if (!this.#may({ seats: tx.seats }, task, seat)) throw new PeerError(`${take} is for ${task.for}; leave it to it, or ask it whether it wants a hand (send to ${address}/${task.for})`);
      const waits = task.needs.filter(id => board().get(id)?.state !== 'done');
      if (waits.length > 0) throw new PeerError(`${take} waits for ${waits.join(', ')}`);
      const offer = room?.offers.get(take);
      if (offer && offer !== seat.id) throw new PeerError(`${take} is being given to ${offer}; take another, or end your turn`);
      tx.effect(live => live.offers.delete(take));
      tx.change(seat.id, task, { state: 'doing', who: seat.id });
      said.push(`${take} is yours.`);
    }
    if (step !== undefined) {
      const task = mine('report on');
      tx.change(seat.id, task, { step: Math.max(0, Math.min(task.steps.length, Math.trunc(Number(step)) || 0)) });
    }
    if (str(ask)) {
      const task = mine('ask about');
      tx.change(seat.id, task, { state: 'need', question: kept(str(ask)), options: [].concat(options ?? []).map(str).filter(Boolean).slice(0, 4) });
      said.push('The person is asked. End your turn; you are woken with the answer.');
    }
    if (done !== undefined) {
      const task = mine('finish');
      tx.change(seat.id, task, { state: 'done', step: task.steps.length, result: kept(str(done)), ...made?.kept.length ? { made: made.kept } : {} });
      // Who let something go by while this was going on may think better of it.
      tx.effect(live => live.passed.clear());
      said.push(`${task.id} is done. Take what is free, or end your turn: you are woken when there is more for you.${made?.lost.length ? ` Not found, so not listed: ${made.lost.join(', ')}.` : ''}`);
    }
    if (drop !== undefined) {
      const task = mine('drop');
      tx.change(seat.id, task, { state: 'open', who: null, why: str(drop) === task.id ? '' : headline(str(drop)), question: null, options: [], answer: null });
      tx.effect(live => live.tried.add(`${task.id} ${seat.id}`));
      said.push(`${task.id} is free again.`);
    }
    return said.join(' ');
  }

  /** The room as one member needs it: the list, and what was said since it last looked. */
  #view(room, seat, undo) {
    const { log } = room, board = log.board(), about = log.about ?? {}, ready = new Set(log.ready().map(({ id }) => id));
    const revealed = Boolean(room.finishing || this.#isFinished(room));
    const place = task => {
      const waits = task.needs.filter(id => board.get(id)?.state !== 'done'), step = task.steps.length > 0 ? `, ${task.step} of ${task.steps.length} steps` : '';
      if (task.state === 'done') return about.each && !revealed && task.who !== seat.id ? 'done; kept from you until all are' : `done by ${task.who}: ${headline(task.result) || 'nothing said'}${more(task.result) ? ` [all of it: read ${this.#address(room)}/${task.id}]` : ''}`;
      if (task.state === 'need') return `${task.who} waits for the person: ${headline(task.question)}`;
      if (task.state === 'doing') return task.who === seat.id ? `yours${step}${task.steps[task.step] ? ` (next: ${task.steps[task.step]})` : ''}${task.answer ? `. The person answered: ${task.answer}` : ''}` : `${task.who} is at it${step}`;
      const offer = room.offers.get(task.id);
      if (offer && offer !== seat.id) return `being given to ${offer}`;
      const whose = task.for ? `, for ${task.for === seat.id ? 'you' : task.for}` : '';
      return ready.has(task.id) ? `free${whose}${task.why ? ` (${task.why})` : ''}` : `free${whose} after ${waits.join(', ')}`;
    };
    const fresh = this.#fresh(room, seat, undo);
    const called = each => (each.name ? `${each.id} "${each.name}"` : each.id);
    const cwd = (seat.key && this.#peers.describe(seat.key)?.cwd) ?? about.cwd, others = [...room.seats.values()].filter(each => each !== seat), far = others.some(each => each.node !== seat.node);
    return [
      `${this.#address(room)} "${about.title}"${cwd ? `, in ${cwd}` : ''}. You are ${called(seat)}. Also here: ${others.map(each => (each.node === seat.node ? called(each) : `${called(each)} (on ${this.others?.nameOf(each.node) ?? 'another device'})`)).concat('the person').join(', ')}.${seat.name ? ' The names in quotes are what the person calls each of you.' : ''}${far ? ' Who is on another device has its own files: put what they need of yours into your words.' : ''}`,
      ...board.size > 0 ? ['Tasks:', ...[...board.values()].flatMap(task => {
        // Only who has it, or may take it now, needs the particulars.
        const mine = (task.who === seat.id && task.state !== 'done') || room.offers.get(task.id) === seat.id;
        return [`- ${task.id} "${task.title}": ${place(task)}`, ...mine && task.details ? [`  ${task.details.replaceAll('\n', '\n  ')}`] : []];
      })] : ['No tasks yet.'],
      ...fresh.length > 0 ? ['New:', ...fresh] : [],
    ].join('\n');
  }

  /** What was said in the room that this member has not been shown, a line each; it has been shown now. */
  #fresh(room, seat, undo) {
    const { fresh } = this.#unseen(room, seat), back = `read ${this.#address(room)}`;
    if (fresh.length > 0) {
      const seen = room.told.get(seat.id) ?? room.told.set(seat.id, new Set()).get(seat.id);
      const added = fresh.map(({ id }) => id);
      for (const id of added) seen.add(id);
      if (undo) undo.push(() => { const current = room.told.get(seat.id); if (current) for (const id of added) current.delete(id); });
      else this.#saveState();
    }
    // Only so much fits; what does not is named, so that nothing goes by unnoticed.
    return [
      ...fresh.length > 12 ? [`- (${fresh.length - 12} before these are not shown: ${back} to see them)`] : [],
      ...fresh.slice(-12).map(({ by, say, to, files }) => `- ${by === YOU ? 'the person' : by}${to.length > 0 && !to.includes(seat.id) ? ` to ${to.map(each => (each === YOU ? 'the person' : each)).join(', ')}` : ''}: ${headline(say)}${more(say) ? ` [all of it: ${back}]` : ''}${files?.length ? ` (with ${files.map(file => `${file.name}: ${this.#where(room, file)}`).join(', ')})` : ''}`),
    ];
  }

  #unseen(room, seat) {
    const news = room.log.all().filter(record => record.say && record.by !== seat.id && !record.kind);
    const seen = room.told.get(seat.id) ?? new Set();
    return { news, fresh: news.filter(({ id }) => !seen.has(id)) };
  }

  /** The rooms this session is in, and how much it has not seen of each. */
  mine(key) {
    return this.#seatsOf(key).map(([room, seat]) => `- ${this.#address(room)} "${room.log.about?.title}", as ${seat.id}: ${this.#unseen(room, seat).fresh.length} unread`);
  }

  /**
   * What its rooms have said since this session last saw them, for when something else
   * reaches it: an ask from one who has just told the room something is about that.
   */
  news(key, undo) {
    return this.#seatsOf(key).map(([room, seat]) => [room, this.#fresh(room, seat, undo)]).filter(([, fresh]) => fresh.length > 0)
      .map(([room, fresh]) => [`Said in ${this.#address(room)} since you last looked:`, ...fresh].join('\n')).join('\n\n') || undefined;
  }

  /** What was said in a room, oldest first, for a member that looks back. */
  read(key, address, { count = 5, before } = {}) {
    const [, rawId, named] = address.split('/');
    const room = this.#known(stripHost(rawId), key), seat = this.#seatOf(room, key);
    if (!seat) throw new PeerError(`you are not in ${this.#address(room)}`);
    // `room/x/t1abc`: one task, whole.
    const task = named ? room.log.board().get(stripHost(named)) : undefined;
    if (task) {
      const hidden = room.log.about?.each && !room.finishing && !this.#isFinished(room) && task.who !== seat.id;
      return [`${task.id} "${task.title}": ${task.state}${task.who ? `, ${task.who}` : ''}${task.for ? `, for ${task.for}` : ''}`, ...task.details ? [task.details] : [], ...task.result ? [hidden ? 'Result: kept from you until all are done.' : `Result:\n${task.result}`] : [], ...task.made?.length ? [`Made: ${task.made.map(({ path }) => path).join(', ')}`] : []].join('\n\n');
    }
    const said = room.log.all().filter(record => record.say), end = before === undefined ? said.length : said.findIndex(({ id }) => id === before);
    if (end < 0) throw new PeerError(`${this.#address(room)} has no message ${before}`);
    const shown = said.slice(Math.max(0, end - Math.min(50, Math.max(1, Number(count) || 5))), end), one = before === undefined && Number(count) === 1;
    if (shown.length === 0) return 'Nothing before that.';
    return shown.map(({ id, by, to, say }) => `#${id} ${by === YOU ? 'the person' : by}${to.length > 0 ? ` to ${to.map(each => (each === YOU ? 'the person' : each)).join(', ')}` : ''}: ${!one && say.length > 2_000 ? `${say.slice(0, 2_000)}… (${say.length} characters)` : say}`).join('\n\n');
  }

  // ── for people ─────────────────────────────────────────────────────────────

  /** `folders`: where members on other hosts work, by host. `modes`: initial permission mode per agent spec. `each`: all answer the same on their own, then one puts it together. `first`: those of `agents` that start on it at once, when it is not the first alone. */
  async open({ title, agents, cwd, folders = {}, modes = {}, each = false, first = [], text }) {
    await this.#loaded;
    const there = await this.#agents();
    if (agents.length === 0 || agents.some(name => !there.some(({ id }) => id === name))) throw new PeerError('pick agents that can be reached');
    const { room } = await this.#transact(null, () => {
      const tx = this.#stage(shortId());
      tx.put(YOU, { open: { title: (title || headline(text)).slice(0, 120), cwd, ...(each ? { each } : {}) } });
      const seats = agents.map(name => ({ ...this.#seatFor(there, name), ...(modes[name] ? { mode: modes[name] } : {}) }))
        .map(seat => tx.sit(YOU, { ...seat, cwd: folders[seat.host] }));
      const starters = each ? [] : seats.filter((seat, at) => first.includes(agents[at]));
      const said = tx.say(YOU, text, [], { start: true });
      if (said) {
        const toldIds = (starters.length > 0 ? starters : seats.slice(0, 1)).map(seat => seat.id);
        tx.effect(live => {
          for (const id of toldIds) {
            const seat = live.seats.get(id);
            if (seat) this.#tell(live, seat, said.id);
          }
        });
      }
      if (each) {
        for (const { id, label } of tx.seats.values()) {
          const { add } = tx.put(YOU, { add: { id: nextTaskId(tx.log.board()), title: label, details: kept(text), steps: [], needs: [], for: id } });
          tx.change(YOU, tx.log.board().get(add.id), { state: 'doing', who: id });
        }
      } else {
        const starterIds = starters.map(seat => seat.id);
        tx.effect(live => {
          live.opening = text;
          live.starters = starterIds;
        });
      }
      return { tx };
    });
    if (each) return room.id;
    this.#start(room);
    return room.id;
  }

  /** `files` as the channel carries them (room-files.js): they are kept here, and the record only describes them. */
  async say({ room: id, to, text, files = [] }) {
    await this.#loaded;
    const room = this.#known(id), seat = to ? findSeat(room.seats, to) : undefined;
    if (to && !seat) throw new PeerError(`there is no ${to} in this room`);
    const kept = await this.#keep(room, decodeAttachments(files));
    await this.#transact(room, () => {
      const tx = this.#stage(room.id, room);
      tx.resume();
      const targets = seat ? [seat.id] : mentionsOf(text, room.seats, YOU);
      tx.say(YOU, text, targets, kept.length > 0 ? { files: kept } : {});
      return { target: room, tx };
    });
  }

  async #keep(room, files) {
    const kept = [];
    for (const { bytes, ...file } of files) {
      const own = { id: `f${shortId()}`, ...file, size: bytes.length, host: this.#self };
      await this.#files.put(room.id, { ...own, bytes });
      kept.push(own);
    }
    return kept;
  }

  /** One file of a room, if this host has its bytes: the record of another host's does not make it ours. */
  async file({ room: id, id: fileId }) {
    await this.#loaded;
    const room = this.#known(id), file = room.log.all().flatMap(record => record.files ?? []).find(each => each.id === fileId);
    const bytes = file?.host === this.#self ? await this.#files.read(room.id, file).catch(() => undefined) : undefined;
    if (!bytes) throw new AgentError('not-found', 'this file is not on this host');
    return { name: file.name, mediaType: file.mediaType, size: file.size, data: bytes.toString('base64') };
  }

  /** Where a member works for this room. */
  async #folder(room, seat) {
    return (seat.key && this.#peers.describe(seat.key)?.cwd) || seat.cwd || await this.#peers.folder?.(room.log.about?.cwd) || room.log.about?.cwd;
  }

  /** The files a finished task made that are there: kept as [{path, size, host}] and the paths that were not. */
  async #madeOf(room, seat, paths) {
    const folder = await this.#folder(room, seat), kept = [], lost = [], seen = new Set();
    if (!folder) return { kept, lost: paths.map(String) };
    for (const raw of paths.map(str).filter(Boolean).slice(0, 12)) {
      const full = resolve(folder, raw);
      if (seen.has(full)) continue;
      seen.add(full);
      const info = await stat(full).catch(() => undefined);
      if (!info?.isFile()) { lost.push(raw); continue; }
      const inside = relative(folder, full);
      kept.push({ path: inside && !inside.startsWith('..') && !isAbsolute(inside) ? inside.split(/[\\/]/).join('/') : full, size: info.size, host: this.#self });
    }
    return { kept, lost };
  }

  /** One file a task listed as made, read from where the member works: nothing else on this host is reachable this way. */
  async made({ room: id, task: taskId, path }) {
    await this.#loaded;
    const room = this.#known(id), task = room.log.board().get(taskId), seat = task?.state === 'done' ? room.seats.get(task.who) : undefined;
    const listed = Array.isArray(task?.made) && task.made.some(each => each?.path === path && each.host === this.#self);
    const folder = listed && seat ? await this.#folder(room, seat) : undefined, full = folder ? resolve(folder, path) : undefined;
    const info = full ? await stat(full).catch(() => undefined) : undefined;
    const bytes = info?.isFile() && info.size <= FILE_LIMITS.maxFileBytes ? await readFile(full).catch(() => undefined) : undefined;
    if (!bytes || bytes.length > FILE_LIMITS.maxFileBytes) throw new AgentError('not-found', 'this file is not on this host');
    const name = path.split(/[\\/]/).pop();
    return { name, mediaType: madeType(name), size: bytes.length, data: bytes.toString('base64') };
  }

  #where(room, file) {
    return file.host === this.#self ? this.#files.path(room.id, file) : 'not on this device';
  }

  /** Where the files that came with words are, for a member that opens them by path. */
  #filesNote(room, files = []) {
    if (files.length === 0) return '';
    const lines = files.map(file => `- ${file.name} (${file.mediaType}, ${file.size} bytes): ${this.#where(room, file)}`);
    return `\n\nFiles that came with it:\n${lines.join('\n')}${files.some(file => file.width && file.host === this.#self) ? '\nPictures are also attached as images, if you can see them.' : ''}`;
  }

  /** The pictures among them, as bytes, for a member whose backend takes images. */
  async #pictures(room, files = []) {
    const pictures = await Promise.all(files.filter(file => file.width && file.host === this.#self)
      .map(file => this.#files.read(room.id, file).then(bytes => ({ name: file.name, mediaType: file.mediaType, bytes }), () => undefined)));
    return pictures.filter(Boolean);
  }

  async add({ room: id, title, to }) {
    await this.#loaded;
    const room = this.#known(id);
    await this.#transact(room, () => {
      const seat = to ? findSeat(room.seats, to) : undefined;
      const tx = this.#stage(room.id, room);
      tx.resume();
      tx.put(YOU, { add: { id: nextTaskId(tx.log.board()), title: title.slice(0, 200), steps: [], needs: [], ...(seat ? { for: seat.id } : {}) } });
      return { target: room, tx };
    });
  }

  /** Give a task to one member, also one somebody else has. */
  async assign({ room: id, task: taskId, to }) {
    await this.#loaded;
    const room = this.#known(id);
    await this.#transact(room, () => {
      const task = room.log.board().get(taskId), seat = findSeat(room.seats, to);
      if (!task || !seat || task.state === 'done') throw new PeerError('this task cannot be given to it');
      const held = this.#held(room, seat);
      if (held && held.id !== taskId) throw new PeerError(`${seat.id} is still at "${held.title}"`);
      const tx = this.#stage(room.id, room);
      tx.resume();
      tx.change(YOU, task, { state: 'doing', who: seat.id });
      return { target: room, tx };
    });
  }

  async answer({ room: id, task: taskId, text }) {
    await this.#loaded;
    const room = this.#known(id);
    await this.#transact(room, () => {
      const task = room.log.board().get(taskId);
      if (task?.state !== 'need') throw new PeerError('this is already decided');
      const tx = this.#stage(room.id, room);
      tx.resume();
      const said = tx.say(YOU, text, [task.who], { about: task.id });
      if (said && room.seats.has(task.who)) {
        tx.effect(live => {
          const seat = live.seats.get(task.who);
          if (seat) this.#tell(live, seat, said.id);
        });
      }
      tx.change(YOU, task, { state: 'doing', answer: kept(text) });
      return { target: room, tx };
    });
  }

  /** Everybody stops what they do for this room, until the person speaks again. */
  async stop({ room: id }) {
    await this.#loaded;
    const room = this.#known(id);
    await this.#transact(room, () => {
      const tx = this.#stage(room.id, room);
      tx.pause(YOU);
      return { target: room, tx };
    });
  }

  /** Change one seat's permission mode across the room, and apply it immediately if live here. */
  async setSeatMode({ room: id, seat: seatId, mode }) {
    await this.#loaded;
    const room = this.#known(id), seat = findSeat(room.seats, seatId);
    if (!seat) throw new PeerError(`there is no ${seatId} in this room`);
    const clean = str(mode);
    if (!clean) throw new PeerError('mode is required');
    const appliedKey = seat.node === this.#self ? seat.key : undefined;
    if (appliedKey) await this.#peers.setMode(appliedKey, clean);
    await this.#transact(room, () => {
      const tx = this.#stage(room.id, room);
      tx.put(YOU, { seatMode: { seat: seat.id, mode: clean } }, { applyMode: false });
      return { target: room, tx };
    });
    const liveSeat = room.seats.get(seat.id);
    if (liveSeat?.node === this.#self && liveSeat.key) {
      if (liveSeat.key !== appliedKey && liveSeat.mode === clean) {
        await this.#peers.setMode(liveSeat.key, clean);
      }
      this.look();
    }
  }

  /** Remove a member seat from a room, freeing any tasks it currently holds. */
  async removeSeat({ room: id, seat: seatId }) {
    await this.#loaded;
    const room = this.#known(id);
    await this.#transact(room, () => {
      const current = this.#known(id), seat = findSeat(current.seats, seatId);
      if (!seat) throw new PeerError(`there is no ${seatId} in this room`);
      const hadLocalBinding = seat.node === this.#self && Boolean(seat.key || seat.handle);
      const tx = this.#stage(current.id, current);
      for (const task of tx.holds(seat)) {
        if (tx.log.about?.each) tx.change(YOU, task, { state: 'done', result: 'member removed' });
        else tx.change(YOU, task, { state: 'open', who: null, why: 'member removed', question: null, options: [], answer: null });
      }
      tx.put(YOU, { seatRemove: { seat: seat.id } });
      if (hadLocalBinding) tx.rows.push({ room: current.id, seat: seat.id, handle: null, cwd: null });
      return { target: current, tx };
    });
  }

  /** Rename a seat in place without resetting its active session; empty `name` clears it. */
  async renameSeat({ room: id, seat: seatId, name } = {}) {
    await this.#loaded;
    const room = this.#known(id);
    if (typeof name !== 'string') throw new PeerError('name must be a string');
    const clean = name.trim();
    if (CONTROL_CHARS.test(clean)) throw new PeerError('name must not contain newlines or control characters');
    if (clean.includes('@')) throw new PeerError('name must not contain @');
    if (clean.length > 40) throw new PeerError('name must be 40 characters or fewer');
    await this.#transact(room, () => {
      const current = this.#known(id), seat = findSeat(current.seats, seatId);
      if (!seat) throw new PeerError(`there is no ${seatId} in this room`);
      if (clean === (seat.name ?? '')) return { target: current, tx: this.#stage(current.id, current) };
      if (clean) {
        const key = foldAscii(clean);
        for (const other of current.seats.values()) {
          if (other.id === seat.id) continue;
          if (foldAscii(other.id) === key || (other.name && foldAscii(other.name) === key)) {
            throw new PeerError(`name "${clean}" is already used in this room`);
          }
        }
      }
      const tx = this.#stage(current.id, current);
      tx.put(YOU, { seatRebind: { seat: seat.id, name: clean } });
      return { target: current, tx };
    });
  }

  /** Rebind a seat to a fresh session, another session handle, or another reachable agent. */
  async rebindSeat({ room: id, seat: seatId, agent, session, cwd, mode } = {}) {
    await this.#loaded;
    const room = this.#known(id), initial = findSeat(room.seats, seatId);
    if (!initial) throw new PeerError(`there is no ${seatId} in this room`);
    let spec;
    const cleanAgent = str(agent);
    if (cleanAgent) {
      const there = await this.#agents();
      if (!there.some(each => each.id === cleanAgent)) throw new PeerError(`there is no ${cleanAgent}; pick an agent that can be reached`);
      spec = this.#seatFor(there, cleanAgent);
    }
    const cleanSession = str(session);
    const cleanCwd = str(cwd);
    const cleanMode = str(mode);
    await this.#transact(room, () => {
      const current = this.#known(id), seat = findSeat(current.seats, seatId);
      if (!seat) throw new PeerError(`there is no ${seatId} in this room`);
      const nextNode = spec ? (spec.host ?? this.#self) : seat.node;
      const nextAgent = spec ? spec.agent : seat.agent;
      if (cleanSession && nextNode !== this.#self) {
        throw new PeerError('session handle can only be bound on the seat host');
      }
      if (cleanSession && (!cleanSession.startsWith(`${nextAgent}/`) || !cleanSession.slice(nextAgent.length + 1).trim())) {
        throw new PeerError(`session ${cleanSession} does not belong to ${nextAgent}`);
      }
      const hadLocalBinding = seat.node === this.#self && Boolean(seat.key || seat.handle);
      const tx = this.#stage(current.id, current);
      tx.put(YOU, {
        seatRebind: {
          seat: seat.id,
          ...(spec ? { agent: spec.agent, node: nextNode, label: spec.label } : {}),
          ...(cleanCwd ? { cwd: cleanCwd } : {}),
          ...(cleanMode ? { mode: cleanMode } : {}),
          reset: true,
        },
      });
      if (cleanSession) {
        const rebound = tx.seats.get(seat.id);
        if (rebound) tx.bind(rebound, cleanSession);
      } else if (hadLocalBinding) {
        tx.rows.push({ room: current.id, seat: seat.id, handle: null, cwd: null });
      }
      return { target: current, tx };
    });
  }

  /** Permanently delete a room: halt active work, drop local handles/attachments, and tombstone across hosts. */
  async delete({ room: id }) {
    await this.#loaded;
    const existing = this.#rooms.get(id);
    if (!existing) throw new PeerError(`there is no room/${id}`);
    if (existing.log.deleted) return;
    await this.#transact(existing, () => {
      if (existing.log.deleted) return { target: existing, tx: this.#stage(existing.id, existing) };
      const tx = this.#stage(existing.id, existing);
      const localBound = [...tx.seats.values()].filter(seat => seat.node === this.#self && (seat.key || seat.handle)).map(seat => seat.id);
      tx.put(YOU, { deleted: true });
      for (const seatId of localBound) tx.rows.push({ room: existing.id, seat: seatId, handle: null, cwd: null });
      return { target: existing, tx };
    });
    await this.#files.remove(id).catch(error => this.#logger?.warn?.(`rooms: cannot remove attachments for ${id} (${error.message})`));
  }
}
