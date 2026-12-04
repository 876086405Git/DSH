import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'companion_agent.dart';
import 'companion_screen_pace.dart';

/// The resident owner holds one instance beside its existing CompanionAgent.
/// Native state is the settings/pause authority. This object owns no Agent,
/// engine, user transcript, long-term memory, or phone-action tool bindings.
class CompanionScreenObserver {
  CompanionScreenObserver({required this.agent, this.isPresenting}) {
    _userCallback = _userSaid;
    agent.onScreenUserText = _userCallback;
    _costCallback = _recordCost;
    agent.onScreenCost = _costCallback;
    _visionCallback = _visionResult;
    agent.onScreenVisionResult = _visionCallback;
    _routeCallback = _routeChanged;
    agent.onScreenRouteChanged = _routeCallback;
    _cancelCallback = _retireSample;
    agent.onScreenCancelled = _cancelCallback;
    state.addListener(_schedule);
  }
  final CompanionAgent agent;
  // The resident owner supplies fresh bubble and voice occupancy.
  final Future<bool> Function()? isPresenting;
  static const _channel = MethodChannel('dsh/phone');
  static const _events = EventChannel('dsh/companion_screen/state');
  final state = ValueNotifier<Map<String, Object?>>(const {'enabled': false});
  final _pace = CompanionScreenPace();
  Record? _quipHistoryScope;
  late final void Function(String) _userCallback;
  late final void Function(String, int, double?) _costCallback;
  late final void Function(bool) _visionCallback;
  late final void Function() _routeCallback;
  late final void Function() _cancelCallback;
  StreamSubscription<dynamic>? _subscription;
  Timer? _timer;
  Timer? _captureRetry;
  int _captureRetrySeconds = 0;
  String? _retryPackage;

  /// Publishes the state again when a 先别吵 runs out, for what shows "quiet until".
  Timer? _muteEnd;
  bool _active = false;
  bool _disposed = false;
  bool _sampling = false;
  bool _validating = false;
  bool _reducedPower = false;
  bool _inactive = false;
  int _generation = 0;
  String? _inFlightSample;
  String? _lastReadPackage;
  int _visionFailures = 0;
  int _enabledCommand = 0;
  int _muteCommand = 0;
  bool _pendingPause = false;
  int? _pendingMuteUntil;
  bool? _nativeEnabled;
  num? _nativeMuteUntil;

  void start() {
    if (_disposed || _active) return;
    _inactive = false;
    _active = true;
    _subscription ??= _events.receiveBroadcastStream().listen(
      _acceptState,
      onError: (Object error) {
        _cancel();
      },
    );
    unawaited(
      _channel
          .invokeMethod<Object?>('companionScreenState', const {'op': 'resident', 'active': true})
          .then(_acceptState)
          .catchError((Object error) {
            _cancel();
          }),
    );
    _schedule();
  }

  /// The resident owner forwards actual system low-battery/power-save state.
  /// This only changes the sampling cadence; it does not cancel a receipt or
  /// change the user's chosen frequency and never delays Agent.say.
  void setReducedPower(bool value) {
    if (_disposed || _reducedPower == value) return;
    _reducedPower = value;
    _timer?.cancel();
    _timer = null;
    _schedule();
  }

