/// What another agent or a Hive room delivered to this conversation, taken out
/// of the words the Host wraps it in for the model (`lib/agents/peers.js` and
/// `lib/agents/rooms.js` write them; their tests and this file's hold them
/// together).
library;

import 'hive/room.dart' show roomYou;
import 'json.dart';
import 'transcript.dart';

enum PeerMessageKind {
  /// It wants an answer.
  ask,

  /// What came of an ask of this agent's.
  answer,

  /// It ended, or could not go on, without answering.
  noAnswer,
  note,
}

class PeerMessage {
  const PeerMessage({
    required this.kind,
    required this.label,
    required this.address,
    required this.text,
    this.ask,
    this.length,
  });

  final PeerMessageKind kind;

  /// The agent as the Host calls it (`Claude Agent`, `Codex`, `DSH`).
  final String label;

  /// Its session or seat: `claude/…`, `codex/…`, `dsh/…`, `room/r1/codex@host`.
  final String address;

  /// The ask this is, or is about (`a7`).
  final String? ask;
  final String text;

  /// Its point: agents are told to put it in the first line. Plain, for a glance.
  String get headline => headlineOf(text);

  /// How long the whole of it is, when [text] is only its beginning.
  final int? length;

  /// The messages in an input the Host delivered for other agents; empty when
  /// [requestId] is somebody's own words.
  static List<PeerMessage> of(String? requestId, String input) =>
      requestId == null || !requestId.startsWith('peer-') ? const [] : parse(input);

  /// The direct peer messages anywhere in [input], such as what `wait` came back with.
  static List<PeerMessage> parse(String input) {
    final normalized = input.replaceAll('\r\n', '\n').trimRight();
    if (normalized.trim().isEmpty) return const [];
    final core = _stripTrailingMeta(_stripViews(normalized));
    final parsed = _parsePeerSegment(core, trusted: true);
    return [
      for (final entry in parsed.entries)
        PeerMessage(
          kind: switch (entry.kind) {
            PeerEntryKind.ask => PeerMessageKind.ask,
            PeerEntryKind.answer => PeerMessageKind.answer,
            PeerEntryKind.noAnswer => PeerMessageKind.noAnswer,
            _ => PeerMessageKind.note,
          },
          label: entry.label,
          address: entry.address,
          ask: entry.ask,
          text: entry.emptyReply ? _emptyReplyLiteral : entry.text,
          length: entry.fullLength,
        ),
    ];
  }
}

// ── Address helpers ───────────────────────────────────────────────────────────

String _stripHost(String address) {
  final at = address.indexOf('@');
  return at < 0 ? address : address.substring(0, at);
}

/// Maps a room seat id (`claude`, `codex-2`, `agy-2`, `dsh`) back to a backend id.
String peerBackendFromSeat(String seatId) {
  final base = seatId.replaceFirst(RegExp(r'-\d+$'), '');
  return switch (base) {
    'dsh' || 'claude' || 'codex' => base,
    'agy' || 'gemini' || 'qwen' || 'opencode' || 'pi' => 'acp:$base',
    _ => base,
  };
}

/// True when [address] names a room itself (`room/<id>`) rather than a member.
bool peerIsBareRoom(String address) {
  final parts = _stripHost(address).split('/');
  return parts.length == 2 && parts[0] == 'room' && parts[1].isNotEmpty;
}

/// The room id inside `room/<id>` or `room/<id>/<seat>@<host>`, else null.
String? peerRoomIdOf(String address) {
  final parts = _stripHost(address).split('/');
  return parts.length >= 2 && parts[0] == 'room' && parts[1].isNotEmpty ? parts[1] : null;
}

/// The backend an address belongs to (`codex/01a…`, `codex@host`,
/// `room/r1/codex-2@host`, `codex`).
String peerBackendOf(String address) {
  final local = _stripHost(address);
  final parts = local.split('/');
  if (parts.length >= 3 && parts[0] == 'room') return peerBackendFromSeat(parts[2]);
  return parts.first;
}

// ── Structured delivery model (peers.js + rooms.js) ───────────────────────────

enum PeerEntryKind {
  ask,
  answer,
  noAnswer,
  note,
  roomSayToYou,
  roomSayToAll,
  roomOpen,
  roomEach,
  roomAssign,
  roomAnswerQuestion,
  roomTaskDoneByOther,
  roomTaskTakenByOther,
  roomTaskReminder,
  roomTaskAutoAssign,
  roomTaskOffer,
  roomSynthesize,
  roomFinalReview,
  notice,
}

class PeerFileItem {
  const PeerFileItem({required this.name, this.mediaType = '', this.size});

  final String name;
  final String mediaType;
  final int? size;

  bool get isImage => mediaType.startsWith('image/');
}

enum PeerTaskState { done, yours, doing, need, open }

class PeerRoomTask {
  const PeerRoomTask({
    required this.id,
    required this.title,
    required this.state,
    required this.rawStatus,
    this.owner,
    this.progress,
    this.details,
  });

  final String id;
  final String title;
  final PeerTaskState state;
  final String rawStatus;
  final String? owner;
  final String? progress;
  final String? details;
}

class PeerRoomNewsItem {
  const PeerRoomNewsItem({
    this.speaker = '',
    this.targets = const [],
    required this.text,
    this.files = const [],
    this.omittedCount = 0,
  });

