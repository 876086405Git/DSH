// Preserve the native provider's config, locking and sandbox subclasses. Only
// the Direct execution-world boundary differs from the bundled implementation.
import { LocalFileSystem as NativeFileSystem } from '/opt/dsh/node_modules/@deepseek-ai/dsh-fs-local/lib/index.js';
import { FsError } from '/opt/dsh/node_modules/@deepseek-ai/dsh-fs/lib/index.js';

export class LocalFileSystem extends NativeFileSystem {
  async resolve(path, options) {
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    if (!direct) return super.resolve(path, options);
    const target = await super.resolve(direct.toHost(path), {
      ...options, cwd: direct.toHost(options?.cwd ?? this.config.cwd),
    });
    if ([target.displayPath, String(target.targetKey)].some(path =>
      direct.requiresProot(path) || !direct.containsExecutionPath(path))) {
      throw new FsError('this file needs compatible launch; stop the engine and turn off Direct engine', 'FS_IO_ERROR');
    }
    return target;
  }

  lstat(path, options, signal) {
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    return direct ? super.lstat(direct.toHost(path), {
      ...options, cwd: direct.toHost(options?.cwd ?? this.config.cwd),
    }, signal) : super.lstat(path, options, signal);
  }
}

export default LocalFileSystem;
