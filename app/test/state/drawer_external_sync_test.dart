import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'read_list_refresh_test.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('sameWorkspacePath', () {
    test('normalizes Windows drive paths, slashes, trailing separators, and case', () {
      expect(sameWorkspacePath(r'D:\Code\dsh-go\', 'd:/code/dsh-go'), isTrue);
      expect(sameWorkspacePath(r'C:\', 'c:/'), isTrue);
      expect(sameWorkspacePath(r'\\server\share\repo\', '//SERVER/Share/repo'), isTrue);
      expect(sameWorkspacePath(r'D:\Code\dsh-go', r'D:\Code\other'), isFalse);
    });

    test('normalizes POSIX trailing slashes while keeping case sensitivity', () {
      expect(sameWorkspacePath('/home/agent/repo/', '/home/agent/repo'), isTrue);
      expect(sameWorkspacePath('/', '/'), isTrue);
      expect(sameWorkspacePath('/home/Agent', '/home/agent'), isFalse);
      expect(sameWorkspacePath('relative/path', 'relative/path'), isFalse);
      expect(sameWorkspacePath('', ''), isFalse);
    });
  });

  group('drawerScopeProvider external workspace fallback', () {
    test('shows externally-created cold sessions matching workspace path and keeps them after opening', () async {
      final host = ListHost('win');
      const wsA = Workspace(workspaceId: 'w-a', path: r'D:\code\repo-a', title: 'Repo A', sessionIds: ['known-1']);
      const wsB = Workspace(workspaceId: 'w-b', path: r'D:\code\repo-b', title: 'Repo B', sessionIds: ['claimed-b']);
      final registry = SwitchWorkspaces(
        const WorkspacesState(
          status: WorkspacesStatus.ready,
          workspaces: [wsA, wsB],
          archivedSessionIds: ['archived-ext'],
        ),
      );
      final prefs = SwitchWorkspacePrefs(const WorkspacePrefs(loaded: true, selected: 'w-a'));

      host.carrier.handlers['session/list'] = (_) => {
        'items': [
          {
            'sessionId': 'known-1',
            'updatedAt': 1793000001000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': r'D:\code\repo-a',
            'projections': {
              'kind': 'cached',
              'asOfSeq': 10,
              'values': {'title': 'Known session'},
            },
          },
          // Created in DSH Desktop after `dsh web` started: missing from workspace.sessionIds and no projections.
          {
            'sessionId': 'ext-desktop-1',
            'updatedAt': 1793000005000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': 'd:/code/repo-a/',
          },
          // External session in another workspace directory: must stay out of Repo A.
          {
            'sessionId': 'ext-other-dir',
            'updatedAt': 1793000006000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': r'D:\code\repo-b',
          },
          // Archived external session in Repo A: must stay hidden.
          {
            'sessionId': 'archived-ext',
            'updatedAt': 1793000007000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': r'D:\code\repo-a',
          },
          // Already explicitly attached to wsB: must never leak into wsA even if cwd matches.
          {
            'sessionId': 'claimed-b',
            'updatedAt': 1793000008000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': r'D:\code\repo-a',
          },
          // Pre-existing unattached session WITH cached projections: must stay hidden (#52 contract).
          {
            'sessionId': 'preexisting-unattached',
            'updatedAt': 1793000009000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': r'D:\code\repo-a',
            'projections': {
              'kind': 'hints',
              'asOfSeq': 3,
              'values': {'title': 'Earlier unattached'},
            },
          },
        ],
      };

      final c = ProviderContainer(overrides: listOverrides(host, workspaces: registry, prefs: prefs));
      addTearDown(c.dispose);
      await c.read(sessionsProvider.future);

      final beforeOpen = c.read(drawerScopeProvider)!;
      expect(beforeOpen.sessions.map((s) => s.sessionId), ['ext-desktop-1', 'known-1']);

      // Opening ext-desktop-1 in DSH Go activates it in `dsh web` (agentAvailable=true, sequenced projections)
      // while the stale workspace/follow snapshot still lacks ext-desktop-1. It must remain visible.
      host.carrier.handlers['session/list'] = (_) => {
        'items': [
          {
            'sessionId': 'known-1',
            'updatedAt': 1793000001000,
            'running': false,
            'blank': false,
            'agentAvailable': false,
            'cwd': r'D:\code\repo-a',
            'projections': {
              'kind': 'cached',
              'asOfSeq': 10,
              'values': {'title': 'Known session'},
            },
          },
          {
            'sessionId': 'ext-desktop-1',
            'updatedAt': 1793000010000,
            'running': false,
            'blank': false,
            'agentAvailable': true,
            'cwd': 'd:/code/repo-a/',
            'projections': {
              'kind': 'sequenced',
              'asOfSeq': 12,
              'values': {'title': 'Desktop chat'},
            },
          },
        ],
      };
      await c.read(sessionsProvider.notifier).refresh();

      final afterOpen = c.read(drawerScopeProvider)!;
      expect(afterOpen.sessions.map((s) => s.sessionId), ['ext-desktop-1', 'known-1']);
    });
  });
}
