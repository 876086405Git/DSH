import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/features_state.dart' show skillsProvider;
import 'package:dsh_app/state/header_schedule_state.dart' show sessionSchedulesProvider;
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/notify_state.dart' show appForegroundProvider;
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/slash_palette.dart';
import 'package:dsh_app/ui/chat/widgets/command_row.dart';
import 'package:dsh_remote/dsh_remote.dart' hide MemorySecretStore, SecretStore;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/support/fake_plugin_host.dart' show FakeMuxLink;
import 'support/composer_fakes.dart';
import 'support/harness.dart';

const _submit = 'harness.remote.compaction.submit';
const _status = 'harness.remote.compaction.status';
const _cancel = 'harness.remote.compaction.cancel';
const _timeout = RemoteRpcException('RPC_TIMEOUT', 'response lost', isLocal: true, retryable: true);

class _Channel extends Fake implements SecureChannel {
  _Channel(String host)
    : info = RemoteConnectionInfo(connectionId: 'noise', localDeviceId: 'phone', remoteDeviceId: host);

  @override
  final RemoteConnectionInfo info;
}

class _Rpc extends Fake implements RemoteRpcClient {
  _Rpc({String host = 'host'}) : channel = _Channel(host);

  @override
  final _Channel channel;
  @override
  bool get isClosed => false;

  final calls = <(String, Map<String, Object?>)>[];
  List<String> get methods => [for (final call in calls) call.$1];
  FutureOr<Object?> Function(String method)? reply;

  @override
  Future<Object?> call(String method, Object? params, {Duration? timeout}) async {
    calls.add((method, params! as Map<String, Object?>));
    if (reply != null) return reply!(method);
    return method == _submit ? _accepted : _result('succeeded');
  }
}

const _accepted = {'operationId': 'op', 'state': 'accepted'};
Map<String, Object?> _result(String state, [String? text]) => {
  'sessionId': 'S',
  'operationId': 'op',
  'state': state,
  'message': ?text,
};

class _Tunnel extends RemoteTunnelCarrier {
  _Tunnel(_Rpc rpc)
    : super(hostId: rpc.channel.info.remoteDeviceId, open: (_) => throw StateError('unexpected open')) {
    replace(rpc);
  }

  final legacy = FakeRpcCarrier({
    'commands/execute': (_) => {
      'commandId': 'native',
      'result': {'kind': 'success'},
    },
  });
  final _sessions = StreamController<RemoteHostSession>.broadcast();

  @override
  late RemoteHostSession session;
  @override
  Stream<RemoteHostSession> get sessions => _sessions.stream;

  void replace(_Rpc rpc, {bool enabled = true}) {
    session = RemoteHostSession(
      rpc: rpc,
      capabilities: enabled ? const ['remote.compaction.async.v1'] : const [],
    );
    _sessions.add(session);
  }

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) =>
      legacy.call(endpoint, args, timeout: timeout);

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => FakeMuxLink();

  @override
  Future<void> close() => _sessions.close();
}

class _Client extends DshClient {
  _Client(_Tunnel carrier) : super.withCarrier(carrier);

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) => Stream.multi((out) {
    out.add(SessionSnapshotEvent.fromJson(sessionId, {'cursor': 0, 'records': []}));
  });
}

class _NoPanels extends SessionPanelsController {
  _NoPanels(super.sessionId);
  @override
  SessionPanels build() => SessionPanels.empty;
}

class _Chat {
  _Chat(_Rpc rpc, MemorySecretStore store, {this.id = 'S'}) : wire = _Tunnel(rpc) {
    final connection = HostConnection(client: client, isLocal: false, kind: HostKind.relay, hostId: wire.hostId);
    scope = ProviderContainer(
      overrides: [
        for (final o in ChatHarness(session: id).overrides)
          if (o.origin != activeConnectionProvider && o.origin != chatProvider) o,
        activeConnectionProvider.overrideWithValue(AsyncData(connection)),
        secretStoreProvider.overrideWithValue(store),
        skillsProvider.overrideWith((ref, sessionId) async => const []),
        sessionSchedulesProvider.overrideWith((ref, sessionId) async => const []),
        sessionPanelsProvider.overrideWith2(_NoPanels.new),
      ],
    );
    scope.listen(chatProvider(id), (_, _) {});
  }

