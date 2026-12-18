// 「拉一个群」: what should come of it, how they go about it, who joins (from any device), and
// where.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show agentNewChatCwdProvider;
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart' show activeHostProvider;
import '../../state/settings_state.dart';
import '../common/expand_reveal.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../workspace/workspaces_page.dart' show WorkspacesPage;
import 'hive_bits.dart';
import 'hive_how.dart';
import 'hive_mode_badge.dart';

/// The room opened, once it is there; null when the person left it.
Future<String?> showNewRoomSheet(BuildContext context) =>
    showAppSheet<String>(context, isScrollControlled: true, builder: (_) => const _NewRoomSheet());

class _NewRoomSheet extends ConsumerStatefulWidget {
  const _NewRoomSheet();

  @override
  ConsumerState<_NewRoomSheet> createState() => _NewRoomSheetState();
}

class _NewRoomSheetState extends ConsumerState<_NewRoomSheet> {
  final _text = TextEditingController();

  /// Who joins, in the order they were picked.
  List<_Pick>? _picked;

  /// Who of them starts on it at once; the first who joins while the person names none.
  List<_Pick> _first = const [];

  /// Per-agent permission mode overrides keyed by [_pickKey].
  final _modes = <String, String>{};
  bool _each = false, _opening = false;

  String _pickKey(_Pick pick) => '${pick.device.host.kind.name}:${pick.device.host.id}/${pick.agent.id}';

  String _modeOf(_Pick pick) {
    final key = _pickKey(pick);
    if (_modes[key] case final chosen?) return chosen;
    final saved = pick.device.defaultModes[pick.agent.id];
    if (saved != null && saved.isNotEmpty) return saved;
    return hiveDefaultModeFor(pick.agent.id);
  }

