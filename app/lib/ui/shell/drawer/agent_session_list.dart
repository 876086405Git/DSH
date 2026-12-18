import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../desktop/platform.dart';
import '../../../desktop/ui/desktop_bits.dart' show desktopHoverFill;
import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/connection_state.dart';
import '../../../state/hosts_state.dart';
import '../../../state/session_search.dart' show folderLabel;
import '../../../state/workspaces_state.dart';
import '../../common/empty_view.dart';
import '../../common/pressable.dart';
import '../../common/status_dot.dart';
import '../../features/feature_format.dart' show formatWhen;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../sessions_drawer.dart' show sessionSelectionColor;
import 'session_tile.dart';

/// An external agent's saved sessions on the active Host, as last read.
@immutable
class AgentSessionsState {
  const AgentSessionsState({
    this.sessions = const [],
    this.loaded = false,
    this.refreshing = false,
    this.failed = false,
  });

  /// Newest first.
  final List<AgentSessionSummary> sessions;

  /// A list is in hand: the Host's, or the one kept from last time.
  final bool loaded;

  /// The Host is being asked.
  final bool refreshing;

  /// The last ask failed (what was in hand stays).
  final bool failed;
}

/// The saved sessions of the chat's agent on the active Host, in one folder
/// (the family's argument; null: every folder).
///
/// What was last read is there at once (kept in memory, and across launches
/// in the preferences). The Host is only asked when whoever shows the list
/// says so: as the drawer opens ([refreshIfStale]), a second after a turn
/// ends in front of it ([refreshSoon]) and on a pull ([refresh]). Never by
/// itself: for an ACP agent, reading its sessions starts it on the Host.
class AgentSessionsController extends Notifier<AgentSessionsState> {
  AgentSessionsController(this.cwd);

  final String? cwd;

  static const _prefix = 'agent_sessions_v1';

  /// Rows kept of one list, and folders' lists kept of one agent.
  static const _keptRows = 100;
  static const _keptLists = 6;

  /// By [_id]: the lists as last read, and when the Host was last asked for
  /// each (absent: it has changed since, see [markStale]).
  static final _memory = <String, List<AgentSessionSummary>>{};
  static final _askedAt = <String, DateTime>{};

  /// How long a list is fresh enough for the drawer opening again.
  static const _fresh = Duration(seconds: 10);

  /// The list this build is of (null: there is none to read), and where it
  /// is kept.
  String? _id;
  String _prefName = '';
  DshClient? _client;
  String _backend = '';
  Future<void>? _asking;
  Timer? _soon;

  @override
  AgentSessionsState build() {
    final connection = ref.watch(activeConnectionProvider).value;
    final backend = ref.watch(activeAgentBackendProvider);
    final host = ref.watch(activeHostProvider);
    ref.onDispose(() => _soon?.cancel());
    _asking = null;
    _client = connection?.client;
    _backend = backend ?? '';
    if (connection == null || backend == null) {
      _id = null;
      return const AgentSessionsState(loaded: true);
    }
    _prefName = '$_prefix.${host.kind.name}.${host.id}.$backend';
    final id = _id = '$_prefName\n${cwd ?? ''}';
    final kept = _memory[id];
    if (kept != null) return AgentSessionsState(sessions: kept, loaded: true);
    unawaited(Future.microtask(() => _recall(id)));
    return const AgentSessionsState();
  }

  /// The list kept from the last launch.
  Future<void> _recall(String id) async {
    try {
      final stored = (await SharedPreferences.getInstance()).getString(_prefName);
      final rows = stored == null ? null : (jsonDecode(stored) as Map)[cwd ?? ''];
      if (!ref.mounted || id != _id || state.loaded || rows is! Map) return;
      final sessions = [for (final row in rows['rows'] as List) AgentSessionSummary.fromJson(row)];
      _memory[id] = sessions;
      state = AgentSessionsState(sessions: sessions, loaded: true, refreshing: state.refreshing);
    } catch (_) {
      // No preferences here, or an unreadable value: the Host's list will do.
    }
  }

  /// Asks the Host (one ask at a time).
  Future<void> refresh() {
    final asking = _asking;
    if (asking != null) return asking;
    late final Future<void> mine;
    mine = _ask().whenComplete(() {
      if (identical(_asking, mine)) _asking = null;
    });
    return _asking = mine;
  }

