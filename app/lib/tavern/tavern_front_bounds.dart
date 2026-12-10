import 'tavern_code_spans.dart';

final _tag = RegExp(r'<(/?)(!?[a-z][\w:.-]*)', caseSensitive: false);
final _tagEnd = RegExp(r'''(?:[^"'>]|"[^"]*"|'[^']*')*>''');
final _space = RegExp(r'\s*');
const _pageTags = {'!doctype', 'html', 'head', 'body'};
final _rawEnd = {
  for (final name in ['script', 'style', 'textarea', 'title', 'iframe'])
    name: RegExp('</$name\\s*>', caseSensitive: false),
};

final _nextHtml = RegExp(r'<!--|<(/?)(!?[a-z][\w:.-]*)', caseSensitive: false);
final _nextMarkup = RegExp(r'<!--|`+|<(/?)(!?[a-z][\w:.-]*)', caseSensitive: false);
final _indent = RegExp(r'[ \t]{0,3}');
final _htmlDoctype = RegExp(r'\s+html\b', caseSensitive: false);
const _streamRoots = {
  '!doctype', 'html', 'head', 'body', 'link', 'meta', 'style', 'script', 'div', 'section', 'article',
  'table', 'iframe', 'object', 'embed', 'svg', 'canvas', 'img', 'video', 'audio',
};

/// Finds the next raw card outside attributes, comments, code spans and raw
/// element text. Committed front ends start with a document at a line's start.
int? tavernFrontStart(
  String segment,
  int from, {
  bool documentsOnly = false,
  bool rawHtml = false,
  Map<int, int> Function()? readCodeEnds,
}) {
  final markup = rawHtml ? _nextHtml : _nextMarkup;
  late final ends = readCodeEnds?.call() ?? tavernCodeRunEnds(segment);
  while (from < segment.length) {
    final token = markup.allMatches(segment, from).firstOrNull;
    if (token == null) break;
    if (token[0] == '<!--') {
      final close = segment.indexOf('-->', token.end);
      if (close < 0) break;
      from = close + 3;
      continue;
    }
    final tag = token[2]?.toLowerCase();
    if (tag == null) {
      final start = tavernCodeStart(segment, token.start);
      from = start < token.end ? ends[start] ?? token.end : token.end;
      continue;
    }
    final opening = token[1] != '/';
    if (opening && _streamRoots.contains(tag)) {
      if (!documentsOnly) return token.start;
      if (_pageTags.contains(tag) && (tag != '!doctype' || _htmlDoctype.matchAsPrefix(segment, token.end) != null)) {
        final line = token.start == 0 ? 0 : segment.lastIndexOf('\n', token.start - 1) + 1;
        if (_indent.matchAsPrefix(segment, line)!.end == token.start) return token.start;
      }
    }
    final end = _tagEnd.matchAsPrefix(segment, token.end);
    if (end == null) break;
    from = end.end;
    if (opening && tag == 'pre' && !rawHtml) {
      final close = tavernFrontEnd(segment, token.start);
      // A pre preserves whitespace, but its children are still ordinary HTML.
      if (!documentsOnly && tavernFrontStart(segment.substring(from, close ?? segment.length), 0, rawHtml: true) != null) {
        return token.start;
      }
      if (close == null) break;
      from = close;
      continue;
    }
    final raw = _rawEnd[tag];
    if (opening && raw != null) {
      final close = raw.allMatches(segment, from).firstOrNull;
      if (close == null) break;
      from = close.end;
    }
  }
  return null;
}

/// End (exclusive) of a bare page or card element starting at '<' in [source].
/// An unfinished card owns the rest of a streaming reply until more text arrives.
int? tavernFrontEnd(String source, int start) {
  var at = start;
  var root = '';
  var document = false;
  var depth = 0;
  int? bodyEnd;
  while (at < source.length) {
    final next = source.indexOf('<', at);
    if (next < 0) break;
    if (bodyEnd != null && _space.matchAsPrefix(source, at)!.end != next) return bodyEnd;
    if (source.startsWith('<!--', next)) {
      final end = source.indexOf('-->', next + 4);
      if (end < 0) return bodyEnd;
      at = end + 3;
      if (bodyEnd != null) bodyEnd = at;
      continue;
    }
    final tag = _tag.matchAsPrefix(source, next);
    if (tag == null) {
      at = next + 1;
      continue;
    }
    final name = tag[2]!.toLowerCase();
    final closing = tag[1] == '/';
    if (bodyEnd != null && !(closing ? name == 'html' : name == 'script' || name == 'style')) return bodyEnd;
    final end = _tagEnd.matchAsPrefix(source, tag.end);
    if (end == null) return bodyEnd;
    at = end.end;
    if (root.isEmpty) {
      root = name;
      document = _pageTags.contains(root);
      if (tavernVoidTags.contains(root) || (root == 'svg' && source.startsWith('/>', at - 2))) return at;
    }
    if (!closing && name == 'pre' && root != 'pre') {
      final close = tavernFrontEnd(source, next);
      if (close == null) return bodyEnd;
      at = close;
      continue;
    }
    final raw = _rawEnd[name];
    if (!closing && raw != null) {
      final close = raw.allMatches(source, at).firstOrNull;
      if (close == null) return bodyEnd;
      at = close.end;
      if (bodyEnd != null) bodyEnd = at;
      if (name == root) return at;
      continue;
    }
    if (document && closing) {
      if (name == 'html') return at;
      // A page can still carry scripts or comments between </body> and
      // </html>. Keep them in that document and stop where narration resumes.
      if (name == 'body') bodyEnd ??= at;
    } else if (!document && name == root) {
      if (!closing && name == 'svg' && source.startsWith('/>', at - 2)) continue;
      depth += closing ? -1 : 1;
      if (depth == 0) return at;
    }
  }
  return bodyEnd;
}
