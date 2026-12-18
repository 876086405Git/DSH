/// A node: its own feeds, copies of others' feeds, and links to neighbours. The
/// Host's copy of this file is `lib/hive/node.js`, which also says why each rule
/// is there; the two are held together by `test/fixtures/hive_conformance.json`.
///
/// Five frames, the same on every link:
///
/// * `['node', id, seq, links, boot]`: a node's own card; passed on when newer
/// * `['open', ch, feed, {epoch, after, mark, done}]`: read `node/name` from a position
/// * `['data', ch, entries, {head, epoch, floor}?]`: entries. The first answer
///   names the head, so the reader knows when it is up to date; an epoch means
///   "start over, from floor"; null instead of entries: there is no such feed
/// * `['ack', ch, epoch, done]`: done with everything up to here
/// * `['close', ch]`: no longer reading
library;

import 'dart:async';
import 'dart:math';

import '../json.dart';
import 'feed.dart';

/// What may be under way on a link follows the link: as much as it carries
/// without making whatever comes next wait longer than [_delay]. Messages do not
/// queue behind it.
const _chunk = 16 * 1024, _delay = 150, _least = 2 * 1024, _most = 1024 * 1024, _messages = 64 * 1024;

/// A node out of reach this long is no longer told about.
const _forget = 10 * 60 * 1000;

(String, String) _split(String feed) {
  final i = feed.indexOf('/');
  return (feed.substring(0, i), feed.substring(i + 1));
}

/// Where reading a feed goes on. [done] trails [after] only at a relay: it has
/// received more than the addressee has stored.
class FeedPosition {
  const FeedPosition({this.epoch, this.after = 0, this.mark, int? done}) : done = done ?? after;

  factory FeedPosition.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return FeedPosition(
      epoch: asString(map['epoch']),
      after: asInt(map['after']) ?? 0,
      mark: asString(map['mark']),
      done: asInt(map['done']),
    );
  }

  final String? epoch;
  final int after;
  final String? mark;
  final int done;

  JsonMap toJson() => epoch == null ? {} : {'epoch': epoch, 'after': after, 'mark': ?mark, 'done': done};
}

/// What came with a batch of entries. [head]: where the feed stood at the first
/// answer. [reset]: start over, these are the first entries after [floor].
typedef FeedChange = ({bool reset, String epoch, int? floor, int? head});

class FeedSubscription {
  FeedSubscription._(this._node, this.feed, FeedPosition from, this._onEntries, this._onGone, {bool relay = false})
    : _relay = relay,
      epoch = from.epoch,
      after = from.after,
      mark = from.mark,
      _done = from.done;

  final HiveNode _node;
  final String feed;
  final void Function(List<FeedEntry> entries, FeedChange change) _onEntries;
  final void Function()? _onGone;
  final bool _relay;
  String? epoch;
  int after;
  String? mark;
  int _done;
  HiveLink? _link;
  int _ch = 0;

  /// Whether some neighbour is being read from now.
  bool get routed => _link != null;

  FeedPosition get position => FeedPosition(epoch: epoch, after: after, mark: mark, done: _done);

  void close() {
    _node._subscriptions.remove(this);
    _node._leave(this);
  }
}

class NodeCard {
  NodeCard(this.seq, this.links, this.boot);
  final int seq;
  final List<String> links;
  final String boot;
  num? _lost;
}

class _Reader {
  _Reader(this.link, this.ch, this.feed, this.copy, FeedPosition from, {required this.over, required this.rank})
    : epoch = from.epoch,
      pos = from.after;

  final HiveLink link;
  final int ch;
  final Feed feed;
  final _Copy? copy;
  String? epoch;
  int pos;
  int done = 0;
  bool first = true;
  bool over;

  /// Messages, then what is live, then files.
  final int rank;
  var inflight = <({int pos, int bytes, num sent})>[];
  int flight = 0;
  int turn = 0;
  late void Function() wake;
  void Function(int done)? onDone;
}

