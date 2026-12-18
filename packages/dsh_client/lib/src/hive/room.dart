/// A room: where agents and people do one thing together. The Host's copy of this
/// file is `lib/hive/room.js`, which says what the records are and why each rule is
/// there; the two are held together by `test/fixtures/room_conformance.json`.
///
/// What a room looks like is worked out from its records alone, so it can also be
/// asked how it looked at an earlier moment.
library;

import '../json.dart';

enum RoomTaskState {
  open,
  doing,

  /// Waits for the person to decide something.
  need,
  done,
}

/// Something said along with the words, as the room's record keeps it: enough to show it and to fetch it.
/// [here] is false when the Host this copy of the record came from does not hold the bytes: rooms over
/// several devices pass records on, never the bytes.
typedef RoomFile = ({String id, String name, String mediaType, int size, int? width, int? height, bool here});

/// A file a finished task made: [path] is relative to the working folder of whoever made it, or absolute.
/// [here] is false when the Host this copy came from is not the one holding the file.
typedef RoomMade = ({String path, int size, bool here});

class RoomRecord {
  RoomRecord._(this.json, this.id, this.clock, this.time, this.by, this._host);

  /// [host] names the Host whose copy of the record this is (its `here.id`), when it is known by the time
  /// [files] is read; it tells which files that Host holds.
  static RoomRecord? fromJson(Object? json, {String? Function()? host}) {
    final map = asMap(json), id = asString(map?['id']), at = asList(map?['at']);
    if (map == null || id == null || at == null || at.isEmpty) return null;
    return RoomRecord._(map, id, asInt(at.first) ?? 0, asInt(map['time']) ?? 0, asString(map['by']) ?? '', host);
  }

  final String? Function()? _host;

  final JsonMap json;
  final String id;
  final int clock;

  /// When it was written, in milliseconds.
  final int time;

  /// Who wrote it: a seat, or [roomYou].
  final String by;

  late final String? say = asString(json['say']);

  /// Pictures and files the person said along with it; empty when none, and from a Host that has no files.
  List<RoomFile> get files => [
    for (final file in asListOrEmpty(json['files']).map(asMapOrEmpty))
      if (asString(file['id']) case final id?)
        (
          id: id,
          name: asString(file['name']) ?? id,
          mediaType: asString(file['mediaType']) ?? 'application/octet-stream',
          size: asInt(file['size']) ?? 0,
          width: asInt(file['width']),
          height: asInt(file['height']),
          here: asString(file['host']) != null && file['host'] == _host?.call(),
        ),
  ];

  /// Whom it is said to; empty when to everybody.
  late final List<String> to = _strings(json['to']);

  /// `ask`, `answer`, `note` or `silent` for what one agent said to another.
  late final String? kind = asString(json['kind']);

  /// Why its author could not go on.
  late final String? trouble = asString(json['trouble']);

  /// Its author's session was lost: it goes on in a new one, knowing what the room tells it.
  late final bool afresh = json['afresh'] == true;

  /// The ask this is, or answers.
  late final String? ask = asString(json['ask']);

  /// The task it changes, or adds.
  late final String? task = asString(json['task']) ?? asString(asMap(json['add'])?['id']);
  late final JsonMap? change = asMap(json['change']);
  late final JsonMap? add = asMap(json['add']);

  /// How many tasks were done when a member was asked to look at the whole.
  late final int? finished = asInt(json['finished']);

  /// A person deleted this room.
  late final bool deleted = json['deleted'] == true;
}

List<String> _strings(Object? json) => [for (final each in asListOrEmpty(json)) ?asString(each)];

int _before(RoomRecord a, RoomRecord b) => a.clock != b.clock ? a.clock - b.clock : a.id.compareTo(b.id);

/// The person, as a member of every room.
const roomYou = 'you';

/// [name] is what people call this member, one session of [agent]; empty from a Host that gives none.
/// [mode] is its room-configured permission mode, when set.
typedef RoomSeat = ({String id, String agent, String node, String label, String name, String? mode});

class RoomTask {
  RoomTask._(JsonMap add, this.by)
    : id = asString(add['id']) ?? '',
      title = asString(add['title']) ?? '',
      details = asString(add['details']),
      steps = _strings(add['steps']),
      needs = _strings(add['needs']),
      forSeat = asString(add['for']);

  final String id;

  /// What people read; a room where everybody answers on their own names each after its member.
  String title;

  /// For whoever does it: what exactly, and how to tell it is done.
  final String? details;

  /// Its stages; whoever does it may change them.
  List<String> steps;

  /// Tasks that come first.
  final List<String> needs;

  /// Seat this task was added for, when named before anyone takes it.
  final String? forSeat;
  final String by;

  RoomTaskState state = RoomTaskState.open;
  String? who;

  /// How many of [steps] are done.
  int step = 0;
  String? result;
  String? question;
  List<String> options = const [];
  String? answer;

  /// Why it was given back.
  String? why;

  /// When whoever has it took it.
  int? since;

