import assert from 'node:assert/strict';
import { mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_PREFIX;
const load = name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')));

for (const layout of ['npm', 'mapped-profile', 'without-registry']) {
  test(`full companion official skills follow public package lookup (${layout})`, {
    skip: !prefix && 'DSH_PREFIX must name the 0.3 runtime', timeout: 15000,
  }, async t => {
    const { boot, PluginPackages, createRuntimeResolution } = await load('dsh-app-boot');
    const { parseEntryYaml } = await load('cordis-plugin-include');
    const source = await readFile(new URL('../bridge/dsh-go-bridge/cordis.patch.yml', import.meta.url), 'utf8');
    const rows = parseEntryYaml(source)[0].insert;
    const full = rows.find(row => row.config?.id === 'dsh-go-companion-full');
    const provider = full.config.plugins.find(row => row.id === 'skill-filesystem');
    assert(provider);
    const root = await mkdtemp(join(tmpdir(), 'companion-preset-skills-'));
    let ctx;
    t.after(async () => { await ctx?.fiber.dispose(); await rm(root, { recursive: true, force: true }); });
    const project = join(root, 'profiles', 'fixture');
    await mkdir(project, { recursive: true });
    if (layout === 'npm') await symlink(join(resolve(prefix), 'node_modules'), join(project, 'node_modules'), 'junction');
    const config = join(project, 'main.json');
    const anchor = join(resolve(prefix), 'node_modules/@deepseek-ai/dsh/package.json');
    const resolution = layout === 'mapped-profile'
      ? await createRuntimeResolution({ installAnchor: anchor, home: root }) : undefined;
    // Run the production skill row through the real loader; isolate user roots and watchers.
    await writeFile(config, JSON.stringify([
      { id: 'skills', name: '@deepseek-ai/dsh-skill' },
      { ...provider, config: { ...provider.config, includeDefaultRoots: false, watch: false,
        dshHome: join(root, 'dsh'), agentsHome: join(root, 'agents') } },
    ]));
    ctx = await boot('dsh', config, [], async c => {
      if (layout !== 'without-registry') await c.plugin(PluginPackages, { resolution });
    }, pathToFileURL(anchor).href);
    const catalog = await ctx.skills.snapshot();
    const names = catalog.skills.map(skill => skill.name).sort();
    if (layout === 'without-registry') assert.deepEqual(names, []);
    else {
      assert.deepEqual(names, ['dsh-doc', 'dsh-upgrade-plugin']);
      const docs = await ctx.skills.get('dsh-doc');
      assert(docs.content.length > 0);
      assert.equal(resolve(docs.path), join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-agent-preset/skills/dsh-doc/SKILL.md'));
    }

    const light = rows.find(row => row.config?.id === 'dsh-go-companion');
    assert(!light.config.plugins.some(row => row.id === 'skill-filesystem' || row.id === 'tool-skill'));
  });
}
