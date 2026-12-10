// 书架 (docs/design/roleplay-roadmap.md P1): how the characters are ordered
// and which are kept at the front. Kept on this phone, not in the tavern.

import 'dart:async';

import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 最近聊过 (the engine's own order: newest chat, else newest import), by
/// name, or 最近导入.
enum TavernShelfOrder { recent, name, imported }

class TavernShelf {
  const TavernShelf({this.order = TavernShelfOrder.recent, this.favorites = const {}});

  final TavernShelfOrder order;

  /// Character ids kept first.
  final Set<String> favorites;

  TavernShelf copyWith({TavernShelfOrder? order, Set<String>? favorites}) =>
      TavernShelf(order: order ?? this.order, favorites: favorites ?? this.favorites);
}

/// [characters] as the shelf shows them: favourites first, each part in
/// [shelf]'s order. Equal keys keep the list's own order.
List<TavernCharacter> tavernShelfSort(List<TavernCharacter> characters, TavernShelf shelf) {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime recent(TavernCharacter c) => c.lastChatAt ?? c.importedAt ?? epoch;
  int byOrder(TavernCharacter a, TavernCharacter b) => switch (shelf.order) {
    TavernShelfOrder.recent => recent(b).compareTo(recent(a)),
    TavernShelfOrder.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    TavernShelfOrder.imported => (b.importedAt ?? epoch).compareTo(a.importedAt ?? epoch),
  };
  final indexed = characters.indexed.toList()
    ..sort((x, y) {
      final (i, a) = x;
      final (j, b) = y;
      final fa = shelf.favorites.contains(a.id), fb = shelf.favorites.contains(b.id);
      if (fa != fb) return fa ? -1 : 1;
      final c = byOrder(a, b);
      return c != 0 ? c : i.compareTo(j);
    });
  return [for (final (_, c) in indexed) c];
}

class TavernShelfController extends Notifier<TavernShelf> {
  static const orderKey = 'tavern.shelf.order';
  static const favoritesKey = 'tavern.shelf.favorites';

  // Until the first successful read, edits describe only the touched keys.
  // An explicit removal must survive even when its old star is still loading.
  Map<String, bool>? _earlyFavorites = {};
  var _orderChanged = false;

  @override
  TavernShelf build() {
    unawaited(_load());
    return const TavernShelf();
  }

  Future<void> _load() async {
    try {
      _restore(await SharedPreferences.getInstance());
    } catch (_) {
      // No preferences backend (tests): the defaults.
    }
  }

  Set<String> _storedFavorites(SharedPreferences prefs, Map<String, bool> edits) {
    final stored = prefs.get(favoritesKey);
    final favorites = {if (stored is List) ...stored.whereType<String>()};
    for (final edit in edits.entries) {
      edit.value ? favorites.add(edit.key) : favorites.remove(edit.key);
    }
    return favorites;
  }

  void _restore(SharedPreferences prefs) {
    final edits = _earlyFavorites;
    if (edits == null || !ref.mounted) return;
    final loaded = TavernShelf(
      order: _orderChanged
          ? state.order
          : TavernShelfOrder.values.asNameMap()[prefs.get(orderKey)] ?? TavernShelfOrder.recent,
      favorites: _storedFavorites(prefs, edits),
    );
    _earlyFavorites = null;
    state = loaded;
  }

  Future<void> setOrder(TavernShelfOrder order) async {
    _orderChanged = true;
    state = state.copyWith(order: order);
    await _save((prefs) => prefs.setString(orderKey, order.name));
  }

  Future<void> setFavorite(String characterId, bool favorite) async {
    final early = _earlyFavorites;
    early?[characterId] = favorite;
    final favorites = {...state.favorites};
    favorite ? favorites.add(characterId) : favorites.remove(characterId);
    state = state.copyWith(favorites: favorites);
    await _save((prefs) {
      final merged = early == null ? favorites : _storedFavorites(prefs, early);
      return prefs.setStringList(favoritesKey, merged.toList()..sort());
    });
  }

  Future<void> _save(Future<bool> Function(SharedPreferences prefs) write) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _restore(prefs);
      await write(prefs);
    } catch (_) {}
  }
}

final tavernShelfProvider = NotifierProvider<TavernShelfController, TavernShelf>(TavernShelfController.new);