  /// [refresh], unless the Host was asked a moment ago and nothing has
  /// happened since: the list coming into view. Always fetches when nothing is loaded yet.
  void refreshIfStale() {
    if (_id == null || _client == null) return;
    final at = _askedAt[_id];
    if (!state.loaded || at == null || DateTime.now().difference(at) > _fresh) unawaited(refresh());
  }

  /// [refresh] in a second (what just happened has reached the agent's
  /// files): a turn ended in front of the list.
  void refreshSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 1), () {
      if (ref.mounted) unawaited(refresh());
    });
  }

  /// A turn ended with the list out of sight: it is read when next shown.
  void markStale() => _askedAt.remove(_id);

  Future<void> _ask() async {
    final id = _id;
    final client = _client;
    final backend = _backend;
    if (id == null || client == null) return;
    if (!state.refreshing) state = AgentSessionsState(sessions: state.sessions, loaded: state.loaded, refreshing: true);
    final lang = appL10n.localeName.startsWith('zh') ? 'zh' : 'en';
    try {
      final listed = await client.agentBackendSessions(backend, cwd: cwd, lang: lang);
      if (!ref.mounted || id != _id) return;
      final sessions = [...listed]..sort((a, b) => (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0)));
      _memory[id] = sessions;
      // Stamp freshness only after a completed fetch so a cancelled or disposed request never
      // suppresses the next mount's load and leaves the skeleton stuck.
      _askedAt[id] = DateTime.now();
      state = AgentSessionsState(sessions: sessions, loaded: true);
      unawaited(_keep(sessions));
    } catch (_) {
      _askedAt.remove(id);
      if (!ref.mounted || id != _id) return;
      state = AgentSessionsState(sessions: state.sessions, loaded: state.loaded, failed: true);
    }
  }

  /// Into the preferences, beside this agent's other folders' lists.
  Future<void> _keep(List<AgentSessionSummary> sessions) async {
    final name = _prefName;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(name);
      final lists = <String, Object?>{...?(stored == null ? null : jsonDecode(stored) as Map<String, Object?>?)};
      lists[cwd ?? ''] = {
        'at': DateTime.now().millisecondsSinceEpoch,
        'rows': [
          for (final session in sessions.take(_keptRows))
            {
              'id': session.id,
              'title': session.title,
              'cwd': session.cwd,
              'updatedAt': ?session.updatedAt?.millisecondsSinceEpoch,
              'model': ?session.model,
            },
        ],
      };
      // The folders looked at longest ago go.
      final byAge = lists.keys.toList()
        ..sort((a, b) => ((lists[b] as Map)['at'] as int).compareTo((lists[a] as Map)['at'] as int));
      byAge.skip(_keptLists).forEach(lists.remove);
      await prefs.setString(name, jsonEncode(lists));
    } catch (_) {}
  }
}

final agentSessionsProvider = NotifierProvider.autoDispose.family<AgentSessionsController, AgentSessionsState, String?>(
  AgentSessionsController.new,
);

/// A row of an agent's session list.
typedef AgentSessionRow = ({AgentSessionSummary session, bool running, bool current});

String _folder(String? path) => (path ?? '').replaceAll(RegExp(r'[/\\]+$'), '');

/// [agentSessionsProvider]'s list as it reads now: with the conversation on
/// screen as the chat has it (its title, its last turn, whether it runs; a
/// new one is there as soon as it has a session), newest first.
final agentSessionRowsProvider = Provider.autoDispose.family<List<AgentSessionRow>, String?>((ref, cwd) {
  final list = ref.watch(agentSessionsProvider(cwd));
  final backend = ref.watch(activeAgentBackendProvider);
  final view = ref.watch(
    agentChatProvider.select(
      (v) => (
        id: v.sessionId,
        title: v.title ?? '',
        cwd: v.cwd,
        running: v.running,
        at: v.turns.lastOrNull?.end ?? v.turns.lastOrNull?.start,
      ),
    ),
  );
  // The other sessions running on the Host, as it said when it was last
  // asked which agents it has (asking again would detect them all again).
  final live = ref.watch(
    agentBackendsProvider.select(
      (s) => {
        for (final session in s.value?.live ?? const <AgentLiveSession>[])
          if (session.backendId == backend) session.sessionId: session.status,
      },
    ),
  );
  final sessions = [...list.sessions];
  final current = view.id;
  if (current != null) {
    final at = sessions.indexWhere((s) => s.id == current);
    final listed = at < 0 ? null : sessions[at];
    if (listed != null || cwd == null || _folder(view.cwd) == _folder(cwd)) {
      final seen = listed?.updatedAt;
      final now = AgentSessionSummary(
        id: current,
        title: view.title.isNotEmpty ? view.title : listed?.title ?? '',
        cwd: listed?.cwd ?? view.cwd ?? '',
        updatedAt: view.at != null && (seen == null || view.at!.isAfter(seen)) ? view.at : seen,
        model: listed?.model,
      );
      listed == null ? sessions.add(now) : sessions[at] = now;
      // One that has not had a turn yet is the newest there is.
      DateTime when(AgentSessionSummary s) => s.updatedAt ?? (s.id == current ? DateTime(9999) : DateTime(0));
      sessions.sort((a, b) => when(b).compareTo(when(a)));
    }
  }
  return [
    for (final session in sessions)
      (
        session: session,
        current: session.id == current,
        running: session.id == current
            ? view.running
            : live[session.id] == 'running' || live[session.id] == 'requires-action',
      ),
  ];
});

