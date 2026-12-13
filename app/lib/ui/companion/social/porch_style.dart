// What every page of the porch shares: the paper a postcard is printed on,
// the ink its marks are drawn in, the little island stamp, a neighbor's
// round initial, and how a failed action is said.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../companion/social/social_models.dart';
import '../../../l10n/l10n.dart';
import '../../common/brief_notice.dart';
import '../../theme/semantic_colors.dart';
import '../../theme/surfaces.dart';
import '../../theme/typography.dart';
import 'social_glyphs.dart';

/// A postcard's paper: the theme's lightest surface in light, a soft raised
/// grey in dark, tinted a breath toward the accent so it belongs to the room.
Color porchPaper(BuildContext context) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return theme.brightness == Brightness.dark
      ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.05), scheme.surfaceContainerHigh)
      : Color.alphaBlend(scheme.primary.withValues(alpha: 0.025), scheme.surfaceContainerLowest);
}

/// Postage ink: stamps, postmarks and ruled lines.
Color porchInk(BuildContext context) {
  final theme = Theme.of(context);
  return theme.colorScheme.onSurfaceVariant.withValues(alpha: theme.brightness == Brightness.dark ? 0.62 : 0.56);
}

/// The hairline every porch card is edged with.
Color porchHairline(BuildContext context) => DshSurfaces.of(context).card.hairline;

String porchSerial(int serialNo) => serialNo.toString().padLeft(5, '0');

/// The card's stamp: a numbered island for Star holders, VISITOR otherwise.
class IslandStamp extends StatelessWidget {
  const IslandStamp({super.key, required this.island, this.scale = 1, this.tilt = 0});

  final SocialIsland? island;
  final double scale;
  final double tilt;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ink = porchInk(context);
    final island = this.island;
    final label = island == null ? l10n.porchStampVisitor : l10n.porchStampSerial(porchSerial(island.serialNo));
    return PostageStamp(
      ink: ink,
      paper: porchPaper(context),
      tilt: tilt,
      child: SizedBox(
        width: 46 * scale,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StampEmblem(island: island != null, color: ink, size: 18 * scale),
            SizedBox(height: 5 * scale),
            FittedBox(
              child: Text(
                label,
                maxLines: 1,
                style: AppType.mono(size: 8.5 * scale, weight: FontWeight.w500, color: ink, height: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The one-line form of [IslandStamp] for a neighbor's row: ✦ 00042.
class IslandSerialMark extends StatelessWidget {
  const IslandSerialMark(this.serialNo, {super.key});

  final int serialNo;

  @override
  Widget build(BuildContext context) {
    final ink = porchInk(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: ink, width: 0.75),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 2.5, 6, 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StampEmblem(island: true, color: ink, size: 9),
            const SizedBox(width: 4),
            Text(porchSerial(serialNo), style: AppType.mono(size: 10, color: ink, height: 1)),
          ],
        ),
      ),
    );
  }
}

/// A four-point star for an island, three swells for a visitor.
class StampEmblem extends StatelessWidget {
  const StampEmblem({super.key, required this.island, required this.color, this.size = 16});

  final bool island;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _EmblemPainter(island, color));
}

class _EmblemPainter extends CustomPainter {
  _EmblemPainter(this.island, this.color);

  final bool island;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    if (island) {
      final c = Offset(s / 2, s / 2);
      final r = s / 2;
      const waist = 0.22;
      final star = Path()..moveTo(c.dx, c.dy - r);
      for (var i = 1; i < 8; i++) {
        final angle = -math.pi / 2 + i * math.pi / 4;
        final d = i.isOdd ? r * waist : r;
        star.lineTo(c.dx + d * math.cos(angle), c.dy + d * math.sin(angle));
      }
      canvas.drawPath(star..close(), Paint()..color = color);
      return;
    }
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s / 14
      ..strokeCap = StrokeCap.round;
    for (var row = 0; row < 3; row++) {
      final y = s * (0.3 + row * 0.2);
      final wave = Path()..moveTo(s * 0.1, y);
      for (var k = 0; k < 2; k++) {
        final x = s * (0.1 + k * 0.4);
        wave.quadraticBezierTo(x + s * 0.1, y - s * 0.08, x + s * 0.2, y);
        wave.quadraticBezierTo(x + s * 0.3, y + s * 0.08, x + s * 0.4, y);
      }
      canvas.drawPath(wave, line);
    }
  }

