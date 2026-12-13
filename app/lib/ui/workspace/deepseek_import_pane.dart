// 从 DeepSeek 导入对话: the conversations of a DeepSeek account (or of the ZIP
// its 「导出所有历史对话」gives) become work sessions in one workspace. The
// host does the work and reports as it goes; what it already wrote stays even
// when the import is cancelled or the connection drops.

import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart'
    show
        DeepSeekImportDone,
        DeepSeekImportDownload,
        DeepSeekImportEvent,
        DeepSeekImportExport,
        DeepSeekImportFailed,
        DeepSeekImportInterrupted,
        DeepSeekImportLimits,
        DeepSeekImportProgress,
        DshDeepSeekImport;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/deepseek_import_state.dart';
import '../../state/read_list_identity.dart';
import '../../state/sessions_state.dart';
import '../../state/workspaces_state.dart';
import '../common/app_sheet.dart';
import '../common/expand_reveal.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../common/sliding_number.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class DeepSeekImportPane extends ConsumerStatefulWidget {
  const DeepSeekImportPane({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  ConsumerState<DeepSeekImportPane> createState() => _DeepSeekImportPaneState();
}

class _DeepSeekImportPaneState extends ConsumerState<DeepSeekImportPane> {
  StreamSubscription<DeepSeekImportEvent>? _import;

  /// What the host last said while running; null before the first line.
  DeepSeekImportEvent? _step;
  DeepSeekImportDone? _done;
  String? _error;

  /// The account route has three phases (export, download, write); a ZIP only the last.
  bool _account = false;

  bool get _running => _import != null;

  @override
  void dispose() {
    unawaited(_import?.cancel());
    super.dispose();
  }

  Future<void> _fromAccount() async {
    final client = ref.read(readListLiveConnectionProvider)?.client;
    if (client == null) return;
    _account = true;
    _start(client.importDeepSeekFromAccount(workspaceId: widget.workspaceId));
  }

  Future<void> _fromArchive(DeepSeekImportLimits limits) async {
    final l10n = context.l10n;
    final client = ref.read(readListLiveConnectionProvider)?.client;
    final path = (await FilePicker.pickFile())?.path;
    if (client == null || path == null || !mounted) return;
    final file = File(path);
    final length = await file.length();
    if (!mounted) return;
    if (length > limits.maxUploadBytes) {
      setState(() => _error = l10n.dsImportTooLarge);
      return;
    }
    _account = false;
    _start(client.importDeepSeekArchive(workspaceId: widget.workspaceId, bytes: file.openRead(), length: length));
  }

  void _start(Stream<DeepSeekImportEvent> events) {
    setState(() {
      _step = null;
      _done = null;
      _error = null;
      _import = events.listen(
        (event) => setState(() {
          switch (event) {
            case DeepSeekImportDone():
              _done = event;
              _import = null;
              Feel.moment(Haptic.success);
              unawaited(ref.read(sessionsProvider.notifier).refresh());
            case DeepSeekImportFailed(:final reason):
              _error = _failure(context.l10n, reason);
              _import = null;
            default:
              _step = event;
          }
        }),
        onError: (Object error) {
          if (!mounted) return;
          setState(() {
            _error = error is DeepSeekImportInterrupted
                ? context.l10n.dsImportInterrupted
                : context.l10n.dsImportFailed;
            _import = null;
          });
        },
        onDone: () {
          if (mounted && _import != null) setState(() => _import = null);
        },
        cancelOnError: true,
      );
    });
  }

  Future<void> _cancel() async {
    final running = _import;
    setState(() {
      _import = null;
      _error = context.l10n.dsImportCancelled;
    });
    await running?.cancel();
  }

  void _open(String sessionId) {
    unawaited(ref.read(workspacePrefsProvider.notifier).select(widget.workspaceId));
    ref.read(currentSessionProvider.notifier).select(sessionId);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final limits = ref.watch(deepSeekImportLimitsProvider).value;
    final done = _done;
    final Widget body;
    if (done != null) {
      body = _DoneView(key: const ValueKey('done'), done: done, onOpen: _open);
    } else if (_running) {
      body = _RunningView(key: const ValueKey('running'), step: _step, account: _account, onCancel: _cancel);
    } else {
      body = _ChooseView(
        key: const ValueKey('choose'),
        limits: limits,
        error: _error,
        onAccount: () => unawaited(_fromAccount()),
        onArchive: limits == null ? null : () => unawaited(_fromArchive(limits)),
      );
    }
    return PopScope(
      canPop: !_running,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.dsImportTitle),
              // The sheet's height glides between the three views while they cross-fade.
              AnimatedSize(
                duration: AppMotion.of(context, AppMotion.emphasized),
                curve: AppMotion.glide,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.standard),
                  switchInCurve: AppMotion.enter,
                  switchOutCurve: AppMotion.exit,
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(animation),
                      child: child,
                    ),
                  ),
                  child: body,
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  static String _stepText(L10n l10n, DeepSeekImportEvent? step) => switch (step) {
    DeepSeekImportExport() => l10n.dsImportExporting,
    DeepSeekImportDownload(:final received, :final total) => l10n.dsImportDownloading(
      _mb(received),
      total == null ? '?' : _mb(total),
    ),
    DeepSeekImportProgress(:final done, :final total) => l10n.dsImportProgress(done, total),
    _ => l10n.dsImportStarting,
  };

  static double? _fraction(DeepSeekImportEvent? step) => switch (step) {
    DeepSeekImportDownload(:final received, total: final total?) when total > 0 => received / total,
    DeepSeekImportProgress(:final done, :final total) when total > 0 => done / total,
    _ => null,
  };

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  static String _failure(L10n l10n, String reason) => switch (reason) {
    'busy' => l10n.dsImportBusy,
    'signed-out' || 'no-chat-account' || 'no-chat-user' => l10n.dsImportSignedOut,
    'export-timeout' => l10n.dsImportExportTimeout,
    'account-request-failed' || 'export-failed' || 'download-failed' => l10n.dsImportExportFailed,
    'too-large' => l10n.dsImportTooLarge,
    'unreadable-archive' || 'missing-index' || 'unsupported-version' => l10n.dsImportNotExport,
    'no-conversations' => l10n.dsImportEmpty,
    'workspace-not-found' => l10n.dsImportNoWorkspace,
    _ => l10n.dsImportFailed,
  };
}

