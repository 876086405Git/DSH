import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('completion quotes bind to literal substrings of current native rows', () {
    const row = '  [7] 文本 Order 123 has been saved  ';
    final screen = PhoneOperatorScreen('屏幕 s2 · App\n$row\n[8] 文本 Other');
    expect(screen.verifyEvidence(['123 has been saved']), [row]);
    expect(screen.verifyEvidence([' Order 123 ', '[8] 文本 Other']), [row, '[8] 文本 Other']);
    for (final quote in ['', '   ', '123 has been sent', 'saved\n[8]', '屏幕 s2 · App']) {
      expect(screen.verifyEvidence([quote]), isNull, reason: quote);
    }
    expect(screen.verifyEvidence([]), isNull);
    final clipped = PhoneOperatorScreen('屏幕 s3 · App\n[1] 文本 Order 123 has…');
    expect(clipped.verifyEvidence(['Order 123 has been saved']), isNull);
  });

  test('completion snippets skip negative rows and cite the first qualifying visible label', () {
    const good = '  [3] 文本 消息已发送 12:30';
    final screen = PhoneOperatorScreen('屏幕 s2 · App\n  [1] 文本 已发送：否\n  [2] 文本 发送失败\n$good');
    expect(screen.verifyEvidence(['已发送', '发送']), [good, good]);
    for (final status in ['未发送', '没有发送', '已发送：否', '不发送', '发送失败', '发送取消', '发送错误']) {
      final lone = PhoneOperatorScreen('屏幕 s2 · App\n  [1] 文本 $status');
      expect(lone.verifyEvidence(['发送']), isNull, reason: status);
      expect(lone.verifyEvidence([status]), isNull, reason: status);
      expect(lone.verifyEvidence(['[1] 文本 $status']), isNull, reason: status);
      expect(lone.verifyEvidenceRows(['[9] 文本 $status']), isNull, reason: status);
    }
    for (final status in ['Failed: sent', 'NOT sent', 'sent: no', 'sent error', 'unsent']) {
      final lone = PhoneOperatorScreen('屏幕 s2 · App\n[1] 文本 $status');
      expect(lone.verifyEvidence(['sent']), isNull, reason: status);
      expect(lone.verifyEvidence([status]), isNull, reason: status);
    }
    const note = '[1] 文本 Note sent';
    expect(PhoneOperatorScreen('屏幕 s2 · App\n$note').verifyEvidence(['sent']), [note]);
  });

  test('only labels and values can match an evidence snippet', () {
    const input = '  [12] 输入框 "Order" = "123" · 已聚焦 @120,340';
    const header = '屏幕 s2·App·竖屏·键盘收起·共 1 项（歧义原文加引号）';
    final screen = PhoneOperatorScreen('$header\n$input');
    expect(screen.verifyEvidence(['Order', '123']), [input, input]);
    for (final quote in ['[12]', '输入框', '已聚焦', '340', 'Order" = "123']) {
      expect(screen.verifyEvidence([quote]), isNull, reason: quote);
    }
    const bg = '[1] 文本 Order @[120,340,210,440]';
    expect(PhoneOperatorScreen('屏幕 b3 · App\n$bg').verifyEvidence(['12']), isNull);
    const empty = '[12] 按钮 "" @120,340';
    final onlyMetadata = PhoneOperatorScreen('$header\n$empty');
    expect(onlyMetadata.verifyEvidence(['12']), isNull);
    expect(onlyMetadata.verifyEvidence([empty]), isNull);
    expect(onlyMetadata.verifyEvidenceRows(['[9] 按钮 "" @120,340']), isNull);
    const ocr = 'V12 "Order" point=(120,340)';
    final visual = PhoneOperatorScreen('屏幕 s3 · App\n$ocr');
    expect(visual.verifyEvidence(['Order']), [ocr]);
    expect(visual.verifyEvidence(['12']), isNull);
  });

  test('complete and number-independent evidence keep the matched source row', () {
    const actual = '  [2] 文本 Saved';
    final screen = PhoneOperatorScreen('屏幕 s2 · App\n[1] 文本 "[2] 文本 Saved"\n$actual');
    expect(screen.verifyEvidence(['[2] 文本 Saved']), [actual]);
    expect(screen.verifyEvidenceRows(['[9] 文本 Saved']), [actual]);
  });

  test('number-independent evidence retains complete native rows and their original whitespace', () {
    for (final (actual, predicted) in [
      ('    [12] 文本 Saved  ', ' [1] 文本 Saved '),
      ('  +⚠[12] 按钮 已发送', '+⚠[1] 按钮 已发送'),
      ('  + ⚠ [12] 按钮 已发送', '+ ⚠ [1] 按钮 已发送'),
      ('列表 [12] Orders · 可下滑', '列表 [1] Orders · 可下滑'),
      ('  [12] 文本 A   [13] 文本 B', '[1] 文本 A   [13] 文本 B'),
      ('  [12] 文本 Very long…', '[1] 文本 Very long…'),
    ]) {
      for (final marker in ['', '（歧义原文加引号）']) {
        final screen = PhoneOperatorScreen('屏幕 s2 · App · 竖屏 · 键盘收起 · 共 1 项$marker\n$actual');
        expect(screen.verifyEvidenceRows([predicted]), [actual], reason: predicted);
        expect(screen.verifyEvidence([predicted]), isNull);
      }
    }
  });

  test('number-independent evidence keeps label numbers, JSON quotes, states and suffixes literal', () {
    const actual = '  +⚠[12] 输入框 "Name [4] · saved" = "Alice" · 已聚焦 @20,30';
    final screen = PhoneOperatorScreen('屏幕 s2 · App\n$actual');
    const predicted = '+⚠[1] 输入框 "Name [4] · saved" = "Alice" · 已聚焦 @20,30';
    expect(screen.verifyEvidenceRows([predicted]), [actual]);
    for (final wrong in [
      predicted.replaceFirst('+', ''),
      predicted.replaceFirst('⚠', ''),
      predicted.replaceFirst('输入框', '文本'),
      predicted.replaceFirst('[4]', '[5]'),
      predicted.replaceFirst('"Name [4] · saved"', 'Name [4] · saved'),
      predicted.replaceFirst('Name', r'Na\u006de'),
      predicted.replaceFirst(' = ', '  = '),
      predicted.replaceFirst('Alice', 'Bob'),
      predicted.replaceFirst('已聚焦', '不可用'),
      predicted.replaceFirst('@20,30', '@20,31'),
    ]) {
      expect(screen.verifyEvidenceRows([wrong]), isNull, reason: wrong);
    }
  });

  test('number-independent evidence never binds a later element or part of a row', () {
    final screen = PhoneOperatorScreen('屏幕 s2 · App\n  [4] 文本 A   [5] 文本 B');
    for (final wrong in ['[1] 文本 B', '[1] 文本 A', '[1] 文本 A   [2] 文本 B', '文本 A   [5] 文本 B']) {
      expect(screen.verifyEvidenceRows([wrong]), isNull, reason: wrong);
    }
    expect(screen.verifyEvidenceRows(['[1] 文本 A   [5] 文本 B']), ['  [4] 文本 A   [5] 文本 B']);
  });

  test('number-independent evidence counts every source row before choosing one', () {
    for (final rows in [
      '[2] 文本 Saved\n[3] 文本 Saved',
      '[2] 文本 Saved\n[2] 文本 Saved',
      '  [2] 文本 Saved\n    [3] 文本 Saved',
    ]) {
      expect(PhoneOperatorScreen('屏幕 s2 · App\n$rows').verifyEvidenceRows(['[1] 文本 Saved']), isNull);
    }
  });

  test('number-independent evidence only counts original element rows before trimming', () {
    const actual = '[2] 文本 Saved';
    final screen = PhoneOperatorScreen('屏幕 s2 · App\n$actual\n\u0085[3] 文本 Saved');
    expect(screen.verifyEvidence(['[3] 文本 Saved']), isNull);
    expect(screen.verifyEvidenceRows(['[1] 文本 Saved']), [actual]);
  });

  test('number-independent evidence requires a native row prefix and does not expand clipped text', () {
    final screen = PhoneOperatorScreen('屏幕 s2 · App\nstatus [2] 文本 Saved\nV1 "Map"\n[3] 文本 Very long…');
    for (final wrong in ['[1] 文本 Saved', 'V1 "Map"', '[1] 文本 Very long value', '[1] 文本 Very long', '[1]', '']) {
      expect(screen.verifyEvidenceRows([wrong]), isNull, reason: wrong);
    }
    expect(screen.verifyEvidenceRows([]), isNull);
    expect(screen.verifyEvidence(['V1 "Map"']), ['V1 "Map"']);
  });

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

  test('identity retains plus signs in numbered OCR text', () {
    // Complete frames produced by ScreenFormat and LocalOcrVisual.numbered.
    const withPlus =
        '屏幕 s41·Example·竖屏·键盘收起·共 1 项（歧义原文加引号）\n'
        '提示：本页文字很少（游戏、自绘界面常见）。能看图的模型可以 screen 加 image；否则请用户协助。\n'
        '中部\n'
        '  [1] 文本 Anchor\n'
        '本机文字区域（方括号编号可用于 tap，仍走原坐标确认；V 行只读，文字不证明页面完整或目标可点击）：\n'
        '[2] 文字区域 "C   +[9] D"\n';
    const withoutPlus =
        '屏幕 s42·Example·竖屏·键盘收起·共 1 项（歧义原文加引号）\n'
        '提示：本页文字很少（游戏、自绘界面常见）。能看图的模型可以 screen 加 image；否则请用户协助。\n'
        '中部\n'
        '  [1] 文本 Anchor\n'
        '本机文字区域（方括号编号可用于 tap，仍走原坐标确认；V 行只读，文字不证明页面完整或目标可点击）：\n'
        '[2] 文字区域 "C   [9] D"\n';
    expect(PhoneOperatorScreen(withPlus).identity, isNot(PhoneOperatorScreen(withoutPlus).identity));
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

  test('evidence must quote current element rows, never headers or tool status', () {
    final screen = PhoneOperatorScreen('屏幕 s2 · A\n操作成功\n中部\n  +⚠[2] 按钮 已发送');
    for (final bad in ['屏幕 s2 · A', '操作成功', '中部', '']) {
      expect(screen.verifyEvidence([bad]), isNull);
    }
    expect(screen.verifyEvidence(['[2] 按钮 已发送']), isNull);
    for (final quote in ['已发送', '+⚠[2] 按钮 已发送']) {
      expect(screen.verifyEvidence([quote]), ['  +⚠[2] 按钮 已发送']);
    }
  });
}