  final String speaker;
  final List<String> targets;
  final String text;
  final List<String> files;
  final int omittedCount;
}

class PeerRoomSnapshot {
  const PeerRoomSnapshot({
    required this.roomId,
    this.title = '',
    this.seats = const {},
    this.tasks = const [],
    this.news = const [],
  });

  final String roomId;
  final String title;

  /// Seat id -> human-facing name parsed from `#view`'s member roster.
  final Map<String, String> seats;
  final List<PeerRoomTask> tasks;
  final List<PeerRoomNewsItem> news;

  bool get hasDetails => tasks.isNotEmpty || news.isNotEmpty;
}

class PeerEntry {
  const PeerEntry({
    required this.kind,
    required this.address,
    this.label = '',
    required this.text,
    this.ask,
    this.fullLength,
    this.roomId,
    this.taskId,
    this.taskTitle,
    this.quote,
    this.files = const [],
    this.refusedPrevious = false,
    this.emptyReply = false,
  });

  factory PeerEntry.fromPeerMessage(PeerMessage message) {
    final cleaned = _cleanPeerBody(message.text, kind: message.kind, existingLength: message.length);
    final isEmptyReply = message.kind == PeerMessageKind.answer && cleaned.text == _emptyReplyLiteral;
    return PeerEntry(
      kind: switch (message.kind) {
        PeerMessageKind.ask => PeerEntryKind.ask,
        PeerMessageKind.answer => PeerEntryKind.answer,
        PeerMessageKind.noAnswer => PeerEntryKind.noAnswer,
        PeerMessageKind.note => PeerEntryKind.note,
      },
      address: message.address,
      label: message.label,
      text: isEmptyReply ? '' : cleaned.text,
      ask: message.ask,
      fullLength: cleaned.fullLength,
      roomId: peerRoomIdOf(message.address),
      emptyReply: isEmptyReply,
    );
  }

  final PeerEntryKind kind;
  final String address;
  final String label;
  final String text;
  final String? ask;
  final int? fullLength;
  final String? roomId;
  final String? taskId;
  final String? taskTitle;
  final String? quote;
  final List<PeerFileItem> files;
  final bool refusedPrevious;
  final bool emptyReply;

  String get headline => headlineOf(text.isNotEmpty ? text : (taskTitle ?? ''));
}

class PeerDelivery {
  const PeerDelivery({required this.entries, this.snapshots = const [], this.sessionReset = false});

  final List<PeerEntry> entries;
  final List<PeerRoomSnapshot> snapshots;
  final bool sessionReset;

  bool get hasContext => sessionReset || snapshots.any((s) => s.hasDetails);
}

// ── Envelope regexes (peers.js + rooms.js) ────────────────────────────────────

const _emptyReplyLiteral = '(it finished without saying anything)';

final _sessionLostPrefix = RegExp(
  r'^The session you worked in here could not be opened again: this one is new\. '
  r'Of the room you know what follows, and what is in its folder\.\n\n',
);

final _trailingNewsRe = RegExp(
  r'(?:^|\n\n)(?:Said in room/(?<roomA>[^/\s]+) since you last looked:|Since you last looked in room/(?<roomB>[^/\s]+):)\n(?<lines>(?:- [^\n]*(?:\n|$))+)\s*$',
);

final _stillOpenRe = RegExp(r'(?:^|\n\n)Still open: a\d+ \([^\n]+\)(?:, a\d+ \([^\n]+\))*\.\s*$');

// Matches `#view(room, seat)` header line; its body spans the immediately
// following `Tasks:`/`No tasks yet.` and optional `New:` sections. Uses non-greedy
// match before `. You are` / `. Also here:` so dots in cwd or hostnames survive.
final _viewHeaderRe = RegExp(
  r'(?:^|\n\n)room/(?<roomId>[^/\s]+) "(?<title>[^"\n]*)"(?:, in [^\n]+)?\. '
  r'You are (?<me>[^\n]+?)\. Also here: (?<others>[^\n]+?)\.'
  r'(?: The names in quotes are what the person calls each of you\.)?'
  r'(?: Who is on another device has its own files: put what they need of yours into your words\.)?'
  r'\n(?=(?:Tasks:|No tasks yet\.))',
);

final _seatNameRe = RegExp(r'([A-Za-z0-9_-]+)\s+"([^"\n]+)"');
final _taskLineRe = RegExp(r'^- (?<id>t[A-Za-z0-9]+) "(?<title>[^\n]*?)": (?<status>.*)$');
final _readAllHintRe = RegExp(r'\s*\[all of it: read room/[^\]]+\]\s*$');
final _omittedNewsRe = RegExp(r'^\((\d+) before these are not shown: read room/[^)]+\)$');
final _newsItemRe = RegExp(r'^(?<who>the person|[^:\s]+)(?: to (?<to>[^:]+))?: (?<body>.*)$');
final _newsWithFilesRe = RegExp(r'\s*\(with ([^)]+)\)\s*$');

final _peerStartRe = RegExp(
  r'^(?:'
  r'(?<ask>a\d+) from (?<asker>.+?), another agent working for the same person:\n\n'
  r'|A note from (?<noter>.+?):\n'
  r'|(?<answerer>.+?) (?:'
  r'answered (?<answered>a\d+):\n\n'
  r'|(?:ended its turn without answering|was stopped before it could answer) (?<missed>a\d+)\.'
  r'|could not answer (?<failed>a\d+): )'
  r')',
  multiLine: true,
);