  /// The last change: what it is, and when.
  String rev = '';
  int time = 0;

  /// The files it made, as the member that finished it listed them; empty when none.
  List<RoomMade> get made => [
    for (final file in _made)
      if (asString(file['path']) case final path?)
        (
          path: path,
          size: asInt(file['size']) ?? 0,
          here: asString(file['host']) != null && file['host'] == _madeHost?.call(),
        ),
  ];

  List<JsonMap> _made = const [];
  String? Function()? _madeHost;

  /// Other results for it, from members who had not heard it was done.
  List<({String who, String result})> others = const [];

  double get progress => state == RoomTaskState.done ? 1 : (steps.isEmpty ? 0 : step / steps.length);

  void _apply(RoomRecord record) {
    final change = record.change;
    if (change == null) return;
    if (change['state'] == 'doing' && change.containsKey('who')) since = record.time;
    for (final MapEntry(:key, :value) in change.entries) {
      switch (key) {
        case 'state':
          state = RoomTaskState.values.asNameMap()[value] ?? state;
        case 'who':
          who = asString(value);
        case 'steps':
          steps = _strings(value);
        case 'step':
          step = asInt(value) ?? step;
        case 'result':
          result = asString(value);
        case 'question':
          question = asString(value);
        case 'options':
          options = _strings(value);
        case 'made':
          _made = asListOrEmpty(value).map(asMapOrEmpty).toList();
          _madeHost = record._host;
        case 'answer':
          answer = asString(value);
        case 'why':
          why = asString(value);
      }
    }
  }
}

class RoomLog {
  final _records = <String, RoomRecord>{};
  List<RoomRecord>? _sorted;
  int? _viewed;
  RoomView? _view;

  /// Whether it was news.
  bool know(RoomRecord record) {
    if (_records.containsKey(record.id)) return false;
    _records[record.id] = record;
    _sorted = _view = null;
    return true;
  }

  /// What this copy and [others] know together: one of them when it knows it all.
  static RoomLog merged(List<RoomLog> logs) {
    final [most, ...rest] = [...logs]..sort((a, b) => b._records.length - a._records.length);
    if (rest.every((log) => log._records.keys.every(most._records.containsKey))) return most;
    final all = RoomLog();
    for (final log in logs) {
      log._records.values.forEach(all.know);
    }
    return all;
  }

  /// Every record, oldest first.
  List<RoomRecord> get all => _sorted ??= _records.values.toList()..sort(_before);

  /// The room now, or as it was at [until].
  RoomView view({int? until}) {
    if (_view == null || _viewed != until) {
      _viewed = until;
      _view = RoomView._(
        until == null
            ? all
            : [
                for (final record in all)
                  if (record.time <= until) record,
              ],
      );
    }
    return _view!;
  }
}

class RoomView {
  RoomView._(this.records);

  final List<RoomRecord> records;

  late final JsonMap? _open = records.map((record) => asMap(record.json['open'])).nonNulls.firstOrNull;
  late final String title = asString(_open?['title']) ?? '';
  late final String? cwd = asString(_open?['cwd']);

  /// Everybody answers the same on their own, then one puts it together.
  late final bool each = _open?['each'] == true;

  /// A person stopped everybody.
  late final bool paused = records.map((record) => record.json['paused']).whereType<bool>().lastOrNull ?? false;

  /// A person deleted this room; monotonic once present.
  late final bool deleted = records.any((record) => record.deleted);

  /// How many tasks were done when a member was last asked to look at the whole; 0 before that.
  late final int finished = records.map((record) => record.finished).nonNulls.lastOrNull ?? 0;

  /// Whether every task is done and a closing review has been asked for all of them.
  late final bool allFinished =
      tasks.isNotEmpty && tasks.values.every((task) => task.state == RoomTaskState.done) && finished >= tasks.length;

  /// Whether the room has received a closing reply to the person (or trouble) after its latest
  /// task activity (matching hosts that write the closing `say` right before `finished` as well
  /// as hosts that write `finished` first) and after the latest word from the person.
  late final bool settled = _settled();

  bool _settled() {
    final asked = records.lastIndexWhere((record) => record.by == roomYou && record.say != null);
    final int since;
    if (tasks.isNotEmpty) {
      if (!allFinished) return false;
      final fin = records.lastIndexWhere((record) => record.finished != null && record.finished! >= tasks.length);
      if (fin < 0) return false;
      if (asked > fin) {
        since = asked;
      } else {
        final lastTask = records.lastIndexWhere((record) => record.json['add'] != null || record.task != null, fin);
        since = asked > lastTask ? asked : (lastTask >= 0 ? lastTask : fin);
      }
    } else {
      if (asked < 0) return false;
      since = asked;
    }
    return records
        .skip(since + 1)
        .any(
          (record) =>
              record.by != roomYou && ((record.say != null && record.to.contains(roomYou)) || record.trouble != null),
        );
  }

