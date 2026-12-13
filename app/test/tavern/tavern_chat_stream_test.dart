import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/bots/bot_chat_kit.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/tavern/tavern_vn_view.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// The preview, a piece of the reply every 20 ms, counting the pieces.
class _Counted extends PreviewTavern {
  _Counted() : super(tick: const Duration(milliseconds: 20));

  int pieces = 0;

  @override
  Stream<TavernEvent> send(String chatId, String text) => super.send(chatId, text).map((event) {
    if (event is TavernTextDelta) pieces++;
    return event;
  });
}

class _History extends ListBase<TavernMessage> {
  final _messages = [
    for (var i = 0; i < 60; i++)
      TavernMessage(
        nodeId: 'history$i',
        role: TavernRole.character,
        speaker: 'Reader',
        text: 'Line $i',
        at: DateTime(0),
      ),
  ];
  var reads = 0;

  @override
  int get length => _messages.length;
  @override
  set length(int value) => throw UnsupportedError('fixed history');
  @override
  TavernMessage operator [](int index) {
    reads++;
    return _messages[index];
  }

  @override
  void operator []=(int index, TavernMessage value) => throw UnsupportedError('fixed history');
}

class _StreamingHistory extends PreviewTavern {
  final history = _History();
  final events = StreamController<TavernEvent>(sync: true);

  @override
  Future<List<TavernMessage>> path(String chatId, {int limit = 60, String? beforeNodeId}) async => history;

  @override
  Stream<TavernEvent> send(String chatId, String text) => events.stream;

  @override
  Stream<TavernEvent> impersonate(String chatId) => events.stream;
}

class _MvuSetting implements TavernScriptBridge, TavernHelperGenerationControl {
  final ready = Completer<void>();
  var settings = 0;
  var helperStops = 0;
  late String chat;

  @override
  Future<TavernScriptContext> openContext(TavernScriptContextSpec spec) async {
    chat = spec.chatId!;
    return const TavernScriptContext(id: 'mvu', engineEpoch: 'preview', instanceId: 'canvas');
  }

  @override
  Future<TavernMvuInitialization> setMvuEnabled(String contextId, bool enabled) async {
    expect([contextId, enabled], ['mvu', true]);
    settings++;
    await ready.future;
    return TavernMvuInitialization(chatId: chat, enabled: enabled);
  }

  @override
  Stream<TavernHelperGenerationControlState> watchHelperGenerations() => const Stream.empty();

  @override
  Future<int> stopNonSilentHelperGenerations() async => ++helperStops;

  @override
  void attachHost(TavernScriptHost? host) {}

