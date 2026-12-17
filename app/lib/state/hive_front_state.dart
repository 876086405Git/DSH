import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What of the hive the person has before them: a room's id, '' for the whole hive, null
/// for neither. The pages report it (ui/hive/hive_front.dart).
class HiveFront extends Notifier<String?> {
  final _pages = <Object, String>{};

  @override
  String? build() => null;

  void show(Object page, String room) {
    _pages[page] = room;
    state = room;
  }

  void hide(Object page) {
    if (!ref.mounted) return;
    _pages.remove(page);
    state = _pages.values.lastOrNull;
  }
}

final hiveFrontProvider = NotifierProvider<HiveFront, String?>(HiveFront.new);
