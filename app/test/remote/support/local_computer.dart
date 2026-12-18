import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/remote/ssh/remote_shell.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';

/// Git Bash on a Windows machine, where `sh` is on no PATH but its own.
final _shell = Platform.isWindows
    ? ['D:/Tools/Git/bin/bash.exe', 'C:/Program Files/Git/bin/bash.exe'].where((p) => File(p).existsSync()).firstOrNull
    : '/bin/sh';

/// What this machine lacks to play a computer, or null.
String? missingForAgentHost() {
  if (_shell == null) return 'no shell here';
  try {
    final version = '${Process.runSync('node', ['-p', 'process.versions.node']).stdout}'.trim();
    return (int.tryParse(version.split('.').first) ?? 0) >= 22 ? null : 'Node $version here';
  } on ProcessException {
    return 'no Node here';
  }
}

/// This machine as a computer behind SSH, with a home folder of its own.
class LocalComputer implements SshTransport, SshExecTransport {
  LocalComputer(this.home, {this.path});

  final Directory home;

  /// Replaces PATH (a computer without Node).
  final String? path;
  int scripts = 0;

  /// Its files, once nothing holds them any more.
  Future<void> discard() async {
    for (var i = 0; home.existsSync(); i++) {
      try {
        home.deleteSync(recursive: true);
      } on FileSystemException {
        if (i == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  Map<String, String> get _environment => {
    'HOME': home.path.replaceAll(r'\', '/'),
    if (Platform.isWindows) 'USERPROFILE': home.path,
    'SHELL': '/bin/sh',
    'DSH_HOME': '${home.path}/no-dsh',
    'PATH': ?path,
  };

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    scripts++;
    final result = await Process.run(
      _shell!,
      ['-c', script],
      environment: _environment,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(timeout);
    return RemoteExecResult(result.exitCode, '${result.stdout}', '${result.stderr}');
  }

  @override
  Future<SshExecChannel> execute(String command, {Duration timeout = const Duration(seconds: 30)}) async =>
      _Exec(await Process.start(_shell!, ['-c', command], environment: _environment));

  @override
  Future<TunnelChannel> openTunnel(String host, int port) async {
    try {
      return _Tunnel(await Socket.connect(host, port));
    } on SocketException catch (e) {
      throw TunnelRefused(e);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Exec implements SshExecChannel {
  _Exec(this._process);
  final Process _process;
  int? _code;
  @override
  late final Future<void> done = _process.exitCode.then((code) => _code = code);
  @override
  int? get exitCode => _code;
  @override
  String? get exitSignal => null;
  @override
  Stream<Uint8List> get stdout => _process.stdout.map(Uint8List.fromList);
  @override
  Stream<Uint8List> get stderr => _process.stderr.map(Uint8List.fromList);
  @override
  Future<void> write(Uint8List data) async {
    _process.stdin.add(data);
    await _process.stdin.flush();
  }

  @override
  Future<void> endStdin() => _process.stdin.close();
  @override
  Future<void> close() async => _process.kill();
}

class _Tunnel implements TunnelChannel {
  _Tunnel(this._socket);
  final Socket _socket;
  @override
  Stream<Uint8List> get stream => _socket;
  @override
  Future<void> write(List<int> bytes) async => _socket.add(bytes);
  @override
  Future<void> end() => _socket.close();
  @override
  void destroy() => _socket.destroy();
}
