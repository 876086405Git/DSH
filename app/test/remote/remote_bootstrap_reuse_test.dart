// Verifies RemoteDshBootstrap probes and reuses a live agent-host `dsh web`
// under ~/.dsh-go/agents/dsh/ (read-only) before launching a second engine
// against the same DSH_HOME (#3735).

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/ssh/remote_bootstrap.dart';
import 'package:dsh_app/remote/ssh/remote_shell.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _fakeDsh = r'''#!/bin/sh
printf '%s\n' "$*" >> "$HOME/dsh-args.txt"
echo "dsh web: http://127.0.0.1:41234/?token=spawned-$$"
i=0; while [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
''';

String? _resolveSh() {
  if (!Platform.isWindows) return '/bin/sh';
  final found = Process.runSync('where.exe', ['git']);
  final roots = <String>[];
  if (found.exitCode == 0) {
    for (final line in found.stdout.toString().split(RegExp(r'\r?\n'))) {
      final path = line.trim();
      if (path.isEmpty) continue;
      final dir = File(path).parent;
      roots.add(dir.path);
      roots.add(dir.parent.path);
    }
  }
  roots.addAll([
    r'C:\Program Files\Git',
    r'C:\Program Files (x86)\Git',
  ]);
  for (final root in roots) {
    for (final rel in [r'bin\bash.exe', r'usr\bin\bash.exe']) {
      final candidate = '$root\\$rel';
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return null;
}

class _TestShell implements RemotePlatformShell {
  _TestShell(this.shellPath, {required this.windowsHost, this.environment});

  final String shellPath;
  @override
  final bool windowsHost;
  final Map<String, String>? environment;

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    final process = await Process.start(
      shellPath,
      ['-c', script],
      environment: environment,
    );
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    return RemoteExecResult(code, await out, await err);
  }
}

enum _ProbeReply { valid303, valid302, status200, missingCookie, wrongCookie, unauthorized }

class _FakeDshHttp {
  _FakeDshHttp._(this._server, this.expectedToken, this.reply);

  final HttpServer _server;
  final String expectedToken;
  _ProbeReply reply;
  final List<String> requests = [];

  int get port => _server.port;

  static Future<_FakeDshHttp> start(String token, {_ProbeReply reply = _ProbeReply.valid303}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeDshHttp._(server, token, reply);
    server.listen((req) async {
      fake.requests.add('${req.method} ${req.uri}');
      final got = req.uri.queryParameters['token'];
      if (req.method != 'GET' || got != fake.expectedToken) {
        req.response.statusCode = HttpStatus.unauthorized;
        await req.response.close();
        return;
      }
      switch (fake.reply) {
        case _ProbeReply.valid303:
          req.response.statusCode = HttpStatus.seeOther;
          req.response.headers.add('set-cookie', 'dsh-auth-1=ok; Path=/; HttpOnly');
        case _ProbeReply.valid302:
          req.response.statusCode = HttpStatus.found;
          req.response.headers.add('set-cookie', 'dsh-auth-2=ok; Path=/; HttpOnly');
        case _ProbeReply.status200:
          req.response.statusCode = HttpStatus.ok;
        case _ProbeReply.missingCookie:
          req.response.statusCode = HttpStatus.seeOther;
        case _ProbeReply.wrongCookie:
          req.response.statusCode = HttpStatus.seeOther;
          req.response.headers.add('set-cookie', 'session=not-dsh; Path=/');
        case _ProbeReply.unauthorized:
          req.response.statusCode = HttpStatus.unauthorized;
      }
      await req.response.close();
    });
    return fake;
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  group('script contracts', () {
    test('default command probes ~/.dsh-go/agents/dsh read-only on POSIX and Windows', () {
      final posix = RemoteDshBootstrap(LocalProcessShell());
      for (final script in [posix.probeScript(), posix.startScript()]) {
        expect(script, contains(r'AD="$HOME/.dsh-go/agents/dsh"'));
        expect(script, contains('_agent_host_probe'));
        expect(script, contains('ps -p "\$1" -o args='));
        expect(script, contains("curl --noproxy '*'"));
        expect(script, isNot(contains(r'rm -f "$AD/web.pid"')));
      }
      final windows = RemoteDshBootstrap(_TestShell('bash', windowsHost: true));
      for (final script in [windows.probeScript(), windows.startScript()]) {
        expect(script, contains(r'AD="$HOME/.dsh-go/agents/dsh"'));
        expect(script, contains('ps -W'));
        expect(script, contains('MSYS_NO_PATHCONV=1 tasklist.exe'));
        expect(script, contains('return 1\n}\n_agent_host_probe'));
        expect(script, isNot(contains(r'rm -f "$AD/web.pid"')));
      }
    });

    test('stopScript, forceRestart and custom launch commands never touch ~/.dsh-go/agents/dsh', () {
      final posix = RemoteDshBootstrap(LocalProcessShell());
      final windows = RemoteDshBootstrap(_TestShell('bash', windowsHost: true));
      for (final b in [posix, windows]) {
        expect(b.stopScript(), isNot(contains('.dsh-go/agents/dsh')));
        expect(b.startScript(forceRestart: true), isNot(contains('.dsh-go/agents/dsh')));
      }
      final custom = RemoteDshBootstrap(LocalProcessShell(), launchCommand: '/opt/custom/dsh web');
      expect(custom.probeScript(), isNot(contains('.dsh-go/agents/dsh')));
      expect(custom.startScript(), isNot(contains('.dsh-go/agents/dsh')));
    });
  });

  final sh = _resolveSh();
  if (sh == null) return;

  group('real shell execution', () {
    late Directory home;
    late Directory bin;
    late Directory agentDshDir;
    late Map<String, String> baseEnv;
    final spawned = <Process>[];

    String shPath(String path) => Platform.isWindows ? path.replaceAll('\\', '/') : path;

    setUp(() {
      home = Directory.systemTemp.createTempSync('dsh-remote-reuse-');
      bin = Directory('${home.path}/bin')..createSync();
      agentDshDir = Directory('${home.path}/.dsh-go/agents/dsh')..createSync(recursive: true);
      final dsh = File('${bin.path}/dsh')..writeAsStringSync(_fakeDsh);
      if (!Platform.isWindows) {
        Process.runSync('chmod', ['+x', dsh.path]);
      }
      final inheritedPath = Platform.environment.entries
          .firstWhere((e) => e.key.toUpperCase() == 'PATH', orElse: () => const MapEntry('PATH', ''))
          .value;
      final sep = Platform.isWindows ? ';' : ':';
      baseEnv = Map<String, String>.from(Platform.environment)
        ..removeWhere((k, _) => k.toUpperCase() == 'PATH')
        ..addAll({
          'HOME': shPath(home.path),
          'PATH': '${bin.path}$sep$inheritedPath',
          // Ensure loopback login probe bypasses any proxy env variable.
          'HTTP_PROXY': 'http://127.0.0.1:1',
          'HTTPS_PROXY': 'http://127.0.0.1:1',
        });
    });

    tearDown(() async {
      final remotePid = File('${home.path}/.dsh-app-remote/web.pid');
      if (remotePid.existsSync()) {
        final p = int.tryParse(remotePid.readAsStringSync().trim());
        if (p != null) Process.killPid(p);
      }
      for (final proc in spawned) {
        proc.kill();
      }
      spawned.clear();
      // Give Windows a brief moment to release handles inside temp HOME.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (home.existsSync()) {
        try {
          home.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    Future<Process> startIdleProcess({bool dshWebArgs = false}) async {
      final Process proc;
      if (!Platform.isWindows && dshWebArgs) {
        final script = File('${home.path}/idle-dsh.sh')..writeAsStringSync('#!/bin/sh\nsleep 30\n');
        Process.runSync('chmod', ['+x', script.path]);
        proc = await Process.start(sh, [script.path, 'web', '--host', '127.0.0.1', '--port', '0', '--no-open']);
      } else {
        proc = await Process.start(sh, ['-c', 'sleep 30']);
      }
      spawned.add(proc);
      return proc;
    }

    Future<int> deadPid() async {
      final proc = await Process.start(sh, ['-c', 'exit 0']);
      await proc.exitCode;
      return proc.pid;
    }

    RemoteDshBootstrap bootstrap({
      bool? windowsHost,
      Map<String, String>? env,
      Map<String, String> remoteEnv = const {},
      String command = defaultDshLaunchCommand,
    }) => RemoteDshBootstrap(
      _TestShell(sh, windowsHost: windowsHost ?? Platform.isWindows, environment: env ?? baseEnv),
      launchCommand: command,
      environment: remoteEnv,
      startTimeout: const Duration(seconds: 8),
    );

    void writeAgentHostState(int pid, String logContent) {
      // agent-host writes web.pid without a trailing newline (dsh.js:273).
      File('${agentDshDir.path}/web.pid').writeAsStringSync('$pid');
      File('${agentDshDir.path}/web.log').writeAsStringSync(logContent);
    }

    test('reuses live healthy agent-host dsh web without spawning a second instance', () async {
      final token = 'AbC.d_e~f-9';
      final http = await _FakeDshHttp.start(token, reply: _ProbeReply.valid303);
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(proc.pid, 'booting...\r\ndsh web: http://127.0.0.1:${http.port}/?token=$token\r\n');

      final endpoint = await bootstrap().ensureRunning();
      expect(endpoint.reused, isTrue);
      expect(endpoint.port, http.port);
      expect(endpoint.token, token);
      expect(endpoint.pid, proc.pid);
      expect(http.requests, contains('GET /?token=$token'));
      expect(File('${home.path}/dsh-args.txt').existsSync(), isFalse, reason: 'must not spawn a second dsh');
      expect(File('${home.path}/.dsh-app-remote/web.pid').existsSync(), isFalse);
    });

    test('accepts HTTP 302 with dsh-auth-* cookie and picks the latest launch line', () async {
      final token = 'latest-tok';
      final http = await _FakeDshHttp.start(token, reply: _ProbeReply.valid302);
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(
        proc.pid,
        'dsh web: http://127.0.0.1:1/?token=old-tok\n'
        'dsh web: http://127.0.0.1:${http.port}/?token=$token\n',
      );

      final probe = await bootstrap().probe();
      expect(probe.reusable, isTrue);
      expect(probe.pid, proc.pid);
      expect(DshLaunchUrl.tryParse(probe.launchLine!)?.token, token);
    });

    test('rejects dead agent-host PID and leaves ~/.dsh-go/agents/dsh/web.pid untouched', () async {
      final token = 'dead-pid-tok';
      final http = await _FakeDshHttp.start(token);
      addTearDown(http.close);
      final stale = await deadPid();
      writeAgentHostState(stale, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

      final probe = await bootstrap().probe();
      expect(probe.pid, isNull);
      expect(probe.reusable, isFalse);
      expect(http.requests, isEmpty);
      expect(File('${agentDshDir.path}/web.pid').existsSync(), isTrue, reason: 'agent-host state is read-only');
    });

    for (final mode in [_ProbeReply.status200, _ProbeReply.missingCookie, _ProbeReply.wrongCookie, _ProbeReply.unauthorized]) {
      test('rejects live PID when loopback login check returns $mode', () async {
        final token = 'bad-reply-tok';
        final http = await _FakeDshHttp.start(token, reply: mode);
        addTearDown(http.close);
        final proc = await startIdleProcess(dshWebArgs: true);
        writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

        final probe = await bootstrap().probe();
        expect(probe.pid, isNull);
        expect(probe.reusable, isFalse);
        expect(http.requests, isNotEmpty);
      });
    }

    test('rejects live PID when token is wrong, log lacks token, or URL is non-loopback', () async {
      final http = await _FakeDshHttp.start('expected-tok');
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);

      // Wrong token in log -> server replies 401 -> not reused.
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=wrong-tok\n');
      expect((await bootstrap().probe()).reusable, isFalse);
      expect(http.requests, contains('GET /?token=wrong-tok'));
      http.requests.clear();

      // Missing token URL -> not reused, no HTTP probe.
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/\n');
      expect((await bootstrap().probe()).reusable, isFalse);
      expect(http.requests, isEmpty);

      // Non-loopback or spoofed authority URL -> rejected before curl.
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}.evil.invalid/?token=expected-tok\n');
      expect((await bootstrap().probe()).reusable, isFalse);
      expect(http.requests, isEmpty);

      // Closed port -> rejected.
      final closedPort = http.port;
      await http.close();
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:$closedPort/?token=expected-tok\n');
      expect((await bootstrap().probe()).reusable, isFalse);
    });

    test('live ~/.dsh-app-remote/web.pid takes precedence over ~/.dsh-go/agents/dsh/web.pid', () async {
      final agentToken = 'agent-tok';
      final http = await _FakeDshHttp.start(agentToken);
      addTearDown(http.close);
      final agentProc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(agentProc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$agentToken\n');

      // Start an actual ~/.dsh-app-remote/ instance via forceRestart (only manages $D).
      final managed = await bootstrap().start(forceRestart: true);
      expect(managed.port, 41234);
      expect(managed.token, startsWith('spawned-'));

      final reused = await bootstrap().ensureRunning();
      expect(reused.reused, isTrue);
      expect(reused.port, managed.port);
      expect(reused.token, managed.token);
      expect(reused.pid, managed.pid);
      expect(http.requests, isEmpty, reason: 'live ~/.dsh-app-remote/ must win before probing agent-host');
    });

    test('stale ~/.dsh-app-remote/web.pid is cleaned and falls back to live agent-host', () async {
      final token = 'fallback-tok';
      final http = await _FakeDshHttp.start(token);
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

      final remoteDir = Directory('${home.path}/.dsh-app-remote')..createSync(recursive: true);
      final stale = await deadPid();
      File('${remoteDir.path}/web.pid').writeAsStringSync('$stale\n');
      File('${remoteDir.path}/web.cmd').writeAsStringSync(defaultDshLaunchCommand);
      File('${remoteDir.path}/web.log').writeAsStringSync('dsh web: http://127.0.0.1:1/?token=stale\n');

      final endpoint = await bootstrap().ensureRunning();
      expect(endpoint.reused, isTrue);
      expect(endpoint.port, http.port);
      expect(endpoint.token, token);
      expect(File('${remoteDir.path}/web.pid').existsSync(), isFalse);
    });

    test('recycled live unrelated PID in ~/.dsh-app-remote/web.pid does not clobber agent-host probe or TOCTOU guard', () async {
      // Exercises the exact path where ours() passes `kill -0` and assigns its
      // own `A=$(_st "$1")` before rejecting mismatched web.st; a clobbered
      // global directory variable would break both probe reuse and start guard.
      final token = 'recycled-remote-tok';
      final http = await _FakeDshHttp.start(token);
      addTearDown(http.close);
      final agentProc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(agentProc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

      final b = bootstrap();
      final shell = _TestShell(sh, windowsHost: Platform.isWindows, environment: baseEnv);
      final remoteDir = Directory('${home.path}/.dsh-app-remote')..createSync(recursive: true);

      // Start an unrelated process inside the same shell so `kill -0` succeeds
      // on both Windows Git Bash and POSIX, forcing ours() into `A=$(_st ...)`.
      final probeWrapped = '''
sleep 30 &
UNRELATED=\$!
trap 'kill "\$UNRELATED" 2>/dev/null' EXIT
printf '%s\\n' "\$UNRELATED" > "\$HOME/.dsh-app-remote/web.pid"
printf 'mismatched-start-time\\n' > "\$HOME/.dsh-app-remote/web.st"
printf '%s' 'dsh web' > "\$HOME/.dsh-app-remote/web.cmd"
printf 'dsh web: http://127.0.0.1:1/?token=stale\\n' > "\$HOME/.dsh-app-remote/web.log"
${b.probeScript()}
''';
      final probeRes = await shell.run(probeWrapped);
      final parsed = RemoteDshBootstrap.parseProbe(probeRes.stdout);
      expect(parsed.reusable, isTrue, reason: 'stdout=${probeRes.stdout} stderr=${probeRes.stderr}');
      expect(parsed.pid, agentProc.pid);
      expect(DshLaunchUrl.tryParse(parsed.launchLine!)?.baseUri.port, http.port);
      expect(DshLaunchUrl.tryParse(parsed.launchLine!)?.token, token);
      expect(File('${remoteDir.path}/web.pid').existsSync(), isFalse, reason: 'stale recycled web.pid must be cleaned');

      // Now verify startScript(forceRestart: false) with the same live
      // unrelated PID in $D/web.pid still triggers DSHAPP shared (exit 73)
      // instead of spawning a duplicate dsh web.
      final startWrapped = '''
sleep 30 &
UNRELATED=\$!
trap 'kill "\$UNRELATED" 2>/dev/null' EXIT
printf '%s\\n' "\$UNRELATED" > "\$HOME/.dsh-app-remote/web.pid"
printf 'mismatched-start-time\\n' > "\$HOME/.dsh-app-remote/web.st"
printf '%s' 'dsh web' > "\$HOME/.dsh-app-remote/web.cmd"
(${b.startScript()})
RC=\$?
kill -0 "\$UNRELATED" 2>/dev/null && printf 'UNRELATED_ALIVE\\n'
exit "\$RC"
''';
      final startRes = await shell.run(startWrapped);
      expect(startRes.exitCode, 73, reason: 'stdout=${startRes.stdout} stderr=${startRes.stderr}');
      expect(startRes.stdout, contains('DSHAPP shared'));
      expect(startRes.stdout, contains('UNRELATED_ALIVE'));
      expect(
        () => RemoteDshBootstrap.parseStart(startRes),
        throwsA(isA<HostLinkError>().having((e) => e.kind, 'kind', HostLinkErrorKind.dshStartFailed)),
      );
      expect(File('${home.path}/dsh-args.txt').existsSync(), isFalse);
    });

    test('start(forceRestart: false) refuses to duplicate a live agent-host instance', () async {
      final token = 'race-tok';
      final http = await _FakeDshHttp.start(token);
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

      await expectLater(
        bootstrap().start(),
        throwsA(isA<HostLinkError>().having((e) => e.kind, 'kind', HostLinkErrorKind.dshStartFailed)),
      );
      expect(File('${home.path}/dsh-args.txt').existsSync(), isFalse);
    });

    test('stop() never stops or deletes ~/.dsh-go/agents/dsh/web.pid', () async {
      final token = 'keep-alive-tok';
      final http = await _FakeDshHttp.start(token);
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

      await bootstrap().stop();
      expect(File('${agentDshDir.path}/web.pid').existsSync(), isTrue);
      // Still probed as alive and reusable afterwards.
      expect((await bootstrap().probe()).reusable, isTrue);
    });

    test('custom launchCommand does not reuse agent-host default instance', () async {
      final token = 'custom-cmd-tok';
      final http = await _FakeDshHttp.start(token);
      addTearDown(http.close);
      final proc = await startIdleProcess(dshWebArgs: true);
      writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

      final probe = await bootstrap(command: '/custom/bin/dsh web').probe();
      expect(probe.pid, isNull);
      expect(probe.reusable, isFalse);
      expect(http.requests, isEmpty);
    });

    if (Platform.isWindows) {
      test('Windows host fails closed when curl is absent (cannot verify Win32 argv)', () async {
        final token = 'no-curl-tok';
        final http = await _FakeDshHttp.start(token);
        addTearDown(http.close);
        final proc = await startIdleProcess();
        writeAgentHostState(proc.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

        // Git Bash wrapper prepends /mingw64/bin before running -c; restricting
        // PATH inside the script via remoteEnv genuinely hides curl while
        // keeping /usr/bin (ps, grep, sed, cat).
        final gitRoot = File(sh).parent.parent.path;
        expect(File('$gitRoot\\usr\\bin\\curl.exe').existsSync(), isFalse);
        final probe = await bootstrap(
          windowsHost: true,
          remoteEnv: const {'PATH': '/usr/bin'},
        ).probe();
        expect(probe.pid, isNull);
        expect(probe.reusable, isFalse);
        expect(http.requests, isEmpty);
      });

      test('POSIX probe path accepts dsh web argv and rejects recycled unrelated PID', () async {
        final token = 'posix-branch-tok';
        final http = await _FakeDshHttp.start(token);
        addTearDown(http.close);
        // Simulate POSIX kill -0 and `ps -p <pid> -o args=` in $HOME/posix-bin
        // so the non-Windows script branch is also executed under Git Bash.
        final posixBin = Directory('${home.path}/posix-bin')..createSync();
        File('${posixBin.path}/ps').writeAsStringSync(r'''#!/bin/sh
if [ "$1" = "-p" ] && [ "$3" = "-o" ] && [ "$4" = "args=" ]; then
  if [ "$2" = "$FAKE_DSH_PID" ]; then
    echo "node /usr/local/bin/dsh web --host 127.0.0.1 --port 0 --no-open"
    exit 0
  fi
  echo "sleep 30"
  exit 0
fi
exit 1
''');
        final script = '''
PATH="\$HOME/posix-bin:\$PATH"; export PATH
sleep 30 &
TARGET_PID=\$!
trap 'kill "\$TARGET_PID" 2>/dev/null' EXIT
printf '%s' "\$TARGET_PID" > "\$HOME/.dsh-go/agents/dsh/web.pid"
printf 'dsh web: http://127.0.0.1:${http.port}/?token=$token\\n' > "\$HOME/.dsh-go/agents/dsh/web.log"
export FAKE_DSH_PID="\$TARGET_PID"
${RemoteDshBootstrap(LocalProcessShell()).probeScript()}
''';
        final hit = await _TestShell(sh, windowsHost: false, environment: baseEnv).run(script);
        final parsedHit = RemoteDshBootstrap.parseProbe(hit.stdout);
        expect(parsedHit.reusable, isTrue, reason: 'stdout=${hit.stdout} stderr=${hit.stderr}');
        expect(DshLaunchUrl.tryParse(parsedHit.launchLine!)?.token, token);

        final missScript = script.replaceFirst('export FAKE_DSH_PID="\$TARGET_PID"', 'export FAKE_DSH_PID=0');
        final miss = await _TestShell(sh, windowsHost: false, environment: baseEnv).run(missScript);
        final parsedMiss = RemoteDshBootstrap.parseProbe(miss.stdout);
        expect(parsedMiss.pid, isNull);
        expect(parsedMiss.reusable, isFalse);
      });
    } else {
      test('POSIX host rejects a live recycled PID whose argv lacks dsh web flags', () async {
        final token = 'recycled-posix-tok';
        final http = await _FakeDshHttp.start(token);
        addTearDown(http.close);
        final unrelated = await startIdleProcess(dshWebArgs: false);
        writeAgentHostState(unrelated.pid, 'dsh web: http://127.0.0.1:${http.port}/?token=$token\n');

        final probe = await bootstrap(windowsHost: false).probe();
        expect(probe.pid, isNull);
        expect(probe.reusable, isFalse);
        expect(http.requests, isEmpty);
      });
    }
  });
}