  Future<void> _pickMode(_Pick pick) async {
    final chosen = await showHiveSeatModeSheet(
      context,
      agentId: pick.agent.id,
      name: hiveAgentName(pick.agent.id, pick.agent.label),
      currentMode: _modeOf(pick),
    );
    if (chosen != null && mounted) setState(() => _modes[_pickKey(pick)] = chosen);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// The room lives on the device of the first agent; the others are named with theirs.
  Future<void> _start(List<_Pick> picked, List<_Pick> first) async {
    if (_opening) return;
    Feel.press();
    setState(() => _opening = true);
    final navigator = Navigator.of(context), cwd = ref.read(agentNewChatCwdProvider);
    final home = picked.first.device, active = ref.read(activeHostProvider);
    final hostId = home.direct ? home.view.id : home.watch!.view.id;
    final far = [for (final pick in picked) pick.device].where((device) => device != home && device.host == active);
    String name(_Pick pick) => (hostId.isEmpty ? pick.device == home : pick.device.view.id == hostId)
        ? pick.agent.id
        : '${pick.agent.id}@${pick.device.view.id}';
    String? room;
    await hiveTry(context, () async {
      room = await home.watch!.openRoom(
        text: _text.text.trim(),
        agents: picked.map(name).toList(),
        cwd: cwd,
        folders: {if (cwd != null && cwd.isNotEmpty && far.isNotEmpty) far.first.view.id: cwd},
        modes: {for (final pick in picked) name(pick): _modeOf(pick)},
        each: _each,
        first: _each ? const [] : first.map(name).toList(),
      );
    });
    if (!mounted) return;
    if (room == null) return setState(() => _opening = false);
    navigator.pop(room);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final devices = [
      for (final device in ref.watch(hiveSourcesProvider))
        if (device.watch != null && device.view.agents.isNotEmpty) device,
    ];
    final across = ref.watch(settingsProvider.select((settings) => settings.hiveAcross));
    final all = [
      for (final device in devices)
        for (final agent in device.view.agents) (device: device, agent: agent),
    ];
    bool same(_Pick a, _Pick b) => a.device.host == b.device.host && a.agent.id == b.agent.id;
    // Where most can join, unless the person says otherwise.
    final preferred = devices.isEmpty
        ? null
        : devices.reduce((a, b) => b.view.agents.length >= a.view.agents.length ? b : a);
    final wanted = _picked ?? (preferred == null ? const <_Pick>[] : all.where((pick) => pick.device == preferred).take(3));
    final picked = [for (final pick in wanted) ?all.where((each) => same(each, pick)).firstOrNull];
    void toggle(_Pick pick) => setState(() {
      final on = picked.any((each) => same(each, pick));
      _picked = [
        for (final each in picked)
          if (on ? !same(each, pick) : across || each.device.host == pick.device.host) each,
        if (!on) pick,
      ];
    });
    final cwd = ref.watch(agentNewChatCwdProvider), spread = {for (final pick in picked) pick.device.host}.length > 1;
    final head = theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    Widget part(String title, Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 16, SheetTitleBar.inset + 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(title, style: head),
          child,
        ],
      ),
    );
    String named(_Pick pick) => hiveAgentName(pick.agent.id, pick.agent.label);
    // In the order they joined: the first of them works out the parts.
    final chosen = [
      for (final pick in picked)
        if (_first.any((each) => same(each, pick))) pick,
    ];
    final starters = chosen.isEmpty ? picked.take(1).toList() : chosen;
    final first = picked.isEmpty ? '' : named(_each ? picked.first : starters.first);
    final along = starters.skip(1).map(named).join(l10n.localeName.startsWith('zh') ? '、' : ', ');

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: 14 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.hiveNewRoom),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: HivePane(
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 8,
                    onChanged: (_) => setState(() {}),
                    style: theme.textTheme.bodyLarge,
                    decoration: InputDecoration(
                      hintText: l10n.hiveNewRoomHint,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(color: DshColors.of(context).textTertiary),
                      contentPadding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              part(
                l10n.hiveHow,
                Row(
                  spacing: 10,
                  children: [
                    for (final each in [false, true])
                      Expanded(
                        child: HiveHow(each: each, on: _each == each, onTap: () => setState(() => _each = each)),
                      ),
                  ],
                ),
              ),
              part(
                l10n.hiveNewRoomWho,
                Column(
                  key: const ValueKey('new-room-who'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    for (final device in devices) ...[
                      if (devices.length > 1)
                        Row(
                          spacing: 6,
                          children: [
                            Icon(device.mobile ? AppIcons.thisPhone : AppIcons.computer, size: 14, color: quiet?.color),
                            Flexible(
                              child: Text(device.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
                            ),
                          ],
                        ),
                      Padding(
                        padding: EdgeInsets.only(bottom: device == devices.last ? 0 : 4),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final pick in all.where((each) => each.device == device))
                              HiveKey(
                                label: hiveAgentName(pick.agent.id, pick.agent.label),
                                leading: HiveMark(pick.agent.id, name: pick.agent.label),
                                on: picked.any((each) => same(each, pick)),
                                height: 36,
                                onTap: () => toggle(pick),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // Per-agent permission setup: independent per selected member in both
              // normal (split) and each modes.
              if (picked.isNotEmpty)
                part(
                  l10n.hiveNewRoomPermissions,
                  HivePane(
                    key: const ValueKey('new-room-modes'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (index, pick) in picked.indexed) ...[
                            if (index > 0)
                              Divider(
                                height: 1,
                                thickness: 0.5,
                                indent: 12,
                                endIndent: 12,
                                color: DshColors.of(context).textTertiary.withValues(alpha: 0.2),
                              ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              child: Row(
                                spacing: 8,
                                children: [
                                  HiveMark(pick.agent.id, name: pick.agent.label, size: 22),
                                  Expanded(
                                    child: Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: named(pick),
                                            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                                          ),
                                          if (spread)
                                            TextSpan(
                                              text: ' · ${pick.device.name}',
                                              style: quiet,
                                            ),
                                        ],
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  HiveModeBadge(
                                    key: ValueKey('new-room-mode-${pick.device.view.id}/${pick.agent.id}'),
                                    mode: _modeOf(pick),
                                    memberName: named(pick),
                                    onTap: () => unawaited(_pickMode(pick)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              // Who starts on it, when there is somebody to leave out.
              ExpandReveal(
                open: !_each && picked.length > 1,
                child: part(
                  l10n.hiveNewRoomFirst,
                  Wrap(
                    key: const ValueKey('new-room-first'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final pick in picked)
                        HiveKey(
                          label: named(pick),
                          leading: HiveMark(pick.agent.id, name: pick.agent.label),
                          on: starters.any((each) => same(each, pick)),
                          height: 36,
                          onTap: () => setState(() {
                            final on = starters.any((each) => same(each, pick));
                            // Somebody has to.
                            if (on && starters.length == 1) return;
                            _first = [
                              for (final each in starters)
                                if (!on || !same(each, pick)) each,
                              if (!on) pick,
                            ];
                          }),
                        ),
                    ],
                  ),
                ),
              ),
              part(
                l10n.hiveNewRoomWhere,
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    HiveKey(
                      label: cwd == null || cwd.isEmpty ? l10n.hiveNewRoomHome : _folderName(cwd),
                      leading: const Icon(AppIcons.folder, size: 17),
                      height: 36,
                      onTap: () => showWorkspaceSheet(
                        context,
                        onManage: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
                      ),
                    ),
                    if (spread) Text(l10n.hiveNewRoomElsewhere, style: quiet),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: FilledButton(
                  onPressed: _text.text.trim().isEmpty || picked.isEmpty || _opening
                      ? null
                      : () => unawaited(_start(picked, starters)),
                  child: Text(l10n.hiveNewRoomStart),
                ),
              ),
              if (picked.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                  child: AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    child: Text(
                      _each
                          ? l10n.hiveNewRoomEach(first)
                          : along.isEmpty
                          ? l10n.hiveNewRoomSplit(first)
                          : l10n.hiveNewRoomSplitWith(first, along),
                      key: ValueKey((_each, first, along)),
                      textAlign: TextAlign.center,
                      style: quiet,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An agent and the device it is on.
typedef _Pick = ({HiveSource device, ({String id, String label}) agent});

String _folderName(String path) => path.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty).lastOrNull ?? path;
