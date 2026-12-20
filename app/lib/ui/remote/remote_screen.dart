import 'dart:async';

import 'package:dsh_remote/dsh_remote.dart' show normalizeGatewayRelayUrl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/relay/relay_backend.dart';
import '../../runtime/local_footprint.dart';
import '../../runtime/runtime_state.dart';
import '../../state/account_api.dart' show AccountProfile;
import '../../state/app_info.dart';
import '../../state/connection_state.dart';
import '../../state/device_hub_state.dart';
import '../../state/computers_state.dart';
import '../../state/hosts_state.dart';
import '../../state/unified_hosts.dart';
import '../account/account_widgets.dart' show AccountAvatar;
import '../common/app_dialog.dart';
import '../common/ask_ai.dart';
import '../common/overview_card.dart';
import '../common/status_chip.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../web/web_view_page.dart';
import 'devices_page.dart';
import 'host_key_dialog.dart';
import 'host_status.dart';
import 'link_progress.dart';
import 'network_details_sheet.dart';
import 'pairing_page.dart';
import 'relay_credit.dart';
import 'relay_login_sheet.dart';
import 'ssh_host_form.dart';
import 'session_backup_page.dart';

/// 远程主机 (a list page): the computers and servers this phone can drive.
///
/// From the top: the DSH Remote account (李国宝's ds-harness-remote,
/// end-to-end encrypted relay, no network setup) — who is signed in, or the
/// way to sign in; the host in use; the account's hosts; SSH hosts
/// (self-contained: dsh-app starts `dsh web` over SSH and tunnels to it);
/// then the connection settings and the rest. Picking a host makes it the
/// active one; the chat and the session list follow. A host's DSH Web opens
/// from 网页版, as on every host (dsh_web_launcher.dart).
class RemoteScreen extends ConsumerStatefulWidget {
  const RemoteScreen({super.key});

