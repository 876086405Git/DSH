// Built-in DSH Remote account card on the desktop Devices page:
// signed-out login (server URL, OAuth, dsh-pairing-v1 8-digit phone QR, email+password+2FA)
// and signed-in host online status + multi-host sibling Hive controls.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show formatPairingFingerprint, normalizeServerUrl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/relay/relay_backend.dart' show RelayHost;
import '../../state/hosts_state.dart' show defaultRelayServer, urlOpenerProvider;
import '../../ui/common/app_dialog.dart';
import '../../ui/common/expand_reveal.dart';
import '../../ui/common/status_dot.dart';
import '../../ui/share/qr_code.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';

class RemoteAccountCard extends ConsumerStatefulWidget {
  const RemoteAccountCard({super.key, required this.account});

  final RemoteAccountState account;

  @override
  ConsumerState<RemoteAccountCard> createState() => _RemoteAccountCardState();
}

class _RemoteAccountCardState extends ConsumerState<RemoteAccountCard> {
  final _serverController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _twoFaController = TextEditingController();
  final _pairCodeController = TextEditingController();

  bool _expanded = false;
  bool _loadingProviders = false;
  bool _providersLoaded = false;
  int _providersEpoch = 0;
  List<RemoteAccountProvider> _providers = const [];
  bool _supportsPairing = false;

  bool _busy = false;
  bool _refreshing = false;
  bool _obscurePassword = true;
  String? _serverError;
  String? _actionError;
  String? _twoFaChallenge;
  String? _twoFaMessage;
  final Set<String> _busyHosts = {};

  @override
  void initState() {
    super.initState();
    _serverController.text = _effectiveServer(widget.account.serverUrl);
    if (!widget.account.signedIn && (widget.account.oauth != null || widget.account.pairing != null)) {
      _expanded = true;
    }
  }

