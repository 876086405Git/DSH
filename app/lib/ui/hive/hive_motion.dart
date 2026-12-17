// What moves on the hive map: words on their way between cells, the ring they make
// where they arrive, cells filling as work gets done. [HiveMap] drives it with a ticker
// that only runs while there is something to show.

import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../state/hive_state.dart';
import 'hive_layout.dart';

/// Words on their way.
class HiveDrop {
  HiveDrop(this.path, this.to, this.start, this.span, this.caption, {required this.ask});

  final HivePath path;
  final String to;
  final double start;
  final double span;

  /// Shown where it arrives; a message to several is read out once.
  final String? caption;
  final bool ask;

  /// How far along it is at [now].
  double at(double now) {
    final t = ((now - start) / span).clamp(0.0, 1.0);
    return (t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2) * path.length;
  }
}

typedef HiveCaption = ({String id, String cell, String text, bool note});

class HiveMotion extends ChangeNotifier {
  /// Milliseconds, by the map's ticker.
  double now = 0;

  /// With animations off everything is simply where it ends up.
  bool still = false;
  final drops = <HiveDrop>[];
  final rings = <({String cell, double start})>[];
  final heat = <int, double>{};
  final _kicks = <String, double>{};
  final _finished = <String, double>{};
  final _levels = <String, double>{};
  final _shown = <String, double>{};
  final captions = ValueNotifier<List<HiveCaption>>(const []);
  final _captionEnds = <String, double>{};
  final _noted = <String, double>{};

  static const ringSpan = 1500.0, _finishSpan = 1600.0, _kickSpan = 420.0;

  /// How much of a cell is filled, and how clearly it shows beside the one picked.
  double level(String cell) => _levels[cell] ?? 0;
  double shown(String cell) => _shown[cell] ?? 1;

  /// 0 → 1 → 0 as a cell is touched.
  double kick(String cell) => sin(pi * ((now - (_kicks[cell] ?? -1e9)) / _kickSpan).clamp(0.0, 1.0));

  /// 0 → 1 → 0 as its work is done.
  double finish(String cell) => sin(pi * sqrt(((now - (_finished[cell] ?? -1e9)) / _finishSpan).clamp(0.0, 1.0)));

  bool get moving =>
      drops.isNotEmpty ||
      rings.isNotEmpty ||
      _captionEnds.isNotEmpty ||
      heat.values.any((each) => each > 0.02) ||
      _kicks.values.any((at) => now - at < _kickSpan) ||
      _finished.values.any((at) => now - at < _finishSpan);

  void touch(String cell) => _kicks[cell] = now;

  void show(HiveEvent event, HiveLayout layout) {
    touch(event.from);
    switch (event.kind) {
      case HiveEventKind.say:
        for (final (index, to) in event.to.indexed) {
          if (!layout.cells.containsKey(to) || !layout.cells.containsKey(event.from)) continue;
          final path = layout.route(event.from, to);
          drops.add(
            HiveDrop(
              path,
              to,
              now,
              min(1500, 420 + path.length * 4.2),
              index == 0 ? event.headline : null,
              ask: event.ask,
            ),
          );
        }
        if (still) _arrive(drops.toList());
      case HiveEventKind.done:
        _finished[event.from] = now;
        rings.add((cell: event.from, start: now));
      case HiveEventKind.step || HiveEventKind.claim:
        _caption(event.from, event.headline, note: true);
      case HiveEventKind.need || HiveEventKind.back || HiveEventKind.trouble:
        _caption(event.from, event.headline, note: false);
      case HiveEventKind.afresh:
        break;
    }
    notifyListeners();
  }

  /// A word about what [cell] is at: one at a time, and only while nothing else is there
  /// to read.
  void note(String cell, String text) {
    if (captions.value.isNotEmpty || drops.isNotEmpty || now - (_noted[cell] ?? -1e9) < 6000) return;
    _noted[cell] = now;
    _caption(cell, text, note: true);
  }

  void _caption(String cell, String text, {required bool note}) {
    if (text.isEmpty) return;
    final id = '$cell@$now';
    // Two at a time can be read.
    final kept = captions.value.where((each) => each.cell != cell).toList();
    if (kept.length > 1) kept.removeAt(0);
    captions.value = [...kept, (id: id, cell: cell, text: text, note: note)];
    _captionEnds
      ..removeWhere((id, _) => !captions.value.any((each) => each.id == id))
      ..[id] = now + (note ? 2200 : 3000);
  }

  void _arrive(List<HiveDrop> arrived) {
    for (final drop in arrived) {
      drops.remove(drop);
      touch(drop.to);
      rings.add((cell: drop.to, start: now));
      if (drop.caption case final text?) _caption(drop.to, text, note: false);
    }
  }

  /// One frame later. [filled]: how full each cell should be; [picked]: the cells that
  /// stay clear while one is picked.
  void tick(double time, Map<String, double> filled, Set<String>? picked) {
    final span = min(64.0, time - now);
    now = time;
    for (final MapEntry(:key, :value) in filled.entries) {
      final from = _levels[key];
      _levels[key] = from == null || still ? value : from + (value - from) * (1 - exp(-span / 320));
      final shown = picked == null || picked.contains(key) ? 1.0 : 0.32, was = _shown[key] ?? shown;
      _shown[key] = still ? shown : was + (shown - was) * (1 - exp(-span / 110));
    }
    for (final drop in drops) {
      for (final link in drop.path.links) {
        heat[link] = min(1, (heat[link] ?? 0) + span / 400);
      }
    }
    heat.updateAll((_, value) => value * exp(-span / 1100));
    _arrive([
      for (final drop in drops)
        if (now - drop.start >= drop.span) drop,
    ]);
    rings.removeWhere((ring) => now - ring.start > ringSpan);
    if (_captionEnds.values.any((end) => end < now)) {
      _captionEnds.removeWhere((_, end) => end < now);
      captions.value = [
        for (final each in captions.value)
          if (_captionEnds.containsKey(each.id)) each,
      ];
    }
    notifyListeners();
  }

  /// Forgets what was under way: another moment is shown.
  void clear() {
    drops.clear();
    rings.clear();
    _captionEnds.clear();
    captions.value = const [];
  }

  @override
  void dispose() {
    captions.dispose();
    super.dispose();
  }
}
