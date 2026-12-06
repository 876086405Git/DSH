// Reading which GitHub branch a workspace is on from its .git files.

import 'package:dsh_app/state/pull_request/workspace_git.dart';
import 'package:flutter_test/flutter_test.dart';

/// A host whose only files are [files]; records what was asked.
({HostFileReader read, List<String> asked}) _host(Map<String, String> files) {
  final asked = <String>[];
  return (
    read: (path) async {
      asked.add(path);
      return files[path];
    },
    asked: asked,
  );
}

const _config = '''
[core]
	repositoryformatversion = 0
	bare = false
[remote "origin"]
	url = git@github.com:octo/app.git
	fetch = +refs/heads/*:refs/remotes/origin/*
[branch "main"]
	remote = origin
	merge = refs/heads/main
''';

void main() {
  group('gitHubRepoOf', () {
    test('reads the GitHub forms of a remote URL', () {
      for (final url in [
        'git@github.com:octo/app.git',
        'git@github.com:octo/app',
        'https://github.com/octo/app.git',
        'https://github.com/octo/app/',
        'https://x-access-token:secret@github.com/octo/app.git',
        'ssh://git@github.com/octo/app.git',
        'ssh://git@ssh.github.com:443/octo/app.git',
        'git://github.com/octo/app',
      ]) {
        expect(gitHubRepoOf(url), const GitHubRepo('octo', 'app'), reason: url);
      }
    });

    test('ignores other hosts and local paths', () {
      for (final url in [
        'git@gitlab.com:octo/app.git',
        'https://github.example.com/octo/app.git',
        '/srv/git/app.git',
        r'C:\repos\app',
        'https://github.com/octo',
        'https://github.com/octo/app/tree/main',
        null,
      ]) {
        expect(gitHubRepoOf(url), isNull, reason: url);
      }
    });

    test('compares owners and names without case', () {
      expect(const GitHubRepo('Octo', 'App'), const GitHubRepo('octo', 'app'));
    });
  });

  test('parseGitRemotes keeps each remote url and nothing else', () {
    final remotes = parseGitRemotes('''
# comment
[remote "origin"]
	url = "https://github.com/me/app.git"
	pushurl = git@github.com:me/other.git
[remote "upstream"]
	URL = git@github.com:octo/app.git # the parent
[branch "origin"]
	url = nope
''');
    expect(remotes, {'origin': 'https://github.com/me/app.git', 'upstream': 'git@github.com:octo/app.git'});
  });

  group('readWorkspaceGit', () {
    test('a checkout at the workspace root', () async {
      final host = _host({'/root/app/.git/HEAD': 'ref: refs/heads/feat/pr-row\n', '/root/app/.git/config': _config});
      final git = await readWorkspaceGit(host.read, '/root/app/');
      expect(
        git,
        const WorkspaceGit(branch: 'feat/pr-row', head: GitHubRepo('octo', 'app'), bases: [GitHubRepo('octo', 'app')]),
      );
    });

    test('a folder inside the checkout looks up to it', () async {
      final host = _host({'/root/app/.git/HEAD': 'ref: refs/heads/main', '/root/app/.git/config': _config});
      final git = await readWorkspaceGit(host.read, '/root/app/packages/core');
      expect(git?.branch, 'main');
      expect(host.asked.first, '/root/app/packages/core/.git/HEAD');
    });

    test('a linked worktree reads HEAD from its gitdir and config from commondir', () async {
      final host = _host({
        r'D:\code\app\.claude\worktrees\x/.git': 'gitdir: D:/code/app/.git/worktrees/x\n',
        'D:/code/app/.git/worktrees/x/HEAD': 'ref: refs/heads/claude/x\n',
        'D:/code/app/.git/worktrees/x/commondir': '../..\n',
        'D:/code/app/.git/worktrees/x/../../config': _config,
      });
      final git = await readWorkspaceGit(host.read, r'D:\code\app\.claude\worktrees\x');
      expect(git?.branch, 'claude/x');
      expect(git?.head, const GitHubRepo('octo', 'app'));
    });

    test("a fork asks its upstream before itself", () async {
      final host = _host({
        '/w/.git/HEAD': 'ref: refs/heads/fix',
        '/w/.git/config': '[remote "origin"]\n\turl = https://github.com/me/app\n[remote "upstream"]\n\turl = https://github.com/octo/app\n',
      });
      final git = await readWorkspaceGit(host.read, '/w');
      expect(git?.head, const GitHubRepo('me', 'app'));
      expect(git?.bases, const [GitHubRepo('octo', 'app'), GitHubRepo('me', 'app')]);
    });

    test("the branch's commit: its loose ref, else packed-refs", () async {
      const sha = '0123456789abcdef0123456789abcdef01234567';
      final loose = _host({
        '/w/.git/HEAD': 'ref: refs/heads/feat/x',
        '/w/.git/config': _config,
        '/w/.git/refs/heads/feat/x': '$sha\n',
      });
      expect((await readWorkspaceGit(loose.read, '/w'))?.sha, sha);
      final packed = _host({
        '/w/.git/HEAD': 'ref: refs/heads/feat/x',
        '/w/.git/config': _config,
        '/w/.git/packed-refs':
            '# pack-refs with: peeled fully-peeled sorted\n'
            '1111111111111111111111111111111111111111 refs/heads/feat/xy\n'
            '$sha refs/heads/feat/x\n'
            '^2222222222222222222222222222222222222222\n',
      });
      expect((await readWorkspaceGit(packed.read, '/w'))?.sha, sha);
    });

    test('mid-rebase, the branch being rebased', () async {
      final host = _host({
        '/w/.git/HEAD': '3f2c0e1d3f2c0e1d3f2c0e1d3f2c0e1d3f2c0e1d\n',
        '/w/.git/rebase-merge/head-name': 'refs/heads/feat/x\n',
        '/w/.git/config': _config,
      });
      expect((await readWorkspaceGit(host.read, '/w'))?.branch, 'feat/x');
    });

    test('where the branch is pushed, from its config', () async {
      Future<WorkspaceGit?> read(String branchConfig) => readWorkspaceGit(
        _host({
          '/w/.git/HEAD': 'ref: refs/heads/local',
          '/w/.git/config':
              '[remote "origin"]\n\turl = https://github.com/octo/app\n'
              '[remote "mine"]\n\turl = https://github.com/me/app\n'
              '$branchConfig',
        }).read,
        '/w',
      );
      // Tracking itself on another remote: pushed there.
      final tracked = await read('[branch "local"]\n\tremote = mine\n\tmerge = refs/heads/local\n');
      expect(tracked?.head, const GitHubRepo('me', 'app'));
      expect(tracked?.bases, const [GitHubRepo('octo', 'app'), GitHubRepo('me', 'app')]);
      // Made from another branch it still tracks: pushed under its own name to origin.
      final started = await read('[branch "local"]\n\tremote = mine\n\tmerge = refs/heads/develop\n');
      expect(started?.head, const GitHubRepo('octo', 'app'));
      // A push remote wins; the last of a repeated setting counts.
      final pushed = await read(
        '[branch "local"]\n\tremote = origin\n\tmerge = refs/heads/local\n'
        '\tpushRemote = origin\n\tpushRemote = mine\n',
      );
      expect(pushed?.head, const GitHubRepo('me', 'app'));
      // Pushed off GitHub: no PR, not origin's.
      expect(await read('[branch "local"]\n\tpushRemote = https://gitlab.com/me/app.git\n'), isNull);
      // A remote pushes to its pushurl.
      final mirrored = await read(
        '[remote "gl"]\n\turl = https://gitlab.com/me/app\n\tpushurl = https://github.com/me/fork\n'
        '[branch "local"]\n\tpushRemote = gl\n',
      );
      expect(mirrored?.head, const GitHubRepo('me', 'fork'));
      // `gh pr checkout` of a fork's PR: the PR by number, on the base.
      final checkedOut = await read(
        '[branch "local"]\n\tremote = https://github.com/octo/app.git\n\tmerge = refs/pull/42/head\n',
      );
      expect(checkedOut?.pinned, (repo: const GitHubRepo('octo', 'app'), number: 42));
    });

    group('the selected remote has an explicit pushurl', () {
      Future<GitHubRepo?> pushed(String pushUrl, String rules) async {
        final host = _host({
          '/w/.git/HEAD': 'ref: refs/heads/topic',
          '/w/.git/config':
              '[remote "origin"]\n  url = https://github.com/upstream/app\n'
              '  pushurl = $pushUrl\n$rules',
        });
        return (await readWorkspaceGit(host.read, '/w'))?.head;
      }

      test('expands a repository-local alias, retaining all insteadOf values for its base', () async {
        const rules = '[url "git@github.com:fork/"]\n  insteadOf = work:\n  insteadOf = other:\n';
        expect(await pushed('work:app.git', rules), const GitHubRepo('fork', 'app'));
        expect(await pushed('other:two.git', rules), const GitHubRepo('fork', 'two'));
        expect(await pushed('WORK:app.git', rules), isNull);
      });

      test('checks the final host after the longest matching rewrite', () async {
        const rules =
            '[url "https://gitlab.com/"]\n  insteadOf = https://github.com/\n'
            '[url "https://github.com/fork/"]\n  insteadOf = https://github.com/special/\n';
        expect(await pushed('https://github.com/special/app.git', rules), const GitHubRepo('fork', 'app'));
        expect(await pushed('https://github.com/ordinary/app.git', rules), isNull);
      });

      test('an insteadOf on the header line participates in longest-prefix selection', () async {
        const rules =
            '[url "https://gitlab.com/"]\n  insteadOf = https://github.com/\n'
            '[url "https://github.com/team/"] insteadOf = https://github.com/team/\n';
        expect(await pushed('https://github.com/team/app', rules), const GitHubRepo('team', 'app'));
      });

      test('a bare or commented header still takes its entry from the next line', () async {
        for (final suffix in ['', ' # insteadOf = work:', ' ; insteadOf = work:']) {
          final rules = '[url "https://github.com/team/"]$suffix\n  insteadOf = repo:\n';
          expect(await pushed('repo:app', rules), const GitHubRepo('team', 'app'));
          expect(await pushed('work:app', rules), isNull);
        }
      });

      test('equal matches use the first base even when its section was reopened', () async {
        const rules =
            '[url "https://github.com/first/"]\n  insteadOf = unrelated:\n'
            '[url "https://github.com/second/"]\n  insteadOf = work:\n'
            '[url "https://github.com/first/"]\n  insteadOf = work:\n';
        expect(await pushed('work:app.git', rules), const GitHubRepo('first', 'app'));
      });

      test('rewrites once and ignores pushInsteadOf for an explicit pushurl', () async {
        const rules =
            '[url "nested:"]\n  insteadOf = work:\n'
            '[url "https://github.com/fork/"]\n  insteadOf = nested:\n  pushInsteadOf = push:\n';
        expect(await pushed('work:app.git', rules), isNull);
        expect(await pushed('push:app.git', rules), isNull);
      });
    });

    test('nothing for a detached HEAD, another host, or no checkout', () async {
      expect(
        await readWorkspaceGit(_host({'/w/.git/HEAD': '3f2c0e1d\n', '/w/.git/config': _config}).read, '/w'),
        isNull,
      );
      expect(
        await readWorkspaceGit(
          _host({
            '/w/.git/HEAD': 'ref: refs/heads/main',
            '/w/.git/config': '[remote "origin"]\n\turl = git@gitlab.com:a/b\n',
          }).read,
          '/w',
        ),
        isNull,
      );
      final none = _host({});
      expect(await readWorkspaceGit(none.read, '/root/a'), isNull);
      // Up to the root and no further.
      expect(none.asked, ['/root/a/.git/HEAD', '/root/a/.git', '/root/.git/HEAD', '/root/.git', '/.git/HEAD', '/.git']);
    });
  });
}
