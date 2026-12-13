// Her outfit card (外出名片): exactly what a neighbor sees, laid out like a
// calling card. The porch shows it for confirming a draft, the neighbor sheet
// shows a neighbor's. Tapping a line of one's own opens a one-field editor.

import 'package:flutter/material.dart';

import '../../../companion/social/social_models.dart';
import '../../../companion/social/social_public_text.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../common/pressable.dart';
import '../../common/text_shimmer.dart';
import '../../theme/app_icons.dart';
import '../../theme/glass.dart';
import '../../theme/semantic_colors.dart';
import '../../theme/shapes.dart';
import '../../theme/surfaces.dart';
import 'porch_style.dart';

enum OutfitField { fishName, ownerAlias, persona, tags, greeting }

class OutfitCard extends StatelessWidget {
  const OutfitCard({super.key, required this.card, this.onEdit, this.drafting = false});

  final SocialCard card;

  /// Set for her own card: each line becomes a tap target.
  final ValueChanged<OutfitField>? onEdit;

  /// While a new draft is being written: the lines she hasn't chosen yet shimmer.
  final bool drafting;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final owner = card.ownerAlias.trim();
    final handle = card.githubLogin;
    final ownerLine = [
      if (owner.isNotEmpty) l10n.porchCardOwnerLine(owner),
      if (handle != null) '@$handle',
    ].join(' · ');

