// The phone owns the model/tool loop. A window subscribes to its words; tool
// adapters retain their original store, task and foreground contracts.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart' as clocks;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart' show SqlError, SqliteException;

import '../l10n/l10n.dart';
import '../notify/chat_alerts.dart' show companionHostKey;
import '../state/chat_state.dart';
import '../state/connection_state.dart';
import '../state/agent_backend_state.dart' show agentNewChatCwdProvider;
import '../state/agent_known_state.dart' show knownAgentsProvider;
import '../state/android_features.dart';
import '../state/hosts_state.dart';
import '../state/models_state.dart';
import '../state/read_list_identity.dart';
import '../state/run_pulse.dart' show estimateTokens;
import '../state/sessions_state.dart' show localWorkspaceDir;
import '../state/settings_state.dart';
import '../state/talk_days_state.dart';
import 'companion_agent_loop.dart';
import 'companion_agent_phone_tools.dart';
import 'companion_agent_photo_tools.dart';
import 'companion_memory_id.dart';
import 'companion_agent_task_tools.dart';
import 'companion_agent_task_ui.dart';
import 'companion_agent_tools.dart';
import 'companion_context.dart';
import 'companion_elapsed_clock.dart';
import 'companion_session_tools.dart';
import 'companion_hive.dart';
import 'companion_hive_tools.dart';
import 'companion_host_memory_transport.dart';
import 'companion_light.dart';
import 'companion_memory.dart';
import 'companion_notice_triage.dart';
import 'companion_memory_worker.dart';
import 'companion_keeper.dart';
import 'companion_initiative.dart';
import 'companion_initiative_owner.dart';
import 'companion_maps.dart';
import 'companion_moves.dart';
import 'companion_pack.dart';
import 'companion_roster.dart' show currentCompanionSourceKey;
import 'companion_public_lookup.dart';
import 'companion_recall_prefs.dart';
import 'companion_reminder.dart';
import 'companion_reply.dart';
import 'companion_screen_origins.dart';
import 'companion_screen_pace.dart';
import 'companion_resident_signals.dart';
import 'companion_signals.dart';
import 'companion_state.dart';
import 'companion_widget.dart';

part 'companion_agent_visit.dart';
part 'companion_agent_full_session.dart';
part 'companion_agent_resident.dart';
part 'companion_agent_notices.dart';
part 'companion_agent_screen_classifier.dart';
part 'companion_agent_telling.dart';

/// One phone loop in either room mode. The caller supplies the tool bindings
/// once per original user source, including any genuine foreground capability.
class CompanionAgent extends ChangeNotifier {
  /// Lets the agent's own helpers (visit, tools) announce a change.
  void changed() => notifyListeners();

  CompanionAgent({
    required this._client,
    required this._mind,
    this._onUsage,
    this._onUsageSettled,
    this._ref,
    this._memoryTransport,
    this._host,
  });

  final Ref? _ref;
  final CompanionMemoryTransport Function()? _memoryTransport;
  final ({HostRef host, DshClient? client})? Function()? _host;
  _CompanionAgentVisit? _visit;
  final _noticePending = <_PendingNotice>[];
  String? get noticeFailure => _visit?.notices?.failure;

  /// The Page keeps this particular attachment. Old window actions never
  /// resolve through a later current visit on this process owner.
  CompanionAgentAttachment attach({
    required Future<Directory> root,
    required CompanionCharacter character,
    required CompanionMoves moves,
    required CompanionAgentRoomUi ui,
    required CompanionMapHandoff mapHandoff,
  }) {
    final ref = _ref;
    if (_disposed || ref == null || _memoryTransport == null || _host == null) {
      throw const DshClosedException('Companion room owner is not available');
    }
    final retained = _visit;
    if (retained != null && retained.residentUi != null && !retained.closed) {
      return retained.attachWindow(ui, mapHandoff);
    }
    retained?.close();
    final visit = _CompanionAgentVisit(this, ref, root, character, moves);
    _visit = visit;
    return visit.attachWindow(ui, mapHandoff);
  }

  /// The foreground service retains this lease; a Page owns a separate window
  /// handle. Both use the same visit, database and model/tool loop.
  CompanionAgentResident retainAlwaysOn({
    required Future<Directory> root,
    required CompanionCharacter character,
    required CompanionMoves moves,
    required String? sourceKey,
    required CompanionAgentRoomUi ui,
    required CompanionMapHandoff mapHandoff,
  }) {
    final ref = _ref;
    if (_disposed || ref == null || _memoryTransport == null || _host == null) {
      throw const DshClosedException('Companion owner is not available');
    }
    final visit = _visit ??= _CompanionAgentVisit(this, ref, root, character, moves);
    if (visit.residentUi != null) throw const DshClosedException('Companion resident already retained');
    visit.residentUi = ui;
    visit.residentMapHandoff = mapHandoff;
    visit.residentIdentity = (character: character, moves: moves, sourceKey: sourceKey);
    // A preparing window may leave before publishing its character identity.
    if (visit.window == null || visit.characterSourceKey == null) visit.updateCharacter(character, moves, sourceKey);
    return CompanionAgentResident._(visit, ui);
  }

