// Two-phase progressive Agent CLI scanning with Stale-While-Revalidate (SWR)
// caching, bounded per-backend probing, cooldown-gated auto-refresh, and
// explicit manual rescan / custom CLI path override / WSL scan toggle.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import 'agent_backend_state.dart';
import 'agent_known_state.dart';
import 'agent_live_state.dart';
import 'connection_state.dart';
import 'engine_error_text.dart';
import 'hosts_state.dart';

String get _scanLang => appL10n.localeName.startsWith('zh') ? 'zh' : 'en';

/// Human-readable reason why agent detection failed, preserving actionable
/// host and transport diagnostics instead of collapsing everything into one line.
String agentDetectErrorReason(L10n l10n, Object error) {
  String combine(String primary, String detail) {
    final clean = detail.trim();
    if (clean.isEmpty || clean == primary) return primary;
    return l10n.remoteErrorDetail(primary, clean);
  }

  if (error is TimeoutException) {
    return combine(l10n.agentOpenTimeout, error.message ?? '');
  }
  if (error is DshRemoteException) {
    final known = engineErrorReason(error);
    final msg = error.message.trim();
    if (known != null) return combine(known, msg);
    return msg.isNotEmpty ? msg : error.code;
  }
  if (error is DshHttpException) {
    final known = engineErrorReason(error);
    final msg = error.message.trim();
    if (known != null) return combine(known, msg);
    return msg.isNotEmpty ? 'HTTP ${error.statusCode}: $msg' : 'HTTP ${error.statusCode}';
  }
  if (error is DshTransportException) {
    final msg = error.message.trim();
    if (msg.contains('timed out')) return combine(l10n.agentOpenTimeout, msg);
    return combine(l10n.commonEngineUnreachable, msg);
  }
  if (error is DshException) {
    final known = engineErrorReason(error);
    final msg = error.message.trim();
    if (known != null) return combine(known, msg);
    if (msg.isNotEmpty) return msg;
  }
  final known = engineErrorReason(error);
  if (known != null) return known;
  final raw = '$error'.trim();
  return raw.isEmpty ? l10n.agentBackendDetectFailed : raw;
}

/// Clock used for scan cooldown checks; overridable in tests.
final agentScanClockProvider = Provider<DateTime Function()>((_) => () => clock.now());

/// Container-scoped in-memory SWR snapshot cache keyed by `<hostKind>.<hostId>`.
final _agentBackendsMemoryCacheProvider = Provider<Map<String, AgentBackendsSnapshot>>((_) => {});

/// Progressive scan state for the active Host's external agent backends.
@immutable
class AgentBackendsScanState {
  const AgentBackendsScanState({
    this.snapshot,
    this.supported = true,
    this.loading = false,
    this.rescanning = false,
    this.probingIds = const <String>{},
    this.error,
    this.stackTrace,
    this.fromCache = false,
    this.lastCompletedAt,
  });

  final AgentBackendsSnapshot? snapshot;

  /// False when the Host cannot run external agents or returned `agent-backends/unsupported`.
  final bool supported;

  /// True only during cold start before any snapshot (cache or Host) is available.
  final bool loading;

  /// True while a scan (fast phase or background probes) is in flight.
  final bool rescanning;

  /// Backend ids currently awaiting Phase 2 (`only: [id]`) probe completion.
  final Set<String> probingIds;

  /// Fatal error when no snapshot is available (or last failed initial fetch).
  final Object? error;
  final StackTrace? stackTrace;

  /// True while [snapshot] came only from local SWR cache before the Host answered.
  final bool fromCache;

  /// Timestamp when the most recent scan completed (used for cooldown gating).
  final DateTime? lastCompletedAt;

  bool get isRescanning => rescanning || probingIds.isNotEmpty;

  AgentBackendsScanState copyWith({
    AgentBackendsSnapshot? snapshot,
    bool clearSnapshot = false,
    bool? supported,
    bool? loading,
    bool? rescanning,
    Set<String>? probingIds,
    Object? error,
    StackTrace? stackTrace,
    bool clearError = false,
    bool? fromCache,
    DateTime? lastCompletedAt,
    bool clearLastCompletedAt = false,
  }) => AgentBackendsScanState(
    snapshot: clearSnapshot ? null : (snapshot ?? this.snapshot),
    supported: supported ?? this.supported,
    loading: loading ?? this.loading,
    rescanning: rescanning ?? this.rescanning,
    probingIds: probingIds ?? this.probingIds,
    error: clearError ? null : (error ?? this.error),
    stackTrace: clearError ? null : (stackTrace ?? this.stackTrace),
    fromCache: fromCache ?? this.fromCache,
    lastCompletedAt: clearLastCompletedAt ? null : (lastCompletedAt ?? this.lastCompletedAt),
  );
}

