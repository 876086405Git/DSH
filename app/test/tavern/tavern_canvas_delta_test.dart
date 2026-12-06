import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:flutter_test/flutter_test.dart';

TavernCanvasEntry entry(int number, {String? html, int? floor, String? name}) => TavernCanvasEntry(
  mesid: floor ?? number,
  nodeId: 'node-$number',
  name: name ?? '讲述者',
  html: html ?? '<p>$number</p>',
);

void main() {
  test('only an affirmative WebView result acknowledges a canvas update', () {
    for (final result in <Object>[true, 'true']) {
      expect(tavernCanvasAcknowledged(result), isTrue);
    }
    for (final result in <Object>[false, 'false', '', 1]) {
      expect(tavernCanvasAcknowledged(result), isFalse);
    }
  });

  test('appending or editing one floor sends only that floor across the bridge', () {
    final history = List.generate(500, (i) => entry(i, html: '段落$i${'文' * 400}'));
    final next = [...history, entry(500, html: '<p>最后一行</p>')];
    int bytes(String s) => utf8.encode('!!window.dsh&&dsh.page===1&&(dsh.render($s),true)').length;
    final full = tavernCanvasUpdate(null, next)!;
    final append = tavernCanvasUpdate(history, next)!;
    expect(tavernCanvasUpdate(next, List.of(next)), isNull);
    expect(bytes(append), lessThan(200));
    expect(bytes(full), greaterThan(600000));
    expect(append, isNot(contains('段落')));
    final edited = [...next]..[250] = entry(250, html: '<p>改</p>');
    expect(bytes(tavernCanvasUpdate(next, edited)!), lessThan(200));
  });

  test('the page applies successive positional changes and preserves untouched card DOM', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-delta-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const color = Color(0xff112233);
    final page = tavernCanvasDocument(
      text: color,
      accent: color,
      muted: color,
      quote: color,
      emphasis: color,
      userTint: color,
      fontSize: 15,
      lineHeight: 1.6,
      nonce: 'test',
      noScripts: true,
    );
    final states = [
      [entry(11), entry(12), entry(13)],
      [entry(11), entry(12), entry(13), entry(14)],
      [entry(13, floor: 4), entry(12, html: '<p>改</p>'), entry(11, floor: 6)],
      [entry(13, floor: 4), entry(11, floor: 5, name: '另一人')],
      <TavernCanvasEntry>[],
      [entry(0, html: '<p>新路</p>')],
    ];
    final data = File('${dir.path}/page.json')
      ..writeAsStringSync(
        jsonEncode({
          'page': page,
          'updates': [
            for (var i = 0; i < states.length; i++)
              jsonDecode(tavernCanvasUpdate(i == 0 ? null : states[i - 1], states[i])!),
          ],
          'expected': [
            for (final list in states) [for (final e in list) e.toJson()],
          ],
        }),
      );
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_delta_test.mjs'],
      environment: {'DSH_CANVAS_DELTA': data.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