class _Copy {
  _Copy(this.name, this.feed);
  final String name;
  final Feed feed;
  final readers = <_Reader>{};
  late FeedSubscription sub;

  /// Null until something has arrived.
  int? head;
}

/// One neighbour. Hand its frames to [receive]; say when it is gone with [down].
class HiveLink {
  HiveLink._(this._node, this.peer, this._write, {required this.up});

  final HiveNode _node;
  final String peer;
  final void Function(List<Object?> frame) _write;
  bool up;
  var _lastCh = 0, _turns = 0, _flight = 0, _pumping = false;
  num _budget = _chunk, _quickest = double.infinity;
  final _reading = <int, FeedSubscription>{};
  final _serving = <int, _Reader>{};

  void _post(List<Object?> frame) {
    if (up) _write(frame);
  }

  void receive(List<Object?> frame) {
    if (up) _node._receive(this, frame);
  }

  void down() {
    if (!up) return;
    up = false;
    if (identical(_node.links[peer], this)) _node.links.remove(peer);
    for (final reader in _serving.values) {
      _node._stopServing(reader);
    }
    _node._introduce();
  }
}

class HiveNode {
  HiveNode(
    this.id, {
    List<List<JsonMap>>? journal,
    bool Function(String peer, String feed)? may,
    Object? Function(String from, Object? body)? onMessage,
    this.onNodes,
    this.onRival,
    int Function()? clock,
    num Function()? now,
    String Function()? mint,
  }) : journal = journal ?? [],
       _may = may ?? ((_, _) => true),
       _onMessage = onMessage,
       _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
       _now = now ?? _elapsed,
       _mint = mint ?? newHiveId {
    _boot = _mint();
    _recover();
    _introduce();
  }

  static final _watch = Stopwatch()..start();
  static num _elapsed() => _watch.elapsedMicroseconds / 1000;

  final String id;

  /// What survives a restart; each element is written whole or not at all.
  final List<List<JsonMap>> journal;
  final bool Function(String peer, String feed) _may;
  final Object? Function(String from, Object? body)? _onMessage;
  final void Function(Map<String, NodeCard> cards)? onNodes;

  /// Another node answers to this one's name; this one has stopped.
  final void Function()? onRival;
  final int Function() _clock;
  final num Function() _now;
  final String Function() _mint;
  late final String _boot;
  String? _rival;
  bool retired = false;

  /// This node's own feeds by name.
  final feeds = <String, Feed>{};
  final links = <String, HiveLink>{};
  final cards = <String, NodeCard>{};
  final _copies = <String, _Copy>{};
  final _subscriptions = <FeedSubscription>{};
  final _nodesListeners = <void Function(Map<String, NodeCard> cards)>{};
  final _taken = <String, (FeedPosition, Map<String, int>)>{};
  List<JsonMap>? _writing;

  Feed feed(String name, {String? epoch, int? maxEntries}) =>
      feeds[name] ??= Feed(epoch: epoch ?? _mint(), maxEntries: maxEntries);

  // ── what must survive a restart ────────────────────────────────────────────

  /// Appends to a feed of this node's that is kept on disk.
  int append(String name, Object? body, [JsonMap? notes]) {
    final feed = this.feed(name), marked = <String, Object?>{...?notes, 'b': _boot};
    _record({'feed': name, 'epoch': feed.epoch, 'body': body, 'notes': marked}); // stored before anyone can read it
    return feed.append(body, marked);
  }

  void _record(JsonMap row) => _writing != null ? _writing!.add(row) : journal.add([row]);

  /// Everything [run] writes is stored together, or nothing of it.
  void atOnce(void Function() run) {
    if (_writing != null) return run();
    final rows = _writing = [];
    try {
      run();
      if (rows.isNotEmpty) journal.add(rows);
    } finally {
      _writing = null;
    }
  }