/// Connection used for external agent backend discovery and installs: on this computer's
/// desktop host it talks straight to the local agent host once ready, without waiting for
/// `dsh web`. Falls back to [activeConnectionProvider] for remote/mobile hosts and tests.
final agentBackendsConnectionProvider = Provider<HostConnection?>((ref) {
  final host = ref.watch(activeHostProvider);
  final fallback = ref.watch(defaultHostProvider);
  final onThisComputer = host.isThisComputer || (host.kind == HostKind.local && fallback.isThisComputer);
  if (onThisComputer) {
    final direct = ref.watch(thisHostAgentsConnectionProvider);
    if (direct != null) return direct;
  }
  return ref.watch(activeConnectionProvider).value;
});

/// Manages SWR hydration, two-phase progressive CLI scanning, cooldown-gated
/// auto-refresh, manual rescan, custom CLI path overrides, and WSL scan toggle.
///
/// Stays completely inert until [ensureActivated] is called by the real
/// (non-overridden) [agentBackendsProvider], so tests overriding
/// [agentBackendsProvider] never trigger background network I/O.
class AgentBackendsScanController extends Notifier<AgentBackendsScanState> {
  static const defaultCooldown = Duration(seconds: 30);
  static const _maxProbeConcurrency = 4;

  static String swrPrefsKey(HostRef host) => 'agent_backends_swr.${host.kind.name}.${host.id}';
  static String manualPathsPrefsKey(HostRef host) => 'agent_backend_manual_paths.${host.kind.name}.${host.id}';
  static String _memoryKey(HostRef host) => '${host.kind.name}.${host.id}';

  HostConnection? _connection;
  late HostRef _host;
  var _generation = 0;
  var _activated = false;
  var _inFlight = false;
  var _inFlightForced = false;
  DateTime? _lastAttemptAt;
  Future<void>? _activeRun;

  bool get isActivated => _activated;

