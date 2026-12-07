// Full-screen interactive 360° Whale Island ("鲸屿 · 盒庭视检") showcase.
//
// Mounts a short-lived WebView served over 127.0.0.1 loopback ONLY while this
// route is open, synchronizes deterministic or server-claimed WhaleIslandDNA
// via `window.__WHALE_API__`, captures a static WebP/PNG preview for the About
// page cache, and disposes WebGL + loopback server immediately on exit.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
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
import '../common/pressable.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../web/web_view_guard.dart';
import '../workshop/workshop_sign_in.dart' show showGitHubSignInSheet;
import 'whale_island_poster.dart';

bool get _inFlutterTest {
  try {
    return Platform.environment.containsKey('FLUTTER_TEST');
  } on Object {
    return false;
  }
}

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
  WhaleIslandStageController({this.onCommand, this.captureOverride});

  /// Test observer for outgoing JS commands (`applyConfig`, `setMood`, etc.).
  final void Function(String method, Object? arg)? onCommand;

  /// Test hook returning a WebP/PNG data URL when `captureWebP` is invoked.
  final Future<String?> Function(int width, int height)? captureOverride;

  WebViewController? _web;
  bool _ready = false;

  bool get isReady => _ready;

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

  Future<String?> captureWebP({int width = 640, int height = 460}) async {
    onCommand?.call('captureWebP', {'width': width, 'height': height});
    if (captureOverride != null) return captureOverride!(width, height);
    final web = _web;
    if (web == null || !_ready) return null;
    try {
      final result = await web.runJavaScriptReturningResult(
        '(function(){ try { return window.__WHALE_API__?.captureWebP?.($width, $height) ?? ""; } catch (_) { return ""; } })()',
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

/// Collector-grade brushed-metal relief serial plaque shared between the About card and 3D stage.
class WhaleIslandPlaqueBadge extends StatelessWidget {
  const WhaleIslandPlaqueBadge({
    super.key,
    required this.starLit,
    this.serialNo,
    this.handle,
    required this.theme,
    this.compact = false,
  });

  final bool starLit;
  final int? serialNo;
  final String? handle;
  final WhaleIslandTheme theme;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final metal = Color(theme.metalArgb);
    final rimHighlight = starLit ? Color.lerp(metal, const Color(0xFFFFF5CC), 0.56)! : const Color(0xFFCBD5E1);
    final rimShadow = starLit ? Color.lerp(metal, const Color(0xFF5E3F18), 0.52)! : const Color(0xFF334155);
    final borderColors = starLit
        ? [rimHighlight, metal, Color.lerp(metal, const Color(0xFFFFEAB0), 0.25)!, rimShadow]
        : const [Color(0xFFCBD5E1), Color(0xFF64748B), Color(0xFF94A3B8), Color(0xFF334155)];

    final plateTop = starLit
        ? Color.lerp(const Color(0xFF14110C), Color(theme.backdropArgb), 0.32)!
        : const Color(0xFF111723);
    final plateMid = starLit ? Color.lerp(const Color(0xFF231C12), metal, 0.22)! : const Color(0xFF1C2536);
    final plateBottom = starLit ? Color.lerp(const Color(0xFF16130F), metal, 0.14)! : const Color(0xFF141B29);

    final labelText = serialNo != null
        ? formatWhaleIslandSerial(serialNo!)
        : (starLit && handle != null && handle!.isNotEmpty)
        ? '@$handle'
        : 'NO. ?????';

    final textColor = starLit ? const Color(0xFFFFF4CF) : const Color(0xFFD5DFEC);
    final starColor = starLit ? const Color(0xFFFACC15) : const Color(0xFF94A3B8);
    final rivetSize = compact ? 2.8 : 3.4;

    return DecoratedBox(
      key: const ValueKey('whale-island-plaque-badge'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: borderColors,
          stops: const [0.0, 0.36, 0.68, 1.0],
        ),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.42), blurRadius: 12, offset: const Offset(0, 4)),
          if (starLit)
            BoxShadow(
              color: metal.withValues(alpha: 0.26),
              blurRadius: 14,
              spreadRadius: -2,
              offset: const Offset(0, 2),
            ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(1.35),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [plateTop, plateMid, plateBottom],
              stops: const [0.0, 0.48, 1.0],
            ),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: (starLit ? rimHighlight : Colors.white).withValues(alpha: starLit ? 0.22 : 0.12),
              width: 0.55,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: compact ? 4 : 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _BadgeRivet(size: rivetSize, color: rimHighlight),
                SizedBox(width: compact ? 5 : 6.5),
                Icon(
                  starLit ? AppIcons.favoriteActive : AppIcons.favorite,
                  size: compact ? 11.5 : 13,
                  color: starColor,
                  shadows: starLit
                      ? [Shadow(color: const Color(0xFFFACC15).withValues(alpha: 0.55), blurRadius: 6)]
                      : null,
                ),
                const SizedBox(width: 4.5),
                Text(
                  labelText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.mono(size: compact ? 11 : 12, weight: FontWeight.w700, color: textColor, height: 1.2)
                      .copyWith(
                        letterSpacing: 0.85,
                        shadows: const [Shadow(color: Colors.black87, offset: Offset(0, 1), blurRadius: 2)],
                      ),
                ),
                SizedBox(width: compact ? 5 : 6.5),
                _BadgeRivet(size: rivetSize, color: rimHighlight),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BadgeRivet extends StatelessWidget {
  const _BadgeRivet({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(center: const Alignment(-0.35, -0.35), colors: [color, color.withValues(alpha: 0.30)]),
      boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 1.4, offset: Offset(0, 0.5))],
    ),
  );
}

/// Opens the full-screen 360° Whale Island diorama stage.
Future<void> showWhaleIslandStageSheet(
  BuildContext context, {
  bool triggerUnlockCeremony = false,
  int? totalClaimedHint,
}) => Navigator.of(context, rootNavigator: true).push<void>(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) =>
        WhaleIslandStageSheet(triggerUnlockCeremony: triggerUnlockCeremony, totalClaimedHint: totalClaimedHint),
  ),
);

