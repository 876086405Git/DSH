// Public attachment retry tests. The Agent, Ref, SQLite owner, wire decoder
// and reminder adapter are real. HTTP/native replies and the room UI port are
// explicit test boundaries; no Page, model service or native alarm is run.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart' as clocks;
import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_agent_task_ui.dart';
import 'package:dsh_app/companion/companion_hive_tools.dart' show companionHiveTools;
import 'package:dsh_app/companion/companion_host_tasks.dart';
import 'package:dsh_app/companion/companion_initiative.dart';
import 'package:dsh_app/companion/companion_initiative_owner.dart';
import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_light.dart';
import 'package:dsh_app/companion/companion_maps.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_screen_origins.dart';
import 'package:dsh_app/companion/companion_memory_embeddings.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_app/companion/companion_moves.dart';
import 'package:dsh_app/companion/companion_notice_channel.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/companion_public_lookup.dart';
import 'package:dsh_app/companion/companion_screen_observer.dart';
import 'package:dsh_app/companion/companion_screen_pace.dart';
import 'package:dsh_app/companion/companion_session_tools.dart';
import 'package:dsh_app/companion/companion_signal_consent.dart';
import 'package:dsh_app/companion/companion_signals.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_voice.dart' show CompanionPhoneLines;
import 'package:dsh_app/companion/companion_widget.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/chat_state.dart' show chatProvider;
import 'package:dsh_app/notify/chat_alerts.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../support/companion_notes_peer.dart';
import 'companion_notice_triage_test.dart' show FakeCompanionNotices;
import '../support/companion_session_peer.dart';
import '../../../packages/dsh_client/test/support/companion_signal_host.dart';

final _now = DateTime.utc(2026, 11, 22, 10).millisecondsSinceEpoch;
const _raw = '明天九点提醒我带伞。';
const _callId = 'actual-reminder-call';
const _preamble = '我来看看这条提醒。';
const _reminders = MethodChannel('dsh/companion_reminders');
const _widget = MethodChannel('dsh/companion_widget');

http.Response _message({
  bool tool = false,
  String? words,
  List<(String, String, Map<String, Object?>)> calls = const [],
}) {
  final pending = [
    if (tool)
      (
        _callId,
        'reminder',
        <String, Object?>{
          'operation': 'create',
          'text': '带伞',
          'localDate': '2026-11-23',
          'localTime': '09:00',
          'zoneId': 'Asia/Shanghai',
        },
      ),
    ...calls,
  ];
  var index = 0;
  final events = <Map<String, Object?>>[
    {
      'type': 'message_start',
      'message': {
        'id': 'controlled-message',
        'role': 'assistant',
        'content': <Object?>[],
        'usage': {'input_tokens': 12, 'output_tokens': 0},
      },
    },
    if (words != null) ...[
      {
        'type': 'content_block_start',
        'index': index,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': index,
        'delta': {'type': 'text_delta', 'text': words},
      },
      {'type': 'content_block_stop', 'index': index++},
    ],
    for (final (id, name, input) in pending) ...[
      {
        'type': 'content_block_start',
        'index': index,
        'content_block': {'type': 'tool_use', 'id': id, 'name': name, 'input': <String, Object?>{}},
      },
      {
        'type': 'content_block_delta',
        'index': index,
        'delta': {'type': 'input_json_delta', 'partial_json': jsonEncode(input)},
      },
      {'type': 'content_block_stop', 'index': index++},
    ],
    {
      'type': 'message_delta',
      'delta': {'stop_reason': pending.isEmpty ? 'end_turn' : 'tool_use'},
      'usage': {'input_tokens': 12, 'cache_read_input_tokens': 0, 'cache_creation_input_tokens': 0, 'output_tokens': 8},
    },
    {'type': 'message_stop'},
  ];
  return http.Response.bytes(
    utf8.encode([for (final event in events) 'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n'].join()),
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );
}

// Words that never finish as a usable message: cut off by the token limit, or
// by the connection dropping before message_stop.
http.Response _unfinished(String words, {required bool dropped}) {
  final events = <Map<String, Object?>>[
    {
      'type': 'message_start',
      'message': {
        'id': 'unfinished-message',
        'role': 'assistant',
        'content': <Object?>[],
        'usage': {'input_tokens': 12, 'output_tokens': 0},
      },
    },
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': words},
    },
    if (!dropped) ...[
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'max_tokens'},
        'usage': {'output_tokens': 800},
      },
      {'type': 'message_stop'},
    ],
  ];
  return http.Response.bytes(
    utf8.encode([for (final event in events) 'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n'].join()),
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );
}

Map _context(Map<String, Object?> request) {
  final texts = <String>[
    for (final message in (request['messages']! as List).cast<Map>())
      if (message['role'] == 'user' && message['content'] is List)
        for (final block in (message['content']! as List).cast<Map>())
          if (block['type'] == 'text') block['text']! as String,
  ];
  final text = texts.singleWhere((text) => text.startsWith('<companion_context>'));
  return jsonDecode(text.substring('<companion_context>'.length, text.length - '</companion_context>'.length)) as Map;
}

class _UnrestoredModel extends CompanionSessions {
  _UnrestoredModel(this.code);
  final String code;
  @override
  Map<String, CompanionBinding> build() => const {};
  @override
  Future<CompanionBinding> ensureForCharacter(String? sourceKey, {
    String? memoryArchiveId, int? memoryControlRevision, int? memoryHistoryAfterSeq, String? replaceSessionId, String? requireSessionId,
  }) async => throw DshRemoteException(code, 'Original model could not be restored');
}

class _ScreenSession extends CompanionSessions {
  @override
  Map<String, CompanionBinding> build() => const {};
  @override
  CompanionBinding? ofCharacter(HostRef host, String? sourceKey) => const CompanionBinding('bound-screen-session');
}

// Keep real Bindings and SessionsController.createForConnection. Only carrier
// replies, background lists, the workspace choice and native Runtime are ports.
class _RestartRpc extends DshCarrier {
  final calls = <(String, Map<String, Object?>)>[];
  final held = <String, Future<RpcResult> Function(Map<String, Object?>)>{};
  int created = 0;

  Iterable<Map<String, Object?>> argsOf(String endpoint) => calls.where((call) => call.$1 == endpoint).map((call) => call.$2);
  @override
  String get kind => 'companion-restart-test';
  @override
  DshTracer? get tracer => null;
  @override
  Future<void> close() async {}
  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('no stream is needed by this test');
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add((endpoint, args));
    final wait = held.remove(endpoint);
    if (wait != null) return await wait(args);
    return RpcOk(switch (endpoint) {
      'session/create' => {'sessionId': 'restart-${++created}'},
      'session/projections' => {'sessionId': (args['request']! as Map)['sessionId']},
      'workspace/archiveSession' => {'archivedSessionIds': [(args['request']! as Map)['sessionId']]},
      'agentPresets/list' => {'presets': [{'id': companionPresetId}]},
      'agentPresets/select' => companionPresetId,
      _ => throw StateError('unexpected RPC $endpoint'),
    });
  }
}

class _RestartLists extends SessionsController {
  @override
  Future<List<SessionSummary>> build() async => const [];
  @override
  Future<void> refresh() async {}
}

class _RestartSelection extends WorkspacePrefsController {
  @override
  WorkspacePrefs build() => const WorkspacePrefs(loaded: true);
  @override
  Future<String?> selection() async => null;
}

class _RestartRuntime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() => const LocalRuntimeState(loaded: true);
}

// Only Host allocation is staged; the public attachment runs the real clear.
class _RestartScreenBinding extends CompanionSessions {
  _RestartScreenBinding({required this.publishBeforeFailure});
  final bool publishBeforeFailure;
  CompanionBinding? binding = const CompanionBinding('old-screen-room');
  int forgets = 0;
  @override
  Map<String, CompanionBinding> build() => const {};
  @override
  CompanionBinding? ofCharacter(HostRef host, String? sourceKey) => binding;
  @override
  Future<CompanionBinding> startNewForCharacter(String? sourceKey, {
    required String memoryArchiveId,
    required int memoryControlRevision,
    required int memoryHistoryAfterSeq,
    int phoneScreenAfterSeq = 0,
    Set<String> earlierPhoneScreenIds = const {},
    void Function(Set<String>)? onPublished,
  }) async {
    if (publishBeforeFailure) {
      binding = CompanionBinding('new-screen-room',
          memoryArchiveId: memoryArchiveId, memoryControlRevision: memoryControlRevision,
          phoneScreenAfterSeq: phoneScreenAfterSeq, earlierPhoneScreenIds: earlierPhoneScreenIds);
      onPublished?.call(earlierPhoneScreenIds);
    }
    throw const DshClosedException('controlled restart allocation failure');
  }
  @override
  Future<void> forgetCharacter(String? sourceKey) async {
    forgets++;
    binding = null;
  }
}

// Binding creation/deletion and Host turns are controlled ports. The public
// Agent, ChatController, source SQLite queries and screen-line HTTP are real.
class _FirstScreenBinding extends CompanionSessions {
  bool loadSavedBindings = false;
  CompanionBinding? binding;
  String? replacement;
  Future<void> Function()? beforeEnsure;
  int ensures = 0;
  @override
  Map<String, CompanionBinding> build() => loadSavedBindings ? super.build() : const {};
  @override
  CompanionBinding? ofCharacter(HostRef host, String? sourceKey) => loadSavedBindings ? super.ofCharacter(host, sourceKey) : binding;
  @override
  Future<CompanionBinding> ensureForCharacter(String? sourceKey, {
    String? memoryArchiveId, int? memoryControlRevision, int? memoryHistoryAfterSeq, String? replaceSessionId, String? requireSessionId,
  }) async {
    ensures++;
    await beforeEnsure?.call();
    return binding = CompanionBinding(replacement ??
        (replaceSessionId == null ? binding?.sessionId ?? 'first-screen-session' : 'replacement-screen-session'));
  }
}

class _RestoredTestHost extends ActiveHostController {
  @override
  HostRef build() => const HostRef.ssh('restored-fixture');
}

class _HeldOrigins extends CompanionScreenOrigins {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> get ready {
    if (!entered.isCompleted) entered.complete();
    return release.future;
  }
}

class _ContendedOrigins extends CompanionScreenOrigins {
  bool lockNext = false;
  int completed = 0;

  @override
  void prune(CompanionMemoryStore store) {
    if (lockNext) {
      lockNext = false;
      final writer = sqlite3.open(store.databasePath);
      try {
        writer.execute('BEGIN EXCLUSIVE');
        super.prune(store);
      } finally {
        writer.close();
      }
    } else {
      super.prune(store);
    }
    completed++;
  }
}

class _HeldScreenRoutes extends _FirstScreenBinding {
  @override
  // ignore: overridden_fields
  final _HeldOrigins screenOrigins = _HeldOrigins();
}

class _FirstScreenVisit {
  _FirstScreenVisit(
    this.visit,
    this.peer,
    this.bindings,
    this.writes,
    this.preparations,
    this.rebinds,
    this.order,
    this.historyReads,
  );
  final _Visit visit;
  final CompanionSessionPeer peer;
  final _FirstScreenBinding bindings;
  final List<Map<String, Object?>> writes;
  final List<Map<String, Object?>> preparations;
  final List<Map<String, Object?>> rebinds;
  final List<String> order;
  final List<Map<String, Object?>> historyReads;

  static Future<_FirstScreenVisit> open({
    Future<int> Function()? receipt,
    Future<int> Function()? prepareReceipt,
    Future<int> Function()? rebindReceipt,
    String? memoryPath,
    bool contextSupported = true,
    bool loadSavedBindings = false,
    bool commitScreenLines = false,
    String? Function()? screenStatus,
    int? snapshotLimit,
    Future<void> Function()? beforeHistory,
    int Function()? historyStatus,
    bool hive = false,
    void Function(Set<String>)? offered,
  }) async {
    final writes = <Map<String, Object?>>[];
    final preparations = <Map<String, Object?>>[];
    final rebinds = <Map<String, Object?>>[];
    final order = <String>[];
    final historyReads = <Map<String, Object?>>[];
    final preparedSessions = <String>{};
    final dirtySessions = <String>{};
    late final CompanionSessionPeer peer;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/session/page') {
        final envelope = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final args = (envelope['payload']! as Map)['args']! as Map;
        final query = Map<String, Object?>.from(args['request']! as Map);
        historyReads.add(query);
        await beforeHistory?.call();
        final status = historyStatus?.call() ?? 200;
        if (status != 200) {
          request.response.statusCode = status;
          await request.response.close();
          return;
        }
        final session = (query['address']! as Map)['sessionId']! as String;
        final through = query['throughSeq']! as int;
        final before = query['beforeSeq'] as int? ?? through + 1;
        final older = (peer.records[session] ?? []).where((row) =>
            (row['seq']! as int) <= through && (row['seq']! as int) < before).toList();
        final start = older.length > 2 ? older.length - 2 : 0;
        request.response.write(jsonEncode({
          'type': 'server-response', 'rpcId': envelope['rpcId'],
          'result': {'ok': true, 'value': {
            'records': [for (final event in older.skip(start)) {'event': event}], 'hasMore': start > 0,
          }},
        }));
      } else if (contextSupported && request.uri.path == '$dshGoCompanionPath/prompt-context') {
        final body = request.method == 'POST'
            ? Map<String, Object?>.from(jsonDecode(await utf8.decoder.bind(request).join()) as Map)
            : null;
        final session = body?['sessionId'] as String? ?? request.uri.queryParameters['sessionId']!;
        if (body != null) {
          preparations.add(body);
          order.add('prepare:${body['requestId']}');
          var status = await (prepareReceipt?.call() ?? Future.value(200));
          // This port models the bridge's clean-session refusal. The runtime
          // integration test separately exercises the actual preparePhone.
          if (status == 200 && !preparedSessions.contains(session) && dirtySessions.contains(session)) status = 409;
          if (status != 200) {
            request.response
              ..statusCode = status
              ..write(jsonEncode({'error': {'code': status == 409
                  ? 'companion/memory-context-stale' : 'companion/unavailable'}}));
            await request.response.close();
            return;
          }
          preparedSessions.add(session);
          order.add('prepared:${body['requestId']}');
        }
        request.response.write(jsonEncode({
          'v': 1, 'supported': true, 'instanceId': 'first-screen-bridge', 'sessionId': session,
          'profileRevision': preparedSessions.contains(session) ? 1 : 0, 'profileAccepted': true,
          'phoneMemory': true, 'phoneMemoryVersion': 3, if (hive) 'hive': true,
          'memoryMode': preparedSessions.contains(session) ? 'phone' : 'query',
        }));
      } else if (contextSupported &&
          request.method == 'POST' &&
          request.uri.path == '$dshGoCompanionPath/phone-memory/rebind') {
        final body = Map<String, Object?>.from(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
        rebinds.add(body);
        order.add('rebind:${body['sessionId']}');
        final status = await (rebindReceipt?.call() ?? Future.value(404));
        if (status == 200) {
          preparedSessions.add(body['sessionId']! as String);
          request.response.write(jsonEncode(body));
        } else {
          request.response
            ..statusCode = status
            ..write(jsonEncode({
              'error': {'code': status == 409 ? 'companion/memory-context-stale' : 'companion/not-found'},
            }));
        }
      } else if (request.uri.path == '$dshGoCompanionPath/session-tools/open') {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        offered?.call({for (final tool in body['tools']! as List) (tool as Map)['name']! as String});
        request.response.statusCode = 404;
      } else if (request.method == 'POST' && request.uri.path == '$dshGoCompanionPath/screen-lines') {
        final body = Map<String, Object?>.from(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
        writes.add(body);
        order.add('screen:${body['id']}');
        request.response.statusCode = await (receipt?.call() ?? Future.value(200));
        final status = screenStatus?.call();
        if (request.response.statusCode == 200 && status != 'dropped') {
          final session = body['sessionId']! as String;
          dirtySessions.add(session);
          if (commitScreenLines && !(peer.records[session] ?? []).any((event) =>
              event['type'] == 'assistant/message' && ((event['data']! as Map)['message']! as Map)['id'] == body['id'])) {
            peer.journal(session, 'assistant/message', {
              'turn': 0, 'step': 0, 'saidAtUtc': body['saidAtUtc'],
              'message': {'id': body['id'], 'role': 'assistant',
                'content': [{'type': 'text', 'text': body['text']}], 'source': {'kind': 'model', ...(body['source']! as Map)}},
            });
          }
        }
        request.response.write(jsonEncode(request.response.statusCode == 400
            ? {'error': {'code': 'companion/invalid-request'}}
            : {'ok': true, 'status': ?status}));
      } else {
        request.response
          ..statusCode = 404
          ..write('{}');
      }
      await request.response.close();
    });
    peer = CompanionSessionPeer(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')), snapshotLimit: snapshotLimit);
    addTearDown(peer.closeAll);
    final bindings = _FirstScreenBinding()..loadSavedBindings = loadSavedBindings;
    final visit = await _Visit.open(
      [],
      memoryPath: memoryPath,
      connection: HostConnection(client: peer, isLocal: true),
      sessions: bindings,
    );
    visit.attachment.updateCharacter(
      const CompanionCharacter(name: '伙伴'),
      const CompanionMoves(),
      sourceKey: companionBundledCharacterKey,
    );
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    return _FirstScreenVisit(visit, peer, bindings, writes, preparations, rebinds, order, historyReads);
  }

  MemoryRow screen(int serial, int at, {String? phone, String? role, String? host}) => visit.memory.store.submitMessage(
    id: 'screen:${host ?? ''}:00000000-0000-4000-8000-${serial.toString().padLeft(12, '0')}',
    sessionId: phone ?? visit.memory.store.lightSessionId,
    role: 'assistant',
    text: '屏幕里的第 $serial 句。',
    saidAtUtc: at,
    offsetMinutes: 480,
    characterId: role ?? visit.attachment.characterId,
  );
}

class _Host extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _HeldPersona extends CompanionPersonaController {
  _HeldPersona(this.wait);
  final Future<void> Function() wait;

  @override
  Future<void> get ready => wait();
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: 'the actual asynchronous boundary did not settle');
}

class _Loopback extends HttpOverrides {}

// The existing signal-room fixture's controlled task result, carried by a
// real ready mux and HostAlertTracker; no private Agent preparation is called.
class _TerminalSource extends DshAlertSource {
  _TerminalSource(super.client);
  final listed = Completer<void>();
  int seq = 10;
  String reason = 'completed';
  @override
  Future<List<SessionSummary>> listSessions() async {
    if (!listed.isCompleted) listed.complete();
    return [
      SessionSummary.fromJson({
        'sessionId': 's-photos',
        'running': false,
        'blank': false,
        'agentAvailable': true,
        'updatedAt': 1794090000000,
        'projections': {'title': '整理照片'},
      }),
    ];
  }

  @override
  Future<TurnOutcome?> lastTurn(String sessionId) async => outcomeFromEvents([
    TurnEndedEvent(seq, DateTime.utc(2026, 11, 7), const {}, turn: 2, reason: TurnEndReason(reason)),
  ], title: '整理照片');
}

class _TerminalSignals {
  _TerminalSignals(this.host, this.connection, this.source);
  final CompanionSignalTestHost host;
  final HostConnection connection;
  final _TerminalSource source;
  final deliveries = <CompanionAlertDelivery>[];
  late final HostAlertTracker tracker;
  bool _closed = false;

  static Future<_TerminalSignals> open() => HttpOverrides.runWithHttpOverrides(() async {
    final host = await CompanionSignalTestHost.start();
    final client = await host.connect().timeout(const Duration(seconds: 5));
    final connection = HostConnection(client: client, isLocal: true);
    final source = _TerminalSource(client);
    final signals = _TerminalSignals(host, connection, source);
    addTearDown(signals.close);
    signals.tracker = HostAlertTracker(
      host: HostRef.local,
      source: source,
      companionConnection: connection,
      isCompanionAttached: () => true,
      onCompanionSignal: signals.deliveries.add,
      onAlert: (_) {},
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      reconcileDelay: const Duration(milliseconds: 1),
    )..start();
    await source.listed.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
    return signals;
  }, _Loopback());

  Future<void> emit(ProviderContainer container, {String reason = 'completed'}) async {
    source
      ..reason = reason
      ..seq += 1;
    final before = deliveries.length;
    await host.proof(connection.client, session: 's-photos', running: true).timeout(const Duration(seconds: 5));
    await host.proof(connection.client, session: 's-photos', running: false).timeout(const Duration(seconds: 5));
    await _until(() => deliveries.length > before);
    expect(deliveries, hasLength(before + 1));
    container.read(petEventBusProvider).companionSignal(deliveries.last);
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await tracker.dispose();
    await host.close();
  }
}

// These scenarios never ask for a directory, deadline, map, or foreground
// route. A request for one fails visibly instead of inventing a user choice.
class _TaskUi implements CompanionAgentTaskUi {
  _TaskUi(this.current, this.acceptedTasks);
  final bool Function() current;
  final List<MemoryRow> acceptedTasks;
  @override
  bool get isCurrent => current();
  @override
  bool get mapIsCurrent => current();
  @override
  CompanionAgentSelectionRoute? get onSelectionRoute => null;
  @override
  Future<String?> chooseDeadline(
    List<String> choices, {
    required bool Function() isCurrent,
    CompanionAgentSelectionRoute? onRouteChanged,
  }) => throw StateError('Unexpected deadline picker');
  @override
  Future<String?> chooseDirectory({
    required String kind,
    String? directoryHint,
    required bool Function() isCurrent,
    CompanionAgentSelectionRoute? onRouteChanged,
  }) => throw StateError('Unexpected directory picker');
  @override
  Future<MemoryRow?> chooseSavedDirectory(
    List<MemoryRow> directories, {
    required bool Function() isCurrent,
    CompanionAgentSelectionRoute? onRouteChanged,
  }) => throw StateError('Unexpected saved directory picker');
  @override
  Future<MemoryRow?> chooseDrafts({
    required CompanionMemoryStore store,
    required String hostKey,
    required DshClient? client,
    required CompanionTasksCapability? capability,
    required bool Function() isCurrent,
    CompanionAgentSelectionRoute? onRouteChanged,
    String? originalStoreId,
  }) => throw StateError('Unexpected draft picker');
  @override
  Future<({List<MemoryRow> inputs, MemoryRow outputDirectory})?> chooseReceipts({
    required CompanionMemoryStore store,
    required String hostKey,
    required DshClient? client,
    required CompanionTasksCapability? capability,
    required bool Function() isCurrent,
    CompanionAgentSelectionRoute? onRouteChanged,
    String? originalStoreId,
    List<MemoryRow>? keptInputs,
    MemoryRow? keptOutput,
  }) => throw StateError('Unexpected receipt picker');
  @override
  Future<CompanionMapSpec?> chooseMap(
    CompanionMaps maps,
    String address, {
    required bool Function() isCurrent,
    CompanionAgentSelectionRoute? onRouteChanged,
  }) => throw StateError('Unexpected map picker');
  @override
  void accepted(MemoryRow task) => acceptedTasks.add(Map<String, Object?>.from(task));
  @override
  void startForeground(List<CompanionNotesForegroundCapture> captures, {required bool Function() isCurrent}) =>
      throw StateError('Unexpected foreground task');
}

class _RoomUi implements CompanionAgentRoomUi, CompanionInitiativeRoom, CompanionFallbackUi {
  final fallbacks = <String>[];
  @override
  void continuedOnPhone(String sourceId) => fallbacks.add(sourceId);
  final failures = <({Object error, String? retry})>[];
  final commits = <String>[];
  final acceptedTasks = <MemoryRow>[];
  final controlChanges = <bool>[];
  @override
  bool mounted = true;
  @override
  bool get stageReady => false;
  @override
  String get forgottenNotice => '已忘记。';
  @override
  CompanionInitiativeRoom get initiativeRoom => this;
  @override
  CompanionInitiativeView get initiativeView => const CompanionInitiativeView(
    visible: false,
    resumed: true,
    blocked: false,
    enabled: false,
    accessible: false,
    contextKey: 'retry-port',
  );
  @override
  bool get hasInvitation => false;
  @override
  String? lastShownFollowupId;
  @override
  CompanionAgentTaskUi tasks({required bool Function() isCurrent}) => _TaskUi(isCurrent, acceptedTasks);
  @override
  void committed(String raw) => commits.add(raw);
  @override
  void failed(Object error, {String? retry}) => failures.add((error: error, retry: retry));
  @override
  void detached() => mounted = false;
  @override
  void controlChanged({required bool own}) => controlChanges.add(own);
  @override
  void connectionChanged() {}
  @override
  void widgetClearPending() {}
  @override
  void vitalsChanged(CompanionSnapshot snapshot) {}
  @override
  Future<void> greet(DateTime? lastVisit, bool Function() isCurrent) async {}
  @override
  bool presentFollowup(CompanionInitiativeDisplay display, String line) => false;
  @override
  void hideFollowup(String ticketId) {}
  @override
  bool canPresent(CompanionInitiativeTicket ticket) => false;
  @override
  void show(CompanionInitiativeDisplay display) {}
  @override
  void hide(String ticketId) {}
  @override
  void retime(String ticketId, int? expiresAtMono) {}
  @override
  void rest(CompanionInitiativeEffect intent) {}
}

class _ArrivalKeeper extends PhoneKeeper {
  _ArrivalKeeper(super.local, this.afterRead);
  final Future<void> Function() afterRead;

  @override
  Future<CompanionSnapshot?> snapshot() async {
    final value = await super.snapshot();
    await afterRead();
    return value;
  }
}

class _ArrivalUi extends _RoomUi {
  @override
  bool stageReady = false;
  int greetings = 0;
  @override
  Future<void> greet(DateTime? lastVisit, bool Function() isCurrent) async {
    if (isCurrent()) greetings++;
  }
}

class _FollowupUi extends _RoomUi {
  bool visible = false;
  bool accepts = true;
  Completer<CompanionInitiativeDisplay> presented = Completer();
  final displays = <CompanionInitiativeDisplay>[];
  final lines = <String>[];

  @override
  CompanionInitiativeView get initiativeView => CompanionInitiativeView(
    visible: visible,
    resumed: true,
    blocked: false,
    enabled: true,
    accessible: false,
    contextKey: 'followup-affinity-port',
  );

  @override
  bool canPresent(CompanionInitiativeTicket ticket) => mounted && visible && ticket.kind == CompanionPromptKind.signal;

  @override
  bool presentFollowup(CompanionInitiativeDisplay display, String line) {
    if (!showRoomLine(line)) return false;
    displays.add(display);
    lastShownFollowupId = display.ticket.id;
    presented.complete(display);
    return true;
  }

  bool showRoomLine(String line) {
    if (!mounted || !visible || !accepts) return false;
    lines.add(line);
    lastShownFollowupId = null;
    return true;
  }
}

class _AmbientUi extends _RoomUi implements CompanionAgentAmbientUi {
  final presented = <({String id, String text, String emotion, bool speak})>[];
  Completer<void>? entered;
  Completer<bool>? acknowledgement;
  @override
  bool get presentationAvailable => mounted;
  @override
  Future<bool> presentLine({required String id, required String text, required String emotion, required bool speak}) {
    presented.add((id: id, text: text, emotion: emotion, speak: speak));
    if (entered case final signal?) {
      if (!signal.isCompleted) signal.complete();
    }
    return acknowledgement?.future ?? Future.value(true);
  }

  @override
  void stopSpeech() {}
}

// A decoded screen reading waits on an actual MethodChannel future. The
// Agent/Observer/SQLite path is real; pixels, native leases and UI are ports.
class _ScreenSamplePort {
  _ScreenSamplePort({
    this.frequency = 'live', this.seriousPerHour = 0, this.seriousUsed = 0,
    this.userBusy = false, this.text = '正在看第八集。', this.elementTexts, this.appLabel, this.windowTitle, this.observedAt,
  });

  static const phone = MethodChannel('dsh/phone');
  static const states = MethodChannel('dsh/companion_screen/state');
  final noted = Completer<void>();
  final secondNoted = Completer<void>();
  final releaseNote = Completer<void>();
  final String frequency;
  final int seriousPerHour;
  String text;
  final List<String>? elementTexts;
  final String? appLabel;
  final String? windowTitle;
  int? observedAt;
  String? Function(int number) sampleId = (number) => 'screen-sample-$number';
  final reportedReasons = <String?>[];
  String sampleStatus = 'observed';
  int? lastObservedAt;
  String? silentReason;
  Map<String, Object?> visionSettings = const {};
  Map<String, Object?>? image;
  int seriousUsed;
  int seriousPermitCalls = 0;
  int finishCalls = 0;
  bool acceptFinish = true;
  bool? userBusy;
  String packageName = 'test.video';
  int probes = 0;
  String? latest;
  final sampledPackages = <String>[];
  final finished = <Map<String, Object?>>[];
  final committed = <String>{};
  bool valid = true;
  bool resident = false;
  int samples = 0;
  int notes = 0;

  Map<String, Object?> get state => {
    'enabled': true,
    'resident_active': resident,
    'generation': 1,
    'frequency': frequency,
    'serious_per_hour': seriousPerHour,
    'vision_enabled': false,
    'last_observed_at_ms': lastObservedAt,
    'last_silent_reason': silentReason,
    ...visionSettings,
  };

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') resident = args?['active'] == true;
        if (args?['op'] == 'note') {
          final note = args!;
          if (note.containsKey('reason')) {
            silentReason = note['reason'] as String?;
            reportedReasons.add(silentReason);
          }
          if (note['scene'] is String) {
            notes++;
            if (!noted.isCompleted) {
              noted.complete();
              await releaseNote.future;
            } else if (!secondNoted.isCompleted) {
              secondNoted.complete();
            }
          }
        }
        if (args?['op'] == 'permit' && args?['tier'] == 'serious') {
          seriousPermitCalls++;
          final allowed = seriousPerHour == 0 || seriousUsed < seriousPerHour;
          if (!allowed) silentReason = 'quota';
          return {...state, 'allowed': allowed};
        }
        if (args?['op'] == 'finish') {
          finishCalls++;
          final id = args?['sample_id'];
          final outcome = args?['outcome'];
          if (!acceptFinish || id != latest || id is! String || !const {'shown', 'skipped'}.contains(outcome) || !committed.add(id)) {
            return {...state, 'finished': false};
          }
          finished.add({'sample_id': id, 'outcome': outcome});
          if (outcome == 'shown') {
            silentReason = null;
            if (seriousPerHour != 0) seriousUsed++;
          }
          return {...state, 'finished': true};
        }
        return {...state, if (args?['op'] == 'permit') 'allowed': true};
      }
      if (call.method == 'companionScreenSample') {
        if (args?['probe'] == true) {
          probes++;
          return {'status': 'active', 'package_name': packageName};
        }
        if (args?['validate'] != null) {
          return {'status': valid && (args?['require_idle'] != true || userBusy == false) ? 'valid' : 'stale'};
        }
        samples++;
        if (sampleStatus != 'observed') return {'status': sampleStatus};
        latest = sampleId(samples);
        lastObservedAt = observedAt ?? DateTime.now().millisecondsSinceEpoch;
        sampledPackages.add(packageName);
        return {
          'status': 'observed',
          'sample_id': latest,
          'text': text,
          'element_texts': ?elementTexts,
          'package_name': packageName,
          'app_label': appLabel,
          'window_title': windowTitle,
          'observed_at_ms': lastObservedAt,
          'capture_method': 'tree',
          if (args?['image'] == true) 'image': ?image,
          'busy': userBusy,
        };
      }
      return null;
    });
  }

  void close() {
    if (!releaseNote.isCompleted) releaseNote.complete();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(phone, null);
    messenger.setMockMethodCallHandler(states, null);
  }
}

class _NotificationUi extends _RoomUi implements CompanionAgentNotificationUi {
  _NotificationUi(this.agent, this.enabled);
  final CompanionAgent agent;
  final bool Function() enabled;
  CompanionAgentResident? resident;
  final delivered = <({String id, String text})>[];
  final entered = Completer<void>();
  final acknowledgement = Completer<bool>();
  bool get available => mounted && resident?.active == true;

  @override
  CompanionInitiativeView get initiativeView => CompanionInitiativeView(
    visible: false,
    resumed: false,
    // Match the production notification port. Local task speech has no
    // preparation, so ordinary Agent work still blocks this recipient.
    blocked: agent.running && resident?.preparingSignalId == null,
    enabled: available && enabled(),
    accessible: false,
    notificationAvailable: available,
    contextKey: 'resident-task-port',
  );

  @override
  bool canPresent(CompanionInitiativeTicket ticket) {
    final preparing = resident?.preparingSignalId;
    return available &&
        enabled() &&
        ticket.kind == CompanionPromptKind.signal &&
        (!agent.running || (preparing != null && ticket.signalId == preparing));
  }

  @override
  Future<bool> deliverFollowup({required String id, required String text}) {
    delivered.add((id: id, text: text));
    if (!entered.isCompleted) entered.complete();
    return acknowledgement.future;
  }
}

// Only elapsed time is a port here; the Agent, visit and screen policy stay real.
class _ScreenClockAgent extends CompanionAgent {
  _ScreenClockAgent({
    required Ref ref,
    required CompanionMemoryTransport Function() memoryTransport,
    required ({HostRef host, DshClient? client})? Function() host,
    required super.mind,
    required super.client,
    super.onUsageSettled,
    this.elapsedMilliseconds,
  }) : super(ref: ref, memoryTransport: memoryTransport, host: host);

  final int Function()? elapsedMilliseconds;

  @override
  int get screenElapsedMs => elapsedMilliseconds?.call() ?? super.screenElapsedMs;
}

enum _PictureUnlock { onRetry, afterReturn, afterClose, afterQueuedClose }

class _Visit {
  _Visit(this.root, this.database, this.memory, this.replies, {_RoomUi? roomUi}) : ui = roomUi ?? _RoomUi();
  final Directory root;
  final Database database;
  final CompanionMemoryOwner memory;
  final List<http.Response> replies;
  final requests = <Map<String, Object?>>[];
  final native = <MethodCall>[];
  final settlements = <({Map<String, Object?> counts, bool partial})>[];
  final _RoomUi ui;
  ProviderContainer? _container;
  ProviderSubscription<CompanionAgent>? _keep;
  CompanionAgentAttachment? _attachment;
  ProviderContainer get container => _container!;
  CompanionAgentAttachment get attachment => _attachment!;
  late final CompanionAgent agent;
  int clockAt = _now;
  bool _closed = false;

  static Future<_Visit> open(
    List<http.Response> replies, {
    http.Response? Function(http.Request request)? auxiliary,
    Future<void> Function(Map<String, Object?> body)? beforeReply,
    _RoomUi? roomUi,
    CompanionNotices? notices,
    CompanionInitiativeClock Function()? clock,
    int Function()? memoryWallMilliseconds,
    int Function()? screenElapsedMilliseconds,
    CompanionMemoryTransport Function()? memoryTransport,
    CompanionMemoryEmbeddings? memoryEmbeddings,
    HostConnection? connection,
    Map<HostRef, HostConnection>? connections,
    String apiKey = 'controlled-test-key',
    CompanionMind? mind,
    String? memoryPath,
    CompanionSessions? sessions,
    ModelCatalog? catalog,
    List<Override> extra = const [],
  }) async {
    int now() => memoryWallMilliseconds?.call() ?? clock?.call().wallMs ?? _now;
    final root = await Directory.systemTemp.createTemp('agent-public-visit-');
    final database = memoryPath == null ? sqlite3.openInMemory() : sqlite3.open(memoryPath);
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(database, nowMilliseconds: now),
      CompanionLocal.at(root, nowMilliseconds: now),
      nowMilliseconds: now,
      embeddings: memoryEmbeddings,
    );
    final visit = _Visit(root, database, memory, replies, roomUi: roomUi);
    addTearDown(visit.close);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_reminders, (call) async {
      visit.native.add(call);
      if (call.method == 'clock') return {'utcMs': visit.clockAt, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
      if (call.method == 'capabilities') return {'executorId': 'actual-phone'};
      if (call.method == 'resolve') {
        final input = call.arguments! as Map;
        return {
          'kind': 'unique',
          'moments': [
            {
              'epochMs':
                  DateTime.parse('${input['localDate']}T${input['localTime']}Z').millisecondsSinceEpoch - 28800000,
              'offsetSeconds': 28800,
            },
          ],
        };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_widget, (_) async => true);
    // A real unconfigured worker keeps background extraction outside these
    // two explicit retry scenarios; no worker/controller subclass is installed.
    final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
    final provider = Provider<CompanionAgent>((ref) {
      final agent = _ScreenClockAgent(
        ref: ref,
        elapsedMilliseconds: screenElapsedMilliseconds,
        memoryTransport: memoryTransport ?? (() => background),
        host: () => null,
        mind: () => mind ?? CompanionMind.deepseek(apiKey: apiKey, model: _lightModel),
        onUsageSettled: (counts, {required partial}) => visit.settlements.add((counts: counts, partial: partial)),
        client: () => MockClient((request) async {
          if (auxiliary?.call(request) case final response?) return response;
          visit.requests.add(Map<String, Object?>.from(jsonDecode(request.body) as Map));
          final index = visit.requests.length - 1;
          await beforeReply?.call(visit.requests[index]);
          return index < replies.length ? replies[index] : http.Response('Unexpected extra model request', 503);
        }),
      );
      ref.onDispose(agent.dispose);
      return agent;
    });
    visit._container = ProviderContainer(
      overrides: [
        if (notices != null) ...[
          operatingSystemProvider.overrideWithValue('android'),
          companionNoticesProvider.overrideWithValue(notices),
        ],
        if (sessions != null) companionSessionsProvider.overrideWith(() => sessions),
        activeHostProvider.overrideWith(_Host.new),
        if (connections == null)
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(connection))
        else
          activeConnectionProvider.overrideWith((ref) => AsyncData(connections[ref.watch(activeHostProvider)])),
        if (catalog != null) currentModelCatalogProvider.overrideWithValue(catalog),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionInitiativeClockProvider.overrideWithValue(
          clock ?? (() => CompanionInitiativeClock(wallMs: _now, monoMs: 0, offsetMinutes: 480)),
        ),
        ...extra,
      ],
    );
    // Keep the actual Ref dependencies active, rather than only reading a
    // non-auto-disposed object whose provider listeners may be paused.
    visit._keep = visit.container.listen(provider, (_, _) {});
    visit.agent = visit.container.read(provider);
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    visit._attachment = visit.agent.attach(
      root: Future.value(root),
      character: const CompanionCharacter(name: '伙伴'),
      moves: const CompanionMoves(),
      ui: visit.ui,
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    await visit.attachment.openMemory();
    return visit;
  }

  MemoryRow get userSource => memory.store.messages().singleWhere((row) => row['role'] == 'user');
  // Observation only. Every insertion/mutation occurs through the public
  // attachment and real tools, never a direct fixture SQL write.
  MemoryRow get turn => Map<String, Object?>.from(database.select('SELECT * FROM memory_agent_turns').single);
  int calls(String method) => native.where((call) => call.method == method).length;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _attachment?.detach();
    try {
      if (_container case final container?) await memory.clearWidget(container.read(companionWidgetProvider));
    } finally {
      _keep?.close();
      _container?.dispose();
      memory.dispose();
      try {
        await root.delete(recursive: true);
      } finally {
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(_reminders, null);
        messenger.setMockMethodCallHandler(_widget, null);
      }
    }
  }
}

// The native phone channel: every step succeeds and answers with its name.
class _FakePhone {
  _FakePhone() {
    const channel = MethodChannel('dsh/phone');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case 'companionPhoneTools':
          return [
            for (final name in ['open', 'screen', 'tap'])
              {
                'name': name,
                'description': name,
                'inputSchema': {'type': 'object'},
              },
          ];
        case 'companionPhoneBegin':
          return {'decision': 'allowed-once'};
        case 'companionPhoneCall':
          steps.add(args!['name']! as String);
          callIds.add(args['callId']! as String);
          return jsonEncode({
            'result': {
              'content': [
                {'type': 'text', 'text': '${args['name']} 完成'},
              ],
            },
          });
        case 'companionPhoneEnd':
          ends.add(args!['stopped']! as bool);
          return null;
      }
      throw StateError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  final steps = <String>[];
  final callIds = <String>[];
  final ends = <bool>[];
}

// Only the Android inbox is faked. Source timestamps, person and package
// follow the channel contract while classification and delivery use the visit.
class _NoticeInbox extends FakeCompanionNotices {
  final firstJudged = Completer<void>();
  final firstSaid = Completer<void>();
  final segmentsByKey = <String, List<CompanionNoticeSegment>>{};
  @override
  Future<CompanionNoticeBatch?> takeBatch(String pkg, List<String> keys, int expected) async {
    final batch = await super.takeBatch(pkg, keys, expected);
    if (batch == null) return null;
    return CompanionNoticeBatch(
      pkg: pkg,
      appName: '聊天',
      level: batch.level,
      epoch: batch.epoch,
      consentEpoch: batch.consentEpoch,
      items: [
        for (final item in batch.items)
          (
            key: item.key,
            segments: [
              for (final segment in segmentsByKey[item.key] ?? item.segments)
                (text: segment.text, atMs: segment.atMs, personId: 'a' * 64),
            ],
          ),
      ],
    );
  }

  @override
  Future<bool> record(int epoch, {int judged = 0, int said = 0}) async {
    final recorded = await super.record(epoch, judged: judged, said: said);
    if (recorded && judged > 0 && !firstJudged.isCompleted) firstJudged.complete();
    if (recorded && said > 0 && !firstSaid.isCompleted) firstSaid.complete();
    return recorded;
  }
}

const _offer = '聊天里小石问起周末安排，要我帮你想个回复吗？';
http.Response _noticeOutput({bool remember = false, int segment = 0}) => _message(
  words: jsonEncode([
    {
      'id': 0,
      'segment': segment,
      'action': remember ? 'remember' : 'say',
      'person': '小石',
      'text': remember ? '周五有包裹要领。' : _offer,
      if (remember) ...{'topic': 'delivery', 'sensitive': false} else 'offerReply': true,
    },
  ]),
);

Future<_Visit> _shownOffer(List<http.Response> replies) async {
  SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
  final inbox = _NoticeInbox();
  addTearDown(inbox.events.close);
  final room = _FollowupUi();
  var advance = 0;
  inbox.post('a', 'b' * 64, DateTime.fromMillisecondsSinceEpoch(_now - 30000), '小石 · 周末你回家吗');
  final visit = await _Visit.open(
    [_noticeOutput(), ...replies],
    notices: inbox,
    roomUi: room,
    clock: () => CompanionInitiativeClock(wallMs: _now + advance, monoMs: advance, offsetMinutes: 480),
  );
  await inbox.firstJudged.future.timeout(const Duration(seconds: 5));
  await Future<void>.delayed(Duration.zero);
  room.visible = true;
  visit.attachment.observe(room.initiativeView);
  advance += 46000;
  visit.attachment.observe(room.initiativeView);
  await inbox.firstSaid.future.timeout(const Duration(seconds: 5));
  expect(room.lines, [_offer]);
  return visit;
}

MemoryRow _sharedMemoryTopic(_Visit visit, int at) {
  visit.attachment.updateCharacter(const CompanionCharacter(name: '伙伴'), const CompanionMoves(),
    sourceKey: 'local:shared-memory-initiative');
  final store = visit.memory.store;
  final source = store.submitMessage(id: 'shared-episode-source', sessionId: store.lightSessionId,
    text: '一起看了海边灯塔那一集。', saidAtUtc: at - 86400000, offsetMinutes: 0,
    characterId: visit.attachment.characterId);
  final turn = store.beginAgentTurn(messageId: source['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {});
  final remembered = store.applyAgentMemoryTool(turnId: turn['id']! as String, callId: 'shared-episode',
    toolName: 'remember', input: {'collection': 'our_story', 'kind': 'episode', 'text': '一起看了海边灯塔那一集。'});
  expect(remembered.applied, isTrue);
  store.closeAgentTurn(turn['id']! as String);
  return store.cards().singleWhere((card) => card['id'] == remembered.targetId);
}

CompanionAgentResident _screenStoryResident(_Visit visit, _AmbientUi ambient) {
  const character = CompanionCharacter(name: '伙伴');
  visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: companionBundledCharacterKey);
  final resident = visit.agent.retainAlwaysOn(
    root: Future.value(visit.root), character: character, moves: const CompanionMoves(),
    sourceKey: companionBundledCharacterKey, ui: ambient,
    mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
  );
  addTearDown(resident.close);
  return resident;
}

MemoryRow _rememberScreenStory(_Visit visit, String role, int serial, String words, List<String>? keywords, {int? at}) {
  final store = visit.memory.store;
  store.setScreenMemoryEnabled(true);
  final when = at ?? _now - 86400000 + serial;
  final screen = store.submitMessage(id: 'screen::story-$serial', sessionId: store.lightSessionId,
      role: 'assistant', text: words, saidAtUtc: when, offsetMinutes: 0, characterId: role);
  final reply = store.submitMessage(id: 'user::story-$serial', sessionId: store.lightSessionId,
      text: '对，我们一起聊了这段：$words', saidAtUtc: when + 1, offsetMinutes: 0, characterId: role);
  final claim = store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0,
      estimateTokens: (text) => text.length, forceTail: true)!;
  final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
  final saved = store.applyAgentMemoryTool(turnId: turn['id']! as String, callId: 'story-$serial',
      toolName: 'remember', input: {'collection': 'our_story', 'kind': 'episode', 'text': words,
        'keywords': ?keywords, 'sources': [screen['id'], reply['id']]});
  expect(saved.applied, isTrue, reason: saved.code);
  store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
  return store.cards().singleWhere((row) => row['id'] == saved.targetId);
}

List<Map> _screenStoryRequestItems(Map<String, Object?> request) {
  final blocks = <Map>[];
  void read(String text) {
    if (text.startsWith('{"type":"companion_memory"')) blocks.add(jsonDecode(text) as Map);
  }
  for (final line in (request['system'] as String).split('\n')) {
    read(line);
  }
  for (final message in (request['messages']! as List).cast<Map>()) {
    if (message['content'] case final List content) {
      for (final part in content.cast<Map>()) {
        if (part['type'] == 'text') read(part['text']! as String);
      }
    }
  }
  expect(blocks.length, lessThanOrEqualTo(1), reason: 'the same memory selection must not be sent twice');
  return blocks.isEmpty ? const [] : (blocks.single['items']! as List).cast<Map>();
}

// The public Agent and saved CompanionSessions bindings are real. Only the
// host's HTTP receipts are controlled, so a pending append can straddle a
// binding/connection change without delaying the actual presentation port.
class _ScreenSendVisit {
  _ScreenSendVisit(this.visit, this.ambient, this.writes, this.cookies);
  final _Visit visit;
  final _AmbientUi ambient;
  final List<Map<String, Object?>> writes;
  final List<String?> cookies;

  static Future<_ScreenSendVisit> open(
    Future<int> Function(String text) receipt, {
    String otherSession = 'new-screen-session',
    String? memoryPath,
  }) async {
    SharedPreferences.setMockInitialValues({
      'companion_mode': 'light',
      'companion_initiative_enabled': false,
      'companion_sessions': jsonEncode({
        'local:local': {'id': 'old-screen-session', 'full': true},
        'ssh:other-host': {'id': otherSession, 'full': true},
      }),
    });
    final writes = <Map<String, Object?>>[];
    final cookies = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'POST' && request.uri.path == '$dshGoCompanionPath/screen-lines') {
        final body = Map<String, Object?>.from(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
        writes.add(body);
        cookies.add(request.headers.value(HttpHeaders.cookieHeader));
        final status = await receipt(body['text']! as String);
        request.response
          ..statusCode = status
          ..write(jsonEncode(switch (status) {
            200 => {'ok': true},
            400 => {'error': {'code': 'companion/invalid-request'}},
            _ => {},
          }));
      } else {
        request.response
          ..statusCode = 404
          ..write('{}');
      }
      await request.response.close();
    });
    DshClient client(String name) {
      final value = DshClient(
        DshConnection(
          Uri.parse('http://127.0.0.1:${server.port}'),
          cookie: DshCookie(name: 'dsh-auth-screen', value: name, authority: '127.0.0.1:${server.port}'),
        ),
      );
      addTearDown(value.close);
      return value;
    }

    final visit = await _Visit.open(
      [],
      memoryPath: memoryPath,
      connections: {
        HostRef.local: HostConnection(client: client('old-client'), isLocal: true),
        const HostRef.ssh('other-host'): HostConnection(client: client('new-client'), isLocal: false),
      },
    );
    const character = CompanionCharacter(name: '伙伴');
    visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: companionBundledCharacterKey);
    final ambient = _AmbientUi();
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: character,
      moves: const CompanionMoves(),
      sourceKey: companionBundledCharacterKey,
      ui: ambient,
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    addTearDown(resident.close);
    await visit.container.read(companionSessionsProvider.notifier).ready;
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    return _ScreenSendVisit(visit, ambient, writes, cookies);
  }

  Future<bool> say(String text, {String? saw}) => visit.agent.presentScreenQuip(
    text: text,
    saw: saw,
    emotion: 'neutral',
    observedAtMs: _now + ambient.presented.length,
    source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
  );
}

/// The phone model picked while a test runs.
var _lightModel = companionLightModels.first;

void main() {
  test('a committed deletion clears the room while its screen source directory is locked', () async {
    final directory = Directory.systemTemp.createTempSync('room-source-cleanup-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final origins = _ContendedOrigins();
    final visit = await _Visit.open([], memoryPath: '${directory.path}/memory.sqlite',
      extra: [companionScreenOriginsProvider.overrideWithValue(origins)]);
    await origins.ready;
    final store = visit.memory.store;
    const id = '00000000-0000-4000-8000-000000000001';
    store.submitMessage(id: id, sessionId: store.lightSessionId, text: 'Forget this line.',
      saidAtUtc: _now, offsetMinutes: 0);
    final controls = visit.ui.controlChanges.length;
    final completed = origins.completed;
    final previous = FlutterError.onError;
    final reported = <FlutterErrorDetails>[];
    origins.lockNext = true;
    try {
      FlutterError.onError = reported.add;
      store.deleteMessage(id: id, expectedSourceRev: 1);
      visit.memory.changed();
    } finally {
      FlutterError.onError = previous;
    }
    expect(store.messages().where((row) => row['id'] == id), isEmpty);
    expect(reported.map((detail) => detail.exception),
      [isA<SqliteException>().having((e) => e.resultCode, 'resultCode', SqlError.SQLITE_BUSY)]);
    expect(visit.ui.controlChanges.skip(controls), [false]);
    expect(origins.completed, completed);
    visit.memory.changed();
    expect(origins.completed, completed + 1);
    expect(visit.ui.controlChanges.skip(controls), [false]);
    visit.memory.changed();
    expect(origins.completed, completed + 1);
  });

  for (final action in ['confirmed chat', 'rejected chat', 'text classifier', 'screen aside']) {
    test('a foreground $action retains its returned usage when the archive becomes read-only', () async {
      final directory = Directory.systemTemp.createTempSync('foreground-readonly-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final rejected = action == 'rejected chat';
      final classifier = action == 'text classifier';
      final aside = action == 'screen aside';
      late final _Visit visit;
      late final String requestId;
      late final String model;
      int? primaryError;
      final parent = Zone.current;
      final opened = Completer<_Visit>();
      var closing = false;
      final shutdownErrors = <SqliteException>[];
      // Riverpod reports failures from disposal to the zone where the owning
      // container was created. Keep the primary read-only failure observable.
      runZonedGuarded(() {
        _Visit.open([
          if (rejected) http.Response('busy', 429)
          else _message(words: classifier ? '{"scene":"reading"}' : '红色的船刚靠岸。'),
        ], memoryPath: path, beforeReply: (body) async {
          final sent = visit.memory.store.requests().single;
          requestId = sent['id']! as String;
          model = body['model']! as String;
          visit.database.execute('PRAGMA query_only=ON');
          try {
            visit.database.execute('UPDATE memory_requests SET state=state WHERE id=?', [requestId]);
          } on SqliteException catch (error) {
            primaryError = error.resultCode;
          }
        }).then(opened.complete, onError: opened.completeError);
      }, (error, stack) {
        if (closing && error is SqliteException && error.resultCode == SqlError.SQLITE_READONLY) {
          shutdownErrors.add(error);
        } else {
          parent.handleUncaughtError(error, stack);
        }
      });
      visit = await opened.future;
      await _screenStoryResident(visit, _AmbientUi()).openMemory();
      try {
        if (classifier) {
          await visit.agent.classifyScreen(context: {'type': 'screen_observation', 'text': '正在读第八章。'});
        } else if (aside) {
          await visit.agent.observeScreen(
            context: {'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree', 'text': '船靠岸了。'},
            isCurrentObservation: () async => true,
          );
        } else {
          await visit.agent.presentScreenQuip(
            text: '窗外有一条船。', emotion: 'calm', observedAtMs: _now,
            source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
          );
          await visit.attachment.submit('是哪条船？');
        }
      } on SqliteException catch (error) {
        expect(error.resultCode, SqlError.SQLITE_READONLY);
      } finally {
        closing = true;
        try {
          await visit.close();
        } on SqliteException catch (error) {
          expect(error.resultCode, SqlError.SQLITE_READONLY);
        }
      }
      if (!classifier && !aside) expect(shutdownErrors, isNotEmpty);
      expect(visit.requests, hasLength(1));
      expect(primaryError, SqlError.SQLITE_READONLY);
      expect(visit.settlements, hasLength(1));
      expect(visit.settlements.single.partial, rejected);
      expect(
        visit.settlements.single.counts,
        rejected ? isEmpty : {'inputTokens': 12, 'cacheReadTokens': 0, 'cacheWriteTokens': 0, 'outputTokens': 8},
      );

      final side = File('$path.screen-usage.sqlite');
      final saved = <Map<String, Object?>>[];
      if (side.existsSync()) {
        final reader = sqlite3.open(side.path, mode: OpenMode.readOnly);
        try {
          if (reader.select("SELECT name FROM sqlite_schema WHERE name='receipts' AND type='table'").isNotEmpty) {
            saved.addAll(reader.select('SELECT request_id, provider, model, raw_usage FROM receipts'));
          }
        } finally {
          reader.close();
        }
      }
      expect(saved, hasLength(1), reason: 'the physical side database must own the returned receipt before reopening');
      final receipt = saved.single;
      expect([receipt['request_id'], receipt['provider'], receipt['model']], [requestId, 'deepseek', model]);
      final raw = jsonDecode(receipt['raw_usage']! as String) as Map<String, Object?>;
      for (var opening = 0; opening < 2; opening++) {
        final fresh = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        try {
          final row = fresh.requests().single;
          expect([row['id'], row['provider'], row['model'], row['terminal'], row['raw_usage']],
              [requestId, 'deepseek', model, rejected ? 'http_error' : 'complete', raw]);
          if (rejected) {
            expect(raw['http_status'], 429);
          } else {
            expect([row['input_uncached'], row['output_tokens']], [12, 8]);
          }
        } finally {
          fresh.close();
        }
      }
    });
  }


  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': false}),
  );

  for (final classify in [false, true]) {
    test('old screen direction marks do not take the eight remembered lines (classify=$classify)', () async {
      final visit = await _Visit.open([
        _message(words: classify ? '{"scene":"reading"}' : '山坡上传来一声鸟鸣。'),
      ]);
      final resident = _screenStoryResident(visit, _AmbientUi());
      await resident.openMemory();
      final store = visit.memory.store;
      const spoken = [
        '开场时天空还是灰的。', '灯塔刚亮起来。', '湖面映出月亮。', '修船匠正把缆绳放下。',
        '桥洞里有只水鸟。', '航天员👩🏽‍🚀挥了挥手。', '白帆正在升起。', '水边下起了小雨。', '两只小船靠岸了。',
      ];
      final originals = [...spoken, for (var n = 0; n < 8; n++) '窗边第$n次亮起一盏灯。'];
      for (final (i, words) in originals.indexed) {
        expect(await visit.agent.presentScreenQuip(
          text: words, emotion: 'calm', observedAtMs: _now + i, sampleId: 'reading-$i',
          source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
        ), isTrue);
        if (i >= spoken.length) {
          final row = store.messages().singleWhere((row) => row['text'] == words);
          store.editMessage(id: row['id']! as String, expectedSourceRev: row['source_rev']! as int,
            text: i.isEven ? '[表情:开心]' : '[动作:点头]\u2060');
        }
      }
      visit.memory.changed();
      await pumpEventQueue();
      final failures = <String>[];
      final context = <String, Object?>{
        'type': 'screen_observation', 'observed_at_ms': _now, 'package_name': 'test.reader',
        'capture_method': 'tree', 'text': '月亮映在江面。',
      };
      if (classify) {
        await visit.agent.classifyScreen(context: context, onFailure: failures.add);
        expect(visit.requests, hasLength(1), reason: failures.toString());
        final messages = visit.requests.single['messages'] as List;
        final input = jsonDecode((messages.single as Map)['content'] as String) as Map;
        final recent = (input['your_recent_screen_lines'] as List).cast<Map>();
        expect(recent.map((row) => row['text']), spoken.skip(1));
      } else {
        await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true, onFailure: failures.add);
        expect(visit.requests, hasLength(1), reason: failures.toString());
        final system = visit.requests.single['system'] as String;
        expect(system, isNot(contains(spoken.first)));
        for (final words in spoken.skip(1)) {
          expect(system, contains(words));
        }
        expect(system, isNot(contains('「」（')));
      }
    });
  }

  for (final control in ['keep', 'edit', 'delete']) {
    test('a fresh owner recovers only acknowledged screen originals after a locked display ($control)', () async {
      final directory = Directory.systemTemp.createTempSync('shown-original-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final visit = await _Visit.open([], memoryPath: path);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final store = visit.memory.store, role = resident.characterId, session = store.lightSessionId;
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      final displayed = <String>[];
      var locked = false;
      Future<bool> show(String words) => visit.agent.presentScreenQuip(
        text: words, emotion: 'calm', observedAtMs: _now, sampleId: words, app: 'Paper', saw: '白鲸',
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
        onShown: (text) {
          displayed.add(text);
          if (!locked) {
            writer.execute('BEGIN IMMEDIATE');
            locked = true;
          }
        },
      );
      try {
        expect(await show('冰面上有脚印。'), isTrue);
        ambient.acknowledgement = Completer<bool>()..complete(false);
        expect(await show('未显示的猜测。'), isFalse);
        ambient.acknowledgement = null;
        expect(await show('脚印旁有一串铃铛。'), isTrue);
        expect(store.messages(), isEmpty);
        final ids = visit.memory.pendingPhoneScreenIds.toList();
        expect(ids, hasLength(2));
        writer.execute('ROLLBACK');
        locked = false;
        if (control != 'keep') {
          store.submitMessage(id: ids.first, sessionId: session, role: 'assistant', text: displayed.first,
            screenSaw: '白鲸', screenAppLabel: 'Paper', characterId: role, saidAtUtc: _now, offsetMinutes: 480);
          if (control == 'edit') {
            store.editMessage(id: ids.first, expectedSourceRev: 1, text: '这是船锚。');
          } else {
            store.deleteMessage(id: ids.first, expectedSourceRev: 1);
          }
        }
        // A new process has no reference to the original owner's pending closures.
        // Open synchronously, before the live owner's timer gets another turn.
        for (var opening = 0; opening < 2; opening++) {
          final fresh = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
          try {
            final rows = fresh.messages();
            if (control == 'delete') {
              expect(rows, isEmpty, reason: 'the deletion also advanced the captured history cutoff');
            } else {
              expect(rows.map((r) => r['id']), ids);
              expect(rows.map((r) => r['text']), [control == 'edit' ? '这是船锚。' : displayed.first, displayed.last]);
              expect(rows.map((r) => r['source_rev']), [control == 'edit' ? 2 : 1, 1]);
              expect(rows.every((r) => r['character_id'] == role && r['session_id'] == session &&
                r['role'] == 'assistant' && r['said_at_utc'] == _now && r['offset_minutes'] == 480), isTrue);
              expect([rows.last['screen_app_label'], rows.last['screen_saw']], ['Paper', '白鲸']);
            }
          } finally {
            fresh.close();
          }
        }
      } finally {
        if (locked) writer.execute('ROLLBACK');
        visit.memory.flushShownScreenLines();
      }
    });
  }

  for (final journalMode in ['healthy', 'damaged', 'primary writable first', 'journal writable first']) {
    test('a shown unbound screen line survives a read-only archive: $journalMode', () async {
      final directory = Directory.systemTemp.createTempSync('shown-readonly-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final journalPath = '$path.screen-usage.sqlite';
      final visit = await _Visit.open([], memoryPath: path);
      final resident = _screenStoryResident(visit, _AmbientUi());
      await resident.openMemory();
      final store = visit.memory.store, role = resident.characterId, session = store.lightSessionId;
      final archive = store.archiveId;
      const seed = 'screen::schema-only';
      expect(store.deferShownScreenOriginal((
        history: (id: archive, cutoff: store.archive['history_after_seq']! as int),
        id: seed, sessionId: session, characterId: role, hostKey: null,
        words: '旧样本。', saidAtUtc: _now - 1000, offsetMinutes: 480, saw: null, appLabel: null,
      )), isTrue);
      expect(store.discardShownScreenReceipt(archiveId: archive, sourceId: seed), isTrue);

      final held = journalMode.endsWith('writable first');
      final writer = held ? sqlite3.open(journalPath) : null;
      var locked = false;
      final displayed = <String>[];
      const words = '河口的红色浮标正在闪烁。';
      try {
        if (journalMode == 'damaged') {
          final journal = sqlite3.open(journalPath);
          final root = journal.select("SELECT rootpage FROM sqlite_schema WHERE name='shown_screen_lines'")
              .single['rootpage'] as int;
          final size = journal.select('PRAGMA page_size').single.values.single as int;
          journal.close();
          final file = File(journalPath).openSync(mode: FileMode.writeOnlyAppend);
          try {
            file.setPositionSync((root - 1) * size);
            file.writeByteSync(0xa5);
          } finally {
            file.closeSync();
          }
          final reader = sqlite3.open(journalPath, mode: OpenMode.readOnly);
          try {
            expect(() => reader.select('SELECT * FROM shown_screen_lines NOT INDEXED'),
                throwsA(isA<SqliteException>().having((e) => e.resultCode, 'SQLite', SqlError.SQLITE_CORRUPT)));
          } finally {
            reader.close();
          }
        }
        final shown = await visit.agent.presentScreenQuip(
          text: words, emotion: 'calm', observedAtMs: _now, sampleId: 'red-buoy', app: 'Map', saw: '入海口',
          source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
          onShown: (text) {
            displayed.add(text);
            visit.database.execute('PRAGMA query_only=ON');
            expect(() => visit.database.execute('UPDATE memory_archive SET cursor_seq=cursor_seq'),
                throwsA(isA<SqliteException>().having((e) => e.resultCode, 'SQLite', SqlError.SQLITE_READONLY)));
            if (writer != null) {
              writer.execute('BEGIN EXCLUSIVE');
              locked = true;
            }
          },
        );
        expect(shown, isTrue);
        expect(displayed, [words]);
        expect(store.messages(), isEmpty);

        if (journalMode == 'primary writable first') {
          visit.database.execute('PRAGMA query_only=OFF');
          visit.memory.flushShownScreenLines();
        } else if (journalMode == 'journal writable first') {
          writer!.execute('ROLLBACK');
          locked = false;
          visit.memory.flushShownScreenLines();
        }
      } finally {
        if (locked) writer!.execute('ROLLBACK');
        writer?.close();
        visit.database.execute('PRAGMA query_only=OFF');
        await visit.close();
      }

      final histories = <List<MemoryRow>>[];
      for (var i = 0; i < 2; i++) {
        final fresh = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        try {
          histories.add(fresh.messages());
        } finally {
          fresh.close();
        }
      }
      expect(histories.map((rows) => rows.map((row) => row['text'])), [[words], [words]]);
      final first = histories.first.single;
      expect(first['id'], startsWith('screen::'));
      expect(histories.last.single['id'], first['id']);
      expect([first['source_rev'], first['character_id'], first['session_id'], first['role'],
        first['screen_saw'], first['screen_app_label']], [1, role, session, 'assistant', '入海口', 'Map']);
    });
  }

  test('a recovered bound screen original retains its speaker and the approving Host', () async {
    final directory = Directory.systemTemp.createTempSync('shown-bound-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final visit = await _Visit.open([], memoryPath: path, sessions: _ScreenSession());
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    final store = visit.memory.store, role = resident.characterId;
    final other = store.ensureCompanionCharacter(sourceKey: 'local:another-lookout');
    final block = sqlite3.open(path);
    addTearDown(block.close);
    visit.database.execute('PRAGMA busy_timeout=0');
    try {
      expect(await visit.agent.presentScreenQuip(text: '桥右边有木船。', emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'p', model: 'm'), onShown: (_) => block.execute('BEGIN IMMEDIATE')), isTrue);
      expect(store.messages(), isEmpty);
    } finally {
      block.execute('ROLLBACK');
    }
    final fresh = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
    try {
      final row = fresh.messages().single, id = row['id']! as String;
      expect(id, startsWith('screen:bound-screen-session:'));
      expect([row['character_id'], row['session_id'], row['text']], [role, store.lightSessionId, '桥右边有木船。']);
      expect(fresh.boundScreenSourceIds(sessionId: 'bound-screen-session', characterId: other['id']! as String), isEmpty);
      expect(fresh.boundScreenSourceIds(sessionId: 'bound-screen-session', characterId: role), {id});
      expect(fresh.screenSourceHostMatches(hostKey: companionHostKey(HostRef.local), sourceIds: [id]), {id: true});
      expect(fresh.screenSourceHostMatches(hostKey: 'remote:other', sourceIds: [id]), {id: false});
    } finally {
      fresh.close();
      visit.memory.flushShownScreenLines();
    }
  });

  for (final nextAction in ['submit', 'display']) {
    test('a cold visit recovers a temporarily locked display receipt before the next $nextAction', () async {
      const original = '码头旁有一盏蓝灯。', newer = '再看一眼蓝灯。';
      final directory = Directory.systemTemp.createTempSync('cold-screen-journal-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
      final role = store.ensureCompanionCharacter(sourceKey: companionBundledCharacterKey)['id']! as String;
      final archive = store.archive, session = store.lightSessionId;
      const id = 'screen::old-blue-lamp';
      final block = sqlite3.open(path);
      block.execute('BEGIN IMMEDIATE');
      try {
        expect(store.deferShownScreenOriginal((
          history: (id: archive['id']! as String, cutoff: archive['history_after_seq']! as int),
          id: id, sessionId: session, characterId: role, hostKey: null, words: original,
          saidAtUtc: _now, offsetMinutes: 480, saw: '蓝灯', appLabel: '地图',
        )), isTrue);
      } finally {
        block.close();
        store.close();
      }
      final side = sqlite3.open('$path.screen-usage.sqlite');
      side.execute('PRAGMA journal_mode=DELETE');
      side.execute('BEGIN EXCLUSIVE');
      late final _Visit visit;
      try {
        visit = await _Visit.open([_message(words: '灯还亮着。')], memoryPath: path);
        await _screenStoryResident(visit, _AmbientUi()).openMemory();
        if (nextAction == 'submit') {
          await visit.attachment.submit(newer);
          expect(visit.ui.failures.single.error, isA<SqliteException>().having((e) => e.resultCode, 'busy', SqlError.SQLITE_BUSY));
          expect(visit.ui.failures.single.retry, newer);
          expect(visit.requests, isEmpty);
        }
        expect(visit.memory.store.messages(), isEmpty);
      } finally {
        side.close();
      }
      if (nextAction == 'submit') {
        await visit.attachment.submit(newer);
        expect(visit.attachment.error, isNull);
        expect(visit.requests, hasLength(1));
        expect(jsonEncode(visit.requests.single['messages']), contains(original));
      } else {
        expect(await visit.agent.presentScreenQuip(text: newer, emotion: 'calm', observedAtMs: _now,
          source: const ModelSelection(provider: 'p', model: 'm')), isTrue);
      }
      final rows = visit.memory.store.messages();
      expect(rows.take(2).map((r) => r['text']), [original, newer]);
      expect([rows.first['id'], rows.first['source_rev'], rows.first['character_id']], [id, 1, role]);
    });
  }

  for (final route in ['Light', 'Host']) {
    for (final control in ['keep', 'edit', 'delete']) {
      test('a cold visit restores a confirmed $route reply before asking again ($control)', () async {
        const previous = '船泊在哪里？', reply = '蓝船在桥灯右侧。', nextWords = '那盏灯是什么颜色？';
        final directory = Directory.systemTemp.createTempSync('cold-chat-reply-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/memory.sqlite';
        final store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        final role = store.ensureCompanionCharacter(sourceKey: companionBundledCharacterKey)['id']! as String;
        final session = store.lightSessionId;
        final src = store.submitMessage(id: route == 'Host' ? 'user:harbor:old' : 'user::old',
          sessionId: session, characterId: role, text: previous, saidAtUtc: _now - 1000, offsetMinutes: 0);
        final request = store.reserveRequest(category: 'chat', provider: 'test', model: 'm', inputTokens: 12, outputTokens: 8)!;
        store.markRequestSent(request);
        final revision = store.archive['control_revision']! as int;
        final saidAt = DateTime.fromMillisecondsSinceEpoch(_now - 500, isUtc: true);
        final primary = sqlite3.open(path);
        primary.execute('BEGIN IMMEDIATE');
        try {
          final queued = route == 'Light'
              ? store.deferCompletedChatReply(source: src, requestId: request, controlRevision: revision,
                  text: reply, saidAt: saidAt, provider: 'test', model: 'm', usage: {
                    'terminal': 'complete', 'input_uncached': 12, 'output_tokens': 8, 'usage_semantics': 'provider_raw',
                  })
              : store.deferConfirmedHostReply(source: src, requestId: request, controlRevision: revision,
                  text: reply, saidAt: saidAt);
          expect(queued, isTrue);
        } finally {
          primary.close();
          store.close();
        }
        final side = sqlite3.open('$path.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
        late final _Visit visit;
        try {
          visit = await _Visit.open([_message(words: '没有看清灯的颜色。')], memoryPath: path);
          await _screenStoryResident(visit, _AmbientUi()).openMemory();
          expect(visit.memory.store.messages().map((r) => r['text']), [previous]);
          if (control == 'edit') {
            visit.memory.store.editMessage(id: src['id']! as String, expectedSourceRev: 1, text: '我问的是别的船。');
          } else if (control == 'delete') {
            visit.memory.store.deleteMessage(id: src['id']! as String, expectedSourceRev: 1);
          }
        } finally {
          side.close();
        }
        // A live terminal write is already behind another genuine main-file writer.
        // Whichever drains it must recover the older journal receipt first.
        const queuedWords = '也看到岸边的锚了。';
        if (control == 'keep') {
          visit.database.execute('PRAGMA busy_timeout=0');
          final block = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
          try {
            visit.memory.finishChatWrite(() {
              visit.memory.store.submitMessage(id: 'queued-local-reply', sessionId: session, characterId: role,
                role: 'assistant', text: queuedWords, saidAtUtc: _now, offsetMinutes: 0);
            });
          } finally {
            block.close();
          }
        }
        await visit.attachment.submit(nextWords);
        expect(visit.attachment.error, isNull);
        expect(visit.requests, hasLength(1));
        final keep = control == 'keep', id = 'reply:${src['id']}:$request';
        final sent = jsonEncode(visit.requests.single['messages']);
        expect(sent.contains(reply), keep);
        final rows = visit.memory.store.messages();
        expect(rows.map((r) => r['text']), [
          if (keep) previous, if (control == 'edit') '我问的是别的船。', if (keep) reply, if (keep) queuedWords, nextWords, '没有看清灯的颜色。',
        ]);
        final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        try {
          final matching = cold.messages().where((r) => r['id'] == id);
          expect(matching.length, keep ? 1 : 0);
          if (keep) {
            final saved = matching.single;
            expect([saved['said_at_utc'], saved['offset_minutes'], saved['character_id'], saved['session_id'], saved['source_rev']],
              [saidAt.millisecondsSinceEpoch, 0, role, session, 1]);
          }
          if (route == 'Light') {
            final usage = cold.requests().singleWhere((r) => r['id'] == request);
            expect([usage['terminal'], usage['input_uncached'], usage['output_tokens']], ['complete', 12, 8]);
          }
        } finally {
          cold.close();
        }
      });
    }
  }

  for (final control in ['keep', 'edit', 'delete', 'restart', 'next input']) {
    test('a committed Host turn survives a locked projection ($control)', () => HttpOverrides.runWithHttpOverrides(() async {
      final dir = Directory.systemTemp.createTempSync('locked-host-projection-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/memory.sqlite';
      const room = 'first-screen-session', question = '岸边的灯变绿以后呢？', words = '我看见港口了。';
      final fixture = await _FirstScreenVisit.open(memoryPath: path);
      final visit = fixture.visit;
      fixture.bindings.binding = const CompanionBinding(room);
      fixture.screen(1, _now - 1000, host: room);
      visit.database.execute('PRAGMA busy_timeout=0');
      final commit = fixture.peer.releaseCommit = Completer<void>();
      fixture.peer.scriptedWords[question] = words;
      final sent = visit.attachment.submit(question).then<Object?>((_) => null, onError: (Object e) => e);
      await fixture.peer.firstPrompt.future.timeout(const Duration(seconds: 5));
      await _until(() => visit.attachment.text == words);
      final source = visit.userSource;
      final request = fixture.peer.prompts.single.requestId;
      final coldDir = Directory('${dir.path}/cold');
      final writer = sqlite3.open(path)..execute('BEGIN EXCLUSIVE');
      try {
        commit.complete();
        await _until(() => visit.container.read(chatProvider(room)).turns.any((turn) => turn.endReason?.kind == 'completed'));
        if (control == 'restart') {
          coldDir.createSync();
          for (final file in dir.listSync().whereType<File>()) {
            file.copySync('${coldDir.path}/${file.uri.pathSegments.last}');
          }
        }
      } finally {
        writer.close();
      }
      final id = source['id']! as String;
      if (control == 'edit') visit.memory.store.editMessage(id: id, expectedSourceRev: 1, text: '说的是另一座港口。');
      if (control == 'delete') visit.memory.store.deleteMessage(id: id, expectedSourceRev: 1);
      const nextInput = '你还看到了什么？';
      if (control == 'next input') {
        fixture.peer.scriptedWords[nextInput] = '两只海鸥。';
        await visit.attachment.submit(nextInput);
      }
      final result = await sent.timeout(const Duration(seconds: 5));
      visit.memory.retryChatWrites();
      final coldPath = control == 'restart' ? '${coldDir.path}/memory.sqlite' : path;
      final cold = CompanionMemoryStore(sqlite3.open(coldPath), nowMilliseconds: () => _now);
      try {
        final rows = cold.messages().where((m) => m['id'] == 'reply:$id:$request');
        expect(rows.map((r) => [r['text'], r['session_id'], r['character_id'], r['source_rev']]), [
          if (control != 'edit' && control != 'delete') ['$words\n里面有三行。', source['session_id'], source['character_id'], 1],
        ]);
        expect(result, isNull);
        if (control == 'next input') {
          final later = cold.messages().singleWhere((row) => row['text'] == nextInput);
          expect(rows.single['first_seq']! as int, lessThan(later['first_seq']! as int));
        }
        expect(fixture.peer.prompts, hasLength(control == 'next input' ? 2 : 1));
      } finally {
        cold.close();
      }
    }, _Loopback()));
  }

  for (final route in ['Light', 'Host']) {
    test('a confirmed $route terminal survives a main archive that rejects even reads', () =>
      HttpOverrides.runWithHttpOverrides(() async {
      const words = '那确实是一头鲸。', question = '船边那是鲸吗？';
      final dir = Directory.systemTemp.createTempSync('exclusive-terminal-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cold = Directory('${dir.path}/cold')..createSync();
      final path = '${dir.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      final captured = Completer<void>();
      late _Visit visit;
      late String requestId;
      late MemoryRow source;
      var held = false;
      void lockOnTerminalWrite() {
        visit.database.trace = SqliteTraceCallback((event) {
          if (!held && !captured.isCompleted && event is SqliteTraceStatement &&
              event.sql?.trim().startsWith('BEGIN') == true && visit.attachment.text.contains(words)) {
            writer.execute('BEGIN EXCLUSIVE');
            held = true;
            scheduleMicrotask(() {
              try {
                // Nothing changes the main file during this transaction. Only
                // committed files cross to a reader with no live owner callbacks.
                for (final file in dir.listSync().whereType<File>()) {
                  file.copySync('${cold.path}/${file.uri.pathSegments.last}');
                }
              } finally {
                writer.execute('ROLLBACK');
                held = false;
                captured.complete();
              }
            });
          }
          return 0;
        }, row: false, profile: false);
      }
      late Future<void> sent;
      if (route == 'Light') {
        visit = await _Visit.open([_message(words: words)], memoryPath: path, beforeReply: (_) async {
          source = visit.userSource;
          requestId = visit.memory.store.requests().single['id']! as String;
          lockOnTerminalWrite();
        });
        await _screenStoryResident(visit, _AmbientUi()).openMemory();
        visit.database.execute('PRAGMA busy_timeout=0');
        sent = visit.attachment.submit(question);
      } else {
        const room = 'first-screen-session';
        final fixture = await _FirstScreenVisit.open(memoryPath: path);
        visit = fixture.visit;
        fixture.bindings.binding = const CompanionBinding(room);
        fixture.screen(1, _now - 1000, host: room);
        visit.database.execute('PRAGMA busy_timeout=0');
        final commit = fixture.peer.releaseCommit = Completer<void>();
        fixture.peer.scriptedWords[question] = words;
        sent = visit.attachment.submit(question);
        await fixture.peer.firstPrompt.future.timeout(const Duration(seconds: 5));
        await _until(() => visit.attachment.text == words);
        source = visit.userSource;
        requestId = fixture.peer.prompts.single.requestId;
        lockOnTerminalWrite();
        commit.complete();
      }
      try {
        await captured.future.timeout(const Duration(seconds: 5));
        await sent;
        final expected = route == 'Light' ? words : '$words\n里面有三行。';
        final store = CompanionMemoryStore(sqlite3.open('${cold.path}/memory.sqlite'), nowMilliseconds: () => _now);
        try {
          final rows = store.messages().where((r) => r['id'] == 'reply:${source['id']}:$requestId');
          expect(rows.map((r) => [r['text'], r['character_id'], r['session_id'], r['source_rev']]),
            [[expected, source['character_id'], source['session_id'], 1]]);
          if (route == 'Light') {
            final receipt = store.requests().single;
            expect([receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']], ['complete', 12, 8]);
          }
        } finally {
          store.close();
        }
      } finally {
        visit.database.trace = null;
        if (held) writer.execute('ROLLBACK');
      }
    }, _Loopback()));
  }

  for (final lock in ['none', 'receipt', 'through drain', 'new owner', 'new owner with both locks']) {
    test('a reply to a shown screen line keeps the completed chat receipt (lock: $lock)', () async {
      final directory = Directory.systemTemp.createTempSync('screen-follow-up-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      final side = lock == 'new owner with both locks' ? sqlite3.open('$path.screen-usage.sqlite') : null;
      if (side != null) addTearDown(side.close);
      var locked = false;
      void unlock() {
        if (locked) {
          writer.execute('ROLLBACK');
          side?.execute('ROLLBACK');
        }
        locked = false;
      }
      late _Visit visit;
      visit = await _Visit.open([_message(words: '我也看见船头那只鲸了。')], memoryPath: path,
        beforeReply: (_) async {
          if (lock == 'none') return;
          writer.execute('BEGIN IMMEDIATE');
          side?.execute('BEGIN IMMEDIATE');
          locked = true;
          visit.database.trace = SqliteTraceCallback((event) {
            if (lock == 'receipt' && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
              scheduleMicrotask(unlock);
            }
            return 0;
          }, row: false, profile: false);
        });
      addTearDown(unlock);
      visit.database.execute('PRAGMA busy_timeout=0');
      _screenStoryResident(visit, _AmbientUi());
      expect(await visit.agent.presentScreenQuip(text: '船头那团蓝色在动。', emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model')), isTrue);
      await visit.attachment.submit('是鲸，接着说吧。');
      expect(visit.requests, hasLength(1));
      expect(visit.attachment.error, isNull);
      expect(visit.attachment.text, '我也看见船头那只鲸了。');
      if (lock.startsWith('new owner')) {
        await pumpEventQueue();
        await visit.close();
        unlock();
        final next = await _Visit.open([_message(words: '它已经游远了。')], memoryPath: path);
        _screenStoryResident(next, _AmbientUi());
        await next.attachment.submit('刚才你说的是什么？');
        expect(next.requests, hasLength(1));
        expect(jsonEncode(next.requests.single['messages']), contains('我也看见船头那只鲸了。'));
        expect(next.memory.store.messages().map((row) => row['text']), [
          '船头那团蓝色在动。', '是鲸，接着说吧。', '我也看见船头那只鲸了。', '刚才你说的是什么？', '它已经游远了。',
        ]);
        expect(next.memory.store.requests().map((row) => row['terminal']), ['complete', 'complete']);
        return;
      }
      if (lock == 'through drain') {
        expect(locked, isTrue);
        unlock();
        await _until(() => visit.memory.store.messages().length == 3);
      }
      final receipt = visit.memory.store.requests().single;
      expect([receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']], ['complete', 12, 8]);
      expect(visit.memory.store.messages().map((x) => x['text']), ['船头那团蓝色在动。', '是鲸，接着说吧。', '我也看见船头那只鲸了。']);
    });
  }

  test('a late chat write during owner disposal reaches the original archive exactly once', () async {
    final directory = Directory.systemTemp.createTempSync('chat-write-close-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final first = await _Visit.open([], memoryPath: path);
    final owner = first.memory;
    final store = owner.store;
    final hold = Completer<void>();
    owner.retainReceipt(hold.future);
    await first.close();
    var locked = true;
    var writes = 0;
    // Registered after disposal took its receipts, as a reply finishing during the exit would be.
    owner.finishChatWrite(() {
      if (locked) throw SqliteException(extendedResultCode: SqlError.SQLITE_BUSY, message: 'database is locked');
      store.submitMessage(id: 'late-chat', sessionId: store.lightSessionId, text: '潮水涨了。',
        saidAtUtc: _now, offsetMinutes: 0);
      writes++;
    });
    hold.complete();
    await pumpEventQueue();
    locked = false;
    final next = await _Visit.open([], memoryPath: path);
    expect(next.memory.retryChatWrites, returnsNormally);
    expect(next.memory.store.messages().where((row) => row['id'] == 'late-chat').single['text'], '潮水涨了。');
    expect(writes, 1);
    await next.close();
  });

  for (final locked in [false, true]) {
    for (final existing in [false, true]) {
      test('switching characters keeps the next conversation in its selected role (locked: $locked, existing: $existing)', () async {
        final directory = Directory.systemTemp.createTempSync('room-character-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/memory.sqlite';
        final visit = await _Visit.open([_message(words: '那是只雨燕。'), _message(words: '在码头见过。')], memoryPath: path);
        const oldKey = 'local:old-lookout', newKey = 'local:new-lookout';
        const oldRole = CompanionCharacter(name: '甲'), newRole = CompanionCharacter(name: '乙');
        final attachment = visit.attachment, store = visit.memory.store;
        attachment.updateCharacter(oldRole, const CompanionMoves(), sourceKey: oldKey);
        final before = attachment.characterId;
        if (existing) store.ensureCompanionCharacter(sourceKey: newKey);
        await attachment.submit('刚才灯塔边的是什么？');
        final writer = sqlite3.open(path);
        addTearDown(writer.close);
        visit.database.execute('PRAGMA busy_timeout=0');
        Object? failure;
        if (locked) writer.execute('BEGIN IMMEDIATE');
        try {
          attachment.updateCharacter(newRole, const CompanionMoves(), sourceKey: newKey);
        } on SqliteException catch (error) {
          failure = error;
        } finally {
          if (locked) writer.execute('ROLLBACK');
        }
        // In the locked case submit itself must finish the binding, before the scheduled retry.
        if (!locked) attachment.updateCharacter(newRole, const CompanionMoves(), sourceKey: newKey);
        await attachment.submit('我们在哪里见过雨燕？');
        final users = store.messages().where((row) => row['role'] == 'user').toList();
        expect(users.map((row) => row['text']), ['刚才灯塔边的是什么？', '我们在哪里见过雨燕？']);
        expect(users.first['character_id'], before);
        final role = users.last['character_id'] as String?;
        expect([failure == null, role == null ? null : store.companionCharacter(role)?['source_key']], [true, newKey]);
        expect(attachment.characterId, role);
        expect(visit.requests, hasLength(2));
      });
    }
  }

  for (final nextKey in ['local:next', null]) {
    for (final waitForRetry in [false, true]) {
      test('a role switch clears the previous widget line after exclusive contention ($nextKey, wait: $waitForRetry)', () async {
        final dir = Directory.systemTemp.createTempSync('room-role-widget-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/memory.sqlite';
        final visit = await _Visit.open([_message(words: '旧房间里有一封信。'), _message(words: '我们聊聊新话题。')],
            memoryPath: path);
        final attachment = visit.attachment, store = visit.memory.store;
        attachment.updateCharacter(const CompanionCharacter(name: '甲'), const CompanionMoves(), sourceKey: 'local:old');
        await attachment.submit('桌上放了什么？');
        final old = attachment.characterId;
        expect(old, isNotNull);
        await pumpEventQueue();
        final archive = store.archive;
        final clears = <Map<Object?, Object?>>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_widget, (call) async {
          final value = call.arguments as Map<Object?, Object?>;
          if (value.containsKey('line') && value['line'] == null) clears.add(value);
          return true;
        });
        expect(visit.database.select('PRAGMA journal_mode=DELETE').single.values.single, 'delete');
        visit.database.execute('PRAGMA busy_timeout=0');
        final writer = sqlite3.open(path);
        addTearDown(writer.close);
        writer.execute('BEGIN EXCLUSIVE');
        try {
          expect(() => store.archive, throwsA(isA<SqliteException>().having((e) => e.resultCode, 'code', SqlError.SQLITE_BUSY)));
          attachment.updateCharacter(const CompanionCharacter(name: '乙'), const CompanionMoves(), sourceKey: nextKey);
        } finally {
          writer.execute('ROLLBACK');
        }
        if (waitForRetry) await _until(() => clears.isNotEmpty);
        await attachment.submit('我们现在聊什么？');
        await pumpEventQueue();
        expect(clears.map((row) => [row['memoryArchiveId'], row['memoryControlRevision']]), [
          [archive['id'], archive['control_revision']],
        ]);
        final users = store.messages().where((row) => row['role'] == 'user').toList();
        expect(users.map((row) => row['text']), ['桌上放了什么？', '我们现在聊什么？']);
        expect(users.first['character_id'], old);
        expect(users.last['character_id'], attachment.characterId);
        if (nextKey == null) {
          expect(attachment.characterId, isNull);
        } else {
          expect(store.companionCharacter(attachment.characterId!)?['source_key'], nextKey);
        }
      });
    }
  }

  for (final nextKey in ['local:next', null]) {
    for (final publication in ['original', 'higher revision', 'later words']) {
      test('leaving during a role switch clears only the previous widget line ($nextKey, widget: $publication)', () async {
        final dir = Directory.systemTemp.createTempSync('role-widget-exit-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/memory.sqlite';
        final visit = await _Visit.open([], memoryPath: path);
        final attachment = visit.attachment;
        attachment.updateCharacter(const CompanionCharacter(name: '甲'), const CompanionMoves(), sourceKey: 'local:old');
        await attachment.openMemory();
        await pumpEventQueue();
        final archive = visit.memory.store.archive;
        final revision = archive['control_revision']! as int;
        final widget = visit.container.read(companionWidgetProvider);
        final lines = <Object?>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_widget, (call) async {
          final value = call.arguments as Map<Object?, Object?>;
          if (value.containsKey('line')) lines.add(value['line']);
          return true;
        });
        expect(await widget.update({
          'memoryArchiveId': archive['id'],
          'memoryControlRevision': publication == 'higher revision' ? revision + 1 : revision,
          'line': publication == 'higher revision' ? '新一句' : '先前一句',
          'saidAt': _now,
        }), isTrue);
        expect(visit.database.select('PRAGMA journal_mode=DELETE').single.values.single, 'delete');
        visit.database.execute('PRAGMA busy_timeout=0');
        final writer = sqlite3.open(path);
        addTearDown(writer.close);
        writer.execute('BEGIN EXCLUSIVE');
        try {
          attachment.updateCharacter(const CompanionCharacter(name: '乙'), const CompanionMoves(), sourceKey: nextKey);
          if (publication == 'later words') {
            expect(await widget.update({
              'memoryArchiveId': archive['id'],
              'memoryControlRevision': revision,
              'line': '之后才说的',
              'saidAt': _now,
            }), isTrue);
          }
          attachment.detach();
          await pumpEventQueue();
          switch (publication) {
            case 'later words':
              expect(lines.last, '之后才说的');
            case 'higher revision':
              expect(lines, ['新一句']);
            default:
              expect(lines, ['先前一句', null]);
          }
        } finally {
          writer.execute('ROLLBACK');
        }
        expect(visit.database.select("SELECT id FROM memory_characters WHERE source_key='local:next'"), isEmpty);
      });
    }
  }

  test('a character binding retry reports a full store to the room', () async {
    final directory = Directory.systemTemp.createTempSync('room-bind-full-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final visit = await _Visit.open([_message(words: '我们在这里。')], memoryPath: path);
    final writer = sqlite3.open(path);
    addTearDown(writer.close);
    final db = visit.database;
    db.execute('PRAGMA busy_timeout=0');
    db.execute('CREATE TABLE pressure(data BLOB)');
    db.execute('CREATE TEMP TRIGGER full_character BEFORE INSERT ON memory_characters '
        'BEGIN INSERT INTO pressure VALUES(zeroblob(1048576)); END');
    final pages = db.select('PRAGMA page_count').single.values.single as int;
    db.execute('PRAGMA max_page_count=${pages + 8}');

    final uncaught = <Object>[];
    late Future<Object?> arrival;
    writer.execute('BEGIN IMMEDIATE');
    try {
      runZonedGuarded(() {
        visit.attachment.updateCharacter(const CompanionCharacter(name: '乙'), const CompanionMoves(), sourceKey: 'local:full');
      }, (error, _) => uncaught.add(error));
      arrival = visit.attachment.arrive().then<Object?>((_) => null, onError: (Object error) => error);
      await pumpEventQueue();
      expect(visit.attachment.characterId, isNull);
    } finally {
      writer.execute('ROLLBACK');
    }
    await _until(() => uncaught.isNotEmpty || visit.ui.failures.isNotEmpty);
    expect(uncaught, isEmpty);
    expect(await arrival, isNull);
    expect(visit.ui.failures.single.error,
        isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_FULL));
    expect(visit.attachment.characterId, isNull);
    db.execute('DROP TRIGGER full_character');
    db.execute('PRAGMA max_page_count=2147483646');
    await visit.attachment.submit('现在能保存了吗？');
    final role = visit.attachment.characterId!;
    expect(visit.memory.store.companionCharacter(role)?['source_key'], 'local:full');
    expect(visit.userSource['character_id'], role);
  });

  for (final replacement in ['none', 'same selection', 'character', 'window', 'window during read']) {
    test('a stage arriving during a character write lock resumes for its own visit ($replacement)', () async {
      final directory = Directory.systemTemp.createTempSync('room-locked-arrival-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final ui = _ArrivalUi();
      final read = Completer<void>(), release = Completer<void>();
      var holdRead = false;
      final visit = await _Visit.open([], roomUi: ui, memoryPath: path, extra: [
        if (replacement == 'window during read')
          companionPhoneKeeperProvider.overrideWithValue((root) => _ArrivalKeeper(CompanionLocal.at(root), () async {
            if (!holdRead) return;
            if (!read.isCompleted) read.complete();
            await release.future;
          })),
      ]);
      const first = CompanionCharacter(name: '甲'), second = CompanionCharacter(name: '乙');
      const moves = CompanionMoves();
      final attachment = visit.attachment;
      attachment.updateCharacter(first, moves, sourceKey: 'local:first');
      await attachment.arrive(greet: false);
      final old = attachment.vitals!;
      final resident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root), character: second, moves: moves, sourceKey: 'local:second',
        ui: _AmbientUi(), mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      addTearDown(resident.close);
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      late Future<Object?> arrival;
      var active = attachment;
      final nextUi = _ArrivalUi();
      void replaceWindow() {
        active = visit.agent.attach(
          root: Future.value(visit.root), character: second, moves: moves, ui: nextUi,
          mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
        );
        addTearDown(active.detach);
      }
      writer.execute('BEGIN IMMEDIATE');
      try {
        attachment.updateCharacter(second, moves, sourceKey: 'local:second');
        ui.stageReady = true;
        arrival = attachment.arrive().then<Object?>((_) => null, onError: (Object error) => error);
        await pumpEventQueue();
        expect(attachment.characterId, isNull);
        expect(attachment.vitals, isNull);
        if (replacement == 'character') {
          attachment.updateCharacter(first, moves, sourceKey: 'local:third');
        } else if (replacement == 'window') {
          replaceWindow();
        }
      } finally {
        writer.execute('ROLLBACK');
      }
      if (replacement == 'window during read') {
        holdRead = true;
        try {
          final readFirst = await Future.any([
            read.future.then((_) => true),
            arrival.then((_) => false),
          ]);
          expect(readFirst, isTrue, reason: 'arrival must still be waiting for the keeper read');
          replaceWindow();
        } finally {
          release.complete();
        }
      }
      if (replacement == 'same selection') {
        active.updateCharacter(second, moves, sourceKey: 'local:second');
      }
      expect(await arrival, isNull);
      await _until(() => active.characterId != null);
      if (replacement == 'character' || replacement.startsWith('window')) {
        expect(ui.greetings, 0);
        expect(nextUi.greetings, 0);
        expect(active.vitals, isNull);
        return;
      }
      expect(ui.greetings, 1);
      final current = active.vitals!;
      expect(current.storeId, isNot(old.storeId));
      active.event('pet');
      await _until(() => active.vitals!.revision > current.revision);
      final saved = await CompanionLocal.at(Directory('${visit.root.path}/activity/${active.characterId}')).companionSnapshot();
      expect(saved.storeId, current.storeId);
      expect(saved.vitals.lastInteractionAt, isNotNull);
    });
  }

  for (final (name, glyph, remaining) in [
    ('flag crossing the limit', '🇲🇽', 1),
    ('skin tone crossing the limit', '👍🏾', 1),
    ('accent crossing the limit', 'e\u0301', 1),
    ('family crossing the limit', '👩‍👩‍👧‍👦', 4),
    ('flag fitting exactly', '🇲🇽', 2),
    ('plain text fitting exactly', '青', 1),
  ]) {
    test('the next chat quotes the displayed screen aside with a whole $name', () async {
      const opening = '你看着对方的屏幕主动说了：「';
      final prefix = '蓝' * (158 - opening.runes.length - remaining);
      final aside = '$prefix$glyph门就在旁边。';
      final replies = [_message(words: aside), _message(words: '')];
      var calls = 0;
      final visit = await _Visit.open(replies, beforeReply: (body) async {
        if (++calls == 2) {
          final events = (_context(body)['events'] as List<Object?>).cast<Map<String, Object?>>();
          final note = events.singleWhere((event) => event['kind'] == 'screen')['detail'] as String;
          replies[1] = _message(words: '刚才记录的结尾是${note.substring(opening.length + prefix.length)}');
        }
      });
      final ambient = _AmbientUi();
      await _screenStoryResident(visit, ambient).openMemory();
      expect(await visit.agent.observeScreen(
        context: {
          'type': 'screen_observation',
          'observed_at_ms': _now,
          'capture_method': 'tree',
          'text': '路标旁有一艘船。',
          'quip': '',
        },
        isCurrentObservation: () async => true,
      ), isTrue);
      expect(ambient.presented.single.text, aside);
      expect(visit.memory.store.messages().single['text'], aside);

      visit.clockAt = DateTime.now().millisecondsSinceEpoch + 1;
      await visit.attachment.submit('刚才记录的结尾是什么？');
      final retained = glyph.runes.length <= remaining ? glyph : '';
      final expected = '刚才记录的结尾是$retained…」';
      expect(calls, 2);
      expect(visit.attachment.text, expected);
      expect(visit.memory.store.messages().last['text'], expected);
    });
  }

  for (final action in ['confirmed chat', 'rejected chat', 'classifier receipt', 'classifier source', 'displayed aside']) {
    test('a changed Light model preserves the dispatched screen $action', () async {
      final dir = Directory.systemTemp.createTempSync('screen-model-change-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      final originalModel = _lightModel;
      addTearDown(() => _lightModel = originalModel);
      final classifier = action.startsWith('classifier');
      final rejected = action == 'rejected chat';
      final aside = action == 'displayed aside';
      late final _Visit visit;
      late final String requestId;
      visit = await _Visit.open([
        if (rejected) http.Response('busy', 429)
        else _message(words: classifier ? '{"scene":"reading"}' : '我看见船头的鲸了。'),
      ], memoryPath: path, beforeReply: (body) async {
        final reservation = visit.memory.store.requests().single;
        expect([body['model'], reservation['model']], [originalModel, originalModel]);
        expect(reservation['sent_at_ms'], isNotNull);
        requestId = reservation['id']! as String;
        _lightModel = companionLightModels.firstWhere((model) => model != originalModel);
        if (action != 'classifier source') writer.execute('BEGIN IMMEDIATE');
      });
      visit.database.execute('PRAGMA busy_timeout=0');
      await _screenStoryResident(visit, _AmbientUi()).openMemory();
      try {
        if (classifier) {
          final result = await visit.agent.classifyScreen(context: {'type': 'screen_observation', 'text': '正在读第八章。'});
          expect(result?.reading['scene'], 'reading');
          if (action == 'classifier source') {
            expect([result?.source.provider, result?.source.model], ['deepseek', originalModel]);
            return;
          }
        } else if (aside) {
          expect(await visit.agent.observeScreen(
            context: {'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree', 'text': '船长出海。'},
            isCurrentObservation: () async => true,
          ), isTrue);
        } else {
          expect(await visit.agent.presentScreenQuip(text: '船头那团蓝色在动。', emotion: 'calm', observedAtMs: _now,
            source: const ModelSelection(provider: 'screen-provider', model: 'screen-model')), isTrue);
          await visit.attachment.submit('你也看见了吗？');
        }
        expect(visit.requests, hasLength(1));
        expect(visit.memory.store.requests().single['raw_usage'], isNull);
        // Close the old owner while the archive is still locked, before replaying the side file.
        await visit.close();
      } finally {
        if (!writer.autocommit) writer.execute('ROLLBACK');
      }
      for (var opening = 0; opening < 2; opening++) {
        final fresh = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        try {
          final row = fresh.requests().single;
          expect([row['id'], row['provider'], row['model'], row['terminal']],
              [requestId, 'deepseek', originalModel, rejected ? 'http_error' : 'complete']);
          if (rejected) {
            expect((row['raw_usage'] as Map)['http_status'], 429);
          } else {
            expect([row['input_uncached'], row['output_tokens']], [12, 8]);
          }
          if (aside) {
            expect(fresh.messages().map((r) => r['text']), ['我看见船头的鲸了。']);
          } else if (!classifier) {
            expect(fresh.messages().map((r) => r['text']), [
              '船头那团蓝色在动。', '你也看见了吗？', if (!rejected) '我看见船头的鲸了。',
            ]);
          }
        } finally {
          fresh.close();
        }
      }
    });
  }

  for (final (who, reads, offered) in [('DeepSeek', false, true), ('Relay', false, false), ('Relay', true, true)]) {
    test('photos are offered with $who (reads images: $reads): $offered', () async {
      http.Response said(Map<String, Object?> delta, String finish) => http.Response.bytes(utf8.encode(
          'data: ${jsonEncode({'choices': [{'index': 0, 'delta': delta, 'finish_reason': finish}]})}\n\ndata: [DONE]\n\n'), 200);
      const media = MethodChannel('dsh/media');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(media, (_) async => {
        'bytes': Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]), 'width': 2, 'height': 2, 'mime_type': 'image/jpeg',
      });
      addTearDown(() => messenger.setMockMethodCallHandler(media, null));
      final relay = who == 'Relay';
      final visit = await _Visit.open([
        if (!relay) _message(words: '好看。')
        else if (!reads) said({'content': '好看。'}, 'stop')
        else ...[
          said({'tool_calls': [{'index': 0, 'id': 'look', 'function': {'name': 'photo_view', 'arguments': '{"id":"41"}'}}]}, 'tool_calls'),
          said({'content': '海边的日落'}, 'stop'),
          said({'content': '好看。'}, 'stop'),
        ],
      ], mind: relay ? CompanionMind(provider: 'custom-relay', service: 'Relay', label: 'Big', api: ProviderApi.openaiCompletions,
          baseUrl: 'https://relay.example/v1', model: 'big-1', readsImages: reads, apiKey: 'relay-key') : null,
        extra: [androidSystemFeaturesProvider.overrideWithValue(true)]);
      await visit.attachment.submit('看看我昨天拍的照片');
      expect(visit.attachment.error, isNull);
      final tools = [
        for (final tool in (visit.requests.first['tools']! as List).cast<Map>()) (tool['function'] as Map? ?? tool)['name'],
      ];
      expect(tools.contains('photo_view'), offered);
      expect(tools, containsAll(['remember', 'reminder']));
      if (!relay || !reads) return;
      // Her own model looks, then goes on with what it saw; each request has its receipt.
      expect(((visit.requests[1]['messages']! as List).last as Map)['content'], contains(containsPair('type', 'image_url')));
      expect((visit.requests[2]['messages']! as List).last, containsPair('content', contains('海边的日落')));
      expect([for (final row in visit.memory.store.requests()) (row['provider'], row['model'], row['terminal'])],
          List.filled(3, ('custom-relay', 'big-1', 'complete')));
      expect(visit.memory.store.messages().last['text'], '好看。');
    });
  }

  for (final classify in [true, false]) {
    test('the reserved screen model reaches dispatch across an observation check (classify: $classify)', () async {
      final originalModel = _lightModel;
      addTearDown(() => _lightModel = originalModel);
      final visit = await _Visit.open([_message(words: classify ? '{"scene":"reading"}' : '海面有一头鲸。')]);
      await _screenStoryResident(visit, _AmbientUi()).openMemory();
      final replacement = companionLightModels.firstWhere((model) => model != originalModel);
      late final String requestId;
      var changed = false;
      Future<bool> stillCurrent() async {
        if (!changed && visit.memory.store.requests().isNotEmpty) {
          final reserved = visit.memory.store.requests().single;
          expect(reserved['model'], originalModel);
          expect(reserved['sent_at_ms'], isNull);
          expect(visit.requests, isEmpty);
          requestId = reserved['id']! as String;
          changed = true;
          _lightModel = replacement;
        }
        return true;
      }
      final context = {'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree', 'text': '海面附近。'};
      if (classify) {
        final result = await visit.agent.classifyScreen(context: context, isCurrentObservation: stillCurrent);
        expect(result?.source.model, originalModel);
      } else {
        expect(await visit.agent.observeScreen(context: context, isCurrentObservation: stillCurrent), isTrue);
      }
      expect(changed, isTrue);
      final row = visit.memory.store.requests().single;
      expect([row['id'], row['model'], visit.requests.single['model'], (row['raw_usage'] as Map)['model']],
          [requestId, originalModel, originalModel, originalModel]);
      expect(_lightModel, replacement);
    });
  }

  test('a completed screen classification keeps its receipt across a short SQLite write lock', () async {
    final directory = Directory.systemTemp.createTempSync('screen-usage-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final writer = sqlite3.open(path);
    addTearDown(writer.close);
    var locked = false;
    void unlock() {
      if (locked) writer.execute('ROLLBACK');
      locked = false;
    }
    late _Visit visit;
    visit = await _Visit.open(
      [_message(words: '{"scene":"reading"}')],
      memoryPath: path,
      beforeReply: (_) async {
        writer.execute('BEGIN IMMEDIATE');
        locked = true;
        visit.database.trace = SqliteTraceCallback((event) {
          if (event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
            scheduleMicrotask(unlock);
          }
          return 0;
        }, row: false, profile: false);
      },
    );
    addTearDown(unlock);
    visit.database.execute('PRAGMA busy_timeout=0');
    _screenStoryResident(visit, _AmbientUi());
    final result = await visit.agent.classifyScreen(context: {'type': 'screen_observation', 'text': '正在读第八章。'});
    expect(visit.requests, hasLength(1));
    final receipt = visit.memory.store.requests().single;
    expect([receipt['state'], receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']],
        ['finished', 'complete', 12, 8]);
    expect(result?.reading['scene'], 'reading');
  });

  for (final route in ['Light', 'Host']) {
    for (final first in ['journal', 'archive']) {
      test('a confirmed $route reply survives two write locks when the $first opens first',
          () => HttpOverrides.runWithHttpOverrides(() async {
        const question = '船边的白点是什么？', words = '我看见一只水鸟。';
        final dir = Directory.systemTemp.createTempSync('dual-chat-writers-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/memory.sqlite';
        final main = sqlite3.open(path), side = sqlite3.open('$path.screen-usage.sqlite');
        addTearDown(main.close);
        addTearDown(side.close);
        final host = route == 'Host';
        final table = host ? 'confirmed_host_replies' : 'completed_chat_replies';
        side.execute(host
            ? 'CREATE TABLE $table(archive_id, source_id, request_id, source_rev, control_revision, words, said_at, offset_minutes, checksum, PRIMARY KEY(archive_id,source_id,request_id))'
            : 'CREATE TABLE $table(archive_id, request_id, source_id, source_rev, control_revision, words, said_at, offset_minutes, checksum, PRIMARY KEY(archive_id,request_id))');
        side.execute('CREATE TABLE attempts(request_id)');
        side.execute('CREATE TRIGGER count_reply BEFORE INSERT ON $table BEGIN INSERT INTO attempts VALUES(NEW.request_id); END');
        void lockBoth() {
          main.execute('BEGIN IMMEDIATE');
          side.execute('BEGIN IMMEDIATE');
        }

        late final _Visit visit;
        late final String request;
        if (host) {
          const room = 'first-screen-session';
          final fixture = await _FirstScreenVisit.open(memoryPath: path);
          visit = fixture.visit;
          fixture.bindings.binding = const CompanionBinding(room);
          fixture.screen(1, _now - 1000, host: room);
          visit.database.execute('PRAGMA busy_timeout=0');
          final commit = fixture.peer.releaseCommit = Completer<void>();
          fixture.peer.scriptedWords[question] = words;
          final sent = visit.attachment.submit(question);
          await fixture.peer.firstPrompt.future.timeout(const Duration(seconds: 5));
          await _until(() => visit.attachment.text == words);
          lockBoth();
          commit.complete();
          await sent;
          request = fixture.peer.prompts.single.requestId;
        } else {
          visit = await _Visit.open([_message(words: words)], memoryPath: path,
              beforeReply: (_) async => lockBoth());
          visit.database.execute('PRAGMA busy_timeout=0');
          await visit.attachment.submit(question);
          request = visit.memory.store.requests().single['id']! as String;
        }
        final source = visit.userSource;
        final id = "reply:${source['id']}:$request";
        final fullText = host ? '$words\n里面有三行。' : words;
        ResultSet current() => main.select('SELECT text FROM memory_messages WHERE id=?', [id]);
        ResultSet attempts() => side.select('SELECT request_id FROM attempts');
        try {
          expect(current(), isEmpty);
          expect(attempts(), isEmpty);
          (first == 'journal' ? side : main).execute('ROLLBACK');
          // The backoff itself must notice the newly writable journal, even
          // with no further lifecycle event or user input.
          if (first == 'journal') await _until(() => attempts().isNotEmpty);
          visit.memory.retryChatWrites();
          visit.memory.retryChatWrites();
          expect(attempts().map((row) => row['request_id']), first == 'journal' ? [request] : isEmpty);
          if (first == 'journal') {
            expect(current(), isEmpty);
            final saved = side.select('SELECT * FROM $table').single;
            expect([saved['words'], saved['source_id']], [fullText, source['id']]);
          } else {
            expect(current().single['text'], fullText);
          }
          // A different process would have the two committed files, but no queue callbacks.
          final cold = Directory('${dir.path}/cold')..createSync();
          for (final db in [path, '$path.screen-usage.sqlite']) {
            for (final file in [File(db), File('$db-wal')]) {
              if (file.existsSync()) file.copySync('${cold.path}/${file.uri.pathSegments.last}');
            }
          }
          final reopened = CompanionMemoryStore(sqlite3.open('${cold.path}/memory.sqlite'), nowMilliseconds: () => _now);
          try {
            final row = reopened.messages().singleWhere((row) => row['id'] == id);
            expect([row['text'], row['character_id'], row['session_id']], [fullText, source['character_id'], source['session_id']]);
          } finally {
            reopened.close();
          }
        } finally {
          if (!main.autocommit) main.execute('ROLLBACK');
          if (!side.autocommit) side.execute('ROLLBACK');
          visit.memory.retryChatWrites();
        }
        expect(current().single['text'], fullText);
        expect(attempts().length, first == 'journal' ? 1 : 0);
      }, _Loopback()));
    }
  }

  for (final (pressure, sourceChange) in [
    ('usage', 'keep'), ('reply', 'keep'), ('both', 'keep'),
    ('both', 'correct'), ('both', 'delete'), ('both and journal', 'keep'),
    ('both and journal', 'recover both'), ('both and journal', 'recover journal'), ('both and journal', 'recover archive'),
    ('read-only and journal', 'recover archive'), ('read-only and journal', 'recover journal'),
  ]) {
    final readOnly = pressure == 'read-only and journal';
    final status = readOnly ? 'becomes read-only' : 'fills';
    test('a displayed chat reopens after the archive $status ($pressure, $sourceChange)', () async {
      final room = Directory.systemTemp.createTempSync('full-displayed-chat-');
      addTearDown(() => room.deleteSync(recursive: true));
      final path = '${room.path}/memory.sqlite';
      const question = '是鲸吗？';
      const reply = '我看见灰鲸从水面露出尾巴。';
      final nextTurn = sourceChange == 'recover both';
      final archiveOnly = sourceChange == 'recover archive';
      Database? lockedJournal;
      addTearDown(() => lockedJournal?.close());
      late _Visit visit;
      visit = await _Visit.open([_message(words: reply), if (nextTurn) _message(words: '我听到了。')],
          memoryPath: path, beforeReply: (_) async {
        if (visit.requests.length > 1) return;
        final db = visit.database;
        if (readOnly) {
          db.execute('PRAGMA query_only=ON');
          expect(() => db.execute('UPDATE memory_requests SET state=state'),
              throwsA(isA<SqliteException>().having((e) => e.resultCode, 'code', SqlError.SQLITE_READONLY)));
          lockedJournal = sqlite3.open('$path.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
          return;
        }
        db.execute('CREATE TABLE pressure(data BLOB)');
        if (pressure != 'reply') {
          db.execute('CREATE TEMP TRIGGER full_usage BEFORE UPDATE OF raw_usage ON memory_requests '
              'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END');
        }
        if (pressure != 'usage') {
          db.execute('CREATE TEMP TRIGGER full_reply BEFORE INSERT ON memory_messages '
              "WHEN NEW.role='assistant' BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END");
        }
        final pages = db.select('PRAGMA page_count').single.values.single as int;
        db.execute('PRAGMA max_page_count=${pages + 8}');
        expect(() => db.execute('INSERT INTO pressure VALUES(zeroblob(4194304))'),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'code', SqlError.SQLITE_FULL)));
        if (pressure == 'both and journal') {
          lockedJournal = sqlite3.open('$path.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
        }
      });
      final visible = <String>[];
      visit.agent.addListener(() => visible.add(visit.attachment.text));
      await visit.attachment.submit(question);
      expect(visible, contains(reply));
      expect(visit.requests, hasLength(1));
      final sent = visit.memory.store.requests().single;
      final source = visit.userSource;
      final id = source['id']! as String;
      final rev = source['source_rev']! as int;
      if (sourceChange == 'correct') visit.memory.store.editMessage(id: id, expectedSourceRev: rev, text: '其实是海鸥。');
      if (sourceChange == 'delete') visit.memory.store.deleteMessage(id: id, expectedSourceRev: rev);
      if (sourceChange.startsWith('recover ')) {
        if (!archiveOnly) {
          lockedJournal?.close();
          lockedJournal = null;
        }
        if (readOnly && archiveOnly) visit.database.execute('PRAGMA query_only=OFF');
        if (!readOnly && (nextTurn || archiveOnly)) visit.database.execute('PRAGMA max_page_count=20000');
        if (!readOnly && archiveOnly) {
          visit.database.execute('DROP TRIGGER full_usage');
          visit.database.execute('DROP TRIGGER full_reply');
        }
        await visit.attachment.openMemory();
        if (archiveOnly) {
          visit.memory.retryChatWrites();
          final settled = visit.memory.store.requests().single;
          expect([settled['id'], settled['sent_at_ms'], settled['terminal'], settled['input_uncached'], settled['output_tokens']],
              [sent['id'], sent['sent_at_ms'], 'complete', 12, 8]);
          expect(settled['raw_usage'], isNotNull);
        }
        if (readOnly && !archiveOnly) {
          // Inspect the original receipt before restoring write access to the main archive.
          final side = sqlite3.open('$path.screen-usage.sqlite', mode: OpenMode.readOnly);
          try {
            final present = side.select("SELECT 1 FROM sqlite_schema WHERE name='completed_chat_replies'").isNotEmpty;
            final words = present ? side.select('SELECT words FROM completed_chat_replies WHERE request_id=?',
                [sent['id']]).map((row) => row['words']).toList() : [];
            expect(words, [reply]);
          } finally {
            side.close();
            visit.database.execute('PRAGMA query_only=OFF');
          }
        }
        if (nextTurn) {
          await visit.attachment.submit('换个话题。');
          expect(visible, contains('我听到了。'));
          expect(visit.requests, hasLength(2));
        }
      }
      await visit.close();
      lockedJournal?.close();
      lockedJournal = null;
      for (var i = 0; i < 2; i++) {
        final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        try {
          final requests = cold.requests();
          expect(requests, hasLength(nextTurn ? 2 : 1));
          final receipt = requests.singleWhere((row) => row['id'] == sent['id']);
          expect([receipt['id'], receipt['sent_at_ms']], [sent['id'], sent['sent_at_ms']]);
          final messages = cold.messages();
          if (pressure == 'both and journal' && sourceChange == 'keep') {
            expect(receipt['terminal'], isNot('complete'));
            expect([receipt['raw_usage'], receipt['input_uncached'], receipt['output_tokens']], [null, null, null]);
            expect(messages.map((row) => row['text']), [question]);
          } else {
            expect([receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']], ['complete', 12, 8]);
            if (archiveOnly) {
              // The usage can settle without taking a sequence number through the locked journal.
              expect(messages.first['text'], question);
              expect(messages.skip(1).map((row) => [row['id'], row['text']]),
                  anyOf(isEmpty, equals([['reply:$id:${sent['id']}', reply]])));
              continue;
            }
            expect(messages.map((row) => row['text']), [
              if (sourceChange == 'keep' || sourceChange.startsWith('recover ')) ...[question, reply],
              if (sourceChange == 'correct') '其实是海鸥。', if (nextTurn) ...['换个话题。', '我听到了。'],
            ]);
            if (sourceChange == 'keep' || sourceChange.startsWith('recover ')) expect(messages[1]['id'], 'reply:$id:${sent['id']}');
          }
        } finally {
          cold.close();
        }
      }
    });
  }

  for (final change in ['keep', 'correct', 'delete', 'account after words', 'lock after billing']) {
    test('a cold chat restores only a completed reply that still has its original source ($change)', () async {
      final room = Directory.systemTemp.createTempSync('completed-chat-');
      addTearDown(() => room.deleteSync(recursive: true));
      final snapshot = Directory('${room.path}/cold')..createSync();
      final path = '${room.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      var locked = false;
      void unlock() {
        if (locked) writer.execute('ROLLBACK');
        locked = false;
      }
      addTearDown(() { unlock(); writer.close(); });
      late _Visit visit;
      var captured = false;
      late String requestId;
      visit = await _Visit.open([_message(words: '我看见鲸尾了。')], memoryPath: path, beforeReply: (_) async {
        if (change == 'account after words') {
          final journal = sqlite3.open('$path.screen-usage.sqlite');
          try {
            journal.execute('CREATE TABLE completed_chat_replies(archive_id,request_id,source_id,source_rev,'
                'control_revision,words,said_at,offset_minutes,checksum,PRIMARY KEY(archive_id,request_id))');
            journal.execute('CREATE TABLE receipts(archive_id,request_id,provider,model,raw_usage,checksum,'
                'PRIMARY KEY(archive_id,request_id))');
            // A real SQLite constraint exposes the distinct writes without relying on
            // scheduling a second process in the interval between two commits.
            journal.execute("CREATE TRIGGER after_words BEFORE INSERT ON receipts WHEN NOT EXISTS("
                "SELECT 1 FROM completed_chat_replies WHERE request_id=NEW.request_id) "
                "BEGIN SELECT RAISE(ABORT,'reply has not reached the journal'); END");
          } finally {
            journal.close();
          }
        }
        if (change != 'lock after billing') {
          writer.execute('BEGIN IMMEDIATE');
          locked = true;
        }
        visit.database.trace = SqliteTraceCallback((event) {
          if (!captured && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
            if (change == 'lock after billing') {
              final billed = writer.select("SELECT 1 FROM memory_requests WHERE category='chat' AND terminal='complete' AND raw_usage IS NOT NULL");
              if (billed.isEmpty) return 0;
              writer.execute('BEGIN IMMEDIATE');
              locked = true;
            }
            captured = true;
            scheduleMicrotask(() {
              unlock();
              final source = visit.userSource;
              final id = source['id']! as String;
              final rev = source['source_rev']! as int;
              if (change == 'correct') visit.memory.store.editMessage(id: id, expectedSourceRev: rev, text: '更正，是海鸥。');
              if (change == 'delete') visit.memory.store.deleteMessage(id: id, expectedSourceRev: rev);
              requestId = visit.memory.store.requests().single['id']! as String;
              // Only the committed files cross the restart boundary. The original owner
              // cannot run another callback until this synchronous snapshot finishes.
              for (final file in room.listSync().whereType<File>()) {
                file.copySync('${snapshot.path}/${file.uri.pathSegments.last}');
              }
            });
          }
          return 0;
        }, row: false, profile: false);
      });
      visit.database.execute('PRAGMA busy_timeout=0');
      _screenStoryResident(visit, _AmbientUi());
      expect(await visit.agent.presentScreenQuip(text: '水里有道影子。', emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model')), isTrue);
      final visible = <String>[];
      visit.agent.addListener(() => visible.add(visit.attachment.text));
      await visit.attachment.submit('是鲸吗？');
      expect(captured, isTrue);
      expect(visible, contains('我看见鲸尾了。'));
      expect(visit.requests, hasLength(1));
      for (var i = 0; i < 2; i++) {
        final cold = CompanionMemoryStore(sqlite3.open('${snapshot.path}/memory.sqlite'), nowMilliseconds: () => _now);
        try {
          final words = cold.messages();
          expect(words.map((row) => row['text']), [
            '水里有道影子。', if (change == 'correct') '更正，是海鸥。', if (change != 'correct' && change != 'delete') ...['是鲸吗？', '我看见鲸尾了。'],
          ]);
          if (change == 'keep') expect(words.last['id'], 'reply:${words[1]['id']}:$requestId');
          final receipt = cold.requests().single;
          expect(receipt['id'], requestId);
          expect([receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']], ['complete', 12, 8]);
        } finally {
          cold.close();
        }
      }
      await visit.close();
      final original = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
      try {
        final receipt = original.requests().single;
        expect([receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']], ['complete', 12, 8]);
      } finally {
        original.close();
      }
    });
  }

  test('a completed screen receipt survives a write lock held until after closing its archive', () async {
    final directory = Directory.systemTemp.createTempSync('screen-receipt-reopen-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final writer = sqlite3.open(path);
    addTearDown(writer.close);
    var locked = false;
    void unlock() {
      if (locked) writer.execute('ROLLBACK');
      locked = false;
    }
    addTearDown(unlock);
    final first = await _Visit.open(
      [_message(words: '{"scene":"reading"}')],
      memoryPath: path,
      beforeReply: (_) async {
        writer.execute('BEGIN IMMEDIATE');
        locked = true;
      },
    );
    first.database.execute('PRAGMA busy_timeout=0');
    _screenStoryResident(first, _AmbientUi());
    final result = await first.agent.classifyScreen(context: {'type': 'screen_observation', 'text': '正在读第八章。'});
    expect(result?.reading['scene'], 'reading');
    final original = first.memory.store.requests().single;
    expect(original['raw_usage'], isNull);
    expect(first.requests, hasLength(1));
    await first.close();
    unlock();
    for (var i = 0; i < 2; i++) {
      final reopened = await _Visit.open([], memoryPath: path);
      final receipt = reopened.memory.store.requests().single;
      expect([receipt['id'], receipt['state'], receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']],
          [original['id'], 'finished', 'complete', 12, 8]);
      expect(receipt['sent_at_ms'], original['sent_at_ms']);
      expect((receipt['raw_usage'] as Map)['terminal'], 'complete');
      expect(reopened.requests, isEmpty);
      await reopened.close();
    }
  });

  for (final close in [false, true]) {
    test('a completed screen classification outlives a write lock held through drain (close: $close)', () async {
      final directory = Directory.systemTemp.createTempSync('screen-receipt-drain-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      var locked = false;
      void unlock() {
        if (locked) writer.execute('ROLLBACK');
        locked = false;
      }
      final first = await _Visit.open(
        [_message(words: '{"scene":"reading"}')],
        memoryPath: path,
        beforeReply: (_) async {
          writer.execute('BEGIN IMMEDIATE');
          locked = true;
        },
      );
      addTearDown(unlock);
      first.database.execute('PRAGMA busy_timeout=0');
      _screenStoryResident(first, _AmbientUi());
      final context = {'type': 'screen_observation', 'text': '正在读第八章。'};
      final result = await first.agent.classifyScreen(context: context);
      expect(result?.reading['scene'], 'reading');
      expect(first.requests, hasLength(1));
      final id = first.memory.store.requests().single['id'];
      unlock();
      if (close) {
        await first.close();
      } else {
        await first.agent.classifyScreen(context: context, isCurrentObservation: () async => false);
        expect(first.requests, hasLength(1));
      }
      final store = close ? (await _Visit.open([], memoryPath: path)).memory.store : first.memory.store;
      final receipt = store.requests().singleWhere((r) => r['id'] == id);
      expect([receipt['state'], receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']],
          ['finished', 'complete', 12, 8]);
    });
  }

  for (final heldThroughDrain in [false, true]) {
    test('shared topic retains wording usage across a write lock (held through drain: $heldThroughDrain)', () async {
      final directory = Directory.systemTemp.createTempSync('shared-topic-usage-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      var locked = false;
      void unlock() {
        if (!locked) return;
        writer.execute('ROLLBACK');
        locked = false;
      }
      SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
      var wall = _now;
      var mono = 0;
      var calls = 0;
      var ready = false;
      const words = '那集的灯塔镜头我还记得。';
      late _Visit visit;
      CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
        mind: CompanionMind.deepseek(apiKey: ready ? 'fixture' : ''),
        client: () => MockClient((_) async {
          if (++calls == 1) {
            writer.execute('BEGIN IMMEDIATE');
            locked = true;
            if (!heldThroughDrain) {
              visit.database.trace = SqliteTraceCallback((event) {
                if (event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
                  scheduleMicrotask(unlock);
                }
                return 0;
              }, row: false, profile: false);
            }
          }
          return _message(words: jsonEncode({'action': 'line', 'text': words}));
        }),
      );
      Future<_FollowupUi> open(bool initial) async {
        final ui = _FollowupUi();
        ready = false;
        visit = await _Visit.open([], roomUi: ui, memoryPath: path, memoryTransport: transport,
          clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono));
        // _Visit.open registered its cleanup. Release this writer before it closes the archive.
        addTearDown(unlock);
        visit.database.execute('PRAGMA busy_timeout=0');
        visit.memory.store.setRequestBudget(const CompanionMemoryBudget(dailyInputTokens: 2012, dailyOutputTokens: 136));
        if (initial) {
          _sharedMemoryTopic(visit, wall);
        } else {
          visit.attachment.updateCharacter(const CompanionCharacter(name: '伙伴'), const CompanionMoves(),
            sourceKey: 'local:shared-memory-initiative');
        }
        visit.memory.changed();
        await pumpEventQueue();
        ready = true;
        ui.visible = true;
        visit.attachment.observe(ui.initiativeView);
        await pumpEventQueue();
        wall += 46000;
        mono += 46000;
        visit.attachment.observe(ui.initiativeView);
        await pumpEventQueue();
        return ui;
      }

      final first = await open(true);
      expect(calls, 1);
      expect(first.lines, heldThroughDrain ? isEmpty : [words]);
      visit.database.trace = null;
      unlock();
      if (heldThroughDrain) {
        await visit.close();
        final second = await open(false);
        expect(calls, 2, reason: 'The model returned 12 input and 8 output tokens on the first visit.');
        expect(second.lines, [words]);
      }
      final receipts = visit.memory.store.requests().where((r) => r['category'] == 'followup');
      expect(receipts.map((r) => [r['state'], r['terminal'], r['input_uncached'], r['output_tokens']]),
        List.filled(calls, ['finished', 'complete', 12, 8]));
      expect(visit.database.select("SELECT state FROM memory_initiative_spends").map((r) => r['state']), ['shown']);
    });
  }

  for (final route in ['quip', 'aside']) {
    test('a screen $route with invisible text leaves the next opportunity open', () async {
      const blank = '\u200b\u200d\ufe0f\u2060';
      const words = '女航天员👩‍🚀看到了灯♥️。';
      final visit = await _Visit.open([if (route == 'aside') ...[_message(words: blank), _message(words: words)]]);
      final ui = _AmbientUi();
      final resident = _screenStoryResident(visit, ui);
      try {
        await resident.openMemory();
        Future<bool> show(String text) => route == 'quip'
            ? visit.agent.presentScreenQuip(text: text, emotion: 'calm', observedAtMs: _now,
                source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'))
            : visit.agent.observeScreen(
                context: {'type': 'screen_observation', 'observed_at_ms': _now, 'package_name': 'test.reader',
                    'capture_method': 'tree', 'text': '屏幕上有一盏灯。'},
                isCurrentObservation: () async => true,
              );
        final shown = await show(blank);
        expect((shown, ui.presented.length, visit.memory.store.messages().length), (false, 0, 0));
        expect(await show(words), isTrue);
        expect(ui.presented.map((line) => line.text), [words]);
        expect(visit.memory.store.messages().map((row) => row['text']), [words]);
      } finally {
        resident.close();
      }
    });
  }

  test('invisible text in an older archive does not displace a visible recent screen line', () async {
    final visit = await _Visit.open([]);
    final resident = _screenStoryResident(visit, _AmbientUi());
    try {
      await resident.openMemory();
      final store = visit.memory.store;
      const words = ['点亮了❤️', 'می‌خوانم', '\u200b', '\u2060'];
      for (final (i, text) in words.indexed) {
        store.submitMessage(id: 'screen::old-$i', sessionId: store.lightSessionId,
            characterId: resident.characterId, role: 'assistant', text: text, saidAtUtc: _now, offsetMinutes: 0);
      }
      expect(companionScreenLinesLately(visit.memory, resident.characterId, now: _now, limit: 2)
          .map((line) => line.text), words.take(2));
      expect(store.messages().map((row) => row['text']), words);
    } finally {
      resident.close();
    }
  });

  for (final route in ['quip', 'aside', 'full quip']) {
    for (final (shown, closeArchive) in [(true, false), (false, false), (true, true), (false, true)]) {
      test('a screen $route acknowledged after leaving its room retains the shown original: $shown, close archive: $closeArchive', () async {
        const words = '月亮从右边的山后升起来了。';
        final full = route == 'full quip';
        final directory = Directory.systemTemp.createTempSync('shown-after-leaving-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/memory.sqlite';
        final client = full ? DshClient.withCarrier(_RestartRpc()) : null;
        if (client != null) addTearDown(client.close);
        final visit = await _Visit.open([if (route == 'aside') _message(words: words)],
            memoryPath: path, connections: {if (client != null) HostRef.local: HostConnection(client: client, isLocal: true)},
            sessions: full ? _ScreenSession() : null);
        final ui = _AmbientUi()..entered = Completer<void>()..acknowledgement = Completer<bool>();
        final resident = _screenStoryResident(visit, ui);
        await resident.openMemory();
        if (full) await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
        final role = resident.characterId;
        final showing = route != 'aside'
            ? visit.agent.presentScreenQuip(text: words, emotion: 'calm', observedAtMs: _now,
                source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'))
            : visit.agent.observeScreen(
                context: {'type': 'screen_observation', 'observed_at_ms': _now, 'package_name': 'test.reader',
                    'capture_method': 'tree', 'text': '窗外的月亮。'},
                isCurrentObservation: () async => true,
              );
        await Future.any<void>([ui.entered!.future, showing.then((_) {})]);
        expect(ui.presented.single.text, words);
        visit.attachment.detach();
        resident.close();
        if (closeArchive) await visit.close();
        ui.acknowledgement!.complete(shown);
        expect(await showing, shown);
        final observed = closeArchive ? CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now) : visit.memory.store;
        if (closeArchive) addTearDown(observed.close);
        expect(observed.messages().map((row) => (row['text'], row['character_id'])), [
          if (shown) (words, role),
        ]);
        if (shown) expect(observed.messages().single['id'], startsWith(full ? 'screen:bound-screen-session:' : 'screen::'));
      });
    }
  }

  for (final route in ['quip', 'aside']) {
    test('screen $route preserves the shown words when model text contains a broken surrogate', () async {
      const modelWords = '船长\uD800看见鲸🐋\uDC00了。';
      const visibleWords = '船长�看见鲸🐋�了。';
      final visit = await _Visit.open([if (route == 'aside') _message(words: modelWords)]);
      final ambient = _AmbientUi();
      await _screenStoryResident(visit, ambient).openMemory();
      final shown = <String>[];

      final displayed = route == 'quip'
          ? await visit.agent.presentScreenQuip(
              text: CompanionScreenReading.parse({'quip': modelWords})!.quip,
              emotion: 'calm',
              observedAtMs: _now,
              source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'),
              onShown: shown.add,
            )
          : await visit.agent.observeScreen(
              context: {'type': 'screen_observation', 'observed_at_ms': _now,
                'package_name': 'test.reader', 'capture_method': 'tree', 'text': '船长准备出航。'},
              isCurrentObservation: () async => true,
              onShown: shown.add,
            );
      expect(displayed, isTrue);
      expect(ambient.presented.single.text, visibleWords);
      expect(shown, [visibleWords]);
      expect(visit.memory.store.messages().single['text'], visibleWords);
    });
  }

  for (final scenario in [
    (custom: false, thought: '这个结尾又开始吊胃口了。'),
    (custom: true, thought: '这个结尾又开始吊胃口了。'),
    (custom: false, thought: ''),
    (custom: true, thought: ''),
  ]) {
    final custom = scenario.custom, thought = scenario.thought;
    test('screen aside uses her own passing thought without a service request: custom=$custom, draft=$thought', () async {
      const spoken = '才看到关键处就没了，这集真会卡。';
      final visit = await _Visit.open([_message(words: spoken), _message(words: '好，接着聊。')]);
      const character = CompanionCharacter(name: '伙伴');
      final moves = custom ? const CompanionMoves(motions: [
        CompanionMove(kind: CompanionMoveKind.motion, raw: 'lean', label: '探头', ai: true),
      ]) : const CompanionMoves();
      visit.attachment.updateCharacter(character, moves, sourceKey: companionBundledCharacterKey);
      await visit.container.read(companionPersonaProvider.notifier).ready;
      if (custom) {
        await visit.container.read(companionPersonaProvider.notifier).set(
          const CompanionPersonaSettings(custom: '你喜欢慢慢看纪录片。', callMe: '阿岚'),
        );
      }
      final ambient = _AmbientUi();
      final resident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root), character: character, moves: moves,
        sourceKey: companionBundledCharacterKey, ui: ambient,
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      addTearDown(resident.close);
      final context = <String, Object?>{
        'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree',
        'text': '第八集，未完待续。', 'quip': thought, 'emotion': 'neutral',
      };
      expect(await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true), isTrue);
      final request = visit.requests.single;
      final system = request['system']! as String;
      expect(system, isNot(contains('对方想让你看手机、看相册或办事，请对方直接跟你说一声')));
      expect(system, isNot(contains('先办本轮明确请求')));
      expect(system, contains('表情和动作'));
      expect(system, contains('companion_memory'));
      expect(system.split('\n').map((line) => line.trim()), isNot(contains('null')));
      if (custom) {
        expect(system, contains('你喜欢慢慢看纪录片。'));
        expect(system, contains('称呼对方为「阿岚」'));
        expect(system, contains('[动作:探头]'));
      }
      final messages = (request['messages']! as List).cast<Map>();
      final last = (messages.last['content']! as List).cast<Map>();
      expect(last.where((block) => block['type'] == 'text').map((block) => block['text']), contains(
        thought.isEmpty
            ? '（你瞄了一眼对方的屏幕，画面在 companion_context 里；像朋友那样随口说一两句。）'
            : '（你瞄了一眼对方的屏幕，画面在 companion_context 里；你刚冒出的念头是「$thought」，可用可改。像朋友那样随口说一两句。）',
      ));
      expect(request.containsKey('tools'), isFalse);
      expect(_context(request)['screenObservation'], context);
      expect(ambient.presented.single.text, spoken);
      expect(visit.memory.store.messages().single['text'], spoken,
          reason: 'the synthetic aside direction is not saved as a real user message');
      await visit.attachment.submit('你说的那个结尾，我们接着聊。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests.last['system'], contains('先办本轮明确请求'),
          reason: 'an actual user turn keeps its ordinary request guidance');
    });
  }

  for (final change in ['edit', 'delete', 'keep']) {
    test('next chat follows a displayed screen line after $change', () async {
      const shown = '红鲸用尾巴拍了一下水面。';
      const corrected = '看清了，是蓝色海豚。';
      final visit = await _Visit.open([_message(words: '我们接着看。')]);
      final ambient = _AmbientUi();
      await _screenStoryResident(visit, ambient).openMemory();
      expect(await visit.agent.presentScreenQuip(
        text: shown, emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
      ), isTrue);
      expect(ambient.presented.single.text, shown);
      final store = visit.memory.store;
      final row = store.messages().single;
      final id = row['id']! as String;
      final rev = row['source_rev']! as int;
      if (change == 'edit') store.editMessage(id: id, expectedSourceRev: rev, text: corrected);
      if (change == 'delete') store.deleteMessage(id: id, expectedSourceRev: rev);
      visit.clockAt = DateTime.now().millisecondsSinceEpoch + 1;
      await visit.attachment.submit('刚才你说的是什么？');
      final body = visit.requests.single;
      final words = jsonEncode(body);
      expect(words, change == 'keep' ? contains(shown) : isNot(contains(shown)));
      if (change == 'edit') expect(words, contains(corrected));
      if (change == 'keep') {
        expect((_context(body)['events']! as List).single, containsPair('id', id));
      }
      expect(visit.attachment.text, '我们接着看。');
    });
  }

  for (final keepsQuip in [true, false]) {
    test('a screen aside saves only the detail associated with its shown words: keepsQuip=$keepsQuip', () async {
      const quip = '蓝灯塔亮起来了。';
      const detail = '蓝灯塔顶';
      final spoken = keepsQuip ? quip : '船长换上了那件红雨衣。';
      final visit = await _Visit.open([_message(words: spoken), _message(words: '我记得。')],
        clock: () => CompanionInitiativeClock(wallMs: DateTime.now().millisecondsSinceEpoch, monoMs: 0, offsetMinutes: 480));
      final ambient = _AmbientUi();
      await _screenStoryResident(visit, ambient).openMemory();
      final current = await visit.agent.observeScreen(context: {
        'type': 'screen_observation', 'observed_at_ms': _now, 'package_name': 'test.video', 'app_label': '影院',
        'capture_method': 'tree', 'text': '蓝灯塔与船长出现。', 'quip': quip, 'saw': detail,
      }, isCurrentObservation: () async => true);
      expect(current, isTrue);
      expect(_context(visit.requests.single)['screenObservation'], containsPair('saw', detail));
      expect(ambient.presented.single.text, spoken);
      final saved = visit.memory.store.messages().single;
      expect(saved['text'], spoken);
      expect(saved['screen_saw'], keepsQuip ? detail : null);
      expect(saved['screen_app_label'], '影院');
      visit.clockAt = DateTime.now().millisecondsSinceEpoch;
      await visit.attachment.submit('刚才你说的是什么？');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(2));
      final history = jsonEncode(visit.requests.last['messages']);
      expect(history, contains(spoken));
      expect(history.contains(detail), keepsQuip);
    });
  }

  test('a corrected clock ages previously shown speech after a later conversation and a cold open', () async {
    final dir = await Directory.systemTemp.createTemp('screen-history-clock-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/memory.sqlite';
    const oldLine = '紫藤绕过石桥了。';
    const newLine = '白鲸跃过了小船。';
    var wall = _now + const Duration(days: 3).inMilliseconds;
    var elapsed = 100000;
    CompanionInitiativeClock clock() => CompanionInitiativeClock(wallMs: wall, monoMs: elapsed, offsetMinutes: 480);
    final visit = await _Visit.open([_message(words: '我看到了。')], memoryPath: path, clock: clock);
    final room = _screenStoryResident(visit, _AmbientUi());
    await room.openMemory();
    Future<bool> show(String words) => visit.agent.presentScreenQuip(text: words, emotion: 'calm', observedAtMs: wall,
        source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'));
    expect(await show(oldLine), isTrue);
    wall = _now;
    elapsed += 1000;
    visit.clockAt = wall;
    await visit.attachment.submit('我也看到那座石桥了。');
    expect(visit.attachment.error, isNull);
    wall += const Duration(minutes: 29).inMilliseconds;
    elapsed += const Duration(minutes: 29).inMilliseconds;
    expect(visit.agent.screenLineRepeats(oldLine), isTrue);
    final during = companionScreenLinesLately(visit.memory, room.characterId, now: wall);
    final ages = companionScreenLinesInput(during, now: wall);
    expect(ages.singleWhere((row) => row['text'] == oldLine)['minutes_ago'], 29);
    visit.replies.add(_message(words: jsonEncode({
      'scene': 'reading', 'mood': 'calm', 'salience': 0.3, 'busy': false, 'quip': '', 'emotion': 'neutral',
    })));
    expect(await visit.agent.classifyScreen(context: {
      'type': 'screen_observation', 'observed_at_ms': wall, 'package_name': 'example.reader',
      'capture_method': 'tree', 'text': '今天河边的故事。',
    }), isNotNull);
    final message = (visit.requests.last['messages']! as List).single as Map;
    final input = jsonDecode(message['content']! as String) as Map;
    for (final field in ['recent_conversation', 'your_recent_screen_lines']) {
      final history = (input[field]! as List).cast<Map>();
      expect(history.singleWhere((row) => row['text'] == oldLine)['minutes_ago'], 29, reason: field);
    }
    expect(await show(newLine), isTrue);
    room.close();
    await visit.close();
    wall += const Duration(minutes: 2).inMilliseconds;
    elapsed += const Duration(minutes: 2).inMilliseconds;
    final cold = await _Visit.open([], memoryPath: path, clock: clock);
    final again = _screenStoryResident(cold, _AmbientUi());
    await again.openMemory();
    addTearDown(() async { again.close(); await cold.close(); });
    final shown = cold.memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:'));
    expect(shown.map((row) => row['text']), [oldLine, newLine]);
    expect(shown.first['said_at_utc'], _now + const Duration(days: 3).inMilliseconds);
    final recent = companionScreenLinesLately(cold.memory, again.characterId, now: wall);
    expect([cold.agent.screenLineRepeats(oldLine), cold.agent.screenLineRepeats(newLine)], [false, true]);
    expect(recent.map((row) => row.text), [newLine]);
    wall = _now + const Duration(days: 3, minutes: 1).inMilliseconds;
    expect(cold.agent.screenLineRepeats(oldLine), isFalse);
  });

  test('a corrected clock ages previously shown speech only in the recorded Host conversation', () async {
    final visit = await _Visit.open([]);
    addTearDown(visit.close);
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    addTearDown(resident.close);
    final store = visit.memory.store;
    final session = store.lightSessionId;
    final role = resident.characterId!;
    final ahead = _now + const Duration(days: 3).inMilliseconds;
    void add(String id, String? host, String speaker, String words, int when) => store.submitMessage(
      id: id, sourceHostKey: host, sessionId: session, characterId: role,
      role: speaker, text: words, saidAtUtc: when, offsetMinutes: 0,
    );
    add('screen:room:x:a', 'host-A', 'assistant', '海鸥展翅。', ahead);
    add('screen:room:x:b', 'host-B', 'assistant', '小船靠岸。', ahead);
    add('screen:room:x:legacy', null, 'assistant', '帆影渐远。', ahead);
    add('user:room:x:reply', 'host-B', 'user', '靠岸了。', _now);
    add('user:elsewhere:reply', 'host-A', 'user', '另一间房。', _now);
    add('assistant:delayed', 'host-A', 'assistant', '先前的回复。', _now);
    final recent = companionScreenLinesLately(visit.memory, role, now: _now + 31 * 60000);
    expect(recent.map((row) => row.text), ['海鸥展翅。', '帆影渐远。']);
    add('user:room:x:later', 'host-A', 'user', '我也见到了。', _now);
    expect(companionScreenLinesLately(visit.memory, role, now: _now + 31 * 60000).map((row) => row.text),
        ['帆影渐远。']);
  });

  test('an aside checks the full recent window while its model sees eight screen lines', () async {
    const repeated = '紫藤绕过石桥了。';
    final visit = await _Visit.open([_message(words: repeated)]);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    final store = visit.memory.store;
    final words = [repeated, for (var i = 0; i < 8; i++) '画面中第$i处新变化。'];
    for (var i = 0; i < words.length; i++) {
      store.submitMessage(id: 'screen::aside-window-$i', sessionId: store.lightSessionId,
        characterId: resident.characterId, role: 'assistant', text: words[i],
        saidAtUtc: _now - 60000 + i, offsetMinutes: 480);
    }
    final before = store.messages();
    expect(await visit.agent.observeScreen(context: {
      'type': 'screen_observation', 'observed_at_ms': _now,
      'package_name': 'test.reader', 'capture_method': 'tree', 'text': '石桥边的这一页。',
    }, isCurrentObservation: () async => true), isFalse);
    expect(visit.requests, hasLength(1));
    final system = visit.requests.single['system']! as String;
    expect(system, isNot(contains(repeated)), reason: 'the model prompt remains bounded to eight lines');
    for (final text in words.skip(1)) {
      expect(system, contains(text));
    }
    expect(ambient.presented, isEmpty, reason: 'the ninth recent line is still a duplicate at presentation');
    expect(store.messages(), before, reason: 'a suppressed duplicate creates no new saved speech');
  });


  for (final (scenario, hour) in [('offset transition', 3), ('unavailable elapsed clock', 10), ('zone change', 11)]) {
    test('periodic organization uses the local day at claim after $scenario', () async {
      // At 03:00 UTC Santiago repeats 23:00. At 10:00 UTC Kiritimati begins April 6.
      final claimed = DateTime.utc(2026, 4, 5, hour, 0, 0, 100).toLocal();
      var wall = claimed.subtract(const Duration(milliseconds: 200));
      // At 11:00 UTC either UTC+14 or UTC has a different date from this runner.
      final beforeOffset = scenario == 'zone change'
          ? (claimed.day == 5 ? 840 : 0)
          : wall.timeZoneOffset.inMinutes;
      var armed = false;
      final inputs = <Map>[];
      CompanionLightMemoryTransport route() => CompanionLightMemoryTransport(mind: CompanionMind.deepseek(apiKey: armed ? 'test' : ''), client: () => MockClient((r) async {
        final body = jsonDecode(r.body) as Map;
        inputs.add(jsonDecode(((body['messages'] as List).first as Map)['content'] as String) as Map);
        return _message(words: 'Done.');
      }));
      late void Function() tick;
      final visit = await runZoned(() => _Visit.open([], roomUi: _FollowupUi()..visible = true,
        memoryWallMilliseconds: () => wall.millisecondsSinceEpoch,
        clock: () => scenario != 'unavailable elapsed clock'
            ? CompanionInitiativeClock(wallMs: wall.millisecondsSinceEpoch, monoMs: 100,
                offsetMinutes: wall == claimed ? wall.timeZoneOffset.inMinutes : beforeOffset)
            : const CompanionInitiativeClock(wallMs: 0, monoMs: -1),
        memoryTransport: () {
          if (armed) wall = claimed;
          return route();
        },
      ), zoneSpecification: ZoneSpecification(createPeriodicTimer: (self, parent, zone, duration, callback) {
        final timer = parent.createPeriodicTimer(zone, duration, callback);
        if (duration == const Duration(minutes: 1)) tick = () => callback(timer);
        return timer;
      }));
      await pumpEventQueue();
      final store = visit.memory.store;
      for (final age in [2, 1, 0]) {
        final when = DateTime(claimed.year, claimed.month, claimed.day - age);
        store.submitMessage(id: 'day-$age', sessionId: store.lightSessionId, text: 'day $age',
            saidAtUtc: when.millisecondsSinceEpoch, offsetMinutes: when.timeZoneOffset.inMinutes);
      }
      final done = Completer<void>();
      visit.memory.maintenanceWork.addListener(() {
        if (!done.isCompleted) done.complete();
      });
      armed = true;
      tick();
      await done.future;
      final yesterday = DateTime.utc(claimed.year, claimed.month, claimed.day - 1);
      expect(inputs, hasLength(1));
      expect(inputs.single['local_day'], yesterday.toIso8601String().substring(0, 10));
      expect(inputs.single['zone_id'], 'offset:${claimed.timeZoneOffset.inMinutes}');
      expect((inputs.single['sources'] as List).map((s) => (s as Map)['id']), ['day-1']);
      expect(store.requests().single['sent_at_ms'], claimed.millisecondsSinceEpoch);
    });
  }

  group('screen wall time', () {
    final east = tz.Location('ACST', const [], const [], const [
      tz.TimeZone(Duration(hours: 9, minutes: 30), isDst: false, abbreviation: 'ACST'),
    ]);
    final fallback = tz.TZDateTime.from(DateTime.utc(2031, 4, 5, 6, 45), east);
    final native = DateTime.utc(2027, 11, 6, 23, 30);
    for (final sample in [
      (mono: -1, offset: 570, local: '2031-04-05T16:15+09:30'),
      (mono: 17, offset: 345, local: '2027-11-07T05:15+05:45'),
      (mono: 17, offset: -240, local: '2027-11-06T19:30-04:00'),
    ]) {
      for (final classify in [true, false]) {
        test('uses the speech instant for ${classify ? 'a glance' : 'an aside'} ${sample.local}', () async {
          await clocks.withClock(clocks.Clock.fixed(fallback), () async {
            final at = (sample.mono < 0 ? fallback : native).millisecondsSinceEpoch;
            final visit = await _Visit.open([
              _message(words: classify ? jsonEncode({'scene': 'reading', 'quip': '这页的纸船折好了。'}) : '海边的画重新挂好了。'),
            ], clock: () => CompanionInitiativeClock(
              wallMs: sample.mono < 0 ? 0 : native.millisecondsSinceEpoch,
              monoMs: sample.mono, offsetMinutes: sample.mono < 0 ? 0 : sample.offset,
            ));
            final resident = _screenStoryResident(visit, _AmbientUi());
            await resident.openMemory();
            final store = visit.memory.store;
            const recent = '那只纸鹤刚飞过屋檐。';
            const old = '钟楼上的风铃响了。';
            for (final (id, words, minutes) in [('recent', recent, 7), ('old', old, 31)]) {
              store.submitMessage(id: 'screen::$id', sessionId: store.lightSessionId, characterId: resident.characterId,
                role: 'assistant', text: words, saidAtUtc: at - minutes * 60000, offsetMinutes: sample.offset);
            }
            const observation = {'type': 'screen_observation', 'observed_at_ms': 42,
              'package_name': 'test.reader', 'capture_method': 'tree', 'text': '画面上有纸船。'};
            if (classify) {
              final thought = await visit.agent.classifyScreen(context: observation);
              expect(thought, isNotNull);
              expect(await visit.agent.presentScreenQuip(text: '这页的纸船折好了。', emotion: 'calm',
                observedAtMs: 42, source: thought!.source), isTrue);
            } else {
              expect(await visit.agent.observeScreen(context: observation, isCurrentObservation: () async => true), isTrue);
            }
            final body = visit.requests.single;
            final system = body['system']! as String;
            final said = store.messages().last;
            final String requestTime;
            final bool recentWasSevenMinutesAgo;
            if (classify) {
              final clockLine = jsonDecode(system.split('\n').last) as Map;
              requestTime = (clockLine['local_time'] as String).split(' 星期').first;
              final message = (body['messages']! as List).single as Map;
              final input = jsonDecode(message['content']! as String) as Map;
              final lines = (input['your_recent_screen_lines']! as List).cast<Map>();
              recentWasSevenMinutesAgo = lines.any((line) => line['text'] == recent && line['minutes_ago'] == 7);
            } else {
              requestTime = _context(body)['localTime'] as String;
              recentWasSevenMinutesAgo = system.contains('"text":"$recent","minutes_ago":7');
            }
            expect({
              'saved': (said['said_at_utc'], said['offset_minutes']),
              'repeats': [visit.agent.screenLineRepeats(recent), visit.agent.screenLineRepeats(old)],
              'request time': requestTime,
              'request age': recentWasSevenMinutesAgo,
            }, {
              'saved': (at, sample.offset),
              'repeats': [true, false],
              'request time': sample.local,
              'request age': true,
            });
          });
        });
      }
    }
  });

  test('screen repeat checks use thirty minutes of saved speech before any count or scope cut', () async {
    var at = _now;
    final visit = await _Visit.open([], clock: () =>
        CompanionInitiativeClock(wallMs: at, monoMs: at - _now, offsetMinutes: 480));
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    final store = visit.memory.store;
    final role = resident.characterId!;
    final other = store.ensureCompanionCharacter(sourceKey: 'local:repeat-other')['id']! as String;
    void say(String id, String text, int when, {
      String? asRole, String? session, String scope = 'real', String speaker = 'assistant',
    }) {
      store.submitMessage(id: 'screen::$id', sessionId: session ?? store.lightSessionId,
        characterId: asRole ?? role, role: speaker, scope: scope,
        text: text, saidAtUtc: when, offsetMinutes: 480);
    }
    const first = '紫藤绕过石桥了。';
    say('boundary', first, _now - 30 * 60000);
    for (var i = 0; i < 24; i++) {
      say('recent-$i', '画面中第$i处新变化。', _now - 60000 + i);
    }
    // These are inserted later, but their original speech is already old.
    // Time and identity must be applied before the old eight-line allowance.
    for (var i = 0; i < 10; i++) {
      say('expired-$i', '旧钟声响过第$i遍。', _now - 30 * 60000 - 1);
    }
    say('other-role', '北岸的小船回来了。', _now, asRole: other);
    say('other-phone', '山顶的云散开了。', _now, session: 'light:other-repeat');
    say('story', '城堡的大门打开了。', _now, scope: 'story');
    say('user', '南边的书店亮灯了。', _now, speaker: 'user');
    say('future', '走廊的猫伸了个懒腰。', _now + 3000);

    expect(visit.agent.screenLineRepeats(first), isTrue,
      reason: 'a recent line survives both newer speech and late insertion of expired rows');
    expect(visit.agent.screenLineRepeats('旧钟声响过第9遍。'), isFalse);
    for (final text in ['北岸的小船回来了。', '山顶的云散开了。', '城堡的大门打开了。', '南边的书店亮灯了。']) {
      expect(visit.agent.screenLineRepeats(text), isFalse, reason: text);
    }
    expect(visit.agent.screenLineRepeats('走廊的猫伸了个懒腰。'), isTrue,
      reason: 'a small backward wall-clock adjustment keeps recent speech usable');
    at++;
    expect(visit.agent.screenLineRepeats(first), isFalse, reason: 'the exact boundary expires without another line');
    expect(visit.agent.screenLineRepeats('画面中第23处新变化。'), isTrue);
    at = _now + 30 * 60000 + 3001;
    expect(visit.agent.screenLineRepeats('画面中第23处新变化。'), isFalse);
    expect(visit.agent.screenLineRepeats('走廊的猫伸了个懒腰。'), isFalse);
    expect(visit.requests, isEmpty, reason: 'local repetition checks do not call a model');
  });

  for (final valid in <bool?>[false, true, null]) {
    test('a text-only screen sample is checked before the model request (valid=$valid)', () async {
      final visit = await _Visit.open([_message(words: '{"scene":"reading"}')]);
      _screenStoryResident(visit, _AmbientUi());
      final reading = await visit.agent.classifyScreen(
        context: {'type': 'screen_observation', 'text': '正在读第八章。'},
        isCurrentObservation: valid == null ? null : () async => valid,
      );
      final sent = valid != false;
      expect(reading?.reading['scene'], sent ? 'reading' : null);
      expect(visit.requests.length, sent ? 1 : 0);
      expect(visit.memory.store.requests().where((row) => row['sent_at_ms'] != null), hasLength(sent ? 1 : 0));
    });
  }

  for (final (confirmed, throughDrain, throughClose) in [
    (false, false, false), (true, false, false), (true, true, false), (true, true, true), (false, false, true),
  ]) {
    test('Full screen keeps the Host dispatch boundary during a phone write lock (confirmed=$confirmed, through drain=$throughDrain, through close=$throughClose)', () async {
      final directory = await Directory.systemTemp.createTemp('screen-host-dispatch-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      final peer = await NotesPeer.open();
      addTearDown(peer.close);
      late _Visit visit;
      var observedAt = _now;
      var posts = 0, modelPosts = 0, busyWrites = 0;
      var locked = false, finishedOnHost = false;
      bool? acceptedSentWithLock, acceptedClosedWithLock;
      var responseFailed = false;
      final settlementLocks = <({bool afterFailure, bool locked})>[];
      void unlock() {
        if (locked) writer.execute('ROLLBACK');
        locked = false;
      }
      final scripted = HostModelRoute()..model = () => MockClient((_) async {
        modelPosts++;
        return _message(words: '{"scene":"reading"}');
      });
      peer.respond = (request, body) async {
        if (request.uri.path != hostAgentPath || request.uri.queryParameters['kind'] == 'screen') {
          await NotesPeer.json(request, {}, status: 404);
          return;
        }
        if (request.method == 'GET') {
          await NotesPeer.json(request, peer.hostModel.capability);
          return;
        }
        posts++;
        final response = request.response..bufferOutput = false;
        response.headers.contentType = ContentType.parse('application/x-ndjson');
        if (confirmed) {
          final frames = await scripted.answer(request.method, body).body.toList();
          finishedOnHost = frames.any((frame) => (jsonDecode(utf8.decode(frame)) as Map)['type'] == 'finish');
          expect(visit.memory.store.requests().single['uncertain_at_ms'], isNotNull);
          observedAt += 1700;
          writer.execute('BEGIN IMMEDIATE');
          locked = true;
          visit.database.trace = SqliteTraceCallback((event) {
            if (locked && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
              busyWrites++;
              if (!throughDrain) scheduleMicrotask(unlock);
            }
            return 0;
          }, row: false, profile: false);
          for (final frame in frames) {
            response.add(frame);
          }
        } else {
          if (throughClose) {
            writer.execute('BEGIN IMMEDIATE');
            locked = true;
          }
          // Trace only the classifier, from this frame until classifyScreen returns.
          visit.database.trace = SqliteTraceCallback((event) {
            if (event is SqliteTraceStatement && event.sql?.trim() == 'BEGIN IMMEDIATE') {
              settlementLocks.add((afterFailure: responseFailed, locked: !writer.autocommit));
            }
            return 0;
          }, row: false, profile: false);
          acceptedSentWithLock = !writer.autocommit;
          response.writeln(jsonEncode({'requestId': body!['requestId'], 'type': 'accepted',
            'instanceId': HostModelRoute.instanceId, 'provider': HostModelRoute.provider, 'model': companionLightModels.first}));
          await response.flush();
          acceptedClosedWithLock = !writer.autocommit;
        }
        await response.close();
      };
      SharedPreferences.setMockInitialValues({
        'companion_mode': 'full', 'companion_initiative_enabled': false,
        'companion_sessions': jsonEncode({'local:local': {'id': 'dispatch-room', 'full': true}}),
      });
      visit = await _Visit.open([], apiKey: '', memoryPath: path, connection: HostConnection(client: peer.client, isLocal: true),
          clock: () => CompanionInitiativeClock(wallMs: observedAt, monoMs: 0, offsetMinutes: 480));
      addTearDown(unlock);
      visit.database.execute('PRAGMA busy_timeout=0');
      final resident = _screenStoryResident(visit, _AmbientUi());
      await resident.openMemory();
      await visit.container.read(companionSessionsProvider.notifier).ready;
      await visit.container.read(companionPersonaProvider.notifier).ready;
      await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      final result = await visit.agent.classifyScreen(
        context: {'type': 'screen_observation', 'text': '在读第八章。'},
        onFailure: (_) => responseFailed = true,
      );
      if (!confirmed) {
        visit.database.trace = null;
        expect(settlementLocks, contains((afterFailure: false, locked: throughClose)),
          reason: 'phone writer during accepted-only settlement');
        if (throughClose) {
          expect(settlementLocks, contains((afterFailure: true, locked: true)),
            reason: 'accepted-only settlement is retried after the failed response drains');
        }
        expect(acceptedSentWithLock, throughClose, reason: 'phone writer when sending accepted');
        expect(acceptedClosedWithLock, throughClose, reason: 'phone writer at accepted-only response close');
      }
      expect(posts, 1);
      expect(modelPosts, confirmed ? 1 : 0);
      expect(finishedOnHost, confirmed);
      final id = visit.memory.store.requests().single['id'];
      if (!throughClose) unlock();
      if (!confirmed && throughClose) {
        expect(() => visit.database.execute('BEGIN IMMEDIATE'),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_BUSY)));
      }
      expect(writer.autocommit, !throughClose, reason: 'phone writer before owner close');
      await visit.close();
      expect(writer.autocommit, !throughClose, reason: 'phone writer after owner close');
      unlock();
      final reopened = await _Visit.open([], memoryPath: path);
      final row = reopened.memory.store.requests().single;
      expect(row['id'], id);
      expect(reopened.requests, isEmpty);
      expect(row['uncertain_at_ms'], isNotNull);
      if (confirmed) {
        expect(busyWrites, greaterThanOrEqualTo(1));
        expect(result?.reading['scene'], 'reading');
        expect(row['sent_at_ms'], observedAt);
        expect([row['state'], row['terminal'], row['input_uncached'], row['output_tokens']], ['finished', 'complete', 12, 8]);
      } else {
        expect(result, isNull);
        expect(row['sent_at_ms'], isNull);
        expect(row['terminal'], 'dispatch_unknown');
        expect([row['input_uncached'], row['output_tokens']], [null, null]);
      }
    });
  }

  test('a usable screen thought survives malformed model fields with a legal emotion', () async {
    const words = '报错的行号终于找到了。';
    final visit = await _Visit.open([_message(words: jsonEncode({
      'scene': 42, 'mood': false, 'salience': '0.9', 'busy': 'false',
      'quip': words, 'emotion': '开心',
    }))]);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    final classified = await visit.agent.classifyScreen(context: {
      'type': 'screen_observation', 'observed_at_ms': _now,
      'package_name': 'test.editor', 'capture_method': 'tree', 'text': '第18行报错。',
    });
    expect(classified, isNotNull);
    final reading = CompanionScreenReading.parse(classified!.reading);
    expect(reading, isNotNull, reason: 'a wrong auxiliary field must not discard the actual quip');
    expect((reading!.scene, reading.mood, reading.salience, reading.busy, reading.quip, reading.emotion),
      ('other', 'calm', .9, false, words, 'happy'));
    expect(visit.requests.single['system'],
      contains('emotion只取happy/shy/sad/angry/surprised/confused/smug/sleepy/worried/calm'));
    expect(await visit.agent.presentScreenQuip(text: reading.quip, emotion: reading.emotion,
      observedAtMs: _now, source: classified.source), isTrue);
    expect(ambient.presented.single.text, words);
    expect(ambient.presented.single.emotion, 'happy');
    expect(visit.memory.store.messages().single['text'], words);
    expect(visit.requests, hasLength(1));
    expect(resident.characterId, isNotNull);
  });

  for (final (host, stillShown, closeLocked) in [
    (false, true, false), (false, false, false), (false, false, true),
    (true, true, false), (true, false, false), (true, false, true),
  ]) {
    test('a finished screen aside survives a receipt write lock (host: $host, current: $stillShown, close locked: $closeLocked)', () async {
      const words = '船长看见了一头鲸。';
      final directory = Directory.systemTemp.createTempSync('screen-aside-usage-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      var locked = false, attempts = 0, posts = 0, wall = _now;
      void unlock() {
        if (locked) writer.execute('ROLLBACK');
        locked = false;
      }

      late final _Visit visit;
      void lockReceipt() {
        posts++;
        writer.execute('BEGIN IMMEDIATE');
        locked = true;
        visit.database.trace = SqliteTraceCallback((event) {
          if (locked && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
            attempts++;
            if (host) wall = _now + Duration.millisecondsPerHour;
            if (!closeLocked) scheduleMicrotask(unlock);
          }
          return 0;
        }, row: false, profile: false);
      }
      final peer = host ? await NotesPeer.open() : null;
      final routed = HostModelRoute()..model = () => MockClient((_) async => _message(words: words));
      if (peer != null) {
        addTearDown(peer.close);
        peer.respond = (request, body) async {
          if (request.uri.path != hostAgentPath || request.uri.queryParameters['kind'] == 'screen') {
            await NotesPeer.json(request, {}, status: 404);
            return;
          }
          if (request.method == 'POST') lockReceipt();
          await routed.serve(request, body);
        };
        SharedPreferences.setMockInitialValues({
          'companion_mode': 'full', 'companion_initiative_enabled': false,
          'companion_sessions': jsonEncode({'local:local': {'id': 'aside-lock-room', 'full': true}}),
        });
      }
      visit = await _Visit.open([if (!host) _message(words: words)],
        memoryPath: path,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: 0, offsetMinutes: 480),
        connection: peer == null ? null : HostConnection(client: peer.client, isLocal: true),
        apiKey: host ? '' : 'controlled-test-key',
        beforeReply: (_) async => lockReceipt(),
      );
      addTearDown(unlock);
      visit.database.execute('PRAGMA busy_timeout=0');
      final ambient = _AmbientUi();
      await _screenStoryResident(visit, ambient).openMemory();
      if (host) {
        await visit.container.read(companionSessionsProvider.notifier).ready;
        await visit.container.read(companionPersonaProvider.notifier).ready;
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      }
      final shown = <String>[], failures = <String>[];
      try {
        final displayed = await visit.agent.observeScreen(
          context: {'type': 'screen_observation', 'observed_at_ms': _now,
            'package_name': 'test.reader', 'capture_method': 'tree', 'text': '船长出海。'},
          isCurrentObservation: () async => posts == 0 || stillShown,
          onShown: shown.add,
          onFailure: failures.add,
        );
        expect(attempts, greaterThan(0));
        expect(posts, 1);
        expect(visit.requests, hasLength(host ? 0 : 1));
        expect(routed.requests, hasLength(host ? 1 : 0));
        expect(displayed, stillShown);
        expect(shown, stillShown ? [words] : isEmpty);
        expect(ambient.presented.map((row) => row.text), stillShown ? [words] : isEmpty);
        expect(failures, isEmpty);
        expect(visit.memory.store.messages().map((row) => row['text']), stillShown ? [words] : isEmpty);
        final beforeClose = visit.memory.store.requests().single;
        expect(beforeClose['sent_at_ms'], host && closeLocked ? isNull : _now);
        visit.database.trace = null;
        await visit.close();
        if (host && closeLocked) {
          final journal = sqlite3.open('$path.screen-usage.sqlite', mode: OpenMode.readOnly);
          try {
            final saved = journal.select('SELECT raw_usage FROM receipts WHERE request_id=?', [beforeClose['id']]).single;
            // A rolled-back app opens this same journal before it can show any conversation.
            final legacyUsage = jsonDecode(saved['raw_usage']! as String) as Map<String, Object?>;
            expect(legacyUsage['terminal'], 'complete');
          } finally {
            journal.close();
          }
        }
        unlock();

        final reopened = await _Visit.open([], memoryPath: path);
        final receipt = reopened.memory.store.requests().single;
        expect([receipt['id'], receipt['sent_at_ms'], receipt['state'], receipt['terminal'],
          receipt['input_uncached'], receipt['output_tokens']], [
          beforeClose['id'], _now, 'finished', 'complete', 12, 8,
        ]);
        final raw = receipt['raw_usage']! as Map;
        expect(raw['terminal'], 'complete');
        expect(reopened.requests, isEmpty);
      } finally {
        unlock();
        if (!visit._closed) visit.database.trace = null;
      }
    });
  }

  for (final (reply, expectedWords, emotion) in [
    ('[表情:开心]这个转折真妙。', '这个转折真妙。', 'happy'),
    ('[表情:难过]这段告别真长。[表情:犯困]', '这段告别真长。', 'sleepy'),
    ('[动作:点头]这一步很稳。', '这一步很稳。', 'calm'),
    ('[表情:不认识的表情]这里有个细节。', '这里有个细节。', 'calm'),
    ('这一页可以慢慢看。', '这一页可以慢慢看。', 'calm'),
  ]) {
    test('an aside presents the emotion in its own reply: $reply', () async {
      final visit = await _Visit.open([_message(words: reply)]);
      final ambient = _AmbientUi();
      _screenStoryResident(visit, ambient);
      expect(await visit.agent.observeScreen(context: {
        'type': 'screen_observation', 'observed_at_ms': _now,
        'package_name': 'test.reader', 'capture_method': 'tree', 'text': '一段屏幕文字。',
        'quip': '原来的草稿。', 'emotion': 'angry',
      }, isCurrentObservation: () async => true), isTrue);
      expect(ambient.presented.single.text, expectedWords);
      expect(ambient.presented.single.emotion, emotion, reason: 'the old draft emotion is not the new reply');
      expect(visit.memory.store.messages().single['text'], expectedWords);
      expect(visit.requests, hasLength(1));
    });
  }

  for (final classify in [true, false]) {
    for (final related in [true, false]) {
      test('${classify ? 'a glance' : 'an aside'} selects at most two related stories despite unrelated vector candidates: $related', () async {
        const ranking = MethodChannel('test/screen_story_ranking');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final queries = <String>[];
        messenger.setMockMethodCallHandler(ranking, (call) async {
          if (call.method == 'load') return {'modelKey': 'explicit-story-test-model', 'dimensions': 512};
          if (call.method == 'unload') return null;
          final args = Map<String, Object?>.from(call.arguments as Map);
          final texts = (args['texts']! as List).cast<String>();
          if (args['query'] == true) queries.addAll(texts);
          // Every candidate has the same synthetic score, including unrelated
          // stories. This tests selection policy, not semantic model quality.
          return [for (final _ in texts) List<double>.filled(512, 0)..[0] = 1];
        });
        addTearDown(() => messenger.setMockMethodCallHandler(ranking, null));
        final visit = await _Visit.open([_message(words: classify ? jsonEncode({
          'scene': 'video', 'mood': 'calm', 'salience': .4, 'busy': false,
          'quip': '阿舟这次总算不卖关子了。', 'emotion': 'neutral',
        }) : '阿舟这次总算不卖关子了。')], memoryEmbeddings: CompanionMemoryEmbeddings(channel: ranking, supported: true));
        final resident = _screenStoryResident(visit, _AmbientUi());
        await resident.openMemory();
        final role = resident.characterId!;
        final first = _rememberScreenStory(visit, role, 1,
            '一起看阿舟的灯塔视频，你说他剪辑拖沓，我也拿那个结尾打趣。', ['阿舟', '星河视频']);
        final second = _rememberScreenStory(visit, role, 2,
            '一起在星河视频看海边纪录片，我们聊过那段潮汐。', ['星河视频', '潮汐']);
        final third = _rememberScreenStory(visit, role, 3,
            '一起在星河视频看配乐合集，我们挑了片尾曲。', ['星河视频', '配乐']);
        final unrelated = _rememberScreenStory(visit, role, 4,
            '一起在纸舟阅读看登山小说，我们聊过山谷。', ['纸舟阅读', '山谷']);
        const style = '00000000-0000-4000-8000-000000000087';
        visit.memory.store.saveManual(const CompanionMemory(id: style, kind: 'preference',
          text: '回答请简短一点。', keywords: ['简短'], pinned: true),
          expectedRowRev: null, currentValueChange: true, realityKnown: true);
        visit.memory.changed();
        await pumpEventQueue();
        final context = <String, Object?>{
          'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree',
          'app_label': related ? '星河视频' : '晴天预报', 'package_name': 'test.foreground',
          'text': related ? '阿舟更新了灯塔后续。' : '明天晴，气温二十度。',
        };
        if (classify) {
          expect(await visit.agent.classifyScreen(context: context), isNotNull);
        } else {
          expect(await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true), isTrue);
        }
        expect(visit.requests, hasLength(1));
        final items = _screenStoryRequestItems(visit.requests.single);
        final stories = items.where((row) => row['collection'] == 'our_story').toList();
        expect(stories.length, related ? 2 : 0);
        expect(stories.map((row) => row['id']), isNot(contains(unrelated['id'])));
        if (related) {
          expect(stories.first['id'], first['id'], reason: 'the named creator plus app outranks an app-only match');
          expect(stories.map((row) => row['id']), contains(anyOf(second['id'], third['id'])));
        }
        expect(items.map((row) => row['id']), contains(style), reason: 'ordinary response preferences keep their place');
        expect(queries, contains('${context['app_label']}\n${context['text']}'));
        expect(visit.requests.single['system'], contains('不必每次都提'));
      });
    }
  }

  for (final classify in [true, false]) {
    for (final keywords in <List<String>?>[null, const []]) {
      for (final visible in ['app', 'title', 'name', 'unrelated']) {
        test('${classify ? 'a glance' : 'an aside'} recalls a story with ${keywords == null ? 'omitted' : 'empty'} keywords from $visible', () async {
          const ranking = MethodChannel('test/screen_story_fallback');
          final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(ranking, (call) async {
            if (call.method == 'load') return {'modelKey': 'explicit-story-fallback-test', 'dimensions': 512};
            if (call.method == 'unload') return null;
            final texts = ((call.arguments as Map)['texts']! as List).cast<String>();
            return [for (final _ in texts) List<double>.filled(512, 0)..[0] = 1];
          });
          addTearDown(() => messenger.setMockMethodCallHandler(ranking, null));
          final visit = await _Visit.open([_message(words: classify ? jsonEncode({
            'scene': 'video', 'mood': 'calm', 'salience': .4, 'busy': false,
            'quip': '那个灯塔结尾又想起来了。', 'emotion': 'neutral',
          }) : '那个灯塔结尾又想起来了。')], memoryEmbeddings: CompanionMemoryEmbeddings(channel: ranking, supported: true));
          final resident = _screenStoryResident(visit, _AmbientUi());
          await resident.openMemory();
          final story = _rememberScreenStory(visit, resident.characterId!, 1,
              '一起在星河视频看阿舟的灯塔视频，你吐槽过他那个结尾。', keywords);
          final unrelated = _rememberScreenStory(visit, resident.characterId!, 2,
              '一起在纸舟阅读看登山小说，我们聊过山谷。', keywords);
          expect(story['keywords'], keywords ?? [story['text']! as String], reason: 'these are supported persisted card shapes');
          visit.memory.changed();
          await pumpEventQueue();
          final context = <String, Object?>{
            'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree',
            if (visible != 'name') 'app_label': visible == 'app' ? '星河视频' : '晴天预报',
            if (visible == 'title') 'window_title': '灯塔',
            'package_name': 'test.foreground',
            'text': switch (visible) {
              'app' => '阿舟更新了灯塔后续。',
              'title' => '正在看第八集。',
              'name' => '阿舟',
              _ => '明天晴，气温二十度。',
            },
          };
          if (classify) {
            expect(await visit.agent.classifyScreen(context: context), isNotNull);
          } else {
            expect(await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true), isTrue);
          }
          final stories = _screenStoryRequestItems(visit.requests.single)
              .where((row) => row['collection'] == 'our_story').map((row) => row['id']).toList();
          expect(stories, visible == 'unrelated' ? isEmpty : [story['id']]);
          expect(stories, isNot(contains(unrelated['id'])));
        });
      }
    }
  }

  for (final classify in [true, false]) {
    for (final sample in <({String name, Map<String, Object?> data, String query, List<int> selected})>[
      (name: 'separate names', data: {
        'text': '[1] 按钮 阿舟   [2] 按钮 小岚 · 已选', 'element_texts': ['阿舟', '小岚'],
      }, query: '阿舟\n小岚', selected: [0, 1]),
      (name: 'omitted keywords', data: {
        'text': '[1] 按钮 阿舟   [2] 按钮 小岚 · 已选', 'element_texts': ['阿舟', '小岚'],
      }, query: '阿舟\n小岚', selected: [0, 1]),
      (name: 'quoted name', data: {
        'text': '[1] 按钮 ${jsonEncode(r'阿舟 "A" \ 后续')}', 'element_texts': [r'阿舟 "A" \ 后续'],
      }, query: r'阿舟 "A" \ 后续', selected: [0]),
      (name: 'a real role-named label', data: {
        'text': '[1] 文本 按钮', 'element_texts': ['按钮'],
      }, query: '按钮', selected: [2]),
      (name: 'an empty element list', data: {
        'text': '[1] 按钮 阿舟', 'element_texts': <String>[],
      }, query: '', selected: []),
      (name: 'old native text', data: {'text': '阿舟\n小岚'}, query: '阿舟\n小岚', selected: [0, 1]),
      (name: 'a malformed element list', data: {
        'text': '阿舟', 'element_texts': ['别的名字', 7],
      }, query: '阿舟', selected: [0]),
      (name: 'a malformed element value', data: {
        'text': '阿舟', 'element_texts': '别的名字',
      }, query: '阿舟', selected: [0]),
      (name: 'OCR lines', data: {'capture_method': 'ocr', 'text': '阿舟\n小岚'},
        query: '阿舟\n小岚', selected: [0, 1]),
    ]) {
      test('${classify ? 'a glance' : 'an aside'} recalls element text from ${sample.name}', () async {
        const ranking = MethodChannel('test/screen_element_text');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final queries = <String>[];
        messenger.setMockMethodCallHandler(ranking, (call) async {
          if (call.method == 'load') return {'modelKey': 'screen-element-test', 'dimensions': 512};
          if (call.method == 'unload') return null;
          final args = Map<String, Object?>.from(call.arguments as Map);
          final texts = (args['texts']! as List).cast<String>();
          if (args['query'] == true) queries.addAll(texts);
          return [for (final _ in texts) List<double>.filled(512, 0)..[0] = 1];
        });
        addTearDown(() => messenger.setMockMethodCallHandler(ranking, null));
        final visit = await _Visit.open([_message(words: classify ? jsonEncode({
          'scene': 'video', 'mood': 'calm', 'salience': .9, 'busy': false,
          'quip': '那个结尾又想起来了。', 'emotion': 'neutral',
        }) : '那个结尾又想起来了。')], memoryEmbeddings: CompanionMemoryEmbeddings(channel: ranking, supported: true));
        final resident = _screenStoryResident(visit, _AmbientUi());
        await resident.openMemory();
        final role = resident.characterId!;
        final keywords = sample.name == 'omitted keywords' ? null : const <String>[];
        final stories = [
          _rememberScreenStory(visit, role, 1, r'一起看阿舟 "A" \ 后续，你说那个结尾很妙。', keywords),
          _rememberScreenStory(visit, role, 2, '一起看小岚拍的短片，我们聊过山谷。', keywords),
          _rememberScreenStory(visit, role, 3, '我们讨论过按钮设计和已选状态。', const ['按钮', '已选']),
        ];
        visit.memory.changed();
        await pumpEventQueue();
        final context = <String, Object?>{
          'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree',
          'app_label': '晴天预报', 'package_name': 'test.foreground',
          'quip': '刚冒出的念头', 'saw': '画面里的细节', ...sample.data,
        };
        if (classify) {
          expect(await visit.agent.classifyScreen(context: context), isNotNull);
        } else {
          expect(await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true), isTrue);
        }
        final request = visit.requests.single;
        final selected = _screenStoryRequestItems(request)
            .where((row) => row['collection'] == 'our_story').map((row) => row['id']);
        expect(selected, unorderedEquals([for (final index in sample.selected) stories[index]['id']]));
        final query = ['晴天预报', if (sample.query.isNotEmpty) sample.query].join('\n');
        expect(queries, isNotEmpty);
        expect(queries, everyElement(query));
        final Map observed;
        if (classify) {
          final message = (request['messages']! as List).single as Map;
          observed = (jsonDecode(message['content']! as String) as Map)['screen_observation']! as Map;
        } else {
          observed = _context(request)['screenObservation']! as Map;
        }
        expect(observed, Map<String, Object?>.of(context)..remove('element_texts'));
        expect(context.containsKey('element_texts'), sample.data.containsKey('element_texts'),
            reason: 'the local observation is still needed by a following aside');
      });
    }
  }

  test('native element text survives classification for the following aside without entering either prompt', () async {
    final native = _ScreenSamplePort(frequency: 'normal', text: '[1] 按钮 阿舟', elementTexts: const ['阿舟']);
    final visit = await _Visit.open([
      _message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': .9, 'busy': false, 'quip': '', 'emotion': 'neutral',
      })),
      _message(words: '上回我们也聊过那个结尾。'),
    ]);
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    final story = _rememberScreenStory(visit, resident.characterId!, 1, '一起看阿舟的短片，聊了那个结尾。', const []);
    visit.memory.changed();
    await pumpEventQueue();
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      final classified = visit.requests.single;
      expect(_screenStoryRequestItems(classified).map((row) => row['id']), [story['id']]);
      final message = (classified['messages']! as List).single as Map;
      final observation = (jsonDecode(message['content']! as String) as Map)['screen_observation']! as Map;
      expect(observation['text'], native.text);
      expect(observation, isNot(contains('element_texts')));
      native.releaseNote.complete();
      await _until(() => visit.requests.length >= 2 && !visit.agent.running);
      expect(visit.requests, hasLength(2));
      expect(_screenStoryRequestItems(visit.requests.last).map((row) => row['id']), [story['id']]);
      final aside = _context(visit.requests.last)['screenObservation']! as Map;
      expect(aside['text'], native.text);
      expect(aside, isNot(contains('element_texts')));
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  for (final query in ['阿舟又更新了，你还记得那回吗？', '我们在星河视频看过什么？']) {
    test('ordinary conversation can recall an actual screen story by its creator or app: $query', () async {
      final visit = await _Visit.open([_message(words: '记得，那次我们一起吐槽过那个结尾。')]);
      final resident = _screenStoryResident(visit, _AmbientUi());
      await resident.openMemory();
      final story = _rememberScreenStory(visit, resident.characterId!, 1,
          '一起在星河视频看阿舟的灯塔视频，你说结尾吊胃口，我们又聊了好几轮。', ['阿舟', '星河视频']);
      visit.memory.changed();
      await pumpEventQueue();
      await visit.attachment.submit(query);
      expect(visit.attachment.error, isNull);
      expect(_screenStoryRequestItems(visit.requests.single).map((row) => row['id']), contains(story['id']));
      expect(visit.memory.store.cards().single['text'], story['text']);
    });
  }

  test('a light request keeps real conversation and eight screen lines after a screen backlog', () async {
    const earlier = '我刚选了青色封面，下一步请沿用它。';
    const reply = '好，我会沿用青色封面。';
    final visit = await _Visit.open([_message(words: reply), _message(words: '继续青色封面。')]);
    // With no installed character her lines are not history at all; these need one.
    visit.attachment.updateCharacter(
      const CompanionCharacter(name: '伙伴'),
      const CompanionMoves(),
      sourceKey: 'builtin:companion/whale-girl',
    );
    await visit.attachment.submit(earlier);
    final store = visit.memory.store;
    for (var i = 0; i < 22; i++) {
      store.submitMessage(
        id: 'screen:light:history-$i',
        sessionId: store.lightSessionId,
        role: 'assistant',
        text: '屏幕台词[$i]结束。',
        saidAtUtc: _now,
        offsetMinutes: 480,
        characterId: visit.attachment.characterId,
      );
    }
    await visit.attachment.submit('继续刚才说的封面方案。');
    expect(visit.attachment.error, isNull);
    expect(visit.requests, hasLength(2));
    final messages = (visit.requests.last['messages']! as List).cast<Map>();
    expect(messages.map((message) => message['role']), ['user', 'assistant', 'user']);
    final sent = jsonEncode(messages);
    expect(sent, contains(earlier));
    expect(sent, contains(reply));
    for (var i = 14; i < 22; i++) {
      expect(sent, contains('屏幕台词[$i]结束。'));
    }
    expect(sent, isNot(contains('屏幕台词[13]结束。')));
    expect(store.messages().where((row) => (row['id']! as String).startsWith('screen:')), hasLength(22));
  });

  test('a first light request does not invent a user before leading screen speech', () async {
    final visit = await _Visit.open([_message(words: '在这里。')]);
    // With no installed character her lines are not history at all; these need one.
    visit.attachment.updateCharacter(
      const CompanionCharacter(name: '伙伴'),
      const CompanionMoves(),
      sourceKey: 'builtin:companion/whale-girl',
    );
    final store = visit.memory.store;
    store.submitMessage(
      id: 'screen:light:before-first-user',
      sessionId: store.lightSessionId,
      role: 'assistant',
      text: '最早的看屏台词。',
      saidAtUtc: _now,
      offsetMinutes: 480,
      characterId: visit.attachment.characterId,
    );
    await visit.attachment.submit('你好。');
    expect(visit.attachment.error, isNull);
    final messages = (visit.requests.single['messages']! as List).cast<Map>();
    expect(messages.map((message) => message['role']), ['user']);
    final content = (messages.single['content']! as List).cast<Map>();
    expect(content.where((block) => !(block['text']! as String).startsWith('<companion_context>')).toList(), [
      {'type': 'text', 'text': '你好。'},
    ]);
    expect(_context(visit.requests.single)['screenLines'], [
      {'id': 'screen:light:before-first-user', 'text': '最早的看屏台词。', 'said_at_utc': _now},
    ]);
    expect(store.messages().any((row) => row['id'] == 'screen:light:before-first-user'), isTrue);
  });

  test('a light request does not cut the merged conversation and screen allowances back to twenty-four', () async {
    final visit = await _Visit.open([_message(words: '继续。')]);
    // With no installed character her lines are not history at all; these need one.
    visit.attachment.updateCharacter(
      const CompanionCharacter(name: '伙伴'),
      const CompanionMoves(),
      sourceKey: 'builtin:companion/whale-girl',
    );
    final store = visit.memory.store;
    for (var i = 0; i < 23; i++) {
      store.submitMessage(
        id: 'history:$i',
        sessionId: store.lightSessionId,
        role: i.isEven ? 'user' : 'assistant',
        text: '真实对话[$i]结束。',
        saidAtUtc: _now,
        offsetMinutes: 480,
        characterId: visit.attachment.characterId,
      );
    }
    for (var i = 0; i < 8; i++) {
      store.submitMessage(
        id: 'screen:light:full-window-$i',
        sessionId: store.lightSessionId,
        role: 'assistant',
        text: '屏幕台词[$i]结束。',
        saidAtUtc: _now,
        offsetMinutes: 480,
        characterId: visit.attachment.characterId,
      );
    }
    await visit.attachment.submit('继续。');
    expect(visit.attachment.error, isNull);
    final messages = (visit.requests.single['messages']! as List).cast<Map>();
    final sent = jsonEncode(messages);
    for (var i = 0; i < 23; i++) {
      expect(sent, contains('真实对话[$i]结束。'));
    }
    for (var i = 0; i < 8; i++) {
      expect(sent, contains('屏幕台词[$i]结束。'));
    }
    expect(messages.first['role'], 'user');
    expect(messages.last['role'], 'user');
  });

  for (final (classification, ordinaryWindow) in [(true, 8), (false, 24)]) {
    test('screen ${classification ? 'classification' : 'observation'} keeps separate conversation and screen windows', () async {
      final reading = jsonEncode({
        'scene': 'reading', 'mood': 'calm', 'salience': 0.3,
        'busy': false, 'quip': '', 'emotion': 'neutral',
      });
      final visit = await _Visit.open([
        _message(words: classification ? reading : '蓝色书页翻到了下一章。'),
        _message(words: classification ? reading : '电车已经穿过山谷。'),
      ]);
      final topic = _sharedMemoryTopic(visit, _now);
      final ambient = _AmbientUi();
      final resident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: const CompanionCharacter(name: '伙伴'),
        moves: const CompanionMoves(),
        sourceKey: 'local:shared-memory-initiative',
        ui: ambient,
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      final store = visit.memory.store;
      final role = resident.characterId!;
      final oldPhone = store.lightSessionId;
      store.startLightConversation();
      final otherRole = store.ensureCompanionCharacter(sourceKey: 'local:other-screen-role')['id']! as String;
      // Publish the real topic's control revision before a model receipt can
      // notify the Owner; that notification must not cancel this first turn.
      visit.memory.changed();
      await pumpEventQueue();
      expect(visit.memory.working, isFalse);
      void add(String id, String speaker, String text, {
        String? phone, String? character, String scope = 'real', int? at,
      }) {
        store.submitMessage(
          id: id, sessionId: phone ?? store.lightSessionId, characterId: character ?? role,
          role: speaker, scope: scope, text: text, saidAtUtc: at ?? _now, offsetMinutes: 480,
        );
      }
      String ordinary(int i) => '普通对话<$i>结束。';
      String screen(int i) => '看屏台词<$i>结束。';
      final context = <String, Object?>{
        'type': 'screen_observation', 'observed_at_ms': _now,
        'package_name': 'example.reader', 'capture_method': 'tree', 'text': '当前这一页的正文。',
      };
      const instruction = '（你瞄了一眼对方的屏幕，画面在 companion_context 里；像朋友那样随口说一两句。）';
      Future<Map<String, Object?>> request() async {
        if (classification) {
          expect(await visit.agent.classifyScreen(context: context), isNotNull);
        } else {
          expect(await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true), isTrue);
        }
        return visit.requests.last;
      }
      List<Map<String, Object?>> conversation(Map<String, Object?> body) {
        final messages = (body['messages']! as List).cast<Map>();
        if (classification) {
          final input = jsonDecode(messages.single['content']! as String) as Map;
          return (input['recent_conversation']! as List).cast<Map>().map(Map<String, Object?>.from).toList();
        }
        return [
          for (final message in messages)
            {'role': message['role'], 'text': message['content'] is String
                ? message['content'] : ((message['content']! as List).first as Map)['text']},
        ];
      }

      try {
        for (var i = 0; i < 30; i++) {
          // A user id beginning screen: remains an ordinary user message.
          add(i == 28 ? 'screen:user:ordinary-$i' : 'ordinary:$i', i.isEven ? 'user' : 'assistant', ordinary(i),
            at: _now - (30 - i) * 60000);
        }
        for (var i = 0; i < 30; i++) {
          add('screen:current:$i', 'assistant', screen(i), at: _now - (30 - i) * 60000);
        }
        // Newer ineligible rows must neither leak nor consume either allowance.
        for (final (label, phone, character, scope) in [
          ('phone', oldPhone, role, 'real'),
          ('role', store.lightSessionId, otherRole, 'real'),
          ('story', store.lightSessionId, role, 'story'),
        ]) {
          add('excluded:$label', 'user', '不应送出<$label>普通。', phone: phone, character: character, scope: scope);
          add('screen:excluded:$label', 'assistant', '不应送出<$label>看屏。',
            phone: phone, character: character, scope: scope);
        }
        final before = store.messages();
        final body = await request();
        expect(visit.requests, hasLength(1));
        expect(body.containsKey('tools'), isFalse);
        final expected = <Map<String, Object?>>[
          for (var i = 30 - ordinaryWindow; i < 30; i++)
            {'role': i.isEven ? 'user' : 'assistant', 'text': !classification && i == 29
                ? [ordinary(i), for (var s = 22; s < 30; s++) screen(s)].join('\n') : ordinary(i),
              if (classification) 'minutes_ago': 30 - i},
          if (classification) {'role': 'assistant', 'text': screen(29), 'minutes_ago': 1},
          if (!classification) {'role': 'user', 'text': instruction},
        ];
        // This outer HTTP-body assertion is the regression oracle on the old API.
        expect(conversation(body), expected);
        final sent = jsonEncode(body);
        expect(sent, isNot(contains('不应送出<')));
        expect(sent, isNot(contains(screen(21))));
        expect(sent, isNot(contains(ordinary(29 - ordinaryWindow))));
        if (classification) {
          final input = jsonDecode(((body['messages']! as List).single as Map)['content']! as String) as Map;
          expect((input['your_recent_screen_lines']! as List).cast<Map>().map((line) => line['text']),
            [for (var i = 22; i < 30; i++) screen(i)]);
        } else {
          expect(_context(body)['screenObservation'], context);
          for (var i = 22; i < 30; i++) {
            expect(jsonEncode(body['system']), contains(screen(i)));
          }
        }
        expect(store.messages().take(before.length).map((row) => row['id']), before.map((row) => row['id']));

        // The real topic control advances the cutoff. New rows then interleave
        // both kinds, so their original sequence survives the separate limits.
        store.applyControl(topicIds: [topic['topic_id']! as String], kind: 'never');
        expect(store.archive['history_after_seq'], greaterThan(before.last['first_seq']! as int));
        visit.memory.changed();
        await pumpEventQueue();
        expect(visit.memory.working, isFalse);
        add('fresh:user-a', 'user', '界线之后的普通甲。');
        add('screen:fresh:a', 'assistant', '界线之后的看屏甲。');
        add('fresh:assistant', 'assistant', '界线之后的普通乙。');
        add('screen:fresh:b', 'assistant', '界线之后的看屏乙。');
        add('fresh:user-b', 'user', '界线之后的普通丙。');
        final fresh = await request();
        expect(visit.requests, hasLength(2));
        expect(conversation(fresh), classification ? [
          {'role': 'user', 'text': '界线之后的普通甲。', 'minutes_ago': 0},
          {'role': 'assistant', 'text': '界线之后的普通乙。', 'minutes_ago': 0},
          {'role': 'assistant', 'text': '界线之后的看屏乙。', 'minutes_ago': 0},
          {'role': 'user', 'text': '界线之后的普通丙。', 'minutes_ago': 0},
        ] : [
          {'role': 'user', 'text': '界线之后的普通甲。'},
          {'role': 'assistant', 'text': '界线之后的看屏甲。\n界线之后的普通乙。\n界线之后的看屏乙。'},
          {'role': 'user', 'text': '界线之后的普通丙。\n$instruction'},
        ]);
        expect(jsonEncode(fresh), isNot(contains('普通对话<')));
        expect(jsonEncode(fresh), isNot(contains('看屏台词<')));
        expect(store.requests().map((row) => row['terminal']), everyElement('complete'));
      } finally {
        resident.close();
        await visit.close();
      }
    });
  }

  for (final withHost in [false, true]) {
    for (final usedTool in [false, true]) {
      test('a drained phone reply keeps its original source across a route change: Host=$withHost tool=$usedTool',
          () => HttpOverrides.runWithHttpOverrides(() async {
        final responses = [
          if (usedTool) _message(tool: true, words: _preamble),
          http.Response('temporary failure', 503),
          _message(words: '水面上那只动物是鲸。'),
        ];
        final host = withHost ? await _FirstScreenVisit.open() : null;
        final visit = host?.visit ?? await _Visit.open(responses);
        if (host != null) {
          visit.replies.addAll(responses);
          await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.light);
        }
        final resident = _screenStoryResident(visit, _AmbientUi());
        try {
          await resident.openMemory();
          expect(await visit.agent.presentScreenQuip(text: '水面有一团影子。', emotion: 'calm', observedAtMs: _now,
              source: const ModelSelection(provider: 'screen-provider', model: 'screen-model')), isTrue);
          final words = usedTool ? _raw : '刚才屏上的动物是什么？';
          await visit.attachment.submit(words);
          final failedSource = visit.userSource;
          final turnId = visit.turn['id'];
          final clocks = visit.calls('clock');
          expect(visit.ui.failures.single.retry, usedTool ? isNull : words);
          expect(visit.requests.length, usedTool ? 2 : 1);
          expect(visit.database.select('SELECT * FROM memory_agent_calls').length, usedTool ? 1 : 0);
          await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
          await pumpEventQueue();
          expect(visit.requests.length, usedTool ? 2 : 1, reason: 'selecting a route alone sends no retry');
          await visit.attachment.submit(words);
          expect(visit.requests.length, 2, reason: 'exactly one explicit repeat of a drained phone failure');
          expect(visit.userSource['id'], failedSource['id']);
          expect(visit.turn['id'], turnId);
          expect(visit.calls('clock'), clocks);
          expect(visit.memory.store.messages().where((row) => row['role'] == 'user').length, 1);
          expect(visit.database.select('SELECT * FROM memory_agent_calls').length, usedTool ? 1 : 0);
          if (usedTool) {
            expect(visit.ui.failures.last.error, isA<DshRemoteException>()
                .having((e) => e.code, 'code', 'companion/agent-retry-closed'));
            expect(visit.ui.failures.last.retry, isNull);
            expect(visit.memory.store.tasks().length, 1);
            expect(visit.calls('wake'), 1);
          } else {
            expect(visit.attachment.text, '水面上那只动物是鲸。');
            expect(visit.memory.store.messages().last['text'], visit.attachment.text);
            expect(visit.ui.failures.length, 1);
            expect(visit.memory.store.requests().map((q) => q['terminal']), unorderedEquals(['complete', 'http_error']));
          }
          expect(host?.peer.prompts.length ?? 0, 0, reason: 'the failed phone request was never admitted by a Host');
          expect(visit.ui.fallbacks, isEmpty);
        } finally {
          resident.close();
          await visit.close();
        }
      }, _Loopback()));
    }
  }

  test('a retried phone question cannot reach a newly available stateless Host model', () async {
    SharedPreferences.setMockInitialValues({
      'companion_mode': 'light',
      'companion_initiative_enabled': false,
      'companion_sessions': jsonEncode({'local:local': {'id': 'auxiliary-room', 'full': true}}),
    });
    final peer = await NotesPeer.open();
    addTearDown(peer.close);
    var modelCalls = 0;
    peer.hostModel.model = () => MockClient((request) async {
      modelCalls++;
      return _message(words: '主机答复。');
    });
    const words = '画面里的蓝色小车到了吗？';
    final visit = await _Visit.open([http.Response('temporary failure', 503), _message(words: '手机答复。')],
        connection: HostConnection(client: peer.client, isLocal: true));
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    final bindings = visit.container.read(companionSessionsProvider.notifier);
    await bindings.ready;
    expect(bindings.ofCharacter(HostRef.local, companionBundledCharacterKey)?.sessionId, 'auxiliary-room');
    await visit.attachment.submit(words);
    expect(visit.ui.failures.single.retry, words);
    final original = visit.userSource;
    final oldRequest = visit.memory.store.requests().single;
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    await pumpEventQueue();
    expect(modelCalls, 0);
    await visit.attachment.submit(words);
    expect([visit.requests.length, modelCalls], [2, 0]);
    expect(visit.attachment.text, '手机答复。');
    expect(visit.userSource['id'], original['id']);
    final requests = visit.memory.store.requests();
    expect(requests.length, 2);
    expect(requests.every((row) => row['provider'] == oldRequest['provider'] && row['model'] == oldRequest['model']), isTrue);
    expect(requests.map((row) => row['terminal']), unorderedEquals(['http_error', 'complete']));
  });

  test('explicit full mode with no connection uses the same source and real phone receipts, once', () async {
    final visit = await _Visit.open([http.Response('temporary failure', 503), _message(words: '收到了。')]);
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    await visit.attachment.submit(_raw);
    final source = visit.userSource;
    final turn = visit.turn;
    expect(visit.ui.fallbacks, [source['id']]);
    expect(visit.requests, hasLength(1));
    expect(visit.ui.failures.single.retry, _raw);
    await visit.attachment.submit(_raw);
    expect(visit.attachment.error, isNull);
    expect(visit.attachment.text, '收到了。');
    expect(visit.userSource['id'], source['id']);
    expect(visit.turn['id'], turn['id']);
    expect(visit.calls('clock'), 1);
    expect(visit.ui.fallbacks, [source['id']]);
    expect(visit.requests, hasLength(2));
    expect(visit.memory.store.messages().where((row) => row['role'] == 'assistant'), hasLength(1));
  });

  for (final (code, key, expectedPhoneCalls) in [
    ('companion/model-unavailable', 'fixture-key', 1),
    ('companion/model-restore-unavailable', 'fixture-key', 1),
    ('companion/model-restore-unavailable', '', 0),
    ('companion/selection-changed', 'fixture-key', 0),
    ('companion/forbidden', 'fixture-key', 0),
  ]) {
    test('original model resolution $code with phone key ${key.isNotEmpty}', () async {
      final peer = await _TerminalSignals.open();
      final visit = await _Visit.open([_message(words: '这次在手机上回答。')],
          apiKey: key, connection: peer.connection, sessions: _UnrestoredModel(code));
      await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      await visit.attachment.submit(_raw);
      final source = visit.userSource;
      final receipts = visit.database.select("SELECT * FROM memory_requests WHERE category = 'chat'");
      expect(visit.requests, hasLength(expectedPhoneCalls));
      expect(receipts, hasLength(expectedPhoneCalls));
      if (expectedPhoneCalls == 1) {
        expect(visit.ui.fallbacks, [source['id']]);
        expect(receipts.single['provider'], 'deepseek');
        expect(receipts.single['sent_at_ms'], isNotNull);
        expect(visit.attachment.text, '这次在手机上回答。');
      } else {
        expect(visit.ui.fallbacks, isEmpty);
        expect(visit.ui.failures, hasLength(1));
        if (key.isEmpty) {
          expect(visit.ui.failures.single.error, isA<CompanionHostError>()
              .having((error) => error.hostFailure, 'host failure', CompanionHostFailure.modelUnavailable));
        }
      }
    });
  }

  test('offline full mode without a phone key reports the host failure before any phone model request', () async {
    final visit = await _Visit.open([], apiKey: '');
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    await visit.attachment.submit(_raw);
    expect(visit.ui.failures.single.error, isA<CompanionHostError>()
        .having((error) => error.hostFailure, 'host failure', CompanionHostFailure.disconnected));
    expect(visit.ui.fallbacks, isEmpty);
    expect(visit.requests, isEmpty);
    expect(visit.userSource['text'], _raw);
  });

  for (final quip in [true, false]) {
    test(
      quip
          ? 'classified screen quips remove NUL before presentation, recording and repeat checks'
          : 'screen observations remove NUL before presentation, recording and repeat checks',
      () async {
        // A NUL inside, as a whole mark label, and splitting a mark that forms once it goes.
        const raw = '这句[动[动\u0000作:笑]作:笑]前\u0000后[动作:\u0000]';
        const said = '这句前后';
        final visit = await _Visit.open([
          _message(
            words: quip
                ? jsonEncode({
                    'scene': 'reading',
                    'mood': 'calm',
                    'salience': 0.4,
                    'busy': false,
                    'quip': raw,
                    'emotion': 'neutral',
                  })
                : raw,
          ),
          if (!quip) _message(words: raw),
        ]);
        const character = CompanionCharacter(name: '伙伴');
        const sourceKey = 'builtin:companion/whale-girl';
        visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
        final ambient = _AmbientUi();
        final resident = visit.agent.retainAlwaysOn(
          root: Future.value(visit.root),
          character: character,
          moves: const CompanionMoves(),
          sourceKey: sourceKey,
          ui: ambient,
          mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
        );
        final context = <String, Object?>{
          'type': 'screen_observation',
          'observed_at_ms': _now,
          'package_name': 'example.reader',
          'capture_method': 'tree',
          'text': '一段屏幕文字。',
        };
        try {
          await resident.openMemory();
          String? repeatedQuip;
          if (quip) {
            final classification = await visit.agent.classifyScreen(context: context);
            expect(classification, isNotNull);
            final reading = CompanionScreenReading.parse(classification!.reading);
            expect(reading, isNotNull);
            repeatedQuip = reading!.quip;
            expect(
              await visit.agent.presentScreenQuip(
                text: reading.quip,
                emotion: reading.emotion,
                observedAtMs: _now,
                source: classification.source,
              ),
              isTrue,
            );
          } else {
            expect(
              await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true),
              isTrue,
            );
          }
          expect(ambient.presented.map((line) => line.text), [said]);
          expect(visit.memory.store.messages().map((row) => row['text']), [said]);
          if (quip) {
            // Observer checks this predicate before presenting a later quip.
            expect(visit.agent.screenLineRepeats(repeatedQuip!), isTrue);
          } else {
            expect(
              await visit.agent.observeScreen(context: context, isCurrentObservation: () async => true),
              isFalse,
            );
            expect(ambient.presented, hasLength(1));
            expect(visit.memory.store.messages(), hasLength(1));
          }
          expect(visit.requests, hasLength(quip ? 1 : 2));
        } finally {
          resident.close();
          await visit.close();
        }
      },
    );
  }

  for (final shape in ['single', 'multiline', 'missing usage', 'truncated', 'unterminated stop']) {
    test('screen classification reads Messages SSE event boundaries: $shape', () async {
      const words = '原来蓝信封就在门边。';
      final compact = _message(words: jsonEncode({'scene': 'reading', 'quip': words}));
      final wire = StringBuffer();
      for (final line in const LineSplitter().convert(compact.body)) {
        if (!line.startsWith('data: ')) continue;
        final event = jsonDecode(line.substring(6)) as Map<String, Object?>;
        final type = event['type'];
        if (shape == 'truncated' && type == 'message_stop') continue;
        if (shape == 'missing usage') {
          if (type == 'message_start') (event['message'] as Map).remove('usage');
          if (type == 'message_delta') event.remove('usage');
        } else if (type == 'message_delta') {
          (event['usage'] as Map)['vendor'] = {'route': '屏幕🌧️'};
        }
        final json = shape == 'single' || type == 'message_stop'
            ? jsonEncode(event)
            : const JsonEncoder.withIndent('  ').convert(event);
        wire.write('event: $type\r\n');
        for (final part in json.split('\n')) {
          wire.write('data: $part\r\n');
        }
        if (shape != 'unterminated stop' || type != 'message_stop') wire.write('\r\n');
      }
      final visit = await _Visit.open([
        http.Response.bytes(utf8.encode(wire.toString()), 200, headers: {'content-type': 'text/event-stream; charset=utf-8'}),
      ]);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      try {
        final result = await visit.agent.classifyScreen(context: {
          'type': 'screen_observation', 'observed_at_ms': _now, 'app_label': '阅读',
          'package_name': 'test.reader', 'capture_method': 'tree', 'text': '蓝信封',
        });
        expect(visit.requests, hasLength(1));
        final row = visit.memory.store.requests().single;
        final usage = row['raw_usage'] as Map;
        final cut = shape == 'truncated' || shape == 'unterminated stop';
        expect(result?.reading['quip'], cut ? isNull : words);
        expect(row['terminal'], cut ? 'incomplete' : 'complete');
        if (shape == 'missing usage') {
          expect(usage['start_usage'], isNull);
          expect(usage['final_usage'], isNull);
          expect(row['input_uncached'], isNull);
          expect(row['output_tokens'], isNull);
        } else {
          expect((usage['start_usage'] as Map?)?['input_tokens'], 12);
          expect((usage['final_usage'] as Map?)?['vendor'], {'route': '屏幕🌧️'});
          expect(row['input_uncached'], 12);
          expect(row['output_tokens'], 8);
        }
      } finally {
        resident.close();
        await visit.close();
      }
    });
  }

  test('a glance uses relationship, three relevant cards and the local weekday before deciding what to say', () async {
    final at = DateTime.utc(2026, 11, 22, 16, 5).millisecondsSinceEpoch;
    final visit = await _Visit.open([_message(words: jsonEncode({
      'scene': 'video', 'mood': 'calm', 'salience': .4, 'busy': false,
      'quip': '第八集的灯塔又亮了。', 'saw': '第八集灯塔', 'emotion': 'neutral',
    }))], clock: () => CompanionInitiativeClock(wallMs: at, monoMs: 0, offsetMinutes: 480));
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    final store = visit.memory.store;
    String remember(int serial, String text, List<String> keywords,
        {bool impression = false, String collection = 'our_story'}) {
      final source = store.submitMessage(id: 'screen-card-source-$serial', sessionId: 'earlier-card-conversation',
          text: text, saidAtUtc: at - 10000 + serial, offsetMinutes: 480, characterId: resident.characterId);
      final turn = store.beginAgentTurn(messageId: source['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {});
      final result = store.applyAgentMemoryTool(turnId: turn['id']! as String, callId: 'card-$serial',
          toolName: impression ? 'impression' : 'remember', input: {
            if (!impression) 'collection': collection, 'text': text, 'keywords': keywords,
          });
      expect(result.applied, isTrue);
      store.closeAgentTurn(turn['id']! as String);
      return result.targetId!;
    }
    final story = remember(0, '我们在星河视频一起看第八集，聊过灯塔信号。', ['星河视频', '第八集']);
    final music = remember(1, '我们聊过第八集的配乐。', ['第八集']);
    final ending = remember(2, '我们聊过第八集的结尾。', ['第八集']);
    final actor = remember(3, '我们聊过第八集的演员。', ['第八集']);
    final impression = remember(4, '对方愿意分享日常。', ['日常'], impression: true);
    final preference = remember(5, '你喜欢边看第八集边整理剧情。', ['第八集'], collection: 'about_you');
    visit.memory.changed();
    await pumpEventQueue();
    final all = await visit.memory.selectForAgent('星河视频\n第八集', characterId: resident.characterId,
        offsetMinutes: 480, isCurrent: () => true);
    expect(all.ids, [impression, story, preference, actor, ending, music],
        reason: 'the fixture has a fixed layer, four related stories and an ordinary card');
    final reading = await visit.agent.classifyScreen(context: {
      'type': 'screen_observation', 'observed_at_ms': at, 'app_label': '星河视频',
      'package_name': 'test.video', 'capture_method': 'tree', 'text': '第八集',
    });
    expect(reading, isNotNull);
    expect(visit.requests, hasLength(1));
    final system = visit.requests.single['system']! as String;
    expect(system, contains('companion_relationship'));
    expect(system, contains('just_met'));
    expect(system, contains('local_time'));
    expect(system, contains('2026-11-23T00:05+08:00'));
    expect(system, contains('星期一'), reason: 'the weekday follows the local date, which crossed midnight');
    expect(system, contains('saw'));
    expect(system, contains('answered'));
    expect(system, contains('45'));
    final items = _screenStoryRequestItems(visit.requests.single);
    expect(items.map((row) => row['id']), [story, actor, preference],
        reason: 'the shared screen selection keeps two related stories and an ordinary card');
    expect(items.every((row) => row['layer'] == 'card'), isTrue);
    expect(visit.requests.single.containsKey('tools'), isFalse);
  });

  for (final (first, next, expected) in [
    ('Café ☕', 'Cafe\u0301 ☕', false),
    ('Cafe\u0301 ☕', 'Café ☕', false),
    ('Café ☕', 'Café ☕', false),
    ('Café ☕', 'Cafe ☕', true),
  ]) {
    test('a reopened screen presents only different words ($first → $next)', () async {
      final directory = await Directory.systemTemp.createTemp('screen-unicode-repeat-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final presented = <String>[];
      for (final words in [first, next]) {
        final visit = await _Visit.open([
          _message(words: jsonEncode({'scene': 'reading', 'mood': 'calm', 'salience': .4, 'busy': false,
            'quip': words, 'saw': 'Cafe\u0301 menu', 'emotion': 'neutral'})),
        ], memoryPath: path, clock: () => CompanionInitiativeClock(
            wallMs: DateTime.now().millisecondsSinceEpoch, monoMs: 0, offsetMinutes: 480));
        final ambient = _AmbientUi();
        final resident = _screenStoryResident(visit, ambient);
        await resident.openMemory();
        visit.memory.changed();
        await pumpEventQueue();
        final native = _ScreenSamplePort()..install();
        final observer = CompanionScreenObserver(agent: visit.agent);
        try {
          observer.start();
          await native.noted.future.timeout(const Duration(seconds: 5));
          native.releaseNote.complete();
          await _until(() => native.finished.isNotEmpty);
          presented.addAll(ambient.presented.map((line) => line.text));
          expect(visit.requests, hasLength(1));
        } finally {
          observer.stop();
          native.close();
          resident.close();
          await visit.close();
        }
      }
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
      addTearDown(cold.close);
      final originals = [first, if (expected) next];
      expect(cold.messages().map((row) => row['screen_saw']), everyElement('Cafe\u0301 menu'));
      expect(cold.messages().map((row) => row['text']), presented);
      expect(presented, originals);
    });
  }

  test('recent screen lines mark only an adjacent reply from the same captured conversation as answered', () async {
    final visit = await _Visit.open([_message(words: jsonEncode({
      'scene': 'reading', 'mood': 'calm', 'salience': .2, 'busy': false, 'quip': '', 'emotion': 'neutral',
    }))]);
    final resident = _screenStoryResident(visit, _AmbientUi());
    await resident.openMemory();
    final store = visit.memory.store;
    void say(String id, String text, int at, {String role = 'assistant', String? phone, String? character}) {
      store.submitMessage(id: id, sessionId: phone ?? store.lightSessionId, role: role, text: text,
          saidAtUtc: at, offsetMinutes: 480, characterId: character ?? resident.characterId);
    }
    say('screen::skipped', '第一句没接。', _now - 1000);
    say('screen::answered', '第二句被接住。', _now - 900);
    say('user::answer', '对，就是那个灯塔。', _now - 800, role: 'user');
    say('screen:old-host:different-host', '旧完整会话的那句。', _now - 700);
    say('user:new-host:answer', '这是另一个完整会话。', _now - 600, role: 'user');
    say('screen::too-old', '半小时前的那句。', _now - 31 * 60000);
    say('user::late', '现在才回来。', _now - 500, role: 'user');
    say('screen::other-phone', '这句没有在本会话被接住。', _now - 400);
    say('user::another-phone', '另一个手机会话里的回应。', _now - 300, role: 'user', phone: 'other-phone');
    say('screen::still-waiting', '还在等回应。', _now - 200);
    final other = store.ensureCompanionCharacter(sourceKey: 'workshop:other-screen-role')['id']! as String;
    say('user::other-role', '另一个角色听到的回应。', _now - 100, role: 'user', character: other);
    visit.memory.changed();
    await pumpEventQueue();
    expect(await visit.agent.classifyScreen(context: {
      'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree', 'text': '灯塔画面。',
    }), isNotNull);
    final message = (visit.requests.single['messages']! as List).single as Map;
    final input = jsonDecode(message['content']! as String) as Map;
    final recent = (input['your_recent_screen_lines']! as List).cast<Map>();
    expect({for (final row in recent) row['text']: row['answered']}, {
      '第一句没接。': false, '第二句被接住。': true, '旧完整会话的那句。': false,
      '这句没有在本会话被接住。': false, '还在等回应。': false,
    });
  });

  test('a directly presented screen quip persists detail when truncation ends on a space', () async {
    final visit = await _Visit.open(const []);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    const spoken = '这本园艺书的封面挺有意思。';
    expect(await visit.agent.presentScreenQuip(
      text: spoken, emotion: 'neutral', observedAtMs: _now,
      source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
      saw: 'Practical Gardening demo', app: '读书',
    ), isTrue);
    expect(ambient.presented.single.text, spoken);
    final saved = visit.memory.store.messages().single;
    expect(saved['text'], spoken);
    expect(saved['screen_saw'], 'Practical Gardening');
    expect(saved['screen_app_label'], '读书');
    expect(visit.requests, isEmpty);
  });

  for (final (lock, held) in [('IMMEDIATE', false), ('EXCLUSIVE', false), ('IMMEDIATE', true)]) {
    test('a shown quip survives a $lock lock (held through return: $held)', () async {
      final directory = await Directory.systemTemp.createTemp('shown-screen-lock-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final visit = await _Visit.open([], memoryPath: path);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      const line = '河边栈桥的灯刚刚同时亮了。';
      final shown = await visit.agent.presentScreenQuip(
        text: line, emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
        onShown: (_) {
          writer.execute('BEGIN $lock');
          if (!held) scheduleMicrotask(() => writer.execute('COMMIT'));
        },
      );
      expect(shown, isTrue);
      expect(ambient.presented.map((entry) => entry.text), [line]);
      expect(visit.requests, isEmpty);
      if (held) writer.execute('COMMIT');
      expect(visit.agent.screenLineRepeats(line), isTrue);
      resident.close();
      await visit.close();
      final reopened = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
      addTearDown(reopened.close);
      expect(reopened.messages().map((row) => row['text']), [line]);
    });
  }

  for (final aside in [false, true]) {
    test('a confirmed ${aside ? 'aside' : 'quip'} stays on the phone when its route changes before acknowledgement', () async {
      final directory = await Directory.systemTemp.createTemp('shown-ack-route-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      const line = '船舱里的红灯又亮起来了。';
      final original = DshClient.withCarrier(_RestartRpc());
      addTearDown(original.close);
      final connections = {HostRef.local: HostConnection(client: original, isLocal: true)};
      final visit = await _Visit.open([if (aside) _message(words: line)],
        memoryPath: path, connections: connections, sessions: _ScreenSession());
      final ambient = _AmbientUi()..entered = Completer<void>()..acknowledgement = Completer<bool>();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      if (!aside) await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      final pending = aside
          ? visit.agent.observeScreen(context: {
              'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree', 'text': '船尾亮着红灯',
            }, isCurrentObservation: () async => true)
          : visit.agent.presentScreenQuip(text: line, emotion: 'calm', observedAtMs: _now,
              source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'));
      await ambient.entered!.future.timeout(const Duration(seconds: 5));
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      if (aside) {
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      } else {
        writer.execute('BEGIN IMMEDIATE');
        final replacement = DshClient.withCarrier(_RestartRpc());
        addTearDown(replacement.close);
        connections[HostRef.local] = HostConnection(client: replacement, isLocal: true);
        visit.container.invalidate(activeConnectionProvider);
        await pumpEventQueue();
      }
      ambient.acknowledgement!.complete(true);
      expect(await pending, isTrue);
      if (!aside) writer.execute('COMMIT');
      await resident.openMemory();
      expect(ambient.presented.map((entry) => entry.text), [line]);
      final row = visit.memory.store.messages().single;
      expect(row['text'], line);
      expect(row['id'], startsWith(aside ? 'screen::' : 'screen:bound-screen-session:'));
    });
  }

  for (final route in ['quip', 'aside']) {
    for (final permission in ['kept', 'enabled while showing', 'disabled and enabled while showing']) {
      test('screen $route keeps its memory permission through acknowledgement: $permission', () async {
        const words = '船尾亮起一盏蓝灯。';
        final visit = await _Visit.open([if (route == 'aside') _message(words: words)]);
        final ambient = _AmbientUi()..entered = Completer<void>()..acknowledgement = Completer<bool>();
        await _screenStoryResident(visit, ambient).openMemory();
        final store = visit.memory.store;
        store.setScreenMemoryEnabled(permission != 'enabled while showing');
        final showing = route == 'quip'
            ? visit.agent.presentScreenQuip(text: words, emotion: 'calm', observedAtMs: _now,
                source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'))
            : visit.agent.observeScreen(
                context: {'type': 'screen_observation', 'observed_at_ms': _now,
                  'package_name': 'test.reader', 'capture_method': 'tree', 'text': '船头出现了影子。'},
                isCurrentObservation: () async => true,
              );
        await Future.any<void>([ambient.entered!.future, showing.then((_) {})]);
        expect(ambient.presented.single.text, words);
        if (permission == 'disabled and enabled while showing') store.setScreenMemoryEnabled(false);
        store.setScreenMemoryEnabled(true);
        ambient.acknowledgement!.complete(true);
        expect(await showing, isTrue);
        final original = store.messages().single;
        expect(original['text'], words);
        expect(original['extraction_reason'], permission == 'kept' ? isNot('screen_memory_disabled') : 'screen_memory_disabled');
      });
    }
  }

  for (final (full, lateAck) in [(false, false), (true, false), (false, true), (true, true)]) {
    test('a queued screen line stays with the character who spoke it (full: $full, late ack: $lateAck)', () async {
      const line = '北面的山顶亮起了第三盏灯。';
      final directory = Directory.systemTemp.createTempSync('screen-role-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final rpc = _RestartRpc();
      final client = DshClient.withCarrier(rpc);
      addTearDown(client.close);
      final visit = await _Visit.open([_message(words: '新房间里还没有聊过这件事。')], memoryPath: path,
        connections: {HostRef.local: HostConnection(client: client, isLocal: true)}, sessions: _ScreenSession());
      final acknowledged = Completer<bool>();
      final ambient = _AmbientUi()..entered = Completer<void>()..acknowledgement = lateAck ? acknowledged : null;
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      if (full) {
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      }
      final store = visit.memory.store;
      final speaker = visit.attachment.characterId;
      expect(speaker, isNotNull);
      final session = store.lightSessionId;
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      final showing = visit.agent.presentScreenQuip(
        text: line, emotion: 'calm', observedAtMs: _now, saw: '灯塔',
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
        onShown: (_) => writer.execute('BEGIN IMMEDIATE'),
      );
      await ambient.entered!.future.timeout(const Duration(seconds: 5));
      expect(ambient.presented.map((entry) => entry.text), [line]);
      void switchCharacter() {
        visit.attachment.updateCharacter(const CompanionCharacter(name: '新伙伴'), const CompanionMoves(),
          sourceKey: 'local:screen-other-speaker');
      }
      if (lateAck) {
        switchCharacter();
        acknowledged.complete(true);
      }
      expect(await showing, isTrue);
      expect(store.messages(), isEmpty);
      writer.execute('COMMIT');
      if (!lateAck) {
        switchCharacter();
      }
      final replacement = visit.attachment.characterId;
      expect(replacement, allOf(isNotNull, isNot(speaker)));
      await resident.openMemory();
      await pumpEventQueue();
      final oldHistory = store.modelMessages(sessionId: session, characterId: speaker);
      expect(oldHistory.map((row) => row['text']), [line]);
      expect(oldHistory.single['screen_saw'], '灯塔');
      expect(oldHistory.single['id'], startsWith(full ? 'screen:bound-screen-session:' : 'screen::'));
      expect(store.modelMessages(sessionId: session, characterId: replacement), isEmpty);
      expect(visit.agent.screenLineRepeats(line), isFalse);
      // Both names bind to the same session in this fixture. A role switch
      // must still retire its live delivery, even on the same connection.
      expect(rpc.argsOf('session/prompt'), isEmpty);
      if (!full) {
        await visit.attachment.submit('你刚才看到了什么？');
        expect(visit.requests, hasLength(1));
        expect(jsonEncode(visit.requests.single), isNot(contains(line)));
      }
      resident.close();
      await visit.close();
    });
  }

  for (final boundary in ['user clock', 'new conversation', 'visit closed', 'old display', 'new client']) {
    test('a confirmed quip keeps its original place across a write lock: $boundary', () async {
      final directory = await Directory.systemTemp.createTemp('confirmed-quip-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final shownAt = DateTime.now().toUtc().millisecondsSinceEpoch;
      final connections = <HostRef, HostConnection>{};
      if (boundary == 'new client') {
        final original = DshClient.withCarrier(_RestartRpc());
        addTearDown(original.close);
        connections[HostRef.local] = HostConnection(client: original, isLocal: true);
      }
      final visit = await _Visit.open([_message(words: '我记得。')], memoryPath: path,
        clock: () => CompanionInitiativeClock(wallMs: shownAt, monoMs: 0, offsetMinutes: 0),
        connections: connections, sessions: boundary == 'new client' ? _ScreenSession() : null);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      if (boundary == 'new client') {
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      }
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      final store = visit.memory.store;
      final originalSession = store.lightSessionId;
      const line = '船尾的红灯突然亮起来了。', ask = '接着说吧。';
      expect(await visit.agent.presentScreenQuip(text: line, emotion: 'calm', observedAtMs: shownAt,
        saw: '红灯', source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
        onShown: (_) => writer.execute('BEGIN IMMEDIATE')), isTrue);
      expect(ambient.presented.map((entry) => entry.text), [line]);
      expect(store.messages(), isEmpty);
      final returnedAt = DateTime.now().millisecondsSinceEpoch;
      if (boundary == 'visit closed') {
        resident.close();
        visit.attachment.detach();
        writer.execute('COMMIT');
        await _until(() => store.messages().isNotEmpty);
        expect(store.messages().map((row) => row['text']), [line]);
        expect(visit.requests, isEmpty);
        return;
      }
      if (boundary == 'new client') {
        final replacement = DshClient.withCarrier(_RestartRpc());
        addTearDown(replacement.close);
        connections[HostRef.local] = HostConnection(client: replacement, isLocal: true);
        visit.container.invalidate(activeConnectionProvider);
        await pumpEventQueue();
        writer.execute('COMMIT');
        await resident.openMemory();
        final row = store.messages().single;
        expect(row['id'], startsWith('screen:bound-screen-session:'));
        expect(visit.database.select('SELECT host_key FROM memory_message_hosts WHERE message_id=?', [row['id']])
          .single['host_key'], companionHostKey(HostRef.local));
        return;
      }
      if (boundary == 'user clock') {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_reminders,
          (call) async {
            if (call.method != 'clock') return null;
            writer.execute('COMMIT');
            return {'utcMs': shownAt + 1, 'zoneId': 'UTC', 'offsetSeconds': 0};
          });
      } else {
        writer.execute('COMMIT');
        if (boundary == 'new conversation') store.startLightConversation();
        if (boundary == 'old display') await Future<void>.delayed(const Duration(milliseconds: 20));
        visit.clockAt = boundary == 'old display' ? returnedAt + const Duration(minutes: 30).inMilliseconds + 1 : shownAt + 1;
      }
      await visit.attachment.submit(ask);
      expect(visit.ui.failures, isEmpty);
      final rows = store.messages();
      expect(rows.map((row) => row['text']), [line, ask, '我记得。']);
      expect(rows.first['session_id'], originalSession);
      final request = visit.requests.single;
      final context = _context(request);
      final events = (context['events'] as List? ?? const []).where((e) => e['kind'] == 'screen');
      if (boundary == 'user clock') {
        expect((context['screenLines'] as List).single, containsPair('text', line));
      } else {
        expect(events, isEmpty);
        if (boundary == 'new conversation') expect(jsonEncode(request), isNot(contains(line)));
      }
    });
  }

  test('an invalid optional observation still keeps the line that was shown', () async {
    final visit = await _Visit.open(const []);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    final reading = CompanionScreenReading.parse(jsonDecode(
      r'{"scene":"video","quip":"看到那个船锚了。","saw":"\ud800"}',
    ) as Map<String, Object?>)!;
    expect(await visit.agent.presentScreenQuip(
      text: reading.quip, emotion: reading.emotion, observedAtMs: _now, saw: reading.saw,
      source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'),
    ), isTrue);
    final saved = visit.memory.store.messages().single;
    expect(ambient.presented.single.text, '看到那个船锚了。');
    expect(saved['text'], ambient.presented.single.text);
    expect(saved['screen_saw'], isNull);
  });

  for (final control in ['forget', 'restart', 'keep']) {
    test('a pending screen event follows its actual conversation after $control', () async {
      const detail = '青铜灯上的船锚', spoken = '我看到那个细节啦。';
      final visit = await _Visit.open([_message(words: '我听到了。')]);
      final resident = _screenStoryResident(visit, _AmbientUi());
      await resident.openMemory();
      final store = visit.memory.store;
      final source = store.submitMessage(id: 'user::older-detail', sessionId: store.lightSessionId,
          text: detail, saidAtUtc: _now, offsetMinutes: 480, characterId: resident.characterId);
      final turn = store.beginAgentTurn(messageId: source['id']! as String,
          expectedSourceRev: 1, shownCardRevisions: const {});
      final card = store.applyAgentMemoryTool(turnId: turn['id']! as String, callId: 'save',
          toolName: 'remember', input: {'collection': 'our_story', 'kind': 'episode', 'text': detail});
      expect(card.applied, isTrue);
      store.closeAgentTurn(turn['id']! as String);
      expect(await visit.agent.presentScreenQuip(text: spoken, emotion: 'calm', observedAtMs: _now,
          source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'), saw: detail), isTrue);
      if (control == 'forget') {
        final row = store.cards().singleWhere((r) => r['id'] == card.targetId);
        store.deleteCard(id: card.targetId!, expectedRowRev: row['row_rev']! as int);
        visit.memory.changed();
      } else if (control == 'restart') {
        await visit.attachment.restart();
      }
      // The note is timestamped when the room displays it. Sample after that
      // instant so the future-event filter cannot hide a stale note by chance.
      visit.clockAt = DateTime.now().millisecondsSinceEpoch + 1;
      await visit.attachment.submit('刚刚你说了什么？');
      expect(visit.attachment.error, isNull);
      final request = visit.requests.single;
      final context = _context(request);
      final events = (context['events'] as List? ?? const []).cast<Map>();
      final pending = events.where((event) => event['kind'] == 'screen');
      if (control == 'keep') {
        expect(pending.single['detail'], contains(detail));
        expect((context['screenLines']! as List).single, containsPair('saw', detail));
      } else {
        expect(pending, isEmpty);
        expect(context.containsKey('screenLines'), isFalse);
        if (control == 'forget') expect(jsonEncode(request), isNot(contains(detail)));
      }
    });
  }

  for (final (description, raw, expected) in <(String, String, String?)>[
    ('joined emoji crosses the limit', '${'景' * 18}👩‍🚒', '景' * 18),
    ('accent crosses the limit', '${'景' * 19}e\u0301', '景' * 19),
    ('joined emoji ends at the limit', '${'景' * 17}👩‍🚒尾', '${'景' * 17}👩‍🚒'),
    ('two separate non-BMP characters fit', '${'景' * 18}🐳🌛🌞', '${'景' * 18}🐳🌛'),
    ('the first grapheme exceeds the limit', 'e${'\u0301' * 20}尾', null),
  ]) {
    test('reopened screen detail keeps complete graphemes when $description', () async {
      const said = '这里的景色很特别。';
      final archive = await Directory.systemTemp.createTemp('screen-detail-grapheme-');
      addTearDown(() => archive.delete(recursive: true));
      final path = '${archive.path}/memory.sqlite';
      final visit = await _Visit.open([
        _message(words: jsonEncode({'scene': 'video', 'mood': 'calm', 'salience': .4, 'busy': false,
          'quip': said, 'saw': raw, 'emotion': 'neutral'})),
      ], memoryPath: path, clock: () => CompanionInitiativeClock(
          wallMs: DateTime.now().millisecondsSinceEpoch, monoMs: 0, offsetMinutes: 480));
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      visit.memory.changed();
      await pumpEventQueue();
      final native = _ScreenSamplePort(appLabel: '星河视频')..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await _until(() => visit.memory.store.messages().any((row) => (row['id']! as String).startsWith('screen:')));
        expect(ambient.presented.map((line) => line.text), [said]);
      } finally {
        observer.stop();
        native.close();
        resident.close();
        await visit.close();
      }

      final reopened = await _Visit.open([_message(words: '记得。')], memoryPath: path,
        clock: () => CompanionInitiativeClock(wallMs: DateTime.now().millisecondsSinceEpoch, monoMs: 0, offsetMinutes: 480));
      final restoredResident = _screenStoryResident(reopened, _AmbientUi());
      try {
        await restoredResident.openMemory();
        reopened.memory.changed();
        await pumpEventQueue();
        final row = reopened.memory.store.messages().single;
        reopened.clockAt = DateTime.now().millisecondsSinceEpoch;
        await reopened.attachment.submit('刚才你说的是哪一段？');
        expect(reopened.attachment.error, isNull);
        final selected = (_context(reopened.requests.single)['screenLines']! as List).single as Map;
        expect([row['text'], selected['text']], [said, said]);
        expect([row['screen_saw'], selected['saw']], [expected, expected]);
        expect(selected.containsKey('saw'), expected != null);
      } finally {
        restoredResident.close();
        await reopened.close();
      }
    });
  }

  test('a live chat can quote the end of her opening screen speech', () async {
    final said = '${'岸边有白色的浪花。' * 24}然后露出一只金色的船锚。';
    final visit = await _Visit.open([_message(words: '我记得。')]);
    final ambient = _AmbientUi();
    await _screenStoryResident(visit, ambient).openMemory();
    expect(await visit.agent.presentScreenQuip(text: said, emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'screen-provider', model: 'screen-model')), isTrue);
    expect(ambient.presented.single.text, said);
    visit.clockAt = DateTime.now().millisecondsSinceEpoch + 1;
    await visit.attachment.submit('你最后说的是什么？');
    final body = visit.requests.single;
    final events = _context(body)['events']! as List;
    expect(events.single['detail'], endsWith('…」'));
    expect(jsonEncode(body['messages']), contains(said));
  });

  for (final history in ['screen first', 'after user words', 'deleted']) {
    test('a reopened chat remembers a screen line without visual details: $history', () async {
      const said = '那条虎鲸带着小鲸浮出水了。';
      final room = await Directory.systemTemp.createTemp('screen-words-reopen-');
      addTearDown(() => room.delete(recursive: true));
      final path = '${room.path}/memory.sqlite';
      final visit = await _Visit.open([], memoryPath: path);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final store = visit.memory.store;
      if (history == 'after user words') {
        store.submitMessage(id: 'earlier-user', sessionId: store.lightSessionId,
            text: '我们一起看看海吧。', saidAtUtc: _now, offsetMinutes: 480, characterId: resident.characterId);
      }
      expect(await visit.agent.presentScreenQuip(text: said, emotion: 'calm', observedAtMs: _now,
          source: const ModelSelection(provider: 'screen-provider', model: 'screen-model')), isTrue);
      expect(ambient.presented.single.text, said);
      final source = store.messages().last;
      expect([source['text'], source['screen_saw'], source['screen_app_label']], [said, null, null]);
      if (history == 'deleted') {
        store.deleteMessage(id: source['id']! as String, expectedSourceRev: source['source_rev']! as int);
      }
      resident.close();
      await visit.close();

      final cold = await _Visit.open([_message(words: '我记得。')], memoryPath: path);
      await _screenStoryResident(cold, _AmbientUi()).openMemory();
      await cold.attachment.submit('刚才你说了什么？');
      expect(cold.attachment.error, isNull);
      final prompt = jsonEncode(cold.requests.single['messages']);
      expect(prompt, history == 'deleted' ? isNot(contains(said)) : contains(said));
    });
  }

  test('a displayed quip keeps detail in selected request context after reopening without decorating original words', () async {
    const said = '第八集的灯塔又亮了。';
    final rawSaw = '第八集<灯塔>${List.filled(16, '🐳').join()}';
    final saw = String.fromCharCodes(rawSaw.runes.take(20));
    final archive = await Directory.systemTemp.createTemp('screen-detail-reopen-');
    addTearDown(() => archive.delete(recursive: true));
    final path = '${archive.path}/memory.sqlite';
    final visit = await _Visit.open([
      _message(words: jsonEncode({'scene': 'video', 'mood': 'calm', 'salience': .4, 'busy': false,
        'quip': said, 'saw': rawSaw, 'emotion': 'neutral'})),
      _message(words: '我指的是灯塔亮起的那一下。'),
    ], memoryPath: path, clock: () => CompanionInitiativeClock(
        wallMs: DateTime.now().millisecondsSinceEpoch, monoMs: 0, offsetMinutes: 480));
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    visit.memory.changed();
    await pumpEventQueue();
    final native = _ScreenSamplePort(appLabel: '星河视频')..install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await _until(() => visit.memory.store.messages().any((row) => (row['id']! as String).startsWith('screen:')));
      observer.stop();
      expect(ambient.presented.map((line) => line.text), [said]);
      final row = visit.memory.store.messages().single;
      expect(row['text'], said);
      expect(row['screen_saw'], saw);
      expect(row['screen_app_label'], '星河视频');
      expect((row['screen_saw']! as String).runes, hasLength(20));
      visit.clockAt = DateTime.now().millisecondsSinceEpoch;
      await visit.attachment.submit('你说的是哪条？');
      expect(visit.attachment.error, isNull);
      final events = (_context(visit.requests.last)['events']! as List).cast<Map>();
      final detail = events.singleWhere((event) => event['kind'] == 'screen')['detail']! as String;
      expect(detail, contains(said));
      expect(detail, contains(saw));
      expect(detail, contains('星河视频'));
      expect(detail, isNot(contains('test.video')));
      expect(detail.runes.length, lessThanOrEqualTo(160));
      resident.close();
      await visit.close();
      final reopened = await _Visit.open([
        _message(words: '是第八集灯塔亮起的那一下。'), _message(words: '继续看新一段。'),
      ], memoryPath: path, clock: () => CompanionInitiativeClock(
          wallMs: DateTime.now().millisecondsSinceEpoch, monoMs: 0, offsetMinutes: 480));
      final restoredResident = _screenStoryResident(reopened, _AmbientUi());
      await restoredResident.openMemory();
      reopened.memory.changed();
      await pumpEventQueue();
      final restored = reopened.memory.store.messages().singleWhere((message) => message['id'] == row['id']);
      expect(restored['text'], said);
      expect(restored['screen_saw'], saw);
      expect(restored['screen_app_label'], '星河视频');
      reopened.clockAt = DateTime.now().millisecondsSinceEpoch;
      await reopened.attachment.submit('刚才你说的灯塔，具体是哪段？');
      expect(reopened.attachment.error, isNull);
      final context = _context(reopened.requests.single);
      expect(context['screenLines'], [
        {'id': row['id'], 'text': said, 'saw': saw, 'app_label': '星河视频', 'said_at_utc': row['said_at_utc']},
      ], reason: 'a new process has no ephemeral screen event; its request must use the saved detail');
      final contextText = [
        for (final message in (reopened.requests.single['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final block in (message['content']! as List).cast<Map>())
              if (block['type'] == 'text' && (block['text']! as String).startsWith('<companion_context>'))
                block['text']! as String,
      ].single;
      expect(contextText, contains(r'\u003c灯塔\u003e'), reason: 'detail remains escaped JSON data in request context');
      expect(reopened.memory.store.messages().singleWhere((message) => message['id'] == row['id'])['text'], said);
      for (var i = 0; i < 8; i++) {
        reopened.memory.store.submitMessage(id: 'screen::after-reopen-$i', sessionId: reopened.memory.store.lightSessionId,
            role: 'assistant', text: '新画面第 $i 句。', saidAtUtc: reopened.clockAt, offsetMinutes: 480,
            characterId: restoredResident.characterId);
      }
      reopened.memory.changed();
      await pumpEventQueue();
      await reopened.attachment.submit('继续看新一段。');
      expect(reopened.attachment.error, isNull);
      expect(_context(reopened.requests.last).containsKey('screenLines'), isFalse,
          reason: 'detail from a screen line outside the selected eight must not survive in a side channel');
      expect(jsonEncode(reopened.requests.last), isNot(contains(saw)));
    } finally {
      observer.stop();
      native.close();
    }
  });

  test('the first full reply replays the saved detail with the original screen line',
      () => HttpOverrides.runWithHttpOverrides(() async {
    const said = '第八集的灯塔又亮了。', saw = '灯塔闪了三次';
    final fixture = await _FirstScreenVisit.open(commitScreenLines: true);
    final visit = fixture.visit;
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    visit.replies.add(_message(words: said));
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    visit.memory.changed();
    await pumpEventQueue();
    expect(await visit.agent.observeScreen(context: {
      'type': 'screen_observation', 'observed_at_ms': _now, 'capture_method': 'tree',
      'app_label': '星河视频', 'package_name': 'test.video', 'text': '第八集灯塔闪了三次。', 'saw': saw,
      // The detail belongs to the classifier's quip, so the aside keeps it only when it says that quip.
      'quip': said,
    }, isCurrentObservation: () async => true), isTrue);
    final original = visit.memory.store.messages().single;
    expect(original['text'], said);
    expect(original['screen_saw'], saw);
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    await visit.attachment.submit('哪条？');
    expect(visit.attachment.error, isNull);
    expect(fixture.writes, hasLength(1));
    expect(fixture.writes.single, {
      'sessionId': 'first-screen-session', 'id': original['id'], 'text': said,
      'saidAtUtc': original['said_at_utc'], 'source': {'provider': 'unknown', 'model': 'unknown'}, 'saw': saw,
    });
    expect(fixture.peer.prompts.single.text, '哪条？');
    expect(ambient.presented.map((line) => line.text), [said]);
  }, _Loopback()));

  for (final boundary in ['restart', 'submit preparation', 'host route', 'native stale']) {
    test('screen observer retires classified quip on $boundary', () async {
      Map<String, Object?> reading(String text) => {
        'scene': 'video',
        'mood': 'calm',
        'salience': 0.4,
        'busy': false,
        'quip': text,
        'emotion': 'neutral',
      };
      const oldQuip = '第八集这句还挺好笑。';
      const freshQuip = '这一幕接上前面的伏笔了。';
      final visit = await _Visit.open([
        _message(words: jsonEncode(reading(oldQuip))),
        _message(words: boundary == 'submit preparation' ? '我在听。' : jsonEncode(reading(freshQuip))),
      ]);
      const character = CompanionCharacter(name: '伙伴');
      const sourceKey = 'builtin:companion/whale-girl';
      visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
      final ambient = _AmbientUi()..entered = Completer<void>();
      final resident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: character,
        moves: const CompanionMoves(),
        sourceKey: sourceKey,
        ui: ambient,
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      final native = _ScreenSamplePort()..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      final clockEntered = Completer<void>();
      final releaseClock = Completer<void>();
      Future<void>? input;
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        expect(visit.requests, hasLength(1));
        expect(visit.agent.running, isFalse, reason: 'classification is decoded; only native note is held');
        switch (boundary) {
          case 'restart':
            final before = visit.memory.store.lightSessionId;
            await visit.attachment.restart();
            expect(visit.memory.store.lightSessionId, isNot(before));
          case 'submit preparation':
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_reminders, (
              call,
            ) async {
              if (call.method == 'clock') {
                clockEntered.complete();
                await releaseClock.future;
                return {'utcMs': visit.clockAt, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
              }
              return null;
            });
            input = resident.submit('先听我说这一件事。', fromFloat: true);
            await clockEntered.future.timeout(const Duration(seconds: 5));
            expect(visit.attachment.preparing, isTrue);
            expect(visit.agent.running, isFalse);
          case 'host route':
            visit.agent.screenRouteChanged();
          case 'native stale':
            native.valid = false;
        }
        final waitsOnOldNote = boundary == 'restart' || boundary == 'host route';
        if (!waitsOnOldNote) {
          native.releaseNote.complete();
          await Future<void>.delayed(Duration.zero);
          expect(ambient.presented, isEmpty);
          expect(visit.memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')), isEmpty);
        }
        expect(observer.state.value['enabled'], isTrue);
        if (boundary == 'submit preparation') {
          releaseClock.complete();
          await input;
          expect(visit.requests, hasLength(2));
          expect(resident.recentMessages.map((row) => row['text']), ['先听我说这一件事。', '我在听。']);
        }
        if (waitsOnOldNote) {
          // The new room can speak while the former native note is still pending.
          final shown = await ambient.entered!.future.then((_) => true)
              .timeout(const Duration(seconds: 8), onTimeout: () => false);
          expect(shown, isTrue, reason: 'a retired observation cannot occupy the next room');
          native.releaseNote.complete();
          await Future<void>.delayed(Duration.zero);
          expect(visit.requests, hasLength(2));
          expect(ambient.presented.single.text, freshQuip);
          expect(resident.recentMessages.single['text'], freshQuip);
        }
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        if (!releaseClock.isCompleted) releaseClock.complete();
        await input;
        observer.dispose();
        await Future<void>.delayed(Duration.zero);
        native.close();
        resident.close();
        await visit.close();
      }
      expect(visit.agent.onScreenCancelled, isNull);
    });
  }

  for (final (openAi, code) in [
    for (final openAi in [false, true])
      for (final code in ['completed empty', 'no response body', 'interrupted stream']) (openAi, code),
    (true, 'blank message'),
    for (final openAi in [false, true])
      for (final code in ['invisible message', 'visible invalid message']) (openAi, code),
    (true, 'thinking only'),
  ]) {
    test('a Full-mode screen classification uses the Host outcome before pacing (${openAi ? 'OpenAI ' : ''}$code)', () async {
      final peer = await NotesPeer.open();
      addTearDown(peer.close);
      final texts = <String>[];
      final completeMessage = const {'blank message', 'thinking only', 'invisible message', 'visible invalid message'}.contains(code);
      final terminal = completeMessage ? 'complete' : code == 'interrupted stream' ? 'incomplete' : 'provider_error';
      final cooldown = code != 'visible invalid message' && (completeMessage || code == 'completed empty');
      final provider = openAi ? 'openai-siwc' : HostModelRoute.provider;
      final model = openAi ? 'siwc-test' : companionLightModels.first;
      peer.respond = (request, body) async {
        if (request.uri.path != hostAgentPath || request.uri.queryParameters['kind'] == 'screen') {
          await NotesPeer.json(request, {}, status: 404);
          return;
        }
        if (request.method == 'GET') {
          await NotesPeer.json(request, {
            ...peer.hostModel.capability, 'provider': provider, 'model': model,
            if (openAi) 'capability': {'physicalDispatch': 'unknown', 'rawUsage': 'unavailable',
              'maxPhysicalRequests': null, 'noTools': true},
          });
          return;
        }
        final id = body!['requestId'];
        texts.add(jsonEncode(body['messages']));
        final noBody = code == 'no response body';
        final raw = !openAi && !noBody;
        final status = openAi ? null : noBody ? 204 : 200;
        final usage = {
          'provider': provider, 'model': model,
          'start_usage': raw ? {'input_tokens': 7} : null, 'final_usage': raw ? {'input_tokens': 7, 'output_tokens': 5} : null,
          'start_event': raw ? 'message_start' : null, 'final_event': raw ? 'message_delta' : null,
          'usage_semantics': raw ? 'cumulative' : 'unknown', 'input_uncached': raw ? 7 : null,
          'input_cache_read': null, 'input_cache_write': null, 'output_tokens': raw ? 5 : null,
          'stop_reason': raw ? 'end_turn' : null, 'terminal': terminal, 'complete': completeMessage, 'http_status': status,
          if (openAi) ...{'runtime_normalized_usage': [], 'runtime_normalized_usage_semantics': 'runtime-normalized-events',
            'host_adapter_handoff_at_ms': _now, 'runtime_finish_kind': completeMessage ? 'stop' : null},
        };
        final frames = [
          {'type': 'accepted', 'instanceId': HostModelRoute.instanceId, 'provider': provider, 'model': model},
          if (!openAi) {'type': 'dispatch', 'atMs': _now, 'boundary': 'fetch-invoked'},
          if (completeMessage) {'type': 'message', 'message': {
            'content': [
              if (code == 'thinking only') {'type': 'thinking', 'thinking': 'thinking'}
              else {'type': 'text', 'text': switch (code) {
                'invisible message' => '\u2068\u200b\ufe0f\u2069',
                'visible invalid message' => '\u2068♥️\u2069',
                _ => '  ',
              }},
            ],
            'stopReason': 'end_turn', 'source': {'kind': 'model', 'provider': provider, 'model': model},
          }},
          {'type': 'finish', 'dispatched': openAi ? null : true, 'dispatchAtMs': openAi ? null : _now, 'terminal': terminal,
            'complete': completeMessage, 'stopReason': usage['stop_reason'], 'httpStatus': status,
            if (openAi && code == 'completed empty') 'emptyResponseCompleted': true,
            'usage': usage, if (!completeMessage) 'error': {'code': code == 'interrupted stream' ? 'STREAM_CLOSED' : openAi && noBody ? 'MALFORMED_RESPONSE' : 'EMPTY_RESPONSE'}},
        ];
        request.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
        for (final frame in frames) {
          request.response.writeln(jsonEncode({'requestId': id, ...frame}));
        }
        await request.response.close();
      };
      SharedPreferences.setMockInitialValues({
        'companion_mode': 'full', 'companion_initiative_enabled': false,
        'companion_sessions': jsonEncode({'local:local': {'id': 'screen-room', 'full': true}}),
      });
      var elapsed = 1;
      final visit = await _Visit.open([], apiKey: '', screenElapsedMilliseconds: () => elapsed,
          connection: HostConnection(client: peer.client, isLocal: true));
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      final native = _ScreenSamplePort(frequency: 'normal')..releaseNote.complete();
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        await resident.openMemory();
        await visit.container.read(companionSessionsProvider.notifier).ready;
        await visit.container.read(companionPersonaProvider.notifier).ready;
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
        observer.start();
        await _until(() => native.reportedReasons.isNotEmpty);
        elapsed += 19999;
        await _until(() => native.samples >= 2);
        native.text = '换到了下一集。';
        await _until(() => texts.any((text) => text.contains(native.text)) &&
            native.reportedReasons.length == texts.length);
        expect(texts, hasLength(cooldown ? 2 : 3));
        if (cooldown) {
          elapsed += 20000;
          await _until(() => native.reportedReasons.length == 3);
          expect(texts, hasLength(3), reason: 'a completed empty result expires after the normal glance interval');
        }
        final rows = visit.memory.store.requests();
        expect(rows, hasLength(texts.length));
        for (final row in rows) {
          expect((row['raw_usage'] as Map)['terminal'], terminal);
          if (openAi) {
            expect(row['sent_at_ms'], isNull);
            expect(row['uncertain_at_ms'], isNotNull);
            expect(row['terminal'], 'dispatch_unknown');
          } else {
            expect(row['sent_at_ms'], isNotNull);
            expect(row['terminal'], terminal);
          }
        }
        expect(ambient.presented, isEmpty);
        expect(native.finishCalls, 0);
      } finally {
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final (label, reply, cooldown) in const [
    ('empty', '', true),
    ('invisible', '\u0000\u200d\u2060', true),
    ('visible invalid', '坏\u2060回复', false),
  ]) {
    test('a paid $label text classification uses its outcome to pace the same tree input', () async {
      var elapsed = 1000;
      final visit = await _Visit.open([for (var i = 0; i < 4; i++) _message(words: reply)],
          screenElapsedMilliseconds: () => elapsed);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      final native = _ScreenSamplePort(frequency: 'normal');
      native.releaseNote.complete();
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        await resident.openMemory();
        await visit.container.read(companionPersonaProvider.notifier).ready;
        observer.start();
        await _until(() => native.reportedReasons.isNotEmpty);
        elapsed += 19999;
        await _until(() => native.samples >= 2);
        native.text = '换到了另一集。';
        await _until(() => visit.requests.any((body) => jsonEncode(body).contains(native.text)) &&
            native.reportedReasons.length == visit.requests.length);
        expect(visit.requests, hasLength(cooldown ? 2 : 3),
            reason: 'only a completed invisible answer paces the same input');
        if (cooldown) {
          elapsed += 20000;
          await _until(() => native.reportedReasons.length >= 3);
        }
        final receipts = visit.memory.store.requests();
        expect(receipts, hasLength(3));
        expect(receipts.every((row) => row['sent_at_ms'] != null && row['terminal'] == 'complete' &&
            row['raw_usage'] != null), isTrue);
        expect(native.finishCalls, 0);
        expect(ambient.presented, isEmpty);
      } finally {
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final failure in ['no model', 'hourly quota', 'model error', 'invalid reply', 'aside error']) {
    test('screen snapshot explains $failure after the actual observation', () async {
      final reading = jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': 0.9,
        'busy': false, 'quip': failure == 'aside error' ? '' : '这一幕接上前面的伏笔了。',
        'emotion': 'neutral',
      });
      final visit = await _Visit.open([
        if (failure == 'model error')
          http.Response('Service unavailable', 503)
        else
          _message(words: failure == 'invalid reply' ? 'This is not a classification.' : reading),
        if (failure == 'aside error') http.Response('Service unavailable', 503),
      ], apiKey: failure == 'no model' ? '' : 'controlled-test-key');
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      final native = _ScreenSamplePort(
        frequency: failure == 'aside error' ? 'normal' : 'live',
        seriousPerHour: failure == 'hourly quota' ? 1 : 0,
        seriousUsed: failure == 'hourly quota' ? 1 : 0,
        observedAt: _now,
      );
      native.releaseNote.complete();
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        await resident.openMemory();
        await visit.container.read(companionPersonaProvider.notifier).ready;
        observer.start();
        await _until(() => native.samples == 1);
        if (failure == 'hourly quota') {
          await _until(() => native.seriousPermitCalls == 1);
        } else if (failure != 'no model') {
          final count = failure == 'aside error' ? 2 : 1;
          await _until(() => visit.memory.store.requests().length == count &&
              visit.memory.store.requests().every((row) => row['terminal'] != null));
        }
        // Memory/persona were opened before the real timer fired. Drain the
        // completed local callbacks, never wait for the new diagnostic itself.
        await pumpEventQueue(times: 100);
        final reason = switch (failure) {
          'no model' => 'no_model',
          'hourly quota' => 'quota',
          _ => 'request_failed',
        };
        expect({
          'lastObservedAt': observer.state.value['last_observed_at_ms'],
          'silentReason': observer.state.value['last_silent_reason'],
          'lines': ambient.presented.map((line) => line.text).toList(),
          'modelRequests': visit.requests.length,
        }, {
          'lastObservedAt': _now,
          'silentReason': reason,
          'lines': <String>[],
          'modelRequests': failure == 'no model' ? 0 : failure == 'aside error' ? 2 : 1,
        });
        if (failure != 'hourly quota') {
          expect(native.reportedReasons, contains(reason), reason: 'the real Observer must publish the failure');
        }
      } finally {
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  test('screen snapshot reports missing permission and clears it after a successful glance', () async {
    const quip = '这一幕的新转折挺有意思。';
    final visit = await _Visit.open([_message(words: jsonEncode({
      'scene': 'video', 'mood': 'calm', 'salience': 0.9,
      'busy': false, 'quip': quip, 'emotion': 'neutral',
    }))]);
    final ambient = _AmbientUi()..entered = Completer<void>();
    final resident = _screenStoryResident(visit, ambient);
    final native = _ScreenSamplePort(observedAt: _now)..sampleStatus = 'projection_required';
    native.releaseNote.complete();
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await _until(() => native.samples == 1);
      await pumpEventQueue();
      expect(observer.state.value['last_silent_reason'], 'permission_required');
      expect(observer.state.value['last_observed_at_ms'], isNull);
      expect(visit.requests, isEmpty);
      native.sampleStatus = 'observed';
      await ambient.entered!.future.timeout(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(observer.state.value['last_observed_at_ms'], _now);
      expect(observer.state.value['last_silent_reason'], isNull);
      expect(ambient.presented.single.text, quip);
      expect(visit.requests, hasLength(1));
    } finally {
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  test('cancelled screen request cannot publish a late model error', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final visit = await _Visit.open([http.Response('Service unavailable', 503)], beforeReply: (_) async {
      entered.complete();
      await release.future;
    });
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    final native = _ScreenSamplePort(observedAt: _now);
    native.releaseNote.complete();
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await entered.future.timeout(const Duration(seconds: 5));
      visit.agent.cancelScreenObservation();
      release.complete();
      await _until(() => visit.memory.store.requests().single['terminal'] != null);
      await pumpEventQueue();
      expect(native.reportedReasons, isNot(contains('request_failed')));
      expect(observer.state.value['last_silent_reason'], isNull);
      expect(ambient.presented, isEmpty);
      expect(visit.requests, hasLength(1));
    } finally {
      if (!release.isCompleted) release.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  for (final (journal, shown) in [('DELETE', true), ('WAL', true), ('DELETE', false)]) {
    test('the observer saves a screen line acknowledged during an exclusive write ($journal, shown: $shown)', () async {
      const words = '浮标上停着一只雨燕。';
      final directory = await Directory.systemTemp.createTemp('screen-acknowledgement-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final visit = await _Visit.open([_message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': .9, 'busy': false, 'quip': words, 'emotion': 'neutral',
      }))], memoryPath: path);
      final ambient = _AmbientUi()..entered = Completer<void>()..acknowledgement = Completer<bool>();
      final resident = _screenStoryResident(visit, ambient);
      final native = _ScreenSamplePort()..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      final writer = sqlite3.open(path);
      var locked = false;
      try {
        visit.database.execute('PRAGMA busy_timeout=0');
        expect(visit.database.select('PRAGMA journal_mode=$journal').single.values.single, journal.toLowerCase());
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await ambient.entered!.future.timeout(const Duration(seconds: 5));
        writer.execute('BEGIN EXCLUSIVE');
        locked = true;
        ambient.acknowledgement!.complete(shown);
        if (shown) {
          await _until(() => native.finished.isNotEmpty);
        } else {
          await _until(() => visit.memory.pendingPhoneScreenIds.isEmpty);
        }
        writer.execute('ROLLBACK');
        locked = false;
        visit.memory.flushShownScreenLines();
        expect(visit.memory.store.messages().where((row) => row['role'] == 'assistant').map((row) => row['text']),
            shown ? [words] : isEmpty);
        expect(native.finished.where((receipt) => receipt['outcome'] == 'shown'), hasLength(shown ? 1 : 0));
      } finally {
        if (locked) writer.execute('ROLLBACK');
        writer.close();
        if (!ambient.acknowledgement!.isCompleted) ambient.acknowledgement!.complete(false);
        observer.dispose();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final boundary in ['same history', 'role', 'deleted source', 'light restart']) {
    test('screen quip cache follows the actual history after $boundary', () async {
      const quip = '第八集这句还挺好笑。';
      final visit = await _Visit.open([
        for (var i = 0; i < 2; i++) _message(words: jsonEncode({
          'scene': 'video', 'mood': 'calm', 'salience': .9,
          'busy': false, 'quip': quip, 'emotion': 'neutral',
        })),
      ]);
      final ambient = _AmbientUi()..entered = Completer<void>();
      final resident = _screenStoryResident(visit, ambient);
      final native = _ScreenSamplePort()..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await ambient.entered!.future.timeout(const Duration(seconds: 5));
        await pumpEventQueue();
        expect(ambient.presented.map((line) => line.text), [quip]);
        final store = visit.memory.store;
        final first = store.messages().single;
        final oldRole = visit.attachment.characterId;
        final oldSession = store.lightSessionId;
        final oldRevision = store.archive['control_revision']! as int;
        expect(oldRole, isNotNull);
        expect(visit.agent.screenLineRepeats(quip), isTrue);
        switch (boundary) {
          case 'same history':
            break;
          case 'role':
            visit.attachment.updateCharacter(const CompanionCharacter(name: '新伙伴'), const CompanionMoves(),
              sourceKey: 'local:screen-cache-replacement');
            expect(visit.attachment.characterId, isNot(oldRole));
          case 'deleted source':
            store.deleteMessage(id: first['id']! as String, expectedSourceRev: first['source_rev']! as int);
            visit.memory.changed();
            expect(store.archive['control_revision'], greaterThan(oldRevision));
          case 'light restart':
            await visit.attachment.restart();
            expect(store.lightSessionId, isNot(oldSession));
            expect(store.archive['control_revision'], oldRevision,
              reason: 'a light conversation can change without a memory control revision');
        }
        expect(visit.agent.screenLineRepeats(quip), boundary == 'same history');
        // Both implementations complete this second real classification. A
        // missing presentation must fail below, not time out waiting for UI.
        await native.secondNoted.future.timeout(const Duration(seconds: 8));
        await pumpEventQueue();
        expect(visit.requests, hasLength(2));
        expect(store.requests().map((row) => row['terminal']), ['complete', 'complete']);
        expect(ambient.presented.map((line) => line.text), boundary == 'same history' ? [quip] : [quip, quip]);
        final current = store.modelMessages(sessionId: store.lightSessionId,
          characterId: visit.attachment.characterId, limit: 8, idPrefix: companionScreenLinePrefix);
        expect(current.map((row) => row['text']), [quip]);
        expect(current.single['character_id'], visit.attachment.characterId);
        expect(current.single['id'], boundary == 'same history' ? first['id'] : isNot(first['id']));
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  test('an old role display acknowledgement does not populate the replacement quip cache', () async {
    const quip = '第八集这句还挺好笑。';
    final visit = await _Visit.open([
      for (var i = 0; i < 2; i++) _message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': .9,
        'busy': false, 'quip': quip, 'emotion': 'neutral',
      })),
    ]);
    final acknowledged = Completer<bool>();
    final ambient = _AmbientUi()
      ..entered = Completer<void>()
      ..acknowledgement = acknowledged;
    final resident = _screenStoryResident(visit, ambient);
    final native = _ScreenSamplePort()..install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await ambient.entered!.future.timeout(const Duration(seconds: 5));
      final oldRole = visit.attachment.characterId;
      expect(visit.memory.store.messages(), isEmpty);
      visit.attachment.updateCharacter(const CompanionCharacter(name: '新伙伴'), const CompanionMoves(),
        sourceKey: 'local:screen-cache-late-replacement');
      expect(visit.attachment.characterId, isNot(oldRole));
      acknowledged.complete(true);
      ambient.acknowledgement = null;
      await pumpEventQueue();
      expect(ambient.presented.map((line) => line.text), [quip]);
      expect(visit.memory.store.messages().single['character_id'], oldRole);
      expect(visit.agent.screenLineRepeats(quip), isFalse);
      await native.secondNoted.future.timeout(const Duration(seconds: 8));
      await pumpEventQueue();
      expect(visit.requests, hasLength(2));
      expect(visit.memory.store.requests().map((row) => row['terminal']), ['complete', 'complete']);
      expect(ambient.presented.map((line) => line.text), [quip, quip]);
      final saved = visit.memory.store.messages();
      expect(saved.map((row) => row['text']), [quip, quip]);
      expect(saved.map((row) => row['character_id']), [oldRole, visit.attachment.characterId]);
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      if (!acknowledged.isCompleted) acknowledged.complete(false);
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  for (final aside in [false, true]) {
    for (final repeats in [false, true]) {
      test('late screen history is checked before display: aside=$aside, repeats=$repeats', () async {
        const words = '渡口的小船靠岸了。';
        final dir = await Directory.systemTemp.createTemp('screen-last-history-');
        final path = '${dir.path}/memory.sqlite';
        final visit = await _Visit.open([
          _message(words: jsonEncode({'scene': 'video', 'mood': 'calm', 'salience': .95, 'busy': false,
            'quip': aside ? '' : words, 'emotion': 'calm'})),
          if (aside) _message(words: words),
        ], memoryPath: path, clock: () => CompanionInitiativeClock(wallMs: _now, monoMs: 0, offsetMinutes: 0));
        final ui = _AmbientUi();
        final resident = _screenStoryResident(visit, ui);
        await resident.openMemory();
        final peer = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
        final before = peer.submitMessage(id: 'screen::edited', sessionId: peer.lightSessionId, role: 'assistant',
          text: '球场上起风了。', saidAtUtc: _now, offsetMinutes: 0, characterId: visit.attachment.characterId);
        final native = _ScreenSamplePort(frequency: 'normal')..install();
        final waiting = Completer<void>(), release = Completer<void>();
        final observer = CompanionScreenObserver(agent: visit.agent, isPresenting: () async {
          if (native.seriousPermitCalls > 0 && visit.requests.length == (aside ? 2 : 1) && !waiting.isCompleted) {
            waiting.complete();
            await release.future;
          }
          return false;
        });
        try {
          observer.start();
          await native.noted.future.timeout(const Duration(seconds: 8));
          native.releaseNote.complete();
          await waiting.future.timeout(const Duration(seconds: 8));
          final latest = repeats ? words : '树梢有一只白鹭。';
          if (aside) {
            peer.submitMessage(id: 'screen::other-display', sessionId: peer.lightSessionId, role: 'assistant',
              text: latest, saidAtUtc: _now, offsetMinutes: 0, characterId: visit.attachment.characterId);
          } else {
            peer.editMessage(id: before['id']! as String, expectedSourceRev: 1, text: latest);
          }
          release.complete();
          await _until(() => native.finished.isNotEmpty);
          expect(ui.presented.map((line) => line.text), repeats ? isEmpty : [words]);
          expect(native.finished.single['outcome'], repeats ? 'skipped' : 'shown');
          expect(visit.memory.store.messages().where((r) => r['text'] == words), hasLength(1));
          expect(visit.requests, hasLength(aside ? 2 : 1));
        } finally {
          if (!native.releaseNote.isCompleted) native.releaseNote.complete();
          if (!release.isCompleted) release.complete();
          observer.dispose();
          await pumpEventQueue();
          native.close();
          peer.close();
          resident.close();
          await visit.close();
          await dir.delete(recursive: true);
        }
      });
    }
  }

  for (final scenario in ['new lease', 'same lease retry', 'reused token later']) {
    test('the floating chat keeps the presentation identity of each screen quip: $scenario', () async {
      const first = '水壶响起来了。';
      final retry = scenario == 'same lease retry';
      final second = retry ? first : '远处的云正在翻过山脊。';
      var elapsed = 0;
      http.Response classified(String words) => _message(words: jsonEncode({
        'scene': 'reading', 'mood': 'calm', 'salience': .9, 'busy': false, 'quip': words, 'emotion': 'neutral',
      }));
      final visit = await _Visit.open(
        [classified(first), classified(second)],
        clock: () => CompanionInitiativeClock(wallMs: _now, monoMs: elapsed, offsetMinutes: 0),
        screenElapsedMilliseconds: () => elapsed,
      );
      final ambient = _AmbientUi();
      if (retry) ambient.acknowledgement = Completer<bool>()..complete(false);
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final native = _ScreenSamplePort(observedAt: _now);
      if (scenario != 'new lease') native.sampleId = (_) => 'same-sample';
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await _until(() => ambient.presented.length == 1);
        await pumpEventQueue();
        ambient.acknowledgement = null;
        if (scenario == 'reused token later') native.observedAt = _now + 1;
        elapsed += 60000;
        await _until(() => ambient.presented.length == 2);
        await pumpEventQueue();
        expect(ambient.presented.map((line) => line.text), [first, second]);
        final ids = [for (final line in ambient.presented) line.id];
        expect(ids[1] == ids[0], retry, reason: 'a tucked reply stays tucked only for that presentation');
        final log = {for (final line in ambient.presented) line.id: line.text};
        expect(log.values, retry ? [first] : [first, second]);
        expect(visit.memory.store.messages().where((row) => (row['id'] as String).startsWith('screen:'))
            .map((row) => row['text']), retry ? [first] : [first, second]);
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  test('an observation without a sample token never creates a floating chat row', () async {
    const words = '灯光照到了书页上。';
    final visit = await _Visit.open([
      _message(words: jsonEncode({
        'scene': 'reading', 'mood': 'calm', 'salience': .9, 'busy': false, 'quip': words, 'emotion': 'neutral',
      })),
    ]);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    final native = _ScreenSamplePort(observedAt: _now)
      ..sampleId = ((number) => number == 1 ? null : 'live-sample')
      ..install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 8));
      native.releaseNote.complete();
      await _until(() => ambient.presented.isNotEmpty);
      expect(native.samples, 2);
      expect(visit.requests, hasLength(1));
      expect(ambient.presented.map((line) => line.text), [words]);
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  test('an ordinary route cancellation keeps a quip that saved history no longer covers', () async {
    const quip = '第八集这句还挺好笑。';
    var wall = _now;
    final visit = await _Visit.open([
      for (var i = 0; i < 2; i++) _message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': .9,
        'busy': false, 'quip': quip, 'emotion': 'neutral',
      })),
    ], clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: 0, offsetMinutes: 480));
    final ambient = _AmbientUi()..entered = Completer<void>();
    final resident = _screenStoryResident(visit, ambient);
    final native = _ScreenSamplePort()..install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await ambient.entered!.future.timeout(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(ambient.presented.map((line) => line.text), [quip]);
      final revision = visit.memory.store.archive['control_revision'];
      final session = visit.memory.store.lightSessionId;
      // These are actual later displays and SQLite writes. Only the first
      // line came through this Observer and filled its local short cache.
      for (var i = 0; i < 8; i++) {
        expect(await visit.agent.presentScreenQuip(
          text: '这一页的补充画面$i。', emotion: 'neutral', observedAtMs: _now + i,
          source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'),
        ), isTrue);
      }
      // Saved history looks back 30 minutes of wall time; a clock moved
      // forward leaves only the Observer's elapsed-time cache to catch it.
      wall += 31 * 60 * 1000;
      expect(visit.agent.screenLineRepeats(quip), isFalse);
      visit.agent.screenRouteChanged();
      expect(visit.memory.store.archive['control_revision'], revision);
      expect(visit.memory.store.lightSessionId, session);
      await native.secondNoted.future.timeout(const Duration(seconds: 8));
      await pumpEventQueue();
      expect(visit.requests, hasLength(2));
      expect(visit.memory.store.requests().map((row) => row['terminal']), ['complete', 'complete']);
      expect(ambient.presented, hasLength(9));
      expect(ambient.presented.where((line) => line.text == quip), hasLength(1));
      expect(native.seriousPermitCalls, 1, reason: 'ordinary cancellation did not make the cached quip new');
      expect(visit.memory.store.messages(), hasLength(9));
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  for (final frequency in ['quiet', 'normal', 'chatty', 'live']) {
    test(
      'screen observer presents the classifier quip before any aside in $frequency',
      () async {
        const quip = '这一幕的新转折挺有意思。';
        final native = _ScreenSamplePort(frequency: frequency, seriousPerHour: 10, seriousUsed: 9);
        final releaseAside = Completer<void>();
        var responses = 0;
        final visit = await _Visit.open(
          [
            _message(words: jsonEncode({
              'scene': 'video',
              'mood': 'calm',
              'salience': 0.9,
              'busy': false,
              'quip': quip,
              'emotion': 'neutral',
            })),
            _message(words: '不应等这次额外请求。'),
          ],
          beforeReply: (_) async {
            if (++responses == 2) await releaseAside.future;
          },
        );
        const character = CompanionCharacter(name: '伙伴');
        const sourceKey = 'builtin:companion/whale-girl';
        visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
        expect(visit.agent.screenLineRepeats(quip), isFalse);
        final ambient = _AmbientUi();
        final resident = visit.agent.retainAlwaysOn(
          root: Future.value(visit.root),
          character: character,
          moves: const CompanionMoves(),
          sourceKey: sourceKey,
          ui: ambient,
          mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
        );
        native.install();
        final observer = CompanionScreenObserver(agent: visit.agent);
        try {
          observer.start();
          await native.noted.future.timeout(const Duration(seconds: 5));
          expect(visit.requests, hasLength(1));
          final input = jsonDecode(((visit.requests.single['messages']! as List).single as Map)['content']! as String) as Map;
          expect((input['screen_observation'] as Map)['frequency'], frequency);
          expect(native.seriousPermitCalls, 0);
          native.releaseNote.complete();
          // Both versions reach this boundary: a wrong second request is held
          // at HTTP, so the visible-line assertion also proves immediacy.
          await _until(() => visit.requests.length >= 2 || ambient.presented.isNotEmpty);
          await Future<void>.delayed(Duration.zero);
          expect({
            'modelRequests': visit.requests.length,
            'lines': ambient.presented.map((line) => line.text).toList(),
            'seriousRequests': native.seriousPermitCalls,
            'seriousUsed': native.seriousUsed,
          }, {
            'modelRequests': 1,
            'lines': [quip],
            'seriousRequests': 1,
            'seriousUsed': 10,
          });
        } finally {
          if (!native.releaseNote.isCompleted) native.releaseNote.complete();
          if (!releaseAside.isCompleted) releaseAside.complete();
          observer.dispose();
          await pumpEventQueue();
          native.close();
          resident.close();
          await visit.close();
        }
      },
    );
  }

  for (final visible in [
    'app', 'title', 'matching_app_with_other_title', 'other_app_with_matching_title', 'unrelated', 'unknown',
  ]) {
    test('native screen $visible reaches both memory selections and model requests', () async {
      final matchesApp = visible == 'app' || visible == 'matching_app_with_other_title';
      final matchesTitle = visible == 'title' || visible == 'other_app_with_matching_title';
      const ranking = MethodChannel('test/screen_observation_labels');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final queries = <String>[];
      messenger.setMockMethodCallHandler(ranking, (call) async {
        if (call.method == 'load') return {'modelKey': 'screen-label-test', 'dimensions': 512};
        if (call.method == 'unload') return null;
        final args = Map<String, Object?>.from(call.arguments as Map);
        final texts = (args['texts']! as List).cast<String>();
        if (args['query'] == true) queries.addAll(texts);
        return [for (final _ in texts) List<double>.filled(512, 0)..[0] = 1];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(ranking, null));
      const aside = '那个转折确实有意思。';
      final native = _ScreenSamplePort(
        frequency: 'normal',
        appLabel: matchesApp ? '星河视频'
            : visible == 'unrelated' || visible == 'other_app_with_matching_title' ? '晴天预报' : null,
        windowTitle: matchesTitle ? '灯塔谜题'
            : visible == 'unrelated' || visible == 'matching_app_with_other_title' ? '气象雷达' : null,
      );
      final visit = await _Visit.open([
        _message(words: jsonEncode({
          'scene': 'video', 'mood': 'calm', 'salience': 0.9,
          'busy': false, 'quip': '', 'emotion': 'neutral',
        })),
        _message(words: aside),
      ], memoryEmbeddings: CompanionMemoryEmbeddings(channel: ranking, supported: true));
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final story = _rememberScreenStory(visit, resident.characterId!, 1,
          '一起在星河视频看灯塔谜题，你说那个转折很妙。', const []);
      final unrelated = _rememberScreenStory(visit, resident.characterId!, 2,
          '一起在纸舟阅读看登山小说，我们聊过山谷。', const []);
      expect(story['keywords'], isEmpty);
      visit.memory.changed();
      await pumpEventQueue();
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        expect(visit.requests, hasLength(1));
        final input = jsonDecode(
          ((visit.requests.single['messages']! as List).single as Map)['content']! as String,
        ) as Map;
        final observed = input['screen_observation']! as Map;
        expect(observed['app_label'], native.appLabel);
        expect(observed['window_title'], native.windowTitle);
        expect(observed['package_name'], 'test.video');
        expect(observed['text'], '正在看第八集。');
        final expected = matchesApp || matchesTitle ? [story['id']] : <Object?>[];
        List<Object?> stories(Map<String, Object?> request) => _screenStoryRequestItems(request)
            .where((row) => row['collection'] == 'our_story').map((row) => row['id']).toList();
        expect(stories(visit.requests.single), expected);
        expect(stories(visit.requests.single), isNot(contains(unrelated['id'])));
        native.releaseNote.complete();
        await _until(() => visit.requests.length >= 2 && !visit.agent.running);
        expect(visit.requests, hasLength(2));
        expect((_context(visit.requests.last)['screenObservation']! as Map)['app_label'], native.appLabel);
        expect((_context(visit.requests.last)['screenObservation']! as Map)['window_title'], native.windowTitle);
        expect(stories(visit.requests.last), expected);
        final query = [
          if (native.appLabel != null) native.appLabel!,
          if (native.windowTitle != null) native.windowTitle!,
          '正在看第八集。',
        ].join('\n');
        expect(queries, isNotEmpty);
        expect(queries, everyElement(query));
        expect(ambient.presented.map((line) => line.text), [aside]);
        expect(visit.memory.store.messages().last['text'], aside);
        expect(visit.memory.store.cards().map((row) => row['id']), containsAll([story['id'], unrelated['id']]));
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final (name, first, second, show) in [
    ('winning score with its unit', '主队拿到的比分是三十一比二十分获胜，看台上响起掌声。', '主队拿到的比分是31:20分获胜，看台上响起掌声。', false),
    ('points gap changed', '旧录像的比分是十一比二十分差九分，先看这次进攻。', '旧录像的比分是11:2分差九分，先看这次进攻。', true),
    ('close game in words', '场上的比分二比一十分胶着，双方都在等下次机会。', '场上的比分2:1十分胶着，双方都在等下次机会。', false),
    ('ten goals in digits', '场上的比分二比一十分胶着，双方都在等下次机会。', '场上的比分2:10十分胶着，双方都在等下次机会。', true),
    ('away', '右上角的比分牌写着一比零，球迷们都盯着那块牌子。', '右上角的比分牌写着一比一，球迷们都盯着那块牌子。', true),
    ('home', '右上角的比分牌写着一比零，球迷们都盯着那块牌子。', '右上角的比分牌写着二比零，球迷们都盯着那块牌子。', true),
    ('correction', '右上角的比分牌写着一比一，球迷们都盯着那块牌子。', '右上角的比分牌写着一比零，球迷们都盯着那块牌子。', true),
    ('unchanged', '右上角的比分牌写着一比零，球迷们都盯着那块牌子。', '右上角的比分牌写着一比零，球迷们都盯着那块牌子！', false),
    ('ordinary comparison', '这两段花絮挺热闹，一场比一场好看。', '这两段花絮挺热闹，一场比一场更好看。', false),
    ('clock', '时钟显示12:01，镜头里的观众还在看台等。', '时钟显示12:02，镜头里的观众还在看台等。', false),
  ]) {
    test('a screen score written with Chinese numerals reaches the room and history: $name', () async {
      var elapsed = 100000;
      http.Response classify(String words) => _message(
        words: jsonEncode({
          'scene': 'video',
          'mood': 'calm',
          'salience': .9,
          'busy': false,
          'quip': words,
          'emotion': 'neutral',
        }),
      );
      final visit = await _Visit.open(
        [classify(first), classify(second)],
        clock: () => CompanionInitiativeClock(wallMs: _now + elapsed, monoMs: elapsed, offsetMinutes: 480),
        screenElapsedMilliseconds: () => elapsed,
      );
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final native = _ScreenSamplePort(frequency: 'normal')..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      bool complete(int count) =>
          visit.requests.length == count &&
          !visit.agent.running &&
          visit.memory.store.requests().length == count &&
          visit.memory.store.requests().every((row) => row['state'] == 'finished' && row['terminal'] == 'complete');
      List<String> saved() => [
        for (final row in visit.memory.store.messages())
          if ((row['id']! as String).startsWith('screen:')) row['text']! as String,
      ];
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await _until(() => complete(1) && saved().length == 1);
        await pumpEventQueue();
        final history = visit.agent.screenLineRepeats(second);
        elapsed += companionScreenTempos['normal']!.aside;
        await _until(() => native.notes == 2 && complete(2));
        await pumpEventQueue(times: 80);
        final shown = [for (final item in ambient.presented) item.text];
        expect(
          visit.requests,
          hasLength(2),
          reason: 'both classifications completed before checking the visible lines',
        );
        expect(native.samples, 2);
        expect(shown, [first, if (show) second]);
        expect(saved(), shown);
        expect(history, !show);
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final (name, first, aside, next, changed) in [
    ('18 remaining', '这一轮测试还剩18个失败。', '这一轮测试还剩1个失败。', '这一轮测试还剩18个失败。', true),
    ('1 remaining', '这一轮测试还剩18个失败。', '这一轮测试还剩1个失败。', '这一轮测试还剩1个失败。', false),
    ('overlapping wording', '这一轮测试里还剩18个失败，继续看日志。', '这一轮构建里还剩1个错误，继续看日志。',
      '这一轮测试里还剩18个错误，继续看日志。', true),
  ]) {
    test('screen observer compares a quip with the actual latest aside: $name', () async {
      var elapsed = 100000;
      http.Response classified(String quip) => _message(words: jsonEncode({
        'scene': 'coding', 'mood': 'calm', 'salience': .9,
        'busy': false, 'quip': quip, 'emotion': 'neutral',
      }));
      final visit = await _Visit.open([
        classified(first),
        classified(''),
        _message(words: aside),
        classified(next),
      ],
        clock: () => CompanionInitiativeClock(wallMs: _now + elapsed, monoMs: elapsed, offsetMinutes: 480),
        screenElapsedMilliseconds: () => elapsed,
      );
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final native = _ScreenSamplePort(frequency: 'normal')..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      List<String> savedLines() => [
        for (final row in visit.memory.store.messages())
          if ((row['id']! as String).startsWith('screen:')) row['text']! as String,
      ];
      bool settled(int expectedRequests) => visit.requests.length == expectedRequests &&
        !visit.agent.running && visit.memory.store.requests().length == expectedRequests &&
        visit.memory.store.requests().every((row) => row['state'] == 'finished' && row['terminal'] == 'complete');
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await _until(() => settled(1) && savedLines().length == 1);
        await pumpEventQueue();
        expect(ambient.presented.map((line) => line.text), [first]);
        expect(ambient.presented.single.id, startsWith('screen-quip:'));
        expect(savedLines(), [first], reason: 'the real Observer must seed its local quip history');

        elapsed += companionScreenTempos['normal']!.aside;
        await _until(() => settled(3) && savedLines().length == 2);
        await pumpEventQueue();
        expect(native.samples, 2);
        expect(ambient.presented.map((line) => line.text), [first, aside]);
        expect(ambient.presented.last.id, startsWith('screen-aside:'));
        expect(_context(visit.requests[2])['screenObservation'], containsPair('quip', ''));
        expect(savedLines(), [first, aside]);
        expect(visit.agent.screenLineRepeats(next), !changed,
          reason: 'the persisted latest similar line includes the actual aside');
        expect(visit.agent.screenLineRepeats(aside), isTrue);

        elapsed += companionScreenTempos['normal']!.aside;
        // Both implementations finish the same third classification. Waiting
        // for a third visible line would turn the target failure into a timeout.
        await _until(() => native.notes == 3 && settled(4));
        await pumpEventQueue(times: 100);
        final expected = [first, aside, if (changed) next];
        expect(visit.requests, hasLength(4));
        expect(native.samples, 3);
        expect(ambient.presented.map((line) => line.text), expected,
          reason: 'changed numbers are news after the actual aside; the same numbers are still a repeat');
        expect(savedLines(), expected);
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final lateAck in [false, true]) {
    test('a shown aside stays in its original role when the acknowledgement is late=$lateAck', () async {
      const line = '这一轮测试还剩18个失败。';
      var elapsed = 100000;
      http.Response classified(String quip) => _message(words: jsonEncode({
        'scene': 'coding', 'mood': 'calm', 'salience': .9,
        'busy': false, 'quip': quip, 'emotion': 'neutral',
      }));
      final visit = await _Visit.open([classified(''), _message(words: line), classified(line)],
        clock: () => CompanionInitiativeClock(wallMs: _now + elapsed, monoMs: elapsed, offsetMinutes: 480),
        screenElapsedMilliseconds: () => elapsed,
      );
      final acknowledged = Completer<bool>();
      final ambient = _AmbientUi()
        ..entered = Completer<void>()
        ..acknowledgement = lateAck ? acknowledged : null;
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final native = _ScreenSamplePort(frequency: 'normal')..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      final store = visit.memory.store;
      bool settled(int expectedRequests) => visit.requests.length == expectedRequests && !visit.agent.running &&
        store.requests().length == expectedRequests &&
        store.requests().every((row) => row['state'] == 'finished' && row['terminal'] == 'complete');
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await ambient.entered!.future.timeout(const Duration(seconds: 5));
        expect(ambient.presented.single.id, startsWith('screen-aside:'));
        if (!lateAck) await _until(() => settled(2));
        expect(store.messages(), lateAck ? isEmpty : hasLength(1));
        final oldRole = visit.attachment.characterId;
        expect(oldRole, isNotNull);
        visit.attachment.updateCharacter(const CompanionCharacter(name: '新伙伴'), const CompanionMoves(),
          sourceKey: 'local:screen-aside-replacement');
        expect(visit.attachment.characterId, isNot(oldRole));
        if (lateAck) {
          acknowledged.complete(true);
          ambient.acknowledgement = null;
        }
        await _until(() => settled(2));
        await pumpEventQueue();
        expect(ambient.presented.map((shown) => shown.text), [line]);
        expect(store.messages(), hasLength(1));
        expect(store.messages().single['character_id'], oldRole);
        expect(visit.agent.screenLineRepeats(line), isFalse);

        elapsed += companionScreenTempos['normal']!.aside;
        await _until(() => native.notes == 2 && settled(3));
        await pumpEventQueue(times: 100);
        expect(native.samples, 2);
        expect(visit.requests, hasLength(3));
        expect(ambient.presented.map((shown) => shown.text), [line, line],
          reason: 'only the current role history may suppress its new quip');
        final current = store.modelMessages(sessionId: store.lightSessionId,
          characterId: visit.attachment.characterId, idPrefix: companionScreenLinePrefix);
        expect(current.map((row) => row['text']), [line]);
        expect(current.single['character_id'], visit.attachment.characterId);
        expect(store.messages(), hasLength(2));
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        if (!acknowledged.isCompleted) acknowledged.complete(false);
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final withWeather in [false, true]) {
    for (final returnsToFirst in [false, true]) {
      test('a newer committed screen line decides the next count (weather: $withWeather, changed back: $returnsToFirst)', () async {
        const first = '这一轮测试还剩18个失败。';
        const next = '这一轮测试还剩1个失败。';
        const weather = '草坪上停着一只白鹭。';
        final candidate = returnsToFirst ? first : next;
        final dir = await Directory.systemTemp.createTemp('screen-history-order-');
        final path = '${dir.path}/memory.sqlite';
        var elapsed = 100000;
        final visit = await _Visit.open([
          for (final text in [first, if (withWeather) weather, candidate])
            _message(words: jsonEncode({
              'scene': 'coding', 'mood': 'calm', 'salience': .99, 'busy': false, 'quip': text, 'emotion': 'calm',
            })),
        ], memoryPath: path, clock: () => CompanionInitiativeClock(
          wallMs: _now + elapsed, monoMs: elapsed, offsetMinutes: 480,
        ), screenElapsedMilliseconds: () => elapsed);
        final ui = _AmbientUi();
        final resident = _screenStoryResident(visit, ui);
        await resident.openMemory();
        final native = _ScreenSamplePort(frequency: 'normal')..install();
        final other = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now + elapsed);
        final observer = CompanionScreenObserver(agent: visit.agent);
        try {
          observer.start();
          await native.noted.future.timeout(const Duration(seconds: 8));
          native.releaseNote.complete();
          await _until(() => native.finished.length == 1);
          final archive = other.archive;
          other.saveShownScreenOriginal((
            id: 'screen::other-resident',
            history: (id: archive['id']! as String, cutoff: archive['history_after_seq']! as int),
            words: next, sessionId: other.lightSessionId, characterId: visit.attachment.characterId,
            hostKey: null, saidAtUtc: _now + elapsed, offsetMinutes: 480, saw: null, appLabel: null,
          ));
          for (var i = 1; i <= (withWeather ? 2 : 1); i++) {
            elapsed += companionScreenTempos['normal']!.aside;
            await _until(() => native.finished.length == i + 1);
          }
          expect(ui.presented.map((line) => line.text), [first, if (withWeather) weather, if (returnsToFirst) first]);
          expect(native.finished.last['outcome'], returnsToFirst ? 'shown' : 'skipped');
          final saved = other.messages().where((r) => (r['id']! as String).startsWith('screen:'));
          expect(saved.map((r) => r['text']), [first, next, if (withWeather) weather, if (returnsToFirst) first]);
        } finally {
          if (!native.releaseNote.isCompleted) native.releaseNote.complete();
          observer.dispose();
          await pumpEventQueue();
          native.close();
          resident.close();
          await visit.close();
          other.close();
          await dir.delete(recursive: true);
        }
      });
    }
  }

  for (final (asAside, count, modeChanges, change) in [
    for (final asAside in [false, true]) for (final count in [18, 1]) (asAside, count, true, ''),
    for (final change in ['', 'an unrelated pinned memory', 'a corrected screen source', 'an erased screen source'])
      (false, 1, false, change),
  ]) {
    test('a shown unsaved quip decides the next ${asAside ? 'aside' : 'quip'} with $count remaining '
        'after ${modeChanges ? 'mode changes and storage failure' : 'storage failure'}${change.isEmpty ? '' : ' and $change'}', () async {
      const first = '这一轮测试还剩18个失败。';
      const unsaved = '这一轮测试还剩1个失败。';
      final next = '这一轮测试还剩$count个失败。';
      var elapsed = 100000;
      http.Response classified(String quip) => _message(words: jsonEncode({
        'scene': 'coding', 'mood': 'calm', 'salience': .9,
        'busy': false, 'quip': quip, 'emotion': 'neutral',
      }));
      final visit = await _Visit.open([
        classified(first), classified(unsaved), classified(asAside ? '' : next),
        if (asAside) _message(words: next),
      ],
        clock: () => CompanionInitiativeClock(wallMs: _now + elapsed, monoMs: elapsed, offsetMinutes: 480),
        screenElapsedMilliseconds: () => elapsed,
      );
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final native = _ScreenSamplePort(frequency: 'normal')..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      final store = visit.memory.store;
      final acknowledged = Completer<bool>();
      List<String> savedLines() => [
        for (final row in store.messages())
          if ((row['id']! as String).startsWith('screen:')) row['text']! as String,
      ];
      bool settled(int expectedRequests) => visit.requests.length == expectedRequests && !visit.agent.running &&
        store.requests().length == expectedRequests &&
        store.requests().every((row) => row['state'] == 'finished' && row['terminal'] == 'complete');
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await _until(() => settled(1) && savedLines().length == 1);
        await pumpEventQueue();
        expect(ambient.presented.map((line) => line.text), [first]);
        expect(savedLines(), [first]);
        ambient
          ..entered = Completer<void>()
          ..acknowledgement = acknowledged;
        elapsed += companionScreenTempos['normal']!.aside;
        await ambient.entered!.future.timeout(const Duration(seconds: 5));
        expect(ambient.presented.last.id, startsWith('screen-quip:'));
        expect(visit.requests, hasLength(2));
        expect(native.samples, 2);
        expect(savedLines(), [first]);

        final current = visit.attachment.captureCurrent();
        final owner = visit.memory;
        final role = visit.attachment.characterId;
        expect(role, isNotNull);
        final session = store.lightSessionId;
        final revision = store.archive['control_revision']! as int;
        if (modeChanges) {
          for (final mode in [CompanionMode.full, CompanionMode.light]) {
            await visit.container.read(companionModeProvider.notifier).choose(mode);
            visit.agent.modelRouteChanged();
          }
        }
        expect(current(), !modeChanges);
        visit.database.execute(
          "CREATE TRIGGER reject_screen_line BEFORE INSERT ON memory_messages "
          "WHEN NEW.id LIKE 'screen:%' BEGIN SELECT RAISE(ABORT,'fixture screen save'); END",
        );
        expect(visit.attachment.memory, same(owner));
        expect(visit.attachment.characterId, role);
        expect(store.lightSessionId, session);
        expect(store.archive['control_revision'], revision);
        expect(visit.attachment.light, isTrue);
        expect(visit.requests, hasLength(2), reason: 'no Host model or new screen request ran during the held ACK');
        expect(native.samples, 2);
        expect(store.requests().map((row) => row['terminal']), ['complete', 'complete']);
        acknowledged.complete(true);
        ambient.acknowledgement = null;
        await pumpEventQueue(times: 100);
        expect(ambient.presented.map((line) => line.text), [first, unsaved]);
        expect(savedLines(), [first], reason: 'the actual second presentation has not reached SQLite');
        visit.database.execute('DROP TRIGGER reject_screen_line');
        expect(visit.agent.screenLineRepeats(first), isTrue);
        expect(visit.agent.screenLineRepeats(unsaved), isFalse);
        const corrected = '更正后的画面说明。';
        if (change.isNotEmpty) {
          final cutoff = store.archive['history_after_seq'];
          final firstId = store.messages().single['id'] as String;
          if (change == 'a corrected screen source') {
            store.editMessage(id: firstId, expectedSourceRev: 1, text: corrected);
          } else if (change == 'an erased screen source') {
            store.deleteMessage(id: firstId, expectedSourceRev: 1);
          } else {
            store.saveManual(
              const CompanionMemory(id: '65878ac3-81ce-4964-b5fe-75cf9e21e2a7', text: '蓝色雨伞', pinned: true),
              expectedRowRev: null, currentValueChange: true, realityKnown: true,
            );
          }
          visit.memory.changed();
          expect(store.archive['history_after_seq'] == cutoff, change != 'an erased screen source');
          expect(store.archive['control_revision'], greaterThan(revision));
        }

        elapsed += companionScreenTempos['normal']!.aside;
        final requestCount = asAside ? 4 : 3;
        await _until(() => native.notes == 3 && settled(requestCount));
        await pumpEventQueue(times: 100);
        expect(visit.requests, hasLength(requestCount));
        expect(native.samples, 3);
        final repeat = count == 18 || change == 'a corrected screen source' || change == 'an erased screen source';
        expect(ambient.presented.map((line) => line.text), [first, unsaved, if (repeat) next],
          reason: 'the latest actual speech decides, even when older SQLite history disagrees');
        expect(savedLines(), [
          if (change != 'an erased screen source') change == 'a corrected screen source' ? corrected : first,
          if (repeat) next,
        ]);
      } finally {
        visit.database.execute('DROP TRIGGER IF EXISTS reject_screen_line');
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        if (!acknowledged.isCompleted) acknowledged.complete(false);
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final (words, op) in [('别看了', 'pause'), ('先别吵', 'mute')]) {
    test('committed screen command takes effect during preparation: $op', () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      Future<void> hold() {
        entered.complete();
        return release.future;
      }
      final visit = await _Visit.open([], extra: [
        if (op == 'pause') companionPersonaProvider.overrideWith(() => _HeldPersona(hold)),
      ]);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final commands = <String>[];
      messenger.setMockMethodCallHandler(_ScreenSamplePort.states, (_) async => null);
      messenger.setMockMethodCallHandler(_ScreenSamplePort.phone, (call) async {
        if (call.method == 'companionPhoneTools' && op == 'mute') await hold();
        if (call.method != 'companionScreenState') return null;
        final command = (call.arguments as Map?)?['op'];
        if (command == 'pause' || command == 'mute') commands.add(command as String);
        return {
          'enabled': !commands.contains('pause'),
          'resident_active': true,
          if (commands.contains('mute')) 'muted_until_ms': DateTime.now().millisecondsSinceEpoch + 3600000,
        };
      });
      final observer = CompanionScreenObserver(agent: visit.agent);
      Future<void>? submission;
      try {
        observer.start();
        await _until(() => observer.state.value['resident_active'] == true);
        expect(observer.state.value['enabled'], isTrue);
        submission = visit.attachment.submit(words);
        await entered.future.timeout(const Duration(seconds: 5));
        expect(visit.userSource['text'], words);
        expect(visit.attachment.preparing, isTrue);
        if (op == 'pause') {
          expect(observer.state.value['enabled'], isFalse);
          release.completeError(StateError('persona preparation failed'));
        } else {
          expect(observer.state.value['muted_until_ms'], greaterThan(DateTime.now().millisecondsSinceEpoch));
          visit.attachment.stop();
          release.complete();
        }
        await submission;
        expect(commands, [op]);
        expect(visit.requests, isEmpty);
        if (op == 'pause') expect(visit.ui.failures.single.retry, words);
      } finally {
        if (!release.isCompleted) release.complete();
        await submission;
        observer.dispose();
        await pumpEventQueue();
        messenger.setMockMethodCallHandler(_ScreenSamplePort.states, null);
        messenger.setMockMethodCallHandler(_ScreenSamplePort.phone, null);
        await visit.close();
      }
    });
  }

  test('retrying a saved message keeps the time of the actual reply', () async {
    const words = '先别吵';
    var elapsed = 100000;
    final visit = await _Visit.open([
      http.Response('Temporary model failure', 503),
      _message(words: '好，我们接着看。'),
    ], screenElapsedMilliseconds: () => elapsed);
    final spoken = <String>[];
    visit.agent.onScreenUserText = spoken.add;
    try {
      await visit.attachment.submit(words);
      expect(visit.attachment.error, isNotNull);
      final source = visit.userSource;
      expect(visit.agent.lastUserReplyElapsedMs, 100000);
      elapsed += 120000;
      await visit.attachment.submit(words);
      expect(visit.userSource, source, reason: 'the retry reuses the saved words');
      expect(visit.agent.lastUserReplyElapsedMs, 100000);
      expect(spoken, [words], reason: 'only newly committed words reach the screen observer');
    } finally {
      await visit.close();
    }
  });

  for (final interaction in ['none', 'pet', 'snack', 'play', 'failed words', 'reply']) {
    test('screen asides require actual words rather than a nonverbal interaction: $interaction', () async {
      var elapsed = 100000;
      final replied = interaction == 'reply';
      const aside = '你刚才说的那个转折，这里又接上了。';
      final visit = await _Visit.open([
        if (replied) _message(words: '我们接着看。'),
        _message(words: jsonEncode({
          'scene': 'video', 'mood': 'calm', 'salience': .8,
          'busy': false, 'quip': '', 'emotion': 'neutral',
        })),
        _message(words: aside),
      ], screenElapsedMilliseconds: () => elapsed);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      if (replied) {
        await visit.attachment.submit('刚才那个转折真有意思。');
        expect(visit.attachment.error, isNull);
      } else if (interaction == 'failed words') {
        visit.database.execute(
          "CREATE TRIGGER reject_user_words BEFORE INSERT ON memory_messages "
          "WHEN NEW.role='user' BEGIN SELECT RAISE(ABORT,'fixture user save'); END",
        );
        try {
          await visit.attachment.submit('还没有成功交给她的话。');
        } finally {
          visit.database.execute('DROP TRIGGER reject_user_words');
        }
        expect(visit.memory.store.messages().where((row) => row['role'] == 'user'), isEmpty);
        expect(visit.requests, isEmpty);
      } else if (interaction != 'none') {
        visit.attachment.event(interaction);
      }
      expect(visit.agent.lastUserInteractionAt, interaction == 'none' ? isNull : isNotNull,
        reason: 'touches and failed submissions still count as interaction');
      expect(visit.agent.lastUserInteractionElapsedMs, interaction == 'none' ? isNull : elapsed);
      elapsed += 4000;
      // Start after the interaction: the current visit must retain actual words
      // even when the Observer was not around for its user-text callback.
      final native = _ScreenSamplePort(frequency: 'normal')..install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        if (replied) await _until(() => ambient.presented.isNotEmpty);
        await pumpEventQueue(times: 100);
        expect(visit.requests, hasLength(replied ? 3 : 1));
        expect(native.seriousPermitCalls, replied ? 1 : 0);
        expect(ambient.presented.map((line) => line.text), replied ? [aside] : isEmpty);
        expect(visit.memory.store.messages().where((row) =>
          (row['id']! as String).startsWith('screen:')).map((row) => row['text']), replied ? [aside] : isEmpty);
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final sample in [
    (frequency: 'quiet', salience: .79, busy: false, nativeBusy: false, shown: false),
    (frequency: 'normal', salience: .69, busy: false, nativeBusy: false, shown: false),
    (frequency: 'quiet', salience: .8, busy: false, nativeBusy: false, shown: true),
    (frequency: 'normal', salience: .7, busy: false, nativeBusy: false, shown: true),
    (frequency: 'normal', salience: .84, busy: true, nativeBusy: false, shown: false),
    (frequency: 'quiet', salience: .84, busy: false, nativeBusy: true, shown: false),
    (frequency: 'normal', salience: .84, busy: false, nativeBusy: null, shown: false),
    (frequency: 'normal', salience: .85, busy: true, nativeBusy: true, shown: true),
    (frequency: 'chatty', salience: .4, busy: true, nativeBusy: true, shown: true),
    (frequency: 'live', salience: .4, busy: true, nativeBusy: true, shown: true),
  ]) {
    test('screen quip respects salience and captured typing: $sample', () async {
      const quip = '这一幕的新转折挺有意思。';
      final native = _ScreenSamplePort(frequency: sample.frequency, userBusy: sample.nativeBusy);
      final visit = await _Visit.open([_message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': sample.salience,
        'busy': sample.busy, 'quip': quip, 'emotion': 'neutral',
      }))]);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        // Old code presents; fixed policy either presents or explicitly skips.
        await _until(() => ambient.presented.isNotEmpty || native.finished.isNotEmpty);
        await pumpEventQueue();
        expect(ambient.presented.map((line) => line.text), sample.shown ? [quip] : isEmpty);
        expect(visit.requests, hasLength(1), reason: 'a quip does not request an aside to evade the policy');
        expect(native.finished, [
          {'sample_id': 'screen-sample-1', 'outcome': sample.shown ? 'shown' : 'skipped'},
        ]);
        expect(visit.memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:'))
            .map((row) => row['text']), sample.shown ? [quip] : isEmpty);
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final acknowledged in [false, true]) {
    test('screen hourly use follows the actual presentation acknowledgement: $acknowledged', () async {
      const quip = '这一幕的新转折挺有意思。';
      final native = _ScreenSamplePort(seriousPerHour: 10, seriousUsed: 9)..silentReason = 'request_failed';
      final visit = await _Visit.open([_message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': .9,
        'busy': false, 'quip': quip, 'emotion': 'neutral',
      }))]);
      final ambient = _AmbientUi()
        ..entered = Completer<void>()
        ..acknowledgement = Completer<bool>();
      final resident = _screenStoryResident(visit, ambient);
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await ambient.entered!.future.timeout(const Duration(seconds: 5));
        expect(native.seriousUsed, 9);
        expect(native.silentReason, 'request_failed');
        expect(native.finished, isEmpty, reason: 'permission and an unresolved display are not spoken words');
        ambient.acknowledgement!.complete(acknowledged);
        await pumpEventQueue();
        expect(native.seriousUsed, acknowledged ? 10 : 9);
        expect(native.silentReason, acknowledged ? isNull : 'request_failed');
        expect(native.finished, acknowledged
            ? [{'sample_id': 'screen-sample-1', 'outcome': 'shown'}] : isEmpty);
        expect(visit.memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')),
            hasLength(acknowledged ? 1 : 0));
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        if (!ambient.acknowledgement!.isCompleted) ambient.acknowledgement!.complete(false);
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        await visit.close();
      }
    });
  }

  for (final aside in [false, true]) {
    test('a shown screen ${aside ? 'aside' : 'quip'} is counted when saving its line fails', () async {
      const line = '雨里重逢的这一幕终于等到了。';
      final native = _ScreenSamplePort(frequency: 'normal', seriousPerHour: 10, seriousUsed: 9);
      final visit = await _Visit.open([
        _message(words: jsonEncode({
          'scene': 'video', 'mood': 'calm', 'salience': .9,
          'busy': false, 'quip': aside ? '' : line, 'emotion': 'neutral',
        })),
        if (aside) _message(words: line),
      ]);
      final ambient = _AmbientUi()
        ..entered = Completer<void>()
        ..acknowledgement = Completer<bool>();
      final resident = _screenStoryResident(visit, ambient);
      final logs = <String>[];
      final previousPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) { if (message != null) logs.add(message); };
      addTearDown(() => debugPrint = previousPrint);
      native.install();
      final observer = CompanionScreenObserver(agent: visit.agent);
      try {
        observer.start();
        await native.noted.future.timeout(const Duration(seconds: 5));
        native.releaseNote.complete();
        await ambient.entered!.future.timeout(const Duration(seconds: 5));
        expect(native.finished, isEmpty);
        expect(native.seriousUsed, 9);
        // Reject only the spoken-line INSERT, after the model's actual receipt
        // is established. The UI acknowledgement still reports a real display.
        visit.database.execute(
          "CREATE TRIGGER reject_screen_line BEFORE INSERT ON memory_messages "
          "WHEN NEW.id LIKE 'screen:%' BEGIN SELECT RAISE(ABORT,'fixture screen save'); END",
        );
        ambient.acknowledgement!.complete(true);
        await pumpEventQueue();
        expect(ambient.presented.map((entry) => entry.text), [line]);
        expect(native.finished, [{'sample_id': 'screen-sample-1', 'outcome': 'shown'}]);
        expect(native.finishCalls, 1);
        expect(native.seriousUsed, 10);
        expect(visit.requests, hasLength(aside ? 2 : 1));
        expect(visit.memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')), isEmpty);
        final diagnostics = logs.join('\n');
        expect(diagnostics, contains('could not finish saving its shown line'),
          reason: 'the visible line is counted without reporting the failed save as successful');
        expect(diagnostics, isNot(contains(line)));
        expect(diagnostics, isNot(contains('INSERT INTO memory_messages')));
        expect(diagnostics, isNot(contains('parameters:')));
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(native.samples, 1, reason: 'a shown line starts its glance interval even when SQLite rejects the save');
        expect(native.finishCalls, 1);
        expect(native.seriousUsed, 10);
      } finally {
        if (!native.releaseNote.isCompleted) native.releaseNote.complete();
        if (!ambient.acknowledgement!.isCompleted) ambient.acknowledgement!.complete(false);
        observer.dispose();
        await pumpEventQueue();
        native.close();
        resident.close();
        visit.database.execute('DROP TRIGGER IF EXISTS reject_screen_line');
        await visit.close();
      }
    });
  }

  test('a rejected queued screen line does not hold back later lines or the next user message', () async {
    final visit = await _Visit.open([]);
    final owner = visit.memory;
    final previousPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = previousPrint);
    var locked = true;
    final saved = <String>[];
    final saves = [
      owner.saveShownScreenLine(() {
        if (locked) throw SqliteException(extendedResultCode: SqlError.SQLITE_BUSY, message: 'database is locked');
        saved.add('first');
      }),
      owner.saveShownScreenLine(
          () => throw SqliteException(extendedResultCode: SqlError.SQLITE_CONSTRAINT, message: 'rejected')),
      owner.saveShownScreenLine(() => saved.add('third')),
    ];
    await pumpEventQueue();
    expect(saved, isEmpty);
    expect(() => owner.flushShownScreenLines(beforeUserMessage: true), throwsA(isA<SqliteException>()));
    locked = false;
    owner.flushShownScreenLines(beforeUserMessage: true);
    expect(saved, ['first', 'third']);
    owner.flushShownScreenLines(beforeUserMessage: true);
    await Future.wait(saves);
    await visit.close();
  });

  test('a repeated screen aside finishes the glance without spending a line', () async {
    const words = '刚才那场重逢，镜头给得很慢。';
    final native = _ScreenSamplePort(frequency: 'normal', seriousPerHour: 10, seriousUsed: 3);
    final visit = await _Visit.open([
      _message(words: jsonEncode({'scene': 'video', 'salience': .9, 'busy': false, 'quip': ''})),
      _message(words: words),
    ], screenElapsedMilliseconds: () => 100000);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    await resident.openMemory();
    visit.memory.store.submitMessage(
      id: 'screen::11111111-1111-4111-8111-111111111111', role: 'assistant',
      sessionId: visit.memory.store.lightSessionId, characterId: visit.attachment.characterId,
      text: words, saidAtUtc: _now, offsetMinutes: 0,
    );
    expect(visit.agent.screenLineRepeats(words), isTrue);
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await _until(() => native.finished.isNotEmpty || native.samples > 1);
      expect(native.finished, [{'sample_id': 'screen-sample-1', 'outcome': 'skipped'}]);
      final probes = native.probes;
      await _until(() => native.probes > probes || native.samples > 1);
      expect(native.samples, 1);
      expect(visit.requests, hasLength(2));
      expect(ambient.presented, isEmpty);
      expect(native.seriousUsed, 3);
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  test('a refused skipped reading leaves the same app eligible', () async {
    final native = _ScreenSamplePort(frequency: 'quiet')..acceptFinish = false;
    final visit = await _Visit.open([
      for (var i = 0; i < 2; i++) _message(words: jsonEncode({'scene': 'video', 'salience': .4})),
    ]);
    final resident = _screenStoryResident(visit, _AmbientUi());
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await _until(() => native.finishCalls == 1);
      native.acceptFinish = true;
      await native.secondNoted.future.timeout(const Duration(seconds: 5));
      await _until(() => native.finishCalls == 2);
      expect(native.sampledPackages, ['test.video', 'test.video']);
      expect(native.finished, [{'sample_id': 'screen-sample-2', 'outcome': 'skipped'}]);
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  test('an explicit skip keeps its same-app cadence while a different app gets a fresh look', () async {
    final native = _ScreenSamplePort(frequency: 'quiet');
    final visit = await _Visit.open([
      for (var i = 0; i < 2; i++) _message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': .4,
        'busy': false, 'quip': '', 'emotion': 'neutral',
      })),
    ]);
    final ambient = _AmbientUi();
    final resident = _screenStoryResident(visit, ambient);
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await pumpEventQueue();
      expect(native.finished, [{'sample_id': 'screen-sample-1', 'outcome': 'skipped'}]);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(native.samples, 1, reason: 'the completed skip still consumes the quiet glance interval');
      expect(native.probes, greaterThan(0));
      native.packageName = 'test.reader';
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(native.sampledPackages, ['test.video', 'test.reader']);
      expect(visit.requests, hasLength(2));
      expect(native.finished.map((entry) => entry['outcome']), ['skipped', 'skipped']);
      expect(ambient.presented, isEmpty);
      expect(native.seriousPermitCalls, 0);
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  test('screen observer passes an empty quip and the seen detail to an eligible aside', () async {
    const saw = '第八集雨中重逢';
    const aside = '雨里重逢的这一幕终于等到了。';
    final native = _ScreenSamplePort(frequency: 'normal');
    final visit = await _Visit.open([
      _message(words: jsonEncode({
        'scene': 'video', 'mood': 'calm', 'salience': 0.9,
        'busy': false, 'quip': '', 'saw': saw, 'emotion': 'neutral',
      })),
      _message(words: aside),
    ]);
    const character = CompanionCharacter(name: '伙伴');
    const sourceKey = 'builtin:companion/whale-girl';
    visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
    final ambient = _AmbientUi();
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: character,
      moves: const CompanionMoves(),
      sourceKey: sourceKey,
      ui: ambient,
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    native.install();
    final observer = CompanionScreenObserver(agent: visit.agent);
    try {
      observer.start();
      await native.noted.future.timeout(const Duration(seconds: 5));
      native.releaseNote.complete();
      await _until(() => visit.requests.length >= 2 && !visit.agent.running);
      expect(visit.requests, hasLength(2));
      expect(ambient.presented.map((line) => line.text), [aside]);
      expect(_context(visit.requests.last)['screenObservation'], containsPair('quip', ''));
      expect(_context(visit.requests.last)['screenObservation'], containsPair('saw', saw));
      expect(native.seriousPermitCalls, 1);
    } finally {
      if (!native.releaseNote.isCompleted) native.releaseNote.complete();
      observer.dispose();
      await pumpEventQueue();
      native.close();
      resident.close();
      await visit.close();
    }
  });

  test('notice visit keeps an unrelated user task ordinary after an actually shown offer', () async {
    final visit = await _shownOffer([_message(words: '可以。')]);
    visit.attachment.acted();
    await visit.attachment.submit('明天提醒我买水果。');
    expect(visit.attachment.error, isNull);
    expect(_context(visit.requests.last), isNot(contains('noticeReply')));
    expect((visit.requests.last['tools'] as List).cast<Map>().map((tool) => tool['name']), contains('reminder'));
    expect(visit.memory.store.messages().where((row) => row['role'] == 'assistant').single['text'], '可以。');
  });

  test('notice visit retries draft without tools and requires its full frame before phone approval', () async {
    const phone = MethodChannel('dsh/phone');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final approvals = <MethodCall>[];
    messenger.setMockMethodCallHandler(phone, (call) async {
      if (call.method == 'companionPhoneTools') {
        return [
          {
            'name': 'status',
            'description': 'status',
            'inputSchema': {'type': 'object'},
          },
        ];
      }
      if (call.method == 'companionPhoneBegin') {
        approvals.add(call);
        return {'decision': 'denied'};
      }
      if (call.method == 'companionPhoneEnd') return null;
      throw StateError('Unexpected phone action');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(phone, null));
    const draft = '我还在确认时间，晚些告诉你。';
    final visit = await _shownOffer([
      http.Response('temporary failure', 503),
      _message(words: draft),
      _message(calls: [('phone-first', 'phone_status', {})]),
      _message(words: '尚未操作手机。'),
    ]);
    final room = visit.attachment;
    room.acted();
    await room.submit('帮我回复');
    expect(room.error, isNotNull);
    expect(room.pendingReplyRanges, isEmpty);
    room.acted();
    await room.submit('帮我回复');
    expect(room.error, isNull);
    for (final request in visit.requests.skip(1).take(2)) {
      expect((_context(request)['noticeReply'] as Map)['phase'], 'draft');
      expect(request['tools'] ?? const [], isEmpty);
    }
    expect(approvals, isEmpty);
    expect(room.text, draft);
    final ranges = room.pendingReplyRanges;
    expect(ranges.keys.single, 'notice-draft:${room.replyId}');
    expect(ranges.values.single, (start: 0, end: draft.length));
    room.presentedReply(room.replyId!, draft.substring(0, 2), sourceIds: ranges.keys.toSet());
    expect(room.pendingReplyRanges, ranges);
    room.presentedReply(room.replyId!, draft, sourceIds: ranges.keys.toSet());
    expect(room.pendingReplyRanges, isEmpty);
    room.acted();
    await room.submit('确认发送');
    expect(room.error, isNull);
    final request = visit.requests[3];
    expect((_context(request)['noticeReply'] as Map)['shown_draft'], draft);
    expect((_context(request)['noticeReply'] as Map)['phase'], 'confirmed');
    expect((request['tools'] as List).cast<Map>().map((tool) => tool['name']), ['phone_status']);
    expect((approvals.single.arguments as Map)['sourceText'], '确认发送');
    final messages = visit.memory.store.messages();
    expect(messages.where((row) => row['role'] == 'assistant'), isEmpty);
    expect(messages.where((row) => row['role'] == 'user').map((row) => row['text']), containsAll(['帮我回复', '确认发送']));
  });

  test('notice visit rejects delayed resident draft delivery after its app is switched off', () async {
    const draft = '我会先看看行程，再告诉你。';
    final visit = await _shownOffer([_message(words: draft)]);
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: const CompanionCharacter(name: '伙伴'),
      moves: const CompanionMoves(),
      sourceKey: null,
      ui: _RoomUi(),
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    addTearDown(resident.close);
    await resident.submit('帮我回复');
    expect(resident.ownsCurrentRun, isTrue);
    expect((_context(visit.requests.last)['noticeReply'] as Map)['phase'], 'draft');
    expect(visit.attachment.error, isNull);
    expect(visit.attachment.running, isFalse);
    final id = visit.attachment.replyId!;
    expect(visit.attachment.text, draft);
    final inbox = visit.container.read(companionNoticesProvider);
    final status = await inbox.setLevel('a', CompanionNoticeLevel.off);
    expect(status.readable, isTrue);
    var delivered = false;
    final shown = await resident.deliverReply(id, draft, (_) async {
      delivered = true;
      return true;
    });
    expect(shown, isFalse);
    expect(delivered, isFalse);
  });

  for (final testCase in [
    (name: 'unchanged clock', initialAge: 30000, shift: 0, keep: true),
    (name: 'clock moved backwards across midnight', initialAge: 30000, shift: -86400000, keep: true),
    (name: 'one millisecond before the published deadline', initialAge: 604759999, shift: 0, keep: true),
    (name: 'a forward correction crosses the published deadline', initialAge: 604759999, shift: 86400000, keep: null),
    (name: 'exactly seven days after a backwards correction', initialAge: 604760000, shift: -86400000, keep: false),
    (name: 'over seven days after a backwards correction', initialAge: 604760001, shift: -86400000, keep: false),
    (name: 'clear', initialAge: 30000, shift: -86400000, keep: false),
    (name: 'lock', initialAge: 30000, shift: -86400000, keep: false),
    (name: 'permission revoked', initialAge: 30000, shift: -86400000, keep: false),
  ]) {
    test('a notice classified across a clock correction respects the original lifetime: ${testCase.name}', () async {
      const week = 7 * 86400000, transit = 40000;
      final inbox = _NoticeInbox();
      addTearDown(inbox.events.close);
      final sent = Completer<void>(), resume = Completer<void>(), returned = Completer<void>();
      var wall = _now, elapsed = 100000;
      final posted = wall - testCase.initialAge;
      inbox.post('a', 'b' * 64, DateTime.fromMillisecondsSinceEpoch(posted), '小石 · 请留意周五送到门房的包裹');
      final directory = Directory.systemTemp.createTempSync('notice-model-clock-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final visit = await _Visit.open(
        [_noticeOutput(remember: true)],
        notices: inbox,
        memoryPath: path,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: elapsed, offsetMinutes: 480),
        beforeReply: (_) async {
          sent.complete();
          await resume.future;
          returned.complete();
        },
      );
      try {
        await sent.future.timeout(const Duration(seconds: 5));
        final siblingAt = _now - 2 * 86400000;
        final sibling = visit.memory.store.rememberNotice(
          eventId: '4' * 64, notificationKey: '5' * 64, packageName: 'calendar', appName: '日历',
          text: '会前要核对新的地点。', observedAtMs: siblingAt,
          expectedControlRevision: visit.memory.store.archive['control_revision']! as int,
        )!;
        elapsed += transit;
        wall += transit + testCase.shift;
        if (testCase.name == 'clear') visit.memory.clearNoticeMemories();
        if (testCase.name == 'lock') inbox.lock();
        if (testCase.name == 'permission revoked') {
          inbox.granted = false;
          inbox.consentEpoch++;
          inbox.events.add(++inbox.epoch);
        }
        resume.complete();
        await returned.future.timeout(const Duration(seconds: 5));
        final cancelled = testCase.name == 'clear' || testCase.name == 'lock' || testCase.name == 'permission revoked';
        if (!cancelled) await inbox.firstJudged.future.timeout(const Duration(seconds: 5));
        await pumpEventQueue();
        expect(visit.requests, hasLength(1));
        expect(inbox.judged, cancelled ? 0 : 1);
        final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => wall);
        try {
          const summary = '周五有包裹要领。';
          final readers = [visit.memory.store, cold];
          Future<void> expectVisible(bool visible) async {
            for (final store in readers) {
              final context = selectMemoryContext(
                store.memoryRetrievalCandidates(characterId: null, input: summary),
                input: summary, nowMs: wall, controlRevision: store.archive['control_revision']! as int,
              );
              expect(context.block.contains(summary), visible);
              final tool = companionRecentNoticesTool(
                notices: inbox, readSummaries: store.noticeMemories, isCurrent: () => true,
                now: () => DateTime.fromMillisecondsSinceEpoch(wall),
              );
              final result = await tool.execute(
                CompanionAgentToolCall(id: 'count', name: tool.definition.name, input: const {}),
              );
              expect(result.isError, isFalse);
              expect((jsonDecode(result.content) as Map)['retainedSummaryCount'], visible ? 1 : 0);
            }
          }
          for (final store in readers) {
            final rows = store.noticeMemories();
            final summaries = rows.where((row) => row['id'] != sibling['id']).toList();
            if (testCase.keep == null) {
              // The wall deadline has passed. An archived management row may still exist.
              expect(summaries.length, lessThanOrEqualTo(1));
            } else {
              expect(summaries, hasLength(testCase.keep == true ? 1 : 0));
            }
            if (testCase.name == 'clear') expect(rows, isEmpty);
            if (summaries.isEmpty) {
              continue;
            }
            final row = summaries.single;
            expect(row['text'], summary);
            expect(row['source_at_ms'], posted);
            expect((row['source']! as Map)['observed_at_ms'], posted);
            expect(rows.first['id'], posted > siblingAt ? row['id'] : sibling['id']);
            final expires = posted + week;
            expect(row['expires_at_ms'], expires);
            expect(isMemoryContextEligible(row, nowMs: expires - 1), isTrue);
            expect(isMemoryContextEligible(row, nowMs: expires), isFalse);
          }
          if (!cancelled) {
            await expectVisible(testCase.keep == true);
          }
          if (testCase.name == 'one millisecond before the published deadline') {
            elapsed++;
            wall++;
            await expectVisible(false);
            for (final store in readers) {
              expect(store.noticeMemories().map((row) => row['text']), contains(summary));
            }
          }
        } finally {
          cold.close();
        }
      } finally {
        if (!resume.isCompleted) resume.complete();
      }
    });
  }

  for (final sample in [
    (name: 'old version after rollback', index: 0, secondOffset: -30000, shift: -86400000, keep: false),
    (name: 'new version after rollback', index: 1, secondOffset: -30000, shift: -86400000, keep: true),
    (name: 'one millisecond ahead at dispatch', index: 1, secondOffset: 1, shift: 0, keep: true),
    (name: 'reaches publication time at reply', index: 1, secondOffset: 40000, shift: 0, keep: true),
    (name: 'still in the future at reply', index: 1, secondOffset: 40001, shift: 0, keep: false),
  ]) {
    test('a classified notice uses the selected segment lifetime: ${sample.name}', () async {
      const week = 7 * 86400000, transit = 40000;
      final inbox = _NoticeInbox();
      addTearDown(inbox.events.close);
      final key = 'b' * 64;
      final oldAt = _now - 8 * 86400000, newAt = _now + sample.secondOffset;
      inbox.post('a', key, DateTime.fromMillisecondsSinceEpoch(_now - 120000), '首批到件');
      inbox.segmentsByKey[key] = [
        (text: '小石 · 上周行程有调整', atMs: oldAt, personId: null),
        (text: '小石 · 请留意门房刚到的快件', atMs: newAt, personId: null),
      ];
      final entered = Completer<void>(), resume = Completer<void>();
      var wall = _now, mono = 100000;
      final visit = await _Visit.open(
        [_noticeOutput(remember: true, segment: sample.index)],
        notices: inbox,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono, offsetMinutes: 480),
        beforeReply: (_) async {
          entered.complete();
          await resume.future;
        },
      );
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        mono += transit;
        wall += transit + sample.shift;
        resume.complete();
        await inbox.firstJudged.future.timeout(const Duration(seconds: 5));
        await pumpEventQueue();
        expect(visit.requests, hasLength(1));
        expect(inbox.judged, 1);
        final rows = visit.memory.store.noticeMemories();
        expect(rows, hasLength(sample.keep ? 1 : 0));
        if (sample.keep) {
          final selected = sample.index == 0 ? oldAt : newAt;
          expect(rows.single['source_at_ms'], selected);
          expect((rows.single['source']! as Map)['observed_at_ms'], selected);
          expect(rows.single['expires_at_ms'], selected + week);
        }
      } finally {
        if (!resume.isCompleted) resume.complete();
      }
    });
  }

  test('notice visit remembers a 48-hour event and discards a model result after lock', () async {
    final inbox = _NoticeInbox();
    addTearDown(inbox.events.close);
    final held = Completer<void>();
    final release = Completer<void>();
    final returned = Completer<void>();
    var requests = 0;
    final sourceTime = _now - const Duration(days: 2).inMilliseconds;
    inbox.post('a', 'b' * 64, DateTime.fromMillisecondsSinceEpoch(sourceTime), '小石 · 请留意周五送到门房的包裹');
    final visit = await _Visit.open(
      [_noticeOutput(remember: true), _noticeOutput()],
      notices: inbox,
      beforeReply: (_) async {
        if (++requests == 2) {
          held.complete();
          await release.future;
          returned.complete();
        }
      },
    );
    await inbox.firstJudged.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
    final row = visit.memory.store.noticeMemories().single;
    expect(row['text'], '周五有包裹要领。');
    inbox.post('a', 'c' * 64, DateTime.fromMillisecondsSinceEpoch(_now - 30000), '小石 · 周末安排定了吗');
    await held.future.timeout(const Duration(seconds: 5));
    inbox.lock();
    release.complete();
    await returned.future;
    await Future<void>.delayed(Duration.zero);
    inbox.unlocked = true;
    inbox.events.add(++inbox.epoch);
    await Future<void>.delayed(Duration.zero);
    expect(inbox.judged, 1);
    expect(inbox.said, 0);
    expect(inbox.inbox, isEmpty);
    expect(requests, 2);
    expect(visit.memory.store.noticeMemories(), hasLength(1));
  });

  test('public attachment retries a no-tool failure with the same source clock and open turn', () async {
    const savedCustom = '我是已保存的星桥旅伴。';
    const savedCallMe = '阿榛';
    // Seed storage without reading or warming the lazy persona provider.
    SharedPreferences.setMockInitialValues({
      'companion_mode': 'light',
      'companion_initiative_enabled': false,
      'companion_persona_v1': jsonEncode({'custom': savedCustom, 'callMe': savedCallMe}),
    });
    final visit = await _Visit.open([
      http.Response('Temporary model failure', 503),
      _message(tool: true),
      _message(words: '已记下这条提醒。'),
    ]);
    try {
      await visit.attachment.submit(_raw);
      final source = visit.userSource;
      final turn = visit.turn;
      expect(visit.requests, hasLength(1));
      expect(visit.attachment.error, isNotNull);
      expect(visit.attachment.text, isEmpty);
      expect(visit.ui.failures.single.retry, _raw);
      expect(turn['closed'], 0);
      expect(turn['changed_cards'], '[]');
      expect(visit.database.select('SELECT * FROM memory_agent_calls'), isEmpty);
      expect(visit.memory.store.tasks(), isEmpty);
      expect(source['said_at_utc'], _now);
      expect(source['zone_id'], 'Asia/Shanghai');
      expect(source['offset_seconds'], 28800);
      expect(visit.calls('clock'), 1);
      expect(_context(visit.requests.single)['localTime'], '2026-11-22T18:00+08:00');
      expect(_context(visit.requests.single).containsKey('originalMessage'), isFalse);

      visit.clockAt += 3600000;
      final retryStartedAt = DateTime.now().millisecondsSinceEpoch;
      await visit.attachment.submit(_raw);
      final retryFinishedAt = DateTime.now().millisecondsSinceEpoch;
      expect(visit.userSource, source);
      expect(visit.agent.sourceId, source['id']);
      expect(visit.turn['id'], turn['id']);
      expect(visit.turn['source_rev'], source['source_rev']);
      expect(visit.turn['closed'], 1);
      expect(visit.turn['changed_cards'], '[]');
      expect(visit.calls('clock'), 1);
      expect(visit.calls('wake'), 1);
      expect(visit.requests, hasLength(3));
      // Real wire bodies: cold first request, explicit retry and continuation.
      for (final request in visit.requests) {
        expect(_context(request)['window'], 'room');
        final system = jsonEncode(request['system']);
        expect(system, contains(savedCustom));
        expect(system, contains(savedCallMe));
      }
      final retryContext = _context(visit.requests[1]);
      expect(retryContext['originalMessage'], {'localTime': '2026-11-22T18:00+08:00', 'zoneId': 'Asia/Shanghai'});
      expect(_context(visit.requests.last)['originalMessage'], retryContext['originalMessage']);
      final currentClock = DateTime.parse(retryContext['localTime']! as String).millisecondsSinceEpoch;
      // The wire clock has minute precision and must remain the current clock.
      expect(currentClock, inInclusiveRange(retryStartedAt - 60000, retryFinishedAt));
      expect(visit.attachment.error, isNull);
      expect(visit.attachment.text, '已记下这条提醒。');
      final task = visit.memory.store.tasks().single;
      expect(task['source_message_id'], source['id']);
      expect(task['source_session_id'], source['session_id']);
      expect(task['task_rev'], 1);
      expect(task['reminder_text'], '带伞');
      expect(visit.memory.store.taskForCommand(source['id']! as String, 0)!['task_id'], task['task_id']);
      final receipt = visit.memory.store.agentToolCall(turnId: turn['id']! as String, callId: _callId)!;
      expect(receipt.state, 'accepted');
      expect(receipt.taskId, task['task_id']);
      expect(receipt.itemNo, 0);
      expect(visit.ui.acceptedTasks, hasLength(1));
      final messages = visit.requests.last['messages']! as List;
      final results = (messages.last as Map)['content']! as List;
      expect((results.single as Map)['tool_use_id'], _callId);
      expect(jsonDecode((results.single as Map)['content']! as String), containsPair('accepted', true));
    } finally {
      await visit.close();
    }
  });

  test('public attachment does not replan a used turn after a preamble and failed continuation', () async {
    final visit = await _Visit.open([
      _message(tool: true, words: _preamble),
      http.Response('Continuation failed', 503),
    ]);
    try {
      await visit.attachment.submit(_raw);
      final source = visit.userSource;
      final turn = visit.turn;
      final task = visit.memory.store.tasks().single;
      final receipts = visit.memory.store.taskReceipts(task['task_id']! as String);
      final toolReceipt = visit.memory.store.agentToolCall(turnId: turn['id']! as String, callId: _callId)!;
      expect(visit.requests, hasLength(2));
      expect(visit.attachment.text, _preamble);
      expect(visit.attachment.error, isNotNull);
      expect(turn['closed'], 1);
      expect(toolReceipt.state, 'accepted');
      expect(toolReceipt.taskId, task['task_id']);
      expect(visit.calls('wake'), 1);
      expect(visit.calls('clock'), 1);
      expect(visit.ui.failures.single.retry, isNull);
      expect(
        visit.ui.failures.single.error,
        isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/agent-retry-closed'),
      );

      visit.clockAt += 3600000;
      await visit.attachment.submit(_raw);
      expect(visit.requests, hasLength(2));
      expect(visit.userSource, source);
      expect(visit.turn, turn);
      expect(visit.memory.store.tasks().single, task);
      expect(visit.memory.store.taskReceipts(task['task_id']! as String), receipts);
      expect(
        visit.memory.store.taskForCommand(source['id']! as String, toolReceipt.itemNo)!['task_id'],
        task['task_id'],
      );
      expect(visit.memory.store.agentToolCall(turnId: turn['id']! as String, callId: _callId)!.state, 'accepted');
      expect(visit.database.select('SELECT * FROM memory_agent_calls'), hasLength(1));
      expect(visit.calls('clock'), 1);
      expect(visit.calls('wake'), 1);
      expect(visit.ui.acceptedTasks, hasLength(1));
      expect(visit.ui.failures, hasLength(2));
      expect(visit.ui.failures.last.retry, isNull);
      expect(
        visit.ui.failures.last.error,
        isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/agent-retry-closed'),
      );
    } finally {
      await visit.close();
    }
  });

  for (final sameBatch in [true, false]) {
    test(
      'public attachment keeps reminder and memory outcomes across a control commit: sameBatch=$sameBatch',
      () async {
        const reminder = (
          'kept-reminder',
          'reminder',
          <String, Object?>{
            'operation': 'create',
            'text': '带伞',
            'localDate': '2026-11-23',
            'localTime': '09:00',
            'zoneId': 'Asia/Shanghai',
          },
        );
        const remember = (
          'kept-preference',
          'remember',
          <String, Object?>{
            'kind': 'preference',
            'text': '我喜欢简短回答。',
            'keywords': ['简短'],
          },
        );
        final visit = await _Visit.open([
          if (sameBatch)
            _message(calls: [reminder, remember])
          else ...[
            _message(calls: [reminder]),
            _message(calls: [remember]),
          ],
          _message(words: '提醒已记下，也记住了回答偏好。'),
        ]);
        try {
          await visit.attachment.submit('明天九点提醒我带伞；我喜欢简短回答。');
          expect(visit.attachment.error, isNull);
          final task = visit.memory.store.tasks().single;
          final card = visit.memory.store.cards().single;
          expect(task['reminder_text'], '带伞');
          expect(card['text'], '我喜欢简短回答。');
          expect(visit.calls('wake'), 1);
          final resultRows = <Map>[
            for (final message in (visit.requests.last['messages']! as List).cast<Map>())
              if (message['role'] == 'user' && message['content'] is List)
                for (final row in (message['content']! as List).cast<Map>())
                  if (row['type'] == 'tool_result') row,
          ];
          expect(resultRows.map((row) => row['tool_use_id']), ['kept-reminder', 'kept-preference']);
          final reminded = jsonDecode(resultRows.first['content']! as String) as Map;
          final remembered = jsonDecode(resultRows.last['content']! as String) as Map;
          expect(reminded['accepted'], isTrue);
          expect(remembered['applied'], isTrue);
          expect(remembered['targetId'], card['id']);
          final retainedTask = reminded['task'] as Map;
          for (final key in [
            'task_id',
            'task_rev',
            'kind',
            'state',
            'local_date',
            'local_time',
            'zone_id',
            'epoch_ms',
          ]) {
            expect(retainedTask[key], task[key], reason: key);
          }
          expect(retainedTask['reminder_text'], task['reminder_text']);
          expect(visit.requests, hasLength(sameBatch ? 2 : 3));
          expect(visit.memory.store.requests(), hasLength(visit.requests.length));
          expect(
            visit.memory.store.requests().every((row) => row['state'] == 'finished' && row['terminal'] == 'complete'),
            isTrue,
          );
        } finally {
          await visit.close();
        }
      },
    );
  }

  test('a phone run goes on step after step, also when the model reuses a call id', () async {
    final phone = _FakePhone();
    // This provider numbers its calls per reply, so every round says call_0.
    final visit = await _Visit.open([
      _message(
        words: '好，我来。',
        calls: [
          ('call_0', 'phone_open', {'app': '计算器'}),
        ],
      ),
      _message(calls: [('call_0', 'phone_screen', <String, Object?>{})]),
      _message(
        calls: [
          ('call_0', 'phone_tap', {'id': 7}),
        ],
      ),
      _message(calls: [('call_0', 'phone_screen', <String, Object?>{})]),
      _message(words: '屏幕上是 7。'),
    ]);
    await visit.attachment.submit('打开计算器按一下 7，告诉我屏幕上是什么');
    expect(visit.ui.failures, isEmpty);
    expect(visit.attachment.error, isNull);
    expect(phone.steps, ['open', 'screen', 'tap', 'screen']);
    expect(phone.callIds.toSet(), hasLength(4));
    expect(phone.ends, [false]);
    expect(visit.requests, hasLength(5));
    final results = ((visit.requests.last['messages']! as List).last as Map)['content']! as List;
    expect(jsonDecode((results.single as Map)['content']! as String), containsPair('nativeResult', 'screen 完成'));
    expect(visit.attachment.text, endsWith('屏幕上是 7。'));
  });

  test('her line before a phone step is heard as that step starts, not after it', () async {
    final phone = _FakePhone();
    final visit = await _Visit.open([
      _message(
        words: '我先打开计算器哦',
        calls: [
          ('call_0', 'phone_open', {'app': '计算器'}),
        ],
      ),
      _message(
        words: '好，点 7',
        calls: [
          ('call_1', 'phone_tap', {'id': 7}),
        ],
      ),
      _message(words: '屏幕上是 7。'),
    ]);
    // What a presenter reads aloud from the agent's own notifications, and
    // how many native steps had run by then.
    final lines = CompanionPhoneLines();
    final heard = <(String, int)>[];
    void hear() {
      final read = lines.read(
        visit.attachment.text,
        steps: visit.attachment.phoneSteps,
        running: visit.attachment.running,
      );
      if (read.say.isNotEmpty) heard.add((read.say, phone.steps.length));
    }

    visit.agent.addListener(hear);
    addTearDown(() => visit.agent.removeListener(hear));
    await visit.attachment.submit('打开计算器按一下 7，告诉我屏幕上是什么');
    expect(phone.steps, ['open', 'tap']);
    expect(visit.attachment.phoneSteps, 2);
    expect(heard, [('我先打开计算器哦', 0), ('好，点 7', 1), ('屏幕上是 7。', 2)]);
  });

  test('after a phone step she retries a failed round; a lasting failure points at the phone', () async {
    final phone = _FakePhone();
    final visit = await _Visit.open([
      _message(
        calls: [
          ('open', 'phone_open', {'app': '计算器'}),
        ],
      ),
      http.Response('Temporary model failure', 503),
      _message(calls: [('read', 'phone_screen', <String, Object?>{})]),
      _message(words: '屏幕上是 0。'),
      _message(
        calls: [
          ('open-again', 'phone_open', {'app': '计算器'}),
        ],
      ),
      // Every later request fails: the list ends here.
    ]);
    visit.agent.roundRetryDelay = (_) => Duration.zero;
    await visit.attachment.submit('打开计算器看看');
    expect(visit.ui.failures, isEmpty);
    expect(visit.attachment.error, isNull);
    expect(phone.steps, ['open', 'screen']);
    expect(visit.requests, hasLength(4));

    const raw = '再打开一次计算器看看';
    await visit.attachment.submit(raw);
    // One round with the step, then the first try and three retries.
    expect(visit.requests, hasLength(9));
    expect(phone.steps, ['open', 'screen', 'open']);
    expect(visit.ui.failures.single.retry, isNull);
    expect(
      visit.ui.failures.single.error,
      isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/phone-run-stopped'),
    );
    expect(
      visit.attachment.error,
      isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/phone-run-stopped'),
    );

    // Asking again with the same words is a new go-ahead, never a refused replay.
    await visit.attachment.submit(raw);
    expect(visit.requests, hasLength(10));
    final asked = visit.memory.store.messages().where((row) => row['role'] == 'user' && row['text'] == raw);
    expect(asked, hasLength(2));
  });

  test('a phone turn whose retries bring no message back ends with the phone line, not silence', () async {
    final phone = _FakePhone();
    final visit = await _Visit.open([
      _message(
        calls: [
          ('open', 'phone_open', {'app': '计算器'}),
        ],
      ),
      for (var i = 0; i < 4; i++) _unfinished('我看到计算器', dropped: false),
    ]);
    visit.agent.roundRetryDelay = (_) => Duration.zero;
    await visit.attachment.submit('打开计算器看看');
    expect(phone.steps, ['open']);
    expect(visit.requests, hasLength(5));
    expect(
      visit.ui.failures.single.error,
      isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/phone-run-stopped'),
    );
  });

  test('a retried phone round keeps only the finished reply, not the broken one', () async {
    _FakePhone();
    final visit = await _Visit.open([
      _message(
        calls: [
          ('open', 'phone_open', {'app': '计算器'}),
        ],
      ),
      _unfinished('我看到计算', dropped: true),
      _message(words: '屏幕上是 0。'),
    ]);
    visit.agent.roundRetryDelay = (_) => Duration.zero;
    await visit.attachment.submit('打开计算器看看');
    expect(visit.ui.failures, isEmpty);
    expect(visit.attachment.text, '屏幕上是 0。');
    final replies = visit.memory.store.messages().where((row) => row['role'] == 'assistant');
    expect(replies.map((row) => row['text']), ['屏幕上是 0。']);
  });

  test('a failed turn that also saved a reminder cannot be resent into a second reminder', () async {
    final phone = _FakePhone();
    final visit = await _Visit.open([
      _message(
        tool: true,
        calls: [
          ('open', 'phone_open', {'app': '日历'}),
        ],
      ),
      // Every later request fails.
    ]);
    visit.agent.roundRetryDelay = (_) => Duration.zero;
    await visit.attachment.submit(_raw);
    expect(phone.steps, ['open']);
    expect(visit.memory.store.tasks(), hasLength(1));
    expect(
      visit.ui.failures.single.error,
      isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/agent-retry-closed'),
    );
    final sent = visit.requests.length;
    await visit.attachment.submit(_raw);
    expect(visit.requests, hasLength(sent));
    expect(visit.memory.store.tasks(), hasLength(1));
    expect(visit.memory.store.messages().where((row) => row['role'] == 'user'), hasLength(1));
    expect(
      visit.ui.failures.last.error,
      isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/agent-retry-closed'),
    );
  });

  test('public attachment keeps the actual lookup report after adding a new memory', () async {
    final lookupPaths = <String>[];
    late final _Visit visit;
    http.Response jsonResponse(Object value) => http.Response.bytes(
      utf8.encode(jsonEncode(value)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    visit = await _Visit.open(
      [
        _message(
          calls: [
            (
              'actual-lookup',
              'public_lookup',
              {'operation': 'create', 'placeName': '青桥美术馆', 'localDate': '2026-11-21', 'question': '青桥美术馆是否开放？'},
            ),
            (
              'new-preference',
              'remember',
              {
                'kind': 'preference',
                'text': '我喜欢简短回答。',
                'keywords': ['简短'],
              },
            ),
          ],
        ),
        _message(words: '所问日期闭馆；也记住了你的回答偏好。'),
      ],
      // Searching and reading pages ask with DeepSeek's key from 设置.
      extra: [
        settingsProvider.overrideWithBuild((_, _) => const AppSettings(loaded: true, apiKey: 'controlled-test-key')),
      ],
      auxiliary: (request) {
        if (request.url.path.endsWith('/search')) {
          lookupPaths.add(request.url.path);
          return jsonResponse({
            'results': [
              {'url': 'https://museum.example/notice', 'title': '青桥美术馆馆方公告', 'snippet': '搜索摘要', 'date': '2026-11-20'},
            ],
          });
        }
        if (request.url.path.endsWith('/fetch')) {
          lookupPaths.add(request.url.path);
          return jsonResponse({'title': '馆方公告', 'content': '2026-11-21临时闭馆一天。'});
        }
        final body = jsonDecode(request.body) as Map;
        if (body['system'] != companionLookupAnswerPrompt) return null;
        lookupPaths.add(request.url.path);
        final task = visit.memory.store.tasks().single;
        final fetch = visit.memory.store
            .lookupAttempts(task['task_id']! as String)
            .singleWhere((row) => row['kind'] == 'fetch');
        return _message(
          words: jsonEncode({
            'status': 'done',
            'conclusion': '所问日期临时闭馆。',
            'applicable_date': '2026-11-21',
            'evidence': [
              {'fetchRequestId': fetch['request_id'], 'quote': '2026-11-21临时闭馆一天。'},
            ],
          }),
        );
      },
    );
    try {
      await visit.attachment.submit('查青桥美术馆昨天是否开放；我喜欢简短回答。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(2));
      expect(lookupPaths, ['/v1/tools/search', '/v1/tools/fetch', '/anthropic/v1/messages']);
      final task = visit.memory.store.lookupTask(visit.memory.store.tasks().single['task_id']! as String)!;
      expect(task['state'], 'done');
      expect(visit.memory.store.cards().single['text'], '我喜欢简短回答。');
      final results = (((visit.requests.last['messages']! as List).last as Map)['content']! as List).cast<Map>();
      expect(results.map((row) => row['tool_use_id']), ['actual-lookup', 'new-preference']);
      final lookup = jsonDecode(results.first['content']! as String) as Map;
      expect(lookup['accepted'], isTrue);
      expect((lookup['task']! as Map)['task_id'], task['task_id']);
      expect((lookup['task']! as Map)['result'], task['result']);
      expect(((lookup['task']! as Map)['result']! as Map)['evidence'], isNotEmpty);
      expect(jsonEncode(lookup), contains('所问日期临时闭馆。'));
      expect((jsonDecode(results.last['content']! as String) as Map)['applied'], isTrue);
      expect(visit.memory.store.lookupAttempts(task['task_id']! as String), hasLength(3));
    } finally {
      await visit.close();
    }
  });

  test('a later memory write retains the terminal no-originals receipt', () async {
    const id = '11111111-1111-4111-8111-111111111111';
    const newText = '我喜欢竹木书签。';
    final visit = await _Visit.open([
      _message(calls: [('find', 'recall', {'query': '手账'})]),
      _message(calls: [
        ('drop', 'forget', {'card': id, 'deleteChat': true}),
        ('write', 'remember', {'text': newText, 'keywords': ['竹木书签']}),
      ]),
      _message(words: '处理好了。'),
    ]);
    final store = visit.memory.store;
    store.saveManual(
      const CompanionMemory(id: id, text: '封面选用青色的布料。', keywords: ['手账']),
      expectedRowRev: null,
      currentValueChange: true,
      realityKnown: true,
    );
    visit.memory.changed();
    await visit.attachment.submit('把手账那张卡连原话也忘掉。另记：$newText');
    expect(visit.attachment.error, isNull);
    expect(visit.requests, hasLength(3));
    final blocks = [
      for (final message in (visit.requests.last['messages']! as List).cast<Map>())
        if (message['role'] == 'user' && message['content'] is List)
          for (final block in (message['content'] as List).cast<Map>())
            if (block['type'] == 'tool_result') block,
    ];
    final receipt = jsonDecode(blocks.singleWhere((block) => block['tool_use_id'] == 'drop')['content'] as String) as Map;
    expect(receipt['applied'], true);
    expect(receipt['changedCardIds'], [id]);
    expect(receipt['rawEraseState'], 'no_originals');
    expect(receipt['rawEraseMessage'], contains('no original chat'));
    expect(receipt.containsKey('pendingRawEraseId'), isFalse);
    expect(visit.attachment.pendingRawErase, isNull);
    expect(store.cards().single['text'], newText);
  });

  test('public attachment keeps outcome IDs but retires recalled text and old revise arguments after forget', () async {
    const id = '11111111-1111-4111-8111-111111111111';
    const oldText = '凭证的旧私密正文：BLUE-ORIGINAL。';
    const newText = '凭证的改后私密正文：GREEN-REVISED。';
    final replies = [
      _message(
        calls: [
          ('private-recall', 'recall', {'query': '凭证'}),
        ],
      ),
      _message(
        calls: [
          (
            'private-revise',
            'revise',
            {
              'card': id,
              'text': newText,
              'keywords': ['凭证'],
            },
          ),
        ],
      ),
      _message(
        calls: [
          ('private-forget', 'forget', {'card': id}),
        ],
      ),
      _message(words: '已经处理好了。'),
    ];
    var rawClock = _now;
    void Function(Map<String, Object?> body)? retryStep;
    final visit = await _Visit.open(
      replies,
      clock: () => CompanionInitiativeClock(wallMs: rawClock, monoMs: rawClock - _now, offsetMinutes: 480),
      beforeReply: (body) async {
        retryStep?.call(body);
      },
    );
    var ownerChanges = 0;
    void ownerChanged() => ownerChanges++;
    visit.memory.addListener(ownerChanged);
    CompanionAgentResident? rawResident;
    CompanionAgentAttachment? rawRoom;
    try {
      visit.memory.store.saveManual(
        const CompanionMemory(id: id, text: oldText, keywords: ['凭证']),
        expectedRowRev: null,
        currentValueChange: true,
        realityKnown: true,
      );
      visit.memory.changed();
      await visit.attachment.submit('请查看凭证，改正后忘掉。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(4));
      expect(jsonEncode(visit.requests[1]), contains(oldText));
      final recalledResult = <Map>[
        for (final message in (visit.requests[1]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final row in (message['content']! as List).cast<Map>())
              if (row['type'] == 'tool_result') row,
      ].singleWhere((row) => row['tool_use_id'] == 'private-recall');
      expect((jsonDecode(recalledResult['content']! as String) as Map).containsKey('control'), isFalse);
      expect(jsonEncode(visit.requests[2]), isNot(contains(oldText)));
      expect(jsonEncode(visit.requests[2]), contains(newText));
      final finalBody = jsonEncode(visit.requests.last);
      expect(finalBody, isNot(contains(oldText)));
      expect(finalBody, isNot(contains(newText)));
      expect(visit.memory.store.cards(), isEmpty);
      final results = <Map>[
        for (final message in (visit.requests.last['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final row in (message['content']! as List).cast<Map>())
              if (row['type'] == 'tool_result') row,
      ];
      expect(results.map((row) => row['tool_use_id']), ['private-recall', 'private-revise', 'private-forget']);
      for (final result in results) {
        expect((jsonDecode(result['content']! as String) as Map)['applied'], isTrue);
      }
      for (final message in (visit.requests.last['messages']! as List).cast<Map>()) {
        if (message['role'] != 'assistant' || message['content'] is! List) continue;
        for (final block in (message['content']! as List).cast<Map>()) {
          if (block['type'] == 'tool_use') {
            expect(block['input'], {'_retired_after_memory_change': true});
          }
        }
      }

      // An unrelated source/card stays independent. The deleted source below
      // is created by a real attachment submission and paid HTTP tool loop.
      final store = visit.memory.store;
      final originalSource = visit.userSource;
      const keptText = '我收藏明信片。';
      final keptSource = store.submitMessage(
        id: 'raw-kept-postcards',
        sessionId: originalSource['session_id']! as String,
        characterId: originalSource['character_id'] as String?,
        text: keptText,
        saidAtUtc: _now,
        offsetMinutes: originalSource['offset_minutes']! as int,
      );
      final keptTurn =
          store.beginAgentTurn(
                messageId: keptSource['id']! as String,
                expectedSourceRev: keptSource['source_rev']! as int,
                shownCardRevisions: const {},
              )['id']!
              as String;
      final kept = store.applyAgentMemoryTool(
        turnId: keptTurn,
        callId: 'raw-keep',
        toolName: 'remember',
        input: {
          'text': keptText,
          'keywords': ['明信片'],
        },
      );
      expect(kept.applied, isTrue);
      store.closeAgentTurn(keptTurn);
      final keptCard = store.cards().singleWhere((card) => card['id'] == kept.targetId);
      visit.memory.changed();

      const rawText = '我住海棠路二十号。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-remember',
              'remember',
              {
                'text': rawText,
                'keywords': ['海棠路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await visit.attachment.submit(rawText);
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(6));
      final rawSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      expect(rawSource['text'], rawText);
      expect(rawSource['session_id'], originalSource['session_id']);
      expect(rawSource['character_id'], originalSource['character_id']);
      final rawCard = store.cards().singleWhere((card) => card['text'] == rawText);
      expect((rawCard['evidence'] as List).single, containsPair('message_id', rawSource['id']));
      expect(jsonEncode(visit.requests[4]), contains(rawText));
      final paid = {for (final row in store.requests()) row['id']! as String: row};
      expect(paid, hasLength(6));
      for (final row in paid.values) {
        expect(row['sent_at_ms'], isNotNull);
        expect(row['state'], 'finished');
        expect(row['terminal'], 'complete');
        expect(row['input_uncached'], 12);
        expect(row['output_tokens'], 8);
        expect(row['raw_usage'], containsPair('http_status', 200));
      }

      replies.addAll([
        _message(
          calls: [
            ('raw-forget', 'forget', {'card': rawCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '这条住址已忘记，原话还需要你单独确认。'),
      ]);
      await visit.attachment.submit('忘掉海棠路这条住址，连原话也删。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(8));
      final beforeDelete = jsonEncode(visit.requests[6]);
      expect(beforeDelete, contains(rawText));
      expect(beforeDelete, contains(rawCard['id']! as String));
      final forgetDefinition = (visit.requests[6]['tools']! as List).cast<Map>().singleWhere(
        (tool) => tool['name'] == 'forget',
      );
      final properties = (forgetDefinition['input_schema']! as Map)['properties']! as Map;
      expect(properties['deleteChat'], containsPair('type', 'boolean'));
      final quietDefinition = (visit.requests[6]['tools']! as List).cast<Map>().singleWhere(
        (tool) => tool['name'] == 'quiet',
      );
      final quietProperties = (quietDefinition['input_schema']! as Map)['properties']! as Map;
      expect((quietProperties['mode']! as Map)['enum'], unorderedEquals(['less', 'never', 'normal']));
      expect(quietProperties['topic'], containsPair('type', 'string'));
      final quietSchema = quietDefinition['input_schema']! as Map;
      expect(quietSchema['required'], ['mode']);
      expect(quietSchema['oneOf'], [
        {
          'required': ['card'],
          'not': {
            'required': ['topic'],
          },
        },
        {
          'required': ['topic'],
          'not': {
            'required': ['card'],
          },
          'properties': {
            'mode': {
              'enum': ['normal'],
            },
          },
        },
      ]);
      expect(jsonEncode(visit.requests[7]), isNot(contains(rawText)));
      final rawResults = <Map>[
        for (final message in (visit.requests[7]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final row in (message['content']! as List).cast<Map>())
              if (row['type'] == 'tool_result') row,
      ];
      expect(rawResults.single['tool_use_id'], 'raw-forget');
      expect(jsonDecode(rawResults.single['content']! as String), containsPair('applied', true));
      final pendingReceipt = jsonDecode(rawResults.single['content']! as String) as Map;
      expect(pendingReceipt['rawEraseState'], 'pending');
      final beforePendingRead = ownerChanges;
      final rawPending = visit.attachment.pendingRawErase!;
      expect(rawPending.id, pendingReceipt['pendingRawEraseId']);
      expect(rawPending.previewText, contains(rawText));
      expect(rawPending.rawMessageCount, 1);
      expect(rawPending.expiresAtUtcMs, isNull);
      expect(visit.attachment.pendingRawErase!.id, rawPending.id);
      expect(ownerChanges, beforePendingRead);
      expect(store.messages().singleWhere((row) => row['id'] == rawSource['id'])['text'], rawText);
      expect(
        store.messages().singleWhere((row) => row['id'] == rawSource['id'])['source_rev'],
        rawSource['source_rev'],
      );
      expect(store.cards().any((card) => card['id'] == rawCard['id']), isFalse);
      final toolNames = (visit.requests[6]['tools']! as List).cast<Map>().map((tool) => tool['name']);
      expect(toolNames, isNot(contains('confirmRawErase')));
      expect(toolNames, isNot(contains('declineRawErase')));
      expect(toolNames, isNot(contains('markRawEraseOffered')));
      // The original submit has completed its finally/closed model turn.
      // A model proposal or a getter alone cannot authorize physical erasure.
      expect(visit.agent.running, isFalse);
      expect(visit.attachment.confirmRawErase(rawPending.id).state, 'deferred');
      expect(visit.attachment.pendingRawErase!.expiresAtUtcMs, isNull);
      expect(store.messages().any((row) => row['id'] == rawSource['id']), isTrue);
      rawResident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: const CompanionCharacter(name: '伙伴'),
        moves: const CompanionMoves(),
        sourceKey: null,
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      expect(rawResident.pendingRawErase!.id, rawPending.id);
      final beforeOffer = ownerChanges;
      expect(visit.attachment.markRawEraseOffered(rawPending.id).state, 'awaiting');
      expect(ownerChanges, greaterThan(beforeOffer));
      final originalDeadline = visit.attachment.pendingRawErase!.expiresAtUtcMs;
      expect(originalDeadline, rawClock + 5 * 60000);
      rawClock += 1000;
      visit.clockAt = rawClock;
      expect(rawResident.markRawEraseOffered(rawPending.id).state, 'awaiting');
      expect(rawResident.pendingRawErase!.expiresAtUtcMs, originalDeadline);
      expect(visit.attachment.pendingRawErase!.expiresAtUtcMs, originalDeadline);
      expect(rawPending.expiresAtUtcMs, isNull);
      final paidBeforeConfirmation = {for (final row in store.requests()) row['id']! as String: row};
      final beforeConfirm = ownerChanges;
      expect(visit.attachment.confirmRawErase(rawPending.id).state, 'confirmed');
      expect(ownerChanges, greaterThan(beforeConfirm));
      expect(visit.ui.controlChanges.last, isFalse);
      expect(visit.attachment.pendingRawErase, isNull);
      final repeatedConfirmation = visit.attachment.confirmRawErase(rawPending.id);
      expect(repeatedConfirmation.state, 'confirmed');
      expect(repeatedConfirmation.changedCardIds, isEmpty);
      expect(rawResident.pendingRawErase, isNull);
      rawResident.close();
      rawResident = null;
      expect(visit.requests, hasLength(8));
      expect({for (final row in store.requests()) row['id']! as String: row}, paidBeforeConfirmation);
      expect(store.messages().any((row) => row['id'] == rawSource['id']), isFalse);
      expect(store.cards().any((card) => card['id'] == rawCard['id']), isFalse);
      final retainedSource = store.messages().singleWhere((row) => row['id'] == keptSource['id']);
      expect(retainedSource['text'], keptText);
      expect(retainedSource['source_rev'], keptSource['source_rev']);
      expect(store.cards().singleWhere((card) => card['id'] == kept.targetId), keptCard);

      // Deleting raw text does not refund or erase the actual prior requests.
      // Match IDs: this fixture's equal timestamps do not define HTTP order.
      final after = {for (final row in store.requests()) row['id']! as String: row};
      expect(after, hasLength(8));
      for (final entry in paid.entries) {
        expect(after[entry.key], entry.value);
      }
      final newRequests = after.entries
          .where((entry) => !paid.containsKey(entry.key))
          .map((entry) => entry.value)
          .toList();
      expect(newRequests, hasLength(2));
      for (final row in newRequests) {
        expect(row['origin'], 'local');
        expect(row['category'], 'chat');
        expect(row['sent_at_ms'], isNotNull);
        expect(row['state'], 'finished');
        expect(row['terminal'], 'complete');
        expect(row['input_uncached'], 12);
        expect(row['input_cache_read'], 0);
        expect(row['input_cache_write'], 0);
        expect(row['output_tokens'], 8);
        expect(row['raw_usage'], containsPair('http_status', 200));
        expect(row['raw_usage'], containsPair('complete', true));
      }

      // A real user invitation reaches both fixed and ordinary layers, but
      // the next ordinary user turn does not inherit that permission. Keep
      // all eight original HTTP/forget/usage observations above intact.
      visit.attachment.updateCharacter(
        const CompanionCharacter(name: '伙伴'),
        const CompanionMoves(),
        sourceKey: 'builtin:companion/whale-girl',
      );
      expect(await visit.attachment.openMemory(), same(visit.memory));
      final invitationRole = visit.attachment.characterId!;
      final invitationSource = store.submitMessage(
        id: 'wire-fixed-invitation-source',
        sessionId: originalSource['session_id']! as String,
        characterId: invitationRole,
        text: '我们看过玉兰，散步时更自在。',
        saidAtUtc: _now,
        offsetMinutes: originalSource['offset_minutes']! as int,
      );
      final invitationSetup =
          store.beginAgentTurn(
                messageId: invitationSource['id']! as String,
                expectedSourceRev: invitationSource['source_rev']! as int,
                shownCardRevisions: {kept.targetId!: keptCard['row_rev']! as int},
              )['id']!
              as String;
      expect(
        store
            .applyAgentMemoryTool(
              turnId: invitationSetup,
              callId: 'wire-quiet-postcards',
              toolName: 'quiet',
              input: {'card': kept.targetId, 'mode': 'never'},
            )
            .applied,
        isTrue,
      );
      final invitationStory = store.applyAgentMemoryTool(
        turnId: invitationSetup,
        callId: 'wire-magnolia-story',
        toolName: 'remember',
        input: {
          'collection': 'our_story',
          'text': '我们看过玉兰。',
          'keywords': ['玉兰'],
        },
      );
      expect(invitationStory.applied, isTrue);
      expect(
        store
            .applyAgentMemoryTool(
              turnId: invitationSetup,
              callId: 'wire-quiet-magnolia',
              toolName: 'quiet',
              input: {'card': invitationStory.targetId, 'mode': 'never'},
            )
            .applied,
        isTrue,
      );
      const impressionText = '聊过玉兰之后，散步时彼此更自在。';
      final invitationImpression = store.applyAgentMemoryTool(
        turnId: invitationSetup,
        callId: 'wire-magnolia-impression',
        toolName: 'impression',
        input: {
          'text': impressionText,
          'keywords': ['散步'],
        },
      );
      expect(invitationImpression.applied, isTrue);
      store.closeAgentTurn(invitationSetup);
      final storyRow = store.cards().singleWhere((row) => row['id'] == invitationStory.targetId);
      final impressionRow = store.cards().singleWhere((row) => row['id'] == invitationImpression.targetId);
      expect(impressionRow['topic_id'], storyRow['topic_id']);
      expect(impressionRow['topic_mode'], 'never');
      final invitationControls = store.topicControls();
      visit.memory.changed();
      replies.addAll([
        _message(
          calls: [
            ('wire-fixed-related', 'related', {'card': invitationImpression.targetId}),
          ],
        ),
        _message(words: '想起玉兰时，散步也很轻松。'),
      ]);
      await visit.attachment.submit('聊聊玉兰');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(10));
      for (final body in visit.requests.skip(8).take(2)) {
        final blocks = <Map>[
          for (final message in (body['messages']! as List).cast<Map>())
            if (message['role'] == 'user' && message['content'] is List)
              for (final block in (message['content']! as List).cast<Map>())
                if (block['type'] == 'text' && (block['text']! as String).startsWith('{"type":"companion_memory"'))
                  jsonDecode(block['text']! as String) as Map,
        ];
        final items = (blocks.single['items']! as List).cast<Map>();
        expect(items.map((row) => row['id']), containsAll([invitationStory.targetId, invitationImpression.targetId]));
        expect(items.singleWhere((row) => row['id'] == invitationImpression.targetId)['text'], impressionText);
      }
      final invitedToolResult = <Map>[
        for (final message in (visit.requests[9]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final block in (message['content']! as List).cast<Map>())
              if (block['type'] == 'tool_result') block,
      ].singleWhere((row) => row['tool_use_id'] == 'wire-fixed-related');
      expect(jsonDecode(invitedToolResult['content']! as String), containsPair('applied', true));

      replies.addAll([
        _message(
          calls: [
            ('wire-explicit-recall', 'recall', {'query': '聊聊玉兰'}),
          ],
        ),
        _message(words: '今天也可以慢慢聊。'),
      ]);
      await visit.attachment.submit('今天随便说几句。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(12));
      for (final body in visit.requests.skip(10)) {
        final fixedBlocks = <Map>[
          for (final message in (body['messages']! as List).cast<Map>())
            if (message['role'] == 'user' && message['content'] is List)
              for (final block in (message['content']! as List).cast<Map>())
                if (block['type'] == 'text' && (block['text']! as String).startsWith('{"type":"companion_memory"'))
                  jsonDecode(block['text']! as String) as Map,
        ];
        expect(fixedBlocks, isEmpty);
      }
      final explicitRecallResult = <Map>[
        for (final message in (visit.requests[11]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final block in (message['content']! as List).cast<Map>())
              if (block['type'] == 'tool_result') block,
      ].singleWhere((row) => row['tool_use_id'] == 'wire-explicit-recall');
      final recallPayload = jsonDecode(explicitRecallResult['content']! as String) as Map;
      expect(recallPayload['applied'], isTrue);
      expect((recallPayload['selection']! as Map)['items'], isEmpty, reason: 'the model query is not a new invitation');
      expect(store.cards().singleWhere((row) => row['id'] == invitationImpression.targetId), impressionRow);
      expect(store.cards().singleWhere((row) => row['id'] == invitationStory.targetId), storyRow);
      expect(store.topicControls(), invitationControls);
      final afterInvitations = {for (final row in store.requests()) row['id']! as String: row};
      expect(afterInvitations, hasLength(12));
      for (final entry in after.entries) {
        expect(afterInvitations[entry.key], entry.value);
      }
      final invitationRequests = afterInvitations.entries
          .where((entry) => !after.containsKey(entry.key))
          .map((entry) => entry.value)
          .toList();
      expect(invitationRequests, hasLength(4));
      for (final row in invitationRequests) {
        expect(row['sent_at_ms'], isNotNull);
        expect(row['terminal'], 'complete');
        expect(row['state'], 'finished');
        expect(row['input_uncached'], 12);
        expect(row['output_tokens'], 8);
        expect(row['raw_usage'], containsPair('http_status', 200));
      }

      // Keep the original twelve paid HTTP observations above. Each following
      // proposal still comes from this same public attachment/resident loop;
      // only the separate owner actions may erase its frozen original source.
      const declineText = '我住青松路。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-decline-remember',
              'remember',
              {
                'text': declineText,
                'keywords': ['青松路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await visit.attachment.submit(declineText);
      final declineSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final declineCard = store.cards().singleWhere((card) => card['text'] == declineText);
      replies.addAll([
        _message(
          calls: [
            ('raw-decline-forget', 'forget', {'card': declineCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '卡片已忘记，原话还在。'),
      ]);
      await visit.attachment.submit('忘掉青松路住址，原话先留着。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(16));
      final declined = visit.attachment.pendingRawErase!;
      final beforeDecline = ownerChanges;
      expect(visit.attachment.declineRawErase(declined.id).state, 'declined');
      expect(ownerChanges, greaterThan(beforeDecline));
      expect(visit.attachment.confirmRawErase(declined.id).state, 'declined');
      expect(visit.attachment.pendingRawErase, isNull);
      expect(store.messages().singleWhere((row) => row['id'] == declineSource['id'])['text'], declineText);
      expect(
        store.messages().singleWhere((row) => row['id'] == declineSource['id'])['source_rev'],
        declineSource['source_rev'],
      );
      expect(store.cards().any((card) => card['id'] == declineCard['id']), isFalse);
      expect(visit.requests, hasLength(16));

      const expiryText = '我住银杉路。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-expiry-remember',
              'remember',
              {
                'text': expiryText,
                'keywords': ['银杉路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await visit.attachment.submit(expiryText);
      final expirySource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final expiryCard = store.cards().singleWhere((card) => card['text'] == expiryText);
      replies.addAll([
        _message(
          calls: [
            ('raw-expiry-forget', 'forget', {'card': expiryCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '原话等待你的确认。'),
      ]);
      await visit.attachment.submit('忘掉银杉路住址，连原话也删。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(20));
      final expiring = visit.attachment.pendingRawErase!;
      expect(visit.attachment.markRawEraseOffered(expiring.id).state, 'awaiting');
      rawClock = visit.attachment.pendingRawErase!.expiresAtUtcMs!;
      visit.clockAt = rawClock;
      final beforeExpiredRead = ownerChanges;
      expect(visit.attachment.pendingRawErase, isNull);
      expect(ownerChanges, beforeExpiredRead);
      expect(visit.attachment.confirmRawErase(expiring.id).state, 'expired');
      expect(store.messages().singleWhere((row) => row['id'] == expirySource['id'])['text'], expiryText);
      expect(
        store.messages().singleWhere((row) => row['id'] == expirySource['id'])['source_rev'],
        expirySource['source_rev'],
      );
      expect(visit.requests, hasLength(20));

      const controlText = '我住云杉路。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-control-remember',
              'remember',
              {
                'text': controlText,
                'keywords': ['云杉路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await visit.attachment.submit(controlText);
      final controlSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final controlCard = store.cards().singleWhere((card) => card['text'] == controlText);
      replies.addAll([
        _message(
          calls: [
            ('raw-control-forget', 'forget', {'card': controlCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '原话等待你的确认。'),
      ]);
      await visit.attachment.submit('忘掉云杉路住址，连原话也删。');
      expect(visit.attachment.error, isNull);
      expect(visit.requests, hasLength(24));
      final invalidated = visit.attachment.pendingRawErase!;
      expect(visit.attachment.markRawEraseOffered(invalidated.id).state, 'awaiting');
      store.saveManual(
        const CompanionMemory(id: '33333333-3333-4333-8333-333333333333', text: '这是独立的手动卡。', keywords: ['核对']),
        expectedRowRev: null,
        currentValueChange: true,
        realityKnown: true,
      );
      visit.memory.changed();
      expect(visit.ui.controlChanges.last, isFalse);
      expect(visit.attachment.pendingRawErase, isNull);
      expect(visit.attachment.confirmRawErase(invalidated.id).state, 'invalidated');
      expect(store.messages().singleWhere((row) => row['id'] == controlSource['id'])['text'], controlText);
      expect(
        store.messages().singleWhere((row) => row['id'] == controlSource['id'])['source_rev'],
        controlSource['source_rev'],
      );
      expect(visit.requests, hasLength(24));

      // A never-offered external record survives the old Visit, in this same
      // phone Owner. The next actual room must not require another model call.
      const rawCharacter = CompanionCharacter(name: '伙伴');
      const rawSourceKey = 'builtin:companion/whale-girl';
      rawResident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: rawCharacter,
        moves: const CompanionMoves(),
        sourceKey: rawSourceKey,
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      expect(await rawResident.openMemory(), same(visit.memory));
      visit.attachment.detach();
      expect(visit.attachment.isAttached, isFalse);
      expect(rawResident.active, isTrue);
      const deferredText = '我住榆树路。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-deferred-remember',
              'remember',
              {
                'text': deferredText,
                'keywords': ['榆树路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await rawResident.submit(deferredText, fromFloat: true);
      final deferredSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final deferredCard = store.cards().singleWhere((card) => card['text'] == deferredText);
      replies.addAll([
        _message(
          calls: [
            ('raw-deferred-forget', 'forget', {'card': deferredCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '原话还在，等你方便时确认。'),
      ]);
      await rawResident.submit('忘掉榆树路住址，连原话也删。', fromFloat: true);
      expect(visit.requests, hasLength(28));
      final deferred = rawResident.pendingRawErase!;
      expect(deferred.expiresAtUtcMs, isNull);
      expect(deferred.rawMessageCount, 1);
      final oldResident = rawResident;
      oldResident.close();
      rawResident = null;
      expect(oldResident.active, isFalse);
      expect(oldResident.pendingRawErase, isNull);
      expect(store.messages().singleWhere((row) => row['id'] == deferredSource['id'])['text'], deferredText);
      rawRoom = visit.agent.attach(
        root: Future.value(visit.root),
        character: rawCharacter,
        moves: const CompanionMoves(),
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      rawRoom.updateCharacter(rawCharacter, const CompanionMoves(), sourceKey: rawSourceKey);
      expect(await rawRoom.openMemory(), same(visit.memory));
      expect(rawRoom.characterId, invitationRole);
      final carried = rawRoom.pendingRawErase!;
      expect(carried.id, deferred.id);
      expect(carried.previewText, deferred.previewText);
      expect(carried.rawMessageCount, deferred.rawMessageCount);
      expect(carried.expiresAtUtcMs, isNull);
      expect(() => oldResident.markRawEraseOffered(carried.id), throwsA(isA<DshClosedException>()));
      expect(() => oldResident.confirmRawErase(carried.id), throwsA(isA<DshClosedException>()));
      expect(() => oldResident.declineRawErase(carried.id), throwsA(isA<DshClosedException>()));
      expect(() => visit.attachment.declineRawErase(carried.id), throwsA(isA<DshClosedException>()));
      expect(rawRoom.pendingRawErase!.id, carried.id);
      expect(rawRoom.markRawEraseOffered(carried.id).state, 'awaiting');
      expect(rawRoom.confirmRawErase(carried.id).state, 'confirmed');
      expect(store.messages().any((row) => row['id'] == deferredSource['id']), isFalse);
      expect(visit.requests, hasLength(28));

      // Once actually offered, closing every external window revokes it.
      rawResident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: rawCharacter,
        moves: const CompanionMoves(),
        sourceKey: rawSourceKey,
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      expect(await rawResident.openMemory(), same(visit.memory));
      rawRoom.detach();
      rawRoom = null;
      const awaitingText = '我住白杨路。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-awaiting-remember',
              'remember',
              {
                'text': awaitingText,
                'keywords': ['白杨路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await rawResident.submit(awaitingText);
      final awaitingSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final awaitingCard = store.cards().singleWhere((card) => card['text'] == awaitingText);
      replies.addAll([
        _message(
          calls: [
            ('raw-awaiting-forget', 'forget', {'card': awaitingCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '原话等待你的确认。'),
      ]);
      await rawResident.submit('忘掉白杨路住址，连原话也删。');
      expect(visit.requests, hasLength(32));
      final awaiting = rawResident.pendingRawErase!;
      expect(rawResident.markRawEraseOffered(awaiting.id).state, 'awaiting');
      expect(rawResident.pendingRawErase!.expiresAtUtcMs, isNotNull);
      rawResident.close();
      rawResident = null;
      rawRoom = visit.agent.attach(
        root: Future.value(visit.root),
        character: rawCharacter,
        moves: const CompanionMoves(),
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      rawRoom.updateCharacter(rawCharacter, const CompanionMoves(), sourceKey: rawSourceKey);
      expect(await rawRoom.openMemory(), same(visit.memory));
      expect(rawRoom.pendingRawErase, isNull);
      expect(rawRoom.confirmRawErase(awaiting.id).state, 'invalidated');
      expect(store.messages().singleWhere((row) => row['id'] == awaitingSource['id'])['text'], awaitingText);
      expect(
        store.messages().singleWhere((row) => row['id'] == awaitingSource['id'])['source_rev'],
        awaitingSource['source_rev'],
      );
      expect(visit.requests, hasLength(32));

      // Actual room departure also revokes a never-offered record even while
      // the resident lease keeps this Visit and its normal conversation alive.
      const leavingText = '我住水杉路。';
      replies.addAll([
        _message(
          calls: [
            (
              'raw-leaving-remember',
              'remember',
              {
                'text': leavingText,
                'keywords': ['水杉路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await rawRoom.submit(leavingText);
      final leavingSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final leavingCard = store.cards().singleWhere((card) => card['text'] == leavingText);
      replies.addAll([
        _message(
          calls: [
            ('raw-leaving-forget', 'forget', {'card': leavingCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(words: '原话还在，等待单独确认。'),
      ]);
      await rawRoom.submit('忘掉水杉路住址，连原话也删。');
      expect(visit.requests, hasLength(36));
      final leaving = rawRoom.pendingRawErase!;
      expect(leaving.expiresAtUtcMs, isNull);
      rawResident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: rawCharacter,
        moves: const CompanionMoves(),
        sourceKey: rawSourceKey,
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      expect(rawResident.pendingRawErase!.id, leaving.id);
      final oldRoom = rawRoom;
      oldRoom.detach();
      rawRoom = null;
      expect(rawResident.active, isTrue);
      expect(oldRoom.isAttached, isFalse);
      expect(oldRoom.pendingRawErase, isNull);
      expect(() => oldRoom.confirmRawErase(leaving.id), throwsA(isA<DshClosedException>()));
      expect(rawResident.pendingRawErase, isNull);
      expect(rawResident.confirmRawErase(leaving.id).state, 'invalidated');
      expect(store.messages().singleWhere((row) => row['id'] == leavingSource['id'])['text'], leavingText);
      expect(
        store.messages().singleWhere((row) => row['id'] == leavingSource['id'])['source_rev'],
        leavingSource['source_rev'],
      );
      expect(visit.requests, hasLength(36));
      final allPaid = {for (final row in store.requests()) row['id']! as String: row};
      expect(allPaid, hasLength(36));
      for (final entry in afterInvitations.entries) {
        expect(allPaid[entry.key], entry.value);
      }
      final additionalPaid = allPaid.entries
          .where((entry) => !afterInvitations.containsKey(entry.key))
          .map((entry) => entry.value)
          .toList();
      expect(additionalPaid, hasLength(24));
      for (final row in additionalPaid) {
        expect(row['origin'], 'local');
        expect(row['category'], 'chat');
        expect(row['sent_at_ms'], isNotNull);
        expect(row['state'], 'finished');
        expect(row['terminal'], 'complete');
        expect(row['input_uncached'], 12);
        expect(row['input_cache_read'], 0);
        expect(row['input_cache_write'], 0);
        expect(row['output_tokens'], 8);
        expect(row['raw_usage'], containsPair('http_status', 200));
        expect(row['raw_usage'], containsPair('complete', true));
      }

      // Keep all 36 original paid requests above. A later new remember does
      // not retire text, but its real control commit invalidates raw consent.
      expect(rawResident.active, isTrue);
      expect(visit.attachment.isAttached, isFalse);
      const sameRawText = '我住紫藤路。';
      const sameNewText = '我用竹木书签。';
      replies.addAll([
        _message(
          calls: [
            (
              'stale-same-setup',
              'remember',
              {
                'text': sameRawText,
                'keywords': ['紫藤路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await rawResident.submit(sameRawText, fromFloat: true);
      expect(visit.agent.error, isNull);
      expect(visit.requests, hasLength(38));
      final sameRawSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final sameRawCard = store.cards().singleWhere((card) => card['text'] == sameRawText);
      replies.addAll([
        _message(
          calls: [
            ('stale-same-forget', 'forget', {'card': sameRawCard['id'], 'deleteChat': true}),
            (
              'stale-same-remember',
              'remember',
              {
                'text': sameNewText,
                'keywords': ['竹木书签'],
              },
            ),
          ],
        ),
        _message(words: '卡片已忘记，也记下了新的书签信息；原话还在。'),
      ]);
      await rawResident.submit('忘掉紫藤路住址，连原话也删。另记：$sameNewText', fromFloat: true);
      expect(visit.agent.error, isNull);
      expect(visit.requests, hasLength(40));
      expect(jsonEncode(visit.requests[38]), contains(sameRawCard['id']! as String));
      final sameResults = <Map>[
        for (final message in (visit.requests[39]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final block in (message['content']! as List).cast<Map>())
              if (block['type'] == 'tool_result') block,
      ];
      expect(sameResults.map((row) => row['tool_use_id']), ['stale-same-forget', 'stale-same-remember']);
      expect(jsonDecode(sameResults.first['content']! as String), {
        'retiredAfterMemoryChange': true,
        'applied': true,
        'replayed': false,
        'changedCardIds': [sameRawCard['id']],
        'currentCardRevisions': <String, int>{},
        'targetId': sameRawCard['id'],
      });
      final sameRemember = jsonDecode(sameResults.last['content']! as String) as Map;
      final sameNewCard = store.cards().singleWhere((card) => card['text'] == sameNewText);
      expect(sameRemember['applied'], isTrue);
      expect(sameRemember['replayed'], isFalse);
      expect(sameRemember['targetId'], sameNewCard['id']);
      expect(sameRemember['changedCardIds'], [sameNewCard['id']]);
      expect(sameRemember.containsKey('retiredAfterMemoryChange'), isFalse);
      expect((sameNewCard['evidence'] as List).single, containsPair('message_id', visit.agent.sourceId));
      expect(rawResident.pendingRawErase, isNull);
      expect(store.cards().any((card) => card['id'] == sameRawCard['id']), isFalse);
      expect(store.messages().singleWhere((row) => row['id'] == sameRawSource['id'])['text'], sameRawText);
      expect(
        store.messages().singleWhere((row) => row['id'] == sameRawSource['id'])['source_rev'],
        sameRawSource['source_rev'],
      );

      // A fresh forget is visible on the next real HTTP continuation. Only the
      // later remember removes its three transient fields from the old exchange.
      const laterRawText = '我住紫檀路。';
      const laterNewText = '我用皮革书签。';
      replies.addAll([
        _message(
          calls: [
            (
              'stale-later-setup',
              'remember',
              {
                'text': laterRawText,
                'keywords': ['紫檀路'],
              },
            ),
          ],
        ),
        _message(words: '这条住址已记下。'),
      ]);
      await rawResident.submit(laterRawText, fromFloat: true);
      expect(visit.agent.error, isNull);
      expect(visit.requests, hasLength(42));
      final laterRawSource = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final laterRawCard = store.cards().singleWhere((card) => card['text'] == laterRawText);
      replies.addAll([
        _message(
          calls: [
            ('stale-later-forget', 'forget', {'card': laterRawCard['id'], 'deleteChat': true}),
          ],
        ),
        _message(
          calls: [
            (
              'stale-later-remember',
              'remember',
              {
                'text': laterNewText,
                'keywords': ['皮革书签'],
              },
            ),
          ],
        ),
        _message(words: '卡片已忘记，原话仍留着；新的书签信息已记下。'),
      ]);
      await rawResident.submit('忘掉紫檀路住址，连原话也删。另记：$laterNewText', fromFloat: true);
      expect(visit.agent.error, isNull);
      expect(visit.requests, hasLength(45));
      expect(jsonEncode(visit.requests[42]), contains(laterRawCard['id']! as String));
      final freshForget = <Map>[
        for (final message in (visit.requests[43]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final block in (message['content']! as List).cast<Map>())
              if (block['type'] == 'tool_result') block,
      ].single;
      expect(freshForget['tool_use_id'], 'stale-later-forget');
      final freshPayload = jsonDecode(freshForget['content']! as String) as Map;
      expect(freshPayload['applied'], isTrue);
      expect(freshPayload['replayed'], isFalse);
      expect(freshPayload['rawEraseState'], 'pending');
      expect(freshPayload['pendingRawEraseId'], isA<String>());
      expect(freshPayload['rawEraseMessage'], contains('separate confirmation'));
      final laterResults = <Map>[
        for (final message in (visit.requests[44]['messages']! as List).cast<Map>())
          if (message['role'] == 'user' && message['content'] is List)
            for (final block in (message['content']! as List).cast<Map>())
              if (block['type'] == 'tool_result') block,
      ];
      expect(laterResults.map((row) => row['tool_use_id']), ['stale-later-forget', 'stale-later-remember']);
      final withoutPending = Map<String, Object?>.from(freshPayload)
        ..remove('pendingRawEraseId')
        ..remove('rawEraseState')
        ..remove('rawEraseMessage');
      expect(
        {...laterResults.first, 'content': jsonDecode(laterResults.first['content']! as String)},
        {...freshForget, 'content': withoutPending},
      );
      final laterRemember = jsonDecode(laterResults.last['content']! as String) as Map;
      final laterNewCard = store.cards().singleWhere((card) => card['text'] == laterNewText);
      expect(laterRemember['applied'], isTrue);
      expect(laterRemember['replayed'], isFalse);
      expect(laterRemember['targetId'], laterNewCard['id']);
      expect(laterRemember['changedCardIds'], [laterNewCard['id']]);
      expect(laterRemember.containsKey('retiredAfterMemoryChange'), isFalse);
      expect((laterNewCard['evidence'] as List).single, containsPair('message_id', visit.agent.sourceId));
      expect(rawResident.pendingRawErase, isNull);
      expect(store.cards().any((card) => card['id'] == laterRawCard['id']), isFalse);
      expect(store.messages().singleWhere((row) => row['id'] == laterRawSource['id'])['text'], laterRawText);
      expect(
        store.messages().singleWhere((row) => row['id'] == laterRawSource['id'])['source_rev'],
        laterRawSource['source_rev'],
      );
      final afterStaleResults = {for (final row in store.requests()) row['id']! as String: row};
      expect(afterStaleResults, hasLength(45));
      for (final entry in allPaid.entries) {
        expect(afterStaleResults[entry.key], entry.value);
      }
      final staleRequests = afterStaleResults.entries
          .where((entry) => !allPaid.containsKey(entry.key))
          .map((entry) => entry.value)
          .toList();
      expect(staleRequests, hasLength(9));
      for (final row in staleRequests) {
        expect(row['origin'], 'local');
        expect(row['category'], 'chat');
        expect(row['sent_at_ms'], isNotNull);
        expect(row['state'], 'finished');
        expect(row['terminal'], 'complete');
        expect(row['input_uncached'], 12);
        expect(row['input_cache_read'], 0);
        expect(row['input_cache_write'], 0);
        expect(row['output_tokens'], 8);
        expect(row['raw_usage'], containsPair('http_status', 200));
        expect(row['raw_usage'], containsPair('complete', true));
      }
      // Keep all 45 preceding HTTP/usage observations. This new explicit request
      // obtains its opaque target from the actual tool response on the wire.
      const retryText = '我收藏了红色陶杯。';
      final resident = rawResident;
      replies.addAll([
        _message(calls: [('new-cup-card', 'remember', {'text': retryText, 'keywords': ['陶杯']})]),
        _message(words: '记住了。'),
      ]);
      await resident.submit(retryText, fromFloat: true);
      final original = store.messages().singleWhere((row) => row['id'] == visit.agent.sourceId);
      final cup = store.cards().singleWhere((card) => card['text'] == retryText);
      replies.addAll([
        _message(calls: [('original-cup-forget', 'forget', {'card': cup['id'], 'deleteChat': true})]),
        _message(words: '记忆已忘，原话等你确认。'),
      ]);
      await resident.submit('忘掉红色陶杯，提请删掉当时原话。', fromFloat: true);
      final first = resident.pendingRawErase!;
      expect(resident.markRawEraseOffered(first.id).state, 'awaiting');
      expect(resident.declineRawErase(first.id).state, 'declined');
      final beforeControl = store.archive['control_revision'];
      final beforeCutoff = store.archive['history_after_seq'];
      final beforeRetry = visit.requests.length;
      String? offeredDuringNotify;
      void observeOffer() {
        final current = resident.pendingRawErase;
        if (current != null) offeredDuringNotify = current.id;
      }
      const readCall = 'locate-original-cup', askCall = 'fresh-cup-confirmation';
      retryStep = (body) {
        final last = (body['messages'] as List).last as Map;
        final content = last['content'];
        if (content is! List) return;
        final receipts = content.whereType<Map>().where((row) => row['type'] == 'tool_result');
        for (final row in receipts) {
          if (row['tool_use_id'] == readCall) {
            final read = jsonDecode(row['content'] as String) as Map;
            expect(read['applied'], isTrue);
            expect(read['cards'], isEmpty);
            expect(read['targetId'], isA<String>());
            expect(read.containsKey('pendingRawEraseId'), isFalse);
            expect(resident.pendingRawErase, isNull);
            replies.add(_message(calls: [
              (askCall, 'forget', {'rawEraseRetry': read['targetId'], 'deleteChat': true}),
            ]));
          } else if (row['tool_use_id'] == askCall) {
            final result = jsonDecode(row['content'] as String) as Map;
            expect(result['changedCardIds'], isEmpty);
            expect(result['pendingRawEraseId'], offeredDuringNotify);
            expect(result['rawEraseState'], 'pending');
            replies.add(_message(words: '请你重新确认。'));
          }
        }
      };
      visit.memory.addListener(observeOffer);
      try {
        replies.add(_message(calls: [(readCall, 'related', {'rawEraseRetry': true})]));
        await resident.submit('请重新发起，删掉上次陶杯那句原话。', fromFloat: true);
      } finally {
        retryStep = null;
        visit.memory.removeListener(observeOffer);
      }
      expect(visit.agent.error, isNull);
      expect(visit.requests.length, beforeRetry + 3);
      final fresh = resident.pendingRawErase!;
      expect(offeredDuringNotify, fresh.id);
      expect(fresh.id, isNot(first.id));
      expect(fresh.expiresAtUtcMs, isNull);
      expect(resident.confirmRawErase(first.id).state, 'not_found');
      expect(store.archive['control_revision'], beforeControl);
      expect(store.archive['history_after_seq'], beforeCutoff);
      expect(store.messages().any((row) => row['id'] == original['id']), isTrue);
      expect(resident.markRawEraseOffered(fresh.id).state, 'awaiting');
      expect(resident.pendingRawErase!.expiresAtUtcMs, rawClock + 5 * 60000);
      expect(resident.confirmRawErase(fresh.id).state, 'confirmed');
      expect(store.messages().any((row) => row['id'] == original['id']), isFalse);
      expect(store.archive['history_after_seq'], beforeCutoff);
    } finally {
      rawRoom?.detach();
      rawResident?.close();
      visit.memory.removeListener(ownerChanged);
      await visit.close();
    }
  });

  test('a screen story reaches the ordinary initiative and is consumed once by the existing display ledger', () async {
    SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
    var wall = _now, mono = 0;
    var configured = false;
    final room = _FollowupUi();
    final requests = <Map>[];
    CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
      mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
      client: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map);
        return _message(words: jsonEncode({'action': 'line', 'text': '阿舟那个灯塔结尾，我还记得你当时怎么吐槽。'}));
      }),
    );
    final visit = await _Visit.open(const [], roomUi: room,
      clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono), memoryTransport: transport);
    visit.attachment.updateCharacter(const CompanionCharacter(name: '伙伴'), const CompanionMoves(),
        sourceKey: companionBundledCharacterKey);
    final role = visit.attachment.characterId!;
    final story = _rememberScreenStory(visit, role, 1,
        '一起在星河视频看阿舟的灯塔视频，你吐槽他剪辑拖沓，我们接着聊了好几轮。', ['阿舟', '星河视频'],
        at: wall - 86400000);
    expect((story['evidence']! as List).cast<Map>().any((proof) => (proof['message_id'] as String).startsWith('screen:')), isTrue);
    expect(visit.memory.store.nextMemoryInitiative(nowMs: wall, offsetMinutes: 0, characterId: role)!['card_id'], story['id']);
    visit.memory.changed();
    await pumpEventQueue();
    configured = true;
    room.visible = true;
    visit.attachment.observe(room.initiativeView);
    await pumpEventQueue();
    expect(requests, isEmpty, reason: 'a recalled screen story still waits for the existing quiet opportunity');
    wall += 46000;
    mono += 46000;
    visit.attachment.observe(room.initiativeView);
    await _until(() => requests.length == 1 && !visit.memory.working);
    await pumpEventQueue();
    final input = jsonDecode(((requests.single['messages']! as List).single as Map)['content']! as String) as Map;
    expect((input['memory']! as Map)['collection'], 'our_story');
    expect((input['memory']! as Map)['text'], story['text']);
    expect(room.lines, ['阿舟那个灯塔结尾，我还记得你当时怎么吐槽。']);
    expect(visit.database.select('SELECT state FROM memory_initiative_spends').single['state'], 'shown');
    expect(visit.memory.store.nextMemoryInitiative(nowMs: wall + 3600000, offsetMinutes: 0, characterId: role), isNull,
        reason: 'the same stored revision is consumed, beyond the current UI opportunity as well');
  });

  for (final outcome in ['shown', 'declined', 'corrected', 'forgotten', 'restarted', 'expired', 'replaced', 'replacement declined', 'voice', 'farewell']) {
    test('answer to a screen story followup carries her exact displayed wording: $outcome', () async {
      SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
      const wording = '刚才想到个暗号，我们把那段叫作蓝门牌邮局怎么样？';
      const answer = '你说的那个是什么意思？';
      var wall = _now, mono = 0;
      var configured = false;
      final room = _FollowupUi()..accepts = outcome != 'declined';
      final drafts = <Map>[];
      CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
        mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
        client: () => MockClient((request) async {
          drafts.add(jsonDecode(request.body) as Map);
          return _message(words: jsonEncode({'action': 'line', 'text': wording}));
        }),
      );
      final visit = await _Visit.open(
        [_message(words: '我们接着说。'), _message(words: '好呀。')],
        roomUi: room,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono),
        memoryTransport: transport,
      );
      visit.attachment.updateCharacter(const CompanionCharacter(name: '伙伴'), const CompanionMoves(),
          sourceKey: companionBundledCharacterKey);
      if (outcome == 'voice') _screenStoryResident(visit, _AmbientUi());
      final story = _rememberScreenStory(visit, visit.attachment.characterId!, 1,
          '昨天一起看了灯塔开门的画面。', ['灯塔'], at: wall - 86400000);
      visit.memory.changed();
      await pumpEventQueue();
      configured = true;
      room.visible = true;
      visit.attachment.observe(room.initiativeView);
      await pumpEventQueue();
      wall += 46000;
      mono += 46000;
      visit.attachment.observe(room.initiativeView);
      await _until(() => drafts.length == 1 && !visit.memory.working);
      await pumpEventQueue();
      configured = false;
      expect(jsonEncode(drafts.single), isNot(contains(wording)), reason: 'the exact sentence first exists in the draft');
      expect(room.lines, outcome == 'declined' ? isEmpty : [wording]);
      final spend = visit.database.select('SELECT state FROM memory_initiative_spends').single;
      expect(spend['state'], outcome == 'declined' ? 'released' : 'shown');
      if (outcome == 'corrected') {
        visit.memory.store.saveManual(CompanionMemory(id: story['id']! as String,
          text: '昨天一起看的是白帆。', kind: 'episode', keywords: const []),
          expectedRowRev: story['row_rev']! as int, currentValueChange: true, realityKnown: true);
        visit.memory.changed();
      } else if (outcome == 'forgotten') {
        visit.memory.store.deleteCard(id: story['id']! as String, expectedRowRev: story['row_rev']! as int);
        visit.memory.changed();
      } else if (outcome == 'restarted') {
        await visit.attachment.restart();
      } else if (outcome == 'expired') {
        mono += const Duration(minutes: 31).inMilliseconds;
        wall += const Duration(minutes: 31).inMilliseconds;
      }
      if (outcome == 'replaced' || outcome == 'replacement declined') {
        room.accepts = outcome == 'replaced';
        const later = '我醒啦。';
        expect(room.showRoomLine(later), room.accepts);
        expect(room.lines.last, room.accepts ? later : wording);
      }
      if (outcome == 'voice') {
        // The room owns its call while the opaque call page covers its stage.
        room.visible = false;
        visit.attachment.observe(room.initiativeView);
      }
      final reply = outcome == 'farewell' ? '再见' : answer;
      await visit.attachment.submit(reply, voiceCall: outcome == 'voice');
      expect(visit.attachment.error, isNull);
      final request = jsonEncode(visit.requests.single);
      expect(request, contains(reply));
      if (outcome == 'voice') expect(_context(visit.requests.single)['window'], 'voice');
      final latest = ['shown', 'replacement declined', 'voice', 'farewell'].contains(outcome);
      expect(request, latest ? contains(wording) : isNot(contains(wording)));
      if (latest) {
        expect(jsonEncode(_context(visit.requests.single)), contains(wording));
        await visit.attachment.submit('换件事情说吧。');
        expect(visit.requests, hasLength(2));
        expect(jsonEncode(visit.requests.last), isNot(contains(wording)));
      }
      expect(visit.memory.store.messages().where((row) => row['role'] == 'user').map((row) => row['text']),
          isNot(contains(wording)), reason: 'her own words cannot become a user source');
    });
  }

  for (final silent in [false, true]) {
    test('public shared memory initiative uses the existing quiet and display ledger: silent=$silent', () async {
      SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
      var wall = _now, mono = 0;
      var configured = false;
      final room = _FollowupUi();
      final requests = <Map>[];
      CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
        mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
        client: () => MockClient((request) async {
          requests.add(jsonDecode(request.body) as Map);
          return _message(words: jsonEncode(silent
            ? {'action': 'silent', 'text': ''}
            : {'action': 'line', 'text': '那集灯塔的镜头还挺特别的。'}));
        }),
      );
      final visit = await _Visit.open(const [], roomUi: room,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono), memoryTransport: transport);
      _sharedMemoryTopic(visit, wall);
      visit.memory.changed();
      await pumpEventQueue();
      expect(visit.memory.working, isFalse);
      configured = true;
      room.visible = true;
      visit.attachment.observe(room.initiativeView);
      await pumpEventQueue();
      expect(requests, isEmpty, reason: 'a memory does not bypass the quiet period');
      wall += 46000;
      mono += 46000;
      visit.attachment.observe(room.initiativeView);
      await _until(() => requests.length == 1 && !visit.memory.working);
      await pumpEventQueue();
      expect(requests.single['system'], companionMemoryInitiativePrompt);
      final input = jsonDecode(((requests.single['messages']! as List).single as Map)['content']! as String) as Map;
      expect((input['memory']! as Map)['text'], '一起看了海边灯塔那一集。');
      expect(input.containsKey('invitation'), isFalse);
      expect(visit.memory.store.followups(), isEmpty);
      final spends = visit.database.select('SELECT * FROM memory_initiative_spends');
      if (silent) {
        expect(room.lines, isEmpty);
        expect(spends, isEmpty);
      } else {
        expect(room.lines, ['那集灯塔的镜头还挺特别的。']);
        expect(spends, hasLength(1));
        expect(spends.single['kind'], 'signal');
        expect(spends.single['opportunity_id'], isNull);
        expect(spends.single['state'], 'shown');
        expect(spends.single['id'], startsWith('memory:'));
      }
      visit.attachment.observe(room.initiativeView);
      await pumpEventQueue();
      expect(requests, hasLength(1), reason: 'shown is durably consumed; silent is not retried in this opportunity');
    });
  }

  test('a new committed resident chat reopens memory topics after a farewell', () async {
    SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
    var wall = DateTime.utc(2026, 11, 22, 14).millisecondsSinceEpoch, mono = 0;
    var configured = false;
    final requests = <Map>[];
    CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
      mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
      client: () => MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map);
        return _message(words: '{"action":"line","text":"那集灯塔的镜头还挺特别的。"}');
      }),
    );
    final visit = await _Visit.open(
      [_message(words: '晚安。'), _message(words: '早上好。')],
      clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono, offsetMinutes: 480),
      memoryTransport: transport,
    );
    final remembered = _sharedMemoryTopic(visit, wall);
    final background = _NotificationUi(
      visit.agent, () => visit.container.read(companionInitiativeEnabledProvider) == true,
    );
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: const CompanionCharacter(name: '伙伴'),
      moves: const CompanionMoves(),
      sourceKey: 'local:shared-memory-initiative',
      ui: background,
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    background.resident = resident;
    final role = resident.characterId;
    void observe() => visit.attachment.observe(background.initiativeView);
    void advance(Duration elapsed) {
      wall += elapsed.inMilliseconds;
      mono += elapsed.inMilliseconds;
      visit.clockAt = wall;
    }

    try {
      visit.clockAt = wall;
      await resident.submit('晚安', fromFloat: true);
      await pumpEventQueue();
      expect(visit.requests, hasLength(1));
      expect(background.commits, ['晚安']);
      expect(visit.memory.working, isFalse);
      configured = true;
      observe();
      advance(const Duration(seconds: 46));
      observe();
      await pumpEventQueue();
      expect(requests, isEmpty);
      expect(background.delivered, isEmpty);

      // BOOTTIME and wall time both advance through an ordinary night. Waking
      // alone, or a button action without new words, does not undo goodbye.
      advance(const Duration(hours: 12));
      observe();
      await pumpEventQueue();
      expect(requests, isEmpty);
      visit.attachment.acted();
      advance(const Duration(seconds: 46));
      observe();
      await pumpEventQueue();
      expect(requests, isEmpty);

      final beforeFailure = visit.memory.store.messages();
      visit.database.execute(
        "CREATE TRIGGER reject_resumed_source BEFORE INSERT ON memory_events BEGIN SELECT RAISE(ABORT,'fixture'); END",
      );
      try {
        await resident.submit('这条还没提交成功。', fromFloat: true);
      } finally {
        visit.database.execute('DROP TRIGGER reject_resumed_source');
      }
      expect(background.failures, hasLength(1));
      expect(background.commits, ['晚安']);
      expect(visit.memory.store.messages(), beforeFailure);
      expect(visit.requests, hasLength(1));
      advance(const Duration(seconds: 46));
      observe();
      await pumpEventQueue();
      expect(requests, isEmpty, reason: 'a failed source cannot reopen the retired opportunity');

      // Keep unrelated tail extraction unconfigured, as in this fixture's
      // existing chat tests. The real wording worker is enabled after chat.
      configured = false;
      await resident.submit('早上好，我们继续聊。', fromFloat: true);
      await pumpEventQueue();
      expect(visit.requests, hasLength(2));
      expect(background.commits, ['晚安', '早上好，我们继续聊。']);
      expect(visit.memory.working, isFalse);
      expect(resident.characterId, role);
      expect(visit.container.read(companionInitiativeProvider).fault, isNull);
      configured = true;
      observe();
      expect(requests, isEmpty, reason: 'new chat still waits for the existing quiet period');
      advance(const Duration(seconds: 46));
      observe();
      await pumpEventQueue();
      expect(requests, hasLength(1), reason: 'the same resident must resume eligible memory topics after new chat');
      expect(requests.single['system'], companionMemoryInitiativePrompt);
      final input = jsonDecode(((requests.single['messages']! as List).single as Map)['content']! as String) as Map;
      expect((input['memory']! as Map)['text'], remembered['text']);
      expect(visit.memory.store.followups(), isEmpty);
      await background.entered.future.timeout(const Duration(seconds: 5));
      expect(background.delivered.single.text, '那集灯塔的镜头还挺特别的。');
      expect(background.delivered.single.id, startsWith('memory:'));
      expect(visit.database.select('SELECT state FROM memory_initiative_spends').single['state'], 'reserved');
      background.acknowledgement.complete(true);
      await _until(() => visit.database.select('SELECT state FROM memory_initiative_spends').single['state'] == 'shown');
      observe();
      await pumpEventQueue();
      expect(requests, hasLength(1), reason: 'the actual shown topic remains durably consumed');
      expect(background.delivered, hasLength(1));
    } finally {
      if (!background.acknowledgement.isCompleted) background.acknowledgement.complete(false);
      resident.close();
      await visit.close();
    }
  });

  for (final change in [
    (name: 'yesterday becomes today', sourceDay: 8, before: 480, after: -420, shown: false),
    (name: 'two days ago becomes three', sourceDay: 6, before: -420, after: 480, shown: false),
    (name: 'the local date remains eligible', sourceDay: 8, before: 480, after: 540, shown: true),
  ]) {
    test('a pending memory topic follows its current local date when ${change.name}', () async {
      SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
      var wall = DateTime.utc(2026, 3, 9, 0, 30).millisecondsSinceEpoch, mono = 0;
      var offset = change.before;
      var configured = false, requests = 0;
      final room = _FollowupUi();
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
        mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
        client: () => MockClient((request) {
          requests++;
          started.complete();
          return reply.future;
        }),
      );
      final visit = await _Visit.open(const [], roomUi: room, memoryTransport: transport,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono, offsetMinutes: offset));
      // This fixture records its source one day before the supplied instant.
      _sharedMemoryTopic(visit, DateTime.utc(2026, 3, change.sourceDay + 1, 12).millisecondsSinceEpoch);
      visit.memory.changed();
      await pumpEventQueue();
      configured = true;
      room.visible = true;
      visit.attachment.observe(room.initiativeView);
      wall += 46000;
      mono += 46000;
      visit.attachment.observe(room.initiativeView);
      await started.future.timeout(const Duration(seconds: 5));
      offset = change.after;
      final fresh = visit.memory.store.nextMemoryInitiative(
        nowMs: wall, offsetMinutes: offset, characterId: visit.attachment.characterId);
      expect(fresh != null, change.shown);
      reply.complete(_message(words: '{"action":"line","text":"那集的灯塔后来怎么样了？"}'));
      await _until(() => !visit.memory.working);
      await pumpEventQueue();
      expect(room.lines, change.shown ? ['那集的灯塔后来怎么样了？'] : isEmpty);
      final shown = visit.database.select("SELECT id FROM memory_initiative_spends WHERE state='shown'");
      expect(shown.length, change.shown ? 1 : 0);
      expect(requests, 1);
    });
  }

  test('public shared memory initiative does not present an old sentence after a correction during wording', () async {
    SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
    var wall = _now, mono = 0;
    var configured = false;
    final room = _FollowupUi();
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
      mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
      client: () => MockClient((request) {
        started.complete();
        return reply.future;
      }),
    );
    final visit = await _Visit.open(const [], roomUi: room,
      clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono), memoryTransport: transport);
    final remembered = _sharedMemoryTopic(visit, wall);
    visit.memory.changed();
    await pumpEventQueue();
    configured = true;
    room.visible = true;
    visit.attachment.observe(room.initiativeView);
    wall += 46000;
    mono += 46000;
    visit.attachment.observe(room.initiativeView);
    await started.future.timeout(const Duration(seconds: 5));
    visit.memory.store.saveManual(CompanionMemory(id: remembered['id']! as String,
      text: '一起看的是港口那一集。', kind: 'episode', keywords: const []),
      expectedRowRev: remembered['row_rev']! as int, currentValueChange: true, realityKnown: true);
    visit.memory.changed();
    reply.complete(_message(words: '{"action":"line","text":"昨天那集的灯塔后来怎么样了？"}'));
    await _until(() => !visit.memory.working);
    await pumpEventQueue();
    expect(room.lines, isEmpty);
    expect(visit.database.select('SELECT * FROM memory_initiative_spends'), isEmpty);
    expect(visit.memory.store.memoryRetrievalCandidates(characterId: visit.attachment.characterId).single['text'],
      '一起看的是港口那一集。');
  });

  test(
    'public followup affinity receipts survive owner rebuild and deduplicate the actual shown opportunity',
    () async {
      SharedPreferences.setMockInitialValues({'companion_mode': 'light', 'companion_initiative_enabled': true});
      var wall = _now, mono = 0;
      var configured = false;
      final room = _FollowupUi();
      final requests = <Map>[];
      CompanionLightMemoryTransport transport() => CompanionLightMemoryTransport(
        mind: CompanionMind.deepseek(apiKey: configured ? 'controlled-test-key' : ''),
        client: () => MockClient((request) async {
          requests.add(jsonDecode(request.body) as Map);
          return _message(words: jsonEncode({'action': 'line', 'text': '后来怎么样了？'}));
        }),
      );
      final visit = await _Visit.open(
        const [],
        roomUi: room,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono),
        memoryTransport: transport,
      );
      try {
        final store = visit.memory.store;
        final opportunities = <String>[];
        final presentations = <String>[];
        CompanionInitiative? previousOwner;
        String? firstRole;
        for (var round = 0; round < 2; round++) {
          if (round != 0) {
            configured = false;
            room.visible = false;
            visit.attachment.detach();
            // Rebuild the real initiative owner from the same durable ledger.
            // Its UI counter restarts; the actual shown receipts must survive.
            visit.container.invalidate(companionInitiativeProvider);
            wall += const Duration(days: 2).inMilliseconds;
            mono += const Duration(days: 2).inMilliseconds;
            room
              ..mounted = true
              ..presented = Completer();
            visit._attachment = visit.agent.attach(
              root: Future.value(visit.root),
              character: const CompanionCharacter(name: '伙伴'),
              moves: const CompanionMoves(),
              ui: room,
              mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
            );
            await visit.attachment.openMemory();
          }
          visit.attachment.updateCharacter(
            const CompanionCharacter(name: '伙伴'),
            const CompanionMoves(),
            sourceKey: 'local:followup-affinity-test',
          );
          final owner = visit.container.read(companionInitiativeProvider);
          if (previousOwner != null) expect(identical(owner, previousOwner), isFalse);
          previousOwner = owner;
          final role = visit.attachment.characterId!;
          firstRole ??= role;
          expect(role, firstRole);

          final source = store.submitMessage(
            id: 'followup-source-$round',
            sessionId: store.lightSessionId,
            text: round == 0 ? '我打算修琴，之后再问我。' : '我打算修画，之后再问我。',
            saidAtUtc: wall,
            offsetMinutes: 0,
            characterId: role,
          );
          final turn =
              store.beginAgentTurn(
                    messageId: source['id']! as String,
                    expectedSourceRev: source['source_rev']! as int,
                    shownCardRevisions: const {},
                  )['id']!
                  as String;
          final remembered = store.applyAgentMemoryTool(
            turnId: turn,
            callId: 'card-$round',
            toolName: 'remember',
            input: {'text': round == 0 ? '打算修琴' : '打算修画'},
          );
          expect(remembered.applied, isTrue);
          final later = store.applyAgentMemoryTool(
            turnId: turn,
            callId: 'later-$round',
            toolName: 'ask_later',
            input: {'card': remembered.targetId, 'whenMs': wall},
          );
          expect(later.applied, isTrue);
          final opportunity = later.targetId!;
          opportunities.add(opportunity);
          store.closeAgentTurn(turn);
          visit.memory.changed();
          // The worker claims its run before it asks for the (async) route;
          // with no key configured that run ends without a request.
          await pumpEventQueue();
          expect(visit.memory.working, isFalse);

          configured = true;
          room.visible = true;
          visit.attachment.observe(room.initiativeView);
          // Advance both injected clocks, then give the real owner a fresh
          // observation using the existing clock seam, without a wall-time sleep.
          wall += 46000;
          mono += 46000;
          visit.attachment.observe(room.initiativeView);
          await room.presented.future.timeout(const Duration(seconds: 5));
          // Visit deliberately records only after synchronous shown settlement.
          await Future<void>.microtask(() {});
          final shown = store.followups().singleWhere((row) => row['id'] == opportunity);
          expect(shown['state'], 'asked');
          expect(shown['presented_at_ms'], wall);
          final spends = visit.database.select('SELECT state FROM memory_initiative_spends WHERE opportunity_id=?', [
            opportunity,
          ]);
          expect(spends.map((row) => row['state']), ['shown']);
          if (round == 1) {
            expect(room.displays, hasLength(2));
            expect(int.tryParse(room.displays.first.ticket.id), isNotNull);
            expect(
              room.displays.last.ticket.id,
              room.displays.first.ticket.id,
              reason: 'both actual owner instances reused the same transient numeric UI ticket',
            );
          }
          final tickets = visit.database.select('SELECT * FROM memory_affinity_presentations WHERE opportunity_id=?', [
            opportunity,
          ]);
          expect(tickets, hasLength(1));
          final presentation = tickets.single['id']! as String;
          presentations.add(presentation);
          expect(tickets.single['character_id'], role);
          expect(requests, hasLength(round + 1));
          expect(requests.last['system'], companionMemoryFollowupPrompt);

          // Re-reporting this same actual receipt and answering source cannot
          // create a second presentation or an extra semantic interaction.
          store.recordCompanionPresentation(
            characterId: role,
            presentationId: presentation,
            kind: 'followup',
            presentedAtMs: shown['presented_at_ms']! as int,
            opportunityId: opportunity,
          );
          final answer = store.submitMessage(
            id: 'answer-$round',
            sessionId: store.lightSessionId,
            text: '刚做完了，谢谢你问起。',
            saidAtUtc: wall,
            offsetMinutes: 0,
            characterId: role,
          );
          for (final suffix in ['first', 'repeated']) {
            store.recordCompanionInteraction(
              characterId: role,
              eventId: 'answer-$round-$suffix',
              kind: 'answered_followup',
              atMs: wall,
              offsetMinutes: 0,
              sourceId: answer['id']! as String,
              presentationId: presentation,
            );
          }
          expect(
            visit.database.select("SELECT * FROM memory_affinity_events WHERE kind='answered_followup'"),
            hasLength(round + 1),
          );
        }
        expect(opportunities.toSet(), hasLength(2));
        expect(room.displays, hasLength(2));
        expect(room.lines, ['后来怎么样了？', '后来怎么样了？']);
        expect(presentations.toSet(), hasLength(2));
        expect(presentations, [for (final id in opportunities) 'followup:$id']);
        expect(visit.database.select('SELECT * FROM memory_affinity_presentations'), hasLength(2));
        expect(
          visit.database
              .select('SELECT followup_count FROM memory_affinity_days')
              .fold<int>(0, (total, row) => total + (row['followup_count']! as int)),
          2,
        );
        expect(store.requests(), hasLength(2));
        expect(
          store.requests().every(
            (row) => row['category'] == 'followup' && row['state'] == 'finished' && row['terminal'] == 'complete',
          ),
          isTrue,
        );
      } finally {
        await visit.close();
      }
    },
  );

  test('two nearby public submissions each send their actual date time offset and zone', () async {
    final visit = await _Visit.open([_message(words: '我在。'), _message(words: '明天是二十三日。')]);
    try {
      await visit.attachment.submit('今天你好。');
      visit.clockAt += const Duration(minutes: 5).inMilliseconds;
      await visit.attachment.submit('明天是哪一天？');
      expect(visit.requests, hasLength(2));
      expect(_context(visit.requests.first)['localTime'], '2026-11-22T18:00+08:00');
      expect(_context(visit.requests.last)['localTime'], '2026-11-22T18:05+08:00');
      expect(_context(visit.requests.first)['zoneId'], 'Asia/Shanghai');
      expect(_context(visit.requests.last)['zoneId'], 'Asia/Shanghai');
      expect(visit.calls('clock'), 2);
      final sources = visit.memory.store.messages().where((row) => row['role'] == 'user').toList();
      expect(sources.map((row) => row['said_at_utc']), [_now, _now + 300000]);
      expect(sources.map((row) => row['text']), ['今天你好。', '明天是哪一天？']);
    } finally {
      await visit.close();
    }
  });

  test('a resident keeps its resolved role after an unbound window leaves', () async {
    final visit = await _Visit.open([]);
    expect(visit.attachment.characterId, isNull);
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: const CompanionCharacter(name: '伙伴'),
      moves: const CompanionMoves(),
      sourceKey: companionBundledCharacterKey,
      ui: _AmbientUi(),
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    try {
      await resident.openMemory();
      visit.attachment.detach();
      expect(
        await visit.agent.presentScreenQuip(
          text: '刚才一起看到这一页。',
          emotion: 'neutral',
          observedAtMs: _now,
          source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'),
        ),
        isTrue,
      );
      final role = visit.memory.store.messages().single['character_id'] as String?;
      expect(
        role == null ? null : visit.memory.store.companionCharacter(role)?['source_key'],
        companionBundledCharacterKey,
      );
    } finally {
      resident.close();
      await visit.close();
    }
  });

  for (final keepRoom in [true, false]) {
    test('only a still-open replacement room extracts after the old stream drains ($keepRoom)', () async {
      final directory = await Directory.systemTemp.createTemp('room-handoff-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final seed = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
      seed.submitMessage(id: 'u1', sessionId: 'light', text: '昨天下午排练合唱。', saidAtUtc: _now, offsetMinutes: 0);
      seed.close();

      final listening = Completer<void>(), cancelling = Completer<void>(), release = Completer<void>();
      late final StreamController<List<int>> wire;
      wire = StreamController<List<int>>(
        onListen: () {
          wire.add(utf8.encode('data: ${jsonEncode({
            'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': 'Listening.'},
          })}\n\n'));
          listening.complete();
        },
        onCancel: () { cancelling.complete(); return release.future; },
      );
      final inputs = <Map>[];
      final route = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek(apiKey: 'test'), client: () => MockClient.streaming((_, body) async {
        inputs.add(jsonDecode(await utf8.decoder.bind(body).join()) as Map);
        if (inputs.length == 1) return http.StreamedResponse(wire.stream, 200);
        final response = _message(words: '已核过。');
        return http.StreamedResponse(Stream.value(response.bodyBytes), 200, headers: response.headers);
      }));
      final visit = await _Visit.open([], memoryPath: path, memoryTransport: () => route);
      addTearDown(() {
        if (!release.isCompleted) release.complete();
        // Without a listener this future never completes; cleanup must not wait on it.
        unawaited(wire.close());
      });
      await listening.future.timeout(const Duration(seconds: 5));
      visit.attachment.detach();
      await cancelling.future.timeout(const Duration(seconds: 5));
      const corrected = '本周五排练合唱。';
      visit.memory.store.editMessage(id: 'u1', expectedSourceRev: 1, text: corrected);
      final next = visit.agent.attach(
        root: Future.value(visit.root), character: const CompanionCharacter(name: '伙伴'),
        moves: const CompanionMoves(), ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      addTearDown(next.detach);
      await next.openMemory();
      await pumpEventQueue();
      expect(inputs, hasLength(1));
      if (!keepRoom) next.detach();
      release.complete();
      await _until(() => visit.memory.store.requests().first['state'] == 'finished');
      if (keepRoom) await _until(() => visit.memory.store.messages().single['extraction_state'] == 'done');
      await pumpEventQueue();
      expect(inputs, hasLength(keepRoom ? 2 : 1));
      if (keepRoom) expect(jsonEncode(inputs.last), contains(corrected));
      final row = visit.memory.store.messages().single;
      expect([row['text'], row['source_rev'], row['extraction_state']], [corrected, 2, keepRoom ? 'done' : 'pending']);
      expect(visit.memory.store.cards(), isEmpty);
    });
  }

  test('a resident adopts its replacement role after the old window leaves', () async {
    final visit = await _Visit.open([]);
    const nextSourceKey = 'workshop:resident-replacement';
    visit.attachment.updateCharacter(
      const CompanionCharacter(name: '旧伙伴'),
      const CompanionMoves(),
      sourceKey: companionBundledCharacterKey,
    );
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: const CompanionCharacter(name: '新伙伴'),
      moves: const CompanionMoves(),
      sourceKey: nextSourceKey,
      ui: _AmbientUi(),
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    try {
      await resident.openMemory();
      final windowRole = visit.attachment.characterId;
      expect(
        windowRole == null ? null : visit.memory.store.companionCharacter(windowRole)?['source_key'],
        companionBundledCharacterKey,
      );
      visit.attachment.detach();
      expect(
        await visit.agent.presentScreenQuip(
          text: '现在一起看到新的这一页。',
          emotion: 'neutral',
          observedAtMs: _now,
          source: const ModelSelection(provider: 'deepseek', model: 'deepseek-chat'),
        ),
        isTrue,
      );
      final role = visit.memory.store.messages().single['character_id'] as String?;
      expect(role == null ? null : visit.memory.store.companionCharacter(role)?['source_key'], nextSourceKey);
    } finally {
      resident.close();
      await visit.close();
    }
  });

  test('an affinity retry with no new day refreshes the displayed settlement after a failed seal', () async {
    final directory = Directory.systemTemp.createTempSync('room-seal-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final start = DateTime.utc(2026, 11, 20, 12).millisecondsSinceEpoch;
    var at = start;
    final visit = await _Visit.open([], memoryPath: path, clock: () =>
      CompanionInitiativeClock(wallMs: at, monoMs: 0, offsetMinutes: 0));
    visit.attachment.updateCharacter(const CompanionCharacter(name: '米粒'), const CompanionMoves(), sourceKey: 'local:seal');
    final role = visit.attachment.characterId!;
    final store = visit.memory.store;
    void record(String id, int stamp) => store.recordCompanionPresence(
      characterId: role, segmentId: id, startedAtMs: stamp, elapsedMs: 65000, offsetMinutes: 0);
    record('first', start - Duration.millisecondsPerDay);
    store.settleCompanionAffinity(nowMs: start, offsetMinutes: 0);
    record('second', start);
    visit.memory.changed();
    expect(visit.attachment.affinity?.settledDay, '2026-11-19');
    final journal = sqlite3.open('$path.presence.sqlite');
    addTearDown(journal.close);
    journal.execute('''CREATE TRIGGER fail_seal BEFORE DELETE ON settling
      BEGIN SELECT RAISE(ABORT, 'seal unavailable'); END''');
    const hidden = CompanionInitiativeView(visible: false, resumed: false, blocked: false,
      enabled: false, accessible: false, contextKey: 'seal');
    at += Duration.millisecondsPerDay;
    visit.attachment.observe(hidden);
    expect(store.companionAffinity(characterId: role)?['settled_through_day'], '2026-11-20');
    expect(visit.attachment.affinity?.settledDay, '2026-11-19');
    journal.execute('DROP TRIGGER fail_seal');
    var notified = 0;
    visit.memory.addListener(() => notified++);
    visit.attachment.observe(hidden);
    expect(visit.attachment.affinity?.settledDay, '2026-11-20');
    // The retry returns no rows, but the room is still told to read again.
    expect(notified, greaterThan(0));
  });

  for (final (reopen, anotherSegment) in [(false, false), (true, false), (true, true)]) {
    test('a final measured presence checkpoint survives a write lock at midnight (reopen: $reopen, another segment: $anotherSegment)', () async {
      final directory = Directory.systemTemp.createTempSync('companion-final-presence-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final start = DateTime.utc(2026, 11, 17, 23, 58, 10).millisecondsSinceEpoch;
      var elapsed = 0;
      Future<_Visit> open() => _Visit.open([], memoryPath: path, clock: () =>
          CompanionInitiativeClock(wallMs: start + elapsed, monoMs: elapsed, offsetMinutes: 0));
      var visit = await open();
      visit.database.execute('PRAGMA busy_timeout=0');
      visit.attachment.updateCharacter(const CompanionCharacter(name: '米粒'), const CompanionMoves(), sourceKey: 'local:presence');
      const foreground = CompanionInitiativeView(
        visible: true, resumed: true, blocked: false, enabled: false, accessible: false, contextKey: 'presence',
      );
      const background = CompanionInitiativeView(
        visible: false, resumed: false, blocked: false, enabled: false, accessible: false, contextKey: 'presence',
      );
      final character = visit.attachment.characterId!;
      Map<String, int> days() => {
        for (final row in visit.database.select(
          'SELECT local_day, companionship_ms FROM memory_affinity_days WHERE character_id=?', [character],
        )) row['local_day']! as String: row['companionship_ms']! as int,
      };
      visit.attachment.observe(foreground);
      elapsed = 65000;
      visit.attachment.observe(foreground);
      expect(days(), {'2026-11-17': 65000});

      final writer = sqlite3.open(path);
      writer.execute('BEGIN IMMEDIATE');
      try {
        elapsed = 120000;
        visit.attachment.observe(background);
        expect(days(), {'2026-11-17': 65000});
        if (anotherSegment) {
          elapsed = 130000;
          visit.attachment.observe(foreground);
          elapsed = 160000;
          visit.attachment.observe(background);
        }
        if (reopen) {
          await visit.close();
          await pumpEventQueue();
        }
      } finally {
        writer.execute('ROLLBACK');
        writer.close();
      }

      elapsed += const Duration(minutes: 5).inMilliseconds;
      if (reopen) {
        visit = await open();
        visit.attachment.updateCharacter(const CompanionCharacter(name: '米粒'), const CompanionMoves(), sourceKey: 'local:presence');
        expect(visit.attachment.characterId, character);
      }
      visit.attachment.observe(background);
      visit.attachment.observe(foreground);
      visit.attachment.observe(background);
      expect(days(), {'2026-11-17': 110000, '2026-11-18': anotherSegment ? 40000 : 10000});
      final settled = visit.memory.store.companionAffinity(characterId: character)!;
      expect(settled['settled_through_day'], '2026-11-17');

      final control = CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => start);
      addTearDown(control.close);
      final controlRole = control.ensureCompanionCharacter(sourceKey: 'local:presence')['id']! as String;
      control.recordCompanionPresence(
        characterId: controlRole, segmentId: 'uninterrupted', startedAtMs: start, elapsedMs: 120000, offsetMinutes: 0,
      );
      if (anotherSegment) {
        control.recordCompanionPresence(
          characterId: controlRole, segmentId: 'next', startedAtMs: start + 130000, elapsedMs: 30000, offsetMinutes: 0,
        );
      }
      control.settleCompanionAffinity(nowMs: start + elapsed, offsetMinutes: 0);
      final expected = control.companionAffinity(characterId: controlRole)!;
      expect([settled['score_milli'], settled['peak_milli']], [expected['score_milli'], expected['peak_milli']]);
      expect(visit.requests, isEmpty);
    });
  }

  test('resident lease preserves the original turn across window detach and reattachment', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final signals = await _TerminalSignals.open();
    var wall = _now;
    var mono = 1000000;
    var physical = 0;
    final visit = await _Visit.open(
      [_message(words: '我还在这儿。')],
      beforeReply: (_) async {
        if (++physical == 1) {
          if (!entered.isCompleted) entered.complete();
          await release.future;
        }
      },
      connection: signals.connection,
      clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono, offsetMinutes: 480),
    );
    const character = CompanionCharacter(name: '伙伴');
    const sourceKey = 'builtin:companion/whale-girl';
    visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
    final background = _NotificationUi(
      visit.agent,
      () => visit.container.read(companionInitiativeEnabledProvider) == true,
    );
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: character,
      moves: const CompanionMoves(),
      sourceKey: sourceKey,
      ui: background,
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    background.resident = resident;
    CompanionAgentAttachment? reopened;
    Future<void>? work;
    try {
      work = resident.submit('我先把页面收起来。');
      await entered.future;
      final source = visit.userSource;
      final turn = visit.turn;
      final role = resident.characterId;
      expect(role, isNotNull);
      expect(source['character_id'], role);
      expect(visit.attachment.affinity?.tier, 0);
      var affinityReads = 0;
      visit.database.trace = SqliteTraceCallback((event) {
        if (event is SqliteTraceStatement &&
            (event.sql?.startsWith('SELECT * FROM memory_affinity WHERE character_id=') ?? false)) {
          affinityReads++;
        }
        return 0;
      });
      try {
        for (var i = 0; i < 2; i++) {
          visit.agent.changed();
          expect(visit.attachment.affinity?.tier, 0);
        }
        expect(affinityReads, 0);
        expect(
          visit.memory.store.importCompanionAffinity(
            characterId: role!,
            sourceKind: 'host',
            sourceId: 'held-turn-affinity',
            closeness: 1,
            observedAtMs: _now,
            offsetMinutes: 480,
          ),
          isTrue,
        );
        affinityReads = 0; // Exclude the import's own read.
        visit.memory.changed();
        expect(visit.attachment.affinity?.tier, 5);
        expect(affinityReads, 1);
        expect(visit.agent.running, isTrue);
      } finally {
        visit.database.trace = null;
      }
      visit.attachment.detach();
      expect(visit.attachment.isAttached, isFalse);
      expect(resident.active, isTrue);
      expect(visit.agent.running, isTrue);
      release.complete();
      await work;
      expect(visit.requests, hasLength(1));
      expect(visit.calls('clock'), 1);
      expect(_context(visit.requests.single)['window'], 'notification');
      expect(visit.userSource, source);
      expect(visit.turn['id'], turn['id']);
      expect(visit.turn['closed'], 1);
      expect(visit.memory.store.requests().single['terminal'], 'complete');
      expect(resident.recentMessages.map((row) => row['text']), ['我先把页面收起来。', '我还在这儿。']);
      expect(resident.recentMessages.every((row) => row['character_id'] == role), isTrue);
      reopened = visit.agent.attach(
        root: Future.value(visit.root),
        character: character,
        moves: const CompanionMoves(),
        ui: _RoomUi(),
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      expect(await reopened.openMemory(), same(visit.memory));
      expect(reopened.characterId, role);
      expect(reopened.affinity?.tier, 5);
      expect(reopened.text, '我还在这儿。');
      await visit.attachment.submit('旧窗口迟到的提交。');
      expect(visit.requests, hasLength(1));
      expect(visit.userSource, source);
      final previousSession = visit.memory.store.lightSessionId;
      final history = visit.memory.store.messages();
      final controlsBeforeRestart = background.controlChanges.length;
      final clearing = reopened.restart();
      // A second 清空 meanwhile waits for the first instead of clearing again.
      final again = reopened.restart();
      // While it clears, nothing new is taken: the room's composer keeps its words.
      expect(reopened.preparing, isTrue);
      await resident.submit('清空时说的话。');
      await clearing;
      await again;
      expect(reopened.preparing, isFalse);
      expect(visit.memory.store.lightSessionId, isNot(previousSession));
      expect(resident.recentMessages, isEmpty);
      expect(reopened.text, isEmpty);
      expect(background.controlChanges, hasLength(controlsBeforeRestart + 1));
      expect(background.controlChanges.last, isFalse);
      expect(visit.memory.store.messages(), history);
      expect(visit.requests, hasLength(1));
      expect(visit.calls('clock'), 1);

      // The original lifecycle/source assertions above remain independent of
      // optional local event speech. Enable the real consent and ingress.
      await visit.container.read(companionInitiativeEnabledProvider.notifier).set(true);
      visit.container.read(companionSignalConsentProvider);
      await _until(() => visit.container.read(companionSignalConsentProvider) != null);
      await visit.container
          .read(companionSignalConsentProvider.notifier)
          .set(const CompanionSignalConsent(state: true, optionalSpeech: false));
      final turnsBeforeEvents = visit.database.select('SELECT * FROM memory_agent_turns');
      final callsBeforeEvents = visit.database.select('SELECT * FROM memory_agent_calls');
      final receiptsBeforeEvents = [for (final row in visit.memory.store.requests()) Map<String, Object?>.from(row)];
      reopened.observe(background.initiativeView);
      await signals.emit(visit.container);
      wall += 46000;
      mono += 46000;
      reopened.observe(background.initiativeView);
      await Future<void>.delayed(Duration.zero);
      expect(visit.requests, hasLength(1));
      expect(visit.memory.store.requests(), receiptsBeforeEvents);
      expect(background.delivered, isEmpty);
      expect(visit.database.select('SELECT * FROM memory_initiative_spends'), isEmpty);
      expect(visit.memory.store.initiativeRecord()!['signalAtMs'], isEmpty);
      expect(resident.preparingSignalId, isNull);

      await visit.container
          .read(companionSignalConsentProvider.notifier)
          .set(const CompanionSignalConsent(state: true, optionalSpeech: true));
      await signals.emit(visit.container, reason: 'error');
      wall += 46000;
      mono += 46000;
      reopened.observe(background.initiativeView);
      await background.entered.future.timeout(const Duration(seconds: 5));
      expect(background.delivered.single.text, '这一轮未能完成。');
      expect(background.delivered.single.id, 'task:${signals.deliveries.last.signal.id}');
      expect(background.delivered, hasLength(1));
      expect(visit.agent.running, isFalse);
      expect(resident.preparingSignalId, isNull);
      expect(background.initiativeView.blocked, isFalse);
      expect(visit.requests, hasLength(1));
      expect(visit.memory.store.requests(), receiptsBeforeEvents);
      expect(visit.database.select('SELECT state FROM memory_initiative_spends').single['state'], 'reserved');
      // A same-view observation during the real native ACK cannot manufacture
      // a second delivery or a model request. The reservation is still held.
      reopened.observe(background.initiativeView);
      await Future<void>.delayed(Duration.zero);
      expect(background.delivered, hasLength(1));
      expect(visit.agent.running, isFalse);
      expect(visit.database.select('SELECT state FROM memory_initiative_spends').single['state'], 'reserved');
      background.acknowledgement.complete(true);
      await _until(
        () => visit.database.select('SELECT state FROM memory_initiative_spends').single['state'] == 'shown',
      );
      expect(visit.memory.store.initiativeRecord()!['signalAtMs'], hasLength(1));
      expect(background.delivered, hasLength(1));
      expect(visit.requests, hasLength(1));
      expect(visit.memory.store.requests(), receiptsBeforeEvents);
      expect(visit.memory.store.messages(), history);
      expect(visit.database.select('SELECT * FROM memory_agent_turns'), turnsBeforeEvents);
      expect(visit.database.select('SELECT * FROM memory_agent_calls'), callsBeforeEvents);
      expect(visit.memory.store.tasks(), isEmpty);
      expect(resident.recentMessages, isEmpty);
      expect(reopened.text, isEmpty);
      expect(visit.calls('clock'), 1);
    } finally {
      if (!release.isCompleted) release.complete();
      if (!background.acknowledgement.isCompleted) background.acknowledgement.complete(false);
      await work;
      reopened?.detach();
      resident.close();
      await visit.close();
      await signals.close();
    }
  });

  test('a newer resident input cancels a held request and a late reply cannot replace the new source', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final signals = await _TerminalSignals.open();
    var wall = _now;
    var mono = 1000000;
    var physical = 0;
    final visit = await _Visit.open(
      [_message(words: '迟到的旧回答。'), _message(words: '我听见新的话了。'), _message(words: '先听你这件事。')],
      beforeReply: (_) async {
        if (++physical == 1) {
          entered.complete();
          await release.future;
        }
      },
      connection: signals.connection,
      clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: mono, offsetMinutes: 480),
    );
    const character = CompanionCharacter(name: '伙伴');
    const sourceKey = 'builtin:companion/whale-girl';
    visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
    final background = _NotificationUi(
      visit.agent,
      () => visit.container.read(companionInitiativeEnabledProvider) == true,
    );
    final resident = visit.agent.retainAlwaysOn(
      root: Future.value(visit.root),
      character: character,
      moves: const CompanionMoves(),
      sourceKey: sourceKey,
      ui: background,
      mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
    );
    background.resident = resident;
    Future<void>? old;
    try {
      old = resident.submit('第一句话。');
      await entered.future;
      final firstSource = visit.userSource;
      expect(_context(visit.requests.single)['window'], 'notification');
      await resident.submit('停一下，听这一句。', fromFloat: true);
      final newSourceId = visit.agent.sourceId;
      final newReplyId = visit.agent.replyId;
      expect(newSourceId, isNot(firstSource['id']));
      expect(visit.agent.text, '我听见新的话了。');
      expect(visit.requests, hasLength(2));
      release.complete();
      await old;
      // A later window cannot relabel the earlier request's captured origin.
      expect(visit.requests.map((request) => _context(request)['window']), ['notification', 'floating']);
      expect(visit.agent.sourceId, newSourceId);
      expect(visit.agent.replyId, newReplyId);
      expect(visit.agent.text, '我听见新的话了。');
      expect(visit.requests, hasLength(2));
      expect(visit.calls('clock'), 2);
      final history = visit.memory.store.messages();
      expect(history.where((row) => row['role'] == 'user').map((row) => row['text']), ['第一句话。', '停一下，听这一句。']);
      expect(history.where((row) => row['role'] == 'assistant').map((row) => row['text']), ['我听见新的话了。']);
      expect(visit.memory.store.requests().map((row) => row['terminal']), containsAll(['cancelled', 'complete']));
      expect(visit.memory.store.tasks(), isEmpty);
      expect(visit.database.select('SELECT * FROM memory_agent_calls'), isEmpty);

      await visit.container.read(companionInitiativeEnabledProvider.notifier).set(true);
      visit.container.read(companionSignalConsentProvider);
      await _until(() => visit.container.read(companionSignalConsentProvider) != null);
      await visit.container
          .read(companionSignalConsentProvider.notifier)
          .set(const CompanionSignalConsent(state: true, optionalSpeech: true));
      final receiptsBeforeEvent = [for (final row in visit.memory.store.requests()) Map<String, Object?>.from(row)];
      final receiptIds = receiptsBeforeEvent.map((row) => row['id']).toSet();
      final turnsBeforeEvent = visit.database.select('SELECT * FROM memory_agent_turns');
      visit.attachment.observe(background.initiativeView);
      await signals.emit(visit.container);
      // The live event is waiting for quiet, not a held model response.
      expect(resident.preparingSignalId, isNull);
      expect(visit.agent.running, isFalse);
      expect(background.delivered, isEmpty);
      expect(visit.requests, hasLength(2));
      expect(visit.memory.store.requests(), receiptsBeforeEvent);
      expect(visit.memory.store.messages(), history);
      expect(visit.database.select('SELECT * FROM memory_agent_turns'), turnsBeforeEvent);
      expect(visit.database.select('SELECT * FROM memory_initiative_spends'), isEmpty);

      // The real user submission activates the original owner and cancels its
      // pending local signal before quiet; only this chat sends a new request.
      visit.clockAt = wall;
      await resident.submit('先听我这件事。', fromFloat: true);
      final finalSourceId = visit.agent.sourceId;
      final finalReplyId = visit.agent.replyId;
      expect(finalSourceId, isNot(newSourceId));
      expect(visit.agent.text, '先听你这件事。');
      expect(resident.preparingSignalId, isNull);
      await _until(() => !visit.agent.running && visit.memory.store.requests().every((row) => row['terminal'] != null));
      wall += 46000;
      mono += 46000;
      visit.attachment.observe(background.initiativeView);
      await Future<void>.delayed(Duration.zero);
      final newReceipt = visit.memory.store.requests().singleWhere((row) => !receiptIds.contains(row['id']));
      expect(newReceipt['state'], 'finished');
      expect(newReceipt['terminal'], 'complete');
      expect(newReceipt['sent_at_ms'], isNotNull);
      expect(newReceipt['input_uncached'], 12);
      expect(newReceipt['output_tokens'], 8);
      expect(newReceipt['raw_usage'], isNotNull);
      expect(
        {
          for (final row in visit.memory.store.requests())
            if (receiptIds.contains(row['id'])) row['id']: row,
        },
        {for (final row in receiptsBeforeEvent) row['id']: row},
      );
      expect(visit.requests, hasLength(3));
      expect(visit.memory.store.requests(), hasLength(3));
      expect(_context(visit.requests[2])['window'], 'floating');
      expect(visit.agent.sourceId, finalSourceId);
      expect(visit.agent.replyId, finalReplyId);
      expect(visit.agent.text, '先听你这件事。');
      expect(background.delivered, isEmpty);
      expect(visit.database.select('SELECT * FROM memory_initiative_spends'), isEmpty);
      final after = visit.memory.store.messages();
      expect(after.where((row) => row['role'] == 'user').map((row) => row['text']), ['第一句话。', '停一下，听这一句。', '先听我这件事。']);
      expect(after.where((row) => row['role'] == 'assistant').map((row) => row['text']), ['我听见新的话了。', '先听你这件事。']);
      expect(visit.database.select('SELECT * FROM memory_agent_turns'), hasLength(turnsBeforeEvent.length + 1));
      expect(visit.database.select('SELECT * FROM memory_agent_calls'), isEmpty);
      expect(visit.memory.store.tasks(), isEmpty);
      expect(visit.calls('clock'), 3);
    } finally {
      if (!release.isCompleted) release.complete();
      if (!background.acknowledgement.isCompleted) background.acknowledgement.complete(false);
      await old;
      resident.close();
      await visit.close();
      await signals.close();
    }
  });

  test(
    'full-mode screen lines share the phone id with the host, and a late presentation never changes hosts',
    () => HttpOverrides.runWithHttpOverrides(() async {
      const source = ModelSelection(provider: 'actual-screen-provider', model: 'actual-screen-model');
      final writes = <Map<String, Object?>>[];
      var status = 200;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.method == 'POST' && request.uri.path == '$dshGoCompanionPath/screen-lines') {
          writes.add(Map<String, Object?>.from(jsonDecode(await utf8.decoder.bind(request).join()) as Map));
          request.response
            ..statusCode = status
            ..write(jsonEncode(status == 200 ? {'ok': true} : {}));
        } else {
          request.response
            ..statusCode = 404
            ..write('{}');
        }
        await request.response.close();
      });
      final client = DshClient(
        DshConnection(
          Uri.parse('http://127.0.0.1:${server.port}'),
          cookie: DshCookie(name: 'dsh-auth-screen', value: 'fixture', authority: '127.0.0.1:${server.port}'),
        ),
      );
      addTearDown(client.close);
      final visit = await _Visit.open(
        [],
        connection: HostConnection(client: client, isLocal: true),
        sessions: _ScreenSession(),
      );
      const character = CompanionCharacter(name: '伙伴');
      const sourceKey = 'builtin:companion/whale-girl';
      visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
      final ambient = _AmbientUi();
      final resident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: character,
        moves: const CompanionMoves(),
        sourceKey: sourceKey,
        ui: ambient,
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      Future<bool>? pending;
      try {
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
        expect(
          await visit.agent.presentScreenQuip(
            text: '陪你看这一页。',
            emotion: 'neutral',
            observedAtMs: _now,
            source: source,
          ),
          isTrue,
        );
        await _until(() => writes.length == 1);
        final line = visit.memory.store.messages().single;
        expect(writes.single, {
          'sessionId': 'bound-screen-session',
          'id': line['id'],
          'text': line['text'],
          'saidAtUtc': line['said_at_utc'],
          'source': {'provider': source.provider, 'model': source.model},
        });
        expect(line['id'], startsWith('screen:bound-screen-session:'));
        expect(resident.recentMessages.single['id'], line['id']);

        status = 404;
        expect(
          await visit.agent.presentScreenQuip(
            text: '这一页也有意思。',
            emotion: 'neutral',
            observedAtMs: _now + 1,
            source: source,
          ),
          isTrue,
        );
        await _until(() => writes.length == 2);
        expect(visit.ui.failures, isEmpty);
        expect(visit.memory.store.messages(), hasLength(2));

        ambient.entered = Completer<void>();
        ambient.acknowledgement = Completer<bool>();
        pending = visit.agent.presentScreenQuip(
          text: '还没说完。',
          emotion: 'neutral',
          observedAtMs: _now + 2,
          source: source,
        );
        await ambient.entered!.future;
        visit.container.read(activeHostProvider.notifier).select(const HostRef.ssh('other-host'));
        ambient.acknowledgement!.complete(true);
        expect(await pending, isTrue);
        final phoneLines = visit.memory.store.messages();
        expect(phoneLines, hasLength(3));
        expect(phoneLines.last['id'], startsWith('screen:bound-screen-session:'));
        expect(visit.database.select('SELECT host_key FROM memory_message_hosts WHERE message_id=?', [phoneLines.last['id']])
            .single['host_key'], companionHostKey(HostRef.local));
        expect(writes, hasLength(2));

        ambient.acknowledgement = null;
        await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.light);
        expect(
          await visit.agent.presentScreenQuip(
            text: '轻量模式留在手机。',
            emotion: 'neutral',
            observedAtMs: _now + 3,
            source: source,
          ),
          isTrue,
        );
        expect(visit.memory.store.messages().last['id'], startsWith('screen::'));
        expect(writes, hasLength(2));
        expect(visit.ui.failures, isEmpty);
      } finally {
        if (ambient.acknowledgement case final acknowledgement?) {
          if (!acknowledgement.isCompleted) acknowledgement.complete(false);
        }
        await pending;
        resident.close();
        await visit.close();
      }
    }, _Loopback()),
  );

  for (final releaseDuringAllocation in [true, false]) {
    test('restarting Full keeps earlier confirmed phone speech outside its new log (during allocation: $releaseDuringAllocation)', () async {
      final directory = await Directory.systemTemp.createTemp('restart-pending-phone-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/history.sqlite';
      final rpc = _RestartRpc();
      final client = DshClient.withCarrier(rpc);
      addTearDown(client.close);
      final visit = await _Visit.open([], memoryPath: path, connection: HostConnection(client: client, isLocal: true),
        extra: [
          sessionsProvider.overrideWith(_RestartLists.new),
          workspacePrefsProvider.overrideWith(_RestartSelection.new),
          localRuntimeProvider.overrideWith(_RestartRuntime.new),
        ]);
      final ambient = _AmbientUi();
      final resident = _screenStoryResident(visit, ambient);
      await resident.openMemory();
      final role = resident.characterId!;
      final store = visit.memory.store;
      final bindings = visit.container.read(companionSessionsProvider.notifier);
      await bindings.ready;
      final old = await bindings.ensureForCharacter(companionBundledCharacterKey,
        memoryArchiveId: store.archive['id']! as String, memoryControlRevision: store.archive['control_revision']! as int);
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      const earlier = '一只独木舟靠在旧码头。', later = '新的船坞开门了。', middle = '另一只船先到新岸。';
      expect(await visit.agent.presentScreenQuip(text: earlier, emotion: 'calm', observedAtMs: _now,
        source: const ModelSelection(provider: 'screen', model: 'local'),
        onShown: (_) => writer.execute('BEGIN IMMEDIATE')), isTrue);
      expect(ambient.presented.map((line) => line.text), [earlier]);
      expect(store.messages(), isEmpty);
      await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      final entered = Completer<void>(), allocated = Completer<RpcResult>();
      rpc.held['session/create'] = (_) {
        entered.complete();
        return allocated.future;
      };
      final restart = visit.attachment.restart();
      await entered.future.timeout(const Duration(seconds: 5));
      expect(store.messages(), isEmpty, reason: 'the main file stayed locked through openMemory');
      if (releaseDuringAllocation) {
        writer.execute('COMMIT');
        visit.memory.flushShownScreenLines();
      }
      allocated.complete(const RpcOk({'sessionId': 'fresh-room-with-phone-history'}));
      await restart.timeout(const Duration(seconds: 5));
      if (!releaseDuringAllocation) {
        writer.execute('COMMIT');
        // Another phone writer can finish a new line before the old owner's retry runs.
        store.submitMessage(id: 'screen::other-dock', sessionId: store.lightSessionId, characterId: role,
          role: 'assistant', text: middle, saidAtUtc: _now, offsetMinutes: 0);
        visit.memory.flushShownScreenLines();
      }
      expect(store.messages().map((row) => row['text']), [if (!releaseDuringAllocation) middle, earlier]);
      final fresh = bindings.ofCharacter(HostRef.local, companionBundledCharacterKey)!;
      expect(fresh.sessionId, isNot(old.sessionId));
      final saved = store.messages().singleWhere((row) => row['text'] == earlier);
      expect(saved['id'], startsWith('screen::'));
      store.submitMessage(id: 'screen::new-dock', sessionId: store.lightSessionId, characterId: role,
        role: 'assistant', text: later, saidAtUtc: saved['said_at_utc']! as int, offsetMinutes: 0);
      List<String> log(CompanionSessions sessions) {
        final binding = sessions.ofCharacter(HostRef.local, companionBundledCharacterKey)!;
        final rows = store.screenMessagesForLog(hostSessionId: binding.sessionId, phoneSessionId: store.lightSessionId,
            characterId: role, phoneAfterSeq: binding.phoneScreenAfterSeq);
        return sessions.screenSourcesForRoom(host: HostRef.local, sourceKey: companionBundledCharacterKey,
          store: store, role: role, session: binding.sessionId, rows: rows).map((row) => row['text']! as String).toList();
      }
      expect(log(bindings), [if (!releaseDuringAllocation) middle, later]);
      visit.container.invalidate(companionSessionsProvider);
      final cold = visit.container.read(companionSessionsProvider.notifier);
      await cold.ready;
      expect(log(cold), [if (!releaseDuringAllocation) middle, later]);
      expect(store.messages().map((row) => row['text']), [if (!releaseDuringAllocation) middle, earlier, later]);
    });
  }

  for (final timing in ['both accepted', 'second rejected', 'both rejected']) {
    test('a new room separates same-clock phone presentations with delayed acknowledgements: $timing', () async {
      const sharedWords = '岸边有一座绿色灯塔。';
      final dir = Directory.systemTemp.createTempSync('restart-phone-acks-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/record.sqlite';
      final rpc = _RestartRpc(),
          arrived = Completer<void>(),
          receipt = Completer<bool>(),
          grant = Completer<RpcResult>();
      final client = DshClient.withCarrier(rpc);
      addTearDown(client.close);
      final visit = await _Visit.open(
        [],
        memoryPath: path,
        connection: HostConnection(client: client, isLocal: true),
        extra: [
          sessionsProvider.overrideWith(_RestartLists.new),
          workspacePrefsProvider.overrideWith(_RestartSelection.new),
          localRuntimeProvider.overrideWith(_RestartRuntime.new),
        ],
      );
      final ui = _AmbientUi()
        ..entered = Completer<void>()
        ..acknowledgement = receipt;
      final resident = _screenStoryResident(visit, ui);
      await resident.openMemory();
      final role = resident.characterId!, store = visit.memory.store;
      final bindings = visit.container.read(companionSessionsProvider.notifier);
      await bindings.ready;
      await bindings.ensureForCharacter(
        companionBundledCharacterKey,
        memoryArchiveId: store.archive['id']! as String,
        memoryControlRevision: store.archive['control_revision']! as int,
      );
      final block = sqlite3.open(path);
      addTearDown(block.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      Future<bool> show(String sample) => visit.agent.presentScreenQuip(
        text: sharedWords,
        emotion: 'calm',
        observedAtMs: _now,
        sampleId: sample,
        source: const ModelSelection(provider: 'p', model: 'm'),
      );
      final first = show('first');
      await ui.entered!.future;
      final secondReceipt = Completer<bool>();
      ui.entered = Completer<void>();
      ui.acknowledgement = secondReceipt;
      final second = show('second');
      await ui.entered!.future;
      expect(ui.presented.map((line) => line.text), [sharedWords, sharedWords]);
      block.execute('BEGIN IMMEDIATE');
      await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      rpc.held['session/create'] = (_) {
        arrived.complete();
        return grant.future;
      };
      final restart = visit.attachment.restart();
      await arrived.future.timeout(const Duration(seconds: 5));
      grant.complete(const RpcOk({'sessionId': 'see-the-lamp'}));
      await restart.timeout(const Duration(seconds: 5));
      block.execute('COMMIT');
      const nextId = 'screen::fresh-light-line';
      store.submitMessage(
        id: nextId,
        sessionId: store.lightSessionId,
        characterId: role,
        role: 'assistant',
        text: sharedWords,
        saidAtUtc: _now,
        offsetMinutes: 0,
      );
      // The later screen can acknowledge first. Their shared words and clock also match the new source.
      final secondShown = timing == 'both accepted';
      secondReceipt.complete(secondShown);
      expect(await second, secondShown);
      final firstShown = timing != 'both rejected';
      receipt.complete(firstShown);
      expect(await first, firstShown);
      visit.memory.flushShownScreenLines();
      final all = store.messages();
      expect(all.length, 1 + (firstShown ? 1 : 0) + (secondShown ? 1 : 0));
      expect(all.map((row) => row['id']).toSet(), hasLength(all.length));
      for (var cold = 0; cold < 2; cold++) {
        if (cold == 1) visit.container.invalidate(companionSessionsProvider);
        final current = visit.container.read(companionSessionsProvider.notifier);
        await current.ready;
        final binding = current.ofCharacter(HostRef.local, companionBundledCharacterKey)!;
        final rows = store.screenMessagesForLog(
          hostSessionId: binding.sessionId,
          phoneSessionId: store.lightSessionId,
          characterId: role,
          phoneAfterSeq: binding.phoneScreenAfterSeq,
        );
        final projected = current.screenSourcesForRoom(
          host: HostRef.local,
          sourceKey: companionBundledCharacterKey,
          store: store,
          role: role,
          session: binding.sessionId,
          rows: rows,
        );
        expect(projected.map((x) => x['id']), [
          nextId,
        ], reason: 'old IDs stay outside even when words and clocks match');
      }
    });
  }
  test('leaving a restarting role before publication keeps its original room unarchived', () async {
    final rpc = _RestartRpc();
    final client = DshClient.withCarrier(rpc);
    addTearDown(client.close);
    final visit = await _Visit.open(
      [],
      connection: HostConnection(client: client, isLocal: true),
      extra: [
        sessionsProvider.overrideWith(_RestartLists.new),
        workspacePrefsProvider.overrideWith(_RestartSelection.new),
        localRuntimeProvider.overrideWith(_RestartRuntime.new),
      ],
    );
    final bindings = visit.container.read(companionSessionsProvider.notifier);
    await bindings.ready;
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    const roleA = 'local:restart-before-publish-A';
    const roleB = 'local:restart-before-publish-B';
    visit.attachment.updateCharacter(const CompanionCharacter(name: 'A'), const CompanionMoves(), sourceKey: roleA);
    final store = visit.memory.store;
    final phone = store.lightSessionId;
    final archive = store.archive['id']! as String;
    final revision = store.archive['control_revision']! as int;
    final oldA = await bindings.ensureForCharacter(roleA, memoryArchiveId: archive, memoryControlRevision: revision);
    final oldB = await bindings.ensureForCharacter(roleB, memoryArchiveId: archive, memoryControlRevision: revision);
    store.submitMessage(id: 'screen:${oldA.sessionId}:before-restart', sessionId: phone,
        role: 'assistant', text: 'A 仍保留的旧台词。', saidAtUtc: _now, offsetMinutes: 480,
        characterId: visit.attachment.characterId);
    final history = store.messages();
    final entered = Completer<void>();
    final created = Completer<RpcResult>();
    Future<Object?>? clearing;
    addTearDown(() async {
      if (!created.isCompleted) created.complete(const RpcOk({'sessionId': 'unused-A-room'}));
      if (clearing != null) await clearing.timeout(const Duration(seconds: 5));
    });
    rpc.held['session/create'] = (_) {
      entered.complete();
      return created.future;
    };
    final pending = visit.attachment.restart().then<Object?>((_) => null, onError: (Object error) => error);
    clearing = pending;
    await entered.future.timeout(const Duration(seconds: 5));
    expect(bindings.ofCharacter(HostRef.local, roleA), same(oldA), reason: 'the replacement has not been published');
    visit.attachment.updateCharacter(const CompanionCharacter(name: 'B'), const CompanionMoves(), sourceKey: roleB);
    expect(bindings.ofCharacter(HostRef.local, roleB), same(oldB));
    created.complete(const RpcOk({'sessionId': 'unused-A-room'}));
    expect(await pending.timeout(const Duration(seconds: 5)), isA<DshClosedException>());
    expect(bindings.ofCharacter(HostRef.local, roleA), same(oldA));
    expect(bindings.ofCharacter(HostRef.local, roleB), same(oldB));
    expect(visit.attachment.preparing, isFalse);

    visit.attachment.updateCharacter(const CompanionCharacter(name: 'A'), const CompanionMoves(), sourceKey: roleA);
    expect(await bindings.ensureForCharacter(roleA, memoryArchiveId: archive, memoryControlRevision: revision), same(oldA));
    expect(rpc.argsOf('workspace/archiveSession'), isEmpty,
        reason: 'leaving before publication must not strand A in an archived room');
    expect(rpc.argsOf('session/create'), hasLength(3), reason: 'returning to A reuses the still-live original room');
    expect(rpc.argsOf('agentPresets/select'), hasLength(2), reason: 'the retired new room is not configured or published');
    expect(store.lightSessionId, phone);
    expect(store.messages(), history);
  });

  test('a new role restart owns its clear while the retired role finishes', () async {
    final rpc = _RestartRpc();
    final client = DshClient.withCarrier(rpc);
    addTearDown(client.close);
    final visit = await _Visit.open(
      [],
      connection: HostConnection(client: client, isLocal: true),
      extra: [
        sessionsProvider.overrideWith(_RestartLists.new),
        workspacePrefsProvider.overrideWith(_RestartSelection.new),
        localRuntimeProvider.overrideWith(_RestartRuntime.new),
      ],
    );
    final bindings = visit.container.read(companionSessionsProvider.notifier);
    await bindings.ready;
    await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    const roleA = 'local:restart-A';
    const roleB = 'local:restart-B';
    visit.attachment.updateCharacter(const CompanionCharacter(name: 'A'), const CompanionMoves(), sourceKey: roleA);
    final store = visit.memory.store;
    final phone = store.lightSessionId;
    final archive = store.archive['id']! as String;
    final revision = store.archive['control_revision']! as int;
    final oldA = await bindings.ensureForCharacter(roleA, memoryArchiveId: archive, memoryControlRevision: revision);
    final oldB = await bindings.ensureForCharacter(roleB, memoryArchiveId: archive, memoryControlRevision: revision);
    final characterB = store.ensureCompanionCharacter(sourceKey: roleB)['id']! as String;
    store.submitMessage(id: 'screen:${oldA.sessionId}:00000000-0000-4000-8000-000000000001', sessionId: phone,
        role: 'assistant', text: 'A 的旧台词。', saidAtUtc: _now, offsetMinutes: 480,
        characterId: visit.attachment.characterId);
    store.submitMessage(id: 'user:${oldB.sessionId}:00000000-0000-4000-8000-000000000002', sessionId: phone,
        text: 'B 已有的聊天。', saidAtUtc: _now, offsetMinutes: 480, characterId: characterB);
    final history = store.messages();
    final enteredA = Completer<void>();
    final enteredB = Completer<void>();
    final releaseA = Completer<RpcResult>();
    final releaseB = Completer<RpcResult>();
    Future<Object?>? clearingA;
    Future<Object?>? clearingB;
    addTearDown(() async {
      if (!releaseA.isCompleted) releaseA.complete(RpcOk({'archivedSessionIds': [oldA.sessionId]}));
      if (!releaseB.isCompleted) releaseB.complete(RpcOk({'archivedSessionIds': [oldB.sessionId]}));
      for (final work in [clearingA, clearingB]) {
        if (work != null) await work.timeout(const Duration(seconds: 5));
      }
    });
    rpc.held['workspace/archiveSession'] = (args) {
      expect((args['request']! as Map)['sessionId'], oldA.sessionId);
      enteredA.complete();
      return releaseA.future;
    };
    final first = visit.attachment.restart().then<Object?>((_) => null, onError: (Object error) => error);
    clearingA = first;
    await enteredA.future.timeout(const Duration(seconds: 5));
    visit.attachment.updateCharacter(const CompanionCharacter(name: 'B'), const CompanionMoves(), sourceKey: roleB);
    expect(visit.attachment.characterId, characterB);
    expect(visit.attachment.preparing, isTrue, reason: 'the old clear remains busy until a clear actually settles');
    expect(bindings.ofCharacter(HostRef.local, roleB), same(oldB));
    rpc.held['workspace/archiveSession'] = (args) {
      expect((args['request']! as Map)['sessionId'], oldB.sessionId);
      enteredB.complete();
      return releaseB.future;
    };
    final second = visit.attachment.restart().then<Object?>((_) => null, onError: (Object error) => error);
    clearingB = second;
    // Give the new call an event turn without requiring concurrent execution.
    await Future<void>.delayed(Duration.zero);
    releaseA.complete(RpcOk({'archivedSessionIds': [oldA.sessionId]}));
    expect(await first.timeout(const Duration(seconds: 5)), isNull,
        reason: 'A already published its new room before the held archive; its retired clear finishes without affecting B');
    await Future.any<void>([enteredB.future, second.then<void>((_) {})]).timeout(const Duration(seconds: 5));
    expect(enteredB.isCompleted, isTrue, reason: 'B must reach its own clear instead of consuming A\'s cancellation');
    expect(visit.attachment.preparing, isTrue, reason: 'A finishing must not release the pending B guard');
    releaseB.complete(RpcOk({'archivedSessionIds': [oldB.sessionId]}));
    expect(await second.timeout(const Duration(seconds: 5)), isNull);

    final freshB = bindings.ofCharacter(HostRef.local, roleB)!;
    expect(freshB.sessionId, isNot(oldB.sessionId));
    expect(freshB.phoneScreenAfterSeq, history.last['first_seq']);
    expect(bindings.ofCharacter(HostRef.local, roleA)!.sessionId, isNot(oldA.sessionId),
        reason: 'retiring A after publication keeps its own saved replacement');
    expect(rpc.argsOf('workspace/archiveSession').map((args) => (args['request']! as Map)['sessionId']),
        [oldA.sessionId, oldB.sessionId]);
    expect(rpc.argsOf('session/create'), hasLength(4), reason: 'both roles published their own replacement before archiving');
    expect(visit.attachment.preparing, isFalse);
    expect(store.lightSessionId, phone);
    expect(store.messages(), history);
  });

  for (final published in [false, true]) {
    test('full restart preserves ${published ? 'an already published new' : 'the old'} binding on allocation error', () async {
      final bindings = _RestartScreenBinding(publishBeforeFailure: published);
      final visit = await _Visit.open([], sessions: bindings);
      visit.attachment.updateCharacter(const CompanionCharacter(name: '伙伴'), const CompanionMoves(),
          sourceKey: companionBundledCharacterKey);
      await visit.container.read(companionModeProvider.notifier).choose(CompanionMode.full);
      final store = visit.memory.store;
      final phone = store.lightSessionId;
      final source = store.submitMessage(id: 'screen::before-restart', sessionId: phone,
          role: 'assistant', text: '原房间说过的。', saidAtUtc: _now, offsetMinutes: 480,
          characterId: visit.attachment.characterId);
      final old = bindings.binding;
      if (published) {
        await visit.attachment.restart();
        expect(bindings.binding!.sessionId, 'new-screen-room');
        expect(bindings.binding!.phoneScreenAfterSeq, source['first_seq']);
        expect(bindings.binding!.memoryArchiveId, store.archive['id']);
      } else {
        await expectLater(visit.attachment.restart(), throwsA(isA<DshClosedException>()));
        expect(bindings.binding, same(old));
      }
      expect(bindings.forgets, 0);
      expect(store.lightSessionId, phone);
      expect(store.messages().single['id'], source['id']);
      expect(store.messages().single['text'], source['text']);
      expect(visit.attachment.preparing, isFalse);
    });
  }

  test('a delayed Host routing read does not postpone saving a light-mode input', () async {
    final bindings = _HeldScreenRoutes();
    final opening = _Visit.open([_message(words: '好。')], sessions: bindings);
    try {
      final first = await Future.any([
        opening.then((_) => 'opened'),
        bindings.screenOrigins.entered.future.then((_) => 'route'),
      ]);
      expect(first, 'opened');
      final visit = await opening;
      await visit.attachment.submit('暂停看屏');
      expect(visit.memory.store.messages().where((row) => row['role'] == 'user').single['text'], '暂停看屏');
    } finally {
      if (!bindings.screenOrigins.release.isCompleted) bindings.screenOrigins.release.complete();
      await opening;
    }
  });

  test('retiring one saved Host preserves the surviving room ambiguity on cold reopen',
      () => HttpOverrides.runWithHttpOverrides(() async {
    const room = 'first-screen-session';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('companion_sessions', jsonEncode({
      'local:local': const CompanionBinding(room).toJson(),
      'ssh:restored-fixture': const CompanionBinding(room).toJson(),
    }));
    // The original source is durable; the previous process left no per-source
    // preference. Only the two saved bindings can still witness the overlap.
    final setup = await _FirstScreenVisit.open(loadSavedBindings: true);
    final earlier = setup.screen(1, _now - 1000, host: room);
    final removing = ProviderContainer(overrides: [
      activeHostProvider.overrideWith(_RestoredTestHost.new),
      activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
    ]);
    try {
      final bindings = removing.read(companionSessionsProvider.notifier);
      await bindings.ready;
      await bindings.forgetCharacter(companionBundledCharacterKey);
    } finally {
      removing.dispose();
    }
    final saved = jsonDecode(prefs.getString('companion_sessions')!) as Map;
    expect(saved.keys, ['local:local']);
    // Reopen the persisted bindings while keeping the original phone archive,
    // role and source row. No replacement message or archive is constructed.
    setup.visit.container.invalidate(companionSessionsProvider);
    final cold = setup.visit.container.read(companionSessionsProvider.notifier);
    await cold.ready;
    expect(setup.visit.memory.store.messages().single['id'], earlier['id']);
    await setup.visit.attachment.submit('继续。');
    expect(setup.peer.prompts.single.session, room);
    expect(setup.writes, isEmpty);
  }, _Loopback()));

  for (final sharedRoom in [false, true]) {
    test('saved host bindings select legacy screen speech on a real input (shared: $sharedRoom)',
        () => HttpOverrides.runWithHttpOverrides(() async {
      const room = 'first-screen-session';
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('companion_sessions', jsonEncode({
        'local:local': const CompanionBinding(room).toJson(),
        'ssh:restored-fixture': CompanionBinding(sharedRoom ? room : 'another-room').toJson(),
      }));
      final fixture = await _FirstScreenVisit.open(loadSavedBindings: true);
      await fixture.bindings.ready;
      expect(fixture.bindings.ofCharacter(HostRef.local, companionBundledCharacterKey)?.sessionId, room);
      expect(fixture.bindings.ofCharacter(const HostRef.ssh('restored-fixture'), companionBundledCharacterKey)?.sessionId,
          sharedRoom ? room : 'another-room');
      final earlier = fixture.screen(1, _now - 1000, host: room);
      expect(fixture.writes, isEmpty);
      await fixture.visit.attachment.submit('接着聊。');
      expect(fixture.peer.prompts.single.session, room);
      expect(fixture.writes.map((row) => row['id']), sharedRoom ? isEmpty : [earlier['id']]);
      expect(fixture.visit.memory.store.messages().any((row) => row['id'] == earlier['id']), isTrue);
    }, _Loopback()));
  }

  for (final locked in [false, true]) {
    test('a committed Full session reply reaches phone history after a brief write lock (locked: $locked)',
        () => HttpOverrides.runWithHttpOverrides(() async {
      const room = 'first-screen-session', user = '刚才船边的是鲸吗？', words = '那确实是一头鲸。';
      final directory = Directory.systemTemp.createTempSync('full-reply-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final fixture = await _FirstScreenVisit.open(memoryPath: path);
      final visit = fixture.visit, peer = fixture.peer;
      fixture.bindings.binding = const CompanionBinding(room);
      fixture.screen(1, _now - 1000, host: room);
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      final commit = peer.releaseCommit = Completer<void>();
      peer.scriptedWords[user] = words;
      final pending = visit.attachment.submit(user);
      var held = false, busy = false;
      void release() {
        if (held) writer.execute('ROLLBACK');
        held = false;
      }
      try {
        await peer.firstPrompt.future.timeout(const Duration(seconds: 5));
        await _until(() => visit.attachment.text == words);
        if (locked) {
          writer.execute('BEGIN IMMEDIATE');
          held = true;
          visit.database.trace = SqliteTraceCallback((event) {
            if (held && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
              busy = true;
              scheduleMicrotask(release);
            }
            return 0;
          }, row: false, profile: false);
        }
        commit.complete();
        await pending;
        await pumpEventQueue();
        final req = peer.prompts.single.requestId;
        final source = visit.userSource;
        final expected = '$words\n里面有三行。';
        expect(busy, locked);
        expect(visit.attachment.text, expected);
        expect(visit.ui.failures, isEmpty);
        visit.database.trace = null;
        await visit.close();
        final reopened = await _Visit.open([], memoryPath: path);
        final history = reopened.memory.store.messages();
        expect(history.map((row) => row['text']), ['屏幕里的第 1 句。', user, expected]);
        expect(history.last['id'], 'reply:${source['id']}:$req');
        expect(history.last['session_id'], source['session_id']);
        expect(history.last['character_id'], source['character_id']);
        expect(peer.prompts, hasLength(1));
      } finally {
        release();
        if (!commit.isCompleted) commit.complete();
        await pending;
      }
    }, _Loopback()));
  }

  for (final change in ['keep', 'correct', 'delete']) {
    test('a cold phone recovers the confirmed host reply only for its original question ($change)',
        () => HttpOverrides.runWithHttpOverrides(() async {
      const room = 'first-screen-session', question = '刚才船边的是鲸吗？', words = '对，刚才是鲸。';
      final dir = Directory.systemTemp.createTempSync('host-reply-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cold = Directory('${dir.path}/cold')..createSync();
      final fixture = await _FirstScreenVisit.open(memoryPath: '${dir.path}/memory.sqlite');
      final visit = fixture.visit, peer = fixture.peer;
      fixture.bindings.binding = const CompanionBinding(room);
      fixture.screen(1, _now - 1000, host: room);
      final writer = sqlite3.open('${dir.path}/memory.sqlite');
      addTearDown(writer.close);
      visit.database.execute('PRAGMA busy_timeout=0');
      final commit = peer.releaseCommit = Completer<void>();
      peer.scriptedWords[question] = words;
      final sent = visit.attachment.submit(question);
      await peer.firstPrompt.future.timeout(const Duration(seconds: 5));
      await _until(() => visit.attachment.text == words);
      final source = visit.userSource, req = peer.prompts.single.requestId;
      final id = source['id']! as String, revision = source['source_rev']! as int;
      var locked = true, captured = false;
      writer.execute('BEGIN IMMEDIATE');
      visit.database.trace = SqliteTraceCallback((event) {
        if (!captured && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
          captured = true;
          scheduleMicrotask(() {
            writer.execute('ROLLBACK');
            locked = false;
            if (change == 'correct') visit.memory.store.editMessage(id: id, expectedSourceRev: revision, text: '更正，是海鸥。');
            if (change == 'delete') visit.memory.store.deleteMessage(id: id, expectedSourceRev: revision);
            // Only committed files enter the cold phone. No live callback crosses this boundary.
            for (final file in dir.listSync().whereType<File>()) {
              file.copySync('${cold.path}/${file.uri.pathSegments.last}');
            }
          });
        }
        return 0;
      }, row: false, profile: false);
      try {
        commit.complete();
        await sent;
        expect(captured, isTrue);
        expect(peer.prompts, hasLength(1));
        for (var i = 0; i < 2; i++) {
          final store = CompanionMemoryStore(sqlite3.open('${cold.path}/memory.sqlite'), nowMilliseconds: () => _now);
          try {
            final history = store.messages();
            expect(history.map((row) => row['text']), [
              '屏幕里的第 1 句。', if (change == 'correct') '更正，是海鸥。', if (change == 'keep') ...[question, '$words\n里面有三行。'],
            ]);
            if (change == 'keep') {
              expect(history.last['id'], 'reply:$id:$req');
              expect(history.last['character_id'], source['character_id']);
              expect(history.last['session_id'], source['session_id']);
            }
          } finally {
            store.close();
          }
        }
      } finally {
        if (locked) writer.execute('ROLLBACK');
        visit.database.trace = null;
      }
    }, _Loopback()));
  }

  for (final terminal in ['interrupted', 'interrupted-after-tool', 'user-abort', 'completed']) {
    for (final partial in [false, true]) {
      test('full room reconciles $terminal with prior words: $partial',
          () => HttpOverrides.runWithHttpOverrides(() async {
        const room = 'first-screen-session';
        const words = '先说完这一句。';
        final fixture = await _FirstScreenVisit.open();
        fixture.bindings.binding = const CompanionBinding(room);
        final peer = fixture.peer;
        final gate = Completer<void>();
        peer.holdBeforeResponse = gate.future;
        peer.dropNext = true; // The original response is lost. The journal survives.
        final submitted = fixture.visit.attachment.submit('接着说。');
        try {
          await peer.firstPrompt.future.timeout(const Duration(seconds: 5));
          final req = peer.prompts.single.requestId;
          peer.journal(room, 'turn/start', {'turn': 1});
          peer.journal(room, 'user/message', {
            'id': 'host-source', 'role': 'user', 'source': {'kind': 'user', 'rpcId': req},
            'content': [{'type': 'text', 'text': '接着说。'}],
          });
          final visit = fixture.visit;
          await _until(() => visit.agent.hasSessionReply);
          final log = peer.records[room]!;
          // Persist the ending while the old follow cannot see it. A replacement
          // follow snapshot contains the original request and its terminal outcome.
          void saved(String type, Map<String, Object?> data) => log.add({
            'seq': log.length, 'time': _now + log.length, 'type': type, 'data': data,
          });
          final usedTool = terminal == 'interrupted-after-tool';
          if (partial || usedTool) saved('step/start', {'turn': 1, 'step': 1});
          if (usedTool) {
            saved('tool/call', {'turn': 1, 'step': 1, 'callId': 'known-call', 'name': 'read_file', 'arguments': '{}'});
          }
          if (partial) {
            saved('assistant/message', {
              'turn': 1, 'step': 1,
              'message': {'id': 'heard-before-end', 'role': 'assistant', 'source': {'kind': 'model'},
                'content': [{'type': 'text', 'text': words}]},
            });
          }
          if (partial || usedTool) saved('step/end', {'turn': 1, 'step': 1});
          saved('turn/end', {
            'turn': 1, 'reason': terminal == 'user-abort'
                ? {'kind': 'aborted', 'reason': {'kind': 'user'}}
                : {'kind': usedTool ? 'interrupted' : terminal},
          });
          expect(await visit.container.read(chatProvider(room).notifier).resync(), isTrue);
          gate.complete();
          await submitted;
          final rows = visit.memory.store.messages();
          final source = rows.singleWhere((row) => row['role'] == 'user');
          final replies = rows.where((row) => row['role'] == 'assistant');
          expect(source['text'], '接着说。');
          expect(visit.attachment.text, partial ? words : '');
          expect(replies.map((row) => [row['id'], row['text']]),
              [if (partial) ['reply:${source['id']}:$req', words]]);
          if (terminal == 'interrupted' || usedTool) {
            final failure = visit.ui.failures.single;
            expect(failure.error, isA<CompanionHostError>()
                .having((e) => e.hostFailure.name, 'host outcome', 'interrupted'));
            expect(failure.retry, isNull);
          } else {
            expect(visit.ui.failures, isEmpty);
          }
          expect(peer.prompts.map((p) => p.requestId), [req]);
          peer.holdBeforeResponse = null;
          peer.serial = 1;
          if (usedTool) {
            await visit.attachment.submit('接着说。');
            expect(peer.prompts.map((p) => p.requestId), [req], reason: 'the original tool may already have acted');
            expect(visit.ui.failures.last.error, isA<DshRemoteException>()
                .having((e) => e.code, 'closed', 'companion/agent-retry-closed'));
          }
          await visit.attachment.submit('这是下一句话。');
          expect(peer.prompts.map((p) => p.text), ['接着说。', '这是下一句话。']);
          expect(peer.prompts.last.requestId, isNot(req));
        } finally {
          if (!gate.isCompleted) gate.complete();
          await submitted;
        }
      }, _Loopback()));
    }
  }

  test('a legacy direction alone is not a Host receipt for the corrected screen words',
      () => HttpOverrides.runWithHttpOverrides(() async {
    const room = 'first-screen-session';
    final fixture = await _FirstScreenVisit.open();
    fixture.bindings.binding = const CompanionBinding(room);
    final store = fixture.visit.memory.store;
    final stale = fixture.screen(17, _now - 3000, host: room);
    final visible = fixture.screen(18, _now - 2000, host: room);
    final id = stale['id']! as String;
    store.editMessage(id: id, expectedSourceRev: 1, text: '【动作:点头】桥灯亮着。');
    void receipt(MemoryRow source, String words) => fixture.peer.journal(room, 'assistant/message', {
      'turn': 1, 'step': 1, 'saidAtUtc': source['said_at_utc'],
      'message': {'id': source['id'], 'role': 'assistant', 'source': {'kind': 'model'},
        'content': [{'type': 'text', 'text': words}]},
    });
    receipt(stale, '【动作:点头】');
    receipt(visible, '🚏');
    await fixture.visit.attachment.submit('刚才看到了什么？');
    expect(fixture.writes.map((row) => [row['id'], row['text']]), [[id, '桥灯亮着。']]);
    expect(fixture.peer.prompts, hasLength(1));
    receipt(stale, '桥灯亮着。');
    expect(await fixture.visit.container.read(chatProvider(room).notifier).resync(), isTrue);
    await fixture.visit.attachment.submit('再接着聊。');
    expect(fixture.writes, hasLength(1));
    expect(fixture.peer.prompts, hasLength(2));
    expect(store.messages().singleWhere((row) => row['id'] == id)['text'], '【动作:点头】桥灯亮着。');
  }, _Loopback()));

  test(
    'each full send restores missing bound screen lines before prompting and skips host receipts',
    () => HttpOverrides.runWithHttpOverrides(() async {
      const session = 'first-screen-session';
      final receipt = Completer<int>();
      final fixture = await _FirstScreenVisit.open(receipt: () => receipt.future, commitScreenLines: true);
      fixture.bindings.binding = const CompanionBinding(session);
      final seen = fixture.screen(1, _now - 2000, host: session);
      fixture.peer.journal(session, 'assistant/message', {
        'turn': 0, 'step': 0, 'saidAtUtc': seen['said_at_utc'],
        'message': {'id': seen['id'], 'role': 'assistant',
          'content': [{'type': 'text', 'text': seen['text']}], 'source': {'kind': 'model'}},
      });
      final missing = fixture.screen(2, _now - 86400000, phone: 'earlier-phone-conversation', host: session);
      fixture.screen(3, _now - 1, host: 'another-host-session');
      fixture.screen(4, _now - 1, host: '$session:another-session');
      fixture.screen(5, _now - 1);
      final otherRole = fixture.visit.memory.store.ensureCompanionCharacter(sourceKey: 'workshop:other')['id']! as String;
      fixture.screen(6, _now - 1, host: session, role: otherRole);
      Future<void>? pending;
      try {
        pending = fixture.visit.attachment.submit('接着聊刚才那一句。');
        await _until(() => fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
        expect(fixture.writes.map((row) => row['id']), [missing['id']],
            reason: 'an already bound conversation must recover its missing phone copy');
        expect(fixture.peer.prompts, isEmpty, reason: 'the user turn waits for the screen receipt');
        receipt.complete(200);
        await pending;
        expect(fixture.writes.single, {
          'sessionId': session, 'id': missing['id'], 'text': missing['text'], 'saidAtUtc': missing['said_at_utc'],
          'source': {'provider': 'unknown', 'model': 'unknown'},
        });
        expect(fixture.peer.prompts.single.text, '接着聊刚才那一句。');
        await fixture.visit.attachment.submit('再继续。');
        expect(fixture.writes, hasLength(1), reason: 'the synchronized host transcript confirms both original ids');
        expect(fixture.peer.prompts, hasLength(2));
        expect(fixture.visit.ui.failures, isEmpty);
      } finally {
        if (!receipt.isCompleted) receipt.complete(503);
        await pending;
      }
    }, _Loopback()),
  );

  test(
    'screen replay reads older host receipt pages without loading them into the chat window',
    () => HttpOverrides.runWithHttpOverrides(() async {
      const session = 'first-screen-session';
      final historyReady = Completer<void>();
      final fixture = await _FirstScreenVisit.open(
        commitScreenLines: true, snapshotLimit: 2, beforeHistory: () => historyReady.future,
      );
      fixture.bindings.binding = const CompanionBinding(session);
      final seen = [fixture.screen(1, _now - 3000, host: session), fixture.screen(2, _now - 2000, host: session)];
      final missing = fixture.screen(3, _now - 1000, host: session);
      void committed(String id, String text, int at) => fixture.peer.journal(session, 'assistant/message', {
        'turn': 0, 'step': 0, 'saidAtUtc': at,
        'message': {'id': id, 'role': 'assistant', 'content': [{'type': 'text', 'text': text}], 'source': {'kind': 'model'}},
      });
      committed(seen.first['id']! as String, seen.first['text']! as String, seen.first['said_at_utc']! as int);
      const laterId = 'screen:$session:00000000-0000-4000-8000-000000000007';
      committed(laterId, '屏幕里的第 7 句。', _now - 2500);
      committed(seen.last['id']! as String, seen.last['text']! as String, seen.last['said_at_utc']! as int);
      for (var i = 0; i < 3; i++) {
        fixture.peer.journal(session, 'session/title', {'title': 'Later conversation $i'});
      }
      Future<void>? pending;
      try {
        pending = fixture.visit.attachment.submit('接着聊之前的屏幕。');
        await _until(() => fixture.historyReads.isNotEmpty || fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
        expect(fixture.historyReads, hasLength(1), reason: 'a bounded snapshot is not proof of a missing old id');
        expect(fixture.writes, isEmpty);
        expect(fixture.peer.prompts, isEmpty);
        historyReady.complete();
        await pending;
        expect(fixture.historyReads.map((query) => query['beforeSeq']), [4, 2]);
        expect(fixture.historyReads.map((query) => query['throughSeq']), everyElement(5));
        expect(fixture.writes.map((row) => row['id']), [missing['id']]);
        final chat = fixture.visit.container.read(chatProvider(session));
        expect(chat.hasMoreHistory, isTrue, reason: 'receipt lookup must not expand the UI transcript');
        fixture.screen(7, _now - 2500, host: session);
        final laterMissing = fixture.screen(8, _now, host: session);
        await fixture.visit.attachment.submit('还有后来那句。');
        expect(fixture.writes.map((row) => row['id']), [missing['id'], laterMissing['id']],
            reason: 'cache every durable id on a read page, including a later phone-copy candidate');
        expect(fixture.historyReads, hasLength(2), reason: 'already read older pages are not scanned on every send');
        expect(fixture.peer.prompts, hasLength(2));
        expect(fixture.visit.ui.failures, isEmpty);
      } finally {
        if (!historyReady.isCompleted) historyReady.complete();
        await pending;
      }
    }, _Loopback()),
  );

  for (final resumed in [false, true]) {
    test(
      'a replacement follow rechecks bound screen receipts before the next full prompt (resumed: $resumed)',
      () => HttpOverrides.runWithHttpOverrides(() async {
        const session = 'first-screen-session';
        var historyAvailable = true;
        final fixture = await _FirstScreenVisit.open(
          commitScreenLines: true, snapshotLimit: 2, historyStatus: () => historyAvailable ? 200 : 503,
        );
        fixture.bindings.binding = const CompanionBinding(session);
        final retained = fixture.screen(1, _now - 2000, host: session);
        final lost = fixture.screen(2, _now - 1000, host: session);
        for (final row in [retained, lost]) {
          fixture.peer.journal(session, 'assistant/message', {
            'turn': 0, 'step': 0, 'saidAtUtc': row['said_at_utc'],
            'message': {'id': row['id'], 'role': 'assistant',
              'content': [{'type': 'text', 'text': row['text']}], 'source': {'kind': 'model'}},
          });
        }
        await fixture.visit.attachment.submit('这两句我都听到了。');
        expect(fixture.writes, isEmpty);

        // Reopen the same session and bridge from its durable records. Keep the
        // same sequence bounds so neither a cursor nor the bridge id reveals loss.
        final chat = fixture.visit.container.read(chatProvider(session).notifier);
        fixture.peer.journal(session, 'session/title', {'title': 'Before reopening'});
        await _until(() => fixture.visit.container.read(chatProvider(session)).title == 'Before reopening');
        final log = fixture.peer.records[session]!;
        log.last = {...log.last, 'data': {'title': 'After reopening'}};
        log[1] = {...log[1], 'type': 'session/title', 'data': {'title': 'Recovered session'}};
        if (resumed) {
          fixture.peer.resumeFollow(session);
          await _until(() => fixture.visit.container.read(chatProvider(session)).title == 'After reopening');
          expect(chat.events.whereType<AssistantMessageEvent>().any((event) => event.message.id == lost['id']), isTrue,
              reason: 'the room retains loaded UI history outside an automatic follow tail');
        } else {
          expect(await chat.resync(), isTrue);
        }
        historyAvailable = false;
        final fresh = fixture.screen(3, _now, host: session);
        fixture.screen(4, _now, host: 'another-session');
        await fixture.visit.attachment.submit('旧页还在加载。');
        expect(fixture.writes.map((line) => line['id']), [fresh['id']],
            reason: 'keep the first attempt for a new local line; the old receipt is still uncertain');
        expect(fixture.peer.prompts, hasLength(2));

        historyAvailable = true;
        await fixture.visit.attachment.submit('现在说说第二句。');
        expect(fixture.writes.map((line) => line['id']), [fresh['id'], lost['id']]);
        expect(fixture.writes.last['text'], lost['text']);
        expect(fixture.writes.last['saidAtUtc'], lost['said_at_utc']);
        await fixture.visit.attachment.submit('然后呢？');
        expect(fixture.writes, hasLength(2));
        expect(fixture.peer.prompts, hasLength(4));
        expect(fixture.visit.ui.failures, isEmpty);
      }, _Loopback()),
    );
  }

  test('a correction during Host history pagination is picked up by the following send', () => HttpOverrides.runWithHttpOverrides(() async {
    const session = 'first-screen-session', corrected = '灯塔旁的鸟是白鹭。';
    final folder = await Directory.systemTemp.createTemp('screen-history-correction-');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/memory.sqlite';
    final historyReady = Completer<void>();
    final fixture = await _FirstScreenVisit.open(snapshotLimit: 2, beforeHistory: () => historyReady.future, memoryPath: path);
    fixture.bindings.binding = const CompanionBinding(session);
    final row = fixture.screen(1, _now - 1000, host: session);
    for (var i = 0; i < 4; i++) {
      fixture.peer.journal(session, 'session/title', {'title': 'Older conversation $i'});
    }
    Future<void>? pending;
    try {
      pending = fixture.visit.attachment.submit('刚才你看到什么鸟？');
      await _until(() => fixture.historyReads.isNotEmpty || fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
      expect(fixture.historyReads, hasLength(1));
      final other = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
      try {
        other.editMessage(id: row['id']! as String, expectedSourceRev: row['source_rev']! as int, text: corrected);
      } finally {
        other.close();
      }
      historyReady.complete();
      await pending;
      expect(fixture.writes, isEmpty);
      expect(fixture.peer.prompts, isEmpty);
      await fixture.visit.attachment.submit('再问一次，是什么鸟？');
      expect(fixture.writes.map((line) => [line['id'], line['text']]), [[row['id'], corrected]]);
    } finally {
      if (!historyReady.isCompleted) historyReady.complete();
      await pending;
    }
  }, _Loopback()));

  for (final held in [true, false]) {
    test('a later Full send can replay the room after a locked history lookup: $held',
        () => HttpOverrides.runWithHttpOverrides(() async {
      const session = 'first-screen-session';
      final directory = Directory.systemTemp.createTempSync('locked-screen-history-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      late final Database writer;
      var locked = false;
      var taken = false;
      var readWhileLocked = false;
      final fixture = await _FirstScreenVisit.open(
        memoryPath: path,
        snapshotLimit: 2,
        commitScreenLines: true,
        beforeHistory: () async {
          if (!held || taken) return;
          writer.execute('BEGIN EXCLUSIVE');
          locked = true;
          taken = true;
        },
      );
      final db = fixture.visit.database;
      expect(db.select('PRAGMA journal_mode=DELETE').single.values.single, 'delete');
      db.execute('PRAGMA busy_timeout=0');
      writer = sqlite3.open(path);
      addTearDown(writer.close);
      void unlock() {
        if (!locked) return;
        writer.execute('COMMIT');
        locked = false;
      }
      db.trace = SqliteTraceCallback((event) {
        if (locked && event is SqliteTraceStatement &&
            event.sql?.trim() == 'SELECT control_revision FROM memory_archive') {
          readWhileLocked = true;
          scheduleMicrotask(unlock);
        }
        return 0;
      }, row: false, profile: false);
      fixture.bindings.binding = const CompanionBinding(session);
      final original = fixture.screen(1, _now - 1000, host: session);
      for (var i = 0; i < 4; i++) {
        fixture.peer.journal(session, 'session/title', {'title': 'Earlier event $i'});
      }
      try {
        try {
          await fixture.visit.attachment.submit('看看刚才那句话。');
        } on SqliteException catch (error) {
          expect(held && error.resultCode == SqlError.SQLITE_BUSY, isTrue);
        }
        expect(fixture.historyReads, isNotEmpty);
        expect(readWhileLocked, held);
        if (held) {
          expect(fixture.writes, isEmpty);
          expect(fixture.peer.prompts, isEmpty);
        }
        expect(locked, isFalse);
        await fixture.visit.attachment.submit('接着上次继续。');
        expect(fixture.writes, [{
          'sessionId': session, 'id': original['id'], 'text': original['text'],
          'saidAtUtc': original['said_at_utc'], 'source': {'provider': 'unknown', 'model': 'unknown'},
        }]);
        expect(fixture.peer.prompts.last.text, '接着上次继续。');
        expect(fixture.peer.prompts.last.session, session);
        await fixture.visit.attachment.submit('后来呢？');
        expect(fixture.writes, hasLength(1));
        expect(fixture.peer.prompts.last.text, '后来呢？');
      } finally {
        db.trace = null;
        unlock();
      }
    }, _Loopback()));
  }

  test(
    'cancelling an older screen receipt lookup never starts the replay or waiting prompt',
    () => HttpOverrides.runWithHttpOverrides(() async {
      const session = 'first-screen-session';
      final historyReady = Completer<void>();
      final fixture = await _FirstScreenVisit.open(snapshotLimit: 2, beforeHistory: () => historyReady.future);
      fixture.bindings.binding = const CompanionBinding(session);
      fixture.screen(1, _now - 1000, host: session);
      for (var i = 0; i < 4; i++) {
        fixture.peer.journal(session, 'session/title', {'title': 'Older conversation $i'});
      }
      Future<void>? pending;
      try {
        pending = fixture.visit.attachment.submit('等我一下。');
        await _until(() => fixture.historyReads.isNotEmpty || fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
        expect(fixture.historyReads, hasLength(1));
        expect(fixture.writes, isEmpty);
        fixture.visit.attachment.stop();
        historyReady.complete();
        await pending;
        expect(fixture.writes, isEmpty);
        expect(fixture.peer.prompts, isEmpty);
      } finally {
        if (!historyReady.isCompleted) historyReady.complete();
        await pending;
      }
    }, _Loopback()),
  );

  for (final (httpStatus, result) in [(404, 'appended'), (409, 'appended'), (503, 'appended'), (200, 'dropped')]) {
    test(
      'a $httpStatus/$result screen receipt is logged and retried only before the next full send',
      () => HttpOverrides.runWithHttpOverrides(() async {
        const session = 'first-screen-session';
        final logs = <String>[];
        final previousPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) { if (message != null) logs.add(message); };
        addTearDown(() => debugPrint = previousPrint);
        var attempt = 0;
        final fixture = await _FirstScreenVisit.open(
          receipt: () async => ++attempt == 1 ? httpStatus : 200,
          screenStatus: () => attempt == 1 ? result : 'appended',
          commitScreenLines: true,
        );
        fixture.bindings.binding = const CompanionBinding(session);
        final line = fixture.screen(1, _now - 1000, host: session);
        await fixture.visit.attachment.submit('刚才那句话。');
        expect(fixture.writes.map((row) => row['id']), [line['id']]);
        expect(fixture.peer.prompts, hasLength(1), reason: 'failed history delivery does not block ordinary conversation');
        expect(logs.where((message) => message.contains('Companion screen line') && message.contains(line['id']! as String)),
            isNotEmpty, reason: 'the unavailable or dropped write must have a visible diagnostic');
        await fixture.visit.attachment.submit('再说说那句话。');
        expect(fixture.writes.map((row) => row['id']), [line['id'], line['id']],
            reason: 'the later user turn retries the same id, never a new assistant line');
        await fixture.visit.attachment.submit('继续聊。');
        expect(fixture.writes, hasLength(2), reason: 'a committed host receipt ends replay');
        expect(fixture.peer.prompts, hasLength(3));
        expect(fixture.visit.ui.failures, isEmpty);
      }, _Loopback()),
    );
  }

  test(
    'cancelling a bound screen replay drops the remaining batch and the waiting user turn',
    () => HttpOverrides.runWithHttpOverrides(() async {
      const session = 'first-screen-session';
      final receipt = Completer<int>();
      final fixture = await _FirstScreenVisit.open(receipt: () => receipt.future, commitScreenLines: true);
      fixture.bindings.binding = const CompanionBinding(session);
      fixture.screen(1, _now - 2000, host: session);
      fixture.screen(2, _now - 1000, host: session);
      Future<void>? pending;
      try {
        pending = fixture.visit.attachment.submit('稍等一下。');
        await _until(() => fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
        expect(fixture.writes, hasLength(1));
        expect(fixture.peer.prompts, isEmpty);
        fixture.visit.attachment.stop();
        receipt.complete(200);
        await pending;
        expect(fixture.writes, hasLength(1));
        expect(fixture.peer.prompts, isEmpty);
      } finally {
        if (!receipt.isCompleted) receipt.complete(503);
        await pending;
      }
    }, _Loopback()),
  );

  for (final selectedCard in [false, true]) {
    test(
      'first binding prepares phone memory before screen history, selected card: $selectedCard',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final prepared = Completer<int>();
        final fixture = await _FirstScreenVisit.open(prepareReceipt: () => prepared.future);
        const memoryText = '我喜欢先聊剧情，再聊别的。';
        if (selectedCard) {
          fixture.visit.memory.store.saveManual(
            // Ordinary lexical retrieval: the prompt names her card's keyword.
            const CompanionMemory(
              id: '11111111-1111-4111-8111-111111111111', text: memoryText, keywords: ['结尾'], pinned: true,
            ),
            expectedRowRev: null, currentValueChange: true, realityKnown: true,
          );
          fixture.visit.memory.changed();
        }
        final lines = [fixture.screen(1, _now - 2000), fixture.screen(2, _now - 1000)];
        Future<void>? pending;
        try {
          pending = fixture.visit.attachment.submit('就是刚才那个结尾。');
          await _until(() => fixture.preparations.isNotEmpty);
          final update = fixture.preparations.single;
          final phone = update['phoneMemory']! as Map;
          final block = jsonDecode(phone['block']! as String) as Map;
          expect((block['items']! as List).map((item) => (item as Map)['text']),
              selectedCard ? [memoryText] : isEmpty);
          expect(phone['archiveId'], fixture.visit.memory.store.archive['id']);
          expect(fixture.writes, isEmpty, reason: 'even an empty selection must bind while the session is clean');
          expect(fixture.peer.prompts, isEmpty);
          prepared.complete(200);
          await pending;
          expect(fixture.bindings.ensures, 1, reason: 'screen history must not force a replacement session');
          expect(fixture.preparations, hasLength(1));
          expect(fixture.writes.map((line) => line['id']), lines.map((line) => line['id']));
          expect(fixture.writes.map((line) => line['saidAtUtc']), lines.map((line) => line['said_at_utc']));
          final prompt = fixture.peer.prompts.single;
          expect(prompt.session, update['sessionId']);
          expect(prompt.requestId, update['requestId']);
          expect(fixture.writes.map((line) => line['sessionId']), everyElement(prompt.session));
          expect(fixture.order, [
            'prepare:${prompt.requestId}', 'prepared:${prompt.requestId}',
            for (final line in lines) 'screen:${line['id']}',
          ]);
          expect(fixture.visit.ui.failures, isEmpty);
        } finally {
          if (!prepared.isCompleted) prepared.complete(503);
          await pending;
        }
      }, _Loopback()),
    );
  }

  test(
    'a stale first preparation replaces the session and still brings the first-binding screen history',
    () => HttpOverrides.runWithHttpOverrides(() async {
      var preparations = 0;
      final fixture = await _FirstScreenVisit.open(prepareReceipt: () async => ++preparations == 1 ? 409 : 200);
      final lines = [fixture.screen(1, _now - 2000), fixture.screen(2, _now - 1000)];
      await fixture.visit.attachment.submit('就是刚才那个结尾。');
      expect(fixture.bindings.ensures, 2);
      expect(fixture.preparations.map((update) => update['sessionId']),
          ['first-screen-session', 'replacement-screen-session']);
      final prompt = fixture.peer.prompts.single;
      expect(prompt.session, 'replacement-screen-session');
      expect(prompt.requestId, fixture.preparations.last['requestId']);
      expect(fixture.writes.map((line) => line['id']), lines.map((line) => line['id']));
      expect(fixture.writes.map((line) => line['sessionId']), everyElement(prompt.session));
      expect(fixture.visit.ui.failures, isEmpty);
    }, _Loopback()),
  );

  test(
    'failed phone preparation leaves first-binding screen history unsent and is not replayed on retry',
    () => HttpOverrides.runWithHttpOverrides(() async {
      var preparations = 0;
      final fixture = await _FirstScreenVisit.open(prepareReceipt: () async => ++preparations == 1 ? 503 : 200);
      fixture.screen(1, _now - 1000);
      await fixture.visit.attachment.submit('刚才那个结尾。');
      final source = fixture.visit.userSource;
      expect(fixture.writes, isEmpty);
      expect(fixture.peer.prompts, isEmpty);
      expect(fixture.visit.ui.failures.single.retry, '刚才那个结尾。');
      await fixture.visit.attachment.submit('刚才那个结尾。');
      expect(fixture.visit.userSource['id'], source['id']);
      expect(fixture.writes, isEmpty, reason: 'a later retry does not replay an abandoned first-binding batch');
      final prompt = fixture.peer.prompts.single;
      expect(prompt.session, 'first-screen-session');
      expect(prompt.requestId, fixture.preparations.last['requestId']);
      expect(fixture.visit.attachment.error, isNull);
    }, _Loopback()),
  );

  test(
    'an older host without prompt-context keeps the first-binding append compatibility path',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final fixture = await _FirstScreenVisit.open(contextSupported: false);
      final line = fixture.screen(1, _now - 1000);
      await fixture.visit.attachment.submit('刚才那个结尾。');
      expect(fixture.preparations, isEmpty);
      expect(fixture.writes.single['id'], line['id']);
      expect(fixture.peer.prompts.single.session, 'first-screen-session');
      expect(fixture.bindings.ensures, 1);
      expect(fixture.visit.ui.failures, isEmpty);
    }, _Loopback()),
  );

  test(
    'the first full binding imports the latest eight saved unbound lines before its user admission',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final receipt = Completer<int>();
      final fixture = await _FirstScreenVisit.open(receipt: () => receipt.future);
      final store = fixture.visit.memory.store;
      fixture.screen(99, _now - 1); // Newer wall time, but before a real conversation boundary.
      store.submitMessage(id: 'earlier-user', sessionId: store.lightSessionId, text: '之前的一轮。',
          saidAtUtc: _now - 20000, offsetMinutes: 480, characterId: fixture.visit.attachment.characterId);
      final segment = [
        for (var i = 0; i < 10; i++) fixture.screen(i, _now - 10000 + i * 1000),
        fixture.screen(10, _now - 1800001), // Older UTC still belongs to this saved segment.
        fixture.screen(11, _now + 1), // Saved before the user even if the wall clock rolled back.
      ];
      final expected = segment.skip(4).toList();
      final otherRole = store.ensureCompanionCharacter(sourceKey: 'workshop:other')['id']! as String;
      fixture.screen(12, _now - 1, role: otherRole);
      fixture.screen(13, _now - 1, phone: 'another-phone-conversation');
      fixture.bindings.beforeEnsure = () async {
        // Even an old timestamp cannot turn a row inserted after the user source
        // into something that preceded that source while binding was pending.
        fixture.screen(14, _now - 1);
      };
      Future<void>? pending;
      try {
        pending = fixture.visit.attachment.submit('就是刚才那个结尾。');
        await _until(() => fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
        expect(fixture.writes, hasLength(1));
        expect(fixture.peer.prompts, isEmpty);
        receipt.complete(200);
        await pending;
        expect(fixture.writes.map((row) => row['id']), expected.map((row) => row['id']));
        for (var i = 0; i < expected.length; i++) {
          expect(fixture.writes[i], {
            'sessionId': 'first-screen-session',
            'id': expected[i]['id'],
            'text': expected[i]['text'],
            'saidAtUtc': expected[i]['said_at_utc'],
            'source': {'provider': 'unknown', 'model': 'unknown'},
          });
        }
        expect(fixture.peer.prompts.single.text, '就是刚才那个结尾。');
        expect(fixture.visit.ui.failures, isEmpty);
      } finally {
        if (!receipt.isCompleted) receipt.complete(404);
        await pending;
      }
    }, _Loopback()),
  );

  for (final status in [400, 503]) {
    test('a rejected earlier screen line leaves later phone history deliverable (HTTP $status)',
        () => HttpOverrides.runWithHttpOverrides(() async {
      var posts = 0;
      final fixture = await _FirstScreenVisit.open(receipt: () async => ++posts == 1 ? status : 200,
          commitScreenLines: true);
      final store = fixture.visit.memory.store;
      const earlier = 'screen::earlier-line';
      store.submitMessage(id: earlier, sessionId: store.lightSessionId, role: 'assistant',
        text: '早先的屏幕台词。', saidAtUtc: _now - 2000, offsetMinutes: 480,
        characterId: fixture.visit.attachment.characterId);
      final next = fixture.screen(2, _now - 1000);
      await fixture.visit.attachment.submit('刚才第二句说了什么？');
      expect(fixture.writes.map((row) => row['id']), [earlier, if (status == 400) next['id']]);
      expect(fixture.peer.prompts.map((p) => p.text), ['刚才第二句说了什么？']);
      expect(store.messages().map((row) => row['id']), containsAllInOrder([earlier, next['id']]));
      final records = fixture.peer.records['first-screen-session']!;
      final committed = records.where((row) => row['type'] == 'assistant/message')
          .map((row) => ((row['data']! as Map)['message']! as Map)['id']);
      expect(committed.contains(next['id']), status == 400);
    }, _Loopback()));
  }

  test(
    'a prebinding failure is silent and its previous segment is not replayed on a later binding',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final fixture = await _FirstScreenVisit.open(receipt: () async => 503);
      fixture.screen(1, _now - 2000);
      fixture.screen(2, _now - 1000);
      await fixture.visit.attachment.submit('第一次回应。');
      expect(fixture.writes, hasLength(1), reason: 'an exception ends this one best-effort batch');
      expect(fixture.peer.prompts.map((row) => row.text), ['第一次回应。']);
      fixture.bindings.binding = null;
      fixture.bindings.replacement = 'later-screen-session';
      await fixture.visit.attachment.submit('切换之后继续。');
      expect(fixture.writes, hasLength(1), reason: 'the earlier real user/reply ends the old unbound segment');
      expect(fixture.peer.prompts.map((row) => row.session), ['first-screen-session', 'later-screen-session']);
      // Deletion/restart replacement still begins with an existing binding.
      fixture.screen(3, _now - 1);
      fixture.bindings.replacement = 'replacement-session';
      await fixture.visit.attachment.submit('已经绑定过的会话。');
      expect(fixture.writes, hasLength(1));
      expect(fixture.peer.prompts.last.session, 'replacement-session');
      expect(fixture.visit.ui.failures, isEmpty);
    }, _Loopback()),
  );

  test(
    'cancelling a first-binding import retires its remaining lines and user admission',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final receipt = Completer<int>();
      final fixture = await _FirstScreenVisit.open(receipt: () => receipt.future);
      fixture.screen(1, _now - 2000);
      fixture.screen(2, _now - 1000);
      Future<void>? pending;
      try {
        pending = fixture.visit.attachment.submit('先等一下。');
        await _until(() => fixture.writes.isNotEmpty || fixture.peer.prompts.isNotEmpty);
        expect(fixture.writes, hasLength(1));
        fixture.visit.attachment.stop();
        receipt.complete(200);
        await pending;
        expect(fixture.writes, hasLength(1));
        expect(fixture.peer.prompts, isEmpty);
      } finally {
        if (!receipt.isCompleted) receipt.complete(404);
        await pending;
      }
    }, _Loopback()),
  );

  Future<void> screenVisit({_PictureUnlock? pictureUnlock, bool lockBeforeDispatch = false}) => HttpOverrides.runWithHttpOverrides(() async {
      const selection = ModelSelection(provider: 'screen-provider', model: 'screen-model');
      const catalog = ModelCatalog(
        defaultSelection: selection,
        routableProviders: ['screen-provider'],
        groups: [
          ProviderGroup('screen-provider', 'Screen', [
            ModelInfo(provider: 'screen-provider', id: 'screen-model', name: 'Screen model'),
          ]),
        ],
        failures: [],
      );
      const classification = <String, Object?>{
        'scene': 'reading',
        'mood': 'calm',
        'salience': 0.4,
        'busy': false,
        'quip': '慢慢看这一页。',
        'emotion': 'neutral',
      };
      final visionQueries = <Map<String, String>>[];
      final visionRequests = <Map<String, Object?>>[];
      var visionBehavior = 'ok';
      Future<void> Function()? beforeVisionResponse;
      final sockets = <WebSocket>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        for (final socket in sockets) {
          await socket.close();
        }
        await server.close(force: true);
      });
      server.listen((request) async {
        if (request.uri.path == '/' && request.uri.queryParameters['token'] == 'vision-test') {
          request.response
            ..statusCode = 303
            ..headers.set('location', './')
            ..headers.add('set-cookie', 'dsh-auth-vision=v1.test; Path=/; HttpOnly');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/remote.mux') {
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          socket.listen((raw) {
            final frame = jsonDecode(raw as String) as Map;
            if (frame['type'] == 'open' && frame['endpoint'] == r'$events') {
              socket.add(
                jsonEncode({
                  'type': 'item',
                  'streamId': frame['streamId'],
                  'value': {
                    'type': 'ready',
                    'clientId': 'vision-client',
                    'host': {'home': '/test'},
                  },
                }),
              );
            }
          });
          return;
        }
        if (request.method == 'GET' && request.uri.path == '/dsh-go/v1/companion/auxiliary') {
          visionQueries.add(request.uri.queryParameters);
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'v': 1,
                'kind': 'screen',
                'instanceId': 'vision-host',
                'supported': true,
                'provider': selection.provider,
                'model': selection.model,
                'capability': {
                  'noTools': true,
                  'transientImage': 'jpeg-512-inline',
                  'physicalDispatch': 'fetch-invoked',
                  'rawUsage': 'deepseek-messages-cumulative',
                  'maxPhysicalRequests': 1,
                },
              }),
            );
          await request.response.close();
          return;
        }
        if (request.method == 'POST' && request.uri.path == '/dsh-go/v1/companion/auxiliary/screen') {
          final body = Map<String, Object?>.from(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
          visionRequests.add(body);
          final behavior = visionBehavior;
          await beforeVisionResponse?.call();
          if (behavior == 'http-error') {
            request.response
              ..statusCode = 503
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': 'vision temporarily unavailable'}));
            await request.response.close();
            return;
          }
          final id = body['requestId']! as String;
          final complete = behavior != 'incomplete';
          final terminal = complete ? 'complete' : 'incomplete';
          final usage = <String, Object?>{
            'provider': selection.provider,
            'model': selection.model,
            'start_usage': {'input_tokens': 7},
            'final_usage': {'input_tokens': 7, 'output_tokens': 5},
            'start_event': 'message_start',
            'final_event': 'message_delta',
            'usage_semantics': 'cumulative',
            'input_uncached': 7,
            'input_cache_read': 0,
            'input_cache_write': null,
            'output_tokens': 5,
            'stop_reason': 'end_turn',
            'terminal': terminal,
            'complete': complete,
            'http_status': 200,
          };
          final frames = [
            {
              'type': 'accepted',
              'requestId': id,
              'instanceId': 'vision-host',
              'provider': selection.provider,
              'model': selection.model,
            },
            {'type': 'dispatch', 'requestId': id, 'atMs': _now, 'boundary': 'fetch-invoked'},
            {'type': 'text', 'requestId': id, 'text': switch (behavior) {
              'invalid-json' => '这一眼没有返回分类 JSON',
              'unrelated-json' => jsonEncode({'error': 'could not read the image'}),
              'bad-fields' => jsonEncode({'scene': 'reading'}),
              _ => jsonEncode(classification),
            }},
            {
              'type': 'finish',
              'requestId': id,
              'dispatched': true,
              'dispatchAtMs': _now,
              'terminal': terminal,
              'complete': complete,
              'stopReason': 'end_turn',
              'httpStatus': 200,
              'usage': usage,
            },
          ];
          request.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
          for (final frame in frames) {
            request.response.write('${jsonEncode(frame)}\n');
          }
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });
      final client = await DshClient.connect(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        token: 'vision-test',
        muxOptions: const MuxOptions(autoReconnect: false),
      );
      addTearDown(client.close);
      final directory = pictureUnlock == null ? null : Directory.systemTemp.createTempSync('screen-picture-lock-');
      if (directory != null) addTearDown(() => directory.deleteSync(recursive: true));
      final memoryPath = directory == null ? null : '${directory.path}/memory.sqlite';
      final elapsed = Stopwatch()..start();
      var wall = _now;
      final visit = await _Visit.open(
        [_message(words: '第一句观察。'), _message(words: '第二句观察。')],
        memoryPath: memoryPath,
        clock: () => CompanionInitiativeClock(wallMs: wall, monoMs: elapsed.elapsedMilliseconds, offsetMinutes: 480),
        screenElapsedMilliseconds: () => elapsed.elapsedMilliseconds,
        connection: HostConnection(client: client, isLocal: true),
        catalog: catalog,
      );
      visit.memory.store.setScreenMemoryEnabled(false);
      const character = CompanionCharacter(name: '伙伴');
      const sourceKey = 'builtin:companion/whale-girl';
      visit.attachment.updateCharacter(character, const CompanionMoves(), sourceKey: sourceKey);
      final ambient = _AmbientUi();
      final resident = visit.agent.retainAlwaysOn(
        root: Future.value(visit.root),
        character: character,
        moves: const CompanionMoves(),
        sourceKey: sourceKey,
        ui: ambient,
        mapHandoff: CompanionMapHandoff(visit.container.read(companionMapsProvider)),
      );
      final validationTerminals = <Object?>[];
      Future<bool>? pending;
      final validationEntered = Completer<void>();
      final validationRelease = Completer<bool>();
      final context = <String, Object?>{
        'type': 'screen_observation',
        'observed_at_ms': _now,
        'package_name': 'example.reader',
        'app_label': '纸舟阅读',
        'window_title': '阅读',
        'capture_method': 'tree',
        'text': '一段屏幕文字。',
        'emotion': 'neutral',
      };
      try {
        expect(await resident.openMemory(), same(visit.memory));
        expect(resident.characterId, isNotNull);
        if (pictureUnlock != null) {
          final store = visit.memory.store;
          final writer = sqlite3.open(memoryPath!);
          addTearDown(writer.close);
          String? earlier;
          Database? journal;
          if (pictureUnlock == _PictureUnlock.afterQueuedClose) {
            earlier = store.reserveRequest(category: 'chat', provider: selection.provider, model: selection.model,
                inputTokens: 7, outputTokens: 5)!;
            store.markRequestSent(earlier);
            journal = sqlite3.open('$memoryPath.screen-usage.sqlite')..execute('BEGIN IMMEDIATE');
            addTearDown(journal.close);
          }
          visit.database.execute('PRAGMA busy_timeout=0');
          final route = await visit.agent.prepareScreenVision({
            'vision_enabled': true,
            'vision_host': companionHostKey(visit.container.read(activeHostProvider)),
            'vision_selection': selection.toJson(),
          });
          expect(route?.available, isTrue);
          final image = CompanionScreenImage.fromNative({
            'mime_type': 'image/jpeg',
            'width': 1,
            'height': 1,
            'bytes': base64Decode('/9j/wAALCAABAAEBAREA/9k='),
          })!;
          String? pictureId;
          var locked = false, attempts = 0;
          void unlock() {
            if (locked) writer.execute('ROLLBACK');
            locked = false;
          }
          void lockReceipt(String id) {
            pictureId = id;
            writer.execute('BEGIN IMMEDIATE');
            locked = true;
            visit.database.trace = SqliteTraceCallback((event) {
              if (locked && event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
                attempts++;
                if (lockBeforeDispatch) wall = _now + Duration.millisecondsPerHour;
                if (pictureUnlock == _PictureUnlock.onRetry) scheduleMicrotask(unlock);
              }
              return 0;
            }, row: false, profile: false);
          }
          if (lockBeforeDispatch) {
            beforeVisionResponse = () async {
              final reserved = store.requests().single;
              expect(reserved['uncertain_at_ms'], isNotNull);
              expect(reserved['sent_at_ms'], isNull);
              lockReceipt(reserved['id'] as String);
            };
          } else {
            visit.agent.onScreenCost = (id, atMs, estimatedCny) {
              if (pictureId != null) return;
              if (store.localRequestCost(id)?['sent_at_ms'] == null) {
                if (pictureUnlock == _PictureUnlock.afterClose) {
                  // The phone has already observed dispatch when its write transaction starts.
                  visit.database.trace = SqliteTraceCallback((event) {
                    if (event is SqliteTraceStatement && event.sql?.trim().startsWith('BEGIN') == true) {
                      wall = _now + const Duration(hours: 1).inMilliseconds;
                    }
                    return 0;
                  }, row: false, profile: false);
                }
                return;
              }
              lockReceipt(id);
            };
          }
          Future<CompanionScreenClassification?> read(bool current) => visit.agent.classifyScreen(
            context: context, image: image, vision: route, isCurrentObservation: () async => current,
          );
          try {
            final result = await read(true);
            expect(attempts, greaterThan(0));
            expect(visionRequests, hasLength(1));
            expect(visit.requests, isEmpty, reason: 'the picture model returned a complete, usable classification');
            expect(result?.reading, classification);
            expect(pictureId, visionRequests.single['requestId']);
            if (pictureUnlock == _PictureUnlock.afterClose || pictureUnlock == _PictureUnlock.afterQueuedClose) {
              final original = store.requests().singleWhere((row) => row['id'] == pictureId);
              if (earlier case final id?) {
                visit.memory.settleScreenReceipt(id, () => store.finishRequest(id, terminal: 'complete'));
                journal!.execute('ROLLBACK');
              }
              expect(original['raw_usage'], isNull);
              if (pictureUnlock == _PictureUnlock.afterClose) {
                expect(wall, greaterThan(_now));
                expect(original['sent_at_ms'], _now, reason: 'use the time the phone received the image dispatch');
              }
              visit.database.trace = null;
              resident.close();
              await visit.close();
              unlock();
              for (var i = 0; i < 2; i++) {
                final reopened = await _Visit.open([], memoryPath: memoryPath);
                try {
                  final row = reopened.memory.store.requests().singleWhere((row) => row['id'] == pictureId);
                  expect([row['id'], row['sent_at_ms'], row['state'], row['terminal'], row['input_uncached'], row['output_tokens']],
                      [pictureId, original['sent_at_ms'], 'finished', 'complete', 7, 5]);
                  expect((row['raw_usage'] as Map)['final_usage'], {'input_tokens': 7, 'output_tokens': 5});
                  expect(reopened.requests, isEmpty);
                } finally {
                  await reopened.close();
                }
              }
              expect(visionRequests, hasLength(1));
              return;
            }
            unlock();
            // A new observation that is no longer current can settle the old
            // physical receipt without permission to send either model again.
            expect(await read(false), isNull);
            expect(visionRequests, hasLength(1));
            expect(visit.requests, isEmpty);
            final row = store.requests().single;
            expect([row['id'], row['provider'], row['state'], row['terminal'], row['input_uncached'], row['output_tokens']],
                [pictureId, selection.provider, 'finished', 'complete', 7, 5]);
            if (lockBeforeDispatch) expect(row['sent_at_ms'], _now);
            final raw = row['raw_usage']! as Map;
            expect(raw['start_usage'], {'input_tokens': 7});
            expect(raw['final_usage'], {'input_tokens': 7, 'output_tokens': 5});
            expect(store.messages(), isEmpty);
          } finally {
            unlock();
            if (!visit._closed) visit.database.trace = null;
            visit.agent.onScreenCost = null;
          }
          return;
        }
        final rejected = await visit.agent.observeScreen(
          context: context,
          isCurrentObservation: () async {
            final receipt = visit.memory.store.requests().single;
            if (receipt['state'] == 'reserved' && receipt['terminal'] == null) return true;
            if (receipt['terminal'] == 'complete') validationTerminals.add(receipt['terminal']);
            return false;
          },
        );
        expect(rejected, isFalse);
        expect(visit.requests, hasLength(1));
        expect(validationTerminals, ['complete']);
        expect(ambient.presented, isEmpty);
        expect(visit.agent.running, isFalse);
        final rejectedReceipt = visit.memory.store.requests().single;
        expect(rejectedReceipt['terminal'], 'complete');
        expect(visit.memory.store.messages(), isEmpty);
        expect(visit.memory.store.tasks(), isEmpty);

        ambient.entered = Completer<void>();
        ambient.acknowledgement = Completer<bool>();
        pending = visit.agent.observeScreen(
          context: context,
          isCurrentObservation: () async {
            final receipts = visit.memory.store.requests();
            final receipt = receipts.singleWhere((row) => row['id'] != rejectedReceipt['id']);
            if (receipt['state'] == 'reserved' && receipt['terminal'] == null) return true;
            if (receipt['terminal'] == 'complete') validationTerminals.add(receipt['terminal']);
            return true;
          },
        );
        // Also finish this wait if the actual Agent exits before presentation,
        // so a regression fails the assertions instead of stranding teardown.
        await Future.any<void>([ambient.entered!.future, pending.then((_) {})]);
        expect(visit.requests, hasLength(2));
        expect(validationTerminals, ['complete', 'complete']);
        expect(ambient.presented, hasLength(1));
        expect(ambient.presented.single.text, '第二句观察。');
        expect(ambient.presented.single.emotion, 'calm');
        expect(ambient.presented.single.speak, isTrue);
        expect(visit.agent.running, isTrue);
        final receipts = visit.memory.store.requests();
        expect(receipts, hasLength(2));
        expect(receipts.every((row) => row['terminal'] == 'complete'), isTrue);
        final shownReceipt = receipts.singleWhere((row) => row['id'] != rejectedReceipt['id']);
        expect(ambient.presented.single.id, 'screen-aside:${shownReceipt['id']}');
        ambient.acknowledgement!.complete(true);
        expect(await pending, isTrue);
        expect(visit.agent.running, isFalse);
        // Opting out keeps her speech in conversation without extracting it.
        final screenLine = visit.memory.store.messages().single;
        expect(screenLine['id'], startsWith(companionScreenLinePrefix));
        expect(
          [screenLine['session_id'], screenLine['role'], screenLine['text'], screenLine['character_id']],
          [visit.memory.store.lightSessionId, 'assistant', '第二句观察。', resident.characterId],
        );
        expect(screenLine['extraction_reason'], 'screen_memory_disabled');
        // Her first aside: nothing said yet, and still told what isn't news.
        final firstAside = jsonEncode(visit.requests.last['system']);
        expect(firstAside, contains(companionScreenStaticRule));
        expect(firstAside, isNot(contains('你最近看屏已经说过')));
        expect(visit.memory.store.tasks(), isEmpty);
        for (final body in visit.requests) {
          expect(body.containsKey('tools'), isFalse);
          expect(_context(body)['screenObservation'], context);
        }

        // Observation text can be relevant without being a user's permission
        // to reopen a never topic. Seed only after the original empty-source
        // and acknowledgement assertions, using real public Store writes.
        final store = visit.memory.store;
        final coffeeSource = store.submitMessage(
          id: 'screen-coffee-source',
          sessionId: 'light:screen-test',
          characterId: resident.characterId,
          text: '我们聊过咖啡，散步时更轻松。',
          saidAtUtc: _now,
          offsetMinutes: 480,
        );
        final coffeeTurn =
            store.beginAgentTurn(
                  messageId: coffeeSource['id']! as String,
                  expectedSourceRev: coffeeSource['source_rev']! as int,
                  shownCardRevisions: const {},
                )['id']!
                as String;
        final coffee = store.applyAgentMemoryTool(
          turnId: coffeeTurn,
          callId: 'screen-coffee',
          toolName: 'remember',
          input: {
            'collection': 'our_story',
            'text': '我们聊过咖啡。',
            'keywords': ['咖啡'],
          },
        );
        expect(coffee.applied, isTrue);
        expect(
          store
              .applyAgentMemoryTool(
                turnId: coffeeTurn,
                callId: 'screen-coffee-never',
                toolName: 'quiet',
                input: {'card': coffee.targetId, 'mode': 'never'},
              )
              .applied,
          isTrue,
        );
        final coffeeImpression = store.applyAgentMemoryTool(
          turnId: coffeeTurn,
          callId: 'screen-coffee-impression',
          toolName: 'impression',
          input: {
            'text': '聊过咖啡之后，散步时更轻松。',
            'keywords': ['散步'],
          },
        );
        expect(coffeeImpression.applied, isTrue);
        store.closeAgentTurn(coffeeTurn);
        final relevanceSource = store.submitMessage(
          id: 'screen-relevance-source',
          sessionId: 'light:screen-test',
          characterId: resident.characterId,
          text: '我们喜欢聊聊书里的想法，也喜欢聊聊路上的风景。',
          saidAtUtc: _now,
          offsetMinutes: 480,
        );
        final relevanceTurn =
            store.beginAgentTurn(
                  messageId: relevanceSource['id']! as String,
                  expectedSourceRev: relevanceSource['source_rev']! as int,
                  shownCardRevisions: const {},
                )['id']!
                as String;
        final normal = store.applyAgentMemoryTool(
          turnId: relevanceTurn,
          callId: 'screen-relevant-normal',
          toolName: 'remember',
          input: {
            'collection': 'our_story',
            'text': '我们喜欢聊聊书里的想法。',
            'keywords': ['聊聊'],
          },
        );
        final less = store.applyAgentMemoryTool(
          turnId: relevanceTurn,
          callId: 'screen-relevant-less',
          toolName: 'remember',
          input: {
            'collection': 'our_story',
            'text': '我们喜欢聊聊路上的风景。',
            'keywords': ['聊聊'],
          },
        );
        expect(normal.applied, isTrue);
        expect(less.applied, isTrue);
        expect(
          store
              .applyAgentMemoryTool(
                turnId: relevanceTurn,
                callId: 'screen-relevance-less',
                toolName: 'quiet',
                input: {'card': less.targetId, 'mode': 'less'},
              )
              .applied,
          isTrue,
        );
        store.closeAgentTurn(relevanceTurn);
        final screenCards = store.cards();
        expect(screenCards.singleWhere((row) => row['id'] == normal.targetId)['topic_mode'], 'normal');
        expect(screenCards.singleWhere((row) => row['id'] == less.targetId)['topic_mode'], 'less');
        expect(screenCards.singleWhere((row) => row['id'] == coffee.targetId)['topic_mode'], 'never');
        expect(
          screenCards.singleWhere((row) => row['id'] == coffeeImpression.targetId)['topic_id'],
          screenCards.singleWhere((row) => row['id'] == coffee.targetId)['topic_id'],
        );
        final screenMessages = store.messages();
        final screenTasks = store.tasks();
        final screenControls = store.topicControls();
        final screenRequests = {for (final row in store.requests()) row['id']! as String: row};
        visit.memory.changed();
        visit.replies.add(_message(words: '书里的想法可以慢慢看。'));
        ambient.entered = null;
        ambient.acknowledgement = null;
        final invitingObservation = {...context, 'text': '聊聊咖啡'};
        expect(
          await visit.agent.observeScreen(context: invitingObservation, isCurrentObservation: () async => true),
          isTrue,
        );
        expect(visit.requests, hasLength(3));
        final observationBody = visit.requests.last;
        expect(observationBody.containsKey('tools'), isFalse);
        expect(_context(observationBody)['screenObservation'], invitingObservation);
        final observationMemory = <Map>[
          for (final message in (observationBody['messages']! as List).cast<Map>())
            if (message['role'] == 'user' && message['content'] is List)
              for (final block in (message['content']! as List).cast<Map>())
                if (block['type'] == 'text' && (block['text']! as String).startsWith('{"type":"companion_memory"'))
                  jsonDecode(block['text']! as String) as Map,
        ].single;
        final observationIds = (observationMemory['items']! as List).cast<Map>().map((row) => row['id']);
        expect(observationIds, unorderedEquals([normal.targetId, less.targetId]));
        expect(observationIds, isNot(contains(coffee.targetId)));
        expect(observationIds, isNot(contains(coffeeImpression.targetId)));
        expect(ambient.presented, hasLength(2));
        expect(ambient.presented.last.text, '书里的想法可以慢慢看。');
        // Her earlier line is older than the history cutoff seeded above: it
        // is not hers to bring back here.
        expect(store.archive['history_after_seq'], greaterThan(screenLine['first_seq']! as int));
        expect(jsonEncode(observationBody['system']), isNot(contains('第二句观察')));
        expect(jsonEncode(observationBody['system']), contains(companionScreenStaticRule));
        expect(visit.agent.running, isFalse);
        final afterLine = store.messages();
        expect(afterLine.take(screenMessages.length), screenMessages);
        expect(afterLine.skip(screenMessages.length).map((row) => row['text']), ['书里的想法可以慢慢看。']);
        expect(store.tasks(), screenTasks);
        expect(store.cards(), screenCards);
        expect(store.topicControls(), screenControls);
        final afterObservation = {for (final row in store.requests()) row['id']! as String: row};
        expect(afterObservation, hasLength(3));
        for (final entry in screenRequests.entries) {
          expect(afterObservation[entry.key], entry.value);
        }
        final observationReceipt = afterObservation.entries
            .singleWhere((entry) => !screenRequests.containsKey(entry.key))
            .value;
        expect(observationReceipt['sent_at_ms'], isNotNull);
        expect(observationReceipt['terminal'], 'complete');
        expect(observationReceipt['input_uncached'], 12);
        expect(observationReceipt['output_tokens'], 8);

        // Populate this role's actual conversation before exercising the
        // person's selected image route and the ordinary text route.
        const privateUser = '这是只留在伙伴聊天里的私密标记松灯七。';
        const privateAssistant = '我记得这句聊天中的回声海桥九。';
        visit.replies.add(_message(words: privateAssistant));
        // Her screen lines carry the phone's wall clock, as a real turn does.
        visit.clockAt = DateTime.now().millisecondsSinceEpoch;
        await visit.attachment.submit(privateUser);
        expect(visit.attachment.error, isNull);
        expect(visit.requests, hasLength(4));
        // What she said about the screen reaches the person's next turn.
        expect(
          [
            for (final event in (_context(visit.requests.last)['events']! as List).cast<Map>())
              if (event['kind'] == 'screen') event['detail'],
          ],
          [
            '你看着对方的屏幕（纸舟阅读）主动说了：「书里的想法可以慢慢看。」',
          ],
        );
        final history = store.modelMessages(
          sessionId: store.lightSessionId,
          characterId: resident.characterId,
          limit: 8,
          screenLimit: 1,
        );
        expect(history.map((row) => row['text']), containsAll([privateUser, privateAssistant]));
        // These real phone timestamps are later than the fixture's fixed
        // classification clock: a clock skew must clamp their age to zero.
        final historyInput = [
          for (final row in history) {'role': row['role'], 'text': row['text'], 'minutes_ago': 0},
        ];
        final vision = await visit.agent.prepareScreenVision({
          'vision_enabled': true,
          'vision_host': companionHostKey(visit.container.read(activeHostProvider)),
          'vision_selection': selection.toJson(),
        });
        expect(vision?.available, isTrue);
        expect(visionQueries, [
          {'kind': 'screen', 'provider': selection.provider, 'model': selection.model},
        ]);
        const imageData = '/9j/wAALCAABAAEBAREA/9k=';
        final image = CompanionScreenImage.fromNative({
          'mime_type': 'image/jpeg',
          'width': 1,
          'height': 1,
          'bytes': base64Decode(imageData),
        })!;
        final elementContext = {...context, 'element_texts': ['一段屏幕文字。']};
        final classifiedImage = (await visit.agent.classifyScreen(
          context: elementContext,
          image: image,
          vision: vision,
          isCurrentObservation: () async => true,
        ))!;
        expect(classifiedImage.reading, classification);
        expect(
          (classifiedImage.source.provider, classifiedImage.source.model),
          (selection.provider, selection.model),
        );
        expect(visionRequests, hasLength(1));
        final imageBody = visionRequests.single;
        expect(imageBody['system'],
          contains('emotion只取happy/shy/sad/angry/surprised/confused/smug/sleepy/worried/calm'));
        // The image route receives the same bounded conversation as text.
        final screenLines = [
          for (final row in store.modelMessages(
            sessionId: store.lightSessionId,
            characterId: resident.characterId,
            limit: 40,
          ))
            if ((row['id']! as String).startsWith(companionScreenLinePrefix)) row['text'],
        ];
        expect(screenLines, ['书里的想法可以慢慢看。']);
        List<Object?> linesIn(Map input) => [
          for (final line in (input['your_recent_screen_lines']! as List).cast<Map>()) line['text'],
        ];
        final imageInput = jsonDecode(imageBody['input']! as String) as Map;
        expect(imageInput.keys, ['screen_observation', 'recent_conversation', 'your_recent_screen_lines']);
        expect(imageInput['screen_observation'], context);
        expect(imageInput['recent_conversation'], historyInput);
        expect(linesIn(imageInput), screenLines);
        expect(
          (imageInput['your_recent_screen_lines']! as List).cast<Map>().every(
            (line) => line['minutes_ago'] is int && (line['minutes_ago']! as int) >= 0,
          ),
          isTrue,
        );
        expect(jsonEncode(imageBody), contains(privateUser));
        expect(jsonEncode(imageBody), contains(privateAssistant));
        expect(imageBody['kind'], 'screen');
        expect(imageBody['provider'], selection.provider);
        expect(imageBody['model'], selection.model);
        expect(imageBody['maxTokens'], 220);
        expect(imageBody['image'], {'mediaType': 'image/jpeg', 'width': 1, 'height': 1, 'data': imageData});
        expect(imageBody.containsKey('tools'), isFalse);
        final imageReceipt = store.requests().singleWhere((row) => row['id'] == imageBody['requestId']);
        expect(imageReceipt['sent_at_ms'], isNotNull);
        expect(imageReceipt['terminal'], 'complete');
        expect(imageReceipt['provider'], selection.provider);
        expect(imageReceipt['model'], selection.model);
        expect(imageReceipt['input_uncached'], 7);
        expect(imageReceipt['output_tokens'], 5);

        // Text classification retains the same actual history and ages.
        final claimed = {...classification, 'source': {'provider': 'model-claimed', 'model': 'model-claimed'}};
        visit.replies.add(_message(words: jsonEncode(claimed)));
        final classifiedText = (await visit.agent.classifyScreen(context: elementContext))!;
        expect(classifiedText.reading, claimed);
        expect(classifiedText.source.provider, 'deepseek');
        expect(classifiedText.source.model, companionLightModels.first);
        expect(visit.requests, hasLength(5));
        final textMessage = (visit.requests.last['messages']! as List).single as Map;
        final textInput = jsonDecode(textMessage['content']! as String) as Map;
        expect(textInput.keys, ['screen_observation', 'recent_conversation', 'your_recent_screen_lines']);
        expect(textInput['screen_observation'], context);
        expect(elementContext['element_texts'], ['一段屏幕文字。']);
        expect(textInput['recent_conversation'], historyInput);
        expect(linesIn(textInput), screenLines);
        expect(visionRequests, hasLength(1));
        expect(
          store.modelMessages(sessionId: store.lightSessionId, characterId: resident.characterId, limit: 8, screenLimit: 1),
          history,
        );

        // These checks follow the original chat/image/text phases. The actual
        // observation route is Phone; the existing image request is separate.
        final beforePresend = {for (final row in store.requests()) row['id']! as String: row};
        final presendMessages = store.messages();
        final presendCards = store.cards();
        final presendTasks = store.tasks();
        final presendControls = store.topicControls();
        final presendPresentations = [...ambient.presented];
        final knownRequests = beforePresend.keys.toSet();
        final presendReceipts = <MemoryRow>[];
        expect(
          await visit.agent.observeScreen(
            context: context,
            isCurrentObservation: () async {
              final receipt = store.requests().singleWhere((row) => !knownRequests.contains(row['id']));
              presendReceipts.add(receipt);
              knownRequests.add(receipt['id']! as String);
              return false;
            },
          ),
          isFalse,
        );
        expect(presendReceipts, hasLength(1));
        expect([visit.requests.length, visionRequests.length], [5, 1]);
        expect(visit.agent.running, isFalse);

        expect(
          await visit.agent.observeScreen(
            context: context,
            isCurrentObservation: () async {
              final receipt = store.requests().singleWhere((row) => !knownRequests.contains(row['id']));
              presendReceipts.add(receipt);
              knownRequests.add(receipt['id']! as String);
              throw StateError('The current screen observation could not be validated');
            },
          ),
          isFalse,
        );
        expect(presendReceipts, hasLength(2));
        expect([visit.requests.length, visionRequests.length], [5, 1]);
        expect(visit.agent.running, isFalse);

        pending = visit.agent.observeScreen(
          context: context,
          isCurrentObservation: () async {
            final receipt = store.requests().singleWhere((row) => !knownRequests.contains(row['id']));
            presendReceipts.add(receipt);
            knownRequests.add(receipt['id']! as String);
            if (!validationEntered.isCompleted) validationEntered.complete();
            return validationRelease.future;
          },
        );
        // Missing pre-send validation may finish without entering this gate;
        // keep that regression observable without stranding test cleanup.
        await Future.any<void>([validationEntered.future, pending.then((_) {})]);
        expect(validationEntered.isCompleted, isTrue);
        expect(presendReceipts, hasLength(3));
        expect([visit.requests.length, visionRequests.length], [5, 1]);
        expect(visit.agent.running, isTrue);
        ambient.mounted = false;
        validationRelease.complete(true);
        expect(await pending, isFalse);
        expect(visit.agent.running, isFalse);
        expect([visit.requests.length, visionRequests.length], [5, 1]);
        expect(ambient.presented, presendPresentations);

        final afterPresend = {for (final row in store.requests()) row['id']! as String: row};
        expect([beforePresend.length, afterPresend.length], [6, 9]);
        expect(afterPresend.keys.toSet(), knownRequests);
        for (final entry in beforePresend.entries) {
          expect(afterPresend[entry.key], entry.value);
        }
        for (final receipt in presendReceipts) {
          expect(receipt['state'], 'reserved');
          expect(receipt['terminal'], isNull);
          final settled = afterPresend[receipt['id']]!;
          expect(settled['state'], 'released');
          expect(settled['terminal'], 'not_sent');
          expect(settled['sent_at_ms'], isNull);
          expect(settled['uncertain_at_ms'], isNull);
          expect(settled['raw_usage'], isNull);
          expect(settled['estimated_cny'], isNull);
        }
        expect(store.messages(), presendMessages);
        expect(store.cards(), presendCards);
        expect(store.tasks(), presendTasks);
        expect(store.topicControls(), presendControls);

        // Reuse this actual image HTTP route and the resident's real text model.
        // Native settings/observation validity are ports; no image or model result
        // is substituted after the production classifier has run.
        ambient.mounted = true;
        final observer = CompanionScreenObserver(agent: visit.agent);
        final nativeState = <String, Object?>{
          'enabled': true, 'resident_active': true, 'generation': 1,
          'frequency': 'live', 'vision_enabled': true, 'image_capture_supported': true,
          'vision_host': companionHostKey(visit.container.read(activeHostProvider)),
          'vision_selection': selection.toJson(),
        };
        const phone = MethodChannel('dsh/phone');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(phone, (call) async {
          if (call.method != 'companionScreenState') return null;
          if (call.arguments case {'op': 'configure', 'vision_enabled': final bool enabled}) {
            nativeState['vision_enabled'] = enabled;
            nativeState['generation'] = (nativeState['generation']! as int) + 1;
          }
          return {...nativeState};
        });
        var sampleCurrent = true;
        final fallbackReading = {...classification, 'quip': '这些文字里还有个细节。'};
        Future<CompanionScreenClassification?> readImage({Future<bool> Function()? validate}) =>
            visit.agent.classifyScreen(context: context, image: image, vision: vision,
                isCurrentObservation: validate ?? () async => sampleCurrent);
        Future<void> expectTextFallback(String behavior) async {
          visionBehavior = behavior;
          final ids = store.requests().map((row) => row['id']).toSet();
          final textCount = visit.requests.length;
          final imageCount = visionRequests.length;
          visit.replies.add(_message(words: jsonEncode(fallbackReading)));
          final result = await readImage();
          expect(result?.reading, fallbackReading, reason: 'failed image uses the same observation as text: $behavior');
          expect((result?.source.provider, result?.source.model), ('deepseek', companionLightModels.first));
          expect(visionRequests, hasLength(imageCount + 1));
          expect(visit.requests, hasLength(textCount + 1));
          final body = visit.requests.last;
          final input = jsonDecode(((body['messages']! as List).single as Map)['content']! as String) as Map;
          expect(input['screen_observation'], context);
          expect(input['image'], isNull);
          expect(jsonEncode(body), isNot(contains(imageData)));
          expect(body.containsKey('tools'), isFalse);
          final receipts = store.requests().where((row) => !ids.contains(row['id'])).toList();
          expect(receipts, hasLength(2), reason: 'two physical requests retain separate usage');
          final picture = receipts.singleWhere((row) => row['provider'] == selection.provider);
          final text = receipts.singleWhere((row) => row['provider'] == 'deepseek');
          expect(picture['id'], visionRequests.last['requestId']);
          expect(picture['terminal'], behavior == 'http-error' ? 'dispatch_unknown' : behavior == 'incomplete' ? 'incomplete' : 'complete');
          if (behavior == 'http-error') {
            expect(picture['state'], 'interrupted');
            expect(picture['sent_at_ms'], isNull);
            expect(picture['uncertain_at_ms'], isNotNull);
            final raw = picture['raw_usage']! as Map;
            expect(raw['terminal'], 'http_error');
            expect(raw['complete'], isFalse);
          }
          expect(text['terminal'], 'complete');
          expect(text['input_uncached'], 12);
          expect(text['output_tokens'], 8);
          if (behavior != 'http-error') {
            expect(picture['input_uncached'], 7);
            expect(picture['output_tokens'], 5);
          }
          expect(visit.replies, hasLength(visit.requests.length),
              reason: 'the indexed response list has exactly one reply for each text request');
          expect(store.messages(), presendMessages);
          expect(store.cards(), presendCards);
        }
        try {
          await observer.refresh();
          expect(observer.state.value['vision_status'], 'available');
          for (final behavior in ['http-error', 'incomplete', 'invalid-json', 'unrelated-json']) {
            await expectTextFallback(behavior);
            final status = behavior == 'http-error' ? 'available' : 'failed';
            expect(observer.state.value['vision_status'], status);
            await observer.refresh();
            expect(observer.state.value['vision_status'], status,
                reason: 'a successful capability GET does not erase consecutive image failures');
          }
          // A partial JSON reading can now keep its known field without a
          // second physical text request; malformed JSON above still falls back.
          visionBehavior = 'bad-fields';
          final beforePartial = store.requests().map((row) => row['id']).toSet();
          final textCountBeforePartial = visit.requests.length;
          final partialImage = await readImage();
          expect(partialImage?.reading, {'scene': 'reading'});
          expect(partialImage?.source.toJson(), selection.toJson());
          final partialReading = CompanionScreenReading.parse(partialImage?.reading);
          expect(partialReading, isNotNull);
          expect((partialReading!.scene, partialReading.salience, partialReading.quip, partialReading.emotion),
            ('reading', 0.0, '', 'calm'));
          expect(visit.requests, hasLength(textCountBeforePartial));
          final partialReceipts = store.requests().where((row) => !beforePartial.contains(row['id'])).toList();
          expect(partialReceipts, hasLength(1));
          expect(partialReceipts.single['provider'], selection.provider);
          expect(partialReceipts.single['terminal'], 'complete');
          expect(observer.state.value['vision_status'], 'available');

          // Only an actual usable image response clears the failure state.
          visionBehavior = 'ok';
          final textsBeforeRecovery = visit.requests.length;
          expect((await readImage())?.reading, classification);
          expect(visit.requests, hasLength(textsBeforeRecovery));
          expect(observer.state.value['vision_status'], 'available');
          await expectTextFallback('http-error');
          expect(observer.state.value['vision_status'], 'available', reason: 'success broke the failure sequence');
          await expectTextFallback('invalid-json');
          expect(observer.state.value['vision_status'], 'failed');
          await observer.configure(visionEnabled: false);
          expect(observer.state.value['vision_status'], 'off');
          await observer.configure(visionEnabled: true);
          expect(observer.state.value['vision_status'], 'available');
          await expectTextFallback('http-error');
          expect(observer.state.value['vision_status'], 'available', reason: 'a newly enabled route starts fresh');

          visionBehavior = 'ok';
          expect((await readImage())?.reading, classification);
          final textsBeforeStale = visit.requests.length;
          visionBehavior = 'http-error';
          beforeVisionResponse = () async { sampleCurrent = false; };
          expect(await readImage(), isNull);
          expect(visit.requests, hasLength(textsBeforeStale));
          expect(observer.state.value['vision_status'], 'available');
          sampleCurrent = true;
          beforeVisionResponse = null;

          final entered = Completer<void>();
          final release = Completer<void>();
          beforeVisionResponse = () async {
            if (!entered.isCompleted) entered.complete();
            await release.future;
          };
          final waiting = readImage();
          try {
            await Future.any<void>([entered.future, waiting.then((_) {})]);
            expect(entered.isCompleted, isTrue);
            visit.agent.cancelScreenObservation();
          } finally {
            if (!release.isCompleted) release.complete();
            await waiting;
          }
          expect(await waiting, isNull);
          expect(visit.requests, hasLength(textsBeforeStale));
          expect(observer.state.value['vision_status'], 'available', reason: 'cancellation is not a route failure');
          beforeVisionResponse = null;

          // A frame can go stale while the fallback transport is prepared.
          // Its unsent reservation must be released without sending text.
          final ids = store.requests().map((row) => row['id']).toSet();
          var sawTextReservation = false;
          expect(await readImage(validate: () async {
            sawTextReservation = store.requests().any((row) =>
                !ids.contains(row['id']) && row['provider'] == 'deepseek');
            return !sawTextReservation;
          }), isNull);
          expect(sawTextReservation, isTrue);
          expect(visit.requests, hasLength(textsBeforeStale));
          final unsent = store.requests().singleWhere((row) =>
              !ids.contains(row['id']) && row['provider'] == 'deepseek');
          expect(unsent['state'], 'released');
          expect(unsent['terminal'], 'not_sent');
          expect(unsent['sent_at_ms'], isNull);
          expect(unsent['uncertain_at_ms'], isNull);

          // A selected image model can be ready even when the native tree
          // has no picture. A new picture should still reach that model.
          elapsed.stop();
          final native = _ScreenSamplePort()..visionSettings = {...nativeState, 'frequency': 'normal'};
          native.releaseNote.complete();
          native.install();
          try {
            visionBehavior = 'ok';
            final pictures = visionRequests.length, texts = visit.requests.length;
            visit.replies.addAll([_message(words: ''), _message(words: '')]);
            observer.start();
            await _until(() => native.reportedReasons.contains('request_failed'));
            await _until(() => native.samples >= 2);
            native.image = {'mime_type': 'image/jpeg', 'width': 1, 'height': 1, 'bytes': base64Decode(imageData)};
            await _until(() => native.finishCalls > 0);
            expect(visionRequests, hasLength(pictures + 1));
            expect(visit.requests, hasLength(texts + 1),
                reason: 'identical text was already classified while waiting for a picture');
          } finally {
            observer.dispose();
            await pumpEventQueue();
            native.close();
          }
        } finally {
          beforeVisionResponse = null;
          observer.dispose();
          await pumpEventQueue();
          messenger.setMockMethodCallHandler(phone, null);
        }
      } finally {
        if (!validationRelease.isCompleted) validationRelease.complete(false);
        final acknowledgement = ambient.acknowledgement;
        if (acknowledgement != null && !acknowledgement.isCompleted) acknowledgement.complete(true);
        await pending;
        resident.close();
        await visit.close();
      }
    }, _Loopback());
  test('screen observation revalidates after the model and awaits the actual presentation acknowledgement', screenVisit);
  for (final timing in _PictureUnlock.values) {
    test('a completed image classification survives a local receipt lock (${timing.name})',
        () => screenVisit(pictureUnlock: timing));
  }
  for (final hold in [false, true]) {
    test('a locked picture dispatch keeps reading the confirmed response (through return: $hold)',
        () => screenVisit(
            pictureUnlock: hold ? _PictureUnlock.afterReturn : _PictureUnlock.onRetry, lockBeforeDispatch: true));
  }

  for (final edit in [true, false]) {
    test('a bound screen append uses the current stored words (edited: $edit)', () => HttpOverrides.runWithHttpOverrides(() async {
      const original = '灯塔顶上是一只红鲸。', corrected = '灯塔顶上是蓝色海燕。';
      final folder = await Directory.systemTemp.createTemp('queued-screen-revision-');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/memory.sqlite';
      final held = Completer<int>();
      final fixture = await _ScreenSendVisit.open((words) => words == '先听这句。' ? held.future : Future.value(200),
          memoryPath: path);
      try {
        expect(await fixture.say('先听这句。'), isTrue);
        await _until(() => fixture.writes.length == 1);
        expect(await fixture.say(original, saw: '白色灯塔'), isTrue);
        final row = fixture.visit.memory.store.messages().last;
        expect(await fixture.say('后面这句也听见了。'), isTrue);
        if (edit) {
          final other = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _now);
          try {
            other.editMessage(id: row['id']! as String, expectedSourceRev: row['source_rev']! as int, text: corrected);
          } finally {
            other.close();
          }
        }
        held.complete(200);
        await _until(() => fixture.writes.length == 3);
        expect(fixture.writes.map((line) => line['text']), ['先听这句。', edit ? corrected : original, '后面这句也听见了。']);
        final sent = fixture.writes[1];
        expect([sent['id'], sent['saidAtUtc'], sent['saw']], [row['id'], row['said_at_utc'], '白色灯塔']);
      } finally {
        if (!held.isCompleted) held.complete(200);
      }
    }, _Loopback()));
  }

  for (final forget in [true, false]) {
    test('a queued screen delivery honors the current history cutoff (forget: $forget)',
        () => HttpOverrides.runWithHttpOverrides(() async {
      const card = '65878ac3-81ce-4964-b5fe-75cf9e21e2a7';
      const saw = '企鹅的黄色雨衣';
      final firstReceipt = Completer<int>();
      final fixture = await _ScreenSendVisit.open((text) => text == '开场了。' ? firstReceipt.future : Future.value(200));
      final visit = fixture.visit;
      final store = visit.memory.store;
      try {
        store.saveManual(const CompanionMemory(id: card, text: saw, keywords: [saw]),
            expectedRowRev: null, currentValueChange: true, realityKnown: true);
        visit.memory.changed();
        expect(await fixture.say('开场了。'), isTrue);
        await _until(() => fixture.writes.length == 1);
        if (forget) {
          visit.replies.addAll([
            _message(calls: [('find-coat', 'recall', {'query': saw})]),
            _message(calls: [('forget-coat', 'forget', {'card': card})]),
            _message(words: '整理完成。'),
          ]);
          // Six pending user originals plus the two screen lines trigger the
          // ordinary eight-source extraction while the first receipt is held.
          for (var i = 0; i < 6; i++) {
            store.submitMessage(id: 'user:old-screen-session:queue-$i', sessionId: store.lightSessionId,
                text: '第 $i 次开场。', saidAtUtc: _now, offsetMinutes: 480, characterId: visit.attachment.characterId);
          }
        }
        expect(await visit.agent.presentScreenQuip(text: '它穿着雨衣。', emotion: 'neutral', observedAtMs: _now + 1,
            source: const ModelSelection(provider: 'screen-provider', model: 'screen-model'), saw: saw), isTrue);
        final second = store.messages().singleWhere((row) => row['text'] == '它穿着雨衣。');
        expect(second['screen_saw'], saw);
        if (forget) {
          await _until(() => store.cards().every((row) => row['id'] != card));
          expect(store.archive['history_after_seq'] as int, greaterThanOrEqualTo(second['first_seq'] as int));
        } else {
          store.setPinned(id: card, expectedRowRev: store.cards().single['row_rev'] as int, pinned: true);
          visit.memory.changed();
          expect(store.archive['history_after_seq'] as int, lessThan(second['first_seq'] as int));
        }
        expect(await fixture.say('下一幕换到了码头。'), isTrue);
        firstReceipt.complete(200);
        await _until(() => fixture.writes.any((row) => row['text'] == '下一幕换到了码头。'));
        expect(fixture.writes.map((row) => row['text']), ['开场了。', if (!forget) '它穿着雨衣。', '下一幕换到了码头。']);
        expect(fixture.writes.any((row) => row['saw'] == saw), !forget);
      } finally {
        if (!firstReceipt.isCompleted) firstReceipt.complete(200);
        await visit.close();
      }
    }, _Loopback()));
  }

  test(
    'a different saved host with the same session has its own screen conversation',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final fixture = await _ScreenSendVisit.open((_) async => 200, otherSession: 'old-screen-session');
      final visit = fixture.visit;
      try {
        expect(await fixture.say('屏幕上刚放完片尾。'), isTrue);
        await _until(() => fixture.writes.length == 1);
        final store = visit.memory.store;
        final screen = store.messages().single;
        visit.container.read(activeHostProvider.notifier).select(const HostRef.ssh('other-host'));
        await Future<void>.delayed(Duration.zero);
        await visit.attachment.submit('我这边的新编译跑完了。');
        final user = store.messages().singleWhere((row) => row['role'] == 'user');
        expect(user['id'], startsWith('user:old-screen-session:'));
        expect(screen['id'], startsWith('screen:old-screen-session:'));
        expect(user['session_id'], screen['session_id']);
        expect(user['character_id'], screen['character_id']);
        expect(store.screenMessageAnswered(screen['id']! as String), isFalse);
      } finally {
        await visit.close();
      }
    }, _Loopback()),
  );

  test(
    'screen host sends wait for receipts without delaying local lines, and continue after a failure',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final first = Completer<int>();
      final fixture = await _ScreenSendVisit.open((text) => text == '先说的。' ? first.future : Future.value(200));
      try {
        expect(await fixture.say('先说的。'), isTrue);
        await _until(() => fixture.writes.length == 1);
        expect(await fixture.say('接着说的。'), isTrue);
        expect(await fixture.say('后来补充的。'), isTrue);
        final local = fixture.visit.memory.store.messages();
        expect(fixture.ambient.presented.map((line) => line.text), ['先说的。', '接着说的。', '后来补充的。']);
        expect(local.map((row) => row['text']), ['先说的。', '接着说的。', '后来补充的。']);
        // Let real sockets run while the first receipt stays deliberately open.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(fixture.writes.map((body) => body['text']), ['先说的。']);
        fixture.visit.attachment.stop(); // A user stop does not erase already spoken lines.
        first.complete(503);
        await _until(() => fixture.writes.length == 3);
        expect(fixture.writes.map((body) => body['text']), ['先说的。', '接着说的。', '后来补充的。']);
        for (var i = 0; i < local.length; i++) {
          expect(fixture.writes[i], {
            'sessionId': 'old-screen-session',
            'id': local[i]['id'],
            'text': local[i]['text'],
            'saidAtUtc': local[i]['said_at_utc'],
            'source': {'provider': 'screen-provider', 'model': 'screen-model'},
          });
        }
        expect(fixture.writes.map((body) => body['id']).toSet(), hasLength(3));
        expect(fixture.visit.ui.failures, isEmpty);
      } finally {
        if (!first.isCompleted) first.complete(503);
      }
    }, _Loopback()),
  );

  for (final change in ['stay', 'stop', 'light', 'other host', 'remove binding', 'forget', 'edit']) {
    test('old screen schema rechecks the delivery after $change', () => HttpOverrides.runWithHttpOverrides(() async {
      final first = Completer<int>();
      var attempts = 0;
      // Both responses reject the fixture. Its existing completion log is a
      // barrier for the whole delivery, including a possible second request.
      final fixture = await _ScreenSendVisit.open(
        (_) => ++attempts == 1 ? first.future : Future.value(503), otherSession: 'old-screen-session',
      );
      final owner = fixture.visit.memory;
      const card = '11111111-1111-4111-8111-111111111111';
      if (change == 'forget') {
        owner.store.saveManual(const CompanionMemory(id: card, text: '蓝灯', keywords: ['灯']),
            expectedRowRev: null, currentValueChange: true, realityKnown: true);
        owner.changed();
      }
      const spoken = '灯亮了。';
      try {
        expect(await fixture.say(spoken, saw: '蓝灯'), isTrue);
        await _until(() => fixture.writes.length == 1);
        final original = fixture.writes.single;
        final saved = owner.store.messages().single;
        expect(original, containsPair('saw', '蓝灯'));
        expect(original['id'], saved['id']);
        final prior = debugPrint;
        final finished = Completer<void>();
        debugPrint = (message, {wrapWidth}) {
          if (!finished.isCompleted && (message?.contains('screen line ${saved['id']} was not delivered') ?? false)) {
            finished.complete();
          }
          prior(message, wrapWidth: wrapWidth);
        };
        addTearDown(() => debugPrint = prior);
        final room = fixture.visit.container;
        final sessions = room.read(companionSessionsProvider.notifier);
        switch (change) {
          case 'stop':
            fixture.visit.attachment.stop();
          case 'light':
            await room.read(companionModeProvider.notifier).choose(CompanionMode.light);
          case 'other host':
            const other = HostRef.ssh('other-host');
            room.read(activeHostProvider.notifier).select(other);
            await pumpEventQueue();
            expect(sessions.ofCharacter(other, companionBundledCharacterKey)?.sessionId, original['sessionId']);
          case 'edit':
            owner.store.editMessage(id: saved['id']! as String, expectedSourceRev: saved['source_rev']! as int,
                text: '其实是海面上的白灯。');
          case 'remove binding':
            await sessions.forgetCharacter(companionBundledCharacterKey);
          case 'forget':
            owner.store.deleteCard(id: card, expectedRowRev: 1);
            // The durable cutoff is already authoritative before observers run.
            expect(owner.store.archive['history_after_seq'] as int, greaterThanOrEqualTo(saved['first_seq'] as int));
        }
        first.complete(400);
        await finished.future.timeout(const Duration(seconds: 5));
        final repeats = change == 'stay' || change == 'stop' || change == 'edit';
        expect(fixture.writes, [
          original,
          if (repeats) {for (final entry in original.entries) if (entry.key != 'saw') entry.key: entry.value,
            if (change == 'edit') 'text': '其实是海面上的白灯。'},
        ]);
        expect(fixture.cookies, everyElement('dsh-auth-screen=old-client'));
        expect(fixture.ambient.presented.map((entry) => entry.text), [spoken]);
      } finally {
        if (!first.isCompleted) first.complete(503);
      }
    }, _Loopback()));
  }

  test(
    'a new screen binding sends before an old receipt and old completion cannot release its tail',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final oldReceipt = Completer<int>();
      final newReceipt = Completer<int>();
      final fixture = await _ScreenSendVisit.open(
        (text) => switch (text) {
          '旧主机已发出。' => oldReceipt.future,
          '新主机第一句。' => newReceipt.future,
          _ => Future.value(200),
        },
      );
      try {
        expect(await fixture.say('旧主机已发出。'), isTrue);
        await _until(() => fixture.writes.length == 1);
        expect(await fixture.say('旧绑定还在等。'), isTrue);
        final sessions = fixture.visit.container.read(companionSessionsProvider.notifier);
        fixture.visit.container.read(activeHostProvider.notifier).select(const HostRef.ssh('other-host'));
        await Future<void>.delayed(Duration.zero);
        expect(
          sessions.ofCharacter(const HostRef.ssh('other-host'), companionBundledCharacterKey)?.sessionId,
          'new-screen-session',
        );
        expect(await fixture.say('新主机第一句。'), isTrue);
        await _until(() => fixture.writes.length == 2);
        expect(oldReceipt.isCompleted, isFalse);
        expect(fixture.writes.map((body) => body['sessionId']), ['old-screen-session', 'new-screen-session']);
        expect(fixture.cookies, ['dsh-auth-screen=old-client', 'dsh-auth-screen=new-client']);
        oldReceipt.complete(503);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await fixture.say('新主机接下来。'), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(fixture.writes.map((body) => body['text']), ['旧主机已发出。', '新主机第一句。']);
        newReceipt.complete(200);
        await _until(() => fixture.writes.length == 3);
        expect(fixture.writes.map((body) => body['text']), ['旧主机已发出。', '新主机第一句。', '新主机接下来。']);
        expect(fixture.writes.last['sessionId'], 'new-screen-session');
        expect(fixture.cookies.last, 'dsh-auth-screen=new-client');
        expect(fixture.visit.memory.store.messages().map((row) => row['text']), [
          '旧主机已发出。',
          '旧绑定还在等。',
          '新主机第一句。',
          '新主机接下来。',
        ]);
        expect(fixture.visit.ui.failures, isEmpty);
      } finally {
        if (!oldReceipt.isCompleted) oldReceipt.complete(503);
        if (!newReceipt.isCompleted) newReceipt.complete(503);
      }
    }, _Loopback()),
  );

  test(
    'forgetting a screen binding drops its unsent line and a later binding can still deliver',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final first = Completer<int>();
      final fixture = await _ScreenSendVisit.open((text) => text == '已经发出的。' ? first.future : Future.value(200));
      try {
        expect(await fixture.say('已经发出的。'), isTrue);
        await _until(() => fixture.writes.length == 1);
        expect(await fixture.say('旧会话未发出的。'), isTrue);
        final sessions = fixture.visit.container.read(companionSessionsProvider.notifier);
        await sessions.forgetCharacter(companionBundledCharacterKey);
        expect(sessions.ofCharacter(HostRef.local, companionBundledCharacterKey), isNull);
        first.complete(503);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(fixture.writes.map((body) => body['text']), ['已经发出的。']);
        fixture.visit.container.read(activeHostProvider.notifier).select(const HostRef.ssh('other-host'));
        await Future<void>.delayed(Duration.zero);
        expect(await fixture.say('新会话里说的。'), isTrue);
        await _until(() => fixture.writes.length == 2);
        expect(fixture.writes.last['sessionId'], 'new-screen-session');
        expect(fixture.writes.last['text'], '新会话里说的。');
        expect(fixture.visit.memory.store.messages().map((row) => row['text']), ['已经发出的。', '旧会话未发出的。', '新会话里说的。']);
        expect(fixture.visit.ui.failures, isEmpty);
      } finally {
        if (!first.isCompleted) first.complete(503);
      }
    }, _Loopback()),
  );

  for (final hive in [true, false]) {
    test(
      'a full turn takes her rooms in the hive to a Host that knows them (hive: $hive)',
      () => HttpOverrides.runWithHttpOverrides(() async {
        Set<String>? offered;
        final fixture = await _FirstScreenVisit.open(hive: hive, offered: (names) => offered = names);
        fixture.visit.attachment
          ..remember('pet', '摸了摸头')
          ..remember('hive', '群里有消息');
        // What happened is before what the person says, on the same clock.
        fixture.visit.clockAt = DateTime.now().millisecondsSinceEpoch + 1000;
        await fixture.visit.attachment.submit('他们做到哪了');
        expect(offered!.intersection(companionHiveTools), hive ? companionHiveTools : isEmpty);
        expect(offered, contains('reminder'));
        final events = fixture.preparations.single['events']! as List;
        expect(events.map((event) => (event as Map)['kind']), ['pet', if (hive) 'hive']);
        expect(fixture.visit.ui.failures, isEmpty);
      }, _Loopback()),
    );
  }

  test(
    'a pre-1.7.0 saved companion session with unchanged archive and control revision adopts in place instead of replacing',
    () => HttpOverrides.runWithHttpOverrides(() async {
      var preparations = 0;
      final fixture = await _FirstScreenVisit.open(
        prepareReceipt: () async => ++preparations == 1 ? 409 : 200,
        rebindReceipt: () async => 200,
      );
      final archive = fixture.visit.memory.store.archive;
      fixture.bindings.binding = CompanionBinding(
        'first-screen-session',
        memoryArchiveId: archive['id']! as String,
        memoryControlRevision: archive['control_revision']! as int,
      );
      await fixture.visit.attachment.submit('升级之后我们接着聊。');
      expect(fixture.rebinds, [
        {
          'sessionId': 'first-screen-session',
          'archiveId': archive['id'],
          'controlRevision': archive['control_revision'],
          'historyAfterSeq': archive['history_after_seq'],
          'ifUnowned': true,
        },
      ]);
      expect(fixture.preparations.map((update) => update['sessionId']), [
        'first-screen-session',
        'first-screen-session',
      ]);
      expect(fixture.peer.prompts.map((p) => p.session), ['first-screen-session']);
      expect(fixture.bindings.binding?.sessionId, 'first-screen-session');
      expect(fixture.visit.ui.failures, isEmpty);
    }, _Loopback()),
  );

  test(
    'a saved companion session does not reverse another phone transfer when ifUnowned adoption returns 409',
    () => HttpOverrides.runWithHttpOverrides(() async {
      var preparations = 0;
      final fixture = await _FirstScreenVisit.open(
        prepareReceipt: () async => ++preparations == 1 ? 409 : 200,
        rebindReceipt: () async => 409,
      );
      final archive = fixture.visit.memory.store.archive;
      fixture.bindings.binding = CompanionBinding(
        'first-screen-session',
        memoryArchiveId: archive['id']! as String,
        memoryControlRevision: archive['control_revision']! as int,
      );
      await fixture.visit.attachment.submit('另一台手机接管之后不要抢回来。');
      expect(fixture.rebinds, hasLength(1));
      expect(fixture.rebinds.single['ifUnowned'], isTrue);
      expect(fixture.preparations.map((update) => update['sessionId']), [
        'first-screen-session',
        'replacement-screen-session',
      ]);
      expect(fixture.peer.prompts.map((p) => p.session), ['replacement-screen-session']);
      expect(fixture.visit.ui.failures, isEmpty);
    }, _Loopback()),
  );

  test(
    'a saved companion session falls back to replacement when an older bridge lacks /phone-memory/rebind',
    () => HttpOverrides.runWithHttpOverrides(() async {
      var preparations = 0;
      final fixture = await _FirstScreenVisit.open(
        prepareReceipt: () async => ++preparations == 1 ? 409 : 200,
        rebindReceipt: () async => 404,
      );
      final archive = fixture.visit.memory.store.archive;
      fixture.bindings.binding = CompanionBinding(
        'first-screen-session',
        memoryArchiveId: archive['id']! as String,
        memoryControlRevision: archive['control_revision']! as int,
      );
      await fixture.visit.attachment.submit('旧主机升级前先降级换新会话。');
      expect(fixture.rebinds, hasLength(1));
      expect(fixture.preparations.map((update) => update['sessionId']), [
        'first-screen-session',
        'replacement-screen-session',
      ]);
      expect(fixture.peer.prompts.map((p) => p.session), ['replacement-screen-session']);
      expect(fixture.visit.ui.failures, isEmpty);
    }, _Loopback()),
  );
}
