// 「从 Codex / Claude Code 导入」: the servers in the Codex config.toml and
// the Claude Code .claude.json the Host reads, one file at a time. Picks
// start as the official dialog's: everything importable except local-scope
// servers and those the source has off, and at most one of names that only
// differ in case, - or _ (they would share a credential reference). An
// import writes the name and the URL or command; the rest is set afterwards.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/custom_mcp_state.dart';
import '../../common/app_sheet.dart';
import '../../common/brief_notice.dart';
import '../../common/segmented_pill.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'custom_mcp_errors.dart';

/// Shows the import sheet; true when something was imported.
Future<bool> showMcpImportSheet(BuildContext context) async =>
    await showAppSheet<bool>(context, heightFactor: 0.85, builder: (_) => const McpImportSheet()) ?? false;

String _fold(String name) => name.toLowerCase().replaceAll(RegExp('[-_]'), '');

class McpImportSheet extends ConsumerStatefulWidget {
  const McpImportSheet({super.key});

  @override
  ConsumerState<McpImportSheet> createState() => _McpImportSheetState();
}

class _McpImportSheetState extends ConsumerState<McpImportSheet> {
  List<McpImportSource>? _sources;
  Object? _scanError;
  McpImportSourceKind _shown = McpImportSourceKind.codex;
  final _picked = <String>{};
  Map<String, McpImportResult>? _results;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Iterable<McpImportItem> get _all => [for (final source in _sources ?? const <McpImportSource>[]) ...source.servers];

  Future<void> _scan() async {
    setState(() {
      _sources = null;
      _scanError = null;
    });
    try {
      final sources = await ref.read(customMcpActionsProvider).scan();
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _shown = sources.where((s) => s.servers.isNotEmpty).firstOrNull?.kind ?? sources.first.kind;
        _picked.clear();
        final folded = <String>{};
        for (final item in _all) {
          if (item.blocked == null && item.project == null && !item.disabled && folded.add(_fold(item.name))) {
            _picked.add(item.id);
          }
        }
      });
    } catch (error) {
      if (mounted) setState(() => _scanError = error);
    }
  }

  void _toggle(McpImportItem item) {
    setState(() {
      if (!_picked.remove(item.id)) {
        _picked
          ..removeWhere((id) => _all.any((other) => other.id == id && _fold(other.name) == _fold(item.name)))
          ..add(item.id);
      }
    });
  }

  Future<void> _import() async {
    final picks = [for (final item in _all) if (_picked.contains(item.id)) item];
    if (picks.isEmpty) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _importing = true);
    try {
      final results = await ref.read(customMcpActionsProvider).import(picks);
      if (!mounted) return;
      final imported = results.where((r) => r.imported).length;
      if (imported == picks.length) {
        Feel.tick();
        messenger?.showBriefNotice(l10n.mcpImportDone(imported));
        Navigator.of(context).pop(true);
        return;
      }
      if (results.every((r) => r.status == 'skipped')) {
        // Every pick changed after it was read: read the files again.
        await _scan();
        return;
      }
      setState(() => _results = {for (final r in results) r.id: r});
    } catch (error) {
      if (mounted) messenger?.showBriefNotice(customMcpErrorText(l10n, error));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final sources = _sources;
    final results = _results;
    final source = sources?.where((s) => s.kind == _shown).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(
          l10n.mcpImportTitle,
          // Null would be the bar's own close: an import that runs on keeps the sheet.
          onClose: _importing ? () {} : () => Navigator.of(context).pop(results?.values.any((r) => r.imported) ?? false),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
          child: Text(l10n.mcpImportNote, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
        ),
        if (sources != null && results == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedPill<McpImportSourceKind>(
              segments: const [
                PillSegment(McpImportSourceKind.codex, 'Codex'),
                PillSegment(McpImportSourceKind.claudeCode, 'Claude Code'),
              ],
              selected: _shown,
              onChanged: (kind) => setState(() => _shown = kind),
            ),
          ),
        Expanded(
          child: switch ((sources, _scanError)) {
            (_, final error?) => _Message(
              text: customMcpErrorText(l10n, error),
              action: (l10n.commonRetry, _scan),
            ),
            (null, _) => const Center(
              child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            _ when results != null => ListView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                for (final item in _all)
                  if (results[item.id] case final result?) _ResultRow(item: item, result: result),
              ],
            ),
            _ => switch (source) {
              null => const SizedBox.shrink(),
              McpImportSource(state: 'missing', :final path) => _Message(text: l10n.mcpImportMissing(path)),
              McpImportSource(state: 'unreadable', :final path) => _Message(text: l10n.mcpImportUnreadable(path)),
              McpImportSource(:final servers) when servers.isEmpty => _Message(text: l10n.mcpImportEmpty),
              McpImportSource(:final servers) => ListView(
                padding: const EdgeInsets.symmetric(vertical: 4),
                children: [
                  for (final item in servers)
                    _ItemRow(
                      item: item,
                      picked: _picked.contains(item.id),
                      onTap: item.blocked != null || _importing ? null : () => _toggle(item),
                    ),
                ],
              ),
            },
          },
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: results != null
                ? FilledButton.tonal(
                    onPressed: () => Navigator.of(context).pop(results.values.any((r) => r.imported)),
                    child: Text(l10n.commonDone),
                  )
                : FilledButton(
                    onPressed: _importing || _picked.isEmpty ? null : _import,
                    child: _importing
                        ? SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onPrimary),
                          )
                        : Text(l10n.mcpImportAction(_picked.length)),
                  ),
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.action});

  final String text;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: DshColors.of(context).textTertiary),
            ),
            if (action case (final label, final onPressed)) ...[
              const SizedBox(height: 12),
              TextButton(onPressed: onPressed, child: Text(label)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A found server: a check, its name, the project of a local-scope one, the
/// command line it would run, and why it can't come along or is off.
class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.picked, required this.onTap});

  final McpImportItem item;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final blocked = item.blocked;
    final project = item.project?.split(RegExp(r'[\\/]')).lastWhere((part) => part.isNotEmpty, orElse: () => '');
    final notes = [
      if (project != null && project.isNotEmpty) l10n.mcpImportProject(project),
      if (item.disabled) l10n.mcpImportDisabled,
    ];
    return InkWell(
      // The whole row ticks the box: felt as the box is.
      onTap: switch (onTap) {
        final tap? => () {
          Feel.toggle(!picked);
          tap();
        },
        null => null,
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 20, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(value: picked, onChanged: onTap == null ? null : feelCheck((_) => onTap!())),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name, style: theme.textTheme.bodyLarge),
                    if (notes.isNotEmpty)
                      Text(notes.join(' · '), style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                    if (item.command case final command?)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          command,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.monoLabel(color: colors.textTertiary),
                        ),
                      ),
                    if (blocked != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          mcpBlockedText(l10n, blocked),
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.warning),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What became of a pick that didn't all go through.
class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.item, required this.result});

  final McpImportItem item;
  final McpImportResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final (icon, color, text) = switch (result.status) {
      'imported' => (AppIcons.done, colors.success, l10n.mcpImportImported),
      'skipped' => (AppIcons.unsupported, colors.textTertiary, l10n.mcpImportSkipped),
      _ => (AppIcons.error, colors.warning, l10n.mcpImportFailedItem(result.message ?? '')),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: color)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: theme.textTheme.bodyLarge),
                Text(text, style: theme.textTheme.bodySmall?.copyWith(color: color)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
