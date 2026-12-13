// 门廊: the companion room's page for the world outside her door. Her outfit
// card, the postcards neighbors' companions left, the neighbors themselves,
// and how often she goes out. Quiet by design: nothing here asks for
// attention except a new postcard's dot.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../companion/social/social_models.dart';
import '../../../l10n/l10n.dart';
import '../../common/brief_notice.dart';
import '../../common/fade_in.dart';
import '../../common/pressable.dart';
import '../../common/status_chip.dart';
import '../../files/workspace_browser.dart' show WorkspaceSearchField;
import '../../settings/settings_widgets.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/glass.dart';
import '../../theme/motion.dart';
import '../../theme/semantic_colors.dart';
import '../../theme/shapes.dart';
import '../../theme/surfaces.dart';
import 'outfit_card.dart';
import 'porch_sheets.dart';
import 'porch_style.dart';
import 'postcard.dart';

class PorchPage extends ConsumerStatefulWidget {
  const PorchPage({super.key, required this.herName});

  /// Her name as the room shows it, for the card before its first draft.
  final String herName;

  @override
  ConsumerState<PorchPage> createState() => _PorchPageState();
}

/// From this many neighbors on, the list gets a search field.
const _searchFrom = 6;

class _PorchPageState extends ConsumerState<PorchPage> {
  bool _askedForDraft = false;
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(SocialCard card) {
    final query = _query.trim().toLowerCase();
    return query.isEmpty ||
        [
          card.fishName,
          card.ownerAlias,
          ?card.githubLogin,
          card.publicPersona,
          ...card.tags,
        ].any((text) => text.toLowerCase().contains(query));
  }

  Future<void> _togglePin(SocialNeighbor neighbor) async {
    final l10n = context.l10n;
    final id = neighbor.card.fishId;
    await runPorchAction(context, () => ref.read(companionSocialProvider.notifier).setPinned(id, pinned: !neighbor.pinned));
    if (!mounted) return;
    // A companion switch can cancel the write: say only what the list now shows.
    final after = ref.read(companionSocialProvider).neighbors.where((n) => n.card.fishId == id).firstOrNull;
    if (after == null || after.pinned == neighbor.pinned) return;
    showBriefNotice(context, after.pinned ? l10n.porchNeighborPinned : l10n.porchNeighborUnpinned);
  }

  /// Edits to a draft stay on this page until「就穿这件出门」; a new draft
  /// from the controller replaces them.
  SocialCard? _editedDraft;
  SocialCard? _editedFrom;

  /// The card already out, as last edited here: shown, and built on by the
  /// next edit, until the controller has published it.
  SocialCard? _publishing;
  // The last edit that couldn't go out for want of a connection.
  SocialCard? _unsent;

