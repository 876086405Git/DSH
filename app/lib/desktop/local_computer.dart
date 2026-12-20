// This computer's own agent host and gateway for the desktop app (docs/design/desktop.md):
// installed and started from the files the app carries, with no shell, and followed through its
// gateway.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../l10n/l10n.dart' show appL10n;
import '../remote/ssh/agent_host_package.dart';
import '../state/agent_host_state.dart' show agentHostPackageProvider;
import '../state/app_info.dart';
import '../state/connection_state.dart'
    show HostConnection, thisHostAgentsConnectionProvider, thisHostPlaceProvider;
import '../state/hosts_state.dart' show HostKind, HostRef, defaultHostProvider;
import 'dsh_presence.dart';
import 'this_computer.dart';
import 'windows_firewall.dart';

enum LocalHostFailure { noNode, oldNode, failed }

class LocalHostException implements Exception {
  const LocalHostException(this.kind, [this.detail]);

  final LocalHostFailure kind;

  /// The Node version found for [LocalHostFailure.oldNode], else what the host printed.
  final String? detail;

  @override
  String toString() => 'LocalHostException(${kind.name}): $detail';
}

/// Where things are on this computer; tests give a temporary home.
class LocalHostPlace {
  const LocalHostPlace({required this.home, this.bundledNode, this.dataRoot, this.environment = const {}});

  /// Where `.dsh-go` is.
  final Directory home;

  /// The Node that ships with the app (`<exe dir>/data/node/node`), when it is there.
  final String? bundledNode;

  /// Overrides `<home>/.dsh-go/agents`, as `--data` does.
  final Directory? dataRoot;

  /// Added to what the host's processes get; `HOME` and `USERPROFILE` always point at [home].
  final Map<String, String> environment;

  Directory get root => Directory('${home.path}/.dsh-go');
  Directory get data => dataRoot ?? Directory('${root.path}/agents');

  static LocalHostPlace ofThisComputer() {
    final env = Platform.environment;
    final home = Directory(env['USERPROFILE'] ?? env['HOME'] ?? '.');
    final exe = File(Platform.resolvedExecutable).parent.path;
    final node = File('$exe/data/node/${Platform.isWindows ? 'node.exe' : 'node'}');
    return LocalHostPlace(home: home, bundledNode: node.existsSync() ? node.path : null);
  }
}

/// The agent host of this computer.
class LocalHost {
  LocalHost({required this.place, required this.loadPackage, this.packageId, this.probeAttempts = 3});

  final LocalHostPlace place;
  final Future<AgentHostPackage> Function() loadPackage;

  /// When set, lets [ensure] skip loading the bundled asset package once an equal or newer version is already installed.
  final String? packageId;
  final int probeAttempts;
  ({AgentHostPlace host, String program})? _started;
  String? _discoveredProgram;

  /// The Node executable running this computer's host, if known.
  String? get program => _started?.program ?? _discoveredProgram ?? place.bundledNode;

  String _entry(AgentHostInstalled installed) =>
      '${place.root.path}/host/versions/${installed.hash}/bin/dsh-go-agents.js';

  /// A running host, installed and started first when there is none, and brought up to the
  /// version this app carries (it takes over itself once no agent works).
  Future<AgentHostPlace> ensure() async {
    final (initialInstalled, running) = await (_installed(), _running()).wait;
    var installed = initialInstalled;
    if (running == null || running.host.port != _started?.host.port || running.host.token != _started?.host.token) {
      _started = null;
    }
    _discoveredProgram = running?.program;
    final repair =
        running == null &&
        installed != null &&
        (!await File(_entry(installed)).exists() || !await File('${place.root.path}/host/run.mjs').exists());
    final needsPackage =
        repair || installed == null || packageId == null || AgentHostPackage.isVersionNewer(packageId!, installed.id);
    String? node;
    if (needsPackage) {
      final package = await loadPackage();
      final newer =
          installed == null ||
          installed.hash != package.hash && installed.failed != package.hash && package.isNewerThan(installed.id);
      if (repair || newer) {
        node = await _findNode();
        await _install(node, package);
        installed =
            await _installed() ?? (throw const LocalHostException(LocalHostFailure.failed, 'nothing installed'));
      }
    }
    if (running != null) return running.host;
    node ??= await _findNode();
    final printed = await _node(node, [
      _entry(installed),
      'start',
      '--json',
      ..._data,
    ], const Duration(seconds: 75));
    final lines = const LineSplitter().convert(printed.trim());
    final started = AgentHostPlace.parse(lines.isEmpty ? null : lines.last);
    if (started == null || await _answers(started) == null) {
      throw LocalHostException(LocalHostFailure.failed, printed);
    }
    _started = (host: started, program: node);
    return started;
  }

