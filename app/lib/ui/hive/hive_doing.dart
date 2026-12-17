// What an agent does right now, in the words the chats have for tools: 「编辑 cart.js」.

import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart' show IconData;

import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/tool_view.dart';
import '../chat/turn_summary.dart';
import '../theme/app_icons.dart';

ToolChatItem _call(HiveDoing doing) => AgentTranscript.callOf(doing.name, doing.args, title: doing.title);

String hiveDoingText(HiveDoing doing) {
  final view = ToolView.of(_call(doing)), path = view.path;
  final about = path == null ? view.command ?? view.summary : path.split(RegExp(r'[/\\\\]')).last;
  return about.isEmpty ? view.verb : '${view.verb} ${headlineOf(about)}';
}

/// What [cell] does now for a line under its name, or that nothing was heard of it for long.
String? hiveNowText(L10n l10n, HiveCell? cell, int now) => switch (cell) {
  HiveCell(:final still?) => l10n.hiveStill(hiveStillMinutes(still, now)),
  HiveCell(:final doing?) => hiveDoingText(doing),
  _ => null,
};

int hiveStillMinutes(int since, int now) => max(1, (now - since) ~/ 60_000);

/// Changing something or running something is worth a word on the map; looking is not.
bool hiveDoingShows(HiveDoing doing) => const {ToolKind.edit, ToolKind.command}.contains(toolKindOf(_call(doing)));

/// The sign for the sort of thing [doing] is: changing, running, reading, looking for, the web.
IconData hiveDoingIcon(HiveDoing doing) => switch (toolKindOf(_call(doing))) {
  ToolKind.command => AppIcons.terminal,
  ToolKind.edit => AppIcons.edit,
  ToolKind.read => AppIcons.preview,
  ToolKind.search => AppIcons.search,
  ToolKind.web => AppIcons.web,
  ToolKind.agent => AppIcons.team,
  ToolKind.todo => AppIcons.done,
  ToolKind.other => AppIcons.more,
};
