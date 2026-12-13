import 'dart:async';

import 'package:dsh_client/dsh_client.dart'
    show
        DeviceHubApi,
        DeviceHubList,
        DeviceInfo,
        DeviceLogoutCompleted,
        DeviceLogoutFailed,
        DeviceLogoutRejected,
        DshClient;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart' show hostNameProvider;
import '../../state/device_hub_state.dart';
import '../../state/hosts_state.dart';
import '../../state/read_list_identity.dart';
import '../common/app_dialog.dart';
import '../common/empty_view.dart';
import '../common/expand_reveal.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/status_chip.dart';
import '../forum/forum_widgets.dart' show forumAgo;
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Devices signed in to the active host, and a way to sign one out.
class DevicesPage extends ConsumerStatefulWidget {
  const DevicesPage({super.key});

  @override
  ConsumerState<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends ConsumerState<DevicesPage> {
  Timer? _poll;
  final _signingOut = <String>{};

  /// Signed out here: the row folds away before the next read drops it.
  final _gone = <String>{};

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Re-reads at the Host's own interval while the page is open.
  void _schedule(DeviceHubList list) {
    _poll?.cancel();
    final ms = list.pollIntervalMs.clamp(5000, 10 * 60 * 1000);
    _poll = Timer(Duration(milliseconds: ms), () {
      if (mounted) ref.invalidate(deviceHubProvider);
    });
  }

  Future<void> _signOut(DshClient client, DeviceInfo device) async {
    final l10n = context.l10n;
    final name = deviceName(l10n, device);
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.devicesSignOutTitle(name)),
        content: Text(l10n.devicesSignOutBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.devicesSignOut)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _signingOut.add(device.id));
    String message;
    try {
      final result = await client.requestDeviceLogout(device.id);
      if (result is DeviceLogoutCompleted) _gone.add(device.id);
      message = switch (result) {
        DeviceLogoutCompleted() => l10n.devicesSignedOut(name),
        DeviceLogoutFailed() => l10n.devicesSignOutUnconfirmed(name),
        DeviceLogoutRejected(:final reason) => switch (reason) {
          'not-found' => l10n.devicesSignOutNotFound,
          'in-progress' => l10n.devicesSignOutInProgress,
          _ => l10n.devicesSignOutUnsupported,
        },
      };
    } catch (_) {
      message = l10n.devicesSignOutFailed;
    }
    if (!mounted) return;
    setState(() => _signingOut.remove(device.id));
    // A failed issuer may have revoked part of it already: re-read, never guess.
    ref.invalidate(deviceHubProvider);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen(deviceHubProvider, (_, next) {
      final list = next.value;
      if (list != null && !next.isLoading) _schedule(list);
    });
    final async = ref.watch(deviceHubProvider);
    final client = ref.watch(readListLiveConnectionProvider)?.client;
    final list = async.value;
    final selected = ref.watch(activeHostProvider);
    final devices = [...?list?.devices];
    if (list != null) devices.sort((a, b) => _compare(list, a, b));
    final section = ref.watch(hostNameProvider(selected)) ?? l10n.commonRemoteHost;
    final Widget body;
    if (list != null) {
      body = SettingsSection(
        key: const ValueKey('list'),
        title: section,
        children: [
          for (final (i, device) in devices.indexed)
            FadeSlideIn(
              key: ValueKey(device.id),
              index: i,
              child: ExpandReveal(
                open: !_gone.contains(device.id),
                child: _DeviceRow(
                  device: device,
                  current: device.id == list.currentDeviceId,
                  busy: _signingOut.contains(device.id),
                  onSignOut: client == null ? null : () => unawaited(_signOut(client, device)),
                ),
              ),
            ),
        ],
      );
    } else if (async.hasError) {
      body = EmptyView(
        key: const ValueKey('error'),
        icon: AppIcons.offline,
        title: l10n.devicesLoadFailed,
        actionLabel: l10n.commonRetry,
        onAction: () => ref.invalidate(deviceHubProvider),
      );
    } else if (async.isLoading) {
      body = SettingsSection(
        key: const ValueKey('loading'),
        title: section,
        children: const [_GhostRow(), _GhostRow(), _GhostRow()],
      );
    } else {
      body = EmptyView(key: const ValueKey('none'), icon: AppIcons.remoteHosts, title: l10n.devicesUnavailable);
    }
    return AppPage.list(
      title: l10n.devicesTitle,
      subtitle: Text(l10n.devicesHint),
      children: [
        AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.standard),
          switchInCurve: AppMotion.std,
          switchOutCurve: AppMotion.std,
          layoutBuilder: (current, previous) =>
              Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
          child: body,
        ),
      ],
    );
  }

  /// This device first, then the ones online, then the most recent sign-in.
  static int _compare(DeviceHubList list, DeviceInfo a, DeviceInfo b) {
    int rank(DeviceInfo d) => d.id == list.currentDeviceId
        ? 0
        : d.live
        ? 1
        : 2;
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : (b.lastLoginAt ?? 0).compareTo(a.lastLoginAt ?? 0);
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.device, required this.current, required this.busy, required this.onSignOut});

  final DeviceInfo device;
  final bool current;
  final bool busy;
  final VoidCallback? onSignOut;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final login = device.lastLoginAt;
    final present = device.live || current;
    final details = [
      if (current)
        l10n.devicesThisDevice
      else if (device.live)
        l10n.devicesOnline
      else if (login != null)
        l10n.devicesLastSignIn(forumAgo(DateTime.fromMillisecondsSinceEpoch(login))),
      ?_platform(device),
      if (device.model != null) ?_browserName(device),
    ];
    return ListPageRow(
      leading: _DeviceGlyph(icon: _icon(device.kind), present: present),
      title: deviceName(l10n, device),
      badge: device.secure ? null : StatusChip(tone: StatusTone.warn, label: l10n.devicesInsecure),
      subtitle: details.join(' · '),
      trailing: current
          ? null
          : AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              child: busy
                  ? Padding(
                      key: const ValueKey('busy'),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 1.6, color: dsh.textTertiary),
                      ),
                    )
                  : TextButton(
                      key: const ValueKey('sign-out'),
                      onPressed: onSignOut,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      child: Text(l10n.devicesSignOutShort),
                    ),
            ),
    );
  }

  static String? _platform(DeviceInfo device) {
    final platform = device.platform;
    if (platform == null) return null;
    final version = device.platformVersion;
    return version == null ? platform : '$platform $version';
  }

  static IconData _icon(String kind) => switch (kind) {
    'phone' => AppIcons.thisPhone,
    'desktop' => AppIcons.computer,
    'browser' => AppIcons.browser,
    _ => AppIcons.remoteHosts,
  };
}

