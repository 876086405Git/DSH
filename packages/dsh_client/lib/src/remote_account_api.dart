// What a computer's agent host says of its built-in ds-harness-remote account
// (`/dsh-go/v1/remote-account`): sign-in, pairing, OAuth, sibling hosts and SSE updates.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'connection.dart';
import 'errors.dart';
import 'json.dart';

enum RemoteAccountStatus { off, connecting, connected, error }

class RemoteAccountProvider {
  const RemoteAccountProvider({required this.id, required this.displayName, this.supportsQrLogin = false});

  final String id;
  final String displayName;
  final bool supportsQrLogin;

  @override
  bool operator ==(Object other) =>
      other is RemoteAccountProvider &&
      id == other.id &&
      displayName == other.displayName &&
      supportsQrLogin == other.supportsQrLogin;

  @override
  int get hashCode => Object.hash(id, displayName, supportsQrLogin);

  static RemoteAccountProvider fromJson(JsonMap json) => RemoteAccountProvider(
    id: asString(json['id']) ?? '',
    displayName: asString(json['displayName']) ?? '',
    supportsQrLogin: json['supportsQrLogin'] == true,
  );
}

class RemoteAccountPairing {
  const RemoteAccountPairing({
    required this.sessionId,
    required this.qrText,
    required this.fingerprint,
    required this.status,
    this.mobileName,
    this.expiresAt,
  });

  final String sessionId;
  final String qrText;

  /// Lowercase 64-hex SHA-256 identity fingerprint for the pairing session.
  final String fingerprint;
  final String status;
  final String? mobileName;
  final DateTime? expiresAt;

  @override
  bool operator ==(Object other) =>
      other is RemoteAccountPairing &&
      sessionId == other.sessionId &&
      qrText == other.qrText &&
      fingerprint == other.fingerprint &&
      status == other.status &&
      mobileName == other.mobileName &&
      expiresAt == other.expiresAt;

  @override
  int get hashCode => Object.hash(sessionId, qrText, fingerprint, status, mobileName, expiresAt);

  static RemoteAccountPairing fromJson(JsonMap json) => RemoteAccountPairing(
    sessionId: asString(json['sessionId']) ?? '',
    qrText: asString(json['qrText']) ?? '',
    fingerprint: asString(json['fingerprint']) ?? '',
    status: asString(json['status']) ?? '',
    mobileName: asString(json['mobileName']),
    expiresAt: asEpochMs(json['expiresAt']),
  );
}

class RemoteAccountOAuth {
  const RemoteAccountOAuth({required this.providerId, required this.loginUrl, this.expiresAt});

  final String providerId;
  final String loginUrl;
  final DateTime? expiresAt;

  @override
  bool operator ==(Object other) =>
      other is RemoteAccountOAuth &&
      providerId == other.providerId &&
      loginUrl == other.loginUrl &&
      expiresAt == other.expiresAt;

  @override
  int get hashCode => Object.hash(providerId, loginUrl, expiresAt);

  static RemoteAccountOAuth fromJson(JsonMap json) => RemoteAccountOAuth(
    providerId: asString(json['providerId']) ?? '',
    loginUrl: asString(json['loginUrl']) ?? '',
    expiresAt: asEpochMs(json['expiresAt']),
  );
}

class RemoteAccountHost {
  const RemoteAccountHost({
    required this.id,
    required this.name,
    this.platform = '',
    this.online = false,
    this.identityKey,
    this.fingerprint,
    this.harnessVersion,
    this.connected = false,
  });

  final String id;
  final String name;
  final String platform;
  final bool online;
  final String? identityKey;

  /// Display fingerprint (`ABCD EF01 2345`) when the host reported an identity key.
  final String? fingerprint;
  final String? harnessVersion;
  final bool connected;

  @override
  bool operator ==(Object other) =>
      other is RemoteAccountHost &&
      id == other.id &&
      name == other.name &&
      platform == other.platform &&
      online == other.online &&
      identityKey == other.identityKey &&
      fingerprint == other.fingerprint &&
      harnessVersion == other.harnessVersion &&
      connected == other.connected;

  @override
  int get hashCode => Object.hash(id, name, platform, online, identityKey, fingerprint, harnessVersion, connected);

  static RemoteAccountHost fromJson(JsonMap json) => RemoteAccountHost(
    id: asString(json['id']) ?? '',
    name: asString(json['name']) ?? '',
    platform: asString(json['platform']) ?? '',
    online: json['online'] == true,
    identityKey: asString(json['identityKey']),
    fingerprint: asString(json['fingerprint']),
    harnessVersion: asString(json['harnessVersion']),
    connected: json['connected'] == true,
  );
}

class RemoteAccountState {
  const RemoteAccountState({
    this.serverUrl = '',
    this.signedIn = false,
    this.account,
    this.provider,
    this.hostOnly = false,
    this.hostDeviceId,
    this.hostIdentityKey,
    this.gatewayId,
    this.status = RemoteAccountStatus.off,
    this.error,
    this.pairing,
    this.oauth,
    this.hosts = const [],
    this.connectedHostId,
    this.connectedHostIds = const [],
  });

