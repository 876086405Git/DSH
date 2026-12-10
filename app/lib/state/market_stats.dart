import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart' show Ed25519, KeyPairType, Signature, SimpleKeyPair, SimplePublicKey;
import 'package:flutter/foundation.dart' show immutable, listEquals, mapEquals, setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/secret_store.dart';
import '../secrets/secure_storage.dart';
import '../usage/usage_stats.dart';

// ── Shared engagement contract constants ─────────────────────────────────────

/// Dedicated secure-storage slot for market & workshop voting/install signing.
/// Strictly separate from `companion.social.identity.v1`.
const marketVoterIdentityKey = 'market.voter.identity.v1';

/// Header sent on client-tracked workshop downloads so the Worker skips
/// passive server-side counting and avoids double-counting.
const marketClientTelemetryHeader = 'X-Market-Client-Telemetry';

/// Ordered read sources for the public engagement snapshot (`stats.json`).
const marketStatsUrls = <String>[
  'https://dl.chimneys.ai/market/stats.json',
  'https://go.chimneys.ai/market/stats.json',
];

/// Default origin for signed engagement write APIs (`/api/market/v1/*`).
const marketApiOrigin = 'https://go.chimneys.ai';

/// SharedPreferences cache key for the lightweight `stats.json` snapshot.
const marketStatsCacheKey = 'market.stats.v1';

/// SharedPreferences persistence key for this device's likes and reactions.
const marketEngagementMeKey = 'market.engagement.me.v1';

/// How long a cached `stats.json` snapshot is used without revalidating.
const marketStatsFresh = Duration(minutes: 10);

/// Maximum size accepted for `stats.json` responses.
const _maxMarketStatsBytes = 2 * 1024 * 1024;

/// Fixed whitelist of bilingual reaction tags shared across plugins & workshop.
const marketReactionWhitelist = <String>['stable', 'adapted', 'useful', 'cute', 'polished', 'fun'];

const _marketReactionWhitelistSet = <String>{'stable', 'adapted', 'useful', 'cute', 'polished', 'fun'};

/// Maximum reaction tags one device may pick per target item.
const marketMaxReactionsPerTarget = 2;

/// Canonical target key for a plugin package.
String pluginStatsTarget(String packageName) => 'plugin:$packageName';

/// Canonical target key for a workshop entry (`kind` in `pet|companion|theme`).
String workshopStatsTarget(String kind, String id) => 'workshop:$kind/$id';

/// Filters [tags] to the fixed whitelist, deduplicating in order and capping
/// at [marketMaxReactionsPerTarget].
List<String> sanitizeMarketReactions(Iterable<String> tags) {
  final result = <String>[];
  for (final tag in tags) {
    if (!_marketReactionWhitelistSet.contains(tag)) continue;
    if (result.contains(tag)) continue;
    result.add(tag);
    if (result.length >= marketMaxReactionsPerTarget) break;
  }
  return List<String>.unmodifiable(result);
}

// ── Independent Ed25519 voter identity ───────────────────────────────────────

class _MarketSecretStore implements SecretStore {
  const _MarketSecretStore();
  static const _storage = AppSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

final marketVoterIdentityStoreProvider = Provider<SecretStore>((ref) => const _MarketSecretStore());

/// Unpadded base64url encoder matching the Worker's `decodeFishBase64`.
String encodeMarketBase64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Strict unpadded base64url decoder expecting exactly [length] bytes.
Uint8List decodeMarketBase64(String value, int length) {
  if (value.length != (length * 8 + 5) ~/ 6) {
    throw const FormatException('Invalid base64url length');
  }
  final Uint8List bytes;
  try {
    bytes = base64Url.decode(base64Url.normalize(value));
  } on FormatException {
    throw const FormatException('Invalid base64url encoding');
  }
  if (bytes.length != length || encodeMarketBase64(bytes) != value) {
    throw const FormatException('Invalid base64url encoding');
  }
  return bytes;
}

/// Canonical signing payload verified by `/api/market/v1/*`.
String marketRequestSigningPayload({
  required String method,
  required String path,
  required int unixSeconds,
  required String bodySha256Hex,
}) => 'dsh.market.req.v1\n${method.toUpperCase()}\n$path\n$unixSeconds\n$bodySha256Hex';

/// Per-device Ed25519 key pair stored strictly under [marketVoterIdentityKey].
class MarketVoterIdentity {
  MarketVoterIdentity._(this._signingPair, SimplePublicKey publicKey)
    : publicKey = encodeMarketBase64(publicKey.bytes);

  final SimpleKeyPair _signingPair;

  /// 32-byte Ed25519 public key encoded as unpadded base64url (`X-Market-Key`).
  final String publicKey;

  static final _loading = Expando<Future<MarketVoterIdentity>>();

  /// Loads or generates the Ed25519 key pair in [store], deduplicating
  /// concurrent callers against the same store.
  static Future<MarketVoterIdentity> load(SecretStore store) =>
      _loading[store] ??= _load(store).whenComplete(() => _loading[store] = null);

