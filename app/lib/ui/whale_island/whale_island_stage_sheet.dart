// Full-screen interactive 360° Whale Island ("鲸屿 · 盒庭视检") showcase.
//
// Mounts a short-lived WebView served over 127.0.0.1 loopback ONLY while this
// route is open, synchronizes deterministic or server-claimed WhaleIslandDNA
// via `window.__WHALE_API__`, captures a static WebP/PNG preview for the About
// page cache, and disposes WebGL + loopback server immediately on exit.
//
// The chrome is deliberately thin: a title line, two round glass buttons and a
// single segmented dock, so the diorama itself is what fills the screen.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/easter_egg_state.dart';
import '../../state/stargazer_verify_state.dart';
import '../../state/workshop_account_state.dart';
import '../../whale_island/whale_island_client.dart';
import '../../whale_island/whale_island_dna.dart';
import '../../whale_island/whale_island_preview_cache.dart';
import '../../whale_island/whale_island_server.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../web/web_view_guard.dart';
import '../workshop/workshop_sign_in.dart' show showGitHubSignInSheet;
import 'whale_island_poster.dart';

/// Computes authentic `daysTogether` (>= 1) from earliest known local milestone.
int computeWhaleIslandDaysTogether(EasterEggState egg, DateTime now) {
  int? earliestMs;
  void consider(int? candidate) {
    if (candidate == null || candidate <= 0) return;
    if (earliestMs == null || candidate < earliestMs!) earliestMs = candidate;
  }

  consider(egg.stargazer?.starredAtMs);
  consider(egg.stargazer?.verifiedAtMs);
  consider(egg.unlockedAtMs);
  for (final ts in egg.badges.values) {
    consider(ts);
  }
  if (earliestMs == null) return 1;
  final start = DateTime.fromMillisecondsSinceEpoch(earliestMs!, isUtc: true);
  final days = now.toUtc().difference(start).inDays + 1;
  return days < 1 ? 1 : days;
}

/// Camera focus presets supported by the embedded 3D Whale Island stage.
enum WhaleIslandCameraPreset {
  overview('overview'),
  whale('whale'),
  plaque('plaque');

  const WhaleIslandCameraPreset(this.wireId);
  final String wireId;
}

/// Bridge handle used by [WhaleIslandStageSheet] to drive `window.__WHALE_API__`.
class WhaleIslandStageController {
  WhaleIslandStageController({this.onCommand, this.captureOverride, this.pauseOverride});

  /// Test observer for outgoing JS commands (`applyConfig`, `setMood`, etc.).
  final void Function(String method, Object? arg)? onCommand;

  /// Test hook returning a WebP/PNG data URL when `captureWebP` is invoked.
  final Future<String?> Function(int width, int height)? captureOverride;

  /// Test hook awaiting pause/resume transitions (simulating async WebView guard + JS).
  final Future<void> Function(bool paused)? pauseOverride;

  WebViewController? _web;
  bool _ready = false;
  bool _paused = false;
  Future<void> Function(bool paused, int op)? _pauseHook;
  int _pauseOp = 0;
  Future<void> _pauseQueue = Future<void>.value();

  bool get isReady => _ready;

  Future<void> setPaused(bool paused) {
    if (_paused == paused) return _pauseQueue;
    _paused = paused;
    onCommand?.call('setPaused', paused);
    return _enqueuePause(paused);
  }

  /// Re-applies pause once the WebView or JS bridge becomes ready after an
  /// earlier pause request arrived while `!_ready` or before hook attachment.
  Future<void> _reapplyPaused() {
    if (!_paused) return _pauseQueue;
    return _enqueuePause(true);
  }

  Future<void> _enqueuePause(bool paused) {
    final op = ++_pauseOp;
    final future = _pauseQueue.then((_) async {
      if (op != _pauseOp) return;
      if (pauseOverride case final override?) {
        await override(paused);
        return;
      }
      if (_pauseHook case final hook?) {
        await hook(paused, op);
        return;
      }
      await _run('window.__WHALE_API__?.setPaused?.(${paused ? 'true' : 'false'})');
    });
    _pauseQueue = future.catchError((Object _) {});
    return future;
  }

  Future<void> applyConfig(Map<String, Object?> config) async {
    onCommand?.call('applyConfig', config);
    await _run('window.__WHALE_API__?.applyConfig?.(${jsonEncode(config)})');
  }

  Future<void> setMood(WhaleIslandMood mood) async {
    onCommand?.call('setMood', mood.wireId);
    await _run('window.__WHALE_API__?.setMood?.(${jsonEncode(mood.wireId)})');
  }

  Future<void> setCamera(WhaleIslandCameraPreset preset, {bool smooth = true}) async {
    onCommand?.call('setCamera', preset.wireId);
    await _run('window.__WHALE_API__?.setCamera?.(${jsonEncode(preset.wireId)}, ${smooth ? 'true' : 'false'})');
  }

  Future<void> setHudVisible(bool visible) async {
    onCommand?.call('setHudVisible', visible);
    await _run('window.__WHALE_API__?.setHudVisible?.(${visible ? 'true' : 'false'})');
  }

  Future<void> playStarUnlockFx() async {
    onCommand?.call('playStarUnlockFx', null);
    await _run('window.__WHALE_API__?.playStarUnlockFx?.()');
  }

  /// [from] renders the shot from a camera preset rather than wherever the user has
  /// dragged the scene to, so cached previews always show the room. [cutout]
  /// takes the card's shot instead: the whole diorama on a transparent ground.
  Future<String?> captureWebP({
    int width = 640,
    int height = 460,
    WhaleIslandCameraPreset from = WhaleIslandCameraPreset.overview,
    bool cutout = false,
  }) async {
    final shot = cutout ? 'cutout' : from.wireId;
    onCommand?.call('captureWebP', {'width': width, 'height': height, 'from': shot});
    if (captureOverride != null) return captureOverride!(width, height);
    final web = _web;
    if (web == null || !_ready) return null;
    try {
      final result = await web.runJavaScriptReturningResult(
        '(function(){ try { return window.__WHALE_API__?.captureWebP?.'
        '($width, $height, ${jsonEncode(shot)}) ?? ""; } catch (_) { return ""; } })()',
      );
      if (result is String && result.isNotEmpty) return result;
      return result.toString();
    } on Object {
      return null;
    }
  }