const _text = EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 16);
const _margin = EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12);

class _ChooseView extends StatelessWidget {
  const _ChooseView({super.key, required this.limits, required this.error, required this.onAccount, this.onArchive});

  final DeepSeekImportLimits? limits;
  final String? error;
  final VoidCallback onAccount;
  final VoidCallback? onArchive;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final limits = this.limits;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: _text,
          child: Text(
            limits == null ? l10n.dsImportUnavailable : l10n.dsImportHint(limits.maxSessions),
            style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
          ),
        ),
        ExpandReveal(
          open: error != null,
          child: Padding(
            padding: _margin,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: dsh.dangerContainer.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(AppIcons.error, size: 16, color: dsh.danger),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        error ?? '',
                        style: theme.textTheme.bodySmall!.copyWith(color: dsh.onDangerContainer, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (limits != null)
          SheetGroup(
            margin: _margin,
            children: [
              if (limits.account)
                ListPageRow(
                  icon: AppIcons.download,
                  title: l10n.dsImportFromAccount,
                  subtitle: l10n.dsImportFromAccountHint,
                  subtitleMaxLines: 2,
                  chevron: false,
                  onTap: onAccount,
                ),
              ListPageRow(
                icon: AppIcons.zip,
                title: l10n.dsImportFromArchive,
                subtitle: l10n.dsImportFromArchiveHint,
                subtitleMaxLines: 2,
                chevron: false,
                onTap: onArchive,
              ),
            ],
          ),
      ],
    );
  }
}

/// What the host is doing now, a bar that glides to each new count, and for
/// the account route the three phases with the current one lit.
class _RunningView extends StatelessWidget {
  const _RunningView({super.key, required this.step, required this.account, required this.onCancel});

