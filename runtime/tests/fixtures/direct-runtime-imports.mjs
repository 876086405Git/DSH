// Service tests use the shipped provider classes. This import-only mount makes
// their installed /opt/dsh dependencies available in CI's arbitrary prefix.
// The actual modules.mjs resolver and Loader composition have separate coverage.
import { registerHooks } from 'node:module';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';

const adapters = new Map([
  ['dsh-fs-local', 'fs-provider.mjs'],
  ['dsh-working-directory', 'cwd-provider.mjs'],
  ['dsh-sandbox-policy', 'policy-provider.mjs'],
  ['dsh-skill-filesystem', 'skills-provider.mjs'],
  ['dsh-host-directory-picker-browse', 'directory-picker-provider.mjs'],
].map(([name, file]) => [name, new URL(`../../direct/${file}`, import.meta.url).href]));
const parents = new Set(adapters.values());

export function directRuntimeImports(prefix) {
  prefix = resolve(prefix);
  registerHooks({
    resolve(specifier, context, nextResolve) {
      if (parents.has(context.parentURL) && specifier.startsWith('/opt/dsh/node_modules/')) {
        specifier = join(prefix, specifier.slice('/opt/dsh/'.length));
      }
      return nextResolve(specifier, context);
    },
  });
  return name => import(process.env.DSH_DIRECT_NATIVE_PROVIDERS === '1' ?
    pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')).href :
    (adapters.get(name) ?? pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')).href));
}
