import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_code_spans.dart';
import 'package:dsh_app/tavern/tavern_components.dart';
import 'package:dsh_app/tavern/tavern_islands.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

void main() {
  test('HTML examples stay in native Markdown and in a canvas code node', () {
    for (final (input, text) in [
      ('说明 `<div>草木</div>` 结束', '<div>草木</div>'),
      ('说明 `` 前面 ` <div>草木</div> ` 后面 `` 结束', '前面 ` <div>草木</div> ` 后面'),
      ('说明 `` 前面 `\n<html><body>草木</body></html>\n` 后面 `` 结束', '前面 ` <html><body>草木</body></html> ` 后面'),
      ('说明 `` <dsh-item name="草木">枝叶</dsh-item> `` 结束', '<dsh-item name="草木">枝叶</dsh-item>'),
      ('说明 `` <div title="`">草木</div> `` 结束', '<div title="`">草木</div>'),
    ]) {
      expect((tavernParts(input).single as TavernTextPart).markdown, input);
      for (final streaming in [false, true]) {
        final rendered = html.parseFragment(tavernStoryHtml(input, streaming: streaming));
        expect(rendered.querySelector('code')?.text, text);
        expect(rendered.querySelectorAll('template, div, dsh-item'), isEmpty);
        expect(rendered.text, '说明 $text 结束');
      }
    }
  });

  test('real component and HTML neighbours survive code examples', () {
    const component = '<dsh-item name="枝">叶</dsh-item>';
    expect(tavernParts('示例 `` $component ``；$component').map((p) => p.runtimeType), [
      TavernTextPart,
      TavernComponentPart,
    ]);
    const sample = '说明 `` 前面 ` <div>字</div> ` 后面 ``';
    final island = tavernParts('$sample\n\n<div>实页</div>').single as TavernIslandPart;
    final doc = html.parseFragment(island.html);
    expect(doc.querySelector('code')?.text, '前面 ` <div>字</div> ` 后面');
    expect(doc.querySelectorAll('div').map((e) => e.text), ['实页']);
    const raw = '<html><body>实页</body></html>';
    final canvas = html.parseFragment(tavernStoryHtml('$sample\n\n$raw'));
    expect(canvas.querySelector('code')?.text, '前面 ` <div>字</div> ` 后面');
    expect(canvas.querySelectorAll('template'), hasLength(1));
    expect(canvas.querySelector('template')?.text, raw);
  });

  test('unmatched runs and backticks in HTML attributes cannot claim a real card', () {
    for (final prefix in ['说明 `` 未闭合 `', '<i title="`">标记</i>', '说明 `\n\n']) {
      final tail = prefix.startsWith('<i') ? '末 `' : '末';
      final page = html.parseFragment(tavernStoryHtml('$prefix\n<html><body>面板</body></html>\n$tail'));
      expect(page.querySelectorAll('template'), hasLength(1), reason: prefix);
    }
  });

  test('custom tag names cannot swallow later Markdown examples', () {
    const example = '`<div>样例</div>`';
    const front = '<html><body>实页</body></html>';
    for (final name in ['pre-card', 'style-demo', 'title:card', 'iframe.part', 'script1']) {
      final prose = '<$name>前</$name> 后 $example 尾';
      final span = tavernCodeSpans(prose).single;
      expect(prose.substring(span.start, span.end), example);
      final live = html.parseFragment(tavernStoryHtml(prose, streaming: true));
      expect(live.querySelector('code')?.text, '<div>样例</div>');
      final settled = html.parseFragment(tavernStoryHtml('$prose\n\n$front'));
      expect(settled.querySelector('code')?.text, '<div>样例</div>');
      expect(settled.querySelector('template')?.text, front);
    }
  });

  test('examples between real HTML elements in a raw paragraph are still prose', () {
    const card = '<div data-sample="`code`">作者 `保留` <div>内层</div></div>';
    for (final name in ['hello-card', 'pre-card', 'div']) {
      final input = '<$name>说明</$name> 例 `<div>样例</div>` $card';
      final island = tavernParts(input).single as TavernIslandPart;
      for (final rendered in [island.html, tavernStoryHtml(input)]) {
        final doc = html.parseFragment(rendered);
        expect(doc.querySelector('code')?.text, '<div>样例</div>');
        expect(doc.querySelectorAll('code'), hasLength(1));
        expect(rendered, contains(card));
      }
    }
  });

  test('an unmatched tick in a preceding real card cannot take the example after it', () {
    const front = '<html><body>真卡内 `</body></html>';
    const line = '说明 `<div>样例</div>`。';
    const second = '<html><body>第二页</body></html>';
    for (final streaming in [false, true]) {
      final rendered = html.parseFragment(tavernStoryHtml('$front\n$line\n$second', streaming: streaming));
      expect(rendered.querySelector('code')?.text, '<div>样例</div>');
      expect(rendered.querySelectorAll('template').map((e) => e.text), streaming ? isEmpty : [front, second]);
    }
  });

  test('a real document cannot consume a later inline component example', () {
    const example = '`<dsh-item>样本</dsh-item>`';
    for (final tag in ['html', 'head', 'body']) {
      final front = '<$tag>真卡内 `</$tag>${tag == 'head' ? '<body>正文</body>' : ''}';
      final text = '$front\n示例 $example。\n<dsh-item>真实</dsh-item>';
      final prepared = tavernComponentTagsOut(text);
      expect(prepared, '$front\n示例 $example。\n真实');
      expect(tavernSplitComponents(text).whereType<TavernComponent>().map((p) => p.body), ['真实']);
      final live = html.parseFragment(tavernStoryHtml(prepared, streaming: true));
      expect(live.querySelector('code')?.text, '<dsh-item>样本</dsh-item>');
    }
  });

  test('a long unfinished tag name still leaves visible prose code', () {
    final input = '<${'x' * (100 * 1024)} `草`';
    final span = tavernCodeSpans(input).single;
    expect(input.substring(span.start, span.end), '`草`');
  });

  test('draft and visual novel preparation preserve component examples', () {
    const example = '`` <dsh-item name="叶">枝</dsh-item> ``';
    const input = '示例 $example 真 <dsh-item>外</dsh-item> 末<dsh-';
    final prepared = tavernComponentTagsOut(input);
    expect(prepared, '示例 $example 真 外 末');
    final live = html.parseFragment(tavernStoryHtml(prepared, streaming: true));
    expect(live.querySelector('code')?.text, '<dsh-item name="叶">枝</dsh-item>');
    expect(live.querySelector('dsh-item'), isNull);
    expect(live.text, '示例 <dsh-item name="叶">枝</dsh-item> 真 外 末');
  });
  test('a card owns its internal backticks and an example can wrap the whole card', () {
    for (final internal in ['<script>let x = `字`;</script>', '<i title="`">正文</i>', '正文只有 `', '<em>正文</em>`名字` 后续']) {
      final front = '<html><body>卡 $internal</body></html>';
      final ordinary = '分隔符 `.\n$front\n尾。';
      final settled = html.parseFragment(tavernStoryHtml(ordinary));
      expect(settled.querySelector('template')?.text, front);
      expect(settled.querySelector('code'), isNull);
      final draft = html.parseFragment(tavernStoryHtml(ordinary, streaming: true));
      expect(draft.text, contains('分隔符 `.'));
      expect(draft.text, isNot(contains('卡')));
      for (final streaming in [false, true]) {
        final quoted = html.parseFragment(tavernStoryHtml('示例 `$front` 完。', streaming: streaming));
        expect(quoted.querySelector('code')?.text, front);
        expect(quoted.querySelector('template'), isNull);
      }
    }
  });

  test('real components, fenced samples and later inline marks retain their boundaries', () {
    const real = '<dsh-item name="Key">钥匙</dsh-item>';
    const sample = '<dsh-item>举例</dsh-item>';
    for (final fence in ['~~~', '```', '~~~~']) {
      final fenced = '${fence}text\n` $sample\n$fence';
      final input = '$fenced\n$real\n示例 `名字`';
      expect(tavernParts(input).whereType<TavernComponentPart>().map((p) => p.component.body), ['钥匙']);
      expect(tavernComponentTagsOut(input), '$fenced\n钥匙\n示例 `名字`');
    }
  });

  test('the body of one real component cannot claim its next sibling', () {
    const real = '<dsh-item name="Key">钥匙</dsh-item>';
    const withTick = '<dsh-item>A `</dsh-item> <dsh-item>B</dsh-item> 尾 `';
    expect(tavernSplitComponents(withTick).whereType<TavernComponent>().map((p) => p.body), ['A `', 'B']);
    expect(tavernComponentTagsOut(withTick), 'A ` B 尾 `');
    expect(tavernComponentTagsOut('举例 `$real` 真 $real'), '举例 `$real` 真 钥匙');
  });
  test('fence-like lines inside a real card cannot consume prose or its next fence', () {
    const real = '<dsh-item>已取得</dsh-item>';
    const literal = '<dsh-item>示例</dsh-item>';
    for (final tag in ['html', 'div', 'pre', 'script', 'hello-card']) {
      for (final mark in ['~~~', '```']) {
        final front = '<$tag>作者原文\n$mark\n</$tag>';
        final fenced = '${mark}text\n$literal\n$mark';
        final input = '$front\n$real\n$fenced\n$real';
        expect(tavernSplitComponents(input).whereType<TavernComponent>().map((p) => p.body), ['已取得', '已取得']);
        expect(tavernComponentTagsOut(input), '$front\n已取得\n$fenced\n已取得');
        expect(tavernParts(input).whereType<TavernComponentPart>().map((p) => p.component.body), ['已取得', '已取得']);
      }
    }
  });
  test('separately cited opening and closing tags leave the components between them live', () {
    const real = '<dsh-item>真物</dsh-item>';
    for (final mark in ['`', '``']) {
      for (final (opening, closing) in [
        ('<dsh-item>', '</dsh-item>'),
        ('写 <dsh-item> 标签', '用 </dsh-item> 结束'),
        ('<dsh-item><em>', '</em></dsh-item>'),
        ('<dsh-item><strong>x</strong>', '</dsh-item>'),
        ('<dsh-item><i/>', '</dsh-item>'),
      ]) {
        final before = '例 $mark$opening$mark，中间';
        final after = '，末 $mark$closing$mark';
        for (final prefix in ['', '<html><body>孤 `</body></html>\n']) {
          final input = '$prefix$before$real$after';
          expect(tavernSplitComponents(input).whereType<TavernComponent>().map((p) => p.body), ['真物']);
          expect(tavernComponentTagsOut(input), '$prefix$before真物$after');
        }
      }
    }
  });

  test('tags in separate inline examples cannot hide an ordinary prose fence', () {
    for (final name in ['section', 'pre', 'hello-card']) {
      for (final mark in ['~~~', '```']) {
        final before = '开 `<$name>`。';
        final after = '关 `</$name>`。';
        final fence = '${mark}text\n<div>例</div>\n$mark';
        final input = '$before\n\n$fence\n\n$after';
        expect(tavernProseFences(input).map((m) => m[0]), [fence]);
        expect((tavernParts(input).single as TavernTextPart).markdown, input);
        final mixed = tavernParts('$input\n\n<div>真</div>').single as TavernIslandPart;
        final rendered = html.parseFragment(mixed.html);
        expect(rendered.querySelectorAll('div').map((d) => d.text), ['真']);
        expect(rendered.querySelector('pre code')?.text, '<div>例</div>');
      }
    }
  });

  test('separate quoted section tags leave the fence and its following component intact', () {
    const fence = '~~~text\n<div>example</div>\n~~~';
    for (final ticks in ['`', '``']) {
      final example = 'Open $ticks<section>$ticks.\n\n$fence\n\nClose $ticks</section>$ticks.';
      for (final streaming in [false, true]) {
        expect(tavernProseFences(example, streaming: streaming).map((match) => match[0]), [fence]);
        final rendered = html.parseFragment(tavernStoryHtml(example, streaming: streaming));
        expect(rendered.querySelector('pre code')?.text, '<div>example</div>');
        expect(rendered.querySelectorAll('div, section'), isEmpty);
      }
      expect((tavernParts(example).single as TavernTextPart).markdown, example);
      final pieces = tavernSplitComponents('$example\n<dsh-item>实物</dsh-item>');
      expect(pieces.whereType<TavernComponent>().map((component) => component.body), ['实物']);
      expect(tavernComponentTagsOut('$example\n<dsh-item>实物</dsh-item>'), '$example\n实物');
    }
  });

  test('backticks in a preserved block leave a later document visible', () {
    const front = '<html><body>real</body></html>';
    for (final tag in ['div', 'section', 'panel-card']) {
      for (final ticks in ['`', '``']) {
        final input = '<$tag>author $ticks</$tag>\n$front\nend $ticks';
        final rendered = html.parseFragment(tavernStoryHtml(input));
        expect(rendered.querySelectorAll('template').map((e) => e.text), [front]);
        expect(rendered.querySelector(tag)?.text, 'author $ticks');
      }
    }
  });

  test('two real prose spans do not make the HTML between them a citation', () {
    for (final ticks in ['`', '``']) {
      final raw = '<div>raw ${ticks}x$ticks tail</div>';
      final input = '${ticks}a$ticks prose $raw prose ${ticks}b$ticks';
      final rendered = html.parseFragment(tavernStoryHtml(input));
      expect(rendered.querySelectorAll('code').map((e) => e.text), ['a', 'b']);
      expect(rendered.querySelector('div')?.outerHtml, raw);
    }
  });
}