  /// Ticks only while watching is switched on: with it off (the default) the
  /// resident owner would otherwise wake every 2 s for nothing. A mute has no
  /// native event when it ends, so ticks go on through it. Native inactivity
  /// also has no universal wake event; a slow text probe discovers recovery.
  void _schedule() {
    if (_active && state.value['enabled'] == true && state.value['resident_active'] == true) {
      final seconds = _inactive ? 30 : _reducedPower ? 4 : 2;
      _timer ??= Timer.periodic(Duration(seconds: seconds), (_) => unawaited(_tick()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void stop() {
    _active = false;
    _inactive = false;
    _timer?.cancel();
    _timer = null;
    _cancel();
    unawaited(
      _channel
          .invokeMethod<Object?>('companionScreenState', const {'op': 'resident', 'active': false})
          .then(_acceptState)
          .catchError((Object error) {}),
    );
  }

  void dispose() {
    if (_disposed) return;
    stop();
    _disposed = true;
    _muteEnd?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
    if (agent.onScreenUserText == _userCallback) agent.onScreenUserText = null;
    if (agent.onScreenCost == _costCallback) agent.onScreenCost = null;
    if (agent.onScreenVisionResult == _visionCallback) agent.onScreenVisionResult = null;
    if (agent.onScreenRouteChanged == _routeCallback) agent.onScreenRouteChanged = null;
    if (agent.onScreenCancelled == _cancelCallback) agent.onScreenCancelled = null;
    state.dispose();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    try {
      _acceptState(await _channel.invokeMethod<Object?>('companionScreenState'));
      await _refreshVision();
    } on Object {
      if (!_disposed) _cancel();
    }
  }

  /// Used by the owner's settings UI; the native side persists the same state
  /// read by the notification action and both capture backends.
  Future<void> configure({
    bool? enabled,
    String? frequency,
    List<String>? excludedPackages,
    int? seriousPerHour,
    bool? visionEnabled,
    Map<String, Object?>? visionSelection,
    String? visionHost,
  }) async {
    if (_disposed) return;
    if (enabled == false || visionEnabled != null || visionSelection != null || visionHost != null) _cancel();
    final enabledCommand = enabled == null ? null : ++_enabledCommand;
    // Turning watching back on after a pause also ends native quiet.
    final muteCommand = enabled == true ? ++_muteCommand : null;
    _acceptState(
      await _channel.invokeMethod<Object?>('companionScreenState', {
        'op': 'configure',
        'enabled': ?enabled,
        'frequency': ?frequency,
        'excluded_packages': ?excludedPackages,
        'serious_per_hour': ?seriousPerHour,
        'vision_enabled': ?visionEnabled,
        'vision_selection': ?visionSelection,
        'vision_host': ?visionHost,
      }),
      enabledCommand: enabledCommand, muteCommand: muteCommand, resume: enabled == true,
    );
    await _refreshVision();
  }

  Future<void> requestProjection() async {
    if (!_disposed) {
      _acceptState(await _channel.invokeMethod<Object?>('companionScreenState', const {'op': 'request_projection'}));
    }
  }

  /// Ends a 先别吵 early; on the recording route the system asks again.
  Future<void> unmute() async {
    if (!_disposed) {
      final command = ++_muteCommand;
      _acceptState(await _channel.invokeMethod<Object?>('companionScreenState', const {'op': 'unmute'}),
          muteCommand: command, resume: true);
    }
  }

  Future<void> requestUsageAccess() async {
    if (!_disposed) {
      _acceptState(await _channel.invokeMethod<Object?>('companionScreenState', const {'op': 'request_usage_access'}));
    }
  }

  void _acceptState(Object? raw, {int? enabledCommand, int? muteCommand, bool resume = false}) {
    if (_disposed || raw is! Map) return;
    final next = Map<String, Object?>.from(raw);
    final generation = next['generation'];
    final previous = state.value['generation'];
    final now = DateTime.now().millisecondsSinceEpoch;
    final muted = next['muted_until_ms'] as num? ?? 0;
    // Only an explicit enable answers a pause with "on"; an unmute reply never does.
    final confirmsEnabled = next['error'] == null &&
        (next['enabled'] == false || (resume && enabledCommand != null && next['enabled'] == true));
    final confirmsMute = next['error'] == null && (resume ? muted <= now : muted > now);
    if (generation is num && previous is num && generation < previous) {
      // Native may coalesce the quiet and a later float resume into one event.
      // The older RPC still proves the owner's command ran before that event.
      final pauseDone = _pendingPause && enabledCommand == _enabledCommand && confirmsEnabled;
      final muteDone = _pendingMuteUntil != null && muteCommand == _muteCommand && confirmsMute;
      if (!pauseDone && !muteDone) return;
      if (pauseDone) _pendingPause = false;
      if (muteDone) _pendingMuteUntil = null;
      _acceptState({
        ...state.value,
        if (_nativeEnabled != null) 'enabled': _nativeEnabled,
        if (_nativeMuteUntil != null) 'muted_until_ms': _nativeMuteUntil,
      });
      return;
    }
    // Keep the last native settings before projecting any local command. An
    // out-of-date reply from our own observer has no claim on that field.
    if (enabledCommand == null || enabledCommand == _enabledCommand) _nativeEnabled = next['enabled'] as bool?;
    if (muteCommand == null || muteCommand == _muteCommand) _nativeMuteUntil = muted;
    final newer = generation is num && previous is num && generation > previous;
    if (enabledCommand != null && enabledCommand != _enabledCommand) {
      next['enabled'] = state.value['enabled'];
    } else if (_pendingPause) {
      if (confirmsEnabled && (enabledCommand != null || newer)) {
        _pendingPause = false;
      } else {
        next['enabled'] = false;
      }
    }
    if (muteCommand != null && muteCommand != _muteCommand) {
      next['muted_until_ms'] = state.value['muted_until_ms'];
    } else if (_pendingMuteUntil case final until?) {
      if (now >= until || (muteCommand != null && confirmsMute) ||
          (newer && next['error'] == null && muted >= until)) {
        _pendingMuteUntil = null;
      } else if (muted < until) {
        next['muted_until_ms'] = until;
      }
    }
    // Switching watching or the resident back on gets a fresh first probe.
    // Other settings/cost events are not evidence that a locked phone woke.
    if ((next['enabled'] == true && state.value['enabled'] != true) ||
        (next['resident_active'] == true && state.value['resident_active'] != true)) {
      _inactive = false;
    }
    if (next['generation'] != state.value['generation'] ||
        next['enabled'] != true ||
        (next['muted_until_ms'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch) {
      _cancel();
    }
    final visionChanged = next['vision_enabled'] != state.value['vision_enabled'] ||
        next['vision_host'] != state.value['vision_host'] ||
        !mapEquals(
          ModelSelection.fromJson(next['vision_selection'])?.toJson(),
          ModelSelection.fromJson(state.value['vision_selection'])?.toJson(),
        );
    if (visionChanged) _visionFailures = 0;
    next['vision_status'] = next['vision_enabled'] != true
        ? 'off'
        : _visionFailures > 1
        ? 'failed'
        : !visionChanged && next['generation'] == state.value['generation']
        ? state.value['vision_status'] ?? 'unchecked'
        : 'unchecked';
    _pace.frequency = next['frequency'] as String? ?? 'normal';
    state.value = Map<String, Object?>.unmodifiable(next);
    _scheduleMuteEnd();
  }

  void _scheduleMuteEnd() {
    _muteEnd?.cancel();
    final quietMs = (state.value['muted_until_ms'] as num? ?? 0) - DateTime.now().millisecondsSinceEpoch;
    if (quietMs > 0) {
      _muteEnd = Timer(Duration(milliseconds: quietMs.ceil()), () {
        if (_disposed) return;
        state.value = Map<String, Object?>.unmodifiable({...state.value});
        // Early after the wall clock went back: wait for the deadline again.
        _scheduleMuteEnd();
      });
    }
  }

  void _routeChanged() {
    if (_disposed) return;
    _visionFailures = 0;
    _cancel();
    _visionStatus('unchecked');
    unawaited(_refreshVision());
  }

  void _visionStatus(String status) {
    if (_disposed) return;
    state.value = Map<String, Object?>.unmodifiable({...state.value, 'vision_status': status});
  }

  void _visionResult(bool succeeded) {
    if (_disposed) return;
    _visionFailures = succeeded ? 0 : _visionFailures + 1;
    // Two consecutive unusable picture replies make the failure visible.
    // This is display state only: it never disables later image attempts.
    _visionStatus(_visionFailures > 1 ? 'failed' : 'available');
  }

  Future<CompanionScreenVisionRoute?> _refreshVision() async {
    if (_disposed || _inactive || _captureRetry != null) return null;
    final settings = state.value;
    final generation = _generation;
    if (settings['vision_enabled'] != true) {
      _visionStatus('off');
      return null;
    }
    if (settings['image_capture_supported'] != true || !agent.mayCaptureScreenImage(settings)) {
      _visionStatus('unavailable');
      return null;
    }
    if (_visionFailures < 2) _visionStatus('checking');
    final route = await agent.prepareScreenVision(settings);
    if (_disposed || generation != _generation || settings['generation'] != state.value['generation']) return null;
    _visionStatus(route?.available == true ? (_visionFailures > 1 ? 'failed' : 'available') : 'unavailable');
    return route;
  }

  // Agent stop/restart also retires a decoded quip waiting on a native reply.
  // This callback only drops the sample; it never cancels the Agent again.
  void _retireSample() {
    _generation++;
    _inFlightSample = null;
    _captureRetry?.cancel();
    _captureRetry = null;
    _captureRetrySeconds = 0;
    _retryPackage = null;
  }

  void _cancel() {
    agent.cancelScreenObservation();
  }

  void _recordCost(String id, int at, double? estimated) {
    if (_disposed) return;
    unawaited(
      _channel
          .invokeMethod<Object?>('companionScreenState', {
            'op': 'cost',
            'request_id': id,
            'at_ms': at,
            'estimated_cny': estimated,
          })
          .then(_acceptState)
          .catchError((Object error) {}),
    );
  }

  void _userSaid(String words) {
    _cancel();
    _pace.userSpoke(agent.lastUserReplyElapsedMs);
    // Match a whole request: quoted or discussed wording is not an order.
    final command = words.trim()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'[。！!？?]+$'), '')
        .replaceFirst(RegExp(r'^(?:(?:请|麻烦)你?|你)?(?:[，,]?能不能)?[，,]?'), '')
        .replaceFirst(RegExp(r'[，,]?(?:好吗|好不好|可以吗|行吗)$'), '');
    final op = RegExp(r'^(?:先)?(?:别看了|(?:别|不要)(?:再)?看(?:我(?:的)?)?屏幕(?:了)?)$').hasMatch(command)
        ? 'pause'
        : RegExp(r'^(?:先)?(?:别吵(?:我)?(?:了)?|安静(?:一)?会(?:儿)?)$').hasMatch(command)
        ? 'mute'
        : null;
    if (op != null) {
      final enabledCommand = op == 'pause' ? ++_enabledCommand : null;
      final muteCommand = op == 'mute' ? ++_muteCommand : null;
      if (enabledCommand != null) _pendingPause = true;
      if (muteCommand != null) _pendingMuteUntil = DateTime.now().millisecondsSinceEpoch + 3600000;
      // Stop locally before waiting for the native persistence/notification.
      state.value = Map<String, Object?>.unmodifiable({
        ...state.value,
        if (op == 'pause') 'enabled': false,
        if (op == 'mute') 'muted_until_ms': _pendingMuteUntil,
      });
      // The local quiet also ends on time when the native call never answers.
      _scheduleMuteEnd();
      unawaited(
        _channel
            .invokeMethod<Object?>('companionScreenState', {'op': op})
            .then((raw) => _acceptState(raw, enabledCommand: enabledCommand, muteCommand: muteCommand))
            .catchError((Object error) {}),
      );
    }
  }

  bool get _enabled =>
      _active &&
      !_disposed &&
      state.value['enabled'] == true &&
      state.value['resident_active'] == true &&
      (state.value['muted_until_ms'] as num? ?? 0) <= DateTime.now().millisecondsSinceEpoch;

  Future<bool> _valid(String sample, int generation, {bool requireIdle = false}) async {
    if (!_enabled || generation != _generation) return false;
    final value = await _channel.invokeMapMethod<String, Object?>('companionScreenSample', {
      'validate': sample,
      if (requireIdle) 'require_idle': true,
    });
    return _enabled && generation == _generation && value?['status'] == 'valid';
  }

  Future<void> _checkInFlight() async {
    final sample = _inFlightSample;
    if (sample == null || _validating) return;
    _validating = true;
    final generation = _generation;
    try {
      if (!await _valid(sample, generation) && generation == _generation) _cancel();
    } on Object {
      if (generation == _generation) _cancel();
    } finally {
      _validating = false;
    }
  }

  Future<bool> _permit(String tier, String sample) async {
    final raw = await _channel.invokeMapMethod<String, Object?>('companionScreenState', {
      'op': 'permit',
      'tier': tier,
      'sample_id': sample,
    });
    _acceptState(raw);
    return raw?['allowed'] == true;
  }

  Future<void> _noteFailure(String reason, int generation) async {
    if (!_enabled || generation != _generation) return;
    final raw = await _channel.invokeMethod<Object?>('companionScreenState', {
      'op': 'note',
      'generation': state.value['generation'],
      'reason': reason,
    });
    if (_enabled && generation == _generation) _acceptState(raw);
  }

  void _setInactive(bool value) {
    if (_inactive == value) return;
    _inactive = value;
    _timer?.cancel();
    _timer = null;
    _schedule();
  }

  Future<String?> _foregroundPackage(int generation) async {
    final hint = await _channel.invokeMapMethod<String, Object?>('companionScreenSample', const {'probe': true});
    if (!_enabled || generation != _generation || agent.running) return null;
    if (hint?['status'] is String) _setInactive(hint!['status'] == 'inactive');
    final app = hint?['package_name'];
    return hint?['status'] == 'active' && app is String && app.isNotEmpty ? app : null;
  }

  void _retryCaptureAfter(String status) {
    _captureRetry?.cancel();
    _captureRetry = null;
    // ocr_unavailable never reaches finish(), so the sampler keeps its old baseline.
    if (!const {'unchanged', 'protected', 'phone_busy', 'ocr_unavailable'}.contains(status)) {
      _captureRetrySeconds = 0;
      return;
    }
    // Full capture and capability discovery can wait while the lit screen
    // stays unavailable. Keep the existing slow-probe ceiling, without
    // treating a failed capture as a completed glance or a spoken line.
    _captureRetrySeconds = (_captureRetrySeconds * 2).clamp(4, 30).toInt();
    _captureRetry = Timer(Duration(seconds: _captureRetrySeconds), () => _captureRetry = null);
  }

  Future<void> _tick() async {
    _pace.userSpoke(agent.lastUserReplyElapsedMs);
    if (!_enabled) return;
    if (_sampling) {
      await _checkInFlight();
      return;
    }
    if (agent.running) return;
    _sampling = true;
    final generation = _generation;
    String? sampledToken;
    String? sampledPackage;
    String? outcome;
    try {
      if (await isPresenting?.call() ?? false) return;
      if (!_enabled || generation != _generation || agent.running) return;
      if (_captureRetry != null || !_pace.cheapDue(agent.screenElapsedMs)) {
        // A package switch can end a blocked capture's backoff or a completed glance's wait.
        final retry = _captureRetry;
        final app = await _foregroundPackage(generation);
        if (app == null || app == (retry != null ? _retryPackage : _lastReadPackage)) return;
        if (retry != null) {
          retry.cancel();
          _captureRetry = null;
          _captureRetrySeconds = 0;
        }
      }
      // Capability discovery sends no model request or screen data. Capture
      // pixels only after that explicit route is supported; other routes keep
      // the original text path before any model handoff occurs.
      final vision = await _refreshVision();
      if (await isPresenting?.call() ?? false) return;
      if (!_enabled || generation != _generation || agent.running || (vision != null && !vision.isCurrent())) return;
      final sample = await _channel.invokeMapMethod<String, Object?>(
        'companionScreenSample',
        vision?.available == true ? {'image': true, 'generation': state.value['generation']} : null,
      );
      if (!_enabled || generation != _generation) return;
      final status = sample?['status'];
      // A known-inactive probe asks for text only. Native checks its live gate
      // before and after capture; a non-inactive reply restores normal ticks.
      // A missing reply is not evidence of recovery.
      if (status is String) {
        _setInactive(status == 'inactive');
        _retryCaptureAfter(status);
        if (_captureRetry != null) {
          final blockedApp = await _foregroundPackage(generation);
          if (!_enabled || generation != _generation) return;
          _retryPackage = blockedApp;
        }
      }
      if (status != 'observed') {
        if (status == 'projection_required' || status == 'usage_access_required') {
          await _noteFailure('permission_required', generation);
        }
        return;
      }
      final token = sample!['sample_id'];
      final app = sample['package_name'];
      if (token is! String ||
          sample['text'] is! String ||
          app is! String ||
          app.isEmpty ||
          sample['observed_at_ms'] is! int ||
          !const {'tree', 'ocr'}.contains(sample['capture_method']) ||
          (!_pace.cheapDue(agent.screenElapsedMs) && app == _lastReadPackage)) {
        return;
      }
      sampledToken = token;
      sampledPackage = app;
      _inFlightSample = token;
      final image = vision?.available == true ? CompanionScreenImage.fromNative(sample['image']) : null;
      final context = <String, Object?>{
        'type': 'screen_observation',
        'frequency': _pace.frequency,
        'observed_at_ms': sample['observed_at_ms'],
        'package_name': app,
        'app_label': sample['app_label'],
        'window_title': sample['window_title'],
        'capture_method': sample['capture_method'],
        'text': sample['text'],
        'element_texts': sample['element_texts'],
      };
      if (!await _permit('cheap', token) || !_enabled || generation != _generation) return;
      if (!await _valid(token, generation)) return;
      String? failure;
      final classification = await agent.classifyScreen(
        context: context,
        vision: image == null ? null : vision,
        image: image,
        isCurrentObservation: () => _valid(token, generation),
        onFailure: (reason) {
          failure = reason;
        },
      );
      if (classification == null) {
        if (failure case final reason?) await _noteFailure(reason, generation);
        return;
      }
      final reading = CompanionScreenReading.parse(classification.reading);
      if (reading == null) {
        await _noteFailure('request_failed', generation);
        return;
      }
      if (!await _valid(token, generation)) return;
      // This is only a local same-day activity label; no screenshot or source text.
      _acceptState(
        await _channel.invokeMethod<Object?>('companionScreenState', {
          'op': 'note', 'scene': reading.scene, 'generation': state.value['generation'],
        }),
      );
      if (!_enabled || generation != _generation) return;
      final historyScope = agent.screenHistoryScope;
      if (_quipHistoryScope != historyScope) {
        _pace.clearQuips();
        _quipHistoryScope = historyScope;
      }
      bool isNewLine(String text) {
        final words = companionScreenLineWords(text);
        return _pace.quipIsNew(
          words,
          now: agent.screenElapsedMs,
          earlierRepeats: () => agent.screenLineRepeats(words),
        );
      }
      void presented(String text) {
        outcome = 'shown';
        _pace.shown(agent.screenElapsedMs, reading, quip: false, text: text);
        final currentScope = agent.screenHistoryScope;
        if (historyScope != currentScope) {
          // The display happened, but its old words do not belong here.
          _pace.clearQuips();
          _quipHistoryScope = currentScope;
        }
      }
      var attemptedQuip = false;
      if (_pace.quipDue(agent.screenElapsedMs, reading, userBusy: sample['busy'] != false) &&
          isNewLine(reading.quip)) {
        if (!await _permit('serious', token)) {
          if (await _valid(token, generation)) outcome = 'skipped';
          return;
        }
        // The sample check comes last, so a switch during the occupancy query still counts.
        if (await isPresenting?.call() ?? false) return;
        if (!await _valid(token, generation, requireIdle: _pace.waitsForIdle(reading))) return;
        if (!_enabled || generation != _generation || agent.running) return;
        attemptedQuip = true;
        await agent.presentScreenQuip(
          text: reading.quip,
          emotion: reading.emotion,
          observedAtMs: sample['observed_at_ms']! as int,
          source: classification.source,
          app: context['app_label'] as String?,
          saw: reading.saw,
          scene: reading.scene,
          onShown: presented,
        );
        if (outcome == 'shown') return;
      }
      if (_pace.seriousDue(agent.screenElapsedMs, reading, userBusy: sample['busy'] != false)) {
        // A rejected presentation can reuse this observation's line slot.
        if (!attemptedQuip && !await _permit('serious', token)) {
          if (await _valid(token, generation)) outcome = 'skipped';
          return;
        }
        if (!_enabled || generation != _generation) return;
        var repeatedAside = false;
        failure = null;
        final shown = await agent.observeScreen(
          context: {
            ...context,
            'scene': reading.scene,
            'mood': reading.mood,
            'salience': reading.salience,
            'emotion': reading.emotion,
            'quip': reading.quip,
            if (reading.saw.isNotEmpty) 'saw': reading.saw,
          },
          isCurrentObservation: () async =>
              !(await isPresenting?.call() ?? false) &&
              await _valid(token, generation, requireIdle: _pace.waitsForIdle(reading)) &&
              _enabled &&
              generation == _generation,
          lineRepeats: (text) => repeatedAside = !isNewLine(text),
          onShown: presented,
          onFailure: (reason) {
            failure = reason;
          },
        );
        // onShown already counts a presented line for the pace.
        if (!shown && failure != null) await _noteFailure(failure!, generation);
        if (!repeatedAside) return;
      }
      // A repeat is a deliberate skip. A failed display still leaves the sample available.
      if (!attemptedQuip && await _valid(token, generation)) outcome = 'skipped';
    } on Object {
      // Physical receipts stay with the Agent. Its presentation callback
      // already counted any visible line before a later storage failure.
    } finally {
      if (sampledToken != null &&
          (outcome == 'shown' || outcome == 'skipped' && _enabled && generation == _generation)) {
        if (outcome == 'shown') {
          _pace.cheapStarted(agent.screenElapsedMs);
          _lastReadPackage = sampledPackage;
        }
        try {
          final receipt = await _channel.invokeMapMethod<String, Object?>('companionScreenState', {
            'op': 'finish',
            'sample_id': sampledToken,
            'outcome': outcome,
          });
          _acceptState(receipt);
          if (outcome == 'skipped' && receipt?['finished'] == true && _enabled && generation == _generation) {
            _pace.cheapStarted(agent.screenElapsedMs);
            _lastReadPackage = sampledPackage;
          }
        } on Object {
          // A failed native acknowledgement cannot erase a line already shown.
        }
      }
      if (generation == _generation) _inFlightSample = null;
      _sampling = false;
    }
  }
}
