// How the agents on this host talk to each other. Nobody is in charge: every session
// has an address and the same tools (peer-tools.js), and anyone may tell, ask or
// answer anyone. A note wants no answer and wakes nobody; an ask does both.
//
// What keeps a conversation between equals from standing still:
//  - an ask belongs to what its author was doing when it asked, so asks form a tree;
//  - waiting brings whatever an agent could get on with: what it waits for, other agents'
//    asks, and an ask it had put aside once everything for that is in. What was handed over
//    is handed over again until it is answered. So of all open asks, one that waits for no
//    other is always in somebody's hands, and nothing stands still;
//  - an agent that does not wait is woken, later, with the answers to what it put aside;
//  - what an agent says last answers the ask its turn is about, once nothing it asked
//    for that is still open; an ask left unanswered says so. Every ask comes to an end.
// And from running away: each ask is charged to the person's request it goes back to.
//
// A session is driven through a driver, so a DSH session is a peer like any other. Agents on
// other hosts are reached through `others` (neighbours.js); an ask that came from there is an
// ask like any other with an `origin`, and takes part of the asker's budget with it.
const BUDGET = 20;
const WAIT_MS = 150_000;
const MAX_TEXT = 100_000;
const SHOWN = 2_000;
// An answer longer than this comes cut: whoever asked carries it in its context from then on,
// and can read the rest if the beginning does not do.
const LONG = 4_000, LONG_KEPT = 32;
const SETTLED_KEPT = 200;
/** A turn nothing was heard of for this long may have got stuck: people are told since when. */
export const STILL = 90_000;
/** What a wake says: worked out when it is read, where what it shows may have moved on since it was sent. */
const words = (wake, undo) => (typeof wake.text === 'function' ? wake.text(undo) : wake.text);
// What says which file or command a call is about; the rest may be whole files.
const ABOUT = ['file_path', 'path', 'notebook_path', 'command', 'cmd', 'pattern', 'query', 'url', 'description'];

export class PeerError extends Error {}

const isAsk = ctx => ctx?.state !== undefined;
const open = ask => ask.state === 'open';

export class Peers {
  #drivers;
  #parties = new Map(); // session key -> party
  #asks = new Map(); // id -> ask, until its author has the answer
  #long = new Map(); // id -> the whole of an answer that was cut
  #settled = new Map(); // id -> who asked, for an ask that had its answer
  #labels = new Map(); // address on another host -> what its agent is called
  #numbered = 0;
  /** A folder of this host for one another host names; undefined for the usual one. */
  folder;
  /** Where agents work at one thing together (rooms.js), when the host keeps rooms. */
  rooms;
  /** The other hosts (neighbours.js), when this one can have any. */
  others;
  #delivered = 0;
  #logger;

  /**
   * A driver runs the sessions it `owns`, whose keys are `<agent>/<session>`: `open(agent, cwd,
   * session)` opens one, or that one again, and gives its key, `deliver(key, id, text, images)` starts a turn with an input and pictures {name, mediaType, bytes}, `stop(key)` ends the
   * running one, `idle(key)`, `describe(key)` and `read(key)` tell about it, and `agents()`
   * lists who can be opened. It reports back through started/took/said/ended/gone.
   */
  constructor(drivers, { logger } = {}) {
    this.#drivers = drivers;
    this.#logger = logger;
  }

