// One workshop item: what it is, who made it, engagement & reactions, live
// theme preview (for themes), and the button that installs or updates it.
//
// The sheet follows the item by identity, not by the entry it was opened
// with: a refresh may bring a new version while it is open. Installing goes
// through workshopInstallProvider, which re-checks freshness, version, hash
// and space itself; nothing here decides whether an install is allowed.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/attachments.dart' show formatBytes;
import '../../state/market_stats.dart';
import '../../state/workshop_catalog_state.dart';
import '../../state/workshop_install_state.dart';
import '../../workshop/workshop_models.dart';
import '../../workshop/workshop_repository.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/pressable.dart';
import '../plugins/engagement_widgets.dart';
import '../plugins/plugin_detail_sheet.dart' show PluginStats;
import '../plugins/plugin_widgets.dart' show PluginBadge, PluginBadgeTone;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'workshop_publish_text.dart' show workshopLicenseText;
import 'workshop_text.dart';
import 'workshop_theme_preview_sheet.dart';
import 'workshop_widgets.dart';

/// Opens [item]'s detail. [onReport] shows 举报 in the title row.
Future<void> showWorkshopItemSheet(BuildContext context, WorkshopItemState item, {ValueChanged<WorkshopEntry>? onReport}) {
  return showAppSheet<void>(
    context,
    heightFactor: 0.84,
    builder: (_) => WorkshopItemSheet(identity: item.entry.metadata.identity, opened: item, onReport: onReport),
  );
}

class WorkshopItemSheet extends ConsumerStatefulWidget {
  const WorkshopItemSheet({super.key, required this.identity, required this.opened, this.onReport});

  final String identity;

  /// What the list showed when the sheet opened; kept on screen if the item
  /// leaves the catalogue while the sheet is up.
  final WorkshopItemState opened;
  final ValueChanged<WorkshopEntry>? onReport;

  @override
  ConsumerState<WorkshopItemSheet> createState() => _WorkshopItemSheetState();
}

class _WorkshopItemSheetState extends ConsumerState<WorkshopItemSheet> {
  /// The replacement request whose dialog is up, so one request asks once.
  WorkshopReplacementRequest? _asking;

