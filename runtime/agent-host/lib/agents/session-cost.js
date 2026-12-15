/** Public turn identities survive log clipping and conversation resets. */
export class SessionCost {
  #ended = new Set();
  #report = null;

  accept(events) {
    for (const event of events) {
      if (event.type !== 'turn.end' || this.#ended.has(event.turn)) continue;
      this.#ended.add(event.turn);
      // CostReport is already a session amount: neither add it nor infer a price.
      if (event.cost !== undefined) this.#report = { ...event.cost };
    }
  }

  snapshot() {
    return this.#report === null ? null : { ...this.#report };
  }
}
