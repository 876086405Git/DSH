// Which branch of which GitHub repository a conversation's workspace has checked
// out, read from its `.git` through the Host's workspace files (the reads the 文件
// tab makes), so every host answers without git on its PATH or a bridge route:
//
//   <dir>/.git/HEAD        ref: refs/heads/<branch>     (detached: no PR, unless a
//                                                        rebase names the branch in
//                                                        rebase-merge/head-name)
//   <dir>/.git             gitdir: <path>               (a linked worktree: HEAD is
//                                                        there, config in commondir)
//   <common>/config        [remote "origin"] url = …    (where branches are pushed)
//                          [remote "upstream"] url = …  (a fork's parent)
//                          [branch "<branch>"]          (where this one is pushed,
//                            remote / pushRemote / merge  or the PR `gh pr
//                                                        checkout` made)
//   <common>/refs/heads/<branch>, packed-refs           (the branch's commit)
//
// The workspace may be a folder inside the checkout, so `.git` is looked for from
// the cwd up. Files outside the workspace can be read (only listing is fenced in).

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

/// `owner/name` on github.com.
@immutable
class GitHubRepo {
  const GitHubRepo(this.owner, this.name);

  final String owner, name;

  @override
  bool operator ==(Object other) =>
      other is GitHubRepo &&
      other.owner.toLowerCase() == owner.toLowerCase() &&
      other.name.toLowerCase() == name.toLowerCase();

  @override
  int get hashCode => Object.hash(owner.toLowerCase(), name.toLowerCase());

  @override
  String toString() => '$owner/$name';
}

/// A checkout on a branch whose remote is on GitHub.
@immutable
class WorkspaceGit {
  const WorkspaceGit({required this.branch, required this.head, required this.bases, this.sha, this.pinned});

  /// The local branch; its PR's head has the same name.
  final String branch;

  /// Where the branch is pushed: its push remote, the remote it tracks under
  /// its own name, else `origin`.
  final GitHubRepo head;

  /// Where its pull request may be: a fork's `upstream`, `origin`, [head].
  final List<GitHubRepo> bases;

  /// The branch's commit, when it could be read.
  final String? sha;

  /// The PR `gh pr checkout` checked out (`merge = refs/pull/<n>/head`).
  final ({GitHubRepo repo, int number})? pinned;

  /// The same branch of the same repositories, whatever commit it is on.
  bool sameBranchAs(WorkspaceGit? other) =>
      other != null &&
      other.branch == branch &&
      other.head == head &&
      listEquals(other.bases, bases) &&
      other.pinned == pinned;

  @override
  bool operator ==(Object other) => other is WorkspaceGit && sameBranchAs(other) && other.sha == sha;

  @override
  int get hashCode => Object.hash(branch, head, Object.hashAll(bases), sha, pinned);
}

/// Reads one file of the Host; null when there is none at [path] (missing, or a
/// directory). Anything else (the Host unreachable) throws.
typedef HostFileReader = Future<String?> Function(String path);

/// [HostFileReader] over the workspace files of [sessionId].
HostFileReader workspaceFileReader(DshClient client, String sessionId) => (path) async {
  try {
    return (await client.readWorkspaceText(sessionId, path, limit: 2000)).text;
  } on DshRemoteException catch (error) {
    if (error.code.startsWith('workspace-file/')) return null;
    rethrow;
  }
};