  @override
  ConsumerState<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends ConsumerState<RemoteScreen> {
  @override
  void initState() {
    super.initState();
    // The account's hosts as they are now: who came online since the list
    // was read (it is read once at start). Signed out: nothing to do. After
    // the first frame: providers can't change while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(hostsProvider.notifier).ready);
      unawaited(ref.read(relayAccountProvider.notifier).refresh());
    });
  }

  void _openConsole() {
    final l10n = context.l10n;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WebViewPage(
          url: Uri.parse(AppInfo.remoteConsole),
          title: l10n.remoteConsole,
          subtitle: 'dsh.r2049.cn',
          allowOpenExternal: true,
          // Android suspends the page in the background and its connection drops.
          reloadAfterBackground: const Duration(seconds: 60),
        ),
      ),
    );
  }

  Future<void> _use(HostRef host) async {
    final navigator = Navigator.of(context);
    if (ref.read(activeHostProvider) == host) {
      // Tapping the active host after a failure: confirm trust if that was
      // the problem, then connect again.
      final failed = ref.read(hostLinkStatusProvider(host)).value?.phase == HostLinkPhase.failed;
      if (!failed) {
        navigator.maybePop();
        return;
      }
      if (await activateHost(context, ref, host)) {
        ref.read(remoteConnectionProvider(host).notifier).retry();
      }
      return;
    }
    final ok = await activateHost(context, ref, host);
    if (ok && navigator.mounted) navigator.maybePop();
  }

  /// An offline host may have come online since the list was read: look
  /// again, then connect, or say it is still offline — or that the look
  /// failed (the list then still holds the old entry).
  Future<void> _useOffline(RelayHost host) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await ref.read(relayAccountProvider.notifier).refresh();
    if (!mounted) return;
    final account = ref.read(relayAccountProvider).value;
    // Signed out meanwhile, or the host left the account: the page shows it.
    final now = account?.hostById(host.id);
    if (account == null || !account.signedIn || now == null) return;
    if (!account.hostsFailed && now.online) {
      await _use(HostRef.relay(now.id, name: now.name));
      return;
    }
    final l10n = context.l10n;
    final canRemove = !account.hostsFailed && ref.read(relayBackendProvider) is RelayHostRemovalBackend;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          content: Text(account.hostsFailed ? l10n.remoteErrRefreshHosts : l10n.remoteHostOfflineHint(host.name)),
          action: canRemove
              ? SnackBarAction(label: l10n.remoteRemoveHost, onPressed: () => unawaited(_removeRelayHost(now)))
              : null,
        ),
      );
  }

  Future<void> _removeRelayHost(RelayHost host) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.remoteRemoveHostTitle(host.name)),
        content: Text(l10n.remoteRemoveHostBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: Theme.of(dialog).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.desktopRemove),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await ref.read(relayAccountProvider.notifier).removeHost(host);
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.remoteHostRemoved(host.name))));
    } on HostLinkError catch (error) {
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            persist: false,
            content: Text(error.message),
            action: error.kind == HostLinkErrorKind.unavailable
                ? SnackBarAction(label: l10n.remoteOpenConsoleShort, onPressed: _openConsole)
                : null,
          ),
        );
    } on Object {
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.commonFailedTryAgain)));
    }
  }

  /// A host added while this phone has nothing to run on (no runtime, first
  /// run) is the one to use: take it at once instead of a second tap.
  Future<void> _addSsh() async {
    final saved = await Navigator.of(context)
        .push<SshHostConfig>(MaterialPageRoute(builder: (_) => const SshHostFormPage()));
    if (saved == null || !mounted) return;
    final nothingHere = ref.read(localRuntimeProvider).status.runtimeMissing;
    if (nothingHere && ref.read(activeHostProvider).isLocal) await _use(HostRef.ssh(saved.id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ssh = ref.watch(hostsProvider.select((s) => s.ssh));
    final readFailed = ref.watch(hostsProvider.select((s) => s.readError != null));
    final active = ref.watch(activeHostProvider);
    final (signedIn, refreshing) = ref.watch(
      relayAccountProvider.select((a) => (a.value?.signedIn ?? false, a.value?.refreshing ?? false)),
    );
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return AppPage.list(
      title: l10n.commonRemoteHost,
      subtitle: Text(l10n.remoteHostsIntro),
      actions: [
        if (signedIn)
          GlassIconButton(
            icon: AppIcons.refresh,
            tooltip: l10n.remoteRefreshHosts,
            onPressed: refreshing ? null : () => unawaited(ref.read(relayAccountProvider.notifier).refresh()),
          ),
        const AskAiButton(AskAiTopic.remote),
      ],
      children: [
        const _AccountCard(),
        _ActiveCard(active: active),
        SettingsSection(
          children: [
            SettingsTile(
              key: const ValueKey('remote-unified-scan'),
              icon: AppIcons.qrCode,
              tinted: false,
              spot: Spots.pairComputer,
              subtitle: l10n.computerScanConnectSubtitle,
              onTap: () => Navigator.of(context).push(RemotePairingPage.route()),
            ),
          ],
        ),
        if (signedIn)
          _RelayHostsSection(
            onUse: (h) => unawaited(_use(h)),
            onOffline: _useOffline,
            onRemove: (h) => unawaited(_removeRelayHost(h)),
          ),
        _ComputersSection(onUse: (h) => unawaited(_use(h))),
        SettingsSection(
          title: l10n.remoteSshHosts,
          footer: Text(l10n.remoteSshRequirements),
          children: [
            if (readFailed)
              SettingsTile(
                key: const ValueKey('retry-ssh-host-list'),
                icon: AppIcons.refresh,
                title: l10n.commonRetry,
                subtitle: l10n.commonFailedTryAgain,
                onTap: () => unawaited(ref.read(hostsProvider.notifier).ready),
              ),
            for (final h in ssh)
              _SshRow(
                config: h,
                active: active == HostRef.ssh(h.id),
                onTap: () => unawaited(_use(HostRef.ssh(h.id))),
                onEdit: () => push(SshHostFormPage(existing: h)),
              ),
            SettingsTile(
              icon: AppIcons.add,
              tinted: false,
              spot: Spots.addSshHost,
              subtitle: ssh.isEmpty ? l10n.remoteSshDirect : null,
              onTap: () => unawaited(_addSsh()),
            ),
          ],
        ),
        SettingsSection(
          title: l10n.remoteConnectionSettings,
          children: [
            // Only meaningful once there is a host to come back to.
            if (ssh.isNotEmpty || signedIn)
              SettingsSwitchTile(
                key: const ValueKey('remote-auto-connect'),
                spot: Spots.remoteAutoConnect,
                subtitle: l10n.remoteAutoConnectOnStartupHint,
                value: ref.watch(remoteAutoConnectProvider),
                onChanged: (value) => unawaited(ref.read(remoteAutoConnectProvider.notifier).set(value)),
              ),
            // Always here: settings search lands on it, signed in or not.
            SettingsSwitchTile(
              key: const ValueKey('remote-compact-history'),
              spot: Spots.remoteCompactHistory,
              subtitle: l10n.remoteCompactHistoryHint,
              value: ref.watch(remoteCompactHistoryProvider),
              onChanged: (value) => unawaited(ref.read(remoteCompactHistoryProvider.notifier).set(value)),
            ),
          ],
        ),
        SettingsSection(
          title: l10n.commonMore,
          children: [
            SettingsTile(
              icon: AppIcons.save,
              tinted: false,
              spot: Spots.remoteSessionBackup,
              onTap: () => push(const SessionBackupPage()),
            ),
            if (ref.watch(deviceHubProvider).value != null)
              SettingsTile(
                icon: AppIcons.remoteHosts,
                tinted: false,
                title: l10n.devicesTitle,
                subtitle: l10n.devicesEntryHint,
                onTap: () => push(const DevicesPage()),
              ),
            SettingsTile(
              icon: AppIcons.webConsole,
              tinted: false,
              title: l10n.remoteWebConsole,
              subtitle: l10n.remoteWebConsoleProvider,
              onTap: _openConsole,
            ),
          ],
        ),
      ],
    );
  }
}

/// The DSH Remote account, first on the page and on its own: who is signed
/// in (and the way out), or the sign-in card.
class _AccountCard extends ConsumerWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(relayAccountProvider);
    final account = async.value ?? const RelayAccountState();
    final user = account.user;
    if (user == null) {
      // Known before the stored sign-in has been read.
      final available = ref.watch(relayBackendProvider).available;
      final server = account.server;
      return SettingsSection(
        title: 'DSH Remote',
        // The credit's link takes taps in the margin below it, so it carries it.
        margin: available ? RelayCredit.sectionMargin : kSettingsGroupMargin,
        footer: available
            ? RelayCredit(server: server.isEmpty || server == 'dsh.r2049.cn' ? null : server)
            : Text(l10n.remoteUnavailable),
        children: [_LoginCard(account: account, available: available, loading: async.isLoading && !async.hasValue)],
      );
    }
    return OverviewCard(
      key: const ValueKey('remote-account'),
      leading: AccountAvatar(
        profile: AccountProfile(id: user.id, name: user.displayName),
        size: OverviewCard.avatarSize,
      ),
      title: Text(user.displayName),
      subtitle: Text(
        [
          'DSH Remote',
          if (user.provider case final p?) _providerName(p),
          // A self-hosted server is worth naming; the official one goes without.
          if (account.server.isNotEmpty && account.server != 'dsh.r2049.cn') account.server,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: _EdgeTextButton(
        label: l10n.remoteSignOut,
        onPressed: () => _confirmLogout(context, ref.read(relayAccountProvider.notifier)),
      ),
    );
  }

  static String _providerName(String p) => switch (p) {
    'github' => 'GitHub',
    'zhihu' => appL10n.brandZhihu,
    'google' => 'Google',
    'password' => appL10n.remoteEmail,
    _ => p,
  };

  Future<void> _confirmLogout(BuildContext context, RelayAccountController notifier) async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.remoteRelaySignOutTitle),
        content: Text(l10n.remoteRelaySignOutBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.remoteSignOut)),
        ],
      ),
    );
    if (ok == true) await notifier.logout();
  }
}

