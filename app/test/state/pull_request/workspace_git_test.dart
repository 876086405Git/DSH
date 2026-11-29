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
