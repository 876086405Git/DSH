// All local launch modes prepare the same profile before the CLI reads its bundles.
// Keep this outside the optional boot cache: a failed profile write must fail startup.
import './boot-cache.mjs';
import { existsSync } from 'node:fs';
import { mkdir, stat } from 'node:fs/promises';
import { join } from 'node:path';

const [{ initProfile, readProfileManifest, resolveProfileDir }, { PROFILE_TEMPLATES }, { withFileLock, writeFileAtomic }] =
  await Promise.all([
    import('../dsh/node_modules/@deepseek-ai/dsh-app-boot/lib/index.js'),
    import('../dsh/node_modules/@deepseek-ai/dsh-official-bundles/lib/index.js'),
    import('../dsh/node_modules/@deepseek-ai/dsh-atomic-write/lib/index.js'),
  ]);

// The shim also admits Android's exact rescue invocation. Consume its official
// reset before adding the bundle, so the CLI cannot replace the result again.
const name = process.argv[2] === '--profile' ? process.argv[3] : 'web';
if (name !== 'web') {
  const { initializeProfileFromDefault } = await import('../dsh/node_modules/@deepseek-ai/dsh/lib/profile-boot.js');
  initializeProfileFromDefault(name, 'web');
  process.argv.splice(4, 2);
}
const dir = resolveProfileDir(name);
const filename = join(dir, 'package.json');
const bundle = '@deepseek-ai/dsh-client-ui-exec-host';
await mkdir(dir, { recursive: true });
await withFileLock(filename, async () => {
  if (!existsSync(filename)) initProfile(dir, PROFILE_TEMPLATES.web.bundles);
  const manifest = readProfileManifest('dsh-app', dir);
  const dsh = manifest.dsh ?? {};
  const profile = dsh.profile ?? {};
  if (typeof dsh !== 'object' || Array.isArray(dsh) || typeof profile !== 'object' || Array.isArray(profile)) {
    throw new Error('dsh-app: web profile dsh and dsh.profile must be JSON objects');
  }
  const bundles = profile.bundles ?? [];
  if (!Array.isArray(bundles)) throw new Error('dsh-app: web profile bundles must be an array');
  if (bundles.includes(bundle)) return;
  const next = { ...manifest, dsh: { ...dsh, profile: { ...profile, bundles: [...bundles, bundle] } } };
  const mode = (await stat(filename)).mode & 0o777;
  await writeFileAtomic(filename, JSON.stringify(next, null, 2) + '\n', { mode });
});