  static Future<MarketVoterIdentity> _load(SecretStore store) async {
    final saved = await store.read(marketVoterIdentityKey);
    final SimpleKeyPair pair;
    if (saved == null) {
      pair = await Ed25519().newKeyPair();
      await store.write(
        marketVoterIdentityKey,
        jsonEncode({'ed25519': encodeMarketBase64(await pair.extractPrivateKeyBytes())}),
      );
    } else {
      final Object? raw;
      try {
        raw = jsonDecode(saved);
      } on FormatException {
        throw const FormatException('Invalid saved market voter identity');
      }
      if (raw is! Map || raw['ed25519'] is! String) {
        throw const FormatException('Invalid saved market voter identity');
      }
      pair = await Ed25519().newKeyPairFromSeed(decodeMarketBase64(raw['ed25519'] as String, 32));
    }
    return MarketVoterIdentity._(pair, await pair.extractPublicKey());
  }

  /// Signs raw [bytes] with Ed25519 and returns unpadded base64url.
  Future<String> sign(List<int> bytes) async =>
      encodeMarketBase64((await Ed25519().sign(bytes, keyPair: _signingPair)).bytes);

  /// Produces the signed request headers (`X-Market-Key`, `X-Market-Time`,
  /// `X-Market-Sig`) for an `/api/market/v1/*` request.
  Future<Map<String, String>> signRequest({
    required String method,
    required String path,
    List<int> body = const <int>[],
    required int unixSeconds,
  }) async {
    final digestHex = sha256.convert(body).toString();
    final payload = marketRequestSigningPayload(
      method: method,
      path: path,
      unixSeconds: unixSeconds,
      bodySha256Hex: digestHex,
    );
    final sig = await sign(utf8.encode(payload));
    return <String, String>{
      'X-Market-Key': publicKey,
      'X-Market-Time': '$unixSeconds',
      'X-Market-Sig': sig,
    };
  }

  /// Verifies an Ed25519 [signature] produced by [sign].
  static Future<bool> verify(List<int> bytes, {required String signature, required String publicKey}) =>
      Ed25519().verify(
        bytes,
        signature: Signature(
          decodeMarketBase64(signature, 64),
          publicKey: SimplePublicKey(decodeMarketBase64(publicKey, 32), type: KeyPairType.ed25519),
        ),
      );
}

final marketVoterIdentityProvider = FutureProvider<MarketVoterIdentity>(
  (ref) => MarketVoterIdentity.load(ref.watch(marketVoterIdentityStoreProvider)),
  retry: (_, _) => null,
);

// ── Engagement snapshot models ───────────────────────────────────────────────

int _nonNegativeInt(Object? raw) {
  if (raw is int) return raw < 0 ? 0 : raw;
  if (raw is num) {
    final value = raw.toInt();
    return value < 0 ? 0 : value;
  }
  return 0;
}

int? _positiveIntOrNull(Object? raw) {
  if (raw is int) return raw > 0 ? raw : null;
  if (raw is num) {
    final value = raw.toInt();
    return value > 0 ? value : null;
  }
  return null;
}

Map<String, int> _parseReactionCounts(Object? raw) {
  if (raw is! Map) return const {};
  final parsed = <String, int>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String || !_marketReactionWhitelistSet.contains(key)) continue;
    final count = _nonNegativeInt(entry.value);
    if (count > 0) parsed[key] = count;
  }
  return parsed.isEmpty ? const {} : Map<String, int>.unmodifiable(parsed);
}

/// Aggregated public stats for one plugin or workshop item.
@immutable
class ItemEngagementStats {
  const ItemEngagementStats({
    this.downloads = 0,
    this.likes = 0,
    this.recentScore = 0,
    this.reactions = const {},
    this.authorIslandNo,
  });

  static const empty = ItemEngagementStats();

  final int downloads;
  final int likes;
  final int recentScore;
  final Map<String, int> reactions;

  /// Whale Island serial number of a workshop author, when claimed.
  final int? authorIslandNo;

  /// True when either downloads or likes are non-zero (used to keep cold-start
  /// cards free of `0` counters).
  bool get hasCounts => downloads > 0 || likes > 0;

  /// True when downloads, likes, or any reaction count is positive.
  bool get hasAnyActivity => downloads > 0 || likes > 0 || reactions.values.any((c) => c > 0);

  int reactionCount(String tag) => reactions[tag] ?? 0;

  factory ItemEngagementStats.fromJson(Map<String, Object?> json) => ItemEngagementStats(
    downloads: _nonNegativeInt(json['d']),
    likes: _nonNegativeInt(json['l']),
    recentScore: _nonNegativeInt(json['t']),
    reactions: _parseReactionCounts(json['r']),
    authorIslandNo: _positiveIntOrNull(json['is']),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'd': downloads,
    'l': likes,
    't': recentScore,
    if (reactions.isNotEmpty) 'r': reactions,
    if (authorIslandNo != null) 'is': authorIslandNo,
  };

  ItemEngagementStats copyWith({
    int? downloads,
    int? likes,
    int? recentScore,
    Map<String, int>? reactions,
    int? Function()? authorIslandNo,
  }) => ItemEngagementStats(
    downloads: downloads ?? this.downloads,
    likes: likes ?? this.likes,
    recentScore: recentScore ?? this.recentScore,
    reactions: reactions == null ? this.reactions : Map<String, int>.unmodifiable(reactions),
    authorIslandNo: authorIslandNo == null ? this.authorIslandNo : authorIslandNo(),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ItemEngagementStats &&
          downloads == other.downloads &&
          likes == other.likes &&
          recentScore == other.recentScore &&
          authorIslandNo == other.authorIslandNo &&
          mapEquals(reactions, other.reactions);

  @override
  int get hashCode => Object.hash(
    downloads,
    likes,
    recentScore,
    authorIslandNo,
    Object.hashAllUnordered(reactions.entries.map((e) => Object.hash(e.key, e.value))),
  );
}

/// Parsed `stats.json` (schema 1) snapshot for plugins and workshop items.
@immutable
class MarketStatsSnapshot {
  const MarketStatsSnapshot({
    this.generatedAt,
    this.plugins = const {},
    this.workshop = const {},
  });