final _peerLeadLineRe = RegExp(
  r'^(?:While you wait, you are asked:|You have not answered this yet:|You can answer it now:|Meanwhile, for a\d+, which you had put aside:)\s*$',
);

final _peerAskTrailerRe = RegExp(
  r'\n\n(?:'
  r'What you say last in this turn goes back as the answer[.;][^\n]*'
  r'|Answer with send\(reply_to: "a\d+"\) before you go on\.[^\n]*'
  r'|To reply, call send\([^\n]*'
  r')\s*$',
);

final _peerCutRe = RegExp(r'\n\n… \(cut; read\(from: "a\d+"\) gives all (\d+) characters\)\s*$');

final _knownAddressRe = RegExp(r'^(?:dsh|claude|codex|acp:[^/\s@]+|room/[^/\s]+/[^/\s@]+)(?:/[^\s@]+)?(?:@\S+)?$');

// Room wake templates (`rooms.js`).
final _roomSayToYouRe = RegExp(r'^The person says to you in room/(?<roomId>[^/\s]+):\n\n');
final _roomPeerSayToYouRe = RegExp(r'^(?<who>[A-Za-z0-9_-]+) says to you in room/(?<roomId>[^/\s]+):\n\n');
final _roomSayToAllRe = RegExp(r'^The person says to everybody in room/(?<roomId>[^/\s]+):\n\n');
final _roomSayYouTailRe = RegExp(r'\n\nWhat you say last goes back to the person\.\s*$');
final _roomPeerSayTailRe = RegExp(
  r'\n\nIf it needs an answer, reply in room/[^/\s]+ or send to room/[^/\s]+/[^;\s]+; otherwise say only PASS\.\s*$',
);
final _roomSayAllTailRe = RegExp(
  r'\n\nIf it is for you, act on it, and what you say last goes back to the person\. If it is not, say only PASS\.\s*$',
);
final _roomFilesNoteRe = RegExp(
  r'\n\nFiles that came with it:\n(?<lines>(?:- [^\n]+\n?)+?)(?:\nPictures are also attached as images, if you can see them\.)?\s*$',
);
final _roomFileLineRe = RegExp(r'^- (?<name>.+?) \((?<type>[^,]+), (?<size>\d+) bytes\): .+$');

final _roomOpenHeadRe = RegExp(r'^The person opened a room and wants this:\n\n');
final _roomOpenTailRe = RegExp(
  r'\n\n(?:Start on it\.[^\n]*|\S+ works out its parts and puts them on the list\.[^\n]*)\s*$',
);
final _roomEachRe = RegExp(
  r'^The person asks everybody in room/(?<roomId>[^/\s]+) the same, each on their own\.[^\n]*$',
);
final _roomAssignRe = RegExp(
  r'^The person gives you (?<taskId>t[A-Za-z0-9]+) "(?<title>[^"\n]*)" in room/(?<roomId>[^/\s]+)\.[^\n]*$',
);
final _roomAnswerRe = RegExp(
  r'^You asked the person about (?<taskId>t[A-Za-z0-9]+) "(?<title>[^"\n]*)": (?<question>[^\n]*)\nThe answer: (?<answer>[\s\S]*?)(?:\n\nGo on with it\.)?\s*$',
);
final _roomOtherTaskRe = RegExp(
  r'^(?<taskId>t[A-Za-z0-9]+) "(?<title>[^"\n]*)" in room/(?<roomId>[^/\s]+) is (?<verb>done, by|now with) (?<who>\S+?)\.(?: Leave it as it is\.)?\s*$',
);
final _roomReminderRe = RegExp(
  r'^(?<refused>The person did not allow what you wanted to do\.[^\n]*? )?You still have (?<taskId>t[A-Za-z0-9]+) "(?<title>[^"\n]*)" in room/(?<roomId>[^/\s]+)\.[^\n]*$',
);
final _roomAutoAssignRe = RegExp(
  r'^Nobody took (?<taskId>t[A-Za-z0-9]+) "(?<title>[^"\n]*)" in room/(?<roomId>[^/\s]+), so it is yours:[^\n]*$',
);
final _roomOfferRe = RegExp(
  r'^room/(?<roomId>[^/\s]+) has work nobody is doing: (?<taskId>t[A-Za-z0-9]+) "(?<title>[^"\n]*)"\.[^\n]*$',
);
final _roomSynthHeadRe = RegExp(r'^Everybody in room/(?<roomId>[^/\s]+) has an answer of their own:\n\n');
final _roomSynthTailRe = RegExp(r'\n\nPut them together for the person:[^\n]*\s*$');
final _roomFinalReviewRe = RegExp(r'^Every task in room/(?<roomId>[^/\s]+) is done\.[^\n]*$');

