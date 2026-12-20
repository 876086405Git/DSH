import 'package:dsh_client/dsh_client.dart';

import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'remote_shell.dart';
import 'ssh_host_config.dart';

/// dsh-app's state directory on the remote (pid, log, launch command).
const remoteStateDir = r'$HOME/.dsh-app-remote';

/// Independent agent-host's DSH state directory (`DEFAULT_DATA_ROOT/dsh`).
const agentHostDshDir = r'$HOME/.dsh-go/agents/dsh';

/// Marker that prefixes every structured line our scripts print, so login
/// banners and `~/.profile` chatter can't be mistaken for results.
const _tag = 'DSHAPP';

/// A `dsh web` on the remote that dsh-app can reach through a tunnel.
class RemoteDshEndpoint {
  const RemoteDshEndpoint({
    required this.port,
    required this.token,
    this.pid,
    this.reused = false,
    this.home,
    this.dshPath,
  });

  /// Port on the remote's loopback (`--host 127.0.0.1`).
  final int port;

  /// Launch token from the `dsh web: http://…/?token=` line; good for this
  /// process's lifetime only.
  final String token;
  final int? pid;

  /// An instance dsh-app had started earlier was still running.
  final bool reused;

  /// Remote `$HOME`, to expand `~` in the configured working directory.
  final String? home;

  /// Resolved `dsh` binary (default command only).
  final String? dshPath;

  /// `127.0.0.1:<port>`: the Host header DSH's fence accepts.
  String get authority => '127.0.0.1:$port';
}

/// What the probe found on the remote.
class RemoteProbe {
  const RemoteProbe({this.home, this.pid, this.sameCommand = false, this.launchLine});

  final String? home;

  /// Pid of the instance dsh-app started earlier, if it's still alive.
  final int? pid;

  /// That instance was started with the command configured now.
  final bool sameCommand;

  /// Latest `dsh web: http://…?token=` line from its log.
  final String? launchLine;

  bool get reusable => pid != null && sameCommand && DshLaunchUrl.tryParse(launchLine ?? '') != null;
}

/// Finds or starts dsh-app's managed `dsh web` on the remote.
///
/// Files under `~/.dsh-app-remote/` (mode 700):
/// * `web.pid` — pid of the `dsh web` process dsh-app started;
/// * `web.log` — its stdout/stderr, truncated on every start, so the last
///   `token=` line always belongs to the running process;
/// * `web.cmd` — the launch command it was started with; a live instance with
///   another command requires an explicit restart.
///
/// The server is started as `<command> --host 127.0.0.1 --port 0 --no-open`
/// under `nohup`, so it outlives the SSH session and is reused by the next
/// connection. Port 0 lets the OS pick a free port; the real one is read from
/// the launch line.
///
/// When using the default `dsh web` command and no `~/.dsh-app-remote/`
/// instance is alive, probing also checks `~/.dsh-go/agents/dsh/` (read-only)
/// to reuse a healthy agent-host `dsh web` rather than starting a second engine
/// against the same `DSH_HOME`. `stop()` and `forceRestart` only manage
/// `~/.dsh-app-remote/`.
class RemoteDshBootstrap {
  RemoteDshBootstrap(
    this.shell, {
    String launchCommand = defaultDshLaunchCommand,
    this.workingDirectory,
    this.environment = const {},
    this.startTimeout = const Duration(seconds: 60),
  }) : launchCommand = launchCommand.trim().isEmpty ? defaultDshLaunchCommand : launchCommand.trim();

  final RemoteShell shell;
  final String launchCommand;
  final String? workingDirectory;

  /// Extra variables exported before anything runs (tests isolate `HOME` and
  /// `DSH_HOME` this way; advanced users could add PATH tweaks).
  final Map<String, String> environment;
  final Duration startTimeout;

  bool get _defaultCommand => launchCommand == defaultDshLaunchCommand;

  bool get _windows => switch (shell) {
    RemotePlatformShell(windowsHost: true) => true,
    _ => false,
  };

