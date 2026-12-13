import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/companion/companion_float.dart' show companionPackNameProvider;
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_roster.dart';
import 'package:dsh_app/companion/companion_state.dart' show companionNameProvider, companionPersonaProvider;
import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/companion_social_roster.dart';
import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_invite_code.dart';
import 'package:dsh_app/companion/social/social_mail.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_pulse_cadence.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_visit.dart';
import 'package:dsh_app/companion/social/social_visit_memory.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:dsh_app/state/slim_mode_state.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:dsh_app/state/workshop_dependencies.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:dsh_client/companion.dart'
    show CompanionMemory, CompanionMemoryScopeStore, CompanionMemoryStore, MemoryRow;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show AppLifecycleState, SizedBox, StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../workshop/support.dart' show FakeWorkshopHttp, workshopCaps, workshopJsonResponse, workshopTestOrigin;
import 'delayed_visit_model.dart';

class _HandoffDisk extends InMemorySharedPreferencesStore {
  _HandoffDisk(super.data) : super.withData();
  bool rejectNameRemoval = false;

  @override
  Future<bool> remove(String key) {
    if (rejectNameRemoval && key == 'flutter.companion_name') {
      rejectNameRemoval = false;
      return Future.value(false);
    }
    return super.remove(key);
  }
}

class _HeldOwnerHandoffDisk extends InMemorySharedPreferencesStore {
  _HeldOwnerHandoffDisk(super.data) : super.withData();
  String? holdOwner;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    final saved = await super.setValue(type, key, value);
    if (key == 'flutter.companion_identity_owner' && value == holdOwner) {
      holdOwner = null;
      entered.complete();
      await release.future;
    }
    return saved;
  }
}

class _PublicationClockStore extends MemorySecretStore {
  Object? writeFailure;
  int clockWrites = 0;

  @override
  Future<void> write(String key, String value) async {
    if (key != socialIdentityKey) {
      clockWrites++;
      if (writeFailure case final error?) throw error;
    }
    await super.write(key, value);
  }
}

class _SigningCountCodec extends SocialCardCodec {
  int signCalls = 0;

  @override
  Future<SignedSocialCard> sign(
    SocialCard card,
    SocialIdentity identity, {
    required int updatedAtMs,
    Map<String, dynamic>? whaleIsland,
  }) {
    signCalls++;
    return super.sign(card, identity, updatedAtMs: updatedAtMs, whaleIsland: whaleIsland);
  }
}

class _HeldCardCodec extends SocialCardCodec {
  final entered = Completer<void>();
  final release = Completer<void>();
  String? from;
  void Function(SignedSocialCard)? onVerified;

  @override
  Future<SignedSocialCard> verify(Object? wire) async {
    final card = await super.verify(wire);
    onVerified?.call(card);
    if (from == card.card.fishId) {
      from = null;
      entered.complete();
      await release.future;
    }
    return card;
  }
}

class _HeldSigningCodec extends SocialCardCodec {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<SignedSocialCard> sign(
    SocialCard card,
    SocialIdentity identity, {
    required int updatedAtMs,
    Map<String, dynamic>? whaleIsland,
  }) async {
    final signed = await super.sign(card, identity, updatedAtMs: updatedAtMs, whaleIsland: whaleIsland);
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
    }
    return signed;
  }
}

/// The HTTP boundary stores public cards and opaque mail. It has no phone keys.
class _Worker {
  final cards = <String, List<int>>{};
  final cachedCardGets = <String, List<int>>{};
  final mail = <String, List<Map<String, Object?>>>{};
  int nextId = 0;
  DateTime now = DateTime(2026, 12, 9, 12);
  Duration elapsed = Duration.zero;

  String? preserveNextAckFor;
  String? duplicateNextPostFor;
  String? loseNextPostResponseFor;
  String? failNextMailGetFor;
  final rejectedMailStatus = <String, int>{};
  final mailRetryAfter = <String, String>{};
  Future<void> Function(http.Request)? beforeRequest;
  final pulseMethods = <String>[];
  bool offlinePulse = false;
  WhaleIslandClaimResult? claim;
  final claimHeaders = <String?>[];
  final claimedFishIds = <String>[];
  final mailPosts = <String, int>{};
  final _postWaiters = <({String fishId, int count, Completer<void> done})>[];

  Future<void> untilMailPosts(String fishId, int count) {
    if ((mailPosts[fishId] ?? 0) >= count) return Future.value();
    final waiter = (fishId: fishId, count: count, done: Completer<void>());
    _postWaiters.add(waiter);
    return waiter.done.future.timeout(const Duration(seconds: 10)).whenComplete(() => _postWaiters.remove(waiter));
  }

  void advance(Duration interval) {
    now = now.add(interval);
    elapsed += interval;
  }

  Future<http.Response> handle(http.Request req) async {
    if (beforeRequest case final hook?) {
      await hook(req);
    }
    http.Response json(Object? value, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(value)), code);
    final path = req.url.pathSegments;
    final method = req.method;
    if (req.url.path == '/api/island/claim' && method == 'POST') {
      claimHeaders.add(req.headers['Authorization']);
      claimedFishIds.add((jsonDecode(req.body) as Map)['fishId'] as String);
      return json(claim!.toJson());
    }
    expect(req.headers['Authorization'], isNull);
    if (req.url.path == '/api/ocean/v1/pulse') {
      expect(req.headers['X-Fish-Key'], isNull);
      expect(req.headers['X-Fish-Sig'], isNull);
      expect(req.headers['Authorization'], isNull);
      expect(req.bodyBytes, isEmpty);
      pulseMethods.add(method);
      if (offlinePulse) throw http.ClientException('No connection');
      return json({'online': 2, 'today': 2, 'at': now.millisecondsSinceEpoch});
    }
    if (path.length < 5 || path.take(3).join('/') != 'api/fish/v1') {
      throw StateError('Unexpected route ${req.url.path}');
    }
    final fish = path[3];
    final route = path.skip(4).join('/');
    final inbox = mail.putIfAbsent(fish, () => []);
    if (!(route == 'card' && method == 'GET') && !(route == 'mail' && method == 'POST')) {
      final key = req.headers['X-Fish-Key']!;
      final signature = req.headers['X-Fish-Sig']!;
      final time = req.headers['X-Fish-Time']!;
      expect(fishIdForKey(decodeSocialBase64(key, 32)), fish);
      final signed = utf8.encode('dsh.fish.req.v1\n$method\n${req.url.path}\n$time\n${sha256.convert(req.bodyBytes)}');
      expect(await SocialIdentity.verify(signed, signature: signature, signingKey: key), isTrue);
    }
    switch ((method, route)) {
      case ('PUT', 'card'):
        cards[fish] = req.bodyBytes.toList();
        return json({});
      case ('GET', 'card'):
        final card = cachedCardGets.remove(fish) ?? cards[fish];
        return card == null ? json({'error': 'not_found'}, 404) : http.Response.bytes(card, 200);
      case ('DELETE', 'card'):
        cards.remove(fish);
        return json({});
      case ('POST', 'mail'):
        if (rejectedMailStatus[fish] case final status?) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({'error': status == 429 ? 'rate_limited' : 'unavailable'})),
            status,
            headers: {'retry-after': ?mailRetryAfter[fish]},
          );
        }
        void deliver() {
          inbox.add({
            'id': 'm${nextId++}',
            'at': now.millisecondsSinceEpoch,
            'body': encodeSocialBase64(req.bodyBytes),
          });
          final count = mailPosts.update(fish, (count) => count + 1, ifAbsent: () => 1);
          for (final waiter in _postWaiters) {
            if (waiter.fishId == fish && count >= waiter.count && !waiter.done.isCompleted) waiter.done.complete();
          }
        }
        deliver();
        if (duplicateNextPostFor == fish) {
          duplicateNextPostFor = null;
          deliver();
        }
        if (loseNextPostResponseFor == fish) {
          loseNextPostResponseFor = null;
          throw http.ClientException('Delivery response lost');
        }
        return json({}, 202);
      case ('GET', 'mail'):
        if (failNextMailGetFor == fish) {
          failNextMailGetFor = null;
          return json({'error': 'internal'}, 503);
        }
        return json({'frames': inbox});
      case ('POST', 'mail/ack'):
        if (preserveNextAckFor == fish) {
          preserveNextAckFor = null;
        } else {
          final ids = (jsonDecode(req.body) as Map)['ids'] as List;
          inbox.removeWhere((entry) => ids.contains(entry['id']));
        }
        return json({});
      default:
        throw StateError('Unexpected route $method $route');
    }
  }
}

class _Drafter implements SocialCardDrafter {
  _Drafter(this.name);
  final String name;
  final variants = <int>[];
  SocialCard? lastBase;
  String? lastPersona;
  Completer<void>? parked;
  Completer<void>? started;
  Object? failure;
  String nextPersona = '在海边听雨';

  @override
  Future<SocialCard> draft({required SocialCard base, required String persona, required int variant}) async {
    if (failure case final error?) {
      throw error;
    }
    final projection = nextPersona;
    variants.add(variant);
    lastBase = base;
    lastPersona = persona;
    started?.complete();
    if (parked case final wait?) await wait.future;
    return base.copyWith(
      fishName: name,
      ownerAlias: base.ownerAlias.isEmpty ? '屋主' : base.ownerAlias,
      publicPersona: projection,
    );
  }
}

class _Runner implements VisitRunner {
  VisitRunner? delegate;
  SocialCard? lastHost;
  final calls = <({String host, VisitGift gift, String? note})>[];

  @override
  Future<VisitOutcome> run({
    required SocialCard guest,
    required SocialCard host,
    required VisitGift gift,
    String? note,
    Completer<void>? cancel,
  }) async {
    lastHost = host;
    calls.add((host: host.fishId, gift: gift, note: note));
    final runner = delegate;
    if (runner != null) return runner.run(guest: guest, host: host, gift: gift, note: note, cancel: cancel);
    return const VisitOutcome(
      reportForGuestOwner: '我回来啦。',
      reportForHostOwner: '客人带来了茶。',
      guestGift: '茶',
      hostGift: '贝壳',
      transcript: [VisitLine(VisitSpeaker.guest, '你好'), VisitLine(VisitSpeaker.host, '欢迎')],
    );
  }
}

const _dialogueLines = [
  VisitLine(VisitSpeaker.guest, '我带了桂花茶，来看看你。'),
  VisitLine(VisitSpeaker.host, '杯子放在窗台上，坐这边。'),
  VisitLine(VisitSpeaker.guest, '风把茶香吹到了小院里。'),
  VisitLine(VisitSpeaker.host, '下次再带你看看新开的花。'),
];

class _DialogueRunner implements AsyncVisitRunner {
  _DialogueRunner(this.role);
  final VisitSpeaker role;
  final replyLines = List<VisitLine>.of(_dialogueLines);
  String guestGiftName = '桂花茶';
  String hostGiftName = '海边石子';
  final calls = <String>[];
  final contexts = <String?>[];
  final replyPrefixes = <List<VisitLine>>[];
  final completionPrefixes = <List<VisitLine>>[];
  final summaryTranscripts = <List<VisitLine>>[];
  final cancellations = <String, List<Completer<void>>>{};
  final _stepWaiters = <({String step, int count, Completer<void> done})>[];
  Future<void> Function(String step)? beforeStep;
  int oldRunCalls = 0;

  Future<void> untilStep(String step, [int count = 1]) {
    if (calls.where((value) => value == step).length >= count) return Future.value();
    final waiter = (step: step, count: count, done: Completer<void>());
    _stepWaiters.add(waiter);
    return waiter.done.future.timeout(const Duration(seconds: 10)).whenComplete(() => _stepWaiters.remove(waiter));
  }

  Future<void> _step(String step, String? recentContext, Completer<void>? cancel) async {
    calls.add(step);
    contexts.add(recentContext);
    if (cancel != null) cancellations.putIfAbsent(step, () => []).add(cancel);
    for (final waiter in _stepWaiters) {
      if (waiter.step == step &&
          calls.where((value) => value == step).length >= waiter.count &&
          !waiter.done.isCompleted) {
        waiter.done.complete();
      }
    }
    await beforeStep?.call(step);
  }

  @override
  Future<VisitOutcome> run({
    required SocialCard guest,
    required SocialCard host,
    required VisitGift gift,
    String? note,
    Completer<void>? cancel,
  }) async {
    oldRunCalls++;
    throw StateError('An asynchronous dialogue must not call run.');
  }

  @override
  Future<VisitReply> reply({
    required SocialCard guest,
    required SocialCard host,
    required VisitSpeaker selfRole,
    required String persona,
    required List<VisitLine> prefix,
    required VisitGift gift,
    String? guestGift,
    String? hostGift,
    String? visitorNote,
    String? recentContext,
    Completer<void>? cancel,
  }) async {
    expect(selfRole, role);
    expect(prefix.length.isEven ? VisitSpeaker.guest : VisitSpeaker.host, role);
    replyPrefixes.add(List.of(prefix));
    await _step('reply:${prefix.length}', recentContext, cancel);
    return VisitReply(
      line: prefix.isEmpty && gift == VisitGift.none
          ? const VisitLine(VisitSpeaker.guest, '今天来看看你。')
          : replyLines[prefix.length],
      giftName: prefix.isEmpty
          ? (gift == VisitGift.none ? null : guestGiftName)
          : prefix.length == 1
          ? hostGiftName
          : null,
    );
  }

  @override
  Future<VisitCompletion> completeRemaining({
    required SocialCard guest,
    required SocialCard host,
    required String persona,
    required List<VisitLine> prefix,
    required VisitGift gift,
    String? guestGift,
    String? hostGift,
    String? visitorNote,
    String? recentContext,
    Completer<void>? cancel,
  }) async {
    expect(role, VisitSpeaker.guest);
    completionPrefixes.add(List.of(prefix));
    await _step('complete:${prefix.length}', recentContext, cancel);
    return VisitCompletion(
      suffix: [
        for (var i = prefix.length; i < 4; i++)
          VisitLine(i.isEven ? VisitSpeaker.guest : VisitSpeaker.host, '补完的第 $i 句话。'),
      ],
      guestGift: gift == VisitGift.none ? '' : guestGift ?? guestGiftName,
      hostGift: hostGift ?? hostGiftName,
    );
  }

  @override
  Future<VisitSummary> summarize({
    required SocialCard guest,
    required SocialCard host,
    required VisitSpeaker selfRole,
    required String persona,
    required List<VisitLine> transcript,
    required String guestGift,
    required String hostGift,
    String? visitorNote,
    String? recentContext,
    bool includeHostPostcard = false,
    Completer<void>? cancel,
  }) async {
    expect(selfRole, role);
    summaryTranscripts.add(List.of(transcript));
    await _step('summary', recentContext, cancel);
    return VisitSummary(
      reportForOwner: role == VisitSpeaker.guest ? '我带茶去她家，在窗边坐了一会儿。' : '她带着茶来，我们坐在窗边说了会儿话。',
      memoryIndices: const [0, 3],
      reportForHostOwner: includeHostPostcard ? '我来过啦，谢谢窗边的座位。' : null,
    );
  }
}

class _VisitMemory implements SocialVisitMemory {
  _VisitMemory(this.scope);
  final String scope;
  int captures = 0;
  int recentReads = 0;
  int rememberCalls = 0;
  bool current = true;
  String recentText = '一起在院子里看过一场雨。';
  Future<void> Function()? beforeCapture;
  Future<void> Function()? afterRemember;
  final events = <String, ({DateTime at, String text})>{};
  final written = Completer<void>();

  @override
  Future<String?> capture({required String? rosterKey}) async {
    captures++;
    if (beforeCapture case final hook?) {
      await hook();
    }
    return scope;
  }

  @override
  bool isCurrent(String scope) => current && scope == this.scope;

  @override
  Future<String?> recentContext(String scope) async {
    recentReads++;
    return recentText;
  }

  @override
  Future<bool> remember({
    required String scope,
    required String eventId,
    required DateTime at,
    required String text,
  }) async {
    rememberCalls++;
    if (!isCurrent(scope)) return false;
    events.putIfAbsent(eventId, () => (at: at, text: text));
    if (!written.isCompleted) written.complete();
    await afterRemember?.call();
    return true;
  }
}

class _MemoryObservedStore extends SocialStore {
  _MemoryObservedStore(super.db, this.committed, this.remembered);
  final Completer<SocialVisit> committed;
  final Completer<String> remembered;

  @override
  bool completeVisit(
    SocialVisit value, {
    required VisitPostcard postcard,
    required bool memoryPending,
    String? memoryText,
    List<Uint8List> frames = const [],
  }) {
    final changed = super.completeVisit(
      value,
      postcard: postcard,
      memoryPending: memoryPending,
      memoryText: memoryText,
      frames: frames,
    );
    if (changed && !committed.isCompleted) committed.complete(visit(value.localKey)!);
    return changed;
  }

  @override
  void markVisitRemembered(String localKey) {
    super.markVisitRemembered(localKey);
    if (!remembered.isCompleted) remembered.complete(localKey);
  }
}

const _memorySupportPath = '/dsh-social-memory-test';
const _memoryProviderPath = '$_memorySupportPath/companion';
const _memorySourceKey = 'installed:social-visit';

class _InterruptedVisitStore extends SocialStore {
  _InterruptedVisitStore(super.db);
  Object? interruptAfterStart;

  @override
  bool startVisit(SocialVisit value, {Uint8List? frame}) {
    final started = super.startVisit(value, frame: frame);
    final interruption = interruptAfterStart;
    if (started && interruption != null) {
      interruptAfterStart = null;
      // The SQLite admission committed, but the caller cannot make another write.
      throw interruption;
    }
    return started;
  }
}

class _FinishStore extends SocialStore {
  _FinishStore(super.db);
  final failedWrite = Completer<int>();
  void Function(VisitPostcard)? afterCommit;

  @override
  void finishVisit(VisitPostcard postcard, Uint8List frame) {
    try {
      super.finishVisit(postcard, frame);
    } on SqliteException catch (error) {
      failedWrite.complete(error.resultCode);
      rethrow;
    }
    afterCommit?.call(postcard);
  }
}

class _DraftSaveStore extends SocialStore {
  _DraftSaveStore(super.db);

  SqliteException? saveFailure;

  @override
  void saveDraft(SocialCard card) {
    try {
      super.saveDraft(card);
    } on SqliteException catch (error) {
      saveFailure = error;
      rethrow;
    }
  }
}

class _HostingStore extends SocialStore {
  _HostingStore(super.db);

  void Function()? afterSetHidden;
  final failedHostingVersions = <int>[];

  @override
  void setHidden(bool on) {
    super.setHidden(on);
    afterSetHidden?.call();
  }

  @override
  void hostingApplied(int revision) {
    try {
      super.hostingApplied(revision);
    } on SqliteException {
      failedHostingVersions.add(revision);
      rethrow;
    }
  }
}

/// Records the frame projection returned to the Dart store by the real SQLite connection.
class _OutboxReads extends Fake implements Database {
  _OutboxReads(this.db);
  final Database db;
  bool measure = false;
  int frameRows = 0;
  int frameBytes = 0;

  @override
  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    final result = db.select(sql, parameters);
    if (measure && sql.contains('FROM outbox') && result.columnNames.contains('frame')) {
      for (final row in result) {
        frameRows++;
        frameBytes += (row['frame'] as List<int>).length;
      }
    }
    return result;
  }

  @override
  void execute(String sql, [List<Object?> parameters = const []]) => db.execute(sql, parameters);
  @override
  int get userVersion => db.userVersion;
  @override
  set userVersion(int value) => db.userVersion = value;
  @override
  int get updatedRows => db.updatedRows;
  @override
  int get lastInsertRowId => db.lastInsertRowId;
  @override
  bool get autocommit => db.autocommit;
  @override
  void close() => db.close();
}

class _HeldSlimPreferences extends InMemorySharedPreferencesStore {
  _HeldSlimPreferences(super.data) : super.withData();
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, Object>> getAll() async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return super.getAll();
  }
}

class _IdentityReadStore extends MemorySecretStore {
  int identityReads = 0;

  @override
  Future<String?> read(String key) {
    if (key == socialIdentityKey) identityReads++;
    return super.read(key);
  }
}

/// Counts production DiplomaticRunner callbacks, including format retries.
class _ResumableVisitModel {
  _ResumableVisitModel(this.hidden);
  final bool Function() hidden;
  final callbacks = <({String step, bool hidden, bool formatRetry})>[];
  Future<void> Function(String, Future<void>?)? beforeStep;

  Future<String> call({
    required String system,
    required String input,
    required int maxTokens,
    Future<void>? cancelled,
  }) async {
    final scene = jsonDecode(input.substring(0, input.indexOf('\n'))) as Map;
    expect(scene['selfRole'], 'guest');
    final slot = scene['nextSlot'];
    final remaining = scene['remainingSlots'];
    final step = slot is int ? 'reply:$slot' : remaining is List ? 'complete:${4 - remaining.length}' : 'summary';
    callbacks.add((
      step: step,
      hidden: hidden(),
      formatRetry: system.contains('Return the complete JSON with the specified fields'),
    ));
    await beforeStep?.call(step, cancelled);
    if (slot is int) {
      return jsonEncode({'text': _dialogueLines[slot].text, if (slot == 0) 'giftName': '桂花茶'});
    }
    if (remaining is List) {
      return jsonEncode({
        'lines': _dialogueLines.skip(4 - remaining.length).map((line) => line.text).toList(),
        'guestGift': '桂花茶',
        'hostGift': '海边石子',
      });
    }
    return jsonEncode({
      'reportForOwner': ['我带着桂花茶去她家。', '我们在窗边聊了一会。', '回来时还记得院子里的风。'],
      'memoryIndices': [0, 3],
      if (system.contains('Also write reportForHostOwner'))
        'reportForHostOwner': ['我带着桂花茶来过啦。', '谢谢窗边的座位。'],
    });
  }
}

class _Phone {
  _Phone(this.worker, String name, {
    this.openStore = SocialStore.open,
    this.cardDrafter,
    MemorySecretStore? secrets,
  }) : identity = secrets ?? MemorySecretStore(),
      directory = Directory.systemTemp.createTempSync('dsh-social-phone-'),
      drafter = _Drafter(name) {
    _start();
  }

  final _Worker worker;
  final Directory directory;
  MemorySecretStore identity;
  final _Drafter drafter;
  final SocialCardDrafter? cardDrafter;
  VisitRunner? visitModel;
  SocialVisitMemory? visitMemory;
  bool realVisitMemory = false;
  int memoryOpenCount = 0;
  CompanionMemoryOwner? memoryOwner;
  Completer<SocialVisit> visitCommitted = Completer();
  Completer<String> memoryAcknowledged = Completer();
  final SocialStore Function(String) openStore;
  final runner = _Runner();
  final account = MemorySecretStore();
  DateTime Function()? currentTime;
  void Function()? beforeRunnerBuild;
  Future<void> Function(http.Request, http.Response)? afterResponse;
  SocialCardCodec codec = const SocialCardCodec();
  late ProviderContainer container;
  Completer<Duration> waitStarted = Completer();
  Completer<void> finishWait = Completer();

  void _start() {
    final httpClient = MockClient((request) async {
      final response = await worker.handle(request);
      await afterResponse?.call(request, response);
      return response;
    });
    final committed = visitCommitted;
    final remembered = memoryAcknowledged;
    container = ProviderContainer(
      overrides: [
        socialStoreProvider.overrideWith((ref) async {
          final db = realVisitMemory
              ? _MemoryObservedStore(sqlite3.open('${directory.path}/social.sqlite'), committed, remembered)
              : openStore(directory.path);
          ref.onDispose(db.close);
          return db;
        }),
        if (realVisitMemory)
          companionMemoryOwnerProvider.overrideWith((ref, _) async {
            final root = Directory('${directory.path}/companion');
            await root.create(recursive: true);
            if (!ref.mounted) throw StateError('The phone closed while opening memory.');
            final owner = CompanionMemoryOwner(
              CompanionMemoryStore(
                sqlite3.open('${root.path}/memory.sqlite'),
                nowMilliseconds: () => worker.now.millisecondsSinceEpoch,
              ),
              CompanionLocal.at(root),
              nowMilliseconds: () => worker.now.millisecondsSinceEpoch,
            );
            memoryOpenCount++;
            memoryOwner = owner;
            ref.onDispose(() {
              if (identical(memoryOwner, owner)) memoryOwner = null;
              owner.dispose();
            });
            return owner;
          }),
        companionPackNameProvider.overrideWith((ref) async => null),
        socialIdentityStoreProvider.overrideWithValue(identity),
        workshopAccountStoreProvider.overrideWithValue(account),
        whaleIslandClientProvider.overrideWith(
          (ref) => WhaleIslandClient(baseUrl: Uri.parse('https://worker.invalid'), client: httpClient),
        ),
        socialClientProvider.overrideWith((ref) {
          ref.onDispose(httpClient.close);
          return SocialClient(
            origin: Uri.parse('https://worker.invalid'),
            httpClient: httpClient,
            codec: codec,
            now: () => worker.now,
            retryNowMilliseconds: () => worker.elapsed.inMilliseconds,
          );
        }),
        socialNowProvider.overrideWithValue(() => currentTime?.call() ?? worker.now),
        socialPulseCadenceProvider.overrideWith((_) {
          final start = worker.elapsed;
          return SocialPulseCadence(() => worker.elapsed - start);
        }),
        socialWaitProvider.overrideWithValue((duration) {
          waitStarted.complete(duration);
          return finishWait.future;
        }),
        visitRunnerProvider.overrideWith((_) {
          beforeRunnerBuild?.call();
          return visitModel ?? runner;
        }),
        if (!realVisitMemory) socialVisitMemoryProvider.overrideWithValue(visitMemory),
        socialCardDrafterProvider.overrideWithValue(cardDrafter ?? drafter),
      ],
    );
  }

  CompanionSocialController get actions => container.read(companionSocialProvider.notifier);
  CompanionSocialState get state => container.read(companionSocialProvider);
  String get id => state.card!.fishId;

  Future<void> publish() async {
    await actions.sync();
    await actions.draftCard();
    await actions.publishCard(state.draft!);
  }

  Future<void> until(bool Function(CompanionSocialState state) predicate) {
    final complete = Completer<void>();
    final listener = container.listen(companionSocialProvider, (_, next) {
      if (predicate(next) && !complete.isCompleted) complete.complete();
    }, fireImmediately: true);
    return complete.future.timeout(const Duration(seconds: 10)).whenComplete(listener.close);
  }

  Future<CompanionMemoryOwner> openMemory() => container.read(companionMemoryOwnerProvider(_memoryProviderPath).future);

  void restart({bool loseDatabase = false, MemorySecretStore? secrets}) {
    container.dispose();
    // Simulate independent platform restoration only after the old process's
    // SQLite connection has closed. Production recovery must not rename a live database.
    if (loseDatabase) {
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        final file = File('${directory.path}/social.sqlite$suffix');
        if (file.existsSync()) file.deleteSync();
      }
    }
    if (secrets != null) identity = secrets;
    waitStarted = Completer();
    finishWait = Completer();
    visitCommitted = Completer();
    memoryAcknowledged = Completer();
    _start();
  }

  void dispose() {
    container.dispose();
    directory.deleteSync(recursive: true);
  }
}

