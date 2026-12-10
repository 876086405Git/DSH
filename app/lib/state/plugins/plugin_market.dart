part of '../plugins_state.dart';

// ── Community market sources ─────────────────────────────────────────────────

/// Built-in third-party discovery sources shown under 「社区目录」.
enum CommunityMarketSourceId { dshMarketPro, dshfind }

/// One community discovery source and its ordered fallback mirrors.
class CommunityMarketSource {
  const CommunityMarketSource({
    required this.id,
    required this.storageKey,
    required this.urls,
  });

  final CommunityMarketSourceId id;

  /// Stable id persisted in SharedPreferences and used for cache filenames.
  final String storageKey;

  /// Primary index URL followed by mirrors tried in order on failure.
  final List<Uri> urls;

  Uri get canonicalUrl => urls.first;

  CommunityMarketSource get alternate => id == CommunityMarketSourceId.dshMarketPro ? dshfind : dshMarketPro;

  static final dshMarketPro = CommunityMarketSource(
    id: CommunityMarketSourceId.dshMarketPro,
    storageKey: 'dsh-market-pro',
    urls: [
      Uri.parse(dshMarketProIndexUrl),
      Uri.parse('https://fastly.jsdelivr.net/gh/bruc3van/awesome-dsh-plugin-pro@main/data/dsh-market-index.json'),
      Uri.parse('https://cdn.jsdelivr.net/gh/bruc3van/awesome-dsh-plugin-pro@main/data/dsh-market-index.json'),
      Uri.parse('https://bruc3van.com/dsh-plugins/index.json'),
    ],
  );

  static final dshfind = CommunityMarketSource(
    id: CommunityMarketSourceId.dshfind,
    storageKey: 'dshfind',
    urls: [Uri.parse(dshfindIndexUrl)],
  );

  static final List<CommunityMarketSource> presets = [dshMarketPro, dshfind];

  static CommunityMarketSource byId(CommunityMarketSourceId id) => switch (id) {
    CommunityMarketSourceId.dshMarketPro => dshMarketPro,
    CommunityMarketSourceId.dshfind => dshfind,
  };

  static CommunityMarketSource? fromStorageKey(String? key) => switch (key) {
    'dsh-market-pro' => dshMarketPro,
    'dshfind' => dshfind,
    _ => null,
  };
}

/// SharedPreferences key storing the user's chosen community discovery source.
const communityMarketSourceKey = 'market.community.source';

class CommunityMarketSourceController extends Notifier<CommunityMarketSource> {
  bool _selectedByUser = false;

  @override
  CommunityMarketSource build() {
    _selectedByUser = false;
    unawaited(_load());
    return CommunityMarketSource.dshMarketPro;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = CommunityMarketSource.fromStorageKey(prefs.getString(communityMarketSourceKey));
      if (saved != null && ref.mounted && !_selectedByUser && state.id != saved.id) {
        state = saved;
      }
    } catch (_) {
      // No preferences backend: stay on the default source for this run.
    }
  }

  Future<void> select(CommunityMarketSource source) async {
    _selectedByUser = true;
    if (state.id != source.id) state = source;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(communityMarketSourceKey, source.storageKey);
    } catch (_) {
      // In-memory selection still takes effect when preferences aren't writable.
    }
  }
}

final communityMarketSourceProvider = NotifierProvider<CommunityMarketSourceController, CommunityMarketSource>(
  CommunityMarketSourceController.new,
);

// ── Market index & file fetch ────────────────────────────────────────────────

typedef MarketIndexFetcher = Future<MarketIndex> Function(Uri url);

/// Thrown when the index could not be downloaded.
class MarketFetchException implements Exception {
  const MarketFetchException(this.message, {this.statusCode});
  final String message;

  /// The HTTP status when the server answered with something other than 200.
  final int? statusCode;

  @override
  String toString() => message;
}

/// GETs [url] and reads it in a background isolate (4–6 MiB for community indexes).
Future<MarketIndex> fetchMarketIndex(Uri url) async {
  final body = (await fetchMarketFile(url)).text!;
  return Isolate.run(() => parseMarketIndexText(body, url));
}

/// One market file and its ETag; [text] is null when the server answered
/// 304 to the [etag] sent (the copy that has it is current).
typedef MarketFile = ({String? text, String? etag});

typedef MarketFileFetcher = Future<MarketFile> Function(Uri url, {String? etag});

