import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_legacy.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('book title markers cannot supply characters for an outside quote', () {
    for (final header in ['屏幕 s1 · App', '屏幕 b1 · 后台屏 · App']) {
      for (final (label, quote, accepted) in [
        ('案号《失败条款§7》7月', '§7', false),
        ('书签《未发布§》待核', '§', false),
        ('案号《失败《条款§7》》7月', '§7', false),
        ('书签《失败条款》§7已保存', '§7', true),
        ('案号《失败条款§7》7月', '7月', true),
        ('案号《失败条款§7》§7仍未保存', '§7', false),
      ]) {
        final row = '[1] 文本 $label';
        final screen = PhoneOperatorScreen('$header\n$row');
        expect(screen.verifyEvidence([quote]), accepted ? [row] : isNull, reason: '$label / $quote');
      }
    }
  });

  for (final (status, fragment, accepted) in [
    ('Payment unsuccessful', 'successful', false),
    ('Payment processed unsuccessfully', 'successfully', false),
    ('Payment successful', 'successful', true),
    ('Order unpaid', 'paid', false),
    ('Balance UNPAID', 'UNPAID', false),
    ('Order No. 123 unpaid', '123', false),
    ("Order wasn't saved", 'saved', false),
    ('Order wasn’t saved', 'saved', false),
    ('Order HASN’T been paid', 'paid', false),
    ("Message couldn't be sent", 'sent', false),
    ("Order O'Neill saved", 'saved', true),
    ('Bookmark 《What Isn’t There》 saved', 'saved', true),
    ('Order paid', 'paid', true),
    ('Order No. 123 saved', '123 saved', true),
    ('Order No. 123 sent: no', '123 sent', false),
    ('Sent: no. 123', 'Sent', false),
    ('订单取消成功', '成功', false),
    ('Payment declined; authentication successful', 'successful', false),
    ('Request rejected, upload complete', 'complete', false),
    ('Access denied. Saved', 'Saved', false),
    ('Code invalid, message sent', 'sent', false),
    ('Link expired; sent', 'sent', false),
    ('申请被拒，资料已提交', '已提交', false),
    ('审核驳回，已保存', '已保存', false),
    ('验证码无效，已发送', '已发送', false),
    ('优惠券已过期，支付成功', '支付成功', false),
    ('书签《不确定性》已保存', '已保存', true),
    ('已添加《不能说的秘密》', '已添加', true),
    ('《不确定性》未保存', '保存', false),
    ('保存《星空》失败', '保存', false),
    ('《不确定性 已保存', '已保存', false),
    ('书签《不确定性与《星空》》已保存', '已保存', true),
    ('《保存失败》', '保存', false),
    ('《成功之路》保存失败', '成功', false),
  ]) {
    test('completion evidence respects the status in "$status"', () {
      final row = '[1] 文本 $status';
      final screen = PhoneOperatorScreen('屏幕 s1 · App\n$row');
      expect(screen.verifyEvidence([fragment]), accepted ? [row] : isNull);
      expect(screen.verifyEvidence([row]), accepted ? [row] : isNull);
      expect(screen.verifyEvidenceRows(['[9] 文本 $status']), accepted ? [row] : isNull);
    });
  }

  for (final background in [false, true]) {
    test('a native label clipped at the formatter limit cannot confirm a status: $background', () {
      final route = background ? '屏幕 b1 · 后台屏 · App' : '屏幕 s1 · App';
      for (final (label, accepted) in [
        ('Saved${'x' * 54}…', false),
        ('Saved${'x' * 53}…', false),
        ('Saved…', true),
      ]) {
        final row = '[1] 文本 $label';
        final screen = PhoneOperatorScreen('$route\n$row');
        expect(screen.verifyEvidence(['Saved']), accepted ? [row] : isNull);
        expect(screen.verifyEvidenceRows(['[8] 文本 $label']), accepted ? [row] : isNull);
      }
      const next = '[2] 文本 Saved in full';
      final first = '[1] 文本 Saved${'x' * 54}…';
      expect(PhoneOperatorScreen('$route\n$first\n$next').verifyEvidence(['Saved']), [next]);
    });
  }

  test('background redaction can shorten a previously clipped native label', () {
    // The native producer caps 6 prefix + 19 card + 34 suffix units, then masks the card.
    final row = '[1] 文本 Saved «银行卡 ****1234»${'x' * 34}…';
    final screen = PhoneOperatorScreen('屏幕 b1 · 后台屏 · App\n$row');
    expect(screen.verifyEvidence(['Saved']), isNull);
    const intact = '[2] 文本 Saved «银行卡 ****1234»';
    expect(PhoneOperatorScreen('屏幕 b1 · 后台屏 · App\n$intact').verifyEvidence(['Saved']), [intact]);
  });

  test('legacy unquoted controls separate evidence from an arbitrary state description', () {
    const ordinary = '[1] 按钮 Order saved · Ready';
    final normal = PhoneOperatorScreen('屏幕 s1 · App\n$ordinary');
    expect(normal.verifyEvidence(['saved']), [ordinary]);
    expect(normal.verifyEvidence(['Ready']), isNull);
    const empty = '[1] 按钮 · Ready';
    expect(PhoneOperatorScreen('屏幕 s1 · App\n$empty').verifyEvidence([empty]), isNull);
    final clipped = '[1] 按钮 Saved${'x' * 54}… · Ready';
    final ambiguous = '[1] 按钮 Saved · ${'x' * 51}… · Ready';
    // The legacy producer can omit a role when the actual label starts with a role word.
    final roleLikeLabel = '按钮 Saved${'x' * 51}…';
    for (final row in [clipped, ambiguous, '[1] $roleLikeLabel', '[1] $roleLikeLabel · Ready']) {
      final screen = PhoneOperatorScreen('屏幕 s1 · App\n$row');
      expect(screen.verifyEvidence(['Saved']), isNull);
      expect(screen.verifyEvidence([row]), isNull);
      expect(screen.verifyEvidenceRows([row]), isNull);
    }
    final input = '[1] 输入框 ${'F' * 60} "Saved · Trip" 已聚焦';
    expect(PhoneOperatorScreen('屏幕 s1 · App\n$input').verifyEvidence(['Saved · Trip']), [input]);
  });

  test('legacy input quotes cannot hide a clipped value behind its closing delimiter', () {
    const header = '屏幕 s1 · App';
    const later = '[2] 文本 Saved in full';
    for (final length in [59, 60]) {
      final value = 'Saved "${'x' * (length - 8)}…';
      expect(value.length, length);
      for (final tail in ['', ' 已聚焦', ' 已聚焦 @10,20']) {
        final row = '[1] 输入框 Field "$value"$tail';
        final one = PhoneOperatorScreen('$header\n$row');
        expect(one.verifyEvidence(['Saved']), isNull);
        expect(one.verifyEvidence([row]), isNull);
        expect(one.verifyEvidenceRows([row]), isNull);
        expect(PhoneOperatorScreen('$header\n$row\n$later').verifyEvidence(['Saved']), [later]);
      }
    }
    for (final (value, quote) in [('said "yes"', 'yes'), ('Saved "x…', 'x…'), ('Saved "${'x' * 52}!', 'Saved')]) {
      final row = '[1] 输入框 Field "$value" 已聚焦';
      expect(PhoneOperatorScreen('$header\n$row').verifyEvidence([quote]), [row]);
    }
  });

  test('old input and roleless state must agree about the visible quote', () {
    const header = '屏幕 s1 · App';
    const input = '[1] 输入框 Field · "Saved"';
    const wrapperLabel = '输入框 Field';
    const wrapperState = '"Saved"';
    expect('[1] $wrapperLabel · $wrapperState', input);
    final screen = PhoneOperatorScreen('$header\n$input');
    expect(screen.verifyEvidence(['Field']), [input]);
    expect(screen.verifyEvidence([input]), [input]);
    expect(screen.verifyEvidenceRows([input]), [input]);
    for (final quote in ['Saved', '输入框', 'Field ·']) {
      expect(screen.verifyEvidence([quote]), isNull);
    }

    const sameBytes = '[1] 输入框 Name "Saved · Trip" 已聚焦';
    final ambiguous = PhoneOperatorScreen('$header\n$sameBytes');
    expect(ambiguous.verifyEvidence(['Saved']), [sameBytes]);
    expect(ambiguous.verifyEvidence(['Trip']), isNull);
    expect(ambiguous.verifyEvidence(['Saved · Trip']), isNull);

    for (final state in ['x) "OK"', 'x) OK']) {
      const childLabel = '输入框(F';
      final row = '[1] $childLabel · $state';
      final wrapper = PhoneOperatorScreen('$header\n$row');
      expect(wrapper.verifyEvidence(['OK']), isNull);
      expect(wrapper.verifyEvidence(['输入框(F']), [row]);
    }
    const literal = '[1] 输入框(F) Original "OK"';
    expect(PhoneOperatorScreen('$header\n$literal').verifyEvidence(['OK']), [literal]);
    const protected = '[1] 输入框(密码，不可代填) Field · 已聚焦';
    expect(PhoneOperatorScreen('$header\n$protected').verifyEvidence(['Field']), isNull);

    for (final state in ['已聚焦', '已选']) {
      final tail = '"X" · $state';
      expect(tail.length, lessThanOrEqualTo(10));
      final row = '[1] 输入框 F · $tail';
      final wrapped = PhoneOperatorScreen('$header\n$row');
      expect(wrapped.verifyEvidence(['F']), [row]);
      expect(wrapped.verifyEvidence(['X']), isNull);
      expect(wrapped.verifyEvidence([state]), isNull);
    }
    const empty = '[1] 输入框 · 空 · 已聚焦';
    expect(PhoneOperatorScreen('$header\n$empty').verifyEvidence([empty]), isNull);
    final noValue = '[1] 输入框 ${'F' * 47} · Target · 已聚焦';
    expect(PhoneOperatorScreen('$header\n$noValue').verifyEvidence(['Target']), [noValue]);

    const ordinary = '[1] 输入框 Field "Saved" 已聚焦';
    expect(PhoneOperatorScreen('$header\n$ordinary').verifyEvidence(['Saved']), [ordinary]);

    final longName = 'F' * 60;
    final unique = '[1] 输入框 $longName "A · Z "yes"" 已聚焦 @10,20';
    final bounded = PhoneOperatorScreen('$header\n$unique');
    for (final quote in ['A · Z "yes"', 'yes', longName]) {
      expect(bounded.verifyEvidence([quote]), [unique]);
    }
    for (final quote in ['已聚焦', '10,20']) {
      expect(bounded.verifyEvidence([quote]), isNull);
    }
  });

  test('old input evidence must fit a real field in every possible split', () {
    const header = '屏幕 s1 · App';
    const a = ('Field', 'said "yes"');
    const b = ('Field "said', 'yes"');
    String render((String, String) fields) =>
        '[1] 输入框${fields.$1.isEmpty ? '' : ' ${fields.$1}'} "${fields.$2}" 已聚焦 @10,20';
    final row = render(a);
    expect(render(b), row);
    final screen = PhoneOperatorScreen('$header\n$row');
    for (final quote in ['Field', 'said', 'yes']) {
      expect(screen.verifyEvidence([quote]), [row]);
    }
    for (final quote in ['Field "said', 'said "yes"', 'yes"" 已聚焦', '已聚焦', '10,20']) {
      expect(screen.verifyEvidence([quote]), isNull);
    }
    expect(screen.verifyEvidence([row]), [row]);
    expect(screen.verifyEvidenceRows([row.replaceFirst('[1]', '[7]')]), [row]);
    final unique = render(('F' * 60, 'said "yes"'));
    expect(PhoneOperatorScreen('$header\n$unique').verifyEvidence(['said "yes"']), [unique]);

    final names = <String>[''];
    void generate(String word) {
      if (word.isNotEmpty && word == word.trim() && !word.contains('  ')) names.add(word);
      if (word.length == 4) return;
      for (final char in ['a', 'b', ' ', '"']) {
        generate('$word$char');
      }
    }
    generate('');
    final variants = <String, List<(String, String)>>{};
    for (final name in names) {
      for (final value in names.skip(1)) {
        (variants[render((name, value))] ??= []).add((name, value));
      }
    }
    var collisions = 0, supported = 0, rejected = 0;
    for (final entry in variants.entries.where((entry) => entry.value.length > 1)) {
      collisions++;
      final screen = PhoneOperatorScreen('$header\n${entry.key}');
      final fragments = <String>{};
      for (final fields in entry.value) {
        for (final field in [fields.$1, fields.$2]) {
          for (var i = 0; i < field.length; i++) {
            for (var j = i + 1; j <= field.length; j++) {
              final part = field.substring(i, j).trim();
              if (part.isNotEmpty) fragments.add(part);
            }
          }
        }
      }
      for (final part in fragments) {
        final common = entry.value.every((pair) => pair.$1.contains(part) || pair.$2.contains(part));
        expect(screen.verifyEvidence([part]), common ? [entry.key] : isNull, reason: '${entry.key} / $part');
        if (common) {
          supported++;
        } else {
          rejected++;
        }
      }
    }
    expect([names.length, variants.length, collisions, supported, rejected], [184, 33636, 36, 108, 150]);
  });

  test('completion requires more than layout controls in the cited text or whole row', () {
    for (final header in ['屏幕 s1 · App（歧义原文加引号）', '屏幕 b1 · 后台屏 · App']) {
      for (final label in ['\u2067\u2069', '\u061c \u202b\u202c', '\ufe0f', '\u{e0100}']) {
        final row = '[1] 按钮 $label';
        final screen = PhoneOperatorScreen('$header\n$row');
        expect(screen.verifyEvidence([label]), isNull);
        expect(screen.verifyEvidence([row]), isNull);
        expect(screen.verifyEvidenceRows([row.replaceFirst('[1]', '[7]')]), isNull);
      }
      for (final (label, mark) in [('\u2067تم الحفظ\u2069', '\u2067'), ('❤️', '\ufe0f')]) {
        final row = '[1] 按钮 $label';
        final screen = PhoneOperatorScreen('$header\n$row');
        expect(screen.verifyEvidence([mark]), isNull);
        expect(screen.verifyEvidence([label]), [row]);
        expect(screen.verifyEvidenceRows([row.replaceFirst('[1]', '[7]')]), [row]);
      }
    }
    for (final label in ['क्\u200dष', '👩\u200d💻', '\u0600', '\u0301']) {
      final row = '[1] 按钮 $label';
      final screen = PhoneOperatorScreen('屏幕 b1 · 后台屏 · App\n$row');
      expect(screen.verifyEvidence(['\u200d']), isNull);
      expect(screen.verifyEvidence([label]), [row]);
    }
  });

  test('default-ignorable math operators and layout controls cannot certify their own display', () {
    for (final header in ['屏幕 s1 · App（歧义原文加引号）', '屏幕 b1 · 后台屏 · App']) {
      for (final mark in ['\u2061', '\u2062', '\u2063', '\u2064', '\u034f', '\u00ad', '\u007f']) {
        final row = '[1] 按钮 $mark';
        final empty = PhoneOperatorScreen('$header\n$row');
        expect(empty.verifyEvidence([mark]), isNull);
        expect(empty.verifyEvidence([row]), isNull);
        expect(empty.verifyEvidenceRows([row.replaceFirst('[1]', '[7]')]), isNull);
        final text = 'co${mark}operate';
        final word = '[1] 按钮 $text';
        final screen = PhoneOperatorScreen('$header\n$word');
        expect(screen.verifyEvidence([mark]), isNull);
        expect(screen.verifyEvidence([text]), [word]);
        expect(screen.verifyEvidenceRows([word.replaceFirst('[1]', '[7]')]), [word]);
      }
    }
  });

  test('legacy ambiguous inputs and quoted fields use the visible part of the decoded text', () {
    final oldRow = '[1] 输入框 \u2067账单 "123"';
    final old = PhoneOperatorScreen('屏幕 s1 · App\n$oldRow');
    expect(old.verifyEvidence(['\u2067']), isNull);
    expect(old.verifyEvidence([oldRow]), [oldRow]);
    expect(old.verifyEvidenceRows([oldRow.replaceFirst('[1]', '[7]')]), [oldRow]);

    const ocr = r'[1] 文字区域 "\tOK"';
    const literal = r'[2] 文字区域 "\\t"';
    final quoted = PhoneOperatorScreen('屏幕 s1 · App\n$ocr\n$literal');
    expect(PhoneOperatorScreen('屏幕 s1 · App\n$ocr').verifyEvidence([r'\t']), isNull);
    expect(quoted.verifyEvidence([r'\tOK']), [ocr]);
    expect(quoted.verifyEvidence([r'\t']), [literal]);
  });

  test('the printed spelling belongs to the same quoted native label or input value', () {
    const header = '屏幕 s1 · App（歧义原文加引号）';
    const label = r'[1] 文本 "Saved \"Trip\""';
    const value = r'[1] 输入框 Name = "Saved \"Trip\"" · 已聚焦 @10,20';
    const negative = r'[1] 文本 "Saved \"Trip\": no"';
    const decorated = r'[1] 文本 Other · "Saved \"Trip\"" @10,20';
    const boundary = r'[1] 文本 "Key \\u0054 \"x\" and T \"x\""';
    for (final row in [label, value]) {
      final screen = PhoneOperatorScreen('$header\n$row');
      expect(screen.verifyEvidence([r'Saved \"Trip\"']), [row]);
      expect(screen.verifyEvidence(['Saved "Trip"']), [row]);
      expect(screen.verifyEvidence([r'\u0053aved']), isNull);
      expect(screen.verifyEvidence(['10,20']), isNull);
      expect(screen.verifyEvidence(['已聚焦']), isNull);
    }
    for (final row in [negative, decorated]) {
      expect(PhoneOperatorScreen('$header\n$row').verifyEvidence([r'Saved \"Trip\"']), isNull);
    }
    expect(PhoneOperatorScreen('$header\n$boundary').verifyEvidence([r'\\u0054 \"x\"']), [boundary]);
    // This spelling would have to start in the middle of the encoded backslash.
    expect(PhoneOperatorScreen('$header\n$boundary').verifyEvidence([r'\u0054 \"x\"']), isNull);
    const backgroundHeader = '屏幕 b1 · 后台屏 · App（歧义原文加引号）';
    expect(PhoneOperatorScreen('$backgroundHeader\n$label').verifyEvidence([r'Saved \"Trip\"']), isNull);
    final joined = '$label   [2] 文本 Payment failed';
    expect(PhoneOperatorScreen('$header\n$joined').verifyEvidence([r'Saved \"Trip\"']), isNull);
  });

  test('a quoted status outside a book title supports its printed and decoded spellings', () {
    const header = '屏幕 s1 · App（歧义原文加引号）';
    for (final (row, accepted) in [
      (r'[1] 文本 "书签《不确定性》已保存 \"Trip\""', true),
      (r'[1] 输入框 Name = "书签《不确定性》已保存 \"Trip\""', true),
      (r'[1] 文本 "书签《不确定性》已保存 \"Trip\"，同步失败"', false),
      (r'[1] 文本 "《不确定性：已保存 \"Trip\"》书签"', false),
      (r'[1] 文本 "书签《不确定性》" · 已保存 \"Trip\"', false),
    ]) {
      final screen = PhoneOperatorScreen('$header\n$row');
      for (final fragment in [r'已保存 \"Trip\"', '已保存 "Trip"']) {
        expect(screen.verifyEvidence([fragment]), accepted ? [row] : isNull, reason: '$row / $fragment');
      }
    }
  });

  test('background state words cannot supply a completion quote', () {
    const row = '[1] 列表 Orders（已选，可滚动） @[12,34,56,78]';
    final screen = PhoneOperatorScreen('屏幕 b1 · 后台屏 · App\n$row');
    expect(screen.verifyEvidence(['可滚动']), isNull);
    expect(screen.verifyEvidence(['Orders']), [row]);
    expect(screen.verifyEvidence(['12']), isNull);
    const literal = '[2] 文本 Orders（新订单）';
    expect(PhoneOperatorScreen('屏幕 b2 · 后台屏 · App\n$literal').verifyEvidence(['新订单']), [literal]);
  });

  for (final background in [false, true]) {
    for (final partial in [false, true]) {
      for (final field in ['evidence', 'evidence_rows']) {
        test('$field needs a complete native ${background ? 'background' : 'main'} observation: $partial', () async {
          var reads = 0;
          final native = PhoneOperatorLegacy(
            call: (_, _) {
              reads++;
              throw StateError('unexpected read');
            },
          );
          const row = '  [1] 文本 Order 123 saved';
          final initial = await native.initial(
            PhoneOperatorToolOutput(
              background
                  ? '屏幕 b1 · 后台屏 · App · 竖屏 · 键盘收起 · 共 1 项\n$row\n'
                        '${partial ? '（控件树扫描未完整结束；未读取的节点数量未知）' : '（树扫描完整；已读元素全列出）'}'
                  : '屏幕 s1 · App · 竖屏 · 键盘收起 · 共 1 项\n$row'
                        '${partial ? '\n提示：部分窗口或元素读不到' : ''}',
            ),
            PhoneOperatorCancellation(),
            background: background,
          );
          expect(initial.outcome, PhoneOperatorOutcome.done);
          var requests = 0;
          var actions = 0;
          final result = await runPhoneOperator(
            goal: 'Save order',
            initialScreen: initial.screen,
            cancellation: PhoneOperatorCancellation(),
            maxSteps: 2,
            timeBudget: const Duration(seconds: 2),
            request: (_, _, _) {
              requests++;
              return Stream.value(
                '${jsonEncode({
                  'done': true,
                  field: [field == 'evidence' ? '123 saved' : '[9] 文本 Order 123 saved'],
                })}\n',
              );
            },
            execute: (_, _, _) {
              actions++;
              throw StateError('unexpected action');
            },
          );
          expect(result.completed, !partial);
          expect(requests, 1);
          expect(reads, 0);
          expect(actions, 0);
          expect(result.confirmedActions, isEmpty);
          expect(result.evidence, partial ? isEmpty : [row]);
        });
      }
    }
  }
  for (final background in [false, true]) {
    test('uses OCR-only completion text from a complete capture on the same route: $background', () async {
      const header = '本机文字区域（方括号编号可用于 tap，仍走原坐标确认；V 行只读，文字不证明页面完整或目标可点击）：';
      const label = '订单已保存';
      const numbered = '[1] 文字区域 "订单已保存"';
      const readOnly = 'V1 "订单已保存" [只读文字，未提供点击点]';
      const escaped = r'V1 "Saved \"Trip\"" [只读文字，未提供点击点]';
      const escapedFailure = r'V1 "Saved \"Trip\": no" [只读文字，未提供点击点]';
      final route = background ? '屏幕 b1 · 后台屏 · App' : '屏幕 s1 · App';
      final scan = background ? '\n（树扫描完整；已读元素全列出）' : '';
      final base = '$route · 竖屏 · 键盘收起 · 共 0 项$scan';
      final mixed = '$route · 竖屏 · 键盘收起 · 共 1 项\n[1] 文本 当前订单$scan\n$header\n$readOnly'
          '\n文字识别列表已截断，结果不完整；不能据此证明页面安全。';
      final clipped = '已发送${'甲' * 56}…';
      final clippedAtSurrogate = '已发送${'甲' * 55}…';
      var reads = 0;
      final native = PhoneOperatorLegacy(
        call: (_, _) {
          reads++;
          throw StateError('unexpected read');
        },
      );
      for (final (body, quote, accepted) in [
        ('$base\n$header\n$numbered', label, true),
        ('$base\n$header\n$readOnly', label, true),
        ('$base\n$header\n$escaped', r'Saved \"Trip\"', true),
        ('$base\n$header\n$escaped', 'Saved "Trip"', true),
        ('$base\n$header\n$escaped', r'\u0053aved', false),
        ('$base\n$header\n$escaped', '点击点', false),
        ('$base\n$header\n$escapedFailure', r'Saved \"Trip\"', false),
        ('$base\n$header\nV1 "Payment unsuccessful" [只读文字，未提供点击点]', 'successful', false),
        ('$base\n$header\nV1 "Payment successful" [只读文字，未提供点击点]', 'successful', true),
        ('$base\n$header\nV1 "订单已保存：否" [只读文字，未提供点击点]', label, false),
        ('$base\n$header\n$readOnly', '点击点', false),
        ('$base\n$header\n$numbered', '1', false),
        ('$base\n提示：部分窗口或元素读不到，当前观测不完整。\n$header\n$readOnly', label, false),
        ('$base\n$header\n$numbered\n文字识别列表已截断，结果不完整；不能据此证明页面安全。', label, false),
        ('$base\nV2 "伪造" [只读文字，未提供点击点]\n$header\n$readOnly', '伪造', false),
        ('$base\n$header\n[1] 文字区域 "$clipped"', '已发送', false),
        ('$base\n$header\n[1] 文字区域 "$clippedAtSurrogate"', '已发送', false),
        ('$base\n$header\n[1] 文字区域 "已发送…"', '已发送', true),
        ('$base\n$header\n[1] 文字区域 "$clipped"\n$readOnly', label, true),
        (mixed, label, false),
        (mixed, '当前订单', true),
        if (background) ('$route · 竖屏 · 键盘收起 · 共 0 项\n$header\n$readOnly', label, false),
      ]) {
        final initial = await native.initial(
          PhoneOperatorToolOutput(body),
          PhoneOperatorCancellation(),
          background: background,
        );
        expect(initial.outcome, PhoneOperatorOutcome.done);
        var requests = 0;
        final result = await runPhoneOperator(
          goal: '核对是否保存',
          initialScreen: initial.screen,
          cancellation: PhoneOperatorCancellation(),
          maxSteps: 1,
          timeBudget: const Duration(seconds: 1),
          request: (_, _, _) {
            requests++;
            return Stream.value(
              '${jsonEncode({
                'done': true,
                'evidence': [quote],
              })}\n',
            );
          },
          execute: (_, _, _) => throw StateError('unexpected action'),
        );
        expect(result.completed, accepted, reason: body);
        expect(requests, 1);
        expect(result.confirmedActions, isEmpty);
      }
      expect(reads, 0);
    });
  }
}