  /// First visit to the porch: she drafts her outfit card unasked, so the
  /// owner only ever reads and confirms.
  void _draftOnFirstVisit(CompanionSocialState state) {
    if (_askedForDraft || !state.ready || state.card != null || state.draft != null || state.drafting) return;
    _askedForDraft = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) porchAction(context, ref.read(companionSocialProvider.notifier).draftCard);
    });
  }

  Future<void> _edit(SocialCard card, OutfitField field) async {
    // The draft the edit starts from (none, for the card already out): a
    // draft that lands while the editor is open wins, and this edit is
    // dropped rather than put on it or published over it.
    final from = ref.read(companionSocialProvider).draft;
    final edit = await showOutfitFieldEditor(context, card, field);
    if (edit == null || !mounted) return;
    final state = ref.read(companionSocialProvider);
    if (!identical(state.draft, from)) return;
    if (from != null) {
      setState(() {
        _editedDraft = edit(card);
        _editedFrom = from;
      });
      return;
    }
    // The card already out is updated at once, on top of an edit still going out.
    final edited = edit(_publishing ?? state.card ?? card);
    setState(() => _publishing = edited);
    var sent = false, offline = false;
    try {
      await runPorchAction(context, () async {
        try {
          await ref.read(companionSocialProvider.notifier).publishCard(edited);
          sent = true;
        } on SocialException catch (e) {
          offline = e.failure == SocialFailure.offline;
          rethrow;
        }
      });
    } finally {
      // Sent: the stored card shows again. Offline: the edit stays for the
      // next try. Rejected: back to the last edit waiting on a connection, if
      // any, so a bad field doesn't ride along with later edits.
      if (offline) {
        _unsent = edited;
      } else {
        if (sent) _unsent = null;
        if (mounted && identical(_publishing, edited)) setState(() => _publishing = sent ? null : _unsent);
      }
    }
  }

  void _openPostcard(VisitPostcard postcard) => unawaited(
    showPostcardSheet(
      context,
      postcard: postcard,
      onVisitIsland: (card) => openNeighborIsland(context, card),
      onVisitBack: (neighbor) {
        Navigator.of(context).pop();
        unawaited(showVisitSendSheet(context, neighbor));
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(companionSocialProvider);
    final social = ref.read(companionSocialProvider.notifier);
    _draftOnFirstVisit(state);
    final base = SocialCard(fishId: '', fishName: widget.herName, ownerAlias: '');
    // The store keeps an unchanged draft the same object (a new postcard
    // doesn't drop the owner's edits); a redraft is a new one.
    final draft = state.draft != null && identical(state.draft, _editedFrom) ? _editedDraft : state.draft;

    final neighbors = state.neighbors.where((n) => _matches(n.card));
    final pendingPairs = state.pendingPairs.where((p) => _matches(p.card));

    final sections = <Widget>[
      if (state.hasRetryableVisits)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: _StalledVisit(onRetry: () => porchAction(context, social.retryVisit)),
        ),
      if (state.outing case final outing? when outing.visitId != null)
        _Section(
          title: l10n.porchVisitNow,
          note: l10n.porchAwayStatus(
            outing.neighbor.card.ownerAlias.trim().isEmpty
                ? outing.neighbor.card.fishName
                : outing.neighbor.card.ownerAlias,
          ),
          child: _LiveVisit(
            outing: outing,
            herName: state.card?.fishName ?? widget.herName,
            stalled: state.hasRetryableVisits,
          ),
        ),
      _Section(
        title: l10n.porchCardSection,
        // A change the relay hasn't taken yet goes out on the next sync.
        note: state.hostingPending && state.card != null && !state.hidden ? l10n.porchCardPending : l10n.porchCardHint,
        child: OutfitCardSection(
          card: state.card == null ? null : _publishing ?? state.card,
          draft: draft,
          drafting: state.drafting,
          base: base,
          onRedraft: () => porchAction(context, social.draftCard),
          onWear: (card) {
            // A new outfit replaces an edit that never went out.
            setState(() => _publishing = _unsent = null);
            porchAction(context, () => social.publishCard(card));
          },
          onEdit: (card, field) => unawaited(_edit(card, field)),
          onShowCode: () => unawaited(showPairSheet(context)),
        ),
      ),
      _Section(
        title: l10n.porchInbox,
        trailing: state.postcards.length > 3
            ? TextButton(
                onPressed: () => unawaited(
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => _JournalPage(onOpen: _openPostcard))),
                ),
                child: Text(l10n.porchInboxAll(state.postcards.length)),
              )
            : null,
        bleed: true,
        child: state.postcards.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _QuietNote(icon: AppIcons.postcards, text: l10n.porchInboxEmpty),
              )
            : SizedBox(
                height: 158,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
                  clipBehavior: Clip.none,
                  itemCount: state.postcards.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, i) =>
                      PostcardTile(postcard: state.postcards[i], onTap: () => _openPostcard(state.postcards[i])),
                ),
              ),
      ),
      SettingsSection(
        title: l10n.porchNeighbors,
        children: [
          if (state.neighbors.length >= _searchFrom || _query.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: WorkspaceSearchField(
                controller: _search,
                hint: l10n.porchNeighborSearch,
                onChanged: (query) => setState(() => _query = query),
                onClear: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
            ),
          if (state.neighbors.isEmpty && state.pendingPairs.isEmpty)
            _NeighborsNote(l10n.porchNeighborsEmpty)
          else if (neighbors.isEmpty && pendingPairs.isEmpty)
            _NeighborsNote(l10n.porchNeighborSearchEmpty(_query.trim())),
          for (final neighbor in neighbors)
            _NeighborRow(
              neighbor: neighbor,
              here: state.outing?.neighbor.card.fishId == neighbor.card.fishId,
              canVisit: state.outing == null,
              onOpen: () => unawaited(showNeighborSheet(context, neighbor)),
              onVisit: () => unawaited(showVisitSendSheet(context, neighbor)),
              onPin: () => unawaited(_togglePin(neighbor)),
            ),
          for (final pair in pendingPairs)
            _PendingRow(
              key: ValueKey(pair.card.fishId),
              pair: pair,
              onDismiss: () => porchAction(context, () => social.dismissPendingPair(pair.card.fishId)),
            ),
          SettingsTile(
            icon: AppIcons.addMember,
            title: l10n.porchPair,
            tint: 3,
            onTap: () => unawaited(showPairSheet(context, scan: state.card != null)),
          ),
        ],
      ),
      SettingsSection(
        title: l10n.porchSettings,
        footer: Text(l10n.porchVisitCost),
        children: [
          SettingsTile(
            icon: AppIcons.porch,
            title: l10n.porchPace,
            tint: 5,
            value: Text(visitPaceLabel(l10n, state.pace)),
            onTap: () => unawaited(showPaceSheet(context)),
          ),
          SettingsSwitchTile(
            icon: AppIcons.chat,
            title: l10n.porchReceiveGuests,
            subtitle: l10n.porchReceiveGuestsHint,
            tint: 4,
            value: state.receiveGuests,
            onChanged: (on) => porchAction(context, () => social.setReceiveGuests(on)),
          ),
          if (state.receiveGuests)
            SettingsTile(
              icon: AppIcons.calendar,
              title: l10n.porchHostCap,
              tint: 4,
              value: Text(switch (state.hostDailyCap) {
                null => l10n.porchPaceCapNone,
                final cap => l10n.porchPaceCapTimes(cap),
              }),
              onTap: () => unawaited(showHostCapSheet(context)),
            ),
          SettingsSwitchTile(
            icon: AppIcons.companionRoom,
            title: l10n.porchShareMemories,
            subtitle: l10n.porchShareMemoriesHint,
            tint: 1,
            value: state.shareVisitMemories,
            onChanged: (on) => porchAction(context, () => social.setShareVisitMemories(on)),
          ),
          SettingsSwitchTile(
            icon: AppIcons.community,
            title: l10n.porchSharePulse,
            subtitle: l10n.porchSharePulseHint,
            tint: 2,
            value: state.sharePulse,
            onChanged: state.hidden ? null : (on) => porchAction(context, () => social.setSharePulse(on)),
          ),
          SettingsSwitchTile(
            icon: AppIcons.hideSecret,
            title: l10n.porchHidden,
            subtitle: l10n.porchHiddenHint,
            tint: 6,
            value: state.hidden,
            onChanged: (on) => porchAction(context, () => social.setHidden(on)),
          ),
        ],
      ),
    ];

    return AppPage(
      title: l10n.porchTitle,
      subtitle: _PulseLine(hidden: state.hidden),
      slivers: [SliverList.list(children: FadeInList.wrap(sections))],
    );
  }
}