/// GETs [url], with `If-None-Match: [etag]` when given.
Future<MarketFile> fetchMarketFile(Uri url, {String? etag}) async {
  final http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'dsh-app';
  try {
    final request = await http.getUrl(url);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (etag != null) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (etag != null && response.statusCode == HttpStatus.notModified) {
      await response.drain<void>();
      return (text: null, etag: etag);
    }
    if (response.statusCode != HttpStatus.ok) {
      // The error page is unused; finally closes this request's client.
      throw MarketFetchException(appL10n.stateMarketHttpError(response.statusCode), statusCode: response.statusCode);
    }
    final text = await response
        .transform(utf8.decoder)
        .fold(StringBuffer(), (buffer, chunk) {
          if (buffer.length + chunk.length > 32 * 1024 * 1024) {
            throw MarketFetchException(appL10n.stateMarketTooLarge);
          }
          return buffer..write(chunk);
        })
        .timeout(const Duration(seconds: 60));
    return (text: text.toString(), etag: response.headers.value(HttpHeaders.etagHeader));
  } on SocketException {
    throw MarketFetchException(appL10n.stateMarketUnreachable);
  } on TimeoutException {
    throw MarketFetchException(appL10n.stateMarketTimeout);
  } on HttpException {
    throw MarketFetchException(appL10n.stateMarketInterrupted);
  } on TlsException {
    // The handshake or the certificate (HandshakeException, CertificateException):
    // a captive portal, a proxy or a wrong clock, never the catalog's format.
    throw MarketFetchException(appL10n.stateMarketInsecure);
  } on IOException {
    throw MarketFetchException(appL10n.stateMarketUnreachable);
  } on OSError {
    throw MarketFetchException(appL10n.stateMarketUnreachable);
  } finally {
    http.close(force: true);
  }
}

final marketIndexFetcherProvider = Provider<MarketIndexFetcher>((ref) => fetchMarketIndex);

// ── Community market file cache ──────────────────────────────────────────────

/// How long a community index copy on disk is used without asking the server.
const communityMarketFresh = Duration(hours: 6);

/// One cached community index on disk with its validator and mirror URL.
typedef CommunityMarketCopy = ({String text, String? etag, String? mirrorUrl, DateTime at});

/// Persists multi-megabyte community indexes outside SharedPreferences so cold
/// launch isn't slowed down by reading 4–6 MiB JSON blobs into preferences.
abstract interface class CommunityMarketCache {
  Future<CommunityMarketCopy?> read(CommunityMarketSourceId id);
  Future<void> write(CommunityMarketSourceId id, CommunityMarketCopy copy);
}

/// File-backed [CommunityMarketCache] under `<appSupport>/market/`.
/// Gracefully degrades to a no-op when path_provider isn't available (tests).
class FileCommunityMarketCache implements CommunityMarketCache {
  FileCommunityMarketCache({this.rootDir});

  final Future<Directory> Function()? rootDir;
  final Map<CommunityMarketSourceId, Future<void>> _writeQueues = {};
  int _writeSeq = 0;

  Future<Directory> _dir() async {
    final override = rootDir;
    if (override != null) return override();
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/market');
  }

  File _bodyFile(Directory dir, CommunityMarketSourceId id) =>
      File('${dir.path}/${CommunityMarketSource.byId(id).storageKey}.index.json');

  File _metaFile(Directory dir, CommunityMarketSourceId id) =>
      File('${dir.path}/${CommunityMarketSource.byId(id).storageKey}.meta.json');

