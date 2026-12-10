// A draft may contain a growing front-end page. Only its stored message
// owns that page; prose around fenced cards stays readable while it grows.
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String draft(String source) => tavernStoryHtml(source, streaming: true);

  test('forty partial card updates keep one preview, then the stored reply shows the complete card', () {
    const before = '她*笑*了。';
    const open = '$before\n\n```html\n<html><style>.card{}';
    final previews = {for (var i = 1; i <= 40; i++) draft('$open${' ' * i}')};
    expect(previews, {'<p>她<em>笑</em>了。</p>'});
    const card = '$open</style><body>状态</body></html>\n```';
    expect(draft('$card\n\n再见。'), '<p>她<em>笑</em>了。</p>\n<p>再见。</p>');
    expect(tavernStoryHtml(card), contains('状态'));
  });

  test('the stream row only follows a growing, visible draft and is released on cancel (under Node)', () async {
    const c = Color(0xff445566);
    final page = tavernCanvasDocument(
      text: c,
      accent: c,
      muted: c,
      quote: c,
      emphasis: c,
      userTint: c,
      fontSize: 16,
      lineHeight: 1.6,
      nonce: 'test',
    );
    // One completed front end plus a still-growing second one in the same
    // reply. Both are withheld until the reply is stored.
    final rules = [for (var i = 0; i < 160; i++) '.s$i{animation:pulse 1s infinite}'].join();
    final filler = 'x' * (47 * 1024 - rules.length);
    final block = '```html\n<!doctype html><html><style>$rules</style><body><div id="app">$filler';
    final open = '$block</div></body></html>\n```\n\n$block';
    final drafts = [for (var i = 1; i <= 40; i++) draft('$open${'字' * i}')];
    final dir = Directory.systemTemp.createTempSync('dsh-canvas-stream-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/fixture.json')..writeAsStringSync(jsonEncode({'page': page, 'drafts': drafts}));
    final result = await Process.run(
      'node',
      ['--test', 'test/tavern/support/canvas_stream_test.mjs'],
      environment: {'DSH_CANVAS_STREAM': file.path},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('narration resumes at the real end of each unfenced card', () {
    const page = '<!doctype html><html><body><div title="</html>">卡</div>'
        '<script>const sample = "</body>";</script><!-- </html> --></body>';
    const second = '<div><div>嵌套</div></div>';
    for (final end in ['', '\n</HTML>', '<!-- after --><script>draw();</script>\n</html>']) {
      expect(draft('序章。\n$page$end\n**尾声**。\n$second\n再见。'),
          '<p>序章。</p>\n<p><strong>尾声</strong>。</p>\n<p>再见。</p>');
    }
    for (final plain in [
      '前文\n<span title="<div>">说明</span>\n**尾声**',
      '<!-- look <div> -->\n**尾声**',
      '标签写作 `<div>`。\n**尾声**',
    ]) {
      expect(draft(plain), tavernStoryHtml(plain));
      expect(draft(plain), contains('<strong>尾声</strong>'));
    }
    expect(draft('前。\n<html><script>\n```\n</script></html>\n后。'), '<p>前。</p>\n<p>后。</p>');
    expect(draft('前。\n<html><i title="</html>">尚在生成'), '<p>前。</p>');
    expect(draft('<html><pre><i title="</pre></html>">x</i></pre></html>尾。'), '<p>尾。</p>');
    expect(draft('前。\n$page\n中。\n$page\n后。'), '<p>前。</p>\n<p>中。</p>\n<p>后。</p>');
    expect(draft('```js\nconst sample = "<div></div>";\n```'), contains('&lt;div&gt;'));
  });

  test('an unfenced page waits too, while ordinary and unfinished code fences stay escaped', () {
    expect(draft('云散了。\n\n<!DOCTYPE html><html><style>.x{'), '<p>云散了。</p>');
    expect(draft('<div id="card"><style>.x{'), isEmpty);
    expect(draft('~~~HtMl'), isEmpty);
    expect(draft(' ````Text\r\n<html><head>\n```\n'), isEmpty);
    expect(
      draft('```js\nvar tag = "<style>";'),
      '<pre><code class="language-js">var tag = &quot;&lt;style&gt;&quot;;</code></pre>',
    );
    expect(draft('第一行\n**第二行**'), tavernStoryHtml('第一行\n**第二行**'));
  });
}