/// The checkout [cwd] is in, or null: not in one, on no branch, or not pushed
/// to GitHub.
Future<WorkspaceGit?> readWorkspaceGit(HostFileReader read, String cwd) async {
  String? head, gitDir, common;
  String? dir = _trimSeparators(cwd);
  // Deep enough for any real project; a path that is not in a checkout ends at
  // the root well before.
  for (var depth = 0; dir != null && depth < 24 && head == null; depth++, dir = _parent(dir)) {
    final dotGit = _join(dir, '.git');
    head = await read(_join(dotGit, 'HEAD'));
    if (head != null) {
      gitDir = common = dotGit;
      break;
    }
    final link = await read(dotGit);
    if (link == null) continue;
    final target = RegExp(r'^gitdir:\s*(.+?)\s*$', multiLine: true).firstMatch(link)?.group(1);
    if (target == null) return null;
    gitDir = _resolve(dir, target);
    head = await read(_join(gitDir, 'HEAD'));
    if (head == null) return null;
    final commondir = (await read(_join(gitDir, 'commondir')))?.trim();
    common = commondir == null || commondir.isEmpty ? gitDir : _resolve(gitDir, commondir);
  }
  if (head == null || gitDir == null || common == null) return null;
  final branchRef = RegExp(r'^refs/heads/(\S+)');
  var branch = RegExp(r'^ref:\s*refs/heads/(\S+)').firstMatch(head.trim())?.group(1);
  // Mid-rebase HEAD is detached; the branch being rebased is written down.
  for (final rebase in const ['rebase-merge', 'rebase-apply']) {
    if (branch != null) break;
    final name = await read(_join(_join(gitDir, rebase), 'head-name'));
    branch = name == null ? null : branchRef.firstMatch(name.trim())?.group(1);
  }
  if (branch == null) return null;
  final (values: config, :insteadOf) = _parseGitConfig(await read(_join(common, 'config')) ?? '');
  // A branch's remote may be a URL itself (`gh pr checkout` of a fork's PR);
  // pushing goes to a remote's pushurl when it has one.
  GitHubRepo? remote(String? name, {bool push = false}) {
    if (name == null) return null;
    final pushUrl = push ? config['remote.$name.pushurl'] : null;
    if (pushUrl != null) return gitHubRepoOf(_rewritePushUrl(pushUrl, insteadOf));
    return gitHubRepoOf(config['remote.$name.url']) ?? gitHubRepoOf(name);
  }

  final origin = remote('origin');
  final upstream = remote('upstream');
  final tracking = remote(config['branch.$branch.remote']);
  final merge = config['branch.$branch.merge'] ?? '';
  // A branch made from `origin/main` tracks it but is pushed under its own
  // name, so the remote it tracks counts only for that same name. Pushed off
  // GitHub, it has no PR there (not origin's).
  final pushed = remote(
    config['branch.$branch.pushremote'] ??
        config['remote.pushdefault'] ??
        (merge == 'refs/heads/$branch' ? config['branch.$branch.remote'] : null) ??
        'origin',
    push: true,
  );
  if (pushed == null) return null;
  final pull = RegExp(r'^refs/pull/(\d+)/head$').firstMatch(merge);
  return WorkspaceGit(
    branch: branch,
    head: pushed,
    bases: {?upstream, ?origin, ?tracking, pushed}.toList(),
    sha: await _commitOf(read, common, branch),
    pinned: pull != null && tracking != null ? (repo: tracking, number: int.parse(pull.group(1)!)) : null,
  );
}

/// The commit [branch] is on: its loose ref, else its line in packed-refs.
Future<String?> _commitOf(HostFileReader read, String common, String branch) async {
  final sha = RegExp(r'^[0-9a-f]{40}(?:[0-9a-f]{24})?$');
  final loose = (await read(_join(common, 'refs/heads/$branch')))?.trim();
  if (loose != null && sha.hasMatch(loose)) return loose;
  for (final line in (await read(_join(common, 'packed-refs')) ?? '').split('\n')) {
    final [value, ...name] = line.trim().split(' ');
    if (name.join(' ') == 'refs/heads/$branch' && sha.hasMatch(value)) return value;
  }
  return null;
}

/// A git config's values by git's own key: `section.subsection.name`, section
/// and name in lower case (`remote.origin.url`, `branch.feat/x.merge`,
/// `remote.pushdefault`). As in git, a later value of a key wins, except a
/// remote's url: its first one is where it fetches from.
Map<String, String> parseGitConfig(String config) => _parseGitConfig(config).values;

({Map<String, String> values, Map<String, List<String>> insteadOf}) _parseGitConfig(String config) {
  final values = <String, String>{};
  final insteadOf = <String, List<String>>{};
  String? section;
  final header = RegExp(r'^\[\s*([A-Za-z0-9.-]+)(?:\s+"((?:[^"\\]|\\.)*)")?\s*\]');
  final entry = RegExp(r'^([A-Za-z][A-Za-z0-9-]*)\s*=\s*(.*)$');
  for (final raw in config.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
    if (header.firstMatch(line) case final match?) {
      final sub = match.group(2)?.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
      section = '${match.group(1)!.toLowerCase()}${sub == null ? '' : '.$sub'}';
      line = line.substring(match.end).trimLeft();
    }
    if (section == null) continue;
    final pair = entry.firstMatch(line);
    if (pair == null) continue;
    var value = pair.group(2)!.trim();
    if (value.startsWith('"')) {
      final end = value.indexOf('"', 1);
      if (end > 0) value = value.substring(1, end);
    } else if (value.indexOf(RegExp('[#;]')) case final comment when comment >= 0) {
      // `url = git@github.com:o/r.git # work`: the rest of the line is a comment.
      value = value.substring(0, comment).trim();
    }
    final name = pair.group(1)!.toLowerCase();
    if (name == 'insteadof' && section.startsWith('url.')) {
      (insteadOf[section.substring(4)] ??= []).add(value);
    }
    final key = '$section.$name';
    if (!section.startsWith('remote.') || !key.endsWith('url') || !values.containsKey(key)) values[key] = value;
  }
  return (values: values, insteadOf: insteadOf);
}

