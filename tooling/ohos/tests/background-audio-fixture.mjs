// Observe the remote owner's renderer calls without starting native audio.
export const audioCalls=[];
const AudioState={STATE_PREPARED:1,STATE_RUNNING:2,STATE_STOPPED:3,STATE_PAUSED:4,STATE_RELEASED:5};
export const audio={
 AudioState,
 AudioSamplingRate:{SAMPLE_RATE_24000:24000},AudioChannel:{CHANNEL_1:1},
 AudioSampleFormat:{SAMPLE_FORMAT_S16LE:1},AudioEncodingType:{ENCODING_TYPE_RAW:0},
 StreamUsage:{STREAM_USAGE_UNKNOWN:0},AudioDataCallbackResult:{INVALID:0,VALID:1},
 async createAudioRenderer(){
  audioCalls.push('create');
  return {
   state:AudioState.STATE_PREPARED,
   setSilentModeAndMixWithOthers(){},on(){},
   async start(){this.state=AudioState.STATE_RUNNING;audioCalls.push('start');},
   async stop(){this.state=AudioState.STATE_STOPPED;audioCalls.push('stop');},
   async release(){this.state=AudioState.STATE_RELEASED;audioCalls.push('release');},
  };
 },
};
export const hilog={warn(){}};
