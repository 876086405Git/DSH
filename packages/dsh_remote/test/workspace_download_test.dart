import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/util/bytes.dart' show constantTimeEquals;
import 'package:test/test.dart';

import 'support/fake_remote.dart';

const _transfer = '018f4321-1234-7123-8123-123456789abc';
const _negotiate = 'remote.secure.negotiate';
const _secure = 'remote.secure.16m.v1';
const _read = 'workspace.read.binary.v1';
const _download = 'workspace.download.binary.v1';
const _large = 'workspace.download.chunk.1m.v1';
const _mib = 1024 * 1024;
const _file = {'workspaceFileScopeId': 's', 'path': 'report.bin'};
const _stat = {'absolutePath': '/folder/report.bin', 'version': 'v1'};

void main() {
  late FakeRemoteServer server;
  late FakeRemoteHost host;
  late RemoteAccount account;
  late RemoteHost target;

  setUp(() async {
    server = await FakeRemoteServer.start();
    host = await FakeRemoteHost.start(server);
    account = RemoteAccount(secrets: MemorySecretStore(), serverUrl: server.url);
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    target = (await account.listHosts()).single;
  });

  tearDown(() async {
    await account.close();
    await host.close();
    await server.close();
    expect(server.protocolErrors, isEmpty);
  });

  Future<DshClient> connect() => account.connectHost(
    target,
    muxOptions: const MuxOptions(readyTimeout: Duration(seconds: 5), retryCaps: [Duration(milliseconds: 30)]),
  );

  void stat(int size) {
    host.handlers['workspaceFiles/stat'] = (_) => {
      'ok': true,
      'value': {..._stat, 'bytes': size},
    };
  }

  test('describe then negotiate before streams; replacement sessions must negotiate again', () async {
    host.capabilities.add(_secure);
    final proposals = <Map<String, Object?>>[];
    host.binaryRpc = (method, params) {
      proposals.add(params);
      return params;
    };
    final client = await connect();
    int limit() => client.remoteCarrier!.session!.rpc.channel.maxMessageBytes;
    expect(host.rpcMethods.take(3), ['harness.transport.describe', _negotiate, 'harness.remote.stream.open']);
    expect(proposals.single, {'maxMessageBytes': 16 * _mib});
    expect(limit(), 16 * _mib);
    final large = 'x' * maxSecureMessageBytes;
    host.handlers['workspaceFiles/list'] = (_) => {'ok': true, 'value': large};
    expect(await client.rpc.call('workspaceFiles/list'), large);
    expect(host.rpcMethods, isNot(contains('harness.remote.transfer.open')));

    Future<void> reconnect(int generation) async {
      final recovered = client.mux.generations.firstWhere((g) => g.number > generation);
      host.dropClients();
      await recovered.timeout(const Duration(seconds: 5));
    }

    await reconnect(1);
    expect(limit(), 16 * _mib);
    expect(proposals, hasLength(2));
    host.capabilities.remove(_secure);
    await reconnect(2);
    expect(limit(), 4 * _mib);
    expect(proposals, hasLength(2));
  });

  test('unsupported negotiation stays at 4 MiB despite the advertised capability', () async {
    host.capabilities.add(_secure);
    final client = await connect();
    expect(host.rpcMethods, contains(_negotiate));
    expect(client.remoteCarrier!.session!.rpc.channel.maxMessageBytes, 4 * _mib);
  });

  test('a wrong negotiated limit fails the connection before opening streams', () async {
    host.capabilities.add(_secure);
    host.binaryRpc = (_, _) => {'maxMessageBytes': 16 * _mib - 1};
    await expectLater(
      connect(),
      throwsA(isA<RemoteConnectException>().having((e) => e.code, 'code', 'INVALID_MESSAGE')),
    );
    expect(host.openedStreamParams, isEmpty);
  });

  test('no binary capability: fall back to the original byte windows even with a chunk-size hint', () async {
    host.capabilities.add(_large);
    stat(3);
    host.handlers['workspaceFiles/readBytes'] = (_) => {
      'ok': true,
      'value': {..._stat, 'data': base64Encode([9, 255, 7]), 'eof': true},
    };
    final client = await connect();
    expect(await client.readFileBytes('s', 'report.bin'), [9, 255, 7]);
    expect(host.calls.last.$2['options'], {
      'range': {'offset': 0, 'length': fileWindowBytes},
    });
    expect(host.rpcMethods, isNot(contains(_negotiate)));
    expect(host.rpcMethods.where((m) => m.startsWith('workspace.')), isEmpty);
  });

  test('preview-only Relay declines a 25 MiB file before opening a handle', () async {
    host.capabilities.add(_read);
    stat(25 * _mib);
    final client = await connect();
    final info = await client.statFile('s', 'report.bin');
    final count = await client.remoteCarrier!.downloadWorkspaceFile(
      's',
      'report.bin',
      info,
      onChunk: (_) => fail('the original byte windows must handle this file'),
    );
    expect(count, isNull);
    expect(host.rpcMethods, isNot(contains('workspace.read.binary.open')));
  });

  test('whole reads restore metadata and raw bytes; explicit ranges keep the Gateway path', () async {
    host.capabilities.add(_read);
    stat(3);
    final opens = <Map<String, Object?>>[];
    host.binaryRpc = (method, params) {
      if (method == 'workspace.read.binary.open') {
        opens.add(params);
        return {
          'kind': 'chunked',
          'transferId': _transfer,
          'totalBytes': 3,
          'totalChunks': 1,
          'metadata': _stat,
        };
      }
      return {
        'kind': 'workspace.binary.chunk',
        ...params,
        'data': Uint8List.fromList([1, 255, 0]),
      };
    };
    host.handlers['workspaceFiles/readBytes'] = (_) => {
      'ok': true,
      'value': {'data': '/w==', 'offset': 1},
    };
    final client = await connect();
    expect(await client.readFileBytes('s', 'report.bin'), [1, 255, 0]);
    final value = await client.rpc.call('workspaceFiles/readBytes', _file);
    expect(value, {..._stat, 'data': [1, 255, 0]});
    final window = await client.readWorkspaceWindow('s', 'report.bin', offset: 1, length: 1);
    expect(window.data, [255]);
    await client.rpc.call('workspaceFiles/readBytes', {..._file, 'offset': 1, 'length': 1});
    expect(opens, hasLength(2));
    expect(opens.first, {'payload': {'args': _file}});
    expect(host.rpcMethods.where((m) => m == 'harness.remote.transfer.close'), hasLength(2));
    expect(host.calls.where((c) => c.$1 == 'workspaceFiles/readBytes'), hasLength(2));
  });

  for (final large in [false, true]) {
    test('encrypted multi-chunk download honors 1 MiB hint=$large and waits for each consumer', () async {
      host.capabilities.addAll([_download, if (large) _large, if (large) _read]);
      final step = large ? _mib : 512 * 1024;
      final source = Uint8List(step * 2 + 37);
      for (var i = 0; i < source.length; i++) {
        source[i] = (i * 7 + i ~/ step) & 255;
      }
      stat(source.length);
      final requests = <Map<String, Object?>>[];
      host.binaryRpc = (method, params) {
        requests.add(params);
        if (method == 'workspace.download.open') {
          return {'transferId': _transfer, 'totalBytes': source.length, if (large) 'chunkBytes': _mib};
        }
        if (method == 'workspace.download.close') return {'closed': true};
        final start = (params['index']! as int) * step;
        return {
          'kind': 'workspace.binary.chunk',
          ...params,
          'data': Uint8List.sublistView(source, start, (start + step).clamp(0, source.length)),
        };
      };
      final client = await connect();
      final progress = <int>[];
      final firstChunk = Completer<void>();
      final consume = Completer<void>();
      final dir = await Directory.systemTemp.createTemp('dsh-workspace-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/report.bin');
      final sink = await file.open(mode: FileMode.write);
      final read = client.readFile(
        's',
        'report.bin',
        onChunk: (data) async {
          if (!firstChunk.isCompleted) {
            firstChunk.complete();
            await consume.future;
          }
          await sink.writeFrom(data);
        },
        onProgress: (count, total) {
          expect(total, source.length);
          progress.add(count);
        },
      );
      try {
        await firstChunk.future.timeout(const Duration(seconds: 5));
        expect(requests, hasLength(2));
        expect(progress, [0]);
        consume.complete();
        expect(await read, source.length);
      } finally {
        if (!consume.isCompleted) consume.complete();
        await sink.close();
      }
      expect(constantTimeEquals(await file.readAsBytes(), source), isTrue);
      expect(progress, [0, step, step * 2, source.length]);
      expect(requests, [
        {'sessionId': 's', 'path': 'report.bin', if (large) 'chunkBytes': _mib},
        for (var i = 0; i < 3; i++) {'transferId': _transfer, 'index': i},
        {'transferId': _transfer},
      ]);
      expect(host.rpcMethods, contains('workspace.download.close'));
      expect(host.calls.map((c) => c.$1), ['workspaceFiles/stat', 'workspaceFiles/stat']);
    });
  }

  test('unconfirmed chunk size and corrupt chunks close on the original path without a second read', () async {
    host.capabilities.addAll([_download, _large, _read]);
    stat(3);
    final client = await connect();
    for (final fault in ['hint', 'index', 'data']) {
      host.binaryRpc = (method, params) {
        if (method == 'workspace.download.open') {
          return {'transferId': _transfer, 'totalBytes': 3, if (fault != 'hint') 'chunkBytes': _mib};
        }
        if (method == 'workspace.download.close') return {'closed': true};
        return {
          'kind': 'workspace.binary.chunk',
          'transferId': _transfer,
          'index': fault == 'index' ? 1 : 0,
          'data': fault == 'data' ? 'AAAA' : Uint8List(3),
        };
      };
      await expectLater(
        client.readFile('s', 'report.bin', onChunk: (_) => fail('invalid chunk reached the consumer')),
        throwsA(isA<DshProtocolException>()),
      );
      expect(host.rpcMethods.last, 'workspace.download.close');
    }
    expect(host.rpcMethods.where((m) => m == 'workspace.download.open'), hasLength(3));
    expect(host.rpcMethods, isNot(contains('workspace.read.binary.open')));
    expect(host.calls.every((c) => c.$1 == 'workspaceFiles/stat'), isTrue);
  });

  test('empty downloads close; member Relay can stream 100 MiB without a 32 MiB preview cap', () async {
    host.capabilities.addAll([_download, 'workspace.upload.relay.100m.v1']);
    var size = 0;
    stat(size);
    host.binaryRpc = (method, params) => switch (method) {
      'workspace.download.open' => {'transferId': _transfer, 'totalBytes': size},
      'workspace.download.chunk' => {
        'kind': 'workspace.binary.chunk',
        ...params,
        'data': Uint8List(remoteTransferChunkBytes),
      },
      _ => {'closed': true},
    };
    final client = await connect();
    expect(await client.readFileBytes('s', 'report.bin'), isEmpty);
    expect(host.rpcMethods, isNot(contains('workspace.download.chunk')));
    size = 100 * _mib;
    stat(size);
    final error = StateError('sink closed');
    await expectLater(
      client.readFile('s', 'report.bin', onChunk: (_) => throw error),
      throwsA(same(error)),
    );
    stat(size + 1);
    await expectLater(
      client.readFileBytes('s', 'report.bin'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'workspace-file/too-large')),
    );
    expect(host.rpcMethods.where((m) => m.startsWith('workspace.')), [
      'workspace.download.open',
      'workspace.download.close',
      'workspace.download.open',
      'workspace.download.chunk',
      'workspace.download.close',
    ]);
  });

  test('ordinary Relay rejects over 20 MiB before opening a handle', () async {
    host.capabilities.add(_download);
    stat(20 * _mib + 1);
    final client = await connect();
    await expectLater(
      client.readFileBytes('s', 'report.bin'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'workspace-file/too-large')),
    );
    expect(host.rpcMethods, isNot(contains('workspace.download.open')));
  });
}