/// What the chat is talking to right now (only for a remote host), with live
/// state, the way back to 本机, and the failure with its one fix.
class _ActiveCard extends ConsumerWidget {
  const _ActiveCard({required this.active});

  final HostRef active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final defaultHost = ref.watch(defaultHostProvider);
    if (active.isLocal || active == defaultHost) return const SizedBox.shrink();
    final status = ref.watch(hostLinkStatusProvider(active)).value ?? HostLinkStatus.idle;
    final view = HostStatusView.ofLink(status);
    final name = ref.watch(hostNameProvider(active)) ?? l10n.commonRemoteHost;
    final ssh = active.kind == HostKind.ssh ? ref.watch(hostsProvider).sshById(active.id) : null;
    final computer = active.kind == HostKind.computer
        ? ref.watch(computersProvider.select((s) => s.byId(active.id)))
        : null;
    final matchedRelay = computer == null
        ? null
        : ref.watch(
            relayAccountProvider.select((a) {
              final value = a.value;
              if (value == null || !value.signedIn) return null;
              return matchingRelayHost(computer, value.hosts);
            }),
          );
    final error = status.error;
    // Errors a retry can't fix go to the host's settings (SSH) or the trust
    // check (relay or merged computer fallback) instead.
    final needsLogin = active.kind == HostKind.relay && error?.kind == HostLinkErrorKind.notLoggedIn;
    final needsSettings = ssh != null && error != null && !error.retryable;
    final needsRelayTrust =
        active.kind == HostKind.relay &&
        (error?.kind == HostLinkErrorKind.hostKeyMismatch || error?.kind == HostLinkErrorKind.hostKeyUnverified);
    final needsComputerRelayTrust =
        active.kind == HostKind.computer &&
        error?.kind == HostLinkErrorKind.hostKeyMismatch &&
        matchedRelay != null;
    final needsTrust = needsRelayTrust || needsComputerRelayTrust;
    void reconnect() => ref.read(remoteConnectionProvider(active).notifier).retry();
    final failed = status.phase == HostLinkPhase.failed && error != null;
    // No runtime on this phone: 本机 is nowhere to go back to.
    final canGoLocal =
        defaultHost.isThisComputer || ref.watch(localRuntimeProvider.select((s) => !s.status.runtimeMissing));
    return OverviewCard(
      leading: OverviewGlyph(hostKindIcon(active.kind), tint: hostKindTint(active.kind)),
      title: Text(l10n.remoteActiveHost(name)),
      subtitle: InkWell(
        onTap: active.kind == HostKind.relay && status.isConnected
            ? () => showRemoteNetworkDetails(context, active)
            : null,
        child: Row(
          children: [
            AnimatedStatusDot(tone: view.tone, size: 7),
            const SizedBox(width: 6),
            Flexible(
              child: Text(_statusLine(status, view, ssh?.address), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (active.kind == HostKind.relay && status.isConnected) ...[
              const SizedBox(width: 6),
              Tooltip(message: l10n.remoteNetworkDetails, child: const Icon(AppIcons.info, size: 16)),
            ],
          ],
        ),
      ),
      trailing: canGoLocal
          ? _EdgeTextButton(
              label: defaultHost.isThisComputer ? l10n.desktopThisComputer : l10n.remoteSwitchToPhone,
              onPressed: () => ref.read(activeHostProvider.notifier).select(defaultHost),
            )
          : null,
      footer: failed
          ? Padding(
              padding: const EdgeInsets.only(left: OverviewCard.inset, right: OverviewCard.inset - 12),
              child: LinkErrorBox(
                error: error,
                action: needsLogin
                    ? (
                        l10n.remoteSignInAgain,
                        () async {
                          if (ref.read(relayAccountProvider).value?.user?.provider == 'password') {
                            final backend = ref.read(relayBackendProvider);
                            final signedIn = await showSelfHostedLogin(
                              context,
                              initialServer: ref.read(relayServerProvider) ?? defaultRelayServer,
                            );
                            if (signedIn == true &&
                                context.mounted &&
                                ref.read(activeHostProvider) == active &&
                                identical(backend, ref.read(relayBackendProvider))) {
                              reconnect();
                            }
                            return;
                          }
                          await ref.read(relayAccountProvider.notifier).login();
                          if (context.mounted && (ref.read(relayAccountProvider).value?.signedIn ?? false)) reconnect();
                        },
                      )
                    : needsSettings
                    ? (
                        l10n.remoteHostSettings,
                        () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => SshHostFormPage(existing: ssh))),
                      )
                    : needsTrust
                    ? (
                        l10n.remoteHostKeyTrustAgain,
                        () async {
                          if (needsComputerRelayTrust) {
                            final relayAccount = ref.read(relayAccountProvider.notifier);
                            final backend = ref.read(relayBackendProvider);
                            await relayAccount.refresh();
                            if (!context.mounted) return;
                            final freshComputer = ref.read(computersProvider).byId(active.id) ?? computer;
                            final freshHosts = ref.read(relayAccountProvider).value?.hosts ?? const <RelayHost>[];
                            final target =
                                (freshComputer == null ? null : matchingRelayHost(freshComputer, freshHosts)) ??
                                matchedRelay;
                            final ok = await showAppDialog<bool>(
                              context: context,
                              barrierDismissible: false,
                              builder: (_) => RelayTrustDialog(host: target, keyChanged: true),
                            );
                            if (ok != true) return;
                            await backend.forgetHost(target);
                            await relayAccount.refresh();
                            if (context.mounted) reconnect();
                            return;
                          }
                          if (await activateHost(context, ref, active)) {
                            reconnect();
                          }
                        },
                      )
                    : (active.kind == HostKind.relay ? l10n.remoteReconnect : l10n.commonRetry, reconnect),
              ),
            )
          : null,
    );
  }

  static String _statusLine(HostLinkStatus status, HostStatusView view, String? address) {
    if (status.phase == HostLinkPhase.reconnecting) {
      final why = status.error?.message;
      return why == null ? appL10n.remoteReconnectingEllipsis : appL10n.remoteReconnectReason(why);
    }
    if (status.phase == HostLinkPhase.connected) {
      if (address != null) return appL10n.remoteConnectedSsh(address);
      final path = status.network?.path ?? status.path;
      return path == null ? appL10n.remoteConnectedEncrypted : appL10n.remoteConnectedVia(path.label);
    }
    return view.label;
  }
}