  final DeepSeekImportEvent? step;
  final bool account;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final fraction = _DeepSeekImportPaneState._fraction(step);
    final phase = switch (step) {
      DeepSeekImportDownload() => 1,
      DeepSeekImportProgress() => 2,
      _ => 0,
    };
    final counted = switch (step) {
      final DeepSeekImportProgress progress => progress,
      _ => null,
    };
    return Padding(
      padding: _text,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (account) ...[
            _Phases(
              labels: [l10n.dsImportPhaseExport, l10n.dsImportPhaseDownload, l10n.dsImportPhaseWrite],
              current: phase,
            ),
            const SizedBox(height: 18),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                  child: Text(
                    counted == null ? _DeepSeekImportPaneState._stepText(l10n, step) : l10n.dsImportWriting,
                    key: ValueKey(step.runtimeType),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
              if (counted != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    SlidingNumber(counted.done, style: theme.textTheme.titleMedium),
                    Text(
                      ' / ${counted.total}',
                      style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary)),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (fraction == null)
            const LinearProgressIndicator()
          else
            TweenAnimationBuilder<double>(
              tween: Tween(end: fraction),
              duration: AppMotion.of(context, AppMotion.slow),
              curve: AppMotion.glide,
              builder: (context, value, _) => LinearProgressIndicator(value: value),
            ),
          const SizedBox(height: 10),
          Text(l10n.dsImportKeepsWritten, style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary)),
          const SizedBox(height: 8),
          Align(
            child: TextButton(
              onPressed: onCancel,
              style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
              child: Text(l10n.commonCancel),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「● 导出 ── ● 下载 ── ○ 写入」: past phases checked, the current one lit.
class _Phases extends StatelessWidget {
  const _Phases({required this.labels, required this.current});

  final List<String> labels;
  final int current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final duration = AppMotion.of(context, AppMotion.standard);
    return Row(
      children: [
        for (final (i, label) in labels.indexed) ...[
          if (i > 0)
            Expanded(
              child: AnimatedContainer(
                duration: duration,
                curve: AppMotion.std,
                height: 1.5,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                color: i <= current ? colors.primary.withValues(alpha: 0.5) : colors.outlineVariant,
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: duration,
                curve: AppMotion.std,
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < current
                      ? colors.primary
                      : i == current
                      ? colors.primary.withValues(alpha: 0.14)
                      : Colors.transparent,
                  border: Border.all(color: i <= current ? colors.primary : colors.outlineVariant, width: 1.5),
                ),
                child: i < current ? Icon(AppIcons.done, size: 11, color: colors.onPrimary) : null,
              ),
              const SizedBox(width: 6),
              AnimatedDefaultTextStyle(
                duration: duration,
                style: theme.textTheme.labelMedium!.copyWith(
                  color: i == current ? colors.onSurface : dsh.textTertiary,
                  fontWeight: i == current ? FontWeight.w600 : FontWeight.w400,
                ),
                child: Text(label),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A check that settles in, how many came over, and the way into the first.
class _DoneView extends StatelessWidget {
  const _DoneView({super.key, required this.done, required this.onOpen});

  final DeepSeekImportDone done;
  final void Function(String sessionId) onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final quiet = theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary);
    return Padding(
      padding: _text,
      child: Column(
        children: [
          const SizedBox(height: 4),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.6, end: 1),
            duration: AppMotion.of(context, AppMotion.slow),
            curve: AppMotion.glide,
            builder: (context, scale, child) => Opacity(
              opacity: ((scale - 0.6) / 0.4).clamp(0.0, 1.0),
              child: Transform.scale(scale: scale, child: child),
            ),
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(shape: BoxShape.circle, color: dsh.successContainer),
              child: Icon(AppIcons.done, size: 26, color: dsh.success),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l10n.dsImportDone(done.sessionIds.length),
            style: theme.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
          ),
          if (done.skipped.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(l10n.dsImportSkipped(done.skipped.length), style: quiet, textAlign: TextAlign.center),
          ],
          if (done.omittedByLimit > 0) ...[
            const SizedBox(height: 4),
            Text(l10n.dsImportOmitted(done.omittedByLimit), style: quiet, textAlign: TextAlign.center),
          ],
          if (done.sessionIds.isNotEmpty) ...[
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => onOpen(done.sessionIds.first),
              child: Text(l10n.dsImportOpen),
            ),
          ],
        ],
      ),
    );
  }
}