  @override
  void initState() {
    super.initState();
    // An install that reached its replacement question while no sheet was up
    // is still waiting for the answer: ask it now, not after another 获取.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = ref.read(workshopInstallProvider);
      if (!_mine(now) || now.phase != WorkshopInstallPhase.awaitingReplacement) return;
      if (now.replacement case final request?) unawaited(_askReplace(request));
    });
  }

  bool _mine(WorkshopInstallState install) => install.entry?.metadata.identity == widget.identity;

  Future<void> _install(WorkshopEntry entry) async {
    final accepted = await ref.read(workshopInstallProvider.notifier).install(entry);
    if (!mounted || accepted) return;
    showBriefNotice(context, context.l10n.workshopInstallBusy);
  }

  Future<void> _previewTheme(WorkshopItemState item, {required bool canInstall, required String installLabel}) async {
    Feel.tap();
    final wantInstall = await showWorkshopThemePreviewSheet(
      context,
      item.entry,
      canInstall: canInstall,
      installLabel: installLabel,
    );
    if (wantInstall == true && mounted) {
      await _install(item.entry);
    }
  }

  void _selectTag(String tag) {
    Feel.tick();
    ref.read(workshopCatalogProvider.notifier).selectTagFromDetail(tag);
    Navigator.of(context).pop();
  }

  Future<void> _askReplace(WorkshopReplacementRequest request) async {
    if (identical(_asking, request)) return;
    _asking = request;
    final l10n = context.l10n;
    final title = workshopTitleOf(request.entry.metadata, Localizations.localeOf(context).languageCode);
    final replace = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.workshopReplaceTitle),
        content: Text(l10n.workshopReplaceMessage(title)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.workshopReplaceConfirm)),
        ],
      ),
    );
    if (!mounted) return;
    // The page may have moved on while the dialog was up: only the request
    // still on offer can be answered.
    final controller = ref.read(workshopInstallProvider.notifier);
    if (!identical(ref.read(workshopInstallProvider).replacement, request)) return;
    if (replace != true) {
      controller.declineReplacement(request);
      return;
    }
    final accepted = await controller.confirmReplacement(request);
    if (mounted && !accepted) showBriefNotice(context, context.l10n.workshopInstallBusy);
  }

  void _onInstallChanged(WorkshopInstallState? before, WorkshopInstallState now) {
    if (!_mine(now)) return;
    if (now.replacement case final request? when now.phase == WorkshopInstallPhase.awaitingReplacement) {
      unawaited(_askReplace(request));
      return;
    }
    if (before?.phase == now.phase) return;
    final l10n = context.l10n;
    switch (now.phase) {
      case WorkshopInstallPhase.succeeded:
        Feel.finished();
        showBriefNotice(
          context,
          now.refreshError != null
              ? l10n.workshopInstallDoneRefreshIssue
              : switch (now.entry?.metadata.kind) {
                  'pet' => l10n.workshopInstallDonePet,
                  'companion' => l10n.workshopInstallDoneCompanion,
                  'theme' => l10n.workshopInstallDoneTheme,
                  _ => l10n.workshopInstallDone,
                },
        );
      case WorkshopInstallPhase.cancelled:
        showBriefNotice(context, l10n.workshopInstallCancelled);
      default:
        break;
    }
  }

  String _shortDate(L10n l10n, DateTime value) {
    final local = value.toLocal();
    return local.year == DateTime.now().year
        ? l10n.monthDay(local)
        : l10n.hubPluginYearMonth(local.year, '${local.month}');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    ref.listen(workshopInstallProvider, _onInstallChanged);

    final item = ref.watch(workshopItemProvider(widget.identity)) ?? widget.opened;
    final gone = ref.watch(workshopItemProvider(widget.identity)) == null;
    final localKnown = ref.watch(workshopCatalogProvider.select((s) => s.localStateKnown));
    final meta = item.entry.metadata;
    final title = workshopTitleOf(meta, locale);
    final installed = item.installed;
    final source = Uri.tryParse(meta.source);
    final target = workshopStatsTarget(meta.kind, meta.id);
    final stats = ref.watch(marketItemStatsProvider(target));
    final updatedAt = item.entry.effectiveUpdatedAt;
    final blocked = gone || item.unavailable != null;
    final canInstall = (item.updateAvailable && !blocked) || (installed == null && !blocked);
    final installLabel = item.updateAvailable && !blocked
        ? l10n.workshopUpdateTo(meta.version)
        : installed != null
        ? l10n.workshopInstalledVersion(installed.receipt.version)
        : l10n.workshopGet;
    final canPreviewTheme = meta.kind == 'theme' && !gone && (item.unavailable == null || installed != null);

    final statCells = <(String, String)>[
      if (stats.downloads > 0) (formatCompactCount(stats.downloads, locale: locale), l10n.marketStatsDownloads),
      (meta.version, l10n.workshopStatVersion),
      (formatBytes(meta.size), l10n.workshopStatSize),
      if (updatedAt != null)
        (_shortDate(l10n, updatedAt), l10n.workshopStatUpdated)
      else if (stats.downloads == 0)
        (workshopLicenseText(l10n, meta.license), l10n.workshopStatLicense),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          workshopKindText(l10n, meta.kind),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: EngagementLikeButton(target: target, stats: stats, compact: true),
            ),
            if (widget.onReport case final report? when !gone)
              IconButton(
                tooltip: l10n.workshopReport,
                icon: Icon(AppIcons.report, size: 20, color: colors.textTertiary),
                onPressed: () => report(item.entry),
              ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            children: [
              _WorkshopHero(
                avatar: WorkshopEntryAvatar(item.entry, size: 64),
                title: title,
                authorLine: l10n.workshopByAuthor(meta.author),
                authorIslandNo: stats.authorIslandNo,
                badges: [
                  if (meta.category case final cat?) PluginBadge(workshopCategoryText(l10n, cat)),
                  if (item.updateAvailable) PluginBadge(l10n.commonUpdate, tone: PluginBadgeTone.official),
                  if (installed != null && !item.updateAvailable) PluginBadge(l10n.commonInstalled),
                ],
              ),
              WorkshopPreviewPanel(item.entry),
              const SizedBox(height: 20),
              PluginStats(statCells),
              const SizedBox(height: 20),
              if (gone)
                WorkshopNote(
                  l10n.workshopErrorNotFound,
                  tone: WorkshopNoteTone.warning,
                  padding: const EdgeInsets.only(bottom: 12),
                )
              else if (item.installedWithdrawn)
                WorkshopNote(
                  l10n.workshopInstalledWithdrawn,
                  tone: WorkshopNoteTone.warning,
                  padding: const EdgeInsets.only(bottom: 12),
                )
              else if (item.unavailable case final code?)
                WorkshopNote(
                  code == 'workshop_min_app' ? l10n.workshopMinApp(meta.minApp) : workshopErrorLine(l10n, code),
                  tone: WorkshopNoteTone.warning,
                  padding: const EdgeInsets.only(bottom: 12),
                ),
              if (!localKnown) WorkshopNote(l10n.workshopLocalUnknown, padding: const EdgeInsets.only(bottom: 12)),
              Text(l10n.workshopAbout, style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Text(
                meta.description.trim().isEmpty ? l10n.workshopNoDescription : meta.description.trim(),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: meta.description.trim().isEmpty ? colors.textTertiary : theme.colorScheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
              if (meta.tags.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in meta.tags)
                      _ClickableTagChip(tag: tag, onTap: () => _selectTag(tag)),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              EngagementReactionsSection(target: target, stats: stats, isWorkshop: true),
              const SizedBox(height: 16),
              ListPageCard(
                margin: EdgeInsets.zero,
                children: [
                  ListPageRow(
                    title: l10n.workshopStatLicense,
                    value: workshopLicenseText(l10n, meta.license),
                  ),
                  if (source != null && source.hasScheme && source.host.isNotEmpty)
                    ListPageRow(
                      title: l10n.workshopSource,
                      meta: source.host,
                      chevron: true,
                      onTap: () => unawaited(launchUrl(source, mode: LaunchMode.externalApplication)),
                    ),
                ],
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Consumer(
              builder: (context, ref, _) {
                final install = ref.watch(workshopInstallProvider);
                final mine = _mine(install);
                return AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: mine && install.busy
                      ? _Progress(key: const ValueKey('progress'), install: install)
                      : _Action(
                          key: const ValueKey('action'),
                          item: item,
                          gone: gone,
                          failure: mine && install.phase == WorkshopInstallPhase.failed ? install.error : null,
                          onInstall: () => unawaited(_install(item.entry)),
                          onPreviewTheme: canPreviewTheme
                              ? () => unawaited(
                                  _previewTheme(item, canInstall: canInstall, installLabel: installLabel),
                                )
                              : null,
                        ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _WorkshopHero extends StatelessWidget {
  const _WorkshopHero({
    required this.avatar,
    required this.title,
    required this.authorLine,
    this.authorIslandNo,
    this.badges = const [],
  });

  final Widget avatar;
  final String title;
  final String authorLine;
  final int? authorIslandNo;
  final List<Widget> badges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Row(
      children: [
        avatar,
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(height: 1.3),
              ),
              const SizedBox(height: 3),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    authorLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                  ),
                  if (authorIslandNo case final no?) WorkshopWhaleIslandMark(no),
                ],
              ),
              if (badges.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: badges),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ClickableTagChip extends StatelessWidget {
  const _ClickableTagChip({required this.tag, required this.onTap});

  final String tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: tag,
      child: Pressable(
        haptic: false,
        onTap: onTap,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: scheme.surfaceContainerHighest,
            shape: Squircle.border(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
            child: Text(
              tag,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The bottom of the sheet at rest: why the last try failed (if it did),
/// optional live preview for themes, and 获取 / 更新到 x / 已安装.
class _Action extends StatelessWidget {
  const _Action({
    super.key,
    required this.item,
    required this.gone,
    required this.failure,
    required this.onInstall,
    this.onPreviewTheme,
  });

  final WorkshopItemState item;
  final bool gone;
  final String? failure;
  final VoidCallback onInstall;
  final VoidCallback? onPreviewTheme;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final installed = item.installed;
    final blocked = gone || item.unavailable != null;
    const size = Size.fromHeight(48);
    final String label;
    final VoidCallback? onPressed;
    if (item.updateAvailable && !blocked) {
      label = l10n.workshopUpdateTo(item.entry.metadata.version);
      onPressed = onInstall;
    } else if (installed != null) {
      label = l10n.workshopInstalledVersion(installed.receipt.version);
      onPressed = null;
    } else {
      label = l10n.workshopGet;
      onPressed = blocked ? null : onInstall;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (failure case final code?)
          WorkshopNote(
            workshopErrorLine(l10n, code),
            tone: WorkshopNoteTone.danger,
            padding: const EdgeInsets.only(bottom: 10),
          ),
        if (onPreviewTheme case final preview?) ...[
          OutlinedButton.icon(
            key: const ValueKey('workshop-theme-preview-button'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            icon: const Icon(AppIcons.preview, size: 18),
            label: Text(l10n.workshopThemePreviewAction, maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: preview,
          ),
          const SizedBox(height: 8),
        ],
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: size),
          onPressed: onPressed,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

/// The bottom of the sheet while this item installs: the phase, a bar that
/// only shows a fraction when the bytes are known, and 取消.
class _Progress extends ConsumerWidget {
  const _Progress({super.key, required this.install});

  final WorkshopInstallState install;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final total = install.total;
    final downloading = install.phase == WorkshopInstallPhase.downloading;
    final fraction = downloading && total != null && total > 0 ? (install.received / total).clamp(0.0, 1.0) : null;
    final label = switch (install.phase) {
      WorkshopInstallPhase.downloading => l10n.workshopPhaseDownloading,
      WorkshopInstallPhase.verifying => l10n.workshopPhaseVerifying,
      WorkshopInstallPhase.cancelling => l10n.workshopPhaseCancelling,
      _ => l10n.workshopPhasePreparing,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
            if (downloading && total != null)
              Text(
                l10n.workshopProgressBytes(formatBytes(install.received), formatBytes(total)),
                style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
              ),
            if (install.phase != WorkshopInstallPhase.cancelling)
              TextButton(
                onPressed: () => ref.read(workshopInstallProvider.notifier).cancel(),
                child: Text(l10n.commonCancel),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: AppShape.radiusXs,
          child: LinearProgressIndicator(minHeight: 4, value: fraction),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}
