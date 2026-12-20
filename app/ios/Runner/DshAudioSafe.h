#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// AVAudioEngine / AVAudioPlayerNode / AVAudioPlayer can raise Objective-C
// NSExceptions (such as _player_did_not_see_an_IO_cycle) that Swift do/catch
// cannot intercept. Each wrapper returns nil on success or a bounded summary.

NSString * _Nullable DshAudioTryEngineStart(AVAudioEngine *engine);
NSString * _Nullable DshAudioTryEngineStop(AVAudioEngine *engine);
NSString * _Nullable DshAudioTryEngineConnect(
    AVAudioEngine *engine,
    AVAudioNode *source,
    AVAudioNode *destination,
    AVAudioFormat * _Nullable format);
NSString * _Nullable DshAudioTryInstallTap(
    AVAudioNode *node,
    AVAudioNodeBus bus,
    AVAudioFrameCount bufferSize,
    AVAudioFormat * _Nullable format,
    AVAudioNodeTapBlock tapBlock);
NSString * _Nullable DshAudioTryRemoveTap(AVAudioNode *node, AVAudioNodeBus bus);

NSString * _Nullable DshAudioTryPlayerNodePlay(AVAudioPlayerNode *player);
NSString * _Nullable DshAudioTryPlayerNodePause(AVAudioPlayerNode *player);
NSString * _Nullable DshAudioTryPlayerNodeStop(AVAudioPlayerNode *player);
NSString * _Nullable DshAudioTryPlayerNodeScheduleBuffer(
    AVAudioPlayerNode *player,
    AVAudioPCMBuffer *buffer,
    AVAudioPlayerNodeCompletionCallbackType callbackType,
    AVAudioPlayerNodeCompletionHandler _Nullable completionHandler);

NSString * _Nullable DshAudioTryAudioPlayerPlay(AVAudioPlayer *player);
NSString * _Nullable DshAudioTryAudioPlayerPause(AVAudioPlayer *player);
NSString * _Nullable DshAudioTryAudioPlayerStop(AVAudioPlayer *player);

NS_ASSUME_NONNULL_END
