// Live zero-persistence preview for a Workshop theme pack.
//
// Calls [WorkshopRepository.prepareThemePreview] to load an already-installed
// theme or verify and unpack a remote archive into an isolated temp directory
// (never touching `<appSupport>/themes/` or SharedPreferences). Closing the
// sheet via any path—exit button, drag dismiss, system back, install, or
// unmount—guarantees [themePreviewOverrideProvider.clearThemePreview] and
// [WorkshopThemePreviewSession.dispose].

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/appearance_state.dart';
import '../../state/attachments.dart' show formatBytes;
import '../../state/workshop_dependencies.dart';
import '../../workshop/workshop_models.dart';
import '../../workshop/workshop_repository.dart';
import '../common/app_sheet.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/segmented_pill.dart';
import '../settings/appearance/theme_studio_preview.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'workshop_text.dart';

/// Opens the temporary theme preview sheet for [entry].
/// Returns `true` if the user chose "直接安装 / Install now", else `null`.
Future<bool?> showWorkshopThemePreviewSheet(
  BuildContext context,
  WorkshopEntry entry, {
  required bool canInstall,
  required String installLabel,
}) => showAppSheet<bool>(
  context,
  heightFactor: 0.90,
  builder: (_) => WorkshopThemePreviewSheet(
    entry: entry,
    canInstall: canInstall,
    installLabel: installLabel,
  ),
);

class WorkshopThemePreviewSheet extends ConsumerStatefulWidget {
  const WorkshopThemePreviewSheet({
    super.key,
    required this.entry,
    required this.canInstall,
    required this.installLabel,
  });

  final WorkshopEntry entry;
  final bool canInstall;
  final String installLabel;

  @override
  ConsumerState<WorkshopThemePreviewSheet> createState() => _WorkshopThemePreviewSheetState();
}

class _WorkshopThemePreviewSheetState extends ConsumerState<WorkshopThemePreviewSheet> {
  late final ThemePreviewOverrideController _previewOverride;
  CancelToken _cancel = CancelToken();
  WorkshopThemePreviewSession? _session;
  bool _loading = true;
  bool _verifying = false;
  int _received = 0;
  int? _total;
  String? _errorCode;

  StudioPreviewPage _page = StudioPreviewPage.chat;
  bool _previewDark = false;
  bool _brightnessInitialized = false;
  bool _glassBlur = true;
  bool _applyAcrossApp = false;
  bool _ownsOverride = false;
  bool _cleaned = false;
  ThemeData? _resolvedTheme;

