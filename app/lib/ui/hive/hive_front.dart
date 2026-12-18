import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/hive_front_state.dart';
import '../../state/settings_state.dart';

/// Says that the person has [room] before them ('' for the whole hive) while the page is on
/// top, so that nobody tells them what they can see.
class HiveInFront extends ConsumerStatefulWidget {
  const HiveInFront({super.key, this.room = '', required this.child});

  final String room;
  final Widget child;

  @override
  ConsumerState<HiveInFront> createState() => _HiveInFrontState();
}

class _HiveInFrontState extends ConsumerState<HiveInFront> {
  late final _pages = ref.read(hiveFrontProvider.notifier);
  bool _front = false;

  /// Not while the tree is being built.
  void _tell(bool front) => scheduleMicrotask(() {
    if (front) {
      _pages.show(this, widget.room);
      // From now on every conversation shows the way back here (hive_key.dart).
      unawaited(ref.read(settingsProvider.notifier).markHiveSeen());
    } else {
      _pages.hide(this);
    }
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A part of the desktop window behind another keeps its pages but stops ticking.
    final front = (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.valuesOf(context).enabled;
    if (front != _front) _tell(_front = front);
  }

  @override
  void dispose() {
    if (_front) _tell(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
