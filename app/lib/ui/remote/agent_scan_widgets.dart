// Scan transparency & control widgets shared by AgentsPage, AgentSettingsPage,
// and DesktopFirstRun: path truncation, source labels, rescan button, WSL
// summary card, WSL inline badge, and built-in custom CLI path override sheet.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/capsule_chip.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../features/feature_widgets.dart';
import '../providers/provider_widgets.dart' show FormFieldBlock, FormFieldLabel;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Middle-truncates a long executable path while preserving its root/drive
/// prefix and executable filename (e.g. `C:\Users\…\npm\claude.cmd`).
String truncateCliPath(String path, {int maxChars = 48}) {
  final trimmed = path.trim();
  if (trimmed.length <= maxChars || maxChars < 12) return trimmed;
  final sep = trimmed.contains('\\') ? '\\' : '/';
  final parts = trimmed.split(sep);
  if (parts.length >= 4) {
    final head = parts.take(2).join(sep);
    final tail = parts.length >= 3 ? parts.sublist(parts.length - 2).join(sep) : parts.last;
    final candidate = '$head$sep…$sep$tail';
    if (candidate.length <= maxChars) return candidate;
  }
  final keepTail = (maxChars * 0.58).round();
  final keepHead = maxChars - keepTail - 1;
  return '${trimmed.substring(0, keepHead)}…${trimmed.substring(trimmed.length - keepTail)}';
}

/// Human-readable source label for a discovered CLI, or null when generic.
String? agentSourceLabel(L10n l10n, String? source) => switch (source?.trim().toLowerCase()) {
  null || '' || 'other' => null,
  'override' => l10n.agentScanSourceOverride,
  'env' => l10n.agentScanSourceEnv,
  'path' => 'PATH',
  'native' => l10n.agentScanSourceNative,
  'local-bin' => '~/.local/bin',
  'npm' => 'npm',
  'pnpm' => 'pnpm',
  'yarn' => 'yarn',
  'bun' => 'bun',
  'volta' => 'Volta',
  'fnm' => 'fnm',
  'nvm' => 'nvm',
  'mise' => 'mise',
  'asdf' => 'asdf',
  'scoop' => 'Scoop',
  'winget' => 'WinGet',
  'choco' => 'Chocolatey',
  'homebrew' => 'Homebrew',
  'cargo' => 'Cargo',
  'deno' => 'Deno',
  final other => other,
};

/// Top-bar rescan icon button with a restrained inline spinner while scanning.
class AgentRescanAction extends ConsumerWidget {
  const AgentRescanAction({super.key, this.buttonKey});

  final Key? buttonKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rescanning = ref.watch(agentBackendsScanProvider.select((s) => s.isRescanning));
    return GlassIconButton(
      key: buttonKey,
      icon: AppIcons.refresh,
      tooltip: rescanning ? l10n.agentScanRescanning : l10n.agentScanRescan,
      glyph: rescanning
          ? SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: Theme.of(context).colorScheme.onSurfaceVariant),
            )
          : null,
      onPressed: rescanning
          ? null
          : () {
              Feel.tick();
              unawaited(ref.read(agentBackendsScanProvider.notifier).rescan());
            },
    );
  }
}

/// Compact inline badge `WSL · <distro>` (with `+N` when found in multiple distros).
class AgentWslTag extends StatelessWidget {
  const AgentWslTag(this.matches, {super.key});

  final List<AgentWslMatch> matches;

