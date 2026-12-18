// A hive a test can write: rooms made of records, devices with agents, and a Host that
// remembers what it was asked. Her agent, its memory and the owner are real.
import 'dart:io';

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_agent_task_ui.dart';
import 'package:dsh_app/companion/companion_mind.dart';
import 'package:dsh_app/companion/companion_hive.dart';
import 'package:dsh_app/companion/companion_initiative.dart';
import 'package:dsh_app/companion/companion_initiative_owner.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_maps.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_app/companion/companion_moves.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

const testPc = HostRef.ssh('pc');

/// Ten in the morning here.
final testMorning = DateTime(2026, 12, 16, 10);

class TestRoom {
  TestRoom(this.id, this.title, List<String> agents, this.now) {
    put({
      'by': 'you',
      'open': {'title': title, 'cwd': '/work/app'},
    });
    for (final agent in agents) {
      put({
        'by': 'you',
        'seat': {'id': agent, 'agent': agent, 'node': 'pc', 'label': agent},
      });
    }
  }

  final String id;
  final String title;
  final DateTime Function() now;
  RoomLog log = RoomLog();
  final _rev = <String, String>{};
  var _clock = 0;

  String put(Map<String, Object?> body) {
    final id = '${++_clock}.pc.$_clock';
    log.know(
      RoomRecord.fromJson({
        'id': id,
        'at': [_clock, 'pc'],
        'time': now().millisecondsSinceEpoch,
        ...body,
      })!,
    );
    return id;
  }

  String say(String by, String text, {List<String> to = const []}) => put({'by': by, 'say': text, 'to': to});

  void add(String id, String title) => _rev[id] = put({
    'by': 'claude',
    'add': {'id': id, 'title': title},
  });

  void change(String by, String id, Map<String, Object?> change) =>
      _rev[id] = put({'by': by, 'task': id, 'on': _rev[id], 'change': change});

  void take(String by, String id) => change(by, id, {'state': 'doing', 'who': by});
  void ask(String by, String id, String question, [List<String> options = const []]) =>
      change(by, id, {'state': 'need', 'question': question, 'options': options});
  void finish(String by, String id, String result) => change(by, id, {'state': 'done', 'result': result});
}

class TestWatch implements HiveWatch {
  final asked = <List<Object?>>[];
  Object? failure;

  Future<void> _take(List<Object?> call) async {
    if (failure case final error?) throw error;
    asked.add(call);
  }

  @override
  Future<String> openRoom({
    required String text,
    required List<String> agents,
    String? title,
    String? cwd,
    Map<String, String> folders = const {},
    Map<String, String> modes = const {},
    bool each = false,
    List<String> first = const [],
  }) async {
    await _take(['open', text, agents, title, cwd]);
    return 'r9';
  }