final _roomWakeTriggerRe = RegExp(
  r'^(?:'
  r'The session you worked in here could not be opened again: '
  r'|The person says to (?:you|everybody) in room/[^/\s]+:\n\n'
  r'|[A-Za-z0-9_-]+ says to you in room/[^/\s]+:\n\n'
  r'|The person opened a room and wants this:\n\n'
  r'|The person asks everybody in room/[^/\s]+ the same, each on their own\.'
  r'|The person gives you t[A-Za-z0-9]+ "[^"\n]*" in room/[^/\s]+\.'
  r'|You asked the person about t[A-Za-z0-9]+ "[^"\n]*": '
  r'|t[A-Za-z0-9]+ "[^"\n]*" in room/[^/\s]+ is (?:done, by|now with) \S+\.'
  r'|(?:The person did not allow what you wanted to do\.[^\n]*? )?You still have t[A-Za-z0-9]+ "[^"\n]*" in room/[^/\s]+\.'
  r'|Nobody took t[A-Za-z0-9]+ "[^"\n]*" in room/[^/\s]+, so it is yours:'
  r'|room/[^/\s]+ has work nobody is doing: t[A-Za-z0-9]+ "[^"\n]*"\.'
  r'|Everybody in room/[^/\s]+ has an answer of their own:\n\n'
  r'|Every task in room/[^/\s]+ is done\.'
  r')',
  multiLine: true,
);

({String label, String address}) _splitWho(String who) {
  final trimmed = who.trim();
  if (trimmed.endsWith(')')) {
    final open = trimmed.lastIndexOf(' (');
    if (open > 0) {
      final addr = trimmed.substring(open + 2, trimmed.length - 1);
      if (addr.isNotEmpty && !addr.contains(RegExp(r'\s'))) {
        return (label: trimmed.substring(0, open).trim(), address: addr);
      }
    }
  }
  return (label: '', address: trimmed);
}

bool _isPeerStartMatch(RegExpMatch match) {
  final rawWho = (match.namedGroup('asker') ?? match.namedGroup('noter') ?? match.namedGroup('answerer'))!;
  final (:label, :address) = _splitWho(rawWho);
  // Require an address shape so prose lines like `A note from Alice:` never
  // split a message in two.
  if (label.isNotEmpty) return address.contains('/') || address.contains('@');
  return _knownAddressRe.hasMatch(address);
}

String _stripTrailingMeta(String raw) {
  var text = raw;
  while (_trailingNewsRe.hasMatch(text)) {
    text = text.replaceFirst(_trailingNewsRe, '').trimRight();
  }
  return text.replaceFirst(_stillOpenRe, '').trimRight();
}

String _stripViews(String raw) {
  final matches = _viewHeaderRe.allMatches(raw).toList(growable: false);
  if (matches.isEmpty) return raw;
  final out = StringBuffer();
  var cursor = 0;
  for (final match in matches) {
    if (match.start < cursor) continue;
    out.write(raw.substring(cursor, match.start));
    cursor = _parseViewAt(raw, match).end;
  }
  if (cursor < raw.length) out.write(raw.substring(cursor));
  return out.toString().trimRight();
}

({String text, int? fullLength, bool strippedAskTrailer}) _cleanPeerBody(
  String raw, {
  required PeerMessageKind kind,
  int? existingLength,
}) {
  var text = _stripTrailingMeta(raw.replaceAll('\r\n', '\n').trimRight());
  final lines = text.split('\n');
  while (lines.isNotEmpty && _peerLeadLineRe.hasMatch(lines.last.trim())) {
    lines.removeLast();
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
  }
  while (lines.isNotEmpty && _peerLeadLineRe.hasMatch(lines.first.trim())) {
    lines.removeAt(0);
    while (lines.isNotEmpty && lines.first.trim().isEmpty) {
      lines.removeAt(0);
    }
  }
  text = lines.join('\n').trimRight();
  var strippedAskTrailer = false;
  if (kind == PeerMessageKind.ask) {
    final next = text.replaceFirst(_peerAskTrailerRe, '');
    if (next.length != text.length) {
      strippedAskTrailer = true;
      text = next.trimRight();
    }
  }
  var fullLength = existingLength;
  final cut = _peerCutRe.firstMatch(text);
  if (cut != null) {
    fullLength = int.parse(cut.group(1)!);
    text = text.substring(0, cut.start).trimRight();
  }
  return (text: text, fullLength: fullLength, strippedAskTrailer: strippedAskTrailer);
}

List<PeerRoomNewsItem> _parseNewsLines(Iterable<String> rawLines) {
  final out = <PeerRoomNewsItem>[];
  for (final raw in rawLines) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('- ')) continue;
    var body = trimmed.substring(2).trim();
    final omitted = _omittedNewsRe.firstMatch(body);
    if (omitted != null) {
      out.add(PeerRoomNewsItem(text: '', omittedCount: int.parse(omitted.group(1)!)));
      continue;
    }
    final files = <String>[];
    final withFiles = _newsWithFilesRe.firstMatch(body);
    if (withFiles != null) {
      body = body.substring(0, withFiles.start).trimRight();
      for (final part in withFiles.group(1)!.split(', ')) {
        final colon = part.indexOf(':');
        final name = (colon > 0 ? part.substring(0, colon) : part).trim();
        if (name.isNotEmpty) files.add(name);
      }
    }
    body = body.replaceFirst(_readAllHintRe, '').trimRight();
    final item = _newsItemRe.firstMatch(body);
    if (item != null) {
      final who = item.namedGroup('who')!;
      final toRaw = item.namedGroup('to');
      final targets = toRaw == null
          ? const <String>[]
          : [
              for (final t in toRaw.split(','))
                if (t.trim().isNotEmpty) t.trim(),
            ];
      out.add(
        PeerRoomNewsItem(
          speaker: who == 'the person' ? roomYou : who,
          targets: targets,
          text: item.namedGroup('body')!.trim(),
          files: files,
        ),
      );
    } else if (body.isNotEmpty) {
      out.add(PeerRoomNewsItem(text: body, files: files));
    }
  }
  return out;
}

