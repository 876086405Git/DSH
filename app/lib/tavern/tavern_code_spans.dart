/// Markdown code spans use a closing backtick run of exactly the opening
/// length. A backtick inside a tag attribute cannot open a prose code span.
typedef TavernCodeSpan = ({int start, int contentStart, int end});

/// A fenced code block (up to three spaces in, as Markdown allows): its
/// fence, its info string, its body. As CommonMark has it, the whole opening
/// run is the fence, and it closes on a run of the same mark at least as long.
const _fenceOpen = r'^[ ]{0,3}(`{3,}(?!`)|~{3,}(?!~))([^\n`]*)';
const _fenceClose = r'\n?^[ ]{0,3}\1(?:(?<=`)`*|(?<=~)~*)[ \t]*$';
final tavernFence = RegExp('$_fenceOpen\n([\\s\\S]*?)$_fenceClose', multiLine: true);

/// While a reply is being written its last fence may still be open. Match it
/// through the end of the input so its body never goes through the prose path.
final tavernStreamFence = RegExp('$_fenceOpen(?:\n|\$)([\\s\\S]*?)(?:$_fenceClose|(?![\\s\\S]))', multiLine: true);

typedef _Range = ({int start, int end});

final _runs = RegExp(r'`+|\n[ \t]*\n');
// Attribute text begins at an HTML separator. Keeping it disjoint from the
// name avoids retrying every name prefix on a partially streamed tag.
final _markup = RegExp(
  r'''<!--[\s\S]*?(?:-->|$)|<(/?)([a-z][\w:.-]*)(?:[ \t\r\n\f/](?:[^<>"']|"[^"]*"|'[^']*')*)?>''',
  caseSensitive: false,
);
final _rawClosings = {
  for (final name in ['script', 'style', 'pre', 'textarea', 'title', 'iframe'])
    name: RegExp('</$name\\s*>', caseSensitive: false),
};

bool _preservedBlock(String name) =>
    name == 'html' || name == 'head' || name == 'body' || name.contains('-') || _htmlBlocks.contains(name);

/// Mark tags and complete preserved elements. Keep starts in document order:
/// matching end tags extend their opening range without an extra sort.
List<_Range> _htmlRanges(String source, bool Function(String) preserve, {bool citations = true}) {
  if (!source.contains('<')) return const [];
  final ranges = <_Range>[];
  final open = <String, List<int>>{};
  final unclosedRaw = <String>{};
  final firstTick = source.indexOf('`');
  late final citedOpenings = citations ? _citedOpenings(source, preserve) : const <int>{};
  var pos = 0;
  while (pos < source.length) {
    final tag = _markup.allMatches(source, pos).firstOrNull;
    if (tag == null) break;
    pos = tag.end;
    final name = tag[2]?.toLowerCase();
    if (name == null && !source.startsWith('-->', pos - 3)) break;
    final index = ranges.length;
    ranges.add((start: tag.start, end: pos));
    if (name == null || tavernVoidTags.contains(name)) continue;
    if (tag[1] == '/') {
      final starts = open[name];
      if (starts != null && starts.isNotEmpty) {
        final first = starts.removeLast();
        if (first >= 0) ranges[first] = (start: ranges[first].start, end: pos);
      }
    } else if (firstTick >= 0 &&
        firstTick < tag.start &&
        (preserve(name) || _rawClosings.containsKey(name)) &&
        citedOpenings.contains(tag.start)) {
      // Keep its place in the tag stack without extending an example into
      // the surrounding prose or a real nested element of the same name.
      if (!source.startsWith('/>', pos - 2)) (open[name] ??= []).add(-1);
    } else if (_rawClosings[name] case final raw?) {
      if (unclosedRaw.contains(name)) continue;
      final close = raw.allMatches(source, pos).firstOrNull;
      if (close == null) {
        unclosedRaw.add(name);
      } else {
        pos = close.end;
        ranges[index] = (start: tag.start, end: pos);
      }
    } else if (preserve(name) && !source.startsWith('/>', pos - 2)) {
      (open[name] ??= []).add(index);
    }
  }
  return ranges;
}

List<RegExpMatch> _proseRuns(String source, bool Function(String) preserve) {
  return _uncoveredRuns(source, _htmlRanges(source, preserve));
}

