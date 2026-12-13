import test from 'node:test';import assert from 'node:assert/strict';
import fs from 'node:fs';import fsp from 'node:fs/promises';import path from 'node:path';import os from 'node:os';
import {randomUUID} from 'node:crypto';import {createRequire} from 'node:module';import {Worker} from 'node:worker_threads';import {once} from 'node:events';
import {createGrantAuthority} from '../../ohos/process/files/authority.mjs';
const require=createRequire(import.meta.url);
const publisher=require(process.env.OHOS_GRANT_PUBLISHER),binding=require(process.env.OHOS_GRANT_ADDON);
const authority=createGrantAuthority({hostLibrary:process.env.OHOS_GRANT_HOST,binding});
function worker(data){return new Worker(new URL('./workspace-shell-worker.mjs',import.meta.url),{workerData:{...data,binding:process.env.OHOS_GRANT_ADDON,host:process.env.OHOS_GRANT_HOST}});}
async function fixture(t,writable=true){const root=await fsp.mkdtemp(path.join(os.tmpdir(),'dsh-grant-shell-')),selected=path.join(root,'selected'),temporary=path.join(root,'temporary');await fsp.mkdir(selected);await fsp.mkdir(temporary);await fsp.writeFile(path.join(selected,'marker'),'MARKER');
 const uuid=randomUUID(),id='trusted:'+uuid,mountPoint='/workspaces/'+uuid;const fd=fs.openSync(selected,'r');publisher.workspaceGrant('publish',id,1,fd,writable);fs.closeSync(fd);
 t.after(()=>{publisher.workspaceGrant('retire',id,1);return fsp.rm(root,{recursive:true,force:true});});
 return{root,selected,temporary,id,mountPoint,descriptor:{id,generation:1,mountPoint,writable}};}
async function run(f,script,readOnly=false,extra={}){const job=authority.issue([f.descriptor],{readOnly,workspaceRoot:f.mountPoint});const w=worker({mounts:job.mounts,temporary:f.temporary,cwd:f.mountPoint,script,readOnly,filesystem:process.env.OHOS_GRANT_BASELINE_FS,...extra});
 const exit=once(w,'exit');const [message]=await once(w,'message');await exit;assert.equal(job.retire(),true);return message;}

test('real shell ls/cat/printf redirection/mkdir/mv/rm modify only the selected FD root',async t=>{
 const f=await fixture(t);const response=await run(f,"ls; cat marker; printf 'hello\\n' > written; mkdir child; mv written child/moved; cat child/moved; rm child/moved; rmdir child");
 assert.equal(response.failure,undefined);assert.equal(response.result.exitCode,0,JSON.stringify(response));assert.match(response.result.stdout,/marker/);assert.match(response.result.stdout,/MARKER/);assert.match(response.result.stdout,/hello/,JSON.stringify(response));
 assert.deepEqual(await fsp.readdir(f.selected),['marker']);assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});
