import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('global regex helpers report which writes have committed', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-regex-writes-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final page = File('${dir.path}/canvas.html')
      ..writeAsStringSync(
        tavernCanvasDocument(
          text: const Color(0xff112233),
          accent: const Color(0xff445566),
          muted: const Color(0xff778899),
          quote: const Color(0xffaa5500),
          emphasis: const Color(0xff556677),
          userTint: const Color(0x22445566),
          fontSize: 15,
          lineHeight: 1.6,
          nonce: 'n0nce',
        ),
      );
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_regex_partial_write_test.mjs'],
      environment: {'DSH_REGEX_WRITE_PAGE': page.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
