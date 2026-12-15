import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart';
import '../../state/hosts_state.dart';
import '../../state/live_activity_state.dart';
import '../../state/notify_state.dart';
import '../common/list_page_row.dart';
import '../phone/phone_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'settings_widgets.dart';

/// Re-reads what the system allows whenever the app comes back (the person may
/// have just changed it in system settings).
mixin _RefreshOnResume<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(notifySystemStatusProvider);
        ref.invalidate(liveSystemStatusProvider);
        // 实时活动 may have just been allowed there: force-offer the running activity
        // again (bypassing native caches/dedup after returning from settings).
        unawaited(ref.read(notifyChannelProvider).refreshLive(ref.read(livePushProvider)));
      },
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }
}

/// 设置 → 对话 → 通知: the current state at a glance; opens [NotificationSettingsPage].
class NotificationSettingsTile extends ConsumerStatefulWidget {
  const NotificationSettingsTile({super.key, this.tint = 3});

  /// The hub group's hue.
  final int tint;

  @override
  ConsumerState<NotificationSettingsTile> createState() => _NotificationSettingsTileState();
}

class _NotificationSettingsTileState extends ConsumerState<NotificationSettingsTile>
    with _RefreshOnResume<NotificationSettingsTile> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final prefs = ref.watch(notifyPrefsProvider);
    final system = ref.watch(notifySystemStatusProvider).value ?? const NotifySystemStatus();
    final Widget value;
    if (!prefs.enabled) {
      value = Text(l10n.pluginsTurnedOff, style: TextStyle(color: colors.textTertiary));
    } else if (!system.allOpen) {
      value = Text(
        system.enabled ? l10n.pluginsNotificationsPartlyBlocked : l10n.pluginsNotificationsBlocked,
        style: TextStyle(color: colors.warning),
      );
    } else {
      value = Text(l10n.pluginsTurnedOn);
    }
    return SettingsTile(
      icon: AppIcons.notificationsOn,
      tint: widget.tint,
      spot: SettingsIndex.entry(SettingsPageId.notifications),
      value: value,
      onTap: () =>
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NotificationSettingsPage())),
    );
  }
}