  Future<void> disposeScene() async {
    onCommand?.call('dispose', null);
    final web = _web;
    if (web == null) return;
    try {
      await web.runJavaScript('try { window.__WHALE_API__?.dispose?.(); } catch (_) {}');
    } on Object {
      // Page already tore down.
    }
  }

  Future<void> _run(String script) async {
    final web = _web;
    if (web == null || !_ready) return;
    try {
      await web.runJavaScript('try { $script; } catch (_) {}');
    } on Object {
      // Ignore transient WebView teardown races.
    }
  }
}

/// Incoming callbacks emitted by the 3D HTML page over `WhaleIslandBridge`.
class WhaleIslandStageEvents {
  const WhaleIslandStageEvents({
    required this.onReady,
    required this.onPreviewData,
    required this.onEvent,
    required this.onFailed,
  });

  final VoidCallback onReady;
  final ValueChanged<String> onPreviewData;
  final void Function(String name, int combo) onEvent;
  final ValueChanged<String> onFailed;
}

typedef WhaleIslandStageBuilder = Widget Function(
  BuildContext context,
  WhaleIslandStageController controller,
  WhaleIslandStageEvents events,
);

/// Test override so widget tests can mount a fake 3D stage without native WebView.
final whaleIslandStageBuilderProvider = Provider<WhaleIslandStageBuilder?>((_) => null);

/// A neighbor's island, opened from 伙伴小屋's porch: shown as it is, read-only.
class WhaleIslandGuest {
  const WhaleIslandGuest({required this.dna, required this.serialNo, this.handle});

  final WhaleIslandDna dna;
  final int serialNo;
  final String? handle;
}

/// Opens the full-screen 360° Whale Island diorama stage: one's own, or a
/// [guest]'s without the poster, claim and unlock parts.
Future<void> showWhaleIslandStageSheet(
  BuildContext context, {
  bool triggerUnlockCeremony = false,
  int? totalClaimedHint,
  WhaleIslandGuest? guest,
}) => Navigator.of(context, rootNavigator: true).push<void>(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => WhaleIslandStageSheet(
      triggerUnlockCeremony: triggerUnlockCeremony,
      totalClaimedHint: totalClaimedHint,
      guest: guest,
    ),
  ),
);

class WhaleIslandStageSheet extends ConsumerStatefulWidget {
  const WhaleIslandStageSheet({
    super.key,
    this.triggerUnlockCeremony = false,
    this.totalClaimedHint,
    this.stageBuilder,
    this.controller,
    this.onBridgeEvent,
    this.posterCaptureOverride,
    this.onSavePosterPng,
    this.onSharePosterPng,
    this.guest,
  });

  /// Someone else's island, visited read-only.
  final WhaleIslandGuest? guest;

  /// When true, triggers `playStarUnlockFx()` as soon as the 3D scene reports ready.
  final bool triggerUnlockCeremony;

  /// Optional live count of claimed islands used to display the next sequential scarcity hint.
  final int? totalClaimedHint;

  /// Optional stage builder override (mainly for tests).
  final WhaleIslandStageBuilder? stageBuilder;
  final WhaleIslandStageController? controller;

  /// Optional test observer for normalized bridge events.
  final void Function(String name, int combo)? onBridgeEvent;

  /// Optional test hooks forwarded to [showWhaleIslandPosterSheet].
  final WhaleIslandPosterCapture? posterCaptureOverride;
  final WhaleIslandPosterSaver? onSavePosterPng;
  final WhaleIslandPosterSharer? onSharePosterPng;

  @override
  ConsumerState<WhaleIslandStageSheet> createState() => _WhaleIslandStageSheetState();
}

class _WhaleIslandStageSheetState extends ConsumerState<WhaleIslandStageSheet> with WidgetsBindingObserver {
  late final WhaleIslandStageController _controller = widget.controller ?? WhaleIslandStageController();

  WhaleIslandMood? _selectedMood;
  WhaleIslandCameraPreset _selectedCamera = WhaleIslandCameraPreset.overview;

  bool _stageReady = false;
  bool _loadingFadedOut = false;
  String? _stageError;
  int _stageRun = 0;

  /// Lifecycle: set when user taps the one-tap Star CTA; cleared on the first
  /// `AppLifecycleState.resumed` auto-check, upon successful verification, or on dispose.
  bool _awaitingGitHubStarReturn = false;

  /// Lifecycle: set when unlock ceremony should fire after stage is ready;
  /// cleared immediately once `playStarUnlockFx()` is invoked.
  bool _pendingUnlockFx = false;

  bool _autoVerifyInFlight = false;
  bool _capturingPoster = false;
  int _sheetCovers = 0;
  bool _appPaused = false;
  bool _tickerEnabled = true;
  bool _depsInitialized = false;
  int? _celebrationSerialNo;
  DateTime? _lastUnlockHapticAt;
  Timer? _captureTimer;
  WhaleIslandPreviewKey? _lastCapturedKey;
  WhaleIslandPreviewKey? _pendingPreviewCaptureKey;

  bool get _stageCovered => _sheetCovers > 0;
  bool get _shouldPauseStage => _stageCovered || _appPaused || !_tickerEnabled;

