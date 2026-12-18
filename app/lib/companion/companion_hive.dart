// The person's voice in the hive: the rooms she opened for them, or keeps an eye on because
// they asked. What happens there becomes a line of hers once (companion_hive_news.dart says
// what counts), when somebody hears it: not at night, not while she has been asked to keep
// quiet, not while the person has the hive before them. Until then it is kept, also over a
// restart, and her next reply brings it up.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../state/agent_backend_state.dart' show agentBackendsConnectionProvider;
import '../state/hive_front_state.dart';
import '../state/hive_state.dart';
import '../state/hosts_state.dart';
import 'companion_agent.dart';
import 'companion_hive_news.dart';
import 'companion_initiative.dart' show companionNightKey;
import 'companion_initiative_owner.dart' show companionInitiativeEnabledProvider;
import 'companion_reply.dart' show companionWithoutMarks;
import 'social/social_model_transport.dart' show socialModel;

/// The present; a test sets it.
final companionHiveNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

@immutable
class CompanionHiveRoom {
  const CompanionHiveRoom({
    required this.id,
    required this.host,
    required this.device,
    required this.title,
    required this.agents,
    required this.last,
    this.source,
    this.watched = true,
    this.finished = false,
    this.told = const [],
    this.waiting = const [],
  });

  final String id;
  final HostRef host;

  /// What people call the device it is on.
  final String device;
  final String title;
  final List<({String agent, String name})> agents;

  /// When something last happened there, as far as is known (milliseconds).
  final int last;

  /// What the person said that made her open it; null for one she was asked to watch.
  final String? source;
  final bool watched;
  final bool finished;

  /// Keys of news the person knows.
  final List<String> told;

  /// News the person has not heard.
  final List<CompanionHiveNews> waiting;

  /// A finished room may get more to do for a while; Hosts forget quiet rooms after a month.
  bool followed(int now) => watched && now - last < (finished ? 1 : 30) * Duration.millisecondsPerDay;

  CompanionHiveRoom copyWith({
    String? title,
    int? last,
    bool? watched,
    bool? finished,
    List<String>? told,
    List<CompanionHiveNews>? waiting,
  }) => CompanionHiveRoom(
    id: id,
    host: host,
    device: device,
    title: title ?? this.title,
    agents: agents,
    last: last ?? this.last,
    source: source,
    watched: watched ?? this.watched,
    finished: finished ?? this.finished,
    told: told ?? this.told,
    waiting: waiting ?? this.waiting,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'host': host.encode(),
    'device': device,
    'title': title,
    'agents': [
      for (final (:agent, :name) in agents) {'agent': agent, 'name': name},
    ],
    'last': last,
    'source': ?source,
    'watched': watched,
    'finished': finished,
    'told': told,
    'waiting': [for (final news in waiting) news.toJson()],
  };

  factory CompanionHiveRoom.fromJson(Map<String, Object?> json) => CompanionHiveRoom(
    id: json['id']! as String,
    host: HostRef.decode(json['host'] as String?),
    device: json['device']! as String,
    title: json['title']! as String,
    agents: [
      for (final agent in (json['agents']! as List).cast<Map<String, Object?>>())
        (agent: agent['agent']! as String, name: agent['name']! as String),
    ],
    last: json['last']! as int,
    source: json['source'] as String?,
    watched: json['watched']! as bool,
    finished: json['finished']! as bool,
    told: (json['told']! as List).cast<String>(),
    waiting: [
      for (final news in (json['waiting']! as List).cast<Map<String, Object?>>()) CompanionHiveNews.fromJson(news),
    ],
  );
}

@immutable
class CompanionHiveState {
  const CompanionHiveState({this.rooms = const [], this.card});

  /// In the order she came to them.
  final List<CompanionHiveRoom> rooms;

  /// The room she speaks of now; a new record each time she does.
  final ({String room, int at})? card;

  CompanionHiveRoom? room(String id) => rooms.where((room) => room.id == id).firstOrNull;
}

class CompanionHive extends Notifier<CompanionHiveState> {
  static const _key = 'companion_hive_rooms', _most = 40;

  late Future<void> _loaded;
  ProviderSubscription<Object>? _sources;
  Timer? _soon, _later;
  DateTime? _lookedAt;

  /// Lines found for news that could not be said at once.
  final _lines = <(String, String), String>{};

  /// How much of a log had been read, and when. One arrives in pieces, so a room is judged
  /// only once a moment has brought nothing more; null count: it has all been read.
  final _read = Expando<({int? count, DateTime at})>();

