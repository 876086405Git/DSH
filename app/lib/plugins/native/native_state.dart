// The active host's native plugin contributions: read once the host is
// connected, read again when a plugin is turned on or off (the bridge's revisions key a cache, so an unchanged answer changes
// nothing on screen), and one multiplexed stream that sleeps 60 s after the app
// leaves the foreground. Also what the person decided: surfaces switched off
// per plugin, and the one-time 「要读取剪贴板」 notice. Nothing here runs until a
// surface asks.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart'
    show
        AppLifecycleListener,
        AppLifecycleState,
        ImageProvider,
        Locale,
        NetworkImage,
        WidgetsBinding,
        WidgetsBindingObserver;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/locale_state.dart';
import '../../state/plugins_state.dart';
import '../../ui_config/ui_config_ignores.dart' show uiHostKey;
import '../../ui/chat/dsh_ui/dsh_ui_model.dart' show dshUiPluginComponents;
import 'native_model.dart';
import 'native_platform.dart';

// ── Capabilities ─────────────────────────────────────────────────────────────

/// View components the app draws (the plugin view renderer's catalogue).
final nativeViewComponentsProvider = Provider<List<String>>((ref) => dshUiPluginComponents.toList());

/// The language plugin texts come in (`zh-CN`, `en`): the app's, resolved
/// from the setting right here — [AppLocale] switches only once the app's
/// root rebuilds, after this has recomputed — and, while the app follows the
/// system, again when the system languages change. A change asks for the
/// contributions and views afresh ([nativeCapsProvider], the stream's hello).
final nativeLocaleProvider = Provider<String>((ref) {
  final chosen = ref.watch(appLanguageProvider).locale;
  final binding = WidgetsBinding.instance;
  if (chosen == null) {
    final observer = _SystemLocales(ref.invalidateSelf);
    binding.addObserver(observer);
    ref.onDispose(() => binding.removeObserver(observer));
  }
  final locale = AppLocale.resolve(chosen, binding.platformDispatcher.locales);
  return locale.languageCode == 'zh' ? 'zh-CN' : locale.toLanguageTag();
});

class _SystemLocales with WidgetsBindingObserver {
  _SystemLocales(this.onChange);

  final void Function() onChange;

  @override
  void didChangeLocales(List<Locale>? locales) => onChange();
}

/// What the app tells the bridge it can do (protocol §3.1).
final nativeCapsProvider = Provider<DshGoCaps>(
  (ref) => DshGoCaps(
    // The bridge reads x.y.z; a beta (1.3.0-beta.1) counts as its release.
    app: AppInfo.version.split('+').first.split('-').first,
    locale: ref.watch(nativeLocaleProvider),
    surfaces: DshGoSurfaces.all,
    components: ref.watch(nativeViewComponentsProvider),
    // v1.2: empty (nothing sent) until a plugin declares a capability.
    features: ref.watch(nativeFeatureStateProvider),
  ),
);

/// The clock behind the tap window (tests move it).
final nativeClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

// ── Contributions ────────────────────────────────────────────────────────────

/// The host's dsh-go bridge as the app uses it (tests swap in a fake).
abstract interface class NativeBridge {
  Future<DshGoContributions?> contributions(DshGoCaps caps, {DshGoContributions? previous});

  Future<DshGoView> view(String pkg, String id, {DshGoScope scope = DshGoScope.none, required DshGoCaps caps});

  Future<DshGoInvokeResult> invoke(DshGoInvocation invocation);

  DshGoStream openStream({String? locale});

  /// A plugin image (`asset:<path>` in a view) from the bridge's assets
  /// route, with the session's credentials; null when there is no route.
  ImageProvider? asset(String pkg, String path);

  /// NA v1.5: fetches `@` mention candidates from matching plugins.
  Future<DshGoMentionResult> queryMentions({
    required String query,
    String? prefix,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  });

  /// NA v1.5: renders a closed code fence into a declarative v2 view.
  Future<DshGoFenceResult> renderFence({
    required String pkg,
    required String id,
    required String language,
    required String content,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  });

  /// NA v1.5: runs authorized before-send hooks (300 ms fail-open).
  Future<DshGoBeforeSendResult> beforeSend({
    required List<String> plugins,
    required String text,
    DshGoScope scope = DshGoScope.none,
    List<DshGoAttachmentMeta> attachments = const [],
    String? locale,
  });

