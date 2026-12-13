import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'background_session_read_test.dart' as wire;

// Endpoint moves preserve the old Host path without replaying a refused or
// failed operation. Both HTTP decode paths must negotiate the same routes.
const _catalog = {
  'default': {'provider': 'p', 'model': 'm'},
  'routableProviders': ['p'],
  'groups': [
    {
      'id': 'p',
      'name': 'Provider',
      'models': [
        {'id': 'm', 'name': 'Model'},
      ],
    },
  ],
  'failures': <Object?>[],
};
const _pdf = {
  'data': [37, 80, 68, 70],
  'missingFonts': ['Missing Font'],
};

DshClient _client(HttpServer server, {bool background = false}) {
  final client = DshClient(
    DshConnection(Uri.parse('http://127.0.0.1:${server.port}/mounted')),
    backgroundLists: background,
  );
  addTearDown(client.close);
  return client;
}

Future<void> _failure(HttpRequest request, Map<String, dynamic> body, String code, String endpoint) =>
    wire.answer(request, {
      'type': 'server-response',
      'rpcId': body['rpcId'],
      'result': {
        'ok': false,
        'error': {
          'code': code,
          'message': 'refused',
          'details': {'endpoint': endpoint},
        },
      },
    });

void main() {
  for (final background in [false, true]) {
    for (final missing in ['none', 'http', 'gateway']) {
      test('model catalog via ${background ? 'worker' : 'carrier'} with $missing absence', () async {
        final called = <String>[];
        final server = await wire.host((request, body) async {
          final endpoint = body['method'] as String;
          called.add(endpoint);
          expect(request.uri.path, '/mounted/api/$endpoint');
          expect(body['payload'], {'args': <String, Object?>{}});
          if (endpoint == 'models/catalog' && missing != 'none') {
            if (missing == 'http') {
              request.response.statusCode = 404;
              await request.response.close();
            } else {
              await _failure(request, body, 'gateway/invocation-unavailable', endpoint);
            }
            return;
          }
          expect(endpoint, missing == 'none' ? 'models/catalog' : 'session/modelCatalog');
          await wire.answer(request, wire.envelope(body, _catalog));
        });
        final catalog = await _client(server, background: background).listModels();
        expect(catalog.defaultSelection?.model, 'm');
        expect(catalog.models.single.provider, 'p');
        expect(catalog.models.single.name, 'Model');
        expect(called, missing == 'none' ? ['models/catalog'] : ['models/catalog', 'session/modelCatalog']);
      });
    }

    for (final status in [401, 403, 503]) {
      test('model HTTP $status is not a fallback, background=$background', () async {
        final called = <String>[];
        final server = await wire.host((request, body) async {
          called.add(body['method'] as String);
          request.response.statusCode = status;
          await request.response.close();
        });
        await expectLater(
          _client(server, background: background).listModels(),
          throwsA(isA<DshHttpException>().having((e) => e.statusCode, 'status', status)),
        );
        expect(called, ['models/catalog']);
      });
    }

    for (final failure in [
      ('models/provider-models-unavailable', 'models/catalog'),
      ('gateway/service-unavailable', 'models/catalog'),
      ('gateway/definition-unavailable', 'models/catalog'),
      ('gateway/invocation-unavailable', 'someOther/catalog'),
    ]) {
      test('model ${failure.$1} at ${failure.$2} is not a fallback, background=$background', () async {
        final called = <String>[];
        final server = await wire.host((request, body) async {
          called.add(body['method'] as String);
          await _failure(request, body, failure.$1, failure.$2);
        });
        await expectLater(
          _client(server, background: background).listModels(),
          throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', failure.$1)),
        );
        expect(called, ['models/catalog']);
      });
    }
  }

  for (final missing in ['none', 'http', 'gateway']) {
    test('default model initialization uses the available namespace: $missing', () async {
      final called = <String>[];
      final server = await wire.host((request, body) async {
        final endpoint = body['method'] as String;
        called.add(endpoint);
        expect(body['payload'], {'args': <String, Object?>{}});
        if (endpoint == 'models/initializeDefaultModel' && missing != 'none') {
          if (missing == 'http') {
            request.response.statusCode = 404;
            await request.response.close();
          } else {
            await _failure(request, body, 'gateway/invocation-unavailable', endpoint);
          }
          return;
        }
        expect(endpoint, missing == 'none' ? 'models/initializeDefaultModel' : 'session/initializeDefaultModel');
        await wire.answer(request, wire.envelope(body, null));
      });
      await _client(server).initializeDefaultModel();
      expect(called, ['models/initializeDefaultModel', if (missing != 'none') 'session/initializeDefaultModel']);
    });
  }

  for (final failure in [
    ('models/provider-credentials-unavailable', 'models/initializeDefaultModel'),
    ('models/provider-models-unavailable', 'models/initializeDefaultModel'),
    ('gateway/service-unavailable', 'models/initializeDefaultModel'),
    ('gateway/invocation-unavailable', 'other/initializeDefaultModel'),
  ]) {
    test('default model ${failure.$1} at ${failure.$2} does not initialize twice', () async {
      final called = <String>[];
      final server = await wire.host((request, body) async {
        called.add(body['method'] as String);
        await _failure(request, body, failure.$1, failure.$2);
      });
      await expectLater(
        _client(server).initializeDefaultModel(),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', failure.$1)),
      );
      expect(called, ['models/initializeDefaultModel']);
    });
  }

  for (final missing in ['none', 'http', 'gateway']) {
    test('Office render preserves scope, priority and bytes with $missing absence', () async {
      final called = <String>[];
      final server = await wire.host((request, body) async {
        final endpoint = body['method'] as String;
        called.add(endpoint);
        expect(body['payload'], {
          'args': {'workspaceFileScopeId': 's', 'path': 'report.docx', 'priority': 'foreground'},
        });
        if (endpoint == 'officeKit/render' && missing != 'none') {
          if (missing == 'http') {
            request.response.statusCode = 404;
            await request.response.close();
          } else {
            await _failure(request, body, 'gateway/invocation-unavailable', endpoint);
          }
          return;
        }
        expect(endpoint, missing == 'none' ? 'officeKit/render' : 'officeToPdf/render');
        await wire.answer(request, wire.envelope(body, _pdf));
      });
      final rendered = await _client(server).renderOfficePdf('s', 'report.docx');
      expect(rendered.pdf, [37, 80, 68, 70]);
      expect(rendered.missingFonts, ['Missing Font']);
      expect(called, missing == 'none' ? ['officeKit/render'] : ['officeKit/render', 'officeToPdf/render']);
    });
  }

  for (final failure in [
    ('document-render/failed', 'officeKit/render'),
    ('gateway/method-unavailable', 'officeKit/render'),
    ('gateway/invocation-unavailable', 'nested/render'),
  ]) {
    test('Office ${failure.$1} at ${failure.$2} never starts a second render', () async {
      final called = <String>[];
      final server = await wire.host((request, body) async {
        called.add(body['method'] as String);
        await _failure(request, body, failure.$1, failure.$2);
      });
      await expectLater(
        _client(server).renderOfficePdf('s', 'report.docx'),
        throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', failure.$1)),
      );
      expect(called, ['officeKit/render']);
    });
  }

  test('legacy-only carrier reaches only its allowed routes', () async {
    final carrier = _Carrier(
      allowed: {
        'session/modelCatalog',
        'session/initializeDefaultModel',
        'officeToPdf/render',
        'subagents/interruptByParent',
      },
    );
    final client = DshClient.withCarrier(carrier, backgroundLists: true);
    addTearDown(client.close);
    expect((await client.listModels()).models.single.id, 'm');
    await client.initializeDefaultModel();
    expect((await client.renderOfficePdf('s', 'a.docx')).pdf, [37, 80, 68, 70]);
    await client.interruptSubagent(_child);
    expect(carrier.called, [
      'session/modelCatalog',
      'session/initializeDefaultModel',
      'officeToPdf/render',
      'subagents/interruptByParent',
    ]);
  });

  test('a user-only carrier interrupts with only the child id', () async {
    final carrier = _Carrier(allowed: {'subagents/interruptByUser'});
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    await client.interruptSubagent(_child);
    expect(carrier.called, ['subagents/interruptByUser']);
  });

  test('a missing interrupt endpoint does not cross a carrier refusal', () async {
    const error = DshHttpException(404, 'not served');
    final carrier = _Carrier(allowed: {'subagents/interruptByParent'}, failure: error);
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    await expectLater(client.interruptSubagent(_child), throwsA(same(error)));
    expect(carrier.called, ['subagents/interruptByParent']);
  });

  test('absence does not cross a carrier refusal of the legacy endpoint', () async {
    final carrier = _Carrier(
      allowed: {'models/catalog', 'models/initializeDefaultModel', 'officeKit/render'},
      failure: const DshHttpException(404, 'not served'),
    );
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    await expectLater(client.listModels(), throwsA(isA<DshHttpException>()));
    await expectLater(client.initializeDefaultModel(), throwsA(isA<DshHttpException>()));
    await expectLater(client.renderOfficePdf('s', 'a.docx'), throwsA(isA<DshHttpException>()));
    expect(carrier.called, ['models/catalog', 'models/initializeDefaultModel', 'officeKit/render']);
  });

  for (final error in [
    const DshRemoteException('METHOD_NOT_ALLOWED', 'Host refused'),
    const DshTransportException('timed out'),
    const DshProtocolException('malformed response'),
    const DshCarrierRefusedException('ACCOUNT_AUTH_REQUIRED', 'sign in'),
  ]) {
    test('${error.runtimeType}: ${error.message} is not retried through a legacy route', () async {
      final carrier = _Carrier(failure: error);
      final client = DshClient.withCarrier(carrier);
      addTearDown(client.close);
      await expectLater(client.listModels(), throwsA(same(error)));
      await expectLater(client.initializeDefaultModel(), throwsA(same(error)));
      await expectLater(client.renderOfficePdf('s', 'a.docx'), throwsA(same(error)));
      await expectLater(client.interruptSubagent(_child), throwsA(same(error)));
      expect(carrier.called, [
        'models/catalog',
        'models/initializeDefaultModel',
        'officeKit/render',
        'subagents/interruptByParent',
      ]);
    });
  }

  test('Office is unsupported when the carrier allows neither route', () async {
    final carrier = _Carrier(allowed: {});
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    await expectLater(
      client.renderOfficePdf('s', 'a.docx'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'workspace-file/unsupported')),
    );
    expect(carrier.called, isEmpty);
  });
}

