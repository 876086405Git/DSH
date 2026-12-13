import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../whale_island/whale_island_client.dart';
import '../companion_elapsed_clock.dart';
import 'social_card_codec.dart';
import 'social_identity.dart';
import 'social_mail.dart';
import 'social_public_text.dart';
import 'social_types.dart';

class SocialClientException extends SocialException {
  const SocialClientException(super.failure, this.code);

  final String code;
}

typedef SocialMailFrame = ({String id, int at, Uint8List body});

class SocialClient {
  SocialClient({
    required this.origin,
    required this.httpClient,
    this.codec = const SocialCardCodec(),
    DateTime Function()? now,
    int Function()? retryNowMilliseconds,
  }) : _now = now ?? DateTime.now,
       _retryNowMilliseconds = retryNowMilliseconds ?? _defaultRetryClock(now ?? DateTime.now);

  final Uri origin;
  final http.Client httpClient;
  final SocialCardCodec codec;
  final DateTime Function() _now;
  final int Function() _retryNowMilliseconds;
  int? _lastSignatureTime;
  int? _mailRetryAtMs;

  bool get mailCoolingDown {
    final until = _mailRetryAtMs;
    if (until == null) return false;
    final now = _retryNowMilliseconds();
    return now != -1 && now < until;
  }

  static int Function() _defaultRetryClock(DateTime Function() now) {
    // Android BOOTTIME includes deep sleep and ignores wall-clock corrections.
    // Other platforms retain the existing wall-clock behavior.
    if (Platform.isAndroid) return CompanionElapsedClock().readMilliseconds;
    return () => now().millisecondsSinceEpoch;
  }

  static String _fishPath(String fishId) {
    if (fishId.length != 20 || !RegExp(r'^[0-9a-f]+$').hasMatch(fishId)) {
      throw ArgumentError('Invalid fish ID.');
    }
    return '/api/fish/v1/$fishId';
  }

  Future<void> putCard(SocialIdentity self, SignedSocialCard card) async {
    if (self.fishId != card.card.fishId) {
      throw StateError('The hosted card must belong to the signing identity.');
    }
    await _request('PUT', '${_fishPath(self.fishId)}/card', self: self, body: utf8.encode(card.canonical));
  }

  Future<SignedSocialCard?> getCard(String fishId) async {
    final response = await _request('GET', '${_fishPath(fishId)}/card', allowMissing: true);
    if (response.statusCode == 404) return null;
    try {
      final card = await codec.verify(_json(response));
      if (card.card.fishId != fishId) throw const FormatException('Wrong hosted card');
      checkSocialTextEncoding([...socialCardText(card.card), card.card.island?.handle]);
      return card;
    } on FormatException {
      throw const SocialClientException(SocialFailure.neighborGone, 'bad_card');
    }
  }

  Future<void> deleteCard(SocialIdentity self) async {
    await _request('DELETE', '${_fishPath(self.fishId)}/card', self: self);
  }

  Future<void> postMail(String fishId, Uint8List frame) async {
    if (frame.length > maxSocialMailBytes) {
      throw ArgumentError('The mail frame exceeds the transport limit.');
    }
    await _request('POST', '${_fishPath(fishId)}/mail', body: frame, binary: true);
  }

  Future<List<SocialMailFrame>> fetchMail(SocialIdentity self) async {
    final response = await _request('GET', '${_fishPath(self.fishId)}/mail', self: self);
    final raw = _json(response);
    final frames = raw is Map ? raw['frames'] : null;
    if (frames is! List) throw _badResponse;
    final result = <SocialMailFrame>[];
    for (final item in frames) {
      if (item is! Map || item['id'] is! String) continue;
      final id = item['id'] as String;
      final at = item['at'];
      final body = item['body'];
      // A corrupt, identified entry should be discarded and acknowledged on its
      // own. Preserve the other frames even if this one's encoding is invalid.
      Uint8List bytes = Uint8List(0);
      if (at is int &&
          at >= 0 &&
          at <= 8640000000000000 &&
          body is String &&
          body.length <= (maxSocialMailBytes * 4 + 2) ~/ 3) {
        try {
          final decoded = base64Url.decode(base64Url.normalize(body));
          if (encodeSocialBase64(decoded) == body) bytes = decoded;
        } on FormatException {
          // The empty ciphertext reaches the same authenticated discard path.
        }
      }
      result.add((id: id, at: at is int ? at : 0, body: bytes));
    }
    return result;
  }