  @override
  void initState() {
    super.initState();
    final phase = WidgetsBinding.instance.lifecycleState;
    _appPaused = phase != null && phase != AppLifecycleState.resumed;
    _pendingUnlockFx = widget.triggerUnlockCeremony;
    if (widget.triggerUnlockCeremony) {
      _celebrationSerialNo = ref.read(easterEggProvider).stargazer?.serialNo;
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    final initial = !_depsInitialized;
    _depsInitialized = true;
    if (initial || _tickerEnabled != enabled) {
      _tickerEnabled = enabled;
      unawaited(_syncStagePause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _captureTimer?.cancel();
    _awaitingGitHubStarReturn = false;
    _pendingUnlockFx = false;
    _pendingPreviewCaptureKey = null;
    unawaited(_controller.disposeScene());
    super.dispose();
  }

  void _pushCover() {
    _sheetCovers++;
    unawaited(_syncStagePause());
  }

  void _popCover() {
    if (_sheetCovers > 0) _sheetCovers--;
    unawaited(_syncStagePause());
  }

  Future<void> _syncStagePause() async {
    final pause = _shouldPauseStage;
    await _controller.setPaused(pause);
    if (!mounted || _shouldPauseStage || !_stageReady) return;
    final key = _pendingPreviewCaptureKey;
    if (key == null) return;
    _pendingPreviewCaptureKey = null;
    await _captureAndCachePreview(key);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextPaused = state != AppLifecycleState.resumed;
    if (_appPaused != nextPaused) {
      _appPaused = nextPaused;
      unawaited(_syncStagePause());
    }
    if (state == AppLifecycleState.resumed && _awaitingGitHubStarReturn) {
      _awaitingGitHubStarReturn = false;
      unawaited(_handleReturnFromGitHub());
    }
  }

  WhaleIslandDna _ownDna(EasterEggState egg, WorkshopAccountState account) {
    if (widget.guest case final guest?) return guest.dna;
    final stargazer = egg.stargazer;
    if (stargazer != null) return stargazer.effectiveDna;
    final signedIn = account.phase == WorkshopAccountPhase.signedIn;
    return WhaleIslandDna.previewFor(githubId: signedIn ? account.id : null, login: signedIn ? account.login : null);
  }

  WhaleIslandPreviewKey _previewKeyFor(EasterEggState egg, WorkshopAccountState account) {
    final stargazer = egg.stargazer;
    final dna = _ownDna(egg, account);
    return WhaleIslandPreviewKey(
      dnaHash: stargazer?.effectiveDnaHash ?? dna.dnaHash,
      serialNo: stargazer?.serialNo,
      starLit: stargazer != null,
    );
  }

  Map<String, Object?> _buildConfigPayload({
    required EasterEggState egg,
    required WorkshopAccountState account,
    required WhaleIslandDna dna,
    required WhaleIslandMood mood,
  }) {
    final stargazer = egg.stargazer;
    final signedIn = account.phase == WorkshopAccountPhase.signedIn;
    final signedInLogin = signedIn ? account.login : null;
    if (widget.guest case final guest?) {
      return {
        'serialNo': guest.serialNo,
        'githubId': null,
        'handle': guest.handle ?? '',
        'daysTogether': 1,
        'starLit': true,
        'dna': dna.toJson(),
        'mood': mood.wireId,
        'quality': 'auto',
      };
    }
    final now = ref.read(easterEggClockProvider)();
    return {
      'serialNo': stargazer?.serialNo,
      'githubId': stargazer?.githubId ?? (signedIn ? account.id : null),
      'handle': stargazer?.login ?? signedInLogin ?? '',
      'daysTogether': computeWhaleIslandDaysTogether(egg, now),
      'starLit': stargazer != null,
      'dna': dna.toJson(),
      'mood': mood.wireId,
      'quality': 'auto',
    };
  }

  void _onStageReady() {
    if (!mounted) return;
    _controller._ready = true;
    setState(() {
      _stageReady = true;
      _stageError = null;
    });
    unawaited(_controller.setHudVisible(false));
    if (_shouldPauseStage) {
      unawaited(_controller._paused ? _controller._reapplyPaused() : _controller.setPaused(true));
    }
    final fireUnlock = _pendingUnlockFx;
    _pendingUnlockFx = false;
    unawaited(_pushConfigToStage(triggerUnlockFx: fireUnlock));
  }

  Future<void> _pushConfigToStage({bool triggerUnlockFx = false}) async {
    if (!mounted || !_stageReady) return;
    final egg = ref.read(easterEggProvider);
    final account = ref.read(workshopAccountProvider);
    final dna = _ownDna(egg, account);
    final payload = _buildConfigPayload(egg: egg, account: account, dna: dna, mood: _selectedMood ?? dna.defaultMood);
    await _controller.applyConfig(payload);
    if (!mounted) return;
    if (triggerUnlockFx) {
      await _controller.playStarUnlockFx();
      if (!mounted) return;
      _playUnlockHaptics();
    }
    _schedulePreviewCapture(
      delay: triggerUnlockFx ? const Duration(milliseconds: 1400) : const Duration(milliseconds: 650),
    );
  }

  void _schedulePreviewCapture({required Duration delay}) {
    _captureTimer?.cancel();
    // The cached preview is one's own island's; a visit leaves it alone.
    if (widget.guest != null) return;
    final key = _previewKeyFor(ref.read(easterEggProvider), ref.read(workshopAccountProvider));
    if (_lastCapturedKey == key) return;
    _captureTimer = Timer(delay, () {
      if (!mounted || !_stageReady) return;
      if (_shouldPauseStage) {
        _pendingPreviewCaptureKey = key;
        return;
      }
      unawaited(_captureAndCachePreview(key));
    });
  }

  Future<void> _captureAndCachePreview(WhaleIslandPreviewKey key) async {
    final dataUrl = await _controller.captureWebP(width: 640, height: 460);
    if (!mounted || dataUrl == null || dataUrl.isEmpty) return;
    await _persistPreviewData(key, dataUrl);
  }

  Future<void> _persistPreviewData(WhaleIslandPreviewKey key, String dataUrl) async {
    final saved = await ref.read(whaleIslandPreviewCacheProvider).writeFromDataUrl(key, dataUrl);
    if (!mounted || !saved) return;
    _lastCapturedKey = key;
    ref.invalidate(whaleIslandPreviewBytesProvider(key));
  }

  void _onPreviewMessage(String dataUrl) {
    if (!mounted || widget.guest != null) return;
    final key = _previewKeyFor(ref.read(easterEggProvider), ref.read(workshopAccountProvider));
    unawaited(_persistPreviewData(key, dataUrl));
  }

  void _onBridgeEvent(String name, int combo) {
    widget.onBridgeEvent?.call(name, combo);
    if (name == 'star_unlocked') {
      // The unlock sound has its own switch.
      _playUnlockHaptics();
      return;
    }
    if (!Feel.prefs.value.haptics) return;
    switch (name) {
      case 'whale_pet':
        if (combo >= 3) {
          Feel.moment(Haptic.launch);
        } else {
          Feel.tap();
        }
      case 'letter_open':
        Feel.tick();
      case 'vinyl_toggle':
        Feel.tick();
      case 'fireplace_stoke':
        Feel.tap();
      case 'lamp_toggle':
        Feel.tick();
      default:
        break;
    }
  }

  void _playUnlockHaptics() {
    // Deduplicate when `playStarUnlockFx()` and the engine's `star_unlocked` bridge
    // echo arrive together during the same unlock ceremony.
    final now = DateTime.now();
    if (_lastUnlockHapticAt != null && now.difference(_lastUnlockHapticAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    _lastUnlockHapticAt = now;
    Feel.moment(Haptic.launch, Cue.done);
  }

  void _selectMood(WhaleIslandMood mood) {
    Feel.tick();
    setState(() => _selectedMood = mood);
    if (_stageReady) {
      unawaited(_controller.setMood(mood));
    }
  }

  void _selectCamera(WhaleIslandCameraPreset preset) {
    Feel.tick();
    setState(() => _selectedCamera = preset);
    if (_stageReady) {
      unawaited(_controller.setCamera(preset, smooth: true));
    }
  }

  Future<void> _openGitHubToStar() async {
    Feel.tap();
    setState(() => _awaitingGitHubStarReturn = true);
    await openStarProject(ProviderScope.containerOf(context, listen: false), ScaffoldMessenger.maybeOf(context));
  }

  Future<void> _handleReturnFromGitHub() async {
    if (!mounted || _autoVerifyInFlight) return;
    if (ref.read(easterEggProvider).isStargazer) return;
    final account = ref.read(workshopAccountProvider);
    if (account.phase == WorkshopAccountPhase.signedIn) {
      await _verifyAndClaim();
    } else {
      await _connectAndVerify();
    }
  }

  Future<void> _verifyAndClaim() async {
    if (_autoVerifyInFlight) return;
    _autoVerifyInFlight = true;
    try {
      Feel.tap();
      final ok = await ref.read(stargazerVerifyProvider.notifier).verifySignedInAccount();
      if (!mounted) return;
      if (ok) {
        final stargazer = ref.read(easterEggProvider).stargazer;
        _lastCapturedKey = null;
        setState(() {
          _selectedMood = null;
          _awaitingGitHubStarReturn = false;
          _celebrationSerialNo = stargazer?.serialNo;
        });
        if (_stageReady) {
          unawaited(_pushConfigToStage(triggerUnlockFx: true));
        } else {
          _pendingUnlockFx = true;
          _playUnlockHaptics();
        }
      } else {
        Feel.moment(Haptic.question);
      }
    } finally {
      _autoVerifyInFlight = false;
    }
  }

  Future<void> _connectAndVerify() async {
    final l10n = context.l10n;
    Feel.tap();
    _pushCover();
    try {
      await showGitHubSignInSheet(
        context,
        account: workshopAccountProvider,
        title: l10n.stargazerSignInTitle,
        lead: l10n.stargazerSignInLead,
      );
    } finally {
      _popCover();
    }
    if (!mounted) return;
    if (ref.read(workshopAccountProvider).phase == WorkshopAccountPhase.signedIn) {
      await _verifyAndClaim();
    }
  }

  Future<void> _syncClaimNumber() async {
    Feel.tap();
    final account = ref.read(workshopAccountProvider);
    if (account.phase != WorkshopAccountPhase.signedIn) {
      final l10n = context.l10n;
      _pushCover();
      try {
        await showGitHubSignInSheet(
          context,
          account: workshopAccountProvider,
          title: l10n.stargazerSignInTitle,
          lead: l10n.stargazerSignInLead,
        );
      } finally {
        _popCover();
      }
      if (!mounted || ref.read(workshopAccountProvider).phase != WorkshopAccountPhase.signedIn) return;
    }
    final synced = await ref.read(stargazerVerifyProvider.notifier).syncWhaleIslandClaim();
    if (!mounted) return;
    if (synced) {
      final stargazer = ref.read(easterEggProvider).stargazer;
      _lastCapturedKey = null;
      setState(() {
        _selectedMood = null;
        _celebrationSerialNo = stargazer?.serialNo;
      });
      if (_stageReady) {
        unawaited(_pushConfigToStage(triggerUnlockFx: true));
      } else {
        _pendingUnlockFx = true;
      }
    } else {
      Feel.moment(Haptic.question);
    }
  }

  void _retryStage() {
    Feel.tap();
    _controller
      .._ready = false
      .._paused = false;
    _pendingPreviewCaptureKey = null;
    setState(() {
      _stageError = null;
      _stageReady = false;
      _loadingFadedOut = false;
      _stageRun++;
    });
  }

  Future<void> _openPosterSheet() async {
    if (_capturingPoster) return;
    Feel.tap();
    setState(() => _capturingPoster = true);
    Uint8List? snapshotBytes;
    try {
      // 3x the card's 316-point-wide artwork slot, at the cut-out's aspect.
      final raw = await _controller.captureWebP(width: 1080, height: 885, cutout: true);
      if (raw != null && raw.isNotEmpty) {
        snapshotBytes = WhaleIslandPreviewCache.decodeDataUrlOrBase64(raw);
      }
    } on Object {
      snapshotBytes = null;
    } finally {
      if (mounted) setState(() => _capturingPoster = false);
    }
    if (!mounted) return;
    final egg = ref.read(easterEggProvider);
    final stargazer = egg.stargazer;
    final account = ref.read(workshopAccountProvider);
    final signedIn = account.phase == WorkshopAccountPhase.signedIn;
    final dna = _ownDna(egg, account);
    final data = WhaleIslandPosterData(
      dna: dna,
      starLit: stargazer != null,
      serialNo: stargazer?.serialNo,
      githubId: stargazer?.githubId ?? (signedIn ? account.id : null),
      handle: stargazer?.login ?? (signedIn ? account.login : null),
      daysTogether: computeWhaleIslandDaysTogether(egg, ref.read(easterEggClockProvider)()),
      starredAtMs: stargazer?.starredAtMs,
      mood: _selectedMood ?? dna.defaultMood,
      snapshotBytes: snapshotBytes,
    );
    _pushCover();
    try {
      await showWhaleIslandPosterSheet(
        context,
        data: data,
        capturePng: widget.posterCaptureOverride,
        onSavePng: widget.onSavePosterPng,
        onSharePng: widget.onSharePosterPng,
      );
    } finally {
      _popCover();
    }
  }

  Future<void> _closeSheet() async {
    Feel.tap();
    await _controller.disposeScene();
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final english = Localizations.localeOf(context).languageCode != 'zh';
    final egg = ref.watch(easterEggProvider);
    final stargazer = egg.stargazer;
    final account = ref.watch(workshopAccountProvider);
    final verify = ref.watch(stargazerVerifyProvider);
    final signedInLogin = account.phase == WorkshopAccountPhase.signedIn ? account.login : null;
    final guest = widget.guest;
    final lit = guest != null || stargazer != null;
    final dna = _ownDna(egg, account);
    final activeMood = _selectedMood ?? dna.defaultMood;
    final stageBuilder = widget.stageBuilder ?? ref.watch(whaleIslandStageBuilderProvider);

    final events = WhaleIslandStageEvents(
      onReady: _onStageReady,
      onPreviewData: _onPreviewMessage,
      onEvent: _onBridgeEvent,
      onFailed: (reason) {
        if (!mounted) return;
        _controller._ready = false;
        setState(() {
          _stageReady = false;
          _loadingFadedOut = false;
          _stageError = reason;
        });
      },
    );

    final stageWidget = _stageError != null
        ? _StageFallbackView(
            message: l10n.whaleIslandStageUnavailable,
            retryLabel: l10n.commonRetry,
            onRetry: _retryStage,
          )
        : stageBuilder != null
        ? stageBuilder(context, _controller, events)
        : _WhaleIslandWebViewStage(
            key: ValueKey('whale-island-stage-$_stageRun'),
            controller: _controller,
            events: events,
          );

    final chromeStyle = _stageChromeStyle(dna.theme);
    final fetchedTotalClaimed = lit ? null : ref.watch(whaleIslandTotalClaimedProvider).value;
    final claimedCount = widget.totalClaimedHint ?? stargazer?.totalClaimed ?? fetchedTotalClaimed;

    final serialNo = guest?.serialNo ?? stargazer?.serialNo;
    final numbered = serialNo != null;
    final title = english ? whaleIslandRoomNameEn(dna.theme) : dna.theme.labelZh;
    final caption = switch ((guest, stargazer)) {
      (final guest?, _) => [
        l10n.whaleIslandNumberedTitle(guest.serialNo),
        if (guest.handle case final handle?) '@$handle',
      ].join(' · '),
      (_, final stargazer?) => [
        if (serialNo != null) l10n.whaleIslandNumberedTitle(serialNo) else l10n.whaleIslandCardUnnumbered,
        '@${stargazer.login}',
        l10n.whaleIslandDaysTogether(computeWhaleIslandDaysTogether(egg, ref.read(easterEggClockProvider)())),
      ].join(' · '),
      // Unclaimed: the traits it was rolled with; the claim card below says the rest.
      _ => dna.summaryTags(english: english).skip(1).join(' · '),
    };

    return Scaffold(
      key: const ValueKey('whale-island-stage-sheet'),
      backgroundColor: const Color(0xFF0B1020),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Room-coloured ground so the very first frame — and the edges the 3D canvas
          // leaves bare — read as dusk rather than as a black hole.
          Positioned.fill(
            child: DecoratedBox(decoration: BoxDecoration(gradient: _stageBackdrop(dna.theme))),
          ),
          Positioned.fill(child: stageWidget),
          // Scrims: the chrome has to stay legible over a bright morning room without
          // sitting on panels of its own.
          const Positioned(top: 0, left: 0, right: 0, height: 190, child: _StageScrim(top: true)),
          const Positioned(bottom: 0, left: 0, right: 0, height: 260, child: _StageScrim(top: false)),
          if (_stageError == null && !_loadingFadedOut)
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _stageReady ? 0 : 1,
                duration: AppMotion.of(context, AppMotion.slow),
                curve: AppMotion.std,
                // Taken out of the tree once faded: its progress line animates forever,
                // and an invisible ticker should not keep the stage awake. With motion
                // reduced the fade lasts zero and this fires inside the build phase, so
                // the removal waits for the end of the frame either way.
                onEnd: () {
                  if (!_stageReady) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _stageReady) setState(() => _loadingFadedOut = true);
                  });
                },
                child: _StageLoadingView(
                  theme: dna.theme,
                  title: title,
                  english: english,
                  label: l10n.whaleIslandStageLoading,
                ),
              ),
            ),
          // Title line, and the only two round chrome buttons.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: BackdropGroup(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 14, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              key: const ValueKey('whale-island-stage-title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  (english
                                          ? whaleIslandItalic(size: 25, color: Colors.white, height: 1.15)
                                          : whaleIslandSerif(
                                              size: 21,
                                              color: Colors.white,
                                              weight: FontWeight.w600,
                                              spacing: 2.4,
                                              height: 1.25,
                                            ))
                                      .copyWith(shadows: _stageTextShadows),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              caption,
                              key: numbered
                                  ? const ValueKey('stargazer-certificate-plate')
                                  : const ValueKey('whale-island-dna-tags'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.tabular(
                                (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                                  color: Colors.white.withValues(alpha: 0.74),
                                  letterSpacing: 0.3,
                                  shadows: _stageTextShadows,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (guest == null) ...[
                        _StageRoundButton(
                          buttonKey: const ValueKey('whale-island-poster-button'),
                          style: chromeStyle,
                          tooltip: l10n.whaleIslandPosterTitle,
                          semanticLabel: l10n.whaleIslandPosterBtn,
                          icon: AppIcons.shareImage,
                          busy: _capturingPoster,
                          onTap: _capturingPoster ? null : () => unawaited(_openPosterSheet()),
                        ),
                        const SizedBox(width: 8),
                      ],
                      _StageRoundButton(
                        buttonKey: const ValueKey('whale-island-stage-close'),
                        style: chromeStyle,
                        tooltip: l10n.commonClose,
                        semanticLabel: l10n.commonClose,
                        icon: AppIcons.close,
                        onTap: () => unawaited(_closeSheet()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Bottom: one segmented dock, plus a claim card only while unclaimed.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: BackdropGroup(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_celebrationSerialNo != null) ...[
                        _StageCard(
                          key: const ValueKey('whale-island-unlock-banner'),
                          style: chromeStyle,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(AppIcons.favoriteActive, size: 14, color: Color(0xFFF2C94C)),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  l10n.whaleIslandUnlockCelebration(_celebrationSerialNo!),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(color: Colors.white, height: 1.35),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (!lit) ...[
                        _StageCard(
                          style: chromeStyle,
                          child: _UnlitClaimSection(
                            verify: verify,
                            signedInLogin: signedInLogin,
                            awaitingReturn: _awaitingGitHubStarReturn,
                            claimedCount: claimedCount,
                            onOneTapStar: () => unawaited(_openGitHubToStar()),
                            onVerifyNow: signedInLogin != null
                                ? () => unawaited(_verifyAndClaim())
                                : () => unawaited(_connectAndVerify()),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ] else if (guest == null && stargazer?.serialNo == null) ...[
                        _StageCard(
                          style: chromeStyle,
                          child: _PendingSyncSection(verify: verify, onSync: () => unawaited(_syncClaimNumber())),
                        ),
                        const SizedBox(height: 10),
                      ],
                      GlassSurface(
                        tier: GlassTier.chrome,
                        grouped: true,
                        borderRadius: BorderRadius.circular(23),
                        style: chromeStyle,
                        padding: const EdgeInsets.all(5),
                        child: Row(
                          children: [
                            Expanded(
                              child: _StageSegmentBar<WhaleIslandCameraPreset>(
                                selected: _selectedCamera,
                                onSelected: _selectCamera,
                                keyOf: (preset) => ValueKey('whale-island-cam-${preset.wireId}'),
                                items: [
                                  (WhaleIslandCameraPreset.overview, l10n.whaleIslandCamOverview),
                                  (WhaleIslandCameraPreset.whale, l10n.whaleIslandCamWhale),
                                  (WhaleIslandCameraPreset.plaque, l10n.whaleIslandCamPlaque),
                                ],
                              ),
                            ),
                            Container(
                              width: 0.75,
                              height: 16,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                            SizedBox(
                              width: 120,
                              child: _StageSegmentBar<WhaleIslandMood>(
                                selected: activeMood,
                                onSelected: _selectMood,
                                keyOf: (mood) => ValueKey('whale-island-mood-${mood.wireId}'),
                                glyph: (mood, color) =>
                                    CustomPaint(size: const Size.square(18), painter: _MoodGlyphPainter(mood, color)),
                                items: [
                                  (WhaleIslandMood.night, l10n.whaleIslandMoodNight),
                                  (WhaleIslandMood.sunset, l10n.whaleIslandMoodSunset),
                                  (WhaleIslandMood.morning, l10n.whaleIslandMoodMorning),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _stageTextShadows = [Shadow(color: Color(0x99000000), blurRadius: 10)];

/// Dusk ground behind the 3D canvas, tinted by the room the stargazer owns.
LinearGradient _stageBackdrop(WhaleIslandTheme islandTheme) {
  final base = Color.lerp(const Color(0xFF0B1020), Color(islandTheme.backdropArgb), 0.46)!;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color.lerp(base, Colors.white, 0.07)!, base, const Color(0xFF070A12)],
    stops: const [0, 0.46, 1],
  );
}

/// Top/bottom reading scrim. Keeps the title and the dock legible over a bright
/// morning room without putting a panel behind either of them.
class _StageScrim extends StatelessWidget {
  const _StageScrim({required this.top});

  final bool top;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: top ? Alignment.topCenter : Alignment.bottomCenter,
          end: top ? Alignment.bottomCenter : Alignment.topCenter,
          colors: const [Color(0x8C05070E), Color(0x4D05070E), Color(0x0005070E)],
          stops: const [0, 0.52, 1],
        ),
      ),
    ),
  );
}

/// What the stargazer looks at while the room is being built: the room's name,
/// a line, and a thin progress rule.
class _StageLoadingView extends StatelessWidget {
  const _StageLoadingView({required this.theme, required this.title, required this.english, required this.label});

  final WhaleIslandTheme theme;
  final String title;
  final bool english;
  final String label;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final white = Colors.white.withValues(alpha: 0.9);
    return DecoratedBox(
      key: const ValueKey('whale-island-stage-loading'),
      decoration: BoxDecoration(gradient: _stageBackdrop(theme)),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: english
                  ? whaleIslandItalic(size: 30, color: white)
                  : whaleIslandSerif(size: 26, color: white, weight: FontWeight.w600, spacing: 4),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              style: textTheme.labelMedium?.copyWith(color: Colors.white.withValues(alpha: 0.56), letterSpacing: 0.4),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: 72,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 1.5,
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  valueColor: AlwaysStoppedAnimation(Colors.white.withValues(alpha: 0.56)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

GlassStyle _stageChromeStyle(WhaleIslandTheme islandTheme) {
  final tint = Color.lerp(const Color(0xFF0E1528), Color(islandTheme.backdropArgb), 0.34)!;
  return GlassStyle(
    fill: tint.withValues(alpha: 0.56),
    fallbackFill: tint.withValues(alpha: 0.90),
    hairline: Colors.white.withValues(alpha: 0.14),
    rim: Colors.white.withValues(alpha: 0.24),
    blurSigma: 20,
    saturation: 1.22,
    hairlineWidth: 0.75,
    shadows: [BoxShadow(color: Colors.black.withValues(alpha: 0.32), blurRadius: 24, offset: const Offset(0, 8))],
  );
}

/// Round 38dp chrome button used for Poster and Close.
class _StageRoundButton extends StatelessWidget {
  const _StageRoundButton({
    required this.buttonKey,
    required this.style,
    required this.tooltip,
    required this.semanticLabel,
    required this.icon,
    required this.onTap,
    this.busy = false,
  });

  final Key buttonKey;
  final GlassStyle style;
  final String tooltip;
  final String semanticLabel;
  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      button: true,
      label: semanticLabel,
      child: SizedBox.square(
        dimension: 38,
        child: GlassSurface(
          key: buttonKey,
          tier: GlassTier.chrome,
          circle: true,
          grouped: true,
          style: style,
          onTap: onTap,
          child: Center(
            child: busy
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE2E8F0)),
                  )
                : Icon(icon, size: 17, color: const Color(0xFFF1F5F9)),
          ),
        ),
      ),
    ),
  );
}

/// Glass card holding the contextual claim / sync / celebration content.
class _StageCard extends StatelessWidget {
  const _StageCard({super.key, required this.style, required this.child});

  final GlassStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) => GlassSurface(
    tier: GlassTier.chrome,
    grouped: true,
    borderRadius: AppShape.radiusLg,
    style: style,
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    child: child,
  );
}

/// Equal-width segmented control with a sliding selection pill. With [glyph],
/// each segment draws that instead of its label, which becomes its tooltip.
class _StageSegmentBar<T> extends StatelessWidget {
  const _StageSegmentBar({
    required this.items,
    required this.selected,
    required this.onSelected,
    required this.keyOf,
    this.glyph,
  });

  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onSelected;
  final Key Function(T) keyOf;
  final Widget Function(T value, Color color)? glyph;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = items.length;
    var index = items.indexWhere((item) => item.$1 == selected);
    if (index < 0) index = 0;

    return SizedBox(
      height: 36,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              alignment: Alignment(count > 1 ? index / (count - 1) * 2 - 1 : 0, 0),
              child: FractionallySizedBox(
                widthFactor: 1 / count,
                heightFactor: 1,
                child: const DecoratedBox(
                  decoration: ShapeDecoration(
                    color: Color(0x30FFFFFF),
                    shape: StadiumBorder(side: BorderSide(color: Color(0x1FFFFFFF), width: 0.75)),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final (value, label) in items)
                Expanded(
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      key: keyOf(value),
                      customBorder: const StadiumBorder(),
                      onTap: () => onSelected(value),
                      child: Center(
                        child: switch (glyph) {
                          final glyph? => Tooltip(
                            message: label,
                            child: Semantics(
                              button: true,
                              selected: value == selected,
                              label: label,
                              child: glyph(
                                value,
                                value == selected ? Colors.white : Colors.white.withValues(alpha: 0.58),
                              ),
                            ),
                          ),
                          null => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: value == selected ? Colors.white : Colors.white.withValues(alpha: 0.62),
                                fontWeight: value == selected ? FontWeight.w600 : FontWeight.w500,
                              ),
                            ),
                          ),
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The three lights as small line drawings: a crescent, the sun going down,
/// the sun up.
class _MoodGlyphPainter extends CustomPainter {
  const _MoodGlyphPainter(this.mood, this.color);

  final WhaleIslandMood mood;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final fill = Paint()..color = color;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round
      ..color = color;
    switch (mood) {
      case WhaleIslandMood.night:
        canvas.drawPath(
          Path.combine(
            PathOperation.difference,
            Path()..addOval(Rect.fromCircle(center: c, radius: 6.2)),
            Path()..addOval(Rect.fromCircle(center: c.translate(3.4, -2.6), radius: 5.2)),
          ),
          fill,
        );
      case WhaleIslandMood.sunset:
        final y = c.dy + 2.4;
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(0, 0, size.width, y - 1.4));
        canvas.drawCircle(Offset(c.dx, y), 5.6, fill);
        canvas.restore();
        canvas.drawLine(Offset(c.dx - 7.5, y), Offset(c.dx + 7.5, y), line);
        canvas.drawLine(Offset(c.dx - 3.2, y + 3), Offset(c.dx + 3.2, y + 3), line);
      case WhaleIslandMood.morning:
        canvas.drawCircle(c, 3.6, fill);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          final d = Offset(math.cos(a), math.sin(a));
          canvas.drawLine(c + d * 5.8, c + d * 7.6, line);
        }
    }
  }

  @override
  bool shouldRepaint(_MoodGlyphPainter old) => old.mood != mood || old.color != color;
}

/// Star CTA, verification status and scarcity hint shown while unclaimed.
class _UnlitClaimSection extends StatelessWidget {
  const _UnlitClaimSection({
    required this.verify,
    required this.signedInLogin,
    required this.awaitingReturn,
    required this.claimedCount,
    required this.onOneTapStar,
    required this.onVerifyNow,
  });

  final StargazerVerifyState verify;
  final String? signedInLogin;
  final bool awaitingReturn;
  final int? claimedCount;
  final VoidCallback onOneTapStar;
  final VoidCallback onVerifyNow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    if (verify.phase == StargazerVerifyPhase.checking) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE2E8F0)),
          ),
          const SizedBox(width: 9),
          Flexible(
            child: Text(
              l10n.stargazerChecking(verify.checkedLogin ?? signedInLogin ?? 'GitHub'),
              style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFE2E8F0)),
            ),
          ),
        ],
      );
    }

    final notice = switch (verify.phase) {
      StargazerVerifyPhase.notStarred when verify.checkedLogin != null => l10n.stargazerNotYetStarred(
        verify.checkedLogin!,
      ),
      StargazerVerifyPhase.networkError => l10n.stargazerNetworkError,
      StargazerVerifyPhase.unconfigured => l10n.stargazerUnconfigured,
      _ =>
        awaitingReturn
            ? (signedInLogin != null ? l10n.whaleIslandReturnGuideSignedIn : l10n.whaleIslandReturnGuideSignIn)
            : null,
    };
    final scarcityText = (claimedCount != null && claimedCount! >= 0)
        ? l10n.whaleIslandStatsScarcity(claimedCount!, formatWhaleIslandSerialDigits(claimedCount! + 1))
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notice != null) ...[
          Text(
            notice,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFE2E8F0), height: 1.35),
          ),
          const SizedBox(height: 10),
        ],
        if (scarcityText != null) ...[
          Text(
            scarcityText,
            key: const ValueKey('whale-island-scarcity-hint'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(
              (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                color: Colors.white.withValues(alpha: 0.64),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          key: const ValueKey('whale-island-star-cta'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFF7F4EE),
            foregroundColor: const Color(0xFF1A1D26),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusMd),
            textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          onPressed: onOneTapStar,
          icon: const Icon(AppIcons.favoriteActive, size: 16, color: Color(0xFFD99A2B)),
          label: Text(l10n.whaleIslandOneTapStarCta, textAlign: TextAlign.center, maxLines: 2),
        ),
        const SizedBox(height: 2),
        TextButton(
          key: const ValueKey('stargazer-verify-primary'),
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFFE2E8F0),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            minimumSize: const Size(0, 30),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: onVerifyNow,
          child: Text(
            verify.phase == StargazerVerifyPhase.notStarred && signedInLogin != null
                ? l10n.stargazerVerifyAgain
                : signedInLogin != null
                ? l10n.whaleIslandVerifyNowSignedIn(signedInLogin!)
                : l10n.whaleIslandVerifyNowConnect,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFFE2E8F0)),
          ),
        ),
        Text(
          l10n.whaleIslandZeroScopeNote,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: Colors.white.withValues(alpha: 0.48)),
        ),
      ],
    );
  }
}

