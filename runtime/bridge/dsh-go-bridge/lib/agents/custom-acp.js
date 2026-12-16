// ACP agents the owner registers on this host (label, command, args), kept in
// custom-acp.json. Changes are serialized and saved before they take effect;
// live sessions keep the backend they opened with.
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { AgentError } from './errors.js';

const text = value => typeof value === 'string' && !value.includes('\0');
export const customAgentRow = ({ key, ...spec }) => ({ id: `acp:${key}`, ...spec });

function agentSpec(raw) {
  if (!text(raw?.label) || !raw.label.trim() || !text(raw.command) || !raw.command.trim()
    || !Array.isArray(raw.args) || !raw.args.every(text)) {
    throw new AgentError('bad-request', 'an agent needs a label, a command and an array of arguments');
  }
  return { label: raw.label.slice(0, 128), command: raw.command, args: [...raw.args] };
}

export class CustomAcpAgents {
  #file;
  #entries;
  #pending = Promise.resolve();

  constructor(dataRoot) { this.#file = join(dataRoot, 'custom-acp.json'); }

  async #read() {
    if (this.#entries === undefined) {
      try {
        const entries = JSON.parse(await readFile(this.#file, 'utf8'));
        if (!Array.isArray(entries)) throw new Error('custom agent settings must be an array');
        const keys = new Set();
        for (const spec of entries) {
          agentSpec(spec);
          if (!text(spec.key) || !spec.key.startsWith('custom-') || spec.key.length === 7 || keys.has(spec.key)) {
            throw new Error('invalid custom agent key');
          }
          keys.add(spec.key);
        }
        this.#entries = entries;
      } catch (error) {
        if (error.code !== 'ENOENT') throw new AgentError('custom-agents-invalid', 'custom agent settings could not be read');
        this.#entries = [];
      }
    }
    return this.#entries;
  }

  #run(operation) {
    const result = this.#pending.then(operation);
    this.#pending = result.catch(() => {});
    return result;
  }

  #change(update) {
    return this.#run(async () => {
      const next = update(await this.#read());
      const temporary = `${this.#file}.${randomUUID()}.tmp`;
      await mkdir(dirname(this.#file), { recursive: true });
      await writeFile(temporary, `${JSON.stringify(next)}\n`, { mode: 0o600 });
      await rename(temporary, this.#file);
      this.#entries = next;
    });
  }

  list() {
    return this.#run(async () => [...await this.#read()]);
  }

  async add(raw) {
    const spec = { key: `custom-${randomUUID()}`, ...agentSpec(raw) };
    await this.#change(entries => [...entries, spec]);
    return spec;
  }

  remove(id) {
    return this.#change(entries => {
      const next = entries.filter(spec => `acp:${spec.key}` !== id);
      if (next.length === entries.length) throw new AgentError('unknown-custom-agent', 'no such custom agent');
      return next;
    });
  }
}
