import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';

import 'agent_host_package.dart';
import 'local_forward.dart';
import 'remote_shell.dart';
import 'ssh_transport.dart';
import 'windows_shell.dart';

/// Why the agent host could not be set up on a computer.
enum AgentHostFailure { noNode, oldNode, noShell, failed }

class AgentHostException implements Exception {
  const AgentHostException(this.kind, [this.detail]);

  final AgentHostFailure kind;

  /// The Node version found ([AgentHostFailure.oldNode]), else what the computer printed.
  final String? detail;

  @override
  String toString() => 'AgentHostException(${kind.name}): $detail';
}

/// The agent host of one computer, over the SSH connection the app already has:
/// finds it, installs and starts it, and forwards a local port to it. DSH on
/// that computer has no part in it (docs/design/agent-host.md).
///
/// Its scripts remove nothing: the host tidies up its own folder.
class AgentHostLink {
  AgentHostLink(this._transport);

  /// The live SSH connection, waiting for a reconnect when there is none.
  final Future<SshTransport> Function() _transport;

  LocalForwarder? _forwarder;
  int? _port;
  DshConnection? _connection;
  bool _closed = false;

  /// The host last connected to; null once its port refused a connection.
  DshConnection? get connection => _connection;

  /// The next request looks for the host again.
  void forget() => _connection = null;

  /// What is installed, and the host itself when it runs (then connected to).
  /// `host.json` outlives a crash, so a host counts only when it answers; one
  /// that is restarting is given a moment to.
  Future<({AgentHostInstalled? installed, AgentHostService? service})> find() async {
    final lines = _tagged(await _run(r'''
printf 'DSHAPP state %s\n' "$(tr -d '\n' < "$H/host/state.json" 2>/dev/null)"
printf 'DSHAPP host %s\n' "$(tr -d '\n' < "$H/agents/host.json" 2>/dev/null)"
''', const Duration(seconds: 20)));
    return (installed: AgentHostInstalled.parse(lines['state']), service: await _connectTo(lines['host']));
  }

  /// Starts the version installed as [hash] and connects to it.
  Future<AgentHostService> start(String hash) async {
    final lines = _tagged(await _run('''
$_findNode
OUT=\$("\$NODE" "\$H/host/versions/$hash/bin/dsh-go-agents.js" start --json 2>&1) || fail
printf 'DSHAPP host %s\\n' "\$(printf '%s\\n' "\$OUT" | tail -n 1)"
''', const Duration(seconds: 75)));
    return await _connectTo(lines['host']) ?? (throw const AgentHostException(AgentHostFailure.failed));
  }

  /// Puts [package] on the computer. A host that runs moves to it by itself
  /// once no agent works.
  Future<void> install(AgentHostPackage package) async {
    // Before the files: a computer without Node gets none.
    await _run(_findNode, const Duration(seconds: 20));
    final name = 'incoming-${Random.secure().nextInt(1 << 32).toRadixString(16)}';
    await _upload('$name.tgz', package.archive());
    await _run('''
$_findNode
OUT=\$(mkdir -p "\$H/$name" && cd "\$H" && tar -xzf "$name.tgz" -C "$name" 2>&1 &&
  "\$NODE" "\$H/$name/bin/dsh-go-agents.js" update --id ${shQuote(package.id)} 2>&1) || fail
''', const Duration(minutes: 2));
  }

  /// Ends the host if it runs and takes its program and login item away.
  Future<void> uninstall(String hash) async {
    await _run('''
$_findNode
OUT=\$(cd "\$H" && "\$NODE" "\$H/host/versions/$hash/bin/dsh-go-agents.js" uninstall 2>&1) || fail
''', const Duration(minutes: 1));
    _connection = null;
  }

  Future<AgentHostService> service() => _connected.agentHostService();

  Future<AgentHostService> setAutostart(bool on) => _connected.changeAgentHost(autostart: on);

  /// Ends the host and the agents it runs.
  Future<void> stop() async {
    await _connected.changeAgentHost(action: 'stop');
    _connection = null;
  }

  Future<void> close() async {
    _closed = true;
    _connection = null;
    await _forwarder?.close();
  }

  // ---------------------------------------------------------------------------

  DshConnection get _connected => _connection ?? (throw const DshTransportException('the agent host is not connected'));

