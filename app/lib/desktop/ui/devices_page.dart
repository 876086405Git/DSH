// 设备: the code that pairs a phone on the left, the devices this computer knows on the
// right, live; this computer's name, renamed where it stands, and joining another
// computer by its link.
//
// ```
//   设备
//   书房电脑 ✎  · 192.168.1.8:47120
//   ╭ 连接手机              ╮   已连接的设备                          3
//   │ 用手机版 DSH Go 扫一扫 │   ╭ ▯ 小米 14     Android      ((·)) 局域网  ⊖ ╮
//   │       [ QR ]          │   │ ▭ 公司电脑    Windows       ☁ 中转     ⊖ │
//   │ 4:32 后失效    换一个  │   ╰ ▯ iPad        离线 · 3 小时前          ⊖ ╯
//   ╰ ( dshgo://…      ⧉ )  ╯   ⛓ 加入另一台电脑
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException, GatewayPairLink;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart' show HostKind, SshDshMode, SshHostConfig;
import '../../ui/common/app_dialog.dart';
import '../../ui/common/empty_view.dart';
import '../../ui/common/expand_reveal.dart';
import '../../ui/common/status_dot.dart';
import '../../ui/hive/hive_bits.dart' show hiveAgo;
import '../../ui/remote/host_status.dart' show hostKindIcon;
import '../../ui/remote/ssh_host_form.dart';
import '../../ui/shell/page_frame.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/workspace/text_prompt.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';
import 'pair_card.dart';
import 'relay_card.dart';
import 'remote_account_card.dart';
import 'ssh_hosts_card.dart';

class DevicesPage extends ConsumerWidget {
  const DevicesPage({super.key});

  /// The two panes together never grow wider than this.
  static const width = 1000.0;

