// 伙伴小屋's backlog: everything said in this room, read like the log of a visual
// novel. Her lines carry her name, the person's carry 你, and in full mode what
// she did on the host shows as quiet narration between them, a run of it folded
// to one line. Newest at the bottom; scrolling up reads back, and in full mode
// reaching the top fetches what came before.
//
// In her room it is a drawer that keeps her in sight: half the screen with her
// above it ([CompanionLogLayout.half]), or all of it with her in a glass ball at
// the top ([CompanionLogLayout.full]), the room's view for getting things done. What she sent reads there as the chat
// reads it (Markdown, images, views to answer, files) and opens over her room.
// The tavern keeps the whole-screen veil ([CompanionLogLayout.page]).

import 'dart:async';
import 'dart:convert';
import 'dart:math' show max, min, pi;
import 'dart:ui' show ImageFilter;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:flutter/material.dart';

import '../../companion/companion_light.dart';
import '../../companion/companion_reply.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/app_notes.dart';
import '../../state/artifacts.dart' show TurnArtifacts;
import '../chat/dsh_ui/dsh_ui_block.dart' show dshUiReplyChip;
import '../chat/render/markdown_body.dart';
import '../chat/render/math_syntax.dart' show normalizeMath;
import '../chat/tool_view.dart';
import '../chat/widgets/artifact_card.dart' show ArtifactCard;
import '../chat/widgets/tool_images.dart' show ToolImages;
import '../common/edge_fade.dart';
import '../common/expand_reveal.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';
import '../theme/surfaces.dart';
import '../theme/typography.dart';
import 'companion_chrome.dart';
import 'companion_hive_card.dart';

/// Her colour in the log: the pink of her bond pearls.
const companionLogHerTone = Color(0xFFFF9DB5);

/// The person's colour in the log: the light water blue of the room's pills.
const companionLogYouTone = Color(0xFF9FD8F2);

/// Markdown the chat draws differently from plain words: images, code, lists,
/// headings, quotes, tables, emphasis, links, folds, formulas, views.
final _richMarkdown = RegExp(
  r'!\[|```|^\s{0,3}(?:[-*+]|\d+[.)])\s|^\s{0,3}#{1,6}\s|^\s{0,3}>|^\s*\|.*\|\s*$|\*\*|__|~~|`[^`\n]|'
  r'(?<![*\w])\*(?![\s*])[^*\n]*[^\s*]\*(?![*\w])|(?<![_\w])_(?![\s_])[^_\n]*[^\s_]_(?![_\w])|'
  r'\[[^\]\n]+\]\(|<details|\$\$|^\s*\{',
  multiLine: true,
);

/// Markdown, or a formula by the chat's own rules (a price between dollars is
/// not one).
bool _looksRich(String text) =>
    _richMarkdown.hasMatch(text) ||
    text.contains(r'\(') ||
    text.contains(r'\[') ||
    (text.contains(r'$') && normalizeMath(text) != text);

/// One line of the log.
@immutable
class CompanionLogEntry {
  const CompanionLogEntry.her(this.text, {this.who, this.tone, this.messageId, this.at, this.screen = false})
    : speaker = CompanionLogSpeaker.her,
      code = false,
      tool = null,
      files = null;

  const CompanionLogEntry.you(this.text, {this.at})
    : speaker = CompanionLogSpeaker.you,
      code = false,
      who = null,
      tone = null,
      messageId = null,
      screen = false,
      tool = null,
      files = null;

  /// What she did, not said: [text] is the verb and what it was done to.
  const CompanionLogEntry.did(this.text, {this.code = false, this.tool})
    : speaker = CompanionLogSpeaker.narration,
      who = null,
      tone = null,
      messageId = null,
      at = null,
      screen = false,
      files = null;

  /// Files a turn of hers left on the host; [text] is their names.
  CompanionLogEntry.files(TurnArtifacts this.files)
    : speaker = CompanionLogSpeaker.files,
      text = files.files.map((file) => file.name).join('、'),
      code = false,
      who = null,
      tone = null,
      messageId = null,
      at = null,
      screen = false,
      tool = null;

  /// A room in the hive she opened for the person; [text] is its id.
  const CompanionLogEntry.room(this.text)
    : speaker = CompanionLogSpeaker.room,
      code = false,
      who = null,
      tone = null,
      messageId = null,
      at = null,
      screen = false,
      tool = null,
      files = null;

  final CompanionLogSpeaker speaker;
  final String text;

  /// Narration whose subject is a command or a path (set in monospace).
  final bool code;

  /// Who says a line of hers when it is someone other than [CompanionLog.name]
  /// (the tavern: one of a group, the narrator), and their colour; null: her.
  final String? who;
  final Color? tone;

  /// Her reply in the host conversation it came from (full mode): it reads as
  /// the chat reads it, and a view in it answers there.
  final String? messageId;

  /// When it was said, when known: the full log marks the long pauses.
  final DateTime? at;

  /// Something she said about the screen.
  final bool screen;

  /// What she used, when it brought images back.
  final ToolView? tool;

  final TurnArtifacts? files;

  /// More than words: drawn as the chat draws it.
  bool get rich => messageId != null && _looksRich(text);

  /// Something to look at (the log's 图片和文件).
  bool get media => files != null || tool != null || (messageId != null && text.contains('!['));

  // Two entries are the same when they read the same.
  @override
  bool operator ==(Object other) =>
      other is CompanionLogEntry &&
      other.speaker == speaker &&
      other.text == text &&
      other.code == code &&
      other.who == who &&
      other.tone == tone;

  @override
  int get hashCode => Object.hash(speaker, text, code, who, tone);

  @override
  String toString() => '${speaker.name}: $text';
}

enum CompanionLogSpeaker { her, you, narration, files, room }

/// How the log sits: the tavern's whole-screen veil, or her room's drawer at
/// half or full height.
enum CompanionLogLayout { page, half, full }

enum CompanionLogFilter { all, media, screen }

/// The log of a light conversation, kept on this phone. Her marks are taken
/// out; so is the aside the page put in front of the person's lines.
/// [speaking]: what she is saying right now, still arriving.
List<CompanionLogEntry> companionLogFromLight(
  List<CompanionLine> lines, {
  Map<String, String> emotions = const {},
  Map<String, String> actions = const {},
  String? speaking,
}) => [
  for (final line in lines)
    if (line.fromHer)
      ?_her(line.text, emotions, actions)
    else if (companionSaidText(line.text) case final said when said.isNotEmpty)
      CompanionLogEntry.you(said),
  if (speaking != null) ?_her(speaking, emotions, actions, streaming: true),
];