  @override
  Widget build(BuildContext context) {
    if (matches.isEmpty) return const SizedBox.shrink();
    final primary = matches.first.distro;
    final extra = matches.length > 1 ? ' +${matches.length - 1}' : '';
    final label = 'WSL · $primary$extra';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusXs,
          side: BorderSide(color: scheme.onSurface.withValues(alpha: dark ? 0.16 : 0.12), width: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
              height: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact WSL summary section on [AgentsPage]: toggle + running/asleep distros.
class AgentWslCard extends ConsumerStatefulWidget {
  const AgentWslCard({super.key, required this.wsl});

  final AgentWslSnapshot wsl;

  @override
  ConsumerState<AgentWslCard> createState() => _AgentWslCardState();
}

class _AgentWslCardState extends ConsumerState<AgentWslCard> {
  bool _toggling = false;

  Future<void> _toggle(bool enabled) async {
    if (_toggling) return;
    setState(() => _toggling = true);
    Feel.tick();
    final failure = await ref.read(agentBackendsScanProvider.notifier).setScanWsl(enabled);
    if (!mounted) return;
    setState(() => _toggling = false);
    if (failure != null && failure.isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.l10n.agentWslToggleFailed(failure))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final wsl = widget.wsl;
    if (!wsl.available) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: ListPageCard(
        key: const ValueKey('agents-wsl-card'),
        title: l10n.agentWslTitle,
        children: [
          ListPageRow(
            key: const ValueKey('agents-wsl-toggle'),
            icon: AppIcons.terminal,
            title: l10n.agentWslScanToggle,
            subtitle: l10n.agentWslNoAutoWake,
            subtitleMaxLines: 2,
            trailing: Switch(value: wsl.enabled, onChanged: _toggling ? null : _toggle),
            onTap: _toggling ? null : () => unawaited(_toggle(!wsl.enabled)),
          ),
          if (wsl.enabled && wsl.distros.isEmpty)
            ListPageRow(
              icon: AppIcons.info,
              iconColor: colors.textTertiary,
              title: l10n.agentWslNoDistros,
            ),
          if (wsl.enabled)
            for (final distro in wsl.distros)
              ListPageRow(
                icon: AppIcons.terminal,
                title: distro.name,
                meta: distro.isRunning ? l10n.agentWslRunning : l10n.agentWslAsleep,
                metaColor: distro.isRunning ? colors.success : colors.textTertiary,
                subtitle: distro.clis.isEmpty
                    ? l10n.agentWslNoClis
                    : [
                        for (final cli in distro.clis)
                          [cli.command, ?cli.version].join(' '),
                      ].join(' · '),
                subtitleMaxLines: 2,
              ),
        ],
      ),
    );
  }
}

/// CLI path, source, Off-PATH note, WSL matches, and built-in custom path
/// override row on [AgentSettingsPage].
class AgentCliDetailsSection extends ConsumerWidget {
  const AgentCliDetailsSection({super.key, required this.backend, required this.allowOverride});

  final AgentBackendInfo backend;
  final bool allowOverride;

  void _copyPath(BuildContext context, String path) {
    Feel.tick();
    unawaited(Clipboard.setData(ClipboardData(text: path)));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.commonCopied)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final path = backend.executablePath;
    final source = agentSourceLabel(l10n, backend.source);
    final hasAny = path != null || backend.hasWslMatches || allowOverride;
    if (!hasAny) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: l10n.agentScanCliGroup,
          children: [
            if (path != null)
              Tooltip(
                message: path,
                child: ListPageRow(
                  key: const ValueKey('agent-cli-path-row'),
                  icon: AppIcons.terminal,
                  title: l10n.agentScanExecutablePath,
                  subtitle: truncateCliPath(path),
                  subtitleMaxLines: 2,
                  meta: source,
                  trailing: Icon(AppIcons.copy, size: 16, color: colors.textTertiary),
                  chevron: false,
                  onTap: () => _copyPath(context, path),
                ),
              ),
            if (backend.hasWslMatches)
              ListPageRow(
                key: const ValueKey('agent-wsl-matches-row'),
                icon: AppIcons.terminal,
                title: l10n.agentWslFoundIn,
                subtitle: [
                  for (final m in backend.wslMatches)
                    [m.distro, ?m.version, truncateCliPath(m.executablePath, maxChars: 36)].join(' · '),
                ].join('\n'),
                subtitleMaxLines: 3,
                meta: backend.wslMatches.every((m) => m.isAsleep) ? l10n.agentWslAsleep : null,
              ),
            if (allowOverride)
              ListPageRow(
                key: const ValueKey('agent-custom-cli-path-row'),
                icon: AppIcons.enterPath,
                title: l10n.agentScanCustomPath,
                subtitle: backend.overridePath != null
                    ? truncateCliPath(backend.overridePath!)
                    : l10n.agentScanAutoDetect,
                onTap: () => unawaited(showCustomCliPathSheet(context, ref, backend)),
              ),
          ],
        ),
        if (backend.offPath) FeatureNote(l10n.agentScanOffPathHint),
      ],
    );
  }
}

/// Built-in agent backends that accept a host-side CLI path override via
/// `backend-path-set` even before automatic detection succeeds.
const builtInAgentBackends = <(String id, String label, String placeholder)>[
  ('claude', 'Claude Code', '/opt/homebrew/bin/claude'),
  ('codex', 'Codex', '/opt/homebrew/bin/codex'),
  ('acp:agy', 'Antigravity', '/usr/local/bin/agy'),
  ('acp:gemini', 'Gemini CLI', '/opt/homebrew/bin/gemini'),
  ('acp:opencode', 'OpenCode', '/opt/homebrew/bin/opencode'),
  ('acp:qwen', 'Qwen Code', '/opt/homebrew/bin/qwen'),
  ('acp:pi', 'Pi', '/opt/homebrew/bin/pi'),
];