  /// Forwards to the host that [hostJson] (`host.json`) names; null when it does not answer.
  Future<AgentHostService?> _connectTo(String? hostJson) async {
    final place = AgentHostPlace.parse(hostJson);
    if (place == null) return null;
    _port = place.port;
    _forwarder ??= await LocalForwarder.bind(_open);
    final connection = place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: _forwarder!.port));
    for (var attempt = 0; ; attempt++) {
      try {
        final service = await connection.agentHostService();
        _connection = connection;
        return service;
      } on DshException catch (error) {
        // Changing over: not there, or closing (503). Anything else is not ours.
        final between = error is DshTransportException || error is DshHttpException && error.statusCode == 503;
        if (!between || attempt == 2 || _closed) return null;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<TunnelChannel> _open() async {
    final transport = await _transport();
    try {
      return await transport.openTunnel('127.0.0.1', _port!);
    } on TunnelRefused {
      _connection = null;
      rethrow;
    }
  }

  Future<RemoteExecResult> _run(String script, Duration timeout) async {
    final transport = await _transport();
    final full = '$_prelude$script';
    final result = transport is RemoteBootstrapShell
        ? await (transport as RemoteBootstrapShell).runBootstrap(full, timeout: timeout)
        : await transport.run(full, timeout: timeout);
    if (!result.stdout.contains('DSHAPP ready')) {
      throw AgentHostException(AgentHostFailure.noShell, result.stderr.trim());
    }
    final lines = _tagged(result);
    if (lines.containsKey('nonode')) throw const AgentHostException(AgentHostFailure.noNode);
    if (lines['oldnode'] case final version?) throw AgentHostException(AgentHostFailure.oldNode, version);
    if (lines.containsKey('failed')) {
      final log = [
        for (final line in const LineSplitter().convert(result.stdout))
          if (line.startsWith('DSHAPP log ')) line.substring(11),
      ];
      throw AgentHostException(AgentHostFailure.failed, redactRemoteTokens(log.join('\n').trim()));
    }
    return result;
  }

  static Map<String, String> _tagged(RemoteExecResult result) => {
    for (final line in const LineSplitter().convert(result.stdout))
      if (RegExp(r'^DSHAPP (\w+) ?(.*)$').firstMatch(line) case final match?) match[1]!: match[2]!.trimRight(),
  };

  Future<void> _upload(String name, Uint8List bytes) async {
    final transport = await _transport();
    if (transport is! SshExecTransport) throw const AgentHostException(AgentHostFailure.failed);
    final windows = transport is RemotePlatformShell && (transport as RemotePlatformShell).windowsHost;
    final channel = await (transport as SshExecTransport).execute(
      windows
          ? windowsReceiveCommand('.dsh-go', name)
          : loginShell('umask 077; mkdir -p "\$HOME/.dsh-go" && cat > "\$HOME/.dsh-go/$name"'),
    );
    final drained = Future.wait([channel.stdout.drain<void>(), channel.stderr.drain<void>()]);
    try {
      final data = windows ? windowsReceiveInput(bytes) : bytes;
      for (var i = 0; i < data.length; i += 32 << 10) {
        await channel.write(Uint8List.sublistView(data, i, min(i + (32 << 10), data.length)));
      }
      await channel.endStdin();
      await Future.wait([channel.done, drained]).timeout(const Duration(minutes: 2));
      if (channel.exitCode != 0) throw AgentHostException(AgentHostFailure.failed, 'upload: ${channel.exitCode}');
    } finally {
      unawaited(channel.close().catchError((_) {}));
    }
  }

  /// `$H`, where everything of it is: Node for Windows goes by USERPROFILE, not Git Bash's HOME,
  /// and Git Bash leaves a `/c/…` argument as it is when there is a quote in it.
  static const _prelude = r'''
umask 077
H="$HOME/.dsh-go"
if [ -n "$USERPROFILE" ] && command -v cygpath >/dev/null 2>&1; then H="$(cygpath -m "$USERPROFILE")/.dsh-go"; fi
fail() { printf '%s\n' "$OUT" | sed 's/^/DSHAPP log /'; printf 'DSHAPP failed\n'; exit 1; }
printf 'DSHAPP ready\n'
''';

  /// `$NODE`, 22 or newer: a non-interactive SSH shell often lacks the PATH from `~/.bashrc`.
  static const _findNode = r'''
NODE=""; OLD=""
for c in "$(command -v node 2>/dev/null)" "$HOME"/.nvm/versions/node/*/bin/node \
         "$HOME"/.local/share/fnm/node-versions/*/installation/bin/node "$HOME/.volta/bin/node" "$HOME/.local/bin/node" \
         /opt/homebrew/bin/node /usr/local/bin/node /usr/bin/node; do
  [ -n "$c" ] && [ -x "$c" ] || continue
  V=$("$c" -p 'process.versions.node' 2>/dev/null) || continue
  if [ "${V%%.*}" -ge 22 ] 2>/dev/null; then NODE="$c"; break; fi
  OLD="$V"
done
if [ -z "$NODE" ]; then
  if [ -n "$OLD" ]; then printf 'DSHAPP oldnode %s\n' "$OLD"; else printf 'DSHAPP nonode\n'; fi
  exit 1
fi
''';
}