  DateTime? get lastUserInteractionAt => _visit?.lastUserInteractionAt;
  int? get lastUserInteractionElapsedMs => _visit?.lastUserInteractionElapsedMs;
  int? get lastUserReplyElapsedMs => _visit?.lastUserReplyElapsedMs;
  /// Time for the screen's pace, untouched by the person changing the clock.
  /// A phone without a readable elapsed clock uses the wall clock, so her
  /// screen lines never stop for good.
  int get screenElapsedMs {
    final elapsed = _screenClock.readMilliseconds();
    return elapsed >= 0 ? elapsed : DateTime.now().millisecondsSinceEpoch;
  }

  void Function(String)? onScreenUserText;
  void Function(String requestId, int atMs, double? estimatedCny)? onScreenCost;
  void Function(bool succeeded)? onScreenVisionResult;
  void Function()? onScreenRouteChanged;
  void Function()? onScreenCancelled;

  // The resident Observer can outlive a Visit; keep one elapsed origin here.
  final _screenClock = CompanionElapsedClock();
  final http.Client Function() _client;
  final CompanionMind Function() _mind;
  final void Function(CompanionUsage)? _onUsage;
  final void Function(Map<String, Object?>, {required bool partial})? _onUsageSettled;
  _CompanionAgentRun? _run;
  CompanionAgentModelRequest? _asideRequest;
  DshHttpAbort? _asideAbort;
  int _asideGeneration = 0;
  int _replies = 0;
  bool _disposed = false;

  bool get running => (_run?.running ?? false) || _asideRequest != null;

  /// Her reply itself is still going. A screen aside she asks for meanwhile
  /// keeps her [running] but leaves her finished reply as it was.
  bool get replyRunning => _run?.running ?? false;
  String get text => _run?.text ?? '';
  CompanionLightError? get error => _run?.error;
  bool get hasSessionReply => _run?.hasSessionReply ?? false;
  String? get sessionActivity => _run?.running == true ? _run?.sessionActivity : null;

  /// Phone steps in this reply so far. Each new one is notified as it starts,
  /// so a presenter can say her line before the step while it happens.
  int get phoneSteps => _run?.phoneSteps ?? 0;

  /// The original SQLite user source, not the tools' separate journal turn ID.
  String? get sourceId => _run?.source['id'] as String?;

  /// A retry gets fresh subtitle/speech progress; this is not a tool identity.
  String? get replyId => _run?.replyId;
  int? get controlRevision => _run?.controlRevision;

  bool acceptsControl(CompanionMemoryOwner memory, int revision) {
    final run = _run;
    return run != null &&
        run.running &&
        !run.cancelled &&
        identical(run.memory, memory) &&
        run.controlRevision == revision;
  }

  /// Called synchronously after an own tool transaction and before changed().
  /// Its before revision belongs to this run; a late call cannot acknowledge an
  /// intervening external control or a retry's newer store revision.
  void confirmControlRevision({
    required CompanionMemoryOwner memory,
    required String sourceId,
    required int beforeRevision,
    required int revision,
  }) {
    final run = _run;
    if (run == null ||
        !run.running ||
        run.cancelled ||
        !identical(run.memory, memory) ||
        run.source['id'] != sourceId ||
        run.controlRevision != beforeRevision ||
        memory.store.archive['control_revision'] != revision) {
      return;
    }
    // The actual returning tool decides whether this own change revoked text.
    // Merely adding a fact must not discard an earlier lookup report.
    run.controlRevision = revision;
  }

  /// The source has already been committed by the actual send transaction.
  /// This future drains the logical turn; each physical model request retains
  /// and settles its own receipt even after another source becomes current.
  Future<void> say({
    required CompanionMemoryOwner memory,
    required MemoryRow source,
    required String system,
    CompanionTurnContext? context,
    String? assistantPage,
    required List<
      ({CompanionAgentTool definition, Future<CompanionAgentToolResult> Function(CompanionAgentToolCall) execute})
    >
    tools,
    required bool Function() isCurrent,
    void Function(MemorySelection)? onSelected,
    void Function()? onStop,
    bool useSession = false,
    bool phoneOnly = false,
  }) async {
    if (_disposed) throw const DshClosedException('Companion agent closed');
    stop();
    final run = _CompanionAgentRun(
      replyId: 'companion-${++_replies}',
      memory: memory,
      source: Map<String, Object?>.unmodifiable(source),
      system: system,
      context: context,
      assistantPage: assistantPage,
      tools: List.unmodifiable(tools),
      isCurrent: isCurrent,
      onSelected: onSelected,
      onStop: onStop,
      controlRevision: memory.store.archive['control_revision'] as int,
    )
      ..externalWebContent = assistantPage != null
      ..phoneRoute = phoneOnly;
    if (context?.data['noticeReply'] != null) _markNoticeContent(run);
    _run = run;
    memory.retainReceipt(run.settled.future);
    notifyListeners();
    try {
      if (useSession) {
        final visit = _visit!;
        final id = run.source['id']! as String;
        final scope = visit.ref.read(modelSelectionScopeProvider);
        try {
          await visit.sendInSession(run, scope);
        } on Object catch (error) {
          final retry = visit.hostAttempt;
          final phone = _phoneRoute();
          final failure = _turnFailure(error);
          final eligible = failure is CompanionHostError && {
            CompanionHostFailure.disconnected, CompanionHostFailure.unavailable, CompanionHostFailure.modelUnavailable,
          }.contains(failure.hostFailure);
          if (run.phoneRoute || !_current(run) || retry?.sourceId == id || !eligible || !phone.agentConfigured) rethrow;
          run.phoneRoute = true;
          visit.phoneAttempt = (sourceId: id, page: run.assistantPage, phoneOnly: false);
          if (visit.runOrigin case final CompanionFallbackUi ui) ui.continuedOnPhone(id);
          await _loop(run);
        } finally {
          // The source can still own this room after its Host connection or model retired.
          if (!run.phoneRoute && _turnCurrent(run) && run.modelCurrent?.call() == false) {
            final sameConnection = identical(visit.ref.read(modelSelectionScopeProvider), scope);
            run.error = CompanionHostError(sameConnection
                ? CompanionHostFailure.selectionChanged
                : CompanionHostFailure.disconnected);
          }
        }
      } else {
        await _loop(run);
      }
    } on Object catch (error) {
      if (_current(run)) {
        run.error = _turnFailure(error);
      }
    } finally {
      run.running = false;
      if (!_disposed && identical(_run, run)) notifyListeners();
      run.settled.complete();
    }
  }

