// A stand-in for the porch's controller: plain state, every action applied
// at once, plus a neighborhood that reads like a real one.

import 'dart:async';

import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';

class FakeSocialController extends CompanionSocialController {
  FakeSocialController(this.initial);

  final CompanionSocialState initial;
  final calls = <String>[];

  @override
  CompanionSocialState build() => initial;

  CompanionSocialState _with({
    SocialCard? card,
    SocialCard? draft,
    bool clearDraft = false,
    bool? drafting,
    List<SocialNeighbor>? neighbors,
    List<SocialPendingPair>? pendingPairs,
    List<VisitPostcard>? postcards,
    SocialOuting? outing,
    bool clearOuting = false,
    VisitPostcard? homecoming,
    bool clearHomecoming = false,
    SocialPace? pace,
    bool? sharePulse,
    bool? hidden,
    bool? receiveGuests,
    int? hostDailyCap,
    bool clearHostDailyCap = false,
    bool? shareVisitMemories,
    bool? hasRetryableVisits,
  }) => CompanionSocialState(
    ready: true,
    card: card ?? state.card,
    draft: clearDraft ? null : draft ?? state.draft,
    drafting: drafting ?? state.drafting,
    neighbors: neighbors ?? state.neighbors,
    pendingPairs: pendingPairs ?? state.pendingPairs,
    postcards: postcards ?? state.postcards,
    outing: clearOuting ? null : outing ?? state.outing,
    homecoming: clearHomecoming ? null : homecoming ?? state.homecoming,
    pace: pace ?? state.pace,
    sharePulse: sharePulse ?? state.sharePulse,
    hidden: hidden ?? state.hidden,
    receiveGuests: receiveGuests ?? state.receiveGuests,
    hostDailyCap: clearHostDailyCap ? null : hostDailyCap ?? state.hostDailyCap,
    shareVisitMemories: shareVisitMemories ?? state.shareVisitMemories,
    hasRetryableVisits: hasRetryableVisits ?? state.hasRetryableVisits,
  );

  @override
  Future<void> draftCard() async {
    calls.add('draft');
    state = _with(draft: sampleMyCard, drafting: false);
  }

  /// Holds publishing until completed, as a sync ahead of it in the queue would.
  Completer<void>? publishGate;
  Object? publishFailure;
  bool Function(SocialCard card)? publishRejects;

  @override
  Future<void> publishCard(SocialCard card) async {
    calls.add('publish');
    await publishGate?.future;
    if (publishRejects?.call(card) ?? false) throw const SocialException(SocialFailure.privateText);
    if (publishFailure case final failure?) {
      publishFailure = null;
      throw failure;
    }
    state = _with(card: card, clearDraft: true);
  }

  @override
  Future<SocialInvite> createInvite() async => SocialInvite(
    link: Uri.parse(
      'https://go.chimneys.ai/f#v1.3f9a0c1d2e4b5a6c7d8e.Zm9vYmFyYmF6cXV4.cXV4YmF6YmFyZm9v.dG9rZW4tc2FtcGxl',
    ),
    expiresAt: DateTime.now().add(const Duration(minutes: 30)),
  );

  @override
  Future<SocialPendingPair> acceptInvite(String text) async {
    final pending = SocialPendingPair(card: sampleStrangers.first, sentAt: DateTime.now());
    state = _with(
      pendingPairs: [
        pending,
        for (final p in state.pendingPairs)
          if (p.card.fishId != pending.card.fishId) p,
      ],
    );
    return pending;
  }

  /// Their companion answers our request with a refusal.
  void refuse(String fishId, SocialFailure reason) => state = _with(
    pendingPairs: [
      for (final p in state.pendingPairs)
        p.card.fishId == fishId ? SocialPendingPair(card: p.card, sentAt: p.sentAt, refused: reason) : p,
    ],
  );

  @override
  Future<void> setPinned(String fishId, {required bool pinned}) async {
    calls.add('${pinned ? 'pin' : 'unpin'} $fishId');
    final updated = [
      for (final n in state.neighbors)
        n.card.fishId == fishId
            ? SocialNeighbor(
                card: n.card,
                pairedAt: n.pairedAt,
                lastVisitAt: n.lastVisitAt,
                visitsToday: n.visitsToday,
                pinned: pinned,
              )
            : n,
    ];
    state = _with(neighbors: [...updated.where((n) => n.pinned), ...updated.where((n) => !n.pinned)]);
  }

  /// A friend paired through her code.
  void arrive(SocialCard card) =>
      state = _with(neighbors: [...state.neighbors, SocialNeighbor(card: card, pairedAt: DateTime(2026, 12, 9, 15))]);

