import 'dart:async';

import 'package:dsh_app/state/chat_error_text.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cases = <(Object, String)>[
    (const DshTransportException('raw'), '没能连上引擎'),
    (const DshCarrierLostException('raw'), '没能连上引擎'),
    (const DshClosedException(), '没能连上引擎'),
    (TimeoutException('raw'), '没能连上引擎'),
    (const DshHttpException(500, 'raw'), '没能连上引擎'),
    (const DshHttpException(401, 'raw'), '没能通过引擎的验证'),
    (const DshHttpException(403, 'raw'), '没能通过引擎的验证'),
    (const DshCarrierRefusedException('AUTH', 'raw'), '没能通过引擎的验证'),
    for (final (code, reason) in const [
      ('session/not-found', '这个对话已经不在了'),
      ('session/format-unsupported', '当前引擎不兼容此对话格式，请导出诊断包排查'),
      ('session/agent-busy', 'AI 正忙，稍后再试'),
      ('session/writer-held', '这个对话正在别处使用'),
      ('session/model-unavailable', '这个模型现在用不了'),
      ('session/provider-models-unavailable', '这个模型现在用不了'),
      ('session/attachment-invalid', '这个附件发不了'),
      ('session/fork-unavailable', '这里不能分叉'),
      ('agent-preset/invalid', '当前预设里有插件没加载成功'),
      ('agent-preset/not-found', '找不到当前预设'),
      ('agent-preset/no-default', '找不到当前预设'),
      ('FRAME_TOO_LARGE', '图片太大，少选几张再发'),
      ('gateway/method-not-found', '当前引擎版本不支持'),
    ])
      (DshRemoteException(code, 'Exception(raw): boom'), reason),
    (const DshRemoteException('gateway/internal', 'boom'), ''),
    (const DshRemoteException('x', 'boom'), ''),
    (StateError('Exception(raw): boom'), ''),
  ];
  for (var i = 0; i < cases.length; i++) {
    test('maps display error $i without raw details', () {
      final (error, reason) = cases[i];
      final text = chatErrorText(error, action: '提交失败');
      expect(text, reason.isEmpty ? '提交失败' : '提交失败：$reason');
      for (final raw in ['Exception', '(', ':', 'boom']) {
        expect(text, isNot(contains(raw)));
      }
    });
  }

  group('detail', () {
    test('an unrecognized Host error keeps its code and message for the banner', () {
      final error = chatError(
        const DshRemoteException('gateway/internal', 'failed to create session: EACCES /root/workspace'),
        action: '新建对话失败',
      );
      expect(error.text, '新建对话失败');
      expect(error.detail, 'gateway/internal\nfailed to create session: EACCES /root/workspace');
    });

    test('a recognized one keeps them too, with its details', () {
      final error = chatError(
        const DshRemoteException('agent-preset/invalid', 'local-adb-link: failed', {'agentPreset': 'standard'}),
        action: '发送失败',
      );
      expect(error.text, '发送失败：当前预设里有插件没加载成功');
      expect(error.detail, 'agent-preset/invalid\nlocal-adb-link: failed\n{"agentPreset":"standard"}');
    });

    test('a preset the Host no longer has is named (#3685: its plugin did not load)', () {
      final error = chatError(
        const DshRemoteException('agent-preset/not-found', 'Unknown agent preset: ops-ptc', {
          'agentPreset': 'ops-ptc',
          'available': ['standard'],
        }),
        action: '发送失败',
      );
      expect(error.text, '发送失败：找不到预设「ops-ptc」，提供它的插件可能已移除，或和当前引擎版本不兼容');
    });

    test('any other error is its own text', () {
      expect(chatError(StateError('not connected'), action: '新建对话失败').detail, 'Bad state: not connected');
    });
  });

  group('log fields', () {
    test('a Host code of the Host shape is kept for other remote failures', () {
      for (final code in ['gateway/internal', 'agent-preset/invalid', 'session/conflict']) {
        final error = DshRemoteException(code, 'SYNTHETIC_MESSAGE_PRIVATE');
        expect(chatFailureCategory(error), 'remote_other');
        expect(chatFailureCode(error), ' code=$code');
      }
    });

    test('any other code, and every message, stays out', () {
      for (final error in <Object>[
        const DshRemoteException('SYNTHETIC_CODE_PRIVATE', 'SYNTHETIC_MESSAGE_PRIVATE'),
        const DshRemoteException('UPLOAD_LIMIT', 'SYNTHETIC_MESSAGE_PRIVATE'),
        const DshRemoteException('a/b c', 'SYNTHETIC_MESSAGE_PRIVATE'),
        const DshRemoteException('session/writer-held', 'SYNTHETIC_MESSAGE_PRIVATE'),
        const DshTransportException('SYNTHETIC_MESSAGE_PRIVATE'),
        StateError('SYNTHETIC_MESSAGE_PRIVATE'),
      ]) {
        expect(chatFailureCode(error), isEmpty, reason: '$error');
      }
      expect(chatFailureCategory(const DshRemoteException('session/writer-held', '')), 'session_writer_held');
    });
  });
}
