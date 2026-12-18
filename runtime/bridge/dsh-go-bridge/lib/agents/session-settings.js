// Serialized settings writes become visible only after the saved file is replaced.
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

export class SessionSettings {
  #file;
  #defaults;
  #value;
  #pending = Promise.resolve();

  constructor(dataRoot, defaults) {
    this.#file = join(dataRoot, 'session-settings.json');
    this.#defaults = defaults;
  }

  get pending() { return this.#pending; }

  update({ idleMinutes, maxLive, scanWsl } = {}) {
    const result = this.#pending.then(async () => {
      if (this.#value === undefined) {
        try { this.#value = JSON.parse(await readFile(this.#file, 'utf8')); }
        catch (error) {
          if (error.code !== 'ENOENT') throw error;
          this.#value = this.#defaults;
        }
      }
      const next = { ...this.#value };
      if (idleMinutes === undefined && maxLive === undefined && scanWsl === undefined) return next;
      if (idleMinutes !== undefined) next.idleMinutes = idleMinutes;
      if (maxLive !== undefined) next.maxLive = maxLive;
      if (scanWsl !== undefined) next.scanWsl = scanWsl;
      await mkdir(dirname(this.#file), { recursive: true });
      const temporary = `${this.#file}.${randomUUID()}.tmp`;
      try {
        await writeFile(temporary, `${JSON.stringify(next)}\n`, { mode: 0o600 });
        await rename(temporary, this.#file);
      } catch (error) {
        await rm(temporary, { force: true });
        throw error;
      }
      this.#value = next;
      return { ...next };
    });
    this.#pending = result.catch(() => {});
    return result;
  }
}