  void _recover() {
    final open = <String, (String, int, Object?, JsonMap)>{};
    for (final row in journal.expand((rows) => rows)) {
      final notes = asMapOrEmpty(row['notes']), pos = asInt(row['pos']) ?? 0, epoch = asString(row['epoch']);
      if (row['feed'] case final String name) {
        feed(name, epoch: epoch).append(row['body'], notes);
      } else if (row['trim'] case final String name) {
        feeds[name]!.trim(pos);
      } else if (row['renew'] case final String name) {
        feeds[name]!.epoch = epoch!;
      } else if (row['from'] case final String from) {
        _take(from, epoch, pos, asString(notes['b'])!);
        open['$from/${notes['b']}/$pos'] = (from, pos, row['body'], notes);
      } else {
        open.remove('${row['act']}/${notes['b']}/$pos');
      }
    }
    for (final (from, pos, body, notes) in open.values) {
      _act(from, pos, body, notes); // stored, never acted on
    }
  }

  // ── messages ───────────────────────────────────────────────────────────────

  int send(String to, Object? body) => append('to/$to', body);

  /// Reads what [from] has for this node; survives either side restarting.
  FeedSubscription listen(String from) =>
      subscribe('$from/to/$id', from: _taken[from]?.$1 ?? const FeedPosition(), (entries, change) {
        for (final entry in entries) {
          final notes = entry.notes!, mark = asString(notes['b'])!;
          if (entry.pos <= (_taken[from]?.$2[mark] ?? 0)) continue; // told again after a fresh start
          _take(from, change.epoch, entry.pos, mark);
          // Stored before it is acknowledged.
          _record({'from': from, 'epoch': change.epoch, 'pos': entry.pos, 'body': entry.body, 'notes': notes});
          _act(from, entry.pos, entry.body, notes);
        }
      });

  void _take(String from, String? epoch, int pos, String mark) {
    final runs = _taken[from]?.$2 ?? {};
    _taken[from] = (FeedPosition(epoch: epoch, after: pos, mark: mark), runs..[mark] = pos);
  }

  /// Whatever a message makes this node write is stored together with "acted on".
  void _act(String from, int pos, Object? body, JsonMap notes) => atOnce(() {
    final effect = _onMessage?.call(from, body);
    _record({'act': from, 'pos': pos, 'notes': notes, 'effect': effect});
  });

  // ── who is there ───────────────────────────────────────────────────────────

  void _introduce([int minSeq = 0]) {
    final seq = max(max(_clock(), (cards[id]?.seq ?? 0) + 1), minSeq + 1);
    _learn(id, seq, links.keys.toList(growable: false), _boot);
  }

  void _learn(String about, int seq, List<String> itsLinks, String boot, [HiveLink? from]) {
    if (retired) return;
    final current = cards[about]?.seq ?? -1;
    if (about == id && from != null && boot != _boot && seq >= current) {
      // An earlier life still going round is answered once (including a same-ms
      // seq collision). One that answers back is alive: two nodes with one name
      // would write the same feeds, so this one stops.
      if (_rival == boot) return _retire();
      _rival = boot;
      return _introduce(seq);
    }
    if (seq <= current || (about == id && from != null)) return;
    cards[about] = NodeCard(seq, itsLinks, boot);
    cards.removeWhere((id, card) {
      if (reaches(id)) {
        card._lost = null;
        return false;
      }
      return _now() - (card._lost ??= _now()) > _forget;
    });
    for (final link in links.values.toList(growable: false)) {
      if (!identical(link, from)) link._post(['node', about, seq, itsLinks, boot]);
    }
    _reroute();
    onNodes?.call(cards);
    for (final listener in _nodesListeners.toList(growable: false)) {
      listener(cards);
    }
  }

  /// Calls [listener] whenever [cards] updates (new, changed, or dropped links).
  /// Returns a disposer that removes [listener].
  void Function() listenNodes(void Function(Map<String, NodeCard> cards) listener) {
    _nodesListeners.add(listener);
    return () => _nodesListeners.remove(listener);
  }

  void _retire() {
    retired = true;
    for (final link in links.values.toList(growable: false)) {
      link.down();
    }
    onRival?.call();
  }

