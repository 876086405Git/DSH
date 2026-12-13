import test,{before,after} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {VirtualSubprocessRuntime} from '../../ohos/process/runtime.mjs';
let root,work,runtime;
const input='甲🙂e\u0301\t乙\n'; // 15 UTF-8 bytes, 7 code points, 1 newline, 2 words.
before(async()=>{root=await mkdtemp(join(tmpdir(),'ohos-wc-'));work=join(root,'work');const temp=join(root,'temp');await mkdir(work);await mkdir(temp);await writeFile(join(work,'input.txt'),input);await writeFile(join(work,'second.txt'),'x\n');await writeFile(join(work,'empty.txt'),'');runtime=new VirtualSubprocessRuntime({workspaceRoots:[work],temporaryRoot:temp});});
after(async()=>{await runtime?.dispose();await rm(root,{recursive:true,force:true});});
async function run(command){
 const h=runtime.spawn({argv:['bash','-c',command],cwd:work,env:{LC_ALL:'C.UTF-8',LANG:'C.UTF-8'},graceMs:100,stdio:{stdin:'ignore',stdout:{maxBytes:65536},stderr:{maxBytes:65536}}});
 const result=await h.done;assert.equal(result.exitCode,0);assert.equal(result.signal,null);assert.equal(h.collected.stderr.readFrom(0).text,'');assert(await h.waitForExit());return h.collected.stdout.readFrom(0).text;
}
const lines=text=>text.trim().split('\n').map(line=>line.trim().split(/\s+/u));
test('wc combines separate character and byte columns on stdin in fixed order',async()=>{
 for(const flags of ['-cm','-mc','--chars --bytes','-c -m -c'])assert.deepEqual(lines(await run(`wc ${flags} < input.txt`)),[['7','15']],flags);
});
test('wc combined line and word options retain both Unicode counts',async()=>{
 assert.deepEqual(lines(await run('wc -lcm < input.txt')),[['1','7','15']]);assert.deepEqual(lines(await run('wc -mclw < input.txt')),[['1','2','7','15']]);
});
test('wc default and single-selection behavior retain bytes and Unicode code points',async()=>{
 for(const [flags,expected] of [['',['1','2','15']],['-c',['15']],['-m',['7']],['-l',['1']],['-w',['2']],['-lc',['1','15']],['-lm',['1','7']]])assert.deepEqual(lines(await run(`wc ${flags} < input.txt`)),[expected],flags);
});
test('wc files and total keep independent byte and character sums and aligned columns',async()=>{
 const text=await run('wc -cm input.txt second.txt');assert.deepEqual(lines(text),[['7','15','input.txt'],['2','2','second.txt'],['9','17','total']]);
 const rows=text.trimEnd().split('\n');assert.equal(rows[0].indexOf('input.txt'),rows[1].indexOf('second.txt'));assert.equal(rows[0].indexOf('input.txt'),rows[2].indexOf('total'));
 assert.deepEqual(lines(await run('wc -mclw input.txt second.txt')),[['1','2','7','15','input.txt'],['1','1','2','2','second.txt'],['2','3','9','17','total']]);
});
test('wc byte/character counts survive a real virtual pipeline',async()=>{assert.deepEqual(lines(await run('cat input.txt | wc -mc')),[['7','15']]);});
test('wc empty input retains both zero columns',async()=>{assert.deepEqual(lines(await run('wc -cm < empty.txt')),[['0','0']]);});

