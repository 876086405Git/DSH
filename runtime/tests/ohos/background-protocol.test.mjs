import { symlinkFixture } from './host-link-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, cp, rm } from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createRequire, registerHooks} from 'node:module';
test('new owner refuses original pinned scheduler without synchronous admission seam', async t=>{
 assert(process.env.DSH_BACKGROUND_OLD_PREFIX,'supply the prefix before OH scheduler boundaries');
 const directory=await mkdtemp(join(tmpdir(),'background-protocol-'));t.after(()=>rm(directory,{recursive:true,force:true}));
 await cp(new URL('../../ohos/lifecycle/',import.meta.url),join(directory,'lifecycle'),{recursive:true});
 await symlinkFixture(join(process.env.DSH_BACKGROUND_OLD_PREFIX,'node_modules'),join(directory,'node_modules'),'dir');
 globalThis[Symbol.for('dsh.go.ohos.sim')]=true;
 const {apply}=await import(pathToFileURL(join(directory,'lifecycle/index.mjs')));
 await assert.rejects(apply({}),{code:'ERR_OHOS_LIFECYCLE_PROTOCOL'});
});

async function currentOwner(t) {
 assert(process.env.DSH_LIFECYCLE_TEST_PREFIX, 'supply the current patched prefix');
 const directory = await mkdtemp(join(tmpdir(), 'background-current-protocol-'));
 t.after(() => rm(directory, {recursive: true, force: true}));
 await cp(new URL('../../ohos/lifecycle/', import.meta.url), join(directory, 'lifecycle'), {recursive: true});
 await symlinkFixture(join(process.env.DSH_LIFECYCLE_TEST_PREFIX, 'node_modules'), join(directory, 'node_modules'), 'dir');
 const entry = pathToFileURL(join(directory, 'lifecycle/index.mjs')).href;
 globalThis[Symbol.for('dsh.go.ohos.sim')] = true;
 return {entry, ...await import(entry)};
}

test('current scheduler, timeout and cold recovery protocols reach the next publication boundary', async t => {
 const {apply} = await currentOwner(t);
 await assert.rejects(apply({jobs: {hasActiveJobs() { return false; }}}), {code: 'ERR_OHOS_LIFECYCLE_PUBLICATION'});
});

test('current scheduler cannot hide an omitted persisted-data cold recovery boundary', async t => {
 const {entry, apply} = await currentOwner(t);
 const baseline = createRequire(join(process.env.DSH_BACKGROUND_OLD_PREFIX, 'package.json'));
 const unchanged = pathToFileURL(baseline.resolve('@deepseek-ai/dsh-session-data-persisted')).href;
 assert.equal((await import(unchanged)).ohosLifecycleRecoveryProtocol, undefined,
   'negative control must be the actual package without the cold recovery boundary');
 let resolved = 0, jobsReads = 0;
 const hook = registerHooks({resolve(specifier, context, next) {
   if (context.parentURL === entry && specifier === '@deepseek-ai/dsh-session-data-persisted') {
     resolved++;
     return {url: unchanged, shortCircuit: true};
   }
   return next(specifier, context);
 }});
 try {
   await assert.rejects(apply({get jobs() { jobsReads++; return {}; }}), {code: 'ERR_OHOS_LIFECYCLE_PROTOCOL'});
 } finally { hook.deregister(); }
 assert.equal(resolved, 1, 'the real unchanged package must be used at the owner import');
 assert.equal(jobsReads, 0, 'reject the missing recovery boundary before reading runtime services');
});