  CompanionLightError _turnFailure(Object error) => switch (error) {
    CompanionLightError() => error,
    DshRemoteException(code: 'companion/agent-retry-closed') => const CompanionHostError(CompanionHostFailure.retryClosed),
    DshRemoteException(code: 'companion/selection-changed') => const CompanionHostError(CompanionHostFailure.selectionChanged),
    DshRemoteException(code: 'companion/model-unavailable' || 'session/model-unavailable' || 'companion/model-restore-unavailable') =>
        const CompanionHostError(CompanionHostFailure.modelUnavailable),
    DshTransportException() || DshClosedException() || DshCarrierLostException() =>
        const CompanionHostError(CompanionHostFailure.disconnected),
    _ => CompanionLightError(CompanionLightFailure.server, '$error'),
  };

  // A reply keeps the permission generation in which it first received
  // notice content, including when that content came from a memory tool.
  void _markNoticeContent(_CompanionAgentRun run) {
    if (run.externalNoticeContent) return;
    run.externalNoticeContent = true;
    run.noticeDeliveryEpoch = _visit?.notices?.readableEpoch;
  }

  bool _current(_CompanionAgentRun run) => _turnCurrent(run) && (run.modelCurrent?.call() ?? true);

  bool _turnCurrent(_CompanionAgentRun run) =>
      !_disposed &&
      identical(_run, run) &&
      run.running &&
      !run.cancelled &&
      run.isCurrent() &&
      run.memory.store.hasControlRevision(run.controlRevision);

  /// The phone's own route, to what the person has her think with now.
  CompanionLightMemoryTransport _phoneRoute() => CompanionLightMemoryTransport(mind: _mind(), client: _client);

  /// Her model for one stateless text round outside a turn (the porch's card and visits): Full,
  /// the bound Host session's model, whichever provider the engine serves it from (a third-party
  /// one included, Agent calls or not); otherwise the phone's own route. With neither, a
  /// [CompanionHostError]. With the room closed, she is the character the settings hold.
  Future<CompanionMemoryTransport?> auxiliaryRoute() async => _modelTransport(
    isCurrent: () => !_disposed,
    textOnly: true,
    sourceKey: _visit?.characterSourceKey ?? await currentCompanionSourceKey() ?? companionBundledCharacterKey,
  );

  /// Resolve before reserving a physical request. The Session supplies only
  /// the selected model; this stateless route never reads its old transcript
  /// or starts its AgentLoop. Every round uses the phone's current context.
  Future<CompanionMemoryTransport?> _modelTransport({
    required bool Function() isCurrent,
    bool forMemory = false,
    bool textOnly = false,
    String? sourceKey,
  }) async {
    if (!isCurrent()) throw const DshClosedException('Companion turn changed');
    final ref = _ref;
    if (ref == null) {
      final route = _memoryTransport?.call();
      if (forMemory || route is CompanionHostMemoryTransport) {
        return route ?? _phoneRoute();
      }
      return _phoneRoute();
    }
    final mode = ref.read(companionModeProvider);
    final connection = ref.read(activeConnectionProvider).value;
    if (mode == CompanionMode.light || (mode == null && connection == null)) {
      // The existing background route may deliberately be unconfigured while
      // chat has its own valid key/client. Keep those Light contracts separate.
      return forMemory
          ? _memoryTransport?.call() ?? _phoneRoute()
          : _phoneRoute();
    }
    // Full keeps its source and tools when only this model round uses the phone.
    final phone = _phoneRoute();
    if (connection == null) {
      if (phone.configured) return phone;
      throw const CompanionHostError(CompanionHostFailure.disconnected);
    }
    final host = ref.read(activeHostProvider);
    final client = connection.client;
    final scope = ref.read(modelSelectionScopeProvider);
    bool current() =>
        !_disposed &&
        ref.mounted &&
        isCurrent() &&
        ref.read(companionModeProvider) == mode &&
        ref.read(activeHostProvider) == host &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(ref.read(modelSelectionScopeProvider), scope);
    CompanionMemoryTransport phoneOrFail(CompanionHostError error) {
      if (!current()) throw const DshClosedException('Companion Host route changed');
      if (phone.configured && error.hostFailure != CompanionHostFailure.selectionChanged) return phone;
      throw error;
    }

    try {
      // A stateless round may borrow an existing selection. Only an explicit
      // Session operation may create, archive or renegotiate a binding.
      final bindings = ref.read(companionSessionsProvider.notifier);
      final selected = await bindings.existingForCharacter(host, sourceKey ?? _visit?.characterSourceKey);
      if (!current()) throw const DshClosedException('Companion Host route changed');
      if (selected == null) return forMemory ? _memoryTransport?.call() ?? phone : phone;
      final capability = await client.readCompanionAuxiliaryCapability(
        selected.sessionId,
        cacheScope: forMemory ? scope : null,
      );
      if (capability == null || !capability.supported) {
        return phoneOrFail(const CompanionHostError(CompanionHostFailure.unavailable));
      }
      if (!current()) throw const DshClosedException('Companion Host route changed');
      // A text-only round needs no Agent calls: her Host model serves it either way.
      if (!textOnly && !capability.agentSupported && phone.configured) return phone;
      // Without a phone key, legacy auxiliary can still serve no-tool followup.
      return CompanionHostMemoryTransport(client: client, capability: capability, isCurrent: current);
    } on CompanionAuxiliaryFailure catch (error) {
      return phoneOrFail(
        CompanionHostError(companionHostFailure(error.code, httpStatus: error.httpStatus), error.code),
      );
    } on DshClosedException {
      return phoneOrFail(const CompanionHostError(CompanionHostFailure.disconnected));
    } on DshException catch (error) {
      final failure = error is DshHttpException && error.statusCode == 429
          ? CompanionHostFailure.busy
          : CompanionHostFailure.unavailable;
      return phoneOrFail(CompanionHostError(failure, '$error'));
    }
  }

