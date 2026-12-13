import { resolve } from 'node:path';
import { FileSystemSkillProvider as NativeSkillProvider } from '/opt/dsh/node_modules/@deepseek-ai/dsh-skill-filesystem/lib/index.js';
export { Config, inject, name } from '/opt/dsh/node_modules/@deepseek-ai/dsh-skill-filesystem/lib/index.js';

export class FileSystemSkillProvider extends NativeSkillProvider {
  constructor(ctx, control, config = {}) {
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    const root = value => value === undefined ? undefined : direct.toHost(resolve(value));
    super(ctx, control, direct ? {
      ...config,
      customSkillDirs: config.customSkillDirs?.map(root),
      bundledSkillDir: root(config.bundledSkillDir ?? (
        config.includeDefaultRoots === false ? undefined : process.env.DSH_BUNDLED_SKILL_DIR
      )),
    } : config);
  }

  list(options = {}) {
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    return super.list(direct && options.host === undefined ? {
      ...options, cwd: direct.toHost(options.cwd),
    } : options);
  }
}

// Use the public provider factory and lifetime. Discovery, parsing, watching and
// invalidation stay in NativeSkillProvider; local mutation events keep it fresh.
export function apply(ctx, config = {}) {
  let provider;
  ctx.skills.registerProvider(control => {
    provider = new FileSystemSkillProvider(ctx, control, config);
    return provider;
  });
  ctx.effect(function* () {
    yield async () => { await provider.dispose(); };
  }, 'Direct skill filesystem watcher');
  ctx.on('fs/observed', (target, _observation, actor) => {
    if (actor === undefined || !('name' in actor) || ('host' in actor && actor.host !== undefined)) return;
    if (actor.name === 'edit' || actor.name === 'write') provider.observeHostMutation(target.displayPath);
  });
}