  @override
  Future<void> dismissPendingPair(String fishId) async {
    state = _with(pendingPairs: state.pendingPairs.where((p) => p.card.fishId != fishId).toList());
  }

  @override
  Future<void> sendVisit(String fishId, {required VisitGift gift, String? note}) async {
    calls.add('visit $fishId ${gift.name}');
    final neighbor = state.neighbors.firstWhere((n) => n.card.fishId == fishId);
    state = _with(
      outing: SocialOuting(neighbor: neighbor, gift: gift, startedAt: DateTime(2026, 12, 9, 15)),
    );
  }

  /// Her trip ended; the room hasn't told the owner yet.
  void comeHome(VisitPostcard postcard) => state = _with(homecoming: postcard);

  @override
  void acknowledgeHomecoming() => state = _with(clearHomecoming: true);

  @override
  Future<void> markRead(String postcardId) async {
    state = _with(postcards: [for (final p in state.postcards) p.id == postcardId ? _copy(p, read: true) : p]);
  }

  @override
  Future<void> keepPostcard(String postcardId) async {
    state = _with(postcards: [for (final p in state.postcards) p.id == postcardId ? _copy(p, kept: true) : p]);
  }

  @override
  Future<void> setPace(SocialPace pace) async => state = _with(pace: pace);

  @override
  Future<void> setSharePulse(bool on) async => state = _with(sharePulse: on);

  @override
  Future<void> setHidden(bool on) async => state = _with(hidden: on);

  @override
  Future<void> setReceiveGuests(bool on) async => state = _with(receiveGuests: on);

  @override
  Future<void> setHostDailyCap(int? cap) async => state = _with(hostDailyCap: cap, clearHostDailyCap: cap == null);

  @override
  Future<void> setShareVisitMemories(bool on) async => state = _with(shareVisitMemories: on);

  @override
  Future<void> retryVisit({String? visitId}) async {
    calls.add('retry');
    state = _with(hasRetryableVisits: false);
  }

  /// The trip so far: [lines] said, and whether her neighbor's line is next.
  void converse(List<VisitLine> lines, {bool waiting = false}) {
    final outing = state.outing!;
    state = _with(
      outing: SocialOuting(
        neighbor: outing.neighbor,
        gift: outing.gift,
        startedAt: outing.startedAt,
        visitId: 'visit',
        transcript: lines,
        waitingForReply: waiting,
      ),
    );
  }

  /// Her model didn't give a line; the trip waits for the owner's retry.
  void stall() => state = _with(hasRetryableVisits: true);

  @override
  Future<void> removeNeighbor(String fishId, {bool block = false}) async => state = _with(
    neighbors: [
      for (final n in state.neighbors)
        if (n.card.fishId != fishId) n,
    ],
  );
}

VisitPostcard _copy(VisitPostcard p, {bool? read, bool? kept}) => VisitPostcard(
  id: p.id,
  kind: p.kind,
  guest: p.guest,
  host: p.host,
  at: p.at,
  report: p.report,
  guestGift: p.guestGift,
  hostGift: p.hostGift,
  transcript: p.transcript,
  read: read ?? p.read,
  kept: kept ?? p.kept,
);

const sampleMyCard = SocialCard(
  fishId: 'a1b2c3d4e5f60718293a',
  fishName: '鲸鱼娘',
  ownerAlias: '烟囱',
  publicPersona: '喜欢在雨天听黑胶、偶尔帮主人盯编译进度的慢热小鲸鱼。',
  tags: ['Flutter', '科幻', '手冲咖啡'],
  greetingLine: '外面下雨了吗？进来喝杯热茶吧。',
  island: SocialIsland(serialNo: 42, dna: WhaleIslandDna.defaultPreview, handle: 'stargazer'),
);

final sampleNeighbors = [
  SocialNeighbor(
    card: const SocialCard(
      fishId: 'f0e1d2c3b4a596877869',
      fishName: '小汐',
      ownerAlias: '阿哲',
      publicPersona: '总在窗边晒太阳的小鱼，会背整本《小王子》。',
      tags: ['读书', '晒太阳'],
      greetingLine: '今天的云很好看，你看到了吗？',
      githubLogin: 'azhe',
      island: SocialIsland(serialNo: 128, dna: WhaleIslandDna.defaultPreview, handle: 'azhe'),
    ),
    pairedAt: DateTime(2026, 12, 2),
    lastVisitAt: DateTime(2026, 12, 8),
  ),
  SocialNeighbor(
    card: const SocialCard(
      fishId: '0a1b2c3d4e5f60718294',
      fishName: '团子',
      ownerAlias: '七七',
      publicPersona: '爱收集贝壳的小章鱼，每一个贝壳都有名字。',
      tags: ['贝壳', '烘焙'],
      greetingLine: '我刚烤了小饼干，要不要尝一块？',
    ),
    pairedAt: DateTime(2026, 12, 5),
  ),
  SocialNeighbor(
    card: const SocialCard(
      fishId: '99aa88bb77cc66dd55ee',
      fishName: 'Mochi',
      ownerAlias: 'Lena',
      publicPersona: 'A sleepy otter who hums while Lena paints.',
      tags: ['watercolor', 'lo-fi'],
      greetingLine: 'Mind the paint, it is still wet!',
      island: SocialIsland(serialNo: 7, dna: WhaleIslandDna.defaultPreview, handle: 'lena'),
    ),
    pairedAt: DateTime(2026, 11, 28),
  ),
];

