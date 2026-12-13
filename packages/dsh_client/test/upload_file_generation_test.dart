import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

const _muxOptions = MuxOptions(readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 20)]);

void main() {
  late FakeDsh host;
  setUp(() async {
    host = await FakeDsh.start();
    host.handlers['fileUploads/upload'] = (args) => _receipt('inline', 'legacy.bin', 1);
  });
  tearDown(() async => host.close());

  Future<DshClient> connect({bool startMux = true}) async {
    final client = await DshClient.connect(
      baseUri: host.baseUri,
      token: FakeDsh.token,
      muxOptions: _muxOptions,
      startMux: startMux,
    );
    addTearDown(client.close);
    return client;
  }

  void enableBinary() {
    host.uploadFileBinary = (sessionId, name, bytes) => _receipt('streamed', name, bytes.length);
  }

  Future<void> reconnect(DshClient client) async {
    final previous = client.mux.generation!;
    client.mux.reconnect();
    final current = await client.mux.ready(timeout: const Duration(seconds: 2));
    expect(current, isNot(same(previous)));
    expect(current.number, greaterThan(previous.number));
  }

  int inlineCalls() => host.rpcCalls.where((call) => call['method'] == 'fileUploads/upload').length;

  test('a ready generation reuses its missing-route evidence and retains the inline size limit', () async {
    final client = await connect();
    expect((await client.uploadFile('s1', [1])).receiptId, 'inline');
    expect((await client.uploadFile('s1', [2])).receiptId, 'inline');
    await expectLater(client.uploadFile('s1', Uint8List(30 * 1024 * 1024 + 1)), throwsA(isA<DshProtocolException>()));
    expect(host.binaryUploads, hasLength(1));
    expect(inlineCalls(), 2);
  });

  test('a new ready generation probes the streamed route again', () async {
    final client = await connect();
    expect((await client.uploadFile('s1', [1])).receiptId, 'inline');
    enableBinary();
    await reconnect(client);

    final receipt = await client.uploadFile('s1', [2, 3], name: 'current.bin');
    expect(receipt.receiptId, 'streamed');
    expect(receipt.attachment.bytes, 2);
    expect(host.binaryUploads, hasLength(2));
    expect(inlineCalls(), 1);
  });

  test('a reconnected Host can stage more than the legacy inline limit', () async {
    final client = await connect();
    await client.uploadFile('s1', [1]);
    enableBinary();
    await reconnect(client);
    final bytes = Uint8List(30 * 1024 * 1024 + 1);
    FileReceipt? receipt;
    Object? failure;
    try {
      receipt = await client.uploadFile('s1', bytes, name: 'large.bin');
    } on Object catch (error) {
      failure = error;
    }

    // An independent client observes the same actual route and body acceptance.
    final fresh = await connect();
    final control = await fresh.uploadFile('s1', bytes, name: 'control.bin');
    expect(control.receiptId, 'streamed');
    expect(control.attachment.bytes, bytes.length);
    expect(failure, isNull, reason: 'The new ready generation must discard the old 404.');
    expect(receipt!.receiptId, 'streamed');
    expect(receipt.attachment.bytes, bytes.length);
    expect(host.binaryUploads, hasLength(3));
    expect(inlineCalls(), 1);
  });

  test('a retired generation late 404 cannot replace current upload evidence', () async {
    final arrived = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    host.beforeBinaryUploadResponse = (request) async {
      if (request.uri.queryParameters['name'] != 'retired.bin') return;
      arrived.complete();
      await release.future;
    };
    final client = await connect();
    final old = client.uploadFile('s1', [1], name: 'retired.bin');
    await arrived.future;
    enableBinary();
    await reconnect(client);
    expect((await client.uploadFile('s1', [2], name: 'current-first.bin')).receiptId, 'streamed');

    release.complete();
    expect((await old).receiptId, 'inline');
    expect((await client.uploadFile('s1', [3], name: 'current-later.bin')).receiptId, 'streamed');
    expect(host.binaryUploads, hasLength(3));
    expect(inlineCalls(), 1);
  });

  test('an HTTP-only client has no generation in which to retain a missing route', () async {
    final client = await connect(startMux: false);
    expect(client.mux.generation, isNull);
    expect((await client.uploadFile('s1', [1])).receiptId, 'inline');
    enableBinary();
    expect((await client.uploadFile('s1', [2])).receiptId, 'streamed');
    expect(client.mux.generation, isNull);
    expect(host.binaryUploads, hasLength(2));
    expect(inlineCalls(), 1);
  });

  for (final status in [401, 403, 503]) {
    test('HTTP $status does not replay the body through the inline endpoint', () async {
      enableBinary();
      host.beforeBinaryUploadResponse = (request) async {
        request.response.statusCode = status;
      };
      final client = await connect();
      await expectLater(
        client.uploadFile('s1', [1, 2, 3]),
        throwsA(isA<DshHttpException>().having((error) => error.statusCode, 'status', status)),
      );
      expect(host.binaryUploads, hasLength(1));
      expect(inlineCalls(), 0);
      host.beforeBinaryUploadResponse = null;
      expect((await client.uploadFile('s1', [4])).receiptId, 'streamed');
      expect(host.binaryUploads, hasLength(2));
      expect(inlineCalls(), 0);
    });
  }

  test('a malformed successful receipt remains a protocol error without inline replay', () async {
    host.uploadFileBinary = (_, _, _) => {'ok': true, 'value': <String, Object?>{}};
    final client = await connect();
    await expectLater(client.uploadFile('s1', [1]), throwsA(isA<DshProtocolException>()));
    expect(host.binaryUploads, hasLength(1));
    expect(inlineCalls(), 0);
  });

  test('a force-closed HTTP request after its body arrives is not replayed', () async {
    final arrived = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    enableBinary();
    host.beforeBinaryUploadResponse = (_) async {
      arrived.complete();
      await release.future;
    };
    final client = await connect();
    final failure = expectLater(client.uploadFile('s1', [1, 2, 3]), throwsA(isA<DshTransportException>()));
    await arrived.future;
    client.connection.close(force: true);
    release.complete();
    await failure;
    expect(host.binaryUploads, hasLength(1));
    expect(inlineCalls(), 0);
  });
}

Map<String, Object?> _receipt(String id, String? name, int bytes) => {
  'ok': true,
  'value': {
    'receiptId': id,
    'file': {'attachmentId': 'a-$id', 'name': name ?? 'file.bin', 'bytes': bytes},
  },
};