  static const empty = MarketStatsSnapshot();

  final DateTime? generatedAt;
  final Map<String, ItemEngagementStats> plugins;
  final Map<String, ItemEngagementStats> workshop;

  bool get isEmpty => plugins.isEmpty && workshop.isEmpty;

  ItemEngagementStats? pluginStats(String pkg) => plugins[pkg];

  ItemEngagementStats? workshopStats(String kind, String id) => workshop['$kind/$id'];

  /// Looks up a canonical target key (`plugin:<pkg>` or `workshop:<kind>/<id>`).
  ItemEngagementStats? statsForTarget(String target) {
    if (target.startsWith('plugin:')) return plugins[target.substring('plugin:'.length)];
    if (target.startsWith('workshop:')) return workshop[target.substring('workshop:'.length)];
    return null;
  }

  static MarketStatsSnapshot parseText(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const FormatException('Invalid stats.json JSON');
    }
    if (decoded is! Map) throw const FormatException('stats.json root must be an object');
    return MarketStatsSnapshot.fromJson(decoded.cast<String, Object?>());
  }

  static MarketStatsSnapshot? tryParseText(String text) {
    try {
      return parseText(text);
    } on FormatException {
      return null;
    }
  }

  factory MarketStatsSnapshot.fromJson(Map<String, Object?> json) {
    if (json['schema'] != 1) {
      throw FormatException('Unsupported stats.json schema: ${json['schema']}');
    }
    final generatedAtRaw = json['generatedAt'];
    final generatedAt = generatedAtRaw is String ? DateTime.tryParse(generatedAtRaw) : null;
    Map<String, ItemEngagementStats> parseMap(Object? raw) {
      if (raw is! Map) return const {};
      final map = <String, ItemEngagementStats>{};
      for (final entry in raw.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! Map) continue;
        map[key] = ItemEngagementStats.fromJson(value.cast<String, Object?>());
      }
      return map.isEmpty ? const {} : Map<String, ItemEngagementStats>.unmodifiable(map);
    }

    return MarketStatsSnapshot(
      generatedAt: generatedAt,
      plugins: parseMap(json['plugins']),
      workshop: parseMap(json['workshop']),
    );
  }
}

// ── Stats snapshot fetching & lightweight SharedPreferences cache ────────────

/// One fetched `stats.json` file and its ETag; [text] is null on HTTP 304.
typedef MarketStatsFile = ({String? text, String? etag});

typedef MarketStatsFileFetcher = Future<MarketStatsFile> Function(Uri url, {String? etag});

class _StatsCopy {
  const _StatsCopy({required this.text, required this.etag, required this.url, required this.at});

  final String text;
  final String? etag;
  final String? url;
  final DateTime at;
}

Future<_StatsCopy?> _readStatsCopy() async {
  try {
    final raw = (await SharedPreferences.getInstance()).getString(marketStatsCacheKey);
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, Object?>;
    return _StatsCopy(
      text: json['text']! as String,
      etag: json['etag'] as String?,
      url: json['url'] as String?,
      at: DateTime.parse(json['at']! as String),
    );
  } catch (_) {
    return null;
  }
}

Future<void> _writeStatsCopy(_StatsCopy copy) async {
  try {
    await (await SharedPreferences.getInstance()).setString(
      marketStatsCacheKey,
      jsonEncode({
        'text': copy.text,
        'etag': copy.etag,
        'url': copy.url,
        'at': copy.at.toUtc().toIso8601String(),
      }),
    );
  } catch (_) {
    // Missing or unwritable preferences: non-fatal, next launch fetches again.
  }
}

/// Fetches [url] with optional `If-None-Match` [etag].
Future<MarketStatsFile> fetchMarketStatsFile(Uri url, {String? etag}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'dsh-app';
  try {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (etag != null) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (etag != null && response.statusCode == HttpStatus.notModified) {
      await response.drain<void>();
      return (text: null, etag: response.headers.value(HttpHeaders.etagHeader) ?? etag);
    }
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final text = await response
        .transform(utf8.decoder)
        .fold(StringBuffer(), (buffer, chunk) {
          if (buffer.length + chunk.length > _maxMarketStatsBytes) {
            throw const FormatException('stats.json exceeds size limit');
          }
          return buffer..write(chunk);
        })
        .timeout(const Duration(seconds: 20));
    return (text: text.toString(), etag: response.headers.value(HttpHeaders.etagHeader));
  } finally {
    client.close(force: true);
  }
}