  /// NA v1.5: HTTP fallback for read-only app lifecycle events.
  Future<bool> lifecycleEvent(String event, {DshGoScope scope = DshGoScope.none});

  /// NA v1.5: downloads a staged (`stage:`) or bundled (`asset:`) attachment.
  Future<DshGoBinary> readAttachment(String pkg, {required String src, String? stream});

  /// NA v1.5: reads an offline canvas's static file manifest.
  Future<DshGoCanvasManifest> fetchCanvasManifest(String pkg, String id);

  /// NA v1.5: downloads one static asset of an offline canvas.
  Future<DshGoBinary> fetchCanvasAsset(String pkg, String id, String relPath);

  /// NA v1.5: clears a plugin's private KV storage on the host.
  Future<bool> deleteStorage(String pkg);
}

/// [NativeBridge] over a connected [DshClient].
class ClientNativeBridge implements NativeBridge {
  ClientNativeBridge(this.client);

  final DshClient client;

  @override
  Future<DshGoContributions?> contributions(DshGoCaps caps, {DshGoContributions? previous}) =>
      client.readDshGoContributions(caps: caps, previous: previous);

  @override
  Future<DshGoView> view(String pkg, String id, {DshGoScope scope = DshGoScope.none, required DshGoCaps caps}) =>
      client.readDshGoView(pkg, id, scope: scope, caps: caps);

  @override
  Future<DshGoInvokeResult> invoke(DshGoInvocation invocation) => client.invokeDshGo(invocation);

  @override
  DshGoStream openStream({String? locale}) => client.openDshGoStream(locale: locale);

  @override
  ImageProvider? asset(String pkg, String path) {
    final carrier = client.carrier;
    if (carrier is! DshHttpCarrier) return null;
    final connection = carrier.connection;
    String segments(String s) => s.split('/').map((p) => Uri.encodeComponent(p).replaceAll('%40', '@')).join('/');
    final url = connection.resolve('/dsh-go/v1/assets/${segments(pkg)}/${segments(path)}');
    return NetworkImage(
      url.toString(),
      headers: {'cookie': ?connection.cookie?.header, 'host': ?connection.hostHeader},
    );
  }

