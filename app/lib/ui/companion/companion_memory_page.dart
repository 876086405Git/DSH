// Both room modes edit the same phone-owned memory store. A dialog keeps its
// card/source revision; a stale save refreshes instead of overwriting a change.
import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_memory.dart';
import '../../companion/companion_memory_id.dart';
import '../../companion/companion_memory_worker.dart' show CompanionMemoryWork;
import '../../companion/companion_widget.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/fade_in.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/glass.dart';
import '../theme/semantic_colors.dart';
import '../theme/shapes.dart';
import '../theme/surfaces.dart';

const _maxLength = 512;

class CompanionMemoryPage extends ConsumerStatefulWidget {
  const CompanionMemoryPage({super.key, required this.memory, this.characterId});

  final CompanionMemoryOwner memory;
  // A captured character, not a selector for all roles. Null means shared only.
  final String? characterId;

  @override
  ConsumerState<CompanionMemoryPage> createState() => _CompanionMemoryPageState();
}

class _CompanionMemoryPageState extends ConsumerState<CompanionMemoryPage> with WidgetsBindingObserver {
  bool _busy = false;

  /// 从通知看到的: only her notes from notifications, with where each came from.
  bool _fromNotices = false;

  /// Why she can't save new memories on her own right now; null while she can.
  String? _paused;

  /// While she can't, the probe runs again now and then: a key or model fixed
  /// elsewhere (settings, the host) has no signal here. It reads live state only.
  Timer? _recheck;
  bool _resumed = true;
  bool _tickerEnabled = true;
  bool _initializedReadiness = false;

  (CompanionMemoryStore, int, int, String?, bool)? _cardsCacheKey;
  bool _cachedHasNotices = false;
  List<MemoryRow> _cachedCards = const [];

  bool get _active => mounted && _resumed && _tickerEnabled;