  #driver(key) {
    return this.#drivers.find(driver => driver.owns(key));
  }

  #party(key) {
    if (!this.#parties.has(key)) this.#parties.set(key, { key, inbox: [], turn: undefined, next: undefined, delivery: undefined, waiter: undefined });
    return this.#parties.get(key);
  }

  knows(key) {
    return this.#parties.has(key);
  }

  /** Whether this session has something coming or owed, so it must not be put away. */
  expects(key) {
    const party = this.#parties.get(key);
    return (party !== undefined && (party.inbox.some(item => item.kind !== 'note') || party.delivery !== undefined
      || [...this.#asks.values()].some(ask => open(ask) && (ask.from === key || ask.to === key))))
      || Boolean(this.rooms?.waking?.(key));
  }

  /** Whether this session has no running turn or pending delivery and can be evicted now and resumed when replies arrive. */
  parkable(key) {
    const party = this.#parties.get(key);
    return party !== undefined && !party.turn && !party.next && !party.delivery && !party.waiter && !party.resuming
      && !this.rooms?.waking?.(key)
      && !party.inbox.some(item => item.kind !== 'note' && !item.stale?.() && this.#replyReady(party, item));
  }

  /** Release a newly opened session's slot claim when no turn delivery will follow. */
  unclaim(key) {
    this.#driver(key)?.unclaim?.(key);
  }

  /** Whether this session is currently blocked inside a `wait` tool call. */
  waiting(key) {
    return this.#parties.get(key)?.waiter !== undefined;
  }

  /** Temporarily closed for slot pressure while preserving pending asks; resumes on demand when work arrives. */
  parked(key) {
    this.rooms?.gone(key);
    const party = this.#parties.get(key);
    if (party) party.parked = true;
  }

  // ── for rooms ──────────────────────────────────────────────────────────────

  async around({ passive = false } = {}) {
    const agents = (await Promise.all(this.#drivers.map(driver => driver.agents({ passive }).catch(() => [])))).flat();
    const sessions = this.#drivers.flatMap(driver => driver.sessions()).map(session => {
      const { doing, heard } = this.#parties.get(session.key)?.turn ?? {}, still = session.busy && !session.waiting && Date.now() - heard > STILL;
      return { ...session, ...(doing ? { doing } : {}), ...(still ? { still: heard } : {}) };
    });
    return { agents, sessions };
  }

  describe(key) {
    return this.#away(key) ? this.others.describe(key) : this.#driver(key)?.describe(key);
  }

  /** On another host. */
  #away(key) {
    return this.others?.owns(key) ?? false;
  }

  /** Nothing to do and nothing coming. */
  free(key) {
    return !this.expects(key) && !this.#parties.get(key)?.turn && Boolean(this.#driver(key)?.idle(key));
  }

  /** A session with `agent`: the one `key` names while it can be had, else a new one, of which `afresh` is told. */
  async open(agent, cwd, key, afresh, options) {
    if (key && this.describe(key)) {
      if (options?.mode) await this.setMode(key, options.mode);
      return key;
    }
    for (const driver of this.#drivers) {
      if (!(await driver.agents()).some(({ id }) => id === agent)) continue;
      if (key) try { return await (options ? driver.open(agent, cwd, key.slice(key.indexOf('/') + 1), options) : driver.open(agent, cwd, key.slice(key.indexOf('/') + 1))); } catch { afresh?.(); }
      return options ? driver.open(agent, cwd, undefined, options) : driver.open(agent, cwd);
    }
    throw new PeerError(`there is no ${agent} on this host`);
  }

  /** Change the permission mode of a live session through its driver. */
  setMode(key, mode) {
    if (this.#away(key)) return undefined;
    return this.#driver(key)?.setMode?.(key, mode);
  }

  /** Start a turn, or the next one, with words that are no other agent's. `ctx` carries the budget. */
  wake(key, wake) {
    this.#arrive(key, { kind: 'wake', ...wake });
  }

  /** Stop what this session does on `ctx`, and what is coming for it. */
  halt(key, ctx) {
    const party = this.#parties.get(key);
    if (!party) return;
    party.inbox = party.inbox.filter(item => item.ctx !== ctx);
    const about = party.turn?.ctx ?? party.delivery?.ctx;
    if (about && (about === ctx || about.root === ctx)) void Promise.resolve(this.#driver(key).stop(key)).catch(() => {});
  }

  // ── what the drivers report ────────────────────────────────────────────────

  started(key) {
    const party = this.#party(key);
    party.turn = { ctx: party.next?.ctx, wakes: party.next?.wakes ?? [], text: '', held: [], heard: Date.now() };
    party.next = undefined;
    this.rooms?.look();
  }

  /** Anything at all came from a session. */
  alive(key) {
    const turn = this.#parties.get(key)?.turn;
    if (!turn) return;
    if (Date.now() - turn.heard > STILL) this.rooms?.look();
    turn.heard = Date.now();
  }

  /** What a session waits for the person to decide changed: the hive shows it. */
  asking() {
    this.rooms?.look();
  }

  /** The person's answer to an ask of a session (asks.js), by the driver that owns it. */
  answer(key, ask, answer) {
    return this.#driver(key)?.answer?.(key, ask, answer);
  }

  /** An input is in the running turn, or in the one about to start. */
  took(key, id) {
    const party = this.#parties.get(key);
    if (party?.delivery?.id !== id) return;
    if (party.turn) Object.assign(party.turn, { ctx: party.delivery.ctx, wakes: party.delivery.wakes }); else party.next = party.delivery;
    party.delivery = undefined;
  }

  /** A queued delivery the driver dropped before it ran (e.g. ACP queue discarded on interrupt). */
  dropped(key, id, reason = 'it was discarded') {
    const party = this.#parties.get(key);
    if (party?.delivery?.id !== id) return;
    party.delivery.fail(reason);
  }

  /** The call a session makes right now, for people to follow: its name and what it is about. */
  doing(key, name, argsJson, title) {
    const turn = this.#parties.get(key)?.turn;
    // What it says to others is told as that.
    if (!turn || /^(mcp__peers__|peers)/.test(title ?? name) || name.startsWith('mcp__peers__')) return;
    let args; try { args = JSON.parse(argsJson); } catch { /* not whole: the name will do */ }
    const about = Object.fromEntries(ABOUT.filter(part => typeof args?.[part] === 'string' && args[part]).map(part => [part, args[part].slice(0, 200)]));
    turn.doing = { name, args: about, ...(title ? { title: title.slice(0, 200) } : {}) };
    this.rooms?.look();
  }

  /** Its own to-do list, as `[{content, status}]`. */
  planned(key, items) {
    if (this.#parties.has(key)) this.rooms?.planned(key, items);
  }

  said(key, text) {
    const turn = this.#parties.get(key)?.turn;
    if (turn && text.trim()) turn.text = text;
  }

  /** `outcome`: completed, stopped (somebody ended it), refused (it was not allowed to go on) or failed. */
  ended(key, outcome = 'completed', why) {
    const party = this.#parties.get(key);
    if (!party?.turn) return;
    const { turn } = party;
    party.turn = undefined;
    this.#release(party, undefined);
    const pendingFor = ctx => ctx !== undefined && (
      [...this.#asks.values()].some(ask => open(ask) && ask.from === key && ask.ctx === ctx)
      || party.inbox.some(({ kind, ask }) => kind === 'reply' && ask.ctx === ctx)
    );
    for (const ask of turn.held) {
      if (!open(ask)) continue;
      if (outcome === 'stopped') {
        for (const child of [...this.#asks.values()]) if (open(child) && child.from === key && child.ctx === ask) this.#withdraw(child);
        this.#settle(ask, 'stopped', why);
      } else if (outcome !== 'completed') this.#settle(ask, outcome, why);
      // Keep a held ask open when this turn launched sub-asks for it; #aside/#deliver wakes it once answers arrive.
      else if (!pendingFor(ask)) this.#settle(ask, 'unanswered');
    }
    const mine = [...this.#asks.values()].filter(ask => open(ask) && ask.from === key && ask.ctx === turn.ctx && turn.ctx !== undefined);
    // Who stops an agent stops what it set going.
    if (outcome === 'stopped') for (const ask of mine) this.#withdraw(ask);
    if (isAsk(turn.ctx) && open(turn.ctx)) {
      if (outcome !== 'completed') this.#settle(turn.ctx, outcome, why);
      else if (mine.length === 0 && !party.inbox.some(({ kind, ask }) => kind === 'reply' && ask.ctx === turn.ctx)) this.#settle(turn.ctx, 'answered', turn.text);
    }
    this.rooms?.ended(key, { outcome, text: turn.text, wakes: turn.wakes, why });
    this.#deliver(party);
  }

  gone(key) {
    this.rooms?.gone(key);
    const party = this.#parties.get(key);
    if (!party) return;
    this.#parties.delete(key);
    this.#release(party, undefined);
    for (const ask of this.#asks.values()) {
      if (ask.to === key && open(ask)) this.#settle(ask, 'failed', 'its session ended');
      else if (ask.from === key) this.#withdraw(ask);
    }
  }

  // ── the tools ──────────────────────────────────────────────────────────────

  /** One tool call by the session `key`; the text the agent gets back. */
  async call(key, tool, args = {}, signal) {
    signal?.throwIfAborted();
    const party = this.#party(key);
    party.turn ??= { ctx: party.next?.ctx, wakes: party.next?.wakes ?? [], text: '', held: [], heard: Date.now() };
    switch (tool) {
      case 'peers': return this.#list(key);
      case 'send': return this.#send(party, args, signal);
      case 'wait': return this.#wait(party, args, signal);
      case 'read': return this.#read(key, args);
      case 'work': if (this.rooms) return this.rooms.work(key, args); // falls through
      default: throw new PeerError(`unknown tool ${tool}`);
    }
  }

  async #list(me) {
    const agents = [...(await Promise.all(this.#drivers.map(driver => driver.agents()))).flat(), ...this.others?.agents() ?? []];
    const sessions = this.#drivers.flatMap(driver => driver.sessions()).filter(({ key }) => key !== me);
    const liveKeys = new Set([me, ...sessions.map(({ key }) => key)]);
    const asleep = (this.rooms?.asleep?.(me) ?? []).filter(({ key }) => !liveKeys.has(key));
    const remoteSessions = this.others?.sessions?.() ?? [];
    const rooms = this.rooms?.mine(me) ?? [];
    const lines = [`You are ${me}${this.rooms?.self ? `, on the device ${this.rooms.self}` : ''}.`, ...rooms.length > 0 ? ['', 'Rooms you are in (send to one to tell everybody in it, read it to look back):', ...rooms] : [], '', 'Agents you can start something new with (send to the name):',
      ...agents.map(({ id, label, on }) => `- ${id}: ${label}${on ? `, on ${on}: it has its own files` : ''}`)];
    if (sessions.length > 0 || asleep.length > 0) lines.push('', 'Conversations already open here (send to the address):',
      ...sessions.map(({ key, label, title, cwd, busy }) => `- ${key}: ${label}${title ? `, "${title}"` : ''}, in ${cwd}, ${busy ? 'working' : 'idle'}`),
      ...asleep.map(({ key, label, cwd, room, seat }) => `- ${key}: ${label}${cwd ? `, in ${cwd}` : ''}, asleep (room/${room}/${seat})`));
    if (remoteSessions.length > 0) lines.push('', 'Conversations open on other devices (send to the address):',
      ...remoteSessions.map(({ key, label, title, cwd, busy, on }) => `- ${key}: ${label}, on ${on}${title ? `, "${title}"` : ''}${cwd ? `, in ${cwd}` : ''}, ${busy ? 'working' : 'idle'}`));
    return lines.join('\n');
  }

  async #send(party, { to, folder, message, reply_to: replyTo, expect_reply: expectReply = true, cancel }, signal) {
    if (cancel !== undefined) {
      const ask = this.#asks.get(cancel);
      if (ask?.from !== party.key) throw new PeerError(`you have no ask ${cancel}`);
      this.#withdraw(ask);
      return `${cancel} is withdrawn.`;
    }
    if (typeof message !== 'string' || !message.trim()) throw new PeerError('message is empty');
    if (message.length > MAX_TEXT) throw new PeerError(`message is longer than ${MAX_TEXT} characters; put it in a file and name the file`);
    if (replyTo !== undefined) {
      const ask = this.#asks.get(replyTo);
      const from = ask && !open(ask) ? ask.from : this.#settled.get(replyTo);
      if (from) throw new PeerError(`${replyTo} has had its answer. To add something, send to "${from}" with expect_reply: false`);
      if (ask?.to !== party.key) throw new PeerError(`nobody asked you ${replyTo}`);
      this.#settle(ask, 'answered', message);
      return `${replyTo} is answered, back to ${this.#name(ask.from)}.`;
    }
    if (typeof to !== 'string' || !to) throw new PeerError('say whom it is for (`to`), or which ask it answers (`reply_to`)');
    const { turn } = party, activeRoom = turn.ctx?.room;
    // Capture the causal stack before opening a room member or resuming a session.
    const ctx = turn.held.findLast(open) ?? (turn.ctx ??= { spent: 0 }), root = ctx.root ?? ctx;
    const checkSender = key => {
      const current = this.#parties.get(party.key) === party && party.turn === turn;
      if (current && !signal?.aborted && ctx.state !== 'withdrawn') return;
      if (key && !this.#away(key)) this.unclaim(key);
      signal?.throwIfAborted();
      throw new PeerError('this turn is over');
    };
    // `codex` is the one in the room, not another who knows nothing of it.
    to = this.rooms?.member(party.key, to, activeRoom) ?? to;
    let as, member; // how the room both are in names the sender and recipient
    if (this.rooms && to.startsWith('room/')) {
      member = await this.rooms.reach(to, party.key);
      checkSender(member);
      if (member === undefined) return this.rooms.post(party.key, to, message, { wake: expectReply });
      if (this.#away(member)) as = this.rooms.nameIn(to, party.key);
      to = member;
    }
    if (to === party.key) throw new PeerError('that is you');
    const limit = root.limit ?? BUDGET, away = this.#away(to);
    if (expectReply && root.spent + (root.lent ?? 0) >= limit) {
      if (member && !away) this.unclaim(member);
      throw new PeerError(`this request has already led to ${limit} asks between agents. Stop here, and tell the person how far you got and what is left.`);
    }
    // Reserve against parallel sends without counting an unfinished open as a room wake.
    let key;
    if (expectReply) root.lent = (root.lent ?? 0) + 1;
    try {
      key = await this.#reach(to, party.key, folder);
      checkSender(key);
    } finally {
      if (expectReply) root.lent -= 1;
    }
    const item = { from: party.key, as, text: message };
    if (!expectReply) {
      this.rooms?.heard({ ...item, to: key, kind: 'note', room: activeRoom });
      if (away) this.others.note({ ...item, to: key }, folder);
      else {
        this.#arrive(key, { kind: 'note', ...item });
        this.#driver(key)?.unclaim?.(key);
      }
      return `Left for ${this.#name(key)}; it will see it when it next works.`;
    }
    root.spent += 1;
    const ask = { id: `a${++this.#numbered}`, ...item, to: key, ctx, root, state: 'open' };
    this.#asks.set(ask.id, ask);
    this.rooms?.heard({ ...item, to: key, kind: 'ask', ask: ask.id, room: activeRoom });
    if (away) {
      // Escrow half of remaining budget in `root.lent` (separate from `root.spent`) so in-flight asks never prematurely pause a room.
      ask.lent = Math.floor((limit - (root.spent + (root.lent ?? 0))) / 2);
      root.lent = (root.lent ?? 0) + ask.lent;
      this.#remember(key, this.describe(key).label);
      this.others.ask(ask, folder);
    } else this.#arrive(key, { kind: 'ask', ask });
    return `${ask.id} is with ${this.#name(key)}. Call wait if you need the answer now; otherwise end your turn and you will be woken with it.`;
  }

  /** An address as it is, or a new session with an agent: in `folder`, else where its caller works. */
  async #reach(to, from, folder) {
    if (this.describe(to)) return to;
    const fallbackCwd = folder ?? (from && this.describe(from)?.cwd);
    if (!this.#away(to) && to.includes('/')) {
      const resumed = await this.#driver(to)?.resume?.(to, folder, fallbackCwd, from);
      if (resumed) {
        this.rooms?.resumed?.(resumed);
        return resumed;
      }
    }
    for (const driver of this.#drivers) {
      if (!(await driver.agents()).some(({ id }) => id === to)) continue;
      return driver.open(to, fallbackCwd, undefined, from ? { requesterKey: from } : undefined);
    }
    throw new PeerError(`there is no ${to}; call peers to see who is here`);
  }

  #wait(party, { seconds } = {}, signal) {
    if (party.waiter) throw new PeerError('this session is already waiting');
    const { turn } = party, held = turn.held.findLast(open), active = held ?? turn.ctx;
    if (held) {
      const waitingOnSub = [...this.#asks.values()].some(ask => open(ask) && ask.from === party.key && ask.ctx === held)
        || party.inbox.some(item => item.kind === 'reply' && item.ask.ctx === held);
      if (!waitingOnSub) return this.#asked(held, 'You have not answered this yet:');
    }
    const ready = this.#take(party);
    if (ready) return ready;
    const coming = [...this.#asks.values()].filter(ask => open(ask) && ask.from === party.key && (ask.ctx === active || ask.ctx === turn.ctx));
    if (coming.length === 0) return ['Nothing you asked for in this turn is still open.', this.rooms?.waiting(party.key)].filter(Boolean).join(' ');
    const limit = Math.min(WAIT_MS, Math.max(1, Number(seconds) || WAIT_MS / 1000) * 1000);
    return new Promise((resolve, reject) => {
      const abort = () => { this.#release(party, undefined, true); reject(signal.reason); };
      const timer = setTimeout(() => this.#release(party, `Still waiting for ${coming.filter(open).map(ask => `${ask.id} (${this.#name(ask.to)}: ${this.#stateOf(ask.to)})`).join(', ')}. Call wait again, or end your turn: you will be woken with the answer.`), limit);
      timer.unref?.();
      party.waiter = { resolve, stop: () => { clearTimeout(timer); signal?.removeEventListener('abort', abort); } };
      signal?.addEventListener('abort', abort, { once: true });
      this.#driver(party.key)?.waitingChanged?.();
    });
  }

  /** What the one an ask is with is at, so whoever waits can tell slow from stuck. */
  #stateOf(key) {
    const known = this.describe(key), turn = this.#parties.get(key)?.turn;
    if (!known) return 'gone';
    if (known.out) return 'its device cannot be reached right now';
    if (known.waiting) return 'waits for the person to allow or answer something';
    const still = known.still ?? (known.busy && turn && Date.now() - turn.heard > STILL ? turn.heard : undefined), doing = turn?.doing ?? known.doing;
    if (still) return `silent for ${Math.round((Date.now() - still) / 60_000)} min`;
    if (doing) return `working, now at ${doing.title ?? doing.name}`;
    return known.busy || turn ? 'working' : 'has not started on it yet';
  }

  #release(party, text, silent = false) {
    const { waiter } = party;
    if (!waiter) return;
    party.waiter = undefined;
    waiter.stop();
    if (!silent) waiter.resolve(text ?? 'This turn is over.');
  }

  /** What has arrived for the running turn, as text; undefined when nothing has. */
  #take(party) {
    const { turn } = party, active = turn.held.findLast(open) ?? turn.ctx, parts = [], inbox = party.inbox.filter(item => !item.stale?.());
    const ask = inbox.find(item => item.kind === 'ask');
    party.inbox = inbox.filter(item => {
      if (item.kind === 'note') parts.push(this.#noted(item));
      else if (item.kind === 'wake' && item.ctx === turn.ctx) { turn.wakes.push(item); parts.push(words(item)); }
      else if (item.kind === 'reply' && (item.ask.ctx === active || item.ask.ctx === turn.ctx)) parts.push(this.#answered(item.ask));
      else if (item === ask) { turn.held.push(ask.ask); parts.push(this.#asked(ask.ask, 'While you wait, you are asked:')); } else return true;
      return false;
    });
    if (parts.length === 0) parts.push(...this.#aside(party));
    if (parts.length > 0) parts.push(...[this.rooms?.news(party.key)].filter(Boolean));
    return parts.length > 0 ? parts.join('\n\n') : undefined;
  }

  /** An ask put aside earlier that now has all its answers: somebody may be waiting for it. */
  #aside(party) {
    const ready = party.inbox.find(({ kind, ask }) => kind === 'reply' && isAsk(ask.ctx) && open(ask.ctx)
      && ![...this.#asks.values()].some(other => open(other) && other.ctx === ask.ctx));
    if (!ready) return [];
    const { ctx } = ready.ask, parts = [];
    party.inbox = party.inbox.filter(item => {
      if (item.kind !== 'reply' || item.ask.ctx !== ctx) return true;
      parts.push(this.#answered(item.ask));
      return false;
    });
    party.turn.held.push(ctx);
    return [`Meanwhile, for ${ctx.id}, which you had put aside:`, ...parts, this.#asked(ctx, 'You can answer it now:')];
  }

  async #read(key, { from, count = 5, before } = {}) {
    if (this.#long.has(from)) return this.#long.get(from);
    if (typeof from === 'string' && /^a\d+$/.test(from)) {
      const ask = this.#asks.get(from);
      if (ask) throw new PeerError(open(ask) ? `${from} has not been answered yet` : `${from} is waiting to be delivered; call wait to receive it`);
      if (this.#settled.has(from)) throw new PeerError(`${from} was not cut (or is no longer kept); read only holds recent answers that came cut`);
      throw new PeerError(`there is no cut answer for ${from}; read only holds recent answers that came cut`);
    }
    if (this.rooms && typeof from === 'string' && from.startsWith('room/')) return this.rooms.read(key, from, { count, before });
    if (typeof from === 'string' && this.#away(from)) throw new PeerError(`${from} is on another device; ask it instead`);
    const read = typeof from === 'string' ? await this.#driver(from)?.read(from) : undefined;
    if (!read) throw new PeerError(`there is no conversation ${from}; call peers to see which there are`);
    const end = before === undefined ? read.length : read.findIndex(item => item.id === before);
    if (end < 0) throw new PeerError(`${from} has no message ${before}`);
    const shown = read.slice(Math.max(0, end - Math.min(50, Math.max(1, Number(count) || 5))), end);
    if (shown.length === 0) return 'Nothing before that.';
    const one = before === undefined && Number(count) === 1;
    return shown.map(({ id, who, text }) => `#${id} ${who}: ${!one && text.length > SHOWN ? `${text.slice(0, SHOWN)}… (${text.length} characters)` : text}`).join('\n\n');
  }

  // ── delivery ───────────────────────────────────────────────────────────────

  #arrive(key, item) {
    const party = this.#party(key);
    party.inbox.push(item);
    if (party.waiter) {
      const text = this.#take(party);
      if (text) this.#release(party, text);
    } else this.#deliver(party);
  }

  /** Batch sibling replies for the same ctx until all parallel sub-asks settle, unless any failed/stopped/unanswered. */
  #replyReady(party, item) {
    if (item.kind !== 'reply') return true;
    const ctx = item.ask.ctx;
    const sibling = party.inbox.filter(each => each.kind === 'reply' && each.ask.ctx === ctx);
    if (sibling.some(({ ask }) => ask.state !== 'answered')) return true;
    return ![...this.#asks.values()].some(other => open(other) && other.from === party.key && other.ctx === ctx);
  }

  /** Wake an idle agent for one thing: an ask, or the answers to what it had put aside. */
  #deliver(party) {
    const driver = this.#driver(party.key);
    if (!driver || party.turn || party.next || party.delivery) return;
    party.inbox = party.inbox.filter(item => !item.stale?.() && (item.kind !== 'reply' || !isAsk(item.ask.ctx) || open(item.ask.ctx)));
    const first = party.inbox.find(item => item.kind !== 'note' && this.#replyReady(party, item));
    if (party.parked) {
      if (driver.describe(party.key)) { party.parked = false; this.rooms?.resumed?.(party.key); }
      else {
        if (first && !party.resuming && driver.resume) {
          party.resuming = Promise.resolve(driver.resume(party.key)).then(reopened => {
            party.resuming = undefined;
            if (!reopened) return this.gone(party.key);
            party.parked = false;
            this.rooms?.resumed?.(reopened);
            this.#deliver(party);
          }, () => { party.resuming = undefined; this.gone(party.key); });
        }
        return;
      }
    }
    if (!driver.idle(party.key)) return;
    if (!first) { driver.unclaim?.(party.key); if (!this.expects(party.key)) this.rooms?.rested(party.key); return; }
    const ctx = first.kind === 'ask' ? first.ask : first.kind === 'wake' ? first.ctx : first.ask.ctx, parts = [], wakes = [], undo = [];
    party.inbox = party.inbox.filter(item => {
      if (item.kind === 'note') parts.push(this.#noted(item));
      else if (item.kind === 'wake' && item.ctx === ctx) { wakes.push(item); parts.push(words(item, undo)); } else if (item.kind === 'reply' && item.ask.ctx === ctx) parts.push(this.#answered(item.ask));
      else if (item === first) parts.push(this.#asked(first.ask)); else return true;
      return false;
    });
    const left = [...this.#asks.values()].filter(ask => open(ask) && ask.from === party.key && ask.ctx === ctx);
    if (first.kind === 'reply' && left.length > 0) parts.push(`Still open: ${left.map(ask => `${ask.id} (${this.#name(ask.to)})`).join(', ')}.`);
    // A wake from a room brings the room with it; anything else brings what the rooms said meanwhile.
    if (first.kind !== 'wake') parts.push(...[this.rooms?.news(party.key, undo)].filter(Boolean));
    const delivery = party.delivery = { id: `peer-${++this.#delivered}-${Date.now().toString(36)}`, ctx, wakes, fail: undefined };
    const fail = reason => {
      if (party.delivery !== delivery) return;
      party.delivery = undefined;
      for (let i = undo.length - 1; i >= 0; i--) undo[i]();
      this.#logger?.warn?.(`peers: ${party.key} did not take a message (${reason})`);
      if (isAsk(ctx) && open(ctx)) this.#settle(ctx, 'failed', reason);
      for (const wake of wakes) this.rooms?.refused(party.key, wake, reason);
      this.#deliver(party);
    };
    delivery.fail = fail;
    // Pictures that came with a wake go on as images; a driver whose agent cannot see them leaves them to the paths in the words.
    driver.deliver(party.key, delivery.id, parts.join('\n\n'), wakes.flatMap(wake => wake.images ?? [])).then(({ accepted, reason }) => {
      if (!accepted) fail(reason ?? 'it was refused');
      else if (undo.length > 0 || wakes.length > 0) this.rooms?.delivered?.(party.key);
    }, error => fail(error.message));
  }

  /** Try again for a session that has come to rest on its own. */
  rested(key) {
    const party = this.#parties.get(key);
    if (party) this.#deliver(party);
  }

  #settle(ask, state, text = '') {
    ask.state = state;
    ask.answer = text;
    // What is said on another host is told there.
    if (!this.#away(ask.to)) this.rooms?.heard({ from: ask.to, to: ask.from, kind: state === 'answered' ? 'answer' : 'silent', ask: ask.origin ?? ask.id, text, room: ask.root?.room });
    if (ask.origin) { this.#asks.delete(ask.id); this.others.answer(ask); return; }
    if (!this.#parties.has(ask.from)) return void this.#asks.delete(ask.id);
    this.#arrive(ask.from, { kind: 'reply', ask });
  }

  #returnLent(ask, used = 0) {
    if (!ask.lent) return;
    ask.root.lent = Math.max(0, (ask.root.lent ?? 0) - ask.lent);
    ask.root.spent += Math.min(ask.lent, Math.max(0, Number(used) || 0));
    ask.lent = 0;
  }

  /** Take an ask back, and what was set going for it. */
  #withdraw(ask) {
    if (!open(ask)) return;
    ask.state = 'withdrawn';
    this.#asks.delete(ask.id);
    this.#returnLent(ask, 0);
    for (const child of [...this.#asks.values()]) if (child.ctx === ask) this.#withdraw(child);
    if (this.#away(ask.to)) this.others.withdraw(ask);
    else {
      const party = this.#parties.get(ask.to);
      if (party) {
        party.inbox = party.inbox.filter(item => item.ask !== ask);
        if (party.turn?.ctx === ask || party.delivery?.ctx === ask) void Promise.resolve(this.#driver(ask.to).stop(ask.to)).catch(() => {});
      }
    }
    const asker = this.#parties.get(ask.from);
    if (asker) this.#deliver(asker);
  }

  // ── from and to other hosts (neighbours.js) ────────────────────────────────

  /** Somebody there asks; where it went. */
  async asked({ origin, from, label, to, folder, text, limit }) {
    const key = await this.#received(from, label, to, folder), root = { spent: 0, limit };
    const ask = { id: `a${++this.#numbered}`, from, text, to: key, ctx: root, root, state: 'open', origin };
    this.#asks.set(ask.id, ask);
    this.#arrive(key, { kind: 'ask', ask });
    return to.startsWith('room/') ? to.split('@')[0] : key;
  }

  async noted({ from, label, to, folder, note }) {
    this.#arrive(await this.#received(from, label, to, folder), { kind: 'note', from, text: note });
  }

  async #received(from, label, to, folder) {
    this.#remember(from, label);
    return this.#reach(to.startsWith('room/') ? await this.rooms.reach(to, from) : to, undefined, await this.folder?.(folder));
  }

  /** What it is called, for when its host is gone. */
  #remember(address, label) {
    this.#labels.set(address, label);
    if (this.#labels.size > SETTLED_KEPT) this.#labels.delete(this.#labels.keys().next().value);
  }

  opened(id, to) {
    const ask = this.#asks.get(id);
    if (!ask) return;
    ask.to = to;
    this.#remember(to, this.describe(to)?.label);
  }

  answered(id, host, { state, text, spent }) {
    const ask = this.#asks.get(id);
    if (!ask || !open(ask) || !ask.to.endsWith(`@${host}`)) return;
    this.#returnLent(ask, spent);
    this.#settle(ask, state, text);
  }

  withdrawn(host, id) {
    for (const ask of this.#asks.values()) if (ask.origin?.host === host && ask.origin.id === id) this.#withdraw(ask);
  }

  /** A host is gone with everything that ran there. */
  lost(host, why) {
    for (const ask of [...this.#asks.values()]) {
      if (!open(ask)) continue;
      if (ask.origin?.host === host) this.#withdraw(ask);
      else if (ask.to.endsWith(`@${host}`)) { this.#returnLent(ask, 0); this.#settle(ask, 'failed', why); }
    }
  }

  // ── words ──────────────────────────────────────────────────────────────────

  #name(key) {
    const label = this.describe(key)?.label ?? this.#labels.get(key);
    return label ? `${label} (${key})` : key;
  }

  #noted({ from, text }) {
    return `A note from ${this.#name(from)}:\n${text}`;
  }

  #asked(ask, lead) {
    const how = lead
      ? `Answer with send(reply_to: "${ask.id}") before you go on.`
      : `What you say last in this turn goes back as the answer; begin with its point in one line. To answer by tool, call send(reply_to: "${ask.id}"); only call send(to: "${ask.from}") when asking a question back.`;
    return `${lead ? `${lead}\n\n` : ''}${ask.id} from ${this.#name(ask.from)}, another agent working for the same person:\n\n${ask.text}\n\n${how}`;
  }

  #cut({ id, answer }) {
    if (answer.length <= LONG) return answer;
    this.#long.set(id, answer);
    if (this.#long.size > LONG_KEPT) this.#long.delete(this.#long.keys().next().value);
    const line = answer.lastIndexOf('\n', LONG);
    return `${answer.slice(0, line > LONG / 2 ? line : LONG).trimEnd()}\n\n… (cut; read(from: "${id}") gives all ${answer.length} characters)`;
  }

  #answered(ask) {
    this.#asks.delete(ask.id);
    this.#settled.set(ask.id, ask.from);
    if (this.#settled.size > SETTLED_KEPT) this.#settled.delete(this.#settled.keys().next().value);
    const who = this.#name(ask.to);
    switch (ask.state) {
      case 'answered': return `${who} answered ${ask.id}:\n\n${this.#cut(ask) || '(it finished without saying anything)'}`;
      case 'unanswered': return `${who} ended its turn without answering ${ask.id}.`;
      case 'stopped': return `${who} was stopped before it could answer ${ask.id}.`;
      default: return `${who} could not answer ${ask.id}: ${ask.answer || ask.state}`;
    }
  }
}
