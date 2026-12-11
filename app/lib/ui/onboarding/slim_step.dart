// First run, right after 本机 or 远程主机 (工作): 要精简一点吗? 完整 keeps
// everything; 精简 goes on to what won't be used, and that is put away
// (lib/state/slim_mode_state.dart). 设置 › 界面 › 精简模式 changes it after.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/slim_mode_state.dart';
import '../access/access_widgets.dart' show AccessActions, CheckRow;
import '../settings/settings_widgets.dart';
import '../settings/slim_mode_section.dart' show SlimFeatureText;
import '../theme/app_icons.dart';
import 'onboarding_scaffold.dart';
import 'runtime_choice.dart' show RuntimeOptionCard;

/// ```
///   ▣  要精简一点吗？                      ▣  哪些用不上？
///      用不上的可以先收起来                    勾上的先收起来…
///   ╭ ▣ 完整                  ◉ ╮        ╭──────────────────────────╮
///   │   所有功能都在               │        │ ♡ 伙伴小屋            ☐ │
///   ╰──────────────────────────╯        │ ▢ 酒馆                ☑ │
///   ╭ ▣ 精简模式              ○ ╮   →    │ ☺ 桌宠                ☐ │
///   │   挑掉用不上的               │        │ ⌂ 鲸屿卡片            ☐ │
///   ╰──────────────────────────╯        │ ⚇ 社区                ☑ │
///   (           继续           )         ╰──────────────────────────╯
///                                        (         收起所选         )
///                                                    返回
/// ```
///
/// 完整 is chosen to begin with, so 继续 changes nothing; on the second page
/// nothing is ticked until the person ticks it.
class SlimStepPage extends ConsumerStatefulWidget {
  const SlimStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<SlimStepPage> createState() => _SlimStepPageState();
}

class _SlimStepPageState extends ConsumerState<SlimStepPage> {
  bool _slim = false;
  bool _picking = false;
  final _away = <SlimFeature>{};

  void _continue() {
    if (_slim) return setState(() => _picking = true);
    unawaited(ref.read(slimModeProvider.notifier).set(const {}));
    widget.onDone();
  }

  void _putAway() {
    unawaited(ref.read(slimModeProvider.notifier).set({..._away}));
    widget.onDone();
  }

  void _toggle(SlimFeature feature) =>
      setState(() => _away.contains(feature) ? _away.remove(feature) : _away.add(feature));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final Widget page;
    if (_picking) {
      page = OnboardingScaffold(
        key: const ValueKey('slim-pick'),
        children: [
          const Spacer(),
          OnboardingHeader(icon: AppIcons.slimMode, title: l10n.slimPickTitle, message: l10n.slimPickMessage),
          const SizedBox(height: 28),
          SettingsSection(
            key: const ValueKey('slim-pick-card'),
            margin: EdgeInsets.zero,
            children: [
              for (final feature in SlimFeature.values)
                CheckRow(
                  inkKey: ValueKey('slim-feature-${feature.name}'),
                  checkKey: ValueKey('slim-check-${feature.name}'),
                  icon: feature.icon,
                  title: feature.title(l10n),
                  lines: [(text: feature.detail(l10n), color: null)],
                  selected: _away.contains(feature),
                  onTap: () => _toggle(feature),
                ),
            ],
          ),
          const Spacer(flex: 2),
          const SizedBox(height: 24),
          AccessActions(
            primary: l10n.slimPickConfirm,
            onPrimary: _away.isEmpty ? null : _putAway,
            secondary: [(l10n.commonBack, () => setState(() => _picking = false))],
          ),
        ],
      );
    } else {
      page = OnboardingScaffold(
        key: const ValueKey('slim-choose'),
        children: [
          const Spacer(),
          OnboardingHeader(icon: AppIcons.slimMode, title: l10n.slimStepTitle, message: l10n.slimStepMessage),
          const SizedBox(height: 28),
          RuntimeOptionCard(
            key: const ValueKey('slim-option-full'),
            icon: AppIcons.allFeatures,
            title: l10n.slimStepFull,
            detail: l10n.slimStepFullDetail,
            selected: !_slim,
            onTap: () => setState(() => _slim = false),
          ),
          const SizedBox(height: RuntimeOptionCard.gap),
          RuntimeOptionCard(
            key: const ValueKey('slim-option-slim'),
            icon: AppIcons.slimMode,
            title: l10n.slimTitle,
            detail: l10n.slimStepSlimDetail,
            selected: _slim,
            onTap: () => setState(() => _slim = true),
          ),
          const Spacer(flex: 2),
          const SizedBox(height: 24),
          FilledButton(key: const ValueKey('slim-continue'), onPressed: _continue, child: Text(l10n.commonContinue)),
        ],
      );
    }
    return OnboardingSwitcher(forward: _picking, child: page);
  }
}