  @override
  bool shouldRepaint(_EmblemPainter old) => old.island != island || old.color != color;
}

/// A neighbor's companion as a soft round initial, coloured by who they are.
class NeighborAvatar extends StatelessWidget {
  const NeighborAvatar({super.key, required this.card, this.size = 40});

  final SocialCard card;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tone = colors.identity[DshColors.identityIndex(card.fishId, colors.identity.length)];
    final name = card.fishName.trim();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tone.withValues(alpha: dark ? 0.3 : 0.2),
      ),
      child: Text(
        name.isEmpty ? '·' : name.characters.first,
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w600,
          height: 1,
          color: dark ? Color.lerp(tone, Colors.white, 0.35) : Color.lerp(tone, Colors.black, 0.35),
        ),
      ),
    );
  }
}

/// A row of short dashes: where a postcard would be perforated or folded.
class DashedRule extends StatelessWidget {
  const DashedRule({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.fromHeight(1),
    painter: _DashPainter(color ?? porchInk(context).withValues(alpha: 0.5)),
  );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.75;
    const dash = 4.0;
    const gap = 3.5;
    for (var x = 0.0; x < size.width; x += dash + gap) {
      canvas.drawLine(Offset(x, 0.5), Offset(math.min(x + dash, size.width), 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

String visitGiftLabel(L10n l10n, VisitGift gift) => switch (gift) {
  VisitGift.tea => l10n.porchGiftTea,
  VisitGift.pebble => l10n.porchGiftPebble,
  VisitGift.bookmark => l10n.porchGiftBookmark,
  VisitGift.shell => l10n.porchGiftShell,
  VisitGift.none => l10n.porchGiftNone,
};

String socialFailureText(L10n l10n, SocialFailure failure) => switch (failure) {
  SocialFailure.offline => l10n.porchFailOffline,
  SocialFailure.inviteInvalid => l10n.porchFailInviteInvalid,
  SocialFailure.inviteExpired => l10n.porchFailInviteExpired,
  SocialFailure.inviteUsed => l10n.porchFailInviteUsed,
  SocialFailure.alreadyNeighbors => l10n.porchFailAlreadyNeighbors,
  SocialFailure.ownInvite => l10n.porchFailOwnInvite,
  SocialFailure.privateText => l10n.porchFailPrivateText,
  SocialFailure.dailyCapReached => l10n.porchFailDailyCap,
  SocialFailure.outingUnderway => l10n.porchFailOuting,
  SocialFailure.neighborGone => l10n.porchFailNeighborGone,
  SocialFailure.noModel => l10n.porchFailNoModel,
  SocialFailure.rateLimited => l10n.porchFailRateLimited,
  SocialFailure.visitFailed => l10n.porchFailVisit,
  SocialFailure.draftFailed => l10n.porchFailDraft,
};

/// Why a friend's companion turned a pairing request down.
String pairRefusalText(L10n l10n, SocialFailure failure) => switch (failure) {
  SocialFailure.inviteExpired => l10n.porchFailInviteExpired,
  SocialFailure.inviteUsed => l10n.porchFailInviteUsed,
  _ => l10n.porchPairRefusedInvalid,
};

void showSocialFailure(BuildContext context, SocialFailure failure) =>
    showBriefNotice(context, socialFailureText(context.l10n, failure));

/// Runs a porch action; a [SocialException] becomes a brief notice and null.
Future<T?> runPorchAction<T>(BuildContext context, Future<T> Function() action) async {
  try {
    return await action();
  } on SocialException catch (e) {
    if (context.mounted) showSocialFailure(context, e.failure);
    return null;
  }
}

/// Fire-and-forget form of [runPorchAction] for buttons.
void porchAction(BuildContext context, Future<void> Function() action) => unawaited(runPorchAction(context, action));
