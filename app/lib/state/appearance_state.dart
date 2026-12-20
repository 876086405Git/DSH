import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../plugins/native/native_model.dart' show NativeTheme;
import '../plugins/native/native_state.dart' show nativeRawContributionsProvider, nativeThemesProvider;
import '../themes/accent.dart';
import '../themes/plugin_theme_mapper.dart';
import '../themes/theme_library.dart';
import '../themes/theme_pack.dart';
import 'hosts_state.dart' show activeHostProvider;
import 'plugins_state.dart' show installedPluginsProvider, localSafeModeProvider;

/// 配色从哪来。
enum AccentSource {
  /// 六套预设之一([AppearanceSettings.presetId])。
  preset,

  /// 用户挑的颜色([AppearanceSettings.customColor]),过对比度守卫。
  custom,

  /// 系统壁纸取色(Android 12 起)。
  wallpaper,
}

/// 外观设置里的配色部分。外观模式(浅 / 深 / 跟随系统)仍在
/// `settings_state.dart` 的 `themeMode`,只是界面挪到了外观页。
class AppearanceSettings {
  const AppearanceSettings({
    this.source = AccentSource.preset,
    this.presetId = 'mist',
    this.customColor = defaultCustom,
    this.themePackId,
    this.pluginThemeCache,
    this.loaded = false,
  });

  final AccentSource source;

  /// 最近一次选的预设;切到自定义 / 壁纸再切回来时用。
  final String presetId;

  /// 自定义色(ARGB),守卫之前的原色。
  final int customColor;

  /// 当前启用的主题包 ID(内置如 `paper`、本地 `user-xxx` 或插件 `plugin:<pkg>:<id>`);null 表示默认玻璃主题。
  final String? themePackId;

  /// 冷启动期间的插件主题轻量 JSON 快照，避免首帧闪烁。
  final String? pluginThemeCache;
  final bool loaded;

  /// 自定义色的初值:一抹灰调的苔绿(色相 140°),第一次打开时和六套预设
  /// 都不撞。
  static const defaultCustom = 0xFF5F7A55;

  AppearanceSettings copyWith({
    AccentSource? source,
    String? presetId,
    int? customColor,
    String? themePackId,
    bool clearThemePack = false,
    String? pluginThemeCache,
    bool clearPluginThemeCache = false,
    bool? loaded,
  }) => AppearanceSettings(
    source: source ?? this.source,
    presetId: presetId ?? this.presetId,
    customColor: customColor ?? this.customColor,
    themePackId: clearThemePack ? null : (themePackId ?? this.themePackId),
    pluginThemeCache: clearPluginThemeCache ? null : (pluginThemeCache ?? this.pluginThemeCache),
    loaded: loaded ?? this.loaded,
  );
}

class AppearanceController extends Notifier<AppearanceSettings> {
  static const _sourceKey = 'appearance.accent_source';
  static const _presetKey = 'appearance.preset';
  static const _customKey = 'appearance.custom_color';
  static const _themePackKey = 'appearance.theme_pack';

  /// 当前配色的浅色主色(ARGB),给原生通知的强调色读
  /// (`DynamicColorPlugin.kt` 的 `ThemeAccent`)。
  static const notifyColorKey = 'appearance.notify_color';

  late Future<void> _loaded;