  @override
  Future<DshGoMentionResult> queryMentions({
    required String query,
    String? prefix,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) => client.queryDshGoMentions(query: query, prefix: prefix, scope: scope, locale: locale);

  @override
  Future<DshGoFenceResult> renderFence({
    required String pkg,
    required String id,
    required String language,
    required String content,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) => client.renderDshGoFence(
    pkg: pkg,
    id: id,
    language: language,
    content: content,
    scope: scope,
    locale: locale,
  );

  @override
  Future<DshGoBeforeSendResult> beforeSend({
    required List<String> plugins,
    required String text,
    DshGoScope scope = DshGoScope.none,
    List<DshGoAttachmentMeta> attachments = const [],
    String? locale,
  }) => client.runDshGoBeforeSend(
    plugins: plugins,
    text: text,
    scope: scope,
    attachments: attachments,
    locale: locale,
  );

  @override
  Future<bool> lifecycleEvent(String event, {DshGoScope scope = DshGoScope.none}) =>
      client.sendDshGoLifecycleEvent(event, scope: scope);

  @override
  Future<DshGoBinary> readAttachment(String pkg, {required String src, String? stream}) =>
      client.readDshGoAttachment(pkg, src: src, stream: stream);

  @override
  Future<DshGoCanvasManifest> fetchCanvasManifest(String pkg, String id) => client.fetchCanvasManifest(pkg, id);

  @override
  Future<DshGoBinary> fetchCanvasAsset(String pkg, String id, String relPath) =>
      client.fetchCanvasAsset(pkg, id, relPath);

  @override
  Future<bool> deleteStorage(String pkg) => client.deleteDshGoStorage(pkg);
}

/// The active host's bridge when its routes are reachable (not over the relay,
/// and never cold-booting `dsh web` on a pure agent-host desktop session).
final nativeBridgeProvider = Provider<NativeBridge?>((ref) {
  final conn = ref.watch(passiveActiveConnectionProvider);
  if (conn == null || !conn.hasDsh || !conn.client.canReachDshGo) return null;
  return ClientNativeBridge(conn.client);
});

/// The last answer per client, for `If-None-Match`.
final _lastRead = Expando<DshGoContributions>('dshGoContributions');

/// Raw contributions of the active host; null without a bridge that serves
/// them. Read once connected, again when the installed list changes (a plugin
/// turned on or off), when the stream says `changed`, and on coming back to
/// the foreground — each time with `If-None-Match`, so an unchanged answer is
/// a 304 and the same object.
final nativeRawContributionsProvider = FutureProvider<DshGoContributions?>((ref) async {
  final client = ref.watch(nativeBridgeProvider);
  if (client == null) return null;
  ref.watch(installedPluginsProvider.select((s) => s.value?.map((b) => '${b.name}:${b.enabled}').join(',')));
  final caps = ref.watch(nativeCapsProvider);
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  final previous = _lastRead[client];
  try {
    final read = await client.contributions(
      caps,
      // A different language or app asks afresh.
      previous: previous != null && _lastCaps[client] == caps ? previous : null,
    );
    if (read != null) {
      _lastRead[client] = read;
      _lastCaps[client] = caps;
    }
    return read;
  } on DshException {
    return previous;
  }
});

final _lastCaps = Expando<DshGoCaps>('dshGoCaps');

/// Reads the active host's contributions again (a 304 when nothing
/// changed): after a reply ends, since the agent may have installed or
/// switched a plugin with no stream open to say so.
void rereadNativeContributions(WidgetRef ref) => ref.invalidate(nativeRawContributionsProvider);

/// Keeps 设置 › 插件's list in step with the engine: when the contributions
/// come back changed (a plugin added, removed or switched, by the agent or
/// in the terminal), the installed list reads again. Kept alive by the chat
/// page's bar and the plugins page.
final nativePluginsSyncProvider = Provider<void>((ref) {
  ref.listen(nativeRawContributionsProvider.select((s) => s.value?.rev), (previous, next) {
    if (previous == null || next == null || previous == next) return;
    unawaited(ref.read(installedPluginsProvider.notifier).refresh().catchError((Object _) {}));
  });
});

/// The active host's native contributions as the app shows them (limits
/// applied, plugins turned off in the engine left out). Empty without any:
/// then every surface draws nothing at all.
final nativeContributionsProvider = Provider<NativeContributions>((ref) {
  final raw = ref.watch(nativeRawContributionsProvider.select((s) => s.value));
  if (raw == null || raw.plugins.isEmpty) return NativeContributions.empty;
  // Equal answers compare equal: an unchanged read rebuilds nothing.
  final shaped = nativeContributionsFrom(raw, features: ref.watch(nativeFeatureStateProvider).toSet());
  final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
  if (bundles == null) return shaped;
  final off = {
    for (final b in bundles)
      if (!b.enabled) b.name,
  };
  if (!shaped.plugins.any((p) => off.contains(p.package))) return shaped;
  return NativeContributions(
    rev: shaped.rev,
    plugins: [
      for (final p in shaped.plugins)
        if (!off.contains(p.package)) p,
    ],
  );
});

/// A plugin's name for people: its own title, else its bundle's, else the
/// package name.
final nativePluginTitleProvider = Provider.family<String, String>((ref, package) {
  final declared = ref.watch(nativeContributionsProvider.select((c) => c.plugin(package)?.title?.trim()));
  if (declared != null && declared.isNotEmpty) return declared;
  final bundle = ref.watch(
    installedPluginsProvider.select((s) => s.value?.where((b) => b.name == package).firstOrNull),
  );
  return bundle?.title(ref.watch(nativeLocaleProvider)) ?? package;
});

// ── Stream ───────────────────────────────────────────────────────────────────

/// The active host's stream: one socket, opened by the first subscription,
/// speaking the same locale as the view reads. It closes 60 s after the app
/// leaves the foreground and catches up when the app comes back; `changed`
/// reads the contributions again.
final nativeStreamProvider = Provider<DshGoStream?>((ref) {
  final bridge = ref.watch(nativeBridgeProvider);
  if (bridge == null) return null;
  final locale = ref.watch(nativeLocaleProvider);
  // v1.2 features go in `hello` only when there are any (a v1.1 hello otherwise).
  final features = ref.watch(nativeFeatureStateProvider);
  final stream = features.isNotEmpty && bridge is ClientNativeBridge
      ? bridge.client.openDshGoStream(locale: locale, features: features)
      : bridge.openStream(locale: locale);
  // A stream made while the app is already in the background (a host that
  // came late, a locale rebuild) starts its grace now, not at the next change.
  void follow(AppLifecycleState? state) {
    switch (state) {
      case AppLifecycleState.resumed:
        stream.foreground();
      case AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached:
        stream.background();
      case AppLifecycleState.inactive || null:
        break;
    }
  }

  final lifecycle = AppLifecycleListener(onStateChange: follow);
  follow(WidgetsBinding.instance.lifecycleState);
  final changes = stream.changes.listen((_) => ref.invalidate(nativeRawContributionsProvider));
  ref.onDispose(() {
    lifecycle.dispose();
    unawaited(changes.cancel());
    unawaited(stream.close());
  });
  return stream;
});

/// Emits a read-only app lifecycle event (`session.opened` / `app.foreground`)
/// only when at least one active plugin declares `hooks`. Zero network cost otherwise.
void emitNativeLifecycleEvent(Ref ref, String event, {DshGoScope scope = DshGoScope.none}) {
  if (!dshGoLifecycleEvents.contains(event)) return;
  final hasHooks = ref.read(nativeContributionsProvider).plugins.any(
    (p) => p.native && p.capabilities.contains('hooks'),
  );
  if (!hasHooks) return;
  final stream = ref.read(nativeStreamProvider);
  if (stream != null && stream.lifecycleEvent(event, scope: scope)) return;
  final bridge = ref.read(nativeBridgeProvider);
  if (bridge != null) unawaited(bridge.lifecycleEvent(event, scope: scope).catchError((Object _) => false));
}

/// Widget-side helper to emit `session.opened` when entering a conversation.
void emitNativeSessionOpened(WidgetRef ref, {required String sessionId, String backend = 'dsh'}) {
  final hasHooks = ref.read(nativeContributionsProvider).plugins.any(
    (p) => p.native && p.capabilities.contains('hooks'),
  );
  if (!hasHooks) return;
  final scope = DshGoScope(sessionId: sessionId, backend: backend);
  final stream = ref.read(nativeStreamProvider);
  if (stream != null && stream.lifecycleEvent('session.opened', scope: scope)) return;
  final bridge = ref.read(nativeBridgeProvider);
  if (bridge != null) unawaited(bridge.lifecycleEvent('session.opened', scope: scope).catchError((Object _) => false));
}

// ── What the person decided ──────────────────────────────────────────────────

String _pluginKey(HostRef host, String package) => '${uiHostKey(host)}|$package';

/// Surfaces switched off, per host and plugin (设置 › 插件 › 某插件). Default:
/// everything on. Persisted.
class NativeSurfacePrefs extends Notifier<Map<String, Set<NativeSurface>>> {
  static const prefsKey = 'native_plugins.off';

  @override
  Map<String, Set<NativeSurface>> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final map = jsonDecode(raw);
      if (map is! Map) return;
      final restored = <String, Set<NativeSurface>>{
        for (final MapEntry(:key, :value) in map.entries)
          if (value is List)
            '$key': {
              for (final s in value)
                if (s is String) ?NativeSurface.byWire(s),
            },
      };
      state = {...restored, ...state};
    } catch (_) {
      // No preferences backend (tests) or a corrupt value: all on.
    }
  }

