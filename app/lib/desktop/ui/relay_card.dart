// Self-hosted zero-knowledge relay controls on the desktop Devices page
// (docs/design/gateway-relay.md): status, toggle, URL validation and obscured token entry.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show normalizeGatewayRelayUrl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../ui/common/expand_reveal.dart';
import '../../ui/common/status_dot.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';

class RelayCard extends ConsumerStatefulWidget {
  const RelayCard({super.key, required this.relay});

  final GatewayRelayState relay;

  @override
  ConsumerState<RelayCard> createState() => _RelayCardState();
}

class _RelayCardState extends ConsumerState<RelayCard> {
  final _urlController = TextEditingController();
  final _tokenController = TextEditingController();
  bool _editing = false;
  bool _enableOnSave = false;
  bool _saving = false;
  bool _obscureToken = true;
  bool _clearToken = false;
  String? _urlError;
  String? _saveError;

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  void _openEditor({bool enableOnSave = false}) {
    _urlController.text = widget.relay.url ?? '';
    _tokenController.clear();
    setState(() {
      _editing = true;
      _enableOnSave = enableOnSave;
      _obscureToken = true;
      _clearToken = false;
      _urlError = null;
      _saveError = null;
    });
  }

  void _closeEditor() {
    _tokenController.clear();
    setState(() {
      _editing = false;
      _enableOnSave = false;
      _clearToken = false;
      _urlError = null;
      _saveError = null;
    });
  }

