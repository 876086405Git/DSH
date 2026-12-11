// 对话详情: entry from the chat header, tab switching, the changes and files
// tabs, and goldens (light + dark) of every tab over the synthetic timed
// session (test/chat/support/run_info_fixture.dart). Regenerate with
// `flutter test --update-goldens test/session/session_detail_test.dart`.

import 'dart:async';

import 'package:dsh_app/state/adaptive_layout_state.dart' show SessionDetailTabController, sessionDetailTabProvider;
import 'package:dsh_app/state/chat_reveal.dart';
import 'package:dsh_app/state/features_state.dart' show jobsProvider;
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/state/usage_state.dart';
import 'package:dsh_app/state/workspace_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/diff_page.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/trajectory_sheet.dart' show TrajectoryList;
import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart';
import 'package:dsh_app/ui/session/workspace_files.dart';
import 'package:dsh_client/dsh_client.dart' show JobInfo, UserChatItem;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import '../chat/support/run_info_fixture.dart';
import '../files/support/memory_workspace.dart';

/// Serves fixed projections instead of watching the Host.
class FakePanels extends SessionPanelsController {
  FakePanels(super.sessionId, this.panels);
  final SessionPanels panels;

  @override
  SessionPanels build() => panels;
}

/// An in-memory workspace (test/files/support/memory_workspace.dart).
class FakeWorkspaceFiles extends MemoryWorkspace {
  FakeWorkspaceFiles()
    : super(
        files: {
          'README.md':
              '# Login demo\n\nA tiny Flutter login demo.\n\n## Run\n\n'
              'flutter pub get\nflutter run',
          '.gitignore': 'build/\n',
          'pubspec.yaml': 'name: login_demo\n',
        },
        folders: {'app/lib', 'test'},
        // Another year: the row shows a date, whatever day the test runs.
        modified: DateTime(2024, 3, 2, 10),
      );

  /// Folders listed, in order ('' = the workspace root).
  List<String> get requested => [
    for (final call in calls)
      if (call.startsWith('list ')) call.substring(5),
  ];
}

const _usage = SessionUsage(
  uncachedInput: 10446,
  cacheRead: 126208,
  output: 2532,
  pressureTokens: 21800,
  contextWindow: 1000000,
  systemTokens: 1467,
  toolsTokens: 5157,
  messageTokens: 15176,
  turns: 2,
);

const _goal = SessionGoal(objective: '修好登录的重复提交,并让测试覆盖连点', phase: 'active', roundsStarted: 2, maxRounds: 8);

late FakeWorkspaceFiles _files;

/// 后台 left selected on another chat.
class _RememberedJobs extends SessionDetailTabController {
  @override
  SessionTab build() => SessionTab.jobs;
}

List<Override> _overrides(ChatHarness harness, {SessionPanels? panels}) => [
  ...harness.overrides,
  sessionPanelsProvider.overrideWith2((id) => FakePanels(id, panels ?? SessionPanels.empty)),
  workspaceSourceProvider.overrideWith((ref, id) => _files),
  workspaceRootProvider.overrideWith((ref, id) => null),
];