  bool isOn(HostRef host, String package, NativeSurface surface) =>
      !(state[_pluginKey(host, package)]?.contains(surface) ?? false);

  Future<void> set(HostRef host, String package, NativeSurface surface, bool on) async {
    final key = _pluginKey(host, package);
    final off = {...?state[key]};
    on ? off.remove(surface) : off.add(surface);
    state = {...state, key: off}..removeWhere((_, v) => v.isEmpty);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode({
          for (final MapEntry(:key, :value) in state.entries) key: [for (final s in value) s.wire],
        }),
      );
    } catch (_) {
      // Kept for this run.
    }
  }
}

final nativeSurfacePrefsProvider = NotifierProvider<NativeSurfacePrefs, Map<String, Set<NativeSurface>>>(
  NativeSurfacePrefs.new,
);

/// Whether [NativeSurface] of a plugin is on, on the active host.
final nativeSurfaceOnProvider = Provider.family<bool, (String, NativeSurface)>((ref, key) {
  final host = ref.watch(activeHostProvider);
  final off = ref.watch(nativeSurfacePrefsProvider.select((s) => s[_pluginKey(host, key.$1)]));
  return !(off?.contains(key.$2) ?? false);
});

String _pinKey(HostRef host, NativeSurface surface) => '${uiHostKey(host)}|${surface.wire}';