test('wc character counts include a leading UTF-8 BOM',async t=>{
 const {readFile,lstat,chmod}=await import('node:fs/promises');
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const inputs=[{name:'bom.txt',hex:'efbbbf41'},{name:'plain.txt',hex:'41'}];
 const queries=[
  {id:'A',command:'wc -m bom.txt',expected:'2 bom.txt\n'},
  {id:'B',command:'wc -m plain.txt',expected:'1 plain.txt\n'},
  {id:'C',command:'wc -c bom.txt',expected:'4 bom.txt\n'},
  {id:'D',command:'wc -l bom.txt',expected:'0 bom.txt\n'},
 ];
 const report={kind:'wc-bom-characters',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const snapshot=async()=>Promise.all(inputs.map(async input=>{
  const path=join(owned,input.name),stat=await lstat(path,{bigint:true}),content=await readFile(path);
  return {name:input.name,regularFile:stat.isFile(),mode:stat.mode.toString(),permissions:(stat.mode&0o7777n).toString(8),
   size:stat.size.toString(),dev:stat.dev.toString(),ino:stat.ino.toString(),nlink:stat.nlink.toString(),
   uid:stat.uid.toString(),gid:stat.gid.toString(),mtimeNs:stat.mtimeNs.toString(),ctimeNs:stat.ctimeNs.toString(),content:pack(content)};
 }));
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   if(owned){
    await rm(owned,{recursive:true,force:true});
    let absent=false;
    try{await lstat(owned);}catch(error){if(error?.code==='ENOENT')absent=true;else throw error;}
    assert.equal(absent,true,'owned directory removed');
    report.cleanup={owned,removed:absent,live:runtime.live.size,prepared:runtime.prepared.size};
   }else report.cleanup={owned:null,removed:null};
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await mkdtemp(join(work,'wc-bom-'));report.owned=owned;
  for(const input of inputs){const path=join(owned,input.name);await writeFile(path,Buffer.from(input.hex,'hex'));await chmod(path,0o644);}
  report.initial=await snapshot();
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,expected:pack(Buffer.from(query.expected,'utf8')),
    startedUTC:new Date().toISOString(),result:null,waitForExit:null,executionError:null,stdout:null,stderr:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=runtime.spawn({argv,cwd:owned,env:{LC_ALL:'C.UTF-8',LANG:'C.UTF-8'},graceMs:100,
     stdio:{stdin:'ignore',stdout:{maxBytes:65536},stderr:{maxBytes:65536}}});
    row.result=await handle.done;row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   row.files=await snapshot();row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,4,'four commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);assert.equal(row.result.signal,null,`${row.id} signal`);assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['B','C','D']){
   const row=report.observations.find(item=>item.id===id);assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  for(let i=0;i<inputs.length;i++){
   assert.equal(report.initial[i].regularFile,true,'ordinary fixture file');assert.equal(report.initial[i].permissions,'644','fixture mode');
   assert.deepEqual(report.initial[i].content,pack(Buffer.from(inputs[i].hex,'hex')),'exact fixture bytes');
  }
  for(const row of report.observations){
   assert.deepEqual(row.files,report.initial,`${row.id} file content and metadata unchanged`);
   assert.equal(row.live,0,`${row.id} live handles`);assert.equal(row.prepared,0,`${row.id} prepared tickets`);
  }
  report.phase='target';
  const target=report.observations[0];assert.deepEqual(target.stdout.raw,target.expected,'leading UTF-8 BOM contributes one character');
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('wc words split at ASCII vertical tab and form feed',async t=>{
 const {readFile,lstat,chmod}=await import('node:fs/promises');
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const inputs=[{name:'ascii.txt',hex:'610b620c63'},{name:'plain.txt',hex:'612062'}];
 const queries=[
  {id:'A',command:'wc -w ascii.txt',expected:'3 ascii.txt\n'},
  {id:'B',command:'wc -w plain.txt',expected:'2 plain.txt\n'},
  {id:'C',command:'wc -c ascii.txt',expected:'5 ascii.txt\n'},
  {id:'D',command:'wc -l ascii.txt',expected:'0 ascii.txt\n'},
 ];
 const report={kind:'wc-ascii-word-separators',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const snapshot=async()=>Promise.all(inputs.map(async input=>{
  const path=join(owned,input.name),stat=await lstat(path,{bigint:true}),content=await readFile(path);
  return {name:input.name,regularFile:stat.isFile(),mode:stat.mode.toString(),permissions:(stat.mode&0o7777n).toString(8),
   size:stat.size.toString(),dev:stat.dev.toString(),ino:stat.ino.toString(),nlink:stat.nlink.toString(),
   uid:stat.uid.toString(),gid:stat.gid.toString(),mtimeNs:stat.mtimeNs.toString(),ctimeNs:stat.ctimeNs.toString(),content:pack(content)};
 }));
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   if(owned){
    await rm(owned,{recursive:true,force:true});
    let absent=false;
    try{await lstat(owned);}catch(error){if(error?.code==='ENOENT')absent=true;else throw error;}
    assert.equal(absent,true,'owned directory removed');
    report.cleanup={owned,removed:absent,live:runtime.live.size,prepared:runtime.prepared.size};
   }else report.cleanup={owned:null,removed:null};
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await mkdtemp(join(work,'wc-ascii-'));report.owned=owned;
  for(const input of inputs){const path=join(owned,input.name);await writeFile(path,Buffer.from(input.hex,'hex'));await chmod(path,0o644);}
  report.initial=await snapshot();
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,expected:pack(Buffer.from(query.expected,'utf8')),
    startedUTC:new Date().toISOString(),result:null,waitForExit:null,executionError:null,stdout:null,stderr:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=runtime.spawn({argv,cwd:owned,env:{LC_ALL:'C.UTF-8',LANG:'C.UTF-8'},graceMs:100,
     stdio:{stdin:'ignore',stdout:{maxBytes:65536},stderr:{maxBytes:65536}}});
    row.result=await handle.done;row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   row.files=await snapshot();row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,4,'four commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);assert.equal(row.result.signal,null,`${row.id} signal`);assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['B','C','D']){
   const row=report.observations.find(item=>item.id===id);assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  for(let i=0;i<inputs.length;i++){
   assert.equal(report.initial[i].regularFile,true,'ordinary fixture file');assert.equal(report.initial[i].permissions,'644','fixture mode');
   assert.deepEqual(report.initial[i].content,pack(Buffer.from(inputs[i].hex,'hex')),'exact fixture bytes');
  }
  for(const row of report.observations){
   assert.deepEqual(row.files,report.initial,`${row.id} file content and metadata unchanged`);
   assert.equal(row.live,0,`${row.id} live handles`);assert.equal(row.prepared,0,`${row.id} prepared tickets`);
  }
  report.phase='target';
  const target=report.observations[0];assert.deepEqual(target.stdout.raw,target.expected,'ASCII vertical tab and form feed end words');
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});