/// The drawer's conversation list while an external agent engine is in use.
class AgentSessionDrawerList extends ConsumerStatefulWidget {
  const AgentSessionDrawerList({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  ConsumerState<AgentSessionDrawerList> createState() => _AgentSessionDrawerListState();
}

class _AgentSessionDrawerListState extends ConsumerState<AgentSessionDrawerList> {
  /// The drawer is open (it stays mounted while closed), and the list it
  /// was last open on.
  bool _shown = false;
  Object? _list;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final backend = ref.watch(activeAgentBackendProvider)!;
    final cwd = ref.watch(selectedWorkspaceProvider)?.path;
    final label = ref.watch(
      agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == backend).firstOrNull?.label),
    );
    final list = ref.watch(agentSessionsProvider(cwd));
    final rows = ref.watch(agentSessionRowsProvider(cwd));
    final sessions = ref.read(agentSessionsProvider(cwd).notifier);

    // Opened, reconnected, or on another list while open: what changed on the Host
    // meanwhile is asked for behind the rows. Closed, nothing is asked.
    final shown = TickerMode.valuesOf(context).enabled && ModalRoute.isCurrentOf(context) != false;
    final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    final which = (ref.watch(activeHostProvider), client, backend, cwd);
    final needsInitialLoad = client != null && !list.loaded && !list.refreshing && !list.failed;
    if (shown && (!_shown || which != _list || needsInitialLoad)) {
      scheduleMicrotask(() {
        if (mounted) ref.read(agentSessionsProvider(cwd).notifier).refreshIfStale();
      });
    }
    _shown = shown;
    _list = which;
    // A turn's end changes the list: a new session, a title, the order.
    ref.listen(agentChatProvider.select((v) => v.running), (was, running) {
      if (was != true || running) return;
      final sessions = ref.read(agentSessionsProvider(cwd).notifier);
      _shown ? sessions.refreshSoon() : sessions.markStale();
    });

    if (rows.isEmpty && !list.loaded && !list.failed) return const AgentSessionSkeleton();
    return RefreshIndicator(
      onRefresh: sessions.refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
        children: [
          DrawerEyebrow(l10n.agentBackendHistoryTitle(label ?? backend)),
          if (rows.isEmpty && list.failed)
            EmptyView(
              compact: true,
              icon: AppIcons.offline,
              title: l10n.agentBackendHistoryFailed,
              actionLabel: l10n.commonRetry,
              onAction: () => unawaited(sessions.refresh()),
            )
          else if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Text(
                l10n.agentBackendHistoryEmpty,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
              ),
            ),
          for (final row in rows)
            AgentSessionTile(
              key: ValueKey(row.session.id),
              row: row,
              // Inside one folder every row would say the same.
              folder: cwd == null,
              onTap: () {
                if (!row.current) unawaited(ref.read(agentChatProvider.notifier).resume(row.session));
                widget.onClose();
              },
            ),
        ],
      ),
    );
  }
}

/// [AgentSessionSummary]'s second line: when it last moved, and where it runs.
String agentSessionDetail(AgentSessionSummary session, {bool folder = true, bool path = false}) => [
  if (session.updatedAt != null) formatWhen(session.updatedAt!),
  if (folder && session.cwd.isNotEmpty) ?(path ? session.cwd : folderLabel(session.cwd)),
].join(' · ');