test('task RO rejects writes while preserving real file and allows reading',async t=>{
 const f=await fixture(t);const read=await run(f,'cat marker',true);assert.equal(read.result.stdout,'MARKER');const response=await run(f,"printf BAD > marker",true);assert.equal(response.failure?.code,'EACCES');assert.equal(await fsp.readFile(path.join(f.selected,'marker'),'utf8'),'MARKER');
});
test('OS/grant RO cannot be widened by task request or caller strings',async t=>{
 const f=await fixture(t,false);assert.throws(()=>binding.issue('1'.repeat(64),f.id,1,true),{code:'ERR_WORKSPACE_READ_ONLY'});
 assert.throws(()=>binding.consume('2'.repeat(64)),{code:'ERR_WORKSPACE_TICKET'});
 const response=await run(f,'cat marker');assert.equal(response.result.stdout,'MARKER');
});
test('append and binary redirection preserve actual bytes',async t=>{
 const f=await fixture(t);await fsp.writeFile(path.join(f.selected,'raw'),Buffer.from([255,0]));const response=await run(f,"printf A > marker; printf B >> marker; cat raw > bytes; cat marker");assert.equal(response.result.exitCode,0);assert.equal(await fsp.readFile(path.join(f.selected,'marker'),'utf8'),'AB',JSON.stringify(response));assert.deepEqual(await fsp.readFile(path.join(f.selected,'bytes')),Buffer.from([255,0]));
});
test('root rename keeps chosen object and does not grant the replacement path',async t=>{
 const f=await fixture(t);await fsp.rename(f.selected,path.join(f.root,'moved'));await fsp.mkdir(f.selected);await fsp.writeFile(path.join(f.selected,'marker'),'WRONG');
 const response=await run(f,'cat marker');assert.equal(response.result.stdout,'MARKER');
});
test('user Worker cannot issue tickets or rebind initialized owner',async()=>{
 const w=worker({probeOwner:true});const exit=once(w,'exit');const [message]=await once(w,'message');await exit;
 assert.equal(message.issue,'ERR_WORKSPACE_OWNER');assert.equal(message.bind,'ERR_WORKSPACE_OWNER_ALREADY_BOUND');
});
test('ticket retire rejects old IO but keeps lease until actual Worker exit',async t=>{
 const f=await fixture(t),job=authority.issue([f.descriptor],{workspaceRoot:f.mountPoint});const w=worker({mounts:job.mounts,temporary:f.temporary,cwd:f.mountPoint,script:'cat marker',hold:true});
 t.after(()=>w.terminate());const [first]=await once(w,'message');assert.equal(first.result.stdout,'MARKER');
 assert.equal(publisher.workspaceGrant('status',f.id,1).leases,1);assert.equal(job.retire(),false);
 const next=once(w,'message');w.postMessage('read');assert.equal((await next)[0].afterError,'ERR_WORKSPACE_TASK_RETIRED');
 await w.terminate();assert.equal(job.retire(),true);assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});
test('unconsumed ticket can be retired before Worker creation and never revived',async t=>{
 const f=await fixture(t),job=authority.issue([f.descriptor],{workspaceRoot:f.mountPoint});assert.equal(job.retire(),true);assert.throws(()=>binding.consume(job.mounts[0].ticket),{code:'ERR_WORKSPACE_TICKET'});assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});
test('symlink escape and unrelated host path remain denied',async t=>{
 const f=await fixture(t);await fsp.writeFile(path.join(f.root,'outside'),'OUTSIDE');await fsp.symlink('../outside',path.join(f.selected,'link'));
 const response=await run(f,'cat link');assert.notEqual(response.result.exitCode,0);assert(!response.result.stdout.includes('OUTSIDE'));
 const absolute=await run(f,`cat '${path.join(f.root,'outside')}'`);assert.notEqual(absolute.result.exitCode,0);assert(!absolute.result.stdout.includes('OUTSIDE'));
});

test('scoped group and persistent redirection preserve cursor semantics',async t=>{
 const f=await fixture(t);const response=await run(f,"{ printf ABC; printf DEF; } > marker; cat marker; exec 3>marker; printf G >&3; printf H >&3; exec 3>&-; cat marker");assert.equal(response.result.exitCode,0);assert.equal(response.result.stdout,'ABCDEFGH');assert.equal(await fsp.readFile(path.join(f.selected,'marker'),'utf8'),'GH');
});
test('same native ticket is single-use and construction cleanup releases consumed lease',async t=>{
 const f=await fixture(t),job=authority.issue([f.descriptor],{workspaceRoot:f.mountPoint});const handle=binding.consume(job.mounts[0].ticket);
 assert.throws(()=>binding.consume(job.mounts[0].ticket),{code:'ERR_WORKSPACE_TICKET'});binding.close(handle);assert.equal(job.retire(),true);assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});
test('immediate Worker termination leaves no pending or consumed ticket lease',async t=>{
 const f=await fixture(t),job=authority.issue([f.descriptor],{workspaceRoot:f.mountPoint});const w=worker({mounts:job.mounts,temporary:f.temporary,cwd:f.mountPoint,script:'cat marker'});
 await w.terminate();assert.equal(job.retire(),true);assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});
test('native generation mismatch cannot issue a task capability',async t=>{
 const f=await fixture(t);assert.throws(()=>authority.issue([{...f.descriptor,generation:2}],{workspaceRoot:f.mountPoint}),{code:'ERR_WORKSPACE_GENERATION'});assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});

