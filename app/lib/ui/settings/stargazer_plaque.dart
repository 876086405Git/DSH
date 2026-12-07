// Whale Island ("鲸屿") native GlassSurface entry cards, settings hub banner,
// brushed-metal serial badge, and deep-sea keepsake medallion.
//
// Resting UI uses pre-rendered 3D WebP theme covers (or a locally cached 3D
// snapshot once visited) with zero resident WebView or WebGL overhead. Tapping
// opens the on-demand 360° `WhaleIslandStageSheet`.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/easter_egg_state.dart';
import '../../state/stargazer_verify_state.dart';
import '../../state/workshop_account_state.dart';
import '../../whale_island/whale_island_client.dart'
    show WhaleIslandClaimError, formatWhaleIslandSerialDigits, whaleIslandTotalClaimedProvider;
import '../../whale_island/whale_island_dna.dart';
import '../../whale_island/whale_island_preview_cache.dart';
import '../whale_island/whale_island_stage_sheet.dart';
import '../common/overview_card.dart' show OverviewChevron;
import '../common/pressable.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workshop/workshop_sign_in.dart' show showGitHubSignInSheet;
import 'settings_widgets.dart' show settingsTitleStyle;
import 'voxel_badge.dart';

/// Bundled pre-rendered 3D WebP cover asset for [theme] (zero WebGL overhead).
String whaleIslandCoverAsset(WhaleIslandTheme theme) => 'assets/whale_island/covers/${theme.wireId}.webp';

String formatStargazerDate(int utcMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}

/// Opens the interactive 360° Whale Island stage sheet.
Future<void> showStargazerSheet(BuildContext context, {bool triggerUnlockCeremony = false}) =>
    showWhaleIslandStageSheet(context, triggerUnlockCeremony: triggerUnlockCeremony);

/// Quiet, understated version + star indicator on the Settings Hub's About row.
class StargazerHubPill extends StatelessWidget {
  const StargazerHubPill({super.key, required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final starColor = dark ? const Color(0xFFEAB308) : const Color(0xFFB45309);
    return Row(
      key: const ValueKey('settings-hub-stargazer-pill'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.favoriteActive, size: 13, color: starColor),
        const SizedBox(width: 5),
        Text(version, style: AppType.tabular(theme.textTheme.bodyMedium!)),
      ],
    );
  }
}

/// Compact 3D Voxel Tag thumbnail for the Keepsake Cabinet row.
class StargazerMedallion extends StatelessWidget {
  const StargazerMedallion({
    super.key,
    this.size = 50,
    required this.lit,
    this.handle = 'STAR',
    this.year = '2026',
  });

  final double size;
  final bool lit;
  final String handle;
  final String year;

  @override
  Widget build(BuildContext context) => VoxelTagView(
    size: size,
    lit: lit,
    yaw: -0.36,
    pitch: 0.14,
    handle: handle,
    year: year,
    showShadow: false,
  );
}

/// Rounded pre-rendered 3D Whale Island cover thumbnail shared by compact entry
/// surfaces (Settings Hub banner & Star Prompt preview card).
class WhaleIslandCoverThumbnail extends StatelessWidget {
  const WhaleIslandCoverThumbnail({
    super.key,
    required this.theme,
    required this.width,
    required this.height,
    this.cachedPreview,
    this.borderRadius = AppShape.radiusSm,
  });

