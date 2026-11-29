// Which branch of which GitHub repository a conversation's workspace has checked
// out, read from its `.git` through the Host's workspace files (the reads the 文件
// tab makes), so every host answers without git on its PATH or a bridge route:
//
//   <dir>/.git/HEAD        ref: refs/heads/<branch>     (a detached HEAD has no PR)
//   <dir>/.git             gitdir: <path>               (a linked worktree: HEAD is
//                                                        there, config in commondir)
//   <common>/config        [remote "origin"] url = …    (where the branch is pushed)
//                          [remote "upstream"] url = …  (a fork's parent, asked first)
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
  const WorkspaceGit({required this.branch, required this.head, required this.bases});

  final String branch;

  /// Where the branch is pushed (`origin`).
  final GitHubRepo head;

  /// Where its pull request may be, in the order to ask: a fork's `upstream`
  /// first, then [head] itself.
  final List<GitHubRepo> bases;

  @override
  bool operator ==(Object other) =>
      other is WorkspaceGit && other.branch == branch && other.head == head && listEquals(other.bases, bases);

  @override
  int get hashCode => Object.hash(branch, head, Object.hashAll(bases));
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
  String? head, common;
  String? dir = _trimSeparators(cwd);
  // Deep enough for any real project; a path that is not in a checkout ends at
  // the root well before.
  for (var depth = 0; dir != null && depth < 24 && head == null; depth++, dir = _parent(dir)) {
    final gitDir = _join(dir, '.git');
    head = await read(_join(gitDir, 'HEAD'));
    if (head != null) {
      common = gitDir;
      break;
    }
    final link = await read(gitDir);
    if (link == null) continue;
    final target = RegExp(r'^gitdir:\s*(.+?)\s*$', multiLine: true).firstMatch(link)?.group(1);
    if (target == null) return null;
    final linked = _resolve(dir, target);
    head = await read(_join(linked, 'HEAD'));
    if (head == null) return null;
    final commondir = (await read(_join(linked, 'commondir')))?.trim();
    common = commondir == null || commondir.isEmpty ? linked : _resolve(linked, commondir);
  }
  if (head == null || common == null) return null;
  final branch = RegExp(r'^ref:\s*refs/heads/(\S+)').firstMatch(head.trim())?.group(1);
  if (branch == null) return null;
  final remotes = parseGitRemotes(await read(_join(common, 'config')) ?? '');
  final origin = gitHubRepoOf(remotes['origin']);
  if (origin == null) return null;
  final upstream = gitHubRepoOf(remotes['upstream']);
  return WorkspaceGit(
    branch: branch,
    head: origin,
    bases: [if (upstream != null && upstream != origin) upstream, origin],
  );
}

/// `[remote "<name>"] url` of a git config, by remote name.
Map<String, String> parseGitRemotes(String config) {
  final remotes = <String, String>{};
  String? remote;
  final section = RegExp(r'^\[\s*([A-Za-z0-9.-]+)(?:\s+"((?:[^"\\]|\\.)*)")?\s*\]');
  final entry = RegExp(r'^([A-Za-z][A-Za-z0-9-]*)\s*=\s*(.*)$');
  for (final raw in config.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
    if (section.firstMatch(line) case final header?) {
      remote = header.group(1)!.toLowerCase() == 'remote' ? header.group(2)?.replaceAll(r'\"', '"') : null;
      continue;
    }
    if (remote == null) continue;
    final pair = entry.firstMatch(line);
    if (pair == null || pair.group(1)!.toLowerCase() != 'url') continue;
    var value = pair.group(2)!.trim();
    if (value.startsWith('"')) {
      final end = value.indexOf('"', 1);
      if (end > 0) value = value.substring(1, end);
    } else if (value.indexOf(RegExp('[#;]')) case final comment when comment >= 0) {
      // `url = git@github.com:o/r.git # work`: the rest of the line is a comment.
      value = value.substring(0, comment).trim();
    }
    remotes.putIfAbsent(remote, () => value);
  }
  return remotes;
}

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