class WhaleIslandStageSheet extends ConsumerStatefulWidget {
  const WhaleIslandStageSheet({
    super.key,
    this.triggerUnlockCeremony = false,
    this.totalClaimedHint,
    this.stageBuilder,
    this.controller,
    this.random,
    this.onBridgeEvent,
    this.posterCaptureOverride,
    this.onSavePosterPng,
    this.onSharePosterPng,
  });

  /// When true, triggers `playStarUnlockFx()` as soon as the 3D scene reports ready.
  final bool triggerUnlockCeremony;

  /// Optional live count of claimed islands used to display the next sequential scarcity hint.
  final int? totalClaimedHint;

  /// Optional stage builder override (mainly for tests).
  final WhaleIslandStageBuilder? stageBuilder;
  final WhaleIslandStageController? controller;
  final math.Random? random;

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

  /// Temporary roaming preview DNA; never persisted and never mutates the claimed island.
  WhaleIslandDna? _roamingDna;
  WhaleIslandMood? _selectedMood;
  WhaleIslandCameraPreset _selectedCamera = WhaleIslandCameraPreset.overview;

  bool _stageReady = false;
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
  int? _celebrationSerialNo;
  DateTime? _lastUnlockHapticAt;
  Timer? _captureTimer;
  WhaleIslandPreviewKey? _lastCapturedKey;
  final ScrollController _controlScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _pendingUnlockFx = widget.triggerUnlockCeremony;
    if (widget.triggerUnlockCeremony) {
      _celebrationSerialNo = ref.read(easterEggProvider).stargazer?.serialNo;
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _captureTimer?.cancel();
    _controlScroll.dispose();
    _awaitingGitHubStarReturn = false;
    _pendingUnlockFx = false;
    unawaited(_controller.disposeScene());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingGitHubStarReturn) {
      _awaitingGitHubStarReturn = false;
      unawaited(_handleReturnFromGitHub());
    }
  }

  WhaleIslandDna _ownDna(EasterEggState egg, WorkshopAccountState account) {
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
    required bool roaming,
  }) {
    final stargazer = egg.stargazer;
    final signedIn = account.phase == WorkshopAccountPhase.signedIn;
    final signedInLogin = signedIn ? account.login : null;
    final resolvedGitHubId = stargazer?.githubId ?? (signedIn ? account.id : null);
    final now = ref.read(easterEggClockProvider)();
    return {
      'serialNo': roaming ? null : stargazer?.serialNo,
      'githubId': roaming ? null : resolvedGitHubId,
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
    final fireUnlock = _pendingUnlockFx;
    _pendingUnlockFx = false;
    unawaited(_pushConfigToStage(triggerUnlockFx: fireUnlock));
  }

  Future<void> _pushConfigToStage({bool triggerUnlockFx = false}) async {
    if (!mounted || !_stageReady) return;
    final egg = ref.read(easterEggProvider);
    final account = ref.read(workshopAccountProvider);
    final ownDna = _ownDna(egg, account);
    final activeDna = _roamingDna ?? ownDna;
    final activeMood = _selectedMood ?? activeDna.defaultMood;
    final payload = _buildConfigPayload(
      egg: egg,
      account: account,
      dna: activeDna,
      mood: activeMood,
      roaming: _roamingDna != null,
    );
    await _controller.applyConfig(payload);
    if (!mounted) return;
    if (triggerUnlockFx) {
      await _controller.playStarUnlockFx();
      if (!mounted) return;
      unawaited(_playUnlockHaptics());
    }
    if (_roamingDna == null) {
      _schedulePreviewCapture(
        delay: triggerUnlockFx ? const Duration(milliseconds: 1400) : const Duration(milliseconds: 650),
      );
    }
  }

  void _schedulePreviewCapture({required Duration delay}) {
    _captureTimer?.cancel();
    if (_roamingDna != null) return;
    final key = _previewKeyFor(ref.read(easterEggProvider), ref.read(workshopAccountProvider));
    if (_lastCapturedKey == key) return;
    _captureTimer = Timer(delay, () {
      if (!mounted || !_stageReady || _roamingDna != null) return;
      unawaited(_captureAndCachePreview(key));
    });
  }

  Future<void> _captureAndCachePreview(WhaleIslandPreviewKey key) async {
    final dataUrl = await _controller.captureWebP(width: 640, height: 460);
    if (!mounted || dataUrl == null || dataUrl.isEmpty) return;
    await _persistPreviewData(key, dataUrl);
  }

  Future<void> _persistPreviewData(WhaleIslandPreviewKey key, String dataUrl) async {
    if (_roamingDna != null) return;
    final saved = await ref.read(whaleIslandPreviewCacheProvider).writeFromDataUrl(key, dataUrl);
    if (!mounted || !saved) return;
    _lastCapturedKey = key;
    ref.invalidate(whaleIslandPreviewBytesProvider(key));
  }

  void _onPreviewMessage(String dataUrl) {
    if (!mounted || _roamingDna != null) return;
    final key = _previewKeyFor(ref.read(easterEggProvider), ref.read(workshopAccountProvider));
    unawaited(_persistPreviewData(key, dataUrl));
  }

  void _onBridgeEvent(String name, int combo) {
    widget.onBridgeEvent?.call(name, combo);
    switch (name) {
      case 'whale_pet':
        if (combo >= 3) {
          unawaited(HapticFeedback.mediumImpact());
          Feel.moment(Haptic.launch);
        } else {
          unawaited(HapticFeedback.lightImpact());
        }
      case 'letter_open':
        unawaited(HapticFeedback.selectionClick());
      case 'vinyl_toggle':
        unawaited(HapticFeedback.selectionClick());
        Feel.tick();
      case 'fireplace_stoke':
        unawaited(HapticFeedback.lightImpact());
        Feel.tap();
      case 'lamp_toggle':
        unawaited(HapticFeedback.selectionClick());
        Feel.tick();
      case 'star_unlocked':
        unawaited(_playUnlockHaptics());
      default:
        break;
    }
  }

  Future<void> _playUnlockHaptics() async {
    // Deduplicate when `playStarUnlockFx()` and the engine's `star_unlocked` bridge
    // echo arrive together during the same unlock ceremony.
    final now = DateTime.now();
    if (_lastUnlockHapticAt != null && now.difference(_lastUnlockHapticAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    _lastUnlockHapticAt = now;
    unawaited(HapticFeedback.mediumImpact());
    Feel.moment(Haptic.launch, Cue.done);
    if (_inFlutterTest) return;
    await Future<void>.delayed(const Duration(milliseconds: 110));
    if (mounted) unawaited(HapticFeedback.lightImpact());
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

  void _roamRandomStyle() {
    Feel.tap();
    final egg = ref.read(easterEggProvider);
    final account = ref.read(workshopAccountProvider);
    final current = _roamingDna ?? _ownDna(egg, account);
    final next = WhaleIslandDna.random(rng: widget.random, differentFrom: current);
    _captureTimer?.cancel();
    setState(() {
      _roamingDna = next;
      _selectedMood = next.defaultMood;
      _selectedCamera = WhaleIslandCameraPreset.overview;
    });
    unawaited(_pushConfigToStage());
  }

  void _returnToMyIsland() {
    if (_roamingDna == null) return;
    Feel.tap();
    setState(() {
      _roamingDna = null;
      _selectedMood = null;
      _selectedCamera = WhaleIslandCameraPreset.overview;
    });
    unawaited(_pushConfigToStage());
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
          _roamingDna = null;
          _selectedMood = null;
          _awaitingGitHubStarReturn = false;
          _celebrationSerialNo = stargazer?.serialNo;
        });
        if (_stageReady) {
          unawaited(_pushConfigToStage(triggerUnlockFx: true));
        } else {
          _pendingUnlockFx = true;
          unawaited(_playUnlockHaptics());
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
    await showGitHubSignInSheet(
      context,
      account: workshopAccountProvider,
      title: l10n.stargazerSignInTitle,
      lead: l10n.stargazerSignInLead,
    );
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
      await showGitHubSignInSheet(
        context,
        account: workshopAccountProvider,
        title: l10n.stargazerSignInTitle,
        lead: l10n.stargazerSignInLead,
      );
      if (!mounted || ref.read(workshopAccountProvider).phase != WorkshopAccountPhase.signedIn) return;
    }
    final synced = await ref.read(stargazerVerifyProvider.notifier).syncWhaleIslandClaim();
    if (!mounted) return;
    if (synced) {
      final stargazer = ref.read(easterEggProvider).stargazer;
      _lastCapturedKey = null;
      setState(() {
        _roamingDna = null;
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
    _controller._ready = false;
    setState(() {
      _stageError = null;
      _stageReady = false;
      _stageRun++;
    });
  }

  Future<void> _openPosterSheet() async {
    if (_capturingPoster) return;
    Feel.tap();
    setState(() => _capturingPoster = true);
    Uint8List? snapshotBytes;
    try {
      final raw = await _controller.captureWebP(width: 960, height: 960);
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
    final roaming = _roamingDna != null;
    final activeDna = _roamingDna ?? _ownDna(egg, account);
    final daysTogether = computeWhaleIslandDaysTogether(egg, ref.read(easterEggClockProvider)());
    final data = WhaleIslandPosterData(
      dna: activeDna,
      starLit: stargazer != null && !roaming,
      serialNo: roaming ? null : stargazer?.serialNo,
      githubId: roaming ? null : (stargazer?.githubId ?? (signedIn ? account.id : null)),
      handle: roaming ? null : (stargazer?.login ?? (signedIn ? account.login : null)),
      daysTogether: daysTogether,
      starredAtMs: roaming ? null : stargazer?.starredAtMs,
      snapshotBytes: snapshotBytes,
    );
    await showWhaleIslandPosterSheet(
      context,
      data: data,
      capturePng: widget.posterCaptureOverride,
      onSavePng: widget.onSavePosterPng,
      onSharePng: widget.onSharePosterPng,
    );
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
    final lit = stargazer != null;
    final roaming = _roamingDna != null;
    final ownDna = _ownDna(egg, account);
    final activeDna = _roamingDna ?? ownDna;
    final activeMood = _selectedMood ?? activeDna.defaultMood;
    final daysTogether = computeWhaleIslandDaysTogether(egg, ref.read(easterEggClockProvider)());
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

    final chromeStyle = _stageChromeStyle(activeDna.theme);
    final fetchedTotalClaimed = lit ? null : ref.watch(whaleIslandTotalClaimedProvider).value;
    final claimedCount = widget.totalClaimedHint ?? stargazer?.totalClaimed ?? fetchedTotalClaimed;

    return Scaffold(
      key: const ValueKey('whale-island-stage-sheet'),
      backgroundColor: const Color(0xFF0B1020),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: stageWidget),
          if (!_stageReady && _stageError == null)
            IgnorePointer(
              child: Center(
                child: GlassSurface(
                  tier: GlassTier.chrome,
                  stadium: true,
                  style: chromeStyle,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFFDE68A)),
                      ),
                      const SizedBox(width: 9),
                      Text(
                        l10n.whaleIslandStageLoading,
                        style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFFE2E8F0)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // Top floating collector plaque bar + Poster & Close glass circle buttons.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: BackdropGroup(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: WhaleIslandPlaqueBadge(
                                    starLit: lit && !roaming,
                                    serialNo: roaming ? null : stargazer?.serialNo,
                                    handle: roaming ? null : stargazer?.login,
                                    theme: activeDna.theme,
                                  ),
                                ),
                                if (roaming) ...[
                                  const SizedBox(width: 6),
                                  _HudTagPill(
                                    key: const ValueKey('whale-island-roaming-pill'),
                                    label: l10n.whaleIslandRoam,
                                    highlighted: true,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text(
                                roaming
                                    ? l10n.whaleIslandRoamingBadge
                                    : (stargazer?.serialNo != null)
                                    ? '${l10n.whaleIslandNumberedTitle(stargazer!.serialNo!)} · ${l10n.whaleIslandDaysTogether(daysTogether)}'
                                    : lit
                                    ? '${l10n.whaleIslandTitle} · @${stargazer.login}'
                                    : l10n.whaleIslandUnlitPlaqueHint,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.86),
                                  fontWeight: FontWeight.w500,
                                  shadows: const [Shadow(color: Colors.black87, blurRadius: 8)],
                                ),
                              ),
                            ),
                            if (!lit || stargazer.serialNo == null) ...[
                              const SizedBox(height: 4),
                              _CompactDnaTagStrip(
                                key: const ValueKey('whale-island-dna-tags'),
                                tags: activeDna.summaryTags(english: english),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: l10n.whaleIslandPosterTitle,
                            child: Semantics(
                              button: true,
                              label: l10n.whaleIslandPosterBtn,
                              child: SizedBox.square(
                                dimension: 38,
                                child: GlassSurface(
                                  key: const ValueKey('whale-island-poster-button'),
                                  tier: GlassTier.chrome,
                                  circle: true,
                                  grouped: true,
                                  style: chromeStyle,
                                  onTap: _capturingPoster ? null : () => unawaited(_openPosterSheet()),
                                  child: Center(
                                    child: _capturingPoster
                                        ? const SizedBox.square(
                                            dimension: 14,
                                            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFFDE68A)),
                                          )
                                        : const Icon(AppIcons.shareImage, size: 17, color: Color(0xFFFDE68A)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: l10n.commonClose,
                            child: Semantics(
                              button: true,
                              label: l10n.commonClose,
                              child: SizedBox.square(
                                dimension: 38,
                                child: GlassSurface(
                                  key: const ValueKey('whale-island-stage-close'),
                                  tier: GlassTier.chrome,
                                  circle: true,
                                  grouped: true,
                                  style: chromeStyle,
                                  onTap: () => unawaited(_closeSheet()),
                                  child: const Center(child: Icon(AppIcons.close, size: 17, color: Color(0xFFF1F5F9))),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Bottom slim 2-row GlassSurface floating island.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: BackdropGroup(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: GlassSurface(
                    tier: GlassTier.chrome,
                    grouped: true,
                    borderRadius: BorderRadius.circular(24),
                    style: chromeStyle,
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_celebrationSerialNo != null && !roaming) ...[
                          _DockNotice(
                            key: const ValueKey('whale-island-unlock-banner'),
                            bg: const Color(0xFF422006).withValues(alpha: 0.72),
                            fg: const Color(0xFFFDE68A),
                            text: l10n.whaleIslandUnlockCelebration(_celebrationSerialNo!),
                          ),
                          const SizedBox(height: 6),
                        ],
                        // Row 1: Single-line smooth horizontal scrollable glass control bar.
                        Row(
                          children: [
                            Expanded(
                              child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (bounds) => const LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [Colors.white, Colors.white, Colors.transparent],
                                  stops: [0.0, 0.90, 1.0],
                                ).createShader(bounds),
                                child: SingleChildScrollView(
                                  controller: _controlScroll,
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.only(right: 14),
                                  physics: const BouncingScrollPhysics(),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _MoodSegmentBar(selected: activeMood, onSelected: _selectMood),
                                      const SizedBox(width: 5),
                                      _CameraSegmentBar(selected: _selectedCamera, onSelected: _selectCamera),
                                      const SizedBox(width: 5),
                                      _DockChipButton(
                                        key: const ValueKey('whale-island-roam-button'),
                                        icon: AppIcons.generating,
                                        label: roaming ? l10n.whaleIslandRoamNext : l10n.whaleIslandRoam,
                                        onTap: _roamRandomStyle,
                                      ),
                                      const SizedBox(width: 5),
                                      _DockChipButton(
                                        key: const ValueKey('whale-island-dock-poster-button'),
                                        icon: AppIcons.shareImage,
                                        label: l10n.whaleIslandPosterBtn,
                                        onTap: () => unawaited(_openPosterSheet()),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (roaming) ...[
                              const SizedBox(width: 6),
                              _DockChipButton(
                                key: const ValueKey('whale-island-back-mine-button'),
                                icon: AppIcons.home,
                                label: l10n.whaleIslandBackToMine,
                                accent: true,
                                onTap: _returnToMyIsland,
                              ),
                            ],
                          ],
                        ),
                        // Row 2: Slim contextual Star CTA / sync / engraved metallic certificate strip.
                        if (!lit) ...[
                          const SizedBox(height: 7),
                          _UnlitClaimSection(
                            verify: verify,
                            signedInLogin: signedInLogin,
                            awaitingReturn: _awaitingGitHubStarReturn,
                            claimedCount: claimedCount,
                            onOneTapStar: () => unawaited(_openGitHubToStar()),
                            onVerifyNow: signedInLogin != null
                                ? () => unawaited(_verifyAndClaim())
                                : () => unawaited(_connectAndVerify()),
                          ),
                        ] else if (stargazer.serialNo == null) ...[
                          const SizedBox(height: 7),
                          _PendingSyncSection(verify: verify, onSync: () => unawaited(_syncClaimNumber())),
                        ] else ...[
                          const SizedBox(height: 7),
                          _CertificateEngravingStrip(
                            key: const ValueKey('stargazer-certificate-plate'),
                            theme: activeDna.theme,
                            text:
                                '@${stargazer.login} · ${l10n.whaleIslandGithubIdTag(stargazer.githubId)} · ${_formatStageDate(stargazer.starredAtMs)} · ${formatWhaleIslandSerial(stargazer.serialNo!)}',
                          ),
                          const SizedBox(height: 5),
                          _CompactDnaTagStrip(
                            key: const ValueKey('whale-island-dna-tags'),
                            tags: activeDna.summaryTags(english: english),
                          ),
                        ],
                      ],
                    ),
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

GlassStyle _stageChromeStyle(WhaleIslandTheme islandTheme) {
  final tint = Color.lerp(const Color(0xFF0E1528), Color(islandTheme.backdropArgb), 0.34)!;
  final metal = Color(islandTheme.metalArgb);
  return GlassStyle(
    fill: tint.withValues(alpha: 0.56),
    fallbackFill: tint.withValues(alpha: 0.90),
    hairline: Color.lerp(Colors.white, metal, 0.22)!.withValues(alpha: 0.16),
    rim: Color.lerp(Colors.white, metal, 0.32)!.withValues(alpha: 0.30),
    blurSigma: 20,
    saturation: 1.28,
    hairlineWidth: 0.75,
    shadows: [
      BoxShadow(color: Colors.black.withValues(alpha: 0.36), blurRadius: 24, offset: const Offset(0, 8)),
      BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 4, offset: const Offset(0, 1)),
    ],
  );
}

String _formatStageDate(int utcMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}

class _CompactDnaTagStrip extends StatelessWidget {
  const _CompactDnaTagStrip({super.key, required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    physics: const BouncingScrollPhysics(),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (idx, tag) in tags.indexed) ...[
          if (idx > 0) const SizedBox(width: 5),
          _HudTagPill(label: tag, compact: true),
        ],
      ],
    ),
  );
}

class _CertificateEngravingStrip extends StatelessWidget {
  const _CertificateEngravingStrip({super.key, required this.theme, required this.text});

  final WhaleIslandTheme theme;
  final String text;

  @override
  Widget build(BuildContext context) {
    final metal = Color(theme.metalArgb);
    final rim = Color.lerp(metal, const Color(0xFFFFF3C4), 0.45)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [metal.withValues(alpha: 0.08), metal.withValues(alpha: 0.16), metal.withValues(alpha: 0.08)],
        ),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: rim.withValues(alpha: 0.26), width: 0.7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(AppIcons.favoriteActive, size: 10.5, color: rim.withValues(alpha: 0.90)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.mono(
                  size: 10.8,
                  weight: FontWeight.w600,
                  color: const Color(0xFFF3E8C8),
                  height: 1.25,
                ).copyWith(letterSpacing: 0.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoodSegmentBar extends StatelessWidget {
  const _MoodSegmentBar({required this.selected, required this.onSelected});

  final WhaleIslandMood selected;
  final ValueChanged<WhaleIslandMood> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = [
      (WhaleIslandMood.night, l10n.whaleIslandMoodNight),
      (WhaleIslandMood.sunset, l10n.whaleIslandMoodSunset),
      (WhaleIslandMood.morning, l10n.whaleIslandMoodMorning),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.65),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (mood, label) in items)
              Material(
                color: selected == mood ? const Color(0xFFFDE68A).withValues(alpha: 0.22) : Colors.transparent,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('whale-island-mood-${mood.wireId}'),
                  onTap: () => onSelected(mood),
                  customBorder: const StadiumBorder(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 4.5),
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 10.8,
                        color: selected == mood ? const Color(0xFFFEF08A) : const Color(0xFFCBD5E1),
                        fontWeight: selected == mood ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CameraSegmentBar extends StatelessWidget {
  const _CameraSegmentBar({required this.selected, required this.onSelected});

  final WhaleIslandCameraPreset selected;
  final ValueChanged<WhaleIslandCameraPreset> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = [
      (WhaleIslandCameraPreset.overview, l10n.whaleIslandCamOverview),
      (WhaleIslandCameraPreset.whale, l10n.whaleIslandCamWhale),
      (WhaleIslandCameraPreset.plaque, l10n.whaleIslandCamPlaque),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.65),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (preset, label) in items)
              Material(
                color: selected == preset ? const Color(0xFF38BDF8).withValues(alpha: 0.24) : Colors.transparent,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('whale-island-cam-${preset.wireId}'),
                  onTap: () => onSelected(preset),
                  customBorder: const StadiumBorder(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 4.5),
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 10.8,
                        color: selected == preset ? const Color(0xFFBAE6FD) : const Color(0xFFCBD5E1),
                        fontWeight: selected == preset ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HudTagPill extends StatelessWidget {
  const _HudTagPill({super.key, required this.label, this.highlighted = false, this.compact = false});

  final String label;
  final bool highlighted;
  final bool compact;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: highlighted ? const Color(0xFF38BDF8).withValues(alpha: 0.20) : Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(
        color: highlighted ? const Color(0xFF7DD3FC).withValues(alpha: 0.45) : Colors.white.withValues(alpha: 0.10),
        width: 0.65,
      ),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 7.5 : 9, vertical: compact ? 2 : 3.5),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          fontSize: compact ? 10.2 : 11,
          color: highlighted ? const Color(0xFFBAE6FD) : const Color(0xFFE2E8F0),
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
  );
}

class _DockChipButton extends StatelessWidget {
  const _DockChipButton({super.key, required this.icon, required this.label, required this.onTap, this.accent = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final bg = accent ? const Color(0xFFFDE68A).withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.09);
    final borderColor = accent ? const Color(0xFFFDE68A).withValues(alpha: 0.42) : Colors.white.withValues(alpha: 0.12);
    final fg = accent ? const Color(0xFFFEF08A) : const Color(0xFFF1F5F9);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: 0.65),
      ),
      child: Material(
        color: bg,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12.5, color: fg),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontSize: 10.8, color: fg, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFFDE68A)),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                l10n.stargazerChecking(verify.checkedLogin ?? signedInLogin ?? 'GitHub'),
                style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFE2E8F0)),
              ),
            ),
          ],
        ),
      );
    }

    final shape = Squircle.border(AppShape.md);
    final scarcityText = (claimedCount != null && claimedCount! >= 0)
        ? l10n.whaleIslandStatsScarcity(claimedCount!, formatWhaleIslandSerialDigits(claimedCount! + 1))
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (verify.phase == StargazerVerifyPhase.notStarred && verify.checkedLogin != null) ...[
          _DockNotice(
            bg: const Color(0xFF451A03).withValues(alpha: 0.78),
            fg: const Color(0xFFFDE68A),
            text: l10n.stargazerNotYetStarred(verify.checkedLogin!),
          ),
          const SizedBox(height: 6),
        ] else if (verify.phase == StargazerVerifyPhase.networkError) ...[
          _DockNotice(
            bg: const Color(0xFF450A0A).withValues(alpha: 0.78),
            fg: const Color(0xFFFECACA),
            text: l10n.stargazerNetworkError,
          ),
          const SizedBox(height: 6),
        ] else if (verify.phase == StargazerVerifyPhase.unconfigured) ...[
          _DockNotice(
            bg: const Color(0xFF451A03).withValues(alpha: 0.78),
            fg: const Color(0xFFFDE68A),
            text: l10n.stargazerUnconfigured,
          ),
          const SizedBox(height: 6),
        ] else if (awaitingReturn) ...[
          _DockNotice(
            bg: const Color(0xFF172554).withValues(alpha: 0.78),
            fg: const Color(0xFFBFDBFE),
            text: signedInLogin != null ? l10n.whaleIslandReturnGuideSignedIn : l10n.whaleIslandReturnGuideSignIn,
          ),
          const SizedBox(height: 6),
        ],
        if (scarcityText != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              key: const ValueKey('whale-island-scarcity-hint'),
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(AppIcons.generating, size: 11.5, color: Color(0xFFFDE68A)),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    scarcityText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.6,
                      color: const Color(0xFFFDE68A),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        // Champagne-gold gilded primary Star CTA button.
        Pressable(
          behavior: HitTestBehavior.translucent,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFDE68A), Color(0xFFF3C35F), Color(0xFFD89A36)],
              ),
              shape: shape,
              shadows: [
                BoxShadow(
                  color: const Color(0xFFF5C869).withValues(alpha: 0.28),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('whale-island-star-cta'),
                customBorder: shape,
                onTap: onOneTapStar,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(AppIcons.favoriteActive, size: 16, color: Color(0xFF1C1408)),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          l10n.whaleIslandOneTapStarCta,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: const Color(0xFF1C1408),
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        // Compact single-line sub-action row: Verify link + zero-scope note.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: TextButton(
                key: const ValueKey('stargazer-verify-primary'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFE2E8F0),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(0, 26),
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
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: const Color(0xFFE2E8F0),
                    fontWeight: FontWeight.w600,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ),
          ],
        ),
        Text(
          l10n.whaleIslandZeroScopeNote,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF94A3B8), fontSize: 10),
        ),
      ],
    );
  }
}

class _PendingSyncSection extends StatelessWidget {
  const _PendingSyncSection({required this.verify, required this.onSync});

  final StargazerVerifyState verify;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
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
          _DockNotice(bg: const Color(0xFF451A03).withValues(alpha: 0.78), fg: const Color(0xFFFDE68A), text: notice),
          const SizedBox(height: 6),
        ],
        OutlinedButton.icon(
          key: const ValueKey('whale-island-sync-claim'),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFFEF08A),
            side: BorderSide(color: const Color(0xFFFDE68A).withValues(alpha: 0.45)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            minimumSize: const Size(0, 38),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: verify.syncingClaim ? null : onSync,
          icon: verify.syncingClaim
              ? const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFFDE68A)),
                )
              : const Icon(AppIcons.refresh, size: 15),
          label: Text(verify.syncingClaim ? l10n.whaleIslandSyncingNumber : l10n.whaleIslandSyncNumber),
        ),
      ],
    );
  }
}

class _DockNotice extends StatelessWidget {
  const _DockNotice({super.key, required this.bg, required this.fg, required this.text});

  final Color bg;
  final Color fg;
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg, height: 1.35),
      ),
    ),
  );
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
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
      final page = server.pageUrl();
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