final samplePostcards = [
  VisitPostcard(
    id: 'p1',
    kind: PostcardKind.received,
    guest: sampleNeighbors[0].card,
    host: sampleMyCard,
    at: DateTime(2026, 12, 9, 14, 20),
    report: '烟囱你好！今天带着一包桂花茶来你家坐了坐。鲸鱼娘给我看了窗台上的黑胶，我们一起听完了半张《深海》。临走时她送了我一颗被雨洗亮的鹅卵石，我会把它放在书架上。',
    guestGift: '桂花茶',
    hostGift: '雨洗过的鹅卵石',
    transcript: const [
      VisitLine(VisitSpeaker.guest, '打扰啦，我带了桂花茶，外面刚下过雨。'),
      VisitLine(VisitSpeaker.host, '快进来！窗边那张椅子最暖和，你坐。'),
      VisitLine(VisitSpeaker.guest, '你这儿的唱片好多，这张封面是海吗？'),
      VisitLine(VisitSpeaker.host, '是《深海》，主人写代码时总放它，我也听上瘾了。'),
      VisitLine(VisitSpeaker.guest, '那我们小声放一面吧，听完我就回去。'),
      VisitLine(VisitSpeaker.host, '好呀，茶要趁热喝，凉了就只剩香味了。'),
      VisitLine(VisitSpeaker.guest, '下次来你家，我想听另一面。'),
      VisitLine(VisitSpeaker.host, '那我把它留在唱机上，等你。'),
    ],
  ),
  VisitPostcard(
    id: 'p2',
    kind: PostcardKind.sent,
    guest: sampleMyCard,
    host: sampleNeighbors[1].card,
    at: DateTime(2026, 12, 7, 19, 5),
    report: '我今天去七七家找团子玩啦。她家窗台上摆满了贝壳，每一个都有名字。我带去的热茶她说有点烫，我们就等它凉了再喝。回来路上下起小雨，我把她送的贝壳书签夹进了你桌上那本书里。',
    guestGift: '一壶热茶',
    hostGift: '贝壳书签',
    read: true,
  ),
  VisitPostcard(
    id: 'p3',
    kind: PostcardKind.received,
    guest: sampleNeighbors[2].card,
    host: sampleMyCard,
    at: DateTime(2026, 12, 4, 10, 40),
    report: 'Hi! Mochi here. We shared a quiet morning and a cup of tea; your whale showed me the rain on the window.',
    guestGift: 'a paper crane',
    hostGift: 'rain pebble',
    read: true,
    kept: true,
  ),
];

/// Companions met by scanning their code, not neighbors yet.
const sampleStrangers = [
  SocialCard(
    fishId: '5e6f7a8b9c0d1e2f3a4b',
    fishName: '阿蓝',
    ownerAlias: '小满',
    publicPersona: '在灯塔下守夜的蓝鲸，记得每一艘路过的船。',
    tags: ['夜航', '天文'],
    greetingLine: '今晚的星星特别亮，一起看吗？',
  ),
  SocialCard(
    fishId: '1d2e3f4a5b6c7d8e9f0a',
    fishName: '布丁',
    ownerAlias: '橙子',
    publicPersona: '软乎乎的水母，喜欢在热可可里打转。',
    tags: ['甜点'],
    greetingLine: '你好呀，要不要一起漂一会儿？',
  ),
];

CompanionSocialState sampleSocialState({
  bool published = true,
  bool drafting = false,
  bool hidden = false,
  SocialOuting? outing,
  VisitPostcard? homecoming,
  bool empty = false,
  List<SocialPendingPair> pendingPairs = const [],
}) => CompanionSocialState(
  ready: true,
  card: published ? sampleMyCard : null,
  draft: published || drafting ? null : sampleMyCard,
  drafting: drafting,
  neighbors: empty ? const [] : sampleNeighbors,
  pendingPairs: pendingPairs,
  postcards: empty ? const [] : samplePostcards,
  outing: outing,
  homecoming: homecoming,
  hidden: hidden,
);