  /// Tells this computer's host to stop (and stops `run.mjs` retries), waiting briefly for it to exit.
  Future<void> stop({Duration timeout = const Duration(milliseconds: 1500)}) async {
    final deadline = DateTime.now().add(timeout);
    if (await _installed() != null) {
      try {
        await File('${place.root.path}/host/stop').writeAsString('');
      } on FileSystemException {
        // Best-effort marker: quitting must never fail if the host directory is unavailable.
      }
    }
    final hostFile = File('${place.data.path}/host.json');
    final found = AgentHostPlace.parse(await _read(hostFile));
    if (found == null) return;
    final uri = Uri(scheme: 'http', host: '127.0.0.1', port: found.port);
    Duration left() {
      final remaining = deadline.difference(DateTime.now());
      return remaining <= Duration.zero ? Duration.zero : remaining;
    }

    final connection = found.connection(uri);
    var wait = false;
    try {
      final minRequest = timeout < const Duration(milliseconds: 300) ? timeout : const Duration(milliseconds: 300);
      final budget = left();
      final requestTimeout = budget < minRequest ? minRequest : budget;
      if (requestTimeout <= Duration.zero) return;
      final response = await connection.postJson('/dsh-go/v1/agent-host', const {'action': 'stop'}, timeout: requestTimeout);
      wait = response.statusCode == 200 || response.statusCode == 503;
    } on DshException {
      return;
    } finally {
      // Close the stop request socket immediately so keep-alive never delays server.close().
      connection.close();
    }
    if (!wait) return;
    while (left() > Duration.zero) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final current = AgentHostPlace.parse(await _read(hostFile));
      if (current == null || current.port != found.port || current.token != found.token) return;
      final remaining = left();
      if (remaining == Duration.zero) return;
      final probe = found.connection(uri);
      try {
        final pingBudget = remaining < const Duration(milliseconds: 500)
            ? remaining
            : const Duration(milliseconds: 500);
        await probe.agentHostPing(timeout: pingBudget);
      } on DshTransportException {
        return;
      } on DshHttpException catch (error) {
        if (error.statusCode != 503) return;
      } on DshException {
        return;
      } finally {
        probe.close();
      }
    }
  }

  List<String> get _data => place.dataRoot == null ? const [] : ['--data', place.dataRoot!.path];

  Future<AgentHostInstalled?> _installed() async =>
      AgentHostInstalled.parse(await _read(File('${place.root.path}/host/state.json')));

  /// `host.json` outlives a crash: the host counts only when it answers.
  Future<({AgentHostPlace host, String? program})?> _running() async {
    final raw = await _read(File('${place.data.path}/host.json'));
    final found = AgentHostPlace.parse(raw);
    if (found == null || await _answers(found) == null) return null;
    return (host: found, program: _parseProgram(raw));
  }

  static String? _parseProgram(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is Map && json['program'] is String && (json['program'] as String).isNotEmpty) {
        return json['program'] as String;
      }
    } on FormatException {
      // Ignore malformed host.json; AgentHostPlace.parse already validated the host entry.
    }
    return null;
  }

  Future<AgentHostPlace?> _answers(AgentHostPlace found) async {
    final connection = found.connection(Uri(scheme: 'http', host: '127.0.0.1', port: found.port));
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          await connection.agentHostPing();
          return found;
        } on DshException catch (error) {
          // Changing over (not there yet, or closing) is given a moment; anything else is no.
          final between = error is DshTransportException || error is DshHttpException && error.statusCode == 503;
          if (!between || attempt + 1 >= probeAttempts) return null;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    } finally {
      connection.close();
    }
  }

  static Future<String?> _read(File file) async {
    try {
      return await file.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// Unpacks [package] beside what is installed and lets it install itself. Nothing is deleted
  /// here: the host tidies its own folder.
  Future<void> _install(String node, AgentHostPackage package) async {
    final name = 'incoming-${Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';
    final target = Directory('${place.root.path}/$name');
    for (final MapEntry(:key, :value) in package.files.entries) {
      final file = File('${target.path}/$key');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(value);
    }
    await _node(node, [
      '${target.path}/bin/dsh-go-agents.js',
      'update',
      '--id',
      package.id,
      ..._data,
    ], const Duration(minutes: 2));
  }

  Future<String> _node(String node, List<String> args, Duration timeout) async {
    final result = await Process.run(
      node,
      args,
      workingDirectory: place.root.path,
      environment: {...place.environment, 'HOME': place.home.path, 'USERPROFILE': place.home.path},
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(timeout);
    if (result.exitCode != 0) {
      throw LocalHostException(LocalHostFailure.failed, '${result.stdout}${result.stderr}'.trim());
    }
    return result.stdout as String;
  }

  /// The Node that comes with the app, else `node` 22 or newer on PATH.
  Future<String> _findNode() async {
    await place.root.create(recursive: true);
    final candidates = [?place.bundledNode, 'node'];
    String? old;
    for (final candidate in candidates) {
      try {
        final result = await Process.run(candidate, [
          '-p',
          'JSON.stringify([process.versions.node, process.execPath])',
        ], stdoutEncoding: utf8);
        if (result.exitCode != 0) continue;
        final [String version, String program] = jsonDecode(result.stdout as String) as List;
        if ((int.tryParse(version.split('.').first) ?? 0) >= 22) return program;
        old = version;
      } on ProcessException {
        continue;
      }
    }
    throw old == null
        ? const LocalHostException(LocalHostFailure.noNode)
        : LocalHostException(LocalHostFailure.oldNode, old);
  }
}

/// Calls [onState] for each gateway state [connection] watches (an SSE stream) until it ends.
Future<void> watchGateway(
  DshConnection connection,
  void Function(GatewayState state) onState, {
  void Function(void Function() cancel)? onCancel,
}) async {
  // Disable gzip on SSE so servers/proxies flush each event immediately instead of buffering inside a compressor.
  final client = HttpClient()..autoUncompress = false;
  onCancel?.call(() => client.close(force: true));
  try {
    final request = await client.getUrl(connection.resolve('/dsh-go/v1/gateway', const {'watch': '1'}));
    request.headers.set('Cookie', connection.cookie!.header);
    request.headers.set('Accept', 'text/event-stream');
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final response = await request.close();
    if (response.statusCode != 200) throw HttpException('watch answered ${response.statusCode}');
    final data = StringBuffer();
    await for (final line in response.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.startsWith('data:')) {
        data.write(line.substring(5).trimLeft());
      } else if (line.isEmpty && data.isNotEmpty) {
        final json = jsonDecode(data.toString());
        data.clear();
        if (json is Map<String, Object?>) onState(GatewayState.fromJson(json));
      }
    }
  } finally {
    client.close(force: true);
  }
}

final localHostPlaceProvider = Provider<LocalHostPlace>((ref) => LocalHostPlace.ofThisComputer());

final localHostProvider = Provider<LocalHost>(
  (ref) => LocalHost(
    place: ref.watch(localHostPlaceProvider),
    loadPackage: () => ref.read(agentHostPackageProvider.future),
    packageId: AppInfo.version,
  ),
);

/// How long to wait before looking for the host again after its watch ended.
final localComputerRetryProvider = Provider<Duration>((ref) => const Duration(seconds: 2));

class LocalComputerController extends ThisComputerController {
  int _round = 0;
  int _ups = 0;
  Future<void>? _stopping;
  DshConnection? _connection;
  void Function()? _cancelWatch;
  StreamSubscription<RemoteAccountState>? _remoteSub;
  Timer? _remoteRetry;
  RemoteAccountState? _remoteAccount;
  AgentHostPlace? _place;
  Completer<AgentHostPlace> _placed = Completer<AgentHostPlace>();

  @override
  ThisComputer build() {
    ref.onDispose(() {
      _round++;
      _cancelWatch?.call();
      _cancelWatch = null;
      _stopRemoteWatch();
      _connection?.close();
    });
    unawaited(_run(++_round));
    return const ThisComputer();
  }

  /// The connection to the host that is up now, else null.
  DshConnection? get connection => _connection != null && _place != null ? _connection : null;

  /// Which run of the host this is (it changes whenever the host comes up again, even on its old port), else null.
  String? get hostKey => _place == null ? null : '$_round/$_ups';

  /// Where the host is, once it is up: for the link of this computer.
  Future<AgentHostPlace> place() => _place != null ? Future.value(_place) : _placed.future;

  bool _current(int round) => ref.mounted && _stopping == null && round == _round;

  void _stopRemoteWatch({bool clearAccount = false}) {
    _remoteRetry?.cancel();
    _remoteRetry = null;
    unawaited(_remoteSub?.cancel());
    _remoteSub = null;
    if (clearAccount) _remoteAccount = null;
  }

  /// Stops watching and shuts down this computer's host so quitting leaves no orphan process behind.
  Future<void> stopForQuit() => _stopping ??= _stopForQuit();

  Future<void> _stopForQuit() async {
    _round++;
    _cancelWatch?.call();
    _cancelWatch = null;
    _stopRemoteWatch(clearAccount: true);
    _place = null;
    _connection?.close();
    _connection = null;
    if (ref.mounted) {
      await ref.read(localHostProvider).stop();
    }
  }

  @override
  Future<void> retry() {
    if (_stopping != null) return Future.value();
    _cancelWatch?.call();
    _cancelWatch = null;
    _stopRemoteWatch(clearAccount: true);
    state = const ThisComputer();
    return _run(++_round);
  }

  void _startRemoteWatch(DshConnection connection, int round, int epoch, {int retryAttempt = 0}) {
    _stopRemoteWatch(clearAccount: retryAttempt == 0);
    var attempt = retryAttempt;

    void scheduleRetry() {
      if (!_current(round) || !identical(_connection, connection)) return;
      final configured = ref.read(localComputerRetryProvider);
      final base = configured <= Duration.zero ? const Duration(milliseconds: 20) : configured;
      final factor = 1 << attempt.clamp(0, 3);
      final rawDelay = base * factor;
      const maxDelay = Duration(seconds: 30);
      final delay = rawDelay > maxDelay ? maxDelay : rawDelay;
      _remoteRetry?.cancel();
      _remoteRetry = Timer(delay, () {
        _remoteRetry = null;
        if (!_current(round) || !identical(_connection, connection)) return;
        _startRemoteWatch(connection, round, epoch, retryAttempt: attempt + 1);
      });
    }

    late StreamSubscription<RemoteAccountState> sub;
    sub = connection.watchRemoteAccount().listen(
      (next) {
        if (!_current(round) || !identical(_remoteSub, sub) || !identical(_connection, connection)) return;
        attempt = 0;
        _remoteAccount = next;
        if (state.phase == ThisComputerPhase.ready) {
          state = ThisComputer(
            phase: ThisComputerPhase.ready,
            gateway: state.gateway,
            remoteAccount: next,
            hostEpoch: epoch,
          );
        }
      },
      onError: (Object error) {
        // Older hosts without `/dsh-go/v1/remote-account` return 404: leave remoteAccount null cleanly.
        if (!identical(_remoteSub, sub)) return;
        _remoteSub = null;
        if (error is DshHttpException && error.statusCode == 404) {
          _remoteAccount = null;
          return;
        }
        scheduleRetry();
      },
      onDone: () {
        if (!identical(_remoteSub, sub)) return;
        _remoteSub = null;
        scheduleRetry();
      },
      cancelOnError: true,
    );
    _remoteSub = sub;
  }

  Future<void> _run(int round) async {
    var announced = false;
    while (_current(round)) {
      try {
        final found = await ref.read(localHostProvider).ensure();
        if (!_current(round)) return;
        _cancelWatch?.call();
        _cancelWatch = null;
        _remoteRetry?.cancel();
        _remoteRetry = null;
        await _remoteSub?.cancel();
        _remoteSub = null;
        _connection?.close();
        final connection = _connection = found.connection(Uri(scheme: 'http', host: '127.0.0.1', port: found.port));
        _place = found;
        _ups++;
        if (!_placed.isCompleted) _placed.complete(found);
        // The SSE watch sends the current gateway state immediately as its first event.
        final epoch = _ups;
        _startRemoteWatch(connection, round, epoch);
        await watchGateway(
          connection,
          (next) {
            if (!_current(round)) return;
            announced = true;
            state = ThisComputer(
              phase: ThisComputerPhase.ready,
              gateway: next,
              remoteAccount: _remoteAccount,
              hostEpoch: epoch,
            );
          },
          onCancel: (cancel) {
            if (_current(round)) {
              _cancelWatch = cancel;
            } else {
              cancel();
            }
          },
        );
        if (!announced) throw const HttpException('watch closed before initial state');
      } on Object catch (error) {
        if (!_current(round)) return;
        // Before the first answer the person is told; after it the host may only be restarting.
        if (!announced) {
          state = ThisComputer(phase: ThisComputerPhase.failed, error: error);
          return;
        }
      }
      // The host went away or the watch ended: look for it again, which starts it when it is gone.
      if (!_current(round)) return;
      _stopRemoteWatch();
      _place = null;
      _connection?.close();
      _connection = null;
      if (_placed.isCompleted) _placed = Completer<AgentHostPlace>();
      state = const ThisComputer();
      await Future<void>.delayed(ref.read(localComputerRetryProvider));
    }
  }

  Future<void> _do(String action, {String? link, String? relayToken, String? name, String? id}) async {
    final connection = _connection ?? (throw StateError('the host is not up'));
    final gateway = await connection.gatewayDo(action, link: link, relayToken: relayToken, name: name, id: id);
    if (ref.mounted && _connection == connection) {
      state = ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: gateway,
        remoteAccount: _remoteAccount,
        hostEpoch: _ups,
      );
    }
  }

  Future<void> _remoteDo(String action, {Map<String, Object?> params = const {}}) async {
    final connection = _connection ?? (throw StateError('the host is not up'));
    final next = await connection.remoteAccountDo(action, params: params);
    if (ref.mounted && _connection == connection) {
      _remoteAccount = next;
      state = ThisComputer(
        phase: state.phase,
        gateway: state.gateway,
        remoteAccount: next,
        hostEpoch: _ups,
      );
    }
  }

  @override
  Future<void> pair() => _do('pair');

  @override
  Future<void> cancelPairing() => _do('cancel');

  @override
  Future<void> join(String link, {String? relayToken}) => _do('join', link: link, relayToken: relayToken);

  @override
  Future<void> rename(String name) => _do('rename', name: name);

  @override
  Future<void> remove(String deviceId) => _do('remove', id: deviceId);

  @override
  Future<void> configureRelay({
    bool? enabled,
    String? url,
    bool clearUrl = false,
    String? token,
    bool clearToken = false,
  }) async {
    final connection = _connection ?? (throw StateError('the host is not up'));
    final gateway = await connection.gatewayRelay(
      enabled: enabled,
      url: url,
      clearUrl: clearUrl,
      token: token,
      clearToken: clearToken,
    );
    if (ref.mounted && _connection == connection) {
      state = ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: gateway,
        remoteAccount: _remoteAccount,
        hostEpoch: _ups,
      );
    }
  }

  @override
  Future<({List<RemoteAccountProvider> providers, bool supportsPairing})> remoteAccountProviders({
    String? serverUrl,
  }) async {
    final connection = _connection ?? (throw StateError('the host is not up'));
    return connection.remoteAccountProviders(serverUrl: serverUrl);
  }

  @override
  Future<void> remoteSetServer(String serverUrl) => _remoteDo('set-server', params: {'serverUrl': serverUrl});

  @override
  Future<void> remoteOAuthStart(String providerId, {String? serverUrl}) => _remoteDo(
    'oauth-start',
    params: {'providerId': providerId, 'serverUrl': ?serverUrl},
  );

  @override
  Future<void> remoteOAuthCancel() => _remoteDo('oauth-cancel');

  @override
  Future<RemotePasswordLoginResult> remoteLoginPassword(
    String email,
    String password, {
    String? serverUrl,
  }) async {
    final connection = _connection ?? (throw StateError('the host is not up'));
    final result = await connection.remoteAccountLoginPassword(email, password, serverUrl: serverUrl);
    if (result case RemotePasswordSignedIn(:final state)) {
      if (ref.mounted && _connection == connection) {
        _remoteAccount = state;
        this.state = ThisComputer(
          phase: this.state.phase,
          gateway: this.state.gateway,
          remoteAccount: state,
          hostEpoch: _ups,
        );
      }
    }
    return result;
  }

  @override
  Future<void> remoteLogin2fa(String challengeToken, String code) =>
      _remoteDo('login-2fa', params: {'challengeToken': challengeToken, 'code': code});

  @override
  Future<void> remotePairStart({String? serverUrl}) =>
      _remoteDo('pair-start', params: {'serverUrl': ?serverUrl});

  @override
  Future<void> remotePairConfirm(String code) => _remoteDo('pair-confirm', params: {'code': code});

  @override
  Future<void> remotePairCancel() => _remoteDo('pair-cancel');

  @override
  Future<void> remoteRefreshHosts() => _remoteDo('refresh-hosts');

  @override
  Future<void> remoteConnectHost(String hostId) => _remoteDo('connect-host', params: {'hostId': hostId});

  @override
  Future<void> remoteDisconnectHost({String? hostId}) =>
      _remoteDo('disconnect-host', params: {'hostId': ?hostId});

  @override
  Future<void> remoteRemoveHost(String hostId) => _remoteDo('remove-host', params: {'hostId': hostId});

  @override
  Future<void> remoteLogout() => _remoteDo('logout');

  @override
  Future<WindowsFirewallResult> allowFirewall() async {
    final program = ref.read(localHostProvider).program;
    if (program == null) return const WindowsFirewallResult.unavailable();
    final result = await ref.read(windowsFirewallProvider).allowHost(program: program);
    if (result.isAllowed && ref.mounted && _connection != null) {
      await _do('firewall');
    }
    return result;
  }

  @override
  Future<void> refreshFirewall() async {
    if (_connection != null) await _do('firewall');
  }
}