  @override
  void initState() {
    super.initState();
    final phase = WidgetsBinding.instance.lifecycleState;
    _resumed = phase == null || phase == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.memory.addListener(_changed);
    widget.memory.maintenanceWork.addListener(_checkAgain);
    unawaited(_clearWidget());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (!_initializedReadiness || _tickerEnabled != enabled) {
      _initializedReadiness = true;
      _tickerEnabled = enabled;
      _syncRecheck();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed;
    if (_resumed == next) return;
    _resumed = next;
    _syncRecheck();
  }

  void _syncRecheck() {
    if (!_active) {
      _recheck?.cancel();
      _recheck = null;
      return;
    }
    unawaited(_checkReadiness());
  }

  // A finished or stopped attempt may come from a route that changed meanwhile.
  void _checkAgain() {
    if (_active) unawaited(_checkReadiness());
  }

  Future<void> _checkReadiness() async {
    if (!_active) return;
    final readiness = await widget.memory.maintenanceReadiness();
    if (!mounted) return;
    final nextPaused = readiness.available ? null : readiness.reason;
    if (nextPaused != _paused) setState(() => _paused = nextPaused);
    if (_paused == null || !_active) {
      _recheck?.cancel();
      _recheck = null;
    } else {
      _recheck ??= Timer.periodic(const Duration(seconds: 3), (_) => _checkAgain());
    }
  }

  @override
  void didUpdateWidget(CompanionMemoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.memory, widget.memory)) {
      oldWidget.memory.removeListener(_changed);
      oldWidget.memory.maintenanceWork.removeListener(_checkAgain);
      widget.memory.addListener(_changed);
      widget.memory.maintenanceWork.addListener(_checkAgain);
      _cardsCacheKey = null;
      _syncRecheck();
    } else if (oldWidget.characterId != widget.characterId) {
      _cardsCacheKey = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.memory.removeListener(_changed);
    widget.memory.maintenanceWork.removeListener(_checkAgain);
    _recheck?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _clearWidget() async {
    final done = await widget.memory.clearWidget(ref.read(companionWidgetProvider));
    if (!done && mounted) showBriefNotice(context, context.l10n.companionMemoryWidgetPending);
  }

  Future<void> _write(void Function(CompanionMemoryStore) change) async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      change(widget.memory.store);
      widget.memory.changed();
      await _clearWidget();
    } on Object catch (error) {
      if (!mounted) return;
      final conflict = error is DshRemoteException && error.code.endsWith('conflict');
      showBriefNotice(
        context,
        conflict ? context.l10n.companionMemoryConflict : context.l10n.companionMemorySaveFailed,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _editor(String title, String initial, {required int maxLength}) async {
    var input = initial;
    String? tooLong;
    return showAppDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialog) => AlertDialog(
          title: Text(title),
          content: TextFormField(
            initialValue: input,
            onChanged: (value) {
              input = value;
              if (tooLong != null) setDialog(() => tooLong = null);
            },
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: maxLength,
            maxLengthEnforcement: MaxLengthEnforcement.none,
            decoration: InputDecoration(hintText: context.l10n.companionMemoryHint, errorText: tooLong),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(dialog.l10n.commonCancel)),
            FilledButton(
              onPressed: () {
                if (input.runes.length > maxLength) {
                  setDialog(() => tooLong = dialog.l10n.engineFieldMaxCharacters(maxLength));
                } else if (input.trim().isNotEmpty) {
                  Navigator.pop(dialog, input);
                }
              },
              child: Text(dialog.l10n.companionMemorySave),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit([MemoryRow? row]) async {
    final memory = widget.memory;
    final initial = row?['text'] as String? ?? '';
    final text = await _editor(context.l10n.companionMemoryEdit, initial, maxLength: _maxLength);
    if (!mounted || !identical(memory, widget.memory) || text == null || text == initial) return;
    final changedValue = normalizeMemoryText(text) != normalizeMemoryText(initial);
    await _write(
      (store) => store.saveManual(
        CompanionMemory(
          id: row?['id'] as String? ?? companionMemoryId(),
          text: text,
          kind: row?['kind'] as String? ?? 'fact',
          keywords: (row?['keywords'] as List<String>?) ?? const [],
          pinned: row?['pinned'] == true,
          expiresAt: row?['expires_at_ms'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(row!['expires_at_ms']! as int, isUtc: true),
        ),
        expectedRowRev: row?['row_rev'] as int?,
        currentValueChange: changedValue,
        realityKnown: changedValue || row?['eligible'] == true,
      ),
    );
  }

  Future<void> _delete(MemoryRow row) async {
    final memory = widget.memory;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.companionMemoryForgetTitle),
        content: Text(row['text']! as String),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.companionMemoryForget),
          ),
        ],
      ),
    );
    if (!mounted || !identical(memory, widget.memory) || ok != true) return;
    Feel.thud();
    await _write((store) => store.deleteCard(id: row['id']! as String, expectedRowRev: row['row_rev']! as int));
  }

  Future<void> _clearNotices() async {
    final memory = widget.memory;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.companionMemoryNoticesClearTitle),
        content: Text(dialog.l10n.companionMemoryNoticesClearBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.companionMemoryNoticesClear),
          ),
        ],
      ),
    );
    if (!mounted || !identical(memory, widget.memory) || ok != true) return;
    Feel.thud();
    await _write((store) => store.clearNoticeMemories());
  }

  /// 微信 · 11月23日 14:05 for a note from a notification; null for any other card.
  String? _noticeSource(MemoryRow row) {
    if (row['source'] case {'kind': 'notice', 'app': final String app, 'observed_at_ms': final int at}) {
      final local = DateTime.fromMillisecondsSinceEpoch(at).toLocal();
      final material = MaterialLocalizations.of(context);
      final time = material.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      return '$app · ${material.formatShortMonthDay(local)} $time';
    }
    return null;
  }

  ({IconData icon, int tint, String tag}) _metaOf(L10n l10n, MemoryRow row, String? noticeSource) {
    if (noticeSource != null) return (icon: AppIcons.mail, tint: 2, tag: noticeSource);
    return switch (row['layer']) {
      'diary' => (icon: AppIcons.calendar, tint: 4, tag: '${l10n.companionMemoryDiary} · ${row['local_day']}'),
      'impression' => (icon: AppIcons.postLike, tint: 5, tag: l10n.companionMemoryImpression),
      _ when row['collection'] == 'person' => (icon: AppIcons.profile, tint: 1, tag: l10n.companionMemoryPerson),
      _ => (icon: AppIcons.bookmark, tint: 0, tag: l10n.companionMemoryCard),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final store = widget.memory.store;
    final archive = store.archive;
    final cacheKey = (
      store,
      archive['memory_revision']! as int,
      archive['control_revision']! as int,
      widget.characterId,
      _fromNotices,
    );
    if (_cardsCacheKey != cacheKey) {
      final notices = store.noticeMemories();
      // The filter goes with the last note: clearing them returns to all of her memory.
      final fromNotices = _fromNotices && notices.isNotEmpty;
      _cachedHasNotices = notices.isNotEmpty;
      _cachedCards = fromNotices ? notices : store.memoryPageCards(characterId: widget.characterId);
      _cardsCacheKey = cacheKey;
    }
    final hasNotices = _cachedHasNotices;
    final fromNotices = _fromNotices && hasNotices;
    final cards = _cachedCards;
    final status = switch (_paused) {
      'phone_key_required' => l10n.companionMemoryPausedKey,
      'model_unconfigured' => l10n.companionMemoryPausedModel,
      'memory_tools_unavailable' || 'agent_unsupported' => l10n.companionMemoryPausedTools,
      final String reason when reason.startsWith('host/') => l10n.companionMemoryPausedHost,
      _ => null,
    };
    final Widget? banner = status != null
        ? SheetGroup(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            children: [
              SettingsTile(icon: AppIcons.info, tint: 6, title: l10n.companionMemoryPaused, subtitle: status),
            ],
          )
        : const {CompanionMemoryWork.waiting, CompanionMemoryWork.configuration}.contains(widget.memory.lastMaintenanceWork)
        ? Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Text(
              l10n.companionMemoryWaiting,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
            ),
          )
        : null;
    return AppPage(
      title: l10n.companionMemoryTitle,
      subtitle: Text(
        l10n.companionMemoryScope(l10n.commonThisPhone),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
      ),
      actions: [
        IconButton(tooltip: l10n.companionMemoryAdd, icon: const Icon(AppIcons.add), onPressed: _busy ? null : _edit),
      ],
      slivers: [
        if (banner != null) SliverToBoxAdapter(child: banner),
        if (hasNotices)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: SegmentedPill<bool>(
                key: const ValueKey('memory-filter'),
                segments: [
                  PillSegment(false, l10n.companionMemoryAll),
                  PillSegment(true, l10n.companionMemoryFromNotices),
                ],
                selected: fromNotices,
                onChanged: (value) => setState(() => _fromNotices = value),
                expand: true,
              ),
            ),
          ),
        if (cards.isEmpty)
          SliverToBoxAdapter(
            child: EmptyView(
              key: const ValueKey('empty'),
              icon: AppIcons.bookmark,
              title: l10n.companionMemoryEmpty,
              message: l10n.companionMemoryEmptyHint,
              onAction: _busy ? null : _edit,
              actionLabel: l10n.companionMemoryAdd,
            ),
          )
        else
          SliverPadding(
            key: ValueKey('cards-$fromNotices'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            sliver: SliverList.separated(
              itemCount: cards.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final row = cards[index];
                final source = _noticeSource(row);
                final editable = source == null;
                final meta = _metaOf(l10n, row, source);
                return FadeSlideIn(
                  index: index,
                  child: _MemoryCard(
                    text: row['text']! as String,
                    tag: meta.tag,
                    icon: meta.icon,
                    tint: meta.tint,
                    actionsTooltip: l10n.companionMemoryActions,
                    editLabel: l10n.companionMemoryEdit,
                    forgetLabel: l10n.companionMemoryForget,
                    editable: editable,
                    enabled: !_busy,
                    onTap: _busy || !editable ? null : () => _edit(row),
                    onEdit: () => unawaited(_edit(row)),
                    onForget: () => unawaited(_delete(row)),
                  ),
                );
              },
            ),
          ),
        if (fromNotices)
          SliverToBoxAdapter(
            child: SheetGroup(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                SettingsTile(
                  icon: AppIcons.delete,
                  danger: true,
                  title: l10n.companionMemoryNoticesClear,
                  onTap: _busy ? null : () => unawaited(_clearNotices()),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    required this.text,
    required this.tag,
    required this.icon,
    required this.tint,
    required this.actionsTooltip,
    required this.editLabel,
    required this.forgetLabel,
    required this.editable,
    required this.enabled,
    this.onTap,
    required this.onEdit,
    required this.onForget,
  });

  final String text;
  final String tag;
  final IconData icon;
  final int tint;
  final String actionsTooltip;
  final String editLabel;
  final String forgetLabel;
  final bool editable;
  final bool enabled;
  final VoidCallback? onTap;
  final VoidCallback onEdit;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final bg = colors.identity[tint % colors.identity.length];
    final fg = colors.onIdentity[tint % colors.onIdentity.length];

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 13, 6, 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: Icon(icon, size: 17, color: fg),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 14.5,
                    height: 1.5,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: ShapeDecoration(
                    color: bg.withValues(alpha: 0.72),
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    tag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w500,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            enabled: enabled,
            tooltip: actionsTooltip,
            shape: RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 132),
            icon: Icon(AppIcons.more, size: 18, color: colors.textTertiary),
            onSelected: (action) => switch (action) {
              'edit' => onEdit(),
              'forget' => onForget(),
              _ => null,
            },
            itemBuilder: (context) => [
              if (editable)
                PopupMenuItem<String>(
                  value: 'edit',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.edit, size: 16, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 10),
                      Text(editLabel),
                    ],
                  ),
                ),
              PopupMenuItem<String>(
                value: 'forget',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.delete, size: 16, color: colors.danger),
                    const SizedBox(width: 10),
                    Text(forgetLabel, style: TextStyle(color: colors.danger)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