/// Modal sheet to configure or clear a built-in agent's custom CLI path override.
Future<void> showCustomCliPathSheet(BuildContext context, WidgetRef ref, AgentBackendInfo backend) async {
  await showAppSheet<void>(
    context,
    dismissal: SheetDismissal.button,
    isScrollControlled: true,
    builder: (_) => _CustomCliPathSheet(backend: backend),
  );
}

/// Modal sheet to manually configure a built-in agent's CLI executable path
/// on the active Host (used when automatic detection failed or before a scan
/// snapshot exists).
Future<void> showManualAgentPathSheet(BuildContext context, WidgetRef ref, {String? initialBackendId}) async {
  await showAppSheet<void>(
    context,
    dismissal: SheetDismissal.button,
    isScrollControlled: true,
    builder: (_) => _ManualAgentPathSheet(initialBackendId: initialBackendId),
  );
}

class _CustomCliPathSheet extends ConsumerStatefulWidget {
  const _CustomCliPathSheet({required this.backend});

  final AgentBackendInfo backend;

  @override
  ConsumerState<_CustomCliPathSheet> createState() => _CustomCliPathSheetState();
}

class _CustomCliPathSheetState extends ConsumerState<_CustomCliPathSheet> {
  late final TextEditingController _controller = TextEditingController(text: widget.backend.overridePath ?? '');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    try {
      final picked = await FilePicker.pickFile();
      final path = picked?.path;
      if (path != null && path.isNotEmpty && mounted) {
        _controller.text = path;
        setState(() => _error = null);
      }
    } catch (_) {}
  }

  Future<void> _submit(String? path) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final trimmed = path?.trim();
    final clear = trimmed == null || trimmed.isEmpty;
    final failure = await ref.read(agentBackendsScanProvider.notifier).setBackendPath(
      widget.backend.id,
      clear ? null : trimmed,
    );
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _saving = false;
        _error = failure.isEmpty ? context.l10n.agentBackendDetectFailed : failure;
      });
      return;
    }
    Feel.finished();
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text(clear ? l10n.agentScanPathReset : l10n.agentScanPathSaved)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final host = ref.watch(activeHostProvider);
    final canBrowseLocal = isDesktop && (host.isLocal || host.isThisComputer);
    final hasOverride = widget.backend.overridePath != null && widget.backend.overridePath!.isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.agentScanCustomPath),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormFieldBlock(
                      label: l10n.agentScanExecutablePath,
                      helper: l10n.agentScanCustomPathHint,
                      child: TextField(
                        key: const ValueKey('custom-cli-path-input'),
                        controller: _controller,
                        enabled: !_saving,
                        style: AppType.mono(size: 14, color: scheme.onSurface, height: 1.4),
                        autocorrect: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                        decoration: InputDecoration(
                          hintText: widget.backend.executablePath ?? widget.backend.id,
                          suffixIcon: canBrowseLocal
                              ? IconButton(
                                  key: const ValueKey('custom-cli-path-browse'),
                                  tooltip: l10n.agentScanBrowseFile,
                                  icon: const Icon(AppIcons.folderOpen, size: 18),
                                  onPressed: _saving ? null : () => unawaited(_browse()),
                                )
                              : null,
                        ),
                        onChanged: (_) => setState(() => _error = null),
                        onSubmitted: (_) {
                          if (!_saving) unawaited(_submit(_controller.text));
                        },
                      ),
                    ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: FormFieldLabel.indent),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 12, SheetTitleBar.inset, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('custom-cli-path-save'),
                    onPressed: _saving ? null : () => unawaited(_submit(_controller.text)),
                    child: Text(_saving ? l10n.agentScanRescanning : l10n.agentScanSaveAndCheck),
                  ),
                  if (hasOverride)
                    TextButton(
                      key: const ValueKey('custom-cli-path-reset'),
                      onPressed: _saving ? null : () => unawaited(_submit(null)),
                      child: Text(l10n.agentScanResetAuto),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManualAgentPathSheet extends ConsumerStatefulWidget {
  const _ManualAgentPathSheet({this.initialBackendId});

  final String? initialBackendId;

  @override
  ConsumerState<_ManualAgentPathSheet> createState() => _ManualAgentPathSheetState();
}

class _ManualAgentPathSheetState extends ConsumerState<_ManualAgentPathSheet> {
  late String _selectedId = _resolveInitialId(widget.initialBackendId);
  final _controller = TextEditingController();
  Map<String, String> _savedPaths = const {};
  bool _edited = false;
  bool _saving = false;
  String? _error;

  static String _resolveInitialId(String? requested) {
    if (requested != null && builtInAgentBackends.any((b) => b.$1 == requested)) {
      return requested;
    }
    return builtInAgentBackends.first.$1;
  }

  String get _placeholder =>
      builtInAgentBackends.where((b) => b.$1 == _selectedId).firstOrNull?.$3 ?? _selectedId;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedPaths());
  }

  Future<void> _loadSavedPaths() async {
    final loaded = await ref.read(agentBackendsScanProvider.notifier).loadManualPaths();
    if (!mounted) return;
    setState(() {
      _savedPaths = loaded;
      if (!_edited && _controller.text.isEmpty) {
        _controller.text = loaded[_selectedId] ?? '';
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _selectBackend(String id) {
    if (_saving || id == _selectedId) return;
    setState(() {
      _selectedId = id;
      _error = null;
      _edited = false;
      _controller.text = _savedPaths[id] ?? '';
    });
  }

  Future<void> _browse() async {
    try {
      final picked = await FilePicker.pickFile();
      final path = picked?.path;
      if (path != null && path.isNotEmpty && mounted) {
        _controller.text = path;
        setState(() {
          _edited = true;
          _error = null;
        });
      }
    } catch (_) {}
  }

  Future<void> _submit(String? path) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final trimmed = path?.trim();
    final clear = trimmed == null || trimmed.isEmpty;
    final failure = await ref.read(agentBackendsScanProvider.notifier).setBackendPath(
      _selectedId,
      clear ? null : trimmed,
    );
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _saving = false;
        _error = failure.isEmpty ? context.l10n.agentBackendDetectFailed : failure;
      });
      return;
    }
    Feel.finished();
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text(clear ? l10n.agentScanPathReset : l10n.agentScanPathSaved)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final host = ref.watch(activeHostProvider);
    final canBrowseLocal = isDesktop && (host.isLocal || host.isThisComputer);
    final hasSaved = (_savedPaths[_selectedId]?.isNotEmpty ?? false);
    final canSubmit = !_saving && (_controller.text.trim().isNotEmpty || hasSaved);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.agentScanManualConfig),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormFieldBlock(
                      label: l10n.agentBackendGroup,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (id, label, _) in builtInAgentBackends)
                            CapsuleChoiceChip(
                              key: ValueKey('manual-agent-kind-$id'),
                              label: label,
                              selected: _selectedId == id,
                              onSelected: () => _selectBackend(id),
                            ),
                        ],
                      ),
                    ),
                    FormFieldBlock(
                      label: l10n.agentScanExecutablePath,
                      helper: l10n.agentScanCustomPathHint,
                      child: TextField(
                        key: const ValueKey('manual-agent-path-input'),
                        controller: _controller,
                        enabled: !_saving,
                        style: AppType.mono(size: 14, color: scheme.onSurface, height: 1.4),
                        autocorrect: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                        decoration: InputDecoration(
                          hintText: _placeholder,
                          suffixIcon: canBrowseLocal
                              ? IconButton(
                                  key: const ValueKey('manual-agent-path-browse'),
                                  tooltip: l10n.agentScanBrowseFile,
                                  icon: const Icon(AppIcons.folderOpen, size: 18),
                                  onPressed: _saving ? null : () => unawaited(_browse()),
                                )
                              : null,
                        ),
                        onChanged: (_) => setState(() {
                          _edited = true;
                          _error = null;
                        }),
                        onSubmitted: (_) {
                          if (canSubmit) unawaited(_submit(_controller.text));
                        },
                      ),
                    ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: FormFieldLabel.indent),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 12, SheetTitleBar.inset, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('manual-agent-path-save'),
                    onPressed: canSubmit ? () => unawaited(_submit(_controller.text)) : null,
                    child: Text(_saving ? l10n.agentScanRescanning : l10n.agentScanSaveAndCheck),
                  ),
                  if (hasSaved)
                    TextButton(
                      key: const ValueKey('manual-agent-path-reset'),
                      onPressed: _saving ? null : () => unawaited(_submit(null)),
                      child: Text(l10n.agentScanResetAuto),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
