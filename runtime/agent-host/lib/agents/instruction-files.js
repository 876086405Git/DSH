// Synchronous file I/O keeps the live-session permission check and publication
// in one event-loop segment. Only paths already authorized by the Hub reach here.
import { randomUUID } from 'node:crypto';
import { closeSync, openSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';

export const readInstructionFile = path => readFileSync(path, 'utf8');

export function writeInstructionFile(path, text) {
  let mode = 0o600;
  try { mode = statSync(path).mode & 0o777; }
  catch (error) { if (error.code !== 'ENOENT') throw error; }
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