  // Only the explicitly allowed additive/read paths remain after web data.
  // These names are the current memory adapter's mutators, not task commands.
  static const _sessionOnlyTools = {'recent_notices', 'notify_user'};
  static const _afterWebMemoryChanges = {
    'forget',
    'revise',
    'quiet',
    'cancel',
    'postpone',
    'merge',
    'person',
    'diary',
    'impression',
    'relationship',
  };

  bool _toolAvailable(_CompanionAgentRun run, CompanionAgentToolCall call) =>
      !run.externalWebContent ||
      (!_afterWebMemoryChanges.contains(call.name) && !(call.name == 'remember' && call.input['card'] != null));

  List<CompanionAgentTool> _definitions(_CompanionAgentRun run) => [
    for (final tool in run.tools)
      if ((!run.phoneRoute || !_sessionOnlyTools.contains(tool.definition.name)) &&
          (!run.externalNoticeContent || CompanionAgentMemoryTools.allowedAfterNotice(tool.definition.name)) &&
          (!run.externalWebContent || !_afterWebMemoryChanges.contains(tool.definition.name)))
        if (run.externalNoticeContent && tool.definition.name == 'forget')
          CompanionAgentMemoryTools.noticeForget
        else if ((run.externalWebContent || run.externalNoticeContent) && tool.definition.name == 'remember')
          CompanionAgentTool(
            name: tool.definition.name,
            description: tool.definition.description,
            inputSchema: {
              ...tool.definition.inputSchema,
              'properties': {
                for (final entry in (tool.definition.inputSchema['properties']! as Map).entries)
                  if (entry.key != 'card') (entry.key as String): entry.value,
              },
            },
          )
        else
          tool.definition,
  ];

  List<CompanionAgentToolBinding> _bindings(_CompanionAgentRun run) => [
    for (final binding in run.tools)
      if (!run.phoneRoute || !_sessionOnlyTools.contains(binding.definition.name))
      (
        definition: binding.definition,
        execute: (call) async {
          // The execution gate is checked for every call, including a
          // later call in the same already-decoded model response.
          if (run.externalNoticeContent &&
              (!CompanionAgentMemoryTools.allowedAfterNotice(call.name) ||
                  (call.name == 'forget' && !CompanionAgentMemoryTools.pureDeletion(call.input)) ||
                  (call.name == 'remember' && call.input['card'] != null))) {
            return const CompanionAgentToolResult(
              content: '{"applied":false,"code":"memory_change_after_notice","message":"This turn includes a recent event from an external notification. New memories are fine; existing ones cannot be rewritten until the next message."}',
              isError: true,
            );
          }
          if (!_toolAvailable(run, call)) {
            return const CompanionAgentToolResult(
              content: '{"applied":false,"code":"memory_change_after_web","message":"This memory change is unavailable for the rest of this turn after public web content. It was not applied."}',
              isError: true,
            );
          }
          if (call.name == 'public_lookup') run.externalWebContent = true;
          if (call.name.startsWith(companionPhoneToolPrefix)) {
            run.phoneSteps++;
            // She acts now: what she said before this step is a whole
            // line, and her presenters read it out as the step happens.
            if (!_disposed) notifyListeners();
          } else {
            run.otherToolUsed = true;
          }
          final result = await binding.execute(call);
          if (result.externalWebContent) run.externalWebContent = true;
          if (result.externalNoticeContent) _markNoticeContent(run);
          return result;
        },
      ),
  ];