  /// The neighbour one step closer to [owner]; a link counts when both ends
  /// name it, so a node that died is not there.
  HiveLink? _next(String owner) {
    if (links[owner] case final direct?) return direct;
    final seen = {owner};
    for (var ring = [owner]; ring.isNotEmpty;) {
      final outer = <String>[];
      for (final at in ring) {
        for (final peer in cards[at]?.links ?? const <String>[]) {
          if (seen.contains(peer) || cards[peer]?.links.contains(at) != true) continue;
          if (peer == id) return links[at];
          seen.add(peer);
          outer.add(peer);
        }
      }
      ring = outer;
    }
    return null;
  }

  bool reaches(String other) => other == id || _next(other) != null;

  /// The directly linked neighbour on the route to [other], or null when [other]
  /// is this node or cannot be reached.
  String? nextHop(String other) => other == id ? null : _next(other)?.peer;

  void _reroute() {
    for (final sub in _subscriptions.toList(growable: false)) {
      final next = _next(_split(sub.feed).$1);
      if (identical(next, sub._link)) continue;
      _leave(sub);
      if (next != null) _open(sub, next);
    }
  }

  // ── reading ────────────────────────────────────────────────────────────────

  /// Follows [feed] (`node/name`) over whatever route there is.
  FeedSubscription subscribe(
    String feed,
    void Function(List<FeedEntry> entries, FeedChange change) onEntries, {
    FeedPosition from = const FeedPosition(),
    void Function()? onGone,
  }) => _subscribe(FeedSubscription._(this, feed, from, onEntries, onGone));

  FeedSubscription _subscribe(FeedSubscription sub) {
    _subscriptions.add(sub);
    final next = _next(_split(sub.feed).$1);
    if (next != null) _open(sub, next);
    return sub;
  }

  void _open(FeedSubscription sub, HiveLink link) {
    sub
      .._link = link
      .._ch = ++link._lastCh;
    link._reading[sub._ch] = sub;
    link._post(['open', sub._ch, sub.feed, sub.position.toJson()]);
  }

  void _leave(FeedSubscription sub) {
    final link = sub._link;
    if (link == null) return;
    link._reading.remove(sub._ch);
    link._post(['close', sub._ch]);
    sub._link = null;
  }

  // ── links ──────────────────────────────────────────────────────────────────

  /// [write] sends a frame to the neighbour [peer].
  HiveLink link(String peer, void Function(List<Object?> frame) write) {
    links[peer]?.down();
    final link = HiveLink._(this, peer, write, up: !retired);
    if (retired) return link;
    links[peer] = link;
    for (final MapEntry(key: about, value: card) in cards.entries) {
      if (about != id) link._post(['node', about, card.seq, card.links, card.boot]);
    }
    _introduce();
    return link;
  }

  void _receive(HiveLink link, List<Object?> frame) {
    switch (frame) {
      case ['node', final String about, final int seq, final List<Object?> itsLinks, final String boot, ...]:
        _learn(about, seq, asStringList(itsLinks), boot, link);
      case ['open', final int ch, final String feed, ...final rest]:
        _serve(link, ch, feed, FeedPosition.fromJson(rest.firstOrNull));
      case ['data', final int ch, final entries, ...final rest]:
        _takeData(link, ch, entries as List<Object?>?, asMapOrEmpty(rest.firstOrNull));
      case ['ack', final int ch, final epoch, final int done, ...]:
        final reader = link._serving[ch];
        if (reader == null || reader.over || epoch != reader.epoch) return; // gone, or about the writer's earlier life
        while (reader.inflight.isNotEmpty && reader.inflight.first.pos <= done) {
          _landed(link, reader, reader.inflight.removeAt(0));
        }
        reader.onDone?.call(done);
        _pump(link);
      case ['close', final int ch, ...]:
        final reader = link._serving.remove(ch);
        if (reader != null) {
          _stopServing(reader);
          _pump(link);
        }
    }
  }