  @override
  AppearanceSettings build() {
    _loaded = _load();
    return const AppearanceSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final source = AccentSource.values.asNameMap()[prefs.getString(_sourceKey)] ?? AccentSource.preset;
      state = AppearanceSettings(
        source: source,
        presetId: AppAccent.preset(prefs.getString(_presetKey)).id,
        customColor: prefs.getInt(_customKey) ?? AppearanceSettings.defaultCustom,
        themePackId: prefs.getString(_themePackKey),
        pluginThemeCache: prefs.getString(pluginThemeCacheKey),
        loaded: true,
      );
    } catch (_) {
      // No preferences backend (tests): the default palette.
      state = state.copyWith(loaded: true);
    }
  }

  /// 存在读完之后:启动后马上改的值不会被晚到的读取盖掉。
  Future<void> _save(AppearanceSettings next, Future<void> Function(SharedPreferences prefs) write) async {
    await _loaded;
    state = next.copyWith(loaded: true);
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // Kept for this run only.
    }
  }

  Future<void> selectPreset(String id) => _save(
    state.copyWith(source: AccentSource.preset, presetId: id, clearThemePack: true, clearPluginThemeCache: true),
    (p) async {
      await p.setString(_sourceKey, AccentSource.preset.name);
      await p.setString(_presetKey, id);
      await p.remove(_themePackKey);
      await p.remove(pluginThemeCacheKey);
    },
  );

  /// 选中自定义;[color] 给了就同时换颜色(色相条、推荐色)。
  Future<void> selectCustom([int? color]) => _save(
    state.copyWith(source: AccentSource.custom, customColor: color, clearThemePack: true, clearPluginThemeCache: true),
    (p) async {
      await p.setString(_sourceKey, AccentSource.custom.name);
      if (color != null) await p.setInt(_customKey, color);
      await p.remove(_themePackKey);
      await p.remove(pluginThemeCacheKey);
    },
  );

  Future<void> selectWallpaper() => _save(
    state.copyWith(source: AccentSource.wallpaper, clearThemePack: true, clearPluginThemeCache: true),
    (p) async {
      await p.setString(_sourceKey, AccentSource.wallpaper.name);
      await p.remove(_themePackKey);
      await p.remove(pluginThemeCacheKey);
    },
  );

  /// 启用或退出主题包(传 null 回到常规玻璃主题)。
  /// 仅由用户显式调用；安装或启用插件不得自动调用本方法。
  Future<void> selectThemePack(String? id, {ThemePack? pluginSnapshot}) {
    final normalized = (id == null || id.isEmpty) ? null : id;
    final encodedSnapshot = (normalized != null && isPluginThemeId(normalized) && pluginSnapshot != null)
        ? encodePluginThemeSnapshot(pluginSnapshot)
        : null;
    final keepCache = normalized != null && isPluginThemeId(normalized) && normalized == state.themePackId;
    return _save(
      state.copyWith(
        themePackId: normalized,
        clearThemePack: normalized == null,
        pluginThemeCache: encodedSnapshot,
        clearPluginThemeCache: encodedSnapshot == null && !keepCache,
      ),
      (p) async {
        if (normalized == null) {
          await p.remove(_themePackKey);
          await p.remove(pluginThemeCacheKey);
        } else {
          await p.setString(_themePackKey, normalized);
          if (encodedSnapshot != null) {
            await p.setString(pluginThemeCacheKey, encodedSnapshot);
          } else if (!keepCache) {
            await p.remove(pluginThemeCacheKey);
          }
        }
      },
    );
  }

  /// 更新已选插件主题的冷启动快照（仅在当前选中的仍是该主题且快照变化时写入）。
  Future<void> cachePluginThemeSnapshot(ThemePack pack) async {
    if (!isPluginThemeId(pack.id) || state.themePackId != pack.id) return;
    final encoded = encodePluginThemeSnapshot(pack);
    if (encoded == null || encoded == state.pluginThemeCache) return;
    await _save(state.copyWith(pluginThemeCache: encoded), (p) => p.setString(pluginThemeCacheKey, encoded));
  }

  /// 清理失效插件主题的冷启快照；确认插件已卸载时一并清除持久化的选中 ID。
  Future<void> clearStalePluginTheme(String id, {bool clearSelection = false}) async {
    if (state.themePackId != id) return;
    if (!clearSelection && state.pluginThemeCache == null) return;
    await _save(
      state.copyWith(clearThemePack: clearSelection, clearPluginThemeCache: true),
      (p) async {
        await p.remove(pluginThemeCacheKey);
        if (clearSelection) await p.remove(_themePackKey);
      },
    );
  }

  /// 关掉跟随壁纸:回到上一次的预设。
  Future<void> leaveWallpaper() => selectPreset(state.presetId);
}

final appearanceProvider = NotifierProvider<AppearanceController, AppearanceSettings>(AppearanceController.new);

/// 系统的壁纸取色(Android 12+ 的 `system_accent1_*`)。低版本、取不到时为
/// null,外观页据此整行不显示「跟随壁纸」。
class DynamicColorChannel {
  const DynamicColorChannel([this._methods = const MethodChannel('dsh/dynamic_color')]);

  final MethodChannel _methods;