test('grant RO rejects actual shell write even when outer proxy is workspace-write',async t=>{
 const f=await fixture(t,false);const result=await run(f,'printf BAD > marker');
 assert(result.failure?.code==='ERR_WORKSPACE_READ_ONLY'||result.result?.exitCode!==0);
 assert.equal(await fsp.readFile(path.join(f.selected,'marker'),'utf8'),'MARKER');
});
test('partial filesystem construction releases already-consumed lease and unused ticket',async t=>{
 const f=await fixture(t),second=await fixture(t),job=authority.issue([f.descriptor],{workspaceRoot:f.mountPoint}),secondJob=authority.issue([second.descriptor],{workspaceRoot:second.mountPoint});
 const malformed=[job.mounts[0],{...secondJob.mounts[0],mountPoint:job.mounts[0].mountPoint}];
 const w=worker({mounts:malformed,temporary:f.temporary,cwd:f.mountPoint,script:'cat marker'});const exit=once(w,'exit');const [message]=await once(w,'message');await exit;
 assert.equal(message.failure.code,'ERR_WORKSPACE_MOUNT');assert.equal(job.retire(),true);assert.equal(secondJob.retire(),true);
 assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);assert.equal(publisher.workspaceGrant('status',second.id,1).leases,0);
});

test('narrower task scope is rejected rather than expanded to the whole grant',async t=>{
 const f=await fixture(t);assert.throws(()=>authority.issue([f.descriptor],{workspaceRoot:f.mountPoint+'/sub'}),{code:'ERR_WORKSPACE_SCOPE_UNSUPPORTED'});
 assert.throws(()=>authority.issue([f.descriptor]),{code:'ERR_WORKSPACE_SCOPE_UNSUPPORTED'});assert.equal(publisher.workspaceGrant('status',f.id,1).leases,0);
});


test('mv into an existing directory uses one basename for plain, trailing-slash and absolute directory sources', async t => {
  const marker = Buffer.from('MV\0尾\n', 'utf8');
  for (const form of ['plain', 'relative-trailing', 'absolute-trailing']) {
    const f = await fixture(t);
    await fsp.mkdir(path.join(f.selected, 'parent/src'), { recursive: true });
    await fsp.mkdir(path.join(f.selected, 'dest/parent'), { recursive: true });
    await fsp.writeFile(path.join(f.selected, 'parent/src/marker'), marker);
    const source = form === 'plain' ? 'parent/src' : form === 'relative-trailing' ? 'parent/src/' : `${f.mountPoint}/parent/src/`;
    const response = await run(f, `mv -v '${source}' dest`);
    t.diagnostic(JSON.stringify({ form, source, failure: response.failure ?? null, result: response.result }));
    assert.equal(response.failure, undefined);
    assert.equal(response.result.exitCode, 0, JSON.stringify(response));
    assert.equal(response.result.stderr, '');
    assert.equal(response.result.stdout, `renamed '${source}' -> 'dest/src'\n`);
    assert.deepEqual(await fsp.readFile(path.join(f.selected, 'dest/src/marker')), marker);
    await assert.rejects(fsp.lstat(path.join(f.selected, 'parent/src')), { code: 'ENOENT' });
    assert.deepEqual(await fsp.readdir(path.join(f.selected, 'dest/parent')), []);
    assert.deepEqual((await fsp.readdir(path.join(f.selected, 'dest'))).sort(), ['parent', 'src']);
    assert.equal(publisher.workspaceGrant('status', f.id, 1).leases, 0);
  }
});

