// The porch's sheets: packing for a visit, pairing with a new neighbor
// (show a code, scan one, or paste one), a neighbor's card, and how often
// she goes out on her own.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../companion/social/social_models.dart';
import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../common/brief_notice.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/status_dot.dart';
import '../../remote/pairing_page.dart' show pairingScannerProvider;
import '../../settings/settings_widgets.dart';
import '../../share/qr_code.dart';
import '../../theme/app_icons.dart';
import '../../theme/motion.dart';
import '../../theme/semantic_colors.dart';
import '../../theme/shapes.dart';
import '../../whale_island/whale_island_stage_sheet.dart';
import 'outfit_card.dart';
import 'porch_style.dart';
import 'social_glyphs.dart';

/// A neighbor's island, read-only. Only cards with a verified island have one.
void openNeighborIsland(BuildContext context, SocialCard card) {
  final island = card.island;
  if (island == null) return;
  unawaited(
    showWhaleIslandStageSheet(
      context,
      guest: WhaleIslandGuest(dna: island.dna, serialNo: island.serialNo, handle: island.handle ?? card.githubLogin),
    ),
  );
}

// ── 收拾行囊 ──────────────────────────────────────────────────────────────────

/// Packing for a visit to [neighbor]; resolves once she has left, or the
/// sheet was put away.
Future<void> showVisitSendSheet(BuildContext context, SocialNeighbor neighbor) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _VisitSendSheet(neighbor: neighbor));

class _VisitSendSheet extends ConsumerStatefulWidget {
  const _VisitSendSheet({required this.neighbor});

  final SocialNeighbor neighbor;

  @override
  ConsumerState<_VisitSendSheet> createState() => _VisitSendSheetState();
}

