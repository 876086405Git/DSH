import 'dart:io';

import 'package:dsh_app/tavern/tavern_font_styles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const font = '<LiNk data-note=">" REL="stylesheet" href="//fonts.googleapis.com/css2?family=Noto&amp;display=swap">';
  const bunny = '<link media=screen rel=stylesheet href="https://fonts.bunny.net/css?family=inter">';
  const regular = '<link rel=stylesheet href="https://example.com/layout.css">';
  const inert = '<script>const example=\'$font\';</script><!--$font--><template>$font</template>';
  String hold(String tag) => '${tag.substring(0, 5)} disabled data-dsh-font${tag.substring(5)}';

  test('only font CSS is deferred in place and removed offline; code and surrounding markup keep their bytes', () {
    const source = '🔤\r\n$inert\r\n$font<style>.a{}</style>$regular$bunny';
    expect(
      tavernIslandFontStyles(source, offline: false),
      '🔤\r\n$inert\r\n${hold(font)}<style>.a{}</style>$regular${hold(bunny)}',
    );
    expect(tavernIslandFontStyles(source, offline: true), '🔤\r\n$inert\r\n<style>.a{}</style>$regular');
  });

  test('font service names in CSS and script text stay literal beside real link tags', () {
    const literal =
        '<style>@import url("https://fonts.bunny.net/css?family=Test");</style>'
        '<script>const example="https://fonts.googleapis.com/css2";</script>';
    for (final offline in [false, true]) {
      expect(tavernIslandFontStyles(literal, offline: offline), literal);
      for (final tag in ['<LINK', '<Link', '<liNk']) {
        for (final gap in [' ', '\n', '\t']) {
          final link = '$tag${gap}rel=stylesheet href="https://fonts.bunny.net/css?family=Test">';
          expect(tavernIslandFontStyles('$literal$link', offline: offline), literal + (offline ? '' : hold(link)));
        }
      }
    }
  });

  test('the card retains control of conditional, disabled and alternate styles', () {
    for (final attributes in ['media=print', 'media="(width < 300px)"', 'disabled', 'title="Optional"']) {
      final conditional = bunny.replaceFirst('media=screen', attributes);
      expect(tavernIslandFontStyles(conditional, offline: false), conditional);
      expect(tavernIslandFontStyles(conditional, offline: true), isEmpty);
    }
    final alternate = bunny.replaceFirst('rel=stylesheet', 'rel="alternate stylesheet"');
    expect(tavernIslandFontStyles(alternate, offline: false), alternate);
    expect(tavernIslandFontStyles(alternate, offline: true), isEmpty);
    for (final untouched in [
      font.replaceFirst('fonts.googleapis.com/css2', 'fonts.googleapis.com.example/css2'),
      font.replaceFirst('/css2?', '/layout.css?'),
      bunny.replaceFirst('rel=stylesheet', 'rel=preconnect'),
      '<textarea>$bunny</textarea>',
    ]) {
      expect(tavernIslandFontStyles(untouched, offline: false), untouched);
      expect(tavernIslandFontStyles(untouched, offline: true), untouched);
    }
  });

  test('the frame styles rejoin the cascade at ready (under Node)', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-font-styles-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final js = File('${dir.path}/styles.js')..writeAsStringSync(tavernFontStylesJs + tavernPrepareFontStylesJs);
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/font_styles_test.mjs'],
      environment: {'DSH_FONT_STYLES': js.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
