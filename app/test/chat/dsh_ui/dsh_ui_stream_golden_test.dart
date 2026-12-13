// A dsh-ui card while it is still being written: the finished parts already
// in the card, the part in progress as a breathing placeholder below them.
// Look at each image after regenerating (`--update-goldens`).

import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

final _report = jsonEncode({
  'type': 'stack',
  'title': '本周运营',
  'children': [
    {
      'type': 'row',
      'children': [
        {'type': 'metric', 'label': '活跃用户', 'value': '12,480', 'trend': 'up', 'caption': '较上周 +8%'},
        {'type': 'metric', 'label': '留存', 'value': '41%', 'tone': 'good'},
      ],
    },
    {
      'type': 'chart',
      'kind': 'line',
      'categories': ['一', '二', '三', '四', '五', '六', '日'],
      'series': [
        {
          'name': '本周',
          'values': [32, 41, 38, 52, 49, 66, 58],
        },
      ],
    },
  ],
});

final _calc = jsonEncode({
  'v': 2,
  'type': 'stack',
  'title': '房贷计算',
  'data': {'loan': 100, 'years': 30, 'rate': 3.1},
  'calc': {'r': 'rate/1200', 'n': 'years*12', 'pay': 'loan*10000*r*(1+r)^n/((1+r)^n-1)'},
  'children': [
    {
      'type': 'metric',
      'label': '月供',
      'value': {'=': 'pay', 'prefix': '¥', 'digits': 0},
    },
    {'type': 'slider', 'label': '贷款', 'bind': 'loan', 'min': 10, 'max': 300, 'step': 10, 'unit': '万'},
    {'type': 'stepper', 'label': '年限', 'bind': 'years', 'min': 5, 'max': 30, 'step': 5, 'unit': '年'},
  ],
});

/// [source] cut just before [before]: what is on screen while that part is
/// still being written.
Widget streaming(String source, String before) => DshUiScope(
  sessionId: 's1',
  messageId: 'a1',
  state: DshUiState.running,
  child: DshUiBlock(source: source.substring(0, source.indexOf(before) + 24), streaming: true, closed: false),
);

void main() {
  setUpAll(loadTestFonts);

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';
    testWidgets('dsh-ui streaming ($suffix)', (tester) async {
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
                  children: [
                    streaming(_report, '{"type":"chart"'),
                    const SizedBox(height: 24),
                    streaming(_calc, '{"type":"stepper"'),
                  ],
                ),
              ),
            ),
          ),
          brightness: brightness,
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/dsh_ui_stream_$suffix.png'));
    });
  }
}
