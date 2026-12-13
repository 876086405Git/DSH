import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/remote/exec_host_bridge.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';
import 'package:dsh_client/dsh_client.dart' show DshHttpException, DshTransportException;
import 'package:flutter_test/flutter_test.dart';

const _host = SshHostConfig(
  id: 'saved-host',
  name: 'Work computer',
  host: 'synthetic.invalid',
  user: 'test-user',
  auth: SshAuthMethod.password,
  hostKeyType: 'ssh-ed25519',
  hostKeyFingerprint: 'SHA256:synthetic-pinned-key',
);
const _secondHost = SshHostConfig(
  id: 'backup-host',
  name: 'Backup computer',
  host: 'backup.invalid',
  user: 'test-user',
  auth: SshAuthMethod.password,
  hostKeyType: 'ssh-ed25519',
  hostKeyFingerprint: 'SHA256:synthetic-backup-key',
);
const _secrets = SshSecrets(password: 'synthetic-password', privateKey: 'synthetic-key', passphrase: 'synthetic-passphrase');

Future<void> _until(bool Function() ready) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (ready()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('The expected bridge event did not arrive.');
}

class _Socket extends Fake implements WebSocket {
  final incoming = StreamController<dynamic>();
  final sent = <Map<String, dynamic>>[];
  bool closed = false;
  bool listening = false;
  @override
  Duration? pingInterval;

  void receive(Map<String, Object?> message) => incoming.add(jsonEncode(message));

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    listening = true;
    return incoming.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  void add(dynamic data) => sent.add((jsonDecode(data as String) as Map).cast<String, dynamic>());

  @override
  Future<void> close([int? code, String? reason]) async {
    if (closed) return;
    closed = true;
    unawaited(incoming.close());
  }

  List<Map<String, dynamic>> messages(String type) => sent.where((m) => m['type'] == type).toList();
}

class _Channel implements SshExecChannel {
  final out = StreamController<Uint8List>();
  final err = StreamController<Uint8List>();
  final ended = Completer<void>();
  final writes = <Uint8List>[];
  Completer<void>? writeGate;
  bool inputEnded = false;
  bool closed = false;
  @override
  int? exitCode;
  @override
  String? exitSignal;
  @override
  Stream<Uint8List> get stdout => out.stream;
  @override
  Stream<Uint8List> get stderr => err.stream;
  @override
  Future<void> get done => ended.future;

  @override
  Future<void> write(Uint8List data) async {
    writes.add(Uint8List.fromList(data));
    await writeGate?.future;
  }

  @override
  Future<void> endStdin() async => inputEnded = true;

  void finish(int? code, {String? signal}) {
    if (ended.isCompleted) return;
    exitCode = code;
    exitSignal = signal;
    ended.complete();
    unawaited(out.close());
    unawaited(err.close());
  }

  @override
  Future<void> close() async {
    closed = true;
    if (writeGate case final gate? when !gate.isCompleted) gate.complete();
    finish(null);
    await done;
  }
}

class _Transport extends Fake implements SshTransport, SshExecTransport {
  final ended = Completer<void>();
  final commands = <String>[];
  final channels = <_Channel>[];
  @override
  bool isClosed = false;
  @override
  Future<void> get done => ended.future;

  @override
  Future<SshExecChannel> execute(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    final channel = _Channel();
    channels.add(channel);
    return channel;
  }

  @override
  void close() {
    if (isClosed) return;
    isClosed = true;
    for (final channel in channels) {
      unawaited(channel.close());
    }
    ended.complete();
  }
}

class _Rig {
  _Rig({SshTransportFactory? factory, Duration ackTimeout = const Duration(seconds: 30)}) {
    bridge = ExecHostBridge(
      connect: () async {
        final socket = _Socket();
        sockets.add(socket);
        return socket;
      },
      loadSecrets: (id) async {
        secretReads++;
        expect(id, _host.id);
        return _secrets;
      },
      transportFactory: (params, verify) async {
        connects++;
        expect(params.secrets, same(_secrets));
        if (factory != null) return factory(params, verify);
        expect(await verify(PresentedHostKey('ssh-ed25519', presentedKey)), isTrue);
        final transport = _Transport();
        transports.add(transport);
        return transport;
      },
      ackTimeout: ackTimeout,
      onStatus: (value) => status = value,
    );
  }

  late final ExecHostBridge bridge;
  final sockets = <_Socket>[];
  final transports = <_Transport>[];
  int connects = 0;
  int secretReads = 0;
  String presentedKey = _host.hostKeyFingerprint!;
  Map<String, ExecHostBridgeStatus> status = {};
  _Socket get socket => sockets.last;

