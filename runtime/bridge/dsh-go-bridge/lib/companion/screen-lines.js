import { CompanionError, fields, invalid, uuid } from './schema.js';
import { contextId, FULL_PRESET } from './prompt-context.js';

function screenLine(body) {
  if (!fields(body, ['sessionId', 'id', 'text', 'saidAtUtc', 'source'], ['saw']) || !contextId(body.sessionId)
    || typeof body.id !== 'string'
    || !(body.id.startsWith(`screen:${body.sessionId}:`) && uuid(body.id.slice(`screen:${body.sessionId}:`.length))
      || body.id.startsWith('screen::') && uuid(body.id.slice('screen::'.length)))
    || typeof body.text !== 'string' || !body.text.trim() || !body.text.isWellFormed()
    || Object.hasOwn(body, 'saw') && (typeof body.saw !== 'string' || !body.saw.isWellFormed()
      || body.saw.includes('\0') || [...body.saw].length > 20)
    || !Number.isSafeInteger(body.saidAtUtc) || body.saidAtUtc < 0 || body.saidAtUtc > 8640000000000000
    || !fields(body.source, ['provider', 'model']) || !contextId(body.source.provider) || !contextId(body.source.model)) {
    throw invalid();
  }
  return body;
}

const expressionMark = /[\[【]\s*(?:表情|动作|emotion|action)\s*[:：]\s*[^\]】\n]{1,40}?\s*[\]】][ \t]*/gi;

function hasScreenWords(text) {
  // Match the phone's complete expression marks. Removing one can expose another.
  for (;;) {
    const words = text.replace(expressionMark, '').replaceAll('\0', '');
    if (words === text) return /[^\s\p{Cc}\p{Default_Ignorable_Code_Point}]/u.test(words);
    text = words;
  }
}

// The Agent owns the queue so it can append between two consecutive turns.
// The bridge only authenticates the target and admits this one request.
export function createCompanionScreenLines({ ctx }) {
  let closed = false;
  return {
    async append(input, connected = () => true) {
      const line = screenLine(input);
      const controller = ctx.get('sessionController');
      if (closed || typeof controller?.resolveAgent !== 'function') {
        throw new CompanionError(503, 'screen-lines-unavailable', 'Companion session services are unavailable');
      }
      const found = await controller.resolveAgent(line.sessionId);
      if (closed || !connected()) return { ok: true, status: 'dropped' };
      const agent = found?.agent;
      if (!agent) throw new CompanionError(404, 'session-unavailable', 'Companion session is unavailable');
      if (ctx.get('agentPresets')?.presetForSession(agent.session) !== FULL_PRESET) {
        throw new CompanionError(409, 'wrong-session', 'Screen lines require the full companion preset');
      }
      if (ctx.get('agents')?.get(line.sessionId) !== agent) return { ok: true, status: 'dropped' };
      if (typeof agent.dshGoAppendScreenLine !== 'function') {
        throw new CompanionError(503, 'screen-lines-unavailable', 'This engine does not support screen lines');
      }
      // Older phones could replay an invisible line. Leave its id available for visible words.
      if (!hasScreenWords(line.text)) return { ok: true, status: 'skipped' };
      return agent.dshGoAppendScreenLine(line);
    },
    dispose() { closed = true; },
  };
}
