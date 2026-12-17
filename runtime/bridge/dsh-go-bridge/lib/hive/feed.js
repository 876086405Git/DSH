// A feed: one writer, append-only, readable from any position.
//
// An entry is [pos, body, notes?]. The notes are for the feed, not the reader, and
// unknown ones travel on untouched: `k` names a key and `x: k` supersedes every
// earlier entry with that key, so a feed keeps only what still matters (stream deltas
// share a key their final message clears; a status row clears its own). Reading "after
// p" from a compacted feed always leads to the current state.
//
// A feed that is kept on disk also marks each entry with the run of the program that
// wrote it (`b`). A disk can go back in time, and then the same position is written
// twice; but one run never writes a position twice, so position and mark together say
// whether two copies agree up to there.
import { randomBytes } from 'node:crypto';

export const newId = () => randomBytes(6).toString('base64url');
const sizes = new WeakMap();
export function sizeOf(entry) {
  if (!sizes.has(entry)) sizes.set(entry, JSON.stringify(entry).length);
  return sizes.get(entry);
}

export class Feed {
  constructor({ epoch = newId(), maxEntries = Infinity } = {}) {
    Object.assign(this, { epoch, maxEntries, head: 0, floor: 0, floorMark: undefined });
    this.entries = new Map(); // pos -> entry, in order
    this.keys = new Map(); // key -> positions still held
    this.readers = new Set();
  }

  append(body, notes) {
    const entry = [this.head + 1, body];
    if (notes) entry.push(notes);
    this.accept([entry]);
    return entry[0];
  }

  /** Entries from the writer, or from another copy of this feed. */
  accept(entries) {
    for (const entry of entries) {
      const [pos, , { k: key, x: clear } = {}] = entry;
      if (pos <= this.head) continue;
      if (clear !== undefined) { for (const old of this.keys.get(clear) ?? []) this.entries.delete(old); this.keys.delete(clear); }
      if (key !== undefined) (this.keys.get(key) ?? this.keys.set(key, []).get(key)).push(pos);
      this.entries.set(pos, entry);
      this.head = pos;
    }
    while (this.entries.size > this.maxEntries) this.trim(this.entries.keys().next().value);
    for (const reader of this.readers) reader();
  }

  /** Forget everything up to pos: a reader older than this starts over. */
  trim(pos) {
    this.floorMark = this.markAt(pos) ?? this.floorMark;
    for (const held of this.entries.keys()) { if (held > pos) break; this.entries.delete(held); }
    this.floor = Math.max(this.floor, pos);
  }

  /** The run that wrote what is at pos, or the last thing held before it. */
  markAt(pos) {
    for (let p = Math.min(pos, this.head); p > this.floor; p--) if (this.entries.has(p)) return this.entries.get(p)[2]?.b;
    return this.floorMark;
  }

  /** Whether a reader that got as far as `after` read this same feed, not one it has since diverged from. */
  agrees({ epoch, after = 0, mark }) {
    return epoch === this.epoch && (after === 0 || mark === undefined || (after <= this.head && this.markAt(after) === mark));
  }

  /** Hold nothing, as if about to be read for the first time. */
  restart(epoch, floor = 0) {
    Object.assign(this, { epoch, floor, head: floor, floorMark: undefined });
    this.entries.clear();
    this.keys.clear();
  }

  /** What is held after pos, up to about maxBytes. */
  after(pos, maxBytes = Infinity) {
    const out = [];
    let bytes = 0;
    const add = entry => { out.push(entry); bytes += sizeOf(entry); return bytes < maxBytes; };
    // Readers are nearly always at the tail: look back from there, not from the start.
    if (this.head - pos < this.entries.size) {
      for (let p = pos + 1; p <= this.head; p++) if (this.entries.has(p) && !add(this.entries.get(p))) break;
    } else {
      for (const [p, entry] of this.entries) if (p > pos && !add(entry)) break;
    }
    return out;
  }
}