  final WhaleIslandTheme theme;
  final double width;
  final double height;
  final Uint8List? cachedPreview;
  final BorderRadiusGeometry borderRadius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = dark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.08);
    return SizedBox(
      width: width,
      height: height,
      child: ClipRSuperellipse(
        borderRadius: borderRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _WhaleIslandCoverFallback(theme: theme),
            if (cachedPreview != null)
              Image.memory(
                cachedPreview!,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _WhaleIslandCoverAsset(theme: theme),
              )
            else
              _WhaleIslandCoverAsset(theme: theme),
            IgnorePointer(
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: RoundedSuperellipseBorder(
                    borderRadius: borderRadius,
                    side: BorderSide(color: borderColor, width: 0.75),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact Whale Island primary entry banner perched under `SettingsOverview`
/// on the Settings Hub, aligned with the hub's native `GlassSurface` geometry.
class WhaleIslandSettingsBanner extends ConsumerWidget {
  const WhaleIslandSettingsBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    final stargazer = ref.watch(easterEggProvider.select((s) => s.stargazer));
    final lit = stargazer != null;
    final dna = stargazer?.effectiveDna ?? WhaleIslandDna.defaultPreview;
    final dnaHash = stargazer?.effectiveDnaHash ?? dna.dnaHash;
    final previewKey = WhaleIslandPreviewKey(dnaHash: dnaHash, serialNo: stargazer?.serialNo, starLit: lit);
    final cachedPreview = ref.watch(whaleIslandPreviewBytesProvider(previewKey)).value;

    final subtitle = switch (stargazer) {
      final record? when record.serialNo != null => l10n.whaleIslandSettingsEntryLit(record.serialNo!),
      _? => l10n.whaleIslandCardLitPendingSubtitle,
      null => l10n.whaleIslandSettingsEntryUnlit,
    };

    final goldFg = dark ? const Color(0xFFF6D98C) : const Color(0xFF9A6700);
    final goldFill = dark ? const Color(0xFFE5B965).withValues(alpha: 0.16) : const Color(0xFFD99A2E).withValues(alpha: 0.12);
    final goldHairline = dark
        ? const Color(0xFFF6DC9A).withValues(alpha: 0.30)
        : const Color(0xFFB7791F).withValues(alpha: 0.24);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: GlassSurface(
        key: const ValueKey('settings-whale-island-banner'),
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        onTap: () {
          Feel.tap();
          unawaited(showWhaleIslandStageSheet(context));
        },
        child: Row(
          children: [
            WhaleIslandCoverThumbnail(
              theme: dna.theme,
              width: 60,
              height: 44,
              cachedPreview: cachedPreview,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.whaleIslandSettingsEntryTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: settingsTitleStyle(context)?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (lit)
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: goldFill,
                  shape: StadiumBorder(side: BorderSide(color: goldHairline, width: 0.7)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.favoriteActive, size: 11, color: goldFg),
                      if (stargazer.serialNo != null) ...[
                        const SizedBox(width: 4),
                        Text(
                          '#${stargazer.serialNo}',
                          style: AppType.mono(size: 10.5, weight: FontWeight.w700, color: goldFg),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              GlassSurface(
                tier: GlassTier.pill,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                child: Text(
                  '360°',
                  style: AppType.mono(
                    size: 10.5,
                    weight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(width: 4),
            const OverviewChevron(),
          ],
        ),
      ),
    );
  }
}

/// Whale Island diorama card perched at the top of `AboutPage`.
///
/// Built natively on `GlassSurface(tier: GlassTier.card)` + `Pressable` so it
/// adapts across light/dark modes and theme packs, while displaying either the
/// cached 3D snapshot or the bundled pre-rendered 3D theme cover with zero WebGL.
class StargazerPlaqueCard extends ConsumerStatefulWidget {
  const StargazerPlaqueCard({super.key});

  @override
  ConsumerState<StargazerPlaqueCard> createState() => _StargazerPlaqueCardState();
}

class _StargazerPlaqueCardState extends ConsumerState<StargazerPlaqueCard> with WidgetsBindingObserver {
  /// Lifecycle: set only when the user taps the card's one-tap Star CTA;
  /// cleared on the first `AppLifecycleState.resumed` check, once verified, or on dispose.
  bool _awaitingGitHubStarReturn = false;
  bool _autoVerifyInFlight = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _awaitingGitHubStarReturn = false;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingGitHubStarReturn) {
      _awaitingGitHubStarReturn = false;
      unawaited(_handleReturnFromGitHub());
    }
  }

  Future<void> _onOneTapStar() async {
    Feel.tap();
    setState(() => _awaitingGitHubStarReturn = true);
    await openStarProject(
      ProviderScope.containerOf(context, listen: false),
      ScaffoldMessenger.maybeOf(context),
    );
  }

  Future<void> _handleReturnFromGitHub() async {
    if (!mounted || _autoVerifyInFlight) return;
    if (ref.read(easterEggProvider).isStargazer) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    _autoVerifyInFlight = true;
    try {
      final account = ref.read(workshopAccountProvider);
      if (account.phase != WorkshopAccountPhase.signedIn) {
        final l10n = context.l10n;
        await showGitHubSignInSheet(
          context,
          account: workshopAccountProvider,
          title: l10n.stargazerSignInTitle,
          lead: l10n.stargazerSignInLead,
        );
        if (!mounted || ref.read(workshopAccountProvider).phase != WorkshopAccountPhase.signedIn) return;
      }
      final ok = await ref.read(stargazerVerifyProvider.notifier).verifySignedInAccount();
      if (!mounted) return;
      if (ok) {
        Feel.moment(Haptic.launch, Cue.done);
        await showWhaleIslandStageSheet(context, triggerUnlockCeremony: true);
      }
    } finally {
      _autoVerifyInFlight = false;
    }
  }

  Future<void> _retryVerifyOnCard() async {
    if (_autoVerifyInFlight) return;
    _autoVerifyInFlight = true;
    try {
      Feel.tap();
      final ok = await ref.read(stargazerVerifyProvider.notifier).verifySignedInAccount();
      if (!mounted) return;
      if (ok) {
        Feel.moment(Haptic.launch, Cue.done);
        await showWhaleIslandStageSheet(context, triggerUnlockCeremony: true);
      } else {
        Feel.moment(Haptic.question);
      }
    } finally {
      _autoVerifyInFlight = false;
    }
  }

  Future<void> _syncClaimNumber() async {
    Feel.tap();
    final account = ref.read(workshopAccountProvider);
    if (account.phase != WorkshopAccountPhase.signedIn) {
      final l10n = context.l10n;
      await showGitHubSignInSheet(
        context,
        account: workshopAccountProvider,
        title: l10n.stargazerSignInTitle,
        lead: l10n.stargazerSignInLead,
      );
      if (!mounted || ref.read(workshopAccountProvider).phase != WorkshopAccountPhase.signedIn) return;
    }
    final synced = await ref.read(stargazerVerifyProvider.notifier).syncWhaleIslandClaim();
    if (!mounted) return;
    if (synced) {
      Feel.moment(Haptic.launch, Cue.done);
    } else {
      Feel.moment(Haptic.question);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final english = Localizations.localeOf(context).languageCode != 'zh';

    final egg = ref.watch(easterEggProvider);
    final stargazer = egg.stargazer;
    final account = ref.watch(workshopAccountProvider);
    final verify = ref.watch(stargazerVerifyProvider);
    final signedIn = account.phase == WorkshopAccountPhase.signedIn;
    final signedInLogin = signedIn ? account.login : null;
    final lit = stargazer != null;
    final totalClaimed = lit ? null : ref.watch(whaleIslandTotalClaimedProvider).value;

    final dna =
        stargazer?.effectiveDna ?? WhaleIslandDna.previewFor(githubId: signedIn ? account.id : null, login: signedInLogin);
    final dnaHash = stargazer?.effectiveDnaHash ?? dna.dnaHash;
    final previewKey = WhaleIslandPreviewKey(dnaHash: dnaHash, serialNo: stargazer?.serialNo, starLit: lit);
    final cachedPreview = ref.watch(whaleIslandPreviewBytesProvider(previewKey)).value;
    final daysTogether = computeWhaleIslandDaysTogether(egg, ref.read(easterEggClockProvider)());

    final cardShape = themeStyle.pack == null
        ? const RoundedSuperellipseBorder(borderRadius: AppShape.radiusXl)
        : themeStyle.shapeFor(AppShape.radiusXl);

    final chips = lit
        ? [
            dna.theme.label(english: english),
            dna.whalePalette.label(english: english),
            l10n.whaleIslandDaysTogether(daysTogether),
          ]
        : [
            dna.theme.label(english: english),
            dna.whalePalette.label(english: english),
            dna.heroProp.label(english: english),
          ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Pressable(
        child: GlassSurface(
          tier: GlassTier.card,
          borderRadius: AppShape.radiusXl,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: Clip.antiAlias,
            shape: cardShape,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Tappable 3D showcase + metadata area -> opens 360° Whale Island.
                Semantics(
                  button: true,
                  child: InkWell(
                    key: const ValueKey('stargazer-plaque-card'),
                    splashFactory: rowSplash(context),
                    highlightColor: scheme.onSurface.withValues(alpha: 0.04),
                    onTap: () {
                      Feel.tap();
                      unawaited(showWhaleIslandStageSheet(context));
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 172dp 3D diorama frame (cached real snapshot or pre-rendered 3D WebP cover).
                        SizedBox(
                          height: 172,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _WhaleIslandCoverFallback(theme: dna.theme),
                              if (cachedPreview != null)
                                Image.memory(
                                  cachedPreview,
                                  key: const ValueKey('whale-island-cached-preview'),
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => _WhaleIslandCoverAsset(theme: dna.theme),
                                )
                              else
                                _WhaleIslandCoverAsset(
                                  key: const ValueKey('whale-island-cover-image'),
                                  theme: dna.theme,
                                ),
                              // Bottom 36% vignette only: keeps the upper 3D cabin bright and open.
                              const IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Color(0x00080D1A),
                                        Color(0x00080D1A),
                                        Color(0x5A080D1A),
                                        Color(0xC4080D1A),
                                      ],
                                      stops: [0.0, 0.64, 0.84, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 12,
                                left: 12,
                                right: 78,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: _BrushedMetallicPlaquePill(
                                    starLit: lit,
                                    serialNo: stargazer?.serialNo,
                                    handle: stargazer?.login,
                                    theme: dna.theme,
                                  ),
                                ),
                              ),
                              const Positioned(
                                top: 12,
                                right: 12,
                                child: _CoverGlassPill(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(AppIcons.web, size: 11.5, color: Color(0xFFF8FAFC)),
                                      SizedBox(width: 4),
                                      _MonoPillText('360°'),
                                    ],
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 12,
                                right: 12,
                                bottom: 11,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        lit ? l10n.whaleIslandTitle : l10n.whaleIslandCardUnlitTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          shadows: const [Shadow(color: Colors.black54, blurRadius: 10)],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _CoverGlassPill(
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            lit ? l10n.whaleIslandEnter3d : l10n.whaleIslandPreview3d,
                                            style: theme.textTheme.labelSmall?.copyWith(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(width: 2),
                                          const Icon(AppIcons.disclosure, size: 12, color: Colors.white),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Clean metadata, collector engraving, scarcity pill, and GlassTier.pill traits.
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (lit) ...[
                                Text(
                                  stargazer.serialNo != null
                                      ? l10n.whaleIslandCardLitSubtitle(stargazer.serialNo!)
                                      : l10n.whaleIslandCardLitPendingSubtitle,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                    height: 1.32,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '@${stargazer.login} · ${l10n.whaleIslandGithubIdTag(stargazer.githubId)} · ${formatStargazerDate(stargazer.starredAtMs)}',
                                  key: const ValueKey('stargazer-plaque-engraving'),
                                  style: AppType.tabular(
                                    (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                                      color: colors.textTertiary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ] else ...[
                                Text(
                                  l10n.whaleIslandCardUnlitBody,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.4,
                                  ),
                                ),
                                if (totalClaimed != null && totalClaimed >= 0) ...[
                                  const SizedBox(height: 8),
                                  _ScarcityBadge(
                                    key: const ValueKey('whale-island-scarcity-badge'),
                                    text: l10n.whaleIslandStatsScarcity(
                                      totalClaimed,
                                      formatWhaleIslandSerialDigits(totalClaimed + 1),
                                    ),
                                  ),
                                ],
                              ],
                              const SizedBox(height: 9),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final chip in chips)
                                    GlassSurface(
                                      tier: GlassTier.pill,
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                      child: Text(
                                        chip,
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Contextual bottom action bar: champagne gilded Star CTA (unlit) or Sync Number (lit without serial).
                if (!lit)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (verify.phase == StargazerVerifyPhase.checking) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  l10n.stargazerChecking(verify.checkedLogin ?? signedInLogin ?? 'GitHub'),
                                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                        ] else if (verify.phase == StargazerVerifyPhase.notStarred && verify.checkedLogin != null) ...[
                          _CardInlineNotice(
                            key: const ValueKey('whale-island-card-verify-notice'),
                            bg: colors.warningContainer,
                            fg: colors.onWarningContainer,
                            text: l10n.stargazerNotYetStarred(verify.checkedLogin!),
                          ),
                          const SizedBox(height: 8),
                        ] else if (verify.phase == StargazerVerifyPhase.networkError) ...[
                          _CardInlineNotice(
                            key: const ValueKey('whale-island-card-verify-notice'),
                            bg: colors.dangerContainer,
                            fg: colors.onDangerContainer,
                            text: l10n.stargazerNetworkError,
                          ),
                          const SizedBox(height: 8),
                        ] else if (verify.phase == StargazerVerifyPhase.unconfigured) ...[
                          _CardInlineNotice(
                            key: const ValueKey('whale-island-card-verify-notice'),
                            bg: colors.warningContainer,
                            fg: colors.onWarningContainer,
                            text: l10n.stargazerUnconfigured,
                          ),
                          const SizedBox(height: 8),
                        ] else if (_awaitingGitHubStarReturn) ...[
                          Text(
                            signedIn ? l10n.whaleIslandReturnGuideSignedIn : l10n.whaleIslandReturnGuideSignIn,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelSmall?.copyWith(color: scheme.primary, height: 1.35),
                          ),
                          const SizedBox(height: 8),
                        ],
                        _ChampagneGoldButton(
                          key: const ValueKey('whale-island-card-star-cta'),
                          icon: AppIcons.favoriteActive,
                          label: l10n.whaleIslandOneTapStarCta,
                          onTap: () => unawaited(_onOneTapStar()),
                        ),
                        if (signedIn &&
                            (verify.phase == StargazerVerifyPhase.notStarred ||
                                verify.phase == StargazerVerifyPhase.networkError)) ...[
                          const SizedBox(height: 4),
                          TextButton(
                            key: const ValueKey('whale-island-card-verify-retry'),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => unawaited(_retryVerifyOnCard()),
                            child: Text(
                              verify.phase == StargazerVerifyPhase.notStarred
                                  ? l10n.stargazerVerifyAgain
                                  : l10n.whaleIslandVerifyNowSignedIn(signedInLogin!),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                else if (stargazer.serialNo == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (verify.claimError != null) ...[
                          _CardInlineNotice(
                            key: const ValueKey('whale-island-card-sync-error'),
                            bg: colors.warningContainer,
                            fg: colors.onWarningContainer,
                            text: verify.claimError == WhaleIslandClaimError.unauthorized
                                ? l10n.whaleIslandClaimUnauthorized
                                : l10n.whaleIslandClaimSyncError,
                          ),
                          const SizedBox(height: 8),
                        ],
                        OutlinedButton.icon(
                          key: const ValueKey('whale-island-card-sync-claim'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            minimumSize: const Size(0, 38),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: verify.syncingClaim ? null : () => unawaited(_syncClaimNumber()),
                          icon: verify.syncingClaim
                              ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(AppIcons.refresh, size: 15),
                          label: Text(verify.syncingClaim ? l10n.whaleIslandSyncingNumber : l10n.whaleIslandSyncNumber),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pre-rendered 3D theme cover asset backed by a theme-toned gradient so there
/// is never a blank frame while the WebP decodes or if decoding fails.
class _WhaleIslandCoverAsset extends StatelessWidget {
  const _WhaleIslandCoverAsset({super.key, required this.theme});

  final WhaleIslandTheme theme;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      _WhaleIslandCoverFallback(theme: theme),
      Image.asset(
        whaleIslandCoverAsset(theme),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    ],
  );
}

/// Lightweight theme-toned gradient block shown only if a cover asset fails to decode.
class _WhaleIslandCoverFallback extends StatelessWidget {
  const _WhaleIslandCoverFallback({required this.theme});

  final WhaleIslandTheme theme;

  @override
  Widget build(BuildContext context) {
    final backdrop = Color(theme.backdropArgb);
    final ambient = Color(theme.ambientArgb);
    final metal = Color(theme.metalArgb);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            backdrop,
            Color.lerp(backdrop, ambient, 0.55)!,
            Color.lerp(backdrop, metal, 0.22)!,
          ],
        ),
      ),
    );
  }
}

/// Brushed metallic serial capsule rendered over the 3D cover top-left corner.
/// Lit state wears warm champagne/theme brushed metal; unlit state wears frosted titanium.
class _BrushedMetallicPlaquePill extends StatelessWidget {
  const _BrushedMetallicPlaquePill({
    required this.starLit,
    this.serialNo,
    this.handle,
    required this.theme,
  });

  final bool starLit;
  final int? serialNo;
  final String? handle;
  final WhaleIslandTheme theme;

  @override
  Widget build(BuildContext context) {
    final metal = Color(theme.metalArgb);
    final bezelColors = starLit
        ? [
            Color.lerp(metal, const Color(0xFFFFF8DF), 0.58)!,
            metal,
            Color.lerp(metal, const Color(0xFF7D5728), 0.42)!,
          ]
        : [
            Colors.white.withValues(alpha: 0.48),
            const Color(0xFF94A3B8).withValues(alpha: 0.36),
            const Color(0xFF64748B).withValues(alpha: 0.28),
          ];

    final plateColors = starLit
        ? [
            Color.lerp(const Color(0xFF282017), Color(theme.backdropArgb), 0.38)!.withValues(alpha: 0.84),
            Color.lerp(const Color(0xFF17130E), Color(theme.backdropArgb), 0.48)!.withValues(alpha: 0.88),
            Color.lerp(const Color(0xFF261E14), metal, 0.18)!.withValues(alpha: 0.84),
          ]
        : [
            const Color(0xFF334155).withValues(alpha: 0.58),
            const Color(0xFF1E293B).withValues(alpha: 0.64),
          ];

    final labelText = serialNo != null
        ? formatWhaleIslandSerial(serialNo!)
        : (starLit && handle != null && handle!.isNotEmpty)
        ? '@$handle'
        : 'NO. ?????';

    final textColor = starLit ? const Color(0xFFFFF5D6) : const Color(0xFFE2E8F0);
    final starColor = starLit ? const Color(0xFFFDE047) : const Color(0xFFCBD5E1);

    return DecoratedBox(
      key: const ValueKey('whale-island-plaque-badge'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: bezelColors,
        ),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: (starLit ? metal : Colors.black).withValues(alpha: starLit ? 0.26 : 0.22),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: plateColors,
            ),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  starLit ? AppIcons.favoriteActive : AppIcons.favorite,
                  size: 12,
                  color: starColor,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    labelText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.mono(
                      size: 11.5,
                      weight: FontWeight.w700,
                      color: textColor,
                    ).copyWith(letterSpacing: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Translucent smoked-glass pill overlaid on 3D cover art with crisp specular rim.
class _CoverGlassPill extends StatelessWidget {
  const _CoverGlassPill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: 0.22),
          const Color(0xFF0F172A).withValues(alpha: 0.40),
        ],
      ),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: Colors.white.withValues(alpha: 0.28), width: 0.75),
      boxShadow: [
        BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 10, offset: const Offset(0, 2)),
      ],
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9.5, vertical: 4.5),
      child: child,
    ),
  );
}

class _MonoPillText extends StatelessWidget {
  const _MonoPillText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AppType.mono(size: 10.5, weight: FontWeight.w700, color: const Color(0xFFF8FAFC)),
  );
}

/// Refined early-bird scarcity pill showing global claimed stargazers & next serial.
class _ScarcityBadge extends StatelessWidget {
  const _ScarcityBadge({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? const Color(0xFFF6D98C) : const Color(0xFF9A6700);
    final fill = dark
        ? const Color(0xFFE5B965).withValues(alpha: 0.13)
        : const Color(0xFFD99A2E).withValues(alpha: 0.11);
    final border = dark
        ? const Color(0xFFF6DC9A).withValues(alpha: 0.26)
        : const Color(0xFFB7791F).withValues(alpha: 0.22);

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fill,
        shape: StadiumBorder(side: BorderSide(color: border, width: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.5), blurRadius: 6)],
              ),
              child: const SizedBox.square(dimension: 5.5),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                text,
                style: AppType.tabular(
                  (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                    color: accent,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bespoke champagne-gold metallic gradient CTA button with top specular rim
/// and soft golden shadow that harmonizes across both light and dark themes.
class _ChampagneGoldButton extends StatelessWidget {
  const _ChampagneGoldButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final gradientColors = dark
        ? const [Color(0xFFF8E0A3), Color(0xFFE6BA65), Color(0xFFC9933E)]
        : const [Color(0xFFF5D892), Color(0xFFE0AC4E), Color(0xFFC2872E)];
    final ink = dark ? const Color(0xFF231606) : const Color(0xFF261706);
    final border = dark
        ? const Color(0xFFFFF5D4).withValues(alpha: 0.44)
        : const Color(0xFF8F5F1A).withValues(alpha: 0.24);
    final shadowColor = dark
        ? const Color(0xFFD99E44).withValues(alpha: 0.26)
        : const Color(0xFFC2872C).withValues(alpha: 0.22);
    const shape = RoundedSuperellipseBorder(borderRadius: AppShape.radiusMd);

    return Semantics(
      button: true,
      label: label,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradientColors,
          ),
          shape: RoundedSuperellipseBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(color: border, width: 0.8),
          ),
          shadows: [
            BoxShadow(color: shadowColor, blurRadius: 14, offset: const Offset(0, 5)),
          ],
        ),
        child: DecoratedBox(
          // Subtle top-edge specular rim highlight matching GlassSurface lighting.
          decoration: ShapeDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: dark ? 0.34 : 0.42),
                Colors.white.withValues(alpha: 0),
              ],
              stops: const [0.0, 0.46],
            ),
            shape: shape,
          ),
          child: Material(
            type: MaterialType.transparency,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: shape,
              splashColor: Colors.white.withValues(alpha: 0.24),
              highlightColor: Colors.white.withValues(alpha: 0.12),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 42),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 15.5, color: ink),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: (theme.textTheme.labelLarge ?? const TextStyle(fontSize: 13.5)).copyWith(
                            color: ink,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Quiet inline status/error notice inside the About card action area.
class _CardInlineNotice extends StatelessWidget {
  const _CardInlineNotice({super.key, required this.bg, required this.fg, required this.text});

  final Color bg;
  final Color fg;
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: bg, shape: Squircle.border(AppShape.md)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg, height: 1.35),
      ),
    ),
  );
}
