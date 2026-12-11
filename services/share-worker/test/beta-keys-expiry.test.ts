import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, join, resolve } from 'node:path';
import { afterAll, describe, expect, it } from 'vitest';
import { grantActive, type Grant } from '../src/beta-auth';

const worker = resolve(__dirname, '..');
const dir = mkdtempSync(join(tmpdir(), 'dshgo-beta-expiry-'));
const bin = join(dir, 'bin');
const log = join(dir, 'grants');
mkdirSync(bin);
writeFileSync(join(dir, 'token'), 'local-test-token', { mode: 0o600 });
writeFileSync(join(dir, 'secret'), 'local-test-secret-with-thirty-two-bytes', { mode: 0o600 });
// Only this local CLI stand-in can receive a write; never invoke Wrangler.
writeFileSync(join(bin, 'npx'), `#!/usr/bin/env node
const fs = require('node:fs');
const args = process.argv.slice(2);
if (args.slice(0, 4).join(' ') !== 'wrangler kv key put') process.exit(91);
fs.appendFileSync(process.env.BETA_TEST_GRANTS, JSON.stringify(JSON.parse(args[5])) + '\\n');
`, { mode: 0o755 });

afterAll(() => rmSync(dir, { recursive: true, force: true }));

function add(expires: string) {
  rmSync(log, { force: true });
  const clean = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^(CF_|CLOUDFLARE_|BETA_|WRANGLER_)/.test(key)));
  const result = spawnSync('bash', [join(worker, 'scripts/beta-keys.sh'), 'add', 'calendar-test', '--expires', expires], {
    cwd: worker,
    env: { ...clean, PATH: `${bin}${delimiter}${process.env.PATH ?? ''}`, CF_ACCOUNT_ID: '1'.repeat(32), CF_KV_QUOTA_ID: '2'.repeat(32),
      CF_TOKEN_FILE: join(dir, 'token'), BETA_SECRET_FILE: join(dir, 'secret'), BETA_TEST_GRANTS: log },
    encoding: 'utf8', timeout: 30_000,
  });
  expect(result.error).toBeUndefined();
  const grants: Grant[] = existsSync(log) ? readFileSync(log, 'utf8').trim().split('\n').map(line => JSON.parse(line)) : [];
  return { ...result, grants };
}

describe('beta-keys.sh expiry dates', () => {
  it.each(['2027-02-29', '2027-13-01'])('rejects impossible date %s before issuing a key', (expires) => {
    const result = add(expires);
    expect(result.status, result.stderr).not.toBe(0);
    expect(result.grants).toEqual([]);
    expect(result.stdout).not.toMatch(/^dsh-/m);
  });

  it('issues a leap-day grant that remains valid until the requested UTC midnight', () => {
    const result = add('2028-02-29');
    expect(result.status, result.stderr).toBe(0);
    expect(result.grants).toHaveLength(1);
    const grant = result.grants[0]!;
    expect(grant.expires).toBe('2028-02-29T00:00:00Z');
    expect(grantActive(grant, Date.parse('2028-02-28T23:59:59Z'))).toBe(true);
    expect(grantActive(grant, Date.parse('2028-02-29T00:00:00Z'))).toBe(false);
  });
});