/// Pinned plugin order for high-visibility surfaces (`composer.docks`,
/// `chat.header.actions`, `drawer.shortcuts`), per host. Persisted under
/// `native_plugins.pins`; enforces each surface's [NativeSurface.maxPins].
class NativeSurfacePins extends Notifier<Map<String, List<String>>> {
  static const prefsKey = 'native_plugins.pins';

  @override
  Map<String, List<String>> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final map = jsonDecode(raw);
      if (map is! Map) return;
      final restored = <String, List<String>>{
        for (final MapEntry(:key, :value) in map.entries)
          if (value is List)
            '$key': List.unmodifiable([
              for (final item in value)
                if (item is String && item.isNotEmpty) item,
            ]),
      };
      state = {...restored, ...state};
    } catch (_) {}
  }

  List<String> pinned(HostRef host, NativeSurface surface) => state[_pinKey(host, surface)] ?? const [];

  bool isPinned(HostRef host, String package, NativeSurface surface) => pinned(host, surface).contains(package);

  /// Pins or unpins [package] on [surface]. Returns false when pinning would
  /// exceed [NativeSurface.maxPins].
  Future<bool> setPinned(HostRef host, String package, NativeSurface surface, bool pin) async {
    if (!surface.pinnable) return false;
    final key = _pinKey(host, surface);
    final list = [...?state[key]];
    if (pin) {
      if (list.contains(package)) return true;
      if (list.length >= surface.maxPins) return false;
      list.add(package);
    } else {
      list.remove(package);
    }
    state = {...state, key: List.unmodifiable(list)}..removeWhere((_, v) => v.isEmpty);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(state));
    } catch (_) {}
    return true;
  }
}

final nativeSurfacePinsProvider = NotifierProvider<NativeSurfacePins, Map<String, List<String>>>(
  NativeSurfacePins.new,
);

/// Whether [package] is pinned on [surface] for the active host.
final nativeSurfacePinnedProvider = Provider.family<bool, (String, NativeSurface)>((ref, key) {
  final host = ref.watch(activeHostProvider);
  final list = ref.watch(nativeSurfacePinsProvider.select((s) => s[_pinKey(host, key.$2)]));
  return list?.contains(key.$1) ?? false;
});

/// Explicit per-host, per-plugin opt-in for `composer.beforeSend` (default OFF).
/// Without opt-in, sending incurs zero before-send network traffic.
class NativeBeforeSendConsents extends Notifier<Set<String>> {
  static const prefsKey = 'native_plugins.before_send';

  @override
  Set<String> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(prefsKey);
      if (list != null) state = {...list, ...state};
    } catch (_) {}
  }

  bool isAllowed(HostRef host, String package) => state.contains(_pluginKey(host, package));

  Future<void> setAllowed(HostRef host, String package, bool allowed) async {
    final key = _pluginKey(host, package);
    final next = {...state};
    allowed ? next.add(key) : next.remove(key);
    state = Set.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, [...state]);
    } catch (_) {}
  }
}

final nativeBeforeSendConsentProvider = NotifierProvider<NativeBeforeSendConsents, Set<String>>(
  NativeBeforeSendConsents.new,
);

/// Whether [package] is explicitly authorized to run `beforeSend` on the active host.
final nativeBeforeSendAllowedProvider = Provider.family<bool, String>((ref, package) {
  final host = ref.watch(activeHostProvider);
  return ref.watch(nativeBeforeSendConsentProvider.select((s) => s.contains(_pluginKey(host, package))));
});

/// Packages currently authorized to run `composer.beforeSend` on [backend] for the active host.
final nativeAuthorizedBeforeSendPluginsForBackendProvider = Provider.family<List<String>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (p.native &&
          p.capabilities.contains('before-send') &&
          p.supportsBackend(backend) &&
          ref.watch(nativeBeforeSendAllowedProvider(p.package)))
        p.package,
  ].take(4).toList(growable: false);
});

/// Packages currently authorized to run `composer.beforeSend` on DSH for the active host.
final nativeAuthorizedBeforeSendPluginsProvider = Provider<List<String>>(
  (ref) => ref.watch(nativeAuthorizedBeforeSendPluginsForBackendProvider('dsh')),
);