/// Dot + word on the right of a host row.
class _HostState extends StatelessWidget {
  const _HostState(this.view);

  final HostStatusView view;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedStatusDot(tone: view.tone, size: 7),
        const SizedBox(width: 6),
        Text(view.label),
      ],
    );
  }
}

/// A trailing text button whose label ends exactly at the row's 16dp edge.
class _EdgeTextButton extends StatelessWidget {
  const _EdgeTextButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  /// Horizontal padding inside the button.
  static const _pad = 8.0;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      // Row padding (12) + button padding (8) − nudge (4) = 16 to the label.
      offset: const Offset(SettingsMetrics.trailingPad + _pad - SettingsMetrics.inset, 0),
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: _pad),
          minimumSize: const Size(0, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }
}

/// A trailing 20dp icon button whose glyph ends at the row's 16dp edge.
class _EdgeIconButton extends StatelessWidget {
  const _EdgeIconButton({required this.icon, required this.tooltip, required this.onPressed});

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    // Compact box 40, glyph 20: 10 of air; row padding 12 → nudge 6.
    return Transform.translate(
      offset: const Offset(SettingsMetrics.trailingPad + 10 - SettingsMetrics.inset, 0),
      child: IconButton(
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        color: DshColors.of(context).textTertiary,
        icon: icon,
        onPressed: onPressed,
      ),
    );
  }
}