/// What the person would call the device: its model, else its browser, else
/// what kind of device it is.
String deviceName(L10n l10n, DeviceInfo device) =>
    device.model ??
    _browserName(device) ??
    switch (device.kind) {
      'phone' => l10n.devicesKindPhone,
      'desktop' => l10n.devicesKindDesktop,
      'browser' => l10n.devicesKindBrowser,
      _ => l10n.devicesKindOther,
    };

String? _browserName(DeviceInfo device) {
  final browser = device.browser;
  if (browser == null) return null;
  final version = browser.version;
  return version == null ? browser.name : '${browser.name} $version';
}

/// The device's glyph, with a small green dot at its corner while it is
/// connected (or is this one).
class _DeviceGlyph extends StatelessWidget {
  const _DeviceGlyph({required this.icon, required this.present});

  final IconData icon;
  final bool present;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    return SizedBox.square(
      dimension: 24,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(icon, size: 20, color: present ? Theme.of(context).colorScheme.onSurfaceVariant : dsh.textTertiary),
          Positioned(
            right: -1,
            bottom: 0,
            child: AnimatedScale(
              scale: present ? 1 : 0,
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.glide,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).colorScheme.surfaceContainerLow, width: 2),
                ),
                child: const AnimatedStatusDot(tone: StatusTone.ok, size: 7),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row-shaped placeholder while the first read is in flight.
class _GhostRow extends StatelessWidget {
  const _GhostRow();

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06);
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(height / 2)),
    );
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            bar(20, 20),
            const SizedBox(width: 16),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [bar(120, 12), bar(180, 10)],
            ),
          ],
        ),
      ),
    );
  }
}
