import 'dart:io';
import 'dart:ui';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('preset observers see the resource state that produced the event', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-preset-events-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const color = Color(0xff112233);
    final html = tavernCanvasDocument(
      text: color,
      accent: color,
      muted: color,
      quote: color,
      emphasis: color,
      userTint: color,
      fontSize: 15,
      lineHeight: 1.6,
      nonce: 'n0nce',
      card: const {'name': 'Initial'},
    );
    final page = File('${dir.path}/canvas.html')..writeAsStringSync(html);
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_preset_observers_test.mjs'],
      environment: {'DSH_CANVAS_PAGE': page.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
