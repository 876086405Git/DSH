import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/render/markdown_prepare.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/plusparse/plusparse.dart';

Iterable<MdNode> _inlines(String source, {bool streaming = false}) =>
    Plusparse.parse(MarkdownBody.prepareSource(source, streaming: streaming)).children
        .whereType<MdParagraph>()
        .expand((paragraph) => paragraph.children);

void main() {
  test('drive paths reach image and link builders with every directory intact', () {
    const source = r'![first](E:\projects\site\.tmp\a.png) [second](E:\projects\(one)\b.md)';
    const simple = r'![old](C:\work\chart.png) [mixed](D:\中文/dir\chart.md)';
    expect(MarkdownBody.prepareSource(simple), simple);
    for (final streaming in [false, true]) {
      final nodes = _inlines(source, streaming: streaming);
      expect(nodes.whereType<MdImage>().single.url, r'E:\projects\site\.tmp\a.png');
      expect(nodes.whereType<MdLink>().single.url, r'E:\projects\(one)\b.md');
    }
  });

  test('Windows destinations in angle brackets and reference definitions keep their titles', () {
    const source = r'''![first](<D:\中文\.cache\a b.png> "a\.b") ![second][photo]

[photo]: E:\projects\(shots)\.local\b.png 'note\!'
''';
    final images = _inlines(source).whereType<MdImage>().toList();
    expect(images.map((image) => (image.url, image.title)), [
      (r'D:\中文\.cache\a b.png', 'a.b'),
      (r'E:\projects\(shots)\.local\b.png', 'note!'),
    ]);
  });

  test('code, prose, remote destinations and Markdown title escapes stay literal', () {
    const source = r'''E:\work\.cache\a.png and \[example](E:\work\.cache\a.png)
`![inline](E:\work\.cache\a.png)`

```md
![fenced](E:\work\.cache\a.png)
```

[web](https://example.test/a\(1\).png "a\.b") [file](E:/work/a\(1\).png)
''';
    expect(MarkdownBody.prepareSource(source), source);
    final links = _inlines(source).whereType<MdLink>();
    expect(links.map((link) => (link.url, link.title)), [
      ('https://example.test/a(1).png', 'a.b'),
      ('E:/work/a(1).png', null),
    ]);
  });

  test('a printed link in literal content stays intact alongside a real link', () {
    const example = r'![sample](D:\work\.cache\a.png)';
    const image = r'![real](E:\work\.tmp\b.png)';
    for (final literal in [
      '- ```md\n\n  $example\n  ```',
      '<pre>\n\n$example\n</pre>',
      '<code>$example</code>',
      '[website](https://example.test "sample $example")',
      '[website](https://example.test\n"sample $example")',
      r'\['
          '\n$example\n'
          r'\]',
    ]) {
      final cache = StreamingMarkdownPreparation(MarkdownBody.prepareSource);
      final raw = '$literal\n\n$image';
      for (var end = 1; end <= raw.length; end++) {
        final prefix = raw.substring(0, end);
        expect(cache.prepare(prefix), MarkdownBody.prepareSource(prefix), reason: prefix);
      }
      expect(
        cache.prepare(raw),
        '$literal\n\n'
        r'![real](E:\work&#92;.tmp\b.png)',
      );
    }
  });

  test('literal fence closers leave examples alone and restore the actual image after the fence', () {
    const example = r'![sample](D:\example\.tmp\shot.png)';
    const real = r'![file](E:\project\.tmp\a.png)';
    for (final literal in ['> ```', '    ```']) {
      final input = '```md\n$literal\n$example\n```\n\n$real';
      final blocks = Plusparse.parse(MarkdownBody.prepareSource(input)).children;
      expect(blocks.whereType<MdCodeBlock>().single.code, '$literal\n$example');
      expect(_inlines(input).whereType<MdImage>().single.url, r'E:\project\.tmp\a.png');
    }
  });

  test('a link example inside a web autolink keeps its URL', () {
    const uri = r'https://example.test/?syntax=![sample](D:\example\.tmp\shot.png)';
    final link = _inlines('<$uri>').whereType<MdLink>().single;
    expect(link.autolink, isTrue);
    expect(link.url, uri);
  });

  test('a reference definition lookalike in ordinary text stays unchanged', () {
    const prose =
        'prose\n'
        r'[asset]: D:\example\.tmp\shot.png';
    expect(MarkdownBody.prepareSource(prose), prose);
  });

  test('identical paths in an example and a real image retain their own source positions', () {
    const image = r'![screen](E:\work\.tmp\a.png)';
    const prepared = r'![screen](E:\work&#92;.tmp\a.png)';
    expect(MarkdownBody.prepareSource('`$image` $image'), '`$image` $prepared');
    for (final opaque in [
      r'\['
          '\n'
          r'![math](D:\work\]test.png)',
      r'\('
          '\n'
          r'![math](D:\work\)test.png)',
    ]) {
      expect(MarkdownBody.prepareSource(opaque), opaque);
    }
    const partial = r'`![partial](<D:\tmp` ';
    expect(MarkdownBody.prepareSource('$partial$image'), '$partial$prepared');
    for (final literal in [r'no opener ](E:\work\.tmp\a.png)', r'![x](E:\work\.tmp\a.png', r'[x](E:\file?.txt)']) {
      expect(MarkdownBody.prepareSource(literal), literal);
    }
  });

  test('streaming holds an unfinished image and uses its full path once closed', () {
    const unfinished = r'![shot](E:\work\.tmp\a.png';
    expect(_inlines(unfinished, streaming: true).whereType<MdImage>(), isEmpty);
    expect(_inlines('$unfinished)', streaming: true).whereType<MdImage>().single.url, r'E:\work\.tmp\a.png');
  });
}
