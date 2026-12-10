// 快速回复 (docs/design/roleplay-ui.md §6): lines you send often, one tap from
// the composer. Kept in preferences, the same for every chat; the quick
// replies a card carries come later, with the engine's support.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TavernQuickReplies extends Notifier<List<String>> {
  static const key = 'tavern.quickReplies';

  Future<void>? _loading;

  @override
  List<String> build() {
    _loading = _load();
    return const [];
  }

  Future<void> _load() async {
    List<String>? stored;
    try {
      stored = (await SharedPreferences.getInstance()).getStringList(key);
    } catch (_) {
      // No preferences backend (tests): none.
    }
    if (ref.mounted) state = List.unmodifiable(stored ?? const <String>[]);
    _loading = null;
  }

  Future<void> _edit(List<String> Function(List<String>) change) async {
    if (_loading case final loading?) await loading;
    if (!ref.mounted) return;
    final next = change(state);
    if (identical(next, state)) return;
    state = List.unmodifiable(next.where((r) => r.trim().isNotEmpty));
    try {
      await (await SharedPreferences.getInstance()).setStringList(key, state);
    } catch (_) {}
  }

  /// Replaces the list; blank lines are dropped.
  Future<void> set(List<String> replies) => _edit((_) => replies);

  Future<void> add(String reply) => _edit((current) => [...current, reply]);

  /// Adds lines from an imported set once, in file order.
  Future<int> addImported(Iterable<String> replies) async {
    var count = 0;
    await _edit((current) {
      final seen = current.toSet();
      final added = replies.where((reply) => reply.trim().isNotEmpty && seen.add(reply)).toList();
      count = added.length;
      return added.isEmpty ? current : [...current, ...added];
    });
    return count;
  }

  Future<void> replaceAt(int index, String reply) => _edit((current) => [...current]..[index] = reply);

  Future<void> removeAt(int index) => _edit((current) => [...current]..removeAt(index));
}

final tavernQuickRepliesProvider = NotifierProvider<TavernQuickReplies, List<String>>(TavernQuickReplies.new);