/// Plugins the person let read the draft / clipboard (`host|package|wants`).
/// Persisted; asked once per plugin and set of wants.
class NativeWantsAcks extends Notifier<Set<String>> {
  static const prefsKey = 'native_plugins.wants';

  @override
  Set<String> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(prefsKey);
      if (list != null) state = {...list, ...state};
    } catch (_) {}
  }

  static String keyOf(HostRef host, String package, Set<String> wants) =>
      '${_pluginKey(host, package)}|${([...wants]..sort()).join('+')}';

  bool acknowledged(HostRef host, String package, Set<String> wants) =>
      wants.isEmpty || state.contains(keyOf(host, package, wants));

  Future<void> acknowledge(HostRef host, String package, Set<String> wants) async {
    state = {...state, keyOf(host, package, wants)};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, [...state]);
    } catch (_) {}
  }
}

final nativeWantsAcksProvider = NotifierProvider<NativeWantsAcks, Set<String>>(NativeWantsAcks.new);

// ── Slots ────────────────────────────────────────────────────────────────────

/// Plugin capsules for the composer on [backend], switched-on ones.
final nativeComposerActionsForBackendProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.composerActions))))
        for (final a in p.composerActions)
          if (a.supportsBackend(backend)) a,
  ];
});

/// Plugin capsules for the DSH composer, switched-on ones, in plugin order
/// (2 a plugin; the row caps the total with ui.json's).
final nativeComposerActionsProvider = Provider<List<NativeAction>>(
  (ref) => ref.watch(nativeComposerActionsForBackendProvider('dsh')),
);

/// Message-menu groups for [backend]: one per plugin with matching items.
final nativeMessageActionsForBackendProvider = Provider.family<List<NativePlugin>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.messageActions))) &&
          p.messageActions.any((a) => a.supportsBackend(backend)))
        p,
  ];
});

/// Message-menu groups for DSH chats: one per plugin with items.
final nativeMessageActionsProvider = Provider<List<NativePlugin>>(
  (ref) => ref.watch(nativeMessageActionsForBackendProvider('dsh')),
);

/// Status lines for [backend], switched-on ones, in plugin order.
final nativeStripsForBackendProvider = Provider.family<List<NativeStrip>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.composerStrip))))
        for (final s in p.strips)
          if (s.supportsBackend(backend)) s,
  ];
});

/// Status lines for DSH chats, switched-on ones, in plugin order (shown one at a time).
final nativeStripsProvider = Provider<List<NativeStrip>>((ref) => ref.watch(nativeStripsForBackendProvider('dsh')));

/// The ＋ panel's tools for [backend], switched-on ones, up to what the panel holds.
final nativeComposerToolsForBackendProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.composerTools))))
        for (final a in p.composerTools)
          if (a.supportsBackend(backend)) a,
  ].take(NativeLimits.toolsTotal).toList();
});

/// The ＋ panel's tools for DSH chats, switched-on ones, every plugin's, up to what the panel holds.
final nativeComposerToolsProvider = Provider<List<NativeAction>>(
  (ref) => ref.watch(nativeComposerToolsForBackendProvider('dsh')),
);

/// Conversation actions for [backend], switched-on ones.
final nativeSessionActionsForBackendProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.sessionActions))))
        for (final a in p.sessionActions)
          if (a.supportsBackend(backend)) a,
  ];
});

/// What plugins can do to a whole DSH conversation, switched-on ones.
final nativeSessionActionsProvider = Provider<List<NativeAction>>(
  (ref) => ref.watch(nativeSessionActionsForBackendProvider('dsh')),
);

/// Native panels for [backend], switched-on ones.
final nativePanelsForBackendProvider = Provider.family<List<NativePanel>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.panel))))
        for (final panel in p.panels)
          if (panel.supportsBackend(backend)) panel,
  ];
});

/// Native panels for DSH, switched-on ones: what the seat planner seats natively.
final nativePanelsProvider = Provider<List<NativePanel>>((ref) => ref.watch(nativePanelsForBackendProvider('dsh')));

/// Settings items contributed by plugins across all groups, switched-on ones.
final nativeSettingsItemsProvider = Provider<List<NativeSettingsItem>>((ref) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.settingsItems)))) ...p.settingsItems,
  ];
});

