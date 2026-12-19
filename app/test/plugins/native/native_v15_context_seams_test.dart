import 'dart:convert';

import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/workspace_state.dart';
import 'package:dsh_app/ui/chat/artifact_preview.dart';
import 'package:dsh_app/ui/chat/diff_page.dart';
import 'package:dsh_app/ui/chat/render/diff_view.dart';
import 'package:dsh_app/ui/chat/turn_summary.dart';
import 'package:dsh_app/ui/chat/widgets/artifact_card.dart';
import 'package:dsh_app/ui/files/workspace_browser.dart';
import 'package:dsh_app/ui/plugins/native/native_context_actions.dart';
import 'package:dsh_app/ui/session/conversation_overview.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/support/harness.dart';
import '../../files/support/memory_workspace.dart';
import 'support.dart';

Map<String, Object?> _v15Plugin(
  String pkg, {
  required String title,
  List<String> wants = const [],
  Map<String, Object?> extra = const {},
}) => {
  'pkg': pkg,
  'version': '1.0.0',
  'title': title,
  'wants': wants,
  'capabilities': const <String>[],
  'state': 'ok',
  'native': true,
  'contributes': {
    'composer.actions': const [],
    'message.actions': const [],
    'composer.strip': const [],
    'panels': const [],
    ...extra,
  },
  'issues': const [],
};

