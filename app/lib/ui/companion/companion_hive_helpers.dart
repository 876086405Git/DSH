// 「默认找谁帮忙」: whom she asks when the person names nobody.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_hive.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_known_state.dart';
import '../../state/hive_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../hive/hive_bits.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';

/// What the Host in use calls [id]; its bare name when it is not there.
String _label(List<KnownAgent> known, String id) =>
    known.where((agent) => agent.id == id).firstOrNull?.label ?? id.replaceFirst('acp:', '');

class CompanionHelpersTile extends ConsumerWidget {
  const CompanionHelpersTile({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, picked = ref.watch(companionHiveHelpersProvider), known = ref.watch(knownAgentsProvider);
    return SettingsTile(
      key: const ValueKey('companion-helpers'),
      icon: AppIcons.hive,
      tint: 3,
      title: l10n.companionHiveHelpers,
      value: Text(switch (picked) {
        null => l10n.companionHiveHelpersAll,
        [final one] => hiveAgentName(one, _label(known, one)),
        _ => l10n.companionHiveHelpersCount(picked.length),
      }),
      onTap: onTap,
    );
  }
}

Future<void> showCompanionHelpersSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const CompanionHelpersSheet());

class CompanionHelpersSheet extends ConsumerWidget {
  const CompanionHelpersSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), picked = ref.watch(companionHiveHelpersProvider);
    // The Host in use is the last of them.
    final here = ref.watch(hiveSourcesProvider).last.view.agents, known = ref.watch(knownAgentsProvider);
    final gone = [
      for (final id in picked ?? const <String>[])
        if (!here.any((agent) => agent.id == id)) id,
    ];
    void pick(List<String>? agents) => unawaited(ref.read(companionHiveHelpersProvider.notifier).pick(agents));
    Widget agent(String id, String label, {bool away = false}) {
      final on = picked?.contains(id) ?? false, name = hiveAgentName(id, label);
      return SettingsTile(
        leading: HiveMark(id, name: name, size: 26),
        title: name,
        subtitle: away ? l10n.companionHiveHelpersNotHere : null,
        chevron: false,
        trailing: on ? const Icon(AppIcons.selected, size: 20) : null,
        onTap: () => pick([
          for (final each in picked ?? const <String>[])
            if (each != id) each,
          if (!on) id,
        ]),
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.companionHiveHelpers),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 8, 0, SheetTitleBar.inset + 8, 12),
              child: Text(l10n.companionHiveHelpersAbout, style: theme.textTheme.bodySmall),
            ),
            SheetGroup(
              margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
              children: [
                SettingsTile(
                  icon: AppIcons.hive,
                  tinted: false,
                  title: l10n.companionHiveHelpersAll,
                  subtitle: l10n.companionHiveHelpersAllAbout,
                  chevron: false,
                  trailing: picked == null ? const Icon(AppIcons.selected, size: 20) : null,
                  onTap: () => pick(null),
                ),
              ],
            ),
            if (here.isEmpty && gone.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 8, 0, SheetTitleBar.inset + 8, 16),
                child: Text(l10n.companionHiveHelpersNobody, style: theme.textTheme.bodySmall),
              )
            else
              SheetGroup(
                margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                children: [
                  for (final (:id, :label) in here) agent(id, label),
                  for (final id in gone)
                    agent(id, _label(known, id), away: true),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