Matcher _failsWith(SocialFailure reason) => throwsA(isA<SocialException>().having((e) => e.failure, 'failure', reason));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Worker worker;
  late _Phone guest, host;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    worker = _Worker();
    guest = _Phone(worker, '小鱼');
    host = _Phone(worker, '小鲸');
    addTearDown(() {
      guest.dispose();
      host.dispose();
    });
    await guest.publish();
    await host.publish();
  });

  Future<SocialInvite> pair() async {
    final invite = (await host.actions.createInvite())!;
    expect(invite.expiresAt.difference(worker.now), const Duration(minutes: 30));
    final accepted = (await guest.actions.acceptInvite(invite.link.toString()))!;
    expect(accepted.card.fishId, host.id);
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.pendingPairs.single.card.fishId, host.id);
    await host.actions.sync();
    expect(guest.state.neighbors, isEmpty);
    await guest.actions.sync();
    // Confirmation sends the scanner's approved card back to the issuer.
    await host.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(guest.state.pendingPairs, isEmpty);
    expect(host.state.neighbors.single.card.fishId, guest.id);
    return invite;
  }

  test('reinstall with retained keys restores both visit directions when the reinstalled phone scans a fresh code', () async {
    await pair();
    final guestId = guest.id;
    final savedKeys = guest.identity.values[socialIdentityKey]!;
    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    worker.advance(await guest.waitStarted.future);
    guest.finishWait.complete();
    await guest.until((state) => state.homecoming != null);
    await guest.actions.sync();
    await host.actions.sync();
    final beforeReinstall = host.state.postcards.single.id;

    guest.restart(loseDatabase: true);
    await guest.actions.sync();
    expect(guest.state.ready, isTrue);
    expect(guest.state.card, isNull);
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.postcards, isEmpty);
    expect(guest.identity.values[socialIdentityKey] == savedKeys, isTrue);
    expect(host.state.neighbors.single.card.fishId, guestId);
    await guest.publish();
    expect(guest.id, guestId);

    final renewed = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(renewed.link.toString());
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.single.card.fishId, guestId);
    expect(host.state.postcards.single.id, beforeReinstall);

    await host.actions.sendVisit(guestId, gift: VisitGift.shell);
    worker.advance(await host.waitStarted.future);
    host.finishWait.complete();
    await host.until((state) => state.homecoming != null);
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.postcards.single.kind, PostcardKind.received);
    final returnVisit = host.state.postcards.singleWhere((card) => card.kind == PostcardKind.sent);
    expect(guest.state.postcards.single.id, 'received.${host.id}.${returnVisit.id}');

    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    worker.advance(await guest.waitStarted.future);
    guest.finishWait.complete();
    await guest.until((state) => state.homecoming != null);
    await guest.actions.sync();
    await host.actions.sync();
    expect(guest.state.postcards, hasLength(2));
    expect(host.state.postcards, hasLength(3));
    expect(guest.state.postcards.where((card) => card.kind == PostcardKind.sent), hasLength(1));
    expect(host.state.postcards.where((card) => card.kind == PostcardKind.received), hasLength(2));
    expect(guest.identity.values[socialIdentityKey] == savedKeys, isTrue);
  });

  test('reinstall with retained keys also repairs pairing when the old neighbor scans the fresh code', () async {
    await pair();
    final guestId = guest.id;
    guest.restart(loseDatabase: true);
    await guest.publish();
    expect(guest.id, guestId);
    expect(guest.state.neighbors, isEmpty);
    expect(host.state.neighbors.single.card.fishId, guestId);
    final pairedAt = host.state.neighbors.single.pairedAt;

    final renewed = (await guest.actions.createInvite())!;
    final pending = await host.actions.acceptInvite(renewed.link.toString());
    expect(pending!.card.fishId, guestId);
    expect(host.state.pendingPairs.single.card.fishId, guestId);
    expect(host.state.neighbors.single.pairedAt, pairedAt);
    await guest.actions.sync();
    await host.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.single.card.fishId, guestId);
    expect(host.state.neighbors.single.pairedAt, pairedAt);
    expect(host.state.pendingPairs, isEmpty);
    await expectLater(host.actions.acceptInvite(renewed.link.toString()), _failsWith(SocialFailure.inviteUsed));
  });

  for (final clockRollsBack in [false, true]) {
    test(
      'neighbor repair restores the republished profile after reinstall with '
      '${clockRollsBack ? 'a two-minute clock rollback' : 'time moving forward'}',
      () async {
        await pair();
        final guestId = guest.id;
        final hostId = host.id;
        final savedKeys = guest.identity.values[socialIdentityKey]!;
        final firstStore = await guest.container.read(socialStoreProvider.future);
        final firstStamp = firstStore.lastPublishedAtMs!;
        const oldName = '重装前的名字';
        const newName = '重装后的新名字';
        await guest.actions.publishCard(guest.state.card!.copyWith(fishName: oldName));
        await host.actions.sync();
        final hostStore = await host.container.read(socialStoreProvider.future);
        final priorWire = hostStore.neighborWire(guestId)!;
        final priorStamp = priorWire['updatedAtMs']! as int;
        expect(priorStamp, greaterThan(firstStamp));
        expect(host.state.neighbors.single.card.fishName, oldName);
        final pairedAt = host.state.neighbors.single.pairedAt;

        guest.restart(loseDatabase: true);
        if (clockRollsBack) {
          // This clock feeds card publication; request authentication keeps
          // using worker.now in the existing HTTP fixture.
          guest.currentTime = () => worker.now.subtract(const Duration(minutes: 2));
        } else {
          worker.advance(const Duration(minutes: 2));
        }
        await guest.actions.sync();
        expect(guest.state.ready, isTrue);
        expect(guest.state.card, isNull);
        expect(guest.state.neighbors, isEmpty);
        expect(guest.identity.values[socialIdentityKey] == savedKeys, isTrue);
        await guest.actions.draftCard();
        await guest.actions.publishCard(guest.state.draft!.copyWith(fishName: newName));
        expect(guest.id, guestId);
        final published = await guest.codec.verify(jsonDecode(utf8.decode(worker.cards[guestId]!)));
        expect(published.card.fishName, newName);
        expect(published.signingKey, priorWire['signingKey']);
        expect(published.publicKey, priorWire['publicKey']);

        final renewed = (await guest.actions.createInvite())!;
        final pending = await host.actions.acceptInvite(renewed.link.toString());
        expect(pending!.card.fishName, newName);
        expect(host.state.pendingPairs.single.card.fishName, newName);
        expect(host.state.neighbors.single.card.fishName, oldName);
        await guest.actions.sync();
        await host.actions.sync();
        await guest.actions.sync();
        expect(guest.state.neighbors.single.card.fishId, hostId);
        expect(host.state.pendingPairs, isEmpty);
        expect(host.state.neighbors.single.pairedAt, pairedAt);
        expect(worker.mail[guestId], isEmpty);
        expect(worker.mail[hostId], isEmpty);
        final restoredWire = hostStore.neighborWire(guestId)!;
        expect(
          (
            host.state.neighbors.single.card.fishName,
            restoredWire['fishName'],
            restoredWire['updatedAtMs'],
          ),
          (newName, newName, published.updatedAtMs),
          reason: 'The fresh confirmed invitation must restore the current profile. '
              'Previously saved revision: $priorStamp; newly published revision: ${published.updatedAtMs}.',
        );
      },
    );
  }

  for (final withdrawn in [false, true]) {
    test(
      'startup preserves a legacy publication clock with '
      '${withdrawn ? 'its card withdrawn' : 'its card still published'} before database loss',
      () async {
        await guest.actions.publishCard(guest.state.card!.copyWith(fishName: '旧版名片'));
        final guestId = guest.id;
        final savedIdentity = guest.identity.values[socialIdentityKey]!;
        final oldStore = await guest.container.read(socialStoreProvider.future);
        final floor = oldStore.lastPublishedAtMs!;
        if (withdrawn) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('companion_identity_owner', 'installed:next-companion');
          guest.container.read(socialRosterChangeProvider.notifier).changed();
          await guest.actions.sync();
          expect(oldStore.ownWire, isNull);
          expect(oldStore.lastPublishedAtMs, floor);
        } else {
          expect(oldStore.ownWire, isNotNull);
        }

        final codec = _SigningCountCodec();
        guest.codec = codec;
        var puts = 0;
        worker.beforeRequest = (request) async {
          if (request.method == 'PUT' && request.url.path == '/api/fish/v1/$guestId/card') puts++;
        };
        try {
          // The new process sees an older installation's keys but no sidecar.
          guest.restart(secrets: MemorySecretStore({socialIdentityKey: savedIdentity}));
          expect(guest.identity.values.keys, [socialIdentityKey]);
          await guest.actions.sync();
          expect(guest.state.ready, isTrue);
          final reopened = await guest.container.read(socialStoreProvider.future);
          expect(reopened.lastPublishedAtMs, floor);
          expect(reopened.ownWire == null, withdrawn);
          expect((codec.signCalls, puts), (0, 0));

          // Retain only actual saved secret values, with no old queue object,
          // and lose SQLite before any further publication can preserve it.
          final restoredSecrets = MemorySecretStore(guest.identity.values);
          guest.currentTime = () => worker.now.subtract(const Duration(minutes: 2));
          guest.restart(loseDatabase: true, secrets: restoredSecrets);
          await guest.actions.sync();
          expect(guest.state.card, isNull);
          await guest.actions.draftCard();
          await guest.actions.publishCard(guest.state.draft!.copyWith(fishName: '重开后的名片'));
          final published = await codec.verify(jsonDecode(utf8.decode(worker.cards[guestId]!)));
          expect(published.card.fishId, guestId);
          expect(published.card.fishName, '重开后的名片');
          expect(published.updatedAtMs, greaterThan(floor));
          expect((codec.signCalls, puts), (1, 1));
          expect(guest.identity.values[socialIdentityKey] == savedIdentity, isTrue);
        } finally {
          worker.beforeRequest = null;
        }
      },
    );
  }

  test('a publication clock write failure stops signing, persistence and hosting until retry', () async {
    final secrets = _PublicationClockStore();
    final codec = _SigningCountCodec();
    final phone = _Phone(worker, '储存小鱼', secrets: secrets)..codec = codec;
    addTearDown(phone.dispose);
    await phone.actions.sync();
    await phone.actions.draftCard();
    final card = phone.state.draft!.copyWith(fishName: '等待存好的名片');
    final id = card.fishId;
    final savedIdentity = secrets.values[socialIdentityKey]!;
    final store = await phone.container.read(socialStoreProvider.future);
    expect(store.ownWire, isNull);
    expect(store.lastPublishedAtMs, isNull);
    expect((secrets.clockWrites, codec.signCalls), (0, 0));
    var puts = 0;
    worker.beforeRequest = (request) async {
      if (request.method == 'PUT' && request.url.path == '/api/fish/v1/$id/card') puts++;
    };
    try {
      final failure = StateError('Publication clock storage unavailable');
      secrets.writeFailure = failure;
      await expectLater(phone.actions.publishCard(card), throwsA(same(failure)));
      expect((secrets.clockWrites, codec.signCalls, puts), (1, 0, 0));
      expect(store.ownWire, isNull);
      expect(store.lastPublishedAtMs, isNull);
      expect(store.pendingHosting, isNull);
      expect(phone.state.card, isNull);
      expect(phone.state.draft, isNotNull);
      expect(worker.cards[id], isNull);
      expect(secrets.values[socialIdentityKey] == savedIdentity, isTrue);

      secrets.writeFailure = null;
      await phone.actions.publishCard(card);
      expect((secrets.clockWrites, codec.signCalls, puts), (2, 1, 1));
      final published = await codec.verify(jsonDecode(utf8.decode(worker.cards[id]!)));
      expect(published.card.fishName, card.fishName);
      expect(canonicalSocialJson(store.ownWire), published.canonical);
      expect(store.lastPublishedAtMs, published.updatedAtMs);
      expect(phone.state.card!.fishName, card.fishName);
      expect(secrets.values[socialIdentityKey] == savedIdentity, isTrue);
    } finally {
      worker.beforeRequest = null;
    }
  });

  Future<SocialInvite> restartGuestForRepair() async {
    await pair();
    final id = guest.id;
    guest.restart(loseDatabase: true);
    await guest.publish();
    expect(guest.id, id);
    expect(guest.state.neighbors, isEmpty);
    expect(host.state.neighbors.single.card.fishId, id);
    return (await guest.actions.createInvite())!;
  }

  for (final expired in [false, true]) {
    test('neighbor repair ${expired ? 'expired' : 'invalid'} code preserves the confirmed relationship', () async {
      final renewed = await restartGuestForRepair();
      final confirmed = host.state.neighbors.single;
      var link = renewed.link;
      if (!expired) {
        final fields = link.fragment.split('.');
        final token = base64Url.decode(base64Url.normalize(fields[4]));
        token[0] ^= 1;
        fields[4] = encodeSocialBase64(token);
        link = link.replace(fragment: fields.join('.'));
      }
      await host.actions.acceptInvite(link.toString());
      expect(host.state.pendingPairs.single.refused, isNull);
      expect(host.state.neighbors.single.pairedAt, confirmed.pairedAt);
      if (expired) worker.advance(const Duration(minutes: 30));
      await guest.actions.sync();
      await host.actions.sync();
      expect(host.state.pendingPairs.single.refused,
        expired ? SocialFailure.inviteExpired : SocialFailure.inviteInvalid);
      expect(host.state.neighbors.single.card.fishId, confirmed.card.fishId);
      expect(host.state.neighbors.single.pairedAt, confirmed.pairedAt);
      expect(guest.state.neighbors, isEmpty);

      host.restart();
      await host.actions.sync();
      expect(host.state.pendingPairs.single.refused,
        expired ? SocialFailure.inviteExpired : SocialFailure.inviteInvalid);
      expect(host.state.neighbors.single.pairedAt, confirmed.pairedAt);
      await host.actions.dismissPendingPair(guest.id);
      expect(host.state.pendingPairs, isEmpty);
      expect(host.state.neighbors.single.card.fishId, confirmed.card.fishId);
    });
  }

  for (final expires in [false, true]) {
    test('neighbor repair ${expires ? '24 hour expiry' : 'withdrawal'} keeps the old friend after a late confirmation', () async {
      final renewed = await restartGuestForRepair();
      final confirmed = host.state.neighbors.single;
      await host.actions.acceptInvite(renewed.link.toString());
      await guest.actions.sync();
      expect(worker.mail[host.id], hasLength(1));
      if (expires) {
        worker.advance(const Duration(hours: 24));
      } else {
        await host.actions.dismissPendingPair(guest.id);
      }
      await host.actions.sync();
      expect(host.state.pendingPairs, isEmpty);
      expect(host.state.neighbors.single.card.fishId, confirmed.card.fishId);
      expect(host.state.neighbors.single.pairedAt, confirmed.pairedAt);
      host.restart();
      await host.actions.sync();
      expect(host.state.pendingPairs, isEmpty);
      expect(host.state.neighbors.single.pairedAt, confirmed.pairedAt);
    });
  }

  test('neighbor repair keeps history and quota through a lost POST response and duplicate ACK delivery', () async {
    await pair();
    final guestId = guest.id;
    final pairedAt = host.state.neighbors.single.pairedAt;
    await host.actions.sendVisit(guestId, gift: VisitGift.shell);
    worker.advance(await host.waitStarted.future);
    host.finishWait.complete();
    await host.until((state) => state.homecoming != null);
    await host.actions.sync();
    await guest.actions.sync();
    final postcardId = host.state.postcards.single.id;
    await host.actions.keepPostcard(postcardId);
    guest.restart(loseDatabase: true);
    await guest.publish();
    final renewed = (await guest.actions.createInvite())!;
    worker.loseNextPostResponseFor = guestId;
    await expectLater(host.actions.acceptInvite(renewed.link.toString()), _failsWith(SocialFailure.offline));
    expect(host.state.neighbors.single.pairedAt, pairedAt);
    expect(host.state.pendingPairs.single.card.fishId, guestId);
    final originalFrame = worker.mail[guestId]!.single['body'];

    host.restart();
    await host.actions.sync();
    expect(worker.mail[guestId], hasLength(2));
    expect(worker.mail[guestId]!.map((frame) => frame['body']), everyElement(originalFrame));
    expect(host.state.neighbors.single.visitsToday, 1);
    await expectLater(host.actions.sendVisit(guestId, gift: VisitGift.tea), _failsWith(SocialFailure.dailyCapReached));
    worker.preserveNextAckFor = guestId;
    await guest.actions.sync();
    expect(worker.mail[guestId], hasLength(2));
    worker.preserveNextAckFor = host.id;
    await host.actions.sync();
    expect(host.state.pendingPairs, isEmpty);
    expect(host.state.neighbors.single.pairedAt, pairedAt);
    expect(host.state.neighbors.single.visitsToday, 1);
    expect(host.state.postcards.single.id, postcardId);
    expect(host.state.postcards.single.kept, isTrue);

    guest.restart();
    host.restart();
    await guest.actions.sync();
    await host.actions.sync();
    expect(worker.mail[guestId], isEmpty);
    expect(worker.mail[host.id], isEmpty);
    expect(host.state.pendingPairs, isEmpty);
    expect(host.state.neighbors.single.pairedAt, pairedAt);
    expect(host.state.postcards.single.id, postcardId);
    expect(host.state.postcards.single.kept, isTrue);
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect((await host.container.read(socialStoreProvider.future)).isBlocked(guestId), isFalse);
  });

  test('neighbor repair cannot silently replace a confirmed exchange key', () async {
    await pair();
    final previous = (await host.container.read(socialStoreProvider.future)).neighborWire(guest.id);
    final original = jsonDecode(guest.identity.values[socialIdentityKey]!) as Map<String, dynamic>;
    final fresh = MemorySecretStore();
    await SocialIdentity.load(fresh);
    final replacement = jsonDecode(fresh.values[socialIdentityKey]!) as Map<String, dynamic>;
    final changed = await SocialIdentity.load(MemorySecretStore({
      socialIdentityKey: jsonEncode({'ed25519': original['ed25519'], 'x25519': replacement['x25519']}),
    }));
    expect(changed.fishId, guest.id);
    final signed = await const SocialCardCodec().sign(
      guest.state.card!, changed, updatedAtMs: worker.now.millisecondsSinceEpoch + 1,
    );
    worker.cards[guest.id] = utf8.encode(signed.canonical);
    final code = SocialInviteCode.create(changed);
    await expectLater(host.actions.acceptInvite(code.link.toString()), _failsWith(SocialFailure.inviteInvalid));
    expect(host.state.pendingPairs, isEmpty);
    expect(host.state.neighbors.single.card.fishId, guest.id);
    expect((await host.container.read(socialStoreProvider.future)).neighborWire(guest.id), previous);
    expect(worker.mail[guest.id], isEmpty);
  });

  for (final alreadySent in [false, true]) {
    test('neighbor repair cannot revive an ordinary removal during card fetch${alreadySent ? ' with a reply pending' : ''}', () async {
      final renewed = await restartGuestForRepair();
      final guestId = guest.id;
      if (alreadySent) await host.actions.acceptInvite(renewed.link.toString());
      final entered = Completer<void>();
      final release = Completer<void>();
      worker.beforeRequest = (request) async {
        if (request.method == 'GET' && request.url.path == '/api/fish/v1/$guestId/card' && !entered.isCompleted) {
          entered.complete();
          await release.future;
        }
      };
      final accepting = host.actions.acceptInvite(renewed.link.toString());
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        await host.actions.removeNeighbor(guestId);
      } finally {
        release.complete();
      }
      expect(await accepting, isNull);
      worker.beforeRequest = null;
      expect(host.state.neighbors, isEmpty);
      expect(host.state.pendingPairs, isEmpty);
      expect(worker.mail[guestId], hasLength(alreadySent ? 1 : 0));
      await guest.actions.sync();
      await host.actions.sync();
      expect(host.state.neighbors, isEmpty);
      expect(host.state.pendingPairs, isEmpty);
      expect((await host.container.read(socialStoreProvider.future)).isBlocked(guestId), isFalse);
    });
  }

  Future<(_DialogueRunner, _DialogueRunner, _VisitMemory, _VisitMemory)> enableDialogues() async {
    final guestRunner = _DialogueRunner(VisitSpeaker.guest);
    final hostRunner = _DialogueRunner(VisitSpeaker.host);
    final guestMemory = _VisitMemory('guest-scope');
    final hostMemory = _VisitMemory('host-scope');
    guest.visitModel = guestRunner;
    host.visitModel = hostRunner;
    guest.visitMemory = guestMemory;
    host.visitMemory = hostMemory;
    guest.restart();
    host.restart();
    await guest.actions.sync();
    await host.actions.sync();
    await pair();
    return (guestRunner, hostRunner, guestMemory, hostMemory);
  }

  Future<(_DialogueRunner, _DialogueRunner)> enableRealVisitMemory() async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async {
      if (call.method == 'getApplicationSupportDirectory') return _memorySupportPath;
      throw StateError('Unexpected path method ${call.method}');
    });
    addTearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('companion_identity_owner', _memorySourceKey);
    final guestRunner = _DialogueRunner(VisitSpeaker.guest);
    final hostRunner = _DialogueRunner(VisitSpeaker.host);
    guest.visitModel = guestRunner;
    host.visitModel = hostRunner;
    guest.realVisitMemory = true;
    host.realVisitMemory = true;
    guest.restart();
    host.restart();
    await guest.publish();
    await host.publish();
    await pair();
    expect(guest.memoryOpenCount + host.memoryOpenCount, 0);
    return (guestRunner, hostRunner);
  }

  Future<MemoryRow> seedPrivateMemory(_Phone phone, String text) async {
    final owner = await phone.openMemory();
    owner.store.saveManual(
      CompanionMemory(id: '11111111-1111-4111-8111-111111111111', text: text, kind: 'episode'),
      expectedRowRev: null,
      currentValueChange: true,
      realityKnown: true,
    );
    owner.changed();
    return owner.store.cards().single;
  }

  Future<void> awaitMemoryAcknowledgement(_Phone phone) async {
    await phone.memoryAcknowledged.future.timeout(const Duration(seconds: 10));
  }

  Future<void> syncReply(_Phone sender, _Phone receiver) async {
    final posts = (worker.mailPosts[receiver.id] ?? 0) + 1;
    await sender.actions.sync();
    await worker.untilMailPosts(receiver.id, posts);
  }

  Future<void> openDialogue({VisitGift gift = VisitGift.tea}) async {
    final posts = (worker.mailPosts[host.id] ?? 0) + 1;
    await guest.actions.sendVisit(host.id, gift: gift);
    await worker.untilMailPosts(host.id, posts);
  }

  Future<SocialStore> phoneStore(_Phone phone) => phone.container.read(socialStoreProvider.future);

  Future<Uint8List> injectDialogueFrame(
    String kind,
    Map<String, Object?> body, {
    _Phone? sender,
    _Phone? receiver,
  }) async {
    final sending = sender ?? guest;
    final receiving = receiver ?? host;
    final identity = await sending.container.read(socialIdentityProvider.future);
    final from = await const SocialCardCodec().verify((await phoneStore(sending)).ownWire!);
    final to = await const SocialCardCodec().verify((await phoneStore(receiving)).ownWire!);
    final frame = sealSocialMail(
      self: identity,
      from: from,
      to: to,
      kind: kind,
      at: worker.now.millisecondsSinceEpoch,
      body: body,
    );
    await sending.container.read(socialClientProvider).postMail(receiving.id, frame);
    return frame;
  }

  test('saved lone surrogates do not prevent reopening the porch and its journal', () async {
    await pair();
    const oldText = '旧文字\uD800';
    final store = await phoneStore(guest);
    final identity = await guest.container.read(socialIdentityProvider.future);
    final saved = await guest.codec.sign(
      guest.state.card!.copyWith(greetingLine: oldText),
      identity,
      updatedAtMs: worker.now.millisecondsSinceEpoch + 1,
    );
    store.savePublished(saved.card, saved.json);
    final hostWire = (await host.codec.verify((await phoneStore(host)).ownWire!)).canonical;
    final visitId = encodeSocialBase64(Uint8List(16));
    expect(
      store.startVisit(
        SocialVisit(
          id: visitId,
          localKey: visitId,
          selfRole: VisitSpeaker.guest,
          guest: saved.card,
          host: host.state.card!,
          guestWire: saved.canonical,
          hostWire: hostWire,
          rosterGeneration: store.rosterGeneration,
          admittedAt: worker.now,
          startedAt: worker.now,
          deadline: worker.now.add(const Duration(hours: 24)),
          finishedAt: worker.now,
          gift: VisitGift.none,
          prefix: [
            const VisitLine(VisitSpeaker.guest, oldText),
            const VisitLine(VisitSpeaker.host, '坐一会吧。'),
            const VisitLine(VisitSpeaker.guest, '谢谢你。'),
            const VisitLine(VisitSpeaker.host, '下次见。'),
          ],
          phase: SocialVisitPhase.done,
          realCount: 4,
          report: oldText,
        ),
      ),
      isTrue,
    );
    expect(
      store.receivePostcard(
        VisitPostcard(
          id: 'saved-journal',
          kind: PostcardKind.received,
          guest: host.state.card!,
          host: saved.card,
          at: worker.now,
          report: '旧报告\uDC00',
          guestGift: '',
          hostGift: '',
          transcript: [const VisitLine(VisitSpeaker.guest, oldText)],
        ),
      ),
      isTrue,
    );

    guest.restart();
    await guest.actions.sync();
    expect(guest.state.ready, isTrue);
    expect(guest.state.card!.greetingLine, oldText);
    expect(guest.state.postcards.single.report, '旧报告\uDC00');
    expect(guest.state.postcards.single.transcript.single.text, oldText);
    final restored = (await phoneStore(guest)).visit(visitId)!;
    expect(restored.report, oldText);
    expect(restored.prefix.first.text, oldText);
    expect((await guest.codec.verify(jsonDecode(restored.guestWire))).canonical, saved.canonical);
    expect(await guest.actions.createInvite(), isNotNull);
  });

  test('new malformed text is discarded without blocking good mail in the same batch', () async {
    await pair();
    final identity = await guest.container.read(socialIdentityProvider.future);
    final original = guest.state.card!;
    final badCard = await guest.codec.sign(
      original.copyWith(greetingLine: '新名片\uD800'),
      identity,
      updatedAtMs: worker.now.millisecondsSinceEpoch + 1,
    );
    final to = await host.codec.verify((await phoneStore(host)).ownWire!);
    await guest.container.read(socialClientProvider).postMail(
      host.id,
      sealSocialMail(
        self: identity,
        from: badCard,
        to: to,
        kind: 'card',
        at: worker.now.millisecondsSinceEpoch,
        body: const {},
      ),
    );
    for (final (id, text) in [('bad-report', '新报告\uDC00'), ('good-report', '客人留下了茶。')]) {
      await injectDialogueFrame('postcard', {
        'id': id,
        'at': worker.now.millisecondsSinceEpoch,
        'reportForHostOwner': text,
        'guestGift': '茶',
        'hostGift': '',
        'transcript': [
          {'speaker': 'guest', 'text': '我带来了茶。'},
        ],
      });
    }

    expect(worker.mail[host.id], hasLength(3));
    await host.actions.sync();
    expect(worker.mail[host.id], isEmpty);
    expect(host.state.neighbors.single.card.greetingLine, original.greetingLine);
    expect(host.state.postcards.single.report, '客人留下了茶。');
    expect((await phoneStore(host)).hasVisitReceipt('received.${guest.id}.bad-report'), isFalse);
    await host.actions.sync();
    expect(host.state.postcards, hasLength(1));
  });

  test('asynchronous neighbors each speak twice and remember one matching visit', () async {
    final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await host.actions.sync();
    await guest.until((state) => state.homecoming != null);
    await host.until((state) => state.postcards.isNotEmpty);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    await hostMemory.written.future.timeout(const Duration(seconds: 10));

    final sent = guest.state.postcards.single;
    final received = host.state.postcards.single;
    expect(received.id, 'received.${guest.id}.${sent.id}');
    for (final postcard in [sent, received]) {
      expect(
        postcard.transcript.map((line) => (line.speaker, line.text)),
        _dialogueLines.map((line) => (line.speaker, line.text)),
      );
      expect((postcard.guestGift, postcard.hostGift), ('桂花茶', '海边石子'));
      expect(postcard.at, worker.now);
    }
    expect(sent.report, startsWith('我带茶'));
    expect(received.report, startsWith('她带着茶'));
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(guestRunner.oldRunCalls + hostRunner.oldRunCalls, 0);
    expect([...guestRunner.contexts, ...hostRunner.contexts], everyElement(isNull));
    for (final memory in [guestMemory, hostMemory]) {
      expect(memory.captures, 1);
      expect(memory.recentReads, 0);
      expect(memory.rememberCalls, 1);
      expect(memory.events, hasLength(1));
      expect(memory.events.values.single.text, contains(_dialogueLines.first.text));
      expect(memory.events.values.single.text, contains(_dialogueLines.last.text));
      expect(memory.events.values.single.at, worker.now);
    }
    expect(guest.state.outing, isNull);
    expect(guest.state.visitFailure, isNull);
    expect(guest.runner.calls, isEmpty);
    expect(host.runner.calls, isEmpty);
  });

  test('real visit memory records both phones once with sharing off and no chat originals', () async {
    final (guestRunner, hostRunner) = await enableRealVisitMemory();
    expect(guest.state.shareVisitMemories, isFalse);
    expect(host.state.shareVisitMemories, isFalse);
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await host.actions.sync();
    await awaitMemoryAcknowledgement(guest);
    await awaitMemoryAcknowledgement(host);
    expect(guest.memoryOwner!.store.archiveId, isNot(host.memoryOwner!.store.archiveId));
    for (final phone in [guest, host]) {
      final store = phone.memoryOwner!.store;
      final card = store.cards().single;
      expect(phone.memoryOpenCount, 1);
      expect(card['source'], {'kind': 'social_visit'});
      expect(card['kind'], 'episode');
      expect(card['collection'], 'our_story');
      final character = card['character_id']! as String;
      expect(store.companionCharacter(character)!['source_key'], _memorySourceKey);
      expect(store.memoryRetrievalCandidates(characterId: character).single['id'], card['id']);
      expect(store.memoryRetrievalCandidates(characterId: null), isEmpty);
      expect(store.messages(), isEmpty);
      expect(card['text'], contains(_dialogueLines.first.text));
      expect(card['text'], contains(_dialogueLines.last.text));
      expect((await phoneStore(phone)).pendingVisitMemories(), isEmpty);
      expect(phone.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
      expect((phone.state.postcards.single.guestGift, phone.state.postcards.single.hostGift), ('桂花茶', '海边石子'));
    }
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect([...guestRunner.contexts, ...hostRunner.contexts], everyElement(isNull));
    expect(guestRunner.oldRunCalls + hostRunner.oldRunCalls, 0);
  });

  for (final forget in [false, true]) {
    test(
      'real visit memory ${forget ? 'honors forgetting' : 'resumes a pending write'} after a cold done restart',
      () async {
        final (guestRunner, hostRunner) = await enableRealVisitMemory();
        final seed = forget ? await seedPrivateMemory(guest, '曾经一起在院子里听过雨。') : null;
        await openDialogue();
        await syncReply(host, guest);
        await syncReply(guest, host);
        await syncReply(host, guest);

        final entered = Completer<void>();
        final release = Completer<void>();
        var hold = true;
        worker.beforeRequest = (request) async {
          if (hold && request.method == 'POST' && request.url.path == '/api/fish/v1/${host.id}/mail') {
            hold = false;
            entered.complete();
            await release.future;
          }
        };
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        await guest.actions.sync();
        await entered.future.timeout(const Duration(seconds: 10));
        final committed = await guest.visitCommitted.future.timeout(const Duration(seconds: 10));
        expect(committed.phase, SocialVisitPhase.done);
        expect(committed.memoryPending, isTrue);
        expect(committed.memoryText, isNotEmpty);
        final scope = committed.memoryScope!;
        expect(guest.memoryOwner!.store.cards(), hasLength(forget ? 1 : 0));
        if (seed != null) {
          guest.memoryOwner!.store.deleteCard(id: seed['id']! as String, expectedRowRev: seed['row_rev']! as int);
        }

        worker.advance(const Duration(hours: 1));
        guest.restart();
        expect(guest.memoryOwner, isNull);
        expect(guest.container.read(socialVisitMemoryProvider)!.isCurrent(scope), isFalse);
        expect((await phoneStore(guest)).visit(committed.localKey)!.memoryScope, scope);
        await guest.actions.sync();
        await awaitMemoryAcknowledgement(guest);
        final restored = (await phoneStore(guest)).visit(committed.localKey)!;
        expect(restored.memoryPending, isFalse);
        expect(restored.memoryText, isNull);
        expect(restored.memoryScope, scope);
        final memory = (await guest.openMemory()).store;
        if (forget) {
          expect(
            memory.cards(),
            isEmpty,
            reason: 'The old event must not capture a fresh permission after forgetting.',
          );
        } else {
          final card = memory.cards().single;
          expect(card['text'], committed.memoryText);
          expect(card['source'], {'kind': 'social_visit'});
          expect(card['source_at_ms'], committed.finishedAt!.millisecondsSinceEpoch);
        }
        expect(memory.messages(), isEmpty);
        expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
        expect(guest.state.postcards.single.at, committed.finishedAt);
        release.complete();
        await host.actions.sync();
        await awaitMemoryAcknowledgement(host);
        expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
      },
    );
  }

  test('real visit memory survives a cold closed summary with sharing off', () async {
    final (guestRunner, _) = await enableRealVisitMemory();
    var fail = true;
    guestRunner.beforeStep = (step) async {
      if (step == 'summary' && fail) {
        fail = false;
        throw const FormatException('The summary was interrupted before it could be saved.');
      }
    };
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    await guest.actions.sync();
    await guest.until((state) => state.visitFailure == SocialFailure.visitFailed);
    final visit = (await phoneStore(guest)).visit(guest.state.outing!.visitId!)!;
    expect(visit.phase, SocialVisitPhase.closed);
    expect(visit.memoryScope, isNotNull);
    expect(guest.memoryOwner!.store.cards(), isEmpty);
    worker.advance(const Duration(hours: 1));
    guest.restart();
    expect(guest.memoryOwner, isNull);
    expect(guest.container.read(socialVisitMemoryProvider)!.isCurrent(visit.memoryScope!), isFalse);
    await guest.actions.sync();
    final committed = await guest.visitCommitted.future.timeout(const Duration(seconds: 10));
    expect(committed.memoryPending, isTrue, reason: 'An unopened memory owner has not withdrawn the captured scope.');
    await awaitMemoryAcknowledgement(guest);
    final card = guest.memoryOwner!.store.cards().single;
    expect(card['source'], {'kind': 'social_visit'});
    expect(card['source_at_ms'], visit.finishedAt!.millisecondsSinceEpoch);
    expect(card['text'], contains(_dialogueLines.first.text));
    expect(card['text'], contains(_dialogueLines.last.text));
    expect(guest.state.shareVisitMemories, isFalse);
    expect(guestRunner.contexts, everyElement(isNull));
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary', 'summary']);
    await host.actions.sync();
    await awaitMemoryAcknowledgement(host);
  });

  test(
    'real visit memory supplies a redacted bounded excerpt after a cold active restart only when sharing is on',
    () async {
      final (guestRunner, hostRunner) = await enableRealVisitMemory();
      final text = '一起在院子看雨，联系邮箱 owner@example.com。${List.filled(90, '海风').join()}这里不应进入上下文。';
      await seedPrivateMemory(guest, text);
      await guest.actions.setShareVisitMemories(true);
      await openDialogue();
      final visit = (await phoneStore(guest)).visit(guest.state.outing!.visitId!)!;
      expect(visit.prefix, hasLength(1));
      expect(guestRunner.contexts.single, contains('一起在院子看雨'));
      expect(guestRunner.contexts.single, isNot(contains('owner@example.com')));
      expect(guestRunner.contexts.single!.characters.length, 120);
      guest.restart();
      expect(guest.memoryOwner, isNull);
      expect(guest.container.read(socialVisitMemoryProvider)!.isCurrent(visit.memoryScope!), isFalse);
      await guest.actions.sync();
      await syncReply(host, guest);
      await syncReply(guest, host);
      expect(guestRunner.calls, ['reply:0', 'reply:2']);
      final resumed = guestRunner.contexts.last;
      expect(resumed, isNotNull, reason: 'A cold owner must be opened before validating the saved sharing scope.');
      expect(resumed, contains('一起在院子看雨'));
      expect(resumed, isNot(contains('owner@example.com')));
      expect(resumed, isNot(contains('这里不应进入上下文')));
      expect(resumed!.characters.length, 120);
      await syncReply(host, guest);
      await syncReply(guest, host);
      await host.actions.sync();
      await awaitMemoryAcknowledgement(guest);
      await awaitMemoryAcknowledgement(host);
      expect(hostRunner.contexts, everyElement(isNull));
      expect(guest.memoryOwner!.store.messages(), isEmpty);
    },
  );

  testWidgets('a cold shared excerpt cannot start an old reply after a failed handoff', (tester) async {
    final previous = SharedPreferencesStorePlatform.instance;
    final disk = _HandoffDisk({...await previous.getAll()});
    SharedPreferencesStorePlatform.instance = disk;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });
    late _DialogueRunner guestRunner;
    late String visitId;
    late String hostId;
    await tester.runAsync(() async {
      final runners = await enableRealVisitMemory();
      guestRunner = runners.$1;
      await seedPrivateMemory(guest, '一起在院子里听过屋檐的雨。');
      await guest.actions.setShareVisitMemories(true);
      await openDialogue();
      visitId = guest.state.outing!.visitId!;
      hostId = host.id;
      await syncReply(host, guest);
      guest.restart();
      expect(guest.memoryOwner, isNull);
    });
    late WidgetRef room;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: guest.container,
        child: Consumer(
          builder: (context, ref, _) {
            room = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const watchdog = Duration(seconds: 10);
      final entered = Completer<void>();
      final release = Completer<void>();
      var hold = true;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async {
        if (call.method != 'getApplicationSupportDirectory') {
          throw StateError('Unexpected path method ${call.method}');
        }
        if (hold) {
          hold = false;
          entered.complete();
          await release.future;
        }
        return _memorySupportPath;
      });
      // Subscribe before starting the receive, so observing completion cannot
      // itself resume the provider and reconcile the handoff ahead of the model.
      final reconciled = Completer<void>();
      final listener = guest.container.listen(companionSocialProvider, (_, state) {
        if (state.ready && state.card == null && state.outing == null && !reconciled.isCompleted) {
          reconciled.complete();
        }
      });
      final receiving = guest.actions.sync();
      try {
        await entered.future.timeout(watchdog);
        await receiving.timeout(watchdog);
        final store = await phoneStore(guest);
        final generation = store.rosterGeneration;
        final epoch = room.read(socialRosterChangeProvider);
        final posts = worker.mailPosts[hostId] ?? 0;
        expect(store.visit(visitId)!.prefix, hasLength(2));
        expect(store.visit(visitId)!.memoryScope, isNotNull);
        expect(guestRunner.calls, ['reply:0']);
        expect(guest.memoryOwner, isNull);

        disk.rejectNameRemoval = true;
        expect(await companionAdoptIdentity(room, 'installed:another').timeout(watchdog), isFalse);
        expect(disk.rejectNameRemoval, isFalse);
        expect(await currentSocialRosterOwner(), isNull);
        expect(room.read(socialRosterChangeProvider), epoch);
        expect(store.rosterGeneration, generation);
        expect(store.ownWire, isNotNull);

        release.complete();
        await reconciled.future.timeout(watchdog);
        expect(guestRunner.calls, ['reply:0'], reason: 'A withdrawn companion must not spend a model call on G1.');
        expect(worker.mailPosts[hostId] ?? 0, posts);
        expect(store.visit(visitId)!.phase, SocialVisitPhase.cancelled);
        expect(guest.state.outing, isNull);
      } finally {
        if (!release.isCompleted) release.complete();
        await receiving.timeout(watchdog);
        listener.close();
        binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async {
          if (call.method == 'getApplicationSupportDirectory') return _memorySupportPath;
          throw StateError('Unexpected path method ${call.method}');
        });
      }
    });
  });

  testWidgets('a pending companion handoff blocks the next host dialogue after a failed reply', (tester) async {
    const watchdog = Duration(seconds: 10);
    const oldKey = 'installed:host-a', newKey = 'installed:host-b';
    const oldPersona = '喜欢在海边听雨。', newPersona = '喜欢在山间种花。';
    late _HeldOwnerHandoffDisk disk;
    late Completer<void> correctionEntered, failCorrection, lateReply;
    late _Phone other;
    Future<bool>? adopting;
    final calls = <({String persona, String name, int slot, bool correction, int tokens})>[];
    await tester.runAsync(() async {
      // Construct the platform and model Futures in the same real async zone
      // as the controllers; the outer widget build only supplies a WidgetRef.
      final previous = SharedPreferencesStorePlatform.instance;
      disk = _HeldOwnerHandoffDisk({
        ...await previous.getAll(),
        'flutter.companion_identity_owner': oldKey,
        'flutter.companion_identity_handoff_v1': jsonEncode([1, oldKey]),
        'flutter.companion_name': '旧伙伴',
        'flutter.companion_persona_v1': jsonEncode({'custom': oldPersona, 'callMe': ''}),
        'flutter.companion_identity_v1:$newKey': jsonEncode({'name': '新伙伴', 'custom': newPersona}),
      });
      correctionEntered = Completer<void>();
      failCorrection = Completer<void>();
      lateReply = Completer<void>();
      SharedPreferencesStorePlatform.instance = disk;
      SharedPreferences.resetStatic();
      addTearDown(() {
        if (!disk.release.isCompleted) disk.release.complete();
        if (!failCorrection.isCompleted) failCorrection.complete();
        if (!lateReply.isCompleted) lateReply.complete();
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });
      guest.visitModel = _DialogueRunner(VisitSpeaker.guest);
      host.visitModel = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
        final scene = jsonDecode(input.substring(0, input.indexOf('\n'))) as Map;
        calls.add((
          persona: scene['persona'] as String,
          name: (scene['self'] as Map)['fishName'] as String,
          slot: scene['nextSlot'] as int,
          correction: system.contains('Return the complete JSON with the specified fields'),
          tokens: maxTokens,
        ));
        if (calls.length == 1) return '{"text":';
        if (calls.length == 2) {
          correctionEntered.complete();
          await failCorrection.future;
          return '{"text":[]}';
        }
        await lateReply.future;
        return '{"text":"来窗边坐一会吧。","giftName":"海边石子"}';
      }, () => 'zh');
      guest.restart();
      host.restart();
      other = _Phone(worker, '小螺')..visitModel = _DialogueRunner(VisitSpeaker.guest);
      addTearDown(other.dispose);
      await guest.publish();
      await host.publish();
      await other.publish();
      await pair();
      final invite = (await host.actions.createInvite())!;
      await other.actions.acceptInvite(invite.link.toString());
      await host.actions.sync();
      await other.actions.sync();
      await host.actions.sync();
      expect(other.id, isNot(guest.id));
      expect(host.state.neighbors.map((peer) => peer.card.fishId), unorderedEquals([guest.id, other.id]));
      for (final phone in [guest, host, other]) {
        final listener = phone.container.listen(companionSocialProvider, (_, _) {});
        addTearDown(listener.close);
        await phone.actions.sync();
      }
    });
    late WidgetRef room;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: host.container,
        child: Consumer(
          builder: (context, ref, _) {
            room = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      await room.read(companionPersonaProvider.notifier).ready;
      expect(room.read(companionPersonaProvider).custom, oldPersona);
      expect(host.state.shareVisitMemories, isFalse);
      final hostId = host.id;
      final hostName = host.state.card!.fishName;
      final store = await phoneStore(host);
      final keys = <String>[];
      var failed = false;
      try {
        for (final phone in [guest, other]) {
          final posts = (worker.mailPosts[hostId] ?? 0) + 1;
          await phone.actions.sendVisit(hostId, gift: VisitGift.tea);
          await worker.untilMailPosts(hostId, posts);
          // The POST counter advances before mailSent; settle each genuine G0.
          await phone.actions.sync();
          keys.add('received.${phone.id}.${phone.state.outing!.visitId!}');
        }
        await host.actions.sync();
        await correctionEntered.future.timeout(watchdog);
        final before = [for (final key in keys) store.visit(key)!];
        expect(before.map((visit) => (visit.selfRole, visit.phase, visit.prefix.length)), [
          (VisitSpeaker.host, SocialVisitPhase.active, 1),
          (VisitSpeaker.host, SocialVisitPhase.active, 1),
        ]);
        expect(store.pendingVisits(), hasLength(2));
        final epoch = room.read(socialRosterChangeProvider);
        final generation = store.rosterGeneration;
        final posts = [worker.mailPosts[guest.id], worker.mailPosts[other.id]];
        final expectedCalls = [(oldPersona, hostName, 1, false, 3000), (oldPersona, hostName, 1, true, 3000)];
        expect(calls.map((call) => (call.persona, call.name, call.slot, call.correction, call.tokens)), expectedCalls);
        var adoptionFinished = false;
        disk.holdOwner = newKey;
        adopting = companionAdoptIdentity(room, newKey).then((value) {
          adoptionFinished = true;
          return value;
        });
        await disk.entered.future.timeout(watchdog);
        expect(room.read(companionNameProvider), '新伙伴');
        expect(room.read(companionPersonaProvider).custom, newPersona);
        expect(adoptionFinished, isFalse);
        expect(room.read(socialRosterChangeProvider), epoch);
        expect(store.rosterGeneration, generation);

        failCorrection.complete();
        // Only the ready persona Future, synchronous SQLite, and this model's
        // pure Future callbacks remain; one event turn drains those microtasks.
        await Future<void>.delayed(Duration.zero);
        expect(adoptionFinished, isFalse);
        expect(
          calls.map((call) => (call.persona, call.name, call.slot, call.correction, call.tokens)),
          expectedCalls,
          reason: 'A new host reply must wait for the pending companion handoff.',
        );

        disk.release.complete();
        expect(await adopting!.timeout(watchdog), isTrue);
        lateReply.complete();
        // Preferences are shared by this fixture. Only the host reconciles B;
        // neither guest is driven after the handoff begins.
        await host.actions.sync().timeout(watchdog);
        expect(store.rosterGeneration, generation + 1);
        for (final old in before) {
          final retired = store.visit(old.localKey)!;
          expect(retired.phase, SocialVisitPhase.cancelled);
          expect(retired.revision, greaterThan(old.revision));
          expect(retired.prefix.map((line) => line.text), old.prefix.map((line) => line.text));
          expect(store.hasVisitReceipt(old.localKey), isFalse);
        }
        expect(calls, hasLength(2));
        expect(store.pendingMail(), isEmpty);
        expect(store.pendingVisitMemories(), isEmpty);
        expect(host.state.postcards, isEmpty);
        expect([worker.mailPosts[guest.id], worker.mailPosts[other.id]], posts);
        expect(worker.mail[guest.id], isEmpty);
        expect(worker.mail[other.id], isEmpty);
      } catch (_) {
        failed = true;
        rethrow;
      } finally {
        if (!disk.release.isCompleted) disk.release.complete();
        if (!failCorrection.isCompleted) failCorrection.complete();
        if (!lateReply.isCompleted) lateReply.complete();
        try {
          // Observe both cleanups before the registered teardown restores prefs.
          // A cleanup failure must not replace the assertion that exposed it.
          await Future.wait<void>([
            if (adopting case final pending?) pending.then<void>((_) {}).timeout(watchdog),
            host.actions.sync().timeout(watchdog),
          ], eagerError: false);
        } catch (_) {
          if (!failed) rethrow;
        }
      }
    });
  });

  test('switching to manual during asynchronous memory capture keeps her home', () async {
    final (guestRunner, hostRunner, guestMemory, _) = await enableDialogues();
    final entered = Completer<void>();
    final release = Completer<void>();
    guestMemory.beforeCapture = () async {
      entered.complete();
      await release.future;
    };
    await guest.actions.setPace(const SocialPace(pace: VisitPace.daily));
    final postsBefore = worker.mailPosts[host.id] ?? 0;
    final errors = <Object>[];
    final automatic = guest.actions.sync().catchError(errors.add);
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      expect(guest.state.outing, isNull);
      expect(guestRunner.calls, isEmpty);
      await guest.actions.setPace(const SocialPace(pace: VisitPace.manual));
      expect(guest.state.pace.pace, VisitPace.manual);
      expect((await phoneStore(guest)).pace.pace, VisitPace.manual);
    } finally {
      guestMemory.beforeCapture = null;
      if (!release.isCompleted) release.complete();
      await automatic;
    }

    expect(errors, isEmpty);
    expect((await phoneStore(guest)).pendingVisits(), isEmpty);
    expect(guest.state.outing, isNull);
    expect(guestRunner.calls, isEmpty);
    expect(hostRunner.calls, isEmpty);
    expect(worker.mailPosts[host.id] ?? 0, postsBefore);
  });

  test('a host capture cannot admit an old card under a newer durable roster generation', () async {
    final (_, hostRunner, _, hostMemory) = await enableDialogues();
    final entered = Completer<void>();
    final release = Completer<void>();
    hostMemory.beforeCapture = () async {
      entered.complete();
      await release.future;
    };
    await openDialogue();
    final store = await phoneStore(host);
    final generation = store.rosterGeneration;
    final errors = <Object>[];
    final receiving = host.actions.sync().catchError(errors.add);
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('companion_identity_owner', 'installed:another');
      await prefs.setString('companion_identity_handoff_v1', '[1,"installed:another"]');
      final otherConnection = SocialStore.open(host.directory.path);
      try {
        expect(otherConnection.reconcileRoster('[1,"installed:another"]'), isTrue);
      } finally {
        otherConnection.close();
      }
      expect(store.rosterGeneration, generation + 1);
      expect(store.ownWire, isNull);
    } finally {
      hostMemory.beforeCapture = null;
      if (!release.isCompleted) release.complete();
      await receiving;
    }
    expect(errors, isEmpty);
    expect(store.pendingVisits(), isEmpty);
    expect(hostRunner.calls, isEmpty);
  });

  for (final role in VisitSpeaker.values) {
    test('asynchronous ${role.name} missing model waits for an explicit retry', () async {
      final (guestRunner, hostRunner, _, _) = await enableDialogues();
      final phone = role == VisitSpeaker.guest ? guest : host;
      final peer = role == VisitSpeaker.guest ? host : guest;
      final runner = role == VisitSpeaker.guest ? guestRunner : hostRunner;
      final firstStep = role == VisitSpeaker.guest ? 'reply:0' : 'reply:1';
      var configured = false;
      runner.beforeStep = (_) async {
        if (!configured) throw const SocialException(SocialFailure.noModel);
      };
      final postsBefore = worker.mailPosts[peer.id] ?? 0;
      if (role == VisitSpeaker.guest) {
        await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
        await guest.until((state) => state.visitFailure == SocialFailure.noModel);
      } else {
        await openDialogue();
        await host.actions.sync();
        await hostRunner.untilStep(firstStep);
      }
      final visitId = guest.state.outing!.visitId!;
      for (var i = 0; i < 3; i++) {
        await phone.actions.sync();
      }
      expect(phone.state.hasRetryableVisits, isTrue);
      expect(runner.calls, [firstStep]);
      expect(worker.mailPosts[peer.id] ?? 0, postsBefore);
      expect(guest.state.outing!.transcript, hasLength(role == VisitSpeaker.guest ? 0 : 1));

      configured = true;
      await phone.actions.retryVisit(visitId: 'another-visit');
      expect(phone.state.hasRetryableVisits, isTrue);
      expect(runner.calls, [firstStep]);
      await phone.actions.retryVisit(visitId: visitId);
      await worker.untilMailPosts(peer.id, postsBefore + 1);
      if (role == VisitSpeaker.guest) await syncReply(host, guest);
      await syncReply(guest, host);
      await syncReply(host, guest);
      await syncReply(guest, host);
      await host.actions.sync();
      await guest.until((state) => state.homecoming != null);
      await host.until((state) => state.postcards.isNotEmpty);
      expect(phone.state.hasRetryableVisits, isFalse);
      expect(runner.calls, [firstStep, firstStep, role == VisitSpeaker.guest ? 'reply:2' : 'reply:3', 'summary']);
      expect(guest.state.postcards, hasLength(1));
      expect(host.state.postcards, hasLength(1));
      expect(guest.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
      expect(host.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
    });
  }

  test('asynchronous host format failure waits for an explicit retry', () async {
    final (guestRunner, hostRunner, _, _) = await enableDialogues();
    var failReply = true;
    hostRunner.beforeStep = (step) async {
      if (step == 'reply:1' && failReply) {
        failReply = false;
        throw const FormatException('The host reply could not be read.');
      }
    };
    await openDialogue();
    final visitId = guest.state.outing!.visitId!;
    final postsBefore = worker.mailPosts[guest.id];
    await host.actions.sync();
    await hostRunner.untilStep('reply:1');
    for (var i = 0; i < 3; i++) {
      await host.actions.sync();
    }
    await host.actions.retryVisit(visitId: 'another-visit');
    await host.actions.sync();
    expect(hostRunner.calls, ['reply:1']);
    expect(host.state.hasRetryableVisits, isTrue);
    expect(worker.mailPosts[guest.id], postsBefore);
    final paused = (await phoneStore(host)).visit('received.${guest.id}.$visitId')!;
    expect(paused.phase, SocialVisitPhase.active);
    expect(paused.prefix, hasLength(1));

    final retriedPost = (worker.mailPosts[guest.id] ?? 0) + 1;
    await host.actions.retryVisit(visitId: visitId);
    await worker.untilMailPosts(guest.id, retriedPost);
    await syncReply(guest, host);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    expect(hostRunner.calls, ['reply:1', 'reply:1', 'reply:3', 'summary']);
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(
      hostRunner.replyPrefixes.take(2).map((prefix) => prefix.single.text),
      everyElement(_dialogueLines.first.text),
    );
    expect(host.state.postcards.single.transcript, hasLength(4));
    expect(host.state.hasRetryableVisits, isFalse);
  });

  test('asynchronous closed summary survives empty sync and needs explicit retry', () async {
    final (guestRunner, hostRunner, guestMemory, _) = await enableDialogues();
    var failSummary = true;
    guestRunner.beforeStep = (step) async {
      if (step == 'summary' && failSummary) {
        failSummary = false;
        throw const FormatException('The visit summary could not be read.');
      }
    };
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    final finishedAt = worker.now;
    await guest.actions.sync();
    await guest.until((state) => state.visitFailure == SocialFailure.visitFailed);
    final visitId = guest.state.outing!.visitId!;
    final closed = (await phoneStore(guest)).visit(visitId)!;
    expect(closed.phase, SocialVisitPhase.closed);
    expect(closed.prefix.map((line) => line.text), _dialogueLines.map((line) => line.text));
    expect(closed.finishedAt, finishedAt);
    expect(guest.state.postcards, isEmpty);
    expect(hostRunner.calls, ['reply:1', 'reply:3']);

    // The room acknowledges an error bubble automatically; that does not
    // authorize another model call against the same committed transcript.
    guest.actions.acknowledgeHomecoming();
    for (var i = 0; i < 3; i++) {
      await guest.actions.sync();
    }
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(guest.state.visitFailure, isNull);
    expect(guest.state.outing!.transcript, hasLength(4));
    expect(guest.state.hasRetryableVisits, isTrue);

    worker.advance(const Duration(hours: 2));
    final ending = (worker.mailPosts[host.id] ?? 0) + 1;
    await guest.actions.retryVisit(visitId: visitId);
    await worker.untilMailPosts(host.id, ending);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary', 'summary']);
    expect(
      guestRunner.summaryTranscripts.map((lines) => lines.map((line) => line.text).toList()),
      everyElement(_dialogueLines.map((line) => line.text).toList()),
    );
    expect(guest.state.postcards.single.at, finishedAt);
    expect(host.state.postcards.single.at, worker.now);
    expect(guestMemory.events.values.single.at, finishedAt);
    expect(guest.state.hasRetryableVisits, isFalse);
    expect(guest.state.outing, isNull);
  });

  test('asynchronous committed turns survive restart and duplicate delivery after a lost POST response', () async {
    final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
    worker.loseNextPostResponseFor = host.id;
    await openDialogue();
    final opening = Map<String, Object?>.of(worker.mail[host.id]!.single);
    final guestBeforeRestart = await phoneStore(guest);
    expect(guestBeforeRestart.pendingMail(), hasLength(1));
    expect(guestBeforeRestart.pendingVisits().single.prefix, hasLength(1));
    expect(guestRunner.calls, ['reply:0']);

    final replay = (worker.mailPosts[host.id] ?? 0) + 1;
    guest.restart();
    await guest.actions.sync();
    await worker.untilMailPosts(host.id, replay);
    expect(worker.mail[host.id], hasLength(2));
    expect(worker.mail[host.id]!.map((entry) => entry['body']), everyElement(opening['body']));
    expect(guestRunner.calls, ['reply:0']);
    expect((await phoneStore(guest)).pendingMail(), isEmpty);

    worker.preserveNextAckFor = host.id;
    await syncReply(host, guest);
    expect(worker.mail[host.id], hasLength(2));
    host.restart();
    await host.actions.sync();
    expect(worker.mail[host.id], isEmpty);
    expect(hostRunner.calls, ['reply:1']);
    expect(hostMemory.captures, 1);
    await syncReply(guest, host);
    await syncReply(host, guest);
    worker.duplicateNextPostFor = host.id;
    await syncReply(guest, host);
    expect(worker.mail[host.id], hasLength(2));
    worker.preserveNextAckFor = host.id;
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    await hostMemory.written.future.timeout(const Duration(seconds: 10));

    final sentId = guest.state.postcards.single.id;
    guest.restart();
    host.restart();
    await guest.actions.sync();
    await host.actions.sync();
    await guest.actions.sync();
    await host.actions.sync();
    expect(worker.mail[host.id], isEmpty);
    expect(guest.state.postcards.single.id, sentId);
    expect(host.state.postcards.single.id, 'received.${guest.id}.$sentId');
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(guestMemory.events, hasLength(1));
    expect(hostMemory.events, hasLength(1));
    // A restart may also cross the independent memory-store acknowledgement.
    // The event key, not the number of writer attempts, prevents duplication.
    expect(guestMemory.rememberCalls, inInclusiveRange(1, 2));
    expect(hostMemory.rememberCalls, inInclusiveRange(1, 2));
    expect(guest.state.neighbors.single.visitsToday, 1);
    expect((await phoneStore(guest)).pendingVisits(), isEmpty);
    expect((await phoneStore(host)).pendingVisits(), isEmpty);
  });

  test('the host daily cap admits one neighbor and sends the next visitor home to finish locally', () async {
    final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
    final otherRunner = _DialogueRunner(VisitSpeaker.guest);
    final otherMemory = _VisitMemory('other-guest-scope');
    final other = _Phone(worker, '小螺')
      ..visitModel = otherRunner
      ..visitMemory = otherMemory;
    addTearDown(other.dispose);
    other.restart();
    await other.publish();
    final invite = (await host.actions.createInvite())!;
    await other.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await other.actions.sync();
    await host.actions.sync();
    expect(other.id, isNot(guest.id));
    expect(other.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.map((neighbor) => neighbor.card.fishId), unorderedEquals([guest.id, other.id]));
    expect(other.state.pendingPairs, isEmpty);

    for (final phone in [guest, host, other]) {
      final room = phone.container.listen(companionSocialProvider, (_, _) {});
      addTearDown(room.close);
      await phone.actions.sync();
    }
    expect(host.state.hostDailyCap, 5);
    await host.actions.setHostDailyCap(1);
    expect(host.state.hostDailyCap, 1);
    expect(host.state.receiveGuests, isTrue);
    expect(host.state.hidden, isFalse);
    final sameDay = worker.now;
    final hostStore = await phoneStore(host);

    await openDialogue();
    final firstId = guest.state.outing!.visitId!;
    // Finish the opening's send before a later POST can satisfy a reply barrier.
    await guest.actions.sync();
    for (final (sender, receiver) in [(host, guest), (guest, host), (host, guest), (guest, host)]) {
      await syncReply(sender, receiver);
      await sender.actions.sync();
    }
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    await host.actions.sync();
    await hostMemory.written.future.timeout(const Duration(seconds: 10));
    final first = (await phoneStore(guest)).visit(firstId)!;
    final admitted = hostStore.visit('received.${guest.id}.$firstId')!;
    expect((first.phase, first.realCount), (SocialVisitPhase.done, 4));
    expect((admitted.phase, admitted.selfRole, admitted.realCount), (SocialVisitPhase.done, VisitSpeaker.host, 4));
    expect(admitted.admittedAt, sameDay);
    expect(guest.state.homecoming?.id, firstId);
    for (final postcard in [guest.state.postcards.single, host.state.postcards.single]) {
      expect(
        postcard.transcript.map((line) => (line.speaker, line.text)),
        _dialogueLines.map((line) => (line.speaker, line.text)),
      );
    }
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(hostMemory.captures, 1);
    expect(hostMemory.rememberCalls, 1);
    expect(worker.mail[guest.id], isEmpty);
    expect(worker.mail[host.id], isEmpty);

    final openingPosts = (worker.mailPosts[host.id] ?? 0) + 1;
    await other.actions.sendVisit(host.id, gift: VisitGift.tea);
    await worker.untilMailPosts(host.id, openingPosts);
    await other.actions.sync();
    final secondId = other.state.outing!.visitId!;
    final terminalPosts = (worker.mailPosts[host.id] ?? 0) + 2;
    await host.actions.sync();
    final refusal = await openSocialMail(
      await other.container.read(socialIdentityProvider.future),
      base64Url.decode(base64Url.normalize(worker.mail[other.id]!.single['body']! as String)),
    );
    expect(refusal.from.card.fishId, host.id);
    expect(refusal.kind, 'visit_decline');
    expect(refusal.body, {'id': secondId, 'turn': 1});
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(hostMemory.captures, 1);

    await other.actions.sync();
    await other.until((state) => state.homecoming != null);
    await worker.untilMailPosts(host.id, terminalPosts);
    await otherMemory.written.future.timeout(const Duration(seconds: 10));
    final second = (await phoneStore(other)).visit(secondId)!;
    expect((second.phase, second.realCount), (SocialVisitPhase.done, 1));
    expect(SocialStore.localDay(second.admittedAt), SocialStore.localDay(admitted.admittedAt));
    expect(second.prefix.first.text, _dialogueLines.first.text);
    expect(second.prefix, hasLength(4));
    expect(other.state.outing, isNull);
    expect(other.state.homecoming?.id, secondId);
    expect(other.state.postcards.single.at, sameDay);
    expect(otherRunner.calls, ['reply:0', 'complete:1', 'summary']);

    await host.actions.sync();
    expect(host.state.postcards, hasLength(2));
    expect(hostStore.visit('received.${other.id}.$secondId'), isNull);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(hostMemory.captures, 1);
    expect(hostMemory.rememberCalls, 1);
    expect(hostMemory.events, hasLength(1));
    expect(guestRunner.oldRunCalls + otherRunner.oldRunCalls + hostRunner.oldRunCalls, 0);
    expect(worker.now, sameDay);
    expect(worker.mail[guest.id], isEmpty);
    expect(worker.mail[other.id], isEmpty);
    expect(worker.mail[host.id], isEmpty);
  });

  test('closed reception brings the guest home after one inbox round trip without host model calls', () async {
    final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
    final guestRoom = guest.container.listen(companionSocialProvider, (_, _) {});
    final hostRoom = host.container.listen(companionSocialProvider, (_, _) {});
    addTearDown(guestRoom.close);
    addTearDown(hostRoom.close);
    await guest.actions.sync();
    await host.actions.sync();
    await host.actions.setReceiveGuests(false);
    await openDialogue();
    final visitId = guest.state.outing!.visitId!;
    final startedAt = worker.now;
    final terminalPosts = (worker.mailPosts[host.id] ?? 0) + 2;

    final guestId = guest.id;
    final hostId = host.id;
    final reads = <String, int>{};
    worker.beforeRequest = (request) async {
      for (final id in [guestId, hostId]) {
        if (request.method == 'GET' && request.url.path == '/api/fish/v1/$id/mail') {
          reads.update(id, (count) => count + 1, ifAbsent: () => 1);
        }
      }
    };

    await host.actions.sync();
    final refusal = await openSocialMail(
      await guest.container.read(socialIdentityProvider.future),
      base64Url.decode(base64Url.normalize(worker.mail[guest.id]!.single['body']! as String)),
    );
    expect(refusal.kind, 'visit_decline');
    expect(refusal.body, {'id': visitId, 'turn': 1});
    expect(hostRunner.calls, isEmpty);
    expect(hostMemory.captures, 0);

    await guest.actions.sync();
    await guest.until((state) => state.homecoming != null);
    await worker.untilMailPosts(host.id, terminalPosts);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    expect(reads, {hostId: 1, guestId: 1});
    final completed = (await phoneStore(guest)).visit(visitId)!;
    expect(completed.phase, SocialVisitPhase.done);
    expect(completed.realCount, 1);
    expect(completed.prefix.first.text, _dialogueLines.first.text);
    expect(guest.state.outing, isNull);
    expect(guest.state.postcards.single.at, startedAt);
    expect(guestRunner.calls, ['reply:0', 'complete:1', 'summary']);

    await host.actions.sync();
    expect(reads, {hostId: 2, guestId: 1});
    expect(host.state.postcards, hasLength(1));
    expect(hostRunner.calls, isEmpty);
    expect(hostMemory.captures, 0);
    expect(hostMemory.events, isEmpty);
    expect(worker.mail[guest.id], isEmpty);
    expect(worker.mail[host.id], isEmpty);
  });

  test('a declined opening retries after response loss without repeating the local completion', () async {
    final (guestRunner, hostRunner, _, hostMemory) = await enableDialogues();
    await host.actions.setReceiveGuests(false);
    await openDialogue();
    final visitId = guest.state.outing!.visitId!;
    worker.loseNextPostResponseFor = guest.id;
    await expectLater(host.actions.sync(), _failsWith(SocialFailure.offline));
    expect(worker.mail[host.id], hasLength(1));

    host.restart();
    await host.actions.sync();
    expect(worker.mail[host.id], isEmpty);
    expect(worker.mail[guest.id], hasLength(2));
    await guest.actions.sync();
    await guest.until((state) => state.homecoming != null);
    expect((await phoneStore(guest)).visit(visitId)!.realCount, 1);
    expect(guestRunner.calls, ['reply:0', 'complete:1', 'summary']);
    expect(hostRunner.calls, isEmpty);
    expect(hostMemory.captures, 0);
    expect(guest.state.postcards, hasLength(1));
  });

  for (final forward in [false, true]) {
    test('mail backoff follows elapsed time when the wall clock jumps ${forward ? 'forward' : 'backward'}', () async {
      await pair();
      final hostId = host.id;
      final store = await phoneStore(guest);
      var posts = 0;
      worker.beforeRequest = (request) async {
        if (request.method == 'POST' && request.url.path == '/api/fish/v1/$hostId/mail') posts++;
      };
      addTearDown(() => worker.beforeRequest = null);
      worker.rejectedMailStatus[hostId] = 429;
      worker.mailRetryAfter[hostId] = '60';
      const greeting = '校好时间以后，茶还留在窗边。';
      await guest.actions.publishCard(guest.state.card!.copyWith(greetingLine: greeting));
      expect(posts, 1);
      final pendingId = store.pendingMail().single.id;
      worker.rejectedMailStatus.remove(hostId);

      // Correct the calendar without advancing the already existing elapsed clock.
      worker.now = forward
          ? worker.now.add(const Duration(days: 1))
          : worker.now.subtract(const Duration(days: 1));
      await guest.actions.sync();
      expect(posts, 1, reason: 'A wall-clock jump must not end the sending pause.');
      expect(store.pendingMail().map((mail) => mail.id), [pendingId]);
      worker.advance(const Duration(seconds: 59));
      await guest.actions.sync();
      expect(posts, 1);
      expect(store.pendingMail().map((mail) => mail.id), [pendingId]);

      worker.advance(const Duration(seconds: 1));
      await guest.actions.sync();
      expect(posts, 2, reason: 'The queued card must leave after sixty elapsed seconds.');
      expect(store.pendingMail(), isEmpty);
      expect(worker.mail[hostId], hasLength(1));
      await host.actions.sync();
      expect(host.state.neighbors.single.card.greetingLine, greeting);
    });
  }

  test('Retry-After pauses all queued mail while inbox reads and acknowledgements continue', () async {
    await pair();
    final other = _Phone(worker, '新邻居');
    addTearDown(other.dispose);
    await other.publish();
    final invite = (await guest.actions.createInvite())!;
    await other.actions.acceptInvite(invite.link.toString());
    await guest.actions.sync();
    await other.actions.sync();
    await guest.actions.sync();
    final guestId = guest.id;
    final targets = guest.state.neighbors.map((neighbor) => neighbor.card.fishId).toList();
    expect(targets, hasLength(2));
    final store = await phoneStore(guest);
    final attempts = <String>[];
    var reads = 0;
    var acknowledgements = 0;
    worker.beforeRequest = (request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/mail') && targets.contains(request.url.pathSegments[3])) {
        attempts.add(request.url.pathSegments[3]);
      }
      if (request.method == 'GET' && path == '/api/fish/v1/$guestId/mail') reads++;
      if (request.method == 'POST' && path == '/api/fish/v1/$guestId/mail/ack') {
        expect((jsonDecode(request.body) as Map)['ids'], isNotEmpty);
        acknowledgements++;
      }
    };
    addTearDown(() => worker.beforeRequest = null);
    worker.rejectedMailStatus[targets.first] = 429;
    worker.mailRetryAfter[targets.first] = '60';
    await guest.actions.publishCard(guest.state.card!.copyWith(greetingLine: '我把茶放在窗边。'));
    expect(attempts, [targets.first]);
    expect(store.pendingMail(), hasLength(2));
    worker.rejectedMailStatus.remove(targets.first);

    // A peer's incoming update must still be read and ACKed during the pause.
    await host.actions.publishCard(host.state.card!.copyWith(greetingLine: '窗边的位置还留着。'));
    expect(worker.mail[guestId], hasLength(1));
    worker.advance(const Duration(seconds: 59));
    await guest.actions.sync();
    await guest.actions.sync();
    expect(reads, 2);
    expect(acknowledgements, 1);
    expect(worker.mail[guestId], isEmpty);
    expect(attempts, [targets.first]);
    expect(store.pendingMail(), hasLength(2));
    for (final target in targets) {
      expect(worker.mail[target], isEmpty);
    }

    worker.advance(const Duration(seconds: 1));
    await guest.actions.sync();
    expect(reads, 3);
    expect(attempts, [targets.first, targets.first, targets.last]);
    expect(store.pendingMail(), isEmpty);
    for (final receiver in [host, other]) {
      expect(worker.mail[receiver.id], hasLength(1));
      await receiver.actions.sync();
      expect(receiver.state.neighbors.single.card.greetingLine, '我把茶放在窗边。');
    }
  });

  test('Retry-After keeps an unanswered opening until the decline can be sent', () async {
    final (guestRunner, hostRunner, _, hostMemory) = await enableDialogues();
    await host.actions.setReceiveGuests(false);
    await openDialogue();
    await guest.actions.sync();
    final guestId = guest.id;
    final hostId = host.id;
    final opening = Map<String, Object?>.of(worker.mail[hostId]!.single);
    final visitId = guest.state.outing!.visitId!;
    var attempts = 0;
    var reads = 0;
    var acknowledgements = 0;
    worker.beforeRequest = (request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path == '/api/fish/v1/$guestId/mail') attempts++;
      if (request.method == 'GET' && path == '/api/fish/v1/$hostId/mail') reads++;
      if (request.method == 'POST' && path == '/api/fish/v1/$hostId/mail/ack') {
        expect((jsonDecode(request.body) as Map)['ids'], isNotEmpty);
        acknowledgements++;
      }
    };
    addTearDown(() => worker.beforeRequest = null);
    worker.rejectedMailStatus[guestId] = 429;
    worker.mailRetryAfter[guestId] = '60';
    await expectLater(host.actions.sync(), _failsWith(SocialFailure.rateLimited));
    expect(attempts, 1);
    expect(worker.mail[hostId], [opening]);
    worker.rejectedMailStatus.remove(guestId);

    await guest.actions.publishCard(guest.state.card!.copyWith(greetingLine: '我把茶放在窗边。'));
    expect(worker.mail[hostId], hasLength(2));
    worker.advance(const Duration(seconds: 59));
    await host.actions.sync();
    await host.actions.sync();
    expect(reads, 3);
    expect(acknowledgements, 1);
    expect(attempts, 1);
    expect(worker.mail[hostId], [opening]);

    worker.advance(const Duration(seconds: 1));
    await host.actions.sync();
    expect(reads, 4);
    expect(acknowledgements, 2);
    expect(attempts, 2);
    expect(worker.mail[hostId], isEmpty);
    final recipient = await SocialIdentity.load(guest.identity);
    final delivered = worker.mail[guestId]!.single;
    final mail = await openSocialMail(
      recipient,
      base64Url.decode(base64Url.normalize(delivered['body']! as String)),
    );
    expect(mail.kind, 'visit_decline');
    expect(mail.body, {'id': visitId, 'turn': 1});
    expect((await phoneStore(host)).pendingVisits(), isEmpty);
    expect(hostRunner.calls, isEmpty);
    expect(hostRunner.oldRunCalls, 0);
    expect(hostMemory.captures, 0);
    expect(hostMemory.rememberCalls, 0);
    expect(guestRunner.calls, ['reply:0']);
  });

  test('foreground pairing still posts during backoff without shortening an earlier deadline', () async {
    await pair();
    final hostId = host.id;
    final attempts = <String>[];
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == '/api/fish/v1/$hostId/mail') {
        attempts.add(request.url.path);
      }
    };
    addTearDown(() => worker.beforeRequest = null);
    worker.rejectedMailStatus[hostId] = 429;
    worker.mailRetryAfter[hostId] = '3600';
    await guest.actions.publishCard(guest.state.card!.copyWith(greetingLine: '我把茶放在窗边。'));
    expect(attempts, hasLength(1));

    final invite = (await host.actions.createInvite())!;
    worker.mailRetryAfter[hostId] = '60';
    await expectLater(guest.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.rateLimited));
    expect(attempts, hasLength(2));
    final store = await phoneStore(guest);
    expect(store.pendingMail(), hasLength(2));
    expect(guest.state.pendingPairs.single.card.fishId, hostId);
    worker.rejectedMailStatus.remove(hostId);

    worker.advance(const Duration(seconds: 60));
    await guest.actions.sync();
    expect(attempts, hasLength(2));
    expect(store.pendingMail(), hasLength(2));
    expect(worker.mail[hostId], isEmpty);

    worker.advance(const Duration(seconds: 3540));
    await guest.actions.sync();
    expect(attempts, hasLength(4));
    expect(store.pendingMail(), isEmpty);
    expect(worker.mail[hostId], hasLength(2));
  });

  for (final status in [429, 503]) {
    test('a declined visitor blocked by HTTP $status does not block another neighbor pairing', () async {
      final (guestRunner, hostRunner, _, _) = await enableDialogues();
      await host.actions.setReceiveGuests(false);
      await openDialogue();
      final inbox = worker.mail[host.id]!;
      inbox.add({...inbox.single, 'id': 'repeated-refused-opening'});
      final other = _Phone(worker, '新邻居');
      addTearDown(other.dispose);
      await other.publish();
      final invite = (await host.actions.createInvite())!;
      await other.actions.acceptInvite(invite.link.toString());

      final attempts = <String, int>{};
      worker.beforeRequest = (request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/mail')) {
          final recipient = request.url.pathSegments[3];
          attempts.update(recipient, (count) => count + 1, ifAbsent: () => 1);
        }
      };
      worker.rejectedMailStatus[guest.id] = status;
      final failure = status == 429 ? SocialFailure.rateLimited : SocialFailure.offline;
      await expectLater(host.actions.sync(), _failsWith(failure));
      expect(attempts[guest.id], 1);
      expect(attempts[other.id], 1);
      expect(inbox, hasLength(2));
      await other.actions.sync();
      expect(other.state.neighbors.single.card.fishId, host.id);
      expect(host.state.neighbors.map((neighbor) => neighbor.card.fishId), contains(other.id));

      await expectLater(host.actions.sync(), _failsWith(failure));
      expect(attempts[guest.id], 2);
      expect(attempts[other.id], 1);
      expect(inbox, hasLength(2));
      expect(hostRunner.calls, isEmpty);

      worker.rejectedMailStatus.remove(guest.id);
      await host.actions.sync();
      expect(inbox, isEmpty);
      final terminalPosts = (worker.mailPosts[host.id] ?? 0) + 2;
      await guest.actions.sync();
      await guest.until((state) => state.homecoming != null);
      await worker.untilMailPosts(host.id, terminalPosts);
      await host.actions.sync();
      expect(guestRunner.calls, ['reply:0', 'complete:1', 'summary']);
      expect(hostRunner.calls, isEmpty);
      expect(guest.state.postcards, hasLength(1));
      expect(host.state.postcards, hasLength(1));
    });
  }

  test('hidden reception silently acknowledges an opening without a decline', () async {
    final (guestRunner, hostRunner, _, hostMemory) = await enableDialogues();
    await host.actions.setReceiveGuests(false);
    await openDialogue();
    await host.actions.setHidden(true);
    final before = worker.mailPosts[guest.id];
    await host.actions.sync();
    await guest.actions.sync();
    expect(worker.mailPosts[guest.id], before);
    expect(worker.mail[host.id], isEmpty);
    expect(guest.state.outing!.waitingForReply, isTrue);
    expect(guestRunner.calls, ['reply:0']);
    expect(hostRunner.calls, isEmpty);
    expect(hostMemory.captures, 0);
  });

  test('closing accepted reception and a late decline preserve the advanced dialogue', () async {
    final (guestRunner, hostRunner, _, _) = await enableDialogues();
    await openDialogue();
    final visitId = guest.state.outing!.visitId!;
    final opening = Map<String, Object?>.of(worker.mail[host.id]!.single);
    await syncReply(host, guest);
    await host.actions.setReceiveGuests(false);
    worker.mail[host.id]!.add({...opening, 'id': 'repeated-accepted-opening'});
    final before = worker.mailPosts[guest.id];
    await host.actions.sync();
    expect(worker.mailPosts[guest.id], before);
    expect(hostRunner.calls, ['reply:1']);

    await syncReply(guest, host);
    await injectDialogueFrame('visit_decline', {'id': visitId, 'turn': 1}, sender: host, receiver: guest);
    await guest.actions.sync();
    final active = (await phoneStore(guest)).visit(visitId)!;
    expect(active.phase, SocialVisitPhase.active);
    expect(active.realCount, 3);
    expect(active.prefix.map((line) => line.text), _dialogueLines.take(3).map((line) => line.text));
    expect(guestRunner.calls, ['reply:0', 'reply:2']);
    expect(guest.state.outing!.waitingForReply, isTrue);
    expect(worker.mail[guest.id], isEmpty);
  });

  test('a missing host card stays in fallback after admission is interrupted', () async {
    const watchdog = Duration(seconds: 10);
    late _InterruptedVisitStore store;
    final phone = _Phone(
      worker,
      '出门的小鱼',
      openStore: (path) => store = _InterruptedVisitStore(sqlite3.open('$path/social.sqlite')),
    );
    addTearDown(phone.dispose);
    final guestRunner = _DialogueRunner(VisitSpeaker.guest);
    final hostRunner = _DialogueRunner(VisitSpeaker.host);
    phone.visitModel = guestRunner;
    host.visitModel = hostRunner;
    host.restart();
    await phone.publish();
    await host.actions.sync();
    final invite = (await host.actions.createInvite())!;
    await phone.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await phone.actions.sync();
    await host.actions.sync();
    await host.actions.setHidden(true);
    await pumpEventQueue();

    final guestId = phone.id;
    final hostId = host.id;
    expect(phone.state.neighbors.single.card.fishId, hostId);
    expect(worker.cards.containsKey(hostId), isFalse);
    expect(worker.mail[hostId], isEmpty);
    final posts = worker.mailPosts[hostId] ?? 0;
    var cardReads = 0;
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == '/api/fish/v1/$hostId/card') cardReads++;
    };
    addTearDown(() => worker.beforeRequest = null);

    final interruption = StateError('Stopped after the visit admission committed.');
    store.interruptAfterStart = interruption;
    await expectLater(
      phone.actions.sendVisit(hostId, gift: VisitGift.tea),
      throwsA(same(interruption)),
    );
    final admitted = store.pendingVisits().single;
    expect(admitted.prefix, isEmpty);
    expect(admitted.realCount, 0);
    expect(store.pendingMail(), isEmpty);
    expect(guestRunner.calls, isEmpty);
    expect(hostRunner.calls, isEmpty);
    expect(worker.mailPosts[hostId] ?? 0, posts);
    expect(cardReads, 1);

    final firstStep = Completer<String>();
    guestRunner.beforeStep = (step) async {
      if (!firstStep.isCompleted) firstStep.complete(step);
    };
    addTearDown(() => guestRunner.beforeStep = null);
    // Reopen the actual committed database with the same identity, without
    // another card lookup or a clock advance that could conceal lost fallback.
    phone.restart();
    await phone.actions.sync();
    expect(await firstStep.future.timeout(watchdog), 'complete:0');
    await worker.untilMailPosts(hostId, posts + 2);
    await phone.actions.sync();

    final completed = store.visit(admitted.localKey)!;
    final sent = phone.state.postcards.single;
    expect(completed.phase, SocialVisitPhase.done);
    expect(completed.realCount, 0);
    expect(completed.admittedAt, admitted.admittedAt);
    expect(sent.id, admitted.id);
    expect(phone.state.homecoming?.id, admitted.id);
    expect(phone.state.outing, isNull);
    expect(sent.transcript.map((line) => line.text), [
      for (var i = 0; i < 4; i++) '补完的第 $i 句话。',
    ]);
    expect(guestRunner.calls, ['complete:0', 'summary']);
    expect(guestRunner.oldRunCalls, 0);
    expect(cardReads, 1);
    expect(store.pendingVisits(), isEmpty);
    expect(store.pendingMail(), isEmpty);

    final identity = await SocialIdentity.load(host.identity);
    final delivered = <SocialMail>[];
    for (final frame in worker.mail[hostId]!) {
      final mail = await openSocialMail(
        identity,
        base64Url.decode(base64Url.normalize(frame['body']! as String)),
      );
      delivered.add(mail);
    }
    expect(delivered.map((mail) => mail.kind), ['visit_end', 'postcard']);
    expect(delivered.first.body['realCount'], 0);
    for (final mail in delivered) {
      expect(mail.from.card.fishId, guestId);
      expect(mail.body['id'], admitted.id);
      expect(mail.body['transcript'], [
        for (final line in sent.transcript) {'speaker': line.speaker.name, 'text': line.text},
      ]);
    }

    await host.actions.sync();
    expect(
      host.state.postcards.single.transcript.map((line) => line.text),
      sent.transcript.map((line) => line.text),
    );
    expect(hostRunner.calls, isEmpty);
    expect(hostRunner.oldRunCalls, 0);
    expect((await phoneStore(host)).pendingVisits(), isEmpty);
    expect(worker.mail[hostId], isEmpty);
  });

  test('a host opening after fallback keeps the guest report without another model call', () async {
    final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
    final guestId = guest.id;
    final hostId = host.id;
    host.restart();
    // Keep the host container unopened until all three letters have arrived.
    final opening = (worker.mailPosts[hostId] ?? 0) + 1;
    await guest.actions.sendVisit(hostId, gift: VisitGift.tea);
    await worker.untilMailPosts(hostId, opening);
    final visitId = guest.state.outing!.visitId!;
    worker.advance(const Duration(hours: 25));
    final endings = (worker.mailPosts[hostId] ?? 0) + 2;
    await guest.actions.sync();
    await worker.untilMailPosts(hostId, endings);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    expect(hostRunner.calls, isEmpty);
    expect(worker.mail[hostId], hasLength(3));

    await host.actions.sync();
    await hostMemory.written.future.timeout(const Duration(seconds: 10));

    final visit = (await phoneStore(host)).visit('received.$guestId.$visitId')!;
    final sent = guest.state.postcards.single;
    final received = host.state.postcards.single;
    expect(visit.phase, SocialVisitPhase.done);
    expect(visit.realCount, 1);
    expect(received.report, '我来过啦，谢谢窗边的座位。');
    expect(received.transcript.map((line) => (line.speaker, line.text)),
        sent.transcript.map((line) => (line.speaker, line.text)));
    expect(hostRunner.calls, isEmpty);
    expect(guestRunner.calls, ['reply:0', 'complete:1', 'summary']);
    expect(hostMemory.events, hasLength(1));
    final remembered = hostMemory.events.values.single.text;
    expect(remembered, contains('补完的第 2 句话。'));
    expect(remembered, contains('补完的第 3 句话。'));
    final quoted = jsonDecode(remembered.split('\n')[2]) as Map;
    expect((quoted['quotes'] as List).map((line) => (line as Map)['origin']), everyElement('simulated'));
    expect(worker.mail[hostId], isEmpty);
  });

  test("a host with no model of her own still gets the guest's report", () async {
    final (_, hostRunner, _, _) = await enableDialogues();
    hostRunner.beforeStep = (_) async => throw const SocialException(SocialFailure.noModel);
    await openDialogue();
    await host.actions.sync();
    worker.advance(const Duration(hours: 24));
    final endings = (worker.mailPosts[host.id] ?? 0) + 2;
    await guest.actions.sync();
    await worker.untilMailPosts(host.id, endings);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    expect(host.state.postcards.single.transcript, hasLength(4));
  });

  for (final listening in [false, true]) {
    for (final boundary in ['mail', 'model']) {
      test('putting away the room pauses $boundary work with ${listening ? 'a listener' : 'no listener'} and reopening resumes it', () async {
        const watchdog = Duration(seconds: 10);
        final (_, hostRunner) = await enableRealVisitMemory();
        final guestId = guest.id;
        final hostId = host.id;
        bool hidden() => !guest.container.read(slimModeProvider).shows(SlimFeature.companion);
        final model = _ResumableVisitModel(hidden);
        guest.visitModel = DiplomaticRunner(model.call, () => 'zh');
        guest.restart();
        final slim = guest.container.read(slimModeProvider.notifier);
        await slim.ready;
        final actions = guest.actions;
        await actions.sync();
        // CompanionPage keeps this manual listener while another route covers it.
        final room = listening
            ? guest.container.listen(companionSocialProvider.select((state) => state.visitFailure), (_, _) {})
            : null;
        addTearDown(() => room?.close());
        await guest.container.pump();
        await actions.sync();

        final mailEntered = Completer<void>();
        final releaseMail = Completer<void>();
        final modelEntered = Completer<void>();
        final releaseModel = Completer<void>();
        final modelCancelled = Completer<void>();
        final modelReturned = Completer<void>();
        final hiddenRequests = <String>[];
        var holdMail = false;
        var heldMail = false;
        var heldModel = false;
        worker.beforeRequest = (request) async {
          final parts = request.url.pathSegments;
          if (parts.length < 5 || parts.take(3).join('/') != 'api/fish/v1') return;
          final fish = parts[3];
          final route = parts.skip(4).join('/');
          final outbound = request.method == 'POST' && route == 'mail' || request.method == 'GET' && route == 'card';
          final fromGuest = outbound ? fish == hostId : fish == guestId;
          if (fromGuest && hidden()) hiddenRequests.add('${request.method} $route');
          if (holdMail && !heldMail && request.method == 'GET' && fish == guestId && route == 'mail') {
            heldMail = true;
            mailEntered.complete();
            await releaseMail.future;
          }
        };
        model.beforeStep = (step, cancelled) async {
          if (boundary != 'model' || step != 'reply:2' || heldModel) return;
          heldModel = true;
          expect(cancelled, isNotNull);
          unawaited(cancelled!.then((_) => modelCancelled.complete()));
          modelEntered.complete();
          await releaseModel.future;
          modelReturned.complete();
        };
        addTearDown(() {
          worker.beforeRequest = null;
          model.beforeStep = null;
          if (!releaseMail.isCompleted) releaseMail.complete();
          if (!releaseModel.isCompleted) releaseModel.complete();
        });

        await openDialogue();
        await syncReply(host, guest);
        final store = await phoneStore(guest);
        final visitId = guest.state.outing!.visitId!;
        holdMail = boundary == 'mail';
        final polling = actions.sync();
        if (boundary == 'mail') {
          await mailEntered.future.timeout(watchdog);
        } else {
          await modelEntered.future.timeout(watchdog);
          await polling;
        }
        final before = store.visit(visitId)!;
        final callbacksBeforeHide = model.callbacks.length;
        final postsBeforeHide = worker.mailPosts[hostId] ?? 0;

        await slim.show(SlimFeature.companion, false);
        await guest.container.pump();
        if (boundary == 'model') await modelCancelled.future.timeout(watchdog);
        releaseMail.complete();
        releaseModel.complete();
        await polling.timeout(watchdog);
        if (boundary == 'model') await modelReturned.future.timeout(watchdog);
        await guest.container.pump();
        // A captured sync must also stay quiet while the real setting is off.
        // It does not wait for the separate dialogue task to finish.
        await actions.sync();
        await guest.container.pump();

        expect(model.callbacks, hasLength(callbacksBeforeHide));
        expect(model.callbacks.where((call) => call.hidden), isEmpty);
        expect(hiddenRequests, isEmpty);
        expect(worker.mailPosts[hostId] ?? 0, postsBeforeHide);
        expect(worker.mail[guestId], hasLength(boundary == 'mail' ? 1 : 0));
        final paused = store.visit(visitId)!;
        expect(paused.phase, SocialVisitPhase.active);
        expect(paused.revision, before.revision);
        expect(paused.prefix.map((line) => line.text), before.prefix.map((line) => line.text));
        expect(paused.memoryScope, before.memoryScope);
        expect(store.snapshot(worker.now).neighbors.single.card.fishId, hostId);
        expect(store.snapshot(worker.now).neighbors.single.visitsToday, 1);

        // Showing the feature permits its existing room/sync entry again.
        // The switch itself is not required to start a new request.
        await slim.show(SlimFeature.companion, true);
        await actions.sync();
        await worker.untilMailPosts(hostId, postsBeforeHide + 1);
        await syncReply(host, guest);
        await syncReply(guest, host);
        await host.actions.sync();
        await awaitMemoryAcknowledgement(guest);
        await awaitMemoryAcknowledgement(host);
        final visits = [store.visit(visitId)!, (await phoneStore(host)).visit('received.$guestId.$visitId')!];
        expect(visits.map((visit) => visit.phase), everyElement(SocialVisitPhase.done));
        expect(visits.map((visit) => visit.realCount), [4, 4]);
        expect(model.callbacks.map((call) => call.step), [
          'reply:0', if (boundary == 'model') 'reply:2', 'reply:2', 'summary',
        ]);
        expect(model.callbacks.where((call) => call.hidden || call.formatRetry), isEmpty);
        expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
        for (final phone in [guest, host]) {
          expect(phone.state.neighbors, hasLength(1));
          expect(phone.state.postcards, hasLength(1));
          expect(phone.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
          expect(phone.memoryOwner!.store.cards(), hasLength(1));
          expect(phone.memoryOwner!.store.cards().single['text'], contains(_dialogueLines.last.text));
          expect((await phoneStore(phone)).pendingVisitMemories(), isEmpty);
        }
      });
    }
  }

  test('putting away the room stops expiry when an empty inbox read returns', () async {
    final (guestRunner, _, _, _) = await enableDialogues();
    await openDialogue();
    final guestId = guest.id;
    final visitId = guest.state.outing!.visitId!;
    final before = (await phoneStore(guest)).visit(visitId)!;
    worker.advance(before.deadline.add(const Duration(seconds: 1)).difference(worker.now));
    final entered = Completer<void>();
    final release = Completer<void>();
    var held = false;
    worker.beforeRequest = (request) async {
      if (!held && request.method == 'GET' && request.url.path == '/api/fish/v1/$guestId/mail') {
        held = true;
        expect(worker.mail[guestId], isEmpty);
        entered.complete();
        await release.future;
      }
    };
    addTearDown(() {
      worker.beforeRequest = null;
      if (!release.isCompleted) release.complete();
    });
    // A cold controller has no earlier dialogue task that could expire the
    // visit before this deliberately held first inbox read begins.
    guest.restart();
    final slim = guest.container.read(slimModeProvider.notifier);
    await slim.ready;
    final actions = guest.actions;
    final polling = actions.sync();
    await entered.future.timeout(const Duration(seconds: 10));
    final store = await phoneStore(guest);
    await slim.show(SlimFeature.companion, false);
    release.complete();
    await polling;
    await actions.sync();
    await guest.container.pump();
    final paused = store.visit(visitId)!;
    expect(paused.phase, SocialVisitPhase.active);
    expect(paused.revision, before.revision);
    expect(paused.prefix, hasLength(1));
    expect(guestRunner.calls, ['reply:0']);
  });

  for (final hidden in [true, false]) {
    test('a cold ${hidden ? 'hidden' : 'shown'} room waits for loaded slim preferences before opening social work', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = _HeldSlimPreferences({
        'flutter.${SlimModeController.key}': <String>[if (hidden) 'companion'],
      });
      SharedPreferencesStorePlatform.instance = prefs;
      final secrets = _IdentityReadStore();
      var storeOpens = 0;
      var modelCallbacks = 0;
      var inboxGets = 0;
      final phone = _Phone(worker, '等待设置的小鱼', secrets: secrets, openStore: (path) {
        storeOpens++;
        return SocialStore.open(path);
      });
      phone.visitModel = DiplomaticRunner(({
        required String system,
        required String input,
        required int maxTokens,
        Future<void>? cancelled,
      }) async {
        modelCallbacks++;
        throw StateError('An unopened room has no dialogue to generate.');
      }, () => 'zh');
      worker.beforeRequest = (request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/mail')) inboxGets++;
      };
      addTearDown(() {
        worker.beforeRequest = null;
        if (!prefs.release.isCompleted) prefs.release.complete();
        phone.dispose();
        SharedPreferences.setMockInitialValues({});
      });
      final slim = phone.container.read(slimModeProvider.notifier);
      final actions = phone.actions;
      var finished = false;
      final polling = actions.sync().then((_) => finished = true);
      await prefs.entered.future.timeout(const Duration(seconds: 10));
      await phone.container.pump();
      final beforeLoaded = [secrets.identityReads, storeOpens, modelCallbacks, inboxGets];
      final finishedBeforeLoaded = finished;
      expect(phone.container.read(slimModeProvider).loaded, isFalse);
      prefs.release.complete();
      await slim.ready;
      await polling;
      await phone.container.pump();
      expect(beforeLoaded, [0, 0, 0, 0]);
      expect(finishedBeforeLoaded, isFalse);
      if (hidden) {
        expect([secrets.identityReads, storeOpens, modelCallbacks, inboxGets], [0, 0, 0, 0]);
        expect(secrets.values, isEmpty);
      } else {
        expect(secrets.identityReads, greaterThan(0));
        expect(storeOpens, 1);
        expect(modelCallbacks, 0);
        expect(inboxGets, greaterThan(0));
        expect(phone.state.ready, isTrue);
      }
    });
  }

  test('an idle paired room restores its saved state after being put away and shown again', () async {
    await pair();
    final slim = guest.container.read(slimModeProvider.notifier);
    await slim.ready;
    final actions = guest.actions;
    final room = guest.container.listen(companionSocialProvider.select((state) => state.visitFailure), (_, _) {});
    addTearDown(room.close);
    await guest.container.pump();
    await actions.sync();
    final before = guest.state;
    final store = await phoneStore(guest);
    final revision = store.revision;
    expect(before.ready, isTrue);
    expect(before.outing, isNull);
    expect(before.neighbors, hasLength(1));

    await slim.show(SlimFeature.companion, false);
    await guest.container.pump();
    await actions.sync();
    await guest.container.pump();
    expect(store.snapshot(worker.now).neighbors, hasLength(1));
    await slim.show(SlimFeature.companion, true);
    await actions.sync();
    await guest.container.pump();

    final restored = guest.state;
    expect(store.revision, revision, reason: 'Showing the room does not need to rewrite its saved data.');
    expect(restored.ready, isTrue);
    expect(restored.card?.fishId, before.card!.fishId);
    expect(restored.neighbors.map((peer) => peer.card.fishId), before.neighbors.map((peer) => peer.card.fishId));
  });

  test('showing the room resumes a visit after a hidden sync finishes without another manual poll', () async {
    const watchdog = Duration(seconds: 10);
    final (guestRunner, hostRunner) = await enableRealVisitMemory();
    final slim = guest.container.read(slimModeProvider.notifier);
    await slim.ready;
    final actions = guest.actions;
    final room = guest.container.listen(companionSocialProvider.select((state) => state.visitFailure), (_, _) {});
    addTearDown(room.close);
    await guest.container.pump();
    await actions.sync();
    await openDialogue();
    await actions.sync();
    final guestId = guest.id;
    final hostId = host.id;
    final store = await phoneStore(guest);
    final visitId = guest.state.outing!.visitId!;
    final before = store.visit(visitId)!;
    final postsBeforeHide = worker.mailPosts[hostId] ?? 0;
    final automaticRead = Completer<void>();
    var awaitingShow = false;
    var hiddenReads = 0;
    worker.beforeRequest = (request) async {
      if (request.method != 'GET' || request.url.path != '/api/fish/v1/$guestId/mail') return;
      if (!guest.container.read(slimModeProvider).shows(SlimFeature.companion)) {
        hiddenReads++;
      } else if (awaitingShow && !automaticRead.isCompleted) {
        automaticRead.complete();
      }
    };
    addTearDown(() => worker.beforeRequest = null);

    await slim.show(SlimFeature.companion, false);
    await guest.container.pump();
    // The room listener keeps the rebuilt controller alive. Its captured sync
    // completes while hidden; showing the feature must not reuse that future.
    await actions.sync().timeout(watchdog);
    await guest.container.pump();
    expect(guest.container.read(slimModeProvider).shows(SlimFeature.companion), isFalse);
    final replyPosts = (worker.mailPosts[guestId] ?? 0) + 1;
    await host.actions.sync();
    await worker.untilMailPosts(guestId, replyPosts);
    expect(worker.mail[guestId], hasLength(1));
    expect(guestRunner.calls, ['reply:0']);
    expect(hiddenReads, 0);
    expect(worker.mailPosts[hostId], postsBeforeHide);
    final paused = store.visit(visitId)!;
    expect(paused.phase, SocialVisitPhase.active);
    expect(paused.revision, before.revision);
    expect(paused.prefix.map((line) => line.text), before.prefix.map((line) => line.text));

    awaitingShow = true;
    await slim.show(SlimFeature.companion, true);
    // No manual guest sync here: the real show setting must receive H0 and
    // produce G1 through its existing automatic room entry.
    await automaticRead.future.timeout(watchdog);
    await worker.untilMailPosts(hostId, postsBeforeHide + 1);
    expect(guestRunner.calls, ['reply:0', 'reply:2']);
    expect(worker.mail[guestId], isEmpty);
    expect(store.visit(visitId)!.prefix, hasLength(3));

    await syncReply(host, guest);
    await syncReply(guest, host);
    await host.actions.sync();
    await awaitMemoryAcknowledgement(guest);
    await awaitMemoryAcknowledgement(host);
    final visits = [store.visit(visitId)!, (await phoneStore(host)).visit('received.$guestId.$visitId')!];
    expect(visits.map((visit) => visit.phase), everyElement(SocialVisitPhase.done));
    expect(visits.map((visit) => visit.realCount), [4, 4]);
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    for (final phone in [guest, host]) {
      expect(phone.state.postcards, hasLength(1));
      expect(phone.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
      expect(phone.memoryOwner!.store.cards(), hasLength(1));
      expect(phone.memoryOwner!.store.cards().single['text'], contains(_dialogueLines.last.text));
      expect((await phoneStore(phone)).pendingVisitMemories(), isEmpty);
    }
    expect(worker.mail[guestId], isEmpty);
    expect(worker.mail[hostId], isEmpty);
  });

  test('showing her again syncs a room that stayed open while she was put away', () async {
    await pair();
    final slim = guest.container.read(slimModeProvider.notifier);
    await slim.ready;
    final room = guest.container.listen(companionSocialProvider.select((state) => state.ready), (_, _) {});
    addTearDown(room.close);
    await guest.actions.sync();
    final guestId = guest.id;
    await slim.show(SlimFeature.companion, false);
    await guest.container.pump();
    final read = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == '/api/fish/v1/$guestId/mail' && !read.isCompleted) {
        read.complete();
      }
    };
    addTearDown(() => worker.beforeRequest = null);
    await guest.container.pump();
    expect(read.isCompleted, isFalse);

    await slim.show(SlimFeature.companion, true);
    await read.future.timeout(const Duration(seconds: 10));
  });

  test('a snapshot started before the deadline preserves an on-time reply received later', () async {
    const watchdog = Duration(seconds: 10);
    final (guestRunner, hostRunner) = await enableRealVisitMemory();
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    final guestId = guest.id;
    final store = await phoneStore(guest);
    final visitId = guest.state.outing!.visitId!;
    final deadline = store.visit(visitId)!.deadline;
    worker.advance(deadline.subtract(const Duration(seconds: 5)).difference(worker.now));

    final snapshotMade = Completer<void>();
    final releaseSnapshot = Completer<void>();
    final releaseCompletion = Completer<void>();
    var mailReads = 0;
    guest.afterResponse = (request, response) async {
      if (request.method != 'GET' || request.url.path != '/api/fish/v1/$guestId/mail') return;
      mailReads++;
      if (mailReads != 1) return;
      // The worker has already encoded an empty snapshot. Mail posted while
      // this response is in transit cannot appear in its response bytes.
      expect((jsonDecode(response.body) as Map)['frames'], isEmpty);
      snapshotMade.complete();
      await releaseSnapshot.future;
    };
    guestRunner.beforeStep = (step) async {
      if (step == 'complete:3') await releaseCompletion.future;
    };
    addTearDown(() {
      guest.afterResponse = null;
      guestRunner.beforeStep = null;
      if (!releaseSnapshot.isCompleted) releaseSnapshot.complete();
      if (!releaseCompletion.isCompleted) releaseCompletion.complete();
    });

    final firstRead = guest.actions.sync();
    await snapshotMade.future.timeout(watchdog);
    worker.advance(const Duration(seconds: 4));
    await syncReply(host, guest);
    final frame = worker.mail[guestId]!.single;
    expect(frame['at'], deadline.subtract(const Duration(seconds: 1)).millisecondsSinceEpoch);
    final identity = await guest.container.read(socialIdentityProvider.future);
    final reply = await openSocialMail(identity, base64Url.decode(base64Url.normalize(frame['body']! as String)));
    expect(reply.kind, 'visit_reply');
    expect(reply.body['turn'], 3);
    expect(reply.body['text'], _dialogueLines.last.text);

    final terminalPosts = (worker.mailPosts[host.id] ?? 0) + 1;
    worker.advance(const Duration(seconds: 2));
    releaseSnapshot.complete();
    await firstRead.timeout(watchdog);
    // A second explicit read sees the relay's on-time H1. If completion was
    // wrongly started, hold it until this read has had a chance to admit H1.
    await guest.actions.sync().timeout(watchdog);
    releaseCompletion.complete();
    await worker.untilMailPosts(host.id, terminalPosts);
    await awaitMemoryAcknowledgement(guest);
    await host.actions.sync();
    await awaitMemoryAcknowledgement(host);

    final visits = [store.visit(visitId)!, (await phoneStore(host)).visit('received.$guestId.$visitId')!];
    expect(mailReads, 2, reason: 'Each explicit sync performs one inbox read.');
    expect(visits.map((visit) => visit.phase), everyElement(SocialVisitPhase.done));
    expect(visits.map((visit) => visit.realCount), [4, 4]);
    for (final visit in visits) {
      expect(visit.prefix.map((line) => line.text), _dialogueLines.map((line) => line.text));
    }
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    for (final phone in [guest, host]) {
      final memory = phone.memoryOwner!.store;
      expect(memory.cards(), hasLength(1));
      expect(memory.cards().single['source'], {'kind': 'social_visit'});
      expect(memory.cards().single['text'], contains(_dialogueLines.last.text));
      expect(memory.messages(), isEmpty);
      expect((await phoneStore(phone)).pendingVisitMemories(), isEmpty);
      expect(phone.state.postcards, hasLength(1));
      expect(phone.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
    }
    expect(worker.mail[guestId], isEmpty);
  });

  test('a reply that reached the relay in time counts when the guest reopens after the deadline', () async {
    final (guestRunner, _, _, _) = await enableDialogues();
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    final visitId = guest.state.outing!.visitId!;
    worker.advance(const Duration(hours: 25));
    guest.restart();
    await guest.actions.sync();
    final visit = (await phoneStore(guest)).visit(visitId)!;
    expect(visit.realCount, 4);
    expect(visit.prefix.map((line) => line.text), _dialogueLines.map((line) => line.text));
    expect(guestRunner.calls, isNot(contains('complete:3')));
  });

  test('an on-time reply survives a failed first inbox read after the deadline', () async {
    final (guestRunner, _, _, _) = await enableDialogues();
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    final guestId = guest.id;
    final visitId = guest.state.outing!.visitId!;
    final reply = Map<String, Object?>.of(worker.mail[guestId]!.single);
    worker.advance(const Duration(hours: 25));
    worker.failNextMailGetFor = guestId;
    guest.restart();

    await expectLater(guest.actions.sync(), _failsWith(SocialFailure.offline));
    // The failed poll still schedules dialogue recovery. Let that work run
    // before retrying; otherwise the successful GET can hide the bad fallback.
    await pumpEventQueue();
    expect(worker.mail[guestId], [reply]);
    await guest.actions.sync();
    await guestRunner.untilStep('summary');

    final visit = (await phoneStore(guest)).visit(visitId)!;
    expect(visit.realCount, 4);
    expect(visit.prefix.map((line) => line.text), _dialogueLines.map((line) => line.text));
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(worker.mail[guestId], isEmpty);
  });

  test('publishing a card leaves an expired unsent opening for the next successful inbox read', () async {
    final (guestRunner, _, _, _) = await enableDialogues();
    final hostId = host.id;
    final attempted = Completer<void>();
    worker.rejectedMailStatus[hostId] = 503;
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == '/api/fish/v1/$hostId/mail' && !attempted.isCompleted) {
        attempted.complete();
      }
    };
    await guest.actions.sendVisit(hostId, gift: VisitGift.tea);
    await attempted.future.timeout(const Duration(seconds: 10));
    await pumpEventQueue();
    final store = await phoneStore(guest);
    final visitId = guest.state.outing!.visitId!;
    final opening = store.pendingMail().single.id;
    worker.beforeRequest = null;
    worker.rejectedMailStatus.remove(hostId);
    worker.advance(const Duration(hours: 25));

    await guest.actions.publishCard(guest.state.card!.copyWith(greetingLine: '窗边的位置还留着。'));

    final visit = store.visit(visitId)!;
    expect(visit.phase, SocialVisitPhase.active);
    expect(visit.prefix, hasLength(1));
    expect(store.pendingMail().single.id, opening);
    expect(guestRunner.calls, ['reply:0']);
    final recipient = await SocialIdentity.load(host.identity);
    final frame = worker.mail[hostId]!.single;
    final mail = await openSocialMail(recipient, base64Url.decode(base64Url.normalize(frame['body']! as String)));
    expect(mail.kind, 'card');
  });

  for (final legacyFirst in [false, true]) {
    test('asynchronous fallback freezes real lines with ${legacyFirst ? 'legacy postcard' : 'ending'} first', () async {
      final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
      await openDialogue();
      await syncReply(host, guest);
      await syncReply(guest, host);
      await syncReply(host, guest);
      final lateReply = Map<String, Object?>.of(worker.mail[guest.id]!.single);
      worker.mail[guest.id]!.clear();
      final visitId = guest.state.outing!.visitId!;
      final releaseCompletion = Completer<void>();
      addTearDown(() {
        if (!releaseCompletion.isCompleted) releaseCompletion.complete();
      });
      guestRunner.beforeStep = (step) async {
        if (step == 'complete:3') await releaseCompletion.future;
      };
      worker.advance(const Duration(hours: 24));
      await guest.actions.sync();
      await guestRunner.untilStep('complete:3');
      final frozen = (await phoneStore(guest)).visit(visitId)!;
      expect(frozen.phase, SocialVisitPhase.fallback);
      expect(frozen.realCount, 3);
      expect(frozen.prefix.map((line) => line.text), _dialogueLines.take(3).map((line) => line.text));
      expect(guest.state.outing!.waitingForReply, isFalse);

      // A valid, authenticated H1 may arrive after the deadline and while the
      // local completion is still waiting. It cannot replace the frozen suffix.
      worker.mail[guest.id]!.add({...lateReply, 'id': 'late-before-completion'});
      await guest.actions.sync();
      expect((await phoneStore(guest)).visit(visitId)!.prefix, hasLength(3));
      expect(worker.mail[guest.id], isEmpty);
      await host.actions.setReceiveGuests(false);
      final terminalPosts = (worker.mailPosts[host.id] ?? 0) + 2;
      if (legacyFirst) {
        // Only an uncommitted model call is retried after a process restart.
        guestRunner.beforeStep = null;
        guest.restart();
        await guest.actions.sync();
        await worker.untilMailPosts(host.id, terminalPosts);
        releaseCompletion.complete();
      } else {
        releaseCompletion.complete();
        await worker.untilMailPosts(host.id, terminalPosts);
      }
      final finishedAt = worker.now;
      await guestMemory.written.future.timeout(const Duration(seconds: 10));
      final terminalFrames = [for (final frame in worker.mail[host.id]!) Map<String, Object?>.of(frame)];
      expect(terminalFrames, hasLength(2));
      final recipient = await SocialIdentity.load(host.identity);
      final terminals = [
        for (final frame in terminalFrames)
          await openSocialMail(recipient, base64Url.decode(base64Url.normalize(frame['body']! as String))),
      ];
      expect(terminals.map((mail) => mail.kind), ['visit_end', 'postcard']);
      expect(terminals.map((mail) => mail.body['id']), everyElement(visitId));
      if (legacyFirst) {
        worker.mail[host.id]!
          ..clear()
          ..addAll(terminalFrames.reversed);
      }
      await host.actions.sync();
      await host.until((state) => state.postcards.isNotEmpty);
      await hostMemory.written.future.timeout(const Duration(seconds: 10));
      final sent = guest.state.postcards.single;
      final received = host.state.postcards.single;
      for (final postcard in [sent, received]) {
        expect(postcard.transcript.take(3).map((line) => line.text), _dialogueLines.take(3).map((line) => line.text));
        expect(postcard.transcript.last.text, '补完的第 3 句话。');
        expect(postcard.at, finishedAt);
        expect((postcard.guestGift, postcard.hostGift), ('桂花茶', '海边石子'));
      }
      expect(received.report, '我来过啦，谢谢窗边的座位。');
      expect(received.id, 'received.${guest.id}.$visitId');
      expect(hostRunner.calls, ['reply:1', 'reply:3']);
      expect(guestRunner.calls, ['reply:0', 'reply:2', 'complete:3', if (legacyFirst) 'complete:3', 'summary']);
      expect(
        guestRunner.completionPrefixes.map((prefix) => prefix.map((line) => line.text).toList()),
        everyElement(_dialogueLines.take(3).map((line) => line.text).toList()),
      );
      for (final memory in [guestMemory, hostMemory]) {
        expect(memory.events, hasLength(1));
        expect(memory.events.values.single.text, contains('"origin":"simulated"'));
      }

      worker.mail[guest.id]!.add({...lateReply, 'id': 'late-after-completion'});
      worker.mail[host.id]!.addAll([
        for (var i = 0; i < terminalFrames.length; i++) {...terminalFrames[i], 'id': 'terminal-replay-$i'},
      ]);
      await guest.actions.sync();
      host.restart();
      await host.actions.sync();
      expect(guest.state.postcards.single.transcript.last.text, '补完的第 3 句话。');
      expect(host.state.postcards, hasLength(1));
      expect(hostRunner.calls, ['reply:1', 'reply:3']);
      expect(hostMemory.events, hasLength(1));
      expect((await phoneStore(guest)).visit(visitId)!.realCount, 3);
      expect((await phoneStore(host)).visit(received.id)!.realCount, 3);
    });
  }

  test('asynchronous empty handed visit rejects contradictory gifts in authenticated terminal frames', () async {
    final (_, hostRunner, _, hostMemory) = await enableDialogues();
    await openDialogue(gift: VisitGift.none);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    final visitId = guest.state.outing!.visitId!;
    final key = 'received.${guest.id}.$visitId';
    final before = (await phoneStore(host)).visit(key)!;
    expect(before.guestGift, '');
    expect(before.prefix, hasLength(4));
    final body = <String, Object?>{
      'id': visitId,
      'at': worker.now.millisecondsSinceEpoch,
      'realCount': 4,
      'transcript': [
        for (final line in before.prefix) {'speaker': line.speaker.name, 'text': line.text},
      ],
      'guestGift': '一包未经约定的茶',
      'hostGift': before.hostGift,
      'reportForHostOwner': null,
    };
    await injectDialogueFrame('visit_end', body);
    await host.actions.sync();
    final afterEnd = (await phoneStore(host)).visit(key)!;
    expect(afterEnd.phase, SocialVisitPhase.active);
    expect(afterEnd.revision, before.revision);
    expect(host.state.postcards, isEmpty);
    expect(hostRunner.calls, ['reply:1', 'reply:3']);

    final legacy = {...body, 'reportForHostOwner': '今天来坐了一会儿。'}..remove('realCount');
    await injectDialogueFrame('postcard', legacy);
    await host.actions.sync();
    expect((await phoneStore(host)).visit(key)!.revision, before.revision);
    expect(host.state.postcards, isEmpty);
    expect(hostMemory.events, isEmpty);

    await syncReply(guest, host);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    expect(guest.state.postcards.single.guestGift, '');
    expect(host.state.postcards.single.guestGift, '');
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
  });

  test('asynchronous fallback ending cancels a host reply that is still waiting', () async {
    final (guestRunner, hostRunner, _, _) = await enableDialogues();
    final releaseReply = Completer<void>();
    addTearDown(() {
      if (!releaseReply.isCompleted) releaseReply.complete();
    });
    hostRunner.beforeStep = (step) async {
      if (step == 'reply:3') {
        final cancel = hostRunner.cancellations[step]!.last;
        await Future.any([cancel.future, releaseReply.future]);
        if (cancel.isCompleted) throw const VisitCancelled();
      }
    };
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await host.actions.sync();
    await hostRunner.untilStep('reply:3');
    final visitId = guest.state.outing!.visitId!;
    final key = 'received.${guest.id}.$visitId';
    final pending = (await phoneStore(host)).visit(key)!;
    expect(pending.prefix, hasLength(3));
    final cancel = hostRunner.cancellations['reply:3']!.single;
    final replies = worker.mailPosts[guest.id];
    worker.advance(const Duration(hours: 24));
    final endings = (worker.mailPosts[host.id] ?? 0) + 2;
    await guest.actions.sync();
    await worker.untilMailPosts(host.id, endings);
    expect(cancel.isCompleted, isFalse);
    await host.actions.sync();
    await cancel.future.timeout(const Duration(seconds: 10));
    await host.until((state) => state.postcards.isNotEmpty);
    expect(worker.mailPosts[guest.id], replies);
    expect(host.state.postcards.single.transcript.last.text, '补完的第 3 句话。');
    expect((await phoneStore(host)).visit(key)!.phase, SocialVisitPhase.done);
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'complete:3', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
  });

  test('asynchronous deadline persists fallback and cancels an unfinished guest reply', () async {
    final (guestRunner, hostRunner, _, _) = await enableDialogues();
    final releaseReply = Completer<void>();
    final releaseCompletion = Completer<void>();
    addTearDown(() {
      if (!releaseReply.isCompleted) releaseReply.complete();
      if (!releaseCompletion.isCompleted) releaseCompletion.complete();
    });
    guestRunner.beforeStep = (step) async {
      if (step == 'reply:2') {
        final cancel = guestRunner.cancellations[step]!.last;
        await Future.any([cancel.future, releaseReply.future]);
        if (cancel.isCompleted) throw const VisitCancelled();
      }
      if (step == 'complete:2') await releaseCompletion.future;
    };
    await openDialogue();
    await syncReply(host, guest);
    await guest.actions.sync();
    await guestRunner.untilStep('reply:2');
    final visitId = guest.state.outing!.visitId!;
    final cancel = guestRunner.cancellations['reply:2']!.single;
    final before = (await phoneStore(guest)).visit(visitId)!;
    expect(before.phase, SocialVisitPhase.active);
    expect(before.prefix, hasLength(2));
    worker.advance(const Duration(hours: 24));
    await guest.actions.sync();
    await cancel.future.timeout(const Duration(seconds: 10));
    await guestRunner.untilStep('complete:2');
    final reopened = SocialStore.open(guest.directory.path);
    try {
      final frozen = reopened.visit(visitId)!;
      expect(frozen.phase, SocialVisitPhase.fallback);
      expect(frozen.realCount, 2);
      expect(frozen.prefix.map((line) => line.text), _dialogueLines.take(2).map((line) => line.text));
    } finally {
      reopened.close();
    }
    expect(guest.state.outing!.waitingForReply, isFalse);
    final endings = (worker.mailPosts[host.id] ?? 0) + 2;
    releaseCompletion.complete();
    await worker.untilMailPosts(host.id, endings);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    for (final postcard in [guest.state.postcards.single, host.state.postcards.single]) {
      expect(postcard.transcript.take(2).map((line) => line.text), _dialogueLines.take(2).map((line) => line.text));
      expect(postcard.transcript.skip(2).map((line) => line.text), ['补完的第 2 句话。', '补完的第 3 句话。']);
    }
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'complete:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'summary']);
  });

  test('asynchronous large peer reply cannot close a transcript whose terminal exceeds the mail budget', () async {
    final (guestRunner, hostRunner, _, _) = await enableDialogues();
    final whales = List.filled(120, '🐋').join();
    final families = List.filled(120, '👨‍👩‍👧‍👦').join();
    final largeGift = List.filled(40, '👨‍👩‍👧‍👦').join();
    guestRunner.replyLines[0] = VisitLine(VisitSpeaker.guest, whales);
    guestRunner.replyLines[2] = VisitLine(VisitSpeaker.guest, whales);
    hostRunner.replyLines[1] = VisitLine(VisitSpeaker.host, families);
    hostRunner.hostGiftName = largeGift;
    int storedFrameBytes(_Phone recipient) =>
        base64Url.decode(base64Url.normalize(worker.mail[recipient.id]!.single['body']! as String)).length;
    await openDialogue();
    final openingBytes = storedFrameBytes(host);
    await syncReply(host, guest);
    final firstReplyBytes = storedFrameBytes(guest);
    await syncReply(guest, host);
    final secondReplyBytes = storedFrameBytes(host);
    final visitId = guest.state.outing!.visitId!;
    final before = (await phoneStore(guest)).visit(visitId)!;
    expect(before.prefix.map((line) => line.text), [whales, families, whales]);
    expect(before.hostGift, largeGift);

    // This envelope is independently valid. A peer running an older client
    // need not implement the local complete-transcript admission check.
    final lastReply = await injectDialogueFrame(
      'visit_reply',
      {'id': visitId, 'turn': 3, 'text': families, 'giftName': null},
      sender: host,
      receiver: guest,
    );
    expect([openingBytes, firstReplyBytes, secondReplyBytes, lastReply.length], everyElement(lessThan(8192)));
    final oversizedTerminal = <String, Object?>{
      'id': visitId,
      'at': worker.now.millisecondsSinceEpoch,
      'realCount': 4,
      'guestGift': before.guestGift,
      'hostGift': largeGift,
      'reportForHostOwner': null,
      'transcript': [
        for (final line in [...before.prefix, VisitLine(VisitSpeaker.host, families)])
          {'speaker': line.speaker.name, 'text': line.text},
      ],
    };
    expect(
      socialMailByteLength(
        from: (await phoneStore(guest)).ownWire!,
        kind: 'visit_end',
        at: worker.now.millisecondsSinceEpoch,
        body: oversizedTerminal,
      ),
      greaterThan(8192),
    );
    await guest.actions.sync();
    final stillWaiting = (await phoneStore(guest)).visit(visitId)!;
    expect(stillWaiting.phase, SocialVisitPhase.active);
    expect(stillWaiting.prefix.map((line) => line.text), [whales, families, whales]);
    expect(guest.state.postcards, isEmpty);
    expect(guestRunner.calls, ['reply:0', 'reply:2']);

    worker.advance(const Duration(hours: 24));
    final endings = (worker.mailPosts[host.id] ?? 0) + 2;
    await guest.actions.sync();
    await worker.untilMailPosts(host.id, endings);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    for (final postcard in [guest.state.postcards.single, host.state.postcards.single]) {
      expect(postcard.transcript.take(3).map((line) => line.text), [whales, families, whales]);
      expect(postcard.transcript.last.text, '补完的第 3 句话。');
      expect(postcard.hostGift, largeGift);
    }
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'complete:3', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'summary']);
  });

  for (final hidden in [false, true]) {
    final setting = hidden ? 'hiding' : 'closing reception';
    test('asynchronous host $setting invalidates a waiting reply and resumes after restart', () async {
      final (_, hostRunner, _, _) = await enableDialogues();
      Future<void> pause(bool on) => hidden ? host.actions.setHidden(on) : host.actions.setReceiveGuests(!on);
      final releaseReply = Completer<void>();
      addTearDown(() {
        if (!releaseReply.isCompleted) releaseReply.complete();
      });
      var holdFirst = true;
      hostRunner.beforeStep = (step) async {
        if (step == 'reply:1' && holdFirst) {
          holdFirst = false;
          await releaseReply.future;
        }
      };
      await openDialogue();
      final visitId = guest.state.outing!.visitId!;
      final key = 'received.${guest.id}.$visitId';
      final delivered = worker.mailPosts[guest.id];
      await host.actions.sync();
      await hostRunner.untilStep('reply:1');
      final before = (await phoneStore(host)).visit(key)!;
      await pause(true);
      final paused = (await phoneStore(host)).visit(key)!;
      expect(paused.revision, before.revision + 1);
      expect(paused.prefix, hasLength(1));
      releaseReply.complete();
      await host.actions.sync();
      host.restart();
      await host.actions.sync();
      expect((await phoneStore(host)).visit(key)!.prefix, hasLength(1));
      expect(worker.mailPosts[guest.id], delivered);
      expect(hostRunner.calls, ['reply:1']);
      expect(hidden ? host.state.hidden : !host.state.receiveGuests, isTrue);

      final resumed = (worker.mailPosts[guest.id] ?? 0) + 1;
      await pause(false);
      await worker.untilMailPosts(guest.id, resumed);
      await syncReply(guest, host);
      await syncReply(host, guest);
      await syncReply(guest, host);
      await host.actions.sync();
      await host.until((state) => state.postcards.isNotEmpty);
      expect(hostRunner.calls, ['reply:1', 'reply:1', 'reply:3', 'summary']);
      expect(host.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
    });

    test('asynchronous host $setting preserves a committed unsent reply verbatim', () async {
      final (_, hostRunner, _, _) = await enableDialogues();
      Future<void> pause(bool on) => hidden ? host.actions.setHidden(on) : host.actions.setReceiveGuests(!on);
      final guestId = guest.id;
      final attempted = Completer<void>();
      worker.rejectedMailStatus[guestId] = 503;
      worker.beforeRequest = (request) async {
        if (request.method == 'POST' && request.url.path == '/api/fish/v1/$guestId/mail' && !attempted.isCompleted) {
          attempted.complete();
        }
      };
      await openDialogue();
      final visitId = guest.state.outing!.visitId!;
      final key = 'received.${guest.id}.$visitId';
      await host.actions.sync();
      await attempted.future.timeout(const Duration(seconds: 10));
      final pending = (await phoneStore(host)).pendingMail().single;
      expect((await phoneStore(host)).visit(key)!.prefix, hasLength(2));
      final delivered = worker.mailPosts[guest.id];
      await pause(true);
      worker.rejectedMailStatus.remove(guestId);
      worker.beforeRequest = null;
      await host.actions.sync();
      host.restart();
      await host.actions.sync();
      expect((await phoneStore(host)).pendingMail(), isEmpty);
      expect(worker.mailPosts[guest.id], delivered);
      expect(hostRunner.calls, ['reply:1']);

      final resumed = (worker.mailPosts[guest.id] ?? 0) + 1;
      await pause(false);
      await host.actions.sync();
      await worker.untilMailPosts(guest.id, resumed);
      expect(worker.mail[guest.id]!.single['body'], encodeSocialBase64(pending.frame));
      expect(hostRunner.calls, ['reply:1']);
      await syncReply(guest, host);
      await syncReply(host, guest);
      await syncReply(guest, host);
      await host.actions.sync();
      await host.until((state) => state.postcards.isNotEmpty);
      expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
      expect(host.state.postcards.single.transcript.map((line) => line.text), _dialogueLines.map((line) => line.text));
    });
  }

  test('asynchronous memory acknowledgement loss reuses the committed event after restart', () async {
    final (guestRunner, hostRunner, guestMemory, hostMemory) = await enableDialogues();
    final releaseAcknowledgement = Completer<void>();
    final retriedMemory = Completer<void>();
    addTearDown(() {
      if (!releaseAcknowledgement.isCompleted) releaseAcknowledgement.complete();
    });
    guestMemory.afterRemember = () async {
      if (guestMemory.rememberCalls == 1) {
        await releaseAcknowledgement.future;
        throw StateError('The event was written before the acknowledgement was lost.');
      }
      if (!retriedMemory.isCompleted) retriedMemory.complete();
    };
    await openDialogue();
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    final visitId = guest.state.postcards.single.id;
    final firstEvent = guestMemory.events.entries.single;
    final beforeRestart = (await phoneStore(guest)).visit(visitId)!;
    expect(beforeRestart.phase, SocialVisitPhase.done);
    expect(beforeRestart.memoryPending, isTrue);
    expect(beforeRestart.memoryText, firstEvent.value.text);
    await host.actions.sync();
    await hostMemory.written.future.timeout(const Duration(seconds: 10));

    worker.advance(const Duration(hours: 1));
    guest.restart();
    await guest.actions.sync();
    await retriedMemory.future.timeout(const Duration(seconds: 10));
    releaseAcknowledgement.complete();
    await guest.actions.sync();
    final remembered = (await phoneStore(guest)).visit(visitId)!;
    expect(remembered.memoryPending, isFalse);
    expect(remembered.memoryText, isNull);
    expect(guestMemory.rememberCalls, 2);
    expect(guestMemory.events, hasLength(1));
    expect(guestMemory.events.keys.single, firstEvent.key);
    expect(guestMemory.events.values.single, firstEvent.value);
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(guest.state.postcards.single.at, firstEvent.value.at);
    expect(host.state.postcards, hasLength(1));
  });

  test('asynchronous withdrawal of shared memories discards the in flight reply', () async {
    final (guestRunner, hostRunner, guestMemory, _) = await enableDialogues();
    guestMemory.recentText = '在院子看雨，联系地址 owner@example.com。';
    await guest.actions.setShareVisitMemories(true);
    final releaseReply = Completer<void>();
    addTearDown(() {
      if (!releaseReply.isCompleted) releaseReply.complete();
    });
    var holdFirst = true;
    guestRunner.beforeStep = (step) async {
      if (step == 'reply:0' && holdFirst) {
        holdFirst = false;
        await releaseReply.future;
      }
    };
    final posts = (worker.mailPosts[host.id] ?? 0) + 1;
    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    await guestRunner.untilStep('reply:0');
    expect(guestRunner.contexts.single, contains('在院子看雨'));
    expect(guestRunner.contexts.single, isNot(contains('owner@example.com')));
    final visitId = guest.state.outing!.visitId!;
    await guest.actions.setShareVisitMemories(false);
    releaseReply.complete();
    // Closing sharing itself resumes the visit without an extra sync.
    await worker.untilMailPosts(host.id, posts);
    expect(guestRunner.calls, ['reply:0', 'reply:0']);
    expect(guestRunner.contexts.last, isNull);
    expect((await phoneStore(guest)).visit(visitId)!.prefix, hasLength(1));
    expect(guestMemory.recentReads, 1);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await syncReply(host, guest);
    await syncReply(guest, host);
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    await guestMemory.written.future.timeout(const Duration(seconds: 10));
    expect(guestRunner.calls, ['reply:0', 'reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(guestMemory.events, hasLength(1));
    expect(guestMemory.events.values.single.text, isNot(contains('owner@example.com')));
    expect(guestMemory.events.values.single.text, isNot(contains('在院子看雨')));
  });

  for (final sharesRecent in [true, false]) {
    test(
      sharesRecent
          ? 'disabling shared memories cancels the pending model before its format correction'
          : 'disabling empty shared memories preserves the pending model and its correction',
      () async {
        const watchdog = Duration(seconds: 10);
        const recent = '窗台上的薄荷今天长了新叶。';
        final (_, _, guestMemory, _) = await enableDialogues();
        guestMemory.recentText = sharesRecent ? recent : '';
        final entered = Completer<void>();
        final release = Completer<void>();
        final inputs = <String>[];
        final cancelSignals = <Future<void>>[];
        final cancelledCalls = <int>{};
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        guest.visitModel = DiplomaticRunner(
          ({required system, required input, required maxTokens, cancelled}) async {
            final call = inputs.length;
            inputs.add(input);
            expect(cancelled, isNotNull);
            final signal = cancelled!;
            cancelSignals.add(signal);
            unawaited(signal.then<void>((_) {
              cancelledCalls.add(call);
            }));
            if (call == 0) {
              entered.complete();
              // Keep the physical model call pending until the owner's change
              // and a new sync finish. Cancellation still has to drain it.
              await release.future;
              // A complete ordinary reply missing the opening gift name.
              return jsonEncode({'text': '门口的风很轻。'});
            }
            return jsonEncode({'text': '我带着桂花茶来坐一会。', 'giftName': '桂花茶'});
          },
          () => 'zh',
        );
        guest.restart();
        await guest.actions.sync();
        await guest.actions.setShareVisitMemories(true);
        final hostId = host.id;
        final posts = (worker.mailPosts[hostId] ?? 0) + 1;
        await guest.actions.sendVisit(hostId, gift: VisitGift.tea);
        await entered.future.timeout(watchdog);
        expect(inputs, hasLength(1));
        expect(inputs.single.contains(recent), sharesRecent);
        expect(inputs.single.contains('"recentContext"'), sharesRecent);
        final visitId = guest.state.outing!.visitId!;
        final store = await phoneStore(guest);
        expect(store.visit(visitId)!.prefix, isEmpty);

        await guest.actions.setShareVisitMemories(false);
        // Ask for recovery while the first call still owns the lane. Neither
        // scenario may launch an overlapping physical model call.
        await guest.actions.sync().timeout(watchdog);
        await Future<void>.value();
        final cancelledBeforeReply = cancelledCalls.contains(0);
        final callsBeforeReply = inputs.length;
        release.complete();
        await worker.untilMailPosts(hostId, posts).timeout(watchdog);

        expect(inputs.last, isNot(contains(recent)));
        expect(inputs.last, isNot(contains('"recentContext"')));
        expect(guestMemory.recentReads, 1);
        expect(store.visit(visitId)!.prefix, hasLength(1));
        expect(worker.mailPosts[hostId], posts);
        expect(
          (
            cancelledBeforeReply,
            callsBeforeReply,
            inputs.where((input) => input.contains(recent)).length,
            inputs.length,
          ),
          (sharesRecent, 1, sharesRecent ? 1 : 0, 2),
          reason: '(cancelled before held reply, calls before reply, shared-context calls, total model calls)',
        );
        expect(cancelledCalls, sharesRecent ? <int>{0} : <int>{});
        // The empty excerpt keeps the same live request and its normal
        // correction. A cancelled shared request recovers under a new signal.
        expect(cancelSignals.last, sharesRecent ? isNot(same(cancelSignals.first)) : same(cancelSignals.first));
      },
    );
  }


  Future<String> hostUnusableExchangeKey() async {
    final identity = await host.container.read(socialIdentityProvider.future);
    final wire = jsonDecode(utf8.decode(worker.cards[host.id]!)) as Map<String, dynamic>;
    wire.remove('signature');
    final publicKey = encodeSocialBase64(Uint8List(32));
    wire['publicKey'] = publicKey;
    wire['updatedAtMs'] = (wire['updatedAtMs'] as int) + 1;
    final payload = utf8.encode(canonicalSocialJson(wire));
    final signature = await identity.sign(payload);
    expect(await SocialIdentity.verify(payload, signature: signature, signingKey: identity.signingKey), isTrue);
    wire['signature'] = signature;
    worker.cards[host.id] = utf8.encode(canonicalSocialJson(wire));
    return publicKey;
  }

  test('a signed but unusable exchange key is rejected before staging a pair', () async {
    final invite = (await host.actions.createInvite())!;
    final original = worker.cards[host.id]!;
    final publicKey = await hostUnusableExchangeKey();
    final fields = invite.link.fragment.split('.')..[2] = publicKey;
    final link = invite.link.replace(fragment: fields.join('.'));
    await expectLater(guest.actions.acceptInvite(link.toString()), _failsWith(SocialFailure.neighborGone));
    final store = await guest.container.read(socialStoreProvider.future);
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors, isEmpty);
    expect(store.pendingMail(), isEmpty);
    expect(worker.mail[host.id], isEmpty);

    worker.cards[host.id] = original;
    await guest.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
  });

  test('a signed but unusable exchange key cannot replace a neighbor during a visit', () async {
    await pair();
    final store = await guest.container.read(socialStoreProvider.future);
    final original = canonicalSocialJson(store.neighborWire(host.id));
    await hostUnusableExchangeKey();
    Object? failure;
    try {
      await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    } catch (error) {
      failure = error;
    }
    expect(canonicalSocialJson(store.neighborWire(host.id)), original);
    expect(failure, isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.neighborGone));
    expect(guest.runner.calls, isEmpty);
    expect(guest.state.outing, isNull);
    expect(guest.state.neighbors.single.visitsToday, 0);

    await guest.actions.publishCard(guest.state.card!.copyWith(fishName: '小鱼的新名片'));
    final published = await guest.codec.verify(jsonDecode(utf8.decode(worker.cards[guest.id]!)));
    expect(published.card.fishName, '小鱼的新名片');
    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishName, '小鱼的新名片');
  });

  test('a visit verifies the unchanged hosted neighbor card once before departure', () async {
    await pair();
    final hostId = host.id;
    final guestId = guest.id;
    final hosted = canonicalSocialJson(jsonDecode(utf8.decode(worker.cards[hostId]!)));
    final verified = <String>[];
    final codec = _HeldCardCodec();
    guest.codec = codec;
    guest.container.invalidate(socialClientProvider);
    codec.onVerified = (card) {
      if (card.card.fishId == hostId) verified.add(card.canonical);
    };
    var gets = 0;
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == '/api/fish/v1/$hostId/card') gets++;
    };
    try {
      await guest.actions.sendVisit(hostId, gift: VisitGift.tea);
    } finally {
      codec.onVerified = null;
      worker.beforeRequest = null;
    }

    try {
      final delay = await guest.waitStarted.future.timeout(const Duration(seconds: 5));
      expect(delay, greaterThan(Duration.zero));
      expect(delay, lessThanOrEqualTo(const Duration(minutes: 1)));
      worker.advance(delay);
    } finally {
      guest.finishWait.complete();
    }
    await guest.until((state) => state.homecoming != null);
    await guest.actions.sync();
    await host.actions.sync();
    final sent = guest.state.postcards.single;
    final received = host.state.postcards.single;
    expect(sent.kind, PostcardKind.sent);
    expect(received.kind, PostcardKind.received);
    expect(received.id, 'received.$guestId.${sent.id}');
    expect(received.report, '客人带来了茶。');
    expect(host.state.unread, 1);
    expect(guest.state.neighbors.single.visitsToday, 1);
    expect(host.state.neighbors.single.visitsToday, 0);
    expect(guest.runner.calls.single.host, hostId);
    expect(gets, 1);
    expect(verified, everyElement(hosted));
    expect(verified.length, 1, reason: 'complete verifications of the same signed host card before departure');
  });

  Future<SignedSocialCard> hostedCard() => host.codec.verify(jsonDecode(utf8.decode(worker.cards[host.id]!)));

  Future<void> expectDepartureUsesStoredCard({
    required SignedSocialCard fetched,
    required SignedSocialCard stored,
  }) async {
    final hostId = host.id;
    final db = await guest.container.read(socialStoreProvider.future);
    expect(canonicalSocialJson(db.neighborWire(hostId)), stored.canonical);
    expect(fetched.card.fishName, isNot(stored.card.fishName));

    final verified = <String>[];
    final codec = _HeldCardCodec();
    guest.codec = codec;
    guest.container.invalidate(socialClientProvider);
    codec.onVerified = (card) {
      if (card.card.fishId == hostId) verified.add(card.canonical);
    };
    try {
      await guest.actions.sendVisit(hostId, gift: VisitGift.tea);
    } finally {
      codec.onVerified = null;
    }
    try {
      worker.advance(await guest.waitStarted.future.timeout(const Duration(seconds: 5)));
    } finally {
      guest.finishWait.complete();
    }
    await guest.until((state) => state.homecoming != null);
    await guest.actions.sync();
    expect(guest.runner.calls.single.host, hostId);
    expect(guest.runner.lastHost?.fishName, stored.card.fishName);
    final sent = guest.state.postcards.single;
    expect(sent.kind, PostcardKind.sent);
    expect(sent.host.fishName, stored.card.fishName);
    expect(verified, [fetched.canonical, stored.canonical]);
  }

  test('a visit verifies and uses the newer stored card after a stale hosted GET', () async {
    await pair();
    final first = await hostedCard();
    await host.actions.publishCard(host.state.card!.copyWith(fishName: '新主人名'));
    await guest.actions.sync();
    final newer = await hostedCard();
    expect(newer.updatedAtMs, greaterThan(first.updatedAtMs));
    worker.cachedCardGets[host.id] = utf8.encode(first.canonical);
    await expectDepartureUsesStoredCard(fetched: first, stored: newer);
  });

  test('a visit verifies and uses the stored card when a different signed GET has the same timestamp', () async {
    await pair();
    final stored = await hostedCard();
    final author = await host.container.read(socialIdentityProvider.future);
    final different = await host.codec.sign(
      stored.card.copyWith(fishName: '同刻另一名称'),
      author,
      updatedAtMs: stored.updatedAtMs,
    );
    await host.container.read(socialClientProvider).putCard(author, different);
    await expectDepartureUsesStoredCard(fetched: different, stored: stored);
  });

  test('keeping a postcard during inbox fetch preserves it when the next postcard arrives', () async {
    await pair();
    final store = await host.container.read(socialStoreProvider.future);
    for (var i = 0; i < SocialStore.recentPostcards; i++) {
      expect(
        store.receivePostcard(
          VisitPostcard(
            id: 'history-$i',
            kind: PostcardKind.received,
            guest: guest.state.card!,
            host: host.state.card!,
            at: worker.now.subtract(Duration(minutes: SocialStore.recentPostcards - i)),
            report: 'Earlier visit $i',
            guestGift: '茶',
            hostGift: '贝壳',
          ),
        ),
        isTrue,
      );
    }
    await host.actions.sync();
    expect(host.state.postcards.where((p) => !p.kept), hasLength(SocialStore.recentPostcards));
    final oldest = host.state.postcards.last;
    expect(oldest.report, 'Earlier visit 0');

    final inbox = '/api/fish/v1/${host.id}/mail';
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == inbox && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    final errors = <Object>[];
    final operations = <Future<void>>[];
    try {
      operations.add(host.actions.sync().catchError(errors.add));
      await entered.future.timeout(const Duration(seconds: 5));
      operations.add(host.actions.keepPostcard(oldest.id).catchError(errors.add));
      await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
      await guest.waitStarted.future.timeout(const Duration(seconds: 5));
      guest.finishWait.complete();
      await guest.until((s) => s.homecoming != null);
      await guest.actions.sync();
      expect(worker.mail[host.id], hasLength(1));
    } finally {
      worker.beforeRequest = null;
      release.complete();
      if (!guest.finishWait.isCompleted) guest.finishWait.complete();
      await Future.wait(operations);
    }
    expect(errors, isEmpty);

    void checkJournal() {
      final cards = host.state.postcards;
      expect(cards.first.report, '客人带来了茶。');
      expect(cards.where((p) => p.kept).map((p) => p.id), [oldest.id]);
      expect(cards.where((p) => !p.kept), hasLength(SocialStore.recentPostcards));
    }

    checkJournal();
    host.restart();
    await host.actions.sync();
    checkJournal();
  });

  test('rescanning one invite reads only its original queued ciphertext', () async {
    late _OutboxReads reads;
    final scanner = _Phone(
      worker,
      '海星',
      openStore: (dir) {
        reads = _OutboxReads(sqlite3.open('$dir/social.sqlite'));
        return SocialStore(reads);
      },
    );
    addTearDown(scanner.dispose);
    await scanner.publish();
    final other = (await guest.actions.createInvite())!;
    final target = (await host.actions.createInvite())!;
    worker.rejectedMailStatus[guest.id] = 429;
    worker.rejectedMailStatus[host.id] = 429;
    await expectLater(scanner.actions.acceptInvite(other.link.toString()), _failsWith(SocialFailure.rateLimited));
    await expectLater(scanner.actions.acceptInvite(target.link.toString()), _failsWith(SocialFailure.rateLimited));

    final store = await scanner.container.read(socialStoreProvider.future);
    final before = store.pendingMail();
    expect(before.map((row) => row.fishId), [guest.id, host.id]);
    final original = before.last;
    final first = before.first;
    final posted = <List<int>>[];
    worker.beforeRequest = (request) async {
      if (request.method == 'POST') {
        expect(request.url.path, '/api/fish/v1/${host.id}/mail');
        posted.add(request.bodyBytes.toList());
      }
    };
    worker.rejectedMailStatus.remove(host.id);
    worker.advance(const Duration(seconds: 1));
    reads.measure = true;
    try {
      final pending = await scanner.actions.acceptInvite(target.link.toString());
      expect(pending?.card.fishId, host.id);
    } finally {
      reads.measure = false;
    }
    expect(posted, hasLength(1));
    expect(posted.single, orderedEquals(original.frame));
    final remaining = store.pendingMail().single;
    expect(remaining.id, first.id);
    expect(remaining.frame, orderedEquals(first.frame));
    expect(
      [reads.frameRows, reads.frameBytes],
      [1, original.frame.length],
      reason: 'target ${original.frame.length} bytes, unrelated ${first.frame.length} bytes',
    );
  });

  test('creating or accepting an invitation requires a published local card', () async {
    final newcomer = _Phone(worker, '新邻居');
    addTearDown(newcomer.dispose);
    await newcomer.actions.sync();
    final invite = (await host.actions.createInvite())!;
    await expectLater(newcomer.actions.createInvite(), throwsStateError);
    await expectLater(newcomer.actions.acceptInvite(invite.link.toString()), throwsStateError);
    expect(newcomer.state.neighbors, isEmpty);
    expect(worker.mail[host.id], isEmpty);
  });

  for (final (description, roomName, publicName) in [
    ('a generated outfit for a long room name can be worn without editing it', '月' * 23 + '晚风', '月' * 23 + '晚'),
    ('a generated outfit keeps a multi-code-point character whole at the name limit', '月' * 22 + '👩‍🔬海', '月' * 22),
    (
      'a generated outfit masks a phone-like suffix exposed by shortening the room name',
      '月' * 17 + '1234567Z',
      '月' * 17 + '•••',
    ),
    (
      'a generated outfit preserves the visible room name when shortening splits a redaction mark',
      '月' * 14 + 'password=x',
      startsWith('月' * 14),
    ),
    (
      'a generated outfit keeps the contact masking already applied to the room name',
      'Fern reed@例子.test',
      'Fern •••',
    ),
  ]) {
    test(description, () async {
      const persona = '下雨时在窗台看水滴。';
      final drafter = ModelSocialCardDrafter(
        ({required system, required input, required maxTokens, cancelled}) async => jsonEncode({
          'ownerAlias': '屋主',
          'publicPersona': persona,
          'greetingLine': '来坐坐吧。',
          'tags': ['雨天'],
        }),
        () => 'zh',
      );
      final phone = _Phone(worker, '小鱼', cardDrafter: drafter);
      addTearDown(phone.dispose);
      final names = phone.container.read(companionNameProvider.notifier);
      await names.ready;
      await names.set(roomName);

      await phone.actions.sync();
      await phone.actions.draftCard();
      final draft = phone.state.draft!;
      expect(draft.publicPersona, persona);
      expect(worker.cards.containsKey(draft.fishId), isFalse);
      await phone.actions.publishCard(draft);

      final hosted = jsonDecode(utf8.decode(worker.cards[draft.fishId]!)) as Map;
      expect(hosted['fishName'], draft.fishName);
      expect(draft.fishName, publicName);
      expect(draft.fishName.runes.length, lessThanOrEqualTo(24));
      expect(phone.container.read(companionNameProvider), roomName);
      expect(phone.state.draft, isNull);
    });
  }

  test('draft errors preserve their source and only transport failures report offline', () async {
    for (final error in [const FormatException('draft format'), Exception('local projection'), StateError('draft')]) {
      guest.drafter.failure = error;
      await expectLater(guest.actions.draftCard(), throwsA(same(error)));
      expect(guest.state.drafting, isFalse);
    }
    for (final error in [const SocketException('offline'), TimeoutException('model connection')]) {
      guest.drafter.failure = error;
      await expectLater(guest.actions.draftCard(), _failsWith(SocialFailure.offline));
    }
    guest.drafter.failure = const SocialClientException(SocialFailure.rateLimited, 'rate_limited');
    await expectLater(guest.actions.draftCard(), _failsWith(SocialFailure.rateLimited));
    guest.drafter.failure = const SocialException(SocialFailure.noModel);
    await expectLater(guest.actions.draftCard(), _failsWith(SocialFailure.noModel));
  });

  test('a failed SQLite pace write surfaces the database error', () async {
    final db = sqlite3.open('${guest.directory.path}/social.sqlite');
    try {
      db.execute('''CREATE TRIGGER fail_pace BEFORE UPDATE OF pace ON settings
        BEGIN SELECT RAISE(ABORT, 'test pace write'); END''');
      await expectLater(
        guest.actions.setPace(const SocialPace(pace: VisitPace.weekly)),
        throwsA(isA<SqliteException>().having((e) => e.message, 'message', contains('test pace write'))),
      );
      expect(guest.state.pace.pace, VisitPace.manual);
    } finally {
      db.close();
    }
  });

  Future<void> checkLockedCompletion({required bool acknowledge}) async {
    const watchdog = Duration(seconds: 5);
    final uncaught = <(Object, StackTrace)>[];
    // Riverpod captures its listener error handler when the container is created.
    final guarded = Zone.current.fork(
      specification: ZoneSpecification(handleUncaughtError: (_, _, _, error, stack) => uncaught.add((error, stack))),
    );
    late _FinishStore store;
    final phone = guarded.run(
      () => _Phone(worker, '出门的小鱼', openStore: (path) => store = _FinishStore(sqlite3.open('$path/social.sqlite'))),
    );
    addTearDown(phone.dispose);
    await phone.publish();
    final invite = (await host.actions.createInvite())!;
    await phone.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await phone.actions.sync();
    await host.actions.sync();
    expect(phone.state.neighbors.single.card.fishId, host.id);

    final notices = <SocialFailure>[];
    if (acknowledge) {
      final listener = phone.container.listen(companionSocialProvider.select((s) => s.visitFailure), (_, failure) {
        if (failure == null) return;
        notices.add(failure);
        phone.actions.acknowledgeHomecoming();
      });
      addTearDown(listener.close);
    }

    final departed = Completer<void>();
    guarded.run(() {
      phone.actions.sendVisit(host.id, gift: VisitGift.tea).then(departed.complete, onError: departed.completeError);
    });
    await departed.future.timeout(watchdog);
    await phone.waitStarted.future.timeout(watchdog);
    expect(phone.runner.calls, hasLength(1));
    expect(phone.state.outing?.neighbor.card.fishId, host.id);

    final writer = sqlite3.open('${phone.directory.path}/social.sqlite');
    try {
      writer.execute('BEGIN IMMEDIATE');
      phone.finishWait.complete();
      expect(await store.failedWrite.future.timeout(watchdog), 5);
      // Keep the writer through the completion's error handlers and their microtasks.
      await Future<void>.delayed(Duration.zero);
      expect(writer.autocommit, isFalse);
      for (final table in ['receipts', 'postcards', 'outbox', 'visit_clock']) {
        expect(writer.select('SELECT COUNT(*) AS n FROM $table').single['n'], 0, reason: table);
      }
      expect(phone.state.outing, isNull);
      expect(phone.state.homecoming, isNull);
      if (acknowledge) expect(notices, [SocialFailure.visitFailed]);
      expect(phone.state.visitFailure, acknowledge ? isNull : SocialFailure.visitFailed);
    } finally {
      if (!phone.finishWait.isCompleted) phone.finishWait.complete();
      if (!writer.autocommit) writer.execute('ROLLBACK');
      writer.close();
    }
    await phone.actions.sync().timeout(watchdog);
    expect(phone.state.outing, isNull);
    expect(phone.state.homecoming, isNull);
    expect(phone.state.visitFailure, acknowledge ? isNull : SocialFailure.visitFailed);
    if (acknowledge) expect(notices, [SocialFailure.visitFailed]);
    expect(phone.state.neighbors.single.visitsToday, 0);
    expect(phone.state.postcards, isEmpty);
    expect(worker.mail[host.id], isEmpty);
    expect(uncaught, isEmpty);
  }

  test(
    'a locked visit completion reports one failure without an uncaught background error',
    () => checkLockedCompletion(acknowledge: false),
  );

  test(
    'a room listener can acknowledge one failed visit while the completion database is still locked',
    () => checkLockedCompletion(acknowledge: true),
  );

  test('a committed visit shows its homecoming while another connection holds the next write lock', () async {
    const watchdog = Duration(seconds: 5);
    late _FinishStore store;
    final phone = _Phone(
      worker,
      '出门的小鱼',
      openStore: (path) => store = _FinishStore(sqlite3.open('$path/social.sqlite')),
    );
    addTearDown(phone.dispose);
    await phone.publish();
    final invite = (await host.actions.createInvite())!;
    await phone.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await phone.actions.sync();
    await host.actions.sync();

    final actions = phone.actions;
    final hostId = host.id;
    await actions.sendVisit(hostId, gift: VisitGift.tea).timeout(watchdog);
    await phone.waitStarted.future.timeout(watchdog);
    expect(phone.state.outing?.neighbor.card.fishId, hostId);
    expect(phone.runner.calls, hasLength(1));
    final writer = sqlite3.open('${phone.directory.path}/social.sqlite');
    final committed = Completer<VisitPostcard>();
    late VisitPostcard postcard;
    late (String?, String?, SocialFailure?, bool, int) heldState;
    try {
      store.afterCommit = (card) {
        writer.execute('BEGIN IMMEDIATE');
        committed.complete(card);
      };
      phone.finishWait.complete();
      postcard = await committed.future.timeout(watchdog);
      // Leave the writer in place through the completion's queued continuations.
      await Future<void>.delayed(Duration.zero);
      expect(writer.autocommit, isFalse);
      final at = postcard.at.millisecondsSinceEpoch;
      final receipt = writer.select('SELECT id, peer, sent_at FROM receipts').single;
      expect((receipt['id'], receipt['peer'], receipt['sent_at']), (postcard.id, hostId, at));
      expect(writer.select('SELECT id FROM postcards').single['id'], postcard.id);
      expect(writer.select('SELECT fish FROM outbox').single['fish'], hostId);
      expect(writer.select('SELECT at FROM visit_clock').single['at'], at);
      expect(worker.mail[hostId], isEmpty);
      final shown = phone.state;
      heldState = (
        shown.outing?.neighbor.card.fishId,
        shown.homecoming?.id,
        shown.visitFailure,
        shown.postcards.any((card) => card.id == postcard.id),
        shown.neighbors.single.visitsToday,
      );
    } finally {
      store.afterCommit = null;
      if (!phone.finishWait.isCompleted) phone.finishWait.complete();
      if (!writer.autocommit) writer.execute('ROLLBACK');
      writer.close();
    }

    await actions.sync().timeout(watchdog);
    expect(phone.state.outing, isNull);
    expect(phone.state.homecoming?.id, postcard.id);
    expect(phone.state.postcards.single.id, postcard.id);
    expect(phone.state.neighbors.single.visitsToday, 1);
    expect(store.pendingMail(), isEmpty);
    expect(worker.mail[hostId], hasLength(1));
    await host.actions.sync().timeout(watchdog);
    expect(host.state.postcards.single.report, '客人带来了茶。');
    expect(heldState, (
      null,
      postcard.id,
      null,
      true,
      1,
    ), reason: '(outing destination, homecoming ID, visit failure, postcard present, visits today)');
  });

  test('a failed departure write can retry on the same controller', () async {
    final watching = guest.container.listen(companionSocialProvider, (_, _) {});
    try {
      await pair();
      final actions = guest.actions;
      expect(guest.state.pace.pace, VisitPace.manual);
      final writer = sqlite3.open('${guest.directory.path}/social.sqlite');
      var runnerBuilds = 0;
      guest.beforeRunnerBuild = () {
        guest.beforeRunnerBuild = null;
        runnerBuilds++;
        // The runner is first read after the earlier departure renders. Block
        // only the final render, after outing is set but before run can start.
        writer.execute('BEGIN IMMEDIATE');
      };
      try {
        await expectLater(
          actions.sendVisit(host.id, gift: VisitGift.tea),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'SQLITE_BUSY', 5)),
        );
        expect(runnerBuilds, 1);
        expect(writer.autocommit, isFalse);
        expect(guest.runner.calls, isEmpty);
      } finally {
        guest.beforeRunnerBuild = null;
        if (!writer.autocommit) writer.execute('ROLLBACK');
        writer.close();
      }

      await actions.sync();
      expect(guest.actions, same(actions));
      expect(guest.state.outing, isNull);
      expect(guest.runner.calls, isEmpty);
      await actions.sendVisit(host.id, gift: VisitGift.tea);
      expect(runnerBuilds, 1);
      expect(guest.runner.calls, hasLength(1));
      expect(guest.state.outing?.neighbor.card.fishId, host.id);
    } finally {
      watching.close();
    }
  });

  test('a homecoming acknowledgement retained from a disposed phone leaves the reopened phone alone', () async {
    await pair();
    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    worker.advance(await guest.waitStarted.future.timeout(const Duration(seconds: 5)));
    guest.finishWait.complete();
    await guest.until((s) => s.homecoming != null);
    await guest.actions.sync();
    final postcardId = guest.state.homecoming!.id;
    final acknowledge = guest.actions.acknowledgeHomecoming;

    guest.restart();
    await guest.actions.sync();
    final reopened = guest.state;
    expect(reopened.ready, isTrue);
    expect(reopened.homecoming, isNull);
    expect(reopened.postcards.single.id, postcardId);
    expect(acknowledge, returnsNormally);
    expect(guest.state, same(reopened));
  });

  test('a failed draft write clears busy state before retry', () async {
    final watching = guest.container.listen(companionSocialProvider, (_, _) {});
    try {
      final actions = guest.actions;
      await actions.sync();
      expect(guest.state.ready, isTrue);
      expect(guest.state.card, isNotNull);
      expect(guest.state.drafting, isFalse);
      final calls = guest.drafter.variants.length;
      final writer = sqlite3.open('${guest.directory.path}/social.sqlite');
      try {
        writer.execute('BEGIN IMMEDIATE');
        await expectLater(
          actions.draftCard(),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'SQLITE_BUSY', 5)),
        );
        expect(guest.drafter.variants, hasLength(calls));
      } finally {
        if (!writer.autocommit) writer.execute('ROLLBACK');
        writer.close();
      }

      await actions.sync();
      expect(guest.actions, same(actions));
      expect(guest.state.drafting, isFalse);
      expect(guest.drafter.variants, hasLength(calls));
      guest.drafter.nextPersona = '恢复后重新草拟';
      await actions.draftCard();
      expect(guest.drafter.variants, hasLength(calls + 1));
      expect(guest.state.draft?.publicPersona, '恢复后重新草拟');
      expect(guest.state.drafting, isFalse);
    } finally {
      watching.close();
    }
  });

  test('a failed draft save preserves its error and clears the published busy state', () async {
    late _DraftSaveStore store;
    final phone = _Phone(
      worker,
      '海边邻居',
      openStore: (directory) => store = _DraftSaveStore(sqlite3.open('$directory/social.sqlite')),
    );
    addTearDown(phone.dispose);
    final watching = phone.container.listen(companionSocialProvider, (_, _) {});
    addTearDown(watching.close);
    await phone.publish();
    final actions = phone.actions;
    final publishedPersona = phone.state.card!.publicPersona;
    const previousDraft = '上一次留下的草稿';
    phone.drafter.nextPersona = previousDraft;
    await actions.draftCard();
    expect(phone.state.draft?.publicPersona, previousDraft);

    final writes = <String>[];
    final entered = phone.drafter.started = Completer<void>();
    final release = phone.drafter.parked = Completer<void>();
    phone.drafter.nextPersona = '未能保存的草稿';
    final writer = sqlite3.open('${phone.directory.path}/social.sqlite');
    worker.beforeRequest = (request) async {
      if (request.method != 'GET') writes.add(request.method);
    };
    final attempt = actions.draftCard().then<Object?>((_) => null, onError: (Object error) => error);
    late (bool, bool) outcomeWhileLocked;
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      expect(phone.state.drafting, isTrue);
      writer.execute('BEGIN IMMEDIATE');
      release.complete();
      final failure = await attempt.timeout(const Duration(seconds: 5));
      expect(store.saveFailure, isA<SqliteException>().having((e) => e.resultCode, 'SQLITE_BUSY', 5));
      outcomeWhileLocked = (identical(failure, store.saveFailure), phone.state.drafting);
      final saved = store.snapshot(worker.now);
      for (final view in [saved, phone.state]) {
        expect(view.draft?.publicPersona, previousDraft);
        expect(view.card?.publicPersona, publishedPersona);
      }
      expect(writes, isEmpty);
    } finally {
      worker.beforeRequest = null;
      phone.drafter.started = null;
      phone.drafter.parked = null;
      if (!release.isCompleted) release.complete();
      if (!writer.autocommit) writer.execute('ROLLBACK');
      writer.close();
      await attempt.timeout(const Duration(seconds: 5));
    }

    await actions.sync();
    phone.drafter.nextPersona = '恢复后重新草拟';
    await actions.draftCard();
    expect(phone.state.draft?.publicPersona, '恢复后重新草拟');
    expect(phone.state.drafting, isFalse);
    expect(outcomeWhileLocked, (true, false), reason: '(original save error returned, drafting while locked)');
  });

  test('switching to manual during inbox fetch prevents a new automatic outing', () async {
    await pair();
    await guest.actions.setPace(const SocialPace(pace: VisitPace.daily));
    final store = await guest.container.read(socialStoreProvider.future);
    final inbox = '/api/fish/v1/${guest.id}/mail';
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == inbox && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    addTearDown(() async {
      guest.finishWait.complete();
      if (guest.state.outing != null) await guest.until((s) => s.outing == null);
    });

    final errors = <Object>[];
    final operations = [guest.actions.sync().catchError(errors.add)];
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      expect(guest.state.pace.pace, VisitPace.daily);
      expect(guest.state.outing, isNull);
      expect(guest.runner.calls, isEmpty);
      operations.add(guest.actions.setPace(const SocialPace(pace: VisitPace.manual)).catchError(errors.add));
      await host.actions.sync();
    } finally {
      worker.beforeRequest = null;
      release.complete();
      await Future.wait(operations);
    }

    expect(errors, isEmpty);
    expect(store.snapshot(worker.now).pace.pace, VisitPace.manual);
    expect(guest.state.pace.pace, VisitPace.manual);
    expect(guest.runner.calls, isEmpty);
    expect(guest.state.outing, isNull);
  });

  test('a tighter daily cap during a manual host lookup prevents another model run', () async {
    await pair();
    await guest.actions.setPace(const SocialPace(pace: VisitPace.manual, perNeighborDailyCap: null));
    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    await guest.waitStarted.future.timeout(const Duration(seconds: 5));
    guest.finishWait.complete();
    await guest.until((s) => s.homecoming != null);
    await guest.actions.sync();
    await host.actions.sync();
    final first = guest.state.postcards.single.id;
    final received = host.state.postcards.single.id;
    expect(guest.runner.calls, hasLength(1));
    expect(guest.state.neighbors.single.visitsToday, 1);
    guest.actions.acknowledgeHomecoming();
    guest.waitStarted = Completer();
    guest.finishWait = Completer();

    final store = await guest.container.read(socialStoreProvider.future);
    final entered = Completer<void>();
    final release = Completer<void>();
    final card = '/api/fish/v1/${host.id}/card';
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == card && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };

    SocialFailure? rejected;
    final departure = guest.actions.sendVisit(host.id, gift: VisitGift.shell).catchError((Object error) {
      if (error is! SocialException || error.failure != SocialFailure.dailyCapReached) throw error;
      rejected = error.failure;
    });
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      expect(guest.state.outing, isNull);
      expect(guest.runner.calls, hasLength(1));
      expect(store.pace.perNeighborDailyCap, isNull);
      await guest.actions
          .setPace(const SocialPace(pace: VisitPace.manual, perNeighborDailyCap: 1))
          .timeout(const Duration(seconds: 5));
      expect(guest.state.pace.perNeighborDailyCap, 1);
      expect(store.pace.perNeighborDailyCap, 1);
    } finally {
      worker.beforeRequest = null;
      release.complete();
      guest.finishWait.complete();
      await departure.timeout(const Duration(seconds: 5));
      if (guest.state.outing != null) await guest.until((s) => s.outing == null);
    }

    await guest.actions.sync();
    await host.actions.sync();
    final saved = store.snapshot(worker.now);
    expect(saved.neighbors.single.visitsToday, 1);
    expect(saved.postcards.single.id, first);
    expect(host.state.postcards.single.id, received);
    expect(guest.runner.calls, hasLength(1), reason: 'The first visit already used the new daily cap.');
    expect(rejected, SocialFailure.dailyCapReached);
  });

  test('switching to manual while an automatic outing looks up its host keeps her home', () async {
    await pair();
    await guest.actions.setPace(const SocialPace(pace: VisitPace.daily));
    final card = '/api/fish/v1/${host.id}/card';
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == card && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    addTearDown(() async {
      if (!guest.finishWait.isCompleted) guest.finishWait.complete();
      if (guest.state.outing != null) await guest.until((s) => s.outing == null);
    });

    final errors = <Object>[];
    final operations = [guest.actions.sync().catchError(errors.add)];
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      operations.add(guest.actions.setPace(const SocialPace(pace: VisitPace.manual)).catchError(errors.add));
      await operations.last;
    } finally {
      worker.beforeRequest = null;
      release.complete();
      await Future.wait(operations);
    }

    expect(errors, isEmpty);
    expect(guest.state.pace.pace, VisitPace.manual);
    expect(guest.runner.calls, isEmpty);
    expect(guest.state.outing, isNull);
  });

  for (final nextPace in [VisitPace.manual, VisitPace.weekly]) {
    test('switching to ${nextPace.name} during the first lookup prevents trying another neighbor', () async {
      await pair();
      await host.actions.setHidden(true);
      worker.advance(const Duration(minutes: 1));
      final other = _Phone(worker, '小螺');
      addTearDown(other.dispose);
      await other.publish();
      final invite = (await other.actions.createInvite())!;
      await guest.actions.acceptInvite(invite.link.toString());
      await other.actions.sync();
      await guest.actions.sync();
      expect(guest.state.neighbors.map((p) => p.card.fishId), unorderedEquals([host.id, other.id]));
      expect(worker.cards.containsKey(host.id), isFalse);
      expect(worker.cards.containsKey(other.id), isTrue);
      addTearDown(() async {
        if (!guest.finishWait.isCompleted) guest.finishWait.complete();
        if (guest.state.outing != null) await guest.until((s) => s.outing == null);
      });
      if (nextPace == VisitPace.weekly) {
        await guest.actions.sendVisit(other.id, gift: VisitGift.tea);
        await guest.waitStarted.future.timeout(const Duration(seconds: 5));
        guest.finishWait.complete();
        await guest.until((s) => s.homecoming?.host.fishId == other.id);
        guest.waitStarted = Completer();
        guest.finishWait = Completer();
        worker.advance(const Duration(days: 1));
      }
      final previousHosts = [if (nextPace == VisitPace.weekly) other.id];
      await guest.actions.setPace(const SocialPace(pace: VisitPace.daily));

      final store = await guest.container.read(socialStoreProvider.future);
      final firstCard = '/api/fish/v1/${host.id}/card';
      final secondCard = '/api/fish/v1/${other.id}/card';
      final entered = Completer<void>();
      final release = Completer<void>();
      final lookups = <String>[];
      worker.beforeRequest = (request) async {
        final path = request.url.path;
        if (request.method != 'GET' || (path != firstCard && path != secondCard)) return;
        lookups.add(path);
        if (path == firstCard && !entered.isCompleted) {
          entered.complete();
          await release.future;
        }
      };

      final errors = <Object>[];
      final operations = [guest.actions.sync().catchError(errors.add)];
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        expect(lookups, [firstCard]);
        expect(guest.state.outing, isNull);
        expect(guest.runner.calls.map((call) => call.host), previousHosts);
        operations.add(guest.actions.setPace(SocialPace(pace: nextPace)).catchError(errors.add));
        await other.actions.sync();
        expect(guest.state.pace.pace, nextPace);
        expect(store.snapshot(worker.now).pace.pace, nextPace);
      } finally {
        release.complete();
        try {
          await Future.wait(operations);
        } finally {
          worker.beforeRequest = null;
        }
      }

      expect(errors, isEmpty);
      expect(guest.state.pace.pace, nextPace);
      expect(lookups, [firstCard], reason: 'New outings: ${guest.runner.calls.skip(previousHosts.length).toList()}');
      expect(guest.runner.calls.map((call) => call.host), previousHosts);
      expect(guest.state.outing, isNull);
    });
  }

  test('pace persists typed settings without a second range check inside the controller', () async {
    await guest.actions.setPace(const SocialPace(customDays: 0, perNeighborDailyCap: 0));
    guest.restart();
    await guest.actions.sync();
    expect(guest.state.pace.customDays, 0);
    expect(guest.state.pace.perNeighborDailyCap, 0);
  });

  test('hiding stays after an in-flight card update when the room is rebuilt', () async {
    const watchdog = Duration(seconds: 5);
    final slim = guest.container.read(slimModeProvider.notifier);
    await slim.ready;
    final actions = guest.actions;
    final room = guest.container.listen(companionSocialProvider, (_, _) {});
    addTearDown(room.close);
    await actions.sync();
    final id = guest.id;
    final store = await phoneStore(guest);
    final entered = Completer<void>();
    final release = Completer<void>();
    final methods = <String>[];
    worker.beforeRequest = (request) async {
      if (request.url.path != '/api/fish/v1/$id/card' || !['PUT', 'DELETE'].contains(request.method)) return;
      methods.add(request.method);
      if (request.method == 'PUT' && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    final errors = <Object>[];
    final operations = <Future<void>>[
      actions.publishCard(guest.state.card!.copyWith(greetingLine: '门前的花开了')).catchError(errors.add),
    ];
    try {
      await entered.future.timeout(watchdog);
      operations.add(actions.setHidden(true).catchError(errors.add));
      await guest.until((state) => state.hidden).timeout(watchdog);
      expect(store.hidden, isTrue);

      await slim.show(SlimFeature.companion, false);
      await guest.container.pump();
      await actions.sync().timeout(watchdog);
      await slim.show(SlimFeature.companion, true);
      operations.add(guest.actions.sync().catchError(errors.add));
      await guest.until((state) => state.ready && state.hidden).timeout(watchdog);
      await guest.container.pump();
      // The rebuilt room can finish its local reads, but its withdrawal must
      // still wait for the old request already handed to the HTTP client.
      await Future<void>.delayed(Duration.zero);
      expect(methods, ['PUT']);
      expect(store.pendingHosting, isNotNull);
    } finally {
      release.complete();
      try {
        await Future.wait(operations).timeout(watchdog);
      } catch (error) {
        errors.add(error);
      } finally {
        worker.beforeRequest = null;
      }
    }
    expect(errors, isEmpty);
    expect(guest.state.hidden, isTrue);
    expect(guest.state.hostingPending, isFalse);
    expect(store.pendingHosting, isNull);
    expect(methods, ['PUT', 'DELETE']);
    expect(worker.cards.containsKey(id), isFalse);
  });

  test('queued hosting uses the persisted hidden choice after a failed refresh', () async {
    late _HostingStore store;
    final phone = _Phone(
      worker,
      '海边邻居',
      openStore: (directory) => store = _HostingStore(sqlite3.open('$directory/social.sqlite')),
    );
    addTearDown(phone.dispose);
    final watching = phone.container.listen(companionSocialProvider, (_, _) {});
    await phone.publish();
    final actions = phone.actions;
    await actions.sync();
    final id = phone.id;
    final writer = sqlite3.open('${phone.directory.path}/social.sqlite');
    final entered = Completer<void>();
    final release = Completer<void>();
    final methods = <String>[];
    worker.beforeRequest = (request) async {
      if (request.url.path != '/api/fish/v1/$id/card' || !['PUT', 'DELETE'].contains(request.method)) return;
      methods.add(request.method);
      if (methods.length == 1) {
        entered.complete();
        await release.future;
      } else if (methods.length == 2) {
        writer.execute('ROLLBACK');
      }
    };
    final first = actions.setHidden(true).then<Object?>((_) => null, onError: (Object error) => error);
    Future<Object?>? second;
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      expect(methods, ['DELETE']);
      final firstRevision = store.pendingHosting;
      second = actions.setHidden(false).then<Object?>((_) => null, onError: (Object error) => error);
      await phone.until((state) => !state.hidden);
      store.afterSetHidden = () {
        store.afterSetHidden = null;
        // Keep the committed choice, but prevent the following UI refresh
        // and the in-flight request's local confirmation from writing.
        writer.execute('BEGIN IMMEDIATE');
      };
      await expectLater(
        actions.setHidden(true),
        throwsA(isA<SqliteException>().having((error) => error.resultCode, 'SQLITE_BUSY', 5)),
      );
      expect(writer.autocommit, isFalse);
      expect(store.snapshot(worker.now).hidden, isTrue);
      expect(store.pendingHosting, greaterThan(firstRevision!));
      expect(phone.state.hidden, isFalse);
      release.complete();

      expect(await first, isA<SqliteException>().having((error) => error.resultCode, 'SQLITE_BUSY', 5));
      expect(await second, isNull);
      expect(store.failedHostingVersions, [firstRevision]);
      expect(phone.actions, same(actions));
      expect(store.snapshot(worker.now).hidden, isTrue);
      expect(store.pendingHosting, isNull);
      expect(phone.state.hidden, isTrue);
      expect(phone.state.hostingPending, isFalse);
      expect(worker.cards.containsKey(id), isFalse, reason: 'Card requests were $methods.');
      expect(methods, ['DELETE', 'DELETE']);
    } finally {
      store.afterSetHidden = null;
      worker.beforeRequest = null;
      if (!release.isCompleted) release.complete();
      if (!writer.autocommit) writer.execute('ROLLBACK');
      await first;
      if (second != null) await second;
      watching.close();
      writer.close();
    }
  });

  test('a superseded draft finishes quietly and leaves the later draft in place', () async {
    final entered = guest.drafter.started = Completer<void>();
    final release = guest.drafter.parked = Completer<void>();
    guest.drafter.nextPersona = '旧稿';
    final first = guest.actions.draftCard();
    await entered.future.timeout(const Duration(seconds: 5));
    try {
      guest.drafter.started = null;
      guest.drafter.parked = null;
      guest.drafter.nextPersona = '新稿';
      await guest.actions.draftCard();
    } finally {
      release.complete();
    }
    await first;
    expect(guest.state.draft?.publicPersona, '新稿');
    expect(guest.state.drafting, isFalse);
  });

  for (final creating in [true, false]) {
    test('a roster change quietly cancels a pending ${creating ? 'create' : 'accept'} invitation', () async {
      final invite = (await host.actions.createInvite())!;
      final hostId = host.id;
      final guestId = guest.id;
      if (creating) {
        // Keep the host operation in flight until the companion changes.
        final store = await guest.container.read(socialStoreProvider.future);
        store.savePublished(guest.state.card!, store.ownWire!);
      }
      final entered = Completer<void>();
      final release = Completer<void>();
      worker.beforeRequest = (request) async {
        final target = creating ? guestId : hostId;
        final method = creating ? 'PUT' : 'GET';
        if (request.method == method && request.url.path == '/api/fish/v1/$target/card' && !entered.isCompleted) {
          entered.complete();
          await release.future;
        }
      };
      final result = creating ? guest.actions.createInvite() : guest.actions.acceptInvite(invite.link.toString());
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('companion_identity_owner', 'new owner');
        guest.container.read(socialRosterChangeProvider.notifier).changed();
      } finally {
        release.complete();
      }
      expect(await result, isNull);
      await guest.actions.sync();
      expect(guest.state.neighbors, isEmpty);
      expect(worker.mail[hostId], isEmpty);
    });
  }

  for (final (outcome, interrupted, reconcileBeforeRelease, afterPeerVerification) in [
    ('can finish for the same companion', false, true, false),
    ('cannot outlive a failed handoff', true, true, false),
    ('checks an unreconciled handoff before committing', true, false, false),
    ('rechecks a failed handoff after peer verification', true, false, true),
  ]) {
    testWidgets('a paused card publication $outcome', (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
      SharedPreferencesStorePlatform.instance = disk;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });
      late WidgetRef room;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: guest.container,
          child: Consumer(
            builder: (context, ref, _) {
              room = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        await guest.publish();
        if (afterPeerVerification) {
          await host.publish();
          await pair();
        }
        final guestId = guest.id;
        final actions = guest.actions;
        final store = await guest.container.read(socialStoreProvider.future);
        final generation = store.rosterGeneration;
        final epoch = room.read(socialRosterChangeProvider);
        const nextName = '正在确认的新名片';
        final proposed = guest.state.card!.copyWith(fishName: nextName);
        final codec = _HeldSigningCodec();
        final peerCodec = _HeldCardCodec()..from = host.id;
        guest.codec = afterPeerVerification ? peerCodec : codec;
        final entered = afterPeerVerification ? peerCodec.entered : codec.entered;
        final release = afterPeerVerification ? peerCodec.release : codec.release;
        guest.container.invalidate(socialClientProvider);
        final puts = <String>[];
        worker.beforeRequest = (request) async {
          if (request.method == 'PUT' && request.url.path == '/api/fish/v1/$guestId/card') {
            puts.add(request.body);
          }
        };
        final attempt = actions.publishCard(proposed).then<Object?>((_) => null, onError: (Object error) => error);
        const watchdog = Duration(seconds: 5);
        try {
          await entered.future.timeout(watchdog);
          expect(puts, isEmpty);
          if (interrupted) {
            disk.rejectNameRemoval = true;
            expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
            expect(disk.rejectNameRemoval, isFalse);
            expect(await currentSocialRosterOwner(), isNull);
            expect(room.read(socialRosterChangeProvider), epoch);
          }
          // This is a real concurrent local action: it reconciles any durable
          // handoff even when no completed-handoff notification was emitted.
          if (reconcileBeforeRelease) {
            await actions.setSharePulse(!guest.state.sharePulse).timeout(watchdog);
            expect(store.rosterGeneration, generation + (interrupted ? 1 : 0));
            if (interrupted) {
              expect(store.ownWire, isNull);
              expect(guest.state.card, isNull);
            }
          }
          release.complete();
          expect(await attempt.timeout(watchdog), isNull);
          if (interrupted) {
            expect(store.ownWire, isNull);
            expect(guest.state.card, isNull);
            expect(puts, isEmpty);
          }
          await actions.sync().timeout(watchdog);
          expect(store.rosterGeneration, generation + (interrupted ? 1 : 0));
          if (interrupted) {
            expect(store.ownWire, isNull);
            expect(guest.state.card, isNull);
            expect(puts, isEmpty);
            expect(worker.cards.containsKey(guestId), isFalse);
          } else {
            expect(store.ownWire!['fishName'], nextName);
            expect(guest.state.card!.fishName, nextName);
            expect(puts, hasLength(1));
            expect((jsonDecode(utf8.decode(worker.cards[guestId]!)) as Map)['fishName'], nextName);
          }
        } finally {
          worker.beforeRequest = null;
          if (!release.isCompleted) release.complete();
          await attempt.timeout(watchdog);
        }
      });
    });
  }

  for (final creating in [true, false]) {
    for (final scenario in ['sharing', 'unreconciled', 'reconciled']) {
      final outcome = switch (scenario) {
        'sharing' => 'survives a sharing change',
        'unreconciled' => 'stops after an unreconciled handoff',
        _ => 'stops after a reconciled handoff',
      };
      testWidgets('a paused ${creating ? 'create' : 'accept'} invitation $outcome', (tester) async {
        final previous = SharedPreferencesStorePlatform.instance;
        final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
        SharedPreferencesStorePlatform.instance = disk;
        SharedPreferences.resetStatic();
        addTearDown(() {
          SharedPreferences.resetStatic();
          SharedPreferencesStorePlatform.instance = previous;
        });
        late WidgetRef room;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: guest.container,
            child: Consumer(
              builder: (context, ref, _) {
                room = ref;
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        await tester.runAsync(() async {
          const watchdog = Duration(seconds: 5);
          await room.read(companionNameProvider.notifier).set('阿蓝');
          await guest.publish();
          await host.publish();
          expect(await currentSocialRosterOwner(), isNotNull);
          final guestId = guest.id;
          final hostId = host.id;
          final actions = guest.actions;
          final store = await guest.container.read(socialStoreProvider.future);
          final reader = sqlite3.open('${guest.directory.path}/social.sqlite', mode: OpenMode.readOnly);
          addTearDown(reader.close);
          int issuedInvites() => reader.select('SELECT COUNT(*) AS n FROM invites').single['n'] as int;
          expect(issuedInvites(), 0);
          expect(store.pendingMail(), isEmpty);
          expect(guest.state.pendingPairs, isEmpty);
          expect(guest.state.sharePulse, isTrue);
          SocialInvite? invite;
          if (creating) {
            await actions.setHidden(true).timeout(watchdog);
            expect(worker.cards.containsKey(guestId), isFalse);
            worker.beforeRequest = (request) async {
              if (request.method == 'PUT' && request.url.path == '/api/fish/v1/$guestId/card') {
                throw http.ClientException('Publication unavailable');
              }
            };
            try {
              await expectLater(actions.setHidden(false), _failsWith(SocialFailure.offline));
            } finally {
              worker.beforeRequest = null;
            }
            // The user has unhidden the card, but its real PUT still needs retry.
            expect(guest.state.hidden, isFalse);
            expect(guest.state.hostingPending, isTrue);
            expect(store.pendingHosting, isNotNull);
            expect(store.ownWire?['fishId'], guestId);
            expect(worker.cards.containsKey(guestId), isFalse);
          } else {
            invite = (await host.actions.createInvite())!;
          }

          final generation = store.rosterGeneration;
          final epoch = room.read(socialRosterChangeProvider);
          final entered = Completer<void>();
          final release = Completer<void>();
          var postsToHost = 0;
          worker.beforeRequest = (request) async {
            if (request.method == 'POST' && request.url.path == '/api/fish/v1/$hostId/mail') postsToHost++;
            final target = creating ? guestId : hostId;
            final method = creating ? 'PUT' : 'GET';
            if (request.method == method && request.url.path == '/api/fish/v1/$target/card' && !entered.isCompleted) {
              entered.complete();
              await release.future;
            }
          };
          final Future<Object?> pending = creating
              ? actions.createInvite()
              : actions.acceptInvite(invite!.link.toString());
          final errors = <Object>[];
          final attempt = pending.then<Object?>(
            (value) => value,
            onError: (Object error) {
              errors.add(error);
              return null;
            },
          );
          try {
            await entered.future.timeout(watchdog);
            expect(postsToHost, 0);
            expect(issuedInvites(), 0);
            expect(store.pendingMail(), isEmpty);
            expect(guest.state.pendingPairs, isEmpty);
            expect((guest.state.card?.fishId, store.rosterGeneration), (guestId, generation));
            if (scenario != 'sharing') {
              disk.rejectNameRemoval = true;
              expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
              expect(disk.rejectNameRemoval, isFalse);
              expect(await currentSocialRosterOwner(), isNull);
              expect(room.read(socialRosterChangeProvider), epoch);
              expect(store.rosterGeneration, generation);
            }
            if (scenario != 'unreconciled') {
              await actions.setSharePulse(false).timeout(watchdog);
              expect(guest.state.sharePulse, isFalse);
            }
            // Capture the actual binding before the held HTTP operation returns.
            expect(
              (
                fishId: store.ownWire?['fishId'],
                epoch: room.read(socialRosterChangeProvider),
                generation: store.rosterGeneration,
              ),
              (
                fishId: scenario == 'reconciled' ? null : guestId,
                epoch: epoch,
                generation: generation + (scenario == 'reconciled' ? 1 : 0),
              ),
            );
            release.complete();
            final result = await attempt.timeout(watchdog);
            expect(errors, isEmpty);
            // Do not sync first: that would erase the forbidden staged result.
            final observed = (
              returned: result != null,
              savedPending: store.snapshot(worker.now).pendingPairs.length,
              visiblePending: guest.state.pendingPairs.length,
              outbox: store.pendingMail().length,
              invites: issuedInvites(),
              posts: postsToHost,
              delivered: worker.mail[hostId]!.length,
            );
            if (scenario != 'sharing') {
              expect(observed, (
                returned: false,
                savedPending: 0,
                visiblePending: 0,
                outbox: 0,
                invites: 0,
                posts: 0,
                delivered: 0,
              ));
              expect(store.ownWire, isNull);
              expect(guest.state.card, isNull);
              if (creating) {
                // Making the code withdraws the card the held PUT hosted.
                expect(store.pendingHosting, isNull);
                expect(worker.cards.containsKey(guestId), isFalse);
              } else {
                expect(store.pendingHosting, isNotNull);
                expect(worker.cards.containsKey(guestId), isTrue);
                await actions.sync().timeout(watchdog);
                expect(store.pendingHosting, isNull);
                expect(worker.cards.containsKey(guestId), isFalse);
              }
            } else if (creating) {
              expect(observed, (
                returned: true,
                savedPending: 0,
                visiblePending: 0,
                outbox: 0,
                invites: 1,
                posts: 0,
                delivered: 0,
              ));
              expect(result, isA<SocialInvite>());
              expect(SocialInviteCode.fromText((result as SocialInvite).link.toString())?.fishId, guestId);
            } else {
              expect(observed, (
                returned: true,
                savedPending: 1,
                visiblePending: 1,
                outbox: 0,
                invites: 0,
                posts: 1,
                delivered: 1,
              ));
              expect(result, isA<SocialPendingPair>());
              expect((result as SocialPendingPair).card.fishId, hostId);
            }
          } finally {
            worker.beforeRequest = null;
            if (!release.isCompleted) release.complete();
            await attempt.timeout(watchdog);
          }
        });
      });
    }
  }

  for (final interrupted in [false, true]) {
    final outcome = interrupted
        ? 'does not start its model after an unreconciled handoff'
        : 'starts its model for the same companion';
    testWidgets('a paused manual visit $outcome', (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
      SharedPreferencesStorePlatform.instance = disk;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });
      late WidgetRef room;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: guest.container,
          child: Consumer(
            builder: (context, ref, _) {
              room = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        await guest.publish();
        await host.publish();
        await pair();
        final hostId = host.id;
        final actions = guest.actions;
        final store = await guest.container.read(socialStoreProvider.future);
        final generation = store.rosterGeneration;
        final epoch = room.read(socialRosterChangeProvider);
        final model = DelayedVisitModel();
        guest.runner.delegate = model.runner;
        var posts = 0;
        const watchdog = Duration(seconds: 5);
        final entered = Completer<void>();
        final release = Completer<void>();
        worker.beforeRequest = (request) async {
          if (request.method == 'POST' && request.url.path.endsWith('/mail')) posts++;
          if (request.method == 'GET' && request.url.path == '/api/fish/v1/$hostId/card' && !entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };
        final errors = <Object>[];
        final attempt = actions.sendVisit(hostId, gift: VisitGift.tea).catchError(errors.add);
        try {
          await entered.future.timeout(watchdog);
          expect(guest.state.card, isNotNull);
          expect(guest.state.outing, isNull);
          if (interrupted) {
            disk.rejectNameRemoval = true;
            expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
            expect(disk.rejectNameRemoval, isFalse);
            expect(await currentSocialRosterOwner(), isNull);
          } else {
            expect(await currentSocialRosterOwner(), isNotNull);
          }
          // No social action reconciles the durable handoff before this GET returns.
          expect(room.read(socialRosterChangeProvider), epoch);
          expect(store.rosterGeneration, generation);
          expect(store.ownWire, isNotNull);
          expect(guest.state.card, isNotNull);
          expect((guest.runner.calls.length, model.calls, posts), (0, 0, 0));
          release.complete();
          await attempt.timeout(watchdog);
          if (!interrupted) await model.started.future.timeout(watchdog);

          expect(errors, isEmpty);
          final calls = interrupted ? 0 : 1;
          expect((guest.runner.calls.length, model.calls), (calls, calls));
          expect(guest.state.outing?.neighbor.card.fishId, interrupted ? null : hostId);
          expect(model.cancelled, isFalse);
          expect(posts, 0);
        } finally {
          worker.beforeRequest = null;
          if (!release.isCompleted) release.complete();
          await attempt.timeout(watchdog);
          // Cancel any active trip before releasing its held model response.
          if (guest.state.outing != null) await actions.removeNeighbor(hostId).timeout(watchdog);
          if (!model.reply.isCompleted) model.reply.complete('{}');
          if (!guest.finishWait.isCompleted) guest.finishWait.complete();
          guest.runner.delegate = null;
        }
      });
    });
  }

  testWidgets('an asynchronous visit cannot leave after its card was withdrawn during memory capture', (tester) async {
    final previous = SharedPreferencesStorePlatform.instance;
    final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
    SharedPreferencesStorePlatform.instance = disk;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });
    final runner = _DialogueRunner(VisitSpeaker.guest);
    final memory = _VisitMemory('guest-scope');
    guest.visitModel = runner;
    guest.visitMemory = memory;
    guest.restart();
    late WidgetRef room;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: guest.container,
        child: Consumer(
          builder: (context, ref, _) {
            room = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      await guest.publish();
      await host.publish();
      await pair();
      final hostId = host.id;
      final actions = guest.actions;
      final store = await phoneStore(guest);
      final generation = store.rosterGeneration;
      final epoch = room.read(socialRosterChangeProvider);
      final postsBefore = worker.mailPosts[hostId] ?? 0;
      const watchdog = Duration(seconds: 5);
      final entered = Completer<void>();
      final release = Completer<void>();
      memory.beforeCapture = () async {
        entered.complete();
        await release.future;
      };
      final errors = <Object>[];
      final attempt = actions.sendVisit(hostId, gift: VisitGift.tea).catchError(errors.add);
      try {
        await entered.future.timeout(watchdog);
        expect(guest.state.card, isNotNull);
        expect(store.pendingVisits(), isEmpty);
        disk.rejectNameRemoval = true;
        expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
        expect(disk.rejectNameRemoval, isFalse);
        expect(await currentSocialRosterOwner(), isNull);
        expect(room.read(socialRosterChangeProvider), epoch);
        await actions.setSharePulse(!guest.state.sharePulse).timeout(watchdog);
        expect(store.rosterGeneration, generation + 1);
        expect(store.ownWire, isNull);
        expect(guest.state.card, isNull);
        expect(guest.state.neighbors.single.card.fishId, hostId);
        release.complete();
        await attempt.timeout(watchdog);

        expect(errors, isEmpty);
        expect(store.pendingVisits(), isEmpty);
        expect(guest.state.outing, isNull);
        expect(runner.calls, isEmpty);
        expect(worker.mailPosts[hostId] ?? 0, postsBefore);
      } finally {
        memory.beforeCapture = null;
        if (!release.isCompleted) release.complete();
        await attempt.timeout(watchdog);
        if (guest.state.outing != null) await actions.removeNeighbor(hostId).timeout(watchdog);
      }
    });
  });

  testWidgets('a manual visit cannot leave after its card was withdrawn during the host lookup', (tester) async {
    final previous = SharedPreferencesStorePlatform.instance;
    final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
    SharedPreferencesStorePlatform.instance = disk;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });
    late WidgetRef room;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: guest.container,
        child: Consumer(
          builder: (context, ref, _) {
            room = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      await guest.publish();
      await host.publish();
      await pair();
      final hostId = host.id;
      final actions = guest.actions;
      final store = await guest.container.read(socialStoreProvider.future);
      final generation = store.rosterGeneration;
      final epoch = room.read(socialRosterChangeProvider);
      const watchdog = Duration(seconds: 5);
      final entered = Completer<void>();
      final release = Completer<void>();
      worker.beforeRequest = (request) async {
        if (request.method == 'GET' && request.url.path == '/api/fish/v1/$hostId/card' && !entered.isCompleted) {
          entered.complete();
          await release.future;
        }
      };
      final errors = <Object>[];
      final attempt = actions.sendVisit(hostId, gift: VisitGift.tea).catchError(errors.add);
      try {
        await entered.future.timeout(watchdog);
        expect(guest.state.card, isNotNull);
        expect(guest.state.outing, isNull);
        disk.rejectNameRemoval = true;
        expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
        expect(disk.rejectNameRemoval, isFalse);
        expect(await currentSocialRosterOwner(), isNull);
        expect(room.read(socialRosterChangeProvider), epoch);
        await actions.setSharePulse(!guest.state.sharePulse).timeout(watchdog);
        expect(store.rosterGeneration, generation + 1);
        expect(store.ownWire, isNull);
        expect(guest.state.card, isNull);
        expect(guest.state.neighbors.single.card.fishId, hostId);
        release.complete();
        await attempt.timeout(watchdog);
        expect(errors, isEmpty);
        expect((guest.state.outing?.neighbor.card.fishId, guest.runner.calls.length), (null, 0));
      } finally {
        worker.beforeRequest = null;
        if (!release.isCompleted) release.complete();
        await attempt.timeout(watchdog);
        if (guest.state.outing != null) await actions.removeNeighbor(hostId).timeout(watchdog);
        if (!guest.finishWait.isCompleted) guest.finishWait.complete();
      }
    });
  });

  for (final boundary in ['fetch', 'verify']) {
    testWidgets('a failed handoff during $boundary cannot confirm the prior pending pair', (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
      SharedPreferencesStorePlatform.instance = disk;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });
      late WidgetRef guestRef;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: guest.container,
          child: Consumer(
            builder: (context, ref, _) {
              guestRef = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        await guest.publish();
        await host.publish();
        final guestId = guest.id;
        final hostId = host.id;
        final codec = _HeldCardCodec();
        guest.codec = codec;
        guest.container.invalidate(socialClientProvider);
        final invite = (await host.actions.createInvite())!;
        await guest.actions.acceptInvite(invite.link.toString());
        await host.actions.sync();
        expect(guest.state.pendingPairs.single.card.fishId, hostId);
        expect(guest.state.neighbors, isEmpty);
        final entered = boundary == 'verify' ? codec.entered : Completer<void>();
        final release = boundary == 'verify' ? codec.release : Completer<void>();
        if (boundary == 'verify') {
          codec.from = hostId;
        } else {
          worker.beforeRequest = (request) async {
            if (request.method == 'GET' && request.url.path == '/api/fish/v1/$guestId/mail' && !entered.isCompleted) {
              entered.complete();
              await release.future;
            }
          };
        }
        final beforeEpoch = guestRef.read(socialRosterChangeProvider);
        final polling = guest.actions.sync();
        try {
          await entered.future.timeout(const Duration(seconds: 5));
          disk.rejectNameRemoval = true;
          expect(await companionAdoptIdentity(guestRef, 'B'), isFalse);
          expect(disk.rejectNameRemoval, isFalse);
          final values = await disk.getAll();
          expect(values['flutter.companion_identity_owner'], 'A');
          expect(jsonDecode(values['flutter.companion_identity_handoff_v1']! as String), [1, 'B']);
          expect(guestRef.read(socialRosterChangeProvider), beforeEpoch);
          expect(await currentSocialRosterOwner(), isNull);
        } finally {
          release.complete();
        }
        await polling;
        expect(guest.state.card, isNull);
        expect(guest.state.pendingPairs, isEmpty);
        expect(guest.state.neighbors, isEmpty);
      });
    });
  }

  test('an accepted pair confirmation waits for the new companion card', () async {
    final hostId = host.id;
    final guestId = guest.id;
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    final prefs = await SharedPreferences.getInstance();
    final accepted = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == '/api/fish/v1/$hostId/mail/ack' && !accepted.isCompleted) {
        accepted.complete();
        await release.future;
      }
    };
    final syncing = host.actions.sync();
    try {
      await accepted.future.timeout(const Duration(seconds: 5));
      // The host has committed the neighbor and reply, but has not sent it.
      expect(host.state.neighbors.single.card.fishId, guestId);
      expect(worker.mail[guestId], isEmpty);
      await prefs.setString('companion_identity_owner', 'new host companion');
      host.container.read(socialRosterChangeProvider.notifier).changed();
      await host.until((state) => state.card == null && state.draft != null);
    } finally {
      release.complete();
    }
    await syncing;
    expect(worker.mail[guestId], isEmpty);
    await host.actions.publishCard(host.state.draft!.copyWith(fishName: '新伙伴'));
    final recipient = await SocialIdentity.load(guest.identity);
    final delivered = [
      for (final frame in worker.mail[guestId]!)
        await openSocialMail(recipient, base64Url.decode(base64Url.normalize(frame['body']! as String))),
    ];
    final confirmations = delivered.where((mail) => mail.kind == 'pair_ok').toList();
    expect(confirmations, hasLength(1));
    expect(confirmations.single.from.card.fishName, '新伙伴');
    expect(confirmations.single.from.json, (await host.container.read(socialStoreProvider.future)).ownWire);

    // Each fake phone has its own database; restore the scanner's preferences
    // before returning to it in this process-wide SharedPreferences fixture.
    await prefs.remove('companion_identity_owner');
    worker.beforeRequest = null;
    await guest.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guestId);
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors.single.card.fishId, hostId);
    expect(guest.state.neighbors.single.card.fishName, '新伙伴');
  });

  test('opening and keeping a received postcard before inbox fetch completes survives reopening', () async {
    const limit = Duration(seconds: 5);
    await pair();
    try {
      await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
      await guest.waitStarted.future.timeout(limit);
    } finally {
      if (!guest.finishWait.isCompleted) guest.finishWait.complete();
    }
    await guest.until((s) => s.homecoming != null);
    await guest.actions.sync();
    await host.actions.sync();
    final initial = host.state.postcards.single;
    expect((initial.kind, initial.read, initial.kept, host.state.unread), (PostcardKind.received, false, false, 1));

    final inbox = '/api/fish/v1/${host.id}/mail';
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == inbox && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    final errors = <Object>[];
    final operations = <Future<void>>[];
    late int unreadAfterKeep;
    late CompanionSocialState reopened;
    try {
      operations.add(host.actions.sync().catchError(errors.add));
      await entered.future.timeout(limit);
      operations.add(host.actions.markRead(initial.id).catchError(errors.add));
      final keep = host.actions.keepPostcard(initial.id);
      operations.add(keep.catchError(errors.add));
      await keep.timeout(limit);
      expect(host.state.postcards.single.kept, isTrue);
      unreadAfterKeep = host.state.unread;

      host.restart();
      await host.actions.sync().timeout(limit);
      reopened = host.state;
    } finally {
      worker.beforeRequest = null;
      release.complete();
      await Future.wait(operations);
    }
    expect(errors, isEmpty);
    final saved = reopened.postcards.single;
    expect((saved.id, saved.kept), (initial.id, true));
    expect((unreadAfterKeep, saved.read, reopened.unread), (0, true, 0));
  });

  test('pair, visit, retry delivery and reopen the journal on two independent phones', () async {
    worker.duplicateNextPostFor = host.id;
    final invite = await pair();
    expect(host.state.neighbors, hasLength(1));
    await expectLater(host.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.ownInvite));
    final fresh = (await host.actions.createInvite())!;
    final pairedAt = guest.state.neighbors.single.pairedAt;
    await guest.actions.acceptInvite(fresh.link.toString());
    expect(guest.state.pendingPairs.single.card.fishId, host.id);
    expect(guest.state.neighbors.single.pairedAt, pairedAt);
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors.single.pairedAt, pairedAt);

    await guest.actions.setHidden(true);
    expect(worker.cards.containsKey(guest.id), isFalse);

    worker.duplicateNextPostFor = host.id;
    final departure = Stopwatch()..start();
    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    expect(guest.state.outing?.neighbor.card.fishId, host.id);
    await expectLater(guest.actions.sendVisit(host.id, gift: VisitGift.none), _failsWith(SocialFailure.outingUnderway));
    final delay = await guest.waitStarted.future;
    expect(delay, greaterThan(Duration.zero));
    expect(delay, lessThanOrEqualTo(const Duration(minutes: 1)));
    expect(departure.elapsed + delay, greaterThanOrEqualTo(const Duration(minutes: 1)));
    worker.advance(delay);
    guest.finishWait.complete();
    await guest.until((s) => s.homecoming != null);
    expect(guest.state.postcards.single.report, '我回来啦。');
    expect(guest.state.neighbors.single.visitsToday, 1);
    await expectLater(
      guest.actions.sendVisit(host.id, gift: VisitGift.none),
      _failsWith(SocialFailure.dailyCapReached),
    );
    // The first ACK is lost. Both identical bytes under different delivery IDs
    // and the next poll after a restart must still yield exactly one postcard.
    await guest.actions.sync();
    worker.preserveNextAckFor = host.id;
    await host.actions.sync();
    expect(host.state.unread, 1);
    expect(host.state.postcards.single.kind, PostcardKind.received);
    expect(host.state.postcards.single.report, '客人带来了茶。');
    expect(host.state.postcards.single.transcript.map((line) => line.text), ['你好', '欢迎']);
    final id = host.state.postcards.single.id;
    // Returning after receipt still requires the sender's currently hosted card.
    final db = sqlite3.open('${host.directory.path}/social.sqlite', mode: OpenMode.readOnly);
    final previousHook = worker.beforeRequest;
    var returnReads = 0;
    try {
      expect(guest.state.hidden, isTrue);
      expect(worker.cards.containsKey(guest.id), isFalse);
      expect(db.select('SELECT COUNT(*) AS n FROM receipts').single['n'], 1);
      expect(db.select('SELECT COUNT(*) AS n FROM outbox').single['n'], 0);
      worker.beforeRequest = (request) async {
        if (previousHook != null) await previousHook(request);
        if (request.method == 'GET' && request.url.path == '/api/fish/v1/${guest.id}/card') returnReads++;
      };
      await expectLater(host.actions.sendVisit(guest.id, gift: VisitGift.none), _failsWith(SocialFailure.neighborGone));
      expect(returnReads, 1);
      expect(host.runner.calls, isEmpty);
      expect(host.state.outing, isNull);
      expect(host.state.homecoming, isNull);
      expect(host.state.visitFailure, isNull);
      expect(host.state.postcards.single.id, id);
      expect(host.state.neighbors.single.card.fishId, guest.id);
      expect(db.select('SELECT COUNT(*) AS n FROM receipts').single['n'], 1);
      expect(db.select('SELECT COUNT(*) AS n FROM outbox').single['n'], 0);
    } finally {
      worker.beforeRequest = previousHook;
      db.close();
    }
    await host.actions.keepPostcard(id);
    await host.actions.markRead(id);
    final settled = host.state;
    await host.actions.keepPostcard(id);
    await host.actions.markRead(id);
    expect(identical(host.state, settled), isTrue);
    host.restart();
    await host.actions.sync();
    expect(host.state.postcards.single.id, id);
    expect(host.state.postcards.single.kept, isTrue);
    expect(host.state.unread, 0);
    expect(worker.mail[host.id], isEmpty);
    guest.actions.acknowledgeHomecoming();
    expect(guest.state.homecoming, isNull);
    await guest.actions.setHidden(false);
    expect(worker.cards.containsKey(guest.id), isTrue);
  });

  for (final (login, publicAlias, publicLogin) in const [
    ('littlecoralresearchkeeper', 'littlecoralresearchkeepe', 'littlecoralresearchkeeper'),
    ('coralobservatory-1234567z', 'coralobservatory-•••', 'coralobservatory-1234567z'),
    ('12345678', '屋主', null),
    ('01234567', '屋主', null),
  ]) {
    test('a signed-in owner can publish the generated outfit for $login', () async {
      const persona = '在窗台看雨。';
      SharedPreferences.setMockInitialValues({'companion_name': '小鱼'});
      final inputs = <Map<String, dynamic>>[];
      final drafter = ModelSocialCardDrafter(
        ({required system, required input, required maxTokens, cancelled}) async {
          inputs.add(jsonDecode(input) as Map<String, dynamic>);
          return jsonEncode({
            'ownerAlias': '屋主',
            'publicPersona': persona,
            'greetingLine': '来坐坐吧。',
            'tags': ['雨天'],
          });
        },
        () => 'zh',
      );
      final phone = _Phone(worker, '小鱼', cardDrafter: drafter);
      addTearDown(phone.dispose);
      final signIn = ProviderContainer(
        overrides: [
          workshopAccountStoreProvider.overrideWithValue(phone.account),
          workshopOriginProvider.overrideWithValue(workshopTestOrigin),
          workshopDirectoryProvider.overrideWithValue(() async => phone.directory),
          workshopAccountWaitProvider.overrideWithValue((_) async {}),
          workshopHttpFactoryProvider.overrideWithValue(
            (_) => FakeWorkshopHttp((method, url, headers, body) {
              final reply = switch ((method, url.path)) {
                ('GET', '/api/workshop/v1/capabilities') => workshopCaps(),
                ('POST', '/login/device/code') => {
                  'device_code': 'test-device-code',
                  'user_code': 'TEST-CODE',
                  'verification_uri': 'https://github.com/login/device',
                  'expires_in': 900,
                },
                ('POST', '/login/oauth/access_token') => {'access_token': 'fixtureOnly'},
                ('GET', '/user') => {'id': 23, 'login': login},
                _ => throw StateError('Unexpected login request $method ${url.path}'),
              };
              return workshopJsonResponse(reply);
            }),
          ),
        ],
      );
      addTearDown(signIn.dispose);
      final account = signIn.read(workshopAccountProvider.notifier);
      await account.ready;
      await account.startSignIn();
      expect(signIn.read(workshopAccountProvider).phase, WorkshopAccountPhase.signedIn);

      await phone.actions.sync();
      await phone.actions.draftCard();
      final draft = phone.state.draft!;
      expect((draft.fishName, draft.githubLogin, draft.publicPersona), ('小鱼', publicLogin, persona));
      expect(inputs, hasLength(1));
      if (publicLogin == null) {
        expect(inputs.single['ownerAlias'], isEmpty);
        expect(inputs.single.containsKey('githubLogin'), isFalse);
      }
      expect(worker.cards.containsKey(draft.fishId), isFalse);
      await phone.actions.publishCard(draft);

      final hosted = await phone.codec.verify(jsonDecode(utf8.decode(worker.cards[draft.fishId]!)));
      expect(hosted.card.ownerAlias, draft.ownerAlias);
      expect(draft.ownerAlias, publicAlias);
      expect(draft.ownerAlias.runes.length, lessThanOrEqualTo(24));
      expect(hosted.card.githubLogin, publicLogin);
      expect(phone.container.read(workshopAccountProvider).login, login);
    });
  }

  test('a redacted account login stays local when the owner has a claimed island', () async {
    const login = '12345678';
    const dna = WhaleIslandDna.defaultPreview;
    SharedPreferences.setMockInitialValues({
      easterEggStorageKey: jsonEncode({
        'stargazer': {
          'githubId': 23,
          'login': login,
          'starredAtMs': 1,
          'verifiedAtMs': 2,
          'serialNo': 17,
          'islandDna': dna.toJson(),
        },
      }),
    });
    await guest.account.write(workshopAccountKey, jsonEncode({'token': 'fixtureOnly', 'id': 23, 'login': login}));
    guest.restart();
    await guest.actions.draftCard();
    // A readable alias must not bypass the separate handle privacy check.
    await guest.actions.publishCard(guest.state.draft!.copyWith(ownerAlias: '屋主'));
    final hosted = await guest.codec.verify(jsonDecode(utf8.decode(worker.cards[guest.id]!)));
    expect(hosted.card.ownerAlias, '屋主');
    expect(hosted.card.githubLogin, isNull);
    expect(hosted.card.island, isNull);
    expect(worker.claimHeaders, isEmpty);
    expect(guest.container.read(workshopAccountProvider).login, login);
    expect(guest.container.read(easterEggProvider).stargazer!.login, login);
    await expectLater(
      guest.actions.publishCard(guest.state.card!.copyWith(ownerAlias: login)),
      _failsWith(SocialFailure.privateText),
    );
  });

  test('island claim network errors preserve the approved card for an explicit retry', () async {
    const login = 'river';
    const dna = WhaleIslandDna.defaultPreview;
    final previousWire = List<int>.of(worker.cards[guest.id]!);
    worker.claim = WhaleIslandClaimResult(
      serialNo: 17,
      githubId: 23,
      handle: login,
      dna: dna,
      dnaHash: dna.dnaHash,
      claimedAt: '2026-12-08T12:00:00Z',
      totalClaimed: 30,
      fishId: guest.id,
    );
    SharedPreferences.setMockInitialValues({
      easterEggStorageKey: jsonEncode({
        'stargazer': {
          'githubId': 23,
          'login': login,
          'starredAtMs': 1,
          'verifiedAtMs': 2,
          'serialNo': 17,
          'islandDna': dna.toJson(),
        },
      }),
    });
    await guest.account.write(workshopAccountKey, jsonEncode({'token': 'fixtureOnly', 'id': 23, 'login': login}));
    guest.restart();
    await guest.actions.draftCard();
    final draft = guest.state.draft!;
    guest.afterResponse = (request, _) async {
      if (request.url.path == '/api/island/claim') throw http.ClientException('The claim response was lost');
    };

    await expectLater(guest.actions.publishCard(draft), _failsWith(SocialFailure.offline));
    expect(worker.claimHeaders, hasLength(1));
    expect(worker.cards[guest.id], previousWire);
    expect(guest.state.card!.githubLogin, isNull);
    expect(guest.state.draft!.githubLogin, login);
    expect(guest.state.hostingPending, isFalse);

    guest.afterResponse = null;
    await guest.actions.publishCard(draft);
    final hosted = await guest.codec.verify(jsonDecode(utf8.decode(worker.cards[guest.id]!)));
    expect(hosted.card.githubLogin, login);
    expect(guest.state.draft, isNull);
    expect(worker.claimHeaders, hasLength(2));
  });

  test('cold-start drafts use restored settings and claim only the matching signed-in account', () async {
    final issuer = await SocialIdentity.load(MemorySecretStore());
    const dna = WhaleIslandDna.defaultPreview;
    const login = 'river';
    const token = 'fixtureOnly';
    worker.claim = WhaleIslandClaimResult(
      serialNo: 17,
      githubId: 23,
      handle: login,
      dna: dna,
      dnaHash: dna.dnaHash,
      claimedAt: '2026-12-08T12:00:00Z',
      totalClaimed: 30,
      fishId: guest.id,
      workerSignature: await issuer.sign(utf8.encode('dsh.island.v2\n17\n23\n${dna.dnaHash}\n${guest.id}')),
    );
    guest.codec = SocialCardCodec(islandPublicKey: issuer.signingKey);
    SharedPreferences.setMockInitialValues({
      'companion_name': '阿澜',
      'companion_persona_v1': jsonEncode({'custom': '雨天听海。私事 river@example.org', 'callMe': ''}),
      easterEggStorageKey: jsonEncode({
        'stargazer': {
          'githubId': 23,
          'login': login,
          'starredAtMs': 1,
          'verifiedAtMs': 2,
          'serialNo': 17,
          'islandDna': dna.toJson(),
        },
      }),
    });
    await guest.account.write(workshopAccountKey, jsonEncode({'token': token, 'id': 23, 'login': login}));
    guest.restart();
    await guest.actions.draftCard();
    expect(guest.drafter.lastBase!.fishName, '阿澜');
    expect(guest.drafter.lastBase!.ownerAlias, login);
    expect(guest.drafter.lastPersona, contains('雨天听海'));
    expect(guest.drafter.lastPersona, isNot(contains('river@example.org')));
    await guest.actions.publishCard(guest.state.draft!);
    final hosted = utf8.decode(worker.cards[guest.id]!);
    final signed = await guest.codec.verify(jsonDecode(hosted));
    expect(worker.claimHeaders, ['Bearer $token']);
    expect(signed.card.githubLogin, login);
    expect(signed.card.island?.serialNo, 17);
    expect(worker.claimedFishIds, [guest.id]);
    expect(hosted, isNot(contains(token)));

    // A registry without a deployed signing key still returns the claim;
    // the ordinary fish card can be published without an island stamp.
    final unsignedClaim = worker.claim!.toJson()..remove('workerSignature');
    worker.claim = WhaleIslandClaimResult.fromJson(unsignedClaim);
    await guest.actions.publishCard(guest.state.card!);
    final unstamped = await guest.codec.verify(jsonDecode(utf8.decode(worker.cards[guest.id]!)));
    expect(unstamped.card.island, isNull);
    expect(unstamped.card.fishName, signed.card.fishName);

    // The cached island belongs to account 23. Replacing the signed-in
    // account must not put that island on the replacement account's card.
    await guest.account.write(workshopAccountKey, jsonEncode({'token': token, 'id': 55, 'login': 'other'}));
    guest.restart();
    await guest.actions.draftCard();
    await guest.actions.publishCard(guest.state.draft!);
    expect(guest.state.card?.island, isNull);
    expect(worker.claimHeaders, hasLength(2));
  });

  test('hiding a published card completes while a new draft is still running', () async {
    final entered = guest.drafter.started = Completer<void>();
    final release = guest.drafter.parked = Completer<void>();
    final drafting = guest.actions.draftCard();
    await entered.future;
    try {
      await guest.actions.setHidden(true).timeout(const Duration(seconds: 5));
      expect(guest.state.drafting, isTrue);
      expect(worker.cards[guest.id], isNull);
    } finally {
      release.complete();
      await drafting;
    }
    expect(guest.state.draft, isNotNull);
    expect(guest.state.hidden, isTrue);
    expect(worker.cards[guest.id], isNull);
  });

  test('damaged envelopes are acknowledged independently from a valid pair behind them', () async {
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    final inbox = worker.mail[host.id]!;
    final validBody = inbox.single['body'];
    inbox.insertAll(0, [
      {'id': 'truncated', 'at': 1, 'body': 'AA'},
      {'id': 'not-base64url', 'at': 2, 'body': '*'},
      {'id': 'negative-time', 'at': -1, 'body': validBody},
      {'id': 'unrepresentable-time', 'at': 8640000000000001, 'body': validBody},
    ]);
    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guest.id);
    expect(inbox, isEmpty);
  });

  for (final status in [429, 503]) {
    test('one sync defers a failed recipient after HTTP $status while replying to another phone', () async {
      final failure = status == 429 ? SocialFailure.rateLimited : SocialFailure.offline;
      final hostInvite = (await host.actions.createInvite())!;
      worker.rejectedMailStatus[host.id] = status;
      await expectLater(guest.actions.acceptInvite(hostInvite.link.toString()), _failsWith(failure));

      final other = _Phone(worker, '新邻居');
      addTearDown(other.dispose);
      await other.publish();
      final guestInvite = (await guest.actions.createInvite())!;
      await other.actions.acceptInvite(guestInvite.link.toString());

      final attempts = <String, int>{};
      worker.beforeRequest = (request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/mail')) {
          final recipient = request.url.pathSegments[3];
          attempts.update(recipient, (count) => count + 1, ifAbsent: () => 1);
        }
      };
      await expectLater(guest.actions.sync(), _failsWith(failure));
      expect(attempts[host.id], 1);
      expect(attempts[other.id], 1);
      expect(worker.mail[guest.id], isEmpty);
      expect(guest.state.pendingPairs.single.card.fishId, host.id);
      expect(guest.state.neighbors.single.card.fishId, other.id);
      await other.actions.sync();
      expect(other.state.neighbors.single.card.fishId, guest.id);

      worker.rejectedMailStatus.remove(host.id);
      await guest.actions.sync();
      expect(attempts[host.id], 2);
      await host.actions.sync();
      await guest.actions.sync();
      expect(guest.state.pendingPairs, isEmpty);
      expect(guest.state.neighbors.map((peer) => peer.card.fishId), contains(host.id));
    });
  }

  for (final boundary in ['hosting', 'previous-post']) {
    testWidgets('a failed handoff during $boundary does not start the next pending pair POST', (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final disk = _HandoffDisk({...await previous.getAll(), 'flutter.companion_identity_owner': 'A'});
      SharedPreferencesStorePlatform.instance = disk;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });
      late WidgetRef guestRef;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: guest.container,
          child: Consumer(
            builder: (context, ref, _) {
              guestRef = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        await guest.publish();
        await host.publish();
        final guestId = guest.id;
        final firstId = host.id;
        Future<void> queue(_Phone target) async {
          final id = target.id;
          final invite = (await target.actions.createInvite())!;
          worker.rejectedMailStatus[id] = 503;
          await expectLater(guest.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.offline));
          worker.rejectedMailStatus.remove(id);
          expect(worker.mail[id], isEmpty);
        }

        await queue(host);
        String forbiddenId;
        if (boundary == 'hosting') {
          forbiddenId = firstId;
          worker.beforeRequest = (request) async {
            if (request.method == 'PUT' && request.url.path == '/api/fish/v1/$guestId/card') {
              throw http.ClientException('Publication response unavailable');
            }
          };
          await expectLater(guest.actions.publishCard(guest.state.card!), _failsWith(SocialFailure.offline));
          expect(guest.state.hostingPending, isTrue);
        } else {
          final other = _Phone(worker, 'second host');
          addTearDown(other.dispose);
          await other.publish();
          forbiddenId = other.id;
          await queue(other);
          expect(guest.state.pendingPairs, hasLength(2));
        }
        final staged = await guest.container.read(socialStoreProvider.future);
        expect(staged.pendingMail().map((entry) => entry.fishId), contains(forbiddenId));
        expect(guest.state.pendingPairs.map((entry) => entry.card.fishId), contains(forbiddenId));

        final entered = Completer<void>();
        final release = Completer<void>();
        final attempts = <String, int>{};
        worker.beforeRequest = (request) async {
          if (request.method == 'POST' && request.url.path.endsWith('/mail')) {
            final recipient = request.url.pathSegments[3];
            attempts.update(recipient, (n) => n + 1, ifAbsent: () => 1);
          }
          final hold = boundary == 'hosting'
              ? request.method == 'PUT' && request.url.path == '/api/fish/v1/$guestId/card'
              : request.method == 'POST' && request.url.path == '/api/fish/v1/$firstId/mail';
          if (hold && !entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };
        final epoch = guestRef.read(socialRosterChangeProvider);
        final polling = guest.actions.sync();
        try {
          await entered.future.timeout(const Duration(seconds: 5));
          disk.rejectNameRemoval = true;
          expect(await companionAdoptIdentity(guestRef, 'B'), isFalse);
          expect(disk.rejectNameRemoval, isFalse);
          final values = await disk.getAll();
          expect(values['flutter.companion_identity_owner'], 'A');
          expect(jsonDecode(values['flutter.companion_identity_handoff_v1']! as String), [1, 'B']);
          expect(guestRef.read(socialRosterChangeProvider), epoch);
          expect(await currentSocialRosterOwner(), isNull);
        } finally {
          release.complete();
        }
        await polling;
        expect(guest.state.card, isNull);
        expect(guest.state.pendingPairs, isEmpty);
        if (boundary == 'previous-post') expect(worker.mail[firstId], hasLength(1));
        expect(attempts[forbiddenId] ?? 0, 0);
        expect(worker.mail[forbiddenId], isEmpty);
      });
    });
  }

  test('automatic daily visits skip an older hidden home and respect the next local day', () async {
    await pair();
    await host.actions.setHidden(true);
    worker.advance(const Duration(minutes: 1));
    final other = _Phone(worker, '小螺');
    addTearDown(other.dispose);
    await other.publish();
    final invite = (await other.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    await other.actions.sync();
    await guest.actions.setPace(const SocialPace(pace: VisitPace.daily));
    await guest.actions.sync();
    expect(guest.state.outing?.neighbor.card.fishId, other.id);
    expect(guest.runner.calls.single.note, isNull);
    final delay = await guest.waitStarted.future;
    worker.advance(delay);
    guest.finishWait.complete();
    await guest.until((s) => s.homecoming != null);
    await guest.actions.sync();
    expect(guest.runner.calls, hasLength(1));
    await host.actions.setHidden(false);
    worker.advance(const Duration(days: 1));
    guest.waitStarted = Completer();
    guest.finishWait = Completer();
    await guest.actions.sync();
    expect(guest.state.outing?.neighbor.card.fishId, host.id);
    await guest.waitStarted.future;
    guest.finishWait.complete();
    await guest.until((s) => s.homecoming != null);
    expect(guest.runner.calls.map((v) => v.host), [other.id, host.id]);
  });

  test('an expired code is refused and a fresh code pairs both phones after confirmation', () async {
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    worker.advance(invite.expiresAt.difference(worker.now));
    await host.actions.sync();
    expect(host.state.neighbors, isEmpty);
    expect(worker.mail[host.id], isEmpty);
    expect(worker.mail[guest.id], hasLength(1));
    await guest.actions.sync();
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.pendingPairs.single.refused, SocialFailure.inviteExpired);
    guest.restart();
    await guest.actions.sync();
    expect(guest.state.pendingPairs.single.refused, SocialFailure.inviteExpired);

    final fresh = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(fresh.link.toString());
    expect(guest.state.pendingPairs.single.refused, isNull);
    expect(guest.state.neighbors, isEmpty);
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.single.card.fishId, guest.id);
    expect(guest.state.pendingPairs, isEmpty);
  });

  test('withdrawing a waiting request during inbox fetch ignores a later confirmation locally', () async {
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    final guestInbox = '/api/fish/v1/${guest.id}/mail';
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == guestInbox && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    final errors = <Object>[];
    final operations = <Future<void>>[];
    try {
      operations.add(guest.actions.sync().catchError(errors.add));
      await entered.future.timeout(const Duration(seconds: 5));
      expect(guest.state.pendingPairs.single.card.fishId, host.id);
      expect(guest.state.pendingPairs.single.refused, isNull);
      expect(guest.state.neighbors, isEmpty);
      expect(worker.mail[guest.id], isEmpty);
      operations.add(guest.actions.dismissPendingPair(host.id).catchError(errors.add));
      // The issuer only processes the original request after its sender clicks Withdraw.
      await host.actions.sync();
      expect(host.state.neighbors.single.card.fishId, guest.id);
      expect(worker.mail[guest.id], hasLength(1));
    } finally {
      worker.beforeRequest = null;
      release.complete();
      await Future.wait(operations);
    }
    expect(errors, isEmpty);
    expect(worker.mail[guest.id], isEmpty);
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors, isEmpty);

    guest.restart();
    await guest.actions.sync();
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors, isEmpty);
  });

  test('a new scan of the same invite after withdrawal can pair normally', () async {
    final invite = (await host.actions.createInvite())!;
    final link = invite.link.toString();
    await guest.actions.acceptInvite(link);
    expect(worker.mail[host.id], hasLength(1));
    await guest.actions.dismissPendingPair(host.id);
    expect(guest.state.pendingPairs, isEmpty);

    final pending = await guest.actions.acceptInvite(link);
    expect(pending?.card.fishId, host.id);
    expect(worker.mail[host.id], hasLength(2));
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.single.card.fishId, guest.id);
  });

  test('withdrawing an existing request during a rescan of the same code keeps it withdrawn', () async {
    final link = (await host.actions.createInvite())!.link.toString();
    await guest.actions.acceptInvite(link);
    expect(guest.state.pendingPairs.single.card.fishId, host.id);
    expect(guest.state.pendingPairs.single.refused, isNull);
    expect(guest.state.neighbors, isEmpty);
    expect(worker.mail[host.id], hasLength(1));
    final store = await guest.container.read(socialStoreProvider.future);
    final entered = Completer<void>();
    final release = Completer<void>();
    const watchdog = Duration(seconds: 5);
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == '/api/fish/v1/${host.id}/card' && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    SocialPendingPair? result;
    final errors = <Object>[];
    final rescanning = guest.actions
        .acceptInvite(link)
        .then<void>((pending) {
          result = pending;
        })
        .catchError(errors.add);
    try {
      await entered.future.timeout(watchdog);
      expect(store.snapshot(worker.now).pendingPairs.single.card.fishId, host.id);
      await guest.actions.dismissPendingPair(host.id).timeout(watchdog);
      expect(guest.state.pendingPairs, isEmpty);
      expect(store.snapshot(worker.now).pendingPairs, isEmpty);
      expect(worker.mail[host.id], hasLength(1));
    } finally {
      release.complete();
      try {
        await rescanning.timeout(watchdog);
      } finally {
        worker.beforeRequest = null;
      }
    }
    expect(errors, isEmpty);
    final afterRescan = (
      returnedPending: result != null,
      inboxFrames: worker.mail[host.id]!.length,
      localPending: store.snapshot(worker.now).pendingPairs.length,
      visiblePending: guest.state.pendingPairs.length,
    );
    // The issuer can still accept the original already-delivered request.
    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guest.id);
    final reply = worker.mail[guest.id]!.single;
    final mail = await openSocialMail(
      await SocialIdentity.load(guest.identity),
      base64Url.decode(base64Url.normalize(reply['body']! as String)),
    );
    expect(mail.kind, 'pair_ok');
    expect(mail.from.card.fishId, host.id);
    await guest.actions.sync();
    expect(worker.mail[guest.id], isEmpty);
    expect(
      (afterRescan, localNeighbors: guest.state.neighbors.length),
      ((returnedPending: false, inboxFrames: 1, localPending: 0, visiblePending: 0), localNeighbors: 0),
    );
  });

  test('a same-code scan queued behind the first stays out once the first is withdrawn', () async {
    final link = (await host.actions.createInvite())!.link.toString();
    final store = await guest.container.read(socialStoreProvider.future);
    final card = '/api/fish/v1/${host.id}/card';
    final mail = '/api/fish/v1/${host.id}/mail';
    final looking = Completer<void>();
    final lookUp = Completer<void>();
    final posting = Completer<void>();
    final post = Completer<void>();
    const watchdog = Duration(seconds: 5);
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == card && !looking.isCompleted) {
        looking.complete();
        await lookUp.future;
      } else if (request.method == 'POST' && request.url.path == mail && !posting.isCompleted) {
        posting.complete();
        await post.future;
      }
    };
    final errors = <Object>[];
    final results = <SocialPendingPair?>[];
    final scans = <Future<void>>[];
    try {
      scans.add(guest.actions.acceptInvite(link).then(results.add).catchError(errors.add));
      await looking.future.timeout(watchdog);
      // Closing and reopening the sheet scans the same code again.
      scans.add(guest.actions.acceptInvite(link).then(results.add).catchError(errors.add));
      lookUp.complete();
      await posting.future.timeout(watchdog);
      await guest.actions.dismissPendingPair(host.id).timeout(watchdog);
    } finally {
      if (!lookUp.isCompleted) lookUp.complete();
      post.complete();
      try {
        await Future.wait(scans).timeout(watchdog);
      } finally {
        worker.beforeRequest = null;
      }
    }

    expect(errors, isEmpty);
    expect(results, [isNull, isNull]);
    expect(store.snapshot(worker.now).pendingPairs, isEmpty);
    expect(guest.state.pendingPairs, isEmpty);
    expect(worker.mail[host.id], hasLength(1));
  });

  test('withdrawing a request while the same-code rescan is queued keeps it withdrawn', () async {
    final link = (await host.actions.createInvite())!.link.toString();
    await guest.actions.acceptInvite(link);
    expect(guest.state.pendingPairs.single.card.fishId, host.id);
    expect(guest.state.pendingPairs.single.refused, isNull);
    expect(guest.state.neighbors, isEmpty);
    expect(worker.mail[host.id], hasLength(1));
    final store = await guest.container.read(socialStoreProvider.future);
    final entered = Completer<void>();
    final release = Completer<void>();
    const watchdog = Duration(seconds: 5);
    worker.beforeRequest = (request) async {
      if (request.method == 'GET' && request.url.path == '/api/fish/v1/${guest.id}/mail' && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    SocialPendingPair? result;
    final errors = <Object>[];
    Future<void>? rescanning;
    final syncing = guest.actions.sync().catchError(errors.add);
    try {
      await entered.future.timeout(watchdog);
      expect(store.snapshot(worker.now).pendingPairs.single.card.fishId, host.id);
      rescanning = guest.actions
          .acceptInvite(link)
          .then<void>((pending) {
            result = pending;
          })
          .catchError(errors.add);
      await guest.actions.dismissPendingPair(host.id).timeout(watchdog);
      expect(guest.state.pendingPairs, isEmpty);
      expect(store.snapshot(worker.now).pendingPairs, isEmpty);
      expect(worker.mail[host.id], hasLength(1));
    } finally {
      release.complete();
      try {
        await syncing.timeout(watchdog);
        await rescanning?.timeout(watchdog);
      } finally {
        worker.beforeRequest = null;
      }
    }
    expect(errors, isEmpty);
    final afterRescan = (
      returnedPending: result != null,
      inboxFrames: worker.mail[host.id]!.length,
      localPending: store.snapshot(worker.now).pendingPairs.length,
      visiblePending: guest.state.pendingPairs.length,
    );
    // The issuer can still accept the original already-delivered request.
    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guest.id);
    final reply = worker.mail[guest.id]!.single;
    final mail = await openSocialMail(
      await SocialIdentity.load(guest.identity),
      base64Url.decode(base64Url.normalize(reply['body']! as String)),
    );
    expect(mail.kind, 'pair_ok');
    expect(mail.from.card.fishId, host.id);
    await guest.actions.sync();
    expect(worker.mail[guest.id], isEmpty);
    expect(
      (afterRescan, localNeighbors: guest.state.neighbors.length),
      ((returnedPending: false, inboxFrames: 1, localPending: 0, visiblePending: 0), localNeighbors: 0),
    );
  });

  test('a withdrawn issuer keeps the request until an approved card can carry its refusal', () async {
    final invite = (await host.actions.createInvite())!;
    final issuerId = host.id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('companion_identity_owner', 'next companion');
    await guest.publish();
    await guest.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    expect(host.state.card, isNull);
    expect(host.state.neighbors, isEmpty);
    expect(worker.mail[issuerId], hasLength(1));
    await host.publish();
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.pendingPairs.single.refused, SocialFailure.inviteInvalid);
    expect(worker.mail[issuerId], isEmpty);
  });

  test('a retry crossing the pending deadline before POST finishes without a missing outbox error', () async {
    final invite = (await host.actions.createInvite())!;
    worker.loseNextPostResponseFor = host.id;
    await expectLater(guest.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.offline));
    final deadline = guest.state.pendingPairs.single.sentAt.add(const Duration(hours: 24));
    worker.now = deadline.subtract(const Duration(milliseconds: 1));
    var reads = 0;
    guest.currentTime = () {
      reads++;
      return reads == 1 ? worker.now : deadline;
    };
    final originalFrames = worker.mail[host.id]!.length;
    expect(await guest.actions.acceptInvite(invite.link.toString()), isNull);
    expect(guest.state.pendingPairs, isEmpty);
    expect(worker.mail[host.id]!.length, originalFrames);
  });

  test('a request that expires while POST is in flight returns no pending result', () async {
    final invite = (await host.actions.createInvite())!;
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == '/api/fish/v1/${host.id}/mail' && !entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    final accepting = guest.actions.acceptInvite(invite.link.toString());
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      expect(guest.state.pendingPairs, hasLength(1));
      worker.advance(const Duration(hours: 24));
    } finally {
      release.complete();
    }
    expect(await accepting, isNull);
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors, isEmpty);
  });

  test('pair confirmation shares the approved scanner card once and keeps its draft private', () async {
    final guestId = guest.id;
    final hostId = host.id;
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    expect(guest.state.neighbors, isEmpty);
    await guest.actions.publishCard(guest.state.card!.copyWith(fishName: '等回应时的新名字'));
    final guestStore = await phoneStore(guest);
    final approved = await guest.codec.verify(guestStore.ownWire!);
    const draftText = '这份草稿还没有确认';
    guest.drafter.nextPersona = draftText;
    await guest.actions.draftCard();
    expect(guest.state.draft!.publicPersona, draftText);
    expect(guestStore.pendingMail(), isEmpty);

    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishName, isNot(approved.card.fishName));
    final postsBeforeConfirmation = worker.mailPosts[hostId] ?? 0;
    worker.preserveNextAckFor = guestId;
    await guest.actions.sync();
    final updates = List<Map<String, Object?>>.of(worker.mail[hostId]!);
    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishName, approved.card.fishName);
    expect(host.state.neighbors.single.card.publicPersona, approved.card.publicPersona);
    expect((await phoneStore(host)).neighborWire(guestId), approved.json);
    expect(worker.mailPosts[hostId], postsBeforeConfirmation + 1);
    expect(updates, hasLength(1));
    final update = await openSocialMail(
      await host.container.read(socialIdentityProvider.future),
      base64Url.decode(base64Url.normalize(updates.single['body']! as String)),
    );
    expect(update.kind, 'card');
    expect(update.body, isEmpty);
    expect(update.from.json, approved.json);
    expect(guest.state.draft!.publicPersona, draftText);
    expect(guest.state.pendingPairs, isEmpty);

    // The relay retained the first pair_ok after its ACK. A repeated successful
    // receipt cannot enqueue another card or publish the still-unapproved draft.
    expect(worker.mail[guestId], hasLength(1));
    await guest.actions.sync();
    expect(worker.mailPosts[hostId], postsBeforeConfirmation + 1);
    expect(worker.mail[hostId], isEmpty);
    expect(worker.mail[guestId], isEmpty);
    expect(guestStore.pendingMail(), isEmpty);
    expect(guest.state.draft!.publicPersona, draftText);
  });

  test('pair confirmation sends one scanner card even without a pending edit', () async {
    final guestId = guest.id;
    final hostId = host.id;
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    final postsBeforeConfirmation = worker.mailPosts[hostId] ?? 0;
    await guest.actions.sync();
    expect(worker.mailPosts[hostId], postsBeforeConfirmation + 1);
    expect(worker.mail[hostId], hasLength(1));
    final update = await openSocialMail(
      await host.container.read(socialIdentityProvider.future),
      base64Url.decode(base64Url.normalize(worker.mail[hostId]!.single['body']! as String)),
    );
    expect(update.kind, 'card');
    expect(update.from.json, (await phoneStore(guest)).ownWire);
    await host.actions.sync();
    expect(worker.mail[hostId], isEmpty);
    expect(host.state.neighbors.single.card.fishId, guestId);
    expect(guest.state.neighbors.single.card.fishId, hostId);
  });

  test('pair confirmation card is withdrawn when the scanner hides before delivery', () async {
    final guestId = guest.id;
    final hostId = host.id;
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    final store = await phoneStore(guest);
    final postsBeforeConfirmation = worker.mailPosts[hostId] ?? 0;
    final acknowledging = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == '/api/fish/v1/$guestId/mail/ack' &&
          !acknowledging.isCompleted) {
        acknowledging.complete();
        await release.future;
      }
    };
    final polling = guest.actions.sync();
    try {
      await acknowledging.future.timeout(const Duration(seconds: 5));
      expect(guest.state.pendingPairs, isEmpty);
      expect(guest.state.neighbors.single.card.fishId, hostId);
      final queued = store.pendingMail();
      expect(queued, hasLength(1));
      final update = await openSocialMail(
        await host.container.read(socialIdentityProvider.future),
        queued.single.frame,
      );
      expect(update.kind, 'card');
      await guest.actions.setHidden(true);
      expect(store.pendingMail(), isEmpty);
      expect(worker.cards.containsKey(guestId), isFalse);
    } finally {
      worker.beforeRequest = null;
      release.complete();
      await polling;
    }
    expect(guest.state.hidden, isTrue);
    expect(worker.mailPosts[hostId], postsBeforeConfirmation);
    expect(worker.mail[hostId], isEmpty);
    expect(worker.mail[guestId], isEmpty);
  });

  test('an old confirmation cannot complete a replacement request to the same neighbor', () async {
    final old = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(old.link.toString());
    await host.actions.sync();
    final fresh = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(fresh.link.toString());
    await guest.actions.sync();
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.pendingPairs.single.refused, isNull);
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(guest.state.pendingPairs, isEmpty);
  });

  test('an old refusal cannot reject a replacement request to the same neighbor', () async {
    final old = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(old.link.toString());
    worker.advance(const Duration(minutes: 30));
    await host.actions.sync();
    final fresh = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(fresh.link.toString());
    await guest.actions.sync();
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.pendingPairs.single.refused, isNull);
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
  });

  test('a repeated pair keeps its queued confirmation ahead of the first visit', () async {
    const watchdog = Duration(seconds: 10);
    final guestRunner = _DialogueRunner(VisitSpeaker.guest);
    final hostRunner = _DialogueRunner(VisitSpeaker.host);
    guest.visitModel = guestRunner;
    host.visitModel = hostRunner;
    guest.restart();
    host.restart();
    await guest.actions.sync();
    await host.actions.sync();
    await pumpEventQueue();
    final guestId = guest.id;
    final hostId = host.id;
    final guestStore = await phoneStore(guest);
    final hostStore = await phoneStore(host);
    final startedAt = worker.now;

    // Here the visitor issues the code; its host is still awaiting confirmation.
    final invite = (await guest.actions.createInvite())!;
    await host.actions.acceptInvite(invite.link.toString());
    final originalPair = Map<String, Object?>.of(worker.mail[guestId]!.single);
    final guestAck = '/api/fish/v1/$guestId/mail/ack';
    var failedAcks = 0;
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == guestAck) {
        failedAcks++;
        throw http.ClientException('ACK request failed');
      }
    };
    addTearDown(() {
      worker.beforeRequest = null;
      guest.afterResponse = null;
      worker.rejectedMailStatus.remove(hostId);
    });
    await expectLater(guest.actions.sync(), _failsWith(SocialFailure.offline));
    worker.beforeRequest = null;
    expect(failedAcks, 1);
    expect(guest.state.neighbors.single.card.fishId, hostId);
    expect(host.state.neighbors, isEmpty);
    expect(host.state.pendingPairs.single.card.fishId, guestId);
    expect(guestStore.pendingMail(), hasLength(1));
    expect(worker.mail[guestId], [originalPair]);
    expect(worker.mail[hostId], isEmpty);

    // Observe the already constructed 503 response before retrying the poll.
    // Its preceding visit commit must have queued G0 after the confirmation.
    final rejected = Completer<void>();
    var rejectedPosts = 0;
    worker.rejectedMailStatus[hostId] = 503;
    guest.afterResponse = (request, response) async {
      if (request.method == 'POST' && request.url.path == '/api/fish/v1/$hostId/mail' && response.statusCode == 503) {
        rejectedPosts++;
        if (!rejected.isCompleted) rejected.complete();
      }
    };
    await guest.actions.sendVisit(hostId, gift: VisitGift.tea);
    await rejected.future.timeout(watchdog);
    final visit = guestStore.pendingVisits().single;
    final queued = guestStore.pendingMail();
    expect(visit.prefix, hasLength(1));
    expect(visit.realCount, 1);
    expect(queued, hasLength(2));
    expect(queued.first.visitKey, isNull);
    expect(queued.last.visitKey, visit.localKey);
    expect(rejectedPosts, 1);
    expect(guestRunner.calls, ['reply:0']);
    expect(hostRunner.calls, isEmpty);
    expect(worker.mail[hostId], isEmpty);

    guest.afterResponse = null;
    worker.rejectedMailStatus.remove(hostId);
    // sync enters the same ordered queue after the failed POST has settled.
    await guest.actions.sync();
    expect(guestStore.pendingMail(), isEmpty);
    expect(worker.mail[guestId], isEmpty);
    final recipient = await SocialIdentity.load(host.identity);
    final deliveredKinds = <String>[];
    for (final frame in worker.mail[hostId]!) {
      final mail = await openSocialMail(
        recipient,
        base64Url.decode(base64Url.normalize(frame['body']! as String)),
      );
      deliveredKinds.add(mail.kind);
    }
    final repliesBefore = worker.mailPosts[guestId] ?? 0;
    await host.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guestId);
    expect(host.state.pendingPairs, isEmpty);
    // Both frames were ACKed. G0 must have been admitted, not discarded while
    // this phone still had only its pending invitation.
    expect(worker.mail[hostId], isEmpty);
    expect(hostStore.visit('received.$guestId.${visit.id}'), isNotNull);
    expect(deliveredKinds, ['pair_ok', 'visit_open']);

    // Confirmation also returns this phone's card; the second POST is H0.
    await worker.untilMailPosts(guestId, repliesBefore + 2);
    await host.actions.sync();
    for (final (sender, receiver) in [(guest, host), (host, guest), (guest, host)]) {
      await syncReply(sender, receiver);
      await sender.actions.sync();
    }
    await host.actions.sync();
    await host.until((state) => state.postcards.isNotEmpty);
    await host.actions.sync();
    expect(guest.state.homecoming?.id, visit.id);
    expect(guest.state.postcards.single.id, visit.id);
    expect(host.state.postcards.single.id, 'received.$guestId.${visit.id}');
    expect(guestStore.visit(visit.localKey)!.realCount, 4);
    expect(hostStore.visit('received.$guestId.${visit.id}')!.realCount, 4);
    expect(guestStore.pendingVisits(), isEmpty);
    expect(hostStore.pendingVisits(), isEmpty);
    expect(guestStore.pendingMail(), isEmpty);
    expect(hostStore.pendingMail(), isEmpty);
    expect(guestRunner.calls, ['reply:0', 'reply:2', 'summary']);
    expect(hostRunner.calls, ['reply:1', 'reply:3', 'summary']);
    expect(guestRunner.oldRunCalls + hostRunner.oldRunCalls, 0);
    expect(worker.now, startedAt);
  });

  test('a replayed pair from a removed neighbor does not block later mail after an ACK failure', () async {
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    final originalPair = Map<String, Object?>.of(worker.mail[host.id]!.single);
    final hostAck = '/api/fish/v1/${host.id}/mail/ack';
    var failedAcks = 0;
    worker.beforeRequest = (request) async {
      if (request.method == 'POST' && request.url.path == hostAck) {
        failedAcks++;
        throw http.ClientException('ACK request failed');
      }
    };
    await expectLater(host.actions.sync(), _failsWith(SocialFailure.offline));
    worker.beforeRequest = null;
    final hostStore = await host.container.read(socialStoreProvider.future);
    expect(failedAcks, 1);
    expect(host.state.neighbors.single.card.fishId, guest.id);
    expect(hostStore.pendingMail().map((item) => item.fishId), [guest.id]);
    expect(worker.mail[host.id], [originalPair]);
    expect(worker.mail[guest.id], isEmpty);

    await host.actions.removeNeighbor(guest.id);
    expect(hostStore.neighborWire(guest.id), isNull);
    expect(hostStore.pendingMail(), isEmpty);

    // Queue the later request only after removal, so its reply cannot be sent
    // by the first drain of the retrying poll before the old pair is replayed.
    final other = _Phone(worker, '新邻居');
    addTearDown(other.dispose);
    await other.publish();
    final nextInvite = (await host.actions.createInvite())!;
    await other.actions.acceptInvite(nextInvite.link.toString());
    expect(worker.mail[host.id], hasLength(2));
    expect(worker.mail[host.id]!.first, originalPair);
    expect(hostStore.pendingMail(), isEmpty);

    var replayAcks = 0;
    final sentTo = <String>[];
    worker.beforeRequest = (request) async {
      if (request.method != 'POST') return;
      if (request.url.path == hostAck) {
        replayAcks++;
        final pending = hostStore.pendingMail();
        expect(pending.map((item) => item.fishId), [guest.id, other.id]);
        expect(pending.first.id, lessThan(pending.last.id));
        expect(hostStore.neighborWire(guest.id), isNull);
        expect(hostStore.neighborWire(other.id), isNotNull);
      } else if (request.url.path.endsWith('/mail')) {
        sentTo.add(request.url.pathSegments[3]);
      }
    };
    await host.actions.sync();
    worker.beforeRequest = null;
    expect(replayAcks, 1);
    expect(sentTo, [other.id]);
    expect(hostStore.pendingMail(), isEmpty);
    expect(worker.mail[host.id], isEmpty);
    expect(worker.mail[guest.id], isEmpty);
    expect(worker.mail[other.id], hasLength(1));
    await other.actions.sync();
    expect(other.state.pendingPairs, isEmpty);
    expect(other.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.single.card.fishId, other.id);
  });

  test('a duplicate accepted request keeps the confirmation outcome after both phones restart', () async {
    worker.duplicateNextPostFor = host.id;
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    host.restart();
    guest.restart();
    await host.actions.sync();
    await guest.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guest.id);
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(guest.state.pendingPairs, isEmpty);
  });

  test('one code pairs several phones while it lasts', () async {
    final other = _Phone(worker, '先来的邻居');
    addTearDown(other.dispose);
    await other.publish();
    final invite = (await host.actions.createInvite())!;
    await other.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await other.actions.sync();
    await guest.actions.acceptInvite(invite.link.toString());
    await host.actions.sync();
    await guest.actions.sync();
    expect(other.state.neighbors.single.card.fishId, host.id);
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(guest.state.pendingPairs, isEmpty);
    expect(host.state.neighbors.map((n) => n.card.fishId), unorderedEquals([other.id, guest.id]));
  });

  test('an unissued token produces an invalid refusal that can be dismissed', () async {
    final invite = (await host.actions.createInvite())!;
    final parts = invite.link.fragment.split('.');
    final token = base64Url.decode(base64Url.normalize(parts[4]));
    token[0] ^= 1;
    parts[4] = encodeSocialBase64(token);
    final unknown = invite.link.replace(fragment: parts.join('.'));
    await guest.actions.acceptInvite(unknown.toString());
    await host.actions.sync();
    await guest.actions.sync();
    expect(host.state.neighbors, isEmpty);
    expect(guest.state.neighbors, isEmpty);
    expect(guest.state.pendingPairs.single.refused, SocialFailure.inviteInvalid);
    await guest.actions.dismissPendingPair(host.id);
    expect(guest.state.pendingPairs, isEmpty);
  });

  test('sync does not send a pending pair that expires while retrying its hosted card', () async {
    final invite = (await host.actions.createInvite())!;
    worker.loseNextPostResponseFor = host.id;
    await expectLater(guest.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.offline));
    final sentAt = guest.state.pendingPairs.single.sentAt;
    worker.beforeRequest = (request) async {
      if (request.method == 'PUT' && request.url.path == '/api/fish/v1/${guest.id}/card') {
        throw http.ClientException('Card publish response lost');
      }
    };
    await expectLater(guest.actions.publishCard(guest.state.card!), _failsWith(SocialFailure.offline));
    final entered = Completer<void>();
    final release = Completer<void>();
    worker.beforeRequest = (request) async {
      if (request.method == 'PUT' && request.url.path == '/api/fish/v1/${guest.id}/card') {
        entered.complete();
        await release.future;
        throw http.ClientException('Still offline');
      }
    };
    worker.now = sentAt.add(SocialStore.pendingPairLifetime).subtract(const Duration(milliseconds: 1));
    final originalFrames = worker.mail[host.id]!.length;
    final syncing = guest.actions.sync();
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      worker.advance(const Duration(milliseconds: 1));
    } finally {
      release.complete();
    }
    await expectLater(syncing, _failsWith(SocialFailure.offline));
    expect(worker.mail[host.id]!.length, originalFrames);
    expect(guest.state.pendingPairs, isEmpty);
    expect(guest.state.neighbors, isEmpty);
  });

  test('a pending request expires at twenty-four hours and ignores its delayed confirmation', () async {
    final invite = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(invite.link.toString());
    final sentAt = guest.state.pendingPairs.single.sentAt;
    await host.actions.sync();
    final delayed = worker.mail[guest.id]!.toList();
    worker.mail[guest.id]!.clear();
    worker.advance(const Duration(hours: 23, minutes: 59, seconds: 59));
    await guest.actions.sync();
    expect(guest.state.pendingPairs.single.sentAt, sentAt);
    await guest.actions.acceptInvite(invite.link.toString());
    expect(guest.state.pendingPairs.single.sentAt, sentAt);
    expect(worker.mail[host.id], isEmpty);
    worker.advance(const Duration(seconds: 1));
    await guest.actions.sync();
    expect(guest.state.pendingPairs, isEmpty);
    worker.mail[guest.id]!.addAll(delayed);
    await guest.actions.sync();
    expect(guest.state.neighbors, isEmpty);
    guest.restart();
    await guest.actions.sync();
    expect(guest.state.pendingPairs, isEmpty);
  });

  test('friends pair by pasting an invitation in ASCII square brackets', () async {
    final invite = (await host.actions.createInvite())!;
    final pending = await guest.actions.acceptInvite('结契码：[${invite.link}]');
    expect(pending?.card.fishId, host.id);
    await host.actions.sync();
    await guest.actions.sync();
    expect(host.state.neighbors.single.card.fishId, guest.id);
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(guest.state.pendingPairs, isEmpty);
  });

  test('an accepted pair POST with a lost response recovers after a restart', () async {
    final invite = (await host.actions.createInvite())!;
    worker.loseNextPostResponseFor = host.id;
    await expectLater(guest.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.offline));
    expect(guest.state.neighbors, isEmpty);
    guest.restart();
    await guest.actions.sync();
    await host.actions.sync();
    await guest.actions.sync();
    expect(guest.state.neighbors.single.card.fishId, host.id);
    expect(host.state.neighbors.single.card.fishId, guest.id);
    await guest.actions.removeNeighbor(host.id);
    await expectLater(guest.actions.acceptInvite(invite.link.toString()), _failsWith(SocialFailure.inviteUsed));
  });

  test('draft variants, privacy refusal and saved preferences cross the controller boundary', () async {
    final original = worker.cards[guest.id]!.toList();
    final initialVariant = guest.drafter.variants.single;
    await guest.actions.draftCard();
    expect(guest.drafter.variants.last, initialVariant + 1);
    final draft = guest.state.draft!;
    for (final private in [
      '邮箱 river@example.org',
      '电话 13800000000',
      '电话 +1 (202) 555-0186',
      '相册 /storage/emulated/0/Pictures/me.jpg',
      '文档 /Users/river/private.txt',
    ]) {
      await expectLater(
        guest.actions.publishCard(draft.copyWith(publicPersona: private)),
        _failsWith(SocialFailure.privateText),
      );
    }
    expect(worker.cards[guest.id], original);
    await expectLater(guest.actions.acceptInvite('no invitation'), _failsWith(SocialFailure.inviteInvalid));
    await guest.actions.setPace(const SocialPace(pace: VisitPace.custom, customDays: 4, perNeighborDailyCap: null));
    await guest.actions.setSharePulse(false);
    guest.restart();
    await guest.actions.sync();
    expect(guest.state.sharePulse, isFalse);
    expect(guest.state.pace.pace, VisitPace.custom);
    expect(guest.state.pace.customDays, 4);
    expect(guest.state.pace.perNeighborDailyCap, isNull);
  });

  test('blocking survives restart and ignores a genuine pair frame with a fresh token', () async {
    await pair();
    await host.actions.removeNeighbor(guest.id, block: true);
    await guest.actions.removeNeighbor(host.id);
    host.restart();
    await host.actions.sync();
    final fresh = (await host.actions.createInvite())!;
    await guest.actions.acceptInvite(fresh.link.toString());
    await host.actions.sync();
    expect(host.state.neighbors, isEmpty);
    expect(worker.mail[host.id], isEmpty);
  });

  test('heartbeat is anonymous, consults persisted cadence and stops while sharing is disabled', () async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Future<OceanPulse?> openRoom() async {
      final sub = guest.container.listen(oceanPulseProvider, (_, _) {});
      try {
        return await guest.container.read(oceanPulseProvider.future).timeout(const Duration(seconds: 10));
      } finally {
        sub.close();
        await guest.container.pump();
      }
    }

    // A failed POST may have arrived, so reopening must not send another.
    worker.offlinePulse = true;
    expect(await openRoom(), isNull);
    worker.offlinePulse = false;
    guest.restart();
    await guest.actions.sync();
    worker.advance(const Duration(seconds: 179));
    expect((await openRoom())?.online, 2);
    worker.advance(const Duration(seconds: 1));
    expect((await openRoom())?.today, 2);
    expect(worker.pulseMethods, ['POST', 'GET', 'POST']);

    worker.advance(const Duration(minutes: 5));
    await guest.actions.setSharePulse(false);
    expect(await openRoom(), isNull);
    await guest.actions.setHidden(true);
    await guest.actions.setSharePulse(true);
    expect(await openRoom(), isNull);
    expect(worker.pulseMethods, hasLength(3));
    await guest.actions.setHidden(false);
    expect((await openRoom())?.online, 2);
    expect(worker.pulseMethods, ['POST', 'GET', 'POST', 'POST']);

    // The room was closed by openRoom(). The date jumps six hours while one
    // real second passes. Wall-only admission would grant an immediate POST.
    worker.now = worker.now.add(const Duration(hours: 6));
    worker.elapsed += const Duration(seconds: 1);
    expect((await openRoom())?.online, 2);
    worker.advance(const Duration(seconds: 179));
    expect((await openRoom())?.online, 2);
    expect(worker.pulseMethods, ['POST', 'GET', 'POST', 'POST', 'GET', 'POST']);
  });

  test('leaving foreground clears a watched pulse; closing the room cancels its next refresh', () async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final cleared = Completer<void>();
    final sub = guest.container.listen(oceanPulseProvider, (_, next) {
      if (next.hasValue && next.value == null && !cleared.isCompleted) cleared.complete();
    });
    try {
      expect((await guest.container.read(oceanPulseProvider.future))?.online, 2);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await cleared.future.timeout(const Duration(seconds: 10));
      expect(worker.pulseMethods, ['POST']);
    } finally {
      sub.close();
      await guest.container.pump();
      worker.advance(const Duration(minutes: 5));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await guest.actions.sync();
    expect(worker.pulseMethods, ['POST']);
  });

  test('an empty inbox does not rebuild the room on repeated polls', () async {
    final before = guest.state;
    var updates = 0;
    final subscription = guest.container.listen(companionSocialProvider, (_, _) => updates++);
    addTearDown(subscription.close);
    for (var i = 0; i < 10; i++) {
      await guest.actions.sync();
    }
    expect(updates, 0);
    expect(identical(guest.state.neighbors, before.neighbors), isTrue);
    expect(identical(guest.state.postcards, before.postcards), isTrue);
  });

  for (final interruption in ['role change', 'remove neighbor', 'restart']) {
    test('an active model is cancelled on $interruption without changing a later visit', () async {
      await pair();
      final model = DelayedVisitModel();
      guest.runner.delegate = model.runner;
      await guest.actions.sendVisit(host.id, gift: VisitGift.shell);
      await model.started.future.timeout(const Duration(seconds: 5));
      switch (interruption) {
        case 'role change':
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('companion_identity_owner', 'next-companion');
          guest.container.read(socialRosterChangeProvider.notifier).changed();
          await guest.actions.sync();
        case 'remove neighbor':
          await guest.actions.removeNeighbor(host.id);
        case 'restart':
          guest.restart();
          await guest.actions.sync();
      }
      await Future<void>.delayed(Duration.zero);
      expect(model.cancelled, isTrue);
      expect(guest.state.outing, isNull);
      if (interruption == 'role change') {
        expect(guest.state.card, isNull);
        await guest.publish();
      }

      guest.runner.delegate = null;
      if (interruption != 'remove neighbor') {
        await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
        await guest.waitStarted.future.timeout(const Duration(seconds: 5));
      }
      // Even a transport that finishes late must not publish its interrupted report.
      model.reply.complete('{"late":true}');
      await Future<void>.delayed(Duration.zero);
      expect(model.calls, 1);
      expect(guest.state.postcards, isEmpty);
      expect(guest.state.visitFailure, isNull);
      if (interruption != 'remove neighbor') {
        expect(guest.state.outing?.gift, VisitGift.tea);
        guest.finishWait.complete();
        await guest.until((state) => state.homecoming != null);
        expect(guest.state.postcards, hasLength(1));
      } else {
        await host.actions.sync();
        expect(host.state.postcards, isEmpty);
      }
    });
  }

  test('a late transport failure cannot clear the next visit cancellation signal', () async {
    await pair();
    final previous = DelayedVisitModel();
    guest.runner.delegate = previous.runner;
    await guest.actions.sendVisit(host.id, gift: VisitGift.shell);
    await previous.started.future.timeout(const Duration(seconds: 5));
    guest.container.read(socialRosterChangeProvider.notifier).changed();
    await guest.actions.sync();
    final current = DelayedVisitModel();
    guest.runner.delegate = current.runner;
    await guest.actions.sendVisit(host.id, gift: VisitGift.tea);
    await current.started.future.timeout(const Duration(seconds: 5));

    previous.reply.completeError(StateError('late transport failure'));
    await Future<void>.delayed(Duration.zero);
    expect(previous.cancelled, isTrue);
    expect(current.cancelled, isFalse);
    expect(guest.state.outing?.gift, VisitGift.tea);
    expect(guest.state.visitFailure, isNull);
    await guest.actions.removeNeighbor(host.id);
    await Future<void>.delayed(Duration.zero);
    expect(current.cancelled, isTrue);
    current.reply.complete('{"late":true}');
    await Future<void>.delayed(Duration.zero);
    expect(guest.state.outing, isNull);
    expect(guest.state.visitFailure, isNull);
    expect(guest.state.postcards, isEmpty);
    await host.actions.sync();
    expect(host.state.postcards, isEmpty);
  });

  test('an unfinished visit produces no postcard after the visitor restarts', () async {
    await pair();
    await guest.actions.sendVisit(host.id, gift: VisitGift.shell);
    await guest.waitStarted.future;
    final oldWait = guest.finishWait;
    guest.restart();
    oldWait.complete();
    await guest.actions.sync();
    await host.actions.sync();
    expect(guest.state.outing, isNull);
    expect(guest.state.homecoming, isNull);
    expect(guest.state.postcards, isEmpty);
    expect(guest.state.neighbors.single.visitsToday, 0);
    expect(host.state.postcards, isEmpty);
  });
}
