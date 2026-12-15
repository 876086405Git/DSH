import { loadTerminalEngine } from './engine.js';
import { createHostTerminalManager } from './host-manager.js';
import { createHostTerminalRemote, HOST_TERMINAL_REMOTE_METADATA } from './remote.js';

const ORIGINAL = Symbol.for('cordis.original');
const raw = value => value?.[ORIGINAL] ?? value;

// The active service's owning fiber holds the validated configuration. Raw
// loader options and another isolated controller are not this Host's policy.
function configuration(ctx) {
  const controller = raw(ctx.get('terminalController'));
  for (const entry of ctx.get('loader').entries()) {
    const fiber = entry.fiber?.ctx.fiber;
    if (fiber?.state !== 2) continue;
    for (const provision of fiber.provisions) {
      if (provision.name === 'terminalController' && raw(provision.value) === controller) return fiber.effectiveConfig;
    }
  }
}

export function mountHostTerminals(ctx) {
  const closedIds = new Set();
  let current, previous, engine, disposed = false;
  const onError = error => ctx.logger.error('Host terminal operation failed', error);
  const available = () => current !== undefined && configuration(current.ctx) !== undefined;
  const getManager = () => {
    if (!available()) throw Object.assign(new Error('Host terminals are unavailable'), {
      code: 'terminal/unavailable', details: {}, isDSHRemoteError: true,
    });
    return current.manager;
  };
  ctx.effect(() => () => { disposed = true; current = undefined; }, 'dsh-go-bridge: Host terminal availability');
  ctx.inject(['terminalController', 'loader', 'subprocess', 'fs', 'workingDirectory'], scope => {
    const binding = {ctx: scope, active: true};
    let ready;
    // Register invalidation before waiting for earlier cleanup. A dependency
    // can disappear while that wait is pending; it must not publish a late pool.
    scope.effect(() => async () => {
      binding.active = false;
      if (current === binding) current = undefined;
      await ready;
      await binding.manager?.dispose();
    }, 'dsh-go-bridge: Host terminal owner');
    ready = (async () => {
      // A failed terminate retains the previous owner. Replacement services
      // cannot erase its allocations by starting a fresh empty Host pool.
      if (previous) await previous.dispose();
      if (scope.get('subprocess').capabilities?.pty === false) return;
      // The one place that decides whether this engine can host terminals:
      // without its helpers no manager is published and the capability stays off.
      const helpers = await (engine ??= loadTerminalEngine(ctx.get('profileContext')?.installAnchor));
      if (!helpers || !binding.active || disposed) return;
      binding.manager = createHostTerminalManager({
        engine: helpers, subprocess: scope.get('subprocess'), fs: scope.get('fs'), workingDirectory: scope.get('workingDirectory'),
        config: () => configuration(scope), closedIds, onError,
      });
      previous = binding.manager;
      current = binding;
    })();
    void ready.catch(onError);
  });
  ctx.provide('dshGoHostTerminals', createHostTerminalRemote(ctx, {getManager, available}));
  ctx.inject(['typert'], scope => { scope.get('typert').register(HOST_TERMINAL_REMOTE_METADATA); });
  return {available};
}
