// The key in the chat's header: when there is a hive to go to, where it leads, what it marks.
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/hive/hive_entry.dart';
import 'package:dsh_app/ui/hive/hive_key.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'hive_sample.dart';

class _Session extends CurrentSessionController {
  _Session(this.id);

  final String? id;

  @override
  String? build() => id;
}

class _Settings extends SettingsController {
  _Settings(this.seen);

  final bool seen;

  @override
  AppSettings build() => AppSettings(loaded: true, hiveSeen: seen);
}

void main() {
  setUpAll(loadTestFonts);

  final model = HiveModel.of(hiveSample());
  // A DSH conversation that works in a room, as the sample has it.
  final member = model.cells.values.firstWhere(
    (cell) => cell.agent == 'dsh' && cell.room != null && cell.session != null,
  );

  List<Override> overrides({String? session, List<HiveSource>? sources, bool seen = true}) => [
    hiveNearProvider.overrideWith((ref) => HiveModel.of(sources ?? hiveSample())),
    hiveSourcesProvider.overrideWith((ref) => sources ?? hiveSample()),
    hiveClockProvider.overrideWithValue(() => hiveNow),
    activeAgentBackendProvider.overrideWithValue(null),
    currentSessionProvider.overrideWith(() => _Session(session)),
    settingsProvider.overrideWith(() => _Settings(seen)),
  ];

  test('there is a hive once somebody else is there; a room conversation knows its room', () {
    final container = ProviderContainer(overrides: overrides());
    addTearDown(container.dispose);
    final glance = container.read(hiveGlanceProvider);
    expect((glance.shown, glance.room, glance.busy), (true, null, true));

    final alone = ProviderContainer(overrides: overrides(sources: [hiveSample().first]));
    addTearDown(alone.dispose);
    expect(alone.read(hiveGlanceProvider).shown, HiveModel.of([hiveSample().first]).agents > 1);

    // Somebody who has never been to the hive and talks to DSH is shown nothing, and nothing is watched.
    final never = ProviderContainer(overrides: overrides(seen: false));
    addTearDown(never.dispose);
    expect(never.read(hiveGlanceProvider).shown, isFalse);

    final inRoom = ProviderContainer(
      overrides: overrides(session: member.session!.substring(member.session!.indexOf('/') + 1)),
    );
    addTearDown(inRoom.dispose);
    expect(inRoom.read(hiveGlanceProvider).room, member.room);
  });

  Future<void> pump(WidgetTester tester, {String? session}) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(session: session),
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: Center(child: HeaderHiveKey(style: null, gap: 8))),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('from any conversation it opens the hive', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('蜂巢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(HivePage), findsOneWidget);
  });

  testWidgets('from a room member\'s conversation it leads back to that room', (tester) async {
    await pump(tester, session: member.session!.substring(member.session!.indexOf('/') + 1));
    expect(find.byTooltip('蜂巢'), findsNothing);
    await tester.tap(find.byType(HeaderHiveKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(RoomPage), findsOneWidget);
  });

  testWidgets('where Hosts are switched there is a row into the hive; it watches nothing for who never went', (
    tester,
  ) async {
    Future<void> sheet({required bool seen}) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(seen),
          overrides: overrides(seen: seen),
          child: MaterialApp(
            theme: testTheme(Brightness.light),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(context: context, builder: (_) => const HiveEntryTile()),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await sheet(seen: false);
    expect(find.text('看 Agent 们在哪、在做什么，拉几个一起做事'), findsOneWidget);

    await sheet(seen: true);
    expect(find.text('看 Agent 们在哪、在做什么，拉几个一起做事'), findsNothing, reason: 'it says what goes on');
    await tester.tap(find.byKey(const ValueKey('hive-entry-tile')));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byType(HivePage), findsOneWidget);
    expect(find.byType(HiveEntryTile), findsNothing, reason: 'the sheet is gone');
  });
}