  Future<void> _toggle(bool next) async {
    if (_saving) return;
    final hasUrl = widget.relay.url != null && widget.relay.url!.isNotEmpty;
    if (next && !hasUrl) {
      _openEditor(enableOnSave: true);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).configureRelay(enabled: next);
    } catch (_) {
      if (mounted) {
        setState(() => _saveError = context.l10n.desktopRelaySaveFailed);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final l10n = context.l10n;
    final rawUrl = _urlController.text.trim();
    final rawToken = _tokenController.text.trim();

    String? normalized;
    if (rawUrl.isEmpty) {
      if (_enableOnSave) {
        setState(() => _urlError = l10n.desktopRelayInvalidUrl);
        return;
      }
    } else {
      try {
        normalized = normalizeGatewayRelayUrl(rawUrl);
      } on ArgumentError {
        setState(() => _urlError = l10n.desktopRelayInvalidUrl);
        return;
      }
    }

    final hadUrl = widget.relay.url != null && widget.relay.url!.isNotEmpty;
    final urlChanged = normalized != widget.relay.url;
    final nextToken = normalized != null && rawToken.isNotEmpty ? rawToken : null;
    final bool? nextEnabled = normalized == null
        ? false
        : (_enableOnSave || (!widget.relay.enabled && !hadUrl) ? true : null);

    setState(() {
      _saving = true;
      _urlError = null;
      _saveError = null;
    });
    try {
      await ref
          .read(thisComputerProvider.notifier)
          .configureRelay(
            enabled: nextEnabled,
            url: normalized,
            clearUrl: normalized == null,
            token: nextToken,
            // Changing or clearing the relay URL clears any previous server's token unless replaced.
            clearToken: (_clearToken || normalized == null || urlChanged) && nextToken == null,
          );
      if (mounted) _closeEditor();
    } catch (_) {
      if (mounted) setState(() => _saveError = l10n.desktopRelaySaveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    final relay = widget.relay;
    final hasUrl = relay.url != null && relay.url!.isNotEmpty;

    final (StatusTone tone, String statusText, Color statusColor) = !relay.enabled
        ? (StatusTone.idle, l10n.desktopRelayStatusOff, colors.textTertiary)
        : switch (relay.status) {
            GatewayRelayStatus.connected => (StatusTone.ok, l10n.desktopRelayStatusConnected, colors.success),
            GatewayRelayStatus.connecting => (
              StatusTone.busy,
              l10n.desktopRelayStatusConnecting,
              theme.colorScheme.primary,
            ),
            GatewayRelayStatus.error => (StatusTone.error, l10n.desktopRelayStatusError, colors.danger),
            GatewayRelayStatus.off => (StatusTone.idle, l10n.desktopRelayStatusStandby, colors.textTertiary),
          };

    InputDecoration fieldDecoration({required String hint, String? error, Widget? suffix}) => InputDecoration(
      isDense: true,
      filled: true,
      fillColor: desktopWell(context),
      hintText: hint,
      errorText: error,
      suffixIcon: suffix,
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: hairline, width: 0.5),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: hairline, width: 0.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: desktopFocusRing(context), width: 1.5),
      ),
    );

    return GlassSurface(
      key: const ValueKey('devices-relay-card'),
      tier: GlassTier.card,
      borderRadius: AppShape.radiusXl,
      padding: const EdgeInsets.fromLTRB(22, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                AppIcons.pathRelay,
                size: 17,
                color: relay.enabled ? theme.colorScheme.primary : colors.textTertiary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(l10n.desktopRelayTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    DecoratedBox(
                      key: const ValueKey('devices-relay-nologin-badge'),
                      decoration: ShapeDecoration(color: desktopWell(context), shape: const StadiumBorder()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                        child: Text(
                          l10n.desktopRelayNoLoginBadge,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textTertiary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusDot(tone: tone, size: 7, animateColor: true),
                        const SizedBox(width: 6),
                        Text(
                          statusText,
                          key: const ValueKey('devices-relay-status'),
                          style: theme.textTheme.labelMedium?.copyWith(color: statusColor, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              DesktopHover(
                key: const ValueKey('devices-relay-configure'),
                onTap: _saving ? null : (_editing ? _closeEditor : _openEditor),
                semanticLabel: hasUrl ? l10n.commonEdit : l10n.desktopRelayConfigure,
                borderRadius: AppShape.radiusSm,
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  child: Text(
                    _editing
                        ? l10n.commonCancel
                        : hasUrl
                        ? l10n.commonEdit
                        : l10n.desktopRelayConfigure,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Switch(
                key: const ValueKey('devices-relay-switch'),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                value: relay.enabled,
                onChanged: _saving ? null : (next) => unawaited(_toggle(next)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (hasUrl)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                Text(
                  relay.url!,
                  key: const ValueKey('devices-relay-url'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.mono(size: 12.5, color: theme.colorScheme.onSurfaceVariant),
                ),
                if (relay.hasToken)
                  DecoratedBox(
                    key: const ValueKey('devices-relay-token-badge'),
                    decoration: ShapeDecoration(color: desktopWell(context), shape: const StadiumBorder()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Icon(AppIcons.lock, size: 11, color: colors.textTertiary),
                          Text(
                            l10n.desktopRelayTokenConfigured,
                            style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else
            Text(
              l10n.desktopRelayHint,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
            ),
          if (relay.error case final error? when error.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: Icon(AppIcons.warning, size: 14, color: colors.danger),
                ),
                Expanded(
                  child: Text(
                    error,
                    key: const ValueKey('devices-relay-error'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.danger, height: 1.4),
                  ),
                ),
              ],
            ),
          ],
          if (!_editing && _saveError != null) ...[
            const SizedBox(height: 6),
            Text(
              _saveError!,
              key: const ValueKey('devices-relay-save-error'),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
            ),
          ],
          ExpandReveal(
            open: _editing,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Divider(height: 1, thickness: 0.5, color: hairline),
                const SizedBox(height: 12),
                Text(
                  l10n.desktopRelayUrlLabel,
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 5),
                TextField(
                  key: const ValueKey('devices-relay-url-input'),
                  controller: _urlController,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: AppType.mono(size: 13),
                  onChanged: (_) {
                    if (_urlError != null) setState(() => _urlError = null);
                  },
                  onSubmitted: (_) => unawaited(_save()),
                  decoration: fieldDecoration(hint: l10n.desktopRelayUrlHint, error: _urlError),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.desktopRelayTokenLabel,
                        style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                    if (relay.hasToken && !_clearToken)
                      TextButton(
                        key: const ValueKey('devices-relay-token-clear'),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.danger,
                          minimumSize: const Size(0, 26),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _clearToken = true;
                                _tokenController.clear();
                              }),
                        child: Text(l10n.desktopRelayTokenClear),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                TextField(
                  key: const ValueKey('devices-relay-token-input'),
                  controller: _tokenController,
                  obscureText: _obscureToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (value) {
                    if (value.isNotEmpty && _clearToken) setState(() => _clearToken = false);
                  },
                  onSubmitted: (_) => unawaited(_save()),
                  decoration: fieldDecoration(
                    hint: _clearToken
                        ? l10n.desktopRelayTokenWillClear
                        : relay.hasToken
                        ? l10n.desktopRelayTokenKeepHint
                        : l10n.desktopRelayTokenHint,
                    suffix: IconButton(
                      icon: Icon(_obscureToken ? AppIcons.showSecret : AppIcons.hideSecret, size: 17),
                      onPressed: () => setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                if (_saveError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _saveError!,
                    key: const ValueKey('devices-relay-save-error'),
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  l10n.desktopRelayDeployNote,
                  key: const ValueKey('devices-relay-deploy-note'),
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.4),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      key: const ValueKey('devices-relay-cancel'),
                      onPressed: _saving ? null : _closeEditor,
                      child: Text(l10n.commonCancel),
                    ),
                    FilledButton(
                      key: const ValueKey('devices-relay-save'),
                      onPressed: _saving ? null : () => unawaited(_save()),
                      child: _saving
                          ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                          : Text(l10n.commonSave),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