/// Loads `stats.json` with 10-minute cache freshness, `If-None-Match` 304
/// renewal, mirror fallback, offline fallback, and silent degradation to
/// [MarketStatsSnapshot.empty] on failure so UI rendering is never blocked.
Future<MarketStatsSnapshot> fetchMarketStats({
  MarketStatsFileFetcher get = fetchMarketStatsFile,
  List<Uri>? urls,
  bool refresh = false,
  DateTime Function()? now,
}) async {
  final clock = now ?? DateTime.now;
  final sources = urls ?? [for (final raw in marketStatsUrls) Uri.parse(raw)];
  var cached = await _readStatsCopy();

  if (cached != null && !refresh && clock().difference(cached.at) < marketStatsFresh) {
    final parsed = MarketStatsSnapshot.tryParseText(cached.text);
    if (parsed != null) return parsed;
    cached = null;
  }

  for (final url in sources) {
    try {
      final tag = cached != null && (cached.url == null || cached.url == url.toString()) ? cached.etag : null;
      var file = await get(url, etag: tag);
      String text;
      MarketStatsSnapshot snapshot;
      if (file.text == null) {
        final existing = cached?.text;
        final parsed = existing == null ? null : MarketStatsSnapshot.tryParseText(existing);
        if (parsed != null) {
          text = existing!;
          snapshot = parsed;
        } else {
          // 304 pointed to a corrupt local copy: refetch unconditionally once.
          cached = null;
          file = await get(url);
          final freshText = file.text;
          if (freshText == null) continue;
          text = freshText;
          snapshot = MarketStatsSnapshot.parseText(text);
        }
      } else {
        text = file.text!;
        snapshot = MarketStatsSnapshot.parseText(text);
      }
      await _writeStatsCopy(_StatsCopy(text: text, etag: file.etag, url: url.toString(), at: clock()));
      return snapshot;
    } on Object {
      // Try next mirror; degrade silently if all fail.
    }
  }

  if (cached != null) {
    final offline = MarketStatsSnapshot.tryParseText(cached.text);
    if (offline != null) return offline;
  }
  return MarketStatsSnapshot.empty;
}

final marketStatsClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
final marketStatsFileFetcherProvider = Provider<MarketStatsFileFetcher>((ref) => fetchMarketStatsFile);

typedef MarketStatsFetcher = Future<MarketStatsSnapshot> Function();

final marketStatsFetcherProvider = Provider<MarketStatsFetcher>((ref) {
  final get = ref.watch(marketStatsFileFetcherProvider);
  final clock = ref.watch(marketStatsClockProvider);
  var reads = 0;
  return () => fetchMarketStats(get: get, refresh: reads++ > 0, now: clock);
});

/// Public engagement stats snapshot. Never throws: degrades silently to
/// [MarketStatsSnapshot.empty] when offline or unpublished.
final marketStatsProvider = FutureProvider<MarketStatsSnapshot>(
  (ref) => ref.watch(marketStatsFetcherProvider)(),
  retry: (_, _) => null,
);

// ── Signed write API client (`/api/market/v1/*`) ─────────────────────────────

enum MarketApiErrorKind { rateLimited, offline, server }

class MarketApiException implements Exception {
  const MarketApiException(this.kind, {this.statusCode, this.code});

  final MarketApiErrorKind kind;
  final int? statusCode;
  final String? code;

  bool get isRateLimited => kind == MarketApiErrorKind.rateLimited;

  @override
  String toString() => 'MarketApiException($kind, status=$statusCode, code=$code)';
}

typedef MarketLikeResponse = ({String target, bool liked, int downloads, int likes});
typedef MarketReactionsResponse = ({String target, List<String> tags, Map<String, int> reactions});
typedef MarketInstallResponse = ({String target, int downloads, int likes, bool counted});
typedef MarketMeResponse = ({Set<String> likes, Map<String, List<String>> reactions});

