import 'dart:async';

import 'package:dsh_app/state/locale_state.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_shelf.dart';
import 'package:dsh_app/ui/tavern/tavern_home_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/test_fonts.dart';

TavernCharacter _c(String id, String name, {int? chatted, int imported = 0}) => TavernCharacter(
  id: id,
  name: name,
  lastChatAt: chatted == null ? null : DateTime(2026, 11, chatted),
  importedAt: DateTime(2026, 10, 1 + imported),
);

List<String> _ids(List<TavernCharacter> list) => [for (final c in list) c.id];

class _RetryingPrefs extends InMemorySharedPreferencesStore {
  _RetryingPrefs()
    : super.withData({
        'flutter.${TavernShelfController.orderKey}': 'name',
        'flutter.${TavernShelfController.favoritesKey}': ['sample-navigator'],
      });

  final release = Completer<void>();
  int reads = 0;

  @override
  Future<Map<String, Object>> getAll() async {
    if (++reads == 1) throw StateError('preferences unavailable at startup');
    await release.future;
    return super.getAll();
  }
}

Future<void> _open(WidgetTester tester, {Map<String, Object>? prefs = const {}}) async {
  if (prefs != null) SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [tavernProvider.overrideWith((ref) => PreviewTavern(tick: Duration.zero))],
      child: MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const TavernHomePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _tile(String id) => find.byKey(ValueKey('tavern-character-$id'));

/// Whether the innkeeper's card comes before the navigator's in the grid.
bool _innkeeperFirst(WidgetTester tester) =>
    tester.getTopLeft(_tile('sample-innkeeper')).dx < tester.getTopLeft(_tile('sample-navigator')).dx;

void main() {
  test('favourites first, then the chosen order; ties keep the list’s order', () {
    final list = [
      _c('a', 'Bea', chatted: 3, imported: 1),
      _c('b', 'ada', imported: 5),
      _c('c', 'Cy', chatted: 9, imported: 2),
      _c('d', 'Bea', imported: 1),
    ];
    expect(_ids(tavernShelfSort(list, const TavernShelf())), ['c', 'a', 'b', 'd']);
    expect(_ids(tavernShelfSort(list, const TavernShelf(order: TavernShelfOrder.name))), ['b', 'a', 'd', 'c']);
    expect(_ids(tavernShelfSort(list, const TavernShelf(order: TavernShelfOrder.imported))), ['b', 'c', 'a', 'd']);
    expect(_ids(tavernShelfSort(list, const TavernShelf(order: TavernShelfOrder.name, favorites: {'c', 'd'}))), [
      'd',
      'c',
      'b',
      'a',
    ]);
  });

  testWidgets('排序 picks another order, and it is kept', (tester) async {
    await _open(tester);
    expect(find.text('最近聊过'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tavern-shelf-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('名字'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: find.byKey(const ValueKey('tavern-shelf-sort')), matching: find.text('名字')),
      findsOneWidget,
    );
    expect(_innkeeperFirst(tester), isFalse); // 星 before 林
    expect((await SharedPreferences.getInstance()).getString(TavernShelfController.orderKey), 'name');
  });

  testWidgets('a favourite goes first with a star; un-favouring takes it back', (tester) async {
    await _open(tester, prefs: {TavernShelfController.orderKey: 'name'});
    expect(_innkeeperFirst(tester), isFalse);

    await tester.longPress(_tile('sample-innkeeper'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(_innkeeperFirst(tester), isTrue);
    expect(find.byKey(const ValueKey('tavern-favorite-sample-innkeeper')), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getStringList(TavernShelfController.favoritesKey), [
      'sample-innkeeper',
    ]);

    await tester.longPress(_tile('sample-innkeeper'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏'));
    await tester.pumpAndSettle();
    expect(_innkeeperFirst(tester), isFalse);
    expect(find.byKey(const ValueKey('tavern-favorite-sample-innkeeper')), findsNothing);
  });

  for (final changeOrder in [false, true]) {
    testWidgets('editing ${changeOrder ? "order" : "favourites"} while startup preferences retry', (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final backend = _RetryingPrefs();
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = backend;
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
      });
      // main awaits the language read before runApp. A failed first read permits
      // a later platform retry to remain in flight while the shelf is usable.
      await AppLanguageController.load();
      expect(backend.reads, 1);
      await _open(tester, prefs: null);
      if (changeOrder) {
        await tester.tap(find.byKey(const ValueKey('tavern-shelf-sort')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('最近导入'));
      } else {
        await tester.longPress(_tile('sample-innkeeper'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('收藏'));
      }
      await tester.pumpAndSettle();
      if (!changeOrder) expect(find.byKey(const ValueKey('tavern-favorite-sample-innkeeper')), findsOneWidget);
      backend.release.complete();
      await tester.pumpAndSettle();

      final expectedOrder = changeOrder ? 'imported' : 'name';
      final expectedFavorites = [if (!changeOrder) 'sample-innkeeper', 'sample-navigator'];
      expect(find.byKey(const ValueKey('tavern-favorite-sample-navigator')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tavern-shelf-sort')),
          matching: find.text(changeOrder ? '最近导入' : '名字'),
        ),
        findsOneWidget,
      );
      // Re-open the platform data independently of the singleton's local cache.
      SharedPreferences.resetStatic();
      final stored = await SharedPreferences.getInstance();
      expect(stored.getString(TavernShelfController.orderKey), expectedOrder);
      expect(stored.getStringList(TavernShelfController.favoritesKey), expectedFavorites);
    });
  }

  testWidgets('the kept order and favourites are there when the shelf opens', (tester) async {
    await _open(
      tester,
      prefs: {
        TavernShelfController.orderKey: 'name',
        TavernShelfController.favoritesKey: ['sample-innkeeper'],
      },
    );
    expect(_innkeeperFirst(tester), isTrue);
    expect(find.byKey(const ValueKey('tavern-favorite-sample-innkeeper')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('tavern-shelf-sort')), matching: find.text('名字')),
      findsOneWidget,
    );
  });
}