  @override
  void initState() {
    super.initState();
    _previewOverride = ref.read(themePreviewOverrideProvider.notifier);
    unawaited(_prepare());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_brightnessInitialized) {
      _brightnessInitialized = true;
      _previewDark = Theme.of(context).brightness == Brightness.dark;
    }
    final blur = DshSurfaces.of(context).blurEnabled;
    if (blur != _glassBlur) {
      _glassBlur = blur;
      _resolvedTheme = null;
    }
  }

  @override
  void dispose() {
    _cleanup(fromDispose: true);
    super.dispose();
  }

  void _cleanup({bool fromDispose = false}) {
    if (_cleaned) return;
    _cleaned = true;
    _cancel.cancel();
    final session = _session;
    _session = null;
    final clearOverride = _ownsOverride;
    _ownsOverride = false;

    void releaseSession() {
      if (session != null) unawaited(session.dispose());
    }

    if (!clearOverride) {
      releaseSession();
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    final locked = fromDispose &&
        phase != SchedulerPhase.idle &&
        phase != SchedulerPhase.postFrameCallbacks;
    if (locked) {
      Future<void>.microtask(() {
        try {
          _previewOverride.clearThemePreview();
        } on Object {
          // Container already disposed.
        }
        releaseSession();
      });
    } else {
      try {
        _previewOverride.clearThemePreview();
      } on Object {
        // Container already disposed.
      }
      releaseSession();
    }
  }

  Future<void> _prepare() async {
    if (_cleaned) return;
    _cancel.cancel();
    _cancel = CancelToken();
    final token = _cancel;
    if (mounted) {
      setState(() {
        _loading = true;
        _verifying = false;
        _received = 0;
        _total = null;
        _errorCode = null;
      });
    }
    try {
      final repo = await ref.read(workshopRepositoryProvider.future);
      if (!mounted || _cleaned || token.isCancelled) return;
      final session = await repo.prepareThemePreview(
        widget.entry,
        cancel: token,
        onProgress: (progress) {
          if (!mounted || _cleaned || token.isCancelled) return;
          setState(() {
            _received = progress.received;
            _total = progress.total;
          });
        },
        onVerifying: () {
          if (!mounted || _cleaned || token.isCancelled) return;
          setState(() => _verifying = true);
        },
      );
      if (!mounted || _cleaned || token.isCancelled) {
        unawaited(session.dispose());
        return;
      }
      setState(() {
        _session = session;
        _loading = false;
        _verifying = false;
        _resolvedTheme = null;
      });
    } on Object catch (error) {
      if (!mounted || _cleaned || token.isCancelled) return;
      setState(() {
        _loading = false;
        _verifying = false;
        _errorCode = workshopLocalError(error).code;
      });
    }
  }

  ThemeData _themeFor(WorkshopThemePreviewSession session) {
    return _resolvedTheme ??= (_previewDark ? buildDarkTheme : buildLightTheme)(
      accent: AppAccent.fromThemePack(session.pack),
      glassBlur: _glassBlur,
      glyphLocale: AppLocale.glyphLocaleFor(AppLocale.current),
      locale: AppLocale.current,
      themePack: session.pack,
      loadedFonts: session.fonts,
    );
  }

  void _toggleApplyAcrossApp(bool value) {
    final session = _session;
    if (session == null || _cleaned) return;
    Feel.toggle(value);
    setState(() => _applyAcrossApp = value);
    if (value) {
      _ownsOverride = true;
      _previewOverride.startThemePreview(pack: session.pack, fonts: session.fonts);
    } else if (_ownsOverride) {
      _ownsOverride = false;
      _previewOverride.clearThemePreview();
    }
  }

  void _close() {
    _cleanup();
    if (mounted) Navigator.of(context).pop();
  }

  void _installNow() {
    _cleanup();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (_cleaned) return const SizedBox.shrink();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final title = workshopTitleOf(widget.entry.metadata, locale);
    final session = _session;

    Widget body;
    if (_loading) {
      final total = _total;
      final fraction = !_verifying && total != null && total > 0 ? (_received / total).clamp(0.0, 1.0) : null;
      final statusLabel = _verifying
          ? l10n.workshopPhaseVerifying
          : (total != null && total > 0 ? l10n.workshopPhaseDownloading : l10n.workshopThemePreviewLoading);
      body = Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  strokeCap: StrokeCap.round,
                  value: fraction,
                ),
              ),
              const SizedBox(height: 14),
              Text(statusLabel, style: theme.textTheme.titleSmall),
              if (!_verifying && total != null && total > 0) ...[
                const SizedBox(height: 6),
                Text(
                  l10n.workshopProgressBytes(formatBytes(_received), formatBytes(total)),
                  style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                ),
              ],
            ],
          ),
        ),
      );
    } else if (_errorCode != null || session == null) {
      body = Center(
        child: EmptyView(
          icon: AppIcons.warning,
          title: l10n.workshopThemePreviewTitle,
          message: workshopErrorLine(l10n, _errorCode ?? 'workshop_bad_response'),
          actionLabel: l10n.commonRetry,
          onAction: () => unawaited(_prepare()),
        ),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedPill<StudioPreviewPage>(
                  segments: [
                    PillSegment(StudioPreviewPage.chat, l10n.workshopThemePreviewTabChat),
                    PillSegment(StudioPreviewPage.newChat, l10n.workshopThemePreviewTabNew),
                  ],
                  selected: _page,
                  onChanged: (next) => setState(() => _page = next),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 124,
                child: SegmentedPill<bool>(
                  segments: [
                    PillSegment(false, l10n.workshopThemePreviewLight),
                    PillSegment(true, l10n.workshopThemePreviewDark),
                  ],
                  selected: _previewDark,
                  onChanged: (dark) => setState(() {
                    _previewDark = dark;
                    _resolvedTheme = null;
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ThemeStudioPreview(
            key: ValueKey((session.pack.id, _page, _previewDark)),
            theme: _themeFor(session),
            page: _page,
            height: 290,
          ),
          const SizedBox(height: 16),
          ListPageCard(
            margin: EdgeInsets.zero,
            children: [
              ListPageRow(
                icon: AppIcons.preview,
                title: l10n.workshopThemePreviewApplyApp,
                subtitle: l10n.workshopThemePreviewApplyHint,
                subtitleMaxLines: 2,
                trailing: Switch(
                  key: const ValueKey('workshop-theme-preview-apply-switch'),
                  value: _applyAcrossApp,
                  onChanged: _toggleApplyAcrossApp,
                ),
                onTap: () => _toggleApplyAcrossApp(!_applyAcrossApp),
              ),
            ],
          ),
          if (_applyAcrossApp) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(AppIcons.info, size: 15, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    l10n.workshopThemePreviewActiveBanner,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary),
                  ),
                ),
              ],
            ),
          ],
        ],
      );
    }

    return PopScope<bool>(
      onPopInvokedWithResult: (_, _) => _cleanup(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            '${l10n.workshopThemePreviewTitle} · $title',
          ),
          Expanded(child: body),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  OutlinedButton(
                    key: const ValueKey('workshop-theme-preview-stop'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                    onPressed: _close,
                    child: Text(l10n.workshopThemePreviewStop),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('workshop-theme-preview-install'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      onPressed: widget.canInstall && session != null ? _installNow : null,
                      child: Text(
                        widget.canInstall ? l10n.workshopThemePreviewInstall : widget.installLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
