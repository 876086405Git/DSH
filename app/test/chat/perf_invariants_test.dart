import 'dart:convert';

import 'package:dsh_app/state/phone_thought.dart';
import 'package:dsh_app/state/run_pulse.dart';
import 'package:dsh_app/state/session_modes.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_reply.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

DshEvent _ev(int seq, String type, Map<String, Object?> data) => parseFollowFrame('s', {
  'type': 'event',
  'event': {'seq': seq, 'time': 1700000000000 + seq * 10, 'type': type, 'data': data},
});

void main() {
  test('foldSessionModes caches incremental appends and invalidates on epoch or projection changes', () {
    final transcript = ChatTranscript();
    transcript.apply(_ev(1, 'permission/preset', {'preset': 'read-only'}));
    transcript.apply(_ev(2, 'plan/mode', {'active': true}));
    const proj0 = SessionProjections(0, {});
    expect(foldSessionModes(proj0, transcript.events), const SessionModes(preset: 'read-only', plan: true));

    // Strict append updates incrementally.
    transcript.apply(_ev(3, 'permission/preset', {'preset': 'auto'}));
    expect(foldSessionModes(proj0, transcript.events), const SessionModes(preset: 'auto', plan: true));
    transcript.apply(_ev(4, 'plan/mode', {'active': false}));
    expect(foldSessionModes(proj0, transcript.events), const SessionModes(preset: 'auto'));

    // Higher asOfSeq skips earlier events cleanly.
    const proj3 = SessionProjections(3, {
      'permissions': {'currentValue': 'workspace-write'},
      'plan': {'active': true},
    });
    expect(foldSessionModes(proj3, transcript.events), const SessionModes(preset: 'workspace-write'));

    // Overwriting an older seq bumps epoch and invalidates cached fold.
    transcript.apply(_ev(3, 'permission/preset', {'preset': 'danger-full-access'}));
    expect(foldSessionModes(proj0, transcript.events), const SessionModes(preset: 'danger-full-access'));
  });

  test('phoneThoughtOf backwards scan matches paragraph edge cases', () {
    final u = UserChatItem(seq: 1, time: DateTime(2026), text: 'go', images: const [], files: const []);
    AssistantChatItem say(String text) => AssistantChatItem(id: 'a1', text: text, reasoning: '');
    expect(phoneThoughtOf([u, say('   \n\n  ')]), isNull);
    expect(phoneThoughtOf([u, say('A\r\n\r\nB')]), 'B');
    expect(phoneThoughtOf([u, say('A\n   \t\nB\nC\n\n   ')]), 'B C');
    expect(phoneThoughtOf([u, say('First\n\n\n\n- **Second** line')]), 'Second line');
    expect(phoneThoughtOf([u, say('First\n\n```sh\necho hi\n```\n  ')]), isNull);
    expect(phoneThoughtOf([u, say('\n- Single')]), 'Single');
  });

  test('TokenRateMeter running sum stays exact across compaction and clear', () {
    final t0 = DateTime(2026, 1, 1, 12);
    DateTime at(int ms) => t0.add(Duration(milliseconds: ms));
    final meter = TokenRateMeter();
    // Feed 200 samples (> 64 compaction threshold) at 10 tokens per 50 ms = 200 tok/s.
    for (var i = 0; i < 200; i++) {
      final now = at(i * 50);
      meter.add(now, 10);
      final rate = meter.rateAt(now);
      if (i >= 60) {
        // 2.5s window holds 51 samples (inclusive of boundary) = 510 tokens / 2.5s = 204 tok/s.
        expect(rate, closeTo(510 / 2.5, 1e-6));
      }
    }
    expect(meter.rateAt(at(200 * 50 + 2000)), 0);
    meter.clear();
    expect(meter.lastAt, isNull);
    expect(meter.rateAt(at(200 * 50 + 2100)), 0);
  });

  test('ToolView arg fast path and summary capping preserve semantics and UTF-16 surrogates', () {
    // Key literal appears inside an earlier string value before the real JSON key.
    const partial = ToolChatItem(
      callId: 'c1',
      name: 'write',
      arguments: '{"note":"see \\"file_path\\" later","file_path":"/root/workspace/a.dart","content":"',
      status: ToolStatus.streaming,
    );
    final view = ToolView.of(partial);
    expect(view.arg('file_path'), '/root/workspace/a.dart');
    expect(view.summary, 'a.dart');

    // Huge command with surrogate pair right across the 512-char cap never produces invalid UTF-16.
    final hugeCmd = '${'a' * 511}\u{1F680} trailing ${'b' * 5000}';
    final bash = ToolView.of(
      ToolChatItem(
        callId: 'c2',
        name: 'bash',
        arguments: jsonEncode({'command': hugeCmd}),
        status: ToolStatus.succeeded,
      ),
    );
    expect(bash.summary.length, lessThanOrEqualTo(512));
    expect(bash.summary.codeUnitAt(bash.summary.length - 1), isNot(inInclusiveRange(0xD800, 0xDBFF)));
  });

  test('dshUiStateFor backwards scan matches tail draft and earlier history messages', () {
    final items = <ChatItem>[
      for (var i = 0; i < 20; i++) ...[
        UserChatItem(seq: i * 2 + 1, time: DateTime(2026), text: 'u$i', images: const [], files: const []),
        AssistantChatItem(id: 'a${i * 2 + 2}', seq: i * 2 + 2, text: 'reply $i', reasoning: ''),
      ],
      const AssistantChatItem(id: 'dlive', text: 'streaming...', reasoning: '', streaming: true),
    ];
    expect(dshUiStateFor(items: items, messageId: 'dlive', running: true), DshUiState.running);
    expect(dshUiStateFor(items: items, messageId: 'a2', running: true), DshUiState.expired);
    expect(dshUiStateFor(items: items, messageId: 'missing', running: false), DshUiState.expired);
  });

  test('normalizedLanguage uses registered set identically for aliases and unknown names', () {
    expect(normalizedLanguage('ts'), 'typescript');
    expect(normalizedLanguage('DART'), 'dart');
    expect(normalizedLanguage('not-a-real-lang'), isNull);
    expect(normalizedLanguage('  '), isNull);
  });
}
