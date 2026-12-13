import 'endpoint_compat.dart';
import 'json.dart';
import 'session_api.dart';
import 'workspaces_api.dart';

/// A registered execution host. Local execution is represented by no selection.
class ExecHostInfo {
  const ExecHostInfo({required this.handle, required this.displayName});

  factory ExecHostInfo.fromJson(Object? value) {
    if (asMap(value) case {'handle': final String handle, 'displayName': final String displayName}) {
      return ExecHostInfo(handle: handle, displayName: displayName);
    }
    throw const FormatException('execHostOption: invalid host');
  }

  final String handle;
  final String displayName;
}

class ExecHostSelection {
  const ExecHostSelection({required this.host, required this.cwd});

  factory ExecHostSelection.fromJson(Object? value) {
    if (asMap(value) case {'host': final String host, 'cwd': final String cwd}) {
      return ExecHostSelection(host: host, cwd: cwd);
    }
    throw const FormatException('execHostOption: invalid selection');
  }

  final String host;

  /// Absolute path in the execution host's syntax, independent of local cwd.
  final String cwd;
}

class ExecHostState {
  const ExecHostState({required this.hosts, required this.selection});

  factory ExecHostState.fromJson(Object? value) {
    if (asMap(value) case {'hosts': final List<Object?> hosts, 'selection': final Object? selection}) {
      return ExecHostState(
        hosts: hosts.map(ExecHostInfo.fromJson).toList(growable: false),
        selection: selection == null ? null : ExecHostSelection.fromJson(selection),
      );
    }
    throw const FormatException('execHostOption/state: invalid state');
  }

  /// Registration order; the local machine is never listed here.
  final List<ExecHostInfo> hosts;
  final ExecHostSelection? selection;
}

class ExecHostDirectoryListing {
  const ExecHostDirectoryListing({
    required this.path,
    required this.root,
    required this.home,
    required this.crumbs,
    required this.directories,
    required this.truncated,
  });

  factory ExecHostDirectoryListing.fromJson(Object? value) {
    if (asMap(value) case {
      'path': final String path,
      'root': final String root,
      'home': final String home,
      'crumbs': final List<Object?> crumbs,
      'directories': final List<Object?> directories,
      'truncated': final bool truncated,
    }) {
      return ExecHostDirectoryListing(
        path: path,
        root: root,
        home: home,
        crumbs: crumbs.map(DirectoryEntry.fromJson).toList(growable: false),
        directories: directories.map(DirectoryEntry.fromJson).toList(growable: false),
        truncated: truncated,
      );
    }
    throw const FormatException('execHostOption/listDirectories: invalid listing');
  }

  final String path;
  final String root;
  final String home;
  final List<DirectoryEntry> crumbs;
  final List<DirectoryEntry> directories;
  final bool truncated;
}

extension ExecHostsApi on DshClient {
  /// Requires a created Session. Null means the option is not exported or the
  /// carrier cannot reach it; connection, permission and lifecycle errors throw.
  Future<ExecHostState?> execHostState(String sessionId) async {
    const endpoint = 'execHostOption/state';
    if (!supportsEndpoint(endpoint)) return null;
    try {
      return ExecHostState.fromJson(await rpc.call(endpoint, {'sessionId': sessionId}));
    } on Object catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  /// Omit [path] for this execution host's home, not the DSH Host's home.
  Future<ExecHostDirectoryListing> listExecHostDirectories(String handle, {String? path}) async =>
      ExecHostDirectoryListing.fromJson(
        await rpc.call('execHostOption/listDirectories', {'handle': handle, 'path': ?path}),
      );

  /// Returns the Host's committed selection. Refusals (including a locked
  /// worktree session) retain their error code and recovery reason.
  Future<ExecHostSelection> setExecHostSelection(
    String sessionId, {
    required String handle,
    required String cwd,
  }) async => ExecHostSelection.fromJson(
    await rpc.call('execHostOption/setSelection', {'sessionId': sessionId, 'handle': handle, 'cwd': cwd}),
  );

  Future<void> clearExecHostSelection(String sessionId) async {
    await rpc.call('execHostOption/clearSelection', {'sessionId': sessionId});
  }
}
