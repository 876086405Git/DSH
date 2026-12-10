import 'dart:async';

import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

class _Speech extends ReadAloudController {
  final toggled = <String>[];

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    toggled.add(messageId);
    playing(state.id == messageId ? null : messageId);
  }

  @override
  ReadAloudState build() => const ReadAloudState();

  void playing(String? id) {
    state = id == null
        ? const ReadAloudState()
        : ReadAloudState(id: id, phase: ReadAloudPhase.playing);
  }

  @override
  void stopWhere(bool Function(String id) reading) {
    final id = state.id;
    if (id != null && reading(id)) playing(null);
  }
}

class _Display extends PreviewTavern {
  _Display() : super(tick: Duration.zero);

  final gates = <Completer<void>>[];
  final called = <String?>[];
  bool hold = false;

  @override
  Future<TavernDisplayResult> displayText(
    String chatId, {
    String? nodeId,
    String? text,
    TavernRole? role,
    String? speaker,
    num? depth,
    bool reasoning = false,
  }) async {
    if (hold) {
      called.add(nodeId);
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
    }
    return super.displayText(
      chatId,
      nodeId: nodeId,
      text: text,
      role: role,
      speaker: speaker,
      depth: depth,
      reasoning: reasoning,
    );
  }
}

enum _Choice {
  stop('stopping the current tavern line skips its display pass'),
  finishBeforeTap('a displayed stop action does not restart a line that finished'),
  changeBeforeTap('a displayed stop action leaves a different playing line alone'),
  begin('starting an idle tavern line still requests its current display text'),
  dismiss('dismissing the tavern read-aloud menu keeps the current line playing'),
  samePending('stopping a line cancels its second start waiting for display text'),
  otherPending('stopping a line preserves a different start waiting for display text');

  const _Choice(this.description);
  final String description;
}

Finder get _action => find.byKey(const ValueKey('tavern-menu-readAloud'));

Future<void> _openMenu(WidgetTester tester, String text, {required bool stop}) async {
  final line = find.textContaining(text, findRichText: true).last;
  unawaited(Scrollable.ensureVisible(tester.element(line), alignment: 0.5));
  await tester.pumpAndSettle();
  await tester.longPress(line);
  await tester.pumpAndSettle();
  expect(
    find.descendant(of: _action, matching: find.byIcon(stop ? AppIcons.stop : AppIcons.readAloud)),
    findsOneWidget,
  );
}

Future<void> _select(WidgetTester tester) async {
  await tester.tap(_action);
  await tester.pumpAndSettle();
}

void main() {
  for (final choice in _Choice.values) {
    testWidgets(choice.description, (tester) async {
      SharedPreferences.setMockInitialValues({'tavern.layout': 'bubble'});
      final tavern = _Display();
      final twoStarts = choice == _Choice.samePending || choice == _Choice.otherPending;
      final chat = (await tester.runAsync(() async {
        final id = await tavern.createChat('sample-innkeeper');
        if (twoStarts) await tavern.send(id, '外面怎么了？').drain<void>();
        return id;
      }))!;
      final path = (await tester.runAsync(() => tavern.path(chat)))!;
      final message = path.first;
      final readId = 'tavern:${message.nodeId}';
      const otherId = 'tavern:a-different-physical-message';
      final container = ProviderContainer(overrides: [
        tavernProvider.overrideWith((ref) => tavern),
        readAloudProvider.overrideWith(_Speech.new),
      ]);
      final speech = container.read(readAloudProvider.notifier) as _Speech;
      if (!twoStarts && choice != _Choice.begin) speech.playing(readId);
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      try {
        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: TavernChatPage(chatId: chat),
          ),
        ));
        await tester.pumpAndSettle();
        if (twoStarts) {
          final same = choice == _Choice.samePending;
          final second = same ? message : path.last;
          final secondId = 'tavern:${second.nodeId}';
          expect(message.nodeId, isNot(path.last.nodeId));

          await _openMenu(tester, '冷雨', stop: false);
          tavern.hold = true;
          await _select(tester);
          expect(tavern.called, [message.nodeId]);
          await _openMenu(tester, same ? '冷雨' : '地下室', stop: false);
          tavern.gates.first.complete();
          await tester.pumpAndSettle();
          expect(speech.toggled, [readId]);
          expect(container.read(readAloudProvider).id, readId);

          // The sheet still offers Start because it was opened before A began playing.
          await _select(tester);
          expect(tavern.called, [message.nodeId, second.nodeId]);
          await _openMenu(tester, '冷雨', stop: true);
          await _select(tester);
          expect(tavern.called, [message.nodeId, second.nodeId]);
          expect(container.read(readAloudProvider).id, isNull);

          tavern.gates.last.complete();
          await tester.pumpAndSettle();
          expect(speech.toggled, same ? [readId] : [readId, secondId]);
          expect(container.read(readAloudProvider).id, same ? isNull : secondId);
          return;
        }

        await _openMenu(tester, '冷雨', stop: choice != _Choice.begin);
        if (choice == _Choice.finishBeforeTap) speech.playing(null);
        if (choice == _Choice.changeBeforeTap) speech.playing(otherId);
        await tester.pump();
        tavern.hold = true;
        if (choice == _Choice.dismiss) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(_action);
        }
        await tester.pumpAndSettle();
        expect(tavern.gates.every((gate) => !gate.isCompleted), isTrue);
        expect(tavern.called, choice == _Choice.begin ? [message.nodeId] : isEmpty);
        final expected = switch (choice) {
          _Choice.changeBeforeTap => otherId,
          _Choice.dismiss => readId,
          _ => null,
        };
        expect(container.read(readAloudProvider).id, expected);
      } finally {
        // Dispose before settling the first-read control: it checks the display
        // boundary without contacting a speech backend.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        for (final gate in tavern.gates) {
          if (!gate.isCompleted) gate.complete();
        }
        await tester.pump();
        container.dispose();
      }
    });
  }
}
