// What sessions agents open for each other start with: the model, mode and effort the
// person picked for new chats with that agent. The App keeps those; it tells them here, so
// that nobody is asked for every step by an agent they let work on its own elsewhere.
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

const PARTS = ['model', 'mode', 'effort'];

export class PeerDefaults {
  #file;
  #all; // a promise of agent -> { model, mode, effort }
  #writing = Promise.resolve();
  #seq = 0;

  constructor(dataRoot) {
    this.#file = join(dataRoot, 'hive', 'defaults.json');
  }

  #read() {
    return this.#all ??= readFile(this.#file, 'utf8').then(text => clean(JSON.parse(text))).catch(() => ({}));
  }

  async of(agent) {
    return (await this.#read())[agent] ?? {};
  }

  /** Agents not named keep what they have. */
  async keep(defaults) {
    const before = await this.#read(), all = { ...before, ...clean(defaults) };
    if (JSON.stringify(all) === JSON.stringify(before)) return;
    this.#all = Promise.resolve(all);
    const snapshot = JSON.stringify(all);
    const op = this.#writing.then(async () => {
      await mkdir(dirname(this.#file), { recursive: true, mode: 0o700 });
      const tmp = `${this.#file}.${process.pid}.${++this.#seq}.tmp`;
      await writeFile(tmp, snapshot, { mode: 0o600 });
      await rename(tmp, this.#file);
    });
    this.#writing = op.catch(() => {});
    await op;
  }

  get pending() {
    return this.#writing;
  }
}

const clean = defaults => Object.fromEntries(
  Object.entries(defaults ?? {})
    .filter(([, picked]) => picked && typeof picked === 'object' && !Array.isArray(picked))
    .map(([agent, picked]) => [agent,
      Object.fromEntries(PARTS.filter(part => typeof picked[part] === 'string' && picked[part] && picked[part].length <= 512).map(part => [part, picked[part]]))]),
);