List<RegExpMatch> _uncoveredRuns(String source, List<_Range> tags) {
  final runs = <RegExpMatch>[];
  var range = 0;
  var through = 0;
  for (final run in _runs.allMatches(source)) {
    while (range < tags.length && tags[range].start <= run.start) {
      if (tags[range].end > through) through = tags[range].end;
      range++;
    }
    if (run.start >= through || source.codeUnitAt(run.start) == 10) runs.add(run);
  }
  return runs;
}

/// The closing run for each possible prose opener. HTML scanners consult it
/// only when their own cursor is outside the preceding card.
Map<int, int> tavernCodeRunEnds(String source) => _closingRuns(source, _proseRuns(source, _preservedBlock));

Map<int, int> _closingRuns(String source, List<RegExpMatch> runs) {
  final next = <int, int>{};
  final ends = <int, int>{};
  for (final run in runs.reversed) {
    if (source.codeUnitAt(run.start) == 10) {
      next.clear();
      continue;
    }
    final width = run.end - run.start;
    if (next[width] case final end?) ends[run.start] = end;
    // An escaped first backtick leaves the rest free to open a span.
    if (width > 1) {
      if (next[width - 1] case final end?) ends[run.start + 1] = end;
    }
    next[width] = run.end;
  }
  return ends;
}

/// A backslash escapes the first tick, leaving any remaining ticks free.
int tavernCodeStart(String source, int run) {
  var slash = run;
  while (slash > 0 && source.codeUnitAt(slash - 1) == 92) {
    slash--;
  }
  return run + ((run - slash) % 2);
}

const tavernVoidTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

List<TavernCodeSpan> tavernCodeSpans(String source, {bool Function(String) preserveElement = _preservedBlock}) {
  if (!source.contains('`')) return const [];
  return _spans(source, _proseRuns(source, preserveElement));
}

List<TavernCodeSpan> _spans(String source, List<RegExpMatch> runs, {List<_Range> elements = const []}) {
  late final closers = _closingRuns(source, runs);
  final spans = <TavernCodeSpan>[];
  var pos = 0;
  var element = 0;
  for (final run in runs) {
    // A completed HTML element encountered in prose owns its internal ticks.
    // An opening tag already consumed by a code span belongs to that span.
    while (element < elements.length && elements[element].start < run.start) {
      final range = elements[element++];
      if (range.start >= pos) pos = range.end;
    }
    if (run.start < pos || source.codeUnitAt(run.start) == 10) continue;
    final start = tavernCodeStart(source, run.start);
    if (start == run.end) continue;
    if (closers[start] case final end?) {
      spans.add((start: start, contentStart: run.end, end: end));
      pos = end;
    }
  }
  return spans;
}

/// Determine whether an opening tag is itself being cited before pairing it
/// with an HTML closing tag. The lexical pass treats attributes as indivisible
/// but does not give a tag ownership of later Markdown. A lone quoted tag or
/// an opening and closing mentioned in separate code spans are examples.
Set<int> _citedOpenings(String source, bool Function(String) preserve) {
  final tokens = _markup.allMatches(source).toList();
  final runs = _uncoveredRuns(source, [for (final tag in tokens) (start: tag.start, end: tag.end)]);
  final openings = <int>{};
  final candidates = <int>{};
  final closings = <int>{};
  final elements = _htmlRanges(source, preserve, citations: false);
  var cursor = 0;
  for (final code in _spans(source, runs, elements: elements)) {
    final bodyEnd = code.end - (code.contentStart - code.start);
    while (cursor < tokens.length && tokens[cursor].start < code.contentStart) {
      cursor++;
    }
    final first = cursor;
    while (cursor < tokens.length && tokens[cursor].end <= bodyEnd) {
      cursor++;
    }
    if (cursor == first) continue;
    var left = tokens[first].start, right = tokens[cursor - 1].end;
    while (left > code.contentStart && _codeSpace(source.codeUnitAt(left - 1))) {
      left--;
    }
    while (right < bodyEnd && _codeSpace(source.codeUnitAt(right))) {
      right++;
    }
    // An entire, balanced element belongs together. Only tags which would
    // have to pair outside the citation can swallow independent prose.
    final unmatched = <String, List<int>>{};
    for (var j = first; j < cursor; j++) {
      final tag = tokens[j];
      final name = tag[2]?.toLowerCase();
      if (name == null || tavernVoidTags.contains(name)) continue;
      if (tag[1] == '/') {
        final local = unmatched[name];
        if (local != null && local.isNotEmpty) {
          local.removeLast();
        } else if (left == code.contentStart || right < bodyEnd) {
          closings.add(tag.start);
        }
      } else if (!source.startsWith('/>', tag.end - 2)) {
        (unmatched[name] ??= []).add(tag.start);
      }
    }
    for (final tag in unmatched.entries) {
      for (final start in tag.value) {
        if (first + 1 == cursor && left == code.contentStart && right == bodyEnd) {
          openings.add(start);
        } else if (left > code.contentStart || right == bodyEnd) {
          candidates.add(start);
        }
      }
    }
  }
  if (candidates.isEmpty || closings.isEmpty) return openings;
  final pending = <String, List<int>>{};
  for (final tag in tokens) {
    final name = tag[2]?.toLowerCase();
    if (name == null || tavernVoidTags.contains(name)) continue;
    if (tag[1] != '/') {
      if (!source.startsWith('/>', tag.end - 2)) (pending[name] ??= []).add(tag.start);
    } else {
      final starts = pending[name];
      if (starts == null || starts.isEmpty) continue;
      final start = starts.removeLast();
      if (candidates.contains(start) && closings.contains(tag.start)) openings.add(start);
    }
  }
  return openings;
}