/// Computers paired by their DSH Go code (unified with matching same-key DSH Remote hosts).
class _ComputersSection extends ConsumerWidget {
  const _ComputersSection({required this.onUse});

  final ValueChanged<HostRef> onUse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final computers = ref.watch(computersProvider.select((s) => s.computers));
    if (computers.isEmpty) return const SizedBox.shrink();
    final relayHosts = ref.watch(
      relayAccountProvider.select((a) => a.value?.signedIn == true ? a.value!.hosts : const <RelayHost>[]),
    );
    final active = ref.watch(activeHostProvider);
    final hasLanOnly = computers.any(
      (c) => !computerHasCrossNetwork(c, matchingRelay: matchingRelayHost(c, relayHosts)),
    );
    return SettingsSection(
      title: l10n.computerSectionTitle,
      footer: Text(hasLanOnly ? l10n.computerSectionLanOnlyFooter : l10n.computerSectionFooter),
      children: [
        for (final computer in computers)
          Builder(
            builder: (context) {
              final host = HostRef.computer(computer.id);
              final matchedRelay = matchingRelayHost(computer, relayHosts);
              final view = active == host
                  ? watchHostStatus(ref, host)
                  : matchedRelay != null && matchedRelay.online
                  ? HostStatusView.ofRelayHost(matchedRelay)
                  : null;
              return SettingsTile(
                key: ValueKey('computer-${computer.id}'),
                icon: hostKindIcon(HostKind.computer),
                tinted: false,
                title: computer.name,
                subtitle: unifiedComputerSubtitle(computer, matchingRelay: matchedRelay, l10n: l10n),
                onTap: () => onUse(host),
                value: view == null ? null : _HostState(view),
                trailing: _EdgeIconButton(
                  icon: const Icon(AppIcons.configure, size: 20),
                  tooltip: l10n.commonEdit,
                  onPressed: () => unawaited(_editComputer(context, ref, computer)),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Renames a paired computer, edits its optional self-hosted relay, or removes it.
Future<void> _editComputer(BuildContext context, WidgetRef ref, PairedComputer computer) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final computers = ref.read(computersProvider.notifier);
  final hasToken = await computers.hasRelayToken(computer.id);
  if (!context.mounted) return;
  final result = await showAppDialog<_EditComputerResult>(
    context: context,
    builder: (_) => _EditComputerDialog(computer: computer, hasToken: hasToken),
  );
  if (result == null) return;
  if (result.remove) {
    if (!context.mounted) return;
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.computerRemoveTitle(computer.name)),
        content: Text(l10n.computerRemoveBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.computerRemove)),
        ],
      ),
    );
    if (sure == true) {
      try {
        await computers.remove(computer.id);
      } on Object {
        if (context.mounted) {
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(l10n.commonFailedTryAgain)));
        }
      }
    }
    return;
  }
  try {
    final nextName = result.name.trim();
    if (nextName.isNotEmpty && nextName != computer.name) {
      await computers.rename(computer.id, nextName);
    }
    await computers.updateRelay(
      computer.id,
      relay: result.relay,
      clearRelay: result.clearRelay,
      relayToken: result.relayToken,
      clearToken: result.clearToken,
    );
  } on Object {
    if (context.mounted) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.commonSaveFailedRetry)));
    }
  }
}