  Future<void> _loop(_CompanionAgentRun run) async {
    await runCompanionAgentLoop(
      tools: _bindings(run),
      retainToolOutcomes: true,
      exchanges: run.exchanges,
      // A model route answers only for its own request (see _round): a Host
      // reconnect while she works on the phone must not end her turn.
      isCurrent: () => _turnCurrent(run),
      controlRevision: () => run.controlRevision,
      onToolDispatch: () => run.toolDispatchStarted = true,
      onNotice: (requestId, callId, words) => _notice(run, requestId, callId, words),
      request: () async {
        for (var attempt = 1; ; attempt++) {
          Object? failure;
          StackTrace? trace;
          try {
            final response = await _round(run);
            if (response != null) return response;
          } on Object catch (error, stack) {
            failure = error;
            trace = stack;
          }
          if (!_retryRound(run, attempt, failure)) {
            if (run.phoneUsed && _turnCurrent(run)) {
              // Her phone work is still on and she is giving up: the person
              // hears so, even when the last thing to go was the model route.
              run.modelCurrent = null;
              failure ??= const CompanionLightError(CompanionLightFailure.network, 'no reply after phone steps');
            }
            if (failure == null) return null;
            Error.throwWithStackTrace(failure, trace ?? StackTrace.current);
          }
          await Future<void>.delayed(roundRetryDelay(attempt));
        }
      },
    );
  }

  /// Waits before her next try at a failed round; tests shorten it.
  @visibleForTesting
  Duration Function(int attempt) roundRetryDelay = (attempt) => Duration(seconds: 1 << attempt);

  // Once she has acted on the phone the person cannot simply resend the turn,
  // so a round that failed or lost its route (the app in the background, the
  // link reconnecting) is hers to try again. A bad key or model will not heal.
  bool _retryRound(_CompanionAgentRun run, int attempt, [Object? error]) =>
      attempt < 4 &&
      run.phoneUsed &&
      _turnCurrent(run) &&
      switch (error) {
        CompanionHostError(hostFailure: CompanionHostFailure.modelUnavailable) => false,
        CompanionLightError(
          failure:
              CompanionLightFailure.noKey ||
              CompanionLightFailure.badKey ||
              CompanionLightFailure.noModel ||
              CompanionLightFailure.noCredit,
        ) =>
          false,
        _ => true,
      };

  Future<({CompanionAgentMessage message, String requestId})?> _round(_CompanionAgentRun run) async {
    // The last round's route no longer decides; _request picks the current one.
    run.modelCurrent = null;
    final selection = await run.memory.selectForAgent(
      run.source['text'] as String,
      explicitUserInput: run.source['text'] as String,
      characterId: run.source['character_id'] as String?,
      offsetMinutes: run.source['offset_minutes']! as int,
      isCurrent: () => _current(run),
    );
    if (!_current(run)) return null;
    if (companionSelectionHasNotice(selection)) _markNoticeContent(run);
    run.onSelected?.call(selection);

    // Current control has already filtered the historical raw lines. The
    // active instruction is kept separately: forget can move it below the
    // history cutoff to prevent extraction from recreating a deleted card.
    final history = run.memory.store.modelMessages(
      sessionId: run.source['session_id'] as String,
      characterId: run.source['character_id'] as String?,
      limit: CompanionLightHistory.window + run.savedRows,
      // The same eight-line allowance as her recent screen speech. These
      // asides must not evict an unanswered instruction or its conversation.
      screenLimit: 8,
    );
    final priorRows = [
      for (final row in history)
        if ((row['first_seq'] as int) < (run.source['first_seq'] as int)) row,
    ];
    final oldLines = [
      for (final row in priorRows)
        row['role'] == 'user' ? CompanionLine.user(row['text'] as String) : CompanionLine.her(row['text'] as String),
    ];
    List<Map<String, Object?>> messagesFrom(int skip) {
      final lines = companionLightContext(
        [...oldLines.skip(skip), CompanionLine.user(run.source['text'] as String)],
        // SQLite already bounded both histories. A shared 24-line cut here
        // would let the screen lines displace the conversation again.
        window: oldLines.length + 1,
      );
      // Only the selected screen rows contribute this request-only detail.
      // It follows history trimming and survives a process restart, without
      // changing any stored/displayed line or inventing a fresh event.
      final selectedRows = priorRows.skip(skip);
      // The alternating transcript starts at the first user line. Keep any
      // earlier screen words here in full; the live note can be abbreviated.
      final opening = selectedRows.takeWhile((row) => row['role'] == 'assistant').map((row) => row['id']).toSet();
      final screenDetails = [
        for (final row in selectedRows)
          if (row['role'] == 'assistant' && (row['id']! as String).startsWith(companionScreenLinePrefix) &&
              (row['screen_saw'] != null || row['screen_app_label'] != null || opening.contains(row['id'])))
            {
              'id': row['id'], 'text': row['text'],
              if (row['screen_saw'] case final String saw when saw.isNotEmpty) 'saw': saw,
              if (row['screen_app_label'] != null) 'app_label': row['screen_app_label'],
              'said_at_utc': row['said_at_utc'],
            },
      ];
      final data = {...?run.context?.data, if (screenDetails.isNotEmpty) 'screenLines': screenDetails};
      // A live screen note and the stored line are the same observation.
      // After forgetting, restart, or budget trimming, neither may outlive the other.
      if (data['events'] case final List events) {
        final retained = {for (final row in selectedRows) row['id']: row};
        final visible = [
          for (final event in events.cast<Map<String, Object?>>())
            if (event['kind'] != 'screen' || !(event['id'] as String).startsWith(companionScreenLinePrefix))
              event
            else if (retained[event['id']] case final row?)
              // The live note quotes what was originally displayed. Its id
              // survives an edit, so render the current words for that note.
              if (row['source_rev'] == 1) event else {
                ...event,
                'detail': companionScreenNote(row['text']! as String,
                    app: row['screen_app_label'] as String?, saw: row['screen_saw'] as String?),
              },
        ];
        if (visible.isEmpty) {
          data.remove('events');
        } else {
          data['events'] = visible;
        }
      }
      // Rebuilt for the trimmed history; the followup she just showed travels with it.
      final trimmed = CompanionTurnContext(
        data, run.context?.eventIds ?? const [],
        sampledAt: run.context?.sampledAt ?? DateTime.fromMillisecondsSinceEpoch(run.source['said_at_utc']! as int, isUtc: true),
        hasClock: run.context?.hasClock ?? false,
        visibleMemoryFollowup: run.context?.visibleMemoryFollowup,
      );
      final context = trimmed.isEmpty ? null : trimmed;
      final messages = companionRequestMessages(
        [for (final line in lines) (role: line.role, text: line.text)],
        context: context,
        memory: selection,
        assistantPage: run.assistantPage,
      );
      for (final exchange in run.exchanges) {
        messages.add(exchange.assistant.toRequest());
        messages.add({'role': 'user', 'content': exchange.results});
      }
      return messages;
    }

    return _request(run, messagesFrom, oldLines.length);
  }

