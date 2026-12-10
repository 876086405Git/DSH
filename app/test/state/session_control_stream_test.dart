import 'dart:io';

import 'package:dsh_app/state/agents_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/session_control_stream.dart';
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/state/usage_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_client/test/support/fake_dsh.dart';
import '../chat/support/session_sync_host.dart';

Map<String, Object?> _projectionValues(String label, int score) => {
  'goal': {
    'goal': {'objective': label, 'phase': 'active'},
  },
  'plan': {'active': score > 50, 'pending': false},
  'todos': [
    {'content': label, 'status': 'pending'},
  ],
  'tokenUsage': {'outputTokens': score},
  'contextPressure': {'pressureTokens': score, 'contextWindow': 1000},
  'sessionStats': {'turns': score},
  'agentTeam': {'failure': label},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> withFakeHost(Future<void> Function(FakeDsh host, DshClient client, ReplyHold hold) body) =>
      HttpOverrides.runWithHttpOverrides(() async {
        final host = await FakeDsh.start();
        final conn = DshConnection(host.baseUri);
        await conn.login(FakeDsh.token);
        final hold = ReplyHold();
        final client = DshClient.withCarrier(
          HeldReplyCarrier(DshHttpCarrier(conn), hold),
          muxOptions: const MuxOptions(
            readyTimeout: Duration(seconds: 2),
            retryCaps: [Duration(milliseconds: 20)],
          ),
        );
        try {
          await client.mux.ready();
          await body(host, client, hold);
        } finally {
          hold.finish();
          await client.close();
          await host.close();
        }
      }, RealSyncHttp());

  test('usage, panels, and team share 1 session/control stream and 1 in-flight session/projections RPC', () async {
    await withFakeHost((host, client, hold) async {
      final streams = <({FakeMuxSocket socket, String id})>[];
      var seedCalls = 0;

      host.handlers['session/projections'] = (_) {
        seedCalls++;
        return {
          'ok': true,
          'value': {'asOfSeq': 10, 'values': _projectionValues('seed', 10)},
        };
      };
      host.onOpen = (socket, id, endpoint, _) {
        if (endpoint != 'session/control') throw StateError('unexpected stream $endpoint');
        streams.add((socket: socket, id: id));
      };

      hold.arm('session/projections');
      final c = ProviderContainer(
        overrides: [
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, label: 'test', isLocal: false)),
          ),
          hostSessionsProvider.overrideWithValue(const {}),
          agentTeamBundleProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(c.dispose);

      final uSub = c.listen(sessionUsageProvider('S'), (_, _) {});
      final pSub = c.listen(sessionPanelsProvider('S'), (_, _) {});
      final tSub = c.listen(teamProvider('S'), (_, _) {});

      await hold.received!.future;
      await waitSync(() => streams.isNotEmpty, 'shared control stream open');
      // Give any accidental duplicate opens a chance to arrive.
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(streams, hasLength(1), reason: 'all 3 controllers must share 1 session/control stream');
      expect(seedCalls, 1, reason: 'concurrent initial seeds must deduplicate into 1 session/projections RPC');

      hold.finish();
      await waitSync(
        () =>
            c.read(sessionUsageProvider('S')).output == 10 &&
            c.read(sessionPanelsProvider('S')).goal?.objective == 'seed' &&
            c.read(teamProvider('S')).value?.failure == 'seed',
        'all 3 hydrated from shared seed',
      );

      // Push live deltas on the single control stream and verify all 3 update.
      for (final entry in _projectionValues('live', 25).entries) {
        streams.single.socket.item(streams.single.id, {
          'type': 'projection',
          'sessionId': 'S',
          'key': entry.key,
          'value': entry.value,
          'seq': 25,
        });
      }
      await waitSync(
        () =>
            c.read(sessionUsageProvider('S')).output == 25 &&
            c.read(sessionPanelsProvider('S')).goal?.objective == 'live' &&
            c.read(teamProvider('S')).value?.failure == 'live',
        'all 3 updated from shared live delta',
      );

      // Closing all 3 subscriptions disposes the autoDispose hub and cancels the stream.
      uSub.close();
      pSub.close();
      tSub.close();
      await waitSync(
        () => streams.single.socket.received.any(
          (f) => f['type'] == 'cancel' && f['streamId'] == streams.single.id,
        ),
        'shared control stream cancelled on auto-dispose',
      );
    });
  });

  test('late subscriber gets replayed resident baseline + live deltas with 0 extra seed RPCs', () async {
    await withFakeHost((host, client, hold) async {
      final streams = <({FakeMuxSocket socket, String id})>[];
      var seedCalls = 0;

      host.handlers['session/projections'] = (_) {
        seedCalls++;
        return {
          'ok': true,
          'value': {'asOfSeq': 10, 'values': _projectionValues('seed-$seedCalls', 10 + seedCalls)},
        };
      };
      host.onOpen = (socket, id, endpoint, _) {
        if (endpoint != 'session/control') throw StateError('unexpected stream $endpoint');
        streams.add((socket: socket, id: id));
        socket.item(id, {
          'type': 'baseline',
          'value': {
            'projections': {
              'S': {'asOfSeq': 5, 'values': _projectionValues('base', 5)},
            },
          },
        });
      };

      final c = ProviderContainer(
        overrides: [
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, label: 'test', isLocal: false)),
          ),
          hostSessionsProvider.overrideWithValue(const {}),
          agentTeamBundleProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(c.dispose);

      final uSub = c.listen(sessionUsageProvider('S'), (_, _) {});
      addTearDown(uSub.close);
      await waitSync(() => c.read(sessionUsageProvider('S')).output == 11, 'first controller ready');
      expect(streams, hasLength(1));
      expect(seedCalls, 1);

      // Deliver a live delta after the baseline before the second controller attaches.
      for (final entry in _projectionValues('delta', 42).entries) {
        streams.single.socket.item(streams.single.id, {
          'type': 'projection',
          'sessionId': 'S',
          'key': entry.key,
          'value': entry.value,
          'seq': 42,
        });
      }
      await waitSync(() => c.read(sessionUsageProvider('S')).output == 42, 'first saw delta');

      // Attach SessionPanelsController late: it must replay baseline + delta with 0 new RPCs.
      final pSub = c.listen(sessionPanelsProvider('S'), (_, _) {});
      addTearDown(pSub.close);
      await waitSync(
        () => c.read(sessionPanelsProvider('S')).goal?.objective == 'delta',
        'late panels controller replayed baseline + delta',
      );
      expect(streams, hasLength(1));
      expect(seedCalls, 1, reason: 'late subscriber with resident baseline skips extra initial seed');

      // Explicit team refresh still performs a fresh projections RPC.
      final tSub = c.listen(teamProvider('S'), (_, _) {});
      addTearDown(tSub.close);
      await waitSync(() => c.read(teamProvider('S')).value?.failure == 'delta', 'late team replayed');
      final beforeRefresh = seedCalls;
      await c.read(teamProvider('S').notifier).refresh();
      expect(seedCalls, beforeRefresh + 1);
    });
  });

  test('disconnect clears cached baseline and deltas so late subscribers still seed via HTTP', () async {
    await withFakeHost((host, client, hold) async {
      final streams = <({FakeMuxSocket socket, String id})>[];
      var seedCalls = 0;

      host.handlers['session/projections'] = (_) {
        seedCalls++;
        return {
          'ok': true,
          'value': {'asOfSeq': 10 + seedCalls, 'values': _projectionValues('seed-$seedCalls', 10 + seedCalls)},
        };
      };
      host.onOpen = (socket, id, endpoint, _) {
        if (endpoint != 'session/control') throw StateError('unexpected stream $endpoint');
        streams.add((socket: socket, id: id));
        socket.item(id, {
          'type': 'baseline',
          'value': {
            'projections': {
              'S': {'asOfSeq': 5, 'values': _projectionValues('base', 5)},
            },
          },
        });
      };

      final c = ProviderContainer(
        overrides: [
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, label: 'test', isLocal: false)),
          ),
          hostSessionsProvider.overrideWithValue(const {}),
          agentTeamBundleProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(c.dispose);

      final uSub = c.listen(sessionUsageProvider('S'), (_, _) {});
      addTearDown(uSub.close);
      await waitSync(() => c.read(sessionUsageProvider('S')).output == 11, 'first controller ready');
      final hub = c.read(sessionControlHubProvider(client));
      expect(hub.hasResidentBaseline('S'), isTrue);

      // Hold reconnects rejected (503) so the mux stays disconnected after socket loss.
      host
        ..rejectWebSocket = true
        ..rejectedWebSocketStatus = 503;
      await host.sockets.last.ws.close(1001, 'simulated drop');
      await waitSync(() => client.mux.state != DshConnectionState.connected, 'mux disconnected');

      expect(hub.hasResidentBaseline('S'), isFalse, reason: 'disconnect must clear stale resident baseline');
      expect(hub.hasResidentProjection('S', 'goal'), isFalse, reason: 'disconnect must clear stale deltas');

      final beforeLate = seedCalls;
      final pSub = c.listen(sessionPanelsProvider('S'), (_, _) {});
      addTearDown(pSub.close);
      await waitSync(
        () => seedCalls == beforeLate + 1 && c.read(sessionPanelsProvider('S')).goal?.objective == 'seed-2',
        'late subscriber while disconnected still seeds over HTTP instead of reusing dead-generation baseline',
      );
    });
  });

  test('control hub re-subscribes on the next ready generation after a non-disconnect error', () async {
    await withFakeHost((host, client, hold) async {
      final streams = <({FakeMuxSocket socket, String id})>[];

      host.handlers['session/projections'] = (_) => {
        'ok': true,
        'value': {'asOfSeq': 1, 'values': _projectionValues('seed', 1)},
      };
      host.onOpen = (socket, id, endpoint, _) {
        if (endpoint != 'session/control') throw StateError('unexpected stream $endpoint');
        streams.add((socket: socket, id: id));
        final gen = streams.length;
        socket.item(id, {
          'type': 'baseline',
          'value': {
            'projections': {
              'S': {'asOfSeq': gen * 10, 'values': _projectionValues('gen-$gen', gen * 10)},
            },
          },
        });
      };

      final c = ProviderContainer(
        overrides: [
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, label: 'test', isLocal: false)),
          ),
          hostSessionsProvider.overrideWithValue(const {}),
          agentTeamBundleProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(c.dispose);

      final uSub = c.listen(sessionUsageProvider('S'), (_, _) {});
      addTearDown(uSub.close);
      await waitSync(() => c.read(sessionUsageProvider('S')).output == 10, 'gen 1 baseline delivered');
      expect(streams, hasLength(1));

      // Non-disconnect remote error terminates the underlying watchSessionControl() stream.
      streams.single.socket.send({
        'type': 'error',
        'streamId': streams.single.id,
        'error': {'code': 'auth/expired', 'message': 're-login required'},
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Re-login / reconnect establishes a new ready generation: hub must re-subscribe.
      final priorGen = client.mux.lastReadyGenerationNumber;
      client.mux.reconnect();
      await waitSync(
        () =>
            client.mux.lastReadyGenerationNumber > priorGen &&
            streams.length == 2 &&
            c.read(sessionUsageProvider('S')).output == 20,
        'hub recovered control stream on next ready generation',
      );

      // Live deltas on the recovered stream still flow to subscribers.
      streams.last.socket.item(streams.last.id, {
        'type': 'projection',
        'sessionId': 'S',
        'key': 'tokenUsage',
        'value': {'outputTokens': 77},
        'seq': 77,
      });
      await waitSync(() => c.read(sessionUsageProvider('S')).output == 77, 'recovered stream delivers live deltas');
    });
  });

  test('same-generation RPC_TIMEOUT clears stale baseline and auto-retries while connected', () async {
    final prevDelay = SessionControlHub.retryBaseDelay;
    SessionControlHub.retryBaseDelay = const Duration(milliseconds: 20);
    addTearDown(() => SessionControlHub.retryBaseDelay = prevDelay);

    await withFakeHost((host, client, hold) async {
      final streams = <({FakeMuxSocket socket, String id})>[];
      var seedCalls = 0;

      host.handlers['session/projections'] = (_) {
        seedCalls++;
        return {
          'ok': true,
          'value': {'asOfSeq': 10 + seedCalls, 'values': _projectionValues('seed-$seedCalls', 10 + seedCalls)},
        };
      };
      host.onOpen = (socket, id, endpoint, _) {
        if (endpoint != 'session/control') throw StateError('unexpected stream $endpoint');
        streams.add((socket: socket, id: id));
        final openCount = streams.length;
        socket.item(id, {
          'type': 'baseline',
          'value': {
            'projections': {
              'S': {'asOfSeq': openCount * 5, 'values': _projectionValues('open-$openCount', openCount * 5)},
            },
          },
        });
      };

      final c = ProviderContainer(
        overrides: [
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, label: 'test', isLocal: false)),
          ),
          hostSessionsProvider.overrideWithValue(const {}),
          agentTeamBundleProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(c.dispose);

      final uSub = c.listen(sessionUsageProvider('S'), (_, _) {});
      addTearDown(uSub.close);
      await waitSync(() => c.read(sessionUsageProvider('S')).output == 11, 'first open + seed');
      final hub = c.read(sessionControlHubProvider(client));
      expect(hub.hasResidentBaseline('S'), isTrue);
      expect(streams, hasLength(1));

      // Logical stream RPC_TIMEOUT while physical mux stays connected (same generation).
      final genBefore = client.mux.lastReadyGenerationNumber;
      streams.single.socket.send({
        'type': 'error',
        'streamId': streams.single.id,
        'error': {'code': 'RPC_TIMEOUT', 'message': 'stream open timed out'},
      });

      // Stale baseline must be cleared immediately so a late subscriber never skips seed.
      await waitSync(() => !hub.hasResidentBaseline('S'), 'timeout clears stale baseline');
      final beforeLate = seedCalls;
      final pSub = c.listen(sessionPanelsProvider('S'), (_, _) {});
      addTearDown(pSub.close);
      await waitSync(
        () => seedCalls == beforeLate + 1 && c.read(sessionPanelsProvider('S')).goal?.objective == 'seed-2',
        'late panels seeds fresh data after stream timeout',
      );

      // Hub auto-retries within the same generation and resumes live projection delivery.
      await waitSync(() => streams.length == 2, 'hub auto-retried within same mux generation');
      expect(client.mux.lastReadyGenerationNumber, genBefore);
      streams.last.socket.item(streams.last.id, {
        'type': 'projection',
        'sessionId': 'S',
        'key': 'goal',
        'value': {
          'goal': {'objective': 'recovered-live', 'phase': 'active'},
        },
        'seq': 99,
      });
      await waitSync(
        () => c.read(sessionPanelsProvider('S')).goal?.objective == 'recovered-live',
        'recovered stream resumes live updates',
      );
    });
  });
}
