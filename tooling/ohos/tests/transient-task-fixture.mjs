export const timers=new Map();let next=1;
export const setTimeout=(fn,ms)=>{const id=next++;timers.set(id,{fn,ms});return id;};
export const clearTimeout=id=>timers.delete(id);
export const osTask={requests:[],cancels:[],failCancel:false,callbackNow:false,duration:30000};
export const backgroundTaskManager={requestSuspendDelay(reason,callback){const id=next++;osTask.requests.push({id,reason,callback});if(osTask.callbackNow)callback();return{requestId:id,actualDelayTime:osTask.duration};},cancelSuspendDelay(id){osTask.cancels.push(id);if(osTask.failCancel)throw Error('OS cancel unavailable');}};
export const continuous={allowed:true,requests:[],stops:[],listeners:new Set(),startError:null,startDeferred:null};
backgroundTaskManager.BackgroundTaskMode={MODE_AUDIO_PLAYBACK:2,MODE_AUDIO_RECORDING:3,MODE_TASK_KEEPING:9};
backgroundTaskManager.BackgroundTaskSubmode={SUBMODE_NORMAL_NOTIFICATION:2};
backgroundTaskManager.ContinuousTaskRequest=class {};
backgroundTaskManager.on=(type,fn)=>{fn.eventType=type;continuous.listeners.add(fn);};
backgroundTaskManager.off=(_type,fn)=>continuous.listeners.delete(fn);
backgroundTaskManager.startBackgroundRunning=async(context,request)=>{
 continuous.requests.push({context,request});
 // API 21+ requires one matching submode per mode. Model only the three modes
 // used by these owners; this fixture grants no device permissions or CPU time.
 const modes=request.backgroundTaskModes,submodes=request.backgroundTaskSubmodes;
 if(!Array.isArray(modes)||!Array.isArray(submodes)||modes.length===0||modes.length!==submodes.length||
    modes.some((mode,index)=>![2,3,9].includes(mode)||submodes[index]!==2)){
  throw Object.assign(new Error('Continuous task modes and submodes must be paired'),{code:9800005});
 }
 if(continuous.startError)throw continuous.startError;
 return continuous.startDeferred?await continuous.startDeferred.promise:{continuousTaskId:73,notificationId:74};
};
backgroundTaskManager.stopBackgroundRunning=async(context,id)=>{continuous.stops.push({context,id});if(continuous.stopError)throw continuous.stopError;};
export const backgroundComputePermission=()=>continuous.allowed?'granted':'denied';
export const wantAgent={OperationType:{START_ABILITY:0},WantAgentFlags:{CONSTANT_FLAG:0},async getWantAgent(options){return options;}};