/// Serial-number sync shown once the Star is verified but the number is missing.
class _PendingSyncSection extends StatelessWidget {
  const _PendingSyncSection({required this.verify, required this.onSync});

  final StargazerVerifyState verify;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final notice = verify.claimError == WhaleIslandClaimError.unauthorized
        ? l10n.whaleIslandClaimUnauthorized
        : verify.claimError != null
        ? l10n.whaleIslandClaimSyncError
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notice != null) ...[
          Text(
            notice,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFE2E8F0), height: 1.35),
          ),
          const SizedBox(height: 10),
        ],
        OutlinedButton.icon(
          key: const ValueKey('whale-island-sync-claim'),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFF1F5F9),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            minimumSize: const Size(0, 42),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: verify.syncingClaim ? null : onSync,
          icon: verify.syncingClaim
              ? const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE2E8F0)),
                )
              : const Icon(AppIcons.refresh, size: 15),
          label: Text(verify.syncingClaim ? l10n.whaleIslandSyncingNumber : l10n.whaleIslandSyncNumber),
        ),
      ],
    );
  }
}

class _StageFallbackView extends StatelessWidget {
  const _StageFallbackView({required this.message, required this.retryLabel, required this.onRetry});

  final String message;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(AppIcons.offline, size: 32, color: Color(0xFF94A3B8)),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFFCBD5E1)),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            key: const ValueKey('whale-island-stage-retry'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFF1F5F9),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
            ),
            onPressed: onRetry,
            icon: const Icon(AppIcons.retry, size: 16),
            label: Text(retryLabel),
          ),
        ],
      ),
    ),
  );
}

