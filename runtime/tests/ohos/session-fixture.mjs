// Runtime packages exclude the upstream testkit; keep its real SessionData construction path.
export async function installMemorySessions(ctx, load) {
  const [{ SessionDataService, ArraySessionData }, { checkSessionLog }, { SessionStore }] = await Promise.all([
    load('dsh-session-data'), load('dsh-session'), load('dsh-session-store'),
  ]);
  class MemorySessionDataService extends SessionDataService {
    async createData(header, options) {
      return new ArraySessionData(checkSessionLog(
        header.id, header, options.seed, options.inheritedEventCount, 'snapshot',
      ), this);
    }
  }
  await ctx.plugin(MemorySessionDataService);
  await ctx.plugin(SessionStore);
}

export async function createSession(ctx, id, meta) {
  const data = await ctx.sessionData.create(id, meta);
  const session = ctx.sessions.prepare(data, { mode: 'create' });
  await data.flush();
  const detach = ctx.sessions.enter(session);
  ctx.effect(() => async () => {
    try { await data.close(); }
    finally { detach(); }
  });
  ctx.sessions.announce(session);
  return session;
}