Future<void> _pumpPage(
  WidgetTester tester, {
  bool finished = false,
  SessionTab tab = SessionTab.trajectory,
  Brightness brightness = Brightness.light,
  SessionPanels? panels,
}) async {
  usePhoneView(tester);
  mockClipboard(tester);
  final harness = ChatHarness(
    session: 's1',
    states: {'s1': runInfoState(finished: finished)},
    usage: const {'s1': _usage},
  );
  await tester.pumpWidget(
    testApp(
      SessionDetailPage(sessionId: 's1', initialTab: tab),
      brightness: brightness,
      overrides: _overrides(harness, panels: panels),
    ),
  );
  await pumpFrames(tester, 6);
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    chatClock = () => DateTime(2026, 10, 23, 15, 20);
  });

  setUp(() {
    _files = FakeWorkspaceFiles();
    runClock = () => runInfoTestDispatched.add(const Duration(milliseconds: 12300));
  });

  tearDown(() => runClock = DateTime.now);

  group('behaviour', () {
    testWidgets('the header title opens the page; segments switch tabs', (tester) async {
      usePhoneView(tester);
      final harness = ChatHarness(session: 's1', states: {'s1': runInfoState()}, usage: const {'s1': _usage});
      await tester.pumpWidget(testApp(const ChatScreen(), overrides: _overrides(harness)));
      await pumpFrames(tester, 6);
      await tester.tap(find.text('修复登录重复提交'));
      await pumpFrames(tester, 8);
      expect(find.byType(SessionDetailPage), findsOneWidget);
      // The hero: rounds and the figures.
      expect(find.text('共 2 轮 · 进行中'), findsOneWidget);
      expect(find.text('改动文件'), findsOneWidget);
      // No subagent was ever called: no such tab.
      expect(find.text('子代理'), findsNothing);
      // Newest turn first and open; the older one is collapsed.
      expect(find.text('第 2 轮'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('第 1 轮'),
        200,
        scrollable: find.descendant(of: find.byType(TrajectoryTab), matching: find.byType(Scrollable)).first,
      );
      expect(find.text('第 1 轮'), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);

      await tester.tap(find.text('进度'));
      await pumpFrames(tester, 8);
      expect(find.text('跑一遍测试确认'), findsOneWidget);
      expect(find.text('4/5'), findsOneWidget);

      // A screen reader's tap switches too (#157).
      final semantics = tester.ensureSemantics();
      tester.semantics.tap(find.semantics.byLabel('轨迹'));
      await pumpFrames(tester, 8);
      expect(find.text('第 2 轮'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a turn tapped in 轨迹: the page steps back, the chat lands on its prompt', (tester) async {
      usePhoneView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {'s1': runInfoState(finished: true)},
        usage: const {'s1': _usage},
      );
      await tester.pumpWidget(testApp(const ChatScreen(), overrides: _overrides(harness)));
      await pumpFrames(tester, 6);
      final first = harness.controllers['s1']!.state.items.whereType<UserChatItem>().first;
      await tester.tap(find.text('修复登录重复提交'));
      await pumpFrames(tester, 8);
      await tester.scrollUntilVisible(
        find.text('第 1 轮'),
        200,
        scrollable: find.descendant(of: find.byType(TrajectoryTab), matching: find.byType(Scrollable)).first,
      );

      await tester.tap(find.text('第 1 轮'));
      await pumpFrames(tester, 10);

      expect(find.byType(SessionDetailPage), findsNothing);
      final prompt = find.textContaining(first.text.trim().split('\n').first);
      expect(prompt.hitTestable(), findsWidgets);
    });

    testWidgets('a turn card\'s chevron strip opens its steps instead', (tester) async {
      await _pumpPage(tester, finished: true);
      final collapsed = find.text('第 1 轮');
      await tester.scrollUntilVisible(
        collapsed,
        200,
        scrollable: find.descendant(of: find.byType(TrajectoryTab), matching: find.byType(Scrollable)).first,
      );
      // Finished turns start folded.
      final steps = find.byType(TrajectoryList);
      final open = tester.widgetList(steps).length;
      final card = tester.getRect(find.ancestor(of: collapsed, matching: find.byType(Material)).first);

      await tester.tapAt(Offset(card.right - 20, card.top + 20));
      await pumpFrames(tester, 6);

      expect(tester.widgetList(steps).length, open + 1, reason: 'its steps open');
      final container = ProviderScope.containerOf(tester.element(find.byType(SessionDetailPage)));
      expect(container.read(chatRevealProvider), isNull, reason: 'not a trip to the chat');
    });

    testWidgets('后台 comes with the first background job, its count in the head', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final jobs = StreamController<List<JobInfo>>();
      addTearDown(jobs.close);
      final harness = ChatHarness(session: 's1', states: {'s1': runInfoState()}, usage: const {'s1': _usage});
      await tester.pumpWidget(
        testApp(
          const SessionDetailPage(sessionId: 's1'),
          overrides: [..._overrides(harness), jobsProvider.overrideWith((ref, id) => jobs.stream)],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.text('后台'), findsNothing);
      jobs.add([const JobInfo(id: 'j1', kind: 'bash', label: 'npm run dev', status: 'running')]);
      await pumpFrames(tester, 6);
      expect(find.text('后台任务'), findsOneWidget, reason: 'the head counts the running job');
      await tester.tap(find.text('后台'));
      await pumpFrames(tester, 8);
      expect(find.byType(JobsTab), findsOneWidget);
      expect(find.text('npm run dev'), findsOneWidget);
    });

    testWidgets('a 后台 remembered from another chat does not carry into one without jobs', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final harness = ChatHarness(session: 's1', states: {'s1': runInfoState()}, usage: const {'s1': _usage});
      await tester.pumpWidget(
        testApp(
          const SessionDetailPage(sessionId: 's1', mode: SessionDetailMode.sheet),
          overrides: [..._overrides(harness), sessionDetailTabProvider.overrideWith(_RememberedJobs.new)],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.text('后台'), findsNothing);
      expect(find.byType(TrajectoryTab), findsOneWidget);
    });

    testWidgets('changes: one row per file across turns → change page', (tester) async {
      await _pumpPage(tester, tab: SessionTab.changes);
      expect(find.text('改动了 3 个文件'), findsOneWidget);
      expect(find.textContaining('第 2 轮'), findsOneWidget);
      await tester.tap(find.text('README.md'));
      await pumpFrames(tester, 8);
      expect(find.byType(ChangeDiffPage), findsOneWidget);
      expect(find.text('对话改动'), findsOneWidget);
    });

    testWidgets('files: browse into a folder, preview a file', (tester) async {
      await _pumpPage(tester, tab: SessionTab.files);
      expect(find.text('pubspec.yaml'), findsOneWidget);
      await tester.tap(find.text('app'));
      await pumpFrames(tester, 4);
      expect(_files.requested, ['', 'app']);
      expect(find.text('lib'), findsOneWidget);
      await tester.tap(find.text('工作区'));
      await pumpFrames(tester, 4);
      await tester.tap(find.text('README.md'));
      await pumpFrames(tester, 8);
      expect(find.byType(FilePreviewPage), findsOneWidget);
      expect(find.textContaining('flutter pub get', findRichText: true), findsWidgets);
    });
  });

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';

    group('goldens ($suffix)', () {
      for (final tab in [
        SessionTab.trajectory,
        SessionTab.changes,
        SessionTab.files,
        SessionTab.progress,
        SessionTab.context,
      ]) {
        testWidgets(tab.label, (tester) async {
          await _pumpPage(
            tester,
            tab: tab,
            brightness: brightness,
            panels: tab == SessionTab.progress ? const SessionPanels(goal: _goal) : null,
          );
          await expectLater(
            find.byType(SessionDetailPage),
            matchesGoldenFile('goldens/session_${tab.name}_$suffix.png'),
          );
        });
      }
    });
  }
}