  Future<void> ackMail(SocialIdentity self, List<String> ids) async {
    if (ids.isEmpty) return;
    await _request(
      'POST',
      '${_fishPath(self.fishId)}/mail/ack',
      self: self,
      body: utf8.encode(jsonEncode({'ids': ids})),
    );
  }

  Future<OceanPulse> pulse({bool heartbeat = false}) async {
    final response = await _request(heartbeat ? 'POST' : 'GET', '/api/ocean/v1/pulse');
    final raw = _json(response);
    if (raw is! Map || raw['at'] is! int) throw _badResponse;
    final online = raw['online'];
    final today = raw['today'];
    if (online is! int || today is! int || online < 0 || today < 0) throw _badResponse;
    return OceanPulse(online: online, today: today);
  }

  static const _badResponse = SocialClientException(SocialFailure.offline, 'bad_response');
  static Object? _json(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw _badResponse;
    }
  }

  // Ed25519 is deterministic. Retrying identical bytes in the same millisecond
  // needs a distinct timestamp, even if the first request is still in flight.
  int _signatureTime() {
    final now = _now().millisecondsSinceEpoch;
    final last = _lastSignatureTime;
    // Keep small backward clock adjustments from reusing a still-live
    // signature. On a larger reset the previous timestamp is already stale.
    final time = last != null && now <= last && last - now < const Duration(minutes: 5).inMilliseconds ? last + 1 : now;
    _lastSignatureTime = time;
    return time;
  }

  void _rememberMailRetryAfter(http.Response response) {
    final seconds = int.tryParse(response.headers['retry-after'] ?? '', radix: 10);
    if (seconds == null || seconds <= 0) return;
    final now = _retryNowMilliseconds();
    // An unavailable native clock ignores the hint, not the HTTP failure.
    if (now == -1) return;
    // Cap each relay hint at one hour.
    final until = now + Duration(seconds: seconds > 3600 ? 3600 : seconds).inMilliseconds;
    if (_mailRetryAtMs == null || until > _mailRetryAtMs!) _mailRetryAtMs = until;
  }

  Future<http.Response> _request(
    String method,
    String path, {
    SocialIdentity? self,
    List<int>? body,
    bool binary = false,
    bool allowMissing = false,
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(method, origin.resolve(path), abortTrigger: abort.future)
      ..followRedirects = false;
    if (body != null) {
      request.bodyBytes = body;
      request.headers['Content-Type'] = binary ? 'application/octet-stream' : 'application/json; charset=utf-8';
    }
    if (self != null) {
      final time = _signatureTime();
      final digest = sha256.convert(body ?? const <int>[]);
      final signature = await self.sign(utf8.encode('dsh.fish.req.v1\n$method\n$path\n$time\n$digest'));
      request.headers.addAll({'X-Fish-Key': self.signingKey, 'X-Fish-Time': '$time', 'X-Fish-Sig': signature});
    }
    final http.Response response;
    try {
      response = await httpClient.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      abort.complete();
      throw const SocialClientException(SocialFailure.offline, 'timeout');
    } on IOException {
      throw const SocialClientException(SocialFailure.offline, 'offline');
    } on http.ClientException {
      throw const SocialClientException(SocialFailure.offline, 'offline');
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300 || allowMissing && status == 404) return response;
    String code = 'http_$status';
    try {
      final raw = jsonDecode(utf8.decode(response.bodyBytes));
      if (raw is Map && raw['error'] is String) code = raw['error'] as String;
    } on FormatException {
      // Some network intermediaries return HTML. The HTTP status still applies.
    }
    // Only this phone's own sending quota holds back every letter; a full
    // mailbox is one neighbor's, and the others still go out.
    if (code == 'rate_limited' && method == 'POST' && path.endsWith('/mail')) _rememberMailRetryAfter(response);
    final failure = switch (code) {
      'rate_limited' || 'mailbox_full' => SocialFailure.rateLimited,
      'not_found' => SocialFailure.neighborGone,
      _ when status == 429 => SocialFailure.rateLimited,
      _ when status == 404 => SocialFailure.neighborGone,
      _ => SocialFailure.offline,
    };
    throw SocialClientException(failure, code);
  }
}

final socialClientProvider = Provider<SocialClient>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return SocialClient(origin: ref.watch(whaleIslandOriginProvider), httpClient: client);
});
