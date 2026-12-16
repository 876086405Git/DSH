// Voice input in the composer: touch shortcuts, draft editing, dictation with
// the system recognizer (preferred: partials stream into the draft), the
// engine's recognizer as the fallback when the phone has none (record, then
// transcribe), cancel, the permission flow, and goldens. Regenerate with
// `flutter test --update-goldens test/chat/composer_voice_test.dart`.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/mention/mention_text_controller.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/chat/voice/voice_widgets.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_fakes.dart';
import 'support/harness.dart';

class _PendingPermission extends FakeVoiceBridge {
  final result = Completer<VoicePermission>();

  @override
  Future<VoicePermission> requestPermission() {
    calls.add('permission');
    return result.future;
  }
}

class _Rig {
  _Rig({FakeVoiceBridge? bridge, this.client, this.modelReady = false}) : bridge = bridge ?? FakeVoiceBridge();

  final FakeVoiceBridge bridge;
  final DshClient? client;

  /// The on-device voice model is downloaded (voice settings).
  final bool modelReady;
  final input = MentionTextController();
  late final voice = VoiceInputController(
    input: input,
    bridge: bridge,
    client: () => client,
    modelReady: () => modelReady,
    observeLifecycle: false,
  );
  var sent = 0;

  Future<void> pump(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    bool running = false,
    bool busy = false,
    bool withFooter = false,
  }) async {
    usePhoneView(tester);
    addTearDown(voice.dispose);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Composer(
                  controller: input,
                  connected: true,
                  running: running,
                  busy: busy,
                  footer: withFooter ? const Text('Model') : null,
                  onSend: () => sent++,
                  onStop: () {},
                  leading: AttachButton(onPressed: () {}),
                  voice: voice,
                ),
              ),
            ],
          ),
        ),
        brightness: brightness,
      ),
    );
    await tester.pump();
    await tester.pump();
  }
}