final _visibleScreenCharacter = RegExp(r'[^\s\p{Cc}\p{Default_Ignorable_Code_Point}]', unicode: true);

/// Whether the wording drawn for an archived screen line has a visible character.
bool companionLogHasVisibleText(String words) => _visibleScreenCharacter.hasMatch(words);

/// A saved line can contain marks split by an embedded direction or NUL.
String companionLogScreenWords(String text) {
  var words = text;
  for (;;) {
    final next = companionWithoutCompleteMarks(words).replaceAll('\u0000', '');
    if (next == words) return words;
    words = next;
  }
}

/// The log of her full-mode session: what the person said, what she said, and
/// what she used on the host in between. [phoneScreenLines] retain old phone
/// lines absent from the fetched host events. [hostScreenLineIds] are canonical
/// message IDs, not the transcript's `a<seq>` display IDs. Dated screen lines
/// merge by speaking time; other host items keep journal order. [artifacts]
/// are the files her turns left, each after its turn;
/// [olderToCome] while earlier turns are still to be fetched.
List<CompanionLogEntry> companionLogFromChat(
  List<ChatItem> items, {
  Map<String, String> emotions = const {},
  Map<String, String> actions = const {},
  List<({String id, DateTime at, String text})> phoneScreenLines = const [],
  Set<String> hostScreenLineIds = const {},
  List<TurnArtifacts> artifacts = const [],
  bool olderToCome = false,
}) {
  // Items don't change once made (an update is a new item), so what one reads
  // as is kept with it; her labels changing starts over.
  final labels = Object.hash(
    appL10n.localeName,
    Object.hashAllUnordered(emotions.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(actions.entries.map((e) => (e.key, e.value))),
  );
  if (labels != _readLabels) {
    _read = Expando();
    _readLabels = labels;
  }
  final out = <CompanionLogEntry>[];
  // A late host append can carry an earlier speaking time than its predecessor.
  final start = olderToCome
      ? items.map(_timeOf).nonNulls.fold<DateTime?>(null, (first, at) => first == null || at.isBefore(first) ? at : first)
      : null;
  // Equal times keep each source's order, with host lines before phone lines.
  final asides = <CompanionLogEntry>[
    for (final item in items)
      if (item is AssistantChatItem && item.screenLine && item.time != null)
        ...(_read[item] ??= [?_entryOf(item, emotions, actions)]),
    for (final line in phoneScreenLines)
      if (!hostScreenLineIds.contains(line.id) && (!olderToCome || (start != null && !line.at.isBefore(start))))
        if (companionLogScreenWords(line.text) case final words when companionLogHasVisibleText(words))
          CompanionLogEntry.her(words, at: line.at, screen: true),
  ].indexed.toList()
    ..sort((a, b) {
      final time = a.$2.at!.compareTo(b.$2.at!);
      return time == 0 ? a.$1.compareTo(b.$1) : time;
    });
  final rooms = <CompanionLogEntry>[];
  void takeRooms() {
    out.addAll(rooms);
    rooms.clear();
  }

  var aside = 0;
  // Files of turns before the earliest one fetched wait for that turn.
  var file = 0;
  if (olderToCome) {
    final first = items.map(_seqOf).nonNulls.firstOrNull;
    final at = first == null ? -1 : artifacts.indexWhere((group) => group.endSeq >= first);
    file = at < 0 ? artifacts.length : at;
  }
  for (final item in items) {
    final seq = _seqOf(item);
    while (seq != null && file < artifacts.length && artifacts[file].endSeq < seq) {
      out.add(CompanionLogEntry.files(artifacts[file++]));
    }
    // Its original seq still anchors files even when its words move earlier.
    if (item is AssistantChatItem && item.screenLine && item.time != null) {
      continue;
    }
    final at = _timeOf(item);
    while (at != null && aside < asides.length && asides[aside].$2.at!.isBefore(at)) {
      out.add(asides[aside++].$2);
    }
    final kept = _read[item] ??= [?_entryOf(item, emotions, actions)];
    for (final entry in kept) {
      if (entry.speaker == CompanionLogSpeaker.room) {
        rooms.add(entry);
        continue;
      }
      // A room stands under what she says of it, in the turn it was opened in.
      if (entry.speaker == CompanionLogSpeaker.you) takeRooms();
      out.add(entry);
      if (entry.speaker == CompanionLogSpeaker.her) takeRooms();
    }
  }
  takeRooms();
  // Files of the last fetched turn follow its messages.
  for (final group in artifacts.skip(file)) {
    out.add(CompanionLogEntry.files(group));
  }
  for (final line in asides.skip(aside)) {
    out.add(line.$2);
  }
  return out;
}

Expando<List<CompanionLogEntry>> _read = Expando();
int? _readLabels;

DateTime? _timeOf(ChatItem item) => switch (item) {
  UserChatItem(:final time) => time,
  AssistantChatItem(:final time) => time,
  _ => null,
};

int? _seqOf(ChatItem item) => switch (item) {
  UserChatItem(:final seq) => seq,
  AssistantChatItem(:final seq) => seq,
  ToolChatItem(:final seq) => seq,
  _ => null,
};

CompanionLogEntry? _entryOf(ChatItem item, Map<String, String> emotions, Map<String, String> actions) {
  switch (item) {
    case UserChatItem(:final text, :final time):
      final said = companionSaidText(withoutAppNotes(text));
      // A view of hers answered: what was picked, as the chat shows it.
      return said.isEmpty ? null : CompanionLogEntry.you(dshUiReplyChip(said) ?? said, at: time);
    case AssistantChatItem(:final id, :final text, :final streaming, :final time, :final screenLine):
      return _her(text, emotions, actions, streaming: streaming, messageId: id, at: time, screen: screenLine);
    case ToolChatItem(name: 'companion_hive_start', :final resultText) when _roomOf(resultText) != null:
      return CompanionLogEntry.room(_roomOf(resultText)!);
    case ToolChatItem():
      final view = ToolView.of(item);
      final subject = view.summary.trim();
      return CompanionLogEntry.did(
        subject.isEmpty ? view.verb : '${view.verb}  $subject',
        code: subject.isNotEmpty && view.summaryIsCode,
        tool: view.hasImages ? view : null,
      );
    default:
      return null;
  }
}

/// The room `hive_start` opened (companion_hive_tools.dart); null while it runs or when it failed.
String? _roomOf(String result) {
  try {
    return switch (jsonDecode(result)) {
      {'ok': true, 'room': final String room} => room,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

CompanionLogEntry? _her(
  String text,
  Map<String, String> emotions,
  Map<String, String> actions, {
  bool streaming = false,
  String? messageId,
  DateTime? at,
  bool screen = false,
}) {
  if (screen) {
    text = companionLogScreenWords(text);
  }
  final words = parseCompanionReply(text, streaming: streaming, emotions: emotions, actions: actions).words;
  if (words.isEmpty || (screen && !companionLogHasVisibleText(words))) return null;
  if (messageId == null) return CompanionLogEntry.her(words, at: at);
  // Drawn as Markdown, it keeps its own spacing (a code block's indents): only
  // her marks come out, as in the main chat.
  final markup = companionWithoutMarks(text, streaming: streaming);
  return CompanionLogEntry.her(
    _looksRich(markup) ? markup : words,
    messageId: messageId,
    at: at,
    screen: screen,
  );
}

/// Wraps what of hers the chat would draw (a rich reply, a tool's images) in
/// what it needs there: its turn, for images as they were then, and for a
/// reply's views, the room's conversation to answer into.
typedef CompanionLogRichScope = Widget Function(CompanionLogEntry entry, Widget child);

Widget _scoped(CompanionLogRichScope? scope, CompanionLogEntry entry, Widget child) =>
    scope?.call(entry, child) ?? child;

/// The turn a reply or tool call of the host conversation belongs to, as the
/// chat finds it: from its stable row key (`m<turn>.…`, which holds in a
/// partial page of history too), else from where its [seq] falls in [turns].
int? companionLogTurnOf(List<TurnTrace> turns, {int? seq, String? rowKey}) {
  final key = rowKey == null ? null : RegExp(r'^m([0-9]+)[.]').firstMatch(rowKey);
  if (key != null) return int.tryParse(key.group(1)!);
  if (seq == null) return null;
  for (final trace in turns.reversed) {
    if (seq > trace.startSeq && (trace.endSeq == null || seq < trace.endSeq!)) return trace.turn;
  }
  return null;
}

/// The backlog. [onLoadOlder] is there while there is more to fetch (full
/// mode), and [history] counts what has been fetched (every item, shown or
/// not), so a fetch that brought nothing can be told from one that brought only
/// what the log leaves out. [onOpenChat] when the conversation also lives in
/// the main chat, for its tool details.
class CompanionLog extends StatefulWidget {
  const CompanionLog({
    super.key,
    required this.entries,
    required this.name,
    required this.onClose,
    this.onLoadOlder,
    this.loadingOlder = false,
    this.history = 0,
    this.onOpenChat,
    this.scrim,
    this.herTone = companionLogHerTone,
    this.youTone = companionLogYouTone,
    this.layout = CompanionLogLayout.page,
    this.onExpand,
    this.activity,
    this.richScope,
    this.sessionId,
    this.bottomInset = 0,
    this.halfTop = companionLogHalfTop,
    this.onPortrait,
    this.orbFrame = CompanionOrbFrame.none,
    this.onOrbFrame,
    this.onLeave,
    this.onShrink,
  });

  final List<CompanionLogEntry> entries;

  /// The veil over the stage, top to bottom; null: 伙伴小屋's night blue.
  /// A page with its own look (the tavern's 视觉小说) passes its colours.
  final List<Color>? scrim;

  /// The speakers' name colours.
  final Color herTone;
  final Color youTone;

  /// Her name, over her lines.
  final String name;
  final VoidCallback onClose;
  final Future<void> Function()? onLoadOlder;
  final bool loadingOlder;
  final int history;
  final VoidCallback? onOpenChat;

  final CompanionLogLayout layout;

  /// Half to full: the handle pulled up.
  final VoidCallback? onExpand;

  /// What she's doing, under her name in the full log.
  final CompanionActivity? activity;

  final CompanionLogRichScope? richScope;

  /// The host conversation (full mode): the files her turns left open from it.
  final String? sessionId;

  /// Kept clear at the bottom for the room's input over the drawer.
  final double bottomInset;

  /// Where the half drawer starts, as a share of the height from the top.
  final double halfTop;

  /// The full log's window for her, in this widget's own coordinates: where
  /// her stage is to put her head.
  final void Function(Offset center, double radius)? onPortrait;

  /// Where the person has moved her in that window, and how to move her: a
  /// long press on the ball, then a finger to move her and two to grow or
  /// shrink her. [settled] once a move is over (or put back), to keep.
  final CompanionOrbFrame orbFrame;
  final void Function(CompanionOrbFrame frame, {required bool settled})? onOrbFrame;

  /// Out of her room altogether, from the full log (it is a view of the room,
  /// not something over it); null: the full log only puts itself away.
  final VoidCallback? onLeave;

  /// Full to half: its top pulled down. A double tap on her ball is
  /// [onClose], her stage again.
  final VoidCallback? onShrink;

  @override
  State<CompanionLog> createState() => _CompanionLogState();
}

/// Where the half drawer starts: she has the screen above it.
const companionLogHalfTop = 0.42;

/// Where the person has put her in the full log's ball, from her own framing:
/// moved [dx], [dy] of its radius (right, down) and grown [zoom] times.
@immutable
class CompanionOrbFrame {
  const CompanionOrbFrame({this.dx = 0, this.dy = 0, this.zoom = 1});

  static const none = CompanionOrbFrame();

  final double dx;
  final double dy;
  final double zoom;

  /// Kept to where some of her is still in the ball: her framing fills it, so
  /// moved no further than she has grown, she still reaches its middle. Two
  /// radii at most, as far as her stage moves her.
  CompanionOrbFrame clamped() {
    final grown = zoom.clamp(0.6, 2.5);
    final reach = min(grown, 2.0);
    return CompanionOrbFrame(dx: dx.clamp(-reach, reach), dy: dy.clamp(-reach, reach), zoom: grown);
  }

  String encode() => '$dx,$dy,$zoom';

  /// Null for anything [encode] didn't write.
  static CompanionOrbFrame? decode(String? raw) {
    final parts = raw?.split(',');
    if (parts == null || parts.length != 3) return null;
    final [dx, dy, zoom] = [for (final part in parts) double.tryParse(part)];
    if (dx == null || dy == null || zoom == null || !dx.isFinite || !dy.isFinite || !(zoom > 0)) return null;
    return CompanionOrbFrame(dx: dx, dy: dy, zoom: zoom).clamped();
  }

  @override
  bool operator ==(Object other) =>
      other is CompanionOrbFrame && other.dx == dx && other.dy == dy && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(dx, dy, zoom);
}

/// The full log's glass ball for her: its size, and how far under the status
/// bar it sits (centred across the top).
const _orbSize = 76.0;
const _orbTop = 4.0;

/// The half drawer's grip, and the least of the list it keeps in sight.
const _handleHeight = 26.0;
const _halfListMin = 160.0;

class _CompanionLogState extends State<CompanionLog> {
  final _scroll = ScrollController();
  final _search = TextEditingController();

  /// The last fetch brought nothing (it failed): no more on its own.
  bool _stalled = false;

  /// A fetch is out: one at a time, over when its future is.
  bool _fetching = false;

  CompanionLogFilter _filter = CompanionLogFilter.all;
  bool _searching = false;
  String _query = '';

  /// Runs of narration opened up, by their first line.
  final _opened = Set<CompanionLogEntry>.identity();

  (Offset, double)? _portrait;

  /// How far the full log's top has been pulled.
  double _pull = 0;

  /// Moving her in her ball (a long press on it): where she was as the
  /// fingers came down, where they came down, and where she was last moved
  /// (the log may not have been rebuilt with it before the fingers lift).
  /// [_frameMoving] while a gesture is moving her: its end keeps her there.
  bool _framing = false;
  bool _frameMoving = false;
  CompanionOrbFrame _frameFrom = CompanionOrbFrame.none;
  Offset _frameFocal = Offset.zero;
  late CompanionOrbFrame _frameLast = widget.orbFrame;

  /// Where one finger came down on her ball's stretch, until a move of it
  /// starts there: what it moved before it counted as a move moves her too.
  Offset? _frameDown;
  int _frameFingers = 0;

  void _startFraming() {
    if (widget.onOrbFrame == null) return;
    Feel.press();
    setState(() {
      _framing = true;
      _searching = false;
      _search.clear();
      _query = '';
    });
  }

  void _frameStart(Offset focal, {int fingers = 1}) {
    _frameMoving = true;
    _frameFrom = _frameLast;
    _frameFocal = fingers == 1 ? _frameDown ?? focal : focal;
    _frameDown = null;
  }

  void _frameTo(Offset focal, double scale) {
    if (!_frameMoving) return;
    const radius = _orbSize / 2;
    final moved = focal - _frameFocal;
    _frameLast = CompanionOrbFrame(
      dx: _frameFrom.dx + moved.dx / radius,
      dy: _frameFrom.dy + moved.dy / radius,
      zoom: _frameFrom.zoom * scale,
    ).clamped();
    widget.onOrbFrame?.call(_frameLast, settled: false);
  }

  /// Kept where it left her, if it moved her.
  void _frameEnd() {
    if (!_frameMoving) return;
    _frameMoving = false;
    if (_frameLast != _frameFrom) widget.onOrbFrame?.call(_frameLast, settled: true);
  }

  /// Taken from the finger (the system's): back where she was before it.
  void _frameCancel() {
    if (!_frameMoving) return;
    _frameMoving = false;
    _frameLast = _frameFrom;
    widget.onOrbFrame?.call(_frameFrom, settled: false);
  }

  void _stopFraming() {
    _frameEnd();
    setState(() => _framing = false);
  }

  /// Her own framing again: a finger still moving her moves her no more.
  void _resetFrame() {
    _frameMoving = false;
    _frameLast = CompanionOrbFrame.none;
    widget.onOrbFrame?.call(CompanionOrbFrame.none, settled: true);
  }

  @override
  void didUpdateWidget(CompanionLog old) {
    super.didUpdateWidget(old);
    if (!_frameMoving && widget.orbFrame != old.orbFrame) _frameLast = widget.orbFrame;
    // Her ball is the full log's alone: a finger still on it moves her no more.
    if (widget.layout != CompanionLogLayout.full || widget.onOrbFrame == null) _framing = _frameMoving = false;
  }

  Future<void> _load() async {
    final load = widget.onLoadOlder;
    if (load == null || widget.loadingOlder || _fetching) return;
    _fetching = true;
    final before = widget.history;
    try {
      await load();
      // What it brought reaches this widget with the next build.
      await WidgetsBinding.instance.endOfFrame;
    } on Object {
      // Counted below as bringing nothing.
    }
    if (!mounted) return;
    _fetching = false;
    if (widget.history <= before) {
      setState(() => _stalled = true);
    } else {
      // Brought something, maybe nothing the log shows: on to the next page.
      WidgetsBinding.instance.addPostFrameCallback((_) => _fillUp());
    }
  }

  void _retry() {
    setState(() => _stalled = false);
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Near the top (the end of a reversed list): fetch what came before.
  bool _onScroll(ScrollNotification notification) {
    // The history's own scrolling, not a wide formula's or table's inside it.
    if (notification.depth == 0 && !_stalled && notification.metrics.extentAfter < 240) unawaited(_load());
    return false;
  }

  /// A log too short to scroll never scrolls near its top: look after layout.
  /// One with nothing to show yet has no list at all: fetch on.
  void _fillUp() {
    if (!mounted || _stalled || _narrowed) return;
    if (widget.entries.isEmpty || (_scroll.hasClients && _scroll.position.extentAfter < 240)) unawaited(_load());
  }

  /// A filter or a search is on: earlier history comes a page per tap, not on
  /// its own (a rare match would otherwise fetch the whole conversation).
  /// Only in the full log, where they can be seen and changed; the half log
  /// shows everything, and they are back when it opens up again.
  bool get _narrowed =>
      widget.layout == CompanionLogLayout.full && (_filter != CompanionLogFilter.all || _query.trim().isNotEmpty);

  /// What the filter and the search leave; the entries themselves when neither is on.
  List<CompanionLogEntry> get _shown {
    if (!_narrowed) return widget.entries;
    final query = _query.trim().toLowerCase();
    return [
      for (final entry in widget.entries)
        if (switch (_filter) {
              CompanionLogFilter.all => true,
              CompanionLogFilter.media => entry.media,
              CompanionLogFilter.screen => entry.screen,
            } &&
            (query.isEmpty || entry.text.toLowerCase().contains(query)))
          entry,
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onLoadOlder != null && !widget.loadingOlder && !_stalled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fillUp());
    }
    return switch (widget.layout) {
      CompanionLogLayout.page => _page(context),
      CompanionLogLayout.half => _half(context),
      CompanionLogLayout.full => _full(context),
    };
  }

  Widget _list(
    BuildContext context, {
    required EdgeInsets padding,
    required bool fold,
    required bool stamps,
    Color? topFadeColor,
  }) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final entries = _shown;
    final narrowed = _narrowed;
    final older = widget.onLoadOlder != null || widget.loadingOlder;
    // Asked for by tap: narrowed, or after a fetch that brought nothing.
    final byTap = narrowed || _stalled;
    if (entries.isEmpty) {
      // Clear of her input and the keyboard, as the list is; scrolls when short.
      return Padding(
        padding: EdgeInsets.only(bottom: padding.bottom),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: older && !byTap || widget.loadingOlder
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        narrowed ? l10n.companionLogNoMatch : l10n.companionLogEmpty,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge?.copyWith(color: colors.textTertiary),
                      ),
                      if (older) TextButton(onPressed: _retry, child: Text(l10n.companionLogOlder)),
                    ],
                  ),
          ),
        ),
      );
    }
    final rows = _rowsOf(entries, fold: fold, stamps: stamps);
    final listView = ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: padding,
      itemCount: rows.length + (older ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == rows.length) {
          if (byTap && !widget.loadingOlder) {
            return Center(
              child: TextButton(onPressed: _retry, child: Text(l10n.companionLogOlder)),
            );
          }
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
          );
        }
        return _row(rows[rows.length - 1 - index]);
      },
    );
    // Opaque half/full panels get a zero-saveLayer top gradient veil; the
    // translucent page veil keeps dstIn ShaderMask so the backdrop stays clean.
    final Widget faded = topFadeColor != null
        ? Stack(
            fit: StackFit.expand,
            children: [
              listView,
              IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: FractionallySizedBox(
                    heightFactor: 0.06,
                    widthFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [topFadeColor, topFadeColor.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          )
        : ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0, 0.06, 1],
              colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
            ).createShader(rect),
            child: listView,
          );
    return NotificationListener<ScrollNotification>(
      onNotification: older && !narrowed ? _onScroll : null,
      child: faded,
    );
  }

  List<_Row> _rowsOf(List<CompanionLogEntry> entries, {required bool fold, required bool stamps}) {
    final rows = <_Row>[];
    CompanionLogEntry? before;
    DateTime? lastAt;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      DateTime? stamp;
      if (stamps && entry.at != null) {
        final at = entry.at!.toLocal();
        if (lastAt == null || at.difference(lastAt).inMinutes >= 20) stamp = at;
        lastAt = at;
      }
      if (fold && entry.speaker == CompanionLogSpeaker.narration) {
        var end = i + 1;
        while (end < entries.length && entries[end].speaker == CompanionLogSpeaker.narration) {
          end++;
        }
        if (end - i > 1) {
          rows.add(_Row(entry, steps: entries.sublist(i, end), first: before == null, stamp: stamp));
          before = entries[end - 1];
          i = end - 1;
          continue;
        }
      }
      rows.add(
        _Row(
          entry,
          // A speaker's name only where the speaker changes.
          named: before == null || before.speaker != entry.speaker || before.who != entry.who,
          first: before == null,
          stamp: stamp,
        ),
      );
      before = entry;
    }
    return rows;
  }

  Widget _row(_Row row) {
    Widget child;
    if (row.steps case final steps?) {
      final open = _opened.contains(steps.first);
      child = _Steps(
        steps: steps,
        first: row.first,
        open: open,
        onToggle: () => setState(() => open ? _opened.remove(steps.first) : _opened.add(steps.first)),
        richScope: widget.richScope,
      );
    } else {
      child = _LogLine(
        entry: row.entry,
        name: widget.name,
        herTone: widget.herTone,
        youTone: widget.youTone,
        named: row.named,
        first: row.first,
        bubbleCards: widget.layout != CompanionLogLayout.page,
        richScope: widget.richScope,
        sessionId: widget.sessionId,
      );
    }
    if (row.stamp case final at?) {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Stamp(at: at, first: row.first),
          child,
        ],
      );
    }
    return child;
  }

  // ── The tavern's veil ──────────────────────────────────────────────────

  Widget _page(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final padding = MediaQuery.paddingOf(context);
    final blur = surfaces.blurEnabled;
    final topBase = surfaces.backdropTop;
    final bottomBase = surfaces.backdropBottom;
    return Listener(
      // Nothing reaches her stage underneath while the log is open.
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (blur) BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: const SizedBox.expand()),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors:
                    widget.scrim ??
                    [
                      topBase.withValues(alpha: blur ? 0.86 : 0.96),
                      bottomBase.withValues(alpha: blur ? 0.94 : 0.99),
                    ],
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(28, padding.top + 8, companionEdge, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          l10n.companionLogTitle,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    if (widget.onOpenChat case final open?)
                      TextButton(
                        onPressed: open,
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.onSurfaceVariant,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(l10n.companionLogOpenChat),
                      ),
                    const SizedBox(width: 6),
                    CompanionRoundButton(
                      icon: AppIcons.close,
                      label: MaterialLocalizations.of(context).closeButtonTooltip,
                      onTap: widget.onClose,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _list(
                  context,
                  padding: EdgeInsets.fromLTRB(28, 20, 28, padding.bottom + 28),
                  fold: false,
                  stamps: false,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Her room: half the screen, she above it ────────────────────────────

  Widget _half(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final topColor = surfaces.sheet.fallbackFill.withValues(alpha: dark ? 0.90 : 0.94);
    final bottomColor = surfaces.backdropBottom.withValues(alpha: dark ? 0.97 : 0.98);
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            // Where it stands, unless the keyboard and her input leave the list
            // too little: then it rises over her, for as long as they are up.
            top: max(
              0,
              min(
                constraints.maxHeight * widget.halfTop,
                constraints.maxHeight - widget.bottomInset - _handleHeight - _halfListMin,
              ),
            ),
            bottom: 0,
            child: Listener(
              // Her stage is above the drawer, not under it.
              behavior: HitTestBehavior.opaque,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(top: BorderSide(color: surfaces.sheet.rim, width: 0.9)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.38 : 0.12),
                      blurRadius: 28,
                      offset: const Offset(0, -6),
                    ),
                  ],
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [topColor, bottomColor],
                    stops: const [0, 0.36],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Handle(
                      label: context.l10n.companionLogExpand,
                      onUp: widget.onExpand ?? () {},
                      onDown: widget.onClose,
                    ),
                    Expanded(
                      child: _list(
                        context,
                        padding: EdgeInsets.fromLTRB(18, 6, 18, widget.bottomInset + 14),
                        fold: true,
                        stamps: false,
                        topFadeColor: Color.lerp(topColor, bottomColor, 0.12)!.withValues(alpha: 1),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Her room: all of it, she in a glass ball at the top ────────────────

  Widget _full(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final media = MediaQuery.of(context);
    final padding = media.padding;
    final activity = widget.activity;
    const radius = _orbSize / 2;
    return LayoutBuilder(
      builder: (context, constraints) {
        final center = Offset(constraints.maxWidth / 2, padding.top + _orbTop + radius);
        if (_portrait != (center, radius)) {
          _portrait = (center, radius);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onPortrait?.call(center, radius);
          });
        }
        return Listener(
          behavior: HitTestBehavior.opaque,
          // Where a lone finger came down, for moving her from there.
          onPointerDown: (event) => _frameDown = _frameFingers++ == 0 ? event.position : null,
          onPointerUp: (_) => _frameFingers = max(0, _frameFingers - 1),
          // Before the gestures hear of it (they end a move the same way a
          // lift does): a finger the system takes doesn't keep her move.
          onPointerCancel: (_) {
            _frameFingers = max(0, _frameFingers - 1);
            _frameCancel();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Opaque but for her ball: nothing to blur, so nothing blurred.
              ClipPath(
                clipper: _Hole(center, radius),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [surfaces.backdropTop.withValues(alpha: 0.98), surfaces.backdropBottom],
                    ),
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Her ball and name pulled down: the half drawer, she above it.
                  // Moving her in the ball, the same stretch moves her: a
                  // finger to move her, two to grow or shrink her, from the
                  // first few pixels (a drag's usual slop would leave her
                  // behind the finger).
                  MediaQuery(
                    data: _framing ? media.copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 6)) : media,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onVerticalDragStart: _framing || widget.onShrink == null ? null : (_) => _pull = 0,
                      onVerticalDragUpdate: _framing || widget.onShrink == null
                          ? null
                          : (details) => _pull += details.delta.dy,
                      onVerticalDragEnd: _framing || widget.onShrink == null
                          ? null
                          : (details) {
                              if (_pull > 40 || (details.primaryVelocity ?? 0) > 400) widget.onShrink!();
                            },
                      onScaleStart: _framing
                          ? (details) => _frameStart(details.focalPoint, fingers: details.pointerCount)
                          : null,
                      onScaleUpdate: _framing ? (details) => _frameTo(details.focalPoint, details.scale) : null,
                      onScaleEnd: _framing ? (_) => _frameEnd() : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(companionEdge, padding.top + _orbTop, companionEdge, 0),
                            child: SizedBox(
                              height: _orbSize,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: GlassOverNativeView(
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (widget.onLeave case final leave?)
                                            CompanionRoundButton(
                                              icon: AppIcons.back,
                                              label: MaterialLocalizations.of(context).backButtonTooltip,
                                              onTap: leave,
                                            ),
                                          if (widget.onLeave != null && widget.onOpenChat != null)
                                            const SizedBox(width: 8),
                                          if (widget.onOpenChat case final open?)
                                            CompanionRoundButton(
                                              icon: AppIcons.conversations,
                                              label: l10n.companionLogOpenChat,
                                              onTap: open,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  // Her ball: a double tap on her and she comes back out into
                                  // her room; a long press and she can be moved in it (a
                                  // finger kept down moves her at once).
                                  Semantics(
                                    button: true,
                                    label: _framing ? l10n.companionOrbFrameHint : l10n.companionLogCollapse,
                                    onTap: _framing ? null : widget.onClose,
                                    onLongPress: widget.onOrbFrame == null || _framing ? null : _startFraming,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onDoubleTap: _framing ? null : widget.onClose,
                                      onLongPressStart: widget.onOrbFrame == null
                                          ? null
                                          : (details) {
                                              if (!_framing) _startFraming();
                                              _frameDown = null;
                                              _frameStart(details.globalPosition);
                                            },
                                      onLongPressMoveUpdate: widget.onOrbFrame == null
                                          ? null
                                          : (details) => _frameTo(details.globalPosition, 1),
                                      onLongPressEnd: widget.onOrbFrame == null ? null : (_) => _frameEnd(),
                                      onLongPressCancel: widget.onOrbFrame == null ? null : _frameCancel,
                                      child: _Orb(speaking: activity == CompanionActivity.speaking, framing: _framing),
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: GlassOverNativeView(
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          CompanionRoundButton(
                                            icon: AppIcons.search,
                                            label: l10n.companionLogSearch,
                                            onTap: () {
                                              _frameEnd();
                                              setState(() {
                                                _framing = false;
                                                _searching = !_searching;
                                                if (!_searching) {
                                                  _search.clear();
                                                  _query = '';
                                                }
                                              });
                                            },
                                          ),
                                          const SizedBox(width: 8),
                                          CompanionRoundButton(
                                            icon: AppIcons.keyDown,
                                            label: widget.onShrink == null
                                                ? l10n.companionLogCollapse
                                                : l10n.companionLogHalf,
                                            onTap: () {
                                              _frameEnd();
                                              (widget.onShrink ?? widget.onClose)();
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          // Her name, and what she's doing beside it, under her ball.
                          Semantics(
                            header: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 72),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      widget.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  if (activity != null) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: companionActivityDot(context, activity),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        companionActivityLabel(context, activity),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 36,
                    child: AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      child: _framing
                          ? _frameBar(context)
                          : _searching
                          ? _searchField(context)
                          : _filters(context),
                    ),
                  ),
                  Expanded(
                    child: _list(
                      context,
                      padding: EdgeInsets.fromLTRB(24, 12, 24, widget.bottomInset + 12),
                      fold: true,
                      stamps: true,
                      topFadeColor: Color.lerp(surfaces.backdropTop, surfaces.backdropBottom, 0.2)!.withValues(
                        alpha: 1,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  /// While she's being moved in her ball: how, putting her back, and done.
  Widget _frameBar(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Padding(
      key: const ValueKey('frame'),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.companionOrbFrameHint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
            ),
          ),
          const SizedBox(width: 8),
          _Chip(
            label: l10n.companionOrbFrameReset,
            selected: false,
            onTap: _resetFrame,
          ),
          const SizedBox(width: 8),
          _Chip(label: l10n.companionOrbFrameDone, selected: true, onTap: _stopFraming),
        ],
      ),
    );
  }

  Widget _filters(BuildContext context) {
    final l10n = context.l10n;
    return HorizontalEdgeFade(
      child: ListView(
        key: const ValueKey('filters'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          for (final (filter, label) in [
            (CompanionLogFilter.all, l10n.companionLogFilterAll),
            (CompanionLogFilter.media, l10n.companionLogFilterMedia),
            (CompanionLogFilter.screen, l10n.companionLogFilterScreen),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _Chip(label: label, selected: _filter == filter, onTap: () => setState(() => _filter = filter)),
            ),
        ],
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    return Padding(
      key: const ValueKey('search'),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: surfaces.card.fill,
          shape: StadiumBorder(side: BorderSide(color: scheme.primary.withValues(alpha: 0.38), width: 0.8)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(AppIcons.search, size: 16, color: colors.textTertiary),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _search,
                autofocus: true,
                textInputAction: TextInputAction.search,
                style: theme.textTheme.bodyMedium,
                decoration: InputDecoration.collapsed(
                  hintText: context.l10n.companionLogSearch,
                  hintStyle: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

/// One row of the log: a line, or a run of narration folded into one.
class _Row {
  const _Row(this.entry, {this.steps, this.named = false, required this.first, this.stamp});

  final CompanionLogEntry entry;
  final List<CompanionLogEntry>? steps;
  final bool named;
  final bool first;

  /// When a long pause ended here: a time over it.
  final DateTime? stamp;
}

class _Hole extends CustomClipper<Path> {
  const _Hole(this.center, this.radius);

  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(_Hole oldClipper) => oldClipper.center != center || oldClipper.radius != radius;
}

/// Her ball in the full log: glass she shows through, lit from above, that
/// glows a little in the room's colour while she speaks.
class _Orb extends StatelessWidget {
  const _Orb({required this.speaking, this.framing = false});

  final bool speaking;

  /// Being moved in it: its rim lit, steady.
  final bool framing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: speaking ? 1 : 0),
      duration: AppMotion.of(context, AppMotion.standard),
      // Its glow repaints the ball alone, not the log around it.
      builder: (context, voice, _) => RepaintBoundary(
        child: CustomPaint(
          size: const Size.square(_orbSize),
          painter: _OrbPainter(
            voice: voice,
            rim: framing ? 1 : voice,
            glow: theme.colorScheme.primary,
            dark: theme.brightness == Brightness.dark,
          ),
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  const _OrbPainter({required this.voice, required this.rim, required this.glow, required this.dark});

  /// How far into speaking she is, 0–1.
  final double voice;

  /// How lit its rim is, 0–1: as she speaks, or all of it while she's moved.
  final double rim;
  final Color glow;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final ball = Rect.fromCircle(center: center, radius: radius);
    if (voice > 0) {
      // Outside the glass only: her own colours stay as they are.
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = glow.withValues(alpha: 0.5 * voice)
          ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 9),
      );
    }
    final light = dark ? const Color(0x80FFFFFF) : const Color(0xE6FFFFFF);
    final shade = dark ? const Color(0x14FFFFFF) : const Color(0x1F000000);
    canvas.drawCircle(
      center,
      radius - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 + rim
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(light, glow, rim)!, Color.lerp(shade, glow.withValues(alpha: 0.55), rim)!],
        ).createShader(ball),
    );
    // A sheen across the top of the glass.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 4),
      pi * 1.14,
      pi * 0.38,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: dark ? 0.2 : 0.42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
    );
  }

  @override
  bool shouldRepaint(_OrbPainter old) =>
      old.voice != voice || old.rim != rim || old.glow != glow || old.dark != dark;
}

/// The half drawer's grip: up opens it all the way, down puts it away.
class _Handle extends StatefulWidget {
  const _Handle({required this.label, required this.onUp, required this.onDown});

  final String label;
  final VoidCallback onUp;
  final VoidCallback onDown;

  @override
  State<_Handle> createState() => _HandleState();
}

class _HandleState extends State<_Handle> {
  double _travel = 0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onUp,
      onVerticalDragStart: (_) => _travel = 0,
      onVerticalDragUpdate: (details) => _travel += details.delta.dy,
      onVerticalDragEnd: (details) {
        final speed = details.primaryVelocity ?? 0;
        if (_travel < -24 || speed < -300) {
          widget.onUp();
        } else if (_travel > 24 || speed > 300) {
          widget.onDown();
        }
      },
      child: SizedBox(
        height: _handleHeight,
        child: Center(
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.34),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        scale: 0.95,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected ? scheme.primary.withValues(alpha: dark ? 0.22 : 0.14) : Colors.transparent,
            shape: StadiumBorder(
              side: BorderSide(
                color: selected ? scheme.primary.withValues(alpha: dark ? 0.42 : 0.30) : scheme.outlineVariant,
                width: 0.7,
              ),
            ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: selected ? scheme.primary : colors.textTertiary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

/// The time over a line that came after a long pause.
class _Stamp extends StatelessWidget {
  const _Stamp({required this.at, required this.first});

  final DateTime at;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final material = MaterialLocalizations.of(context);
    final now = DateTime.now();
    final time = material.formatTimeOfDay(TimeOfDay.fromDateTime(at));
    final today = at.year == now.year && at.month == now.month && at.day == now.day;
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 22, bottom: 2),
      child: Text(
        today ? time : '${material.formatShortMonthDay(at)} $time',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
      ),
    );
  }
}

/// A run of what she did, one line until opened. Images any of it brought
/// back stay in sight either way.
class _Steps extends StatelessWidget {
  const _Steps({required this.steps, required this.first, required this.open, required this.onToggle, this.richScope});

  final List<CompanionLogEntry> steps;
  final bool first;
  final bool open;
  final VoidCallback onToggle;
  final CompanionLogRichScope? richScope;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary);
    final last = steps.last;
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: Pressable(
              scale: 0.98,
              onTap: onToggle,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: surfaces.pill.fill,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: surfaces.pill.hairline, width: 0.5),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  child: Row(
                    children: [
                      Container(width: 10, height: 1.5, color: scheme.primary.withValues(alpha: 0.55)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          open ? l10n.companionLogSteps(steps.length) : last.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: last.code && !open ? AppType.monoSmall(color: colors.textTertiary) : style,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (!open) ...[Text(l10n.companionLogSteps(steps.length), style: style), const SizedBox(width: 4)],
                      AnimatedRotation(
                        turns: open ? 0.5 : 0.0,
                        duration: AppMotion.of(context, AppMotion.quick),
                        curve: AppMotion.collapseCurve,
                        child: Icon(AppIcons.expand, size: 14, color: colors.textTertiary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          ExpandReveal(
            open: open,
            child: Padding(
              padding: const EdgeInsets.only(left: 6, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final step in steps) _Narration(entry: step, first: false, images: false),
                ],
              ),
            ),
          ),
          for (final step in steps)
            if (step.tool case final tool?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _scoped(richScope, step, ToolImages(view: tool)),
              ),
        ],
      ),
    );
  }
}

class _Narration extends StatelessWidget {
  const _Narration({required this.entry, required this.first, this.images = true, this.richScope});

  final CompanionLogEntry entry;
  final bool first;
  final bool images;
  final CompanionLogRichScope? richScope;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final style = entry.code
        ? AppType.monoSmall(color: colors.textTertiary)
        : theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary);
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(width: 14, height: 1, color: colors.textTertiary.withValues(alpha: 0.5)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(entry.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
              ),
            ],
          ),
          if (images && entry.tool != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _scoped(richScope, entry, ToolImages(view: entry.tool!)),
            ),
        ],
      ),
    );
  }
}

class _LogLine extends StatelessWidget {
  const _LogLine({
    required this.entry,
    required this.name,
    required this.named,
    required this.first,
    this.bubbleCards = false,
    this.herTone = companionLogHerTone,
    this.youTone = companionLogYouTone,
    this.richScope,
    this.sessionId,
  });

  final CompanionLogEntry entry;
  final String name;
  final Color herTone;
  final Color youTone;
  final bool named;
  final bool first;
  final bool bubbleCards;
  final CompanionLogRichScope? richScope;
  final String? sessionId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final gap = first ? 0.0 : (named ? 18.0 : 8.0);
    switch (entry.speaker) {
      case CompanionLogSpeaker.narration:
        return _Narration(entry: entry, first: first, richScope: richScope);
      case CompanionLogSpeaker.files:
        final id = sessionId;
        return Padding(
          padding: EdgeInsets.only(top: first ? 0 : 10),
          child: id == null
              ? Row(
                  children: [
                    Icon(AppIcons.document, size: 14, color: colors.textTertiary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        entry.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                  ],
                )
              : ArtifactCard(sessionId: id, group: entry.files!),
        );
      case CompanionLogSpeaker.room:
        return Padding(
          padding: EdgeInsets.only(top: first ? 0 : 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.88),
              child: CompanionHiveCard(room: entry.text),
            ),
          ),
        );
      case CompanionLogSpeaker.her || CompanionLogSpeaker.you:
        break;
    }
    final her = entry.speaker == CompanionLogSpeaker.her;
    final who = her ? (entry.who ?? name) : l10n.companionLogYou;
    final tone = her ? (entry.tone ?? herTone) : (bubbleCards ? scheme.primary : youTone);
    final Widget words;
    if (entry.rich) {
      final body = MarkdownBody(text: entry.text, selectable: false, repairBareViews: true, replyTypography: true);
      words = _scoped(richScope, entry, body);
    } else {
      words = SelectableText(
        entry.text,
        style: theme.textTheme.bodyLarge?.copyWith(
          height: 1.58,
          color: her
              ? scheme.onSurface
              : (bubbleCards ? surfaces.onUserBubble : scheme.onSurface.withValues(alpha: 0.78)),
        ),
      );
    }

    final screenTag = entry.screen
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.readScreen, size: 12, color: colors.textTertiary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    [
                      l10n.companionLogScreenTag,
                      if (entry.at case final at?)
                        MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal())),
                    ].join(' · '),
                    style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                  ),
                ),
              ],
            ),
          )
        : null;

    if (bubbleCards) {
      final bubbleRadius = her
          ? const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomRight: Radius.circular(18),
              bottomLeft: Radius.circular(6),
            )
          : const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(6),
            );
      final bubble = DecoratedBox(
        decoration: BoxDecoration(
          color: her ? surfaces.card.fill : surfaces.userBubble,
          borderRadius: bubbleRadius,
          border: Border.all(
            color: her ? surfaces.card.hairline : scheme.primary.withValues(alpha: 0.22),
            width: 0.6,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [words, ?screenTag],
          ),
        ),
      );

      return Padding(
        padding: EdgeInsets.only(top: gap),
        child: Semantics(
          label: '$who：${entry.text}',
          excludeSemantics: !entry.rich,
          child: Column(
            crossAxisAlignment: her ? CrossAxisAlignment.start : CrossAxisAlignment.end,
            children: [
              if (named)
                Padding(
                  padding: EdgeInsets.only(bottom: 5, left: her ? 4 : 0, right: her ? 0 : 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (her) ...[
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          who,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: her
                                ? (theme.brightness == Brightness.dark ? tone : theme.colorScheme.onSurfaceVariant)
                                : colors.textTertiary,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * (her ? 0.88 : 0.80)),
                child: bubble,
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: gap),
      child: Semantics(
        label: '$who：${entry.text}',
        excludeSemantics: !entry.rich,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (named)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  who,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tone,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            words,
            ?screenTag,
          ],
        ),
      ),
    );
  }
}

/// The log rising over the room, and sinking away again.
class CompanionLogTransition extends StatelessWidget {
  const CompanionLogTransition({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.of(context, AppMotion.standard),
    switchInCurve: AppMotion.enter,
    switchOutCurve: AppMotion.exit,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.025), end: Offset.zero).animate(animation),
        child: child,
      ),
    ),
    child: child ?? const SizedBox.shrink(key: ValueKey('no-log')),
  );
}
