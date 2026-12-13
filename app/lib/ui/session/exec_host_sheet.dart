// 执行在: where this session's tools run (DSH 0.3 execution hosts). A row in
// the conversation overview, and a sheet to choose this machine or a
// registered SSH computer, then a folder on it.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../remote/ssh/ssh_host_config.dart' show SshHostConfig;
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../../state/exec_host_state.dart';
import '../../state/session_search.dart' show folderLabel;
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/edge_fade.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../remote/ssh_host_form.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// The overview's 执行在 row: shown wherever the Host offers the option, even
/// before there is a computer to pick, so the way to add one is findable.
class ExecHostRow extends ConsumerWidget {
  const ExecHostRow({super.key, required this.sessionId, required this.under, required this.readOnly});

  final String sessionId;

  /// The value goes under the title on a narrow panel.
  final bool under;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(execHostStateProvider(sessionId)).value;
    if (state == null) return const SizedBox.shrink();
    final phone = ref.watch(activeConnectionProvider.select((c) => c.value?.isLocal ?? false));
    final value = execHostLabel(l10n, state, phone: phone);
    return ListPageRow(
      key: const ValueKey('overview-exec-host'),
      icon: AppIcons.terminal,
      title: l10n.execHostTitle,
      value: under ? null : value,
      subtitle: under ? value : null,
      onTap: readOnly
          ? null
          : () {
              Feel.tick();
              unawaited(
                showAppSheet<void>(context, heightFactor: 0.75, builder: (_) => ExecHostSheet(sessionId: sessionId)),
              );
            },
    );
  }
}

/// 「这台手机」, or 「构建机 · api」.
String execHostLabel(L10n l10n, ExecHostState state, {required bool phone}) {
  final selection = state.selection;
  if (selection == null) return phone ? l10n.execHostLocalPhone : l10n.execHostLocal;
  final host = state.hosts.where((h) => h.handle == selection.host).firstOrNull?.displayName ?? selection.host;
  return '$host · ${folderLabel(selection.cwd) ?? selection.cwd}';
}

/// The headline for [problem], and OpenSSH's own words under it where they
/// add something.
String execHostProblemText(L10n l10n, ExecHostProblem problem) => switch (problem) {
  ExecHostProblem.noFolder => l10n.execHostErrNoFolder,
  ExecHostProblem.unknownHost => l10n.execHostErrUnknownHost,
  ExecHostProblem.refused => l10n.execHostErrRefused,
  ExecHostProblem.hostKey => l10n.execHostErrHostKey,
  ExecHostProblem.auth => l10n.execHostErrAuth,
  ExecHostProblem.noHost => l10n.execHostErrNoHost,
  ExecHostProblem.connectionRefused => l10n.execHostErrConnRefused,
  ExecHostProblem.network => l10n.execHostErrNetwork,
  ExecHostProblem.prepare => l10n.execHostErrPrepare,
  ExecHostProblem.unavailable => l10n.execHostErrUnavailable,
  ExecHostProblem.other => l10n.execHostListFailed,
};

String? _detailOf(Object error) => error is DshRemoteException && error.message.isNotEmpty ? error.message : null;

