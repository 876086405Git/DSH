// Storage boundaries not covered by the real cold-session list suites.
import assert from 'node:assert/strict';
import { writeFile, unlink, mkdtemp, rm, rename } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const prefix=resolve(process.argv[2]);
const pkg=prefix+'/node_modules/@deepseek-ai/';
const { Context } = await import(pathToFileURL(pkg+'cordis/lib/index.js'));
const owner = new Context();
try {
 const {DomainFacility, defineDomain,domainTable}=await import(pathToFileURL(pkg+'dsh-storage-domain/lib/index.js'));
 const {z}=await import(pathToFileURL(prefix+'/node_modules/zod/index.js'));
 let writes=0;
 const unit={loadAll:async()=>({tables:{sessions:{s:{title:'old'}}},global:null}),putRecord:async()=>{writes++},close:async()=>{}};
 const ctx={fiber:owner.fiber,emit(){},logger:{warn(){},error(){}},storage:{backend:{get:()=>({kv:{open:async()=>unit}})}}};
 const facility=new DomainFacility(ctx,{backend:'json'});
 const domain=await facility.open(defineDomain({name:'cache_test',version:1,tables:{sessions:domainTable(z.object({title:z.string()}))}}));
 const table=domain.table('sessions');
 assert.equal((await table.refresh('s')).title,'old');assert.equal(writes,0);
 await table.put('s',{title:'local'});
 assert.equal((await table.refresh('s')).title,'local');assert.equal(writes,1);
 await domain.close();
 console.log('PASS domain: a backend without record reads retains local data without writing it back');
 const {JsonStorageBackend}=await import(pathToFileURL(pkg+'dsh-storage-json/lib/index.js'));
 const disk=await mkdtemp(join(tmpdir(),'title-cache-record-'));
 try {
  const backend=new JsonStorageBackend(disk);
  const unit=await backend.kv.open({name:'cache_test',version:7,compatibleVersions:[6],tables:['sessions'],hasGlobal:false,layout:'per-record'});
  await unit.putRecord('sessions','s',{title:'one'});
  assert.deepEqual(await unit.readRecord('sessions','s'),{title:'one'});
  const file=disk+'/cache_test/sessions/s.json';
  await writeFile(file,JSON.stringify({version:6,record:{title:'compatible'}}));
  assert.equal((await unit.readRecord('sessions','s')).title,'compatible');
  await writeFile(file,JSON.stringify({version:8,record:{title:'future'}}));assert.equal(await unit.readRecord('sessions','s'),undefined);
  await writeFile(file,'{broken');assert.equal(await unit.readRecord('sessions','s'),undefined);
  await assert.rejects(unit.readRecord('sessions','../escape'));
  await unit.putRecord('sessions','s',{title:'one'});
  const replacing=(async()=>{for(let i=0;i<20;i++) {await writeFile(file+'.tmp',JSON.stringify({version:7,record:{title:i%2?'one':'two'}}));await rename(file+'.tmp',file);}})();
  for(let i=0;i<20;i++)assert.ok(['one','two'].includes((await unit.readRecord('sessions','s')).title));
  await replacing;await unlink(file);assert.equal(await unit.readRecord('sessions','s'),undefined);
  await unit.close();
 } finally {await rm(disk,{recursive:true,force:true});}
 console.log('PASS real JSON backend: versions, malformed, safe key, concurrent atomic replace, deletion');

} finally {await owner.fiber.dispose();}
