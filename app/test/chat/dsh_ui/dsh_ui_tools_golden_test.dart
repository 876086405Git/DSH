// A pomodoro timer a third of the way through, a countdown and a checklist
// with two lines ticked, in light and dark. Look at each image after
// regenerating (`--update-goldens`).

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_checklist.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_timer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

final _focus = jsonEncode({
  'v': 2,
  'type': 'stack',
  'title': '专注一下',
  'children': [
    {'type': 'timer', 'label': '番茄钟', 'minutes': 25},
    {'type': 'countdown', 'label': '考研初试', 'until': '2026-12-26T08:30:00+08:00'},
  ],
});

final _trip = jsonEncode({
  'v': 2,
  'type': 'stack',
  'title': '出门前',
  'children': [
    {
      'type': 'checklist',
      'label': '随身',
      'items': [
        '钥匙',
        {'label': '充电宝', 'detail': '昨晚充满了', 'done': true},
        '身份证',
        {'label': '雨伞', 'detail': '下午有阵雨'},
        '耳机',
      ],
    },
  ],
});

Widget scoped(String source) => DshUiScope(
  sessionId: 's1',
  messageId: 'a${source.hashCode}',
  state: DshUiState.live,
  child: DshUiBlock(source: source),
);

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    resetDshUiTimers();
    resetDshUiChecklists();
  });

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';
    testWidgets('dsh-ui tools ($suffix)', (tester) async {
      var now = DateTime.utc(2026, 12, 11, 12, 0, 0);
      await withClock(Clock(() => now), () async {
        usePhoneView(tester);
        tester.view.physicalSize = const Size(780, 1500 * 2);
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: AppBackdrop(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 56, 16, 40),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [scoped(_focus), const SizedBox(height: 24), scoped(_trip)],
                  ),
                ),
              ),
            ),
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.text('开始'));
        now = now.add(const Duration(minutes: 8, seconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.text('暂停'));
        await tester.tap(find.text('钥匙'));
        await pumpFrames(tester, 30);
        await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/dsh_ui_tools_$suffix.png'));
      });
    });
  }
}
