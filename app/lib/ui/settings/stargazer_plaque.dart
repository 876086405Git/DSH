// Whale Island ("鲸屿") entry surfaces: the About page card, the Settings Hub
// banner and the keepsake medallion.
//
// Both entries are plain native rows — cover thumbnail, title, subtitle,
// chevron — built on `GlassSurface` so they sit in the same visual system as
// every other settings row. Resting UI uses the pre-rendered 3D WebP theme
// cover (or the locally cached 3D snapshot once visited) with zero resident
// WebView or WebGL overhead; tapping opens the on-demand 360°
// `WhaleIslandStageSheet`.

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
import '../whale_island/whale_island_stage_sheet.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workshop/workshop_sign_in.dart' show showGitHubSignInSheet;
import '../common/app_sheet.dart' show SheetGroup;
import 'settings_widgets.dart' show SettingsTile;
import 'voxel_badge.dart';

/// Identity hue for the Whale Island row. 2 (藕荷) is the one tint no group on
/// the Settings Hub uses, so the row reads as its own thing without shouting.
const whaleIslandHue = 2;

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

/// Rounded pre-rendered 3D Whale Island cover thumbnail shared by every entry
/// surface (About card, Settings Hub banner, Star Prompt preview card).
class WhaleIslandCoverThumbnail extends StatelessWidget {
  const WhaleIslandCoverThumbnail({
    super.key,
    required this.theme,
    required this.width,
    required this.height,
    this.cachedPreview,
    this.borderRadius = AppShape.radiusSm,
    this.assetKey,
    this.previewKey,
  });

  final WhaleIslandTheme theme;
  final double width;
  final double height;
  final Uint8List? cachedPreview;
  final BorderRadiusGeometry borderRadius;

  /// Optional keys so entry surfaces can be addressed in widget tests.
  final Key? assetKey;
  final Key? previewKey;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = dark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.06);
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
                key: previewKey,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _WhaleIslandCoverAsset(key: assetKey, theme: theme),
              )
            else
              _WhaleIslandCoverAsset(key: assetKey, theme: theme),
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

/// One line of status under the entry title: the island's number once it has
/// one, otherwise what is still missing.
String whaleIslandEntrySubtitle(L10n l10n, StargazerRecord? stargazer) => switch (stargazer) {
  final record? when record.serialNo != null => l10n.whaleIslandSettingsEntryLit(record.serialNo!),
  _? => l10n.whaleIslandCardLitPendingSubtitle,
  null => l10n.whaleIslandSettingsEntryUnlit,
};

/// The Whale Island row itself: a settings row like any other — tinted icon,
/// title, one line of status, chevron — so both entries read as part of the
/// page instead of an advert pasted on top of it.
class _WhaleIslandEntryTile extends ConsumerWidget {
  const _WhaleIslandEntryTile({required this.tileKey, this.statusOnTheRight = false});

  final Key tileKey;

  /// The Settings Hub keeps every row one line tall, so there the status sits
  /// on the right instead of under the title.
  final bool statusOnTheRight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final stargazer = ref.watch(easterEggProvider.select((s) => s.stargazer));
    final serialNo = stargazer?.serialNo;
    return Builder(
      builder: (rowContext) => SettingsTile(
        key: tileKey,
        icon: AppIcons.whaleIsland,
        tint: whaleIslandHue,
        title: l10n.whaleIslandSettingsEntryTitle,
        subtitle: statusOnTheRight ? null : whaleIslandEntrySubtitle(l10n, stargazer),
        value: statusOnTheRight
            ? Text(
                serialNo != null
                    ? formatWhaleIslandSerial(serialNo)
                    : stargazer != null
                    ? l10n.whaleIslandSyncNumber
                    : l10n.whaleIslandEntryValueUnlit,
                style: serialNo != null ? AppType.monoLabel() : null,
              )
            : null,
        titleMaxLines: 1,
        onTap: () {
          Feel.tap();
          CardOrigin.remember(rowContext);
          unawaited(showWhaleIslandStageSheet(rowContext));
        },
      ),
    );
  }
}

/// Whale Island entry row perched under `SettingsOverview` on the Settings Hub.
class WhaleIslandSettingsBanner extends StatelessWidget {
  const WhaleIslandSettingsBanner({super.key});

  @override
  Widget build(BuildContext context) => const SheetGroup(
    margin: EdgeInsets.fromLTRB(16, 0, 16, 24),
    children: [
      _WhaleIslandEntryTile(tileKey: ValueKey('settings-whale-island-banner'), statusOnTheRight: true),
    ],
  );
}

