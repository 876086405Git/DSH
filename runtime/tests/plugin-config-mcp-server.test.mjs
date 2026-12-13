// A managed MCP server row is the one core row the plugin-config routes admit,
// and only for its advanced options.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {writeFileSync,mkdirSync} from 'node:fs';
import {join} from 'node:path';
import {createPluginConfig} from '../bridge/dsh-go-bridge/lib/plugin-config.js';
import {withSources} from './plugin-config-source-fixture.mjs';
const base='/dsh-go/v1/plugin-config',MANAGER='@deepseek-ai/dsh-mcp-manager',SERVER=MANAGER+'/server';
// Like the manager's own row schema: oauth and reconnect pass through unchecked.
const schema=Object.assign(value=>value,{toJSON:()=>({uid:1,refs:{1:{type:'object',dict:{serverName:2,url:2,oauth:3}},2:{type:'string'},3:{type:'any'}}})});
const plain=Object.assign(value=>value,{toJSON:()=>({uid:1,refs:{1:{type:'object',dict:{title:2}},2:{type:'string'}}})});
const docs=()=>({serverName:'docs',transport:'streamable-http',url:'https://mcp.example.test/mcp',headers:{Authorization:'Bearer SYNTHETIC_TOKEN'},oauth:{clientId:'synthetic-client',requestTimeoutMs:5000},toolLoading:'on-demand'});
function entry(id,name,config,Config=schema){return {options:{id,name,config},fiber:{state:2,runtime:{Config,callback(){}},config}};}
// below: what the layers under a row hold, by row id.
function fixture(below={}){
 const entries=[
  entry('mcp-server-docs',SERVER,docs()),
  entry('mcp-server-plain',SERVER,{serverName:'plain',transport:'stdio',command:'tool'}),
  entry('mcp-manager',MANAGER,{title:'core'},plain),
  entry('docs-server',SERVER,docs()),
  entry('mcp-server-host','unit-host',{title:'core'},plain),
 ];
 const editor={canWrite:()=>true,entries:()=>entries,configuration:()=>entries.map(entry=>({entry,inherited:below[entry.options.id]??{},override:entry.options.config})),async edit(entry,update){entry.options.config=await update(entry.options.config,below[entry.options.id]??{});entry.fiber.config=entry.options.config;}};
 const ctx={get:name=>name==='loader'?{entries:()=>entries}:name==='configEditor'?editor:undefined};
 const f=withSources(ctx,entries);editor.documentPath=join(f.root,'cordis.patch.yml');writeFileSync(editor.documentPath,'[]\n');
 // The manager ships inside the installation, and a core bundle declares its row;
 // server rows come from the profile, in no bundle.
 const dir=join(f.install,'node_modules',MANAGER),manifestPath=join(dir,'package.json');mkdirSync(join(dir,'lib'),{recursive:true});writeFileSync(manifestPath,JSON.stringify({name:MANAGER}));
 for(const [name,file] of [[MANAGER,join(dir,'lib/index.js')],[SERVER,join(dir,'lib/server-row.js')]]){writeFileSync(file,'export function apply(){}\n');f.files.set(name,file);f.packages.set(name,{name:MANAGER,dir,manifestPath});}
 f.files.set('unit-host',join(f.install,'index.js'));f.packages.set('unit-host',{name:'unit-host',dir:f.install,manifestPath:join(f.install,'package.json')});
 f.bundle.rows=[];f.bundles[0].rows.push({rowId:'mcp-manager',moduleName:MANAGER});
 let answer;
 const api=createPluginConfig(ctx,{send(_res,status,body){answer={status,body}},readBody:async req=>Buffer.from(JSON.stringify(req.input))});
 const config=id=>entries.find(e=>e.options.id===id).options.config;
 return {config,async request(id,method='GET',input){answer=undefined;await api.handle({method,input,headers:{'content-type':'application/json'}},{},id===undefined?base:base+'/'+encodeURIComponent(id));return answer;}};
}
async function write(f,id,ops){const {body}=await f.request(id);return f.request(id,'POST',{revision:body.revision,ops});}
test('a server row is listed as writable and shows only its advanced options',async()=>{
 const f=fixture(),rows=Object.fromEntries((await f.request()).body.entries.map(e=>[e.entryId,e]));
 assert.deepEqual([rows['mcp-server-docs'].kind,rows['mcp-server-docs'].owner,rows['mcp-server-docs'].configurable,rows['mcp-server-docs'].writable],['mcp-server','core',true,true]);
 const read=await f.request('mcp-server-docs');assert.equal(read.status,200);
 assert.deepEqual(read.body.value,{toolLoading:'on-demand',oauth:{requestTimeoutMs:5000}});
 assert.doesNotMatch(JSON.stringify(read.body),/SYNTHETIC_TOKEN|synthetic-client|mcp\.example\.test/);
});
test('advanced options are written; the rest of the row stays as it was',async()=>{
 const f=fixture();
 const done=await write(f,'mcp-server-docs',[
  {op:'set',path:['toolLoading'],value:'eager'},{op:'set',path:['toolCallTimeoutMs'],value:90000},{op:'set',path:['startupTimeoutMs'],value:20000},{op:'set',path:['closeTimeoutMs'],value:3000},
  {op:'set',path:['reconnect','maxAttempts'],value:3},{op:'set',path:['reconnect','enabled'],value:true},{op:'set',path:['oauth','authorizationTimeoutMs'],value:120000},{op:'unset',path:['oauth','requestTimeoutMs']},
 ]);
 assert.equal(done.status,200);
 assert.deepEqual(f.config('mcp-server-docs'),{...docs(),toolLoading:'eager',toolCallTimeoutMs:90000,startupTimeoutMs:20000,closeTimeoutMs:3000,reconnect:{maxAttempts:3,enabled:true},oauth:{clientId:'synthetic-client',authorizationTimeoutMs:120000}});
 assert.equal((await write(f,'mcp-server-plain',[{op:'set',path:['reconnect'],value:{enabled:false}}])).status,200);
 assert.deepEqual(f.config('mcp-server-plain').reconnect,{enabled:false});
});
for(const op of [
 {op:'set',path:['url'],value:'https://elsewhere.test'},{op:'set',path:['headers','Authorization'],value:'x'},{op:'set',path:['serverName'],value:'other'},
 {op:'set',path:['transport'],value:'stdio'},{op:'set',path:['enabled'],value:false},{op:'unset',path:['url']},
 {op:'set',path:['oauth'],value:{}},{op:'unset',path:['oauth']},{op:'set',path:['oauth','clientId'],value:'other'},{op:'set',path:['reconnect'],value:{enabled:true,extra:1}},
])test(`${op.op} ${op.path.join('.')} is not an advanced option and is refused`,async()=>{
 const f=fixture(),answer=await write(f,'mcp-server-docs',[op]);
 assert.equal(answer.status,400);assert.equal(answer.body.error.code,'invalid-operation');assert.deepEqual(f.config('mcp-server-docs'),docs());
});
for(const [path,value] of [[['toolLoading'],'lazy'],[['toolCallTimeoutMs'],0],[['startupTimeoutMs'],2147483648],[['closeTimeoutMs'],'5'],[['reconnect','maxAttempts'],1.5],[['reconnect','initialDelayMs'],-1],[['reconnect','enabled'],'yes'],[['oauth','requestTimeoutMs'],0]])test(`${path.join('.')} = ${JSON.stringify(value)} is refused with its path`,async()=>{
 const f=fixture(),answer=await write(f,'mcp-server-docs',[{op:'set',path,value}]);
 assert.equal(answer.status,422);assert.deepEqual(answer.body.error.path,path);assert.deepEqual(f.config('mcp-server-docs'),docs());
});
test('an unset reconnect option goes back to what the layers below hold, else away',async()=>{
 const f=fixture({'mcp-server-plain':{reconnect:{maxAttempts:3}}});
 assert.equal((await write(f,'mcp-server-plain',[{op:'set',path:['reconnect'],value:{maxAttempts:7,initialDelayMs:1000,maxDelayMs:8000}}])).status,200);
 assert.equal((await write(f,'mcp-server-plain',[{op:'unset',path:['reconnect','maxAttempts']},{op:'unset',path:['reconnect','initialDelayMs']}])).status,200);
 assert.deepEqual(f.config('mcp-server-plain').reconnect,{maxAttempts:3,maxDelayMs:8000});
});
test('a first reconnect wait longer than the longest one is refused, defaults included',async()=>{
 const f=fixture();
 for(const ops of [[{op:'set',path:['reconnect','initialDelayMs'],value:60000}],[{op:'set',path:['reconnect'],value:{initialDelayMs:2000,maxDelayMs:1000}}]]){
  const answer=await write(f,'mcp-server-docs',ops);assert.equal(answer.status,422);assert.deepEqual(answer.body.error.path,ops[0].path);
 }
 assert.deepEqual(f.config('mcp-server-docs'),docs());
 assert.equal((await write(f,'mcp-server-docs',[{op:'set',path:['reconnect'],value:{initialDelayMs:60000,maxDelayMs:60000}}])).status,200);
});
test('an OAuth timeout does not turn sign-in on for a server without it',async()=>{
 const f=fixture(),answer=await write(f,'mcp-server-plain',[{op:'set',path:['oauth','requestTimeoutMs'],value:5000}]);
 assert.equal(answer.status,400);assert.equal(f.config('mcp-server-plain').oauth,undefined);
});
for(const id of ['mcp-manager','docs-server','mcp-server-host'])test(`core row ${id} stays refused`,async()=>{
 const f=fixture(),before=structuredClone(f.config(id));
 assert.equal((await f.request(id)).status,403);
 assert.equal((await f.request(id,'POST',{revision:'R',ops:[{op:'set',path:['toolLoading'],value:'eager'}]})).status,403);
 assert.deepEqual(f.config(id),before);
 const listed=(await f.request()).body.entries.find(e=>e.entryId===id);assert(!listed.configurable&&!listed.writable&&listed.kind!=='mcp-server');
});