  @override
  Future<void> closeContext(String contextId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MvuChat extends _Counted {
  final setting = _MvuSetting();
  final sent = <String>[];
  var stops = 0;

  @override
  TavernScriptBridge get scripts => setting;

  @override
  Future<Uint8List> exportCard(String characterId, {TavernCardFormat format = TavernCardFormat.png}) async =>
      Uint8List.fromList(utf8.encode('{"data":{"extensions":{"dshgo":{"mvu":{"enabled":true}}}}}'));

  @override
  Stream<TavernEvent> send(String chatId, String text) {
    sent.add(text);
    return super.send(chatId, text);
  }

  @override
  void stop(String chatId) {
    stops++;
    super.stop(chatId);
  }
}

Finder _composerAction(WidgetTester tester, {required bool stop}) {
  final l10n = tester.element(find.byType(TextField)).l10n;
  final label = stop ? l10n.chatStopGenerating : l10n.commonSend;
  return find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true && w.properties.label == label);
}

Future<void> _open(
  WidgetTester tester,
  PreviewTavern tavern, {
  Map<String, Object> prefs = const {},
  Size size = const Size(390, 844),
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final chat = (await tester.runAsync(() => tavern.createChat('sample-innkeeper')))!;
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [tavernProvider.overrideWith((ref) => tavern)],
      child: MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: TavernChatPage(chatId: chat),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Sends a line and lets the whole reply arrive, a frame for each piece;
/// returns how many times a message row was rebuilt meanwhile.
Future<int> _sendCountingRows(WidgetTester tester) async {
  var rows = 0;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    if (element.widget.runtimeType.toString() == '_MessageRow') rows++;
  };
  addTearDown(() => debugOnRebuildDirtyWidget = null);
  await tester.enterText(find.byType(TextField), '外面怎么了？');
  await tester.pump();
  await tester.tap(find.byIcon(AppIcons.send));
  for (var i = 0; i < 150; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
  debugOnRebuildDirtyWidget = null;
  return rows;
}

class _ReplySetting implements TavernScriptBridge {
  _ReplySetting(this.waitForContext);

  final bool waitForContext;
  final contextReady = Completer<void>();
  final gate = Completer<TavernMvuInitialization>();
  var opening = 0;
  var entered = 0;

  @override
  Future<TavernScriptContext> openContext(TavernScriptContextSpec spec) async {
    opening++;
    if (waitForContext) await contextReady.future;
    return TavernScriptContext(id: 'reply', engineEpoch: 'preview', instanceId: spec.instanceId, chatId: spec.chatId);
  }

  @override
  Future<TavernMvuInitialization> setMvuEnabled(String contextId, bool enabled) {
    entered++;
    return gate.future;
  }

  @override
  void attachHost(TavernScriptHost? host) {}

  @override
  Future<void> closeContext(String contextId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReplyHistory extends PreviewTavern {
  _ReplyHistory({this.usesMvu = true, bool waitForContext = false})
    : setting = _ReplySetting(waitForContext),
      super(tick: const Duration(milliseconds: 2));

  final bool usesMvu;
  final _ReplySetting setting;
  final calls = <(String, String)>[];
  late String chat;
  late String reply;
  var stops = 0;

  @override
  TavernScriptBridge get scripts => setting;

  @override
  Future<Uint8List> exportCard(String characterId, {TavernCardFormat format = TavernCardFormat.png}) async =>
      Uint8List.fromList(utf8.encode(usesMvu ? '{"data":{"description":"Uses MagVarUpdate"}}' : '{"data":{}}'));

  @override
  Future<String> createChat(String characterId, {int greeting = 0}) async {
    chat = await super.createChat(characterId, greeting: greeting);
    await super.send(chat, 'An earlier question').drain<void>();
    reply = (await path(chat)).last.nodeId;
    return chat;
  }

  @override
  Stream<TavernEvent> continueReply(String chatId, String nodeId) {
    calls.add(('continue', nodeId));
    return super.continueReply(chatId, nodeId);
  }

  @override
  Stream<TavernEvent> regenerate(String chatId, String nodeId) {
    calls.add(('regenerate', nodeId));
    return super.regenerate(chatId, nodeId);
  }

  @override
  void stop(String chatId) {
    stops++;
    super.stop(chatId);
  }
}

Finder _replyAction(WidgetTester tester, {required bool stop}) {
  final l10n = tester.element(find.byType(TextField)).l10n;
  final label = stop ? l10n.chatStopGenerating : l10n.commonSend;
  return find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true && w.properties.label == label);
}

void main() {
  for (final failSetting in [false, true]) {
    testWidgets('stopping an unsent turn restores the draft when MVU completes (failure: $failSetting)', (tester) async {
      final tavern = _MvuChat();
      await _open(tester, tavern);
      expect(tavern.setting.settings, 1);
      final input = find.byType(TextField);
      await tester.enterText(input, 'First question');
      await tester.pump();
      await tester.tap(_composerAction(tester, stop: false));
      await tester.pump();
      expect(tavern.sent, isEmpty);
      await tester.tap(_composerAction(tester, stop: true));
      await tester.pump();
      expect([tavern.stops, tavern.setting.helperStops], [1, 1]);
      expect(tester.widget<TextField>(input).controller!.text, 'First question');
      expect(_composerAction(tester, stop: false), findsOneWidget);

      if (failSetting) {
        tavern.setting.ready.completeError(StateError('Setting unavailable'));
      } else {
        tavern.setting.ready.complete();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tavern.sent, isEmpty);
      expect((await tavern.path(tavern.setting.chat)).where((m) => m.role == TavernRole.user), isEmpty);
    });
  }

  testWidgets('a second send may wait for the same setting; stopping an active turn keeps its partial', (tester) async {
    final tavern = _MvuChat();
    await _open(tester, tavern);
    expect(tavern.setting.settings, 1);
    final input = find.byType(TextField);
    await tester.enterText(input, 'Do not send this');
    await tester.pump();
    await tester.tap(_composerAction(tester, stop: false));
    await tester.pump();
    await tester.tap(_composerAction(tester, stop: true));
    await tester.pump();
    expect(tester.widget<TextField>(input).controller!.text, 'Do not send this');
    expect([tavern.stops, tavern.setting.helperStops], [1, 1]);

    await tester.enterText(input, 'Second question');
    await tester.pump();
    await tester.tap(_composerAction(tester, stop: false));
    await tester.pump();
    expect(tavern.sent, isEmpty);
    tavern.setting.ready.complete();
    await tester.pump();
    for (var i = 0; i < 10 && tavern.pieces < 2; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(tavern.sent, ['Second question']);
    expect(tavern.setting.settings, 1);
    expect(tavern.pieces, greaterThanOrEqualTo(2));
    await tester.tap(_composerAction(tester, stop: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect([tavern.stops, tavern.setting.helperStops], [2, 2]);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    final path = await tavern.path(tavern.setting.chat);
    expect(path.where((m) => m.role == TavernRole.user).map((m) => m.text), ['Second question']);
    expect(path.last.text, isNotEmpty);
    final partial = path.last.text;
    await tester.pump(const Duration(milliseconds: 150));
    expect((await tavern.path(tavern.setting.chat)).last.text, partial);
  });

  testWidgets('stopping with double Escape preserves newer text in the composer', (tester) async {
    final tavern = _MvuChat();
    await _open(tester, tavern);
    final input = find.byType(TextField);
    await tester.enterText(input, 'Pending question');
    await tester.pump();
    await tester.tap(_composerAction(tester, stop: false));
    await tester.pump();
    expect(_composerAction(tester, stop: true), findsOneWidget);

    await tester.enterText(input, 'An unsent new draft');
    await tester.pump();
    expect(_composerAction(tester, stop: true), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect([tavern.stops, tavern.setting.helperStops], [1, 1]);
    expect(tester.widget<TextField>(input).controller!.text, 'An unsent new draft');
    tavern.setting.ready.complete();
    await tester.pump();
    expect(tavern.sent, isEmpty);
  });

  testWidgets('a reply that grows past the top shades the header, though nothing was scrolled', (tester) async {
    // Short enough that the reply outgrows it, without a manual scroll.
    await _open(tester, _Counted(), size: const Size(390, 420));
    double shade() => tester.widget<BotChatHeader>(find.byType(BotChatHeader)).scrolledUnder!.value;
    expect(shade(), 0);

    await _sendCountingRows(tester);
    expect(find.textContaining('地下室'), findsOneWidget);
    expect(shade(), greaterThan(0));

    // Scrolled back to the oldest message, and pulled past it: still shaded.
    await tester.drag(find.byKey(const ValueKey('tavern-transcript')), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(shade(), 1);
  });

  testWidgets('finishing a composer draft leaves a long stored reply at the bottom', (tester) async {
    final tavern = _StreamingHistory();
    addTearDown(tavern.events.close);
    tavern.history._messages.last = TavernMessage(
      nodeId: 'history59',
      role: TavernRole.character,
      speaker: 'Reader',
      text: '窗外下着雨。' * 400,
      at: DateTime(0),
    );
    await _open(tester, tavern);
    final list = tester.widget<ListView>(find.byKey(const ValueKey('tavern-transcript')));
    expect(list.controller!.offset, 0);
    await tester.tap(find.byKey(const ValueKey('tavern-write-for-me')));
    await tester.pump();
    tavern.events.add(const TavernTextDelta('', '我推开门。'));
    await tester.pump();
    tavern.events.add(
      TavernTurnDone(
        TavernMessage(nodeId: '', role: TavernRole.user, speaker: 'You', text: '我推开门。', at: DateTime(0)),
      ),
    );
    // The composer takes focus on completion. Inspect the settled tray without
    // waiting for every animation on the focused page to stop.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byKey(const ValueKey('tavern-send-as')), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '我推开门。');
    expect(list.controller!.offset, 0);
  });

  for (final layout in ['bubble', 'novel']) {
    testWidgets('$layout holds the previous reply while streaming, after a drag and on completion', (tester) async {
      final tavern = _StreamingHistory();
      addTearDown(tavern.events.close);
      await _open(tester, tavern, prefs: {'tavern.layout': layout});
      await tester.enterText(find.byType(TextField), '继续');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      // The busy dot pulses throughout the turn, so settle only after it.
      Future<void> beat() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
      }

      final last = tavern.history.last;
      tavern.events.add(TavernTurnStarted(last));
      await beat();

      final list = find.byKey(const ValueKey('tavern-transcript'));
      final scroll = tester.widget<ListView>(list).controller!;
      double previousTop() => tester.getTopLeft(find.byKey(const ValueKey('tavern-swipe-history58'))).dy;
      final start = previousTop();
      const piece = '\n\n雨落在窗台上。';
      tavern.events.add(TavernTextDelta(last.nodeId, piece * 35));
      await beat();
      expect(scroll.offset, greaterThan(600));
      expect(previousTop(), closeTo(start, 1));

      await tester.timedDrag(list, const Offset(0, -120), const Duration(milliseconds: 600));
      await beat();
      final moved = previousTop();
      expect(moved, lessThan(start - 50));
      tavern.events.add(TavernTextDelta(last.nodeId, piece * 10));
      await beat();
      expect(previousTop(), closeTo(moved, 1));

      final saved = TavernMessage(
        nodeId: last.nodeId,
        role: last.role,
        speaker: last.speaker,
        text: last.text + piece * 45,
        at: last.at,
      );
      tavern.history._messages.last = saved;
      tavern.events.add(TavernTurnDone(saved));
      await tester.pumpAndSettle();
      expect(previousTop(), closeTo(moved, 1));
    });
  }

  testWidgets('a piece of the reply rebuilds the reply, not the messages above it', (tester) async {
    final tavern = _Counted();
    await _open(tester, tavern);
    final rows = await _sendCountingRows(tester);

    expect(find.textContaining('地下室'), findsOneWidget); // the whole reply arrived
    expect(tavern.pieces, greaterThan(10));
    // The rows rebuild when the turn starts, settles and ends, not once per
    // piece (two rows on screen, a rebuild each piece, would be twice the pieces).
    expect(rows, lessThan(tavern.pieces));
  });

  test('a stored middle reply keeps both sides and paginates every live snapshot independently', () {
    TavernMessage message(String id) =>
        TavernMessage(nodeId: id, role: TavernRole.character, speaker: id, text: 'raw $id', at: DateTime(0));
    final path = [message('before'), message('active'), message('after')];
    var reads = 0;
    final pages = tavernLivePages(
      path,
      streamNode: 'active',
      shown: (m) {
        reads++;
        return 'display ${m.nodeId}';
      },
    );
    final first = pages('[表情:平静]一句。');
    final second = pages('[表情:平静]一句。\n\n[表情:惊讶]两句。');
    expect(reads, 2);
    expect(second.map((p) => p.text), ['display before', '一句。', '两句。', 'display after']);
    expect(second.map((p) => p.marker), [null, '平静', '惊讶', null]);
    expect(second.map((p) => p.streaming), [false, true, true, false]);
    expect(first, hasLength(3));
    expect(second.first, same(first.first));
    expect(second.last, same(first.last));
    expect(first[1].text, '一句。');
    expect(pages('').map((p) => p.message.nodeId), ['before', 'after']);
  });

  testWidgets('visual novel reply beats keep the materialized history', (tester) async {
    final tavern = _StreamingHistory();
    addTearDown(tavern.events.close);
    await _open(tester, tavern, prefs: {'tavern.layout': 'visualNovel'});
    await tester.enterText(find.byType(TextField), '继续');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();
    tavern.events.add(const TavernTextDelta('draft', '第一段'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    List<TavernPage> pages() => tester.widget<TavernVisualNovelView>(find.byType(TavernVisualNovelView)).pages;
    final before = pages();
    expect(before, hasLength(61));
    expect(before.last.text, '第一段');
    tavern.history.reads = 0;
    tavern.events.add(const TavernTextDelta('draft', ' 第二段'));
    await tester.pump();
    final after = pages();
    expect(after.last.text, '第一段 第二段');
    expect(after.first, same(before.first));
    expect(before.last.text, '第一段');
    expect(tavern.history.reads, 0);
  });

  testWidgets('in 视觉小说 the page being written still follows the reply', (tester) async {
    final tavern = _Counted();
    await _open(tester, tavern, prefs: {'tavern.layout': 'visualNovel'});
    await tester.enterText(find.byType(TextField), '外面怎么了？');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    // Part way: the reply's first page is there, still being written.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(find.textContaining('这个问题', findRichText: true), findsWidgets);
    for (var i = 0; i < 150; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('地下室', findRichText: true), findsWidgets);
  });

  for (final action in ['continue', 'regenerate']) {
    for (final stop in [false, true]) {
      testWidgets('a history $action waits for pending MVU initialization (stop: $stop)', (tester) async {
        final tavern = _ReplyHistory();
        await _open(tester, tavern);
        expect(tavern.setting.entered, 1);
        final old = (await tavern.path(tavern.chat)).last;
        if (action == 'continue') {
          await tester.tap(find.byKey(const ValueKey('tavern-continue')));
        } else {
          await tester.enterText(find.byType(TextField), '/regen');
          await tester.pump();
          await tester.tap(_replyAction(tester, stop: false));
        }
        await tester.pump();
        expect(tavern.calls, isEmpty);
        if (stop) {
          await tester.tap(_replyAction(tester, stop: true));
          await tester.pump();
          expect(tavern.stops, 1);
          expect(find.byKey(const ValueKey('tavern-continue')), findsOneWidget);
        }
        tavern.setting.gate.complete(TavernMvuInitialization(chatId: tavern.chat, enabled: true));
        await tester.pump();
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 5));
        }
        final last = (await tavern.path(tavern.chat)).last;
        if (stop) {
          expect(tavern.calls, isEmpty);
          expect([last.nodeId, last.text], [old.nodeId, old.text]);
        } else {
          expect(tavern.calls, [(action, old.nodeId)]);
          if (action == 'continue') {
            expect(last.nodeId, old.nodeId);
            expect(last.text, startsWith(old.text));
            expect(last.text.length, greaterThan(old.text.length));
          } else {
            expect(last.nodeId, isNot(old.nodeId));
            expect(last.text, isNotEmpty);
          }
        }
      });
    }
  }

  testWidgets('a regular history action starts without an MVU card', (tester) async {
    final tavern = _ReplyHistory(usesMvu: false);
    await _open(tester, tavern);
    final button = find.byKey(const ValueKey('tavern-continue'));
    await tester.tap(button);
    expect(tavern.setting.entered, 0);
    expect(tavern.calls, [('continue', tavern.reply)]);
    await tester.pump();
    await tester.tap(_replyAction(tester, stop: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
    expect(tavern.stops, 1);
  });

  for (final action in ['continue', 'regenerate']) {
    testWidgets('a history $action waits even before the native MVU setting is called', (tester) async {
      final tavern = _ReplyHistory(waitForContext: true);
      await _open(tester, tavern);
      expect([tavern.setting.opening, tavern.setting.entered], [1, 0]);
      final old = (await tavern.path(tavern.chat)).last;
      expect(old.parentId, isNotNull);
      if (action == 'continue') {
        await tester.tap(find.byKey(const ValueKey('tavern-continue')));
      } else {
        await tester.enterText(find.byType(TextField), '/regen');
        await tester.pump();
        await tester.tap(_replyAction(tester, stop: false));
      }
      await tester.pump();
      expect(tavern.setting.entered, 0);
      expect(tavern.calls, isEmpty);

      tavern.setting.contextReady.complete();
      await tester.pump();
      expect(tavern.setting.entered, 1);
      expect(tavern.calls, isEmpty);
      tavern.setting.gate.complete(TavernMvuInitialization(chatId: tavern.chat, enabled: true));
      await tester.pump();
      expect(tavern.calls, [(action, old.nodeId)]);
      await tester.tap(_replyAction(tester, stop: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 5));
    });
  }

  testWidgets('a known MVU setting failure releases an uncancelled history action once', (tester) async {
    final tavern = _ReplyHistory();
    await _open(tester, tavern);
    await tester.tap(find.byKey(const ValueKey('tavern-continue')));
    await tester.pump();
    expect(tavern.calls, isEmpty);
    tavern.setting.gate.completeError(StateError('Setting unavailable'));
    await tester.pump();
    expect(tavern.calls, [('continue', tavern.reply)]);
    await tester.tap(_replyAction(tester, stop: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
  });

  testWidgets('stopping a queued continuation lets a new regeneration wait for the same setting', (tester) async {
    final tavern = _ReplyHistory(waitForContext: true);
    await _open(tester, tavern);
    final old = (await tavern.path(tavern.chat)).last;
    await tester.tap(find.byKey(const ValueKey('tavern-continue')));
    await tester.pump();
    await tester.tap(_replyAction(tester, stop: true));
    await tester.pump();
    expect([tavern.stops, tavern.setting.entered], [1, 0]);

    await tester.enterText(find.byType(TextField), '/regen');
    await tester.pump();
    await tester.tap(_replyAction(tester, stop: false));
    await tester.pump();
    expect(tavern.calls, isEmpty);
    tavern.setting.contextReady.complete();
    await tester.pump();
    expect([tavern.setting.opening, tavern.setting.entered], [1, 1]);
    expect(tavern.calls, isEmpty);
    tavern.setting.gate.complete(TavernMvuInitialization(chatId: tavern.chat, enabled: true));
    await tester.pump();
    expect(tavern.calls, [('regenerate', old.nodeId)]);
    await tester.tap(_replyAction(tester, stop: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
  });
}
