// How a reply feels while it is watched (声音与触感): its words streaming in,
// its tools starting and coming back, the turn ending. DSH's chat and an
// external agent's feel the same.

import 'package:dsh_client/dsh_client.dart';

import '../../feel/feel.dart';
import '../../notify/chat_alerts.dart' show AlertKind;

/// A turn this long lands with its full beat and chime when it finishes in the conversation on
/// screen; a shorter one only settles, barely felt (it was watched).
const feelDoneAfter = Duration(seconds: 10);

/// The reply streaming in, null when nothing streams.
String? streamingReplyText(List<ChatItem> items) => switch (items.lastOrNull) {
  AssistantChatItem(streaming: true, :final text) => text,
  _ => null,
};

/// The current turn's tools: how many have started, come back, and failed.
(int, int, int) toolBeats(List<ChatItem> items) {
  var started = 0;
  var done = 0;
  var failed = 0;
  for (final item in items.reversed) {
    if (item is UserChatItem) break;
    if (item is! ToolChatItem) continue;
    switch (item.status) {
      // Not yet started, or waiting on the person (the approval's own knock says so).
      case ToolStatus.streaming || ToolStatus.awaitingApproval:
        break;
      case ToolStatus.succeeded:
        started++;
        done++;
      case ToolStatus.failed:
        started++;
        failed++;
      case ToolStatus.running || ToolStatus.denied || ToolStatus.cancelled:
        started++;
    }
  }
  return (started, done, failed);
}

/// The tools' beats moving from [previous] to [next] ([toolBeats]), felt.
void feelToolBeats((int, int, int) previous, (int, int, int) next) {
  if (next.$3 > previous.$3) {
    Feel.tool(ok: false);
  } else if (next.$2 > previous.$2) {
    Feel.tool(ok: true);
  } else if (next.$1 > previous.$1) {
    Feel.tool();
  }
}

/// How [last] ended, for its alert.
AlertKind turnEndOf(TurnTrace? last) => switch (last?.endReason?.kind) {
  'aborted' => AlertKind.stopped,
  null || 'completed' || 'max-tokens' => AlertKind.done,
  _ => AlertKind.failed,
};

/// A turn that ended as [end] in the conversation in front: a failure always;
/// a finish in full only after a turn long enough to have looked away from,
/// else barely; a stop was the person's own, felt and heard at the stop key.
void feelTurnEnd(AlertKind end, Duration? duration) {
  switch (end) {
    case AlertKind.done when (duration ?? Duration.zero) < feelDoneAfter:
      Feel.moment(Haptic.settle, Cue.settle);
    case AlertKind.stopped:
      break;
    default:
      end.feel();
  }
}