final localComputerProvider = NotifierProvider<LocalComputerController, ThisComputer>(LocalComputerController.new);

/// The DSH of this computer as its host tells it. Read again whenever the host is another one.
class LocalDshPresence extends DshPresenceController {
  String? _host;
  int _looks = 0;
  Timer? _poll;

  LocalComputerController get _computer => ref.read(thisComputerProvider.notifier) as LocalComputerController;

  void _cancelPoll() {
    _poll?.cancel();
    _poll = null;
  }

  @override
  Future<DshPresence?> build() async {
    _cancelPoll();
    ref.onDispose(_cancelPoll);
    ref.listen(thisComputerProvider, (_, _) {
      if (_computer.hostKey != _host) ref.invalidateSelf();
    });
    final computer = ref.watch(thisComputerProvider.select((c) => c.phase));
    final connection = computer == ThisComputerPhase.ready ? _computer.connection : null;
    if (_host != _computer.hostKey) _looks = 0;
    _host = _computer.hostKey;
    if (connection == null) return null;
    final found = _presence(await connection.dshOnComputer());
    if (!ref.mounted) return found;
    // The connection to this computer starts DSH by itself, which this does not see happen: look again for a while.
    if (found.installed && !found.running && _looks++ < 20) {
      _poll = Timer(const Duration(seconds: 3), ref.invalidateSelf);
    }
    return found;
  }