  final String id;
  final _Tunnel wire;
  late final client = _Client(wire);
  late final ProviderContainer scope;
  ChatController get chat => scope.read(chatProvider(id).notifier);
  CommandNotice get notice => scope.read(chatProvider(id)).commands.single;
  void close() {
    scope.dispose();
    unawaited(client.close());
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('palette → tracked /compact → cancel, then wait for Host confirmation', (tester) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final store = MemorySecretStore();
    final rpc = _Rpc();
    final run = _Chat(rpc, store);
    final writes = <Map>[];
    var cancelling = false;
    rpc.reply = (method) {
      writes.add(jsonDecode(store.values.values.single) as Map);
      if (method == _submit) return _accepted;
      if (method == _cancel) {
        cancelling = true;
        return _result('cancelling');
      }
      return _result(cancelling ? 'cancelled' : 'running');
    };
    await tester.pumpWidget(UncontrolledProviderScope(container: run.scope, child: testApp(const ChatScreen())));
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), '/comp');
    await pumpFrames(tester, 3);
    await tester.tap(find.descendant(of: find.byType(SlashPalette), matching: find.textContaining('/compact')).first);
    await pumpFrames(tester, 3);
    expect(rpc.methods, [_submit, _status]);
    expect(writes.first['state'], 'accepted');
    expect(writes.first['operationId'], isNull);
    expect(rpc.calls.first.$2, {'sessionId': 'S', 'requestId': writes.first['requestId']});
    expect(writes.last['operationId'], 'op');
    expect(run.wire.legacy.argsOf('commands/execute'), isEmpty);
    expect(run.notice.done, isFalse);
    await tester.tap(find.descendant(of: find.byType(CommandRow), matching: find.text(appL10n.commonCancel)));
    await pumpFrames(tester, 2);
    expect(rpc.methods, [_submit, _status, _cancel]);
    expect(run.notice.text, appL10n.chatCommandCompactionCancelling);
    expect((jsonDecode(store.values.values.single) as Map)['state'], 'cancelling');
    expect(run.notice.done, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(rpc.methods, [_submit, _status, _cancel, _status]);
    for (final call in rpc.calls.skip(1)) {
      expect(call.$2, {'sessionId': 'S', 'operationId': 'op'});
    }
    expect(run.notice.text, appL10n.chatCommandCompactionCancelled);
    expect(store.values, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 600));
    run.close();
  });

  testWidgets('retryable submission loss retries the original id, not a new command', (tester) async {
    final store = MemorySecretStore();
    final rpc = _Rpc();
    rpc.reply = (method) {
      if (rpc.calls.length == 1) throw _timeout;
      return method == _submit ? _accepted : _result('succeeded');
    };
    final run = _Chat(rpc, store);
    await run.chat.runCommand('/compact');
    expect(rpc.methods, [_submit]);
    await tester.pump(const Duration(milliseconds: 500));
    expect(rpc.methods, [_submit, _submit, _status]);
    expect(rpc.calls[1].$2, rpc.calls.first.$2);
    expect(run.notice.success, isTrue);
    expect(store.values, isEmpty);
    run.close();
  });

  testWidgets('lost submit can only resume the saved id, including exactly 120s', (tester) async {
    final store = MemorySecretStore();
    final first = _Rpc()..reply = (_) => throw _timeout;
    final next = _Rpc();
    var now = DateTime.utc(2026);
    await withClock(Clock(() => now), () async {
      final a = _Chat(first, store);
      await a.chat.runCommand('/compact');
      expect(first.methods, [_submit]);
      expect(a.notice.text, appL10n.chatCommandCompactionUnconfirmed);
      a.close();
      now = now.add(const Duration(seconds: 120));
      final b = _Chat(next, store);
      await tester.pump();
      expect(next.methods, [_submit, _status]);
      expect(next.calls.first.$2, first.calls.single.$2);
      expect(b.notice.success, isTrue);
      expect(b.notice.text, appL10n.commonCompleted);
      expect(store.values, isEmpty);
      b.close();
    });
  });

  for (final state in ['accepted', 'running']) {
    testWidgets('no operation id: stale or non-accepted $state cannot replay', (tester) async {
      final store = MemorySecretStore();
      final a = _Chat(_Rpc()..reply = (_) => throw _timeout, store);
      await a.chat.runCommand('/compact');
      a.close();
      final key = store.values.keys.single;
      final data = jsonDecode(store.values[key]!) as Map;
      data['state'] = state;
      if (state == 'accepted') data['updatedAt'] = clock.now().millisecondsSinceEpoch - 120001;
      store.values[key] = jsonEncode(data);
      final rpc = _Rpc();
      final b = _Chat(rpc, store);
      expect(await b.chat.runCommand('/compact'), isFalse);
      expect(rpc.methods, isEmpty);
      expect(b.wire.legacy.argsOf('commands/execute'), isEmpty);
      expect(b.notice.text, appL10n.chatCommandCompactionPrevious);
      expect((b.notice as CompactNotice).neutral, isTrue);
      b.close();
    });
  }

  testWidgets('failed observation survives restart, scopes and reconnect, without another submit', (tester) async {
    final store = MemorySecretStore();
    final first = _Rpc()..reply = (method) => method == _submit ? _accepted : (throw _timeout);
    final a = _Chat(first, store);
    await a.chat.runCommand('/compact');
    expect(first.methods, [_submit, _status]);
    expect(a.notice.text, appL10n.chatCommandCompactionUnconfirmed);
    expect((a.notice as CompactNotice).neutral, isTrue);
    a.close();
    final otherHost = _Rpc(host: 'other');
    final otherChat = _Rpc();
    final unrelated = _Chat(otherHost, store);
    final unrelatedChat = _Chat(otherChat, store, id: 'different');
    await tester.pump();
    expect(otherHost.methods, isEmpty);
    expect(otherChat.methods, isEmpty);
    unrelated.close();
    unrelatedChat.close();
    final held = Completer<Object?>();
    final slow = _Rpc()..reply = (_) => held.future;
    final b = _Chat(slow, store);
    await tester.pump();
    expect(slow.methods, [_status]);
    final next = _Rpc()..reply = (_) => _result('failed', 'Compaction finished, but the session could not be saved.');
    b.wire.replace(next);
    await tester.pump();
    held.complete(_result('succeeded'));
    await tester.pump();
    expect(next.methods, [_status]);
    expect(b.notice.success, isFalse);
    expect((b.notice as CompactNotice).neutral, isFalse);
    expect(b.notice.text, 'Compaction finished, but the session could not be saved.');
    expect(store.values, isEmpty);
    b.close();
  });

  testWidgets('late status cannot overwrite cancellation, reconnect queries the same operation', (tester) async {
    final store = MemorySecretStore();
    final slow = Completer<Object?>();
    final rpc = _Rpc()
      ..reply = (method) => switch (method) {
        _submit => _accepted,
        _cancel => _result('cancelling'),
        _ => slow.future,
      };
    final run = _Chat(rpc, store);
    final command = run.chat.runCommand('/compact');
    await tester.pump();
    expect(rpc.methods, [_submit, _status]);
    (run.notice as CompactNotice).action!.invoke();
    await tester.pump();
    slow.complete(_result('succeeded'));
    await command;
    expect(run.notice.text, appL10n.chatCommandCompactionCancelling);
    expect((jsonDecode(store.values.values.single) as Map)['state'], 'cancelling');
    expect(rpc.methods, [_submit, _status, _cancel]);
    final next = _Rpc()..reply = (_) => _result('unconfirmed');
    run.wire.replace(next);
    await tester.pump();
    expect(next.methods, [_status]);
    expect(next.calls.single.$2, {'sessionId': 'S', 'operationId': 'op'});
    expect(run.notice.text, appL10n.chatCommandCompactionPrevious);
    expect((run.notice as CompactNotice).neutral, isTrue);
    expect(store.values, isEmpty);
    run.close();
  });

  testWidgets('duplicate taps join one submission, polling pauses in background', (tester) async {
    final submit = Completer<Object?>();
    final rpc = _Rpc()..reply = (method) => method == _submit ? submit.future : _result('running');
    final run = _Chat(rpc, MemorySecretStore());
    final first = run.chat.runCommand('/compact');
    final second = run.chat.runCommand(' /compact  ');
    await tester.pump();
    expect(rpc.methods, [_submit]);
    submit.complete(_accepted);
    await Future.wait([first, second]);
    run.scope.read(appForegroundProvider.notifier).set(false);
    await tester.pump(const Duration(seconds: 9));
    expect(rpc.methods, [_submit, _status]);
    run.scope.read(appForegroundProvider.notifier).set(true);
    await tester.pump();
    expect(rpc.methods, [_submit, _status, _status]);
    run.close();
  });

  testWidgets('arguments and old Host still execute native commands on the current session', (tester) async {
    final rpc = _Rpc();
    final run = _Chat(rpc, MemorySecretStore());
    await run.chat.runCommand('/compact now');
    run.wire.replace(rpc, enabled: false);
    await run.chat.runCommand('/compact');
    expect(run.wire.legacy.argsOf('commands/execute').map((a) => a['line']), ['/compact now', '/compact']);
    expect(rpc.methods, isEmpty);
    expect(run.notice.id, 'native');
    run.close();
  });
}