  void _landed(HiveLink link, _Reader reader, ({int pos, int bytes, num sent}) chunk) {
    reader.flight -= chunk.bytes;
    if (reader.rank == 0) return; // the addressee may take its time
    final full = link._flight > link._budget / 2, took = _now() - chunk.sent;
    link._flight -= chunk.bytes;
    link._quickest = min(link._quickest, took);
    if (took > link._quickest + _delay) {
      link._budget = max(_least, link._budget * 0.8);
    } else if (full) {
      link._budget = min(_most, link._budget + chunk.bytes);
    }
  }

  void _takeData(HiveLink link, int ch, List<Object?>? incoming, JsonMap first) {
    final sub = link._reading[ch];
    if (sub == null) return;
    if (incoming == null) {
      link._reading.remove(ch);
      _subscriptions.remove(sub);
      sub._link = null;
      return sub._onGone?.call();
    }
    final entries = [for (final entry in incoming) entry! as FeedEntry];
    final epoch = asString(first['epoch']), floor = asInt(first['floor']);
    if (epoch != null) {
      sub
        ..epoch = epoch
        ..after = floor ?? 0
        ..mark = null
        .._done = 0;
    }
    if (entries.isNotEmpty) {
      sub
        ..after = entries.last.pos
        ..mark = asString(entries.last.notes?['b']);
    }
    sub._onEntries(entries, (reset: epoch != null, epoch: sub.epoch!, floor: floor, head: asInt(first['head'])));
    if (entries.isNotEmpty && !sub._relay) _doneWith(sub, sub.after);
  }

  void _doneWith(FeedSubscription sub, int pos) {
    if (pos <= sub._done) return;
    sub._done = pos;
    sub._link?._post(['ack', sub._ch, sub.epoch, pos]);
  }

  // ── serving ────────────────────────────────────────────────────────────────

  void _serve(HiveLink link, int ch, String name, FeedPosition from) {
    final (owner, own) = _split(name);
    final mine = owner == id, addressed = own.startsWith('to/');
    if (!_may(link.peer, name) || (mine && !addressed && !feeds.containsKey(own))) {
      return link._post(['data', ch, null]);
    }
    final copy = mine ? null : _copy(name, from), feed = copy?.feed ?? this.feed(own);
    final agrees = feed.agrees(epoch: from.epoch, after: from.after, mark: from.mark);
    if (mine && !agrees && from.epoch == feed.epoch) {
      // This node's disk went back in time.
      feed.epoch = _mint();
      _record({'renew': own, 'epoch': feed.epoch});
    }
    final rank = addressed ? 0 : (own.startsWith('b/') ? 2 : 1);
    final reader = _Reader(link, ch, feed, copy, from, over: !agrees, rank: rank);
    if (addressed) {
      reader.onDone = (pos) {
        if (copy != null) {
          reader.done = max(reader.done, pos);
          return _ackCopy(copy);
        }
        if (pos <= feed.floor) return;
        _record({'trim': own, 'pos': pos});
        feed.trim(pos);
      };
    }
    reader.wake = () => _pump(link);
    feed.readers.add(reader.wake);
    copy?.readers.add(reader);
    link._serving[ch] = reader;
    if (addressed && agrees) reader.onDone!(from.done);
    _pump(link);
  }

  /// This node's copy of another's feed, reaching back at least as far as this
  /// reader needs.
  _Copy _copy(String name, FeedPosition from) {
    if (_copies[name] case final held?) {
      final _Copy(:feed, :sub) = held;
      final need = feed.agrees(epoch: from.epoch, after: from.after, mark: from.mark) ? from.after : 0;
      if (need >= feed.floor) return held;
      final link = sub._link; // an older reader than any so far: read it again from there
      feed
        ..restart(feed.epoch, need)
        ..floorMark = need > 0 ? from.mark : null;
      _leave(sub);
      sub
        ..after = need
        ..mark = feed.floorMark;
      if (link != null) _open(sub, link);
      return held;
    }
    final feed = Feed(epoch: from.epoch ?? '')
      ..restart(from.epoch ?? '', from.after)
      ..floorMark = from.mark;
    final copy = _copies[name] = _Copy(name, feed);
    copy.sub = FeedSubscription._(
      this,
      name,
      from,
      relay: _split(name).$2.startsWith('to/'),
      (entries, change) {
        copy.head = change.head ?? copy.head;
        if (change.reset) {
          feed.restart(change.epoch, change.floor ?? 0);
          for (final reader in copy.readers) {
            reader
              ..done = 0
              ..over = true;
          }
        }
        feed.accept(entries);
      },
      () {
        for (final reader in copy.readers.toList(growable: false)) {
          reader.link._serving.remove(reader.ch);
          reader.link._post(['data', reader.ch, null]);
          _stopServing(reader);
        }
      },
    );
    _subscribe(copy.sub);
    return copy;
  }