  final String serverUrl;
  final bool signedIn;
  final String? account;
  final String? provider;
  final bool hostOnly;
  final String? hostDeviceId;
  final String? hostIdentityKey;
  final String? gatewayId;
  final RemoteAccountStatus status;
  final String? error;
  final RemoteAccountPairing? pairing;
  final RemoteAccountOAuth? oauth;
  final List<RemoteAccountHost> hosts;
  final String? connectedHostId;
  final List<String> connectedHostIds;

  @override
  bool operator ==(Object other) =>
      other is RemoteAccountState &&
      serverUrl == other.serverUrl &&
      signedIn == other.signedIn &&
      account == other.account &&
      provider == other.provider &&
      hostOnly == other.hostOnly &&
      hostDeviceId == other.hostDeviceId &&
      hostIdentityKey == other.hostIdentityKey &&
      gatewayId == other.gatewayId &&
      status == other.status &&
      error == other.error &&
      pairing == other.pairing &&
      oauth == other.oauth &&
      _listEquals(hosts, other.hosts) &&
      connectedHostId == other.connectedHostId &&
      _listEquals(connectedHostIds, other.connectedHostIds);

  @override
  int get hashCode => Object.hash(
    serverUrl,
    signedIn,
    account,
    provider,
    hostOnly,
    hostDeviceId,
    hostIdentityKey,
    gatewayId,
    status,
    error,
    pairing,
    oauth,
    Object.hashAll(hosts),
    connectedHostId,
    Object.hashAll(connectedHostIds),
  );

  static RemoteAccountState fromJson(JsonMap json) {
    final pairing = asMap(json['pairing']);
    final oauth = asMap(json['oauth']);
    final connectedHostIds = asStringList(json['connectedHostIds']);
    return RemoteAccountState(
      serverUrl: asString(json['serverUrl']) ?? '',
      signedIn: json['signedIn'] == true,
      account: asString(json['account']),
      provider: asString(json['provider']),
      hostOnly: json['hostOnly'] == true,
      hostDeviceId: asString(json['hostDeviceId']),
      hostIdentityKey: asString(json['hostIdentityKey']),
      gatewayId: asString(json['gatewayId']),
      status: RemoteAccountStatus.values.asNameMap()[json['status']] ?? RemoteAccountStatus.off,
      error: asString(json['error']),
      pairing: pairing == null ? null : RemoteAccountPairing.fromJson(pairing),
      oauth: oauth == null ? null : RemoteAccountOAuth.fromJson(oauth),
      hosts: [for (final each in asListOrEmpty(json['hosts']).map(asMapOrEmpty)) RemoteAccountHost.fromJson(each)],
      connectedHostId: asString(json['connectedHostId']) ?? connectedHostIds.firstOrNull,
      connectedHostIds: connectedHostIds,
    );
  }

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

sealed class RemotePasswordLoginResult {
  const RemotePasswordLoginResult();
}

final class RemotePasswordSignedIn extends RemotePasswordLoginResult {
  const RemotePasswordSignedIn(this.state);

  final RemoteAccountState state;

  @override
  bool operator ==(Object other) => other is RemotePasswordSignedIn && state == other.state;

  @override
  int get hashCode => state.hashCode;
}

final class RemotePasswordNeeds2fa extends RemotePasswordLoginResult {
  const RemotePasswordNeeds2fa(this.challengeToken, [this.message]);

  final String challengeToken;
  final String? message;

  @override
  bool operator ==(Object other) =>
      other is RemotePasswordNeeds2fa && challengeToken == other.challengeToken && message == other.message;

  @override
  int get hashCode => Object.hash(challengeToken, message);
}

extension RemoteAccountApi on DshConnection {
  static const _remoteAccount = '/dsh-go/v1/remote-account';

  Future<RemoteAccountState> remoteAccountState() async =>
      RemoteAccountState.fromJson(_answer(await get(_remoteAccount, timeout: const Duration(seconds: 20))));

