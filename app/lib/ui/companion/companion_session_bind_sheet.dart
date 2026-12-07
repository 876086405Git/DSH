// Picker sheet for binding an existing companion-full session on the active
// host back into 伙伴小屋. Lists non-blank companion sessions (including archived
// ones), excludes forks/subagents and sessions bound to another companion.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_state.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../chat/media/media_format.dart' show chatTitleShown;
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';

@immutable
class CompanionBindCandidate {
  const CompanionBindCandidate({
    required this.summary,
    required this.title,
    required this.archived,
    required this.current,
  });

  final SessionSummary summary;
  final String? title;
  final bool archived;
  final bool current;

  String get sessionId => summary.sessionId;
  DateTime get updatedAt => summary.updatedAt;

  String displayTitle(L10n l10n) {
    final trimmed = title?.trim();
    return trimmed == null || trimmed.isEmpty ? l10n.commonUntitledChat : chatTitleShown(trimmed);
  }
}

/// Discovers existing `dsh-go-companion-full` sessions on [host] that can be
/// bound to [sourceKey], including archived ones. Excludes blank sessions,
/// subagents, forks (which cannot own phone memory), and sessions currently
/// bound to another companion on the same host.
Future<List<CompanionBindCandidate>> loadCompanionBindCandidates({
  required DshClient client,
  required HostRef host,
  required String? sourceKey,
  required CompanionSessions bindings,
  Set<String>? archivedIds,
  required bool Function() isCurrent,
}) async {
  await bindings.ready;
  if (!isCurrent()) return const [];
  final archivedFuture = archivedIds != null ? Future.value(archivedIds) : readCompanionArchivedSessionIds(client);
  final sessionsFuture = client.listSessions();
  final (resolvedArchived, rows) = await (archivedFuture, sessionsFuture).wait;
  if (!isCurrent()) return const [];
  final currentId = bindings.ofCharacter(host, sourceKey)?.sessionId;

  final ready = <CompanionBindCandidate>[];
  final toProbe = <SessionSummary>[];
  for (final row in rows) {
    if (row.blank || row.isSubagent || row.parentSessionId != null) continue;
    if (bindings.isBoundToOtherCharacter(host, sourceKey, row.sessionId)) continue;
    final preset = row.projections.agentPreset;
    if (preset != null && preset != companionPresetId) continue;
    final title = row.title?.trim();
    if (preset == companionPresetId && title != null && title.isNotEmpty) {
      ready.add(
        CompanionBindCandidate(
          summary: row,
          title: title,
          archived: resolvedArchived.contains(row.sessionId),
          current: row.sessionId == currentId,
        ),
      );
    } else {
      toProbe.add(row);
    }
  }

  if (toProbe.isNotEmpty) {
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < toProbe.length && isCurrent()) {
        final row = toProbe[cursor++];
        try {
          final proj = await client.projections(row.sessionId);
          if (!isCurrent() || proj == null || proj.blank == true) continue;
          if (proj.agentPreset != companionPresetId) continue;
          final resolvedTitle = (proj.title?.trim().isNotEmpty ?? false) ? proj.title : row.title;
          ready.add(
            CompanionBindCandidate(
              summary: row,
              title: resolvedTitle,
              archived: resolvedArchived.contains(row.sessionId),
              current: row.sessionId == currentId,
            ),
          );
        } catch (_) {
          // Skip rows whose projections cannot be read; keep other candidates.
        }
      }
    }

    final count = toProbe.length < 4 ? toProbe.length : 4;
    await Future.wait([for (var i = 0; i < count; i++) worker()]);
  }

  if (!isCurrent()) return const [];
  ready.sort((a, b) {
    if (a.current != b.current) return a.current ? -1 : 1;
    final byTime = b.updatedAt.compareTo(a.updatedAt);
    return byTime != 0 ? byTime : a.sessionId.compareTo(b.sessionId);
  });
  return ready;
}

/// Shows the companion session picker sheet and returns the selected candidate,
/// or null if dismissed.
Future<CompanionBindCandidate?> showCompanionSessionBindSheet(
  BuildContext context, {
  required String? sourceKey,
}) => showAppSheet<CompanionBindCandidate>(
  context,
  builder: (_) => CompanionSessionBindSheet(sourceKey: sourceKey),
);