class _EditComputerResult {
  const _EditComputerResult.save({
    required this.name,
    this.relay,
    this.clearRelay = false,
    this.relayToken,
    this.clearToken = false,
  }) : remove = false;

  const _EditComputerResult.remove()
    : remove = true,
      name = '',
      relay = null,
      clearRelay = false,
      relayToken = null,
      clearToken = false;

  final bool remove;
  final String name;
  final String? relay;
  final bool clearRelay;
  final String? relayToken;
  final bool clearToken;
}

class _EditComputerDialog extends StatefulWidget {
  const _EditComputerDialog({required this.computer, required this.hasToken});

  final PairedComputer computer;
  final bool hasToken;

  @override
  State<_EditComputerDialog> createState() => _EditComputerDialogState();
}

class _EditComputerDialogState extends State<_EditComputerDialog> {
  late final _name = TextEditingController(text: widget.computer.name);
  late final _url = TextEditingController(text: widget.computer.relay ?? '');
  final _token = TextEditingController();
  bool _obscureToken = true;
  bool _clearToken = false;
  String? _urlError;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _save() {
    final rawUrl = _url.text.trim();
    String? normalized;
    if (rawUrl.isNotEmpty) {
      try {
        normalized = normalizeGatewayRelayUrl(rawUrl);
      } on ArgumentError {
        setState(() => _urlError = context.l10n.desktopRelayInvalidUrl);
        return;
      }
    }
    final rawToken = _token.text.trim();
    Navigator.pop(
      context,
      _EditComputerResult.save(
        name: _name.text,
        relay: normalized,
        clearRelay: normalized == null,
        relayToken: rawToken.isNotEmpty ? rawToken : null,
        clearToken: _clearToken && rawToken.isEmpty,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, colors = DshColors.of(context);
    return AlertDialog(
      title: Text(widget.computer.name),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('computer-edit-name'),
                controller: _name,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: l10n.computerRename),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('computer-edit-relay-url'),
                controller: _url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                style: AppType.mono(size: 13.5),
                onChanged: (_) {
                  if (_urlError != null) setState(() => _urlError = null);
                },
                decoration: InputDecoration(
                  labelText: l10n.computerRelayUrlLabel,
                  hintText: l10n.desktopRelayUrlHint,
                  helperText: l10n.computerRelayUrlHelp,
                  helperMaxLines: 2,
                  errorText: _urlError,
                  errorMaxLines: 2,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('computer-edit-relay-token'),
                controller: _token,
                obscureText: _obscureToken,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (value) {
                  if (value.isNotEmpty && _clearToken) setState(() => _clearToken = false);
                },
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: l10n.computerRelayTokenLabel,
                  hintText: _clearToken
                      ? l10n.desktopRelayTokenWillClear
                      : widget.hasToken
                      ? l10n.desktopRelayTokenKeepHint
                      : l10n.desktopRelayTokenHint,
                  suffixIcon: IconButton(
                    tooltip: _obscureToken ? l10n.remoteShow : l10n.commonHide,
                    icon: Icon(_obscureToken ? AppIcons.showSecret : AppIcons.hideSecret, size: 18),
                    onPressed: () => setState(() => _obscureToken = !_obscureToken),
                  ),
                ),
              ),
              if (widget.hasToken && !_clearToken) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    key: const ValueKey('computer-edit-relay-token-clear'),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.danger,
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => setState(() {
                      _clearToken = true;
                      _token.clear();
                    }),
                    child: Text(l10n.desktopRelayTokenClear),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: colors.danger),
          onPressed: () => Navigator.pop(context, const _EditComputerResult.remove()),
          child: Text(l10n.computerRemove),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(
          key: const ValueKey('computer-edit-save'),
          onPressed: _save,
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

class _SshRow extends ConsumerWidget {
  const _SshRow({required this.config, required this.active, required this.onTap, required this.onEdit});

  final SshHostConfig config;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = active ? watchHostStatus(ref, HostRef.ssh(config.id)) : null;
    final subtitle = [
      config.address,
      if (config.dshMode == SshDshMode.none) l10n.remoteAgentsOnly,
      if (config.joinHive) l10n.hiveTitle,
    ].join(' · ');
    return Semantics(
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: SettingsTile(
        icon: hostKindIcon(HostKind.ssh),
        tinted: false,
        title: config.name,
        subtitle: subtitle,
        onTap: onTap,
        value: view == null ? null : _HostState(view),
        trailing: _EdgeIconButton(
          icon: const Icon(AppIcons.configure, size: 20),
          tooltip: l10n.commonEdit,
          onPressed: onEdit,
        ),
      ),
    );
  }
}

// ── DSH Remote hosts ─────────────────────────────────────────────────────────

/// The signed-in account's hosts not already unified into [_ComputersSection]
/// (the account itself is [_AccountCard]).
class _RelayHostsSection extends ConsumerWidget {
  const _RelayHostsSection({required this.onUse, required this.onOffline, required this.onRemove});

  final ValueChanged<HostRef> onUse;
  final ValueChanged<RelayHost> onOffline;
  final ValueChanged<RelayHost> onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final account = ref.watch(relayAccountProvider).value ?? const RelayAccountState();
    final computers = ref.watch(computersProvider.select((s) => s.computers));
    final hosts = unmergedRelayHosts(account.hosts, computers);
    // All DSH Remote hosts are already merged under paired computers: avoid duplicating or showing empty copy.
    if (!account.hostsFailed && account.hosts.isNotEmpty && hosts.isEmpty) return const SizedBox.shrink();
    final active = ref.watch(activeHostProvider);
    final notifier = ref.read(relayAccountProvider.notifier);
    final canRemove = ref.watch(relayBackendProvider) is RelayHostRemovalBackend;
    return SettingsSection(
      title: 'DSH Remote',
      footer: account.hostsFailed && hosts.isNotEmpty
          ? Text(l10n.remoteErrRefreshHosts, style: TextStyle(color: DshColors.of(context).danger))
          : null,
      children: [
        if (hosts.isEmpty && account.hostsFailed)
          SettingsTile(
            icon: AppIcons.refresh,
            tinted: false,
            title: l10n.remoteErrHostsRetry,
            onTap: () => unawaited(notifier.refresh()),
          )
        else if (hosts.isEmpty)
          SettingsTile(
            icon: AppIcons.computer,
            tinted: false,
            title: l10n.remoteNoHosts,
            subtitle: l10n.remoteRelaySetupHelp,
          )
        else
          for (final h in hosts)
            _RelayRow(
              host: h,
              active: active == HostRef.relay(h.id),
              onTap: h.online || active == HostRef.relay(h.id)
                  ? () => onUse(HostRef.relay(h.id, name: h.name))
                  : () => onOffline(h),
              onRemove: canRemove && !h.online && active != HostRef.relay(h.id) ? () => onRemove(h) : null,
            ),
      ],
    );
  }
}

/// GitHub first (the usual way in), then the Server's own order.
List<RelayAuthProvider> _orderedProviders(List<RelayAuthProvider> providers) => [
  for (final p in providers)
    if (p.id == 'github') p,
  for (final p in providers)
    if (p.id != 'github') p,
];

class _LoginCard extends ConsumerWidget {
  const _LoginCard({required this.account, required this.available, required this.loading});

