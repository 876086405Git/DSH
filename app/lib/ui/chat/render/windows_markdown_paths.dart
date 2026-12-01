import 'package:gpt_markdown/plusparse/entities.dart' show decodeEntities;
import 'package:gpt_markdown/plusparse/plusparse.dart';
import 'package:gpt_markdown/plusparse/scanner.dart' show isAsciiPunctuation;

final _driveTarget = RegExp(r'\][(:][ \t]*<?[A-Za-z]:\\');
final _destinationStart = RegExp(r'(?:\[((?:\\[^\r\n]|[^\[\]\\\r\n]){1,999})\]:|\]\()[ \t]*(<)?[A-Za-z]:\\');

// Normalizing a delimiter inside math or inline code could change which
// Markdown container owns the candidate. Leave those ambiguous paths alone.
const _ambiguousSeparators = [r'\\', r'\$', r'\`', r'\]', r'\)'];

final _invalidFilename = RegExp(r'[<>:"|?*\x00-\x1f]');

bool mayContainWindowsMarkdownTarget(String text) => text.contains(r':\') && _driveTarget.hasMatch(text);

/// A backslash before punctuation is removed inside a Markdown destination.
/// Once that happens, the image builder cannot distinguish two different files.
/// Match only complete drive paths, then ask the renderer's parser which raw
/// ranges actually supply destinations. Code and prose can contain identical text.
String normalizeWindowsMarkdownPaths(String text, {required String Function(String) prepare, MarkdownHtml? html}) {
  if (!mayContainWindowsMarkdownTarget(text)) return text;
  final directory = 'dshwindowsmarkdownprobe${text.length}x';
  // A literal or entity-encoded URL supplied by the author must never stand in
  // for one of our marked ranges.
  if (decodeEntities(text).contains(directory)) return text;
  final probe = StringBuffer();
  final candidates = <({int start, int end, String path, String marked, String? reference})>[];
  var copied = 0;
  final starts = _destinationStart.allMatches(text).toList();
  for (var index = 0; index < starts.length; index++) {
    final match = starts[index];
    // A second drive opener cannot belong to the first Windows filename.
    // An incomplete example must not consume a later candidate on the line.
    final limit = index + 1 < starts.length ? starts[index + 1].start : text.length;
    final start = match.end - 3;
    final angle = match[2] != null;
    var depth = 0;
    var end = match.end;
    while (end < limit) {
      final c = text.codeUnitAt(end);
      if (c == 10 || c == 13) break;
      if (angle) {
        if (c == 60 || c == 62) break; // < or >
      } else {
        if (c <= 32 || (c == 41 && depth == 0)) break;
        if (c == 40) depth++;
        if (c == 41) depth--;
      }
      end++;
    }
    if (end == limit && limit < text.length) continue;
    if (depth != 0 || (angle && !text.startsWith('>', end)) || (match[1] == null && end == text.length)) {
      continue;
    }
    final raw = text.substring(start, end);
    if (raw.endsWith(r'\') || _ambiguousSeparators.any(raw.contains)) continue;
    if (_invalidFilename.hasMatch(raw.substring(3))) continue;
    // The snapshot key includes the exact path. Shield only the separators
    // Markdown would eat. Its entity decoder restores their original spelling.
    final path = raw.replaceAllMapped(r'\', (slash) => isAsciiPunctuation(raw.codeUnitAt(slash.end)) ? '&#92;' : r'\');
    if (path == raw) continue;
    final marked = '${path.substring(0, 2)}/$directory${candidates.length}${path.substring(2)}';
    candidates.add((start: start, end: end, path: path, marked: decodeEntities(marked), reference: match[1]));
    probe.write(text.substring(copied, start));
    probe.write(marked);
    copied = end;
  }
  if (candidates.isEmpty) return text;
  probe.write(text.substring(copied));
  final markdown = prepare(probe.toString());
  final definitions = MarkdownDefinitions.collect(markdown, html: html);
  final document = Plusparse.parse(markdown, definitions: definitions, html: html);
  final targets = _linkTargets(document);
  final result = StringBuffer();
  copied = 0;
  for (final candidate in candidates) {
    final reference = candidate.reference;
    if (!targets.contains(candidate.marked) &&
        (reference == null || definitions.link(reference)?.url != candidate.marked)) {
      continue;
    }
    result.write(text.substring(copied, candidate.start));
    result.write(candidate.path);
    copied = candidate.end;
  }
  if (copied == 0) return text;
  result.write(text.substring(copied));
  return result.toString();
}

Set<String> _linkTargets(MdDocument document) {
  final targets = <String>{};
  final pending = [...document.children];
  while (pending.isNotEmpty) {
    switch (pending.removeLast()) {
      case MdImage(:final url):
        targets.add(url);
      case MdLink(:final url, :final autolink, :final children):
        if (!autolink) targets.add(url);
        pending.addAll(children);
      case MdParagraph(:final children) ||
          MdHeading(:final children) ||
          MdBlockQuote(:final children) ||
          MdBold(:final children) ||
          MdItalic(:final children) ||
          MdStrike(:final children) ||
          MdUnderline(:final children) ||
          MdSuperscript(:final children) ||
          MdSubscript(:final children) ||
          MdHighlight(:final children) ||
          MdCheckbox(:final children) ||
          MdRadio(:final children) ||
          MdCustomBlock(data: HtmlElementData(:final children)):
        pending.addAll(children);
      case MdUnorderedList(:final items) || MdOrderedList(:final items):
        for (final item in items) {
          pending.addAll(item.children);
        }
      case MdTable(:final header, :final rows):
        for (final row in [header, ...rows]) {
          for (final cell in row.cells) {
            pending.addAll(cell.content);
          }
        }
      case MdFootnoteDefinitions(:final footnotes):
        for (final note in footnotes) {
          pending.addAll(note.children);
        }
      default:
        break;
    }
  }
  return targets;
}
