#import "DshAudioSafe.h"

static NSString *DshFormatAudioException(NSException *exception) {
  NSString *name = exception.name ?: @"NSException";
  NSString *reason = exception.reason ?: @"";
  if (reason.length > 200) {
    reason = [reason substringToIndex:200];
  }
  return reason.length > 0
      ? [NSString stringWithFormat:@"%@: %@", name, reason]
      : name;
}

NSString * _Nullable DshAudioTryEngineStart(AVAudioEngine *engine) {
  @try {
    [engine prepare];
    NSError *error = nil;
    if (![engine startAndReturnError:&error]) {
      if (error != nil) {
        return [NSString stringWithFormat:@"NSError(%@:%ld)",
            error.domain ?: @"", (long)error.code];
      }
      return @"engine-start-failed";
    }
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryEngineStop(AVAudioEngine *engine) {
  @try {
    [engine stop];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryEngineConnect(
    AVAudioEngine *engine,
    AVAudioNode *source,
    AVAudioNode *destination,
    AVAudioFormat * _Nullable format) {
  @try {
    [engine connect:source to:destination format:format];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryInstallTap(
    AVAudioNode *node,
    AVAudioNodeBus bus,
    AVAudioFrameCount bufferSize,
    AVAudioFormat * _Nullable format,
    AVAudioNodeTapBlock tapBlock) {
  @try {
    [node installTapOnBus:bus bufferSize:bufferSize format:format block:tapBlock];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryRemoveTap(AVAudioNode *node, AVAudioNodeBus bus) {
  @try {
    [node removeTapOnBus:bus];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryPlayerNodePlay(AVAudioPlayerNode *player) {
  @try {
    [player play];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryPlayerNodePause(AVAudioPlayerNode *player) {
  @try {
    [player pause];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryPlayerNodeStop(AVAudioPlayerNode *player) {
  @try {
    [player stop];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryPlayerNodeScheduleBuffer(
    AVAudioPlayerNode *player,
    AVAudioPCMBuffer *buffer,
    AVAudioPlayerNodeCompletionCallbackType callbackType,
    AVAudioPlayerNodeCompletionHandler _Nullable completionHandler) {
  @try {
    [player scheduleBuffer:buffer
        completionCallbackType:callbackType
             completionHandler:completionHandler];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryAudioPlayerPlay(AVAudioPlayer *player) {
  @try {
    return [player play] ? nil : @"play-returned-false";
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryAudioPlayerPause(AVAudioPlayer *player) {
  @try {
    [player pause];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}

NSString * _Nullable DshAudioTryAudioPlayerStop(AVAudioPlayer *player) {
  @try {
    [player stop];
    return nil;
  } @catch (NSException *exception) {
    return DshFormatAudioException(exception);
  }
}