class _VisitSendSheetState extends ConsumerState<_VisitSendSheet> {
  VisitGift _gift = VisitGift.tea;
  final _note = TextEditingController();
  bool _leaving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() => _leaving = true);
    final note = _note.text.trim();
    final left = await runPorchAction(context, () async {
      await ref
          .read(companionSocialProvider.notifier)
          .sendVisit(widget.neighbor.card.fishId, gift: _gift, note: note.isEmpty ? null : note);
      return true;
    });
    if (!mounted) return;
    if (left == true) {
      Navigator.of(context).pop();
    } else {
      setState(() => _leaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final needsCard = ref.watch(companionSocialProvider.select((s) => s.card == null));
    final card = widget.neighbor.card;
    final owner = card.ownerAlias.trim().isEmpty ? card.fishName : card.ownerAlias.trim();
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(l10n.porchVisitTitle),
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 0),
                child: Row(
                  children: [
                    NeighborAvatar(card: card, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.porchVisitTo(owner, card.fishName),
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              SheetSectionLabel(l10n.porchVisitGiftLabel),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
                child: LayoutBuilder(
                  builder: (context, box) {
                    const gap = 8.0;
                    final width = (box.maxWidth - gap * 2) / 3;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final gift in VisitGift.values)
                          SizedBox(
                            width: width,
                            child: _GiftChoice(
                              gift: gift,
                              selected: gift == _gift,
                              onTap: () => setState(() => _gift = gift),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              SheetSectionLabel(l10n.porchVisitNoteLabel),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
                child: TextField(
                  controller: _note,
                  maxLength: 40,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(hintText: l10n.porchVisitNoteHint, counterText: ''),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 20, kSheetGutter, 10),
                child: FilledButton(
                  onPressed: _leaving || needsCard ? null : () => unawaited(_go()),
                  child: Text(l10n.porchVisitGo),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter + 8, 0, kSheetGutter + 8, 16),
                child: Text(
                  needsCard
                      ? '${l10n.porchPairNeedsCard}\n${l10n.porchVisitCost}'
                      : l10n.porchVisitCost,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GiftChoice extends StatelessWidget {
  const _GiftChoice({required this.gift, required this.selected, required this.onTap});

  final VisitGift gift;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ink = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          curve: AppMotion.std,
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: ShapeDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: dark ? 0.16 : 0.09)
                : scheme.onSurface.withValues(alpha: dark ? 0.05 : 0.03),
            shape: AppShape.outlined(
              selected ? scheme.primary.withValues(alpha: 0.5) : porchHairline(context),
              radius: AppShape.md,
              width: selected ? 1 : 0.75,
            ),
          ),
          child: Column(
            children: [
              GiftGlyph(gift, size: 30, color: ink),
              const SizedBox(height: 8),
              Text(
                visitGiftLabel(context.l10n, gift),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.primary : scheme.onSurface,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── 结契 ──────────────────────────────────────────────────────────────────────

Future<void> showPairSheet(BuildContext context, {bool scan = false}) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _PairSheet(scan: scan));

/// A pairing link that reached the app from outside: confirm before pairing.
Future<void> showIncomingInviteSheet(BuildContext context, String link) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _PairSheet(incoming: link));

class _PairSheet extends ConsumerStatefulWidget {
  const _PairSheet({this.scan = false, this.incoming});

  final bool scan;
  final String? incoming;

  @override
  ConsumerState<_PairSheet> createState() => _PairSheetState();
}

class _PairSheetState extends ConsumerState<_PairSheet> {
  late bool _scan = widget.scan;
  Future<SocialInvite?>? _invite;
  final _paste = TextEditingController();
  bool _busy = false;

  /// The friend this sheet sent a request to.
  String? _sentTo;

  late final Timer _answer;

  @override
  void initState() {
    super.initState();
    // While her code is on screen a friend is likely scanning it right now,
    // and once we've scanned theirs their answer is on its way: fetch either
    // within seconds instead of on the next pulse.
    _answer = Timer.periodic(const Duration(seconds: 5), (_) {
      final showingCode = !_scan && widget.incoming == null && _sentTo == null;
      final sent = _pending(ref.read(companionSocialProvider));
      if (!showingCode && (sent == null || sent.refused != null)) return;
      unawaited(ref.read(companionSocialProvider.notifier).sync().catchError((Object _) {}));
    });
  }

  SocialPendingPair? _pending(CompanionSocialState s) =>
      s.pendingPairs.where((p) => p.card.fishId == _sentTo).firstOrNull;

  @override
  void dispose() {
    _answer.cancel();
    _paste.dispose();
    super.dispose();
  }

  Future<SocialInvite?> _inviteOnce() => _invite ??= runPorchAction<SocialInvite?>(
    context,
    () => ref.read(companionSocialProvider.notifier).createInvite(),
  );

  Future<void> _accept(String text) async {
    if (_busy || text.trim().isEmpty) return;
    if (ref.read(companionSocialProvider).card == null) {
      setState(() => _scan = false);
      return;
    }
    setState(() => _busy = true);
    SocialPendingPair? pending;
    try {
      pending = await runPorchAction<SocialPendingPair?>(
        context,
        () => ref.read(companionSocialProvider.notifier).acceptInvite(text.trim()),
      );
    } finally {
      // A raw store error (the database busy) passes through: the sheet can
      // still be tried again.
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    setState(() => _sentTo = pending?.card.fishId ?? _sentTo);
  }

  Future<void> _dismiss({required bool close}) async {
    final fishId = _sentTo;
    if (fishId == null) return;
    await ref.read(companionSocialProvider.notifier).dismissPendingPair(fishId);
    if (!mounted) return;
    if (close) {
      Navigator.of(context).pop();
    } else {
      _paste.clear();
      setState(() {
        _sentTo = null;
        _scan = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(companionSocialProvider);
    // A rescan of a saved neighbor (repairing a reinstall) waits for their answer first.
    final pending = _pending(state);
    final paired = pending == null ? state.neighbors.where((n) => n.card.fishId == _sentTo).firstOrNull : null;
    final Widget body;
    if (paired != null) {
      body = _Paired(key: const ValueKey('paired'), neighbor: paired);
    } else if (pending != null) {
      body = _Sent(
        key: ValueKey(pending.refused == null ? 'waiting' : 'refused'),
        pair: pending,
        onClose: () => Navigator.of(context).pop(),
        onDismiss: ({required close}) => unawaited(_dismiss(close: close)),
      );
    } else if (widget.incoming case final link?) {
      body = _Incoming(busy: _busy, onPair: () => unawaited(_accept(link)));
    } else {
      body = Column(
        key: const ValueKey('start'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
            child: SegmentedPill<bool>(
              segments: [PillSegment(false, l10n.porchPairMine), PillSegment(true, l10n.porchPairScan)],
              selected: _scan,
              onChanged: (scan) => setState(() => _scan = scan),
            ),
          ),
          const SizedBox(height: 20),
          AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.standard),
            child: _scan
                ? _ScanPane(key: const ValueKey('scan'), paste: _paste, busy: _busy, onCode: _accept)
                : _CodePane(key: const ValueKey('code'), invite: _inviteOnce),
          ),
        ],
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                widget.incoming != null && paired == null && pending == null
                    ? l10n.porchPairIncoming
                    : l10n.porchPairTitle,
              ),
              AnimatedSize(
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.collapseCurve,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(duration: AppMotion.of(context, AppMotion.standard), child: body),
              ),
              const SizedBox(height: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodePane extends ConsumerStatefulWidget {
  const _CodePane({super.key, required this.invite});

  final Future<SocialInvite?> Function() invite;

  @override
  ConsumerState<_CodePane> createState() => _CodePaneState();
}

class _CodePaneState extends ConsumerState<_CodePane> {
  /// Neighbors from before the code went up: the code takes several friends,
  /// and the rest are listed under it as they arrive.
  late final Set<String> _before;

  @override
  void initState() {
    super.initState();
    _before = {for (final n in ref.read(companionSocialProvider).neighbors) n.card.fishId};
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final card = ref.watch(companionSocialProvider.select((s) => s.card));
    final arrived = ref.watch(
      companionSocialProvider.select(
        (s) => [
          for (final n in s.neighbors)
            if (!_before.contains(n.card.fishId)) n.card.fishName,
        ].join('、'),
      ),
    );
    if (card == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(kSheetGutter + 8, 8, kSheetGutter + 8, 8),
        child: Text(
          l10n.porchPairNeedsCard,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.55),
        ),
      );
    }
    return FutureBuilder<SocialInvite?>(
      future: widget.invite(),
      builder: (context, snap) {
        final invite = snap.data;
        final minutes = invite == null ? 0 : (invite.expiresAt.difference(DateTime.now()).inSeconds / 60).ceil();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Black on white whatever the theme: scanners read that best.
            Container(
              width: 228,
              height: 228,
              padding: const EdgeInsets.all(16),
              decoration: ShapeDecoration(
                color: Colors.white,
                shape: AppShape.outlined(porchHairline(context), radius: AppShape.lg, width: 0.75),
                shadows: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, 6)),
                ],
              ),
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.standard),
                child: invite == null
                    ? const SizedBox.expand()
                    : QrCodeView(
                        data: invite.link.toString(),
                        size: 196,
                        color: const Color(0xFF15171C),
                        semanticLabel: l10n.porchPairMine,
                      ),
              ),
            ),
            const SizedBox(height: 16),
            Text(card.fishName, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              invite == null ? ' ' : l10n.porchPairExpiry(minutes),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
            AnimatedSize(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.collapseCurve,
              child: arrived.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(kSheetGutter, 6, kSheetGutter, 0),
                      child: Text(
                        l10n.porchPairArrived(arrived),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: invite == null
                  ? null
                  : () {
                      unawaited(Clipboard.setData(ClipboardData(text: invite.link.toString())));
                      showBriefNotice(context, l10n.porchPairCopied);
                    },
              icon: const Icon(AppIcons.copy, size: 18),
              label: Text(l10n.porchPairCopy),
            ),
          ],
        );
      },
    );
  }
}

class _ScanPane extends ConsumerWidget {
  const _ScanPane({super.key, required this.paste, required this.busy, required this.onCode});

  final TextEditingController paste;
  final bool busy;
  final ValueChanged<String> onCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scanner = ref.watch(pairingScannerProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: AspectRatio(
                aspectRatio: 1,
                child: ClipRSuperellipse(borderRadius: AppShape.radiusLg, child: scanner(context, onCode)),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: paste,
                  textInputAction: TextInputAction.go,
                  onSubmitted: onCode,
                  decoration: InputDecoration(hintText: l10n.porchPairPasteHint),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(onPressed: busy ? null : () => onCode(paste.text), child: Text(l10n.porchPairPasteGo)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Incoming extends ConsumerWidget {
  const _Incoming({required this.busy, required this.onPair});

  final bool busy;
  final VoidCallback onPair;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    // Pairing hands over her outfit card, so she needs one first.
    final dressed = ref.watch(companionSocialProvider.select((s) => s.card != null));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            dressed ? l10n.porchPairIncomingBody : l10n.porchPairNeedsCardFirst,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.55),
          ),
          if (dressed) ...[
            const SizedBox(height: 18),
            FilledButton(onPressed: busy ? null : onPair, child: Text(l10n.porchPairPasteGo)),
          ],
        ],
      ),
    );
  }
}

/// Our request is out: waiting for their answer, or the reason they gave.
class _Sent extends StatelessWidget {
  const _Sent({super.key, required this.pair, required this.onClose, required this.onDismiss});

  final SocialPendingPair pair;
  final VoidCallback onClose;
  final void Function({required bool close}) onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final refused = pair.refused;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (refused == null) ...[const StatusDot(tone: StatusTone.busy, size: 6), const SizedBox(width: 8)],
              Flexible(
                child: Text(
                  refused == null ? l10n.porchPairWaiting(pair.card.fishName) : l10n.porchPairRefused,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            refused == null ? l10n.porchPairWaitingBody : pairRefusalText(l10n, refused),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary, height: 1.55),
          ),
          const SizedBox(height: 16),
          AnimatedOpacity(
            opacity: refused == null ? 1 : 0.55,
            duration: AppMotion.of(context, AppMotion.standard),
            child: OutfitCard(card: pair.card),
          ),
          const SizedBox(height: 18),
          if (refused == null)
            FilledButton(onPressed: onClose, child: Text(l10n.porchEditDone))
          else ...[
            FilledButton(onPressed: () => onDismiss(close: false), child: Text(l10n.porchPairScanAgain)),
            const SizedBox(height: 4),
            TextButton(onPressed: () => onDismiss(close: true), child: Text(l10n.porchPairGotIt)),
          ],
        ],
      ),
    );
  }
}

