// First-launch & post-upgrade anti-piracy notice: lists the only official
// download channels (GitHub repository and go.chimneys.ai) alongside the
// author's own profiles, and warns against third-party downloads or repacks.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/star_prompt.dart' show starLinkOpenerProvider;
import '../common/fade_in.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'onboarding_scaffold.dart';

/// Full-screen official-channels and anti-tampering notice shown once on fresh
/// installs (right after the welcome screen) and once to existing users on
/// their first launch after upgrading.
class OfficialChannelsPage extends ConsumerWidget {
  const OfficialChannelsPage({super.key, required this.onContinue});

  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    return OnboardingScaffold(
      showRuntime: false,
      children: [
        const Spacer(),
        FadeSlideIn(
          index: 0,
          child: OnboardingHeader(
            icon: AppIcons.securityWarning,
            iconBackground: colors.warningContainer,
            iconColor: colors.onWarningContainer,
            title: l10n.shellOfficialChannelsTitle,
            message: l10n.shellOfficialChannelsMessage,
          ),
        ),
        const SizedBox(height: 20),
        FadeSlideIn(
          index: 1,
          child: SettingsSection(
            margin: EdgeInsets.zero,
            title: l10n.shellOfficialDownloadSection,
            children: [
              _channelTile(
                context,
                ref,
                key: 'official-channel-github',
                title: l10n.shellOfficialGithubRepo,
                subtitle: AppInfo.officialRepoHost,
                url: AppInfo.officialRepoUrl,
              ),
              _channelTile(
                context,
                ref,
                key: 'official-channel-website',
                title: l10n.shellOfficialWebsite,
                subtitle: AppInfo.officialWebsiteHost,
                url: AppInfo.officialWebsiteUrl,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        FadeSlideIn(
          index: 2,
          child: SettingsSection(
            margin: EdgeInsets.zero,
            title: l10n.shellOfficialAuthorSection(AppInfo.author),
            children: [
              _channelTile(
                context,
                ref,
                key: 'official-channel-bilibili',
                title: l10n.hubAboutBilibili,
                subtitle: AppInfo.authorBilibiliName,
                url: AppInfo.authorBilibiliUrl,
              ),
              _channelTile(
                context,
                ref,
                key: 'official-channel-x',
                title: l10n.hubAboutX,
                subtitle: AppInfo.authorXHandle,
                url: AppInfo.authorXUrl,
              ),
              _channelTile(
                context,
                ref,
                key: 'official-channel-author-github',
                title: l10n.hubAboutGithub,
                subtitle: '@${AppInfo.author}',
                url: AppInfo.authorGithubUrl,
              ),
            ],
          ),
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 20),
        FadeSlideIn(
          index: 3,
          child: FilledButton(
            key: const ValueKey('official-channels-continue'),
            onPressed: onContinue,
            child: Text(l10n.shellOfficialChannelsContinue),
          ),
        ),
      ],
    );
  }

  Widget _channelTile(
    BuildContext context,
    WidgetRef ref, {
    required String key,
    required String title,
    required String subtitle,
    required String url,
  }) => Semantics(
    link: true,
    child: SettingsTile(
      key: ValueKey(key),
      title: title,
      subtitle: subtitle,
      trailing: Icon(AppIcons.openExternal, size: 18, color: DshColors.of(context).textTertiary),
      onTap: () => unawaited(_openChannel(context, ref, Uri.parse(url))),
    ),
  );

  Future<void> _openChannel(BuildContext context, WidgetRef ref, Uri url) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (await ref.read(starLinkOpenerProvider)(url)) return;
    } catch (_) {
      // Fall back to copying the URL when no browser can open it.
    }
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: url.toString()));
    } catch (_) {
      copied = false;
    }
    if (messenger?.mounted ?? false) {
      messenger!.showSnackBar(
        SnackBar(content: Text(copied ? l10n.shellBrowserUrlCopied : l10n.stateBrowserOpenFailed)),
      );
    }
  }
}