    Widget field(OutfitField which, Widget child) => onEdit == null || drafting
        ? child
        : Pressable(onTap: () => onEdit!(which), scale: 0.99, haptic: false, child: child);

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(22, 22, 18, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      field(
                        OutfitField.fishName,
                        Text(
                          card.fishName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                        ),
                      ),
                      if (ownerLine.isNotEmpty || onEdit != null) ...[
                        const SizedBox(height: 6),
                        field(
                          OutfitField.ownerAlias,
                          Text(
                            ownerLine.isEmpty ? l10n.porchEditOwner : ownerLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IslandStamp(island: card.island, tilt: 0.045),
            ],
          ),
          const SizedBox(height: 18),
          if (drafting)
            TextShimmer(
              l10n.porchCardDrafting,
              maxLines: 2,
              active: true,
              style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant, height: 1.6),
            )
          else
            field(
              OutfitField.persona,
              card.publicPersona.isEmpty && onEdit != null
                  ? _AddField(l10n.porchEditPersona)
                  : Text(card.publicPersona, style: theme.textTheme.bodyLarge?.copyWith(height: 1.6, letterSpacing: 0.1)),
            ),
          if (!drafting && (card.tags.isNotEmpty || onEdit != null)) ...[
            const SizedBox(height: 14),
            field(
              OutfitField.tags,
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (card.tags.isEmpty) _AddField(l10n.porchEditTags),
                  for (final tag in card.tags) _Tag(tag),
                ],
              ),
            ),
          ],
          if (!drafting && (card.greetingLine.isNotEmpty || onEdit != null)) ...[
            const SizedBox(height: 18),
            const DashedRule(),
            const SizedBox(height: 14),
            field(
              OutfitField.greeting,
              card.greetingLine.isEmpty
                  ? _AddField(l10n.porchEditGreeting)
                  : Text(
                      '“${card.greetingLine}”',
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// An empty line of her own card: a faint way in, not something on the card.
class _AddField extends StatelessWidget {
  const _AddField(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final color = DshColors.of(context).textTertiary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.add, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: StadiumBorder(side: BorderSide(color: theme.colorScheme.onSurface.withValues(alpha: 0.16), width: 0.75)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(text, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
    );
  }
}

/// The change to one line of a card, applied to whichever card is current
/// when it is saved: another line edited meanwhile stays as it was edited.
typedef OutfitEdit = SocialCard Function(SocialCard card);

/// One line of the card, edited on its own. Returns that change, or null when
/// put away.
Future<OutfitEdit?> showOutfitFieldEditor(BuildContext context, SocialCard card, OutfitField field) =>
    showAppSheet<OutfitEdit>(
      context,
      isScrollControlled: true,
      builder: (_) => _FieldEditor(card: card, field: field),
    );

class _FieldEditor extends StatefulWidget {
  const _FieldEditor({required this.card, required this.field});

  final SocialCard card;
  final OutfitField field;

  @override
  State<_FieldEditor> createState() => _FieldEditorState();
}

class _FieldEditorState extends State<_FieldEditor> {
  late final _text = TextEditingController(
    text: switch (widget.field) {
      OutfitField.fishName => widget.card.fishName,
      OutfitField.ownerAlias => widget.card.ownerAlias,
      OutfitField.persona => widget.card.publicPersona,
      OutfitField.tags => widget.card.tags.join(' '),
      OutfitField.greeting => widget.card.greetingLine,
    },
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// The card counts code points, so an emoji with a skin tone is two.
  int get _budget => switch (widget.field) {
    OutfitField.fishName || OutfitField.ownerAlias => 24,
    OutfitField.persona => 60,
    OutfitField.tags => 40,
    OutfitField.greeting => 30,
  };

  bool get _over => _text.text.runes.length > _budget;

  void _done() {
    // Text over the budget stays as typed; it just can't go on the card yet.
    if (_over) return;
    final value = _text.text.trim();
    Navigator.of(context).pop<OutfitEdit>(switch (widget.field) {
      OutfitField.fishName => (card) => value.isEmpty ? card : card.copyWith(fishName: value),
      OutfitField.ownerAlias => (card) => card.copyWith(ownerAlias: value),
      OutfitField.persona => (card) => card.copyWith(publicPersona: value),
      OutfitField.tags => (card) => card.copyWith(
        tags: value
            .split(RegExp(r'[\s,，、]+'))
            // A clipped address or number no longer looks private: only public
            // tags are clipped, the rest go whole to the publish check.
            .map((tag) => socialPublicText(tag) == tag ? _runePrefix(tag, 12) : tag)
            .where((t) => t.isNotEmpty)
            .take(3)
            .toList(),
      ),
      OutfitField.greeting => (card) => card.copyWith(greetingLine: value),
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (title, lines) = switch (widget.field) {
      OutfitField.fishName => (l10n.porchEditName, 1),
      OutfitField.ownerAlias => (l10n.porchEditOwner, 1),
      OutfitField.persona => (l10n.porchEditPersona, 3),
      OutfitField.tags => (l10n.porchEditTags, 1),
      OutfitField.greeting => (l10n.porchEditGreeting, 2),
    };
    final over = _over;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(title),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 0),
              child: TextField(
                controller: _text,
                autofocus: true,
                minLines: 1,
                maxLines: lines,
                textInputAction: lines == 1 ? TextInputAction.done : TextInputAction.newline,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _done(),
                buildCounter: (context, {required currentLength, required isFocused, maxLength}) => Text(
                  '${_text.text.runes.length}/$_budget',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: over ? Theme.of(context).colorScheme.error : DshColors.of(context).textTertiary,
                  ),
                ),
                decoration: InputDecoration(hintText: widget.field == OutfitField.tags ? l10n.porchEditTagsHint : null),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 8, kSheetGutter, 16),
              child: FilledButton(onPressed: over ? null : _done, child: Text(l10n.porchEditDone)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The longest whole-character prefix within a card field's budget, which the
/// card counts in code points: an emoji with a skin tone is two.
String _runePrefix(String text, int max) {
  var runes = 0;
  return text.characters.takeWhile((c) => (runes += c.runes.length) <= max).string;
}

/// Her card with the porch's actions under it, in whichever state it is in.
class OutfitCardSection extends StatelessWidget {
  const OutfitCardSection({
    super.key,
    required this.card,
    required this.draft,
    required this.drafting,
    required this.base,
    required this.onRedraft,
    required this.onWear,
    required this.onEdit,
    required this.onShowCode,
  });

  /// The card neighbors see now, and a draft waiting to replace it.
  final SocialCard? card;
  final SocialCard? draft;
  final bool drafting;

  /// What is already known of her (name, owner, island) for the shimmer
  /// placeholder before the first draft arrives.
  final SocialCard base;
  final VoidCallback onRedraft;
  final ValueChanged<SocialCard> onWear;
  final void Function(SocialCard card, OutfitField field) onEdit;
  final VoidCallback onShowCode;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final draft = this.draft;
    final shown = draft ?? card;

    final Widget actions;
    if (shown == null && !drafting) {
      // The first draft failed or never started: say what it is, and offer it.
      return GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(base.fishName, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(
              l10n.porchCardStartBody,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.55),
            ),
            const SizedBox(height: 18),
            FilledButton(onPressed: onRedraft, child: Text(l10n.porchCardStart)),
          ],
        ),
      );
    } else if (draft != null || drafting) {
      actions = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.porchCardTapToEdit,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton(onPressed: drafting ? null : onRedraft, child: Text(l10n.porchCardRedraft)),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: FilledButton(
                  onPressed: drafting || draft == null ? null : () => onWear(draft),
                  child: Text(l10n.porchCardWear),
                ),
              ),
            ],
          ),
        ],
      );
    } else {
      actions = Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton.icon(
            onPressed: onShowCode,
            icon: const Icon(AppIcons.qrCode, size: 18),
            label: Text(l10n.porchCardShowCode),
          ),
          const SizedBox(width: 4),
          TextButton(onPressed: onRedraft, child: Text(l10n.porchCardRedraft)),
        ],
      );
    }

    final current = shown ?? base;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          child: OutfitCard(
            key: ValueKey((identityHashCode(current), drafting)),
            card: current,
            drafting: drafting,
            onEdit: (field) => onEdit(current, field),
          ),
        ),
        const SizedBox(height: 14),
        actions,
      ],
    );
  }
}
