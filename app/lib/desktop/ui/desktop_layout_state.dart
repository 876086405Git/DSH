// What the person chose about the desktop window's columns, kept across launches: how wide
// the sidebar is and whether it is folded, and which part of the app is in front.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The four places the sidebar leads to, in the order of Ctrl+1…4.
enum DesktopSection { chat, hive, devices, agents }

@immutable
class DesktopLayout {
  const DesktopLayout({this.sidebarWidth = defaultWidth, this.folded = false, this.loaded = false});

  static const defaultWidth = 284.0;
  static const minWidth = 232.0;
  static const maxWidth = 400.0;
  static const foldedWidth = 68.0;

  final double sidebarWidth;
  final bool folded;
  final bool loaded;

  DesktopLayout copyWith({double? sidebarWidth, bool? folded}) =>
      DesktopLayout(sidebarWidth: sidebarWidth ?? this.sidebarWidth, folded: folded ?? this.folded, loaded: loaded);

  @override
  bool operator ==(Object other) =>
      other is DesktopLayout && other.sidebarWidth == sidebarWidth && other.folded == folded && other.loaded == loaded;

  @override
  int get hashCode => Object.hash(sidebarWidth, folded, loaded);
}

class DesktopLayoutController extends Notifier<DesktopLayout> {
  static const widthKey = 'desktop_sidebar_width';
  static const foldedKey = 'desktop_sidebar_folded';

  @override
  DesktopLayout build() {
    _load();
    return const DesktopLayout();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      state = DesktopLayout(
        sidebarWidth: (prefs.getDouble(widthKey) ?? DesktopLayout.defaultWidth).clamp(
          DesktopLayout.minWidth,
          DesktopLayout.maxWidth,
        ),
        folded: prefs.getBool(foldedKey) ?? false,
        loaded: true,
      );
    } catch (_) {
      // No preferences backend: the defaults, for this run.
    }
  }

  /// While dragging; [keep] once the hand lets go.
  void resize(double width) =>
      state = state.copyWith(sidebarWidth: width.clamp(DesktopLayout.minWidth, DesktopLayout.maxWidth));

  Future<void> keep() async {
    try {
      await (await SharedPreferences.getInstance()).setDouble(widthKey, state.sidebarWidth);
    } catch (_) {}
  }

  Future<void> setFolded(bool folded) async {
    state = state.copyWith(folded: folded);
    try {
      await (await SharedPreferences.getInstance()).setBool(foldedKey, folded);
    } catch (_) {}
  }

  Future<void> toggle() => setFolded(!state.folded);
}

final desktopLayoutProvider = NotifierProvider<DesktopLayoutController, DesktopLayout>(DesktopLayoutController.new);

class DesktopSectionController extends Notifier<DesktopSection> {
  @override
  DesktopSection build() => DesktopSection.chat;

  void show(DesktopSection section) => state = section;
}

final desktopSectionProvider = NotifierProvider<DesktopSectionController, DesktopSection>(DesktopSectionController.new);

/// The first run is over (or was skipped) on this computer.
class DesktopFirstRunController extends Notifier<bool?> {
  static const key = 'desktop_first_run_done';

  @override
  bool? build() {
    _load();
    return null;
  }

  Future<void> _load() async {
    try {
      final done = (await SharedPreferences.getInstance()).getBool(key) ?? false;
      if (ref.mounted) state = done;
    } catch (_) {
      if (ref.mounted) state = true;
    }
  }

  Future<void> finish() async {
    state = true;
    try {
      await (await SharedPreferences.getInstance()).setBool(key, true);
    } catch (_) {}
  }

  /// Shows the desktop setup wizard again (设置 → 重新打开安装向导).
  Future<void> reopen() async {
    state = false;
    try {
      await (await SharedPreferences.getInstance()).setBool(key, false);
    } catch (_) {}
  }
}

/// Null until read.
final desktopFirstRunDoneProvider = NotifierProvider<DesktopFirstRunController, bool?>(DesktopFirstRunController.new);
