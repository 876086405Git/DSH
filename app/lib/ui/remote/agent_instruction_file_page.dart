// One instruction file an external agent reads (CLAUDE.md, AGENTS.md), read
// and written on the Host through the open session: the text in a mono
// field, one pinned 「保存」, as 添加 API Key is laid out.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_settings_state.dart';
import '../common/discard_guard.dart';
import '../common/smooth_size.dart';
import '../features/feature_widgets.dart';
import '../providers/provider_widgets.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// `/w/app/CLAUDE.md` → `CLAUDE.md`.
String instructionFileName(String path) => path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).lastOrNull ?? path;

class AgentInstructionFilePage extends ConsumerStatefulWidget {
  const AgentInstructionFilePage({super.key, required this.backendId, required this.path, required this.exists});

  static Route<void> route({required String backendId, required String path, required bool exists}) =>
      MaterialPageRoute<void>(
        builder: (_) => AgentInstructionFilePage(backendId: backendId, path: path, exists: exists),
      );

  final String backendId;
  final String path;

  /// False: the file is not there yet, and saving creates it.
  final bool exists;

  @override
  ConsumerState<AgentInstructionFilePage> createState() => _AgentInstructionFilePageState();
}

class _AgentInstructionFilePageState extends ConsumerState<AgentInstructionFilePage> {
  final _text = TextEditingController();
  late final AgentChatController _controller = ref.read(agentChatProvider.notifier);

  /// What the Host has; the page is unsaved while the field differs.
  var _clean = '';
  late var _loading = widget.exists;
  Object? _loadError;
  var _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.exists) unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final text = await _controller.instructionFile(widget.path);
      if (!mounted) return;
      setState(() {
        _text.text = _clean = text;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loadError = error;
          _loading = false;
        });
      }
    }
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _controller.saveInstructionFile(widget.path, _text.text);
      Feel.finished();
      // A new file is there now.
      ref.invalidate(agentInventoryProvider(widget.backendId));
      _clean = _text.text;
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = agentOpUnsupported(error)
            ? l10n.agentInventoryUpdateHostHint
            : l10n.agentInstructionSaveFailed(error is DshException ? error.message : '$error');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = instructionFileName(widget.path);
    if (_loading) return AppPage.list(title: title, children: const [FeatureLoading()]);
    if (_loadError case final error?) {
      return AppPage.list(
        title: title,
        children: [
          if (agentOpUnsupported(error))
            FeatureMessage(
              icon: AppIcons.checkUpdate,
              title: l10n.agentInventoryUpdateHost,
              body: l10n.agentInventoryUpdateHostHint,
            )
          else
            FeatureMessage.error(
              title: l10n.agentInstructionLoadFailed,
              error: error,
              onRetry: () => unawaited(_load()),
            ),
        ],
      );
    }

    final page = AppPage.list(
      title: title,
      children: [
        SettingsSection(
          children: [
            FormFieldGroup(
              children: [
                FormFieldBlock(
                  label: widget.path,
                  helper: widget.exists ? null : l10n.agentInstructionNew,
                  child: TextField(
                    controller: _text,
                    enabled: !_saving,
                    minLines: 12,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    style: AppType.mono(size: 13.5, color: scheme.onSurface, height: 1.5),
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(hintText: l10n.agentInstructionPlaceholder),
                  ),
                ),
              ],
            ),
          ],
        ),
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: _error == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).danger),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: FormBottomBar.height),
      ],
    );

    return DiscardGuard(
      listenable: _text,
      isDirty: () => !_saving && _text.text != _clean,
      child: Stack(
        children: [
          page,
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.viewInsetsOf(context).bottom,
            child: FormBottomBar(
              child: FilledButton(
                onPressed: _saving ? null : () => unawaited(_save()),
                child: _saving
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                          ),
                          const SizedBox(width: 10),
                          Text(l10n.agentApiKeySaving),
                        ],
                      )
                    : Text(l10n.commonSave),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