  // A second route may still be draining the same addressed feed.
  void _ackCopy(_Copy copy) {
    var through = copy.feed.head;
    for (final reader in copy.readers) {
      if (reader.over) return;
      through = min(through, reader.done);
    }
    _doneWith(copy.sub, through);
    if (through > copy.feed.floor) copy.feed.trim(through);
  }

  void _stopServing(_Reader reader) {
    reader.feed.readers.remove(reader.wake);
    if (reader.feed.readers.isEmpty) reader.feed.onLeft?.call();
    if (reader.rank != 0) reader.link._flight -= reader.flight;
    final copy = reader.copy;
    if (copy == null) return;
    copy.readers.remove(reader);
    if (copy.readers.isNotEmpty) {
      if (copy.sub._relay) _ackCopy(copy);
      return;
    }
    copy.sub.close();
    _copies.remove(copy.name);
  }

  /// Entries are chosen when there is room to send them: what was superseded
  /// meanwhile never goes.
  void _pump(HiveLink link) {
    if (link._pumping) return;
    link._pumping = true;
    scheduleMicrotask(() {
      link._pumping = false;
      for (var rank = 0; rank < 3; rank++) {
        for (var more = true; more;) {
          final waiting = [
            for (final reader in link._serving.values)
              if (reader.rank == rank) reader,
          ]..sort((a, b) => a.turn != b.turn ? a.turn - b.turn : a.ch - b.ch);
          more = false;
          for (final reader in waiting) {
            if (!_step(link, reader)) continue;
            more = true;
            reader.turn = ++link._turns;
          }
        }
      }
    });
  }

  bool _step(HiveLink link, _Reader reader) {
    final _Reader(:feed, :copy, :first) = reader;
    if (!link.up || (copy != null && copy.head == null)) return false; // a copy nothing has arrived for yet
    final over = reader.over || reader.epoch != feed.epoch || reader.pos < feed.floor;
    if (!over && !first && reader.pos >= feed.head) return false;
    if (over) {
      if (reader.rank != 0) link._flight -= reader.flight;
      reader
        ..epoch = feed.epoch
        ..pos = feed.floor
        ..done = feed.floor
        ..over = false
        ..flight = 0
        ..inflight = [];
    }
    final room = reader.rank == 0 ? _messages - reader.flight : link._budget - link._flight;
    final entries = room > 0 ? feed.after(reader.pos, min(_chunk, room.ceil())) : const <FeedEntry>[];
    if (entries.isNotEmpty) {
      final bytes = entries.fold(0, (sum, entry) => sum + feedEntrySize(entry));
      reader
        ..pos = entries.last.pos
        ..flight += bytes
        ..inflight.add((pos: entries.last.pos, bytes: bytes, sent: _now()));
      if (reader.rank != 0) link._flight += bytes;
    } else if (!over && !first) {
      if (room > 0) reader.pos = feed.head;
      return false;
    }
    reader.first = false;
    link._post([
      'data',
      reader.ch,
      entries,
      if (over || first)
        {
          'head': max(feed.head, copy?.head ?? 0),
          if (over) ...{'epoch': feed.epoch, 'floor': feed.floor},
        },
    ]);
    return true;
  }
}