test('recursive cp into an existing directory keeps one basename and preserves the source with a trailing slash', async t => {
  const marker = Buffer.from('S82-marker\0尾\n', 'utf8');
  assert.equal(marker.length, 15);
  const readMarker = async filename => {
    try { return await fsp.readFile(filename); }
    catch (error) { if (error.code === 'ENOENT') return null; throw error; }
  };
  for (const form of ['plain', 'relative-trailing', 'absolute-trailing']) {
    const f = await fixture(t);
    await fsp.mkdir(path.join(f.selected, 'parent/src'), { recursive: true });
    await fsp.mkdir(path.join(f.selected, 'dest/parent'), { recursive: true });
    await fsp.writeFile(path.join(f.selected, 'parent/src/marker'), marker);
    const source = form === 'plain' ? 'parent/src'
      : form === 'relative-trailing' ? 'parent/src/' : `${f.mountPoint}/parent/src/`;
    const response = await run(f, `cp -r -v '${source}' dest`);
    const sourceMarker = await readMarker(path.join(f.selected, 'parent/src/marker'));
    const targetMarker = await readMarker(path.join(f.selected, 'dest/src/marker'));
    const wrongMarker = await readMarker(path.join(f.selected, 'dest/parent/src/marker'));
    const destination = (await fsp.readdir(path.join(f.selected, 'dest'))).sort();
    const preservedParent = await fsp.readdir(path.join(f.selected, 'dest/parent'));
    const leases = publisher.workspaceGrant('status', f.id, 1).leases;
    t.diagnostic(JSON.stringify({ form, source, root: f.root, grantId: f.id,
      failure: response.failure ?? null, result: response.result,
      sourceMarkerHex: sourceMarker?.toString('hex') ?? null,
      targetMarkerHex: targetMarker?.toString('hex') ?? null,
      wrongMarkerHex: wrongMarker?.toString('hex') ?? null, destination, preservedParent, leases }));
    assert.equal(response.failure, undefined);
    assert.equal(response.result.exitCode, 0, JSON.stringify(response));
    assert.equal(response.result.stderr, '');
    assert.equal(response.result.stdout, `'${source}' -> '${f.mountPoint}/dest/src'\n`);
    assert.deepEqual(targetMarker, marker);
    assert.deepEqual(sourceMarker, marker);
    assert.equal(wrongMarker, null);
    assert.deepEqual(preservedParent, []);
    assert.deepEqual(destination, ['parent', 'src']);
    assert.equal(leases, 0);
  }
});

test('forced rm reports read-only rejection and still ignores absent files and directories', async t => {
 const f = await fixture(t);
 const child = Buffer.from('CHILD\0KEEP\n');
 const physicalMarker = Buffer.from('TEMPORARY_MARKER');
 await fsp.writeFile(path.join(f.temporary, 'marker'), physicalMarker);
 await fsp.mkdir(path.join(f.selected, 'directory'));
 await fsp.writeFile(path.join(f.selected, 'directory/child'), child);
 const commands = [
  { command: 'rm -f marker', denied: true },
  { command: 'rm -f absent-file', denied: false },
  { command: 'rm -f marker/child', denied: false },
  { command: 'rm -rf directory', denied: true },
  { command: 'rm -rf absent-directory', denied: false },
 ];
 const observations = [];
 for (const entry of commands) {
  const response = await run(f, entry.command, true);
  observations.push({ ...entry, response,
   markerHex: (await fsp.readFile(path.join(f.selected, 'marker'))).toString('hex'),
   childHex: (await fsp.readFile(path.join(f.selected, 'directory/child'))).toString('hex'),
   grant: publisher.workspaceGrant('status', f.id, 1),
  });
 }
 const physicalResponse = await run(f, 'rm -f marker/child', true, { cwd: f.temporary });
 const physical = { command: 'rm -f marker/child', response: physicalResponse,
  markerHex: (await fsp.readFile(path.join(f.temporary, 'marker'))).toString('hex'),
  grant: publisher.workspaceGrant('status', f.id, 1),
 };
 // Capture every requested command before the behavioral assertions so a
 // failed refusal does not hide the missing-path controls or lease cleanup.
 t.diagnostic(JSON.stringify({ fixtureRoot: f.root, readOnly: true, observations, physical }));
 for (const entry of observations) {
  const message = JSON.stringify(entry);
  assert.equal(entry.response.failure, undefined, message);
  assert.equal(entry.response.result.stdout, '', message);
  assert.equal(entry.markerHex, Buffer.from('MARKER').toString('hex'), message);
  assert.equal(entry.childHex, child.toString('hex'), message);
  assert.equal(entry.grant.leases, 0, message);
  if (entry.denied) {
   assert.notEqual(entry.response.result.exitCode, 0, message);
   assert.match(entry.response.result.stderr, /EACCES|OHOS_SANDBOX_DENIED/, message);
  } else {
   assert.equal(entry.response.result.exitCode, 0, message);
   assert.equal(entry.response.result.stderr, '', message);
  }
 }
 assert.equal(physical.response.failure, undefined, JSON.stringify(physical));
 assert.equal(physical.response.result.exitCode, 0, JSON.stringify(physical));
 assert.equal(physical.response.result.stdout, '', JSON.stringify(physical));
 assert.equal(physical.response.result.stderr, '', JSON.stringify(physical));
 assert.equal(physical.markerHex, physicalMarker.toString('hex'), JSON.stringify(physical));
 assert.equal(physical.grant.leases, 0, JSON.stringify(physical));
 assert.equal(fs.existsSync(path.join(f.selected, 'absent-file')), false);
 assert.equal(fs.existsSync(path.join(f.selected, 'absent-directory')), false);
});