({int end, PeerRoomSnapshot snapshot}) _parseViewAt(String text, RegExpMatch header) {
  final roomId = header.namedGroup('roomId')!;
  final title = header.namedGroup('title') ?? '';
  final seats = <String, String>{};
  for (final m in _seatNameRe.allMatches('${header.namedGroup('me')} ${header.namedGroup('others')}')) {
    seats[m.group(1)!] = m.group(2)!;
  }

  final tasks = <PeerRoomTask>[];
  final newsLines = <String>[];
  var pos = header.end;
  String? nextLine() {
    if (pos >= text.length) return null;
    final nl = text.indexOf('\n', pos);
    return nl < 0 ? text.substring(pos) : text.substring(pos, nl);
  }

  void advance(String line) {
    pos += line.length;
    if (pos < text.length && text.codeUnitAt(pos) == 0x0A) pos++;
  }

  final first = nextLine();
  if (first == 'No tasks yet.') {
    advance(first!);
  } else if (first == 'Tasks:') {
    advance(first!);
    String? curId, curTitle, curStatus;
    final curDetails = <String>[];
    void flushTask() {
      if (curId == null) return;
      final cleanedStatus = curStatus!.replaceFirst(_readAllHintRe, '').trim();
      tasks.add(_buildTask(curId!, curTitle!, cleanedStatus, curDetails.isEmpty ? null : curDetails.join('\n').trim()));
      curId = null;
      curTitle = null;
      curStatus = null;
      curDetails.clear();
    }

    while (true) {
      final line = nextLine();
      if (line == null) break;
      final taskMatch = _taskLineRe.firstMatch(line);
      if (taskMatch != null) {
        flushTask();
        curId = taskMatch.namedGroup('id');
        curTitle = taskMatch.namedGroup('title');
        curStatus = taskMatch.namedGroup('status');
        advance(line);
      } else if (curId != null && line.startsWith('  ')) {
        curDetails.add(line.substring(2));
        advance(line);
      } else {
        break;
      }
    }
    flushTask();
  }

  if (nextLine() == 'New:') {
    advance('New:');
    while (true) {
      final line = nextLine();
      if (line == null || !line.startsWith('- ')) break;
      newsLines.add(line);
      advance(line);
    }
  }

  return (
    end: pos,
    snapshot: PeerRoomSnapshot(
      roomId: roomId,
      title: title,
      seats: seats,
      tasks: tasks,
      news: _parseNewsLines(newsLines),
    ),
  );
}

PeerRoomTask _buildTask(String id, String title, String status, String? details) {
  final stepsMatch = RegExp(r'(\d+) of (\d+) steps').firstMatch(status);
  final progress = stepsMatch == null ? null : '${stepsMatch.group(1)}/${stepsMatch.group(2)}';
  if (status.startsWith('done by ')) {
    final rest = status.substring(8);
    final colon = rest.indexOf(':');
    final owner = (colon > 0 ? rest.substring(0, colon) : rest).trim();
    return PeerRoomTask(
      id: id,
      title: title,
      state: PeerTaskState.done,
      rawStatus: status,
      owner: owner,
      details: details,
    );
  }
  if (status.startsWith('done;')) {
    return PeerRoomTask(id: id, title: title, state: PeerTaskState.done, rawStatus: status, details: details);
  }
  if (status.startsWith('yours')) {
    return PeerRoomTask(
      id: id,
      title: title,
      state: PeerTaskState.yours,
      rawStatus: status,
      progress: progress,
      details: details,
    );
  }
  final doing = RegExp(r'^(\S+) is at it').firstMatch(status);
  if (doing != null) {
    return PeerRoomTask(
      id: id,
      title: title,
      state: PeerTaskState.doing,
      rawStatus: status,
      owner: doing.group(1),
      progress: progress,
      details: details,
    );
  }
  final need = RegExp(r'^(\S+) waits for the person').firstMatch(status);
  if (need != null) {
    return PeerRoomTask(
      id: id,
      title: title,
      state: PeerTaskState.need,
      rawStatus: status,
      owner: need.group(1),
      details: details,
    );
  }
  return PeerRoomTask(id: id, title: title, state: PeerTaskState.open, rawStatus: status, details: details);
}

({String body, List<PeerFileItem> files}) _extractRoomFiles(String raw) {
  final match = _roomFilesNoteRe.firstMatch(raw);
  if (match == null) return (body: raw.trimRight(), files: const []);
  final files = <PeerFileItem>[];
  for (final line in match.namedGroup('lines')!.split('\n')) {
    final m = _roomFileLineRe.firstMatch(line.trim());
    if (m != null) {
      files.add(
        PeerFileItem(
          name: m.namedGroup('name')!.trim(),
          mediaType: m.namedGroup('type')!.trim(),
          size: int.tryParse(m.namedGroup('size')!),
        ),
      );
    }
  }
  return (body: raw.substring(0, match.start).trimRight(), files: files);
}

