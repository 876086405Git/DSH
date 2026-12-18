// The ways into the hive: a card on the list of agents, and a row where Hosts are switched.
// Both say what the agents are up to together, in a line.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/hive_state.dart';
import '../../state/settings_state.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_map.dart' show HiveTint;
import 'hive_page.dart';

class HiveEntry extends ConsumerWidget {
  const HiveEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, model = ref.watch(hiveProvider);
    // With nobody to see there is nothing to enter.
    if (model.agents == 0) return const SizedBox.shrink();
    final room = model.rooms.where((room) => room.question != null).firstOrNull ?? model.rooms.firstOrNull;
    final (status, mine) = room == null
        ? (l10n.hiveSubtitle, false)
        : roomStatus(l10n, room, model, ref.read(hiveClockProvider)());
    final marks = [
      for (final cell in model.cells.values)
        if (!cell.isYou) (agent: cell.agent, name: cell.name),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: HivePane(
        onTap: () => unawaited(Navigator.of(context).push(HivePage.route())),
        label: '${l10n.hiveTitle}，$status',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
          child: Row(
            spacing: 12,
            children: [
              Icon(AppIcons.hive, size: 24, color: HiveTint.of(context).honey),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.hiveTitle, style: theme.textTheme.titleMedium),
                    Text(
                      status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mine ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              HiveMarkStack(marks, size: 22),
              Icon(AppIcons.disclosure, size: 15, color: DshColors.of(context).textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same way in as a row of a sheet. It is there with nobody in the hive too: that is
/// where the first room is opened from.
class HiveEntryTile extends ConsumerWidget {
  const HiveEntryTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Nothing is connected to for a row in a sheet: it says what goes on only for somebody the
    // hive is already watched for, as the key in the chat's header does.
    final watched =
        ref.watch(activeAgentBackendProvider) != null || ref.watch(settingsProvider.select((s) => s.hiveSeen));
    final model = watched
        ? ref.watch(hiveNearProvider)
        : const HiveModel(devices: [], cells: {}, rooms: [], events: []);
    final room = model.rooms.where((room) => room.question != null).firstOrNull ?? model.rooms.firstOrNull;
    final status = room != null
        ? roomStatus(l10n, room, model, ref.read(hiveClockProvider)()).$1
        : model.agents <= 0
        ? l10n.hiveSubtitle
        : model.busy > 0
        ? l10n.hiveCounts(model.devices.length, model.agents, model.busy)
        : l10n.hiveCountsQuiet(model.devices.length, model.agents);
    final marks = [
      for (final cell in model.cells.values)
        if (!cell.isYou) (agent: cell.agent, name: cell.name),
    ];
    return SettingsTile(
      key: const ValueKey('hive-entry-tile'),
      icon: AppIcons.hive,
      tinted: false,
      title: l10n.hiveTitle,
      subtitle: status,
      trailing: marks.isEmpty ? null : HiveMarkStack(marks, size: 20),
      onTap: () {
        final navigator = Navigator.of(context);
        navigator.pop();
        unawaited(navigator.push(HivePage.route()));
      },
    );
  }
}