/// HTTP client for `/api/market/v1/*` with Ed25519 request signing.
class MarketApiClient {
  MarketApiClient({
    required this.origin,
    required this.httpClient,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Uri origin;
  final http.Client httpClient;
  final DateTime Function() _now;

  Future<MarketLikeResponse> putLike(
    MarketVoterIdentity identity, {
    required String target,
    required bool liked,
  }) async {
    final json = await _sendJson(
      'PUT',
      '/api/market/v1/like',
      identity: identity,
      body: {'target': target, 'liked': liked},
    );
    return (
      target: json['target'] is String ? json['target']! as String : target,
      liked: json['liked'] is bool ? json['liked']! as bool : liked,
      downloads: _nonNegativeInt(json['downloads']),
      likes: _nonNegativeInt(json['likes']),
    );
  }

  Future<MarketReactionsResponse> putReactions(
    MarketVoterIdentity identity, {
    required String target,
    required List<String> tags,
  }) async {
    final cleanTags = sanitizeMarketReactions(tags);
    final json = await _sendJson(
      'PUT',
      '/api/market/v1/reactions',
      identity: identity,
      body: {'target': target, 'tags': cleanTags},
    );
    final rawTags = json['tags'];
    final returnedTags = rawTags is List
        ? sanitizeMarketReactions(rawTags.whereType<String>())
        : cleanTags;
    return (
      target: json['target'] is String ? json['target']! as String : target,
      tags: returnedTags,
      reactions: _parseReactionCounts(json['reactions']),
    );
  }

  Future<MarketInstallResponse> postInstall(
    MarketVoterIdentity identity, {
    required String target,
  }) async {
    final json = await _sendJson(
      'POST',
      '/api/market/v1/install',
      identity: identity,
      body: {'target': target},
    );
    return (
      target: json['target'] is String ? json['target']! as String : target,
      downloads: _nonNegativeInt(json['downloads']),
      likes: _nonNegativeInt(json['likes']),
      counted: json['counted'] == true,
    );
  }

  Future<MarketMeResponse> getMe(MarketVoterIdentity identity) async {
    final json = await _sendJson('GET', '/api/market/v1/me', identity: identity);
    final likes = <String>{};
    if (json['likes'] case final List<Object?> list) {
      for (final item in list) {
        if (item is String && item.isNotEmpty) likes.add(item);
      }
    }
    final reactions = <String, List<String>>{};
    if (json['reactions'] case final Map<Object?, Object?> raw) {
      for (final entry in raw.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! List) continue;
        final tags = sanitizeMarketReactions(value.whereType<String>());
        if (tags.isNotEmpty) reactions[key] = tags;
      }
    }
    return (likes: Set<String>.unmodifiable(likes), reactions: Map<String, List<String>>.unmodifiable(reactions));
  }

  Future<Map<String, Object?>> _sendJson(
    String method,
    String path, {
    required MarketVoterIdentity identity,
    Map<String, Object?>? body,
  }) async {
    final bodyBytes = body == null ? const <int>[] : utf8.encode(jsonEncode(body));
    final unixSeconds = _now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final authHeaders = await identity.signRequest(
      method: method,
      path: path,
      body: bodyBytes,
      unixSeconds: unixSeconds,
    );

    final request = http.Request(method, origin.resolve(path))..followRedirects = false;
    request.headers.addAll({
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
      ...authHeaders,
    });
    if (body != null) request.bodyBytes = bodyBytes;

    final http.Response response;
    try {
      response = await httpClient
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw const MarketApiException(MarketApiErrorKind.offline, code: 'timeout');
    } on IOException {
      throw const MarketApiException(MarketApiErrorKind.offline, code: 'offline');
    } on http.ClientException {
      throw const MarketApiException(MarketApiErrorKind.offline, code: 'offline');
    }

    final status = response.statusCode;
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      decoded = null;
    }

    if (status >= 200 && status < 300) {
      if (decoded is Map) return decoded.cast<String, Object?>();
      throw MarketApiException(MarketApiErrorKind.server, statusCode: status, code: 'bad_response');
    }

    final errorCode = decoded is Map && decoded['error'] is String ? decoded['error']! as String : 'http_$status';
    if (status == 429 || errorCode == 'rate_limited') {
      throw MarketApiException(MarketApiErrorKind.rateLimited, statusCode: status, code: errorCode);
    }
    throw MarketApiException(MarketApiErrorKind.server, statusCode: status, code: errorCode);
  }
}

final marketApiOriginProvider = Provider<Uri>((ref) => Uri.parse(marketApiOrigin));

final marketApiHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final marketApiClientProvider = Provider<MarketApiClient>(
  (ref) => MarketApiClient(
    origin: ref.watch(marketApiOriginProvider),
    httpClient: ref.watch(marketApiHttpClientProvider),
    now: ref.watch(marketStatsClockProvider),
  ),
);

// ── Local engagement state & optimistic mutations ────────────────────────────

@immutable
class ItemStatsOverride {
  const ItemStatsOverride({
    this.downloads,
    this.likes,
    this.reactions,
    required this.recordedAt,
  });

  final int? downloads;
  final int? likes;
  final Map<String, int>? reactions;
  final DateTime recordedAt;

  ItemStatsOverride copyWith({
    int? downloads,
    int? likes,
    Map<String, int>? reactions,
    DateTime? recordedAt,
  }) => ItemStatsOverride(
    downloads: downloads ?? this.downloads,
    likes: likes ?? this.likes,
    reactions: reactions == null ? this.reactions : Map<String, int>.unmodifiable(reactions),
    recordedAt: recordedAt ?? this.recordedAt,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ItemStatsOverride &&
          downloads == other.downloads &&
          likes == other.likes &&
          recordedAt == other.recordedAt &&
          mapEquals(reactions, other.reactions);

  @override
  int get hashCode => Object.hash(
    downloads,
    likes,
    recordedAt,
    reactions == null
        ? null
        : Object.hashAllUnordered(reactions!.entries.map((e) => Object.hash(e.key, e.value))),
  );
}

/// Device-local likes, reaction choices, and short-lived optimistic/calibrated
/// count overlays until the next fresher `stats.json` snapshot arrives.
@immutable
class MarketEngagementState {
  const MarketEngagementState({
    this.loaded = false,
    this.likedTargets = const {},
    this.myReactions = const {},
    this.overrides = const {},
    this.pendingLikes = const {},
    this.pendingReactions = const {},
  });

  final bool loaded;
  final Set<String> likedTargets;
  final Map<String, List<String>> myReactions;
  final Map<String, ItemStatsOverride> overrides;
  final Set<String> pendingLikes;
  final Set<String> pendingReactions;

  bool isLiked(String target) => likedTargets.contains(target);

  List<String> reactionsFor(String target) => myReactions[target] ?? const [];

  bool isLikePending(String target) => pendingLikes.contains(target);

  bool isReactionsPending(String target) => pendingReactions.contains(target);

  /// Merges any unexpired local optimistic/server-calibrated count overlay on
  /// top of [snapshot].
  ItemEngagementStats resolve(
    String target,
    ItemEngagementStats? snapshot, {
    DateTime? snapshotGeneratedAt,
  }) {
    final base = snapshot ?? ItemEngagementStats.empty;
    final override = overrides[target];
    if (override == null) return base;
    if (snapshotGeneratedAt != null && snapshotGeneratedAt.isAfter(override.recordedAt)) {
      return base;
    }
    return base.copyWith(
      downloads: override.downloads,
      likes: override.likes,
      reactions: override.reactions,
    );
  }