PeerEntry? _parseRoomWake(String raw, PeerRoomSnapshot? snapshot) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  String? taskDetails(String? taskId) {
    if (snapshot == null || taskId == null) return null;
    for (final t in snapshot.tasks) {
      if (t.id == taskId && (t.details?.isNotEmpty ?? false)) return t.details;
    }
    return null;
  }

  if (_roomSayToYouRe.firstMatch(text) case final m?) {
    final rest = text.substring(m.end).replaceFirst(_roomSayYouTailRe, '');
    final (:body, :files) = _extractRoomFiles(rest);
    return PeerEntry(
      kind: PeerEntryKind.roomSayToYou,
      address: roomYou,
      text: body,
      roomId: m.namedGroup('roomId'),
      files: files,
    );
  }

  if (_roomPeerSayToYouRe.firstMatch(text) case final m?) {
    final roomId = m.namedGroup('roomId')!;
    final who = m.namedGroup('who')!;
    final rest = text.substring(m.end).replaceFirst(_roomPeerSayTailRe, '');
    final (:body, :files) = _extractRoomFiles(rest);
    return PeerEntry(
      kind: PeerEntryKind.roomSayToYou,
      address: 'room/$roomId/$who',
      text: body,
      roomId: roomId,
      files: files,
    );
  }

  if (_roomSayToAllRe.firstMatch(text) case final m?) {
    final rest = text.substring(m.end).replaceFirst(_roomSayAllTailRe, '');
    final (:body, :files) = _extractRoomFiles(rest);
    return PeerEntry(
      kind: PeerEntryKind.roomSayToAll,
      address: roomYou,
      text: body,
      roomId: m.namedGroup('roomId'),
      files: files,
    );
  }

  if (_roomOpenHeadRe.firstMatch(text) case final m?) {
    final body = text.substring(m.end).replaceFirst(_roomOpenTailRe, '').trimRight();
    return PeerEntry(kind: PeerEntryKind.roomOpen, address: roomYou, text: body, roomId: snapshot?.roomId);
  }

  if (_roomEachRe.firstMatch(text) case final m?) {
    final ownTask = snapshot?.tasks.where((t) => t.state == PeerTaskState.yours).firstOrNull;
    return PeerEntry(
      kind: PeerEntryKind.roomEach,
      address: roomYou,
      text: ownTask?.details ?? snapshot?.title ?? '',
      roomId: m.namedGroup('roomId'),
    );
  }

  if (_roomAssignRe.firstMatch(text) case final m?) {
    final taskId = m.namedGroup('taskId')!;
    return PeerEntry(
      kind: PeerEntryKind.roomAssign,
      address: roomYou,
      text: taskDetails(taskId) ?? '',
      roomId: m.namedGroup('roomId'),
      taskId: taskId,
      taskTitle: m.namedGroup('title'),
    );
  }

  if (_roomAnswerRe.firstMatch(text) case final m?) {
    return PeerEntry(
      kind: PeerEntryKind.roomAnswerQuestion,
      address: roomYou,
      text: m.namedGroup('answer')!.trim(),
      roomId: snapshot?.roomId,
      taskId: m.namedGroup('taskId'),
      taskTitle: m.namedGroup('title'),
      quote: m.namedGroup('question')!.trim(),
    );
  }

  if (_roomOtherTaskRe.firstMatch(text) case final m?) {
    final done = m.namedGroup('verb') == 'done, by';
    final roomId = m.namedGroup('roomId')!;
    final who = m.namedGroup('who')!;
    return PeerEntry(
      kind: done ? PeerEntryKind.roomTaskDoneByOther : PeerEntryKind.roomTaskTakenByOther,
      address: 'room/$roomId/$who',
      text: '',
      roomId: roomId,
      taskId: m.namedGroup('taskId'),
      taskTitle: m.namedGroup('title'),
    );
  }

  if (_roomReminderRe.firstMatch(text) case final m?) {
    final taskId = m.namedGroup('taskId')!;
    final roomId = m.namedGroup('roomId')!;
    return PeerEntry(
      kind: PeerEntryKind.roomTaskReminder,
      address: 'room/$roomId',
      text: taskDetails(taskId) ?? '',
      roomId: roomId,
      taskId: taskId,
      taskTitle: m.namedGroup('title'),
      refusedPrevious: m.namedGroup('refused') != null,
    );
  }

  if (_roomAutoAssignRe.firstMatch(text) case final m?) {
    final taskId = m.namedGroup('taskId')!;
    final roomId = m.namedGroup('roomId')!;
    return PeerEntry(
      kind: PeerEntryKind.roomTaskAutoAssign,
      address: 'room/$roomId',
      text: taskDetails(taskId) ?? '',
      roomId: roomId,
      taskId: taskId,
      taskTitle: m.namedGroup('title'),
    );
  }

  if (_roomOfferRe.firstMatch(text) case final m?) {
    final taskId = m.namedGroup('taskId')!;
    final roomId = m.namedGroup('roomId')!;
    return PeerEntry(
      kind: PeerEntryKind.roomTaskOffer,
      address: 'room/$roomId',
      text: taskDetails(taskId) ?? '',
      roomId: roomId,
      taskId: taskId,
      taskTitle: m.namedGroup('title'),
    );
  }

  if (_roomSynthHeadRe.firstMatch(text) case final m?) {
    final roomId = m.namedGroup('roomId')!;
    final body = text.substring(m.end).replaceFirst(_roomSynthTailRe, '').trimRight();
    return PeerEntry(kind: PeerEntryKind.roomSynthesize, address: 'room/$roomId', text: body, roomId: roomId);
  }

  if (_roomFinalReviewRe.firstMatch(text) case final m?) {
    final roomId = m.namedGroup('roomId')!;
    return PeerEntry(kind: PeerEntryKind.roomFinalReview, address: 'room/$roomId', text: '', roomId: roomId);
  }

  return null;
}