  @override
  AgentBackendsScanState build() {
    _connection = ref.watch(agentBackendsConnectionProvider);
    _host = ref.watch(activeHostProvider);
    _generation++;
    _activated = false;
    _inFlight = false;
    _inFlightForced = false;
    _lastAttemptAt = null;
    _activeRun = null;

    ref.listen(agentBackendsRefreshProvider, (previous, next) {
      if (previous != null && next != previous && _activated) {
        unawaited(rescan(force: true));
      }
    });

    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) {
      return const AgentBackendsScanState(supported: false);
    }
    return const AgentBackendsScanState();
  }

  /// Lazily kicks off initial SWR hydration + progressive scan when watched by
  /// the real [agentBackendsProvider]. Never mutates state synchronously.
  void ensureActivated() {
    if (_activated) return;
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return;
    _activated = true;
    final gen = _generation;
    unawaited(
      Future.microtask(() async {
        if (!ref.mounted || gen != _generation) return;
        await _runScan(force: false, allowSwr: true);
      }),
    );
  }

  /// Quietly re-scans if activated, idle, and past [cooldown].
  ///
  /// Passes `refresh: true` so the Host re-reads Registry/login-shell PATH and
  /// directory listings to pick up newly installed CLIs when returning to the
  /// window or revisiting the Agents page.
  Future<void> maybeRefresh({Duration cooldown = defaultCooldown}) async {
    if (!_activated || _inFlight || !state.supported) return;
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return;
    final now = ref.read(agentScanClockProvider)();
    final last = state.lastCompletedAt ?? _lastAttemptAt;
    if (last != null && now.difference(last) < cooldown) return;
    await _runScan(force: true, allowSwr: false);
  }

  /// Explicit user-triggered rescan (bypasses cooldown, keeps current list
  /// visible while refreshing).
  Future<void> rescan({bool force = true}) async {
    if (!_activated) {
      ref.invalidate(agentBackendsProvider);
      return;
    }
    if (_inFlight && (_inFlightForced || !force)) {
      await _activeRun;
      return;
    }
    await _runScan(force: force, allowSwr: false);
  }

  /// Loads saved manual CLI path overrides for the active Host (combining
  /// locally remembered entries with any `overridePath` in the live snapshot).
  Future<Map<String, String>> loadManualPaths() async {
    final result = <String, String>{};
    try {
      final raw = (await SharedPreferences.getInstance()).getString(manualPathsPrefsKey(_host));
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key is String && value is String && value.trim().isNotEmpty) {
              result[key] = value.trim();
            }
          }
        }
      }
    } catch (_) {}
    if (state.snapshot case final snap?) {
      for (final backend in snap.backends) {
        if (backend.overridePath case final path? when path.trim().isNotEmpty) {
          result[backend.id] = path.trim();
        }
      }
    }
    return result;
  }

  Future<void> _persistManualPath(HostRef host, String backendId, String? path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = manualPathsPrefsKey(host);
      final map = <String, String>{};
      final raw = prefs.getString(key);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is String && entry.value is String && (entry.value as String).trim().isNotEmpty) {
              map[entry.key as String] = (entry.value as String).trim();
            }
          }
        }
      }
      if (path == null || path.isEmpty) {
        map.remove(backendId);
      } else {
        map[backendId] = path;
      }
      if (map.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, jsonEncode(map));
      }
    } catch (_) {}
  }

  /// Merges a single freshly detected backend row (e.g. from `backend-path-set`
  /// or manual custom agent registration) into the current snapshot immediately,
  /// creating a snapshot if automatic detection had previously failed.
  void applyBackendUpdate(AgentBackendInfo item) {
    final current = state.snapshot;
    final updated = current == null
        ? AgentBackendsSnapshot(backends: [item], live: const [])
        : _replaceBackend(current, item);
    state = state.copyWith(
      snapshot: updated,
      supported: true,
      loading: false,
      probingIds: state.probingIds.where((id) => id != item.id).toSet(),
      fromCache: false,
      clearError: true,
    );
    _rememberSnapshot(updated, persist: !state.isRescanning);
  }

  /// Records a custom ACP agent added on the active Host immediately so it
  /// becomes selectable even when automatic detection previously failed.
  void recordCustomAgent(AgentCustomAgent agent) {
    applyBackendUpdate(
      AgentBackendInfo(
        id: agent.id,
        label: agent.label,
        acp: true,
        installed: true,
        status: 'ready',
        executablePath: agent.command,
        source: 'override',
      ),
    );
  }

  /// Sets or clears a built-in backend's custom CLI path override on the Host
  /// and immediately applies the returned detection row. Returns null on
  /// success, or an error message on failure.
  Future<String?> setBackendPath(String backendId, String? path) async {
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return '';
    final host = _host;
    final trimmed = path?.trim();
    final normalized = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    try {
      final result = await connection.client.setAgentBackendPath(backendId, normalized);
      await _persistManualPath(host, backendId, normalized);
      if (!ref.mounted) return null;
      final wasEmpty = state.snapshot == null;
      if (result.item case final item?) {
        applyBackendUpdate(item);
        if (wasEmpty) unawaited(rescan(force: true));
      } else {
        unawaited(rescan(force: true));
      }
      return null;
    } catch (error) {
      if (error is DshException && error.message.trim().isNotEmpty) {
        return error.message.trim();
      }
      return agentDetectErrorReason(appL10n, error);
    }
  }

  /// Toggles WSL CLI discovery on the Host (`settings.scanWsl`) and triggers a
  /// fresh scan so the WSL card and `WSL · <distro>` badges update immediately.
  Future<String?> setScanWsl(bool enabled) async {
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return '';
    try {
      await connection.client.setAgentHostScanWsl(enabled);
      if (!ref.mounted) return null;
      final current = state.snapshot;
      if (current?.wsl case final wsl?) {
        final nextWsl = AgentWslSnapshot(
          available: wsl.available,
          enabled: enabled,
          distros: enabled ? wsl.distros : const [],
        );
        state = state.copyWith(snapshot: current!.copyWith(wsl: nextWsl));
      }
      ref.invalidate(agentHostSettingsProvider);
      unawaited(rescan(force: true));
      return null;
    } on DshException catch (error) {
      return error.message;
    }
  }

  Future<void> _runScan({required bool force, required bool allowSwr}) {
    final run = _executeScan(force: force, allowSwr: allowSwr);
    _activeRun = run;
    return run;
  }

  Future<void> _executeScan({required bool force, required bool allowSwr}) async {
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return;
    final host = _host;
    final gen = ++_generation;
    _inFlight = true;
    _inFlightForced = force;
    _lastAttemptAt = ref.read(agentScanClockProvider)();

    try {
      if (allowSwr && state.snapshot == null) {
        await _hydrateSwr(host, gen);
        if (!ref.mounted || gen != _generation) return;
      }

      state = state.copyWith(
        loading: state.snapshot == null,
        rescanning: true,
        clearError: state.snapshot == null,
      );

      final phase1 = await _fetchPhase1(connection, force: force);
      if (!ref.mounted || gen != _generation) return;
      if (phase1 == null) {
        if (state.snapshot == null) {
          state = const AgentBackendsScanState(supported: false);
        } else {
          state = state.copyWith(loading: false, rescanning: false, probingIds: const <String>{});
        }
        return;
      }

      final toProbe = [
        for (final backend in phase1.backends)
          if (backend.isChecking || (backend.isNeedsComponent && (backend.version == null || force))) backend.id,
      ];
      final shouldProbeWsl = phase1.wsl?.available == true && phase1.wsl?.enabled == true;
      final hasPhase2 = toProbe.isNotEmpty || shouldProbeWsl;

      final now = ref.read(agentScanClockProvider)();
      state = state.copyWith(
        snapshot: phase1,
        supported: true,
        loading: false,
        rescanning: hasPhase2,
        probingIds: toProbe.toSet(),
        clearError: true,
        fromCache: false,
        lastCompletedAt: hasPhase2 ? state.lastCompletedAt : now,
      );
      _rememberSnapshot(phase1, persist: !hasPhase2);

      if (!hasPhase2) return;

      // Phase 2: bounded concurrent single-backend probes (wsl: false) plus at
      // most one dedicated WSL refresh (only: [], wsl: true) when WSL scanning
      // is available and enabled.
      var cursor = 0;
      Future<void> worker() async {
        while (true) {
          if (!ref.mounted || gen != _generation) return;
          if (cursor >= toProbe.length) return;
          final id = toProbe[cursor++];
          await _probeOne(connection, id: id, force: force, generation: gen);
        }
      }

      final workerCount = math.min(_maxProbeConcurrency, toProbe.length);
      await Future.wait([
        for (var i = 0; i < workerCount; i++) worker(),
        if (shouldProbeWsl) _probeWsl(connection, force: force, generation: gen),
      ]);

      if (!ref.mounted || gen != _generation) return;
      final completedAt = ref.read(agentScanClockProvider)();
      state = state.copyWith(
        loading: false,
        rescanning: false,
        probingIds: const <String>{},
        lastCompletedAt: completedAt,
      );
      if (state.snapshot case final finalSnap?) {
        _rememberSnapshot(finalSnap, persist: true);
      }
    } catch (error, stackTrace) {
      if (!ref.mounted || gen != _generation) return;
      // Preserve any existing snapshot so transient refresh failures don't
      // wipe the screen; only surface async error when nothing is on screen.
      state = state.copyWith(
        loading: false,
        rescanning: false,
        probingIds: const <String>{},
        error: state.snapshot == null ? error : null,
        stackTrace: state.snapshot == null ? stackTrace : null,
      );
    } finally {
      if (gen == _generation) {
        _inFlight = false;
        _inFlightForced = false;
        _activeRun = null;
      }
    }
  }

  Future<void> _hydrateSwr(HostRef host, int generation) async {
    final mem = ref.read(_agentBackendsMemoryCacheProvider);
    final memKey = _memoryKey(host);
    AgentBackendsSnapshot? cached = mem[memKey];
    if (cached == null) {
      try {
        final raw = (await SharedPreferences.getInstance()).getString(swrPrefsKey(host));
        if (raw != null && raw.isNotEmpty) {
          final parsed = AgentBackendsSnapshot.fromJson(jsonDecode(raw));
          if (parsed.backends.isNotEmpty) {
            cached = _stripCheckingFromCache(parsed);
            mem[memKey] = cached;
          }
        }
      } catch (_) {
        // Corrupted or unavailable prefs: proceed cleanly with live fetch.
      }
    }
    if (!ref.mounted || generation != _generation || cached == null || state.snapshot != null) return;
    state = state.copyWith(
      snapshot: cached,
      supported: true,
      loading: false,
      rescanning: true,
      fromCache: true,
      clearError: true,
    );
    ref.read(knownAgentsProvider.notifier).keep(cached.backends);
  }

  /// Phase 1: tries `mode: 'fast'`; gracefully degrades to a normal full call
  /// for older Hosts that reject `mode`. Returns null if unsupported.
  Future<AgentBackendsSnapshot?> _fetchPhase1(HostConnection connection, {required bool force}) async {
    try {
      return await connection.client.agentBackends(lang: _scanLang, refresh: force, mode: 'fast');
    } on DshRemoteException catch (error) {
      if (error.code == 'agent-backends/unsupported') return null;
      if (error.code == 'agent-backends/bad-request') {
        try {
          return await connection.client.agentBackends(lang: _scanLang, refresh: force);
        } on DshRemoteException catch (fallbackError) {
          if (fallbackError.code == 'agent-backends/unsupported') return null;
          rethrow;
        }
      }
      rethrow;
    }
  }

  Future<void> _probeOne(
    HostConnection connection, {
    required String id,
    required bool force,
    required int generation,
  }) async {
    try {
      final response = await connection.client.agentBackends(
        lang: _scanLang,
        refresh: force,
        only: [id],
        wsl: false,
      );
      if (!ref.mounted || generation != _generation) return;
      final current = state.snapshot;
      if (current == null) return;
      final rawItem = response.backends.where((b) => b.id == id).firstOrNull;
      final item = rawItem == null
          ? null
          : (rawItem.wslMatches.isEmpty && current.wsl?.enabled == true
              ? _withWslMatches(rawItem, _matchesForBackend(current.wsl, rawItem.id))
              : rawItem);
      var updated = item != null ? _replaceBackend(current, item) : _markProbeFailed(current, id, null);
      if (response.wsl case final wsl?) {
        updated = _applyWslSnapshot(updated, wsl);
      }
      if (response.live.isNotEmpty) {
        updated = updated.copyWith(live: response.live);
      }
      final nextProbing = {...state.probingIds}..remove(id);
      state = state.copyWith(
        snapshot: updated,
        probingIds: nextProbing,
        fromCache: false,
        clearError: true,
      );
      ref.read(knownAgentsProvider.notifier).keep(updated.backends);
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      final current = state.snapshot;
      if (current == null) return;
      final detail = error is DshException ? error.message : '$error';
      final updated = _markProbeFailed(current, id, detail);
      final nextProbing = {...state.probingIds}..remove(id);
      state = state.copyWith(
        snapshot: updated,
        probingIds: nextProbing,
        fromCache: false,
      );
    }
  }

  /// Dedicated Phase 2 WSL scan (`only: [], wsl: true`) so running distros are
  /// refreshed even when no native CLI needs probing and without blocking
  /// per-backend CLI probes. Rebuilds `wslMatches` across ALL backends.
  Future<void> _probeWsl(
    HostConnection connection, {
    required bool force,
    required int generation,
  }) async {
    try {
      final response = await connection.client.agentBackends(
        lang: _scanLang,
        refresh: force,
        only: const [],
        wsl: true,
      );
      if (!ref.mounted || generation != _generation) return;
      final current = state.snapshot;
      if (current == null || response.wsl == null) return;
      var updated = _applyWslSnapshot(current, response.wsl!);
      if (response.live.isNotEmpty) {
        updated = updated.copyWith(live: response.live);
      }
      state = state.copyWith(snapshot: updated, fromCache: false);
      ref.read(knownAgentsProvider.notifier).keep(updated.backends);
    } catch (_) {
      // Non-fatal: keep Phase 1 WSL snapshot without failing native CLI cards.
    }
  }

  static List<AgentWslMatch> _matchesForBackend(AgentWslSnapshot? wsl, String backendId) {
    if (wsl == null || !wsl.enabled) return const [];
    final matches = <AgentWslMatch>[];
    for (final distro in wsl.distros) {
      for (final cli in distro.clis) {
        if (cli.backendId != backendId) continue;
        matches.add(
          AgentWslMatch(
            distro: distro.name,
            executablePath: cli.executablePath,
            version: cli.version,
            source: cli.source,
            state: distro.state,
          ),
        );
      }
    }
    return matches;
  }

  static AgentBackendsSnapshot _applyWslSnapshot(AgentBackendsSnapshot snapshot, AgentWslSnapshot wsl) {
    final byBackend = <String, List<AgentWslMatch>>{};
    if (wsl.enabled) {
      for (final distro in wsl.distros) {
        for (final cli in distro.clis) {
          if (cli.backendId.isEmpty) continue;
          byBackend.putIfAbsent(cli.backendId, () => []).add(
            AgentWslMatch(
              distro: distro.name,
              executablePath: cli.executablePath,
              version: cli.version,
              source: cli.source,
              state: distro.state,
            ),
          );
        }
      }
    }
    return snapshot.copyWith(
      wsl: wsl,
      backends: [
        for (final backend in snapshot.backends) _withWslMatches(backend, byBackend[backend.id] ?? const []),
      ],
    );
  }

  static AgentBackendInfo _withWslMatches(AgentBackendInfo backend, List<AgentWslMatch> matches) => AgentBackendInfo(
    id: backend.id,
    label: backend.label,
    acp: backend.acp,
    installed: backend.installed,
    auth: backend.auth,
    version: backend.version,
    hint: backend.hint,
    stale: backend.stale,
    loginInSession: backend.loginInSession,
    installVersion: backend.installVersion,
    resumable: backend.resumable,
    apiKey: backend.apiKey,
    activeChannel: backend.activeChannel,
    oauth: backend.oauth,
    status: backend.status,
    executablePath: backend.executablePath,
    source: backend.source,
    offPath: backend.offPath,
    diagnostic: backend.diagnostic,
    overridePath: backend.overridePath,
    cliFound: backend.cliFound,
    wslMatches: matches,
  );

  void _rememberSnapshot(AgentBackendsSnapshot snapshot, {required bool persist}) {
    if (!ref.mounted) return;
    ref.read(knownAgentsProvider.notifier).keep(snapshot.backends);
    if (!persist) return;
    final clean = _stripCheckingFromCache(snapshot);
    ref.read(_agentBackendsMemoryCacheProvider)[_memoryKey(_host)] = clean;
    final key = swrPrefsKey(_host);
    unawaited(_persistSwr(key, clean));
  }

  Future<void> _persistSwr(String key, AgentBackendsSnapshot snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(snapshot.toSummaryJson()));
    } catch (_) {}
  }

  static AgentBackendsSnapshot _replaceBackend(AgentBackendsSnapshot snapshot, AgentBackendInfo item) {
    final next = <AgentBackendInfo>[];
    var replaced = false;
    for (final existing in snapshot.backends) {
      if (existing.id == item.id) {
        next.add(item);
        replaced = true;
      } else {
        next.add(existing);
      }
    }
    if (!replaced) next.add(item);
    return snapshot.copyWith(backends: next);
  }

  static AgentBackendsSnapshot _markProbeFailed(AgentBackendsSnapshot snapshot, String id, String? detail) {
    final existing = snapshot.backends.where((b) => b.id == id).firstOrNull;
    if (existing == null || !existing.isChecking) return snapshot;
    final broken = AgentBackendInfo(
      id: existing.id,
      label: existing.label,
      acp: existing.acp,
      installed: existing.installed,
      auth: existing.auth,
      version: existing.version,
      hint: existing.hint,
      stale: existing.stale,
      loginInSession: existing.loginInSession,
      installVersion: existing.installVersion,
      resumable: existing.resumable,
      apiKey: existing.apiKey,
      activeChannel: existing.activeChannel,
      oauth: existing.oauth,
      status: 'broken',
      executablePath: existing.executablePath,
      source: existing.source,
      offPath: existing.offPath,
      diagnostic: (detail != null && detail.isNotEmpty) ? detail : existing.diagnostic,
      overridePath: existing.overridePath,
      cliFound: existing.cliFound,
      wslMatches: existing.wslMatches,
    );
    return _replaceBackend(snapshot, broken);
  }

  static AgentBackendsSnapshot _stripCheckingFromCache(AgentBackendsSnapshot snapshot) {
    if (!snapshot.backends.any((b) => b.isChecking)) return snapshot;
    return snapshot.copyWith(
      backends: [
        for (final b in snapshot.backends)
          if (!b.isChecking)
            b
          else
            AgentBackendInfo(
              id: b.id,
              label: b.label,
              acp: b.acp,
              installed: b.installed,
              auth: b.auth,
              version: b.version,
              hint: b.hint,
              stale: b.stale,
              loginInSession: b.loginInSession,
              installVersion: b.installVersion,
              resumable: b.resumable,
              apiKey: b.apiKey,
              activeChannel: b.activeChannel,
              oauth: b.oauth,
              status: b.installed ? 'ready' : (b.cliFound ? 'needs-component' : 'not-installed'),
              executablePath: b.executablePath,
              source: b.source,
              offPath: b.offPath,
              diagnostic: b.diagnostic,
              overridePath: b.overridePath,
              cliFound: b.cliFound,
              wslMatches: b.wslMatches,
            ),
      ],
    );
  }
}

final agentBackendsScanProvider = NotifierProvider<AgentBackendsScanController, AgentBackendsScanState>(
  AgentBackendsScanController.new,
);
