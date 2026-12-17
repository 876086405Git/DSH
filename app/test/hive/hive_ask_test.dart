// What waits for the person, in their hands: a permission given with one tap, a question
// answered by a choice or in their own words, and a card that stays when the answer was
// not taken.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/ui/hive/hive_ask.dart';
import 'package:dsh_app/ui/hive/hive_bits.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

final _out = Platform.environment['DSH_HIVE_GALLERY_OUT'];

const _permission = HiveAskView(
  id: 'p1',
  cell: 'c1',
  agent: 'codex',
  name: 'Codex',
  where: '登录重构 · 书房电脑',
  permission: true,
  title: '运行命令',
  text: 'flutter test test/auth/login_controller_test.dart',
  options: [
    (id: 'a', label: 'Allow', kind: 'allow_once'),
    (id: 'b', label: 'Always', kind: 'allow_always'),
    (id: 'c', label: 'Reject', kind: 'reject_once'),
  ],
);

const _question = HiveAskView(
  id: 'q1',
  cell: 'c2',
  agent: 'dsh',
  name: 'DSH',
  where: '发版检查 · 这台手机',
  permission: false,
  title: '这次用哪一把签名密钥？',
  text: '正式密钥发出去就撤不回了。',
  options: [(id: 'prod', label: '正式密钥', kind: 'choice'), (id: 'test', label: '测试密钥', kind: 'choice')],
  free: true,
);

void main() {
  setUpAll(loadTestFonts);

  Future<void> pump(
    WidgetTester tester,
    List<HiveAskView> asks,
    HiveAnswer onAnswer, {
    Brightness brightness = Brightness.light,
    GlobalKey? key,
  }) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: testTheme(brightness),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: RepaintBoundary(
            key: key,
            child: HiveBackdrop(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: HiveAsks(asks: asks, onAnswer: onAnswer, onOpen: (_) {}),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('a permission is given, given for good or refused with one tap', (tester) async {
    final given = <String?>[];
    await pump(tester, const [_permission], (ask, {option, text}) async {
      given.add(option);
      return true;
    });
    expect(find.text('flutter test test/auth/login_controller_test.dart'), findsOneWidget);
    await tester.tap(find.text('允许'));
    await tester.pump(const Duration(milliseconds: 300));
    // Generic allow-always label renders honestly as 允许此类 rather than 总是允许.
    await tester.tap(find.text('允许此类'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('拒绝'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(given, ['a', 'b', 'c']);
  });

  testWidgets('a question takes a choice or the person\'s own words', (tester) async {
    final answers = <(String?, String?)>[];
    await pump(tester, const [_question], (ask, {option, text}) async {
      answers.add((option, text));
      return true;
    });
    await tester.tap(find.text('测试密钥'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), '先用测试的，下午再换');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump(const Duration(milliseconds: 300));
    expect(answers, [('test', null), (null, '先用测试的，下午再换')]);
  });

  testWidgets('an answer that did not arrive leaves the card, and says so', (tester) async {
    await pump(tester, const [_permission], (ask, {option, text}) async => false);
    await tester.tap(find.text('允许'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('没送到，再试一次'), findsOneWidget);
    expect(find.text('允许'), findsOneWidget);
  });

  testWidgets('nothing waiting takes no room; many fold behind a line', (tester) async {
    await pump(tester, const [], (ask, {option, text}) async => true);
    expect(tester.getSize(find.byType(HiveAsks)).height, 0);
    final many = [
      for (var i = 0; i < 4; i++)
        HiveAskView(
          id: 'p$i',
          cell: 'c$i',
          agent: 'codex',
          name: 'Codex',
          where: '',
          permission: true,
          title: '运行命令 $i',
          options: const [(id: 'a', label: 'Allow', kind: 'allow_once')],
        ),
    ];
    await pump(tester, many, (ask, {option, text}) async => true);
    expect(find.text('允许'), findsNWidgets(2));
    await tester.tap(find.text('还有 2 条'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('允许'), findsNWidgets(4));
  });

  for (final brightness in Brightness.values) {
    testWidgets('picture ${brightness.name}', skip: _out == null, (tester) async {
      final key = GlobalKey();
      await pump(
        tester,
        const [_permission, _question],
        (ask, {option, text}) async => true,
        brightness: brightness,
        key: key,
      );
      await tester.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_out/10-asks-${brightness.name}.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    });
  }
}