  /// 壁纸主色(accent1 的中间调);不支持时 null。
  Future<Color?> wallpaperAccent() async {
    try {
      final palette = await _methods.invokeMapMethod<String, Object?>('palette');
      final value = palette?['accent'] ?? palette?['accentLight'];
      return value is int ? Color(value) : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

final dynamicColorChannelProvider = Provider<DynamicColorChannel>((ref) => const DynamicColorChannel());

/// 壁纸主色;App 回到前台时重读(用户可能刚换了壁纸)。
final wallpaperAccentProvider = FutureProvider<Color?>((ref) {
  final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(listener.dispose);
  return ref.watch(dynamicColorChannelProvider).wallpaperAccent();
});

/// 纯内存临时主题预览覆写（严禁持久化到 SharedPreferences 或主题库目录）。
class ThemePreviewOverride {
  const ThemePreviewOverride({
    required this.pack,
    this.fonts = const {},
    this.onDispose,
  });

  final ThemePack pack;
  final Map<String, String> fonts;
  final FutureOr<void> Function()? onDispose;
}

class ThemePreviewOverrideController extends Notifier<ThemePreviewOverride?> {
  ThemePreviewOverride? _active;

  @override
  ThemePreviewOverride? build() {
    ref.onDispose(() {
      final current = _active;
      _active = null;
      if (current?.onDispose case final dispose?) {
        unawaited(Future.sync(dispose));
      }
    });
    return null;
  }

  /// 启动零持久化临时预览；若已有前一次预览会话，先自动释放旧会话资源。
  void startThemePreview({
    required ThemePack pack,
    Map<String, String> fonts = const {},
    FutureOr<void> Function()? onDispose,
  }) {
    final previous = _active;
    final next = ThemePreviewOverride(
      pack: pack,
      fonts: Map.unmodifiable(fonts),
      onDispose: onDispose,
    );
    _active = next;
    state = next;
    if (previous?.onDispose case final dispose?) {
      unawaited(Future.sync(dispose));
    }
  }

  /// 退出临时预览：立即恢复原主题并释放临时目录与临时字体。
  void clearThemePreview() {
    if (!ref.mounted) return;
    final previous = _active;
    if (previous == null) return;
    _active = null;
    state = null;
    if (previous.onDispose case final dispose?) {
      unawaited(Future.sync(dispose));
    }
  }

  /// 仅当当前临时预览恰好是 [packId] 时退出预览（用于页面销毁时安全清理）。
  void clearThemePreviewIf(String packId) {
    if (!ref.mounted || _active?.pack.id != packId) return;
    clearThemePreview();
  }
}

/// 纯内存临时主题预览状态；非空时覆写 [activeThemePackProvider] / [activeThemeFontsProvider]。
final themePreviewOverrideProvider =
    NotifierProvider<ThemePreviewOverrideController, ThemePreviewOverride?>(
      ThemePreviewOverrideController.new,
    );

/// Whether the active host suppresses plugin-contributed themes due to local safe mode.
final activePluginThemeSafeModeProvider = Provider<bool>((ref) {
  final host = ref.watch(activeHostProvider);
  if (!host.isLocal) return false;
  return ref.watch(localSafeModeProvider);
});

/// Declarative themes contributed by enabled plugins on the active host.
/// Empty during local safe mode so third-party themes stay inactive.
final pluginThemePacksProvider = Provider<List<({NativeTheme source, ThemePack pack})>>((ref) {
  if (ref.watch(activePluginThemeSafeModeProvider)) return const [];
  final themes = ref.watch(nativeThemesProvider);
  return [
    for (final theme in themes) (source: theme, pack: themePackFromNativeTheme(theme)),
  ];
});

/// Why a selected plugin theme is currently falling back to the default appearance.
enum PluginThemeFallbackReason { none, safeMode, unavailable }

final _resolvedPluginThemeProvider = Provider<({ThemePack? pack, PluginThemeFallbackReason fallback, bool fromCache})>((
  ref,
) {
  final id = ref.watch(appearanceProvider.select((s) => s.themePackId));
  if (!isPluginThemeId(id)) {
    return const (pack: null, fallback: PluginThemeFallbackReason.none, fromCache: false);
  }
  if (ref.watch(activePluginThemeSafeModeProvider)) {
    // Preserve persisted themePackId so leaving safe mode smoothly restores the plugin theme.
    return const (pack: null, fallback: PluginThemeFallbackReason.safeMode, fromCache: false);
  }
  final pluginPacks = ref.watch(pluginThemePacksProvider);
  for (final entry in pluginPacks) {
    if (entry.pack.id == id) {
      return (pack: entry.pack, fallback: PluginThemeFallbackReason.none, fromCache: false);
    }
  }
  // Cold start / bridge disconnected: serve the last validated snapshot until the
  // bridge actually returns a non-null DshGoContributions snapshot confirming the
  // selected plugin theme is unavailable.
  final raw = ref.watch(nativeRawContributionsProvider);
  final hasConfirmedSnapshot = !raw.isLoading && !raw.hasError && raw.value != null;
  if (!hasConfirmedSnapshot) {
    final cached = ref.watch(appearanceProvider.select((s) => s.pluginThemeCache));
    final restored = decodePluginThemeSnapshot(cached, expectedId: id!);
    if (restored != null) {
      return (pack: restored, fallback: PluginThemeFallbackReason.none, fromCache: true);
    }
    return const (pack: null, fallback: PluginThemeFallbackReason.none, fromCache: false);
  }
  return const (pack: null, fallback: PluginThemeFallbackReason.unavailable, fromCache: false);
});

/// Fallback status for the currently selected plugin theme (for subtle appearance notices).
final pluginThemeFallbackReasonProvider = Provider<PluginThemeFallbackReason>(
  (ref) => ref.watch(_resolvedPluginThemeProvider.select((r) => r.fallback)),
);

/// Keeps the cold-start plugin theme snapshot fresh and clears persisted selection
/// once the host confirms an uninstalled plugin is gone.
final pluginThemeCacheSyncProvider = Provider<void>((ref) {
  final id = ref.watch(appearanceProvider.select((s) => s.themePackId));
  if (!isPluginThemeId(id)) return;
  final resolved = ref.watch(_resolvedPluginThemeProvider);
  if (resolved.pack != null && !resolved.fromCache) {
    unawaited(Future.microtask(() => ref.read(appearanceProvider.notifier).cachePluginThemeSnapshot(resolved.pack!)));
    return;
  }
  if (resolved.fallback == PluginThemeFallbackReason.unavailable) {
    final parsed = parsePluginThemeId(id);
    final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
    final removed = parsed != null && bundles != null && !bundles.any((b) => b.name == parsed.package);
    unawaited(
      Future.microtask(
        () => ref.read(appearanceProvider.notifier).clearStalePluginTheme(id!, clearSelection: removed),
      ),
    );
  }
});

/// 当前生效的主题包(临时预览优先；安全模式或插件卸载/停用时自动平滑回退为 null)。
final activeThemePackProvider = Provider<ThemePack?>((ref) {
  final preview = ref.watch(themePreviewOverrideProvider);
  if (preview != null) return preview.pack;
  final id = ref.watch(appearanceProvider.select((s) => s.themePackId));
  if (id == null || id.isEmpty) return null;
  final builtIn = ThemePack.builtInById(id);
  if (builtIn != null) return builtIn;
  if (isPluginThemeId(id)) {
    return ref.watch(_resolvedPluginThemeProvider.select((r) => r.pack));
  }
  return ref.watch(themePackByIdProvider(id)).value;
});

/// 当前生效主题包已动态加载的包内字体族映射(临时预览优先；插件主题禁止加载磁盘字体)。
final activeThemeFontsProvider = Provider<Map<String, String>>((ref) {
  final preview = ref.watch(themePreviewOverrideProvider);
  if (preview != null) return preview.fonts;
  final id = ref.watch(appearanceProvider.select((s) => s.themePackId));
  if (id == null || id.isEmpty || ThemePack.builtInById(id) != null || isPluginThemeId(id)) return const {};
  return ref.watch(themeLoadedFontsProvider(id)).value ?? const {};
});

/// 当前生效的配色。壁纸色还没读到(或读不到)时先用上一次的预设。
/// 临时预览期间严禁把临时主色写入 SharedPreferences（`appearance.notify_color`）。
final accentProvider = Provider<AppAccent>((ref) {
  final previewing = ref.watch(themePreviewOverrideProvider) != null;
  final s = ref.watch(appearanceProvider);
  final themePack = ref.watch(activeThemePackProvider);
  if (themePack != null) {
    final packAccent = AppAccent.fromThemePack(themePack);
    if (s.loaded && !previewing) unawaited(_publishNotifyColor(packAccent));
    return packAccent;
  }
  final preset = AppAccent.preset(s.presetId);
  final accent = switch (s.source) {
    AccentSource.preset => preset,
    AccentSource.custom => AppAccent.derive(Color(s.customColor)),
    AccentSource.wallpaper => switch (ref.watch(wallpaperAccentProvider).value) {
      final c? => AppAccent.derive(c, id: AppAccent.wallpaperId, label: appL10n.stateWallpaper),
      null => preset,
    },
  };
  if (s.loaded && !previewing) unawaited(_publishNotifyColor(accent));
  return accent;
});

int? _published;

/// 原生通知读这个值给小图标着色;只在变了时写。
Future<void> _publishNotifyColor(AppAccent accent) async {
  final argb = accent.seed.toARGB32();
  if (_published == argb) return;
  _published = argb;
  try {
    await (await SharedPreferences.getInstance()).setInt(AppearanceController.notifyColorKey, argb);
  } catch (_) {
    // Tests: no backend.
  }
}