/// Under the title: how many companions are about right now. Says nothing
/// at all when the count can't be had, except while diving.
class _PulseLine extends ConsumerWidget {
  const _PulseLine({required this.hidden});

  final bool hidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final pulse = ref.watch(oceanPulseProvider).value;
    final (tone, text) = switch (pulse) {
      _ when hidden => (StatusTone.idle, l10n.porchPulseHidden),
      final pulse? => (StatusTone.ok, l10n.porchPulse(pulse.online, pulse.today)),
      null => (null, null),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      child: text == null
          ? const SizedBox(key: ValueKey('none'), height: 0)
          : Row(
              key: ValueKey(text),
              children: [
                StatusDot(tone: tone!, size: 6),
                const SizedBox(width: 8),
                Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
            ),
    );
  }
}

/// A titled block that isn't a settings card: the same title, edges and gaps.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.note, this.trailing, this.bleed = false});

  final String title;
  final String? note;
  final Widget? trailing;

  /// The child runs to the screen's edges (a sideways row of postcards).
  final bool bleed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(24, 0, trailing == null ? 24 : 12, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Semantics(header: true, child: Text(title, style: SettingsSection.titleStyle(context))),
                if (note case final note?) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                    ),
                  ),
                ] else
                  const Spacer(),
                ?trailing,
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: bleed ? 0 : 16),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// Her trip as it happens: the lines so far, and whose turn it is.
class _LiveVisit extends StatelessWidget {
  const _LiveVisit({required this.outing, required this.herName, required this.stalled});