class _Paired extends StatelessWidget {
  const _Paired({super.key, required this.neighbor});

  final SocialNeighbor neighbor;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.porchPairDone(neighbor.card.fishName),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          OutfitCard(card: neighbor.card),
          const SizedBox(height: 18),
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.porchEditDone)),
        ],
      ),
    );
  }
}

// ── 邻居 ──────────────────────────────────────────────────────────────────────

Future<void> showNeighborSheet(BuildContext context, SocialNeighbor neighbor) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _NeighborSheet(fishId: neighbor.card.fishId));

class _NeighborSheet extends ConsumerWidget {
  const _NeighborSheet({required this.fishId});

  final String fishId;

  Future<void> _remove(BuildContext context, WidgetRef ref, SocialNeighbor neighbor) async {
    final l10n = context.l10n;
    final choice = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(l10n.porchNeighborRemoveBody(neighbor.card.fishName)),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.of(dialog).pop(true), child: Text(l10n.porchNeighborBlock)),
          TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(l10n.porchNeighborRemove)),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    final social = ref.read(companionSocialProvider.notifier);
    await runPorchAction(context, () => social.removeNeighbor(neighbor.card.fishId, block: choice));
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final state = ref.watch(companionSocialProvider);
    final neighbor = state.neighbors.where((n) => n.card.fishId == fishId).firstOrNull;
    if (neighbor == null) return const SizedBox.shrink();
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag());
    final meta = [
      l10n.porchNeighborSince(date.format(neighbor.pairedAt)),
      if (neighbor.lastVisitAt case final at?) l10n.porchNeighborLastVisit(date.format(at)),
    ].join(' · ');
    final here = state.outing?.neighbor.card.fishId == fishId;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutfitCard(card: neighbor.card),
            const SizedBox(height: 12),
            Text(
              meta,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
            const SizedBox(height: 18),
            Row(
              spacing: 10,
              children: [
                if (neighbor.card.island != null)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => openNeighborIsland(context, neighbor.card),
                      icon: const Icon(AppIcons.whaleIsland, size: 18),
                      label: Text(l10n.porchPostcardIsland, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                Expanded(
                  child: FilledButton(
                    onPressed: here || state.outing != null
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            unawaited(showVisitSendSheet(context, neighbor));
                          },
                    child: Text(here ? l10n.porchVisitingNow : l10n.porchVisit),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => porchAction(
                    context,
                    () => ref
                        .read(companionSocialProvider.notifier)
                        .setPinned(fishId, pinned: !neighbor.pinned),
                  ),
                  icon: Icon(neighbor.pinned ? AppIcons.pinActive : AppIcons.pin, size: 16),
                  label: Text(neighbor.pinned ? l10n.porchNeighborUnpin : l10n.porchNeighborPin),
                ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: colors.danger),
                  onPressed: () => unawaited(_remove(context, ref, neighbor)),
                  child: Text(l10n.porchNeighborRemove),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── 串门节奏 ──────────────────────────────────────────────────────────────────

String visitPaceLabel(L10n l10n, SocialPace pace) => switch (pace.pace) {
  VisitPace.manual => l10n.porchPaceManual,
  VisitPace.daily => l10n.porchPaceDaily,
  VisitPace.everyThreeDays => l10n.porchPaceEvery3,
  VisitPace.weekly => l10n.porchPaceWeekly,
  VisitPace.custom => l10n.porchPaceEveryDays(pace.customDays),
};

Future<void> showHostCapSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _HostCapSheet());

class _HostCapSheet extends ConsumerWidget {
  const _HostCapSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final cap = ref.watch(companionSocialProvider.select((s) => s.hostDailyCap));
    final social = ref.read(companionSocialProvider.notifier);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(l10n.porchHostCap),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
            child: SegmentedPill<int>(
              segments: [
                PillSegment(0, l10n.porchPaceCapNone),
                for (final n in const [3, 5, 10]) PillSegment(n, l10n.porchPaceCapTimes(n)),
              ],
              selected: cap ?? 0,
              onChanged: (n) => porchAction(context, () => social.setHostDailyCap(n == 0 ? null : n)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(kSheetGutter + 8, 14, kSheetGutter + 8, 20),
            child: Text(
              l10n.porchHostCapNote,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showPaceSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _PaceSheet());

class _PaceSheet extends ConsumerWidget {
  const _PaceSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final pace = ref.watch(companionSocialProvider.select((s) => s.pace));
    final social = ref.read(companionSocialProvider.notifier);
    void set(SocialPace next) => porchAction(context, () => social.setPace(next));
    SocialPace copy({VisitPace? mode, int? days, int? cap, bool noCap = false}) => SocialPace(
      pace: mode ?? pace.pace,
      customDays: days ?? pace.customDays,
      perNeighborDailyCap: noCap ? null : cap ?? pace.perNeighborDailyCap,
    );

    Widget option(VisitPace mode, String label, {Widget? extra}) {
      final selected = pace.pace == mode;
      return SettingsTile(
        title: label,
        tinted: false,
        chevron: false,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ?extra,
            SizedBox(
              width: 24,
              child: selected ? Icon(AppIcons.selected, size: 18, color: theme.colorScheme.primary) : null,
            ),
          ],
        ),
        onTap: () => set(copy(mode: mode)),
      );
    }

    final cap = pace.perNeighborDailyCap;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(l10n.porchPace),
            SheetSectionLabel(l10n.porchPaceAuto),
            SheetGroup(
              margin: const EdgeInsets.symmetric(horizontal: kSheetGutter),
              children: [
                option(VisitPace.manual, l10n.porchPaceManual),
                option(VisitPace.daily, l10n.porchPaceDaily),
                option(VisitPace.everyThreeDays, l10n.porchPaceEvery3),
                option(VisitPace.weekly, l10n.porchPaceWeekly),
                option(
                  VisitPace.custom,
                  pace.pace == VisitPace.custom ? l10n.porchPaceEveryDays(pace.customDays) : l10n.porchPaceCustom,
                  extra: pace.pace == VisitPace.custom
                      ? _Stepper(
                          onLess: pace.customDays > 2 ? () => set(copy(days: pace.customDays - 1)) : null,
                          onMore: pace.customDays < 30 ? () => set(copy(days: pace.customDays + 1)) : null,
                        )
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 18),
            SheetSectionLabel(l10n.porchPaceCap),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
              child: SegmentedPill<int>(
                segments: [
                  PillSegment(0, l10n.porchPaceCapNone),
                  for (final n in const [1, 2, 3]) PillSegment(n, l10n.porchPaceCapTimes(n)),
                ],
                selected: cap ?? 0,
                onChanged: (n) => set(n == 0 ? copy(noCap: true) : copy(cap: n)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter + 8, 14, kSheetGutter + 8, 20),
              child: Text(
                '${l10n.porchPaceNote}\n${l10n.porchVisitCost}',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.onLess, required this.onMore});

  final VoidCallback? onLess;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        onPressed: feelTap(onLess, Haptic.tick),
        icon: const Icon(AppIcons.decrement, size: 16),
        visualDensity: VisualDensity.compact,
      ),
      IconButton(
        onPressed: feelTap(onMore, Haptic.tick),
        icon: const Icon(AppIcons.increment, size: 16),
        visualDensity: VisualDensity.compact,
      ),
    ],
  );
}
