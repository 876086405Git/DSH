// The window itself, as the title bar needs it. The desktop app gives the real one; until
// then, and in tests, a window that does nothing.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract class WindowControls {
  /// Maximized or not: the middle key draws restore or maximize.
  ValueListenable<bool> get maximized;

  /// False where the system draws its own keys (macOS): the title bar leaves room for them.
  bool get drawsKeys;

  void minimize();
  void toggleMaximize();

  /// Closing the window; the host keeps running.
  void close();

  /// A press on the empty title bar moves the window.
  void startDragging();
}

class _StillWindow implements WindowControls {
  @override
  final ValueNotifier<bool> maximized = ValueNotifier(false);

  @override
  bool get drawsKeys => true;

  @override
  void minimize() {}

  @override
  void toggleMaximize() => maximized.value = !maximized.value;

  @override
  void close() {}

  @override
  void startDragging() {}
}

final windowControlsProvider = Provider<WindowControls>((ref) => _StillWindow());