  /// Hosts that had their time to say who is there; an older one never does.
  final _met = Expando<bool>();
  bool _telling = false;
  DateTime? _spokeAt;

  DateTime get _now => ref.read(companionHiveNowProvider)();

  /// She who speaks, as long as a window of hers is open.
  CompanionAgent? _agent;
  void attend(CompanionAgent agent) => _agent = agent;

  @override
  CompanionHiveState build() {
    ref.listen(hiveFrontProvider, (_, _) => _check());
    // Nobody to tell and nothing that shows them: the rooms are read again when she is back.
    var followed = false;
    ref.onCancel(() {
      followed = _sources != null;
      _rest();
    });
    ref.onResume(() {
      _resting = false;
      // Not here: a page may be in the middle of building.
      if (followed) _soon ??= Timer(const Duration(milliseconds: 1500), _check);
    });
    ref.onDispose(_rest);
    _loaded = _load();
    return const CompanionHiveState();
  }

  Future<void> _load() async {
    try {
      final kept = (await SharedPreferences.getInstance()).getString(_key);
      if (kept == null || !ref.mounted) return;
      state = CompanionHiveState(
        rooms: [for (final room in (jsonDecode(kept) as List).cast<Map<String, Object?>>()) CompanionHiveRoom.fromJson(room)],
      );
      _check();
    } on Object catch (error) {
      // Without it she only forgets which rooms she was watching.
      debugPrint('Companion hive: what was kept cannot be read (${error.runtimeType})');
    }
  }

  void _set(List<CompanionHiveRoom> rooms, {String? card}) {
    state = CompanionHiveState(
      rooms: rooms.length > _most ? rooms.sublist(rooms.length - _most) : rooms,
      card: card == null ? state.card : (room: card, at: _now.microsecondsSinceEpoch),
    );
    final kept = jsonEncode([for (final room in state.rooms) room.toJson()]);
    unawaited(
      SharedPreferences.getInstance().then((prefs) => prefs.setString(_key, kept)).then((_) {}, onError: (Object _) {}),
    );
  }

  void _change(String id, CompanionHiveRoom Function(CompanionHiveRoom) change, {String? card}) =>
      _set([for (final room in state.rooms) room.id == id ? change(room) : room], card: card);

  // ── following ──────────────────────────────────────────────────────────────

  bool _resting = false;

  void _rest() {
    _resting = true;
    _soon?.cancel();
    _later?.cancel();
    _soon = _later = null;
    _sources?.close();
    _sources = null;
  }

  /// Follows the hive while there is something to hear, and no longer.
  void _follow() {
    final now = _now, at = now.millisecondsSinceEpoch;
    final looking = _lookedAt != null && now.difference(_lookedAt!) < const Duration(minutes: 2);
    if (looking || state.rooms.any((room) => room.followed(at))) {
      _sources ??= ref.listen(hiveSourcesProvider, (_, _) => _soon ??= Timer(const Duration(milliseconds: 1500), _check));
    } else {
      _sources?.close();
      _sources = null;
    }
    // Some things become true without anything happening, and some wait for a good moment.
    _later?.cancel();
    _later = looking || state.rooms.any((room) => room.followed(at) && (!room.finished || room.waiting.isNotEmpty))
        ? Timer(const Duration(seconds: 15), _check)
        : null;
  }

  void _check() {
    if (_resting) return;
    _soon?.cancel();
    _soon = null;
    _follow();
    if (_sources == null) return;
    _refresh();
    unawaited(_tell());
  }

  bool _whole(RoomLog log) {
    final before = _read[log], count = log.all.length, now = _now;
    if (before != null && before.count == null) return true;
    final whole = before?.count == count && now.difference(before!.at) >= const Duration(seconds: 1);
    if (whole) {
      _read[log] = (count: null, at: now);
    } else {
      if (before?.count != count) _read[log] = (count: count, at: now);
      _soon ??= Timer(const Duration(milliseconds: 1500), _check);
    }
    return whole;
  }

  /// Looks now, not in a moment.
  @visibleForTesting
  Future<void> check() async {
    await _loaded;
    _check();
  }

  HiveModel get _model => HiveModel.of(ref.read(hiveSourcesProvider));

  String? get _front {
    final life = WidgetsBinding.instance.lifecycleState;
    return life == null || life == AppLifecycleState.resumed ? ref.read(hiveFrontProvider) : null;
  }

