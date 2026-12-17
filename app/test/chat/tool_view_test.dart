import 'dart:convert';

import 'package:dsh_app/ui/chat/render/ansi_text.dart';
import 'package:dsh_app/ui/chat/render/diff_view.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sample_chat.dart';

void main() {
  test('bash shows its command; file tools show a workspace-relative path', () {
    final bash = ToolView.of(tool('a', 'bash', {'command': 'flutter  test\n  --x'}));
    expect(bash.verb, '运行');
    expect(bash.summary, 'flutter test --x');
    expect(bash.summaryIsCode, isTrue);

    final read = ToolView.of(tool('b', 'read', {'file_path': '/root/workspace/app/lib/main.dart'}));
    expect(read.verb, '读取');
    expect(read.summary, 'app/lib/main.dart');
  });

  test('command is recovered from arguments that are still streaming', () {
    const partial = ToolChatItem(
      callId: 'c',
      name: 'bash',
      arguments: '{"command": "echo \\"hi\\" && ls -',
      status: ToolStatus.streaming,
    );
    final view = ToolView.of(partial);
    expect(view.args, isNull);
    expect(view.command, 'echo "hi" && ls -');
  });

  test('arguments are parsed once they can be a whole object, and only then', () {
    ToolView view(String arguments) =>
        ToolView.of(ToolChatItem(callId: 'c', name: 'bash', arguments: arguments, status: ToolStatus.streaming));
    // Every prefix of a streamed object: parsed exactly when jsonDecode would give a map.
    const whole = '{"command": "ls", "options": {"all": true, "depth": 2}, "tags": ["a"]} \n';
    for (var end = 0; end <= whole.length; end++) {
      final prefix = whole.substring(0, end);
      Object? decoded;
      try {
        decoded = jsonDecode(prefix);
      } on FormatException {
        decoded = null;
      }
      expect(view(prefix).args, decoded is Map<String, Object?> ? decoded : isNull, reason: prefix);
    }
    expect(view('[1, 2]').args, isNull);
    expect(view('{"a": 1} ').args, isNull, reason: 'not JSON whitespace');
    expect(view(' {"a": 1}\t').args, {'a': 1});
  });

  test('the Android sandbox refusal is recognised', () {
    final view = ToolView.of(tool('c', 'bash', {'command': 'ls'}, status: ToolStatus.failed, result: sandboxRefusal));
    expect(view.sandboxBlocked, isTrue);

    final other = ToolView.of(tool('d', 'bash', {'command': 'ls'}, status: ToolStatus.failed, result: 'boom'));
    expect(other.sandboxBlocked, isFalse);
    expect(other.failureText, 'boom');
  });

  test('a grep or glob that could not read part of the tree is incomplete', () {
    // DSH 0.3 keeps the matches and appends ripgrep's diagnostics and this note.
    const partial =
        'src/a.dart:3:hit\n\nrg: ./private: Permission denied (os error 13)\n\n'
        '(Incomplete result: ripgrep reported an error for part of this search, so some results are missing.)';
    expect(ToolView.of(tool('e', 'grep', {'pattern': 'hit'}, result: partial)).searchIncomplete, isTrue);
    expect(ToolView.of(tool('f', 'glob', {'pattern': '**/*.dart'}, result: partial)).searchIncomplete, isTrue);
    expect(ToolView.of(tool('g', 'grep', {'pattern': 'hit'}, result: 'src/a.dart:3:hit')).searchIncomplete, isFalse);
    expect(ToolView.of(tool('h', 'bash', {'command': 'cat x'}, result: partial)).searchIncomplete, isFalse);
    // Shown without the note for the model; ripgrep's own line stays.
    expect(
      ToolView.of(tool('i', 'grep', {'pattern': 'hit'}, result: partial)).shownResultText,
      'src/a.dart:3:hit\n\nrg: ./private: Permission denied (os error 13)',
    );
    expect(ToolView.of(tool('j', 'bash', {'command': 'cat x'}, result: partial)).shownResultText, partial);
  });

  test('edit diff comes from result meta, else from the arguments', () {
    final fromMeta = ToolView.of(
      tool(
        'e',
        'edit',
        {'file_path': 'a.dart', 'old_string': 'x', 'new_string': 'y'},
        meta: {
          'diffs': [
            {'path': 'a.dart', 'oldText': 'a\nb\nc', 'newText': 'a\nB\nc\nd'},
          ],
        },
      ),
    );
    expect(fromMeta.diffCounts, (added: 2, removed: 1));

    final fromArgs = ToolView.of(tool('f', 'edit', {'file_path': 'a.dart', 'old_string': 'x', 'new_string': 'y\nz'}));
    expect(fromArgs.diffCounts, (added: 2, removed: 1));
    expect(fromArgs.diff!.first.kind, DiffLineKind.del);
  });

  test('read window comes from meta lines or the numbered result text', () {
    final fromText = ToolView.of(
      tool(
        'r',
        'read',
        {'file_path': '/root/workspace/main.py'},
        result:
            '<path>main.py</path>\n<content>\n7: import os\n8: print(1)\n\n'
            '(End of file - total 8 lines)\n</content>',
      ),
    );
    final window = fromText.readWindow!;
    expect(window.firstLine, 7);
    expect(window.code, 'import os\nprint(1)');
    expect(window.language, 'python');
  });

  test('the view is reused while its inputs are unchanged', () {
    final item = tool('a', 'bash', {'command': 'ls'}, result: 'x');
    final first = ToolView.of(item);
    expect(ToolView.of(item, first), same(first));
    final changed = tool('a', 'bash', {'command': 'ls -la'}, result: 'x');
    expect(ToolView.of(changed, first), isNot(same(first)));
  });

  test('ANSI parsing colours SGR runs and strips other escapes', () {
    final palette = List.generate(16, (i) => Color(0xFF000000 + i));
    final span = parseAnsi('\x1B]0;title\x07\x1B[2Kplain \x1B[31mred\x1B[0m done', const TextStyle(), palette);
    expect(span.toPlainText(), 'plain red done');
    final red = (span.children!).cast<TextSpan>().firstWhere((s) => s.text == 'red');
    expect(red.style!.color, palette[1]);
    expect(stripAnsi('\x1B[1mbold\x1B[0m'), 'bold');
  });

  test('work in a room is told by what was done', () {
    (String, String) row(Map<String, Object?> args) {
      final view = ToolView.of(tool('w${args.hashCode}', 'peers_work', args));
      return (view.verb, view.summary);
    }

    expect(
      row({
        'title': '登录重构',
        'with': ['codex'],
      }),
      ('拉了一个群', '登录重构'),
    );
    expect(
      row({
        'add': [
          {'title': '补测试'},
          {'title': '改超时'},
        ],
      }),
      ('列出要做的事', '补测试 · 改超时'),
    );
    expect(row({'done': '**修好了**\n细节'}), ('做完一件事', '修好了'));
    expect(row({}), ('看看群里的任务', ''));
  });
}
