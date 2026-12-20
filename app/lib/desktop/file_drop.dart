// Desktop window file drag-and-drop coordinator over `dsh/windows`.
//
// Only the frontmost visible drop target receives hover state and dropped file
// paths. When no target is active (e.g. Settings, Devices, FirstRun, or an
// offline chat), Windows is told `setDropEnabled(false)` so the OS shows the
// native no-drop cursor instead of an unusable drop overlay.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:flutter/services.dart';

import 'windows_channel.dart';

class DesktopDropHover {
  const DesktopDropHover({this.active = false, this.count = 0, this.targetId});

  static const idle = DesktopDropHover();

  final bool active;
  final int count;

  /// Token identifying which active drop scope should display the overlay.
  final Object? targetId;
}

class DesktopDropTargetEntry {
  DesktopDropTargetEntry({required this.id, required this.onDrop});

  final Object id;
  final void Function(List<String> paths) onDrop;
}

class DesktopFileDrop {
  DesktopFileDrop._();

  static final instance = DesktopFileDrop._();

  final _hover = ValueNotifier<DesktopDropHover>(DesktopDropHover.idle);
  final _targets = <DesktopDropTargetEntry>[];
  bool _listening = false;
  bool _nativeEnabled = false;

  @visibleForTesting
  bool? debugIsWindows;

  ValueListenable<DesktopDropHover> get hover => _hover;

  bool get _supported => debugIsWindows ?? Platform.isWindows;

  Object? get _activeTargetId => _targets.isEmpty ? null : _targets.last.id;

  void register(DesktopDropTargetEntry entry) {
    _ensureListening();
    _targets.removeWhere((e) => identical(e.id, entry.id));
    _targets.add(entry);
    if (_hover.value.active) {
      _hover.value = DesktopDropHover(active: true, count: _hover.value.count, targetId: _activeTargetId);
    }
    _syncNativeEnabled();
  }

  void unregister(Object id) {
    final before = _targets.length;
    _targets.removeWhere((e) => identical(e.id, id));
    if (_targets.length == before) return;
    if (_targets.isEmpty) {
      _hover.value = DesktopDropHover.idle;
    } else if (_hover.value.active) {
      _hover.value = DesktopDropHover(active: true, count: _hover.value.count, targetId: _activeTargetId);
    }
    _syncNativeEnabled();
  }

  void _ensureListening() {
    if (_listening || !_supported) return;
    _listening = true;
    addWindowsCallHandler('onDropHover', _onDropHover);
    addWindowsCallHandler('onDropFiles', _onDropFiles);
  }

  void _syncNativeEnabled() {
    if (!_supported) return;
    final want = _targets.isNotEmpty;
    if (want == _nativeEnabled) return;
    _nativeEnabled = want;
    unawaited(_setDropEnabled(want));
  }

  Future<void> _setDropEnabled(bool enabled) async {
    try {
      await windowsChannel.invokeMethod<bool>('setDropEnabled', enabled);
    } on MissingPluginException {
      // Non-Windows or widget test without native runner.
    } on PlatformException {
      // Best-effort sync.
    }
  }

  Future<Object?> _onDropHover(Object? arguments) async {
    if (arguments is! Map) return null;
    final active = arguments['active'] == true && _targets.isNotEmpty;
    final rawCount = arguments['count'];
    final count = rawCount is int && rawCount > 0 ? rawCount : 0;
    _hover.value = active
        ? DesktopDropHover(active: true, count: count, targetId: _activeTargetId)
        : DesktopDropHover.idle;
    return null;
  }

  Future<Object?> _onDropFiles(Object? arguments) async {
    _hover.value = DesktopDropHover.idle;
    if (_targets.isEmpty || arguments is! List) return null;
    final paths = [
      for (final item in arguments)
        if (item is String && item.isNotEmpty) item,
    ];
    if (paths.isEmpty) return null;
    _targets.last.onDrop(paths);
    return null;
  }

  @visibleForTesting
  void debugReset() {
    _targets.clear();
    _hover.value = DesktopDropHover.idle;
    if (_listening) {
      removeWindowsCallHandler('onDropHover');
      removeWindowsCallHandler('onDropFiles');
      _listening = false;
    }
    _nativeEnabled = false;
    debugIsWindows = null;
  }
}
