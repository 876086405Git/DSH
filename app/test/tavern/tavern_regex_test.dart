import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_files.dart';
import 'package:dsh_app/ui/tavern/tavern_regex_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// Two ST regex scripts, exported together.
final _scripts = jsonEncode([
  {'scriptName': '去掉思考', 'findRegex': '/<think>[\\s\\S]*?<\\/think>/g', 'replaceString': '', 'disabled': false},
  {'scriptName': '状态栏', 'findRegex': '/<status>(.*?)<\\/status>/s', 'replaceString': '', 'disabled': false},
]);

TavernChatFile _file(String name, String text) =>
    TavernChatFile(fileName: name, bytes: Uint8List.fromList(utf8.encode(text)));

Future<List<List<TavernChatFile>>> _open(
  WidgetTester tester,
  PreviewTavern tavern, {
  List<TavernChatFile> picked = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final shared = <List<TavernChatFile>>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tavernProvider.overrideWith((ref) => tavern),
        tavernChatPickerProvider.overrideWithValue(() async => picked),
        tavernChatSinkProvider.overrideWithValue((files) async => shared.add(files)),
      ],
      child: MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const TavernRegexPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return shared;
}

Future<void> _import(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('tavern-regex-import')));
  await tester.pumpAndSettle();
}

Future<void> _act(WidgetTester tester, String id, String action) async {
  await tester.tap(find.byKey(ValueKey('tavern-regex-$id')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

class _DelayedRegex extends PreviewTavern {
  final release = Completer<void>();
  bool delay = false;
  bool saved = false;

  Future<T> _receipt<T>(Future<T> write) async {
    final value = await write;
    if (delay) {
      saved = true;
      await release.future;
    }
    return value;
  }

  @override
  Future<TavernRegexScript> setRegexEnabled(String id, bool enabled) => _receipt(super.setRegexEnabled(id, enabled));

  @override
  Future<void> deleteRegex(String id) => _receipt(super.deleteRegex(id));

  @override
  Future<TavernRegexImportResult> importRegexScripts(String text) => _receipt(super.importRegexScripts(text));

  @override
  Future<TavernRegexScript> updateRegexScript(String id, Map<String, Object?> patch) =>
      _receipt(super.updateRegexScript(id, patch));
}

void main() {
  for (final (action, closeScope) in [
    ('toggle', false),
    ('delete', false),
    ('import', false),
    ('edit', false),
    ('import', true),
  ]) {
    final destination = closeScope ? 'disposing the scope' : 'leaving the page';
    testWidgets('a completed regex $action refreshes readers after $destination', (tester) async {
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final tavern = _DelayedRegex();
      final first = (await tavern.importRegexScripts(_scripts)).scripts.first;
      tavern.delay = true;
      final container = ProviderContainer(
        overrides: [
          tavernProvider.overrideWith((ref) => tavern),
          tavernChatPickerProvider.overrideWithValue(() async => [_file('more.json', _scripts)]),
        ],
      );
      addTearDown(container.dispose);
      final list = container.listen(tavernRegexProvider, (_, _) {});
      addTearDown(list.close);
      final nav = GlobalKey<NavigatorState>();
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: nav,
            theme: withTestFonts(buildLightTheme()),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: Text('chat')),
          ),
        ),
      );
      unawaited(nav.currentState!.push(TavernRegexPage.route()));
      await tester.pumpAndSettle();
      switch (action) {
        case 'toggle':
          await _act(tester, first.id, '停用');
        case 'delete':
          await _act(tester, first.id, '删除正则');
          await tester.tap(find.widgetWithText(TextButton, '删除'));
          await tester.pumpAndSettle();
        case 'import':
          await _import(tester);
        case 'edit':
          await _act(tester, first.id, '编辑规则');
          await tester.enterText(find.byKey(const ValueKey('tavern-regex-edit-name')), '新名字');
          await tester.tap(find.byKey(const ValueKey('tavern-regex-edit-save')));
          await tester.pumpAndSettle();
      }
      expect(tavern.saved, isTrue);
      nav.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(find.text('chat'), findsOneWidget);
      if (closeScope) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        list.close();
        container.dispose();
      }
      tavern.release.complete();
      await tester.pumpAndSettle();
      if (closeScope) {
        expect(await tavern.listRegexScripts(), hasLength(4));
        return;
      }
      final refreshed = await container.read(tavernRegexProvider.future);
      final stored = await tavern.listRegexScripts();
      expect(
        refreshed.map((rule) => (rule.id, rule.name, rule.enabled)),
        stored.map((rule) => (rule.id, rule.name, rule.enabled)),
      );
    });
  }

  testWidgets('with none yet, the page says what imports and where card regex lives', (tester) async {
    await _open(tester, PreviewTavern(tick: Duration.zero));
    expect(find.byKey(const ValueKey('tavern-regex-empty')), findsOneWidget);
  });

  testWidgets('a list of scripts imports as scripts, each on, named and showing its pattern', (tester) async {
    final tavern = PreviewTavern(tick: Duration.zero);
    await _open(tester, tavern, picked: [_file('regex.json', _scripts)]);
    await _import(tester);
    final scripts = await tavern.listRegexScripts();
    expect(scripts.map((s) => s.name), ['去掉思考', '状态栏']);
    expect(find.text('导入了 2 条正则'), findsOneWidget);
    expect(find.text('去掉思考'), findsOneWidget);
    expect(find.textContaining('<think>'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(ValueKey('tavern-regex-${scripts.first.id}')), matching: find.text('开')),
      findsOneWidget,
    );
  });

  testWidgets('a script is turned off, exported as it is, and deleted after asking', (tester) async {
    final tavern = PreviewTavern(tick: Duration.zero);
    final shared = await _open(tester, tavern, picked: [_file('regex.json', _scripts)]);
    await _import(tester);
    final id = (await tavern.listRegexScripts()).first.id;
    final row = find.byKey(ValueKey('tavern-regex-$id'));

    await _act(tester, id, '停用');
    expect((await tavern.listRegexScripts()).first.enabled, isFalse);
    expect(find.descendant(of: row, matching: find.text('关')), findsOneWidget);

    await _act(tester, id, '导出正则');
    expect(shared.single.single.fileName, '去掉思考.json');
    expect(utf8.decode(shared.single.single.bytes), contains('<think>'));

    await _act(tester, id, '删除正则');
    expect(find.text('删除正则「去掉思考」？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pumpAndSettle();
    expect((await tavern.listRegexScripts()).map((s) => s.name), ['状态栏']);
  });

  testWidgets('a file that is not regex JSON says it could not be imported', (tester) async {
    final tavern = PreviewTavern(tick: Duration.zero);
    await _open(tester, tavern, picked: [_file('note.txt', '不是 JSON')]);
    await _import(tester);
    expect(await tavern.listRegexScripts(), isEmpty);
    expect(find.textContaining('没能导入'), findsOneWidget);
  });
}