/// Whale Island entry card at the top of `AboutPage`.
///
/// A native row (3D cover thumbnail, title, subtitle, chevron) on
/// `GlassSurface(tier: GlassTier.card)`, with a contextual action below it when
/// the island still needs a Star or a serial-number sync.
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
    final egg = ref.watch(easterEggProvider);
    final stargazer = egg.stargazer;
    final account = ref.watch(workshopAccountProvider);
    final verify = ref.watch(stargazerVerifyProvider);
    final signedIn = account.phase == WorkshopAccountPhase.signedIn;
    final signedInLogin = signedIn ? account.login : null;
    final lit = stargazer != null;
    final totalClaimed = lit ? null : ref.watch(whaleIslandTotalClaimedProvider).value;
    final hasAction = !lit || stargazer.serialNo == null;

    return SheetGroup(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        const _WhaleIslandEntryTile(tileKey: ValueKey('stargazer-plaque-card')),
        if (hasAction)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
            child: !lit
                ? _UnlitAction(
                    verify: verify,
                    signedIn: signedIn,
                    signedInLogin: signedInLogin,
                    awaitingReturn: _awaitingGitHubStarReturn,
                    totalClaimed: totalClaimed,
                    onStar: () => unawaited(_onOneTapStar()),
                    onRetryVerify: () => unawaited(_retryVerifyOnCard()),
                  )
                : _PendingSyncAction(verify: verify, onSync: () => unawaited(_syncClaimNumber())),
          ),
      ],
    );
  }
}

/// Star CTA + verification status shown while the island is still unlit.
class _UnlitAction extends StatelessWidget {
  const _UnlitAction({
    required this.verify,
    required this.signedIn,
    required this.signedInLogin,
    required this.awaitingReturn,
    required this.totalClaimed,
    required this.onStar,
    required this.onRetryVerify,
  });

  final StargazerVerifyState verify;
  final bool signedIn;
  final String? signedInLogin;
  final bool awaitingReturn;
  final int? totalClaimed;
  final VoidCallback onStar;
  final VoidCallback onRetryVerify;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;

    return Column(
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
          const SizedBox(height: 10),
        ] else if (verify.phase == StargazerVerifyPhase.notStarred && verify.checkedLogin != null) ...[
          _CardInlineNotice(
            key: const ValueKey('whale-island-card-verify-notice'),
            bg: colors.warningContainer,
            fg: colors.onWarningContainer,
            text: l10n.stargazerNotYetStarred(verify.checkedLogin!),
          ),
          const SizedBox(height: 10),
        ] else if (verify.phase == StargazerVerifyPhase.networkError) ...[
          _CardInlineNotice(
            key: const ValueKey('whale-island-card-verify-notice'),
            bg: colors.dangerContainer,
            fg: colors.onDangerContainer,
            text: l10n.stargazerNetworkError,
          ),
          const SizedBox(height: 10),
        ] else if (verify.phase == StargazerVerifyPhase.unconfigured) ...[
          _CardInlineNotice(
            key: const ValueKey('whale-island-card-verify-notice'),
            bg: colors.warningContainer,
            fg: colors.onWarningContainer,
            text: l10n.stargazerUnconfigured,
          ),
          const SizedBox(height: 10),
        ] else if (awaitingReturn) ...[
          Text(
            signedIn ? l10n.whaleIslandReturnGuideSignedIn : l10n.whaleIslandReturnGuideSignIn,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary, height: 1.35),
          ),
          const SizedBox(height: 10),
        ],
        FilledButton.icon(
          key: const ValueKey('whale-island-card-star-cta'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 14),
          ),
          onPressed: onStar,
          icon: const Icon(AppIcons.favoriteActive, size: 16),
          label: Text(l10n.whaleIslandOneTapStarCta, textAlign: TextAlign.center, maxLines: 2),
        ),
        if (totalClaimed != null && totalClaimed! >= 0) ...[
          const SizedBox(height: 8),
          Text(
            l10n.whaleIslandStatsScarcity(totalClaimed!, formatWhaleIslandSerialDigits(totalClaimed! + 1)),
            key: const ValueKey('whale-island-scarcity-badge'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(
              (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(color: colors.textTertiary),
            ),
          ),
        ],
        if (signedIn &&
            (verify.phase == StargazerVerifyPhase.notStarred || verify.phase == StargazerVerifyPhase.networkError)) ...[
          const SizedBox(height: 2),
          TextButton(
            key: const ValueKey('whale-island-card-verify-retry'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onRetryVerify,
            child: Text(
              verify.phase == StargazerVerifyPhase.notStarred
                  ? l10n.stargazerVerifyAgain
                  : l10n.whaleIslandVerifyNowSignedIn(signedInLogin!),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
  }
}

/// Serial-number sync shown once the Star is verified but the global number is
/// still missing.
class _PendingSyncAction extends StatelessWidget {
  const _PendingSyncAction({required this.verify, required this.onSync});

  final StargazerVerifyState verify;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);

    return Column(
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
          const SizedBox(height: 10),
        ],
        OutlinedButton.icon(
          key: const ValueKey('whale-island-card-sync-claim'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            minimumSize: const Size(0, 42),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: verify.syncingClaim ? null : onSync,
          icon: verify.syncingClaim
              ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(AppIcons.refresh, size: 15),
          label: Text(verify.syncingClaim ? l10n.whaleIslandSyncingNumber : l10n.whaleIslandSyncNumber),
        ),
      ],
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