  @override
  Future<void> say(String room, String text, {String? to, List<HiveAttachment> attachments = const []}) =>
      _take(['say', room, text, to]);
  @override
  Future<void> answer(String room, String task, String text) => _take(['answer', room, task, text]);
  @override
  Future<void> stopRoom(String room) => _take(['stop', room]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HiveSession testSession(
  String key, {
  String? room,
  bool busy = false,
  bool waiting = false,
  String? mode,
  bool syntheticBypass = false,
}) => (
  key: key,
  agent: key.split('/').first,
  label: key,
  title: null,
  cwd: '/work/app',
  busy: busy,
  waiting: waiting,
  room: room,
  seat: room == null ? null : key.split('/').first,
  doing: null,
  still: null,
  asks: const [],
  mode: mode,
  syntheticBypass: syntheticBypass,
);

HiveSource testDevice(
  HostRef host,
  String name,
  List<String> agents, {
  HiveWatch? watch,
  List<TestRoom> rooms = const [],
  List<HiveSession> sessions = const [],
}) => HiveSource(
  host: host,
  name: name,
  phone: host.isLocal,
  watch: watch,
  view: HiveHostView(
    id: host.id,
    name: name,
    agents: [for (final id in agents) (id: id, label: id)],
    sessions: sessions,
    rooms: {for (final room in rooms) room.id: room.log},
    talk: const [],
  ),
);

class _Sources extends Notifier<List<HiveSource>> {
  @override
  List<HiveSource> build() => const [];
  void set(List<HiveSource> sources) => state = sources;
}

final _sources = NotifierProvider<_Sources, List<HiveSource>>(_Sources.new);

class _Host extends ActiveHostController {
  @override
  HostRef build() => testPc;
}

class TestWords implements CompanionMemoryTransport {
  String? reply;
  final systems = <String>[];
  final inputs = <String>[];

  @override
  String get provider => 'test';
  @override
  String get model => 'test';
  @override
  bool get configured => reply != null;

  @override
  Future<CompanionAuxiliaryReply> call({
    required String requestId,
    String? reservedModel,
    required String category,
    required String system,
    required String input,
    required int maxTokens,
    required Future<void> cancelled,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
  }) async {
    systems.add(system);
    inputs.add(input);
    return CompanionAuxiliaryReply(text: reply!, terminal: 'complete', complete: true);
  }
}

class TestRoomUi implements CompanionAgentRoomUi, CompanionInitiativeRoom, CompanionTellingUi {
  final told = <CompanionTelling>[];
  bool free = true;

  @override
  bool get canTell => free;
  @override
  Future<bool> tell(CompanionTelling telling) async {
    told.add(telling);
    return true;
  }

  @override
  bool mounted = true;
  @override
  bool get stageReady => false;
  @override
  String get forgottenNotice => '';
  @override
  CompanionInitiativeRoom get initiativeRoom => this;
  @override
  CompanionInitiativeView get initiativeView => const CompanionInitiativeView(
    visible: true,
    resumed: true,
    blocked: false,
    enabled: true,
    accessible: false,
    contextKey: 'test',
  );
  @override
  bool get hasInvitation => false;
  @override
  String? get lastShownFollowupId => null;
  @override
  CompanionAgentTaskUi tasks({required bool Function() isCurrent}) => _NoTasks(isCurrent);
  @override
  Future<void> greet(DateTime? lastVisit, bool Function() isCurrent) async {}
  @override
  bool presentFollowup(CompanionInitiativeDisplay display, String line) => false;
  @override
  bool canPresent(CompanionInitiativeTicket ticket) => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoTasks implements CompanionAgentTaskUi {
  _NoTasks(this._current);
  final bool Function() _current;
  @override
  bool get isCurrent => _current();
  @override
  bool get mapIsCurrent => _current();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Her, with a room of hers open and a hive behind her. [replies] are her light model's.
class TestCompanion {
  TestCompanion._(this.container, this.ui, this.words, this.requests, this._close);

  final ProviderContainer container;
  final TestRoomUi ui;
  final TestWords words;
  final List<String> requests;
  final Future<void> Function() _close;
  static DateTime now = testMorning;

  late final CompanionAgentAttachment attachment;
  CompanionHive get hive => container.read(companionHiveProvider.notifier);
  CompanionHiveState get state => container.read(companionHiveProvider);
  void devices(List<HiveSource> sources) => container.read(_sources.notifier).set(sources);
  Future<void> close() => _close();

  /// Two looks a moment apart: the first only reads what is there.
  Future<void> look() async {
    await hive.check();
    now = now.add(const Duration(seconds: 2));
    await hive.check();
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }

  static Future<TestCompanion> open({List<http.Response> replies = const []}) async {
    final root = await Directory.systemTemp.createTemp('companion-hive-');
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => DateTime.now().millisecondsSinceEpoch),
      CompanionLocal.at(root),
      nowMilliseconds: () => DateTime.now().millisecondsSinceEpoch,
    );
    final ui = TestRoomUi(), words = TestWords(), requests = <String>[];
    final container = ProviderContainer(
      overrides: [
        _overridden,
        activeHostProvider.overrideWith(_Host.new),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionHiveNowProvider.overrideWithValue(() => now),
        companionSocialRouteProvider.overrideWithValue(() async => words),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: DshClient(DshConnection(Uri.parse('http://127.0.0.1:9'))), isLocal: false)),
        ),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => CompanionLightMemoryTransport(mind: const CompanionMind.deepseek()),
            host: () => null,
            mind: () => const CompanionMind.deepseek(apiKey: 'test-key'),
            client: () => MockClient((request) async {
              requests.add(request.body);
              return requests.length > replies.length ? http.Response('', 503) : replies[requests.length - 1];
            }),
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
      ],
    );
    final keep = container.listen(companionAgentProvider, (_, _) {});
    var closed = false;
    late final TestCompanion her;
    Future<void> close() async {
      if (closed) return;
      closed = true;
      her.attachment.detach();
      keep.close();
      container.dispose();
      memory.dispose();
      await root.delete(recursive: true);
    }

    her = TestCompanion._(container, ui, words, requests, close);
    addTearDown(close);
    await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    container.read(companionInitiativeEnabledProvider);
    her.attachment = container
        .read(companionAgentProvider)
        .attach(
          root: Future.value(root),
          character: const CompanionCharacter(name: '小鲸'),
          moves: const CompanionMoves(),
          ui: ui,
          mapHandoff: CompanionMapHandoff(container.read(companionMapsProvider)),
        );
    await her.attachment.openMemory();
    return her;
  }

  static final _overridden = hiveSourcesProvider.overrideWith((ref) => ref.watch(_sources));
}

/// Waits for what happens by itself (a check comes a moment after each change).
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 600 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}