  final RelayAccountState account;
  final bool available;
  final bool loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final notifier = ref.read(relayAccountProvider.notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 12, SettingsMetrics.inset, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SettingsIcon(AppIcons.lock, tint: 1),
              const SizedBox(width: SettingsMetrics.iconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.remoteRelaySignInTitle, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 1),
                    Text(
                      l10n.remoteRelaySignInHelp,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (account.loggingIn)
            _Waiting(url: account.loginUrl, onCancel: notifier.cancelLogin)
          else if (account.providers.isEmpty)
            // No provider list (a Server too old to list them, or unreachable):
            // one generic browser sign-in.
            FilledButton.icon(
              onPressed: available && !loading ? () => unawaited(notifier.login()) : null,
              icon: const Icon(AppIcons.openExternal, size: 18),
              label: Text(available ? l10n.remoteBrowserSignIn : l10n.remoteComingSoon),
            )
          else
            ..._signInButtons(context, account, notifier, enabled: available && !loading),
          if (account.error case final e?) ...[
            const SizedBox(height: 10),
            Text(e, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
          ],
          if (available)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: colors.textTertiary,
                    minimumSize: const Size(0, 36),
                    textStyle: theme.textTheme.labelMedium,
                  ),
                  onPressed: account.loggingIn ? null : () => showSelfHostedLogin(context),
                  child: Text(l10n.remoteSelfHostedEmailSignIn),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One button per sign-in provider: the first (GitHub, see
/// [_orderedProviders]) is the page's filled action, the rest stay tonal.
List<Widget> _signInButtons(
  BuildContext context,
  RelayAccountState account,
  RelayAccountController notifier, {
  required bool enabled,
}) {
  final l10n = context.l10n;
  final providers = _orderedProviders(account.providers);
  VoidCallback? tap(RelayAuthProvider provider) =>
      enabled ? () => unawaited(notifier.login(providerId: provider.id)) : null;
  const icon = Icon(AppIcons.openExternal, size: 18);
  return [
    for (final (i, provider) in providers.indexed) ...[
      if (i > 0) const SizedBox(height: 8),
      if (i == 0)
        FilledButton.icon(
          onPressed: tap(provider),
          icon: icon,
          label: Text(l10n.remoteSignInWithProvider(provider.displayName)),
        )
      else
        FilledButton.tonalIcon(
          onPressed: tap(provider),
          icon: icon,
          label: Text(l10n.remoteSignInWithProvider(provider.displayName)),
        ),
    ],
  ];
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.url, required this.onCancel});

  final Uri? url;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.remoteBrowserSignInPending, style: theme.textTheme.bodyMedium)),
            TextButton(onPressed: onCancel, child: Text(l10n.commonCancel)),
          ],
        ),
        if (url case final u?)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: colors.textTertiary, padding: EdgeInsets.zero),
              onPressed: () => Clipboard.setData(ClipboardData(text: u.toString())),
              icon: const Icon(AppIcons.copy, size: 15),
              label: Text(l10n.remoteCopySignInLink),
            ),
          ),
      ],
    );
  }
}

