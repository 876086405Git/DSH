import { execFileSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, rmSync, statSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { expect, it } from 'vitest';

it('preserves generated Worker source mtimes on an unchanged Wrangler rebuild', () => {
  const repo = fileURLToPath(new URL('../../../', import.meta.url));
  const copy = mkdtempSync(join(tmpdir(), 'share-build-watch-'));
  try {
    const worker = 'services/share-worker';
    const generated = join(repo, worker, 'src/generated');
    for (const path of [
      'app/tool/pet-pack.rules.json', 'app/lib/pets/pet_unicode_data.g.dart', 'site/home/dist/index.html',
      ...['src', 'scripts', 'package.json', 'package-lock.json', 'tsconfig.json'].map(p => worker + '/' + p),
    ]) {
      const dest = join(copy, path);
      mkdirSync(dirname(dest), { recursive: true });
      cpSync(join(repo, path), dest, { recursive: true, dereference: true, filter: source => source !== generated });
    }
    const build = () => execFileSync(process.execPath, ['scripts/build-site.mjs'], {
      cwd: join(copy, worker),
      env: { ...process.env, SITE_BUILD: resolve(process.env.SITE_BUILD ?? join(repo, 'site/build/share')) },
    });
    build();
    const files = ['pages.ts', 'workshop-data.ts', 'pet-market-profile.ts']
      .map(name => join(copy, worker, 'src/generated', name));
    // An old fixed mtime makes the assertion independent of filesystem clock resolution.
    for (const path of files) utimesSync(path, 946684800, 946684800);
    const before = files.map(path => statSync(path).mtimeMs);
    build();
    expect(files.map(path => statSync(path).mtimeMs)).toEqual(before);
  } finally {
    rmSync(copy, { recursive: true, force: true });
  }
});