  Future<({CompanionAgentMessage message, String requestId})?> _request(
    _CompanionAgentRun run,
    List<Map<String, Object?>> Function(int skip) messagesFrom,
    int historyCount,
  ) async {
    final selected = run.phoneRoute
        ? _phoneRoute()
        : await _modelTransport(isCurrent: () => _turnCurrent(run));
    if (!_current(run)) return null;
    if (selected is! CompanionAgentModelTransport) {
      throw const CompanionHostError(CompanionHostFailure.unavailable);
    }
    if (!selected.agentConfigured) {
      if (selected is CompanionLightMemoryTransport) throw const CompanionLightError(CompanionLightFailure.noKey);
      throw const CompanionHostError(CompanionHostFailure.unavailable);
    }
    // A phone fallback still belongs to this captured Host selection and turn.
    if (!run.phoneRoute) run.modelCurrent = () => selected.current;
    if (!_current(run)) return null;
    final system = '${run.system}${run.memory.relationshipContext(run.source['character_id'] as String?)}';
    final definitions = _definitions(run);
    final toolJson = [for (final tool in definitions) tool.toJson()];
    CompanionAgentModelTransport route = selected;
    while (true) {
      if (!_current(run)) return null;
      List<Map<String, Object?>> messagesAfter(int skip) =>
          companionMessagesFor(messagesFrom(skip), host: route is CompanionHostMemoryTransport);
      var messages = messagesAfter(0);
      var input = CompanionAgentInput(system: system, messages: messages, tools: toolJson);
      final source = ModelSelection(provider: route.provider, model: route.model);
      final requestId = run.memory.store.reserveRequest(
        category: 'chat',
        provider: source.provider,
        model: source.model,
        inputTokens: estimateTokens(input.json).ceil(),
        outputTokens: 800,
      )!;
      final request = _CompanionAgentRequest(requestId);
      run.request = request;
      run.memory.retainReceipt(request.settled.future);
      final priorText = run.text;
      var answered = false;
      Map<String, Object?>? observedUsage, pendingUsage;
      void recordUsage(Map<String, Object?> usage) {
        run.memory.store.recordUsage(requestId, usage);
        run.memory.store.finishRequest(requestId, terminal: usage['terminal']! as String);
        request.finalized = true;
        run.memory.changed();
      }
      CompanionLightMemoryTransport? fallback;
      try {
        if (route is CompanionHostMemoryTransport) {
          var skipped = 0;
          while (input.requestBytes(route.capability, requestId: requestId, maxTokens: 800) >
                  companionAgentRequestMaxBytes &&
              skipped < historyCount) {
            // Rebuild from raw old lines: adjacent users may have been merged
            // with the current input. Current data and exchanges stay intact.
            messages = messagesAfter(++skipped);
            input = input.withMessages(messages);
          }
          request.hostInput = input;
        }
        final message = await route.readAgent(
          request: request,
          system: system,
          messages: messages,
          tools: definitions,
          isCurrent: () => route is CompanionHostMemoryTransport ? _turnCurrent(run) : _current(run),
          onText: (delta) {
            if (request.text.isEmpty && run.text.isNotEmpty && delta.isNotEmpty) run.text += '\n';
            final sharedText = identical(request.text, run.text);
            request.text += delta;
            run.text = sharedText ? request.text : run.text + delta;
            notifyListeners();
          },
          onDispatchUncertain: () {
            if (!_current(run)) throw const DshClosedException('Companion turn changed');
            run.memory.store.markRequestUncertain(requestId);
            request.uncertain = true;
          },
          onSent: () {
            // Host callbacks report an observed dispatch, even after this turn
            // retires. Light checks its permission before sending instead.
            run.memory.store.markRequestSent(requestId);
            request.sent = true;
          },
          onUsage: (usage) {
            observedUsage = usage;
            if (route is CompanionLightMemoryTransport && request.sent && usage['complete'] == true &&
                usage['terminal'] == 'complete' && usage['stop_reason'] == 'end_turn' &&
                request.text.trim().isNotEmpty && !run.externalNoticeContent && _current(run)) {
              request.completedReply = (provider: source.provider, model: source.model, usage: usage, saidAt: DateTime.now());
            }
            try {
              recordUsage(usage);
            } on SqliteException catch (error) {
              final locked = error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED;
              if (!locked && error.resultCode != SqlError.SQLITE_READONLY && error.resultCode != SqlError.SQLITE_FULL) {
                rethrow;
              }
              // The provider already answered. Let its stream and the reply finish.
              pendingUsage = usage;
              if (request.completedReply != null) {
                _journalCompletedReply(run, request, retrySeparately: !locked);
              } else {
                run.memory.store.deferScreenUsage(
                  archiveId: run.memory.store.archiveId, requestId: requestId,
                  provider: source.provider, model: source.model, usage: usage,
                );
              }
              // Preserve the returned evidence before reporting the primary write failure.
              if (!locked) rethrow;
            }
            if (!_disposed) _onUsage?.call(CompanionUsage.fromReceipt(usage));
          },
          onUsageSettled: (usage, {required partial}) {
            if (!_disposed) _onUsageSettled?.call(usage, partial: partial);
          },
        );
        if (message != null && route is CompanionHostMemoryTransport && _current(run)) {
          // Some adapters emit complete block text only at block-end. Keep the
          // real deltas live, then seal this request with the validated message.
          request.text = message.text;
          run.text = [if (priorText.isNotEmpty) priorText, if (request.text.isNotEmpty) request.text].join('\n');
          notifyListeners();
        }
        answered = message != null;
        return message == null ? null : (message: message, requestId: requestId);
      } on CompanionHostError catch (error) {
        final phone = _phoneRoute();
        if (route is! CompanionHostMemoryTransport ||
            error.hostFailure == CompanionHostFailure.selectionChanged ||
            !request.notSentProven ||
            request.sent ||
            !_current(run) ||
            !phone.configured) {
          rethrow;
        }
        fallback = phone;
      } finally {
        request.client?.close();
        try {
          await request.drain();
        } finally {
          try {
            final notSent = request.notSentProven && !request.sent;
            final receipt = observedUsage;
            if (notSent && receipt != null) {
              run.memory.finishChatWrite(() {
                run.memory.store.recordUnsentUsage(requestId, receipt);
                request.finalized = true;
                run.memory.changed();
              }, onQueued: () {
                run.memory.store.deferScreenUsage(
                  archiveId: run.memory.store.archive['id']! as String, requestId: requestId,
                  provider: source.provider, model: source.model, usage: receipt, notSent: true,
                );
              });
            } else if (pendingUsage case final usage?) {
              run.memory.finishChatWrite(() => recordUsage(usage));
            } else if (notSent) {
              run.memory.store.finishRequest(requestId, terminal: 'not_sent');
            } else if (!request.finalized) {
              run.memory.store.finishRequest(
                requestId,
                terminal: request.sent || request.uncertain ? 'cancelled' : 'not_sent',
              );
            }
            if (answered || !run.phoneUsed || !_turnCurrent(run)) {
              _saveReply(run, request);
            } else if (run.text != priorText) {
              // After phone steps a broken round is tried again or ends in her
              // failure line; its unfinished words are not a reply to keep.
              run.text = priorText;
              if (!_disposed) notifyListeners();
            }
          } finally {
            request.settled.complete();
            if (identical(run.request, request)) run.request = null;
          }
        }
      }
      // Drain and settle the Host attempt before reserving a separate phone
      // request. A thrown finalizer or a retired selection cannot start it.
      if (!_current(run)) return null;
      route = fallback;
    }
  }