class _RelayRow extends ConsumerWidget {
  const _RelayRow({required this.host, required this.active, required this.onTap, this.onRemove});

  final RelayHost host;
  final bool active;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final hostRef = HostRef.relay(host.id, name: host.name);
    final status = active ? ref.watch(hostLinkStatusProvider(hostRef)).value : null;
    final view = status == null ? HostStatusView.ofRelayHost(host) : HostStatusView.ofLink(status);
    return Semantics(
      key: ValueKey('remote-row-${host.id}'),
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: SettingsTile(
        icon: hostKindIcon(HostKind.relay),
        tinted: false,
        title: host.name,
        subtitle: host.subtitle,
        onTap: onTap,
        value: KeyedSubtree(
          key: ValueKey('remote-status-${host.id}'),
          child: status?.isConnected == true
              ? Tooltip(
                  message: context.l10n.remoteNetworkDetails,
                  child: TextButton.icon(
                    key: ValueKey('remote-network-${host.id}'),
                    onPressed: () => showRemoteNetworkDetails(context, hostRef),
                    icon: const Icon(AppIcons.info, size: 16),
                    label: Text((status!.network?.path ?? status.path)?.label ?? context.l10n.remoteNetworkDetails),
                  ),
                )
              : _HostState(view),
        ),
        trailing: SizedBox(
          width: 28,
          height: 36,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: active
                ? Icon(AppIcons.selected, size: 20, color: scheme.primary)
                : onRemove != null
                ? IconButton(
                    key: ValueKey('remote-remove-${host.id}'),
                    tooltip: context.l10n.remoteRemoveHost,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 28, height: 36),
                    visualDensity: VisualDensity.compact,
                    color: DshColors.of(context).textTertiary,
                    icon: const Icon(AppIcons.remove, size: 19),
                    onPressed: onRemove,
                  )
                : null,
          ),
        ),
        chevron: false,
      ),
    );
  }
}
