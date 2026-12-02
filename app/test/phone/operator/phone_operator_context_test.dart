import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a changing capture timestamp alone cannot reset the revisit or failed-expectation identity', () {
    const oldTime = '截图时间：12:00:00（系统截图时间戳，设备时钟）。';
    const newTime = '截图时间：12:00:01（系统截图时间戳，设备时钟）。';
    final old = PhoneOperatorScreen('屏幕 s1 · Example\n  [1] 文本 页面\n$oldTime');
    final next = PhoneOperatorScreen('屏幕 s2 · Example\n  [1] 文本 页面\n$newTime');
    expect(old.identity, next.identity);
    expect(next.verifyEvidence([newTime]), isNull);
    expect(
      PhoneOperatorScreen('屏幕 s2 · Example\n  [1] 文本 $oldTime').identity,
      isNot(PhoneOperatorScreen('屏幕 s2 · Example\n  [1] 文本 $newTime').identity),
    );
  });

  test('identity retains plus signs inside labels and OCR text', () {
    for (final id in ['s1', 'b1']) {
      final before = PhoneOperatorScreen('屏幕 $id · App\n  [1] 文本 C + [2] D');
      final after = PhoneOperatorScreen('屏幕 $id · App\n  [1] 文本 C [2] D');
      expect(before.identity, isNot(after.identity));
    }
    final background = PhoneOperatorScreen('屏幕 b1 · App\n  [1] 文本 C   +[2] D');
    expect(background.identity, isNot(PhoneOperatorScreen(background.text.replaceFirst('+', '')).identity));
    final ocr = PhoneOperatorScreen('屏幕 s1 · App\nV1 "C   +[2] D" point=(1,2)');
    expect(ocr.identity, isNot(PhoneOperatorScreen(ocr.text.replaceFirst('+', '')).identity));
  });

  test('identity normalizes native new markers on joined foreground element rows', () {
    final before = PhoneOperatorScreen('屏幕 s1 · App\n中部\n  [1] 标签 综合   ⚠[2] 标签 距离');
    final after = PhoneOperatorScreen('屏幕 s2 · App\n中部\n  +[1] 标签 综合   +⚠[2] 标签 距离');
    expect(after.identity, before.identity);
  });

  test('recording a skipped step retains the two original observations', () {
    final first = PhoneOperatorScreen('屏幕 s1 · First\n  [1] 第一');
    final second = PhoneOperatorScreen('屏幕 s2 · Second\n  [1] 第二');
    final context = PhoneOperatorContext('目标', null, first);
    context.record('tap → done', second);
    context.record('tap → skipped', second);
    final payload = jsonDecode(context.takeModelInput()) as Map;
    expect(payload['screens'], [first.text, second.text]);
    expect(payload['steps'], ['tap → done', 'tap → skipped']);
  });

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
