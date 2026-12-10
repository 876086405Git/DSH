// ST's own page as far as preset and card scripts reach for it
// (tavern_canvas_host.dart): its piece of the canvas page runs under Node
// (support/canvas_host_test.mjs); here, where the canvas puts it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_canvas_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _canvas({bool noScripts = false, bool mvu = false, int page = 0}) => tavernCanvasDocument(
  text: const Color(0xff112233),
  accent: const Color(0xff445566),
  muted: const Color(0xff778899),
  quote: const Color(0xffaa5500),
  emphasis: const Color(0xff556677),
  userTint: const Color(0x22445566),
  fontSize: 15,
  lineHeight: 1.6,
  nonce: 'n0nce',
  noScripts: noScripts,
  card: mvu
      ? const {
          'extensions': {
            'dshgo': {
              'mvu': {'enabled': true},
            },
          },
        }
      : null,
  page: page,
);

void main() {
  test('the canvas script cache follows engine deliveries (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-cache-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_cache_test.mjs'],
      environment: {'DSH_CANVAS_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('documented display helpers and script-owned buttons run on the actual canvas', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-display-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_display_test.mjs'],
      environment: {'DSH_DISPLAY_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('the piece does what it says (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-host-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/host.json')..writeAsStringSync(jsonEncode({'host': tavernCanvasHostJs}));
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_host_test.mjs'],
      environment: {'DSH_HOST_SCRIPT': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('message scripts read adopted MVU data at startup and on later deliveries', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-mvu-data-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas(mvu: true));
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_mvu_data_test.mjs'],
      environment: {'DSH_CANVAS_MVU_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('inline message owners are released when rows leave the canvas (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-owner-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_message_owner_test.mjs'],
      environment: {'DSH_OWNER_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('canvas history and scroll anchors on long conversations (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-history-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_history_test.mjs'],
      environment: {'DSH_HISTORY_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('canvas regex helpers reuse eligible rules across floors (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-regex-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_regex_test.mjs'],
      environment: {'DSH_CANVAS_REGEX': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('a redrawn body does not stall later message scripts (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-queue-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_script_queue_test.mjs'],
      environment: {'DSH_QUEUE_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('variable write promises and the committed canvas view stay consistent under reordered return', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-writes-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_writes_test.mjs'],
      environment: {'DSH_CANVAS_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('a queued delivery runs only in its own canvas document (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-delivery-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas(page: 7));
    final commands = <String>[];
    for (final page in [6, 7]) {
      await tavernCanvasDeliver(
        page,
        {'kind': 'lifecycle', 'name': 'MESSAGE_RECEIVED', 'eventId': 'event-$page', 'args': [page]},
        evaluate: (js) async {
          commands.add(js);
          return true;
        },
        current: () => true,
      );
    }
    final bridge = File('${dir.path}/commands.json')..writeAsStringSync(jsonEncode(commands));
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_delivery_test.mjs'],
      environment: {'DSH_CANVAS_PAGE': file.path, 'DSH_DELIVERIES': bridge.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('a positive platform result arriving after replacement does not acknowledge delivery', () async {
    var current = true;
    final native = Completer<Object>();
    final delivery = tavernCanvasDeliver(6, const {}, evaluate: (_) => native.future, current: () => current);
    current = false;
    native.complete(true);
    expect(await delivery, isFalse);
    for (final value in <Object>[true, 'true', false, 'false']) {
      expect(
        await tavernCanvasDeliver(7, const {}, evaluate: (_) async => value, current: () => true),
        value == true || value == 'true',
      );
    }
  });
  test("on the canvas: after the helpers, the preset delivered through it, ST's places made by the first script", () {
    final page = _canvas();
    expect(page, contains(tavernCanvasHostJs));
    expect(page.indexOf(tavernCanvasHostJs), greaterThan(page.indexOf('function adoptResources(')));
    expect(page, stringContainsInOrder(['res=r;', 'presetDelivered(was,r.preset);']));
    expect(page, contains('function startFrame(s){\n    hostAnchors();'));
    expect(page, contains("if(d.kind==='press'){press(d.id);return;}"));
  });

  test('preset regex updates use the list read by the updater', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-regex-updates-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_regex_update_test.mjs'],
      environment: {'DSH_REGEX_UPDATE_PAGE': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('variable helpers keep JSON values independent without serializing each scalar', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-variable-scalars-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final page = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_variable_scalars_test.mjs'],
      environment: {'DSH_CANVAS_PAGE': page.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('canvas context detaches empty message data without JSON round trips', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-context-empty-data-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final page = File('${dir.path}/canvas.html')..writeAsStringSync(_canvas());
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_context_empty_data_test.mjs'],
      environment: {'DSH_CANVAS_PAGE': page.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
