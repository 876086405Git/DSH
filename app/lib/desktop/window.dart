// The desktop window (docs/design/desktop.md): no system title bar, a minimum size, where it
// was last, and a tray icon that keeps the app, and the host behind it, running when the window
// is closed. The screens draw their own title bar and use this for what it does:
//
//   DesktopWindow.instance.dragArea(child: ...)   the bar's empty part moves the window
//   .minimize() / .toggleMaximize() / .close()    the system buttons; close hides to the tray
//   .isMaximized                                  the maximise button's icon
//   .onPairRequested                              the tray's 配对手机 (see [consumePairRequest])
//
// Nothing here runs off the desktop: [init] does nothing there.

import 'dart:async';
import 'dart:io' show File, Platform, exit;

import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/l10n.dart';
import '../state/locale_state.dart' show AppLanguageController;
import 'platform.dart';
import 'window_controls.dart';

class DesktopWindow with WindowListener, TrayListener implements WindowControls {
  DesktopWindow._();

  static final instance = DesktopWindow._();

  @visibleForTesting
  static bool reachable(Rect rect, Rect area) {
    final overlap = area.intersect(rect);
    final title = area.intersect(Rect.fromLTWH(rect.left, rect.top, rect.width, 40));
    return overlap.width >= 120 && overlap.height >= 60 && title.height >= 24;
  }

  static const minimumSize = Size(880, 600);
  static const _defaultSize = Size(1180, 760);
  static const _trayIcon = 'desktop/app_icon.ico';
  static const _closeToTrayKey = 'desktop.close_to_tray';
  static const _boundsKey = 'desktop.window_bounds';
  static const _maximizedKey = 'desktop.window_maximized';
  static const _windowsChannel = MethodChannel('dsh/windows');

  final isMaximized = ValueNotifier(false);

  @override
  ValueListenable<bool> get maximized => isMaximized;

  @override
  bool get drawsKeys => true;

  /// Closing the window hides it to the tray (设置). Off, closing quits.
  final closeToTray = ValueNotifier(true);

  final _pairRequests = StreamController<void>.broadcast();
  bool _pairPending = false;
  bool _trayReady = false;
  bool _nativeWindowsTray = false;
  bool _softwareRender = false;
  bool _switchingRenderMode = false;
  Locale? _trayLocale;
  bool _quitting = false;
  Timer? _saveBounds;
  SharedPreferences? _prefs;

  @visibleForTesting
  bool get isTrayReady => _trayReady;

  @visibleForTesting
  bool get isSoftwareRender => _softwareRender;

  @visibleForTesting
  void Function(int code) debugExit = exit;

  @visibleForTesting
  Duration debugQuitGrace = const Duration(milliseconds: 250);

  @visibleForTesting
  bool? debugUseNativeWindowsTray;

  /// The tray menu's 配对手机: the screens show the pairing page. The window is already in front.
  Stream<void> get onPairRequested => _pairRequests.stream;

  /// True once if a pairing was asked for before anyone listened (the window may have been hidden
  /// and the screens not built yet).
  bool consumePairRequest() {
    final pending = _pairPending;
    _pairPending = false;
    return pending;
  }

