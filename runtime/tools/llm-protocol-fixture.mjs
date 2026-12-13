// Mount the actual 0.3 provider plugin through Cordis and Loader. Tests may
// replace transport boundaries; provider registration and config stay real.
import { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw Error('Set DSH_PREFIX to the actual test prefix');
const require = createRequire(path.join(path.resolve(prefix), 'package.json'));
export const loadLlmPackage = name => import(pathToFileURL(require.resolve(name)));

export async function mountPiAi(ctx, providers = {}, id = 'llm-pi-ai') {
  const [{ LlmRuntime }, { default: Loader }, pi] = await Promise.all([
    loadLlmPackage('@deepseek-ai/dsh-llm'),
    loadLlmPackage('@deepseek-ai/cordis-plugin-loader'),
    loadLlmPackage('@deepseek-ai/dsh-llm-pi-ai'),
  ]);
  if (!ctx.get('llm')) await ctx.plugin(LlmRuntime).await();
  if (!ctx.get('loader')) await ctx.plugin(Loader).await();
  ctx.loader.builtins['llm-protocol-fixture'] = pi;
  const entryId = await ctx.loader.create({ id, name: 'cordis:llm-protocol-fixture', config: { providers } });
  const entry = ctx.loader.resolve(entryId);
  await entry.fiber.await();
  return entry;
}