/// Settings items in one [group] (`ai|appearance|general|phone|host|plugins`).
final nativeSettingsItemsInGroupProvider = Provider.family<List<NativeSettingsItem>, String>(
  (ref, group) => [
    for (final item in ref.watch(nativeSettingsItemsProvider))
      if (item.group == group) item,
  ],
);

/// Chat header actions for [backend], pinned plugins sorted first.
final nativeChatHeaderActionsProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final host = ref.watch(activeHostProvider);
  final pins = ref.watch(nativeSurfacePinsProvider.select((s) => s[_pinKey(host, NativeSurface.chatHeaderActions)]));
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  final items = [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.chatHeaderActions))))
        for (final a in p.chatHeaderActions)
          if (a.supportsBackend(backend)) a,
  ];
  if (pins == null || pins.isEmpty) return items;
  items.sort((a, b) {
    final ia = pins.indexOf(a.package);
    final ib = pins.indexOf(b.package);
    if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
    if (ia >= 0) return -1;
    if (ib >= 0) return 1;
    return 0;
  });
  return items;
});

/// Empty-state starter cards for [backend].
final nativeEmptyStateStartersProvider = Provider.family<List<NativeStarter>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.emptyStateStarters))))
        for (final s in p.emptyStateStarters)
          if (s.supportsBackend(backend)) s,
  ].take(NativeLimits.startersTotal).toList();
});

/// Quick-panel entries, switched-on ones.
final nativeQuickPanelEntriesProvider = Provider<List<NativeAction>>((ref) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.quickPanelEntries)))) ...p.quickPanelEntries,
  ].take(NativeLimits.quickEntriesTotal).toList();
});

/// Drawer shortcuts, pinned plugins first, capped at [NativeLimits.drawerShortcutsTotal].
final nativeDrawerShortcutsProvider = Provider<List<NativeAction>>((ref) {
  final host = ref.watch(activeHostProvider);
  final pins = ref.watch(nativeSurfacePinsProvider.select((s) => s[_pinKey(host, NativeSurface.drawerShortcuts)]));
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  final items = [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.drawerShortcuts)))) ...p.drawerShortcuts,
  ];
  if (pins != null && pins.isNotEmpty) {
    items.sort((a, b) {
      final ia = pins.indexOf(a.package);
      final ib = pins.indexOf(b.package);
      if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
      return 0;
    });
  }
  return items.take(NativeLimits.drawerShortcutsTotal).toList();
});

/// Overview cards for [backend], capped at [NativeLimits.overviewCardsTotal].
final nativeOverviewCardsProvider = Provider.family<List<NativeOverviewCard>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.overviewCards))))
        for (final c in p.overviewCards)
          if (c.supportsBackend(backend)) c,
  ].take(NativeLimits.overviewCardsTotal).toList();
});

/// File context menu actions for [backend].
final nativeFilesActionsProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.filesActions))))
        for (final a in p.filesActions)
          if (a.supportsBackend(backend)) a,
  ];
});

/// Diff actions for [backend].
final nativeDiffActionsProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.diffActions))))
        for (final a in p.diffActions)
          if (a.supportsBackend(backend)) a,
  ];
});

/// Artifact context menu actions for [backend].
final nativeArtifactsActionsProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.artifactsActions))))
        for (final a in p.artifactsActions)
          if (a.supportsBackend(backend)) a,
  ];
});

/// Terminal toolbar items for [backend], capped at [NativeLimits.terminalToolbarTotal].
final nativeTerminalToolbarProvider = Provider.family<List<NativeAction>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.terminalToolbar))))
        for (final a in p.terminalToolbar)
          if (a.supportsBackend(backend)) a,
  ].take(NativeLimits.terminalToolbarTotal).toList();
});

/// Composer slash commands for [backend].
final nativeComposerCommandsProvider = Provider.family<List<NativeCommand>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.composerCommands))))
        for (final c in p.composerCommands)
          if (c.supportsBackend(backend)) c,
  ];
});

/// Composer `@` mention sources for [backend].
final nativeComposerMentionsProvider = Provider.family<List<NativeMentionSource>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.composerMentions))))
        for (final m in p.composerMentions)
          if (m.supportsBackend(backend)) m,
  ];
});