  /// Sets the window up and shows it where it was. Call once, before `runApp`.
  Future<void> init() async {
    if (!isDesktop) return;
    final prefs = _prefs = await SharedPreferences.getInstance();
    closeToTray.value = prefs.getBool(_closeToTrayKey) ?? true;
    // Resolve startup language before creating the tray menu so English systems never start with Chinese labels.
    AppLocale.use(
      AppLocale.resolve(
        AppLanguageController.initial.locale,
        WidgetsBinding.instance.platformDispatcher.locales,
      ),
    );
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    final bounds = await _storedBounds(prefs);
    final maximized = prefs.getBool(_maximizedKey) ?? false;
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: bounds?.size ?? _defaultSize,
        minimumSize: minimumSize,
        center: bounds == null,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
      () async {
        if (bounds != null) await windowManager.setBounds(bounds);
        if (maximized) await windowManager.maximize();
        await windowManager.show();
        await windowManager.focus();
      },
    );
    isMaximized.value = maximized;
    await _initTray();
  }

  Future<void> setCloseToTray(bool value) async {
    closeToTray.value = value;
    await _prefs?.setBool(_closeToTrayKey, value);
  }

  Widget dragArea({required Widget child}) => isDesktop ? DragToMoveArea(child: child) : child;

  /// Edges and corners that resize a window drawn without a frame.
  Widget resizeArea({required Widget child}) => isDesktop ? DragToResizeArea(child: child) : child;

  @override
  void minimize() => unawaited(windowManager.minimize());

  @override
  void startDragging() => unawaited(windowManager.startDragging());

  @override
  void toggleMaximize() => unawaited(_toggleMaximize());

  Future<void> _toggleMaximize() async {
    // Query live native state so Aero Snap / Win+Up never leaves isMaximized stale.
    final maximized = await windowManager.isMaximized();
    if (maximized) {
      await windowManager.unmaximize();
      isMaximized.value = false;
    } else {
      await windowManager.maximize();
      isMaximized.value = true;
    }
  }

  /// The close button: to the tray if that is on and there is one, else quit.
  @override
  void close() => unawaited(closeToTray.value && _trayReady ? windowManager.hide() : quit());

  /// Shows the window and brings it to the front, from the tray or a second start.
  Future<void> bringForward() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await _saveNow();
    } on Object {
      // Saving bounds must never block exiting.
    }
    await _destroyTray();
    windowManager.removeListener(this);
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } on Object {
      // Fall through to process exit if the window channel is already gone.
    }
    // Give the Win32 message loop a brief turn to unwind WM_QUIT cleanly; fallback for runners that do not exit.
    if (debugQuitGrace > Duration.zero) {
      await Future<void>.delayed(debugQuitGrace);
    }
    debugExit(0);
  }

  Future<Rect?> _storedBounds(SharedPreferences prefs) async {
    final raw = prefs.getStringList(_boundsKey);
    if (raw == null || raw.length != 4) return null;
    final v = raw.map(double.tryParse).toList();
    if (v.any((e) => e == null)) return null;
    final rect = Rect.fromLTWH(v[0]!, v[1]!, v[2]!, v[3]!);
    if (rect.width < minimumSize.width || rect.height < minimumSize.height) return null;
    // A window left on a screen that is gone would open out of reach.
    final displays = await screenRetriever.getAllDisplays();
    final visible = displays.any((d) {
      final area = (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size);
      return reachable(rect, area);
    });
    return visible ? rect : null;
  }

  bool get _useNativeWindowsTray => debugUseNativeWindowsTray ?? Platform.isWindows;

  List<Map<String, Object?>> _nativeMenuItems(L10n l10n) => [
    {'key': 'open', 'label': l10n.desktopWindowTrayOpen},
    {'key': 'pair', 'label': l10n.desktopWindowTrayPair},
    {'separator': true},
    {
      'key': 'toggle_render_mode',
      'label': _softwareRender ? l10n.desktopWindowTrayHardwareRender : l10n.desktopWindowTraySoftwareRender,
    },
    {'separator': true},
    {'key': 'quit', 'label': l10n.desktopWindowTrayQuit},
  ];

  Future<void> _syncRenderMode() async {
    try {
      final raw = await _windowsChannel.invokeMethod<Object?>('getRenderMode');
      if (raw is Map) {
        _softwareRender = raw['effective'] == 'software';
      }
    } on Object {
      // Older runners or tests without getRenderMode keep the default hardware label.
    }
  }

  Future<void> _toggleRenderModeAndRestart() async {
    if (_quitting || _switchingRenderMode || !_nativeWindowsTray) return;
    _switchingRenderMode = true;
    final nextMode = _softwareRender ? 'auto' : 'software';
    try {
      final ok = await _windowsChannel.invokeMethod<bool>('setRenderMode', {'mode': nextMode, 'restart': true});
      if (ok == true) {
        _softwareRender = nextMode == 'software';
        await quit();
      }
    } on Object catch (e, s) {
      debugPrint('Render mode switch failed: $e\n$s');
    } finally {
      _switchingRenderMode = false;
    }
  }

  static String _windowsTrayIconPath() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return '$exeDir\\data\\flutter_assets\\desktop\\app_icon.ico';
  }

  Future<void> _initTray() async {
    if (_useNativeWindowsTray) {
      try {
        await _syncRenderMode();
        _windowsChannel.setMethodCallHandler(_onWindowsCall);
        final ok = await _windowsChannel.invokeMethod<bool>('trayInit', {
          'iconPath': _windowsTrayIconPath(),
          'toolTip': appL10n.desktopWindowTrayTip,
          'items': _nativeMenuItems(appL10n),
        });
        if (ok == true) {
          _nativeWindowsTray = true;
          _trayReady = true;
          return;
        }
        _windowsChannel.setMethodCallHandler(null);
      } on Object catch (e, s) {
        // Explorer can accept a later NIM_ADD even when trayInit failed.
        debugPrint('Tray unavailable: $e\n$s');
      }
      return;
    }

    try {
      await trayManager.setIcon(_trayIcon);
      await trayManager.setToolTip(appL10n.desktopWindowTrayTip);
      await _setTrayMenu(appL10n);
      trayManager.addListener(this);
      _nativeWindowsTray = false;
      _trayReady = true;
    } on Object catch (e, s) {
      // No tray (the shell lacks one): closing then quits, as it has nowhere to hide to.
      debugPrint('Tray unavailable: $e\n$s');
    }
  }

  Future<void> _destroyTray() async {
    if (!_trayReady && !_nativeWindowsTray) return;
    _trayReady = false;
    try {
      if (_nativeWindowsTray) {
        _nativeWindowsTray = false;
        _windowsChannel.setMethodCallHandler(null);
        await _windowsChannel.invokeMethod<void>('trayDestroy');
      } else {
        trayManager.removeListener(this);
        await trayManager.destroy();
      }
    } on Object {
      // Ignore shutdown errors while tearing down the tray.
    }
  }

  /// The tray menu in the current language; call again after it changes.
  Future<void> _setTrayMenu(L10n l10n) => trayManager.setContextMenu(
    Menu(
      items: [
        MenuItem(key: 'open', label: l10n.desktopWindowTrayOpen),
        MenuItem(key: 'pair', label: l10n.desktopWindowTrayPair),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: l10n.desktopWindowTrayQuit),
      ],
    ),
  );

  Future<void> refreshTrayMenu({Locale? locale}) async {
    _trayLocale = locale;
    if (!_trayReady) return;
    final l10n = locale == null ? appL10n : AppLocale.lookup(locale);
    try {
      if (_nativeWindowsTray) {
        await _windowsChannel.invokeMethod<void>('trayUpdate', {
          'toolTip': l10n.desktopWindowTrayTip,
          'items': _nativeMenuItems(l10n),
        });
      } else {
        await trayManager.setToolTip(l10n.desktopWindowTrayTip);
        await _setTrayMenu(l10n);
      }
    } on Object {
      // Keep running if the tray shell cannot be updated.
    }
  }

  Future<Object?> _onWindowsCall(MethodCall call) async {
    if (call.method == 'onTrayAction' && call.arguments is String) {
      _handleTrayAction(call.arguments as String);
    }
    return null;
  }

  void _handleTrayAction(String key) {
    switch (key) {
      case 'restored':
        _nativeWindowsTray = true;
        _trayReady = true;
        unawaited(refreshTrayMenu(locale: _trayLocale));
      case 'unavailable':
        _trayReady = false;
      case 'open':
        unawaited(bringForward());
      case 'pair':
        _pairPending = !_pairRequests.hasListener;
        unawaited(bringForward());
        _pairRequests.add(null);
      case 'toggle_render_mode':
        unawaited(_toggleRenderModeAndRestart());
      case 'quit':
        unawaited(quit());
    }
  }

  @visibleForTesting
  Future<void> debugInitTray() => _initTray();

  @visibleForTesting
  void debugReset() {
    _saveBounds?.cancel();
    _saveBounds = null;
    _prefs = null;
    _pairPending = false;
    _trayReady = false;
    _nativeWindowsTray = false;
    _softwareRender = false;
    _switchingRenderMode = false;
    _trayLocale = null;
    _quitting = false;
    closeToTray.value = true;
    isMaximized.value = false;
    debugUseNativeWindowsTray = null;
    debugExit = exit;
    debugQuitGrace = const Duration(milliseconds: 250);
    _windowsChannel.setMethodCallHandler(null);
  }

  Future<void> _saveNow() async {
    _saveBounds?.cancel();
    final prefs = _prefs;
    if (prefs == null) return;
    final maximized = await windowManager.isMaximized();
    await prefs.setBool(_maximizedKey, maximized);
    // The maximised rectangle would come back as the restored size.
    if (maximized || await windowManager.isMinimized()) return;
    final r = await windowManager.getBounds();
    await prefs.setStringList(_boundsKey, [r.left, r.top, r.width, r.height].map((e) => e.toString()).toList());
  }

  void _saveSoon() {
    _saveBounds?.cancel();
    _saveBounds = Timer(const Duration(milliseconds: 500), () => unawaited(_saveNow()));
  }

  @override
  void onWindowClose() => close();

  @override
  void onWindowMaximize() {
    isMaximized.value = true;
    _saveSoon();
  }

  @override
  void onWindowUnmaximize() {
    isMaximized.value = false;
    _saveSoon();
  }

  @override
  void onWindowResized() => _saveSoon();

  @override
  void onWindowMoved() => _saveSoon();

  @override
  void onTrayIconMouseDown() => unawaited(bringForward());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key;
    if (key != null) _handleTrayAction(key);
  }
}
