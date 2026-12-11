// 串门手账明信片: a small tile in the porch's mailbox, and the full card with
// its stamp, postmark, report, the souvenirs that changed hands and, folded
// away under a dashed line, the conversation itself.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../companion/social/social_models.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../common/pressable.dart';
import '../../common/scroll_edge_fade.dart';
import '../../theme/app_icons.dart';
import '../../theme/motion.dart';
import '../../theme/semantic_colors.dart';
import '../../theme/shapes.dart';
import '../../theme/typography.dart';
import 'porch_style.dart';
import 'social_glyphs.dart';

/// The other home in a postcard: where she went, or who came here.
SocialCard postcardOther(VisitPostcard p) => p.kind == PostcardKind.sent ? p.host : p.guest;

String postcardHeadline(L10n l10n, VisitPostcard p) => p.kind == PostcardKind.sent
    ? l10n.porchPostcardVisitedHome(p.guest.fishName, _home(p.host))
    : l10n.porchPostcardVisitedYou(p.guest.fishName);

String _home(SocialCard card) => card.ownerAlias.trim().isEmpty ? card.fishName : card.ownerAlias.trim();

String _stampDate(BuildContext context, DateTime at) =>
    DateFormat('yyyy.MM.dd', Localizations.localeOf(context).toLanguageTag()).format(at);

