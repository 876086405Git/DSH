import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Signals a completed character handoff to social controllers already alive.
/// A phone that has never used the neighborhood only touches this integer.
final socialRosterChangeProvider = NotifierProvider<SocialRosterChange, int>(SocialRosterChange.new);

class SocialRosterChange extends Notifier<int> {
  @override
  int build() => 0;

  void changed() {
    if (ref.mounted) state++;
  }
}