  /// The working directory is resolved against this home and opened by DSH
  /// itself, which on Windows needs `C:/Users/me`, not Git Bash's `/c/Users/me`.
  String get _homeLine => _windows
      ? r'''printf 'DSHAPP home %s\n' "$(cygpath -m "$HOME" 2>/dev/null || printf '%s' "$HOME")"'''
            '\n'
      : r'''printf 'DSHAPP home %s\n' "$HOME"'''
            '\n';

  /// Reuses the running instance when it's healthy, otherwise starts one.
  /// [onDetail] receives short progress notes for the UI.
  Future<RemoteDshEndpoint> ensureRunning({bool forceRestart = false, void Function(String)? onDetail}) async {
    if (!forceRestart) {
      final probe = await this.probe();
      if (probe.reusable) {
        final url = DshLaunchUrl.tryParse(probe.launchLine!)!;
        onDetail?.call(appL10n.remoteBootstrapReusePort(url.baseUri.port));
        return RemoteDshEndpoint(
          port: url.baseUri.port,
          token: url.token,
          pid: probe.pid,
          reused: true,
          home: probe.home,
        );
      }
      if (probe.pid != null) throw _sharedInstanceError();
    }
    onDetail?.call(appL10n.remoteBootstrapStarting);
    return start(forceRestart: forceRestart);
  }

  Future<RemoteProbe> probe() async {
    final result = await shell.run(probeScript(), timeout: const Duration(seconds: 20));
    if (_missingShell(result)) throw _noShell(result);
    return parseProbe(result.stdout);
  }

  Future<RemoteDshEndpoint> start({bool forceRestart = false}) async {
    final runner = shell;
    final timeout = startTimeout + const Duration(seconds: 20);
    final result = runner is RemoteBootstrapShell
        ? await runner.runBootstrap(startScript(forceRestart: forceRestart), timeout: timeout)
        : await runner.run(startScript(forceRestart: forceRestart), timeout: timeout);
    if (_missingShell(result)) throw _noShell(result);
    return parseStart(result, customCommand: !_defaultCommand, command: launchCommand);
  }

  /// Stops dsh-app's managed instance (if any). Not used on disconnect: the
  /// server is meant to outlive the phone's connection.
  Future<void> stop() async {
    await shell.run(stopScript(), timeout: const Duration(seconds: 15));
  }

  // ---------------------------------------------------------------------------
  // Scripts (POSIX sh; also tested against the local /bin/sh).