  Future<void> start([List<SshHostConfig> hosts = const [_host]]) async {
    bridge.updateHosts(hosts);
    await readySocket();
  }

  Future<void> readySocket() async {
    await _until(() => sockets.isNotEmpty && socket.listening && !socket.closed);
    socket.receive({'v': 1, 'type': 'ready'});
    await _until(() => socket.messages('hosts').isNotEmpty);
  }

  void open(String id, {String command = 'raw-command'}) =>
      socket.receive({'type': 'open', 'id': id, 'hostId': _host.id, 'command': command});

  Future<_Channel> channel(String id) async {
    await _until(() => socket.messages('opened').any((m) => m['id'] == id));
    return transports.last.channels.last;
  }

  void ack(Map<String, dynamic> frame) => socket.receive({
    'type': 'ack', 'id': frame['id'], 'stream': frame['type'], 'seq': frame['seq'],
  });
}

void main() {
  test('only saved metadata leaves the phone, and an unpinned host reads no secrets', () async {
    final rig = _Rig();
    addTearDown(rig.bridge.close);
    await rig.start([_host.copyWith(hostKeyType: () => null, hostKeyFingerprint: () => null)]);
    final metadata = (rig.socket.messages('hosts').single['hosts'] as List).single as Map;
    expect(metadata.keys.toSet(), {
      'id', 'name', 'host', 'port', 'user', 'hostKeyType', 'hostKeyFingerprint',
    });
    expect(metadata['hostKeyFingerprint'], isNull);
    rig.open('untrusted');
    await _until(() => rig.socket.messages('error').isNotEmpty);
    expect(rig.socket.messages('error').single['code'], 'EXEC_HOST_SSH_HOST_KEY_UNTRUSTED');
    expect(rig.secretReads, 0);
    expect(rig.connects, 0);
  });

  test('changed host keys and credential errors have stable messages without secret details', () async {
    final changed = _Rig()..presentedKey = 'SHA256:changed';
    addTearDown(changed.bridge.close);
    await changed.start();
    changed.open('changed');
    await _until(() => changed.socket.messages('error').isNotEmpty);
    expect(changed.socket.messages('error').single['code'], 'EXEC_HOST_SSH_HOST_KEY_CHANGED');
    expect(changed.transports, isEmpty);

    final denied = _Rig(factory: (_, _) async {
      throw const HostLinkError(HostLinkErrorKind.authFailed, 'synthetic-password', detail: 'synthetic-key');
    });
    addTearDown(denied.bridge.close);
    await denied.start();
    denied.open('auth');
    await _until(() => denied.socket.messages('error').isNotEmpty);
    expect(denied.socket.messages('error').single['code'], 'EXEC_HOST_SSH_AUTH_FAILED');
    expect(jsonEncode(denied.socket.sent), isNot(contains('synthetic-password')));
    expect(jsonEncode(denied.socket.sent), isNot(contains('synthetic-key')));
  });

  test('raw commands and binary output preserve bytes; exit follows both acknowledged streams', () async {
    final rig = _Rig();
    addTearDown(rig.bridge.close);
    await rig.start();
    const command = r"""sh -c 'printf %s "$HOME"'""";
    rig.open('binary', command: command);
    final channel = await rig.channel('binary');
    expect(rig.transports.single.commands.single, command);
    final bytes = Uint8List.fromList(List.generate(ExecHostBridge.chunkSize + 3, (i) => i % 256));
    channel.out.add(bytes);
    channel.err.add(Uint8List.fromList([255, 0, 128]));
    channel.finish(7);
    await _until(() => rig.socket.messages('stdout').length == 1 && rig.socket.messages('stderr').length == 1);
    expect(rig.socket.messages('stdout').single['seq'], 0);
    expect(rig.socket.messages('stderr').single['seq'], 0);
    expect(rig.socket.messages('exit'), isEmpty);
    rig.ack(rig.socket.messages('stdout').single);
    await _until(() => rig.socket.messages('stdout').length == 2);
    expect(rig.socket.messages('stdout').last['seq'], 1);
    rig.ack(rig.socket.messages('stdout').last);
    expect(rig.socket.messages('exit'), isEmpty);
    rig.ack(rig.socket.messages('stderr').single);
    await _until(() => rig.socket.messages('exit').isNotEmpty);
    expect([
      for (final frame in rig.socket.messages('stdout')) ...base64Decode(frame['data'] as String),
    ], bytes);
    expect(base64Decode(rig.socket.messages('stderr').single['data'] as String), [255, 0, 128]);
    expect(rig.socket.messages('exit').single, {'type': 'exit', 'id': 'binary', 'code': 7, 'signal': null});
  });

  test('stdin acknowledgment waits for consumption, EOF is explicit, and cancel never reports success', () async {
    final rig = _Rig();
    addTearDown(rig.bridge.close);
    await rig.start();
    rig.open('input');
    final channel = await rig.channel('input');
    channel.writeGate = Completer<void>();
    rig.socket.receive({'type': 'stdin', 'id': 'input', 'seq': 0, 'data': base64Encode([0, 255, 128])});
    await _until(() => channel.writes.isNotEmpty);
    expect(rig.socket.messages('ack'), isEmpty);
    expect(channel.writes.single, [0, 255, 128]);
    channel.writeGate!.complete();
    await _until(() => rig.socket.messages('ack').isNotEmpty);
    expect(rig.socket.messages('ack').single, {'type': 'ack', 'id': 'input', 'stream': 'stdin', 'seq': 0});
    rig.socket.receive({'type': 'eof', 'id': 'input'});
    await _until(() => channel.inputEnded);
    rig.socket.receive({'type': 'cancel', 'id': 'input'});
    await _until(() => rig.socket.messages('error').isNotEmpty);
    expect(channel.closed, isTrue);
    expect(rig.socket.messages('error').single['code'], 'EXEC_HOST_SSH_CHANNEL_CLOSED');
    expect(rig.socket.messages('exit'), isEmpty);
  });

  test('bootstrap commands reuse SSH and removing a host retires its active channels', () async {
    final rig = _Rig();
    addTearDown(rig.bridge.close);
    await rig.start(const [_host, _secondHost]);
    rig.open('first');
    (await rig.channel('first')).finish(0);
    await _until(() => rig.socket.messages('exit').isNotEmpty);
    rig.open('second');
    final second = await rig.channel('second');
    expect(rig.connects, 1);
    expect(rig.secretReads, 1);
    rig.bridge.updateHosts([_host.copyWith(name: 'Renamed computer'), _secondHost]);
    expect(second.closed, isFalse);
    expect(rig.transports.single.isClosed, isFalse);
    expect(rig.secretReads, 1);
    rig.bridge.updateHosts(const [_secondHost]);
    await _until(() => rig.socket.messages('error').isNotEmpty);
    expect(rig.transports.single.isClosed, isTrue);
    expect(second.closed, isTrue);
    expect(rig.socket.messages('error').single['code'], 'EXEC_HOST_SSH_HOST_REMOVED');
    expect((rig.socket.messages('hosts').last['hosts'] as List).map((h) => (h as Map)['id']), [_secondHost.id]);
    rig.bridge.updateHosts(const []);
    expect(rig.socket.closed, isTrue);
  });

  test('a pin edit retires pooled SSH before another command can use it', () async {
    final rig = _Rig();
    addTearDown(rig.bridge.close);
    await rig.start();
    rig.open('old-pin');
    final old = await rig.channel('old-pin');
    rig.presentedKey = 'SHA256:new-pin';
    rig.bridge.updateHosts([_host.copyWith(hostKeyFingerprint: () => rig.presentedKey)]);
    await _until(() => old.closed);
    rig.open('new-pin');
    final next = await rig.channel('new-pin');
    expect(rig.connects, 2);
    expect(rig.transports.first.isClosed, isTrue);
    next.finish(0);
  });

  test('background retires a late connection; reconnect only syncs hosts and owns its own request ids', () async {
    final pendingAuth = Completer<SshTransport>();
    final stale = _Transport();
    final current = _Transport();
    var attempts = 0;
    final rig = _Rig(factory: (_, verify) async {
      expect(await verify(const PresentedHostKey('ssh-ed25519', 'SHA256:synthetic-pinned-key')), isTrue);
      if (attempts++ == 0) return pendingAuth.future;
      return current;
    });
    addTearDown(rig.bridge.close);
    await rig.start();
    rig.open('reused-id');
    await _until(() => attempts == 1);
    rig.bridge.foreground(false);
    expect(rig.socket.closed, isTrue);
    rig.bridge.foreground(true);
    await rig.readySocket();
    expect(current.commands, isEmpty);
    rig.open('reused-id');
    await _until(() => current.channels.isNotEmpty);
    pendingAuth.complete(stale);
    await _until(() => stale.isClosed);
    rig.socket.receive({'type': 'stdin', 'id': 'reused-id', 'seq': 0, 'data': base64Encode([42])});
    await _until(() => rig.socket.messages('ack').isNotEmpty);
    expect(current.channels.single.writes.single, [42]);
    expect(stale.commands, isEmpty);
    current.channels.single.finish(0);
  });

  test('a stalled output acknowledgment closes the channel with a stable failure', () async {
    final rig = _Rig(ackTimeout: const Duration(milliseconds: 1));
    addTearDown(rig.bridge.close);
    await rig.start();
    rig.open('stalled');
    final channel = await rig.channel('stalled');
    channel.out.add(Uint8List.fromList([1]));
    await _until(() => rig.socket.messages('error').isNotEmpty);
    expect(channel.closed, isTrue);
    expect(rig.socket.messages('error').single['code'], 'EXEC_HOST_SSH_CHANNEL_CLOSED');
    expect(rig.socket.messages('exit'), isEmpty);
  });

  test('does not open a socket when SSH hosts are empty; disconnects on last removal and reconnects on add', () async {
    final rig = _Rig();
    addTearDown(rig.bridge.close);
    rig.bridge.updateHosts(const []);
    await Future<void>.delayed(Duration.zero);
    expect(rig.sockets, isEmpty);

    await rig.start(const [_host]);
    expect(rig.sockets, hasLength(1));
    rig.open('active');
    final active = await rig.channel('active');

    rig.bridge.updateHosts(const []);
    await _until(() => rig.transports.single.isClosed && active.closed && rig.socket.closed);
    rig.bridge.kick();
    await Future<void>.delayed(Duration.zero);
    expect(rig.sockets, hasLength(1));

    rig.bridge.updateHosts(const [_host]);
    await rig.readySocket();
    expect(rig.sockets, hasLength(2));
  });

  test('stops retrying on HTTP 404/403 until hosts change or local reconnect, while retrying transient errors', () async {
    for (final error in <Object>[
      const DshHttpException(404, 'not found'),
      const DshHttpException(403, 'forbidden'),
      const WebSocketException('HTTP 404', 404),
      const WebSocketException('HTTP 403', 403),
    ]) {
      var attempts = 0;
      var retryTimers = 0;
      final sockets = <_Socket>[];
      var shouldFail = true;
      Map<String, ExecHostBridgeStatus> status = {};
      await runZoned(
        () async {
          final bridge = ExecHostBridge(
            connect: () async {
              attempts++;
              if (shouldFail) throw error;
              final socket = _Socket();
              sockets.add(socket);
              return socket;
            },
            loadSecrets: (_) async => _secrets,
            transportFactory: (_, _) async => _Transport(),
            onStatus: (value) => status = value,
          );
          addTearDown(bridge.close);
          bridge.updateHosts(const [_host]);
          await _until(() => attempts == 1 && status[_host.id]?.code == 'EXEC_HOST_APP_OFFLINE');
          expect(retryTimers, 0, reason: '$error must not schedule retry timer');

          bridge.kick();
          bridge.foreground(false);
          bridge.foreground(true);
          bridge.updateHosts(const [_host]);
          await Future<void>.delayed(Duration.zero);
          expect(attempts, 1, reason: '$error must stay suppressed until hosts change or reconnect');

          // Host list change re-enables probing.
          bridge.updateHosts(const [_host, _secondHost]);
          await _until(() => attempts == 2);
          expect(retryTimers, 0);

          // Local connection reconnect re-enables probing and connects once engine supports it.
          shouldFail = false;
          bridge.kick(retryUnsupported: true);
          await _until(() => sockets.length == 1);
          expect(attempts, 3);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (duration >= const Duration(seconds: 1) && duration <= const Duration(seconds: 10)) retryTimers++;
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
    }

    // Transient transport failure still schedules backoff retry.
    var transientAttempts = 0;
    final retryDelays = <Duration>[];
    await runZoned(
      () async {
        final bridge = ExecHostBridge(
          connect: () async {
            transientAttempts++;
            throw const DshTransportException('connection refused');
          },
          loadSecrets: (_) async => _secrets,
          transportFactory: (_, _) async => _Transport(),
        );
        addTearDown(bridge.close);
        bridge.updateHosts(const [_host]);
        await _until(() => transientAttempts == 1 && retryDelays.isNotEmpty);
        expect(retryDelays.single, const Duration(seconds: 1));
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (duration >= const Duration(seconds: 1)) {
            retryDelays.add(duration);
            return parent.createTimer(zone, const Duration(hours: 1), () {});
          }
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
  });
}
