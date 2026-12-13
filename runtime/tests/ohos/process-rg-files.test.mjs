// Real 0.3 callers, real confined Worker and filesystem; no host subprocesses.
import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import OhSubprocessRuntime from '../../ohos/process/index.mjs';
import { symlinkFixture } from './host-link-fixture.mjs';

assert.ok(process.env.OHOS_TEST_PROCESS_PREFIX, 'Use an isolated pinned 0.3 prefix with current OH adapters');
const prefix = resolve(process.env.OHOS_TEST_PROCESS_PREFIX);
const require = createRequire(join(prefix, 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [{ Context, resolveConfig }, { LocalFileSystem }, { WorkspaceFiles }, search] = await Promise.all([
  'cordis', 'dsh-fs-local', 'dsh-api-workspace-files', 'dsh-tool-fs-search',
].map(load));
const signal = () => new AbortController().signal;
const bytes = async stream => {
  const chunks=[]; for await (const chunk of stream) chunks.push(Buffer.from(chunk));
  return Buffer.concat(chunks);
};

async function fixture(t, entries, searchConfig={}) {
  const root=await fs.mkdtemp(join(tmpdir(),'ohos-rg-files-'));
  const work=join(root,'workspace'),temporaryRoot=join(root,'temporary');
  await Promise.all([work,temporaryRoot].map(path=>fs.mkdir(path)));
  for(const [name,body] of Object.entries(entries)) {
    const path=join(work,name); await fs.mkdir(resolve(path,'..'),{recursive:true}); await fs.writeFile(path,body);
  }
  const ctx=new Context();
  t.after(async()=>{try{await ctx.fiber.dispose();}finally{await fs.rm(root,{recursive:true,force:true});}});
  await ctx.plugin(LocalFileSystem,{cwd:work});
  await ctx.plugin(OhSubprocessRuntime,{workspaceRoots:[work],temporaryRoot});
  const files=new WorkspaceFiles(ctx,resolveConfig(WorkspaceFiles,{nativeOpen:false,search:searchConfig}));
  const run=async args=>{
    const handle=ctx.subprocess.spawn({argv:['rg','--no-config',...args],cwd:work,signal:signal(),graceMs:100,stdio:{stdin:'ignore',stdout:'pipe',stderr:'pipe'}});
    const [outcome,stdout,stderr]=await Promise.all([handle.done,bytes(handle.stdout),bytes(handle.stderr)]);
    assert.equal(await handle.waitForExit(),true);assert.equal(outcome.signal,null);
    return {...outcome,stdout,stderr:stderr.toString()};
  };
  const query=(request={},abort=signal())=>files.search({workspaceRoot:work},{query:'.txt',excludedPaths:[],includeHidden:false,respectGitignore:true,...request},abort);
  return {ctx,work,files,run,query};
}

test('0.3 default-root glob pruning reaches the real virtual rg',async t=>{
  const f=await fixture(t,{'src/a.ts':'a','src/b.js':'b','other/c.ts':'c','.git/secret.ts':'d'});
  const argv=search.buildGlobCommand({pattern:'src/*.ts'});
  assert.ok(argv.includes('--glob={src}/'));
  const actual=await f.run(argv);
  assert.equal(actual.exitCode,0,actual.stderr);
  assert.equal(actual.stdout.toString(),'src/a.ts\n');
});

test('NUL-separated path-sorted listing preserves newline and Unicode filenames',async t=>{
  const f=await fixture(t,{'a\nline.txt':'a','z.txt':'z','中.txt':'c','😀.txt':'d','\uE000.txt':'e','-dash.txt':'f'});
  const argv=['--files','--null','--path-separator=/','--sort=path'];
  const actual=await f.run(argv);
  assert.equal(actual.exitCode,0,actual.stderr);
  assert.deepEqual(actual.stdout,Buffer.from(['-dash.txt','a\nline.txt','z.txt','中.txt','\uE000.txt','😀.txt',''].join('\0')));
  assert.ok(actual.stdout.toString().split('\0').includes('a\nline.txt'));
});

test('an explicit dot root keeps its display prefix without changing the implicit root', async t => {
  const f = await fixture(t, { 'a.txt': 'a', 'nested/b.txt': 'b' });
  const implicit = await f.run(['--files', '--null', '--sort=path']);
  const explicit = await f.run(['--files', '--null', '--sort=path', '.']);
  assert.equal(implicit.exitCode, 0, implicit.stderr);
  assert.equal(explicit.exitCode, 0, explicit.stderr);
  assert.deepEqual(implicit.stdout, Buffer.from('a.txt\0nested/b.txt\0'));
  assert.deepEqual(explicit.stdout, Buffer.from('./a.txt\0./nested/b.txt\0'));
});

test('public WorkspaceFiles.search uses its actual NUL-delimited stream contract',async t=>{
  const f=await fixture(t,{'a\nline.txt':'a','sub/deep.txt':'b','ignore.js':'c','.git/private.txt':'x'});
  const result=await f.query();
  assert.deepEqual(result,{matches:[{path:'a\nline.txt',type:'file'},{path:'sub/deep.txt',type:'file'}],truncated:false,incomplete:false});
});

test('public search reruns an over-cap list in path order and preserves incomplete',async t=>{
  const f=await fixture(t,{'z.txt':'z','c.txt':'c','a.txt':'a','b.txt':'b'},{maxEntries:2,maxResults:10});
  const observed=[];
  const original=f.ctx.subprocess.spawn.bind(f.ctx.subprocess);
  f.ctx.subprocess.spawn=spec=>{observed.push([...spec.argv]);return original(spec);};
  const result=await f.query();
  assert.equal(observed.length,2);assert.ok(observed[1].includes('--sort=path'));
  assert.deepEqual(result,{matches:[{path:'a.txt',type:'file'},{path:'b.txt',type:'file'}],truncated:false,incomplete:true});
});

test('public search keeps ignore, literal exclusions, hidden and symlink policy',async t=>{
  const f=await fixture(t,{'.git/config':'x','.gitignore':'skip.txt\n','keep.txt':'a','skip.txt':'b','literal[1].txt':'c','.hidden.txt':'d'});
  await symlinkFixture('keep.txt',join(f.work,'link.txt'));
  const ordinary=await f.query({excludedPaths:['literal[1].txt']});
  assert.deepEqual(ordinary,{matches:[{path:'keep.txt',type:'file'}],truncated:false,incomplete:false});
  const all=await f.query({includeHidden:true,respectGitignore:false,excludedPaths:['literal[1].txt']});
  assert.deepEqual(all.matches,[{path:'.hidden.txt',type:'file'},{path:'keep.txt',type:'file'},{path:'skip.txt',type:'file'}]);
});

test('public search preserves the exact pre-abort reason without starting a process',async t=>{
  const f=await fixture(t,{'a.txt':'a'}),abort=new AbortController(),reason=new Error('cancel before search');
  abort.abort(reason);let starts=0;const original=f.ctx.subprocess.spawn.bind(f.ctx.subprocess);
  f.ctx.subprocess.spawn=spec=>{starts++;return original(spec);};
  await assert.rejects(f.query({},abort.signal),error=>error===reason);assert.equal(starts,0);
});