/// Choose where the session's tools run: this machine, or a computer and then
/// a folder on it. The two steps slide between each other.
class ExecHostSheet extends ConsumerStatefulWidget {
  const ExecHostSheet({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<ExecHostSheet> createState() => _ExecHostSheetState();
}

class _ExecHostSheetState extends ConsumerState<ExecHostSheet> {
  /// The computer whose folders are being browsed; null on the list.
  ExecHostInfo? _browsing;
  bool _busy = false;

  Future<void> _commit(Future<void> Function(DshClient client) change) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      await change(client);
      ref.invalidate(execHostStateProvider(widget.sessionId));
      Feel.moment(Haptic.success);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      final problem = execHostProblem(error);
      messenger?.showBriefNotice(
        problem == ExecHostProblem.other ? l10n.execHostFailed : execHostProblemText(l10n, problem),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A computer saved here reaches the Host a moment later: read the list
  /// again until it shows up.
  Future<void> _add() async {
    Feel.tick();
    final provider = execHostStateProvider(widget.sessionId);
    final before = ref.read(provider).value?.hosts.length ?? 0;
    final saved = await Navigator.of(context)
        .push<SshHostConfig>(MaterialPageRoute(builder: (_) => const SshHostFormPage()));
    for (var i = 0; saved != null && mounted && i < 10; i++) {
      ref.invalidate(provider);
      final state = await ref.read(provider.future).catchError((Object _) => null);
      if (!mounted || (state?.hosts.length ?? 0) > before) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(execHostStateProvider(widget.sessionId)).value;
    final phone = ref.watch(activeConnectionProvider.select((c) => c.value?.isLocal ?? false));
    final browsing = _browsing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(browsing?.displayName ?? l10n.execHostTitle),
        Expanded(
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.standard),
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            transitionBuilder: (child, animation) {
              final forward = child.key != const ValueKey('hosts');
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(begin: Offset(forward ? 0.06 : -0.06, 0), end: Offset.zero).animate(animation),
                  child: child,
                ),
              );
            },
            child: browsing == null
                ? _Hosts(
                    key: const ValueKey('hosts'),
                    state: state,
                    phone: phone,
                    busy: _busy,
                    onLocal: () => _commit((c) => c.clearExecHostSelection(widget.sessionId)),
                    onHost: (host) => setState(() => _browsing = host),
                    onAdd: () => unawaited(_add()),
                  )
                : _Folders(
                    key: ValueKey(browsing.handle),
                    host: browsing,
                    start: state?.selection?.host == browsing.handle ? state?.selection?.cwd : null,
                    busy: _busy,
                    onBack: () => setState(() => _browsing = null),
                    onChoose: (cwd) =>
                        _commit((c) => c.setExecHostSelection(widget.sessionId, handle: browsing.handle, cwd: cwd)),
                  ),
          ),
        ),
      ],
    );
  }
}

class _Hosts extends StatelessWidget {
  const _Hosts({
    super.key,
    required this.state,
    required this.phone,
    required this.busy,
    required this.onLocal,
    required this.onHost,
    required this.onAdd,
  });

  final ExecHostState? state;

  /// The Host is this phone's own engine: computers come from the ones saved
  /// under Remote, and one can be added from here.
  final bool phone;
  final bool busy;
  final VoidCallback onLocal;
  final void Function(ExecHostInfo host) onHost;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final selection = state?.selection;
    final hosts = state?.hosts ?? const <ExecHostInfo>[];
    Widget mark(bool on) => AnimatedOpacity(
      opacity: on ? 1 : 0,
      duration: AppMotion.of(context, AppMotion.quick),
      child: Icon(AppIcons.done, size: 18, color: theme.colorScheme.primary),
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
          child: Text(
            l10n.execHostHint,
            style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
          ),
        ),
        SheetGroup(
          children: FadeInList.wrap([
            ListPageRow(
              icon: phone ? AppIcons.thisPhone : AppIcons.computer,
              title: phone ? l10n.execHostLocalPhone : l10n.execHostLocal,
              subtitle: phone ? l10n.execHostLocalPhoneHint : l10n.execHostLocalHint,
              trailing: mark(selection == null),
              onTap: busy || selection == null ? null : onLocal,
            ),
            for (final host in hosts)
              ListPageRow(
                key: ValueKey('exec-host-${host.handle}'),
                icon: AppIcons.computer,
                title: host.displayName,
                subtitle: selection?.host == host.handle ? selection!.cwd : l10n.execHostPickFolder,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    mark(selection?.host == host.handle),
                    const SizedBox(width: 4),
                    Icon(AppIcons.disclosure, size: 16, color: dsh.textTertiary),
                  ],
                ),
                onTap: busy ? null : () => onHost(host),
              ),
            if (phone && hosts.isNotEmpty)
              ListPageRow(
                key: const ValueKey('exec-host-add'),
                icon: AppIcons.add,
                iconColor: theme.colorScheme.primary,
                title: l10n.execHostAdd,
                titleStyle: TextStyle(color: theme.colorScheme.primary),
                chevron: false,
                onTap: onAdd,
              ),
          ]),
        ),
        if (hosts.isEmpty)
          FadeSlideIn(
            index: 2,
            child: _NoHosts(phone: phone, onAdd: onAdd),
          ),
      ],
    );
  }
}