({List<PeerEntry> entries, bool verified}) _parsePeerSegment(String segment, {required bool trusted}) {
  final starts = _peerStartRe.allMatches(segment).where(_isPeerStartMatch).toList(growable: false);
  if (starts.isEmpty) return (entries: const [], verified: false);

  final entries = <PeerEntry>[];
  var hasNonNoteVerified = false;
  for (final (index, start) in starts.indexed) {
    final end = index + 1 < starts.length ? starts[index + 1].start : segment.length;
    final rawWho = (start.namedGroup('asker') ?? start.namedGroup('noter') ?? start.namedGroup('answerer'))!;
    final (:label, :address) = _splitWho(rawWho);
    final isAsk = start.namedGroup('ask') != null;
    final isAnswer = start.namedGroup('answered') != null;
    final silent = start.namedGroup('missed') ?? start.namedGroup('failed');
    final peerKind = isAsk
        ? PeerMessageKind.ask
        : isAnswer
        ? PeerMessageKind.answer
        : silent != null
        ? PeerMessageKind.noAnswer
        : PeerMessageKind.note;
    final rawBody = segment.substring(start.end, end);
    final cleaned = _cleanPeerBody(rawBody, kind: peerKind);
    final addrValid = _knownAddressRe.hasMatch(address);
    if (!trusted) {
      // Without a `peer-` requestId (e.g. disk-resumed session), require full
      // host structure so human messages can never be misclassified.
      if (isAsk && !(cleaned.strippedAskTrailer && addrValid)) return (entries: const [], verified: false);
      if ((isAnswer || silent != null) && !addrValid) return (entries: const [], verified: false);
      if (peerKind == PeerMessageKind.note && !addrValid) return (entries: const [], verified: false);
    }
    if (peerKind != PeerMessageKind.note) hasNonNoteVerified = true;
    final isEmptyReply = isAnswer && cleaned.text == _emptyReplyLiteral;
    entries.add(
      PeerEntry(
        kind: switch (peerKind) {
          PeerMessageKind.ask => PeerEntryKind.ask,
          PeerMessageKind.answer => PeerEntryKind.answer,
          PeerMessageKind.noAnswer => PeerEntryKind.noAnswer,
          PeerMessageKind.note => PeerEntryKind.note,
        },
        address: address,
        label: label,
        text: isEmptyReply ? '' : cleaned.text,
        ask: start.namedGroup('ask') ?? start.namedGroup('answered') ?? silent,
        fullLength: cleaned.fullLength,
        roomId: peerRoomIdOf(address),
        emptyReply: isEmptyReply,
      ),
    );
  }
  return (entries: entries, verified: trusted || hasNonNoteVerified);
}

List<PeerRoomSnapshot> _mergeSnapshots(List<PeerRoomSnapshot> raw) {
  final byRoom = <String, PeerRoomSnapshot>{};
  for (final snap in raw) {
    final prev = byRoom[snap.roomId];
    if (prev == null) {
      byRoom[snap.roomId] = snap;
    } else {
      byRoom[snap.roomId] = PeerRoomSnapshot(
        roomId: snap.roomId,
        title: snap.title.isNotEmpty ? snap.title : prev.title,
        seats: {...prev.seats, ...snap.seats},
        tasks: snap.tasks.isNotEmpty ? snap.tasks : prev.tasks,
        news: [...prev.news, ...snap.news],
      );
    }
  }
  return byRoom.values.toList(growable: false);
}