DshGoContributions _v15Contribs(List<Map<String, Object?>> plugins) =>
    DshGoContributions.fromJson({'v': 1, 'bridge': '0.5.0', 'rev': 'ctx1', 'limits': {}, 'plugins': plugins})!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('context helpers', () {
    test('nativeArtifactId uses seq when present and falls back to turn', () {
      const withSeq = Artifact(path: '/work/report.pdf', origin: ArtifactOrigin.delivered, turn: 2, seq: 17);
      const withoutSeq = Artifact(path: '/work/notes.md', origin: ArtifactOrigin.written, turn: 4);
      expect(nativeArtifactId(withSeq), '17:/work/report.pdf');
      expect(nativeArtifactId(withoutSeq), '4:/work/notes.md');
    });

    test('nativeRelativeWorkspacePath strips root prefix cleanly', () {
      expect(nativeRelativeWorkspacePath('/root/work', '/root/work/src/main.dart'), 'src/main.dart');
      expect(nativeRelativeWorkspacePath('/root/work/', '/root/work/README.md'), 'README.md');
      expect(nativeRelativeWorkspacePath('/root/work', '/root/work'), '');
      expect(nativeRelativeWorkspacePath('/root/work', '/etc/hosts'), '/etc/hosts');
      expect(nativeRelativeWorkspacePath(null, 'src/a.dart'), 'src/a.dart');
    });

    test('filterNativeActionsForPath respects extensions and directory matching', () {
      const dartOnly = NativeAction(
        package: 'p',
        surface: NativeSurface.filesActions,
        id: 'fmt',
        label: 'Format',
        extensions: ['.dart'],
      );
      const any = NativeAction(
        package: 'p',
        surface: NativeSurface.filesActions,
        id: 'inspect',
        label: 'Inspect',
      );
      expect(filterNativeActionsForPath([dartOnly, any], 'lib/App.DART').map((a) => a.id), ['fmt', 'inspect']);
      expect(filterNativeActionsForPath([dartOnly, any], 'README.md').map((a) => a.id), ['inspect']);
      expect(filterNativeActionsForPath([dartOnly, any], 'lib', isDirectory: true).map((a) => a.id), ['inspect']);
    });

    test('nativeDiffHunkScope, nativeDiffHunkPatch and capNativeDiffContext stay within 16 KiB UTF-8', () {
      const hunk = DiffHunk(
        edit: 1,
        oldStart: 10,
        newStart: 10,
        lines: [
          DiffLine(DiffLineKind.context, ' void main() {'),
          DiffLine(DiffLineKind.del, '-  oldCall();'),
          DiffLine(DiffLineKind.add, '+  newCall();'),
          DiffLine(DiffLineKind.add, '+  extra();'),
        ],
      );
      const file = FileChange(
        path: 'lib/a.dart',
        created: false,
        added: 2,
        removed: 1,
        lines: [],
        edits: 1,
        hunks: [hunk],
      );
      expect(nativeDiffHunkScope(hunk, index: 0), '10:2,10:3');
      final patch = nativeDiffHunkPatch(file, hunk);
      expect(patch, contains('--- a/lib/a.dart'));
      expect(patch, contains('@@ -10,2 +10,3 @@'));
      expect(patch, contains('+  newCall();'));

      final hugeCjk = '汉' * 7000; // 21,000 UTF-8 bytes
      final capped = capNativeDiffContext(hugeCjk);
      expect(utf8.encode(capped).length, lessThanOrEqualTo(nativeDiffContextMaxBytes));
      expect(utf8.encode(capped).length, greaterThan(nativeDiffContextMaxBytes - 4));
    });
  });

  group('overview.cards seam', () {
    testWidgets('renders declarative card, invokes with overview.cards scope, and isolates sibling errors', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = FakeBridge(
        _v15Contribs([
          _v15Plugin(
            'broken-plugin',
            title: '坏掉的卡',
            extra: {
              'overview.cards': [
                {'id': 'bad', 'title': '故障状态', 'ready': true, 'live': false},
              ],
            },
          ),
          _v15Plugin(
            'metrics-plugin',
            title: '统计插件',
            extra: {
              'overview.cards': [
                {'id': 'summary', 'title': '会话统计', 'ready': true, 'live': false},
              ],
            },
          ),
          _v15Plugin(
            'ext-only',
            title: '外部专用',
            extra: {
              'overview.cards': [
                {'id': 'ext', 'title': '不应显示', 'ready': true, 'live': false, 'backends': ['external']},
              ],
            },
          ),
        ]),
      );
      // broken-plugin/bad intentionally missing from bridge.views -> triggers dsh-go/not-found.
      bridge.views['metrics-plugin/summary'] = const DshGoView(
        pkg: 'metrics-plugin',
        id: 'summary',
        rev: 'v1',
        title: '会话统计',
        view: {
          'v': 1,
          'type': 'stack',
          'children': [
            {'type': 'text', 'text': '已完成 3 个任务'},
            {
              'type': 'actions',
              'items': [
                {'label': '刷新指标', 'action': 'refresh-metrics'},
              ],
            },
          ],
        },
        data: {},
        live: false,
      );

      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: ConversationOverview(sessionId: 's1'),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester);

      // Scroll down past _Basics to reach NativeOverviewCards inside ConversationOverview.
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await pumpFrames(tester);

      // Broken card renders isolated retry control while valid sibling still renders cleanly
      // inside ConversationOverview.
      expect(find.byKey(const ValueKey('overview-card-retry|broken-plugin|bad')), findsOneWidget);
      expect(find.text('会话统计'), findsOneWidget);
      expect(find.text('统计插件'), findsOneWidget);
      expect(find.text('已完成 3 个任务'), findsOneWidget);
      expect(find.text('不应显示'), findsNothing);

      // Tapping an action inside the overview card sends overview.cards surface + backend scope.
      await tester.ensureVisible(find.text('刷新指标'));
      await tester.tap(find.text('刷新指标'));
      await pumpFrames(tester);
      expect(bridge.invocations, hasLength(1));
      final inv = bridge.invocations.single;
      expect(inv.pkg, 'metrics-plugin');
      expect(inv.surface, 'overview.cards');
      expect(inv.id, 'summary');
      expect(inv.action, 'refresh-metrics');
      expect(inv.scope, const DshGoScope(sessionId: 's1', backend: 'dsh'));
    });
  });

  group('files.actions seam', () {
    testWidgets('filters by extension in WorkspaceBrowser and sends relative path in scope', (tester) async {
      usePhoneView(tester);
      final workspace = MemoryWorkspace(
        root: '/root/work',
        files: {
          'src/main.dart': 'void main() {}',
          'README.txt': 'hello',
        },
      );
      final bridge = FakeBridge(
        _v15Contribs([
          _v15Plugin(
            'linter',
            title: '代码检查',
            extra: {
              'files.actions': [
                {'id': 'analyze', 'label': '分析 Dart', 'extensions': ['.dart'], 'ready': true},
                {'id': 'info', 'label': '查看元信息', 'ready': true},
              ],
            },
          ),
        ]),
      );

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: WorkspaceBrowser(
              sessionId: 's1',
              initialPath: 'src',
              builder: (context, slivers, _) => CustomScrollView(slivers: slivers),
            ),
          ),
          overrides: [
            ...nativeOverrides(bridge),
            workspaceSourceProvider('s1').overrideWithValue(workspace),
            workspaceRootProvider('s1').overrideWithValue('/root/work'),
            artifactFilesProvider.overrideWithValue(ArtifactFiles(connection: null, channel: const FilesChannel())),
          ],
        ),
      );
      await pumpFrames(tester);

      // Trailing row action button appears for matching file and opens menu with files.actions.
      final rowBtn = find.byKey(const ValueKey('workspace-file-actions|src/main.dart'));
      expect(rowBtn, findsOneWidget);
      await tester.tap(rowBtn);
      await tester.pumpAndSettle();

      expect(find.text('代码检查'), findsOneWidget);
      expect(find.text('分析 Dart'), findsOneWidget);
      expect(find.text('查看元信息'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('context-action|files.actions|linter|analyze')));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(1));
      final inv = bridge.invocations.single;
      expect(inv.pkg, 'linter');
      expect(inv.surface, 'files.actions');
      expect(inv.id, 'analyze');
      expect(inv.scope, const DshGoScope(sessionId: 's1', path: 'src/main.dart', backend: 'dsh'));

      // Non-.dart file hides the .dart-only action while keeping extensionless action.
      await tester.tap(find.text('工作区'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-file-actions|README.txt')));
      await tester.pumpAndSettle();
      expect(find.text('分析 Dart'), findsNothing);
      expect(find.text('查看元信息'), findsOneWidget);
      Navigator.of(tester.element(find.text('查看元信息'))).pop();
      await tester.pumpAndSettle();

      // Folder menu only shows extensionless actions and sends relative folder path.
      await tester.tap(find.byKey(const ValueKey('workspace-file-actions|src')));
      await tester.pumpAndSettle();
      expect(find.text('分析 Dart'), findsNothing);
      expect(find.text('查看元信息'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('context-action|files.actions|linter|info')));
      await tester.pumpAndSettle();
      expect(bridge.invocations, hasLength(2));
      expect(bridge.invocations.last.scope, const DshGoScope(sessionId: 's1', path: 'src', backend: 'dsh'));
    });
  });

  group('artifacts.actions seam', () {
    testWidgets('ArtifactTile menu mounts artifacts.actions with synthetic artifactId and extension filter', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = FakeBridge(
        _v15Contribs([
          _v15Plugin(
            'exporter',
            title: '导出助手',
            extra: {
              'artifacts.actions': [
                {'id': 'send-pdf', 'label': '归档 PDF', 'extensions': ['.pdf'], 'ready': true},
                {'id': 'ocr-png', 'label': '图片 OCR', 'extensions': ['.png'], 'ready': true},
              ],
            },
          ),
        ]),
      );
      const artifact = Artifact(path: '/work/report.pdf', origin: ArtifactOrigin.delivered, turn: 2, seq: 17);

      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: ArtifactTile(sessionId: 's1', artifact: artifact),
          ),
          overrides: [
            ...nativeOverrides(bridge),
            artifactFilesProvider.overrideWithValue(ArtifactFiles(connection: null, channel: const FilesChannel())),
          ],
        ),
      );
      await pumpFrames(tester);

      await tester.tap(find.byIcon(AppIcons.more));
      await tester.pumpAndSettle();

      expect(find.text('导出助手'), findsOneWidget);
      expect(find.text('归档 PDF'), findsOneWidget);
      expect(find.text('图片 OCR'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('context-action|artifacts.actions|exporter|send-pdf')));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(1));
      final inv = bridge.invocations.single;
      expect(inv.pkg, 'exporter');
      expect(inv.surface, 'artifacts.actions');
      expect(inv.id, 'send-pdf');
      expect(
        inv.scope,
        const DshGoScope(
          sessionId: 's1',
          path: '/work/report.pdf',
          artifactId: '17:/work/report.pdf',
          backend: 'dsh',
        ),
      );
    });

    testWidgets('ArtifactPreviewPage menu mounts artifacts.actions with turn fallback artifactId', (tester) async {
      usePhoneView(tester);
      final workspace = MemoryWorkspace(root: '/work', files: {'notes.md': '# Hello\nBody'});
      final bridge = FakeBridge(
        _v15Contribs([
          _v15Plugin(
            'md-tools',
            title: '文档工具',
            extra: {
              'artifacts.actions': [
                {'id': 'publish', 'label': '发布笔记', 'extensions': ['.md'], 'ready': true},
              ],
            },
          ),
        ]),
      );
      const artifact = Artifact(path: '/work/notes.md', origin: ArtifactOrigin.written, turn: 4);

      await tester.pumpWidget(
        testApp(
          const ArtifactPreviewPage(sessionId: 's1', artifact: artifact),
          overrides: [
            ...nativeOverrides(bridge),
            workspaceSourceProvider('s1').overrideWithValue(workspace),
            workspaceRootProvider('s1').overrideWithValue('/work'),
            artifactFilesProvider.overrideWithValue(ArtifactFiles(connection: null, channel: const FilesChannel())),
          ],
        ),
      );
      await pumpFrames(tester);

      await tester.tap(find.byIcon(AppIcons.more));
      await tester.pumpAndSettle();

      expect(find.text('文档工具'), findsOneWidget);
      expect(find.text('发布笔记'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('context-action|artifacts.actions|md-tools|publish')));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(1));
      expect(
        bridge.invocations.single.scope,
        const DshGoScope(
          sessionId: 's1',
          path: '/work/notes.md',
          artifactId: '4:/work/notes.md',
          backend: 'dsh',
        ),
      );
    });
  });

  group('diff.actions seam', () {
    const hunk0 = DiffHunk(
      edit: 1,
      oldStart: 10,
      newStart: 10,
      lines: [
        DiffLine(DiffLineKind.context, ' void main() {'),
        DiffLine(DiffLineKind.del, '-  oldCall();'),
        DiffLine(DiffLineKind.add, '+  newCall();'),
        DiffLine(DiffLineKind.add, '+  extra();'),
      ],
    );
    const hunk1 = DiffHunk(
      edit: 1,
      oldStart: 30,
      newStart: 31,
      lines: [
        DiffLine(DiffLineKind.context, ' int answer() {'),
        DiffLine(DiffLineKind.add, '+  return 42;'),
      ],
    );
    final dartFile = FileChange(
      path: 'lib/a.dart',
      created: false,
      added: 3,
      removed: 1,
      lines: [...hunk0.lines, ...hunk1.lines],
      edits: 1,
      hunks: const [hunk0, hunk1],
    );

    testWidgets('standalone ChangeDiffPage with no session does not boot connection providers', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(testApp(ChangeDiffPage(files: [dartFile])));
      await pumpFrames(tester, 4);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('diff-plugin-actions')), findsNothing);
    });

    testWidgets('hides plugin buttons when no diff.actions match', (tester) async {
      usePhoneView(tester);
      final bridge = FakeBridge(_v15Contribs([]));
      await tester.pumpWidget(
        testApp(
          ChangeDiffPage(files: [dartFile], sessionId: 's1'),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester);

      expect(find.byKey(const ValueKey('diff-plugin-actions')), findsNothing);
      expect(find.byKey(const ValueKey('diff-hunk-actions-0')), findsNothing);
    });

    testWidgets('runs file-level and hunk-level diff.actions with wants:diff consent and bounded diff payload', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = FakeBridge(
        _v15Contribs([
          _v15Plugin(
            'reviewer',
            title: '评审助手',
            wants: ['diff'],
            extra: {
              'diff.actions': [
                {'id': 'explain', 'label': '解释改动', 'extensions': ['.dart'], 'ready': true},
              ],
            },
          ),
          _v15Plugin(
            'tagger',
            title: '标签工具',
            extra: {
              'diff.actions': [
                {'id': 'mark', 'label': '记入清单', 'ready': true},
              ],
            },
          ),
        ]),
      );

      await tester.pumpWidget(
        testApp(
          ChangeDiffPage(files: [dartFile], sessionId: 's1'),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester);

      // 1) File-level action with wants: ["diff"] prompts once, then forwards file patch.
      await tester.tap(find.byKey(const ValueKey('diff-plugin-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('context-action|diff.actions|reviewer|explain')));
      await tester.pumpAndSettle();

      // First-time diff consent dialog.
      expect(find.text('允许'), findsOneWidget);
      await tester.tap(find.text('允许'));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(1));
      final fileInv = bridge.invocations.single;
      expect(fileInv.surface, 'diff.actions');
      expect(fileInv.scope, const DshGoScope(sessionId: 's1', path: 'lib/a.dart', backend: 'dsh'));
      expect(fileInv.diff, contains('@@ -10,2 +10,3 @@'));
      expect(fileInv.diff, contains('@@ -30,1 +31,2 @@'));

      // 2) Hunk-level action sends hunk scope + single-hunk diff without re-prompting.
      await tester.tap(find.byKey(const ValueKey('diff-hunk-actions-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('context-action|diff.actions|reviewer|explain')));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(2));
      final hunkInv = bridge.invocations.last;
      expect(hunkInv.scope, const DshGoScope(sessionId: 's1', path: 'lib/a.dart', hunk: '10:2,10:3', backend: 'dsh'));
      expect(hunkInv.diff, contains('@@ -10,2 +10,3 @@'));
      expect(hunkInv.diff, isNot(contains('return 42')));

      // 3) Plugin without wants: ["diff"] runs without consent and never receives diff text.
      await tester.tap(find.byKey(const ValueKey('diff-plugin-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('context-action|diff.actions|tagger|mark')));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(3));
      expect(bridge.invocations.last.pkg, 'tagger');
      expect(bridge.invocations.last.diff, isNull);
    });
  });
}