  MarketEngagementState copyWith({
    bool? loaded,
    Set<String>? likedTargets,
    Map<String, List<String>>? myReactions,
    Map<String, ItemStatsOverride>? overrides,
    Set<String>? pendingLikes,
    Set<String>? pendingReactions,
  }) => MarketEngagementState(
    loaded: loaded ?? this.loaded,
    likedTargets: likedTargets == null ? this.likedTargets : Set<String>.unmodifiable(likedTargets),
    myReactions: myReactions == null ? this.myReactions : Map<String, List<String>>.unmodifiable(myReactions),
    overrides: overrides == null ? this.overrides : Map<String, ItemStatsOverride>.unmodifiable(overrides),
    pendingLikes: pendingLikes == null ? this.pendingLikes : Set<String>.unmodifiable(pendingLikes),
    pendingReactions: pendingReactions == null ? this.pendingReactions : Set<String>.unmodifiable(pendingReactions),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MarketEngagementState &&
          loaded == other.loaded &&
          setEquals(likedTargets, other.likedTargets) &&
          _reactionSelectionsEqual(myReactions, other.myReactions) &&
          mapEquals(overrides, other.overrides) &&
          setEquals(pendingLikes, other.pendingLikes) &&
          setEquals(pendingReactions, other.pendingReactions);

  @override
  int get hashCode => Object.hash(
    loaded,
    Object.hashAllUnordered(likedTargets),
    Object.hashAllUnordered(myReactions.entries.map((e) => Object.hash(e.key, Object.hashAll(e.value)))),
    Object.hashAllUnordered(overrides.entries.map((e) => Object.hash(e.key, e.value))),
    Object.hashAllUnordered(pendingLikes),
    Object.hashAllUnordered(pendingReactions),
  );
}

bool _reactionSelectionsEqual(Map<String, List<String>> a, Map<String, List<String>> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (other == null || !listEquals(entry.value, other)) return false;
  }
  return true;
}

class MarketEngagementController extends Notifier<MarketEngagementState> {
  late Future<void> _loadFuture;
  Future<void> _writes = Future<void>.value();
  final Set<String> _touchedLikes = {};
  final Set<String> _touchedReactions = {};

  @override
  MarketEngagementState build() {
    _touchedLikes.clear();
    _touchedReactions.clear();
    _loadFuture = _load();
    return const MarketEngagementState();
  }

  /// Resolves once persisted local likes & reactions have been read.
  Future<void> ensureLoaded() => _loadFuture;