  static DshPresence _presence(DshOnComputer found) =>
      DshPresence(installed: found.installed, version: found.version, running: found.running);

  @override
  Future<void> start() => _do((connection) => connection.startDshOnComputer());

  @override
  Future<void> install() => _do((connection) => connection.installDshOnComputer());

  /// A refusal or a failure is kept as the error of the state, beside what was known before.
  Future<void> _do(Future<DshOnComputer> Function(DshConnection connection) action) async {
    final connection = _computer.connection;
    if (connection == null) return;
    try {
      final found = await action(connection);
      if (found.running) _cancelPoll();
      if (ref.mounted) state = AsyncData(_presence(found));
    } on Object catch (error, stack) {
      if (ref.mounted) state = AsyncError<DshPresence?>(error, stack);
    }
  }
}

/// What the desktop app puts over the providers so that this computer is a host of the app, and
/// the one it starts on.
List<Override> thisComputerOverrides() => [
  defaultHostProvider.overrideWithValue(HostRef.thisComputer),
  thisComputerProvider.overrideWith(LocalComputerController.new),
  dshPresenceProvider.overrideWith(LocalDshPresence.new),
  thisHostPlaceProvider.overrideWith(
    (ref) =>
        () => (ref.read(thisComputerProvider.notifier) as LocalComputerController).place(),
  ),
  thisHostAgentsConnectionProvider.overrideWith((ref) {
    final (phase, _) = ref.watch(thisComputerProvider.select((c) => (c.phase, c.hostEpoch)));
    final controller = ref.read(thisComputerProvider.notifier) as LocalComputerController;
    final connection = phase == ThisComputerPhase.ready ? controller.connection : null;
    if (connection == null) return null;
    // The controller owns and closes `connection`; this wrapper only carries agent-host HTTP/WS calls.
    return HostConnection(
      client: DshClient(connection),
      label: ref.read(thisComputerProvider).gateway?.name ?? appL10n.desktopThisComputer,
      kind: HostKind.computer,
      hostId: HostRef.thisComputer.id,
      isLocal: false,
      hasDsh: false,
    );
  }),
];
