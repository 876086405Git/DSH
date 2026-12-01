import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the byte-stable goal prefix precedes changing steps and the last two full screens', () {
    final initial = PhoneOperatorScreen('屏幕 s1 · A\n  [1] 第一');
    final next = PhoneOperatorScreen('屏幕 s2 · B\n  [1] 第二');
    final last = PhoneOperatorScreen('屏幕 s3 · C\n  [1] 第三');
    final context = PhoneOperatorContext('目标\n{"hint":"屏幕也能写 JSON"}', '提示', initial);
    final first = context.takeModelInput();
    final prefix = first.substring(0, first.indexOf('"steps"'));
    expect(prefix, contains('"goal"'));
    expect(prefix, contains('"hint"'));
    context.record('打开 → done', next);
    context.record('点击 → done', last);
    expect(context.takeModelInput().substring(0, prefix.length), prefix);
    final payload = jsonDecode(context.takeModelInput()) as Map;
    expect(payload['screens'], [next.text, last.text]);
    expect(payload['steps'], ['打开 → done', '点击 → done']);
    expect(context.takeModelInput(), isNot(contains('第一')));
  });

  test('background element prefixes retain exact evidence and normalize only the new marker', () {
    final original = PhoneOperatorScreen('屏幕 b20 · 后台屏 · App\n中部\n  [1] 按钮 首页\n  ⚠ [2] 按钮 已发送');
    final fresh = PhoneOperatorScreen('屏幕 b21 · 后台屏 · App\n中部\n  + [1] 按钮 首页\n  + ⚠ [2] 按钮 已发送');
    expect(fresh.verifyEvidence(['+ [1] 按钮 首页', '+ ⚠ [2] 按钮 已发送']), ['  + [1] 按钮 首页', '  + ⚠ [2] 按钮 已发送']);
    expect(original.verifyEvidence(['⚠ [2] 按钮 已发送']), ['  ⚠ [2] 按钮 已发送']);
    expect(fresh.identity, original.identity);
    expect(fresh.identity, isNot(PhoneOperatorScreen(fresh.text.replaceFirst('b21', 's21')).identity));
    expect(fresh.identity, isNot(PhoneOperatorScreen(fresh.text.replaceFirst('⚠ ', '')).identity));
  });

  test('evidence must quote whole current element rows, never headers or tool status', () {
    final screen = PhoneOperatorScreen('屏幕 s2 · A\n操作成功\n中部\n  +⚠[2] 按钮 已发送');
    for (final bad in ['屏幕 s2 · A', '操作成功', '中部', '已发送', '[2] 按钮 已发送', '']) {
      expect(screen.verifyEvidence([bad]), isNull);
    }
    expect(screen.verifyEvidence(['+⚠[2] 按钮 已发送']), ['  +⚠[2] 按钮 已发送']);
  });
}
