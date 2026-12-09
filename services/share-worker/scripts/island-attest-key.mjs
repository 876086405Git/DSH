// node scripts/island-attest-key.mjs /outside/the/repo/island.pk8
import { generateKeyPairSync } from 'node:crypto';
import { realpathSync, writeFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

if (process.argv.length !== 3) throw new Error('Usage: node island-attest-key.mjs <private-key-file>');
const requested = resolve(process.argv[2]);
const target = join(realpathSync(dirname(requested)), basename(requested));
const repo = realpathSync(fileURLToPath(new URL('../../../', import.meta.url)));
const rel = relative(repo, target);
if (!(rel === '..' || rel.startsWith('..' + sep) || isAbsolute(rel))) {
  throw new Error('The private key file must be outside the repository');
}

const { privateKey, publicKey } = generateKeyPairSync('ed25519');
const secret = privateKey.export({ type: 'pkcs8', format: 'der' }).toString('base64url');
writeFileSync(target, secret, { flag: 'wx', mode: 0o600 });
console.log(publicKey.export({ format: 'jwk' }).x);