  final SocialOuting outing;
  final String herName;
  final bool stalled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final host = outing.neighbor.card.fishName;
    final lines = outing.transcript;
    final (status, theirs) = switch (lines.length) {
      4 => (l10n.porchVisitJournal(herName), false),
      _ when outing.waitingForReply => (l10n.porchVisitWaiting(host), true),
      _ => (l10n.porchVisitThinking(herName), false),
    };
    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: AnimatedSize(
        duration: AppMotion.of(context, AppMotion.collapse),
        curve: AppMotion.collapseCurve,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VisitTranscript(lines: lines, guestName: herName, hostName: host, arriving: true),
            if (!stalled)
              Padding(
                padding: EdgeInsets.only(top: lines.isEmpty ? 0 : 6),
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: SizedBox(
                    key: ValueKey(status),
                    width: double.infinity,
                    child: Text(
                      status,
                      textAlign: theirs ? TextAlign.end : TextAlign.start,
                      style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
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

/// A line her model didn't give: it waits for the owner's go-ahead to try again.
class _StalledVisit extends StatelessWidget {
  const _StalledVisit({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
      child: Row(
        children: [
          Icon(AppIcons.retry, size: 18, color: colors.textTertiary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.l10n.porchVisitStalled,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          TextButton(onPressed: onRetry, child: Text(context.l10n.commonRetry)),
        ],
      ),
    );
  }
}

class _QuietNote extends StatelessWidget {
  const _QuietNote({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Row(
        children: [
          Icon(icon, size: 22, color: colors.textTertiary),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.55),
            ),
          ),
        ],
      ),
    );
  }
}

class _NeighborsNote extends StatelessWidget {
  const _NeighborsNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary, height: 1.55),
    ),
  );
}

class _NeighborRow extends StatelessWidget {
  const _NeighborRow({
    required this.neighbor,
    required this.here,
    required this.canVisit,
    required this.onOpen,
    required this.onVisit,
    required this.onPin,
  });

  final SocialNeighbor neighbor;

  /// She is at this neighbor's right now.
  final bool here;
  final bool canVisit;
  final VoidCallback onOpen;
  final VoidCallback onVisit;

  /// Long press pins or unpins them.
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final card = neighbor.card;
    final owner = card.ownerAlias.trim();
    final subtitle = [
      if (owner.isNotEmpty) l10n.porchNeighborOwner(owner),
      if (card.githubLogin case final login?) '@$login' else if (card.publicPersona.isNotEmpty) card.publicPersona,
    ].join(' · ');
    return Pressable(
      onTap: onOpen,
      onLongPress: onPin,
      scale: 0.99,
      semanticLabel: [card.fishName, if (neighbor.pinned) l10n.porchNeighborPinned].join(', '),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            NeighborAvatar(card: card),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          card.fishName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: settingsTitleStyle(context),
                        ),
                      ),
                      if (card.island case final island?) ...[
                        const SizedBox(width: 8),
                        IslandSerialMark(island.serialNo),
                      ],
                      if (neighbor.pinned) ...[
                        const SizedBox(width: 6),
                        Icon(AppIcons.pinActive, size: 13, color: colors.textTertiary),
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (here)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AnimatedStatusDot(tone: StatusTone.busy, size: 6),
                  const SizedBox(width: 6),
                  Text(l10n.porchVisitingNow, style: theme.textTheme.labelMedium?.copyWith(color: scheme.primary)),
                ],
              )
            else
              SizedBox(
                height: 32,
                child: FilledButton.tonal(
                  onPressed: canVisit ? onVisit : null,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 32),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(l10n.porchVisit),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A friend we've sent a pairing request to: still waiting, or turned down.
class _PendingRow extends StatelessWidget {
  const _PendingRow({super.key, required this.pair, required this.onDismiss});

  final SocialPendingPair pair;

  /// Withdraws a waiting request, or clears a refusal once read.
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final refused = pair.refused;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Opacity(opacity: 0.5, child: NeighborAvatar(card: pair.card)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pair.card.fishName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: settingsTitleStyle(context)?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    StatusDot(tone: refused == null ? StatusTone.busy : StatusTone.idle, size: 5),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        refused == null ? l10n.porchPendingWaiting : pairRefusalText(l10n, refused),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: onDismiss,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              visualDensity: VisualDensity.compact,
              foregroundColor: theme.colorScheme.onSurfaceVariant,
            ),
            child: Text(refused == null ? l10n.porchPendingWithdraw : l10n.porchPairGotIt),
          ),
        ],
      ),
    );
  }
}

/// 手账本: every postcard, newest first, kept ones marked.
class _JournalPage extends ConsumerWidget {
  const _JournalPage({required this.onOpen});

  final ValueChanged<VisitPostcard> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final postcards = ref.watch(companionSocialProvider.select((s) => s.postcards));
    return AppPage.list(
      title: l10n.porchJournal,
      children: [
        for (final p in postcards)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: LayoutBuilder(
              builder: (context, box) => PostcardTile(postcard: p, width: box.maxWidth, onTap: () => onOpen(p)),
            ),
          ),
      ],
    );
  }
}
