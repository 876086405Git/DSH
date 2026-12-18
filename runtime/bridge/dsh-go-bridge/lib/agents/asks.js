// What a session waits for the person to decide, in the shape the hive shows (docs/design/agent-hive.md):
//   {id, kind: 'permission' | 'question', title, text?, options: [{id, label, kind}], free}
// A question with several parts shows one part at a time; the next appears once one is answered.
// Whoever answers first wins: what is gone from here is no longer asked, so a second answer finds nothing.
const TITLE = 200, TEXT = 4_000, HEAD = 60;
const LABELS = { 'allow-once': 'Allow', 'allow-always': 'Always allow', reject: 'Reject' };
// What says which file, command or address a call is about.
const ABOUT = ['command', 'cmd', 'file_path', 'path', 'notebook_path', 'url', 'query', 'pattern'];

const clip = (text, max) => (text.length > max ? `${text.slice(0, max - 1)}…` : text);
const words = text => clip(text.trim().replace(/\s+/g, ' '), HEAD);
const string = value => (typeof value === 'string' && value.trim() ? value : undefined);

/** The answer cannot be given to this ask: a client mistake, unlike an ask that is simply gone. */
export class BadAnswer extends Error {}

/** The file, command or address a tool call (its arguments as JSON) is about. */
export function aboutOf(argsJson) {
  let args; try { args = JSON.parse(argsJson); } catch { return undefined; }
  return ABOUT.map(name => string(args?.[name])).find(Boolean);
}

/** A backend's permission request (`permission.request`), as an ask. */
export function permissionOf(request) {
  const input = request.input ?? {}, about = string(request.command) ?? ABOUT.map(name => string(input[name])).find(Boolean) ?? string(request.blockedPath) ?? string(request.description) ?? string(request.reason);
  return {
    id: request.requestId,
    title: string(request.title) ?? string(request.displayName) ?? string(request.toolName) ?? 'Permission',
    text: about,
    options: (request.options ?? []).map(({ id, kind, label }) => ({ id, kind, label: string(label) ?? LABELS[kind] ?? kind })),
  };
}

export class Asks {
  #entries = new Map(); // request id -> a permission, or a question with the answers given so far
  #changed;

  /** `changed` is called when what is asked changes. */
  constructor(changed = () => {}) {
    this.#changed = changed;
  }

  /** `{id, title, text?, options: [{id, kind, label}]}`. */
  permission({ id, title, text, options }) {
    this.#entries.set(id, { id, permission: { title, text, options }, answers: [] });
    this.#changed();
  }

  /** A backend's `question.request`. What cannot be answered from here (a sign-in key or link) is not kept. */
  question({ requestId, questions }) {
    if (!questions?.length || questions.some(part => part.secret === true || part.purpose === 'auth' || part.link)) return;
    this.#entries.set(requestId, { id: requestId, questions, answers: [] });
    this.#changed();
  }

  /** Whatever was asked under this id is answered or withdrawn. */
  settle(id) {
    if (this.#entries.delete(id)) this.#changed();
  }

  clear() {
    if (this.#entries.size === 0) return;
    this.#entries.clear();
    this.#changed();
  }

  get size() {
    return this.#entries.size;
  }

  list() {
    return [...this.#entries.values()].map(entry => this.#ask(entry));
  }

  #ask(entry) {
    if (entry.permission) {
      const { title, text, options } = entry.permission;
      return { id: entry.id, kind: 'permission', title: clip(title, TITLE), ...(text ? { text: clip(text, TEXT) } : {}), options: options.map(({ id, label, kind }) => ({ id, label, kind })), free: false };
    }
    const part = entry.answers.length, question = entry.questions[part];
    const options = (question.options ?? []).map((option, index) => ({ id: String(index), label: String(option.label ?? ''), kind: 'choice' }));
    const text = [string(question.question), string(question.detail)].filter(Boolean).join('\n\n');
    return {
      id: entry.questions.length > 1 ? `${entry.id}#${part}` : entry.id, kind: 'question',
      title: clip(string(question.header) ?? words(question.question ?? ''), TITLE), ...(text ? { text: clip(text, TEXT) } : {}),
      options, free: question.hideCustomInput !== true || options.length === 0,
    };
  }

  /**
   * Takes an answer to an ask. Nothing when the ask is gone. For a permission, what to tell the
   * backend: `{id, option, text?}`; for the last part of a question, `{id, answers}`; for any
   * other part, `{id}` and the next part is asked.
   */
  answer(askId, { option, text } = {}) {
    const entry = [...this.#entries.values()].find(candidate => this.#ask(candidate).id === askId);
    if (!entry) return undefined;
    if (entry.permission) {
      const chosen = entry.permission.options.find(candidate => candidate.id === option);
      if (!chosen) throw new BadAnswer('option is not one this permission offers');
      this.#entries.delete(entry.id);
      this.#changed();
      return { id: entry.id, option: chosen, ...(chosen.kind === 'reject' && string(text) ? { text } : {}) };
    }
    const question = entry.questions[entry.answers.length], shown = this.#ask(entry);
    const picked = option === undefined ? undefined : shown.options.find(candidate => candidate.id === option);
    if (option !== undefined && !picked) throw new BadAnswer('option is not one this question offers');
    if (!picked && !string(text)) throw new BadAnswer('an option or text is required');
    if (string(text) && !shown.free) throw new BadAnswer('this question takes no words of your own');
    entry.answers.push({ ...(question.id === undefined ? {} : { id: question.id }), selected: picked ? [picked.label] : [], ...(string(text) ? { custom: text } : {}) });
    if (entry.answers.length < entry.questions.length) {
      this.#changed();
      return { id: entry.id };
    }
    this.#entries.delete(entry.id);
    this.#changed();
    return { id: entry.id, answers: entry.answers };
  }
}