Finder get _mic => find.byIcon(AppIcons.voice);
Finder get _stop => find.byIcon(AppIcons.stopGenerating);
Finder get _cancel => find.byIcon(AppIcons.close);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('hold to dictate, release to stop even after partial text, never auto-send', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final touch = await tester.startGesture(tester.getCenter(find.byType(TextField)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(rig.bridge.calls, ['permission', 'recognizer']);
    rig.bridge.emit(const VoicePartial('先看'));
    await _settle(tester);
    expect(rig.input.text, '先看');
    expect(rig.voice.phase, VoicePhase.listening);
    await touch.up();
    await _settle(tester);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(rig.bridge.calls, ['permission', 'recognizer', 'stop']);
    expect(rig.voice.phase, VoicePhase.transcribing);
    rig.bridge.emit(const VoiceFinal('先看一下'));
    await _settle(tester);
    expect(rig.input.text, '先看一下');
    expect(rig.voice.phase, VoicePhase.idle);
    expect(rig.sent, 0);
  });

  testWidgets('a tap still edits and an empty focused field supports hold to talk', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final field = find.byType(TextField);
    await tester.tap(field);
    await _settle(tester);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(rig.bridge.calls, isEmpty);
    await tester.longPress(field);
    await tester.pump();
    expect(rig.bridge.calls, ['permission', 'recognizer', 'stop']);
    expect(rig.voice.phase, VoicePhase.transcribing);
    rig.bridge.emit(const VoiceEnd());
    await _settle(tester);
  });

  testWidgets('releasing while permission is pending cannot start the mic later', (tester) async {
    final bridge = _PendingPermission();
    final rig = _Rig(bridge: bridge);
    await rig.pump(tester);
    await tester.longPress(find.byType(TextField));
    bridge.result.complete(VoicePermission.granted);
    await _settle(tester);
    expect(bridge.calls, ['permission', 'cancel']);
    expect(rig.voice.phase, VoicePhase.idle);
    expect(rig.sent, 0);
  });

  testWidgets('an interrupted hold discards provisional words', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final touch = await tester.startGesture(tester.getCenter(find.byType(TextField)));
    await tester.pump(const Duration(milliseconds: 600));
    rig.bridge.emit(const VoicePartial('不要保留'));
    await _settle(tester);
    await touch.cancel();
    await _settle(tester);
    expect(rig.bridge.calls.last, 'cancel');
    expect(rig.input.text, isEmpty);
    expect(rig.voice.phase, VoicePhase.idle);
  });

  testWidgets('a system error after release never starts a fallback recording', (tester) async {
    final carrier = FakeRpcCarrier({'speech/catalog': (_) => readySpeechCatalog()});
    final rig = _Rig(client: DshClient.withCarrier(carrier));
    await rig.pump(tester);
    await tester.longPress(find.byType(TextField));
    rig.bridge.emit(const VoiceError(5));
    await _settle(tester);
    expect(rig.bridge.calls, ['permission', 'recognizer', 'stop']);
    expect(rig.voice.phase, VoicePhase.idle);
  });

  testWidgets('holding draft text selects it instead of starting voice', (tester) async {
    final rig = _Rig();
    rig.input.text = 'select this';
    await rig.pump(tester);
    final field = tester.getRect(find.byType(TextField));
    await tester.longPressAt(field.centerLeft + const Offset(12, 0));
    await tester.pump();
    expect(rig.bridge.calls, isEmpty);
    expect(rig.input.selection.isCollapsed, isFalse);
  });

  testWidgets('a drag cancels the shortcut', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final touch = await tester.startGesture(tester.getCenter(find.byType(TextField)));
    await touch.moveBy(const Offset(0, -60));
    await tester.pump(const Duration(milliseconds: 600));
    await touch.up();
    expect(rig.bridge.calls, isEmpty);
  });

  for (final state in ['running', 'busy']) {
    testWidgets('no hold shortcut when the composer is $state', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, running: state == 'running', busy: state == 'busy');
      await tester.longPress(find.byType(TextField));
      expect(rig.bridge.calls, isEmpty);
    });
  }

  testWidgets('holding the mic talks until release, as the field does', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final touch = await tester.startGesture(tester.getCenter(_mic));
    await tester.pump(const Duration(milliseconds: 600));
    expect(rig.bridge.calls, ['permission', 'recognizer']);
    rig.bridge.emit(const VoicePartial('先看'));
    await _settle(tester);
    expect(rig.voice.phase, VoicePhase.listening);
    await touch.up();
    await _settle(tester);
    expect(rig.bridge.calls, ['permission', 'recognizer', 'stop']);
    rig.bridge.emit(const VoiceFinal('先看一下'));
    await _settle(tester);
    expect(rig.input.text, '先看一下');
    expect(rig.sent, 0);
  });

  testWidgets('the mic and send share one key; dictation inserts at the caret', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    expect(_mic, findsOneWidget);
    expect(find.bySemanticsLabel('语音输入'), findsOneWidget);
    rig.input.value = const TextEditingValue(text: '今天见', selection: TextSelection.collapsed(offset: 2));
    await _settle(tester);
    expect(_mic, findsNothing);
    expect(find.byIcon(AppIcons.send), findsOneWidget);
    unawaited(rig.voice.start());
    await _settle(tester);
    rig.bridge.emit(const VoiceFinal('下午'));
    await _settle(tester);
    expect(rig.input.text, '今天下午见');
    expect(rig.input.selection, const TextSelection.collapsed(offset: 4));
    expect(rig.sent, 0);
    await tester.tap(find.byIcon(AppIcons.send));
    expect(rig.sent, 1);
  });

  testWidgets('cancel in the expanding composer restores the draft and selection', (tester) async {
    final rig = _Rig();
    const draft = TextEditingValue(text: '一二三', selection: TextSelection.collapsed(offset: 1));
    rig.input.value = draft;
    await rig.pump(tester, withFooter: true);
    unawaited(rig.voice.start());
    await _settle(tester);
    rig.bridge.emit(const VoicePartial('加'));
    await tester.pump();
    expect(rig.input.text, '一加二三');
    await tester.tap(_cancel);
    await _settle(tester);
    expect(rig.input.value, draft);
    expect(rig.sent, 0);
  });

  testWidgets('dictating a chip label keeps the words; cancel restores the chip and selection', (tester) async {
    final rig = _Rig();
    const draft = TextEditingValue(text: '@README.md tail', selection: TextSelection(baseOffset: 10, extentOffset: 0));
    rig.input.value = draft;
    await rig.pump(tester);
    await rig.voice.start();
    rig.bridge.emit(const VoicePartial('README.md'));
    await tester.pump();
    expect(rig.input.text, 'README.md tail');
    expect(rig.input.tokens, isEmpty);
    expect(rig.input.provisional, const TextRange(start: 0, end: 9));

    await rig.voice.cancel();
    expect(rig.input.value, draft);
    expect(rig.input.tokens.single.label, 'README.md');
    expect(rig.input.provisional, TextRange.empty);

    // The same text delta from a forward delete must still remove the whole chip.
    rig.input.selection = const TextSelection.collapsed(offset: 0);
    rig.input.value = const TextEditingValue(text: 'README.md tail', selection: TextSelection.collapsed(offset: 0));
    expect(rig.input.text, ' tail');
  });

  testWidgets('a final transcript replaces the selected chip without reparsing its neighbours', (tester) async {
    final rig = _Rig();
    rig.input.text = '@README.md ';
    rig.input.insertMention('@LICENSE', start: 11, end: 11);
    rig.input.selection = const TextSelection(baseOffset: 0, extentOffset: 10);
    await rig.pump(tester);
    await rig.voice.start();
    rig.bridge.emit(const VoiceFinal('README.md'));
    await _settle(tester);
    expect(rig.input.text, 'README.md @LICENSE ');
    expect(rig.input.selection, const TextSelection.collapsed(offset: 9));
    final token = rig.input.tokens.single;
    expect((token.start, token.end, token.label), (10, 18, 'LICENSE'));
  });

  testWidgets('no recognizer and no engine: no mic', (tester) async {
    final rig = _Rig(bridge: FakeVoiceBridge(caps: VoiceCapabilities.none));
    await rig.pump(tester);
    expect(_mic, findsNothing);
    expect(find.byIcon(AppIcons.send), findsOneWidget);
    await tester.longPress(find.byType(TextField));
    expect(rig.bridge.calls, isEmpty);
  });

  testWidgets('the recorder alone needs the engine recognizer', (tester) async {
    final bridge = FakeVoiceBridge(caps: const VoiceCapabilities(recognizer: false, recorder: true));
    // Bundle off: `speech/*` is not served.
    final rig = _Rig(bridge: bridge, client: DshClient.withCarrier(FakeRpcCarrier({})));
    await rig.pump(tester);
    expect(_mic, findsNothing);
  });

  testWidgets('system recognizer: partials stream in, the final stays', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    expect(rig.bridge.calls, ['permission', 'recognizer']);
    expect(rig.voice.phase, VoicePhase.listening);
    expect(_cancel, findsOneWidget);
    expect(_stop, findsOneWidget);
    expect(find.byType(VoiceWaveform), findsOneWidget);
    expect(find.text('正在聆听…'), findsOneWidget);
    expect(find.byIcon(AppIcons.add), findsNothing);

    rig.bridge.emit(const VoiceLevel(0.8));
    rig.bridge.emit(const VoicePartial('帮我看看'));
    await tester.pump();
    expect(rig.input.text, '帮我看看');
    expect(rig.input.provisional, const TextRange(start: 0, end: 4));

    rig.bridge.emit(const VoicePartial('帮我看看日志'));
    rig.bridge.emit(const VoiceFinal('帮我看看日志'));
    await _settle(tester);
    expect(rig.input.text, '帮我看看日志');
    expect(rig.input.provisional, TextRange.empty);
    expect(rig.voice.phase, VoicePhase.idle);
    expect(find.byIcon(AppIcons.add), findsOneWidget);
    expect(find.byIcon(AppIcons.send), findsOneWidget);
    expect(rig.sent, 0);
  });

  testWidgets('stop waits for the final text', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    rig.bridge.emit(const VoicePartial('明天'));
    await tester.pump();
    await tester.tap(_stop);
    await tester.pump();
    expect(rig.bridge.calls.last, 'stop');
    expect(rig.voice.phase, VoicePhase.transcribing);
    expect(find.text('明天'), findsOneWidget);
    rig.bridge.emit(const VoiceFinal('明天下午三点'));
    rig.bridge.emit(const VoiceEnd());
    await _settle(tester);
    expect(rig.input.text, '明天下午三点');
    expect(rig.voice.phase, VoicePhase.idle);
  });

  testWidgets('✕ puts the draft back', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    rig.bridge.emit(const VoicePartial('算了'));
    await tester.pump();
    await tester.tap(_cancel);
    await _settle(tester);
    expect(rig.input.text, '');
    expect(rig.bridge.calls.last, 'cancel');
    expect(_mic, findsOneWidget);
  });

  testWidgets('nothing heard: a short note, the draft unchanged', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    rig.bridge.emit(const VoiceError(7));
    await _settle(tester);
    expect(find.text('没有听清，再说一次'), findsOneWidget);
    expect(rig.input.text, '');
    expect(rig.voice.phase, VoicePhase.idle);
  });

  testWidgets('permission: denied explains, blocked offers Settings', (tester) async {
    final rig = _Rig(bridge: FakeVoiceBridge(permission: VoicePermission.denied));
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    expect(find.text('需要麦克风权限才能语音输入'), findsOneWidget);
    expect(rig.bridge.calls, ['permission']);
    expect(rig.voice.phase, VoicePhase.idle);

    rig.bridge.permission = VoicePermission.blocked;
    ScaffoldMessenger.of(tester.element(find.byType(Composer))).removeCurrentSnackBar();
    await _settle(tester);
    await tester.tap(_mic);
    await _settle(tester);
    expect(find.text('麦克风权限已关闭'), findsOneWidget);
    await tester.tap(find.text('去设置'));
    await tester.pump();
    expect(rig.bridge.calls.last, 'settings');
  });

  testWidgets('both available: a downloaded voice model wins over the phone service', (tester) async {
    final carrier = FakeRpcCarrier({'speech/catalog': (_) => readySpeechCatalog()});
    final rig = _Rig(client: DshClient.withCarrier(carrier), modelReady: true);
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    // Phone services on Chinese ROMs report themselves available and then fail.
    expect(rig.bridge.calls, ['permission', 'recorder:119']);
    expect(rig.voice.engine, VoiceEngine.engine);
    await tester.tap(_cancel);
    await _settle(tester);
  });

  testWidgets('model not downloaded: the system recognizer wins (live text)', (tester) async {
    final carrier = FakeRpcCarrier({'speech/catalog': (_) => readySpeechCatalog()});
    final rig = _Rig(client: DshClient.withCarrier(carrier));
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    expect(rig.bridge.calls, ['permission', 'recognizer']);
    expect(rig.voice.engine, VoiceEngine.system);
    // With a recognizer on the phone and no model of its own the engine is not even asked.
    expect(carrier.calls, isEmpty);
    await tester.tap(_cancel);
    await _settle(tester);
  });

  testWidgets('no system recognizer: the engine records, then transcribes', (tester) async {
    final carrier = FakeRpcCarrier({
      'speech/catalog': (_) => readySpeechCatalog(),
      'speech/transcribe': (_) => {'text': '把测试再跑一遍', 'audioSeconds': 1.0, 'inferenceSeconds': 0.3},
    });
    // A ROM without Google: no recognition service.
    final bridge = FakeVoiceBridge(caps: const VoiceCapabilities(recognizer: false, recorder: true))
      ..recording = silentWav(1);
    final rig = _Rig(bridge: bridge, client: DshClient.withCarrier(carrier));
    await rig.pump(tester);
    expect(_mic, findsOneWidget);
    await tester.tap(_mic);
    await _settle(tester);
    expect(bridge.calls, ['permission', 'recorder:119']);
    expect(rig.voice.engine, VoiceEngine.engine);
    bridge.emit(const VoiceLevel(0.5));
    await tester.pump();
    await tester.tap(_stop);
    await tester.pump();
    await _settle(tester);
    expect(rig.input.text, '把测试再跑一遍');
    final request = carrier.argsOf('speech/transcribe').single['request'] as Map;
    expect(request['providerId'], 'sensevoice-local');
    expect(request['language'], 'auto');
    expect(base64Decode(request['audioBase64'] as String), silentWav(1));
  });

  testWidgets('engine recognizer: a too-short recording is not sent', (tester) async {
    final carrier = FakeRpcCarrier({'speech/catalog': (_) => readySpeechCatalog(phase: 'ready')});
    final bridge = FakeVoiceBridge(caps: const VoiceCapabilities(recognizer: false, recorder: true))
      ..recording = silentWav(0.1);
    final rig = _Rig(bridge: bridge, client: DshClient.withCarrier(carrier));
    await rig.pump(tester);
    await tester.tap(_mic);
    await _settle(tester);
    await tester.tap(_stop);
    await _settle(tester);
    expect(carrier.argsOf('speech/transcribe'), isEmpty);
    expect(find.text('没有听清，再说一次'), findsOneWidget);
  });

  testWidgets('Latin words get a space at the seam, CJK does not', (tester) async {
    final bridge = FakeVoiceBridge();
    final input = MentionTextController(text: 'run');
    final voice = VoiceInputController(input: input, bridge: bridge, client: () => null, observeLifecycle: false);
    addTearDown(voice.dispose);
    input.selection = const TextSelection.collapsed(offset: 3);
    await voice.start();
    bridge.emit(const VoiceFinal('the tests'));
    await tester.pump();
    expect(input.text, 'run the tests');

    input.value = const TextEditingValue(text: '跑一下', selection: TextSelection.collapsed(offset: 3));
    await voice.start();
    bridge.emit(const VoiceFinal('测试'));
    await tester.pump();
    expect(input.text, '跑一下测试');
  });

  for (final brightness in Brightness.values) {
    testWidgets('golden: mic, then dictating (${brightness.name})', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, brightness: brightness);
      await expectLater(find.byType(Composer), matchesGoldenFile('goldens/composer_voice_idle_${brightness.name}.png'));
      await tester.tap(_mic);
      await _settle(tester);
      for (final level in [0.2, 0.7, 1.0, 0.5, 0.3]) {
        rig.bridge.emit(VoiceLevel(level));
        await tester.pump(const Duration(milliseconds: 60));
      }
      rig.bridge.emit(const VoicePartial('帮我看看昨天的构建日志'));
      await _settle(tester);
      await expectLater(
        find.byType(Composer),
        matchesGoldenFile('goldens/composer_voice_listening_${brightness.name}.png'),
      );
    });
  }
}