/// Declarative message fence renderers for [backend].
final nativeMessageFencesProvider = Provider.family<List<NativeFence>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.messageFences))))
        for (final f in p.messageFences)
          if (f.supportsBackend(backend)) f,
  ];
});

/// Composer docks for [backend]: pinned plugins win (at most [NativeLimits.docksPinnedMax]).
final nativeComposerDocksProvider = Provider.family<List<NativeDock>, String>((ref, backend) {
  final host = ref.watch(activeHostProvider);
  final pins = ref.watch(nativeSurfacePinsProvider.select((s) => s[_pinKey(host, NativeSurface.composerDocks)]));
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  final items = [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.composerDocks))))
        for (final d in p.composerDocks)
          if (d.supportsBackend(backend)) d,
  ];
  if (pins != null && pins.isNotEmpty) {
    items.sort((a, b) {
      final ia = pins.indexOf(a.package);
      final ib = pins.indexOf(b.package);
      if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
      return 0;
    });
  }
  return items.take(NativeLimits.docksPinnedMax).toList();
});

/// Declarative themes contributed by plugins, switched-on ones.
final nativeThemesProvider = Provider<List<NativeTheme>>((ref) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.themes)))) ...p.themes,
  ];
});

/// Offline canvases for [backend], switched-on ones.
final nativeCanvasesProvider = Provider.family<List<NativeCanvas>, String>((ref, backend) {
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  return [
    for (final p in plugins)
      if (ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.canvases))))
        for (final c in p.canvases)
          if (c.supportsBackend(backend)) c,
  ];
});

// ── Diagnostics ──────────────────────────────────────────────────────────────

/// What went wrong while running one plugin's native part, and how it is
/// doing (the 原生界面 row).
class NativeDiagnostics {
  const NativeDiagnostics({this.issues = const [], this.lastViewBytes, this.lastInvoke});

  static const none = NativeDiagnostics();
  static const maxIssues = 20;

  /// Newest first.
  final List<NativeIssue> issues;
  final int? lastViewBytes;
  final Duration? lastInvoke;

  NativeDiagnostics copyWith({List<NativeIssue>? issues, int? lastViewBytes, Duration? lastInvoke}) =>
      NativeDiagnostics(
        issues: issues ?? this.issues,
        lastViewBytes: lastViewBytes ?? this.lastViewBytes,
        lastInvoke: lastInvoke ?? this.lastInvoke,
      );
}

/// Per host and plugin; this run only.
class NativeDiagnosticsController extends Notifier<Map<String, NativeDiagnostics>> {
  @override
  Map<String, NativeDiagnostics> build() => const {};

  String _key(String package) => _pluginKey(ref.read(activeHostProvider), package);

  NativeDiagnostics of(String package) => state[_key(package)] ?? NativeDiagnostics.none;

  void _update(String package, NativeDiagnostics Function(NativeDiagnostics d) f) {
    final key = _key(package);
    state = {...state, key: f(state[key] ?? NativeDiagnostics.none)};
  }

  /// Runtime problems under [prefix] (`/composer.actions/translate`).
  void report(String package, String prefix, Iterable<NativeIssue> issues) {
    if (issues.isEmpty) return;
    final now = DateTime.now();
    _update(package, (d) {
      final fresh = [
        for (final i in issues) NativeIssue('$prefix${i.pointer}', i.message, code: i.code, error: i.error, at: now),
      ];
      final kept = [
        ...fresh,
        for (final old in d.issues)
          if (!fresh.contains(old)) old,
      ];
      return d.copyWith(issues: kept.take(NativeDiagnostics.maxIssues).toList(growable: false));
    });
  }

  void view(String package, int bytes) => _update(package, (d) => d.copyWith(lastViewBytes: bytes));

  void invoked(String package, Duration elapsed) => _update(package, (d) => d.copyWith(lastInvoke: elapsed));
}

final nativeDiagnosticsProvider = NotifierProvider<NativeDiagnosticsController, Map<String, NativeDiagnostics>>(
  NativeDiagnosticsController.new,
);

/// One plugin's diagnostics on the active host.
final nativePluginDiagnosticsProvider = Provider.family<NativeDiagnostics, String>((ref, package) {
  final host = ref.watch(activeHostProvider);
  return ref.watch(nativeDiagnosticsProvider.select((s) => s[_pluginKey(host, package)])) ?? NativeDiagnostics.none;
});
