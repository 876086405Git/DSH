import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { afterEach, beforeEach, expect, it } from 'vitest';

const source = new URL('../scripts/e2e.mjs', import.meta.url);
const usage = 'usage: node scripts/e2e.mjs <base-url> [--admin-key-file <file>]\n';
let root: string;

// Keep platform temp-directory symlinks separate from URL-encoding coverage.
beforeEach(() => { root = realpathSync(mkdtempSync(join(tmpdir(), 'dshgo-e2e-cli-'))); });
afterEach(() => { rmSync(root, { recursive: true, force: true }); });

it.each(['plain', 'with space', '鲸屿'])('reports missing arguments when run from %s', directory => {
  const folder = join(root, directory);
  mkdirSync(folder);
  const cli = join(folder, 'e2e.mjs');
  copyFileSync(source, cli);
  const result = spawnSync(process.execPath, [cli], { encoding: 'utf8', timeout: 5000 });
  expect(result.error).toBeUndefined();
  expect(result.status, result.stderr).toBe(2);
  expect(result.stdout).toBe('');
  expect(result.stderr).toBe(usage);
});

it.each(['file', 'eval'])('exports without running the CLI when imported from %s', mode => {
  const cli = join(root, '鲸屿 e2e.mjs');
  copyFileSync(source, cli);
  const code = `import { run } from ${JSON.stringify(pathToFileURL(cli).href)}; console.log(typeof run);\n`;
  let args: string[];
  if (mode === 'file') {
    const importer = join(root, 'importer.mjs');
    writeFileSync(importer, code);
    args = [importer];
  } else {
    args = ['--input-type=module', '-e', code];
  }
  const result = spawnSync(process.execPath, args, { encoding: 'utf8', timeout: 5000 });
  expect(result.error).toBeUndefined();
  expect(result.status, result.stderr).toBe(0);
  expect(result.stdout).toBe('function\n');
  expect(result.stderr).toBe('');
});