  /// Brings what is known of her rooms up to date.
  void _refresh() {
    final model = _model, now = _now.millisecondsSinceEpoch, front = _front;
    var changed = false;
    final rooms = [
      for (final room in state.rooms)
        if (room.followed(now) ? model.room(room.id) : null case final live? when _whole(live.log))
          () {
            final news = companionHiveNews(live, model, now), keys = {for (final each in news) each.key};
            final seen = front == '' || front == room.id;
            final told = [
              // A member that waits again later is news again; everything else has a key of its own.
              for (final key in room.told)
                if (!key.startsWith('held:') || keys.contains(key)) key,
              if (seen)
                for (final key in keys)
                  if (!room.told.contains(key)) key,
            ];
            final next = room.copyWith(
              title: live.view.title,
              last: live.last,
              finished: news.any((each) => each.kind == CompanionHiveNewsKind.done),
              told: told.length > 60 ? told.sublist(told.length - 60) : told,
              waiting: [
                for (final each in news)
                  if (!told.contains(each.key)) each,
              ],
            );
            final same =
                next.last == room.last &&
                next.finished == room.finished &&
                listEquals(next.told, room.told) &&
                listEquals(next.waiting, room.waiting);
            changed = changed || !same;
            return same ? room : next;
          }()
        else
          room,
    ];
    if (changed) _set(rooms);
  }

  void _know(String id, Iterable<String> keys, {String? card}) {
    _change(
      id,
      (room) => room.copyWith(
        told: [...room.told, for (final key in keys) if (!room.told.contains(key)) key],
        waiting: [
          for (final each in room.waiting)
            if (!keys.contains(each.key)) each,
        ],
      ),
      card: card,
    );
    _lines.removeWhere((at, _) => at.$1 == id && keys.contains(at.$2));
  }

  // ── telling ────────────────────────────────────────────────────────────────

  (CompanionHiveRoom, CompanionHiveNews)? get _next {
    final all = [
      for (final room in state.rooms)
        if (room.watched)
          for (final news in room.waiting) (room, news),
    ];
    if (all.isEmpty) return null;
    return all.reduce((a, b) => b.$2.kind.index < a.$2.kind.index ? b : a);
  }

  bool get _mayTell {
    final now = _now;
    return ref.read(companionInitiativeEnabledProvider) == true &&
        companionNightKey(now.millisecondsSinceEpoch, now.timeZoneOffset.inMinutes) == null &&
        _front == null &&
        (_spokeAt == null || now.difference(_spokeAt!) > const Duration(seconds: 20)) &&
        (_agent?.canTell ?? false);
  }

  Future<void> _tell() async {
    final next = _next;
    if (_telling || next == null || !_mayTell) return;
    _telling = true;
    final (room, news) = next;
    try {
      final line = _lines[(room.id, news.key)] ??= await _word(room, news);
      if (!ref.mounted) return;
      // While she looked for words the person may have acted on it, or begun to talk.
      _refresh();
      if (!(state.room(room.id)?.waiting.contains(news) ?? false) || !_mayTell) return;
      final told = await _agent!.tell((
        // The same thing can come up again later (a member that waits a second time).
        id: '${room.id}/${news.key}/${_now.millisecondsSinceEpoch}',
        text: line,
        note: companionHiveNote(room: room.id, title: room.title, news: news, said: true),
        emotion: switch (news.kind) {
          CompanionHiveNewsKind.done => 'happy',
          CompanionHiveNewsKind.stuck => 'worried',
          _ => 'calm',
        },
      ));
      if (!told || !ref.mounted) return;
      _spokeAt = _now;
      _know(room.id, [news.key], card: room.id);
    } finally {
      _telling = false;
    }
  }

  /// One short round of her model; the plain line when there is none.
  Future<String> _word(CompanionHiveRoom room, CompanionHiveNews news) async {
    final plain = companionHiveLine(appL10n, room.title, news), over = Completer<void>();
    try {
      final reply = await socialModel(ref)(
        system: '${await _agent!.tellingPersona()}\n\n$companionHiveTellRules',
        input: jsonEncode({
          'language': appL10n.localeName,
          'room': room.title,
          'device': room.device,
          'news': news.toJson()..remove('key'),
        }),
        maxTokens: 800,
        cancelled: over.future,
      ).timeout(const Duration(seconds: 25));
      final words = companionWithoutMarks(reply).replaceAll(RegExp(r'\s+'), ' ').trim();
      return words.isEmpty || words.length > 240 ? plain : words;
    } on Object {
      // No model, no net, no usable reply: the news counts, not the wording.
      return plain;
    } finally {
      over.complete();
    }
  }

