import test,{after} from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {continuous} from './transient-task-fixture.mjs';
import {audioCalls} from './background-audio-fixture.mjs';

// Keep the production owners intact; substitute only their system imports.
const directory=await fs.mkdtemp(path.join(os.tmpdir(),'background-task-'));
after(()=>fs.rm(directory,{recursive:true,force:true}));
for(const name of ['RemoteAudioTask','OhosSpeechCallBackground']){
 const source=await fs.readFile(new URL(`../../../app/ohos/entry/src/main/ets/plugins/${name}.ets`,import.meta.url),'utf8');
 const imports=`import {backgroundTaskManager,wantAgent} from '${new URL('./transient-task-fixture.mjs',import.meta.url)}';\n`+
  (name==='RemoteAudioTask'?`import {audio,hilog} from '${new URL('./background-audio-fixture.mjs',import.meta.url)}';\n`:'');
 await fs.writeFile(path.join(directory,name+'.mts'),imports+source.replace(/^import .+;\n/gm,''));
}
const {RemoteAudioTask,prepareRemoteAudioAgent}=await import(pathToFileURL(path.join(directory,'RemoteAudioTask.mts')));
const {OhosSpeechCallBackground}=await import(pathToFileURL(path.join(directory,'OhosSpeechCallBackground.mts')));
const context={applicationInfo:{name:'test.dsh'},abilityInfo:{name:'EntryAbility'}};
const flush=()=>new Promise(resolve=>setImmediate(resolve));
function reset(){
 Object.assign(continuous,{requests:[],stops:[],startError:null,startDeferred:null,stopError:null});
 continuous.listeners.clear();audioCalls.length=0;
}

test('remote audio request reaches renderer and stops its accepted task',async t=>{
 reset();
 const owner=new RemoteAudioTask(context);
 t.after(async()=>{owner.stop();await flush();});
 await owner.start(prepareRemoteAudioAgent(context));
 assert.deepEqual(continuous.requests.map(row=>row.request.backgroundTaskModes),[[2]]);
 assert.deepEqual(audioCalls,['create','start'],'a valid continuous request must reach renderer startup');
 owner.stop();await flush();
 assert.deepEqual(continuous.stops.map(row=>row.id),[73]);
 assert.deepEqual(audioCalls,['create','start','stop','release']);
});

test('speech call request obtains and stops its accepted task',async t=>{
 reset();
 const owner=new OhosSpeechCallBackground(context,()=>{});
 t.after(async()=>{owner.stop();await flush();});
 assert.equal(await owner.start(),true,'both audio modes must be accepted before reporting a live lease');
 assert.deepEqual(continuous.requests.map(row=>row.request.backgroundTaskModes),[[3,2]]);
 owner.stop();await flush();
 assert.deepEqual(continuous.stops.map(row=>row.id),[73]);
});
