// node scripts/wrangler-config.mjs [--config wrangler.jsonc] [--host HOST]
// Prints a temporary config path. Pass it to Wrangler's --config and remove
// it afterwards. The default keeps all routes; --host follows provision.sh.
import { randomUUID } from 'node:crypto';
import { closeSync, openSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { parseJsonc } from './jsonc.mjs';

const { values } = parseArgs({ options: { config: { type: 'string' }, host: { type: 'string' } } });
const source = resolve(values.config ?? 'wrangler.jsonc');
const config = parseJsonc(readFileSync(source, 'utf8'));

// Match cloudflare.sh: a nonempty environment value wins; a readable file
// (even an empty one) wins over the checked-in configuration.
function cfId(value, file, fallback) {
  if (value) return value;
  try { return readFileSync(file, 'utf8').replace(/[ \t\r\n\v\f]/g, ''); }
  catch (error) {
    if (!['ENOENT', 'ENOTDIR', 'EACCES', 'EPERM'].includes(error.code)) throw error;
    return fallback ?? '';
  }
}

config.account_id = cfId(process.env.CF_ACCOUNT_ID,
  process.env.CF_ACCOUNT_ID_FILE || join(homedir(), 'keys/dshgo-cloudflare-account-id'), config.account_id);
const quota = cfId(process.env.CF_KV_QUOTA_ID,
  process.env.CF_KV_QUOTA_ID_FILE || join(homedir(), 'keys/dshgo-cloudflare-kv-quota-id'),
  config.kv_namespaces.find(entry => entry.binding === 'QUOTA')?.id);
for (const entry of config.kv_namespaces) if (entry.binding === 'QUOTA') entry.id = quota;
if (values.host && config.routes?.[0]?.pattern !== values.host) {
  config.routes = [{ pattern: values.host, custom_domain: true }];
}
if (process.env.ANALYTICS === '0') delete config.analytics_engine_datasets;

// Keep relative main/build/assets paths relative to the original directory.
// Exclusive creation and close-before-remove also work on Windows.
const output = join(dirname(source), `.wrangler-${randomUUID()}.json`);
const fd = openSync(output, 'wx', 0o600);
try {
  try { writeFileSync(fd, `${JSON.stringify(config, null, 2)}\n`); }
  finally { closeSync(fd); }
} catch (error) {
  rmSync(output, { force: true });
  throw error;
}
console.log(output);