/// Git rewrites an explicit pushurl once, using the longest insteadOf prefix.
/// Equal lengths keep the first base in the config; pushInsteadOf is ignored.
String _rewritePushUrl(String url, Map<String, List<String>> insteadOf) {
  var longest = -1;
  String? replacement;
  for (final MapEntry(key: base, value: prefixes) in insteadOf.entries) {
    for (final prefix in prefixes) {
      if (prefix.length > longest && url.startsWith(prefix)) {
        longest = prefix.length;
        replacement = base;
      }
    }
  }
  return replacement == null ? url : '$replacement${url.substring(longest)}';
}

/// `[remote "<name>"] url` of a git config, by remote name.
Map<String, String> parseGitRemotes(String config) => {
  for (final MapEntry(:key, :value) in parseGitConfig(config).entries)
    if (RegExp(r'^remote\.(.+)\.url$').firstMatch(key) case final match?) match.group(1)!: value,
};

final _owner = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$');
final _name = RegExp(r'^[A-Za-z0-9._-]{1,100}$');
const _gitHubHosts = {'github.com', 'www.github.com', 'ssh.github.com'};

/// The GitHub repository of a remote URL (https, ssh, git, or scp-like
/// `git@github.com:owner/name.git`); null for any other host.
GitHubRepo? gitHubRepoOf(String? url) {
  if (url == null) return null;
  final trimmed = url.trim();
  String host;
  String path;
  final scp = RegExp(r'^(?:[^@/\s]+@)?([^:/\s]+):(?!/)(.+)$').firstMatch(trimmed);
  if (scp != null && !trimmed.contains('://')) {
    host = scp.group(1)!;
    path = scp.group(2)!;
  } else {
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !const {'https', 'http', 'ssh', 'git', 'git+ssh'}.contains(uri.scheme)) return null;
    host = uri.host;
    path = uri.path;
  }
  if (!_gitHubHosts.contains(host.toLowerCase())) return null;
  final parts = path.split('/').where((part) => part.isNotEmpty).toList();
  if (parts.length != 2) return null;
  final name = parts[1].endsWith('.git') ? parts[1].substring(0, parts[1].length - 4) : parts[1];
  if (!_owner.hasMatch(parts[0]) || !_name.hasMatch(name) || name == '.' || name == '..') return null;
  return GitHubRepo(parts[0], name);
}

bool _isSeparator(String char) => char == '/' || char == r'\';

bool _isAbsolute(String path) =>
    path.startsWith('/') || path.startsWith(r'\') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);

String _join(String dir, String name) =>
    dir.isNotEmpty && _isSeparator(dir[dir.length - 1]) ? '$dir$name' : '$dir/$name';

String _resolve(String base, String path) => _isAbsolute(path) ? path : _join(base, path);

/// [path] without trailing separators, keeping a root (`/`, `C:\`) whole.
String _trimSeparators(String path) {
  var end = path.length;
  while (end > 1 && _isSeparator(path[end - 1]) && !(end == 3 && path[1] == ':')) {
    end--;
  }
  return path.substring(0, end);
}

/// The folder holding [dir], or null at a root.
String? _parent(String dir) {
  var cut = dir.length - 1;
  while (cut >= 0 && !_isSeparator(dir[cut])) {
    cut--;
  }
  if (cut < 0 || cut == dir.length - 1) return null;
  // `/a` → `/`, `C:\a` → `C:\`.
  if (cut == 0 || (cut == 2 && dir[1] == ':')) return dir.substring(0, cut + 1);
  return dir.substring(0, cut);
}
