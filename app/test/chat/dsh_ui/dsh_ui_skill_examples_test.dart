// What teaches the model to write visual replies: the dsh-go-visual skill
// (assets/skills/dsh-go-visual/) and the short always-on 「可视化回复」 section
// that GuestSetup.kt, EngineChannel.swift and RuntimeController.ets each write
// into AGENTS.md. A model copies the cards it is shown, so every ```dsh-ui
// card in them must parse with no issue at all; the three hand-kept copies of
// the section must say the same thing and send the model to the skill.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

const _skillDir = 'assets/skills/dsh-go-visual';
const _kotlin = 'android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/GuestSetup.kt';
const _swift = 'ios/Runner/EngineChannel.swift';
const _arkts = 'ohos/entry/src/main/ets/runtime/RuntimeController.ets';

final _card = RegExp(r'^```dsh-ui\r?\n([\s\S]*?)\r?\n```\s*$', multiLine: true);

Future<String> _readAsset(String key) => File(key).readAsString();

/// Every ```dsh-ui card in [text] parses cleanly, within the size the prompt
/// asks for, root keys in streaming order. Returns how many there were.
int _expectCleanCards(String text, String where) {
  var count = 0;
  for (final match in _card.allMatches(text)) {
    count++;
    final source = match.group(1)!;
    final at = '$where, card $count';
    final parsed = parseDshUi(source);
    expect(parsed, isA<DshUiParsed>(), reason: '$at: $parsed');
    final view = (parsed as DshUiParsed).view;
    expect(view.issues, isEmpty, reason: '$at: ${view.issues}');
    expect(view.nodes.whereType<DshUiPlaceholder>(), isEmpty, reason: at);
    expect(view.truncated, isFalse, reason: at);
    final limit = view.live == null ? DshUiLimits.softBytes : 8192;
    expect(utf8.encode(source).length, lessThanOrEqualTo(limit), reason: at);
    // The order the skill teaches: the card shows while it is written.
    final keys = (jsonDecode(source) as Map<String, Object?>).keys.toList();
    expect(keys.last, 'children', reason: at);
    expect(keys.indexOf('type'), lessThanOrEqualTo(keys.contains('v') ? 1 : 0), reason: at);
  }
  return count;
}

/// The text of the zh section in each platform file, as lines.
List<String> _kotlinSection(String name) {
  final source = File(_kotlin).readAsStringSync();
  final start = source.indexOf('private val $name = ');
  final end = source.indexOf('.trimMargin()', start);
  expect(start, greaterThanOrEqualTo(0), reason: name);
  // `|text`, with the string's own quotes around the first and last lines.
  final margin = RegExp(r'^\s*(?:""")?\s*\|(.*?)(?:"""\)?)?$');
  return _trimBlank([
    for (final line in source.substring(start, end).split('\n'))
      if (margin.firstMatch(line) case final m?) m.group(1)!,
  ]);
}

List<String> _swiftSection() {
  final lines = File(_swift).readAsStringSync().split('\n');
  final open = lines.indexWhere((l) => l.trim() == 'if visualReplies {') + 1;
  expect(lines[open].trim(), 'text += """');
  final close = lines.indexWhere((l) => l.trim() == '"""', open + 1);
  final indent = lines[close].indexOf('"""');
  return _trimBlank([
    for (final line in lines.sublist(open + 1, close)) line.length <= indent ? line.trim() : line.substring(indent),
  ]);
}

List<String> _arktsSection() {
  final source = File(_arkts).readAsStringSync();
  final start = source.indexOf('if (visual) text += ');
  final end = source.indexOf(';\n', start);
  final literal = RegExp(r"'((?:[^'\\]|\\.)*)'");
  final text = [
    for (final m in literal.allMatches(source.substring(start, end)))
      m.group(1)!.replaceAllMapped(RegExp(r'\\(.)'), (e) => e.group(1) == 'n' ? '\n' : e.group(1)!),
  ].join();
  return _trimBlank(text.split('\n'));
}