  String _prelude() {
    final b = StringBuffer()..writeln('umask 077');
    for (final entry in environment.entries) {
      if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(entry.key)) continue;
      b.writeln('${entry.key}=${shQuote(entry.value)}; export ${entry.key}');
    }
    b
      ..writeln('D="$remoteStateDir"')
      // A PID can be recycled after reboot; bind ownership to its start time.
      ..writeln(r"""
_st() {
  if [ -r "/proc/$1/stat" ]; then
    S=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    S=${S##*) }
    set -- $S
    [ "$#" -ge 20 ] || return 1
    shift 19
    printf '%s\n' "$1"
  else
    ps -p "$1" -o lstart= 2>/dev/null
  fi
}
ours() {
  kill -0 "$1" 2>/dev/null || return 1
  if [ -f "$D/web.st" ]; then
    A=$(_st "$1") || return 1
    B=$(cat "$D/web.st" 2>/dev/null) || return 1
    [ -n "$A" ] && [ -n "$B" ] && [ "$A" = "$B" ]
    return $?
  fi
  A=$(ps -p "$1" -o args= 2>/dev/null) || return 1
  case "$A" in
    *'--host 127.0.0.1 --port 0 --no-open'*) return 0;;
    *) return 1;;
  esac
}
""");
    return b.toString();
  }

  /// Read-only probe for a live `dsh web` started by agent-host under
  /// `~/.dsh-go/agents/dsh/`. Sets `AP` (pid) and `AU` (loopback URL) on hit.
  String _agentHostHelpers() {
    final aliveCheck = _windows
        // agent-host writes a Win32 PID, which MSYS kill -0 cannot see across
        // logon sessions; check ps -W WINPID and tasklist first so MSYS PIDs
        // cannot collide with dead Win32 PIDs.
        ? r'''
_agent_host_alive() {
  if ps -W 2>/dev/null | grep -Eq "^[[:space:]]*[A-Z]?[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]+$1([[:space:]]|$)"; then
    return 0
  fi
  if command -v tasklist.exe >/dev/null 2>&1; then
    MSYS_NO_PATHCONV=1 tasklist.exe /FI "PID eq $1" /FO CSV /NH 2>/dev/null | grep -Fq ",\"$1\"," && return 0
    return 1
  fi
  kill -0 "$1" 2>/dev/null
}
'''
        : r'''
_agent_host_alive() {
  kill -0 "$1" 2>/dev/null || return 1
  AC=$(ps -p "$1" -o args= 2>/dev/null) || return 1
  case "$AC" in
    *'--host 127.0.0.1 --port 0 --no-open'*) return 0;;
    *) return 1;;
  esac
}
''';
    // On Windows, ps -W / tasklist cannot inspect argv, so a live loopback
    // login probe (302/303 + dsh-auth-* cookie) is required to reject recycled
    // or dead PIDs; on POSIX, _agent_host_alive already verified argv when curl
    // is unavailable.
    final noCurlResult = _windows ? '1' : '0';
    // Prefix all variables with A* (avoiding `A`, which ours() assigns in POSIX sh).
    return 'AD="$agentHostDshDir"\n'
        '$aliveCheck'
        '_dsh_answers() {\n'
        '  if command -v curl >/dev/null 2>&1; then\n'
        '    AH=\$(curl --noproxy \'*\' -sS -D - -o /dev/null --max-time 2 "\$1" 2>/dev/null) || return 1\n'
        '    printf \'%s\\n\' "\$AH" | grep -Eq \'^HTTP/[0-9.]+[[:space:]]+30[23]([[:space:]]|\$)\' || return 1\n'
        '    printf \'%s\\n\' "\$AH" | grep -Eiq \'^set-cookie:[[:space:]]*dsh-auth-\' || return 1\n'
        '    return 0\n'
        '  fi\n'
        '  return $noCurlResult\n'
        '}\n'
        '_agent_host_probe() {\n'
        '  [ -f "\$AD/web.pid" ] && [ -f "\$AD/web.log" ] || return 1\n'
        '  AP=\$(printf \'%s\\n\' "\$(cat "\$AD/web.pid" 2>/dev/null)" | sed -n \'1{s/[[:space:]]//g;p;}\')\n'
        '  case "\$AP" in \'\'|*[!0-9]*) return 1;; *) [ "\$AP" -gt 0 ] 2>/dev/null || return 1;; esac\n'
        '  _agent_host_alive "\$AP" || return 1\n'
        '  AU=\$(grep -oE \'https?://127\\.0\\.0\\.1:[0-9]+(/[^[:space:]]*[?&]|\\?)token=[^[:space:]&#]+\' "\$AD/web.log" 2>/dev/null | tail -n 1)\n'
        '  [ -n "\$AU" ] || return 1\n'
        '  _dsh_answers "\$AU" || return 1\n'
        '  return 0\n'
        '}\n';
  }

  String probeScript() {
    final b = StringBuffer(_prelude())..write(_homeLine);
    if (_defaultCommand) b.write(_agentHostHelpers());
    b
      ..writeln('FOUND=0')
      ..writeln('if [ -f "\$D/web.pid" ]; then')
      ..writeln('  P=\$(cat "\$D/web.pid" 2>/dev/null)')
      ..writeln('  if [ -n "\$P" ] && ours "\$P"; then')
      ..writeln('    FOUND=1')
      ..writeln('    printf \'$_tag alive %s\\n\' "\$P"')
      ..writeln(
        '    if [ "\$(cat "\$D/web.cmd" 2>/dev/null)" = ${shQuote(launchCommand)} ]; then printf \'$_tag samecmd\\n\'; fi',
      )
      ..writeln('    L=\$(grep -E \'https?://[^ ]*[?&]token=\' "\$D/web.log" 2>/dev/null | tail -n 1)')
      ..writeln('    printf \'$_tag url %s\\n\' "\$L"')
      ..writeln('  else')
      ..writeln('    rm -f "\$D/web.pid"')
      ..writeln('  fi')
      ..writeln('fi');
    if (_defaultCommand) {
      b
        ..writeln('if [ "\$FOUND" = 0 ] && _agent_host_probe; then')
        ..writeln('  printf \'$_tag alive %s\\n\' "\$AP"')
        ..writeln('  printf \'$_tag samecmd\\n\'')
        ..writeln('  printf \'$_tag url %s\\n\' "\$AU"')
        ..writeln('fi');
    }
    b.writeln('true');
    return b.toString();
  }

  String _stopOld() =>
      'if [ -f "\$D/web.pid" ]; then\n'
      '  P=\$(cat "\$D/web.pid" 2>/dev/null)\n'
      '  if [ -n "\$P" ] && ours "\$P"; then\n'
      '    if command -v pkill >/dev/null 2>&1; then pkill -TERM -P "\$P" 2>/dev/null; fi\n'
      '    kill "\$P" 2>/dev/null\n'
      '    i=0; while kill -0 "\$P" 2>/dev/null && [ \$i -lt 10 ]; do sleep 1; i=\$((i+1)); done\n'
      '    ours "\$P" && kill -9 "\$P" 2>/dev/null\n'
      '  fi\n'
      '  rm -f "\$D/web.pid"\n'
      'fi\n';

  String stopScript() => '${_prelude()}${_stopOld()}true\n';

  /// Looks for `dsh` where npm, nvm, volta, bun, pnpm and Homebrew put it,
  /// since a non-interactive SSH shell often lacks the PATH from `~/.bashrc`.
  static const _dshSearch = r'''
if ! command -v dsh >/dev/null 2>&1; then
  F=""
  for c in "$HOME/.local/bin" "$HOME/.npm-global/bin" "$HOME/.npm/bin" "$HOME/.volta/bin" "$HOME/.bun/bin" \
           "$HOME/.local/share/pnpm" "$HOME/Library/pnpm" /usr/local/bin /opt/homebrew/bin \
           "$HOME"/.nvm/versions/node/*/bin "$HOME"/.local/share/fnm/node-versions/*/installation/bin; do
    if [ -x "$c/dsh" ]; then F="$c"; fi
  done
  if [ -n "$F" ]; then PATH="$F:$PATH"; export PATH; fi
fi
if ! command -v dsh >/dev/null 2>&1; then printf 'DSHAPP nodsh\n'; exit 127; fi
printf 'DSHAPP dsh %s\n' "$(command -v dsh)"
''';

  /// Git Bash keeps `$!` across `exec` but reports the start time of the
  /// newest Windows process, so the sample taken right after `&` (before the
  /// npm shim execs node) goes stale. Once the URL is up, node is the final
  /// process and its start time is the one later probes will see. Renamed into
  /// place, so a concurrent probe never reads a half-written sample.
  String get _restamp => _windows ? '_st "\$P" > "\$D/web.st.new" && mv -f "\$D/web.st.new" "\$D/web.st"; ' : '';

  String startScript({bool forceRestart = false}) {
    final seconds = startTimeout.inSeconds.clamp(5, 600);
    final cwd = workingDirectory?.trim();
    final b = StringBuffer(_prelude())
      ..write(_homeLine)
      ..writeln('mkdir -p "\$D" || { printf \'$_tag nodir\\n\'; exit 70; }')
      ..writeln('chmod 700 "\$D" 2>/dev/null');
    if (forceRestart) {
      b.write(_stopOld());
    } else {
      if (_defaultCommand) b.write(_agentHostHelpers());
      b.writeln(r'''if [ -f "$D/web.pid" ]; then
  P=$(cat "$D/web.pid" 2>/dev/null)
  if [ -n "$P" ] && ours "$P"; then printf 'DSHAPP shared\n'; exit 73; fi
fi''');
      if (_defaultCommand) {
        b.writeln("if _agent_host_probe; then printf '$_tag shared\\n'; exit 73; fi");
      }
    }
    if (_defaultCommand) b.write(_dshSearch);
    if (cwd != null && cwd.isNotEmpty) {
      b.writeln('cd ${remotePathExpr(cwd)} 2>/dev/null || printf \'$_tag nocwd\\n\'');
    }
    b
      ..writeln('printf \'%s\' ${shQuote(launchCommand)} > "\$D/web.cmd"')
      ..writeln(': > "\$D/web.log"')
      ..writeln('NO_COLOR=1; export NO_COLOR')
      ..writeln('N=""; if command -v nohup >/dev/null 2>&1; then N=nohup; fi')
      ..writeln('\$N $launchCommand --host 127.0.0.1 --port 0 --no-open </dev/null >>"\$D/web.log" 2>&1 &')
      ..writeln('P=\$!')
      ..writeln('_st "\$P" > "\$D/web.st"')
      ..writeln('printf \'%s\\n\' "\$P" > "\$D/web.pid"')
      ..writeln('printf \'$_tag started %s\\n\' "\$P"')
      ..writeln('i=0')
      ..writeln('while [ \$i -lt $seconds ]; do')
      ..writeln('  L=\$(grep -E \'https?://[^ ]*[?&]token=\' "\$D/web.log" 2>/dev/null | tail -n 1)')
      ..writeln('  if [ -n "\$L" ]; then ${_restamp}printf \'$_tag url %s\\n\' "\$L"; exit 0; fi')
      ..writeln('  if ! kill -0 "\$P" 2>/dev/null; then')
      ..writeln(
        '    printf \'$_tag exited\\n\'; tail -n 20 "\$D/web.log" 2>/dev/null | sed \'s/^/$_tag log /\'; exit 1',
      )
      ..writeln('  fi')
      ..writeln('  sleep 1; i=\$((i+1))')
      ..writeln('done')
      ..writeln('printf \'$_tag timeout\\n\'; tail -n 20 "\$D/web.log" 2>/dev/null | sed \'s/^/$_tag log /\'; exit 1');
    return b.toString();
  }

  // ---------------------------------------------------------------------------
  // Parsing (static: unit-tested without a shell).

  static Iterable<(String, String)> _tagged(String stdout) sync* {
    for (final raw in stdout.split('\n')) {
      final line = raw.trimRight();
      if (!line.startsWith('$_tag ')) continue;
      final rest = line.substring(_tag.length + 1);
      final space = rest.indexOf(' ');
      yield space < 0 ? (rest, '') : (rest.substring(0, space), rest.substring(space + 1));
    }
  }

  static RemoteProbe parseProbe(String stdout) {
    String? home;
    int? pid;
    var same = false;
    String? url;
    for (final (key, value) in _tagged(stdout)) {
      switch (key) {
        case 'home':
          home = value.isEmpty ? null : value;
        case 'alive':
          pid = int.tryParse(value.trim());
        case 'samecmd':
          same = true;
        case 'url':
          url = value.trim().isEmpty ? null : value.trim();
      }
    }
    return RemoteProbe(home: home, pid: pid, sameCommand: same, launchLine: url);
  }

  static RemoteDshEndpoint parseStart(
    RemoteExecResult result, {
    bool customCommand = false,
    String command = defaultDshLaunchCommand,
  }) {
    String? home;
    String? dsh;
    int? pid;
    String? url;
    var noDsh = false;
    var exited = false;
    var timedOut = false;
    final log = <String>[];
    for (final (key, value) in _tagged(result.stdout)) {
      switch (key) {
        case 'home':
          home = value.isEmpty ? null : value;
        case 'dsh':
          dsh = value.trim();
        case 'started':
          pid = int.tryParse(value.trim());
        case 'url':
          url = value.trim();
        case 'shared':
          throw _sharedInstanceError();
        case 'nodsh':
          noDsh = true;
        case 'exited':
          exited = true;
        case 'timeout':
          timedOut = true;
        case 'log':
          log.add(value);
      }
    }
    final parsed = url == null ? null : DshLaunchUrl.tryParse(url);
    if (parsed != null) {
      return RemoteDshEndpoint(port: parsed.baseUri.port, token: parsed.token, pid: pid, home: home, dshPath: dsh);
    }
    final tail = redactTokens(log.where((l) => l.trim().isNotEmpty).join('\n')).trim();
    if (noDsh || (exited && _looksNotFound(tail))) {
      throw HostLinkError(
        HostLinkErrorKind.dshNotFound,
        customCommand ? appL10n.remoteErrCommandNotFound(command) : appL10n.remoteErrDshMissing,
        detail: [
          if (!customCommand) 'npm install -g @deepseek-ai/dsh',
          if (!customCommand) appL10n.remoteStartCommandExample,
          if (tail.isNotEmpty) tail,
        ].join('\n'),
      );
    }
    if (timedOut) {
      throw HostLinkError(
        HostLinkErrorKind.dshTimeout,
        appL10n.remoteErrDshStartTimeout,
        detail: tail.isEmpty ? null : tail,
        retryable: true,
      );
    }
    if (exited) {
      throw HostLinkError(
        HostLinkErrorKind.dshStartFailed,
        appL10n.remoteErrDshExited,
        detail: tail.isEmpty ? null : tail,
      );
    }
    final stderr = result.stderr.trim();
    throw HostLinkError(
      HostLinkErrorKind.dshStartFailed,
      appL10n.remoteErrDshStart,
      detail: [
        if (result.exitCode != null) appL10n.remoteExitCode(result.exitCode!),
        if (stderr.isNotEmpty) stderr.split('\n').take(6).join('\n'),
      ].join('\n'),
    );
  }

  static HostLinkError _sharedInstanceError() => HostLinkError(
    HostLinkErrorKind.dshStartFailed,
    appL10n.remoteErrSharedInstance,
  );

  static bool _looksNotFound(String log) => RegExp(
    r'command not found|not found|No such file or directory|can.t open|ENOENT',
    caseSensitive: false,
  ).hasMatch(log);

  static bool _missingShell(RemoteExecResult result) =>
      !result.stdout.contains(_tag) &&
      RegExp(
        r"'sh' is not recognized|sh: (command )?not found|command not found: sh|No such file or directory.*\bsh\b"
        '|found no Git Bash',
      ).hasMatch(result.stderr);

  static HostLinkError _noShell(RemoteExecResult result) =>
      HostLinkError(HostLinkErrorKind.noShell, appL10n.remoteErrNoShell, detail: result.stderr.trim());

  /// `token=…` values replaced, so a log tail can be shown or copied safely.
  static String redactTokens(String text) => redactRemoteTokens(text);

  /// Shell expression for a remote path with `~` expanded by the remote shell.
  static String remotePathExpr(String path) {
    final p = path.trim();
    if (p == '~') return '"\$HOME"';
    if (p.startsWith('~/')) return '"\$HOME"/${shQuote(p.substring(2))}';
    return shQuote(p);
  }

  /// [path] with `~` resolved against the remote [home] (for `session/create`).
  /// A Windows host reports its home as `C:/Users/me`; there a Git Bash drive
  /// path such as `/c/work` becomes `C:/work`, which the Windows-native DSH can
  /// open.
  static String? absolutePath(String? path, String? home) {
    final p = path?.trim();
    if (p == null || p.isEmpty) return null;
    if (home == null || home.isEmpty) return p;
    if (p == '~') return home;
    if (p.startsWith('~/')) {
      return '${home.endsWith('/') ? home.substring(0, home.length - 1) : home}/${p.substring(2)}';
    }
    final drive = RegExp(r'^/([A-Za-z])(/.*)?$').firstMatch(p);
    if (drive != null && RegExp(r'^[A-Za-z]:/').hasMatch(home)) {
      return '${drive[1]!.toUpperCase()}:${drive[2] ?? '/'}';
    }
    return p;
  }
}