  bool _journalCompletedReply(_CompanionAgentRun run, _CompanionAgentRequest request, {required bool retrySeparately}) {
    if (request.replyJournaled) return true;
    final reply = request.completedReply!;
    // A later room visit can retry this exact receipt without keeping the turn or its transport alive.
    final owner = run.memory;
    final source = run.source;
    final revision = run.controlRevision;
    final id = request.id;
    final words = request.text;
    return request.replyJournaled = owner.journalChatReply(id, () => owner.store.deferCompletedChatReply(
      source: source, requestId: id, controlRevision: revision, text: words,
      saidAt: reply.saidAt, provider: reply.provider, model: reply.model, usage: reply.usage,
    ), retryUsage: retrySeparately ? reply.usage : null);
  }

  void _saveReply(_CompanionAgentRun run, _CompanionAgentRequest request) {
    if (request.saved ||
        run.externalNoticeContent ||
        run.discard ||
        request.text.trim().isEmpty) {
      return;
    }
    final id = 'reply:${run.source['id']}:${request.id}';
    final words = request.text;
    final range = (start: run.text.length - words.length, end: run.text.length);
    final revision = run.controlRevision;
    final now = request.completedReply?.saidAt ?? DateTime.now();
    run.memory.finishChatWrite(() {
      try {
        _save(run, id, words, saidAt: now, expectedControlRevision: revision);
      } on DshRemoteException catch (error) {
        if (error.code == 'companion/conflict' && !run.memory.store.hasControlRevision(revision)) return;
        rethrow;
      }
      run.unpresentedReplies[id] = range;
    }, journalReply: request.completedReply == null ? null : (retrySeparately) =>
        _journalCompletedReply(run, request, retrySeparately: retrySeparately));
    request.saved = true;
  }

  void _save(_CompanionAgentRun run, String id, String words, {DateTime? saidAt, int? expectedControlRevision}) {
    final now = saidAt ?? DateTime.now();
    run.memory.store.submitMessage(
      id: id,
      sessionId: run.source['session_id'] as String,
      role: 'assistant',
      text: words,
      expectedControlRevision: expectedControlRevision,
      saidAtUtc: now.toUtc().millisecondsSinceEpoch,
      offsetMinutes: now.timeZoneOffset.inMinutes,
      characterId: run.source['character_id'] as String?,
    );
    run.savedRows++;
    run.memory.changed();
  }