/// No computer yet: on the phone, add one; on a computer's DSH, the line in
/// its SSH config that makes one appear.
class _NoHosts extends StatelessWidget {
  const _NoHosts({required this.phone, required this.onAdd});

  final bool phone;
  final VoidCallback onAdd;

  static const _example = 'Host build\n  HostName 192.168.1.20\n  User me';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 8, 28, SheetTitleBar.inset + 8, 0),
      child: Column(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, shape: BoxShape.circle),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Icon(AppIcons.computer, size: 24, color: dsh.textTertiary),
            ),
          ),
          const SizedBox(height: 14),
          Text(l10n.execHostEmptyTitle, textAlign: TextAlign.center, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(
            phone ? l10n.execHostEmptyLocal : l10n.execHostEmptyRemote,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
          ),
          const SizedBox(height: 18),
          if (phone)
            FilledButton.tonalIcon(
              key: const ValueKey('exec-host-add'),
              onPressed: onAdd,
              icon: const Icon(AppIcons.add, size: 18),
              label: Text(l10n.execHostAdd),
            )
          else
            _Snippet(text: _example),
        ],
      ),
    );
  }
}

/// A few lines to copy, set as code.
class _Snippet extends StatelessWidget {
  const _Snippet({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: dsh.codeWellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: dsh.codeWellBorder),
        ),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 48, 14),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(text, style: AppType.mono(size: 12.5, color: dsh.codeWellFg)),
            ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: l10n.commonCopy,
              icon: Icon(AppIcons.copy, size: 16, color: dsh.textTertiary),
              onPressed: () {
                Feel.tick();
                unawaited(Clipboard.setData(ClipboardData(text: text)));
                showBriefNotice(context, l10n.commonCopied);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A folder browser on [host]: crumbs to step back up, home, a typed path,
/// its folders with the hidden ones folded away, and a button to run here.
class _Folders extends ConsumerStatefulWidget {
  const _Folders({
    super.key,
    required this.host,
    required this.start,
    required this.busy,
    required this.onBack,
    required this.onChoose,
  });

  final ExecHostInfo host;

  /// The folder chosen before, to open on.
  final String? start;
  final bool busy;
  final VoidCallback onBack;
  final void Function(String cwd) onChoose;

  @override
  ConsumerState<_Folders> createState() => _FoldersState();
}

class _FoldersState extends ConsumerState<_Folders> {
  ExecHostDirectoryListing? _listing;
  Object? _error;

  /// The path the failed or pending read asked for, to try again.
  String? _asked;
  bool _loading = false;
  bool _showHidden = false;
  bool _typing = false;

  /// The first connection to a computer can set it up first; said once it
  /// has taken a while.
  bool _slow = false;
  Timer? _slowTimer;
  int _seq = 0;
  final _path = TextEditingController();
  final _crumbs = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_open(widget.start));
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _path.dispose();
    _crumbs.dispose();
    super.dispose();
  }

  Future<void> _open(String? path) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final seq = ++_seq;
    _slowTimer?.cancel();
    if (_listing == null) _slowTimer = Timer(const Duration(seconds: 5), () => setState(() => _slow = true));
    setState(() {
      _error = null;
      _asked = path;
      _loading = true;
    });
    try {
      final listing = await client.listExecHostDirectories(widget.host.handle, path: path);
      if (!mounted || seq != _seq) return;
      setState(() {
        _listing = listing;
        _typing = false;
        _showHidden = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_crumbs.hasClients) _crumbs.jumpTo(_crumbs.position.maxScrollExtent);
      });
    } catch (error) {
      if (mounted && seq == _seq) setState(() => _error = error);
    } finally {
      if (mounted && seq == _seq) {
        _slowTimer?.cancel();
        setState(() {
          _loading = false;
          _slow = false;
        });
      }
    }
  }

  void _startTyping() {
    Feel.tick();
    _path.text = _listing?.path ?? '';
    _path.selection = TextSelection.collapsed(offset: _path.text.length);
    setState(() => _typing = true);
  }

  void _submitPath(String value) {
    final path = value.trim();
    if (path.isEmpty) {
      setState(() => _typing = false);
    } else {
      unawaited(_open(path));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final listing = _listing;
    final error = _error;
    bool isHidden(DirectoryEntry dir) => dir.hidden || dir.name.startsWith('.');
    final hidden = [...?listing?.directories.where(isHidden)];
    final shown = [...?listing?.directories.where((d) => _showHidden || !isHidden(d))];
    // Home has nothing to offer while the first read is on its way, at home,
    // or when it was home that failed to open.
    final atHome = error == null ? listing == null || listing.path == listing.home : _asked == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Back to the computers, then the crumbs (or the typed path), home
        // and the key that turns the crumbs into a path to type.
        SizedBox(
          height: 40,
          child: Row(
            children: [
              const SizedBox(width: SheetTitleBar.inset - 12),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: l10n.commonBack,
                onPressed: widget.onBack,
                icon: const Icon(AppIcons.back, size: 18),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: _typing
                      ? Padding(
                          key: const ValueKey('path'),
                          padding: const EdgeInsets.only(right: 4),
                          child: TextField(
                            key: const ValueKey('exec-host-path'),
                            controller: _path,
                            autofocus: true,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.go,
                            style: AppType.mono(size: 13, color: colors.onSurface),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: l10n.execHostPathHint,
                              border: InputBorder.none,
                            ),
                            onSubmitted: _submitPath,
                          ),
                        )
                      : HorizontalEdgeFade(
                          child: ListView(
                            key: const ValueKey('crumbs'),
                            controller: _crumbs,
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final (i, crumb) in [...?listing?.crumbs].indexed) ...[
                                if (i > 0) Center(child: Icon(AppIcons.disclosure, size: 12, color: dsh.textTertiary)),
                                TextButton(
                                  // The folder open now reads strongest; the ones above it are the way back.
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    foregroundColor: dsh.textTertiary,
                                    disabledForegroundColor: colors.onSurface,
                                    textStyle: theme.textTheme.bodyMedium!.copyWith(
                                      fontWeight: i == listing!.crumbs.length - 1 ? FontWeight.w600 : FontWeight.w400,
                                    ),
                                  ),
                                  onPressed: i == listing.crumbs.length - 1 ? null : () => unawaited(_open(crumb.path)),
                                  child: Text(crumb.name.isEmpty ? '/' : crumb.name),
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: l10n.execHostHome,
                onPressed: atHome ? null : () => unawaited(_open(null)),
                icon: const Icon(AppIcons.home, size: 18),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: l10n.execHostEnterPath,
                onPressed: _typing ? () => _submitPath(_path.text) : _startTyping,
                icon: Icon(_typing ? AppIcons.done : AppIcons.edit, size: 18),
              ),
              const SizedBox(width: SheetTitleBar.inset - 12),
            ],
          ),
        ),
        // A thin line while a folder opens, over the one still shown.
        SizedBox(
          height: 2,
          child: AnimatedOpacity(
            opacity: _loading && listing != null ? 1 : 0,
            duration: AppMotion.of(context, AppMotion.quick),
            child: const LinearProgressIndicator(minHeight: 2),
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.quick),
            child: switch ((listing, error)) {
              (_, final error?) => _Problem(
                key: const ValueKey('error'),
                problem: execHostProblem(error),
                detail: _detailOf(error),
                onRetry: () => unawaited(_open(_asked)),
                onHome: atHome ? null : () => unawaited(_open(null)),
              ),
              (null, _) => _Connecting(key: const ValueKey('connecting'), host: widget.host.displayName, slow: _slow),
              (final listing?, _) => ListView(
                key: ValueKey(listing.path),
                padding: const EdgeInsets.only(bottom: 12),
                children: [
                  if (shown.isEmpty && hidden.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        l10n.execHostNoFolders,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: dsh.textTertiary),
                      ),
                    ),
                  if (shown.isNotEmpty)
                    SheetGroup(
                      children: FadeInList.wrap([
                        for (final dir in shown)
                          ListPageRow(
                            icon: AppIcons.folder,
                            iconColor: isHidden(dir) ? dsh.textTertiary : null,
                            title: dir.name,
                            chevron: true,
                            onTap: () => unawaited(_open(dir.path)),
                          ),
                      ]),
                    ),
                  if (hidden.isNotEmpty && !_showHidden)
                    Center(
                      child: TextButton(
                        key: const ValueKey('exec-host-show-hidden'),
                        style: TextButton.styleFrom(foregroundColor: dsh.textTertiary),
                        onPressed: () {
                          Feel.tick();
                          setState(() => _showHidden = true);
                        },
                        child: Text('${l10n.execHostHiddenCount(hidden.length)} · ${l10n.execHostShowHidden}'),
                      ),
                    ),
                  if (listing.truncated)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 4, SheetTitleBar.inset, 0),
                      child: Text(
                        l10n.execHostTruncated,
                        style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary),
                      ),
                    ),
                ],
              ),
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 8, SheetTitleBar.inset, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: listing == null || error != null || widget.busy ? null : () => widget.onChoose(listing.path),
              icon: widget.busy
                  ? SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: colors.onPrimary),
                    )
                  : const Icon(AppIcons.folderOpen, size: 18),
              label: Text(
                listing == null
                    ? l10n.execHostRunHereEmpty
                    : l10n.execHostRunHere(folderLabel(listing.path) ?? listing.path),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The first read of a computer: connecting, then why it is taking a while.
class _Connecting extends StatelessWidget {
  const _Connecting({super.key, required this.host, required this.slow});

  final String host;
  final bool slow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(height: 14),
            Text(l10n.execHostConnecting(host), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            // Its room is kept, so nothing above moves when it appears.
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AnimatedOpacity(
                opacity: slow ? 1 : 0,
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.std,
                child: Text(
                  l10n.execHostPreparing,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A read that failed: what happened, OpenSSH's words under it, and the ways on.
class _Problem extends StatelessWidget {
  const _Problem({super.key, required this.problem, required this.detail, required this.onRetry, this.onHome});

  final ExecHostProblem problem;
  final String? detail;
  final VoidCallback onRetry;
  final VoidCallback? onHome;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final headline = execHostProblemText(l10n, problem);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.warning, size: 22, color: dsh.warning),
            const SizedBox(height: 12),
            Text(headline, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            if (detail case final detail? when detail != headline) ...[
              const SizedBox(height: 6),
              Text(
                detail,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.45),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('exec-host-retry'),
                  onPressed: onRetry,
                  icon: const Icon(AppIcons.retry, size: 16),
                  label: Text(l10n.commonRetry),
                ),
                if (problem == ExecHostProblem.noFolder && onHome != null)
                  TextButton.icon(
                    onPressed: onHome,
                    icon: const Icon(AppIcons.home, size: 16),
                    label: Text(l10n.execHostHome),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