  DateTime _now() => ref.read(marketStatsClockProvider)();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final raw = prefs.getString(marketEngagementMeKey);
      if (raw == null) {
        state = state.copyWith(loaded: true);
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        state = state.copyWith(loaded: true);
        return;
      }
      final persistedLikes = <String>{};
      if (decoded['likes'] case final List<Object?> likes) {
        for (final item in likes) {
          if (item is String && item.isNotEmpty) persistedLikes.add(item);
        }
      }
      final persistedReactions = <String, List<String>>{};
      if (decoded['reactions'] case final Map<Object?, Object?> reactions) {
        for (final entry in reactions.entries) {
          final key = entry.key;
          final value = entry.value;
          if (key is! String || value is! List) continue;
          final clean = sanitizeMarketReactions(value.whereType<String>());
          if (clean.isNotEmpty) persistedReactions[key] = clean;
        }
      }
      // Merge without clobbering any targets already modified during this session.
      final mergedLikes = <String>{
        for (final t in persistedLikes)
          if (!_touchedLikes.contains(t)) t,
        ...state.likedTargets,
      };
      final mergedReactions = <String, List<String>>{
        for (final entry in persistedReactions.entries)
          if (!_touchedReactions.contains(entry.key)) entry.key: entry.value,
        ...state.myReactions,
      };
      state = state.copyWith(
        loaded: true,
        likedTargets: mergedLikes,
        myReactions: mergedReactions,
      );
    } catch (_) {
      if (ref.mounted) state = state.copyWith(loaded: true);
    }
  }

  Future<void> _persist() {
    final likes = state.likedTargets.toList(growable: false)..sort();
    final reactions = <String, List<String>>{
      for (final entry in state.myReactions.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };
    final payload = jsonEncode({'v': 1, 'likes': likes, 'reactions': reactions});
    return _writes = _writes.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(marketEngagementMeKey, payload);
      } catch (_) {}
    });
  }

  ItemEngagementStats _currentStats(String target, ItemEngagementStats? provided) {
    final snapshot = ref.read(marketStatsProvider).value;
    return state.resolve(
      target,
      provided ?? snapshot?.statsForTarget(target),
      snapshotGeneratedAt: snapshot?.generatedAt,
    );
  }

  /// Optimistically toggles the like on [target], syncs via `PUT /api/market/v1/like`,
  /// calibrates with server counts on success, or rolls back and throws
  /// [MarketApiException] on failure.
  Future<void> toggleLike(String target, {ItemEngagementStats? currentStats}) async {
    await _loadFuture;
    if (!ref.mounted || state.pendingLikes.contains(target)) return;

    final wasLiked = state.isLiked(target);
    final nextLiked = !wasLiked;
    final effective = _currentStats(target, currentStats);
    final prevOverride = state.overrides[target];
    final optimisticLikes = max(0, effective.likes + (nextLiked ? 1 : -1));
    final now = _now();

    _touchedLikes.add(target);
    final nextLikes = {...state.likedTargets};
    if (nextLiked) {
      nextLikes.add(target);
    } else {
      nextLikes.remove(target);
    }
    final nextOverrides = {
      ...state.overrides,
      target: (prevOverride ?? ItemStatsOverride(recordedAt: now)).copyWith(
        likes: optimisticLikes,
        recordedAt: now,
      ),
    };
    state = state.copyWith(
      likedTargets: nextLikes,
      overrides: nextOverrides,
      pendingLikes: {...state.pendingLikes, target},
    );

    try {
      final identity = await ref.read(marketVoterIdentityProvider.future);
      final response = await ref.read(marketApiClientProvider).putLike(
        identity,
        target: target,
        liked: nextLiked,
      );
      if (!ref.mounted) return;
      final confirmedLikes = {...state.likedTargets};
      if (response.liked) {
        confirmedLikes.add(target);
      } else {
        confirmedLikes.remove(target);
      }
      final confirmedOverrides = {
        ...state.overrides,
        target: (state.overrides[target] ?? ItemStatsOverride(recordedAt: _now())).copyWith(
          downloads: response.downloads,
          likes: response.likes,
          recordedAt: _now(),
        ),
      };
      state = state.copyWith(
        likedTargets: confirmedLikes,
        overrides: confirmedOverrides,
        pendingLikes: {...state.pendingLikes}..remove(target),
      );
      await _persist();
    } on Object catch (error) {
      if (ref.mounted) {
        final rolledBackLikes = {...state.likedTargets};
        if (wasLiked) {
          rolledBackLikes.add(target);
        } else {
          rolledBackLikes.remove(target);
        }
        final rolledBackOverrides = {...state.overrides};
        if (prevOverride == null) {
          rolledBackOverrides.remove(target);
        } else {
          rolledBackOverrides[target] = prevOverride;
        }
        state = state.copyWith(
          likedTargets: rolledBackLikes,
          overrides: rolledBackOverrides,
          pendingLikes: {...state.pendingLikes}..remove(target),
        );
      }
      if (error is MarketApiException) rethrow;
      throw const MarketApiException(MarketApiErrorKind.offline, code: 'toggle_like_failed');
    }
  }

  /// Optimistically updates reaction tags (0..2 whitelisted tags) on [target],
  /// syncs via `PUT /api/market/v1/reactions`, calibrates with server counts,
  /// or rolls back and throws [MarketApiException] on failure.
  Future<void> setReactions(String target, List<String> tags, {ItemEngagementStats? currentStats}) async {
    await _loadFuture;
    if (!ref.mounted || state.pendingReactions.contains(target)) return;

    final nextTags = sanitizeMarketReactions(tags);
    final prevTags = state.reactionsFor(target);
    if (listEquals(prevTags, nextTags)) return;

    final effective = _currentStats(target, currentStats);
    final prevOverride = state.overrides[target];
    final optimisticCounts = <String, int>{...effective.reactions};
    for (final removed in prevTags) {
      if (nextTags.contains(removed)) continue;
      final nextCount = (optimisticCounts[removed] ?? 0) - 1;
      if (nextCount <= 0) {
        optimisticCounts.remove(removed);
      } else {
        optimisticCounts[removed] = nextCount;
      }
    }
    for (final added in nextTags) {
      if (prevTags.contains(added)) continue;
      optimisticCounts[added] = (optimisticCounts[added] ?? 0) + 1;
    }

    final now = _now();
    _touchedReactions.add(target);
    final nextMyReactions = {...state.myReactions};
    if (nextTags.isEmpty) {
      nextMyReactions.remove(target);
    } else {
      nextMyReactions[target] = nextTags;
    }
    final nextOverrides = {
      ...state.overrides,
      target: (prevOverride ?? ItemStatsOverride(recordedAt: now)).copyWith(
        reactions: optimisticCounts,
        recordedAt: now,
      ),
    };
    state = state.copyWith(
      myReactions: nextMyReactions,
      overrides: nextOverrides,
      pendingReactions: {...state.pendingReactions, target},
    );

    try {
      final identity = await ref.read(marketVoterIdentityProvider.future);
      final response = await ref.read(marketApiClientProvider).putReactions(
        identity,
        target: target,
        tags: nextTags,
      );
      if (!ref.mounted) return;
      final confirmedMyReactions = {...state.myReactions};
      if (response.tags.isEmpty) {
        confirmedMyReactions.remove(target);
      } else {
        confirmedMyReactions[target] = response.tags;
      }
      final confirmedOverrides = {
        ...state.overrides,
        target: (state.overrides[target] ?? ItemStatsOverride(recordedAt: _now())).copyWith(
          reactions: response.reactions,
          recordedAt: _now(),
        ),
      };
      state = state.copyWith(
        myReactions: confirmedMyReactions,
        overrides: confirmedOverrides,
        pendingReactions: {...state.pendingReactions}..remove(target),
      );
      await _persist();
    } on Object catch (error) {
      if (ref.mounted) {
        final rolledBackMyReactions = {...state.myReactions};
        if (prevTags.isEmpty) {
          rolledBackMyReactions.remove(target);
        } else {
          rolledBackMyReactions[target] = prevTags;
        }
        final rolledBackOverrides = {...state.overrides};
        if (prevOverride == null) {
          rolledBackOverrides.remove(target);
        } else {
          rolledBackOverrides[target] = prevOverride;
        }
        state = state.copyWith(
          myReactions: rolledBackMyReactions,
          overrides: rolledBackOverrides,
          pendingReactions: {...state.pendingReactions}..remove(target),
        );
      }
      if (error is MarketApiException) rethrow;
      throw const MarketApiException(MarketApiErrorKind.offline, code: 'set_reactions_failed');
    }
  }

  /// Checks whether anonymous telemetry is currently enabled in user settings.
  Future<bool> _isAnonymousStatsEnabled() async {
    final usage = ref.read(usageStatsProvider);
    if (usage.loaded) return usage.enabled;
    if (!usage.enabled) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(UsageStatsController.enabledKey) ?? usage.enabled;
    } catch (_) {
      return usage.enabled;
    }
  }

  /// Fire-and-forget install report (`POST /api/market/v1/install`).
  /// Respects the anonymous usage statistics opt-out toggle and never throws.
  Future<void> reportInstall(String target) async {
    try {
      if (!await _isAnonymousStatsEnabled()) return;
      if (!ref.mounted) return;
      final identity = await ref.read(marketVoterIdentityProvider.future);
      if (!ref.mounted) return;
      final response = await ref.read(marketApiClientProvider).postInstall(identity, target: target);
      if (!ref.mounted) return;
      final now = _now();
      state = state.copyWith(
        overrides: {
          ...state.overrides,
          target: (state.overrides[target] ?? ItemStatsOverride(recordedAt: now)).copyWith(
            downloads: response.downloads,
            likes: response.likes,
            recordedAt: now,
          ),
        },
      );
    } on Object {
      // Never propagate telemetry errors into install flows.
    }
  }

  /// Low-frequency on-demand sync with `GET /api/market/v1/me`.
  /// Returns true on success and degrades silently when offline.
  Future<bool> syncMyEngagement() async {
    try {
      await _loadFuture;
      if (!ref.mounted) return false;
      final identity = await ref.read(marketVoterIdentityProvider.future);
      if (!ref.mounted) return false;
      final me = await ref.read(marketApiClientProvider).getMe(identity);
      if (!ref.mounted) return false;
      state = state.copyWith(
        loaded: true,
        likedTargets: me.likes,
        myReactions: me.reactions,
      );
      await _persist();
      return true;
    } on Object {
      return false;
    }
  }
}

