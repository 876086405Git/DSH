// A room: where agents and people do one thing together. It is nobody's.
//
// A room is the records its members wrote, and nothing else. What it looks like is
// worked out from them by the rules here, so whoever holds the same records sees the
// same room, on any device and in any order of arrival (hive/room.dart is the same).
//
//   {id, at: [clock, node], time, by, ...}  and one of
//   open: {title, cwd, each}       what it is about; the first one counts. `each`: all answer
//                                  the same on their own, then one puts it together
//   seat: {id, agent, node, label, name, cwd, mode?} somebody takes part; the first to use an id has it.
//                                  `name` is what people call this one (room-names.js)
//   seatMode: {seat, mode}         permission mode for a seat; last one in `before` order wins
//   seatRebind: {seat, agent?, node?, label?, name?, cwd?, mode?, reset?}
//                                  updates a seat's binding (or marks a fresh session); last one in `before` order wins
//   seatRemove: {seat}             a seat leaves the room; permanent tombstone for that seat id
//   say: text, to: [seat]          to nobody in particular when `to` is empty; `start` marks
//                                  what the room was opened for, `about` the task it answers
//   add: {id, title, details, steps, needs} a task; `details` is for whoever does it
//   task: id, on: rev, change      a task moves on from the state `rev` names:
//       {state: open|doing|need|done, who, steps, step, result, made, question, options, answer, why}
//       `made`, with done: [{path, size, host}] the files it produced; the bytes stay on `host`
//   paused: bool                   a person stopped everybody, or lets them go on
//   deleted: true                  a person deleted this room; once present, the room stays deleted
//   trouble: text                  why a member could not go on
//   afresh: true                   its session was lost: it goes on in a new one, knowing what the room tells it
//   finished: n                    all n tasks were done and a member was asked to look at the whole
//
// A task is a chain: each change names the one it was made on. When two were made on the
// same one, because their authors had not heard of each other, the branch that got further
// counts: finished, then longer, then earlier. Nothing is locked and nothing is lost: a
// second finished result stays beside the first.
export const before = (a, b) => a.at[0] - b.at[0] || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
const STATES = new Set(['open', 'doing', 'need', 'done']);

export class RoomLog {
  records = new Map();
  clock = 0;
  #board;

  constructor(node) {
    this.node = node;
  }

  /** A record as this node would write it now; it counts once `know` has it. */
  draft(body) {
    const at = [this.clock + 1, this.node];
    return { id: `${at[0]}.${at[1]}.${Math.random().toString(36).slice(2, 6)}`, at, time: Date.now(), ...body };
  }

  know(record) {
    if (this.records.has(record.id)) return false;
    this.records.set(record.id, record);
    this.clock = Math.max(this.clock, record.at[0]);
    this.#board = undefined;
    return true;
  }

  all() {
    return [...this.records.values()].sort(before);
  }

  get about() {
    return this.all().find(record => record.open)?.open;
  }

  get paused() {
    return this.all().findLast(record => record.paused !== undefined)?.paused ?? false;
  }

  get deleted() {
    return this.all().some(record => record.deleted === true);
  }

  seats() {
    const seats = new Map(), all = this.all();
    const removed = new Set();
    for (const { seatRemove } of all) {
      const id = typeof seatRemove === 'string' ? seatRemove : seatRemove?.seat;
      if (typeof id === 'string' && id) removed.add(id);
    }
    for (const record of all) {
      if (record.seat && typeof record.seat.id === 'string' && record.seat.id) {
        if (!removed.has(record.seat.id) && !seats.has(record.seat.id)) {
          seats.set(record.seat.id, { ...record.seat });
        }
      } else if (record.seatMode) {
        const { seat: id, mode } = record.seatMode;
        if (typeof id === 'string' && typeof mode === 'string' && mode) {
          const seat = seats.get(id);
          if (seat) seat.mode = mode;
        }
      } else if (record.seatRebind) {
        const { seat: id, agent, node, label, name, cwd, mode } = record.seatRebind;
        if (typeof id === 'string') {
          const seat = seats.get(id);
          if (seat) {
            if (typeof agent === 'string' && agent) seat.agent = agent;
            if (typeof node === 'string' && node) seat.node = node;
            if (typeof label === 'string' && label) seat.label = label;
            if (typeof name === 'string') seat.name = name;
            if (typeof cwd === 'string') seat.cwd = cwd;
            if (typeof mode === 'string' && mode) seat.mode = mode;
          }
        }
      }
    }
    return seats;
  }

  /** Tasks by id, in the order they were added. */
  board() {
    if (this.#board) return this.#board;
    const on = new Map(), adds = new Map();
    for (const record of this.all()) {
      if (record.add && !adds.has(record.add.id)) adds.set(record.add.id, record);
      if (record.on) (on.get(record.on) ?? on.set(record.on, []).get(record.on)).push(record);
    }
    /** The furthest this change was carried: its best continuation, and every finish beside it. */
    const seen = new Set();
    const follow = record => {
      seen.add(record.id);
      const ways = (on.get(record.id) ?? []).filter(next => !seen.has(next.id)).map(next => ({ next, ...follow(next) }));
      seen.delete(record.id);
      ways.sort((a, b) => b.done - a.done || b.path.length - a.path.length || before(a.next, b.next));
      const [best] = ways, finishes = ways.flatMap(way => way.finishes);
      const done = record.change?.state === 'done';
      if (done) finishes.push(record);
      return { path: [record, ...(best?.path ?? [])], done: Number(done || Boolean(best?.done)), finishes };
    };
    this.#board = new Map();
    for (const record of adds.values()) {
      const { path, finishes } = follow(record);
      const task = { steps: [], needs: [], state: 'open', who: null, step: 0, ...record.add, by: record.by };
      for (const { change, time } of path) {
        if (!change) continue;
        if (change.state === 'doing' && change.who !== undefined) task.since = time;
        const { state, ...rest } = change;
        Object.assign(task, rest);
        if (STATES.has(state)) task.state = state;
      }
      task.rev = path.at(-1).id;
      task.time = path.at(-1).time;
      task.others = finishes.filter(step => !path.includes(step)).map(step => ({ who: step.by, result: step.change.result }));
      this.#board.set(task.id, task);
    }
    return this.#board;
  }

  /** Tasks nobody has, and that wait for no other. */
  ready() {
    const board = this.board();
    return [...board.values()].filter(task => task.state === 'open' && task.needs.every(id => board.get(id)?.state === 'done'));
  }
}