  /// What the person has not heard, for the reply she is about to give.
  List<({String key, String note})> get untold => [
    for (final room in state.rooms)
      if (room.watched)
        for (final news in room.waiting)
          (
            key: '${room.id}/${news.key}',
            note: companionHiveNote(room: room.id, title: room.title, news: news, said: false),
          ),
  ];

  /// Her reply went out with these.
  void heard(Iterable<String> keys) {
    for (final room in state.rooms) {
      final mine = [
        for (final news in room.waiting)
          if (keys.contains('${room.id}/${news.key}')) news.key,
      ];
      if (mine.isNotEmpty) _know(room.id, mine, card: room.id);
    }
  }

  // ── for her tools ──────────────────────────────────────────────────────────

  /// Whether the Host in use could have agents.
  bool get reachable => ref.read(agentBackendsConnectionProvider)?.client.canReachAgentBackends ?? false;

  /// The hive as it is now, once the devices have said who is there.
  Future<HiveModel> look() async {
    await _loaded;
    _lookedAt = _now;
    _follow();
    bool known(HiveSource source) =>
        source.watch == null ||
        ((_met[source.watch!] ?? source.view.agents.isNotEmpty) &&
            source.view.rooms.values.every((log) => log.all.isNotEmpty));
    for (var waited = 0; waited < 5000 && !ref.read(hiveSourcesProvider).every(known); waited += 100) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    for (final source in ref.read(hiveSourcesProvider)) {
      if (source.watch case final watch?) _met[watch] = true;
    }
    return _model;
  }

  bool watches(String id) => kept(id)?.watched ?? false;

  /// A room she knows, by id or name, also while its device is away.
  CompanionHiveRoom? kept(String name) =>
      state.room(name) ?? state.rooms.where((room) => room.title == name).lastOrNull;

  CompanionHiveRoom _of(HiveSource source, String id, {String? title, required List<({String agent, String name})> agents, String? from}) =>
      CompanionHiveRoom(
        id: id,
        host: source.host,
        device: source.name,
        title: title ?? '',
        agents: agents,
        last: _now.millisecondsSinceEpoch,
        source: from,
      );

  /// She opened [id] on [source] because of what the person said in [from].
  void opened(HiveSource source, String id, {required String title, required List<({String agent, String name})> agents, required String from}) {
    _set([...state.rooms, _of(source, id, title: title, agents: agents, from: from)], card: id);
    _check();
  }

  /// Keeps an eye on [room], or no longer. What is so now the person hears in her reply.
  void watch(HiveRoom room, HiveModel model, {required bool on}) {
    if (state.room(room.id) != null) {
      _change(room.id, (each) => each.copyWith(watched: on, last: on ? _now.millisecondsSinceEpoch : null));
    } else if (on) {
      _set([
        ...state.rooms,
        _of(
          room.source,
          room.id,
          title: room.view.title,
          agents: [
            for (final seat in room.view.seats.values) (agent: seat.agent, name: hiveAgentName(seat.agent, seat.label)),
          ],
        ),
      ]);
    }
    shown(room, model, card: true);
    _check();
  }

  /// Her reply tells how [room] is: that is no news any more.
  void shown(HiveRoom room, HiveModel model, {bool card = false}) {
    final news = companionHiveNews(room, model, _now.millisecondsSinceEpoch);
    _know(room.id, [for (final each in news) each.key], card: card ? room.id : null);
  }
}

/// Alive while her room is open or she is around (companion_agent_visit.dart listens).
final companionHiveProvider = NotifierProvider<CompanionHive, CompanionHiveState>(CompanionHive.new);

/// Whom she asks when the person names nobody, by agent id; null: everybody signed in.
class CompanionHiveHelpers extends Notifier<List<String>?> {
  static const _key = 'companion_hive_helpers';

  @override
  List<String>? build() {
    unawaited(
      SharedPreferences.getInstance().then((prefs) {
        final kept = prefs.getStringList(_key);
        if (ref.mounted && kept != null && state == null) state = kept;
      }).then((_) {}, onError: (Object _) {}),
    );
    return null;
  }

  Future<void> pick(List<String>? agents) async {
    state = agents == null || agents.isEmpty ? null : List.unmodifiable(agents);
    final prefs = await SharedPreferences.getInstance();
    state == null ? await prefs.remove(_key) : await prefs.setStringList(_key, state!);
  }
}

final companionHiveHelpersProvider = NotifierProvider<CompanionHiveHelpers, List<String>?>(CompanionHiveHelpers.new);