const _child = SubagentAddress(parentSessionId: 'parent', childSessionId: 'child', mode: SubagentMode.continuable);

class _Carrier extends DshCarrier {
  _Carrier({this.allowed, this.failure});

  final Set<String>? allowed;
  final DshException? failure;
  final called = <String>[];

  @override
  String get kind => 'test';

  @override
  DshTracer? get tracer => null;

  @override
  bool allowsEndpoint(String endpoint) => allowed?.contains(endpoint) ?? true;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    expect(allowsEndpoint(endpoint), isTrue);
    called.add(endpoint);
    if (failure case final error?) throw error;
    if (endpoint.endsWith('/initializeDefaultModel')) {
      expect(args, isEmpty);
      return const RpcOk(null);
    }
    if (endpoint.endsWith('/render')) {
      expect(timeout, const Duration(minutes: 3));
      return const RpcOk(_pdf);
    }
    if (endpoint.startsWith('subagents/interruptBy')) {
      expect(args, {
        'childSessionId': 'child',
        if (endpoint.endsWith('ByParent')) ...{'parentSessionId': 'parent', 'mode': 'continuable'},
      });
      return const RpcOk({'accepted': true});
    }
    return const RpcOk(_catalog);
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw UnimplementedError();

  @override
  Future<void> close() async {}
}