final marketEngagementProvider = NotifierProvider<MarketEngagementController, MarketEngagementState>(
  MarketEngagementController.new,
);

/// Effective engagement stats for a single target (`plugin:<pkg>` or
/// `workshop:<kind>/<id>`), combining the latest `stats.json` snapshot with
/// any local optimistic or server-calibrated mutations.
final marketItemStatsProvider = Provider.family<ItemEngagementStats, String>((ref, target) {
  final snapshot = ref.watch(marketStatsProvider).value;
  final base = snapshot?.statsForTarget(target);
  return ref.watch(
    marketEngagementProvider.select(
      (engagement) => engagement.resolve(target, base, snapshotGeneratedAt: snapshot?.generatedAt),
    ),
  );
});

// ── Shared sort order & generic engagement sorter ────────────────────────────

/// Sort orders shared across the plugin market and the Creative Workshop.
enum MarketSort { defaultOrder, trending, downloads, likes, newest }

/// Sorts [items] stably by [sort] using [statsOf], [dateOf], and optional
/// [fallbackScoreOf]. Ties always fall back to the original input order.
List<T> sortByEngagement<T>(
  List<T> items,
  MarketSort sort, {
  required ItemEngagementStats? Function(T item) statsOf,
  DateTime? Function(T item)? dateOf,
  num? Function(T item)? fallbackScoreOf,
}) {
  if (sort == MarketSort.defaultOrder || items.length < 2) {
    return List<T>.of(items);
  }
  final indexed = [
    for (var i = 0; i < items.length; i++)
      (
        index: i,
        item: items[i],
        stats: statsOf(items[i]) ?? ItemEngagementStats.empty,
        date: dateOf?.call(items[i]),
        fallback: fallbackScoreOf?.call(items[i]),
      ),
  ];

  int compareFallback(num? a, num? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return b.compareTo(a);
  }

  indexed.sort((a, b) {
    final cmp = switch (sort) {
      MarketSort.defaultOrder => 0,
      MarketSort.trending => () {
        final byScore = b.stats.recentScore.compareTo(a.stats.recentScore);
        if (byScore != 0) return byScore;
        final byLikes = b.stats.likes.compareTo(a.stats.likes);
        if (byLikes != 0) return byLikes;
        final byDownloads = b.stats.downloads.compareTo(a.stats.downloads);
        if (byDownloads != 0) return byDownloads;
        return compareFallback(a.fallback, b.fallback);
      }(),
      MarketSort.downloads => () {
        final byDownloads = b.stats.downloads.compareTo(a.stats.downloads);
        if (byDownloads != 0) return byDownloads;
        return compareFallback(a.fallback, b.fallback);
      }(),
      MarketSort.likes => () {
        final byLikes = b.stats.likes.compareTo(a.stats.likes);
        if (byLikes != 0) return byLikes;
        return compareFallback(a.fallback, b.fallback);
      }(),
      MarketSort.newest => () {
        final da = a.date;
        final db = b.date;
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return db.compareTo(da);
      }(),
    };
    return cmp != 0 ? cmp : a.index.compareTo(b.index);
  });

  return [for (final entry in indexed) entry.item];
}
