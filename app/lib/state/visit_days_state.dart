// The days DSH Go was opened, kept on this phone only: the drawer's calendar
// lights a bubble for each (lib/ui/shell/visit_calendar.dart). A day counts
// once the app is in front on it (the phone's date); nothing here leaves the
// phone, and nothing but the dates is kept.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notify_state.dart' show appForegroundProvider;

/// A day as `yyyymmdd`, the phone's date.
int dayKey(DateTime day) => day.year * 10000 + day.month * 100 + day.day;

/// The day before [key].
int _dayBefore(int key) => dayKey(DateTime(key ~/ 10000, key ~/ 100 % 100, key % 100 - 1));

@immutable
class VisitDays {
  const VisitDays({this.days = const {}, this.lit, this.loaded = false});

  /// Every day the app was opened, as [dayKey]s.
  final Set<int> days;

  /// The last day whose bubble the calendar lit up in front of the person.
  final int? lit;

  final bool loaded;

  /// The first day kept: the calendar has nothing to say before it.
  int? get first => days.isEmpty ? null : days.reduce((a, b) => a < b ? a : b);

  /// Days in a row up to [day], counting [day] only if [withDay].
  int streakTo(int day, {bool withDay = true}) {
    var n = withDay && days.contains(day) ? 1 : 0;
    for (var d = _dayBefore(day); days.contains(d); d = _dayBefore(d)) {
      n++;
    }
    return n;
  }

  /// Days opened in [year]-[month].
  int inMonth(int year, int month) {
    final from = year * 10000 + month * 100;
    return days.where((d) => d > from && d < from + 100).length;
  }

  /// The longest run of days in a row.
  int get longest {
    var best = 0;
    for (final d in days) {
      if (days.contains(_dayBefore(d))) continue;
      var n = 1;
      for (var next = DateTime(d ~/ 10000, d ~/ 100 % 100, d % 100 + 1); days.contains(dayKey(next));) {
        n++;
        next = DateTime(next.year, next.month, next.day + 1);
      }
      if (n > best) best = n;
    }
    return best;
  }

  VisitDays copyWith({Set<int>? days, int? lit}) =>
      VisitDays(days: days ?? this.days, lit: lit ?? this.lit, loaded: true);
}

/// Today as the phone says (tests set it).
final visitClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final visitDaysProvider = NotifierProvider<VisitDaysController, VisitDays>(VisitDaysController.new);

class VisitDaysController extends Notifier<VisitDays> {
  static const _daysKey = 'visits.days';
  static const _litKey = 'visits.lit';

  int get today => dayKey(ref.read(visitClockProvider)());

  /// Next midnight, while the app is in front.
  Timer? _midnight;

  @override
  VisitDays build() {
    ref.listen(appForegroundProvider, (_, front) {
      if (front) unawaited(mark());
      _watchMidnight(front);
    });
    ref.onDispose(() => _midnight?.cancel());
    unawaited(_load());
    return const VisitDays();
  }

  /// In front across midnight: the new day counts as it comes.
  void _watchMidnight(bool front) {
    _midnight?.cancel();
    if (!front || !state.loaded) return;
    final now = ref.read(visitClockProvider)();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
      unawaited(mark());
      _watchMidnight(true);
    });
  }

  Future<void> _load() async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } on Object {
      return; // No preferences on this platform (tests): nothing is counted.
    }
    final days = {...?prefs.getStringList(_daysKey)?.map(int.tryParse).nonNulls};
    if (!ref.mounted) return;
    state = VisitDays(days: days, lit: prefs.getInt(_litKey), loaded: true);
    _watchMidnight(ref.read(appForegroundProvider));
    await mark();
  }

  /// Counts today, if it isn't yet.
  Future<void> mark() async {
    final day = today;
    if (!state.loaded || state.days.contains(day)) return;
    state = state.copyWith(days: {...state.days, day});
    await (await SharedPreferences.getInstance()).setStringList(_daysKey, [for (final d in state.days) '$d']);
  }

  /// Today's bubble has been lit up in front of the person.
  Future<void> light() async {
    final day = today;
    if (state.lit == day) return;
    state = state.copyWith(lit: day);
    await (await SharedPreferences.getInstance()).setInt(_litKey, day);
  }
}