/// One of an agent's sessions in the drawer: [SessionTile]'s row with a quiet
/// line under the title (时间 · 文件夹).
class AgentSessionTile extends StatelessWidget {
  const AgentSessionTile({super.key, required this.row, required this.onTap, this.folder = true});

  final AgentSessionRow row;
  final VoidCallback onTap;

  /// Whether the second line names the folder.
  final bool folder;

  static const height = 56.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shape = Squircle.border(AppShape.md);
    final title = row.session.title.isEmpty ? l10n.commonNewChat : row.session.title;
    final detail = agentSessionDetail(row.session, folder: folder);
    final tap = feelTap(onTap);
    final desktop = isDesktop;
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      selected: row.current,
      label: [
        title,
        if (row.running) l10n.shellCurrentlyRunning,
        if (detail.isNotEmpty) detail,
      ].join(l10n.shellSemanticsSeparator),
      button: true,
      onTap: tap,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: tap,
            customBorder: shape,
            mouseCursor: desktop ? SystemMouseCursors.click : null,
            hoverColor: desktop ? desktopHoverFill(context) : null,
            highlightColor: desktop ? desktopHoverFill(context, pressed: true) : null,
            // Ink, so the splash draws over the fill; the fill fades in and out.
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: row.current ? 1 : 0),
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              builder: (context, t, child) {
                final fill = sessionSelectionColor(context);
                final activeShape = desktop && t > 0
                    ? RoundedSuperellipseBorder(
                        borderRadius: AppShape.radiusMd,
                        side: BorderSide(
                          color: scheme.primary.withValues(alpha: (dark ? 0.22 : 0.14) * t),
                          width: 0.5,
                        ),
                      )
                    : shape;
                return Ink(
                  decoration: ShapeDecoration(
                    color: fill.withValues(alpha: fill.a * t),
                    shape: activeShape,
                  ),
                  height: detail.isEmpty ? SessionTile.height : height,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: child,
                );
              },
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedDefaultTextStyle(
                          duration: AppMotion.of(context, AppMotion.quick),
                          curve: AppMotion.std,
                          style: theme.textTheme.bodyLarge!.copyWith(
                            fontSize: 15,
                            height: 1.4,
                            color: scheme.onSurface,
                            fontWeight: row.current ? FontWeight.w600 : FontWeight.w400,
                          ),
                          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        if (detail.isNotEmpty)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                              height: 1.35,
                              color: DshColors.of(context).textTertiary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    child: row.running
                        ? const Padding(
                            key: ValueKey('running'),
                            padding: EdgeInsets.only(left: 10),
                            child: StatusDot(tone: StatusTone.busy, size: SessionTile.dot),
                          )
                        : const SizedBox.shrink(key: ValueKey('none')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The list before any of it is in hand: a few quiet placeholder rows on the
/// rows' grid, breathing slowly (still under reduced motion), as the drawer's
/// own conversations load.
class AgentSessionSkeleton extends StatefulWidget {
  const AgentSessionSkeleton({super.key, this.shrinkWrap = false});

  /// For a sheet that is as tall as its rows.
  final bool shrinkWrap;

  @override
  State<AgentSessionSkeleton> createState() => _AgentSessionSkeletonState();
}

class _AgentSessionSkeletonState extends State<AgentSessionSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  late final Animation<double> _opacity = _breath.drive(
    Tween(begin: 0.55, end: 1.0).chain(CurveTween(curve: AppMotion.std)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _breath
        ..stop()
        ..value = 1;
    } else if (!_breath.isAnimating) {
      unawaited(_breath.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.09 : 0.07);
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
    );
    const widths = [0.72, 0.5, 0.64, 0.42, 0.58];
    return Semantics(
      label: context.l10n.shellLoadingChats,
      child: FadeTransition(
        opacity: _opacity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final row = constraints.maxWidth - 40;
            return ListView(
              shrinkWrap: widget.shrinkWrap,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 19, bottom: 9),
                  child: Align(alignment: Alignment.centerLeft, child: bar(28, 8)),
                ),
                for (final w in widths)
                  SizedBox(
                    height: AgentSessionTile.height,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [bar(row * w, 10), const SizedBox(height: 10), bar(row * w * 0.45, 8)],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