  @override
  Future<CommunityMarketCopy?> read(CommunityMarketSourceId id) async {
    try {
      final dir = await _dir();
      final metaFile = _metaFile(dir, id);
      final bodyFile = _bodyFile(dir, id);
      if (!await metaFile.exists() || !await bodyFile.exists()) return null;
      final meta = jsonDecode(await metaFile.readAsString()) as Map<String, Object?>;
      final at = DateTime.parse(meta['at']! as String);
      final text = await bodyFile.readAsString();
      return (text: text, etag: meta['etag'] as String?, mirrorUrl: meta['mirrorUrl'] as String?, at: at);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(CommunityMarketSourceId id, CommunityMarketCopy copy) {
    final previous = _writeQueues[id] ?? Future<void>.value();
    final current = previous.then((_) => _writeSerialized(id, copy));
    _writeQueues[id] = current;
    current.whenComplete(() {
      if (identical(_writeQueues[id], current)) _writeQueues.remove(id);
    });
    return current;
  }

  Future<void> _writeSerialized(CommunityMarketSourceId id, CommunityMarketCopy copy) async {
    File? bodyTmp;
    File? metaTmp;
    try {
      final dir = await _dir();
      await dir.create(recursive: true);
      final seq = ++_writeSeq;
      final bodyTarget = _bodyFile(dir, id);
      bodyTmp = File('${bodyTarget.path}.tmp.$seq');
      await bodyTmp.writeAsString(copy.text);
      await bodyTmp.rename(bodyTarget.path);
      bodyTmp = null;

      final metaTarget = _metaFile(dir, id);
      metaTmp = File('${metaTarget.path}.tmp.$seq');
      await metaTmp.writeAsString(
        jsonEncode({'etag': copy.etag, 'mirrorUrl': copy.mirrorUrl, 'at': copy.at.toUtc().toIso8601String()}),
      );
      await metaTmp.rename(metaTarget.path);
      metaTmp = null;
    } catch (_) {
      // Missing plugin or disk failure: clean up temp files and let the next
      // session ask the network again.
      for (final tmp in [?bodyTmp, ?metaTmp]) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }
}

final communityMarketCacheProvider = Provider<CommunityMarketCache>((ref) => FileCommunityMarketCache());

/// Reads [source]: uses the disk copy while younger than [communityMarketFresh]
/// (unless [refresh]); else tries each mirror in [source.urls] in order with
/// `If-None-Match` when talking to the mirror that produced the cached ETag
/// (304 renews the copy); if every mirror fails, falls back to the disk copy
/// at any age.
Future<MarketCatalog> fetchCommunityMarket(
  CommunityMarketSource source, {
  MarketFileFetcher get = fetchMarketFile,
  CommunityMarketCache? cache,
  bool refresh = false,
  DateTime Function()? now,
}) async {
  final clock = now ?? DateTime.now;
  var cached = await cache?.read(source.id);

  Future<MarketCatalog> parse(String text, Uri url) async =>
      MarketCatalog(await Isolate.run(() => parseMarketIndexText(text, url)));

  Uri originFor(CommunityMarketCopy c) =>
      c.mirrorUrl == null ? source.canonicalUrl : (Uri.tryParse(c.mirrorUrl!) ?? source.canonicalUrl);

  if (cached != null && !refresh && clock().difference(cached.at) < communityMarketFresh) {
    try {
      return await parse(cached.text, originFor(cached));
    } on MarketIndexException {
      // Corrupt cached body: drop it so we don't send its ETag and receive 304.
      cached = null;
    }
  }

  Object? failure;
  for (final url in source.urls) {
    try {
      final tag = cached != null && (cached.mirrorUrl == null || cached.mirrorUrl == url.toString())
          ? cached.etag
          : null;
      var file = await get(url, etag: tag);
      String text;
      MarketCatalog catalog;
      if (file.text == null) {
        try {
          text = cached!.text;
          catalog = await parse(text, url);
        } on MarketIndexException {
          // 304 pointed at a corrupt local body: refetch unconditionally once.
          cached = null;
          file = await get(url);
          final freshText = file.text;
          if (freshText == null) {
            throw MarketFetchException(appL10n.stateMarketUnreachable);
          }
          text = freshText;
          catalog = await parse(text, url);
        }
      } else {
        text = file.text!;
        catalog = await parse(text, url);
      }
      await cache?.write(source.id, (text: text, etag: file.etag, mirrorUrl: url.toString(), at: clock()));
      return catalog;
    } on Object catch (error) {
      failure = error;
    }
  }
  if (cached != null) {
    try {
      return await parse(cached.text, originFor(cached));
    } on MarketIndexException {
      // Fall through to network failure.
    }
  }
  throw failure!;
}

typedef CommunityMarketFetcher = Future<MarketCatalog> Function(CommunityMarketSource source, {bool refresh});

/// First read of a source may use the disk copy; re-reading the same source
/// (pull to refresh or 重试 invalidating [marketCatalogProvider]) forces ETag
/// revalidation. Switching between sources stays cache-friendly.
final communityMarketFetcherProvider = Provider<CommunityMarketFetcher>((ref) {
  final indexFetcher = ref.watch(marketIndexFetcherProvider);
  final fileFetcher = ref.watch(marketFileFetcherProvider);
  final cache = ref.watch(communityMarketCacheProvider);
  CommunityMarketSourceId? lastSource;
  return (source, {bool refresh = false}) async {
    final force = refresh || lastSource == source.id;
    lastSource = source.id;
    if (!identical(indexFetcher, fetchMarketIndex)) {
      Object? failure;
      for (final url in source.urls) {
        try {
          return MarketCatalog(await indexFetcher(url));
        } on Object catch (error) {
          failure = error;
        }
      }
      throw failure!;
    }
    return fetchCommunityMarket(source, get: fileFetcher, cache: cache, refresh: force);
  };
});

// ── Labels & entries ─────────────────────────────────────────────────────────

final _starsBucketLabel = RegExp(r'^stars-\d+$');
const _sourceBucketLabels = {'npm', 'git'};

/// Third-party indexes (such as DSH Market Pro) emit star-count buckets
/// (`stars-100`, `stars-1000`) and redundant source-type buckets (`npm`, `git`).
bool isNoisyMarketLabel(String id) => _starsBucketLabel.hasMatch(id) || _sourceBucketLabels.contains(id);

/// One market entry with what the list needs precomputed.
class MarketEntry {
  MarketEntry(
    this.plugin, {
    required this.webOnly,
    required this.categoryTitle,
    this.category,
    this.labels = const [],
    this.listing,
  }) : haystack = _haystack(plugin, category, labels, listing),
       featured = plugin.labels.contains('featured');

  final MarketPlugin plugin;

  /// Likely only affects the DSH web UI ([isWebOnlyPlugin]).
  final bool webOnly;
  final bool featured;
  final String? categoryTitle;

  /// Keep the declaration so a cached entry can follow the current UI locale.
  /// [categoryTitle] remains the fallback for callers with only a plain label.
  final MarketDeclaration? category;

  /// Declared labels attached to [plugin], in index order.
  final List<MarketDeclaration> labels;

  /// Non-noise labels for display (strips `stars-*` and `npm`/`git` buckets).
  List<MarketDeclaration> get visibleLabels => [
    for (final label in labels)
      if (!isNoisyMarketLabel(label.id)) label,
  ];

  /// Whether the latest version installs directly from a Git repository.
  bool get isGitSource => plugin.latest.source is MarketGitSource;

  String? categoryTitleIn(String locale) => category?.title.resolve(locale) ?? categoryTitle;

  /// The official sidecar's word on the pinned version; null outside the
  /// official index or when the sidecar doesn't list it.
  final DshGoListing? listing;

  /// Lowercased name, titles, descriptions, category, labels, features,
  /// keywords and author.
  final String haystack;

  String get name => plugin.name;

  /// The official section it is listed under, if any.
  MarketSection? get section => switch (listing) {
    DshGoListing(tier: MarketTier.official) => MarketSection.official,
    final listing? when listing.isAdapted => MarketSection.adapted,
    _ => null,
  };

  /// The sidecar's title in [locale], else the index's.
  String title([String locale = 'zh']) => listing?.title?.resolve(locale) ?? plugin.displayTitle(locale);

  /// The sidecar's summary in [locale], else the index's description.
  String? summary([String locale = 'zh']) => listing?.summary?.resolve(locale) ?? plugin.displayDescription(locale);

  static String _haystack(
    MarketPlugin p,
    MarketDeclaration? category,
    List<MarketDeclaration> labels,
    DshGoListing? listing,
  ) => [
    p.name,
    ...?p.title?.all,
    ...?p.description?.all,
    ...?listing?.title?.all,
    ...?listing?.summary?.all,
    ...?category?.title.all,
    for (final label in labels) ...[label.id, ...label.title.all],
    ...?listing?.features,
    ...p.keywords,
    ?p.author,
  ].join('\n').toLowerCase();

  /// Every whitespace-separated term is a substring (works for Chinese
  /// without tokenizing: "小说 写作" matches "小说创作…写作").
  bool matches(List<String> terms) => terms.every(haystack.contains);
}

/// The two curated tiers inside the official index.
enum MarketSection { official, adapted }

/// The fetched index plus derived entries.
class MarketCatalog {
  /// [listings] (the official sidecar) apply to the version the index pins;
  /// one written for another version is ignored.
  MarketCatalog(this.index, {Map<String, DshGoListing> listings = const {}})
    : entries = [
        for (final plugin in index.plugins)
          MarketEntry(
            plugin,
            webOnly: isWebOnlyPlugin(plugin, index),
            categoryTitle: index.categories[plugin.category]?.title.resolve('zh'),
            category: index.categories[plugin.category],
            labels: [
              for (final id in plugin.labels) ?index.labels[id],
            ],
            listing: listings[plugin.name]?.version == plugin.latest.version ? listings[plugin.name] : null,
          ),
      ];

  MarketCatalog._(this.index, this.entries);

  /// [all] with [official]'s entry in place of its own for the same package
  /// (the pinned version and its risk), and the official entries [all]
  /// doesn't have added at the end. Keeps [all]'s declarations first and
  /// appends any official-only category/label declarations.
  factory MarketCatalog.merged(MarketCatalog all, MarketCatalog official) {
    final listed = {for (final e in all.entries) e.name};
    final entries = [
      for (final e in all.entries) official.byName[e.name] ?? e,
      for (final e in official.entries)
        if (!listed.contains(e.name)) e,
    ];
    final categories = {
      ...all.index.categories,
      for (final e in official.index.categories.entries)
        if (!all.index.categories.containsKey(e.key)) e.key: e.value,
    };
    final labels = {
      ...all.index.labels,
      for (final e in official.index.labels.entries)
        if (!all.index.labels.containsKey(e.key)) e.key: e.value,
    };
    return MarketCatalog._(
      MarketIndex(
        url: all.index.url,
        title: all.index.title,
        description: all.index.description,
        categories: categories,
        labels: labels,
        sortKeys: all.index.sortKeys,
        plugins: [for (final e in entries) e.plugin],
        issues: all.index.issues,
      ),
      entries,
    );
  }

  final MarketIndex index;
  final List<MarketEntry> entries;

  late final Map<String, MarketEntry> byName = {for (final e in entries) e.name: e};

  /// Declared categories that have at least one entry, in index order.
  late final List<MarketDeclaration> categories = [
    for (final declaration in index.categories.values)
      if (entries.any((e) => e.plugin.category == declaration.id)) declaration,
  ];

  /// Declared labels that have at least one entry, in index order.
  late final List<MarketDeclaration> labels = [
    for (final declaration in index.labels.values)
      if (entries.any((e) => e.plugin.labels.contains(declaration.id))) declaration,
  ];
}

/// Fetched once per app session (backed by disk cache); `ref.invalidate` reloads.
final marketCatalogProvider = FutureProvider<MarketCatalog>((ref) {
  final source = ref.watch(communityMarketSourceProvider);
  return ref.watch(communityMarketFetcherProvider)(source);
}, retry: (_, _) => null);

// ── Official index ───────────────────────────────────────────────────────────

/// The official market (docs/design/plugin-market.md): a format-1 index with
/// one pinned version per plugin, and the DSH Go sidecar (`dsh-go.json`)
/// beside it, read from [officialMarketBases]. Wherever it was read, the
/// index is the Worker's (this URL resolves its links).
const officialIndexUrl = 'https://go.chimneys.ai/market/index.json';

/// Where both files are read, in turn: the public bucket the Worker's cron
/// writes (no Worker request), then the Worker.
const officialMarketBases = ['https://dl.chimneys.ai/market/', 'https://go.chimneys.ai/market/'];

/// How long the copy on the phone is used without asking the server.
const officialMarketFresh = Duration(hours: 6);

const _officialCopyKey = 'market.official';

typedef OfficialMarketFetcher = Future<MarketCatalog> Function();

bool _notPublished(Object? error) => error is MarketFetchException && error.statusCode == 404;

/// The last official catalog that read well, kept between sessions.
typedef _OfficialCopy = ({String index, String? indexTag, String sidecar, String? sidecarTag, DateTime at});

Future<_OfficialCopy?> _readOfficialCopy() async {
  try {
    final json =
        jsonDecode((await SharedPreferences.getInstance()).getString(_officialCopyKey)!) as Map<String, Object?>;
    return (
      index: json['index']! as String,
      indexTag: json['indexTag'] as String?,
      sidecar: json['sidecar']! as String,
      sidecarTag: json['sidecarTag'] as String?,
      at: DateTime.parse(json['at']! as String),
    );
  } catch (_) {
    return null; // none yet, or unreadable: as if none
  }
}

Future<void> _writeOfficialCopy(_OfficialCopy copy) async {
  try {
    await (await SharedPreferences.getInstance()).setString(
      _officialCopyKey,
      jsonEncode({
        'index': copy.index,
        'indexTag': copy.indexTag,
        'sidecar': copy.sidecar,
        'sidecarTag': copy.sidecarTag,
        'at': copy.at.toUtc().toIso8601String(),
      }),
    );
  } catch (_) {
    // No preferences (tests without a mock): the next session asks again.
  }
}

Future<MarketCatalog> _officialCatalog(String index, MarketSidecar sidecar) async {
  final url = Uri.parse(officialIndexUrl);
  return MarketCatalog(await Isolate.run(() => parseMarketIndexText(index, url)), listings: sidecar.plugins);
}

/// Both files from [base]. A sidecar that is missing or not schema 1 leaves
/// the plugins without a tier; one that can't be fetched fails the read, so a
/// network problem doesn't pass for 暂无. The pair is kept when every plugin
/// has its listing for the pinned version (the edge may briefly serve one
/// file newer than the other).
Future<MarketCatalog> _readOfficial(String base, MarketFileFetcher get, _OfficialCopy? copy) async {
  final sidecarFile = get(Uri.parse('${base}dsh-go.json'), etag: copy?.sidecarTag);
  unawaited(sidecarFile.then((_) {}, onError: (Object _) {}));
  final indexFile = await get(Uri.parse('${base}index.json'), etag: copy?.indexTag);
  final index = indexFile.text ?? copy!.index;
  String? sidecarText;
  String? sidecarTag;
  var sidecar = MarketSidecar.empty;
  try {
    final file = await sidecarFile;
    sidecarText = file.text ?? copy!.sidecar;
    sidecarTag = file.etag;
    sidecar = parseMarketSidecarText(sidecarText);
  } on MarketIndexException {
    sidecarText = null;
  } on MarketFetchException catch (error) {
    if (!_notPublished(error)) rethrow;
  }
  final catalog = await _officialCatalog(index, sidecar);
  if (sidecarText != null && catalog.entries.every((e) => e.listing != null)) {
    await _writeOfficialCopy((
      index: index,
      indexTag: indexFile.etag,
      sidecar: sidecarText,
      sidecarTag: sidecarTag,
      at: DateTime.now(),
    ));
  }
  return catalog;
}

/// The official catalog: the copy on the phone while it is younger than
/// [officialMarketFresh] (unless [refresh]); else both files from the first
/// of [officialMarketBases] that serves them, sending the copy's ETags (304:
/// still current); else, offline, the copy at any age. Without a copy, an
/// index published nowhere (404) is an empty market and other failures fail.
Future<MarketCatalog> fetchOfficialMarket({MarketFileFetcher get = fetchMarketFile, bool refresh = false}) async {
  final copy = await _readOfficialCopy();
  if (copy != null && !refresh && DateTime.now().difference(copy.at) < officialMarketFresh) {
    return _officialCatalog(copy.index, parseMarketSidecarText(copy.sidecar));
  }
  Object? failure;
  for (final base in officialMarketBases) {
    try {
      return await _readOfficial(base, get, copy);
    } on Object catch (error) {
      failure = error;
    }
  }
  if (copy != null) return _officialCatalog(copy.index, parseMarketSidecarText(copy.sidecar));
  if (_notPublished(failure)) {
    return MarketCatalog(MarketIndex(url: Uri.parse(officialIndexUrl), title: LocalizedText.plain('go.chimneys.ai')));
  }
  throw failure!;
}

/// The first read in a session may use the copy on the phone; any later one
/// is a pull to refresh or 重试 (both invalidate [officialMarketProvider]) and
/// asks the server.
final officialMarketFetcherProvider = Provider<OfficialMarketFetcher>((ref) {
  final get = ref.watch(marketFileFetcherProvider);
  var reads = 0;
  return () => fetchOfficialMarket(get: get, refresh: reads++ > 0);
});

final marketFileFetcherProvider = Provider<MarketFileFetcher>((ref) => fetchMarketFile);

/// Read once per app session (the copy on the phone may answer:
/// [fetchOfficialMarket]); the chat's 生成 entry reads it too (the media
/// plugin it offers).
final officialMarketProvider = FutureProvider<MarketCatalog>(
  (ref) => ref.watch(officialMarketFetcherProvider)(),
  retry: (_, _) => null,
);

/// Community directory with the official entries merged in (so pinned versions
/// and risk flags win for packages listed in both); community alone while the
/// official index loads or if it failed.
final marketAllProvider = Provider<AsyncValue<MarketCatalog>>((ref) {
  final official = ref.watch(officialMarketProvider).value;
  return ref
      .watch(marketCatalogProvider)
      .whenData((all) => official == null ? all : MarketCatalog.merged(all, official));
});

/// [section]'s entries passing [filter], in index or [filter.sort] order.
List<MarketEntry> marketSection(
  MarketCatalog official,
  MarketSection section,
  MarketFilter filter, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) => filterOfficialMarket(
  official,
  filter.copyWith(
    scope: section == MarketSection.official ? OfficialMarketScope.official : OfficialMarketScope.adapted,
  ),
  stats: stats,
  engagement: engagement,
);

/// The app's own version, for `dshGo.minApp`.
final appVersionProvider = Provider<AppVersion>((ref) => AppVersion.tryParse(AppInfo.version)!);

/// The version [entry] needs when this app is older: it shows but doesn't
/// install. Null when it can be installed.
AppVersion? marketNeedsApp(MarketEntry entry, AppVersion app) {
  final min = entry.listing?.minApp;
  return min != null && min.isNewerThan(app) ? min : null;
}

/// [installed] (the host's copy of [entry]'s package) is a withdrawn version.
bool marketBlockedInstall(MarketEntry entry, PluginBundle? installed) {
  final version = installed?.version;
  return version != null &&
      (installed!.installed || installed.availability == 'profile') &&
      (entry.listing?.blockedVersions.contains(version) ?? false);
}

typedef NpmIntegrityReader = Future<String?> Function(String name, String version);

/// What npm reports as `dist.integrity` for `name@version` (the public
/// registry, then npmmirror); null when neither answers in time.
///
/// The host can't be asked: `pluginManager/inspect` and the install result
/// carry no integrity, and pnpm checks the tarball against whichever
/// registry the host uses without saying what it saw. So this proves the
/// registry serves the version the market checked, not the host's download.
final npmIntegrityProvider = Provider<NpmIntegrityReader>((ref) {
  final net = ref.watch(shareNetProvider);
  return (name, version) async =>
      (await net.npmFacts(name, version).timeout(const Duration(seconds: 10), onTimeout: () => null))?.integrity;
});

/// [entry]'s pinned `name@version`; an npm entry the sidecar gives an
/// integrity for is checked against the registry before pnpm runs.
PluginInstallRequest marketInstallRequest(MarketEntry entry, {bool replace = false}) {
  final plugin = entry.plugin;
  final latest = plugin.latest;
  final target = latest.installTarget(plugin.name);
  final integrity = latest.source is MarketNpmSource ? entry.listing?.integrity : null;
  return PluginInstallRequest(
    name: plugin.name,
    spec: target.spec,
    registry: target.registry,
    title: entry.title(AppLocale.current.languageCode),
    published: latest.published,
    replaceInstalled: replace,
    integrity: integrity == null ? null : (version: latest.version, integrity: integrity),
  );
}

const _webOnlyCategoryIds = {'ui', 'skin', 'skins', 'theme', 'themes', 'client', 'clients', 'web', 'webui', 'web-ui'};
final _webOnlyCategoryTitle = RegExp(r'\b(?:ui|themes?|skins?|panels?|clients?|appearance)\b', caseSensitive: false);
final _webOnlyName = RegExp(r'(?:client-ui|web-ui|webui|(?:^|[-/])(?:themes?|skins?)(?:-|$))');

/// Heuristic for "only changes the DSH web UI or is a separate client".
///
/// Format 1 has no surface field, so this reads what indexes do carry:
/// * the category id: dshfind `ui` (Panels & Views), `skin` (Skins & Themes),
///   `client` (Clients, e.g. dsh-TUI); awesome-dsh-plugin `ui`, `theme`;
/// * otherwise the category's English title (UI / theme / skin / panel /
///   client / appearance), for other indexes (e.g. DSH Market Pro `ui-experience`);
/// * for uncategorized entries, package names like `dsh-client-ui-*`,
///   `*-web-ui`, `*-theme`, `skin-*`.
/// Such plugins load into DSH's web profile but do nothing for this app's
/// native chat; they are hidden by default behind 「显示网页版插件」.
bool isWebOnlyPlugin(MarketPlugin plugin, MarketIndex index) {
  final category = plugin.category;
  if (category != null) {
    if (_webOnlyCategoryIds.contains(category.toLowerCase())) return true;
    final title = index.categories[category]?.title;
    if (title != null && _webOnlyCategoryTitle.hasMatch(title.values['en'] ?? title.resolve('en'))) {
      return true;
    }
  }
  return _webOnlyName.hasMatch(plugin.name);
}

// ── Views, filters & facets ──────────────────────────────────────────────────

/// The two independent views inside 「插件市场」.
enum MarketView { official, community }

/// Scope filter inside 「DSH Go 市场」.
enum OfficialMarketScope { all, official, adapted }

/// Search box, scope, category chip, multi-select tags, sort order and web-only switch.
class MarketFilter {
  const MarketFilter({
    this.query = '',
    this.category,
    this.tags = const {},
    this.showWebOnly = false,
    this.scope = OfficialMarketScope.all,
    this.sort = MarketSort.defaultOrder,
  });

  final String query;

  /// Category id; null = all.
  final String? category;

  /// Selected tag/label ids; empty = no tag filter.
  final Set<String> tags;

  final bool showWebOnly;

  /// Scope within the official market view.
  final OfficialMarketScope scope;

  /// Sort order for the active view.
  final MarketSort sort;

  bool get hasActiveFilters => category != null || tags.isNotEmpty || scope != OfficialMarketScope.all;

  List<String> get terms =>
      query.trim().toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList(growable: false);

  MarketFilter copyWith({
    String? query,
    String? Function()? category,
    Set<String>? tags,
    bool? showWebOnly,
    OfficialMarketScope? scope,
    MarketSort? sort,
  }) => MarketFilter(
    query: query ?? this.query,
    category: category == null ? this.category : category(),
    tags: tags ?? this.tags,
    showWebOnly: showWebOnly ?? this.showWebOnly,
    scope: scope ?? this.scope,
    sort: sort ?? this.sort,
  );
}

/// Independent filters for 「DSH Go 市场」 and 「社区目录」 with a shared search query.
class MarketBrowseState {
  const MarketBrowseState({
    this.view = MarketView.official,
    this.query = '',
    this.official = const MarketFilter(),
    this.community = const MarketFilter(),
  });

  final MarketView view;
  final String query;
  final MarketFilter official;
  final MarketFilter community;

  MarketFilter get active => filterFor(view);

  MarketFilter filterFor(MarketView which) =>
      (which == MarketView.official ? official : community).copyWith(query: query);

  MarketBrowseState copyWith({
    MarketView? view,
    String? query,
    MarketFilter? official,
    MarketFilter? community,
  }) => MarketBrowseState(
    view: view ?? this.view,
    query: query ?? this.query,
    official: official ?? this.official,
    community: community ?? this.community,
  );
}

class MarketBrowseController extends Notifier<MarketBrowseState> {
  @override
  MarketBrowseState build() {
    ref.listen(communityMarketSourceProvider, (previous, next) {
      if (previous != null && previous.id != next.id) {
        state = state.copyWith(
          community: state.community.copyWith(category: () => null, tags: const {}),
        );
      }
    });
    return const MarketBrowseState();
  }

  void setView(MarketView view) {
    if (state.view != view) state = state.copyWith(view: view);
  }

  void setQuery(String query) => state = state.copyWith(query: query);

  void _updateActive(MarketFilter Function(MarketFilter current) transform) {
    if (state.view == MarketView.official) {
      state = state.copyWith(official: transform(state.official));
    } else {
      state = state.copyWith(community: transform(state.community));
    }
  }

  void setScope(OfficialMarketScope scope) =>
      state = state.copyWith(official: state.official.copyWith(scope: scope));

  void setCategory(String? category) => _updateActive((f) => f.copyWith(category: () => category));

  void toggleTag(String tag) => _updateActive((f) {
    final next = {...f.tags};
    if (!next.remove(tag)) next.add(tag);
    return f.copyWith(tags: Set.unmodifiable(next));
  });

  void setShowWebOnly(bool show) =>
      state = state.copyWith(community: state.community.copyWith(showWebOnly: show));

  void setSort(MarketSort sort) => _updateActive((f) => f.copyWith(sort: sort));

  void resetFilters() => _updateActive(
    (f) => f.copyWith(category: () => null, tags: const {}, scope: OfficialMarketScope.all),
  );
}

final marketBrowseProvider = NotifierProvider<MarketBrowseController, MarketBrowseState>(MarketBrowseController.new);

/// The active view's effective [MarketFilter] (with the shared search query).
final marketFilterProvider = Provider<MarketFilter>((ref) => ref.watch(marketBrowseProvider).active);

List<MarketEntry> _sortMarketEntries(
  List<MarketEntry> entries,
  MarketSort sort, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) => sortByEngagement<MarketEntry>(
  entries,
  sort,
  statsOf: (entry) {
    final base = stats?.pluginStats(entry.name);
    if (engagement == null) return base;
    return engagement.resolve(
      pluginStatsTarget(entry.name),
      base,
      snapshotGeneratedAt: stats?.generatedAt,
    );
  },
  dateOf: (entry) => entry.plugin.latest.published,
);

/// Official-market entries passing [filter], ordered by [filter.sort].
/// Includes all listed packages under [OfficialMarketScope.all], or narrows to
/// 「官方」 / 「适配 DSH Go」.
List<MarketEntry> filterOfficialMarket(
  MarketCatalog official,
  MarketFilter filter, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) {
  final terms = filter.terms;
  final category = filter.category;
  final tags = filter.tags;
  final matched = [
    for (final entry in official.entries)
      if (_matchesScope(entry, filter.scope) &&
          (category == null || entry.plugin.category == category) &&
          (tags.isEmpty || tags.every(entry.plugin.labels.contains)) &&
          (terms.isEmpty || entry.matches(terms)))
        entry,
  ];
  return _sortMarketEntries(matched, filter.sort, stats: stats, engagement: engagement);
}

bool _matchesScope(MarketEntry entry, OfficialMarketScope scope) => switch (scope) {
  OfficialMarketScope.all => true,
  OfficialMarketScope.official => entry.section == MarketSection.official,
  OfficialMarketScope.adapted => entry.section == MarketSection.adapted,
};

/// Community entries passing [filter], ordered by [filter.sort]. Pure for testing.
List<MarketEntry> filterMarket(
  MarketCatalog catalog,
  MarketFilter filter, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) {
  final terms = filter.terms;
  final category = filter.category;
  final tags = filter.tags;
  final matched = [
    for (final entry in catalog.entries)
      if ((filter.showWebOnly || !entry.webOnly || category != null && entry.plugin.category == category) &&
          (category == null || entry.plugin.category == category) &&
          (tags.isEmpty || tags.every(entry.plugin.labels.contains)) &&
          (terms.isEmpty || entry.matches(terms)))
        entry,
  ];
  return _sortMarketEntries(matched, filter.sort, stats: stats, engagement: engagement);
}

/// How many entries the web-only switch hides for the current filter.
int hiddenWebOnlyCount(MarketCatalog catalog, MarketFilter filter) {
  if (filter.showWebOnly) return 0;
  return filterMarket(catalog, filter.copyWith(showWebOnly: true)).length - filterMarket(catalog, filter).length;
}

/// Categories available for [entries] in [catalog]'s declaration order.
List<MarketDeclaration> marketCategoriesFor(
  MarketCatalog catalog,
  Iterable<MarketEntry> entries, {
  String? selected,
  bool includeWebOnly = true,
}) {
  final present = <String>{};
  for (final entry in entries) {
    final id = entry.plugin.category;
    if (id != null && (includeWebOnly || !entry.webOnly)) present.add(id);
  }
  return [
    for (final declaration in catalog.index.categories.values)
      if (present.contains(declaration.id) || declaration.id == selected) declaration,
  ];
}

/// Tag/label chips available for [entries].
///
/// For the official market, keep index declaration order with no limit.
/// For community catalogs (e.g. DSH Market Pro's 86 labels), strip numeric
/// `stars-*` and `npm`/`git` buckets, sort by hit count, and cap at [limit]
/// while always preserving currently [selected] tags.
List<MarketDeclaration> marketTagsFor(
  MarketCatalog catalog,
  Iterable<MarketEntry> entries, {
  Set<String> selected = const {},
  bool filterNoise = false,
  bool sortByFrequency = false,
  int? limit,
}) {
  final counts = <String, int>{};
  for (final entry in entries) {
    for (final id in entry.plugin.labels) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
  }
  final declarations = catalog.index.labels.values.toList(growable: false);
  final order = <String, int>{for (var i = 0; i < declarations.length; i++) declarations[i].id: i};
  final kept = [
    for (final d in declarations)
      if (((counts[d.id] ?? 0) > 0 && !(filterNoise && isNoisyMarketLabel(d.id))) || selected.contains(d.id)) d,
  ];
  if (sortByFrequency) {
    kept.sort((a, b) {
      final byCount = (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0);
      return byCount != 0 ? byCount : (order[a.id] ?? 0).compareTo(order[b.id] ?? 0);
    });
  }
  if (limit == null || kept.length <= limit) return kept;
  final capped = kept.take(limit).toList();
  final cappedIds = {for (final d in capped) d.id};
  for (final d in kept.skip(limit)) {
    if (selected.contains(d.id) && !cappedIds.contains(d.id)) capped.add(d);
  }
  return capped;
}
