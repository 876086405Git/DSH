import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_script_wire.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _canvas({required bool mvu}) => tavernCanvasDocument(
  text: const Color(0xff112233),
  accent: const Color(0xff445566),
  muted: const Color(0xff778899),
  quote: const Color(0xffaa5500),
  emphasis: const Color(0xff556677),
  userTint: const Color(0x22445566),
  fontSize: 15,
  lineHeight: 1.6,
  nonce: 'n0nce',
  card: mvu
      ? const {
          'extensions': {
            'dshgo': {
              'mvu': {'enabled': true},
            },
          },
        }
      : null,
);

void main() {
  test('built-in MVU imports preserve the following script line (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-mvu-import-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final enabled = File('${dir.path}/enabled.html')..writeAsStringSync(_canvas(mvu: true));
    final disabled = File('${dir.path}/disabled.html')..writeAsStringSync(_canvas(mvu: false));
    const owner = TavernScriptOwner(kind: TavernScriptOwnerKind.character, assetId: 'card', scriptId: 'mvu-import');
    final result = await Process.run(
      'node',
      ['--experimental-vm-modules', '--test', 'test/tavern/support/canvas_mvu_import_test.mjs'],
      environment: {
        'DSH_MVU_IMPORT_PAGE': enabled.path,
        'DSH_MVU_IMPORT_OFF_PAGE': disabled.path,
        'DSH_MVU_IMPORT_IDENTITY': jsonEncode({
          'owner': tavernScriptOwnerJson(owner),
          'key': tavernScriptKey(owner),
          'id': owner.scriptId,
        }),
      },
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
