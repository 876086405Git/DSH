import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { it } from 'vitest';

// The Dart packages CI job supplies its locked package_config. Ordinary
// Worker tests report this integration case as skipped without installing Dart.
it.skipIf(!process.env.TEST_DART_PACKAGE_CONFIG)('runs Dart mailbox cleanup and recovery against local HTTP failures', async () => {
  await new Promise<void>((resolve, reject) => {
    const child = spawn(process.execPath, ['--test', '--test-reporter=tap', 'test/fish-mail-e2e.mjs'], {
      cwd: fileURLToPath(new URL('..', import.meta.url)),
      stdio: 'inherit', timeout: 180_000,
    });
    child.once('error', reject);
    child.once('close', (code, signal) => {
      if (code === 0) resolve();
      else reject(new Error(`Mailbox cleanup harness exited with ${signal ?? code}`));
    });
  });
}, 190_000);
