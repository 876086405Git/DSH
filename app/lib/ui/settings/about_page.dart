// About DSH Go: app information, the original author and personal profiles,
// then the brand mark, slogan and unofficial-app disclaimer.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/easter_egg_state.dart';
import '../../state/star_prompt.dart' show starLinkOpenerProvider;
import '../../state/update_state.dart';
import '../shell/brand_mark.dart';
import '../shell/page_frame.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../update/update_tiles.dart';
import 'easter_egg_sheet.dart';
import 'settings_widgets.dart';
import 'stargazer_plaque.dart';

/// The installed version as the app shows it: `0.9.6 (10271234)`.
String installedVersionLabel(WidgetRef ref) {
  // What Android reports as installed (the compiled-in constant until it does).
  final installed = ref.watch(appUpdateProvider.select((s) => s.current));
  return installed.build == null ? installed.name : '${installed.name} (${installed.build})';
}

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final version = installedVersionLabel(ref);
    return AppPage.list(
      title: l10n.hubAbout,
      children: [
        const StargazerPlaqueCard(),
        SettingsSection(
          children: [
            SettingsTile(
              spot: Spots.version,
              value: Text(version, style: AppType.tabular(theme.textTheme.bodyMedium!)),
            ),
            // 共存版不显示更新入口：Release 里的 APK 包名和它不同，
            // 点了会装成另一个 App，见 update_config.dart 的 coexistBuild。
            if (!coexistBuild) const AppUpdateTiles(),
            SettingsTile(
              key: const ValueKey('settings-star'),
              spot: Spots.star,
              onTap: () => unawaited(
                openStarProject(ProviderScope.containerOf(context, listen: false), ScaffoldMessenger.maybeOf(context)),
              ),
            ),
            SettingsTile(
              spot: Spots.licenses,
              onTap: () => showLicensePage(
                context: context,
                applicationName: AppInfo.name,
                applicationVersion: version,
                applicationIcon: const Padding(padding: EdgeInsets.all(12), child: BrandMark(size: 56, tile: true)),
                applicationLegalese: AppInfo.disclaimer,
              ),
            ),
          ],
        ),
        SettingsSection(
          title: l10n.hubAboutAuthor,
          children: [
            const _AuthorKnockTile(),
            _authorLink(
              context,
              ref,
              'about-author-website',
              l10n.hubAboutWebsite,
              AppInfo.authorWebsiteHost,
              AppInfo.authorWebsiteUrl,
              onVisited: () => ref.read(easterEggProvider.notifier).markHorizonVisited(),
            ),
            _authorLink(
              context,
              ref,
              'about-author-bilibili',
              l10n.hubAboutBilibili,
              AppInfo.authorBilibiliName,
              AppInfo.authorBilibiliUrl,
            ),
            _authorLink(context, ref, 'about-author-x', l10n.hubAboutX, AppInfo.authorXHandle, AppInfo.authorXUrl),
            _authorLink(
              context,
              ref,
              'about-author-github',
              l10n.hubAboutGithub,
              '@${AppInfo.author}',
              AppInfo.authorGithubUrl,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Column(
            children: [
              BrandMark(size: 18, color: colors.textDisabled),
              const SizedBox(height: 10),
              Text(
                AppInfo.slogan,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
              ),
              const SizedBox(height: 8),
              Text(
                AppInfo.disclaimer,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _authorLink(
    BuildContext context,
    WidgetRef ref,
    String key,
    String title,
    String handle,
    String url, {
    VoidCallback? onVisited,
  }) => Semantics(
    link: true,
    child: SettingsTile(
      key: ValueKey(key),
      title: title,
      subtitle: handle,
      trailing: Icon(AppIcons.openExternal, size: 18, color: DshColors.of(context).textTertiary),
      onTap: () {
        onVisited?.call();
        unawaited(_openAuthorLink(context, ref, Uri.parse(url)));
      },
    ),
  );

  Future<void> _openAuthorLink(BuildContext context, WidgetRef ref, Uri url) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (await ref.read(starLinkOpenerProvider)(url)) return;
    } catch (_) {
      // As with the project's link, fall back to copying when no browser opens.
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

/// The author's name row: completely quiet until tapped 4+ times in a row,
/// escalating in haptic crispness up to the 10th knock. Once unlocked, wears
/// a subtle keepsake pill that opens the Deep-Sea Keepsake Cabinet directly.
class _AuthorKnockTile extends ConsumerStatefulWidget {
  const _AuthorKnockTile();

  @override
  ConsumerState<_AuthorKnockTile> createState() => _AuthorKnockTileState();
}

class _AuthorKnockTileState extends ConsumerState<_AuthorKnockTile> {
  int _knocks = 0;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _onTap() async {
    final egg = ref.read(easterEggProvider);
    // Already unlocked: a single tap opens the keepsake cabinet right away.
    if (egg.isUnlocked && _knocks == 0) {
      Feel.tap();
      await showEasterEggCabinetSheet(context, ref);
      return;
    }

    _resetTimer?.cancel();
    final next = _knocks + 1;
    if (next >= easterEggRequiredKnocks) {
      setState(() => _knocks = 0);
      Feel.moment(Haptic.launch, Cue.done);
      final notifier = ref.read(easterEggProvider.notifier);
      await notifier.ready;
      final signals = await notifier.readAmbientSignals();
      notifier.unlockFromKnocks(
        hasCompanion: signals.hasCompanion,
        hasRemoteHost: signals.hasRemoteHost,
      );
      if (mounted) {
        await showEasterEggTicketDialog(context, ref);
      }
      return;
    }

    if (next <= 3) {
      Feel.tick();
    } else if (next <= 6) {
      Feel.tap();
    } else {
      Feel.press();
    }
    setState(() => _knocks = next);
    _resetTimer = Timer(easterEggKnockWindow, () {
      if (mounted) setState(() => _knocks = 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final egg = ref.watch(easterEggProvider);
    final total = EasterEggBadgeId.values.length;

    Widget? statusValue;
    if (_knocks >= 4) {
      final remaining = easterEggRequiredKnocks - _knocks;
      statusValue = Text(
        l10n.easterEggKnockHint(remaining),
        key: ValueKey('author-knock-$_knocks'),
        style: AppType.tabular(
          (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
            color: _knocks >= 7 ? theme.colorScheme.primary : colors.textTertiary,
            fontWeight: _knocks >= 7 ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      );
    } else if (egg.isUnlocked) {
      statusValue = Text(
        l10n.easterEggKeepsakePill(egg.unlockedCount, total),
        key: const ValueKey('author-keepsake-pill'),
        style: AppType.tabular(
          (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14)).copyWith(
            color: colors.textTertiary,
          ),
        ),
      );
    }

    return SettingsTile(
      key: const ValueKey('about-author-name'),
      title: AppInfo.author,
      chevron: egg.isUnlocked && _knocks == 0,
      value: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        child: statusValue ?? const SizedBox.shrink(),
      ),
      onTap: () => unawaited(_onTap()),
    );
  }
}
