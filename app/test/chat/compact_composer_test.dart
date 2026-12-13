import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/fullscreen_draft.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/plus_panel.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

void _view(WidgetTester tester, Size size, double keyboard) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 16);
  tester.view.padding = FakeViewPadding(top: 24, bottom: keyboard > 0 ? 0 : 16);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
}

Future<TextEditingController> _open(
  WidgetTester tester, {
  required Size size,
  double keyboard = 0,
  double scale = 1,
}) async {
  _view(tester, size, keyboard);
  addTearDown(tester.view.reset);
  final harness = ChatHarness(
    session: 's1',
    states: {
      's1': ChatState(
        loading: false,
        items: [
          UserChatItem(seq: 1, time: DateTime(2026), text: 'Existing history', images: const [], files: const []),
        ],
      ),
    },
  );
  await tester.pumpWidget(
    testApp(
      MediaQuery.withClampedTextScaling(minScaleFactor: scale, maxScaleFactor: scale, child: const ChatScreen()),
      overrides: harness.overrides,
    ),
  );
  await pumpFrames(tester);
  return tester.widget<TextField>(find.byType(TextField)).controller!;
}

const _draft = 'first\nsecond\nthird\nfourth\nfifth\nsixth';

void main() {
  testWidgets('holding plus previews expansion in place; dragging away or cancellation keeps the draft', (
    tester,
  ) async {
    final input = await _open(tester, size: const Size(390, 844));
    await tester.enterText(find.byType(TextField), 'keep this');
    await pumpFrames(tester);
    final plus = find.byType(AttachButton);
    final bounds = tester.getRect(plus);
    expect(find.byIcon(AppIcons.fullscreen), findsNothing);
    for (final interrupted in [true, false]) {
      final hold = await tester.startGesture(bounds.center);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.descendant(of: plus, matching: find.byIcon(AppIcons.scrollToTop)), findsOneWidget);
      expect(find.byIcon(AppIcons.add), findsNothing);
      expect(find.byType(FullscreenDraft), findsNothing);
      expect(tester.getRect(plus), bounds);
      if (interrupted) {
        await hold.cancel();
      } else {
        await hold.moveBy(const Offset(70, 0));
        await tester.pump();
        expect(find.byIcon(AppIcons.add), findsOneWidget);
        await hold.up();
      }
      await pumpFrames(tester);
      expect(input.text, 'keep this');
      expect(find.byIcon(AppIcons.add), findsOneWidget);
      expect(find.byType(FullscreenDraft), findsNothing);
      expect(find.byType(PlusTile), findsNothing);
    }
    await tester.tap(plus);
    await pumpFrames(tester);
    expect(find.byType(PlusTile), findsWidgets);
    expect(find.byType(FullscreenDraft), findsNothing);
    expect(input.text, 'keep this');
  });

  testWidgets('release on plus expands a blank draft and Tab stays inside the editor', (tester) async {
    await _open(tester, size: const Size(844, 390));
    final hold = await tester.startGesture(tester.getCenter(find.byType(AttachButton)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(FullscreenDraft), findsNothing);
    await hold.up();
    await pumpFrames(tester);
    expect(find.byType(FullscreenDraft), findsOneWidget);
    expect(find.byType(PlusTile), findsNothing);
    final focus = tester.widget<TextField>(find.byType(TextField)).focusNode!;
    expect(focus.hasFocus, isTrue);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.nearestScope, same(focus.nearestScope));
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFrames(tester);
    expect(find.byType(FullscreenDraft), findsNothing);
  });

  testWidgets('offline plus keeps attachments disabled but can still expand a local draft', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness(connected: false);
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);
    final plus = find.byType(AttachButton);
    expect(tester.widget<AttachButton>(plus).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'offline');
    await pumpFrames(tester);
    await tester.longPress(plus);
    await pumpFrames(tester);
    expect(find.byType(FullscreenDraft), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'offline');
  });

  testWidgets('fullscreen reuses the focused field through composition, rotation and Done', (tester) async {
    final input = await _open(tester, size: const Size(390, 844), keyboard: 320);
    final field = find.byType(TextField);
    await tester.enterText(field, _draft);
    await pumpFrames(tester);
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    final focus = tester.widget<TextField>(field).focusNode!;
    const composing = TextEditingValue(
      text: '草稿拼音',
      selection: TextSelection.collapsed(offset: 4),
      composing: TextRange(start: 2, end: 4),
    );
    tester.testTextInput.updateEditingValue(composing);
    await tester.pump();
    final logStart = tester.testTextInput.log.length;
    await tester.longPress(find.byType(AttachButton));
    await pumpFrames(tester);
    expect(tester.widget<TextField>(field).expands, isTrue);
    expect(tester.getSize(field).height, greaterThan(360));
    expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(844 - 320));
    expect(input.value, composing);
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(FullscreenDraft), findsOneWidget);
    _view(tester, const Size(844, 390), 180);
    await pumpFrames(tester);
    expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(390 - 180));
    expect(tester.state<EditableTextState>(find.byType(EditableText)), same(editor));
    expect(input.value, composing);
    const edited = TextEditingValue(text: '草稿修改后', selection: TextSelection(baseOffset: 2, extentOffset: 4));
    tester.testTextInput.updateEditingValue(edited);
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(FullscreenDraft), matching: find.text(appL10n.commonDone)));
    await pumpFrames(tester);
    expect(tester.widget<TextField>(field).expands, isFalse);
    expect(tester.state<EditableTextState>(find.byType(EditableText)), same(editor));
    expect(focus.hasFocus, isTrue);
    expect(input.value, edited);
    final methods = tester.testTextInput.log.skip(logStart).map((call) => call.method);
    expect(methods, isNot(contains('TextInput.clearClient')));
    expect(methods, isNot(contains('TextInput.hide')));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('fullscreen blocks send shortcuts and platform back just folds the draft', (tester) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final harness = ChatHarness(
      session: 's1',
      settings: const AppSettings(loaded: true, apiKey: testKey, hardwareEnterSends: true),
    );
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);
    final field = find.byType(TextField);
    await tester.showKeyboard(field);
    await pumpFrames(tester);
    await tester.longPress(find.byType(AttachButton));
    await pumpFrames(tester);
    expect(find.byIcon(AppIcons.send), findsNothing);
    await tester.enterText(field, _draft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await pumpFrames(tester);
    expect(harness.controllers['s1']!.sent, isEmpty);
    expect(tester.widget<TextField>(field).textInputAction, TextInputAction.newline);
    final longDraft = List.filled(8, _draft).join('\n');
    await tester.enterText(field, longDraft);
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    expect(find.byType(FullscreenDraft), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, longDraft);
    final editor = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    final caret = editor.getLocalRectForCaret(TextPosition(offset: longDraft.length));
    expect(caret.bottom, lessThanOrEqualTo(editor.size.height + 1));
    expect(harness.controllers['s1']!.sent, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpFrames(tester);
    expect(harness.controllers['s1']!.sent, [longDraft]);
  });

  for (final (name, beforeSize, afterSize) in [
    ('height shrinks', const Size(390, 844), const Size(390, 450)),
    ('height grows', const Size(390, 450), const Size(390, 844)),
    ('width grows', const Size(390, 844), const Size(900, 844)),
    ('width shrinks', const Size(900, 844), const Size(390, 844)),
    ('same layout', const Size(390, 844), const Size(390, 800)),
  ]) {
    testWidgets('composer input survives window change: $name', (tester) async {
      final input = await _open(tester, size: beforeSize, keyboard: 120);
      await tester.enterText(find.byType(TextField), '未提交草稿');
      const value = TextEditingValue(
        text: '未提交草稿',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      tester.testTextInput.updateEditingValue(value);
      await tester.pump();
      final focus = tester.widget<TextField>(find.byType(TextField)).focusNode!;
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(input.value, value);
      final firstCall = tester.testTextInput.log.length;

      _view(tester, afterSize, 120);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(input.value, value);
        expect(focus.hasFocus, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue, reason: 'frame $frame');
        expect(tester.testTextInput.isVisible, isTrue, reason: 'frame $frame');
      }
      final methods = tester.testTextInput.log.skip(firstCall).map((call) => call.method);
      expect(methods, isNot(contains('TextInput.clearClient')));
      expect(methods, isNot(contains('TextInput.hide')));
      const continued = TextEditingValue(
        text: '未提交草稿继续',
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 5, end: 7),
      );
      tester.testTextInput.updateEditingValue(continued);
      await tester.pump();
      expect(input.value, continued);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('window changes do not focus an idle composer', (tester) async {
    final input = await _open(tester, size: const Size(390, 844));
    input.text = '保留的草稿';
    await tester.pump();
    final firstCall = tester.testTextInput.log.length;
    for (final size in [const Size(390, 450), const Size(900, 844), const Size(390, 844)]) {
      _view(tester, size, 0);
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(input.text, '保留的草稿');
    }
    final methods = tester.testTextInput.log.skip(firstCall).map((call) => call.method);
    expect(methods, isNot(contains('TextInput.show')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving the chat still disconnects the focused composer', (tester) async {
    await _open(tester, size: const Size(390, 844), keyboard: 120);
    await tester.enterText(find.byType(TextField), '未提交草稿');
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(editor.mounted, isFalse);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final (size, keyboard, scale) in [(const Size(844, 390), 180.0, 2.0), (const Size(390, 320), 180.0, 1.0)]) {
    testWidgets('a six-line draft stays reachable at $size with keyboard $keyboard and text $scale', (tester) async {
      final input = await _open(tester, size: size, keyboard: keyboard, scale: scale);
      await tester.enterText(find.byType(TextField), _draft);
      await pumpFrames(tester);
      final field = tester.getRect(find.byType(TextField));
      expect(field.top, greaterThanOrEqualTo(24));
      expect(field.bottom, lessThanOrEqualTo(size.height - keyboard));
      expect(tester.getSize(find.byType(ChatList)).height, greaterThan(32));
      expect(input.text, _draft);
      final editable = tester.state<EditableTextState>(find.byType(EditableText));
      expect(editable.renderEditable.offset.pixels, greaterThan(0), reason: 'The last line scrolls into the editor');
      input.selection = const TextSelection.collapsed(offset: 0);
      editable.bringIntoView(input.selection.extent);
      await pumpFrames(tester);
      final caret = editable.renderEditable.getLocalRectForCaret(input.selection.extent);
      // The test font's caret extends fractionally past the glyph box.
      expect(caret.top, greaterThanOrEqualTo(-1));
      expect(caret.bottom, lessThanOrEqualTo(editable.renderEditable.size.height + 1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('restoring height restores six-line growth without losing the draft', (tester) async {
    final input = await _open(tester, size: const Size(844, 390), keyboard: 180);
    await tester.enterText(find.byType(TextField), _draft);
    await pumpFrames(tester);
    final compact = tester.getSize(find.byType(Composer)).height;
    _view(tester, const Size(390, 844), 0);
    await pumpFrames(tester);
    expect(input.text, _draft);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(compact + 50));
    expect(tester.widget<TextField>(find.byType(TextField)).maxLines, 6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty single-line composer keeps the same compact and tall geometry', (tester) async {
    await _open(tester, size: const Size(390, 844));
    final tall = tester.getSize(find.byType(Composer)).height;
    _view(tester, const Size(844, 390), 180);
    await pumpFrames(tester);
    expect(tester.getSize(find.byType(Composer)).height, tall);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.15]) {
    testWidgets('an upright phone with a tall keyboard keeps six-line growth at text $scale', (tester) async {
      // Chinese keyboards with a candidate bar often take 400 dp or more.
      final input = await _open(tester, size: const Size(393, 852), keyboard: 420, scale: scale);
      await tester.enterText(find.byType(TextField), _draft);
      await pumpFrames(tester);
      expect(tester.widget<TextField>(find.byType(TextField)).maxLines, 6);
      expect(input.text, _draft);
      expect(tester.getSize(find.byType(ChatList)).height, greaterThan(100));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a smaller phone with a tall keyboard keeps six-line growth', (tester) async {
    final input = await _open(tester, size: const Size(360, 780), keyboard: 400);
    await tester.enterText(find.byType(TextField), _draft);
    await pumpFrames(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).maxLines, 6);
    expect(input.text, _draft);
    expect(tester.getSize(find.byType(ChatList)).height, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('very large text under a tall keyboard trades lines for a strip of chat', (tester) async {
    await _open(tester, size: const Size(393, 852), keyboard: 420, scale: 2);
    await tester.enterText(find.byType(TextField), _draft);
    await pumpFrames(tester);
    final lines = tester.widget<TextField>(find.byType(TextField)).maxLines!;
    expect(lines, inInclusiveRange(2, 5));
    expect(tester.getSize(find.byType(ChatList)).height, greaterThan(32));
    expect(tester.takeException(), isNull);
  });
}
