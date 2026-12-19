// Zero-WebView declarative code-fence renderer (`message.fences`).
//
// Rules:
// - Never calls the bridge while streaming (`!closed && streaming`).
// - Only the first [NativeLimits.fencesAutoExpanded] (4) fences in a message
//   auto-expand; subsequent fences render collapsed until explicitly expanded.
// - Closed responses are cached in a bounded LRU (64 entries) so scrolling
//   never re-fetches or blocks frame rendering.
// - Users can toggle between the plugin view and the raw [CodeBlock] at any
//   time; offline, disabled, oversized (>16 KiB) or failed renders fall back
//   seamlessly to [CodeBlock].

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show DshGoFenceResult, DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/hosts_state.dart';
import '../../../ui_config/ui_config_ignores.dart' show uiHostKey;
import '../../chat/dsh_ui/dsh_ui_plugin_controls.dart' show DshUiControlButton;
import '../../chat/render/code_block.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../view/plugin_view.dart';
import 'native_message_scope.dart';
import 'native_taps.dart';

const _maxFenceContentBytes = 16384;
const _maxFenceCacheEntries = 64;

final _fenceCache = <String, DshGoFenceResult>{};

/// Clears the in-memory rendered fence LRU cache (used by tests).
@visibleForTesting
void clearNativeFenceCache() => _fenceCache.clear();

DshGoFenceResult? _cacheGet(String key) {
  final hit = _fenceCache.remove(key);
  if (hit != null) _fenceCache[key] = hit;
  return hit;
}

void _cachePut(String key, DshGoFenceResult result) {
  _fenceCache.remove(key);
  _fenceCache[key] = result;
  while (_fenceCache.length > _maxFenceCacheEntries) {
    _fenceCache.remove(_fenceCache.keys.first);
  }
}

/// Looks up the first enabled [NativeFence] declaring [language] on [backend].
NativeFence? matchNativeFence(
  ProviderContainer container, {
  required String language,
  String backend = 'dsh',
}) {
  final normalized = language.trim().toLowerCase();
  if (normalized.isEmpty) return null;
  final fences = container.read(nativeMessageFencesProvider(backend));
  for (final fence in fences) {
    if (fence.languages.contains(normalized)) return fence;
  }
  return null;
}

/// Tracks per-message plugin fence ordinals so only the first
/// [NativeLimits.fencesAutoExpanded] fences auto-expand in a single message.
class NativeFenceBudgetController {
  final Map<Object, int> _ordinals = <Object, int>{};

  int claim(Object token) => _ordinals.putIfAbsent(token, () => _ordinals.length);

  void reset() => _ordinals.clear();
}

/// Provides [NativeFenceBudgetController] to plugin fences inside one
/// `MarkdownBody`.
class NativeFenceBudget extends InheritedWidget {
  const NativeFenceBudget({super.key, required this.controller, required super.child});

  final NativeFenceBudgetController controller;

  static NativeFenceBudgetController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<NativeFenceBudget>()?.controller;

  @override
  bool updateShouldNotify(NativeFenceBudget oldWidget) => !identical(oldWidget.controller, controller);
}

/// Renders one closed plugin fence in place using [PluginView] inside a signed
/// [PluginFrame], or degrades cleanly to [CodeBlock].
class NativeFenceBlock extends ConsumerStatefulWidget {
  const NativeFenceBlock({
    super.key,
    required this.fence,
    required this.language,
    required this.source,
    required this.streaming,
    required this.closed,
  });

  final NativeFence fence;
  final String language;
  final String source;
  final bool streaming;
  final bool closed;

  @override
  ConsumerState<NativeFenceBlock> createState() => _NativeFenceBlockState();
}