List<String> _trimBlank(List<String> lines) {
  final out = [...lines];
  while (out.isNotEmpty && out.first.trim().isEmpty) {
    out.removeAt(0);
  }
  while (out.isNotEmpty && out.last.trim().isEmpty) {
    out.removeLast();
  }
  return out;
}

void main() {
  group('the dsh-go-visual skill', () {
    test('ships every file in its manifest as a managed skill', () async {
      final manifest = jsonDecode(File('$_skillDir/manifest.json').readAsStringSync()) as Map;
      final files = (manifest['files'] as Map).cast<String, String>();
      final onDisk = {for (final f in Directory(_skillDir).listSync()) f.uri.pathSegments.last}
        ..remove('manifest.json');
      expect(files.keys.toSet(), onDisk);

      final bundle = await loadUiSkillBundle(_readAsset, visualSkillName);
      expect(bundle.name, 'dsh-go-visual');
      final skill = bundle.skillMd;
      expect(skill.split('\n').first, '---', reason: 'DSH ignores a skill whose first line is not ---');
      expect(RegExp(r'^name: dsh-go-visual$', multiLine: true).hasMatch(skill), isTrue);
      expect(RegExp(r'^description: \S', multiLine: true).hasMatch(skill), isTrue);
      expect(RegExp(r'^whenToUse: \S', multiLine: true).hasMatch(skill), isTrue);
      expect(isManagedUiSkill(skill), isTrue);
      // Each reference SKILL.md links to is installed where the link points.
      for (final link in RegExp(r'\]\((references/[^)]+)\)').allMatches(skill)) {
        expect(bundle.files.keys, contains(link.group(1)), reason: link.group(0));
      }
    });

    test('every chart fragment in the chart reference draws with no issue', () {
      final text = File('$_skillDir/ref-charts.md').readAsStringSync();
      final fragments = RegExp(
        r'^```json\r?\n(\{"type":"chart"[\s\S]*?)\r?\n```\s*$',
        multiLine: true,
      ).allMatches(text).map((m) => m.group(1)!).toList();
      // Five of them are the schedule, funnel, waterfall, box and candle kinds.
      expect(fragments.length, greaterThanOrEqualTo(5));
      for (final (i, fragment) in fragments.indexed) {
        final parsed = parseDshUi('{"type":"stack","children":[$fragment]}');
        expect(parsed, isA<DshUiParsed>(), reason: 'fragment $i: $parsed');
        final view = (parsed as DshUiParsed).view;
        expect(view.issues, isEmpty, reason: 'fragment $i: ${view.issues}');
        expect(view.nodes.whereType<DshUiPlaceholder>(), isEmpty, reason: 'fragment $i');
      }
    });

    test('every card in it parses with no issue', () {
      var total = 0;
      for (final file in Directory(_skillDir).listSync().whereType<File>()) {
        if (!file.path.endsWith('.md')) continue;
        total += _expectCleanCards(file.readAsStringSync(), file.uri.pathSegments.last);
      }
      final examples = _card.allMatches(File('$_skillDir/ref-examples.md').readAsStringSync()).length;
      expect(examples, inInclusiveRange(6, 10));
      expect(total, greaterThanOrEqualTo(examples));
    });
  });

  group('the always-on section', () {
    test('is the same on Android, iOS and HarmonyOS', () {
      final kotlin = _kotlinSection('DSH_UI_SECTION');
      expect(kotlin.first, '## 可视化回复（dsh-ui）');
      expect(_swiftSection(), kotlin);
      expect(_arktsSection(), kotlin);
    });

    test('stays short, sends the model to the skill and its example parses', () {
      for (final (name, lines) in [
        ('DSH_UI_SECTION', _kotlinSection('DSH_UI_SECTION')),
        ('DSH_UI_SECTION_EN', _kotlinSection('DSH_UI_SECTION_EN')),
      ]) {
        final text = lines.join('\n');
        expect(text, contains('`dsh-go-visual`'), reason: name);
        expect(_expectCleanCards(text, name), 1, reason: name);
        // Sent with every request: the full manual lives in the skill.
        expect(text.length, lessThan(name.endsWith('EN') ? 3200 : 1600), reason: '$name: ${text.length}');
      }
    });
  });
}