  void _notice(_CompanionAgentRun run, String requestId, String callId, String words) {
    if (words.trim().isEmpty || run.memory.store.archive['control_revision'] != run.controlRevision) return;
    final id = 'reply:${run.source['id']}:$requestId:notice:$callId';
    if (!run.externalNoticeContent) _save(run, id, words);
    // A committed deletion keeps its acknowledgement in the original chat.
    // An old call never takes over another source's current bubble or speech.
    if (!_disposed && identical(_run, run) && !run.discard) {
      if (run.text.isNotEmpty) run.text += '\n';
      run.text += words;
      if (!run.externalNoticeContent) {
        run.unpresentedReplies[id] = (start: run.text.length - words.length, end: run.text.length);
      }
      notifyListeners();
    }
  }

  /// Retire presentation immediately. Its captured request still drains to
  /// the original owner; neither a new turn nor a new window inherits it.
  void cancelScreenObservation() {
    _asideGeneration++;
    onScreenCancelled?.call();
    _asideAbort?.abort();
    final aside = _asideRequest;
    if (aside != null) {
      aside.client?.close();
      unawaited(aside.drain().catchError((Object _) {}));
    }
  }

  void screenRouteChanged() {
    cancelScreenObservation();
    onScreenRouteChanged?.call();
  }

  void modelRouteChanged() {
    screenRouteChanged();
    // A reconnect or a newly picked model reaches her turn at its next round
    // (_round); only a different host, client or mode resets the visit.
    _visit?.connectionChanged();
  }

  void stop({bool discard = false, bool cancelSession = true}) {
    cancelScreenObservation();
    if (_visit?.residentUi case final CompanionAgentAmbientUi background) background.stopSpeech();
    final run = _run;
    if (run == null || !run.running) return;
    run.stopSession?.call(cancelSession);
    run.onStop?.call();
    run.cancelled = true;
    run.running = false;
    run.discard = discard;
    // A photo she is looking at for this turn is a request of its own.
    for (final abort in run.aborts.toList()) {
      abort();
    }
    final request = run.request;
    if (request != null) {
      try {
        _saveReply(run, request);
      } on Object catch (error) {
        run.error = CompanionLightError(CompanionLightFailure.server, '$error');
      }
      request.client?.close();
      // Both transports retain the first drain. Host cancellation waits for
      // its SDK receipt/finally just as Light waits for iterator cancellation.
      unawaited(request.drain().catchError((Object _) {}));
    }
    if (discard) run.text = '';
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _noticePending.clear();
    _visit?.close();
    _disposed = true;
    stop(discard: true);
    super.dispose();
  }
}

class _CompanionAgentRun {
  _CompanionAgentRun({
    required this.replyId,
    required this.memory,
    required this.source,
    required this.system,
    required this.context,
    required this.assistantPage,
    required this.tools,
    required this.isCurrent,
    required this.onSelected,
    required this.onStop,
    required this.controlRevision,
  });

  final String replyId;
  final void Function()? onStop;
  void Function(bool cancelHost)? stopSession;
  final CompanionMemoryOwner memory;
  final MemoryRow source;
  final String system;
  final CompanionTurnContext? context;
  final String? assistantPage;
  final List<
    ({CompanionAgentTool definition, Future<CompanionAgentToolResult> Function(CompanionAgentToolCall) execute})
  >
  tools;
  final bool Function() isCurrent;
  bool Function()? modelCurrent;
  final void Function(MemorySelection)? onSelected;
  final settled = Completer<void>();
  final exchanges = <CompanionAgentExchange>[];
  // Only real Page frame acknowledgements turn these saved assistant sources
  // into presentation facts. A saved reply alone is not a shown question.
  // UTF-16 ranges in this same run.text, before the Page removes stage marks.
  final unpresentedReplies = <String, ({int start, int end})>{};
  int controlRevision;
  bool running = true;
  bool cancelled = false;
  bool discard = false;
  bool toolDispatchStarted = false;
  // Her own phone model answers this turn (the Host route was unavailable).
  bool phoneRoute = false;
  // Phone steps she started; once she acted, a failed model round is hers to retry.
  int phoneSteps = 0;
  bool get phoneUsed => phoneSteps > 0;
  // A reminder, task or memory tool ran too: resending could commit it twice.
  bool otherToolUsed = false;
  // Only phone steps ran. They never become tasks, and saying it again is a new go-ahead.
  bool get onlyPhoneSteps => phoneUsed && !otherToolUsed;
  // This capability narrowing belongs only to this original user run.
  bool externalWebContent = false;
  // Monotonic for this logical user turn, including later HTTP continuations.
  bool externalNoticeContent = false;
  int? noticeDeliveryEpoch;
  int savedRows = 0;
  // Tool-side model requests (a photo look) that Stop must abort with the turn.
  final aborts = <void Function()>{};
  String text = '';
  bool hasSessionReply = false;
  String? sessionActivity;
  bool waitingForOwner = false;
  CompanionLightError? error;
  _CompanionAgentRequest? request;
}

class _CompanionAgentRequest extends CompanionAgentModelRequest {
  _CompanionAgentRequest(super.id);

  ({String provider, String model, Map<String, Object?> usage, DateTime saidAt})? completedReply;
  bool replyJournaled = false;
  bool saved = false;
}
