import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('canvas character edits keep the card version that the updater read', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-character-updates-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final page = tavernCanvasDocument(
      text: const Color(0xff112233),
      accent: const Color(0xff445566),
      muted: const Color(0xff778899),
      quote: const Color(0xffaa5500),
      emphasis: const Color(0xff556677),
      userTint: const Color(0x22445566),
      fontSize: 15,
      lineHeight: 1.6,
      nonce: 'n0nce',
      card: const {'name': 'Innkeeper', 'description': 'Original'},
      characterId: 'keeper',
    );
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(page);
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_character_update_test.mjs'],
      environment: {'DSH_CHARACTER_UPDATE_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
