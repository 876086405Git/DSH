import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

const _path = '/dsh-go/v1/companion/auxiliary';
const _session = 'full-companion-session';

void main() {
  late HttpServer server;
  late HttpClient http;
  late DshClient client;
  late List<String> paths;
  late void Function(HttpRequest) handler;

  Map<String, Object?> capabilityPayload({bool supported = true}) => {
    'v': 1,
    'supported': supported,
    'instanceId': 'host-instance-1',
    'provider': 'deepseek',
    'model': 'deepseek-chat',
    if (supported)
      'capability': {
        'noTools': true,
        'physicalDispatch': 'fetch-invoked',
        'rawUsage': 'unavailable',
        'maxPhysicalRequests': 1,
      },
  };

  void writeJson(HttpRequest request, Object? body, {int status = 200}) {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    request.response.close();
  }

  DshClient connectClient() {
    final uri = Uri.parse('http://127.0.0.1:${server.port}');
    return DshClient(
      DshConnection(
        uri,
        httpClient: http,
        hostHeader: uri.authority,
        cookie: DshCookie(name: 'dsh-auth-test', value: 'fixture-cookie', authority: uri.authority),
      ),
    );
  }

  setUp(() async {
    paths = <String>[];
    handler = (req) => writeJson(req, capabilityPayload());
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      paths.add('${req.method} ${req.uri.path}');
      handler(req);
    });
    http = HttpClient();
    client = connectClient();
  });

  tearDown(() async {
    await client.close();
    http.close(force: true);
    await server.close(force: true);
  });

  test('scoped capability cache hits within scope and invalidates on scope change, error, or reconnect', () async {
    final scopeA = Object();
    final scopeB = Object();
    final first = await client.readCompanionAuxiliaryCapability(_session, cacheScope: scopeA);
    final second = await client.readCompanionAuxiliaryCapability(_session, cacheScope: scopeA);
    expect(identical(first, second), isTrue);
    expect(paths, hasLength(1));

    // Scope change invalidates cache.
    final afterSelection = await client.readCompanionAuxiliaryCapability(_session, cacheScope: scopeB);
    expect(afterSelection, isNotNull);
    expect(paths, hasLength(2));

    // Unscoped read always bypasses cache (used by interactive agent.say).
    final fresh = await client.readCompanionAuxiliaryCapability(_session);
    expect(fresh, isNotNull);
    expect(paths, hasLength(3));

    // Unsupported capability is not cached so Host-side credential fixes surface immediately.
    final scopeC = Object();
    handler = (req) => writeJson(req, capabilityPayload(supported: false));
    final unsupported = await client.readCompanionAuxiliaryCapability(_session, cacheScope: scopeC);
    expect(unsupported?.supported, isFalse);
    handler = (req) => writeJson(req, capabilityPayload(supported: true));
    final recovered = await client.readCompanionAuxiliaryCapability(_session, cacheScope: scopeC);
    expect(recovered?.supported, isTrue);
    expect(paths, hasLength(5));

    // Explicit invalidation clears cached entry for that session.
    client.invalidateCompanionAuxiliaryCapability(_session);
    await client.readCompanionAuxiliaryCapability(_session, cacheScope: scopeB);
    expect(paths, hasLength(6));

    // A new DshClient (reconnect) starts with an empty cache even with the same scope.
    final reconnected = connectClient();
    addTearDown(reconnected.close);
    await reconnected.readCompanionAuxiliaryCapability(_session, cacheScope: scopeB);
    expect(paths, hasLength(7));
    expect(paths.every((p) => p == 'GET $_path'), isTrue);
  });

  test('a read already in flight does not cache over an invalidation', () async {
    final scope = Object();
    final release = Completer<void>();
    handler = (req) => release.future.then((_) => writeJson(req, capabilityPayload()));
    final pending = client.readCompanionAuxiliaryCapability(_session, cacheScope: scope);
    while (paths.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    client.invalidateCompanionAuxiliaryCapability(_session);
    release.complete();
    await pending;

    handler = (req) => writeJson(req, capabilityPayload());
    await client.readCompanionAuxiliaryCapability(_session, cacheScope: scope);
    expect(paths, hasLength(2));
  });
}