/// Real WebView host backed by [WhaleIslandServer] over `127.0.0.1` loopback.
///
/// Uses `webview_flutter` + shared [WebViewGuard] so Android, HarmonyOS, and iOS
/// run the exact same scene and JS protocol without platform-specific hacks.
class _WhaleIslandWebViewStage extends StatefulWidget {
  const _WhaleIslandWebViewStage({super.key, required this.controller, required this.events});

  final WhaleIslandStageController controller;
  final WhaleIslandStageEvents events;

  @override
  State<_WhaleIslandWebViewStage> createState() => _WhaleIslandWebViewStageState();
}

class _WhaleIslandWebViewStageState extends State<_WhaleIslandWebViewStage> {
  static const _readyTimeout = Duration(seconds: 25);

  WhaleIslandServer? _server;
  WebViewController? _web;
  late final WebViewGuard _guard = WebViewGuard(onGone: (_) => _fail('renderer_gone'));
  Timer? _timeout;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.controller._pauseHook = _applyPause;
    if (widget.controller._paused) unawaited(widget.controller._reapplyPaused());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void didUpdateWidget(_WhaleIslandWebViewStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      if (identical(oldWidget.controller._pauseHook, _applyPause)) oldWidget.controller._pauseHook = null;
      widget.controller._pauseHook = _applyPause;
      if (widget.controller._paused) unawaited(widget.controller._reapplyPaused());
    }
  }

  Future<void> _applyPause(bool paused, int op) async {
    if (paused) {
      await widget.controller._run('window.__WHALE_API__?.setPaused?.(true)');
      if (mounted && op == widget.controller._pauseOp) await _guard.pause();
    } else {
      await _guard.resume();
      if (mounted && op == widget.controller._pauseOp) {
        await widget.controller._run('window.__WHALE_API__?.setPaused?.(false)');
      }
    }
  }

  Future<void> _start() async {
    final generation = _generation;
    bool stale() => !mounted || generation != _generation;
    try {
      final server = await WhaleIslandServer.start(rootBundle);
      if (stale()) {
        await server.close();
        return;
      }
      _server = server;
      // `embed=1` keeps the page's own standalone HUD off from the very first frame:
      // the app draws its own chrome, and the page's badge would otherwise flash
      // across the phone status bar while the scene loads.
      final page = server.pageUrl(query: const {'embed': '1'});
      final web = WebViewController(onPermissionRequest: (req) => unawaited(req.deny()));
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setBackgroundColor(const Color(0xFF0B1020));
      await web.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) =>
              server.ownsUrl(req.url) ? NavigationDecision.navigate : NavigationDecision.prevent,
          onWebResourceError: (error) {
            if (!stale() && (error.isForMainFrame ?? false)) _fail('load_${error.errorCode}');
          },
        ),
      );
      await web.addJavaScriptChannel(
        'WhaleIslandBridge',
        onMessageReceived: (m) {
          if (!stale()) _handleBridgeMessage(m.message);
        },
      );
      if (stale()) {
        WebViewGuard.release(web);
        return;
      }
      await _guard.attach(web, dark: true, textZoom: 100);
      if (stale()) {
        WebViewGuard.release(web);
        return;
      }
      setState(() {
        _web = web;
        widget.controller._web = web;
      });
      _timeout = Timer(_readyTimeout, () => _fail('timeout'));
      await web.loadRequest(page);
    } on Object catch (error) {
      if (!stale()) _fail('$error');
    }
  }

  void _handleBridgeMessage(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map) return;
    switch (decoded['type']) {
      case 'ready':
        _timeout?.cancel();
        widget.events.onReady();
      case 'preview':
        final data = decoded['dataUrl'] ?? decoded['webp'] ?? decoded['base64'] ?? decoded['image'] ?? decoded['data'];
        if (data is String && data.isNotEmpty) widget.events.onPreviewData(data);
      case 'event':
        final name = decoded['name'] ?? decoded['event'];
        if (name is String && name.isNotEmpty) {
          final comboRaw = decoded['combo'];
          final combo = comboRaw is num ? comboRaw.toInt() : 1;
          widget.events.onEvent(name, combo);
        }
      case 'error':
        _fail('${decoded['message'] ?? 'stage_error'}');
    }
  }

  void _fail(String reason) {
    _timeout?.cancel();
    if (mounted) widget.events.onFailed(reason);
  }

  @override
  void dispose() {
    if (identical(widget.controller._pauseHook, _applyPause)) widget.controller._pauseHook = null;
    _generation++;
    _timeout?.cancel();
    final web = _web;
    _web = null;
    widget.controller
      .._web = null
      .._ready = false;
    if (web != null) {
      unawaited(web.runJavaScript('try { window.__WHALE_API__?.dispose?.(); } catch (_) {}').catchError((Object _) {}));
      WebViewGuard.release(web);
    }
    _guard.dispose();
    unawaited(_server?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    if (web == null) return const SizedBox.expand();
    return WebViewWidget(
      controller: web,
      gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
    );
  }
}
