import 'json.dart';
import 'session_api.dart';

extension DshConversationContinuation on DshClient {
  /// Retries an eligible failed turn. Call only while the current session
  /// projection supplies conversationContinuation; the Host rechecks it.
  /// Host rejection, including a busy inbox or unsupported old Host, propagates.
  Future<void> continueConversation(String sessionId) async {
    // A retry belongs to session/prompt. The ordinary prompt() helper can route
    // children to subagents/prompt, which records source.kind=user, not retry.
    await rpc.call('session/prompt', {
      'request': {
        'requestId': uuidV4(),
        'sessionId': sessionId,
        'mode': PromptMode.queue.wire,
        'content': <Object?>[],
      },
    });
  }
}
