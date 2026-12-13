import assert from 'node:assert/strict';
import { fixture as nativeFixture, runtimeLoader } from '../tests/fixtures/projection-native-runtime.mjs';
export async function fixture(prefix, words = 8, bytes = 96) {
  const load = runtimeLoader(prefix);
  const api = await load('dsh-session-title');
  const { createUserMessage } = await load('dsh-llm');
  const f = await nativeFixture(undefined, { prefix, plugins: [['dsh-session-title', {
    fallbackMaxWords: words, fallbackMaxBytes: bytes, maxTitleBytes: Math.max(bytes, 120),
  }]] });
  const live = await f.open();
  let serial = 0;
  return { api,
    async title(text) {
      const owner = await live.create('title-words-' + ++serial), session = owner.agent.session;
      session.append('user/message', createUserMessage({ content: [{ type: 'text', text }],
        source: { kind: 'user', rpcId: 'title-words' } }), { surfaceOp: 'append' });
      const result = await live.ctx.sessionTitle.refresh(session);
      await live.ctx.sessions.flush(session);
      const events = await session.readEvents();
      await live.retire(owner);
      const cold = await live.cold(session.id);
      assert.deepEqual(await cold.readEvents(), events, 'Fallback events are actually persisted');
      const value = live.ctx.sessionProjections.getProjections(cold, ['title']).values.title;
      assert.equal(value ?? undefined, result?.title, 'Cold native fold returns the same title');
      return result;
    },
    close: f.close,
  };
}
export async function splitWordsDuring(text, action) {
  const original = String.prototype.split, lengths = [];
  String.prototype.split = function (...args) {
    const result = Reflect.apply(original, this, args);
    if (String(this) === text && args[0] === ' ') lengths.push(result.length);
    return result;
  };
  try { return { result: await action(), lengths }; }
  finally { String.prototype.split = original; }
}
