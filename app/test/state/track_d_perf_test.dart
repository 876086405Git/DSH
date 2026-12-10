import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/state/artifacts.dart' show FilesChannel;
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/image_snapshots.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_app/state/read_list_cache.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../workspace/support.dart';

class _HangingPerformanceChannel extends PerformanceChannel {
  final completer = Completer<PerformanceSnapshot>();
  int snapshotCalls = 0;

  @override
  Future<PerformanceSnapshot> snapshot() {
    snapshotCalls++;
    return completer.future;
  }

  @override
  Stream<PerformanceSnapshot> get changes => const Stream.empty();
}

class _ThrowingVault implements ProviderKeyVault {
  @override
  Future<Map<String, String>> readAll() => Future<Map<String, String>>.error(StateError('keystore corrupt'));

  @override
  Future<void> write(String id, String key) async {}

  @override
  Future<void> delete(String id) async {}
}

class _MemoryVault implements ProviderKeyVault {
  _MemoryVault(this.keys);
  final Map<String, String> keys;

  @override
  Future<Map<String, String>> readAll() async => Map.of(keys);

  @override
  Future<void> write(String id, String key) async => keys[id] = key;

  @override
  Future<void> delete(String id) async => keys.remove(id);
}

class _CountingWorkspaceHost extends FakeWorkspaceHost {
  int followOpens = 0;

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    final inner = await super.openLink(options);
    return _CountingMuxLink(inner, onFollowOpen: () => followOpens++);
  }
}

class _CountingMuxLink implements DshMuxLink {
  _CountingMuxLink(this._inner, {required this.onFollowOpen});
  final DshMuxLink _inner;
  final VoidCallback onFollowOpen;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) =>
      _inner.start(onFrame: onFrame, onLost: onLost);

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint == 'workspace/follow') onFollowOpen();
    _inner.open(streamId, endpoint, payload);
  }

  @override
  void sendItem(String streamId, Object? value) => _inner.sendItem(streamId, value);

  @override
  void endUplink(String streamId) => _inner.endUplink(streamId);

  @override
  void cancel(String streamId) => _inner.cancel(streamId);

  @override
  Future<void> close(int code, String reason) => _inner.close(code, reason);
}