/// Master switch, one switch per kind of event, and the way back to the
/// system settings when notifications are blocked there.
class NotificationSettingsPage extends ConsumerStatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  ConsumerState<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends ConsumerState<NotificationSettingsPage>
    with _RefreshOnResume<NotificationSettingsPage> {
  bool get _ohos => ref.read(operatingSystemProvider) == 'ohos';
  bool get _ios => wordsForIos || ref.read(operatingSystemProvider) == 'ios';

  void _settingsFailed() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        _ios
            ? appL10n.iosNotificationSettingsFailed
            : _ohos
            ? appL10n.harmonyNotificationSettingsFailed
            : appL10n.pluginsNotificationSettingsFailed,
      ),
    ),
  );

  Future<void> _openSystem({String? channel}) async {
    final opened = await ref.read(notifyChannelProvider).openSettings(channel: channel);
    if (!mounted) return;
    _readAgainOnHarmony();
    if (!opened) _settingsFailed();
  }

  /// On iOS, `.notDetermined` answers a direct permission prompt before falling
  /// back to system Settings (where previously denied permissions live).
  Future<void> _enableNotifications() async {
    if (_ios) {
      final granted = await ref.read(notifyChannelProvider).requestPermission();
      if (!mounted) return;
      ref.invalidate(notifySystemStatusProvider);
      if (granted) return;
    }
    await _openSystem();
  }

  Future<void> _toggleEnabled(bool value, NotifySystemStatus system) async {
    await ref.read(notifyPrefsProvider.notifier).setEnabled(value);
    if (value && _ios && !system.enabled) {
      await ref.read(notifyChannelProvider).requestPermission();
      if (mounted) ref.invalidate(notifySystemStatusProvider);
    }
  }

  Future<void> _sendTestNotification() async {
    final channel = ref.read(notifyChannelProvider);
    if (_ios && !(await channel.status()).enabled) {
      await channel.requestPermission();
      if (mounted) ref.invalidate(notifySystemStatusProvider);
    }
    if (!mounted) return;
    final sent = await channel.tryShow(
      NotifyPost(
        group: notifyGroup(HostRef.local, 'test'),
        key: 'test',
        attention: false,
        title: appL10n.pluginsTestNotificationTitle,
        text: appL10n.pluginsTestNotificationBody,
        fullText: appL10n.pluginsTestNotificationBody,
        publicText: appL10n.pluginsTestNotificationPublic,
        sessionId: 'test',
        host: HostRef.local,
        kind: 'test',
        reAlert: true,
      ),
      stillCurrent: () => mounted,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(sent ? appL10n.pluginsTestNotificationSent : appL10n.pluginsTestNotificationBlocked)),
    );
  }

  /// On HarmonyOS a half-sheet over the app, closed by now: there may be no resume to read again on.
  void _readAgainOnHarmony() {
    if (!_ohos) return;
    ref.invalidate(notifySystemStatusProvider);
    ref.invalidate(liveSystemStatusProvider);
  }

  Widget? _systemNote(NotifySystemStatus system) {
    if (system.allOpen) return null;
    final String title;
    final String text;
    String? channel;
    VoidCallback? onOpen;
    if (!system.enabled) {
      title = appL10n.pluginsSystemNotificationsOff;
      text = appL10n.pluginsBackgroundNoAlerts;
      onOpen = () => unawaited(_enableNotifications());
    } else if (_ohos) {
      // One system slot carries both kinds of alert: there is one switch to name.
      title = appL10n.harmonyAlertsOffTitle;
      text = appL10n.harmonyAlertsOffText;
    } else if (!system.attention) {
      title = appL10n.pluginsApprovalNotificationsOff;
      text = appL10n.pluginsBackgroundNoApprovalAlerts;
      channel = 'attention';
    } else if (!system.failed) {
      title = appL10n.pluginsFailedNotificationsOff;
      text = appL10n.pluginsBackgroundNoFailedAlerts;
      channel = 'failed';
    } else {
      title = appL10n.pluginsDoneNotificationsOff;
      text = appL10n.pluginsBackgroundNoDoneAlerts;
      channel = 'done';
    }
    return PhoneNote(
      tone: NoteTone.warn,
      icon: AppIcons.notificationsOff,
      title: title,
      text: text,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      action: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: DshColors.of(context).onWarningContainer,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 0),
        ),
        iconAlignment: IconAlignment.end,
        icon: const Icon(AppIcons.forward, size: 16),
        onPressed: onOpen ?? () => unawaited(_openSystem(channel: channel)),
        label: Text(appL10n.pluginsTurnOn),
      ),
    );
  }

  /// The live activity is on here but the system holds it back: the way to its switch.
  Widget _liveNote(LiveSystemStatus live) {
    final String title;
    final String text;
    final VoidCallback onOpen;
    if (_ohos) {
      title = appL10n.harmonyLiveBlockedTitle;
      text = appL10n.harmonyLiveBlockedText;
      onOpen = () => unawaited(_openLive());
    } else if (_ios) {
      title = appL10n.liveBlockedTitle;
      text = appL10n.liveIosBlockedText;
      onOpen = () => unawaited(_openLive());
    } else if (live.channelBlocked) {
      title = appL10n.liveChannelBlockedTitle;
      text = appL10n.liveChannelBlockedText;
      onOpen = () => unawaited(_openLive());
    } else if (live.focusNeedsEnable) {
      title = appL10n.liveFocusBlockedTitle;
      text = appL10n.liveFocusBlockedText;
      onOpen = () => unawaited(_openLive());
    } else {
      title = appL10n.liveBlockedTitle;
      text = switch (live.vendor) {
        'xiaomi' => appL10n.liveBlockedTextXiaomi,
        'oppo' => appL10n.liveBlockedTextOppo,
        'honor' => appL10n.liveBlockedTextHonor,
        'samsung' => appL10n.liveBlockedTextSamsung,
        _ => appL10n.liveBlockedText,
      };
      onOpen = () => unawaited(_openLive());
    }
    return PhoneNote(
      tone: NoteTone.warn,
      icon: AppIcons.notificationsOff,
      title: title,
      text: text,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      action: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: DshColors.of(context).onWarningContainer,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 0),
        ),
        iconAlignment: IconAlignment.end,
        icon: const Icon(AppIcons.forward, size: 16),
        onPressed: onOpen,
        label: Text(appL10n.pluginsTurnOn),
      ),
    );
  }

  String? _liveDiagnostic(L10n l10n, LiveSystemStatus? live, bool ohos) {
    if (ohos || live == null || !live.native || live.readFailed) return null;
    final hasDetails =
        live.backend != 'none' || live.supported || live.channelBlocked || live.focusNeedsEnable || live.sdk != null;
    if (!hasDetails) return null;
    final backend = switch (live.backend) {
      'android16+xiaomi_focus' => l10n.liveDiagBackendBoth,
      'android16' => l10n.liveDiagBackendAndroid16,
      'xiaomi_focus' => l10n.liveDiagBackendFocus,
      'activitykit' => l10n.liveDiagBackendIos,
      _ => live.focusNeedsEnable
          ? l10n.liveDiagBackendFocus
          : live.canPromote
          ? l10n.liveDiagBackendAndroid16
          : l10n.liveDiagBackendNone,
    };
    final state = live.channelBlocked
        ? l10n.liveDiagChannelMuted
        : live.focusNeedsEnable
        ? l10n.liveDiagFocusOff
        : live.allowed
        ? l10n.liveDiagAllowed
        : live.supported
        ? l10n.liveDiagPermissionOff
        : null;
    return [backend, ?state, if (live.sdk != null) 'API ${live.sdk}'].join(' · ');
  }

  Future<void> _openLive() async {
    final opened = await ref.read(notifyChannelProvider).openLiveSettings();
    if (!mounted) return;
    _readAgainOnHarmony();
    if (!opened) _settingsFailed();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final prefs = ref.watch(notifyPrefsProvider);
    final notifier = ref.read(notifyPrefsProvider.notifier);
    final system = ref.watch(notifySystemStatusProvider).value ?? const NotifySystemStatus();
    // Unknown until the phone answers: no 「不支持」 flashing up meanwhile.
    final live = ref.watch(liveSystemStatusProvider).value;
    final ohos = ref.watch(operatingSystemProvider) == 'ohos';
    final ios = wordsForIos || ref.watch(operatingSystemProvider) == 'ios';
    // HarmonyOS has no live card in this build, only a plain progress notification.
    // A read that failed says nothing about whether it has one: the switch stays as it is.
    final liveSupported = ohos
        ? (live == null || live.readFailed || live.ordinaryFallback)
        : (live == null || live.supported || live.focusNeedsEnable);
    final on = prefs.enabled;
    final note = on ? _systemNote(system) : null;
    final liveBlocked =
        on &&
        prefs.live &&
        live != null &&
        (ohos
            ? live.ordinaryFallback && !live.ordinaryAllowed
            : liveSupported && (!live.allowed || live.channelBlocked || live.focusNeedsEnable));
    final liveDiag = _liveDiagnostic(l10n, live, ohos);

    return AppPage.list(
      title: l10n.pluginsNotifications,
      subtitle: Text(l10n.pluginsNotificationsDescription),
      children: [
        ?note,
        SettingsSection(
          children: [
            SettingsSwitchTile(
              spot: Spots.notifyEnabled,
              subtitle: l10n.pluginsNotificationsAndBanners,
              value: on,
              onChanged: (v) => unawaited(_toggleEnabled(v, system)),
            ),
          ],
        ),
        SettingsSection(
          title: l10n.pluginsAlerts,
          footer: Text(
            ohos
                ? (ref.watch(localRuntimeProvider.select((s) => s.status.longTaskEligible))
                      ? l10n.harmonyAlertsRequirementLong
                      : l10n.harmonyAlertsRequirement)
                : ios
                ? l10n.iosRemoteAlertsRequirement
                : l10n.pluginsRemoteAlertsRequirement,
          ),
          children: [
            SettingsSwitchTile(
              spot: Spots.notifyDone,
              subtitle: l10n.pluginsReplyPreview,
              value: prefs.done,
              onChanged: on ? (v) => unawaited(notifier.setDone(v)) : null,
            ),
            SettingsSwitchTile(
              spot: Spots.notifyFailed,
              subtitle: l10n.pluginsErrorOrStoppedDescription,
              value: prefs.failed,
              onChanged: on ? (v) => unawaited(notifier.setFailed(v)) : null,
            ),
            SettingsSwitchTile(
              spot: Spots.notifyApproval,
              subtitle: l10n.pluginsApprovalDescription,
              value: prefs.approval,
              onChanged: on ? (v) => unawaited(notifier.setApproval(v)) : null,
            ),
            SettingsSwitchTile(
              spot: Spots.notifyQuestion,
              subtitle: l10n.pluginsQuestionsDescription,
              value: prefs.question,
              onChanged: on ? (v) => unawaited(notifier.setQuestion(v)) : null,
            ),
          ],
        ),
        if (liveBlocked) _liveNote(live),
        SettingsSection(
          title: ohos ? l10n.harmonyLiveTitle : l10n.liveSettingsTitle,
          footer: liveDiag == null
              ? Text(
                  ohos
                      ? l10n.harmonyLiveFooter
                      : ios
                      ? l10n.liveIosFooter
                      : l10n.liveSettingsFooter,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ios ? l10n.liveIosFooter : l10n.liveSettingsFooter),
                    const SizedBox(height: 4),
                    Text(liveDiag),
                  ],
                ),
          children: [
            SettingsSwitchTile(
              spot: Spots.notifyLive,
              title: ohos ? l10n.harmonyLiveSwitch : null,
              subtitle: ohos
                  ? (liveSupported ? l10n.harmonyLiveSubtitle : l10n.harmonyLiveUnavailable)
                  : ios
                  ? (liveSupported ? l10n.liveIosSubtitle : l10n.liveIosUnsupported)
                  : liveSupported
                  ? l10n.liveSettingsSubtitle
                  : l10n.liveUnsupported,
              value: prefs.live && liveSupported,
              onChanged: on && liveSupported ? (v) => unawaited(notifier.setLive(v)) : null,
            ),
          ],
        ),
        SettingsSection(
          title: l10n.pluginsSystemSettings,
          // Android posts a public version for the lock screen; here the real text goes to the system.
          footer: Text(ohos ? l10n.harmonyLockScreenPrivacy : l10n.pluginsLockScreenPrivacy),
          children: [
            SettingsTile(
              spot: Spots.notifySystem,
              subtitle: ohos
                  ? l10n.harmonyEnableBanner
                  : ios
                  ? l10n.iosEnableBanners
                  : l10n.pluginsEnableFloatingNotifications,
              onTap: () => unawaited(_openSystem()),
            ),
            ListPageRow(
              title: l10n.pluginsSendTestNotification,
              subtitle: l10n.pluginsSendTestNotificationSubtitle,
              chevron: false,
              trailing: TextButton(
                onPressed: on ? () => unawaited(_sendTestNotification()) : null,
                child: Text(l10n.pluginsSendTestAction),
              ),
              onTap: on ? () => unawaited(_sendTestNotification()) : null,
            ),
          ],
        ),
      ],
    );
  }
}