/// Paper with a hairline edge and, in light, the faint lift of a card on a desk.
class PostcardPaper extends StatelessWidget {
  const PostcardPaper({super.key, required this.child, this.padding = const EdgeInsets.all(20)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: porchPaper(context),
        shape: AppShape.outlined(porchHairline(context), radius: AppShape.lg, width: 0.75),
        shadows: dark
            ? const []
            : [
                BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 18, offset: const Offset(0, 6)),
                BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 3, offset: const Offset(0, 1)),
              ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// One postcard in the mailbox's row.
class PostcardTile extends StatelessWidget {
  const PostcardTile({super.key, required this.postcard, required this.onTap, this.width = 256});

  final VisitPostcard postcard;
  final VoidCallback onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final p = postcard;
    final title = p.kind == PostcardKind.sent
        ? l10n.porchPostcardWent(p.guest.fishName, _home(p.host))
        : l10n.porchPostcardCame(p.guest.fishName);
    return Pressable(
      onTap: onTap,
      semanticLabel: title,
      child: SizedBox(
        width: width,
        child: PostcardPaper(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (!p.read) ...[
                              DecoratedBox(
                                decoration: BoxDecoration(color: theme.colorScheme.primary, shape: BoxShape.circle),
                                child: const SizedBox.square(dimension: 6),
                              ),
                              const SizedBox(width: 7),
                            ],
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _stampDate(context, p.at),
                          style: AppType.mono(size: 10.5, color: colors.textTertiary, height: 1.3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IslandStamp(island: postcardOther(p).island, scale: 0.62, tilt: 0.05),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                p.report,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.55),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a postcard; reading it marks it read.
Future<void> showPostcardSheet(
  BuildContext context, {
  required VisitPostcard postcard,
  required void Function(SocialCard card) onVisitIsland,
  required void Function(SocialNeighbor neighbor) onVisitBack,
}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (_) => _PostcardSheet(postcardId: postcard.id, onVisitIsland: onVisitIsland, onVisitBack: onVisitBack),
);

class _PostcardSheet extends ConsumerStatefulWidget {
  const _PostcardSheet({required this.postcardId, required this.onVisitIsland, required this.onVisitBack});

  final String postcardId;
  final void Function(SocialCard card) onVisitIsland;
  final void Function(SocialNeighbor neighbor) onVisitBack;

  @override
  ConsumerState<_PostcardSheet> createState() => _PostcardSheetState();
}

class _PostcardSheetState extends ConsumerState<_PostcardSheet> {
  @override
  void initState() {
    super.initState();
    final social = ref.read(companionSocialProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => porchAction(context, () => social.markRead(widget.postcardId)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(companionSocialProvider);
    final p = state.postcards.where((p) => p.id == widget.postcardId).firstOrNull;
    if (p == null) return const SizedBox.shrink();
    final other = postcardOther(p);
    final neighbor = state.neighbors.where((n) => n.card.fishId == other.fishId).firstOrNull;
    final social = ref.read(companionSocialProvider.notifier);
    final keep = p.kept
        ? OutlinedButton.icon(
            onPressed: null,
            icon: const Icon(AppIcons.done, size: 18),
            label: Text(l10n.porchPostcardKept),
          )
        : (p.kind == PostcardKind.sent ? FilledButton.new : OutlinedButton.new)(
            onPressed: () => porchAction(context, () => social.keepPostcard(p.id)),
            child: Text(l10n.porchPostcardKeep),
          );
    final island = other.island == null
        ? null
        : OutlinedButton.icon(
            onPressed: () => widget.onVisitIsland(other),
            icon: const Icon(AppIcons.whaleIsland, size: 18),
            label: Text(l10n.porchPostcardIsland, maxLines: 1, overflow: TextOverflow.ellipsis),
          );
    final returnVisit = p.kind == PostcardKind.received && neighbor != null
        ? FilledButton(onPressed: () => widget.onVisitBack(neighbor), child: Text(l10n.porchPostcardReturn))
        : null;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 6),
            Flexible(
              child: ScrollEdgeFade(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: PostcardFace(postcard: p),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Row(
                    spacing: 10,
                    children: [
                      if (island != null) Expanded(child: island),
                      Expanded(child: keep),
                    ],
                  ),
                  ?returnVisit,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The written side of a postcard.
class PostcardFace extends StatefulWidget {
  const PostcardFace({super.key, required this.postcard, this.initiallyOpen = false});

  final VisitPostcard postcard;
  final bool initiallyOpen;

  @override
  State<PostcardFace> createState() => _PostcardFaceState();
}

class _PostcardFaceState extends State<PostcardFace> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final ink = porchInk(context);
    final p = widget.postcard;
    final other = postcardOther(p);
    final me = p.kind == PostcardKind.sent ? p.guest : p.host;
    final recipient = me.ownerAlias.trim();

    return PostcardPaper(
      padding: const EdgeInsets.fromLTRB(22, 22, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Headline on the left; stamp with its postmark across it on the right.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, right: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _stampDate(context, p.at),
                        style: AppType.mono(size: 11, color: colors.textTertiary, height: 1.2),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        postcardHeadline(l10n, p),
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.35),
                      ),
                    ],
                  ),
                ),
              ),
              // The postmark only crosses the stamp's lower corner, so the
              // number stays legible; both stay inside this block.
              SizedBox(
                width: 124,
                height: 104,
                child: Stack(
                  children: [
                    Positioned(right: 2, top: 0, child: IslandStamp(island: other.island, tilt: 0.06)),
                    Positioned(
                      left: 0,
                      top: 50,
                      child: Postmark(
                        ink: ink.withValues(alpha: ink.a * 0.85),
                        center: DateFormat('MM.dd').format(p.at),
                        label: l10n.porchPostmarkTown,
                        size: 54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(p.report, style: theme.textTheme.bodyLarge?.copyWith(height: 1.65, letterSpacing: 0.1)),
          if (p.guestGift.isNotEmpty || p.hostGift.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(l10n.porchPostcardGifts, style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary)),
            const SizedBox(height: 8),
            Align(alignment: AlignmentDirectional.centerStart, child: _GiftSwap(p.guestGift, p.hostGift)),
          ],
          if (recipient.isNotEmpty) ...[
            const SizedBox(height: 20),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FractionallySizedBox(
                widthFactor: 0.56,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: ink, width: 0.75)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      children: [
                        Text(l10n.porchPostcardTo, style: AppType.mono(size: 10.5, color: ink, height: 1.2)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            recipient,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (p.transcript.isNotEmpty) ...[
            const SizedBox(height: 18),
            const DashedRule(),
            Pressable(
              onTap: () => setState(() => _open = !_open),
              haptic: false,
              scale: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _open ? l10n.porchPostcardTranscriptHide : l10n.porchPostcardTranscript(p.transcript.length),
                        style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.25 : 0,
                      duration: AppMotion.of(context, AppMotion.quick),
                      child: Icon(AppIcons.disclosure, size: 14, color: colors.textTertiary),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: AppMotion.of(context, AppMotion.collapse),
              curve: AppMotion.collapseCurve,
              alignment: Alignment.topCenter,
              child: _open
                  ? VisitTranscript(lines: p.transcript, guestName: p.guest.fishName, hostName: p.host.fishName)
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ],
      ),
    );
  }
}

class _GiftSwap extends StatelessWidget {
  const _GiftSwap(this.given, this.received);

  final String given;
  final String received;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.colorScheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.1 : 0.06),
        shape: StadiumBorder(side: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.22), width: 0.75)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(given, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Icon(AppIcons.swap, size: 14, color: theme.colorScheme.primary.withValues(alpha: 0.8)),
            ),
            Flexible(
              child: Text(received, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}

/// A visit's lines as two sides of a chat: hers on one side, the neighbor's on the other.
class VisitTranscript extends StatelessWidget {
  const VisitTranscript({
    super.key,
    required this.lines,
    required this.guestName,
    required this.hostName,
    this.arriving = false,
  });

  final List<VisitLine> lines;
  final String guestName;
  final String hostName;

  /// Lines still coming in: each new one rises into place as it arrives.
  final bool arriving;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    Widget lineAt(int i) {
      final line = lines[i];
      final guest = line.speaker == VisitSpeaker.guest;
      final side = guest ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (i == 0 || lines[i - 1].speaker != line.speaker)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10, bottom: 4),
              child: Text(
                guest ? guestName : hostName,
                textAlign: guest ? TextAlign.start : TextAlign.end,
                style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
              ),
            )
          else
            const SizedBox(height: 4),
          Align(
            alignment: side,
            child: FractionallySizedBox(
              widthFactor: 0.82,
              alignment: side,
              child: Align(
                alignment: side,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: guest
                        ? scheme.primary.withValues(alpha: dark ? 0.14 : 0.08)
                        : scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.045),
                    shape: AppShape.bubble,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Text(line.text, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lines.length; i++)
            arriving ? _Arrival(key: ValueKey(i), child: lineAt(i)) : lineAt(i),
        ],
      ),
    );
  }
}

/// One line coming in: it fades up into place the first time it's built.
class _Arrival extends StatefulWidget {
  const _Arrival({super.key, required this.child});

  final Widget child;

  @override
  State<_Arrival> createState() => _ArrivalState();
}

class _ArrivalState extends State<_Arrival> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  late final _curve = CurvedAnimation(parent: _controller, curve: AppMotion.enter);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isDismissed) {
      _controller.duration = AppMotion.of(context, AppMotion.emphasized);
      unawaited(_controller.forward());
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curve,
    child: AnimatedBuilder(
      animation: _curve,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, (1 - _curve.value) * AppMotion.rise), child: child),
      child: widget.child,
    ),
  );
}
