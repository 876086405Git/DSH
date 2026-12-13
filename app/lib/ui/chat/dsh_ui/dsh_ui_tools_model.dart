part of 'dsh_ui_model.dart';

// `timer` and `countdown` of a live model card: a pomodoro or kitchen timer
// started and paused on the phone, a stopwatch, or the time left until a
// moment (an exam, a launch, New Year).

/// What a [DshUiTimer] counts.
enum DshUiTimerMode {
  /// Down from [DshUiTimer.seconds], started by the person.
  down,

  /// Up from zero, started by the person.
  up,

  /// The time left until [DshUiTimer.until]; always running.
  until,
}

/// The longest a timer may count down: a day.
const dshUiTimerLongest = 24 * 3600;

final class DshUiTimer extends DshUiNode {
  const DshUiTimer({required super.path, required this.mode, this.label, this.seconds = 0, this.until});

  final DshUiTimerMode mode;
  final String? label;

  /// For [DshUiTimerMode.down]: 1 s to a day.
  final int seconds;

  /// For [DshUiTimerMode.until].
  final DateTime? until;
}

DshUiNode _timer(Map<String, Object?> raw, String path, _Ctx ctx) {
  final label = _clip(_string(raw['label'] ?? raw['title']), DshUiLimits.label);
  final rawUntil = raw['until'] ?? raw['to'] ?? raw['date'];
  if (raw['type'] == 'countdown' || rawUntil != null) {
    final until = rawUntil is String ? DateTime.tryParse(rawUntil.trim()) : null;
    if (until == null) return ctx.broken('$path.until', appL10n.viewUiTimerUntil, type: 'countdown');
    return DshUiTimer(path: path, mode: DshUiTimerMode.until, label: label, until: until);
  }
  final rawSeconds = raw['seconds'] ?? raw['duration'];
  final minutes = raw['minutes'];
  // Capped before rounding: a day and a bit is plenty, and `1e308 * 60`
  // would be infinite.
  const ceiling = dshUiTimerLongest + 1.0;
  final seconds = switch ((rawSeconds, minutes)) {
    (final num s, _) when s.isFinite => s.clamp(-1.0, ceiling).round(),
    (null, final num m) when m.isFinite => (m.clamp(-1.0, ceiling / 60) * 60).round(),
    _ => null,
  };
  if (seconds == null || seconds <= 0) {
    if (rawSeconds == null && minutes == null) {
      return DshUiTimer(path: path, mode: DshUiTimerMode.up, label: label);
    }
    return ctx.broken('$path.seconds', appL10n.viewUiTimerSeconds, type: 'timer');
  }
  if (seconds > dshUiTimerLongest) ctx.note('$path.seconds', appL10n.viewUiTimerSeconds);
  return DshUiTimer(path: path, mode: DshUiTimerMode.down, label: label, seconds: seconds.clamp(1, dshUiTimerLongest));
}

// ───────────────────────── checklist ─────────────────────────

/// Items a checklist may hold.
const dshUiChecklistItems = 30;

/// One line of a [DshUiChecklist].
final class DshUiCheckItem {
  const DshUiCheckItem(this.label, {this.detail, this.done = false});

  final String label;
  final String? detail;

  /// Ticked from the start (the model's own "already done").
  final bool done;
}

/// `checklist`: lines the person ticks off on the phone (a packing list, the
/// steps of a recipe). The ticks stay with the message; nothing is sent.
final class DshUiChecklist extends DshUiNode {
  const DshUiChecklist({required super.path, required this.items, this.label, super.truncation});

  final String? label;
  final List<DshUiCheckItem> items;
}

DshUiNode _checklist(Map<String, Object?> raw, String path, _Ctx ctx) {
  final rawItems = raw['items'] ?? raw['options'];
  if (rawItems is! List || rawItems.isEmpty) {
    return ctx.broken('$path.items', appL10n.viewUiNoOptions, type: 'checklist');
  }
  final items = <DshUiCheckItem>[];
  for (final item in rawItems) {
    if (items.length == dshUiChecklistItems) break;
    final label = _string(item is Map ? item['label'] ?? item['text'] : item)?.trim();
    if (label == null || label.isEmpty) continue;
    items.add(
      DshUiCheckItem(
        _clip(label, DshUiLimits.label)!,
        detail: item is Map ? _clip(_string(item['detail'])?.trim(), DshUiLimits.label) : null,
        done: item is Map && (item['done'] == true || item['checked'] == true),
      ),
    );
  }
  if (items.isEmpty) return ctx.broken('$path.items', appL10n.viewUiNoOptions, type: 'checklist');
  final cut = rawItems.length > dshUiChecklistItems;
  if (cut) ctx.note('$path.items', appL10n.viewUiItemLimit(rawItems.length, dshUiChecklistItems));
  return DshUiChecklist(
    path: path,
    label: _clip(_string(raw['label'] ?? raw['title']), DshUiLimits.label),
    items: List.unmodifiable(items),
    truncation: cut ? appL10n.viewUiTruncated(appL10n.viewUiChecklistFirst(dshUiChecklistItems)) : null,
  );
}