  /// Watches `/dsh-go/v1/remote-account?watch=1` SSE updates until the stream closes or is cancelled.
  Stream<RemoteAccountState> watchRemoteAccount() {
    late final StreamController<RemoteAccountState> controller;
    HttpClient? client;
    HttpClientRequest? request;
    StreamSubscription<String>? lines;
    var cancelled = false;

    void cleanup() {
      client?.close(force: true);
      client = null;
    }

    controller = StreamController<RemoteAccountState>(
      onListen: () async {
        // Disable gzip on SSE so events flush immediately instead of buffering in a compressor.
        final http = client = HttpClient()
          ..autoUncompress = false
          ..connectionTimeout = connectTimeout;
        try {
          final req = request = await http.getUrl(resolve(_remoteAccount, const {'watch': '1'}));
          if (cancelled) {
            req.done.ignore();
            req.abort();
            cleanup();
            return;
          }
          req.followRedirects = false;
          _applyRemoteAccountHost(req.headers, hostHeader);
          if (cookie case final c?) req.headers.set(HttpHeaders.cookieHeader, c.header);
          req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
          req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
          final response = await req.close().timeout(connectTimeout);
          if (cancelled) {
            await response.listen(null).cancel().catchError((Object _) {});
            cleanup();
            return;
          }
          if (response.statusCode != 200) {
            final text = await utf8.decoder.bind(response).join().catchError((Object _) => '');
            final json = asMapOrEmpty(tryDecodeJson(text));
            throw DshHttpException(
              response.statusCode,
              asString(asMapOrEmpty(json['error'])['message']) ?? 'the agent host refused',
              body: text,
            );
          }
          final data = <String>[];
          lines = response
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen(
                (line) {
                  if (line.isEmpty) {
                    if (data.isEmpty) return;
                    final payload = data.join('\n');
                    data.clear();
                    final json = asMap(tryDecodeJson(payload));
                    if (json != null && !controller.isClosed) {
                      controller.add(RemoteAccountState.fromJson(json));
                    }
                  } else if (line.startsWith('data:')) {
                    var value = line.substring(5);
                    if (value.startsWith(' ')) value = value.substring(1);
                    data.add(value);
                  }
                },
                onError: (Object error) {
                  cleanup();
                  if (!cancelled && !controller.isClosed) {
                    controller.addError(_wrapStreamError(error));
                    unawaited(controller.close());
                  }
                },
                onDone: () {
                  cleanup();
                  if (!controller.isClosed) unawaited(controller.close());
                },
                cancelOnError: true,
              );
        } on Object catch (error) {
          cleanup();
          if (!cancelled && !controller.isClosed) {
            controller.addError(_wrapStreamError(error));
            unawaited(controller.close());
          }
        }
      },
      onPause: () => lines?.pause(),
      onResume: () => lines?.resume(),
      onCancel: () async {
        cancelled = true;
        try {
          request?.abort();
        } catch (_) {
          // Request already closed or aborted.
        }
        await lines?.cancel();
        cleanup();
      },
    );
    return controller.stream;
  }

  Future<({List<RemoteAccountProvider> providers, bool supportsPairing})> remoteAccountProviders({
    String? serverUrl,
  }) async {
    final json = _answer(
      await postJson(_remoteAccount, {
        'action': 'providers',
        'serverUrl': ?serverUrl,
      }, timeout: const Duration(seconds: 30)),
    );
    return (
      providers: [
        for (final each in asListOrEmpty(json['providers']).map(asMapOrEmpty)) RemoteAccountProvider.fromJson(each),
      ],
      supportsPairing: json['supportsPairing'] == true,
    );
  }

  Future<RemoteAccountState> remoteAccountDo(String action, {Map<String, Object?> params = const {}}) async {
    final json = _answer(
      await postJson(_remoteAccount, {...params, 'action': action}, timeout: const Duration(seconds: 30)),
    );
    return RemoteAccountState.fromJson(json);
  }

  Future<RemotePasswordLoginResult> remoteAccountLoginPassword(
    String email,
    String password, {
    String? serverUrl,
  }) async {
    final json = _answer(
      await postJson(_remoteAccount, {
        'action': 'login-password',
        'email': email,
        'password': password,
        'serverUrl': ?serverUrl,
      }, timeout: const Duration(seconds: 30)),
    );
    if (json['needs2fa'] == true) {
      final token = asString(json['challengeToken']);
      if (token == null || token.isEmpty) {
        throw const DshProtocolException('remote-account login-password: missing 2FA challengeToken');
      }
      return RemotePasswordNeeds2fa(token, asString(json['message']));
    }
    return RemotePasswordSignedIn(RemoteAccountState.fromJson(json));
  }

  static JsonMap _answer(DshHttpResponse response) {
    final json = asMapOrEmpty(tryDecodeJson(response.text));
    if (response.statusCode == 200) return json;
    throw DshHttpException(
      response.statusCode,
      asString(asMapOrEmpty(json['error'])['message']) ?? 'the agent host refused',
      body: response.text,
    );
  }

  static void _applyRemoteAccountHost(HttpHeaders headers, String? hostHeader) {
    if (hostHeader == null) return;
    final parsed = Uri.tryParse('http://$hostHeader');
    if (parsed == null || parsed.host.isEmpty) {
      throw ArgumentError.value(hostHeader, 'hostHeader', 'expected host or host:port');
    }
    headers.host = parsed.host;
    headers.port = parsed.hasPort ? parsed.port : 80;
  }

  static Object _wrapStreamError(Object error) {
    if (error is DshException) return error;
    if (error is TimeoutException) return DshTransportException('GET $_remoteAccount timed out', error);
    if (error is SocketException) return DshTransportException('GET $_remoteAccount failed: ${error.message}', error);
    if (error is HttpException) return DshTransportException('GET $_remoteAccount failed: ${error.message}', error);
    if (error is HandshakeException) return DshTransportException('TLS handshake failed: ${error.message}', error);
    return error;
  }
}