class _NativeFenceBlockState extends ConsumerState<NativeFenceBlock> {
  final _slotToken = Object();
  bool _ordinalResolved = false;
  bool _expanded = true;
  bool _showSource = false;
  bool _loading = false;
  bool _failed = false;
  DshGoFenceResult? _result;
  String? _loadedKey;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_ordinalResolved) {
      _ordinalResolved = true;
      final ordinal = NativeFenceBudget.maybeOf(context)?.claim(_slotToken) ?? 0;
      _expanded = ordinal < NativeLimits.fencesAutoExpanded;
    }
    _maybeLoad();
  }

  @override
  void didUpdateWidget(NativeFenceBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.language != widget.language ||
        oldWidget.fence != widget.fence ||
        oldWidget.closed != widget.closed) {
      _loadedKey = null;
      _result = null;
      _failed = false;
      _maybeLoad();
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  DshGoScope _scope() {
    final msg = NativeMessageScope.maybeOf(context);
    return DshGoScope(sessionId: msg?.sessionId, messageId: msg?.messageId, backend: msg?.backend ?? 'dsh');
  }

  String _cacheKey(HostRef host, String locale, DshGoScope scope) =>
      '${uiHostKey(host)}|${widget.fence.package}|${widget.fence.id}|'
      '${widget.language.toLowerCase()}|${scope.sessionId ?? ''}|${scope.messageId ?? ''}|'
      '${scope.backend ?? ''}|$locale\u0000${widget.source}';

  void _maybeLoad() {
    if (!widget.closed || !_expanded || _showSource) return;
    final bridge = ref.read(nativeBridgeProvider);
    if (bridge == null) {
      if (!_failed) _failed = true;
      return;
    }
    if (utf8.encode(widget.source).length > _maxFenceContentBytes) {
      _failed = true;
      return;
    }
    final host = ref.read(activeHostProvider);
    final locale = ref.read(nativeLocaleProvider);
    final scope = _scope();
    final key = _cacheKey(host, locale, scope);
    if (_loadedKey == key) return;

    final cached = _cacheGet(key);
    if (cached != null) {
      _loadedKey = key;
      _result = cached;
      _loading = false;
      _failed = false;
      return;
    }

    _loadedKey = key;
    _loading = true;
    _failed = false;
    final gen = ++_generation;
    unawaited(_fetch(bridge, key, scope, locale, gen));
  }

  Future<void> _fetch(NativeBridge bridge, String key, DshGoScope scope, String locale, int gen) async {
    try {
      final result = await bridge.renderFence(
        pkg: widget.fence.package,
        id: widget.fence.id,
        language: widget.language.toLowerCase(),
        content: widget.source,
        scope: scope,
        locale: locale,
      );
      if (!mounted || gen != _generation) return;
      if (result.issues.isNotEmpty) {
        ref.read(nativeDiagnosticsProvider.notifier).report(
          widget.fence.package,
          '',
          [for (final i in result.issues) NativeIssue.fromBridge(i)],
        );
      }
      if (result.view == null) {
        setState(() {
          _loading = false;
          _failed = true;
        });
        return;
      }
      _cachePut(key, result);
      setState(() {
        _result = result;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _expand() {
    setState(() {
      _expanded = true;
      _showSource = false;
      _maybeLoad();
    });
  }

  void _toggleSource() {
    setState(() {
      _showSource = !_showSource;
      if (!_showSource) _maybeLoad();
    });
  }

  Widget _rawCode() => CodeBlock(code: widget.source, language: widget.language, replyActions: true);

  Widget _sourceButton(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final label = _showSource ? widget.fence.label : l10n.plugslotsFenceSource;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('native-fence-source-${widget.fence.id}'),
        onTap: _toggleSource,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_showSource ? AppIcons.plugin : AppIcons.code, size: 14, color: colors.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = ref.watch(nativePluginTitleProvider(widget.fence.package));
    final pluginIcon = ref.watch(nativeContributionsProvider.select((c) => c.plugin(widget.fence.package)?.icon));
    final icon = widget.fence.icon ?? pluginIcon;

    // Never evaluate an unclosed fence while tokens are still streaming in.
    if (!widget.closed) {
      if (!widget.streaming) return _rawCode();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: PluginFrame(
          key: ValueKey('native-fence-streaming-${widget.fence.id}'),
          pluginName: title,
          icon: icon,
          child: Row(
            children: [
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.8, color: DshColors.of(context).textTertiary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.plugslotsFenceLoading,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // If the user switched off this plugin's message.fences surface, degrade immediately.
    final enabled = ref.watch(nativeSurfaceOnProvider((widget.fence.package, NativeSurface.messageFences)));
    if (!enabled) return _rawCode();

    if (!_expanded) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: PluginFrame(
          key: ValueKey('native-fence-collapsed-${widget.fence.id}'),
          pluginName: title,
          icon: icon,
          trailing: _sourceButton(context),
          child: _showSource
              ? _rawCode()
              : Align(
                  alignment: Alignment.centerLeft,
                  child: DshUiControlButton(
                    key: ValueKey('native-fence-expand-${widget.fence.id}'),
                    label: l10n.plugslotsFenceExpand(title),
                    onPressed: _expand,
                  ),
                ),
        ),
      );
    }

    if (_showSource) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: PluginFrame(
          key: ValueKey('native-fence-source-frame-${widget.fence.id}'),
          pluginName: title,
          icon: icon,
          trailing: _sourceButton(context),
          child: _rawCode(),
        ),
      );
    }

    if (_failed) return _rawCode();

    final res = _result;
    if (_loading || res == null || res.view == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: PluginFrame(
          key: ValueKey('native-fence-loading-${widget.fence.id}'),
          pluginName: title,
          icon: icon,
          trailing: _sourceButton(context),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.8, color: DshColors.of(context).textTertiary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.plugslotsFenceLoading,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final bridge = ref.watch(nativeBridgeProvider);
    final scope = _scope();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: PluginFrame(
        key: ValueKey('native-fence-view-${widget.fence.id}'),
        pluginName: title,
        icon: icon,
        trailing: _sourceButton(context),
        child: PluginView(
          key: ValueKey(_loadedKey),
          view: res.view,
          data: res.data,
          clock: ref.watch(nativeClockProvider),
          showTitle: false,
          imageResolver: (src) =>
              src.startsWith('asset:') && bridge != null ? bridge.asset(widget.fence.package, src.substring(6)) : null,
          onAction: bridge == null
              ? null
              : (action) => runNativeTap(
                  context,
                  ref,
                  package: widget.fence.package,
                  surface: NativeSurface.messageFences,
                  id: widget.fence.id,
                  scope: scope,
                  action: action.id,
                  value: action.args,
                  userGesture: action.source != PluginActionSource.change,
                  gestureAt: action.gestureAt,
                ),
        ),
      ),
    );
  }
}