  @override
  void didUpdateWidget(RemoteAccountCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.account.serverUrl != oldWidget.account.serverUrl) {
      if (widget.account.serverUrl.isNotEmpty) {
        _serverController.text = widget.account.serverUrl;
      }
      _twoFaChallenge = null;
      _twoFaMessage = null;
      _twoFaController.clear();
    }
    if (!oldWidget.account.signedIn && widget.account.signedIn) {
      _passwordController.clear();
      _twoFaController.clear();
      _pairCodeController.clear();
      _twoFaChallenge = null;
      _twoFaMessage = null;
      _actionError = null;
      _serverError = null;
      _expanded = false;
    } else if (!widget.account.signedIn &&
        (widget.account.oauth != null || widget.account.pairing != null) &&
        !_expanded) {
      _expanded = true;
    }
    if (oldWidget.account.pairing?.sessionId != widget.account.pairing?.sessionId) {
      _pairCodeController.clear();
    }
  }

  @override
  void dispose() {
    _serverController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _twoFaController.dispose();
    _pairCodeController.dispose();
    super.dispose();
  }

  static String _effectiveServer(String raw) => raw.trim().isEmpty ? defaultRelayServer : raw.trim();

  static String _serverHost(String raw) {
    final uri = Uri.tryParse(_effectiveServer(raw));
    if (uri == null || uri.host.isEmpty) return 'dsh.r2049.cn';
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  static String _formatFingerprint(String fingerprint) {
    final groups = formatPairingFingerprint(fingerprint).split(' ');
    return [for (var i = 0; i < groups.length; i += 4) groups.skip(i).take(4).join(' ')].join('\n');
  }

  static List<RemoteAccountProvider> _orderedProviders(List<RemoteAccountProvider> providers) => [
    for (final p in providers)
      if (p.id == 'github') p,
    for (final p in providers)
      if (p.id != 'github') p,
  ];

  String? _validatedServerUrl() {
    final raw = _serverController.text.trim();
    if (raw.isEmpty) return defaultRelayServer;
    try {
      return normalizeServerUrl(raw).origin;
    } on ArgumentError {
      setState(() => _serverError = context.l10n.desktopRemoteInvalidServer);
      return null;
    }
  }

  Future<void> _loadProviders({String? serverUrl}) async {
    final epoch = ++_providersEpoch;
    setState(() => _loadingProviders = true);
    try {
      final result = await ref.read(thisComputerProvider.notifier).remoteAccountProviders(serverUrl: serverUrl);
      if (!mounted || epoch != _providersEpoch) return;
      setState(() {
        _providers = _orderedProviders(result.providers);
        _supportsPairing = result.supportsPairing;
        _providersLoaded = true;
      });
    } catch (_) {
      if (!mounted || epoch != _providersEpoch) return;
      setState(() {
        _providers = const [];
        _supportsPairing = false;
        _providersLoaded = true;
      });
    } finally {
      if (mounted && epoch == _providersEpoch) setState(() => _loadingProviders = false);
    }
  }

  void _toggleExpand() {
    final next = !_expanded;
    setState(() {
      _expanded = next;
      _actionError = null;
      _serverError = null;
      if (!next) {
        _passwordController.clear();
        _twoFaController.clear();
        _twoFaChallenge = null;
        _twoFaMessage = null;
      }
    });
    if (next && !_providersLoaded) {
      unawaited(_loadProviders(serverUrl: _effectiveServer(widget.account.serverUrl)));
    }
  }

  Future<void> _applyServer() async {
    if (_busy) return;
    final canonical = _validatedServerUrl();
    if (canonical == null) return;
    setState(() {
      _busy = true;
      _serverError = null;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remoteSetServer(canonical);
      if (!mounted) return;
      _serverController.text = canonical;
      _twoFaController.clear();
      setState(() {
        _twoFaChallenge = null;
        _twoFaMessage = null;
      });
      await _loadProviders(serverUrl: canonical);
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOAuth(String providerId) async {
    if (_busy) return;
    final canonical = _validatedServerUrl();
    if (canonical == null) return;
    setState(() {
      _busy = true;
      _serverError = null;
      _actionError = null;
    });
    try {
      final notifier = ref.read(thisComputerProvider.notifier);
      if (canonical != _effectiveServer(widget.account.serverUrl)) {
        await notifier.remoteSetServer(canonical);
      }
      await notifier.remoteOAuthStart(providerId);
      if (!mounted) return;
      final url = ref.read(thisComputerProvider).remoteAccount?.oauth?.loginUrl;
      if (url != null && url.isNotEmpty) {
        final uri = Uri.tryParse(url);
        if (uri != null) unawaited(ref.read(urlOpenerProvider)(uri));
      }
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelOAuth() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remoteOAuthCancel();
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startPairing() async {
    if (_busy) return;
    final canonical = _validatedServerUrl();
    if (canonical == null) return;
    setState(() {
      _busy = true;
      _serverError = null;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remotePairStart(serverUrl: canonical);
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmPairing() async {
    if (_busy) return;
    final code = _pairCodeController.text.replaceAll(RegExp(r'\s+'), '');
    if (code.length != 8) {
      setState(() => _actionError = context.l10n.desktopRemotePairCodeHint);
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remotePairConfirm(code);
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelPairing() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remotePairCancel();
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitPassword() async {
    if (_busy) return;
    final canonical = _validatedServerUrl();
    if (canonical == null) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _actionError = context.l10n.remoteRelayLoginRequired);
      return;
    }
    setState(() {
      _busy = true;
      _serverError = null;
      _actionError = null;
    });
    try {
      final result = await ref
          .read(thisComputerProvider.notifier)
          .remoteLoginPassword(email, password, serverUrl: canonical);
      if (!mounted) return;
      switch (result) {
        case RemotePasswordSignedIn():
          _passwordController.clear();
          setState(() {
            _twoFaChallenge = null;
            _twoFaMessage = null;
            _expanded = false;
          });
        case RemotePasswordNeeds2fa(:final challengeToken, :final message):
          _passwordController.clear();
          _twoFaController.clear();
          setState(() {
            _twoFaChallenge = challengeToken;
            _twoFaMessage = message;
          });
      }
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit2fa() async {
    final challenge = _twoFaChallenge;
    if (_busy || challenge == null) return;
    final code = _twoFaController.text.trim();
    if (code.isEmpty) {
      setState(() => _actionError = context.l10n.desktopRemote2faHint);
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remoteLogin2fa(challenge, code);
      if (!mounted) return;
      _twoFaController.clear();
      setState(() {
        _twoFaChallenge = null;
        _twoFaMessage = null;
        _expanded = false;
      });
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshHosts() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remoteRefreshHosts();
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _toggleHost(RemoteAccountHost host, bool currentlyConnected) async {
    if (_busyHosts.contains(host.id)) return;
    setState(() {
      _busyHosts.add(host.id);
      _actionError = null;
    });
    try {
      final notifier = ref.read(thisComputerProvider.notifier);
      if (currentlyConnected) {
        await notifier.remoteDisconnectHost(hostId: host.id);
      } else {
        await notifier.remoteConnectHost(host.id);
      }
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busyHosts.remove(host.id));
    }
  }

  Future<void> _removeHost(RemoteAccountHost host) async {
    if (_busyHosts.contains(host.id)) return;
    final l10n = context.l10n;
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.remoteRemoveHostTitle(host.name)),
        content: Text(l10n.remoteRemoveHostBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: DshColors.of(dialog).danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.desktopRemove),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busyHosts.add(host.id);
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remoteRemoveHost(host.id);
    } catch (error) {
      if (mounted) {
        final unsupported =
            error is DshHttpException && (error.statusCode == 404 || error.statusCode == 405);
        setState(
          () => _actionError = unsupported ? l10n.remoteErrRemoveHostUnsupported : _friendlyError(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busyHosts.remove(host.id));
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(thisComputerProvider.notifier).remoteLogout();
    } catch (error) {
      if (mounted) setState(() => _actionError = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendlyError(Object error) {
    if (error is DshHttpException && error.message.trim().isNotEmpty) {
      return error.message;
    }
    return context.l10n.desktopRemoteActionFailed;
  }

  InputDecoration _fieldDecoration(
    BuildContext context, {
    required String hint,
    String? error,
    Widget? suffix,
  }) {
    final hairline = DshSurfaces.of(context).card.hairline;
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: desktopWell(context),
      hintText: hint,
      errorText: error,
      suffixIcon: suffix,
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: hairline, width: 0.5),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: hairline, width: 0.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: desktopFocusRing(context), width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return GlassSurface(
      key: const ValueKey('devices-remote-account-card'),
      tier: GlassTier.card,
      borderRadius: AppShape.radiusXl,
      padding: const EdgeInsets.fromLTRB(22, 16, 20, 16),
      child: account.signedIn ? _buildSignedIn(context, account) : _buildSignedOut(context, account),
    );
  }

  Widget _buildSignedOut(BuildContext context, RemoteAccountState account) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    final lockedOpen = account.oauth != null || account.pairing != null;
    final showPanel = _expanded || lockedOpen;
    final serverHost = _serverHost(account.serverUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(AppIcons.cloud, size: 17, color: colors.textTertiary),
            const SizedBox(width: 9),
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    l10n.desktopRemoteAccountTitle,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  DecoratedBox(
                    key: const ValueKey('devices-remote-server-badge'),
                    decoration: ShapeDecoration(color: desktopWell(context), shape: const StadiumBorder()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      child: Text(
                        serverHost,
                        style: AppType.mono(size: 11.5, color: colors.textTertiary),
                      ),
                    ),
                  ),
                  DecoratedBox(
                    key: const ValueKey('devices-remote-optional-badge'),
                    decoration: ShapeDecoration(color: desktopWell(context), shape: const StadiumBorder()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                      child: Text(
                        l10n.desktopRemoteOptionalBadge,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textTertiary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!lockedOpen) ...[
              const SizedBox(width: 8),
              DesktopHover(
                key: const ValueKey('devices-remote-expand'),
                onTap: _busy ? null : _toggleExpand,
                semanticLabel: showPanel ? l10n.desktopRemoteCollapse : l10n.desktopSignIn,
                borderRadius: AppShape.radiusSm,
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  child: Text(
                    showPanel ? l10n.desktopRemoteCollapse : l10n.desktopSignIn,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(
          l10n.desktopRemoteAccountHint,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
        ),
        if (!showPanel && account.error != null && account.error!.isNotEmpty) ...[
          const SizedBox(height: 8),
          _ErrorLine(text: account.error!),
        ],
        ExpandReveal(
          open: showPanel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Divider(height: 1, thickness: 0.5, color: hairline),
              const SizedBox(height: 12),
              // 1. Server URL editor
              Text(
                l10n.desktopRemoteServerLabel,
                style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('devices-remote-server-input'),
                      controller: _serverController,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: AppType.mono(size: 13),
                      onChanged: (_) {
                        if (_serverError != null) setState(() => _serverError = null);
                      },
                      onSubmitted: (_) => unawaited(_applyServer()),
                      decoration: _fieldDecoration(context, hint: defaultRelayServer, error: _serverError),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    key: const ValueKey('devices-remote-server-apply'),
                    onPressed: _busy ? null : () => unawaited(_applyServer()),
                    child: Text(l10n.desktopRemoteServerApply),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // 2. Active OAuth waiting state, or 3. Active phone QR pairing, or 4. Login options
              if (account.oauth case final oauth?)
                _buildOAuthWaiting(context, oauth)
              else if (account.pairing case final pairing?)
                _buildPairingActive(context, pairing)
              else
                _buildLoginMethods(context, hairline),
              if ((_actionError ?? account.error) case final err? when err.isNotEmpty) ...[
                const SizedBox(height: 10),
                _ErrorLine(key: const ValueKey('devices-remote-error'), text: err),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOAuthWaiting(BuildContext context, RemoteAccountOAuth oauth) {
    final l10n = context.l10n, theme = Theme.of(context);
    return DecoratedBox(
      key: const ValueKey('devices-remote-oauth-waiting'),
      decoration: BoxDecoration(color: desktopWell(context), borderRadius: AppShape.radiusMd),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Expanded(child: Text(l10n.desktopRemoteOAuthWaiting, style: theme.textTheme.bodyMedium)),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('devices-remote-oauth-reopen'),
                  onPressed: () {
                    final uri = Uri.tryParse(oauth.loginUrl);
                    if (uri != null) unawaited(ref.read(urlOpenerProvider)(uri));
                  },
                  icon: const Icon(AppIcons.openExternal, size: 16),
                  label: Text(l10n.remoteReopenBrowser),
                ),
                TextButton(
                  key: const ValueKey('devices-remote-oauth-cancel'),
                  onPressed: _busy ? null : () => unawaited(_cancelOAuth()),
                  child: Text(l10n.commonCancel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPairingActive(BuildContext context, RemoteAccountPairing pairing) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    return DecoratedBox(
      key: const ValueKey('devices-remote-pairing-active'),
      decoration: BoxDecoration(color: desktopWell(context), borderRadius: AppShape.radiusMd),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final sideBySide = constraints.maxWidth >= 420;
            final qrPlate = Container(
              width: 140,
              height: 140,
              padding: const EdgeInsets.all(10),
              decoration: ShapeDecoration(
                color: Colors.white,
                shape: RoundedSuperellipseBorder(
                  borderRadius: AppShape.radiusMd,
                  side: BorderSide(color: hairline, width: 0.5),
                ),
              ),
              child: QrCodeView(
                data: pairing.qrText,
                size: 120,
                quietZone: 0,
                semanticLabel: l10n.desktopRemotePairStart,
              ),
            );
            final details = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.desktopRemotePairQrHint,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45),
                ),
                if (pairing.mobileName case final mobile? when mobile.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    l10n.desktopRemotePairClaimedBy(mobile),
                    style: theme.textTheme.labelMedium?.copyWith(color: colors.success, fontWeight: FontWeight.w500),
                  ),
                ],
                if (pairing.fingerprint.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(color: colors.codeWellBg, borderRadius: AppShape.radiusSm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Text(
                        _formatFingerprint(pairing.fingerprint),
                        key: const ValueKey('devices-remote-pair-fingerprint'),
                        style: AppType.mono(size: 11.5, color: colors.codeWellFg, height: 1.45),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('devices-remote-pair-code-input'),
                  controller: _pairCodeController,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: AppType.mono(size: 15, weight: FontWeight.w500),
                  onSubmitted: (_) => unawaited(_confirmPairing()),
                  decoration: _fieldDecoration(context, hint: l10n.desktopRemotePairCodeHint),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      key: const ValueKey('devices-remote-pair-cancel'),
                      onPressed: _busy ? null : () => unawaited(_cancelPairing()),
                      child: Text(l10n.commonCancel),
                    ),
                    FilledButton(
                      key: const ValueKey('devices-remote-pair-confirm'),
                      onPressed: _busy ? null : () => unawaited(_confirmPairing()),
                      child: Text(l10n.desktopRemotePairConfirm),
                    ),
                  ],
                ),
              ],
            );
            if (sideBySide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 14,
                children: [
                  qrPlate,
                  Expanded(child: details),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Center(child: qrPlate),
                details,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildLoginMethods(BuildContext context, Color hairline) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final oauthProviders = _providers.where((p) => p.supportsQrLogin).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_loadingProviders)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.8)),
                SizedBox(width: 8),
              ],
            ),
          )
        else if (oauthProviders.isNotEmpty || _supportsPairing) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, provider) in oauthProviders.indexed)
                if (i == 0)
                  FilledButton.icon(
                    key: ValueKey('devices-remote-oauth-${provider.id}'),
                    onPressed: _busy ? null : () => unawaited(_startOAuth(provider.id)),
                    icon: const Icon(AppIcons.openExternal, size: 16),
                    label: Text(l10n.remoteSignInWithProvider(provider.displayName)),
                  )
                else
                  FilledButton.tonalIcon(
                    key: ValueKey('devices-remote-oauth-${provider.id}'),
                    onPressed: _busy ? null : () => unawaited(_startOAuth(provider.id)),
                    icon: const Icon(AppIcons.openExternal, size: 16),
                    label: Text(l10n.remoteSignInWithProvider(provider.displayName)),
                  ),
              if (_supportsPairing)
                FilledButton.tonalIcon(
                  key: const ValueKey('devices-remote-pair-start'),
                  onPressed: _busy ? null : () => unawaited(_startPairing()),
                  icon: const Icon(AppIcons.qrCode, size: 16),
                  label: Text(l10n.desktopRemotePairStart),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 0.5, color: hairline),
          const SizedBox(height: 12),
        ],
        // Email & Password / inline 2FA
        Text(
          l10n.desktopRemotePasswordLogin,
          style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        if (_twoFaChallenge != null) ...[
          Text(
            _twoFaMessage?.isNotEmpty == true ? _twoFaMessage! : l10n.desktopRemote2faHint,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('devices-remote-2fa-input'),
            controller: _twoFaController,
            keyboardType: TextInputType.number,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => unawaited(_submit2fa()),
            decoration: _fieldDecoration(context, hint: l10n.desktopRemote2faHint),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _twoFaChallenge = null;
                        _twoFaMessage = null;
                        _twoFaController.clear();
                        _actionError = null;
                      }),
                child: Text(l10n.commonCancel),
              ),
              FilledButton(
                key: const ValueKey('devices-remote-2fa-submit'),
                onPressed: _busy ? null : () => unawaited(_submit2fa()),
                child: Text(l10n.desktopRemote2faSubmit),
              ),
            ],
          ),
        ] else ...[
          TextField(
            key: const ValueKey('devices-remote-email-input'),
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            decoration: _fieldDecoration(context, hint: l10n.remoteEmail),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('devices-remote-password-input'),
            controller: _passwordController,
            obscureText: _obscurePassword,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => unawaited(_submitPassword()),
            decoration: _fieldDecoration(
              context,
              hint: l10n.remotePassword,
              suffix: IconButton(
                icon: Icon(_obscurePassword ? AppIcons.showSecret : AppIcons.hideSecret, size: 17),
                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FilledButton(
                key: const ValueKey('devices-remote-password-submit'),
                onPressed: _busy ? null : () => unawaited(_submitPassword()),
                child: _busy
                    ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                    : Text(l10n.commonSignIn),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildSignedIn(BuildContext context, RemoteAccountState account) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    final serverHost = _serverHost(account.serverUrl);

    final (StatusTone tone, String statusText, Color statusColor) = switch (account.status) {
      RemoteAccountStatus.connected => (StatusTone.ok, l10n.desktopRemoteHostOnline, colors.success),
      RemoteAccountStatus.connecting => (
        StatusTone.busy,
        l10n.desktopRelayStatusConnecting,
        theme.colorScheme.primary,
      ),
      RemoteAccountStatus.error => (StatusTone.error, l10n.desktopRelayStatusError, colors.danger),
      RemoteAccountStatus.off => (StatusTone.idle, l10n.desktopRelayStatusStandby, colors.textTertiary),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(AppIcons.cloud, size: 17, color: theme.colorScheme.primary),
            const SizedBox(width: 9),
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 4,
                children: [
                  Text(
                    l10n.desktopRemoteAccountTitle,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StatusDot(tone: tone, size: 7, animateColor: true),
                      const SizedBox(width: 6),
                      Text(
                        statusText,
                        key: const ValueKey('devices-remote-status'),
                        style: theme.textTheme.labelMedium?.copyWith(color: statusColor, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                  if (account.hostOnly)
                    DecoratedBox(
                      key: const ValueKey('devices-remote-host-only-badge'),
                      decoration: ShapeDecoration(color: desktopWell(context), shape: const StadiumBorder()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Text(
                          l10n.desktopRemoteHostOnlyBadge,
                          style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!account.hostOnly) ...[
              const SizedBox(width: 6),
              DesktopKey(
                key: const ValueKey('devices-remote-refresh'),
                icon: AppIcons.refresh,
                tooltip: l10n.remoteRefreshHosts,
                onPressed: _refreshing ? null : () => unawaited(_refreshHosts()),
              ),
            ],
            const SizedBox(width: 4),
            DesktopHover(
              key: const ValueKey('devices-remote-logout'),
              onTap: _busy ? null : () => unawaited(_logout()),
              semanticLabel: l10n.remoteSignOut,
              borderRadius: AppShape.radiusSm,
              cursor: SystemMouseCursors.click,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: Text(
                  l10n.remoteSignOut,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.textTertiary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (account.account case final label? when label.isNotEmpty)
              Text(
                label,
                key: const ValueKey('devices-remote-account-name'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            Text(
              serverHost,
              style: AppType.mono(size: 12, color: colors.textTertiary),
            ),
          ],
        ),
        if ((_actionError ?? account.error) case final err? when err.isNotEmpty) ...[
          const SizedBox(height: 8),
          _ErrorLine(key: const ValueKey('devices-remote-error'), text: err),
        ],
        if (account.hostOnly) ...[
          const SizedBox(height: 10),
          Text(
            l10n.desktopRemoteHostOnlyHint,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
          ),
        ] else ...[
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 0.5, color: hairline),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.desktopRemoteSiblingHosts,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (account.hosts.isNotEmpty)
                DecoratedBox(
                  decoration: ShapeDecoration(color: desktopWell(context), shape: const StadiumBorder()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                    child: Text(
                      '${account.hosts.length}',
                      style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary)),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (account.hosts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                l10n.desktopRemoteNoSiblingHosts,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final host in account.hosts)
                  _SiblingHostRow(
                    host: host,
                    connected: host.connected || account.connectedHostIds.contains(host.id),
                    busy: _busyHosts.contains(host.id),
                    onToggle: () => unawaited(
                      _toggleHost(host, host.connected || account.connectedHostIds.contains(host.id)),
                    ),
                    onRemove: !host.online && !(host.connected || account.connectedHostIds.contains(host.id))
                        ? () => unawaited(_removeHost(host))
                        : null,
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

class _SiblingHostRow extends StatelessWidget {
  const _SiblingHostRow({
    required this.host,
    required this.connected,
    required this.busy,
    required this.onToggle,
    this.onRemove,
  });

  final RemoteAccountHost host;
  final bool connected;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final subtitleParts = <String>[
      if (host.platform.isNotEmpty) RelayHost.platformLabel(host.platform),
      if (connected)
        l10n.desktopRemoteInHive
      else if (host.online)
        l10n.desktopOnline
      else
        l10n.desktopAway,
      if (host.harnessVersion case final v? when v.isNotEmpty) 'Harness $v',
    ];
    final actionStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 11)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: WidgetStatePropertyAll(theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500)),
    );
    return Padding(
      key: ValueKey('devices-remote-host-${host.id}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            AppIcons.computer,
            size: 18,
            color: host.online ? theme.colorScheme.onSurface : colors.textTertiary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        host.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(width: 6),
                    StatusDot(tone: host.online ? StatusTone.ok : StatusTone.idle, size: 6),
                  ],
                ),
                Text(
                  subtitleParts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: connected ? colors.success : colors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (connected)
            TextButton(
              key: ValueKey('devices-remote-host-action-${host.id}'),
              style: actionStyle.copyWith(foregroundColor: WidgetStatePropertyAll(colors.textTertiary)),
              onPressed: busy ? null : onToggle,
              child: busy
                  ? const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : Text(l10n.desktopRemoteDisconnectHive),
            )
          else ...[
            FilledButton.tonal(
              key: ValueKey('devices-remote-host-action-${host.id}'),
              style: actionStyle,
              onPressed: !host.online || busy ? null : onToggle,
              child: busy
                  ? const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : Text(l10n.desktopRemoteJoinHive),
            ),
            if (onRemove != null) ...[
              const SizedBox(width: 4),
              DesktopKey(
                key: ValueKey('devices-remote-host-remove-${host.id}'),
                icon: AppIcons.remove,
                tooltip: l10n.remoteRemoveHost,
                onPressed: busy ? null : onRemove,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(AppIcons.warning, size: 14, color: colors.danger),
        ),
        Expanded(
          child: Text(
            text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.danger, height: 1.4),
          ),
        ),
      ],
    );
  }
}