/// Parses an incoming host-delivered peer or Hive-room message into structured
/// entries and optional collapsible room context. Returns null for ordinary
/// messages sent by the person in this conversation.
PeerDelivery? parsePeerDelivery(String? requestId, String input) {
  final normalized = input.replaceAll('\r\n', '\n').trimRight();
  if (normalized.trim().isEmpty) return null;
  final trusted = requestId != null && requestId.startsWith('peer-');

  var core = normalized;
  final trailingNews = <PeerRoomSnapshot>[];
  while (true) {
    final match = _trailingNewsRe.firstMatch(core);
    if (match == null) break;
    final roomId = match.namedGroup('roomA') ?? match.namedGroup('roomB')!;
    final news = _parseNewsLines(match.namedGroup('lines')!.split('\n'));
    if (news.isNotEmpty) trailingNews.insert(0, PeerRoomSnapshot(roomId: roomId, news: news));
    core = core.substring(0, match.start).trimRight();
  }
  core = core.replaceFirst(_stillOpenRe, '').trimRight();

  final chunks = <({String text, PeerRoomSnapshot? snapshot})>[];
  var cursor = 0;
  for (final match in _viewHeaderRe.allMatches(core)) {
    if (match.start < cursor) continue;
    final (:end, :snapshot) = _parseViewAt(core, match);
    chunks.add((text: core.substring(cursor, match.start).trim(), snapshot: snapshot));
    cursor = end;
  }
  if (cursor < core.length) {
    chunks.add((text: core.substring(cursor).trim(), snapshot: null));
  }

  final entries = <PeerEntry>[];
  final snapshots = <PeerRoomSnapshot>[];
  var sessionReset = false;

  for (final chunk in chunks) {
    if (chunk.snapshot case final snap?) snapshots.add(snap);
    var body = chunk.text;
    if (body.isEmpty) continue;
    if (_sessionLostPrefix.hasMatch(body)) {
      sessionReset = true;
      body = body.replaceFirst(_sessionLostPrefix, '').trimLeft();
    }
    if (chunk.snapshot != null) {
      // A wake chunk may have queued peer notes prepended right before the wake.
      final wakeMatch = _roomWakeTriggerRe.firstMatch(body);
      if (wakeMatch != null) {
        if (wakeMatch.start > 0) {
          final prefix = body.substring(0, wakeMatch.start).trim();
          entries.addAll(_parsePeerSegment(prefix, trusted: true).entries);
        }
        var wakeText = body.substring(wakeMatch.start).trim();
        if (_sessionLostPrefix.hasMatch(wakeText)) {
          sessionReset = true;
          wakeText = wakeText.replaceFirst(_sessionLostPrefix, '').trimLeft();
        }
        final wake = _parseRoomWake(wakeText, chunk.snapshot);
        if (wake != null) {
          entries.add(wake);
          continue;
        }
      }
      if (body.isNotEmpty) {
        entries.add(
          PeerEntry(
            kind: PeerEntryKind.notice,
            address: 'room/${chunk.snapshot!.roomId}',
            text: body,
            roomId: chunk.snapshot!.roomId,
          ),
        );
      }
      continue;
    }

    final parsed = _parsePeerSegment(body, trusted: trusted);
    if (parsed.verified && parsed.entries.isNotEmpty) {
      entries.addAll(parsed.entries);
      continue;
    }
    if (trusted) {
      final wake = _parseRoomWake(body, null);
      entries.add(wake ?? PeerEntry(kind: PeerEntryKind.notice, address: '', text: body));
    }
  }

  snapshots.addAll(trailingNews);
  final merged = _mergeSnapshots(snapshots);

  if (entries.isEmpty) {
    if (!trusted) return null;
    return PeerDelivery(
      entries: [PeerEntry(kind: PeerEntryKind.notice, address: '', text: core.isNotEmpty ? core : normalized)],
      snapshots: merged,
      sessionReset: sessionReset,
    );
  }
  return PeerDelivery(entries: entries, snapshots: merged, sessionReset: sessionReset);
}

/// The first line of [text], without Markdown's marks.
String headlineOf(String text) {
  final line = text.split('\n').map((line) => line.trim()).firstWhere((line) => line.isNotEmpty, orElse: () => '');
  return line.replaceFirst(RegExp(r'^(?:#{1,6}|[-*>]|\d+[.)])\s+'), '').replaceAll(RegExp(r'\*\*|__|`'), '');
}

/// One line of a talk between agents; [mine] when this conversation's agent
/// said it, and [message] then names who it was said to.
typedef PeerLine = ({bool mine, PeerMessage message});

final _sent = RegExp(r'^(?:(a\d+) is with|Left for|a\d+ is answered, back to) (.+?)(?:\.\s|\.$|;)');

/// What a run of the peer tools (`peers_send`, `peers_wait`…) said, in order;
/// [before] is what was said earlier, where an ask answered here may be.
List<PeerLine> peerTalkOf(Iterable<ToolChatItem> tools, {List<PeerLine> before = const []}) {
  final lines = <PeerLine>[];
  for (final tool in tools) {
    if (tool.status == ToolStatus.failed || tool.status == ToolStatus.denied) continue;
    if (tool.name == 'peers_wait') {
      for (final message in PeerMessage.parse(tool.resultText)) {
        // One that is still unanswered is handed over again.
        final again =
            message.ask != null &&
            lines.any((line) => !line.mine && line.message.ask == message.ask && line.message.kind == message.kind);
        if (again) continue;
        lines.add((mine: false, message: message));
      }
    }
    if (tool.name != 'peers_send') continue;
    final args = asMapOrEmpty(tryDecodeJson(tool.arguments));
    final text = asString(args['message']);
    if (text == null || text.isEmpty) continue;
    final replyTo = asString(args['reply_to']);
    final asked = replyTo == null
        ? null
        : before.followedBy(lines).where((line) => !line.mine && line.message.ask == replyTo).firstOrNull?.message;
    final sent = _sent.firstMatch(tool.resultText);
    final parsedTarget = sent == null ? null : _splitWho(sent.group(2)!);
    final to = asked?.address ?? parsedTarget?.address ?? asString(args['to']) ?? '';
    final targetLabel =
        asked?.label ?? (parsedTarget != null && parsedTarget.label.isNotEmpty ? parsedTarget.label : null) ?? to;
    lines.add((
      mine: true,
      message: PeerMessage(
        kind: replyTo != null
            ? PeerMessageKind.answer
            : args['expect_reply'] == false
            ? PeerMessageKind.note
            : PeerMessageKind.ask,
        label: targetLabel,
        address: to,
        ask: replyTo ?? sent?.group(1),
        text: text,
      ),
    ));
  }
  return lines;
}

/// The addresses this agent asked in [lines] and has not heard from.
Set<String> peersAwaited(List<PeerLine> lines) {
  final settled = {
    for (final line in lines)
      if (!line.mine && line.message.kind != PeerMessageKind.ask) line.message.ask,
  };
  return {
    for (final line in lines)
      if (line.mine && line.message.kind == PeerMessageKind.ask && !settled.contains(line.message.ask))
        line.message.address,
  };
}
