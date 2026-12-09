// Wrangler watches src/. Preserve an unchanged generated module's mtime so
// a custom build does not trigger another copy of itself.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';

export function writeGenerated(path, text) {
  if (!existsSync(path) || readFileSync(path, 'utf8') !== text) writeFileSync(path, text);
}
