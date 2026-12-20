// What sessions agents open for each other start with: the model, mode and effort the
// person picked for new chats with that agent. The App keeps those; it tells them here, so
// that nobody is asked for every step by an agent they let work on its own elsewhere.
import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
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
  keep(defaults) {
    const op = this.#writing.then(async () => {
      const before = await this.#read(), all = { ...before, ...clean(defaults) };
      const snapshot = JSON.stringify(all);
      if (snapshot === JSON.stringify(before)) return;
      await mkdir(dirname(this.#file), { recursive: true, mode: 0o700 });
      const tmp = `${this.#file}.${process.pid}.${++this.#seq}.tmp`;
      try {
        await writeFile(tmp, snapshot, { mode: 0o600 });
        await rename(tmp, this.#file);
      } catch (error) {
        await unlink(tmp).catch(() => {});
        throw error;
      }
      this.#all = Promise.resolve(all);
    });
    this.#writing = op.catch(() => {});
    return op;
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
