import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../phone/phone_channel.dart';
import '../../state/phone_skills_state.dart';
import '../bots/bot_sheets.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../features/feature_kit.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'phone_skill_script_text.dart';
import 'phone_skills_page.dart';
import 'phone_widgets.dart';

/// 回放脚本: a learned skill's script in plain words, its parameters and the
/// steps the phone replays in order.
class PhoneSkillScriptPage extends ConsumerStatefulWidget {
  const PhoneSkillScriptPage({super.key, required this.name});

  final String name;

  @override
  ConsumerState<PhoneSkillScriptPage> createState() => _PhoneSkillScriptPageState();
}

class _PhoneSkillScriptPageState extends ConsumerState<PhoneSkillScriptPage> {
  // Names identify the current script's parameters. Keep old rows from starting
  // another rename until the saved names have been read back into this page.
  bool _renaming = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final detail = ref.watch(phoneSkillDetailProvider(widget.name));
    final skill = detail.hasError ? null : detail.value;
    final script = skill?.script;
    if (skill == null || script == null) {
      return AppPage.list(
        title: l10n.phoneSkillScriptTitle,
        children: [
          // Same as the skill page: a failed load says why and offers a retry.
          if (detail.hasError)
            ListPageCard(
              children: [
                ListPageRow(
                  icon: AppIcons.error,
                  title: switch (detail.error) {
                    final PhoneSkillException e => skillErrorText(context, e),
                    _ => l10n.phoneSkillErrorUnavailable,
                  },
                  titleMaxLines: 3,
                  trailing: TextButton(
                    onPressed: () => ref.invalidate(phoneSkillDetailProvider(widget.name)),
                    child: Text(l10n.commonRetry),
                  ),
                ),
              ],
            )
          else if (skill != null)
            PageFootnote(l10n.phoneSkillScriptGone)
          else
            const QuietSpinner(padding: EdgeInsets.symmetric(vertical: 32)),
        ],
      );
    }
    final packages = {
      for (final app in script.apps) app.packageName,
      for (final step in script.steps)
        if (step['do'] == 'open' && step['app'] is String) step['app'] as String,
    };
    final info = packages.isEmpty ? null : ref.watch(phoneAppInfoProvider(appInfoKey(packages))).value;
    final words = ScriptStepText(l10n, appLabels: {for (final e in (info ?? const {}).entries) e.key: e.value.label});
    return AppPage.list(
      title: l10n.phoneSkillScriptTitle,
      children: [
        if (script.parameters.isNotEmpty) ...[
          ListPageCard(
            title: l10n.phoneSkillScriptParameters,
            children: [
              for (final parameter in script.parameters)
                ListPageRow(
                  title: '〔${parameter.name}〕',
                  // New unknown labels are empty; keep the legacy name-equality display rule.
                  subtitle: parameter.label.isEmpty || parameter.label == parameter.name
                      ? null
                      : l10n.phoneSkillScriptParamFrom(parameter.label),
                  trailing: Icon(AppIcons.edit, size: 18, color: DshColors.of(context).textTertiary),
                  chevron: false,
                  onTap: () => unawaited(_rename(context, ref, skill, parameter)),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        ListPageCard(
          title: l10n.phoneSkillScriptStepsTitle,
          children: [
            for (final (index, step) in script.steps.indexed) _StepRow(number: index + 1, text: words.describe(step)),
          ],
        ),
        PageFootnote([l10n.phoneSkillScriptNote, if (skill.needsRelearn) l10n.phoneSkillScriptRelearn].join('\n')),
        const SizedBox(height: 24),
        ListPageCard(
          children: [
            ListPageRow(
              key: const ValueKey('phone-skill-script-remove'),
              icon: AppIcons.close,
              title: l10n.phoneSkillScriptRemove,
              danger: true,
              chevron: false,
              onTap: () => unawaited(_remove(context, ref)),
            ),
          ],
        ),
      ],
    );
  }

  /// Steps and selectors are not editable here: a wrong one is fixed by doing the task again.
  Future<void> _rename(BuildContext context, WidgetRef ref, PhoneSkill displayedSkill, PhoneSkillScriptParameter parameter) async {
    if (_renaming) return;
    // A readback can finish before the next frame replaces this row's callback.
    final detail = ref.read(phoneSkillDetailProvider(widget.name));
    if (!detail.hasValue || detail.hasError || !identical(detail.value, displayedSkill)) return;
    _renaming = true;
    final l10n = context.l10n;
    try {
      final next = (await showTextEditSheet(
        context,
        title: l10n.phoneSkillScriptRenameTitle,
        initial: parameter.name,
        hint: l10n.phoneSkillScriptRenameHint,
      ))?.trim();
      if (next == null || next.isEmpty || next == parameter.name || !context.mounted) return;
      await ref.read(phoneSkillsProvider.notifier).renameScriptParameter(
        widget.name, parameter.name, next, expectedTarget: displayedSkill.script!.renameTarget(parameter),
      );
      if (!context.mounted) return;
      await ref.read(phoneSkillDetailProvider(widget.name).future);
      if (context.mounted) showBriefNotice(context, l10n.phoneSkillScriptRenamed);
    } on PhoneSkillException catch (e) {
      if (context.mounted) showBriefNotice(context, skillErrorText(context, e));
    } finally {
      _renaming = false;
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.phoneSkillScriptRemoveTitle),
        content: Text(l10n.phoneSkillScriptRemoveBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: DshColors.of(dialog).danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.phoneSkillScriptRemoveConfirm),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    final page = ModalRoute.of(context);
    try {
      await ref.read(phoneSkillsProvider.notifier).removeScript(widget.name);
      if (!context.mounted) return;
      showBriefNotice(context, l10n.phoneSkillScriptRemoved);
      // Already left (possibly still animating out): nothing to close.
      if (page == null || !page.isActive) return;
      // A rename sheet opened while removal ran sits above this page: close it, then the page.
      final navigator = Navigator.of(context);
      navigator.popUntil((route) => route == page);
      navigator.pop();
    } on PhoneSkillException catch (e) {
      if (context.mounted) showBriefNotice(context, skillErrorText(context, e));
    }
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.number, required this.text});

  final int number;
  final (String, String?) text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final (action, expect) = text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Text('$number', style: theme.textTheme.bodyMedium?.copyWith(color: dsh.textTertiary, height: 1.5)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(action, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
                if (expect != null)
                  Text(expect, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
