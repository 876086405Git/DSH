import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../phone/phone_channel.dart';
import '../../state/phone_skills_state.dart';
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
class PhoneSkillScriptPage extends ConsumerWidget {
  const PhoneSkillScriptPage({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final detail = ref.watch(phoneSkillDetailProvider(name));
    final skill = detail.value;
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
                    onPressed: () => ref.invalidate(phoneSkillDetailProvider(name)),
                    child: Text(l10n.commonRetry),
                  ),
                ),
              ],
            )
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
                  // Without an observed field label the compiler stores the slot name; claim no field then.
                  subtitle: parameter.label == parameter.name ? null : l10n.phoneSkillScriptParamFrom(parameter.label),
                  chevron: false,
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
      ],
    );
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