test('rmdir parents reports a nonempty parent and continues later operands', async t => {
 const f = await fixture(t);
 const keep = Buffer.from('KEEP\0BYTES\n');
 for (const name of ['empty/leaf', 'blocked/leaf', 'next/leaf']) {
  await fsp.mkdir(path.join(f.selected, name), { recursive: true });
 }
 await fsp.writeFile(path.join(f.selected, 'blocked/keep'), keep);
 const observe = async () => ({
  selectedExists: fs.existsSync(f.selected),
  emptyExists: fs.existsSync(path.join(f.selected, 'empty')),
  emptyLeafExists: fs.existsSync(path.join(f.selected, 'empty/leaf')),
  blockedExists: fs.existsSync(path.join(f.selected, 'blocked')),
  blockedLeafExists: fs.existsSync(path.join(f.selected, 'blocked/leaf')),
  nextExists: fs.existsSync(path.join(f.selected, 'next')),
  nextLeafExists: fs.existsSync(path.join(f.selected, 'next/leaf')),
  markerHex: (await fsp.readFile(path.join(f.selected, 'marker'))).toString('hex'),
  keepHex: (await fsp.readFile(path.join(f.selected, 'blocked/keep'))).toString('hex'),
  grant: publisher.workspaceGrant('status', f.id, 1),
 });
 const first = { command: 'rmdir -p empty/leaf' };
 first.response = await run(f, first.command);
 first.state = await observe();
 const second = { command: 'rmdir -pv blocked/leaf next/leaf' };
 second.response = await run(f, second.command);
 second.state = await observe();
 // Record both operations and completed filesystem effects before asserting
 // the failed parent's result, including the later operand's successful work.
 t.diagnostic(JSON.stringify({ fixtureRoot: f.root, observations: [first, second] }));
 for (const entry of [first, second]) {
  assert.equal(entry.response.failure, undefined, JSON.stringify(entry));
  assert.equal(entry.state.selectedExists, true, JSON.stringify(entry));
  assert.equal(entry.state.markerHex, Buffer.from('MARKER').toString('hex'), JSON.stringify(entry));
  assert.equal(entry.state.keepHex, keep.toString('hex'), JSON.stringify(entry));
  assert.equal(entry.state.grant.leases, 0, JSON.stringify(entry));
 }
 assert.equal(first.response.result.exitCode, 0, JSON.stringify(first));
 assert.equal(first.response.result.stdout, '', JSON.stringify(first));
 assert.equal(first.response.result.stderr, '', JSON.stringify(first));
 assert.equal(first.state.emptyExists, false, JSON.stringify(first));
 assert.equal(first.state.emptyLeafExists, false, JSON.stringify(first));
 assert.equal(first.state.blockedLeafExists, true, JSON.stringify(first));
 assert.equal(first.state.nextLeafExists, true, JSON.stringify(first));
 assert.equal(second.state.emptyExists, false, JSON.stringify(second));
 assert.equal(second.state.blockedExists, true, JSON.stringify(second));
 assert.equal(second.state.blockedLeafExists, false, JSON.stringify(second));
 assert.equal(second.state.nextExists, false, JSON.stringify(second));
 assert.equal(second.state.nextLeafExists, false, JSON.stringify(second));
 assert.equal(second.response.result.stdout,
  "rmdir: removing directory, 'blocked/leaf'\nrmdir: removing directory, 'next/leaf'\nrmdir: removing directory, 'next'\n", JSON.stringify(second));
 assert.equal(second.response.result.exitCode, 1, JSON.stringify(second));
 assert.equal(second.response.result.stderr,
  "rmdir: failed to remove 'blocked': Directory not empty\n", JSON.stringify(second));
});