class CompanionSessionBindSheet extends ConsumerStatefulWidget {
  const CompanionSessionBindSheet({super.key, required this.sourceKey});

  final String? sourceKey;

  @override
  ConsumerState<CompanionSessionBindSheet> createState() => _CompanionSessionBindSheetState();
}

class _CompanionSessionBindSheetState extends ConsumerState<CompanionSessionBindSheet> {
  List<CompanionBindCandidate>? _candidates;
  bool _loading = true;
  bool _failed = false;
  int _loadEpoch = 0;
  HostRef? _host;
  DshClient? _client;

  @override
  void initState() {
    super.initState();
    unawaited(_load(initial: true));
  }

  Future<void> _load({bool initial = false}) async {
    final epoch = ++_loadEpoch;
    final host = ref.read(activeHostProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    _host = host;
    _client = client;
    if (client == null) {
      if (initial) {
        _candidates = null;
        _loading = false;
        _failed = false;
      } else if (mounted) {
        setState(() {
          _candidates = null;
          _loading = false;
          _failed = false;
        });
      }
      return;
    }
    if (initial) {
      _loading = true;
      _failed = false;
    } else if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    bool current() =>
        mounted &&
        epoch == _loadEpoch &&
        ref.read(activeHostProvider) == host &&
        identical(ref.read(activeConnectionProvider).value?.client, client);
    try {
      final items = await loadCompanionBindCandidates(
        client: client,
        host: host,
        sourceKey: widget.sourceKey,
        bindings: ref.read(companionSessionsProvider.notifier),
        isCurrent: current,
      );
      if (!current()) return;
      setState(() {
        _candidates = items;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _candidates = null;
        _loading = false;
        _failed = true;
      });
    }
  }

  static String _formatTime(L10n l10n, DateTime at, DateTime now) {
    final local = at.toLocal();
    final today = DateTime.utc(now.year, now.month, now.day);
    final day = DateTime.utc(local.year, local.month, local.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) {
      return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    }
    if (diff == 1) return l10n.commonYesterday;
    if (local.year == now.year) return l10n.monthDay(local);
    return '${local.year}/${local.month}/${local.day}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final host = ref.watch(activeHostProvider);
    final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    if (host != _host || !identical(client, _client)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_load());
      });
    }
    final maxHeight = MediaQuery.sizeOf(context).height * 0.65;
    final now = DateTime.now();
    final items = _candidates;
    final hasSwitchable = items != null && items.any((c) => !c.current);

    Widget body;
    if (client == null) {
      body = _Message(text: l10n.companionBindSessionDisconnected);
    } else if (_loading) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 20, SheetTitleBar.inset, 28),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Text(
              l10n.companionBindSessionLoading,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ],
        ),
      );
    } else if (_failed) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 12, SheetTitleBar.inset, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.companionBindSessionLoadFailed,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: () => unawaited(_load()), child: Text(l10n.commonRetry)),
          ],
        ),
      );
    } else if (items == null || items.isEmpty) {
      body = _Message(text: l10n.companionBindSessionEmpty);
    } else {
      body = Flexible(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetGroup(
                margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                children: [
                  for (final candidate in items)
                    SettingsTile(
                      key: ValueKey('companion-bind-candidate-${candidate.sessionId}'),
                      tinted: false,
                      title: candidate.displayTitle(l10n),
                      subtitle: [
                        _formatTime(l10n, candidate.updatedAt, now),
                        if (candidate.archived) l10n.companionBindSessionArchived,
                        if (candidate.current) l10n.companionBindSessionCurrent,
                      ].join(' · '),
                      chevron: !candidate.current,
                      trailing: candidate.current ? const Icon(AppIcons.selected, size: 20) : null,
                      onTap: candidate.current ? null : () => Navigator.of(context).pop(candidate),
                    ),
                ],
              ),
              if (!hasSwitchable) _Message(text: l10n.companionBindSessionEmpty, topPadding: 0),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.companionBindSessionTitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
              child: Text(
                l10n.companionBindSessionSheetHint,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
            body,
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.topPadding = 12});

  final String text;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(SheetTitleBar.inset, topPadding, SheetTitleBar.inset, 24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}