bool _codeSpace(int c) => c == 32 || c == 9 || c == 10 || c == 13;

final _fenceStart = RegExp(_fenceOpen, multiLine: true);
const _htmlBlocks = {
  'article',
  'blockquote',
  'button',
  'canvas',
  'center',
  'details',
  'div',
  'figure',
  'form',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'object',
  'ol',
  'p',
  'section',
  'svg',
  'table',
  'ul',
  'audio',
  'video',
};

/// Find fence openers in prose. Looking for their closing line only after
/// the opener is eligible keeps a fence-like line inside a card from
/// consuming a later paragraph or a real fence after the card.
Iterable<Match> tavernProseFences(String source, {bool streaming = false}) sync* {
  if (!source.contains('```') && !source.contains('~~~')) return;
  final tags = _htmlRanges(source, _preservedBlock);
  final pattern = streaming ? tavernStreamFence : tavernFence;
  var pos = 0;
  var tag = 0;
  var through = 0;
  while (pos < source.length) {
    final line = _fenceStart.allMatches(source, pos).firstOrNull;
    if (line == null) break;
    while (tag < tags.length && tags[tag].start <= line.start) {
      if (tags[tag].end > through) through = tags[tag].end;
      tag++;
    }
    if (line.start < through) {
      pos = through;
      continue;
    }
    final fence = pattern.matchAsPrefix(source, line.start);
    if (fence == null) {
      pos = line.end;
      continue;
    }
    yield fence;
    pos = fence.end;
    // Literal tags within this fence cannot own the next prose opener.
    while (tag < tags.length && tags[tag].start < pos) {
      tag++;
    }
  }
}

/// Component preparation sees whole messages, including fenced code. Each
/// fence protects its own markup and starts a fresh paragraph for inline runs.
List<({int start, int end})> tavernLiteralRanges(String source) {
  final ranges = <_Range>[];
  var at = 0;
  void prose(int end) {
    final part = at == 0 && end == source.length ? source : source.substring(at, end);
    for (final span in tavernCodeSpans(part)) {
      ranges.add((start: at + span.start, end: at + span.end));
    }
  }

  for (final fence in tavernProseFences(source, streaming: true)) {
    prose(fence.start);
    ranges.add((start: fence.start, end: fence.end));
    at = fence.end;
  }
  prose(source.length);
  return ranges;
}

/// Normalized code text in the canvas's HTML. Preserve existing single-line
/// single-backtick formatting, and CommonMark's padding for longer delimiters.
String tavernCodeText(String source, TavernCodeSpan span) {
  final width = span.contentStart - span.start;
  final raw = source.substring(span.contentStart, span.end - width);
  if (width == 1 && !raw.contains('\n')) return raw;
  final text = raw.replaceAll('\n', ' ');
  return text.startsWith(' ') && text.endsWith(' ') && text.trim().isNotEmpty
      ? text.substring(1, text.length - 1)
      : text;
}

/// Keep complete elements as authored while rendering backtick examples in
/// the prose that can follow or separate them on the same line.
String tavernHtmlBlockCode(String text) {
  final spans = tavernCodeSpans(text, preserveElement: (_) => true);
  if (spans.isEmpty) return text;
  final out = StringBuffer();
  var at = 0;
  for (final span in spans) {
    out.write(text.substring(at, span.start));
    final code = tavernCodeText(text, span).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    out.write('<code>$code</code>');
    at = span.end;
  }
  return (out..write(text.substring(at))).toString();
}