  late final ({Map<String, RoomSeat> active, Map<String, RoomSeat> former}) _seats = () {
    final active = <String, RoomSeat>{}, former = <String, RoomSeat>{}, removed = <String>{};
    for (final record in records) {
      final raw = record.json['seatRemove'];
      final id = raw is String ? raw : asString(asMap(raw)?['seat']);
      if (id != null && id.isNotEmpty) removed.add(id);
    }
    RoomSeat updateMode(RoomSeat seat, String mode) =>
        (id: seat.id, agent: seat.agent, node: seat.node, label: seat.label, name: seat.name, mode: mode);
    RoomSeat applyRebind(RoomSeat seat, JsonMap rebind) => (
      id: seat.id,
      agent: switch (asString(rebind['agent'])) {
        final v? when v.isNotEmpty => v,
        _ => seat.agent,
      },
      node: switch (asString(rebind['node'])) {
        final v? when v.isNotEmpty => v,
        _ => seat.node,
      },
      label: switch (asString(rebind['label'])) {
        final v? when v.isNotEmpty => v,
        _ => seat.label,
      },
      name: switch (asString(rebind['name'])) {
        final v? when v.isNotEmpty => v,
        _ => seat.name,
      },
      mode: switch (asString(rebind['mode'])) {
        final v? when v.isNotEmpty => v,
        _ => seat.mode,
      },
    );
    for (final record in records) {
      if (asMap(record.json['seat']) case final seat?) {
        final id = asString(seat['id']);
        if (id == null || id.isEmpty) continue;
        final agent = asString(seat['agent']) ?? id;
        final entry = (
          id: id,
          agent: agent,
          node: asString(seat['node']) ?? '',
          label: asString(seat['label']) ?? agent,
          name: asString(seat['name']) ?? '',
          mode: asString(seat['mode']),
        );
        if (removed.contains(id)) {
          former.putIfAbsent(id, () => entry);
        } else {
          active.putIfAbsent(id, () => entry);
        }
      } else if (asMap(record.json['seatMode']) case final change?) {
        final id = asString(change['seat']), mode = asString(change['mode']);
        if (id == null || mode == null || mode.isEmpty) continue;
        if (active[id] case final seat?) {
          active[id] = updateMode(seat, mode);
        } else if (former[id] case final seat?) {
          former[id] = updateMode(seat, mode);
        }
      } else if (asMap(record.json['seatRebind']) case final rebind?) {
        final id = asString(rebind['seat']);
        if (id == null || id.isEmpty) continue;
        if (active[id] case final seat?) {
          active[id] = applyRebind(seat, rebind);
        } else if (former[id] case final seat?) {
          former[id] = applyRebind(seat, rebind);
        }
      }
    }
    return (active: active, former: former);
  }();

  Map<String, RoomSeat> get seats => _seats.active;

  /// Seats that left this room, kept only so past messages and tasks keep their author's name.
  Map<String, RoomSeat> get formerSeats => _seats.former;

  /// Tasks by id, in the order they were added.
  late final Map<String, RoomTask> tasks = _tasks();

  /// The task [seat] has in hand.
  RoomTask? held(String seat) => tasks.values
      .where((task) => task.who == seat && (task.state == RoomTaskState.doing || task.state == RoomTaskState.need))
      .firstOrNull;

  Map<String, RoomTask> _tasks() {
    final on = <String, List<RoomRecord>>{}, adds = <String, RoomRecord>{};
    for (final record in records) {
      if (asString(record.add?['id']) case final id?) adds.putIfAbsent(id, () => record);
      if (asString(record.json['on']) case final rev?) (on[rev] ??= []).add(record);
    }

    // The furthest a change was carried: its best continuation, and every finish beside it.
    ({List<RoomRecord> path, bool done, List<RoomRecord> finishes}) follow(RoomRecord record, Set<String> seen) {
      seen.add(record.id);
      final ways =
          [
            for (final next in on[record.id] ?? const <RoomRecord>[])
              if (!seen.contains(next.id)) (next: next, way: follow(next, seen)),
          ]..sort(
            (a, b) => a.way.done != b.way.done
                ? (a.way.done ? -1 : 1)
                : a.way.path.length != b.way.path.length
                ? b.way.path.length - a.way.path.length
                : _before(a.next, b.next),
          );
      seen.remove(record.id);
      final done = record.change?['state'] == 'done', best = ways.firstOrNull?.way;
      return (
        path: [record, ...?best?.path],
        done: done || (best?.done ?? false),
        finishes: [for (final way in ways) ...way.way.finishes, if (done) record],
      );
    }

    return adds.map((id, record) {
      final (:path, done: _, :finishes) = follow(record, <String>{});
      final task = RoomTask._(record.add!, record.by);
      path.forEach(task._apply);
      task
        ..rev = path.last.id
        ..time = path.last.time
        ..others = [
          for (final finish in finishes)
            if (!path.contains(finish)) (who: finish.by, result: asString(finish.change?['result']) ?? ''),
        ];
      return MapEntry(id, task);
    });
  }
}