  /// The pairing pane.
  static const pairWidth = 316.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final computer = ref.watch(thisComputerProvider), gateway = computer.gateway;
    if (computer.phase == ThisComputerPhase.failed) {
      return AppPage.list(
        title: l10n.desktopDevices,
        children: [
          EmptyView(
            icon: AppIcons.offline,
            title: l10n.desktopFailed,
            message: l10n.desktopFailedText,
            actionLabel: l10n.commonRetry,
            onAction: () => ref.read(thisComputerProvider.notifier).retry(),
          ),
        ],
      );
    }
    final address = gateway != null && gateway.listening && gateway.addresses.isNotEmpty
        ? gateway.addresses.first
        : null;
    final pair = const _PairPane();
    final list = _DeviceList(
      devices: gateway?.devices ?? const [],
      relay: gateway?.relay,
      remoteAccount: computer.remoteAccount,
    );
    return AppBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LayoutBuilder(
          builder: (context, box) {
            final side = box.maxWidth >= 720;
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: ((box.maxWidth - width) / 2).clamp(24.0, double.infinity),
                vertical: 36,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(header: true, child: Text(l10n.desktopDevices, style: theme.textTheme.headlineLarge)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (gateway != null) _ComputerName(name: gateway.name),
                      if (gateway != null && address != null) const SizedBox(width: 8),
                      if (address != null)
                        Flexible(
                          child: Text(
                            '·  $address',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.tabular(theme.textTheme.bodyMedium!.copyWith(color: colors.textTertiary)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _FirewallNotice(firewall: gateway?.firewall),
                  const SizedBox(height: 8),
                  if (side)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: box.maxWidth >= 860 ? 28 : 20,
                      children: [
                        SizedBox(width: pairWidth, child: pair),
                        Expanded(child: list),
                      ],
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 24,
                      children: [
                        Center(
                          child: SizedBox(width: pairWidth, child: pair),
                        ),
                        list,
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// This computer's name, renamed where it stands: a click, type, Enter (Esc leaves it).
class _ComputerName extends ConsumerStatefulWidget {
  const _ComputerName({required this.name});

  final String name;

  @override
  ConsumerState<_ComputerName> createState() => _ComputerNameState();
}

class _ComputerNameState extends ConsumerState<_ComputerName> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) _save();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _edit() {
    _text.value = TextEditingValue(
      text: widget.name,
      selection: TextSelection(baseOffset: 0, extentOffset: widget.name.length),
    );
    setState(() => _editing = true);
    _focus.requestFocus();
  }

  void _save() {
    if (!_editing) return;
    final next = _text.text.trim();
    setState(() => _editing = false);
    if (next.isNotEmpty && next != widget.name) unawaited(ref.read(thisComputerProvider.notifier).rename(next));
  }

  void _cancel() {
    if (!_editing) return;
    _text.text = widget.name;
    setState(() => _editing = false);
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500);
    if (_editing) {
      return SizedBox(
        width: 220,
        height: 30,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
            final composing = _text.value.composing;
            if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
            _cancel();
            return KeyEventResult.handled;
          },
          child: TextField(
            controller: _text,
            focusNode: _focus,
            maxLength: 40,
            style: style,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              filled: true,
              fillColor: desktopWell(context),
              hintText: l10n.desktopComputerName,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(borderRadius: AppShape.radiusSm, borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                borderRadius: AppShape.radiusSm,
                borderSide: BorderSide(color: desktopFocusRing(context), width: 1.5),
              ),
            ),
          ),
        ),
      );
    }
    final hairline = DshSurfaces.of(context).card.hairline;
    return Tooltip(
      message: l10n.desktopRenameComputer,
      waitDuration: const Duration(milliseconds: 500),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AppShape.radiusSm,
          border: Border.all(color: hairline, width: 0.5),
        ),
        child: DesktopHover(
          onTap: _edit,
          semanticLabel: '${widget.name}，${l10n.desktopRenameComputer}',
          rest: DshSurfaces.of(context).card.fill,
          borderRadius: AppShape.radiusSm,
          cursor: SystemMouseCursors.click,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 4, 8, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Text(widget.name, style: style),
                Icon(AppIcons.rename, size: 13, color: DshColors.of(context).textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm Windows Firewall notice (docs/design/desktop.md): shown only when the
/// gateway reports `missing` or `blocked`, disappears once `allowed` or `null`.
class _FirewallNotice extends ConsumerStatefulWidget {
  const _FirewallNotice({required this.firewall});

  final String? firewall;

  @override
  ConsumerState<_FirewallNotice> createState() => _FirewallNoticeState();
}

class _FirewallNoticeState extends ConsumerState<_FirewallNotice> {
  bool _allowing = false;
  WindowsFirewallResult? _feedback;
  String? _lastVisibleState;

  bool get _visible => widget.firewall == 'missing' || widget.firewall == 'blocked';

  @override
  void didUpdateWidget(_FirewallNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_visible) {
      _lastVisibleState = widget.firewall;
    } else if (_feedback != null) {
      _feedback = null;
    }
  }

  Future<void> _allow() async {
    if (_allowing) return;
    setState(() {
      _allowing = true;
      _feedback = null;
    });
    WindowsFirewallResult result;
    try {
      result = await ref.read(thisComputerProvider.notifier).allowFirewall();
    } catch (_) {
      result = const WindowsFirewallResult(outcome: WindowsFirewallOutcome.failed, code: 'failed');
    }
    if (!mounted) return;
    setState(() {
      _allowing = false;
      _feedback = result.isAllowed ? null : result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final effective = _visible ? widget.firewall! : _lastVisibleState;
    if (!_visible && effective == null) return const SizedBox.shrink();
    final blocked = effective == 'blocked';
    final title = blocked ? l10n.desktopFirewallBlockedTitle : l10n.desktopFirewallMissingTitle;
    final body = blocked ? l10n.desktopFirewallBlockedBody : l10n.desktopFirewallMissingBody;
    final actionLabel = _allowing
        ? l10n.desktopFirewallAllowing
        : blocked
        ? l10n.desktopFirewallBlockedAction
        : l10n.desktopFirewallMissingAction;
    final feedbackText = switch (_feedback?.outcome) {
      WindowsFirewallOutcome.cancelled => l10n.desktopFirewallCancelled,
      WindowsFirewallOutcome.failed || WindowsFirewallOutcome.unavailable => l10n.desktopFirewallFailed,
      _ => null,
    };
    final feedbackColor = _feedback?.outcome == WindowsFirewallOutcome.cancelled ? colors.textTertiary : colors.danger;
    final dark = theme.brightness == Brightness.dark;
    final baseCard = DshSurfaces.of(context).card;
    final noticeStyle = blocked
        ? baseCard.copyWith(
            fill: Color.alphaBlend(colors.warning.withValues(alpha: dark ? 0.12 : 0.08), baseCard.fill),
            fallbackFill: Color.alphaBlend(colors.warning.withValues(alpha: dark ? 0.12 : 0.08), baseCard.fallbackFill),
            hairline: colors.warning.withValues(alpha: 0.34),
          )
        : baseCard;
    final iconColor = blocked ? colors.warning : theme.colorScheme.primary;
    final buttonChild = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_allowing) ...[
          const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.8)),
          const SizedBox(width: 8),
        ],
        Text(actionLabel),
      ],
    );
    final button = blocked
        ? FilledButton(
            key: const ValueKey('devices-firewall-allow'),
            onPressed: _allowing ? null : () => unawaited(_allow()),
            child: buttonChild,
          )
        : FilledButton.tonal(
            key: const ValueKey('devices-firewall-allow'),
            onPressed: _allowing ? null : () => unawaited(_allow()),
            child: buttonChild,
          );
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 3),
        Text(body, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45)),
        if (feedbackText != null) ...[
          const SizedBox(height: 6),
          Text(
            feedbackText,
            key: const ValueKey('devices-firewall-feedback'),
            style: theme.textTheme.bodySmall?.copyWith(color: feedbackColor, height: 1.4),
          ),
        ],
      ],
    );
    return ExpandReveal(
      open: _visible,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: GlassSurface(
          key: const ValueKey('devices-firewall-notice'),
          tier: GlassTier.card,
          borderRadius: AppShape.radiusXl,
          style: noticeStyle,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final icon = DecoratedBox(
                decoration: ShapeDecoration(
                  color: iconColor.withValues(alpha: dark ? 0.16 : 0.10),
                  shape: SquircleBorder(
                    borderRadius: AppShape.radiusSm,
                    side: BorderSide(color: iconColor.withValues(alpha: dark ? 0.28 : 0.16), width: 0.5),
                  ),
                ),
                child: SizedBox.square(
                  dimension: 34,
                  child: Icon(blocked ? AppIcons.securityWarning : AppIcons.permissions, size: 18, color: iconColor),
                ),
              );
              if (constraints.maxWidth >= 560) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(child: copy),
                    const SizedBox(width: 14),
                    button,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      icon,
                      const SizedBox(width: 12),
                      Expanded(child: copy),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Padding(padding: const EdgeInsets.only(left: 46), child: button),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A frosted glass pane for the pairing QR code, cohesive with [_DeviceList] and [DesktopFirstRun].
class _PairPane extends ConsumerWidget {
  const _PairPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final relay = ref.watch(thisComputerProvider.select((c) => c.gateway?.relay));
    final remoteSignedIn = ref.watch(thisComputerProvider.select((c) => c.remoteAccount?.signedIn == true));
    final hasRelay = relay != null && relay.enabled && (relay.url?.trim().isNotEmpty ?? false);
    final scopeIcon = hasRelay ? AppIcons.pathRelay : AppIcons.pathLan;
    final scopeColor = hasRelay
        ? (relay.status == GatewayRelayStatus.connected ? colors.success : theme.colorScheme.primary)
        : colors.textTertiary;
    final scopeText = hasRelay
        ? l10n.desktopPairScopeRelay
        : remoteSignedIn
        ? l10n.desktopPairScopeLanWithRemote
        : l10n.desktopPairScopeLanOnly;
    return GlassSurface(
      key: const ValueKey('devices-pair-pane'),
      tier: GlassTier.card,
      borderRadius: AppShape.radiusXl,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.desktopPairTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            l10n.desktopPairHint,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
          ),
          const SizedBox(height: 18),
          const PairCard(size: DevicesPage.pairWidth - 44),
          const SizedBox(height: 12),
          DecoratedBox(
            key: const ValueKey('devices-pair-scope'),
            decoration: ShapeDecoration(
              color: desktopWell(context),
              shape: Squircle.border(
                AppShape.md,
                side: BorderSide(color: DshSurfaces.of(context).card.hairline, width: 0.5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: Icon(scopeIcon, size: 13.5, color: scopeColor),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      scopeText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: hasRelay ? theme.colorScheme.onSurfaceVariant : colors.textTertiary,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceList extends ConsumerStatefulWidget {
  const _DeviceList({required this.devices, this.relay, this.remoteAccount});

  final List<GatewayDevice> devices;
  final GatewayRelayState? relay;
  final RemoteAccountState? remoteAccount;

  @override
  ConsumerState<_DeviceList> createState() => _DeviceListState();
}

class _DeviceListState extends ConsumerState<_DeviceList> {
  /// Those there when the page opened come without a movement; a new one slides in.
  late final _known = {for (final device in widget.devices) device.id};

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    // Online first, then the most recently seen.
    final sorted = [...widget.devices]
      ..sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        return (b.lastSeen ?? DateTime(0)).compareTo(a.lastSeen ?? DateTime(0));
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSurface(
          key: const ValueKey('devices-list-card'),
          tier: GlassTier.card,
          borderRadius: AppShape.radiusXl,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.desktopDevicesKnown,
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (sorted.isNotEmpty)
                          DecoratedBox(
                            decoration: ShapeDecoration(
                              color: desktopWell(context),
                              shape: StadiumBorder(side: BorderSide(color: hairline, width: 0.5)),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              child: Text(
                                '${sorted.length}',
                                style: AppType.tabular(
                                  theme.textTheme.labelSmall!.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.desktopDevicesKnownHint,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 0.5, indent: 22, endIndent: 22, color: hairline),
              AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.standard),
                child: sorted.isEmpty
                    ? const _NoDevices(key: ValueKey('none'))
                    : Padding(
                        key: const ValueKey('list'),
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final device in sorted)
                              _Arrive(
                                key: ValueKey(device.id),
                                fresh: _known.add(device.id),
                                child: _DeviceRow(device: device),
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _DeviceActionButton(
              icon: AppIcons.link,
              label: l10n.desktopJoin,
              onPressed: () => unawaited(_join(context, ref)),
            ),
            _DeviceActionButton(
              key: const ValueKey('devices-add-ssh'),
              icon: hostKindIcon(HostKind.ssh),
              label: l10n.remoteAddSshHost,
              onPressed: () => unawaited(
                Navigator.of(context).push<SshHostConfig>(
                  MaterialPageRoute(builder: (_) => const SshHostFormPage(initialDshMode: SshDshMode.none)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const SshHostsCard(),
        if (widget.relay != null || widget.remoteAccount != null) ...[
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              l10n.desktopCrossNetworkSection,
              style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500, color: colors.textTertiary),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (widget.relay case final relay?) RelayCard(relay: relay),
        if (widget.remoteAccount case final remoteAccount?) ...[
          if (widget.relay != null) const SizedBox(height: 14),
          RemoteAccountCard(account: remoteAccount),
        ],
      ],
    );
  }

  static bool _isRelayAuthError(Object error) {
    if (error is GatewayException && error.code == 'relay-auth') return true;
    if (error is DshHttpException && error.statusCode == 502) {
      final lower = error.message.toLowerCase();
      return lower.contains('unauthorized') ||
          lower.contains('relay-auth') ||
          lower.contains('relay token') ||
          lower.contains('invalid token');
    }
    return false;
  }

  static Future<void> _join(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n, messenger = ScaffoldMessenger.maybeOf(context);
    final link = await showTextPrompt(
      context,
      title: l10n.desktopJoin,
      hint: l10n.desktopJoinHint,
      confirm: l10n.desktopJoinAction,
      mono: true,
      validate: (text) => text.isEmpty
          ? l10n.desktopJoinHint
          : GatewayPairLink.tryParse(text) == null
          ? l10n.computerPairErrNotLink
          : null,
    );
    if (link == null || link.trim().isEmpty) return;
    final trimmed = link.trim();
    final parsed = GatewayPairLink.tryParse(trimmed);
    try {
      await ref.read(thisComputerProvider.notifier).join(trimmed);
    } catch (error) {
      if (parsed?.relay != null && _isRelayAuthError(error) && context.mounted) {
        final token = await showTextPrompt(
          context,
          title: l10n.computerPairRelayTokenTitle,
          caption: l10n.desktopJoinRelayTokenBody,
          hint: l10n.computerPairRelayTokenHint,
          confirm: l10n.desktopJoinAction,
          obscure: true,
          validate: (text) => text.isEmpty ? l10n.computerPairRelayTokenHint : null,
        );
        if (token == null || token.trim().isEmpty) return;
        try {
          await ref.read(thisComputerProvider.notifier).join(trimmed, relayToken: token.trim());
          return;
        } catch (retryError) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                _isRelayAuthError(retryError) ? l10n.desktopJoinRelayAuthFailed : l10n.desktopJoinFailed,
              ),
            ),
          );
          return;
        }
      }
      messenger?.showSnackBar(SnackBar(content: Text(l10n.desktopJoinFailed)));
    }
  }
}

/// Nobody yet: sits serenely inside the frosted devices card.
class _NoDevices extends StatelessWidget {
  const _NoDevices({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    return SizedBox(
      height: 312,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  Icon(AppIcons.thisPhone, size: 26, color: colors.textTertiary),
                  Icon(AppIcons.pathLan, size: 16, color: colors.textTertiary.withValues(alpha: 0.6)),
                  Icon(AppIcons.computer, size: 28, color: colors.textTertiary),
                ],
              ),
              const SizedBox(height: 16),
              Text(l10n.desktopDevicesNone, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                l10n.desktopDevicesNoneHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeviceActionButton extends StatelessWidget {
  const _DeviceActionButton({super.key, required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hairline = DshSurfaces.of(context).card.hairline;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: hairline, width: 0.5),
      ),
      child: DesktopHover(
        onTap: onPressed,
        semanticLabel: label,
        rest: DshSurfaces.of(context).card.fill,
        borderRadius: AppShape.radiusMd,
        cursor: SystemMouseCursors.click,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              Icon(icon, size: 16, color: scheme.primary),
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row that was not there opens its place and fades in.
class _Arrive extends StatefulWidget {
  const _Arrive({super.key, required this.fresh, required this.child});

  final bool fresh;
  final Widget child;

  @override
  State<_Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<_Arrive> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, value: widget.fresh ? 0 : 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_in.value < 1 && !_in.isAnimating) {
      _in.animateTo(1, duration: AppMotion.of(context, AppMotion.emphasized), curve: AppMotion.glide);
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
    sizeFactor: _in,
    alignment: Alignment.topCenter,
    child: FadeTransition(opacity: _in, child: widget.child),
  );
}

class _DeviceRow extends ConsumerStatefulWidget {
  const _DeviceRow({required this.device});

  final GatewayDevice device;

  @override
  ConsumerState<_DeviceRow> createState() => _DeviceRowState();
}

class _DeviceRowState extends ConsumerState<_DeviceRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final about = device.online
        ? (device.platform.isEmpty ? l10n.desktopOnline : _platformName(device.platform))
        : device.lastSeen == null
        ? l10n.desktopAway
        : l10n.desktopAwaySince(
            hiveAgo(l10n, device.lastSeen!.millisecondsSinceEpoch, pairClock().millisecondsSinceEpoch),
          );
    final path = device.online ? device.path : null;
    void menu() => unawaited(_remove(context, ref));
    return Semantics(
      onLongPress: menu,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: RepaintBoundary(
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            decoration: BoxDecoration(
              color: _hover ? desktopHoverFill(context) : Colors.transparent,
              borderRadius: AppShape.radiusMd,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    _DeviceGlyph(device: device),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: 15,
                              height: 1.35,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            about,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                          ),
                        ],
                      ),
                    ),
                    if (path != null) ...[
                      const SizedBox(width: 12),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            switch (path) {
                              GatewayPath.lan => AppIcons.pathLan,
                              GatewayPath.p2p => AppIcons.pathDirect,
                              GatewayPath.relay => AppIcons.pathRelay,
                            },
                            size: 13,
                            color: colors.textTertiary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            switch (path) {
                              GatewayPath.lan => l10n.desktopPathLan,
                              GatewayPath.p2p => l10n.desktopPathP2p,
                              GatewayPath.relay => l10n.desktopPathRelay,
                            },
                            style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(width: 12),
                    _RemoveDeviceKey(tooltip: l10n.desktopRemove, onPressed: menu),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.desktopRemoveAsk(widget.device.name)),
        content: Text(l10n.desktopRemoveText),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: DshColors.of(dialog).danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.desktopRemove),
          ),
        ],
      ),
    );
    if (sure == true) await ref.read(thisComputerProvider.notifier).remove(widget.device.id);
  }

  static String _platformName(String platform) => switch (platform) {
    'android' => 'Android',
    'ios' => 'iOS',
    'ohos' => 'HarmonyOS',
    'windows' => 'Windows',
    'macos' => 'macOS',
    'linux' => 'Linux',
    _ => platform,
  };
}

/// Remove-device icon button with subtle red-tinted hover feedback and pointer cursor.
class _RemoveDeviceKey extends StatefulWidget {
  const _RemoveDeviceKey({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_RemoveDeviceKey> createState() => _RemoveDeviceKeyState();
}

class _RemoveDeviceKeyState extends State<_RemoveDeviceKey> {
  bool _hover = false;
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final danger = DshColors.of(context).danger;
    final fill = _down
        ? danger.withValues(alpha: dark ? 0.24 : 0.16)
        : _hover
        ? danger.withValues(alpha: dark ? 0.16 : 0.10)
        : Colors.transparent;
    final iconColor = (_hover || _down) ? danger : theme.colorScheme.onSurfaceVariant;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: FocusableActionDetector(
            mouseCursor: SystemMouseCursors.click,
            onShowFocusHighlight: (value) => setState(() => _focus = value),
            actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _down = true),
              onTapCancel: () => setState(() => _down = false),
              onTap: () {
                setState(() => _down = false);
                widget.onPressed();
              },
              child: RepaintBoundary(
                child: AnimatedContainer(
                  duration: AppMotion.of(context, AppMotion.quick),
                  curve: AppMotion.std,
                  width: DesktopKey.defaultSize,
                  height: DesktopKey.defaultSize,
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(8),
                    border: _focus
                        ? Border.all(
                            color: desktopFocusRing(context),
                            width: 1.5,
                            strokeAlign: BorderSide.strokeAlignOutside,
                          )
                        : null,
                  ),
                  child: Icon(AppIcons.remove, size: 17, color: iconColor),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A phone or a computer, with a dot that says whether it is here now.
class _DeviceGlyph extends StatelessWidget {
  const _DeviceGlyph({required this.device});

  final GatewayDevice device;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 32,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(
            child: Icon(
              device.computer ? AppIcons.computer : AppIcons.thisPhone,
              size: 20,
              color: device.online ? scheme.onSurface : scheme.onSurfaceVariant,
            ),
          ),
          Positioned(
            right: 2,
            bottom: 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.standard),
                child: StatusDot(
                  key: ValueKey(device.online),
                  tone: device.online ? StatusTone.ok : StatusTone.idle,
                  size: 7,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
