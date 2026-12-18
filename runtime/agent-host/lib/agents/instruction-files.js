// Synchronous file I/O keeps the live-session permission check and publication
// in one event-loop segment. Only paths already authorized by the Hub reach here.
import { randomUUID } from 'node:crypto';
import { closeSync, lstatSync, openSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';

export const readInstructionFile = path => readFileSync(path, 'utf8');

function inside(root, target) {
  const local = relative(root, target);
  return !isAbsolute(local) && local !== '..' && !local.startsWith(`..${sep}`);
}

export function writeInstructionFile(path, text, { cwd, scope, allowedPaths } = {}) {
  const outsideMessage = scope === 'user'
    ? 'Instruction symlink target is outside the authorized user directory.'
    : 'Instruction symlink target is outside the authorized workspace.';
  const parent = dirname(path);
  const boundary = scope === 'user' ? homedir() : cwd;
  // Compare resolved parent paths so a linked directory or junction cannot redirect publication.
  if (boundary && inside(resolve(boundary), resolve(parent))) {
    let realParent;
    try { realParent = realpathSync.native(parent); }
    catch (error) { if (error?.code !== 'ENOENT') throw error; }
    if (realParent !== undefined && !inside(realpathSync.native(boundary), realParent)) {
      throw new Error(outsideMessage);
    }
  }
  let file = lstatSync(path, { throwIfNoEntry: false });
  if (file?.isSymbolicLink()) {
    let target;
    try { target = realpathSync.native(path); }
    catch (error) {
      if (error?.code === 'ENOENT') throw new Error('Instruction symlink target does not exist.');
      throw error;
    }
    // User-scope files (e.g. ~/.claude/CLAUDE.md -> ~/dotfiles/...) live outside the workspace.
    const roots = scope === 'user' ? [parent, homedir()] : [cwd ?? parent];
    const allowed = roots.some(root => {
      try { return inside(realpathSync.native(root), target); }
      catch { return false; }
    });
    if (!allowed) throw new Error(outsideMessage);
    file = lstatSync(target);
    if (!file.isFile()) throw new Error('Instruction symlink target is not a regular file.');
    if (scope !== 'user') {
      // A workspace symlink must resolve to another listed instruction file, not an arbitrary repo file.
      const listed = Array.isArray(allowedPaths) && allowedPaths.some(candidate => {
        if (candidate === path) return false;
        try { return realpathSync.native(candidate) === target; }
        catch { return resolve(candidate) === target; }
      });
      if (!listed) throw new Error('Instruction symlink target is not a listed instruction file.');
    }
    path = target;
  }
  const mode = file ? file.mode & 0o777 : 0o600;
  const temporary = join(dirname(path), `.dsh-go-instruction-${randomUUID()}.tmp`);
  // The existing parent is required. Exclusive creation owns exactly this file.
  let fd = openSync(temporary, 'wx', mode);
  try {
    writeFileSync(fd, text, 'utf8');
    closeSync(fd); fd = undefined;
    renameSync(temporary, path);
  } finally {
    try { if (fd !== undefined) closeSync(fd); }
    finally { rmSync(temporary, { force: true }); }
  }
}
