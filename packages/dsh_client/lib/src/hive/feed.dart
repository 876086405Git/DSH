/// A feed: one writer, append-only, readable from any position. The Host's copy
/// of this file is `lib/hive/feed.js`; the two are held together by
/// `test/fixtures/hive_conformance.json`.
///
/// An entry is `[pos, body, notes?]`. The notes are for the feed, not the
/// reader, and unknown ones travel on untouched: `k` names a key and `x: k`
/// supersedes every earlier entry with that key, so a feed keeps only what
/// still matters (stream deltas share a key their final message clears). Reading
/// "after p" from a compacted feed always leads to the current state.
///
/// A feed that is kept on disk also marks each entry with the run of the
/// program that wrote it (`b`). A disk can go back in time, and then the same
/// position is written twice; but one run never writes a position twice, so
/// position and mark together say whether two copies agree up to there.
library;

import 'dart:convert';
import 'dart:math';

import '../json.dart';

final _random = Random.secure();

String newHiveId() => base64Url.encode([for (var i = 0; i < 6; i++) _random.nextInt(256)]);

/// `[pos, body, notes?]`.
typedef FeedEntry = List<Object?>;

extension FeedEntryFields on FeedEntry {
  int get pos => this[0]! as int;
  Object? get body => this[1];
  JsonMap? get notes => length > 2 ? asMap(this[2]) : null;
}

final _sizes = Expando<int>();
int feedEntrySize(FeedEntry entry) => _sizes[entry] ??= jsonEncode(entry).length;

class Feed {
  Feed({String? epoch, this.maxEntries}) : epoch = epoch ?? newHiveId();

  String epoch;
  final int? maxEntries;
  int head = 0;
  int floor = 0;
  String? floorMark;

  /// Position to entry, in order.
  final entries = <int, FeedEntry>{};
  final _keys = <String, List<int>>{};
  final readers = <void Function()>{};

  /// The last reader left.
  void Function()? onLeft;

  int append(Object? body, [JsonMap? notes]) {
    final entry = <Object?>[head + 1, body, ?notes];
    accept([entry]);
    return entry.pos;
  }

  /// Entries from the writer, or from another copy of this feed.
  void accept(Iterable<FeedEntry> incoming) {
    for (final entry in incoming) {
      if (entry.pos <= head) continue;
      final notes = entry.notes, key = asString(notes?['k']), clear = asString(notes?['x']);
      if (clear != null) _keys.remove(clear)?.forEach(entries.remove);
      if (key != null) (_keys[key] ??= []).add(entry.pos);
      entries[entry.pos] = entry;
      head = entry.pos;
    }
    final max = maxEntries;
    while (max != null && entries.length > max) {
      trim(entries.keys.first);
    }
    for (final reader in readers.toList(growable: false)) {
      reader();
    }
  }

  /// Forgets everything up to [pos]: a reader older than this starts over.
  void trim(int pos) {
    floorMark = markAt(pos) ?? floorMark;
    while (entries.isNotEmpty && entries.keys.first <= pos) {
      entries.remove(entries.keys.first);
    }
    floor = max(floor, pos);
  }

  /// The run that wrote what is at [pos], or the last thing held before it.
  String? markAt(int pos) {
    for (var p = min(pos, head); p > floor; p--) {
      if (entries[p] case final entry?) return asString(entry.notes?['b']);
    }
    return floorMark;
  }

  /// Whether a reader that got as far as [after] read this same feed, not one
  /// it has since diverged from.
  bool agrees({String? epoch, int after = 0, String? mark}) =>
      epoch == this.epoch && (after == 0 || mark == null || (after <= head && markAt(after) == mark));

  /// Holds nothing, as if about to be read for the first time.
  void restart(String epoch, [int floor = 0]) {
    this.epoch = epoch;
    this.floor = head = floor;
    floorMark = null;
    entries.clear();
    _keys.clear();
  }

  /// What is held after [pos], up to about [maxBytes].
  List<FeedEntry> after(int pos, [int? maxBytes]) {
    final out = <FeedEntry>[];
    var bytes = 0;
    bool add(FeedEntry entry) {
      out.add(entry);
      return maxBytes == null || (bytes += feedEntrySize(entry)) < maxBytes;
    }

    // Readers are nearly always at the tail: look back from there, not from the start.
    if (head - pos < entries.length) {
      for (var p = pos + 1; p <= head; p++) {
        if (entries[p] case final entry? when !add(entry)) break;
      }
    } else {
      for (final entry in entries.values) {
        if (entry.pos > pos && !add(entry)) break;
      }
    }
    return out;
  }
}