class _ThumbnailCarrier extends DshCarrier {
  int statCalls = 0;
  String version = 'v1';
  static const _png = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x00];

  @override
  String get kind => 'memory';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    if (endpoint == 'workspaceFiles/stat') {
      statCalls++;
      return RpcOk({'absolutePath': args['path'], 'version': version, 'bytes': _png.length});
    }
    if (endpoint == 'workspaceFiles/readBytes') {
      return RpcOk({
        'absolutePath': '/ws/pic.png',
        'version': version,
        'bytes': 12,
        'offset': 0,
        'data': _png,
        'eof': true,
      });
    }
    return const RpcError(DshRemoteException('gateway/not-found', 'missing'));
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw UnsupportedError('unused');

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsController cold-start parallelization & resilience', () {
    test('awaits performanceReady concurrently alongside prefs and keystore even when auto_start_local is explicit', () async {
      SharedPreferences.setMockInitialValues({'auto_start_local': false});
      final perf = _HangingPerformanceChannel();
      final vault = _MemoryVault({'custom-a': 'sk-a'});
      final c = ProviderContainer(
        overrides: [
          performanceChannelProvider.overrideWithValue(perf),
          providerKeyVaultProvider.overrideWithValue(vault),
        ],
      );
      addTearDown(() {
        if (!perf.completer.isCompleted) perf.completer.complete(const PerformanceSnapshot(loaded: true));
        c.dispose();
      });

      final loaded = Completer<AppSettings>();
      final sub = c.listen(settingsProvider, (_, next) {
        if (next.loaded && !loaded.isCompleted) loaded.complete(next);
      }, fireImmediately: true);
      addTearDown(sub.close);

      // Performance facts are requested immediately in parallel and awaited before settings.loaded flips true.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(perf.snapshotCalls, 1);
      expect(c.read(settingsProvider).loaded, isFalse);

      perf.completer.complete(const PerformanceSnapshot(loaded: true, device: {'tier': 'low'}));
      final settings = await loaded.future.timeout(const Duration(seconds: 2));
      expect(settings.loaded, isTrue);
      expect(settings.autoStartLocal, isFalse);
      expect(settings.autoStartLocalExplicit, isTrue);
      expect(settings.customProviderIds, {'custom-a'});
      expect(c.read(performanceDefaultsProvider).lightweight, isTrue);
    });

    test('completes loaded=true even when providerKeyVaultProvider throws', () async {
      SharedPreferences.setMockInitialValues({'auto_start_local': true});
      final c = ProviderContainer(overrides: [providerKeyVaultProvider.overrideWithValue(_ThrowingVault())]);
      addTearDown(c.dispose);

      final loaded = Completer<AppSettings>();
      final sub = c.listen(settingsProvider, (_, next) {
        if (next.loaded && !loaded.isCompleted) loaded.complete(next);
      }, fireImmediately: true);
      addTearDown(sub.close);

      final settings = await loaded.future.timeout(const Duration(seconds: 2));
      expect(settings.loaded, isTrue);
      expect(settings.customProviderIds, isEmpty);
    });
  });

  test('SessionsController reuses workspacesProvider archived IDs with 1 workspace/follow stream', () async {
    SharedPreferences.setMockInitialValues({});
    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final host = _CountingWorkspaceHost()
      ..seedSession('s1', 'One', DateTime.utc(2026, 1, 1))
      ..seedSession('s2', 'Two', DateTime.utc(2026, 1, 2))
      ..archived = ['s1'];

    final c = ProviderContainer(overrides: workspaceOverrides(host, current: null));
    final sSub = c.listen(sessionsProvider, (_, _) {});
    final wSub = c.listen(workspacesProvider, (_, _) {});
    final client = c.read(activeConnectionProvider).value!.client;
    addTearDown(() async {
      sSub.close();
      wSub.close();
      c.dispose();
      await client.close();
    });

    await c.read(sessionsProvider.future);
    final ready = Completer<void>();
    final waitW = c.listen(workspacesProvider, (_, next) {
      if (next.ready && !ready.isCompleted) ready.complete();
    }, fireImmediately: true);
    await ready.future;
    waitW.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(host.followOpens, 1, reason: 'sessionsProvider must not open a 2nd workspace/follow mux stream');
    expect(c.read(sessionsProvider).value!.map((s) => s.sessionId), ['s2']);

    // Live archive update via workspace/follow propagates into sessionsProvider.
    host.push({
      'type': 'archived',
      'archivedSessionIds': ['s1', 's2'],
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.read(sessionsProvider).value, isEmpty);
  });

  test('ArtifactFiles.thumbnail forwards prefetched stat so _materializeCurrent does not double-stat', () async {
    final cache = await Directory.systemTemp.createTemp('artifact-thumb-stat-');
    final carrier = _ThumbnailCarrier();
    final client = DshClient.withCarrier(carrier);
    final files = ArtifactFiles(
      connection: HostConnection(client: client, label: 'remote', isLocal: false),
      channel: const FilesChannel(),
      cacheRoot: () async => cache,
    );
    addTearDown(() async {
      await client.close();
      await cache.delete(recursive: true);
    });

    // Cache miss: 1 stat in thumbnail() + 0 in _materializeCurrent() + 1 inside DshClient.readFile() = 2 (down from 3).
    final first = await files.thumbnail('sess-1', '/ws/pic.png');
    expect(first, isA<FileImage>());
    expect(carrier.statCalls, 2);

    // Cache hit: 1 stat in thumbnail() + 0 in _materializeCurrent() = +1 (down from +2).
    final second = await files.thumbnail('sess-1', '/ws/pic.png');
    expect(second, isA<FileImage>());
    expect(carrier.statCalls, 3);
    expect(second, equals(first), reason: 'same file version must keep the same image cache key');

    // Overwriting the same workspace path with a new host version must produce a distinct
    // ImageProvider and ResizeImage cache key so ShareCard never exports stale pixels.
    carrier.version = 'v2';
    final updated = await files.thumbnail('sess-1', '/ws/pic.png');
    expect(updated, isA<FileImage>());
    expect(updated, isNot(equals(first)));
    final keyV1 = await ResizeImage(first!, width: 320).obtainKey(ImageConfiguration.empty);
    final keyV2 = await ResizeImage(updated!, width: 320).obtainKey(ImageConfiguration.empty);
    expect(keyV2, isNot(equals(keyV1)));
  });

  test('ReadListCache byte budget counts lone UTF-16 surrogates as 6-byte \\uXXXX escapes', () {
    final title = 'a\uD800b\uDC00c';
    final row = SessionSummary(
      sessionId: 's-surr',
      updatedAt: DateTime.utc(2026, 1, 1),
      running: false,
      blank: false,
      agentAvailable: true,
      projections: SessionProjections(1, {'title': title}),
    );
    final data = CachedSessions(
      workspaceVersion: null,
      scoped: false,
      workspaceLabel: null,
      sessions: [row],
      bots: const [],
    );
    final exactBytes = utf8.encode(jsonEncode(data.toJson())).length;
    const identity = ReadListIdentity('surrogate-host');
    final key = readListKey(identity, ReadListKind.sessions);
    final source = Object();
    final client = Object();

    final cache = ReadListCache(maxBytes: exactBytes, maxEntryBytes: exactBytes);
    addTearDown(cache.close);
    cache.stamp(source, identity, client);
    expect(cache.put(key, source, () => data), isTrue);
    expect(
      cache.encodedBytes,
      exactBytes,
      reason: 'lone surrogates expand to 6-byte \\uXXXX escapes in jsonEncode and must match utf8.encode(jsonEncode)',
    );
  });

  test('ImageSnapshots debounces touch writes and caches blob sizes for LRU eviction', () async {
    final root = await Directory.systemTemp.createTemp('image-snap-debounce-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final snapshots = ImageSnapshots(
      root: () async => root,
      maxBytes: 12,
      touchWriteDelay: const Duration(milliseconds: 120),
    );
    addTearDown(snapshots.dispose);

    final aBytes = Uint8List.fromList(List<int>.filled(6, 1));
    final bBytes = Uint8List.fromList(List<int>.filled(6, 2));
    final cBytes = Uint8List.fromList(List<int>.filled(6, 3));

    await snapshots.get(host: 'h', sessionId: 's', turn: 1, path: '/a.png', load: () async => aBytes);
    await snapshots.get(host: 'h', sessionId: 's', turn: 2, path: '/b.png', load: () async => bBytes);

    final indexFile = File('${root.path}/image-snapshots/index.json');
    final beforeHitMtime = (await indexFile.stat()).modified;
    final beforeHitText = await indexFile.readAsString();

    // Cache hit on /a.png promotes it in memory but defers the advisory index.json write.
    await Future<void>.delayed(const Duration(milliseconds: 25));
    await snapshots.get(
      host: 'h',
      sessionId: 's',
      turn: 1,
      path: '/a.png',
      load: () async => throw StateError('cache hit should not re-read'),
    );
    expect(await indexFile.readAsString(), beforeHitText, reason: 'touch write must be debounced, not immediate');
    expect((await indexFile.stat()).modified, beforeHitMtime);

    // Explicit flush persists the promoted clock immediately.
    await snapshots.flushTouches();
    expect(await indexFile.readAsString(), isNot(beforeHitText));

    // Inserting /c.png (6 bytes) exceeds maxBytes=12; /b.png (LRU) is evicted using cached sizes while /a.png stays.
    await snapshots.get(host: 'h', sessionId: 's', turn: 3, path: '/c.png', load: () async => cBytes);
    expect(
      await snapshots.get(
        host: 'h',
        sessionId: 's',
        turn: 1,
        path: '/a.png',
        load: () async => throw StateError('/a.png was recently touched and must remain'),
      ),
      isNotNull,
    );
    await expectLater(
      snapshots.get(host: 'h', sessionId: 's', turn: 2, path: '/b.png', load: () async => bBytes),
      throwsA(isA<ImageSnapshotMissing>()),
    );
  });
}
