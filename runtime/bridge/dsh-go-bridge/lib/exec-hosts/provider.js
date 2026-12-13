import { createRequire } from 'node:module';
import { isAbsolute } from 'node:path';
import { pathToFileURL } from 'node:url';
import { execHostError } from './channel.js';
import { APP_KEYGEN, APP_SSH, appSshAlias, createAppSshSubprocessPlugin } from './subprocess.js';

async function loadEngine(ctx) {
  const anchor = ctx.get('profileContext')?.installAnchor;
  if (typeof anchor !== 'string' || !isAbsolute(anchor)) throw execHostError('EXEC_HOST_APP_OFFLINE');
  const require = createRequire(anchor);
  const load = name => import(pathToFileURL(require.resolve(`@deepseek-ai/${name}`)).href);
  const [subprocess, ssh] = await Promise.all([load('dsh-subprocess'), load('dsh-exec-host-ssh')]);
  return { SubprocessRuntime: subprocess.SubprocessRuntime, ssh };
}

// The owner-authenticated broker already validates, selects and freezes these
// public fields. Keep one wire boundary rather than a second metadata schema.
const hostRecords = hosts => new Map(hosts.map(host => {
  const { name, ...connection } = host;
  return [host.id, { host, signature: JSON.stringify(connection) }];
}));

/** Register only the current owner's public saved-host metadata in execHosts. */
export function createAppExecHostProviders(ctx, broker) {
  const mounted = new Map();
  let closed = false, generation = 0, desired = new Map(), pending = Promise.resolve(), modules;
  const current = record => !closed && desired.get(record.host.id)?.signature === record.signature;
  const remove = async (id, record) => {
    if (mounted.get(id) === record) mounted.delete(id);
    await record.fiber?.dispose();
  };
  const dispose = () => {
    if (!closed) { closed = true; generation++; desired = new Map(); }
    const retiring = [...mounted.entries()].map(([id, record]) => remove(id, record));
    return Promise.allSettled([pending, ...retiring]).then(() => undefined);
  };
  // The marker exists before module imports, dependency startup, or any await.
  ctx.effect(() => dispose, 'dsh-go.app-exec-host-providers');

  async function reconcile(request, revision) {
    if (closed || revision !== generation) return;
    for (const [id, record] of mounted) {
      const entry = request.get(id);
      if (entry?.signature !== record.signature) await remove(id, record);
      // rc.1 cannot update registered metadata. Keep active work on a rename;
      // a later dependency remount reads the latest display name instead.
      else record.host = entry.host;
    }
    if (closed || revision !== generation || request.size === 0) return;
    const engine = await (modules ??= loadEngine(ctx).catch(error => { modules = undefined; throw error; }));
    for (const [id, entry] of request) {
      if (closed || revision !== generation) return;
      if (mounted.has(id)) continue;
      const record = { ...entry, fiber: undefined };
      const plugin = {
        name: 'dsh-go-app-exec-host', inject: ['execHosts'],
        async apply(owner) {
          let live = true;
          owner.effect(() => () => { live = false; }, 'dsh-go.app-exec-host-owner');
          const isCurrent = () => live && current(record);
          if (!isCurrent()) return;
          const scope = owner.isolate('subprocess');
          const Adapter = createAppSshSubprocessPlugin(engine.SubprocessRuntime, {
            host: record.host, broker, ErrorType: engine.ssh.SshExecHostError, isCurrent,
          });
          await scope.plugin(Adapter);
          if (!isCurrent()) return;
          // Bootstrap, daemon hash/protocol checks and file-copy fallback all
          // remain in the published official provider. No saved credential
          // or user-supplied remote command enters this configuration.
          await scope.plugin(engine.ssh, {
            handle: `app-ssh-${id}`, displayName: record.host.name,
            host: appSshAlias(id), ssh: [APP_SSH], sshKeygen: [APP_KEYGEN], scp: [],
          });
        },
      };
      mounted.set(id, record);
      try {
        record.fiber = ctx.plugin(plugin);
        await record.fiber;
        if (!current(record)) await remove(id, record);
      } catch (error) {
        await remove(id, record);
        throw error;
      }
    }
  }

  return {
    syncHosts(hosts) {
      if (closed) return Promise.reject(execHostError('EXEC_HOST_SSH_HOST_REMOVED'));
      const request = hostRecords(hosts), revision = ++generation;
      desired = request;
      const task = pending.then(() => reconcile(request, revision));
      pending = task.catch(() => {});
      return task;
    },
    dispose,
  };
}
