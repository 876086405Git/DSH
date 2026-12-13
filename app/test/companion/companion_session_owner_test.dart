// Real CompanionSessions, real SessionsController creation and real DshClient
// RPC decoding. Only carrier/HTTP replies and background list loading are staged.
import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_pack.dart' show companionBundledCharacterKey;
import 'package:dsh_app/phone/phone_channel.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/phone_state.dart' show phoneChannelProvider;
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/companion_notes_peer.dart' show NotesPeer;

class _RpcHost extends DshCarrier {
  _RpcHost(this.name);
  final String name;
  final calls = <(String, Map<String, Object?>)>[];
  final held = <String, Future<RpcResult> Function(Map<String, Object?>)>{};
  bool hasPreset = true;

  Iterable<Map<String, Object?>> argsOf(String endpoint) => calls.where((c) => c.$1 == endpoint).map((c) => c.$2);
  @override
  String get kind => 'companion-test';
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
      'session/create' => {'sessionId': '$name-created'},
      'session/projections' => {'sessionId': '$name-existing'},
      'workspace/archiveSession' => {
        'archivedSessionIds': [(args['request']! as Map)['sessionId']],
      },
      'commands/execute' => {
        'result': {'kind': 'success'},
      },
      'agentPresets/list' => {
        'presets': [
          if (hasPreset) {'id': companionPresetId},
        ],
      },
      'agentPresets/select' => companionPresetId,
      _ => throw StateError('unexpected RPC $endpoint'),
    });
  }
}

/// The real SharedPreferences cache sits above this platform backing. Only one
/// binding write can be refused; all other keys and later writes are unchanged.
class _BindingPreferences extends InMemorySharedPreferencesStore {
  _BindingPreferences() : super.empty();

  bool refuseNextBinding = false;
  int bindingWrites = 0;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.companion_sessions') {
      bindingWrites++;
      if (refuseNextBinding) {
        refuseNextBinding = false;
        return false;
      }
    }
    return super.setValue(type, key, value);
  }
}

_BindingPreferences _bindingPreferences() {
  final previous = SharedPreferencesStorePlatform.instance;
  final platform = _BindingPreferences();
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = platform;
  addTearDown(() {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = previous;
  });
  return platform;
}

class _ActiveHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
  void change(HostRef host) => state = host;
}

class _Lists extends SessionsController {
  @override
  Future<List<SessionSummary>> build() async => const [];
  @override
  Future<void> refresh() async {}
}

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _Selection extends WorkspacePrefsController {
  Future<String?>? pending;
  String? selected;
  @override
  WorkspacePrefs build() => const WorkspacePrefs(loaded: true);
  @override
  Future<String?> selection() async => await (pending ?? Future.value(selected));
}

class _Runtime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() => const LocalRuntimeState(loaded: true);
}

/// Native phone control's copy of her sessions, as last pushed.
class _Phone extends PhoneChannel {
  final pushed = <Set<String>>[];
  @override
  Future<bool> setCompanionSessions(Set<String> ids) async {
    pushed.add(ids);
    return true;
  }
}

class _Room {
  _Room({DshClient? localClient}) {
    add(HostRef.local, a, client: localClient);
    add(bHost, b);
    container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => host),
        activeConnectionProvider.overrideWith((ref) => AsyncData(connections[ref.watch(activeHostProvider)])),
        sessionsProvider.overrideWith(_Lists.new),
        workspacesProvider.overrideWith(_Workspaces.new),
        workspacePrefsProvider.overrideWith(() => selection),
        localRuntimeProvider.overrideWith(_Runtime.new),
        phoneChannelProvider.overrideWithValue(phone),
      ],
    );
    container.read(activeConnectionProvider);
    addTearDown(() async {
      container.dispose();
      for (final client in clients) {
        await client.close();
      }
    });
  }
  static const bHost = HostRef.ssh('b');
  final a = _RpcHost('a');
  final b = _RpcHost('b');
  final host = _ActiveHost();
  final selection = _Selection();
  final phone = _Phone();
  final connections = <HostRef, HostConnection>{};
  final clients = <DshClient>[];
  late final ProviderContainer container;
  CompanionSessions get sessions => container.read(companionSessionsProvider.notifier);

  void add(HostRef host, _RpcHost rpc, {DshClient? client}) {
    final connectionClient = client ?? DshClient.withCarrier(rpc);
    if (client == null) clients.add(connectionClient);
    connections[host] = HostConnection(
      client: connectionClient,
      isLocal: host.isLocal,
      kind: host.kind,
      hostId: host.id,
      workingDirectory: '/${rpc.name}',
    );
  }

  Future<void> loaded() async {
    sessions;
    await _flush();
  }
}

Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<Object> _outcome(Future<CompanionBinding> future) =>
    future.then<Object>((value) => value, onError: (Object error) => error);

void _savedA() => SharedPreferences.setMockInitialValues({
  'companion_sessions': jsonEncode({
    'local:local': {'id': 'a-existing', 'full': true},
  }),
});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('legacy whale and two different pack sources never lend a conversation to one another', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    final whale = await room.sessions.ensureForCharacter(companionBundledCharacterKey);
    expect(whale.sessionId, 'a-existing');
    expect(room.sessions.ofCharacter(HostRef.local, null), isNull);
    const imported = 'import:鲸鱼娘';
    const workshop = 'workshop:鲸鱼娘';
    final creation = Completer<RpcResult>();
    room.a.held['session/create'] = (_) => creation.future;
    final first = room.sessions.ensureForCharacter(imported);
    final second = room.sessions.ensureForCharacter(imported);
    await _flush();
    expect(room.a.argsOf('session/create'), hasLength(1));
    creation.complete(const RpcOk({'sessionId': 'imported'}));
    expect((await first).sessionId, 'imported');
    expect((await second).sessionId, 'imported');
    expect(room.a.argsOf('session/create'), hasLength(1));
    expect((await room.sessions.ensureForCharacter(workshop)).sessionId, 'a-created');
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty);
    final hidden = room.container.read(companionSessionFilterProvider);
    for (final id in ['a-existing', 'imported', 'a-created']) {
      expect(hidden(HostRef.local, id), isTrue);
      expect(hidden(_Room.bHost, id), isFalse);
    }
    await room.sessions.forgetCharacter(imported);
    expect(room.sessions.ofCharacter(HostRef.local, imported), isNull);
    expect(room.sessions.ofCharacter(HostRef.local, workshop)?.sessionId, 'a-created');
    expect(room.sessions.of(HostRef.local), same(whale));
  });

  test('a new conversation archives only the current role after its in-flight creation', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    const role = 'import:one';
    const other = 'workshop:two';
    const archive = 'phone-archive';
    final loading = Completer<RpcResult>();
    final started = Completer<void>();
    room.a.held['session/create'] = (_) {
      started.complete();
      return loading.future;
    };
    final first = room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    await started.future.timeout(const Duration(seconds: 5));
    final fresh = room.sessions.startNewForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4, memoryHistoryAfterSeq: 0);
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'other-still-live'});
    expect((await room.sessions.ensureForCharacter(other)).sessionId, 'other-still-live');
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty);
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'fresh-role'});
    loading.complete(const RpcOk({'sessionId': 'previous-role'}));
    expect((await first).sessionId, 'previous-role');
    expect((await fresh).sessionId, 'fresh-role');
    expect(room.a.argsOf('workspace/archiveSession').single['request'], {
      'sessionId': 'previous-role', 'stopActivity': false,
    });
    expect(room.sessions.of(HostRef.local)?.sessionId, 'a-existing');
    expect(room.sessions.ofCharacter(HostRef.local, other)?.sessionId, 'other-still-live');
    expect(room.sessions.ofCharacter(HostRef.local, role)?.sessionId, 'fresh-role');
    expect(room.sessions.ofCharacter(_Room.bHost, role), isNull);
    expect(room.a.calls.where((call) => call.$1.toLowerCase().contains('delete')), isEmpty);
    final reuse = await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    expect(reuse.sessionId, 'fresh-role');
    expect(room.a.argsOf('session/create'), hasLength(3));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('companion_sessions')!) as Map;
    expect((saved['character:"local:local":"import:one"'] as Map)['id'], 'fresh-role');
  });

  test('a restarted room keeps its phone screen cutoff through model changes and preference reload', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.loaded();
    const role = 'import:screen-room';
    const archive = 'phone-archive';
    const model = ModelSelection(provider: 'deepseek', model: 'deepseek-chat');
    final first = await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    expect(first.phoneScreenAfterSeq, 0, reason: 'first binding still admits her unbound phone lines');
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'restarted-room'});
    final fresh = await room.sessions.startNewForCharacter(
      role,
      memoryArchiveId: archive,
      memoryControlRevision: 4, memoryHistoryAfterSeq: 0,
      phoneScreenAfterSeq: 23,
    );
    expect(fresh.phoneScreenAfterSeq, 23);
    await room.sessions.rememberModel(
      HostRef.local,
      role,
      fresh.sessionId,
      model,
    );
    expect(room.sessions.ofCharacter(HostRef.local, role)!.phoneScreenAfterSeq, 23);
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'same-archive-replacement'});
    room.a.held['models/catalog'] = (_) async => RpcOk({'default': model.toJson()});
    final replacement = await room.sessions.ensureForCharacter(
      role,
      memoryArchiveId: archive,
      memoryControlRevision: 5,
    );
    expect(replacement.phoneScreenAfterSeq, 23, reason: 'a phone generation replacement is still after that restart');
    expect(replacement.model?.toJson(), model.toJson());
    expect(room.a.argsOf('models/catalog'), hasLength(1));
    final stored = jsonDecode((await platform.getAll())['flutter.companion_sessions']! as String) as Map;
    expect((stored['character:"local:local":"import:screen-room"'] as Map)['phoneScreenAfterSeq'], 23);
    SharedPreferences.resetStatic();
    room.container.invalidate(companionSessionsProvider);
    await room.sessions.ready;
    final reopened = room.sessions.ofCharacter(HostRef.local, role)!;
    expect(reopened.sessionId, replacement.sessionId);
    expect(reopened.phoneScreenAfterSeq, 23);
    expect(reopened.memoryArchiveId, archive);
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'another-archive'});
    room.a.held['models/catalog'] = (_) async => RpcOk({'default': model.toJson()});
    final other = await room.sessions.ensureForCharacter(
      role,
      memoryArchiveId: 'new-phone-archive',
      memoryControlRevision: 0,
    );
    expect(other.phoneScreenAfterSeq, 0, reason: 'sequence numbers from another phone archive are not a cutoff here');
    expect(other.model?.toJson(), model.toJson());
    expect(room.a.argsOf('models/catalog'), hasLength(2));
    expect(CompanionBinding.fromJson(const {'id': 'legacy', 'full': true}).phoneScreenAfterSeq, 0);
  });

  test('a refused save of an ordinary binding still serves this visit', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.sessions.ready;
    const role = 'import:ordinary-save';
    platform.refuseNextBinding = true;
    final binding = await room.sessions.ensureForCharacter(role, memoryArchiveId: 'phone-archive', memoryControlRevision: 4);
    expect(room.sessions.ofCharacter(HostRef.local, role), same(binding));
    expect(platform.bindingWrites, 1);
  });

  for (final bindFails in [false, true]) {
    test('an ordinary new binding continues after ${bindFails ? 'phone binding fails' : 'its preference save is refused'}', () async {
      final platform = _bindingPreferences();
      final database = sqlite3.openInMemory();
      addTearDown(database.close);
      final now = DateTime.utc(2026, 12, 2, 8).millisecondsSinceEpoch;
      final store = CompanionMemoryStore(database, nowMilliseconds: () => now);
      final old = store.submitMessage(
        id: 'before-phone-binding', sessionId: store.lightSessionId, text: '这段旧记录已经删除。',
        saidAtUtc: now, offsetMinutes: 0,
      );
      store.deleteMessage(id: old['id']! as String, expectedSourceRev: old['source_rev']! as int);
      final archive = store.archive;
      expect(archive['history_after_seq'], greaterThan(0));
      final peer = await NotesPeer.open();
      addTearDown(peer.close);
      final entered = Completer<void>();
      final release = Completer<void>();
      var binds = 0;
      peer.respond = (request, body) async {
        if (request.uri.path == '/dsh-go/v1/companion/phone-memory/bind') {
          binds++;
          expect(body, {
            'sessionId': 'ordinary-http-room',
            'archiveId': archive['id'],
            'controlRevision': archive['control_revision'],
            'historyAfterSeq': archive['history_after_seq'],
          });
          if (!entered.isCompleted) entered.complete();
          await release.future;
          if (bindFails) {
            await NotesPeer.json(request, {
              'error': {'code': 'companion/memory-context-stale'},
            }, status: 409);
          } else {
            await NotesPeer.json(request, body!);
          }
          return;
        }
        final value = switch (request.uri.path) {
          '/api/session/create' => {'sessionId': 'ordinary-http-room'},
          '/api/agentPresets/list' => {'presets': [{'id': companionPresetId}]},
          '/api/agentPresets/select' => companionPresetId,
          _ => null,
        };
        expect(value, isNotNull, reason: 'unexpected HTTP path ${request.uri.path}');
        await NotesPeer.json(request, {
          'type': 'server-response',
          'rpcId': body!['rpcId'],
          'result': {'ok': true, 'value': value},
        });
      };
      // Actual HTTP is necessary here: _Room's default carrier is unsupported
      // by bindCompanionPhoneMemory and would never exercise this boundary.
      final room = _Room(localClient: peer.client);
      await room.sessions.ready;
      platform.refuseNextBinding = !bindFails;
      final work = _outcome(room.sessions.ensureForCharacter(
        companionBundledCharacterKey,
        memoryArchiveId: archive['id']! as String,
        memoryControlRevision: archive['control_revision']! as int,
        memoryHistoryAfterSeq: archive['history_after_seq']! as int,
      ));
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await work.timeout(const Duration(seconds: 5));
      });
      await entered.future.timeout(const Duration(seconds: 5));
      expect(room.sessions.ofCharacter(HostRef.local, companionBundledCharacterKey), isNull);
      expect(platform.bindingWrites, 0);
      expect(peer.calls.where((call) => call.uri.path == '/dsh-go/v1/companion/prompt-context'), isEmpty);
      release.complete();
      final result = await work.timeout(const Duration(seconds: 5));
      expect(result, isA<CompanionBinding>());
      final binding = result as CompanionBinding;
      expect(binding.sessionId, 'ordinary-http-room');
      expect(room.sessions.ofCharacter(HostRef.local, companionBundledCharacterKey), same(binding));
      expect(binds, 1);
      expect(platform.bindingWrites, 1);
      expect((await platform.getAll()).containsKey('flutter.companion_sessions'), bindFails);
      final cached = jsonDecode((await SharedPreferences.getInstance()).getString('companion_sessions')!) as Map;
      expect((cached['local:local'] as Map)['id'], binding.sessionId);
      expect(peer.calls.where((call) => call.uri.path == '/dsh-go/v1/companion/prompt-context'), isEmpty);
    });
  }

  test('a refused binding save reports failure without a second write or a false cold restart', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.sessions.ready;
    const role = 'import:save-result';
    const archive = 'phone-archive';
    final first = await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    final storedBefore = (await platform.getAll())['flutter.companion_sessions'];
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'unsaved-room'});
    platform.refuseNextBinding = true;

    expect(
      await _outcome(room.sessions.startNewForCharacter(
        role, memoryArchiveId: archive, memoryControlRevision: 4, memoryHistoryAfterSeq: 0, phoneScreenAfterSeq: 23,
      )),
      isA<StateError>(),
    );
    final live = room.sessions.ofCharacter(HostRef.local, role)!;
    expect(live.sessionId, 'unsaved-room');
    expect(live.phoneScreenAfterSeq, 23, reason: 'publication stays before the persistence acknowledgement');
    expect(platform.bindingWrites, 2, reason: 'a local save failure must not enter the Dsh partial-create save');
    expect((await platform.getAll())['flutter.companion_sessions'], storedBefore);
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty, reason: 'the cold original remains usable after a refused save');
    expect(
      await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4)
          .timeout(const Duration(seconds: 5)),
      same(live),
      reason: 'the failed save must release the per-role operation queue',
    );
    expect(platform.bindingWrites, 2, reason: 'reusing the live binding does not silently retry the failed write');

    // A provider reload alone would still read the plugin's warm cache.
    SharedPreferences.resetStatic();
    room.container.invalidate(companionSessionsProvider);
    await room.sessions.ready;
    final reopened = room.sessions.ofCharacter(HostRef.local, role)!;
    expect(reopened.sessionId, first.sessionId);
    expect(reopened.phoneScreenAfterSeq, 0);
    expect(reopened.memoryArchiveId, archive);
    expect(room.a.argsOf('session/create'), hasLength(2));
  });

  test('an archive refusal keeps the saved new room without repeating its publication', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.sessions.ready;
    const role = 'import:archive-refusal';
    const archive = 'phone-archive';
    final first = await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'saved-before-archive'});
    room.a.held['workspace/archiveSession'] = (args) async {
      expect((args['request']! as Map)['sessionId'], first.sessionId);
      final live = room.sessions.ofCharacter(HostRef.local, role)!;
      expect(live.sessionId, 'saved-before-archive');
      expect(live.inlinePersona, isFalse);
      final stored = jsonDecode((await platform.getAll())['flutter.companion_sessions']! as String) as Map;
      expect((stored['character:"local:local":"import:archive-refusal"'] as Map)['id'], live.sessionId);
      return const RpcError(DshRemoteException('archive/denied', 'archive refused'));
    };
    expect(
      await _outcome(room.sessions.startNewForCharacter(
        role, memoryArchiveId: archive, memoryControlRevision: 4, memoryHistoryAfterSeq: 0, phoneScreenAfterSeq: 23,
      )),
      isA<DshRemoteException>().having((error) => error.code, 'code', 'archive/denied'),
    );
    final live = room.sessions.ofCharacter(HostRef.local, role)!;
    expect(live.sessionId, 'saved-before-archive');
    expect(live.inlinePersona, isFalse, reason: 'archive failure must not enter the partial-preset fallback');
    expect(live.phoneScreenAfterSeq, 23);
    expect(platform.bindingWrites, 2, reason: 'the successfully saved binding is not saved a second time');
    expect(room.a.argsOf('workspace/archiveSession'), hasLength(1));
    expect(await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4), same(live));
  });

  test('a saved partial creation keeps its setup error and cold binding when archive also fails', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.sessions.ready;
    const role = 'import:partial-create';
    const archive = 'phone-archive';
    await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    room.a.held['session/create'] = (_) async => const RpcOk({'sessionId': 'partially-configured-room'});
    room.a.held['agentPresets/select'] = (_) async =>
        const RpcError(DshRemoteException('preset/denied', 'preset selection failed'));
    room.a.held['workspace/archiveSession'] = (_) async =>
        const RpcError(DshRemoteException('archive/denied', 'archive refused'));

    expect(
      await _outcome(room.sessions.startNewForCharacter(
        role, memoryArchiveId: archive, memoryControlRevision: 4, memoryHistoryAfterSeq: 0, phoneScreenAfterSeq: 23,
      )),
      isA<DshRemoteException>().having((error) => error.code, 'code', 'preset/denied'),
    );
    expect(platform.bindingWrites, 2);
    expect(room.a.argsOf('workspace/archiveSession'), hasLength(1), reason: 'a saved partial replacement still attempts to retire its old room');
    final stored = jsonDecode((await platform.getAll())['flutter.companion_sessions']! as String) as Map;
    expect(stored['character:"local:local":"import:partial-create"'], containsPair('id', 'partially-configured-room'));
    SharedPreferences.resetStatic();
    room.container.invalidate(companionSessionsProvider);
    await room.sessions.ready;
    final reopened = room.sessions.ofCharacter(HostRef.local, role)!;
    expect(reopened.sessionId, 'partially-configured-room');
    expect(reopened.phoneScreenAfterSeq, 23);
    expect(reopened.inlinePersona, isTrue);
    final reused = await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    expect(reused.sessionId, reopened.sessionId);
    expect(reused.phoneScreenAfterSeq, 23);
    expect(reused.inlinePersona, isFalse);
    expect(room.a.argsOf('session/create'), hasLength(2), reason: 'preset recovery reuses the saved partial creation');
  });

  test('a refused character forget reports failure and keeps the binding a cold reload finds', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.sessions.ready;
    const role = 'import:forget-result';
    const archive = 'phone-archive';
    final first = await room.sessions.ensureForCharacter(role, memoryArchiveId: archive, memoryControlRevision: 4);
    final storedBefore = (await platform.getAll())['flutter.companion_sessions'];
    final callsBefore = room.a.calls.length;
    platform.refuseNextBinding = true;

    await expectLater(
      room.sessions.forgetCharacter(role).timeout(const Duration(seconds: 5)),
      throwsA(isA<StateError>()),
    );
    expect(room.sessions.ofCharacter(HostRef.local, role)?.toJson(), first.toJson(),
        reason: 'full mode keeps the saved host conversation before the app reopens');
    expect(platform.bindingWrites, 2, reason: 'forget reports the refused write without retrying it');
    expect((await platform.getAll())['flutter.companion_sessions'], storedBefore);
    expect(room.a.calls, hasLength(callsBefore), reason: 'forget has no Host archive or allocation step');

    // A provider reload alone would still read the plugin's warm cache.
    SharedPreferences.resetStatic();
    room.container.invalidate(companionSessionsProvider);
    await room.sessions.ready.timeout(const Duration(seconds: 5));
    final reopened = room.sessions.ofCharacter(HostRef.local, role)!;
    expect(reopened.toJson(), first.toJson(), reason: 'the failed write leaves the old platform binding intact');
    expect(platform.bindingWrites, 2);
    expect(room.a.calls, hasLength(callsBefore));
  });

  test('a refused clear does not bring back a room a later clear removed', () async {
    final platform = _bindingPreferences();
    final room = _Room();
    await room.sessions.ready;
    const role = 'import:forget-twice';
    await room.sessions.ensureForCharacter(role, memoryArchiveId: 'phone-archive', memoryControlRevision: 4);
    platform.refuseNextBinding = true;

    final refused = room.sessions.forgetCharacter(role);
    final later = room.sessions.forgetCharacter(role);
    await expectLater(refused.timeout(const Duration(seconds: 5)), throwsA(isA<StateError>()));
    await later.timeout(const Duration(seconds: 5));
    expect(platform.bindingWrites, 3);
    expect(room.sessions.ofCharacter(HostRef.local, role), isNull);

    SharedPreferences.resetStatic();
    room.container.invalidate(companionSessionsProvider);
    await room.sessions.ready.timeout(const Duration(seconds: 5));
    expect(room.sessions.ofCharacter(HostRef.local, role), isNull, reason: 'live state and a cold start agree');
  });

  test('a queued new conversation never continues on a replacement host', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    final entered = Completer<void>();
    final archive = Completer<RpcResult>();
    room.a.held['workspace/archiveSession'] = (_) {
      entered.complete();
      return archive.future;
    };
    final result = _outcome(room.sessions.startNewForCharacter(
      companionBundledCharacterKey, memoryArchiveId: 'phone', memoryControlRevision: 0, memoryHistoryAfterSeq: 0,
    ));
    await entered.future.timeout(const Duration(seconds: 5));
    room.host.change(_Room.bHost);
    room.container.read(activeConnectionProvider);
    archive.complete(const RpcOk({'archivedSessionIds': ['a-existing']}));
    expect(await result, isA<DshClosedException>());
    expect(room.b.calls, isEmpty);
    expect(room.a.argsOf('session/create'), hasLength(1), reason: 'the old host saved its replacement before archiving');
    expect(room.sessions.of(HostRef.local)?.sessionId, 'a-created');
    expect(room.sessions.of(_Room.bHost), isNull);
  });

  test('changing the character retires a fresh creation before it can publish', () async {
    final room = _Room();
    await room.loaded();
    final entered = Completer<void>();
    final created = Completer<RpcResult>();
    room.a.held['session/create'] = (_) {
      entered.complete();
      return created.future;
    };
    final retiring = _outcome(room.sessions.startNewForCharacter(
      'pack:first', memoryArchiveId: 'phone', memoryControlRevision: 0, memoryHistoryAfterSeq: 0,
    ));
    await entered.future.timeout(const Duration(seconds: 5));
    // The actual visit calls retirePending synchronously in updateCharacter.
    room.sessions.retirePending();
    final next = await room.sessions.startNewForCharacter(
      'pack:next', memoryArchiveId: 'phone', memoryControlRevision: 0, memoryHistoryAfterSeq: 0,
    );
    created.complete(const RpcOk({'sessionId': 'late-first'}));
    expect(await retiring, isA<DshClosedException>());
    expect(room.sessions.ofCharacter(HostRef.local, 'pack:first'), isNull);
    expect(room.sessions.ofCharacter(HostRef.local, 'pack:next'), same(next));
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty);
    expect(room.a.argsOf('agentPresets/select'), hasLength(1));
  });

  test('a missing preset recovers in place; a denied projection does not fabricate deletion', () async {
    final room = _Room();
    await room.loaded();
    room.a.hasPreset = false;
    final pending = await room.sessions.ensure();
    expect(pending.inlinePersona, isTrue);
    room.a.hasPreset = true;
    final selected = await room.sessions.ensure();
    expect(selected.sessionId, pending.sessionId);
    expect(selected.inlinePersona, isFalse);
    room.a.held['session/projections'] = (_) async => const RpcError(DshRemoteException('session/forbidden', 'private'));
    expect(await _outcome(room.sessions.ensure()), isA<DshRemoteException>());
    expect(room.a.argsOf('session/create'), hasLength(1));
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty);
    room.a.held['session/projections'] = (_) async => const RpcOk(null);
    await room.sessions.ensure();
    expect(room.a.argsOf('session/create'), hasLength(2));
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty);
  });

  test('a legacy untagged session is replaced before phone memory enters its context', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    final binding = await room.sessions.ensure(memoryArchiveId: 'phone-archive', memoryControlRevision: 0);
    expect(binding.sessionId, 'a-created');
    expect(binding.memoryArchiveId, 'phone-archive');
    expect(binding.memoryControlRevision, 0);
    expect(room.a.argsOf('session/create'), hasLength(1));
    expect(room.a.argsOf('session/projections'), hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('companion_sessions')!) as Map;
    expect((saved['local:local'] as Map)['memoryArchiveId'], 'phone-archive');
  });

  test('only the matching archive and control revision can reuse a full session', () async {
    SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        'local:local': {
          'id': 'a-existing',
          'full': true,
          'memoryArchiveId': 'phone-archive',
          'memoryControlRevision': 2,
        },
      }),
    });
    final room = _Room();
    await room.loaded();
    expect(
      (await room.sessions.ensure(memoryArchiveId: 'phone-archive', memoryControlRevision: 2)).sessionId,
      'a-existing',
    );
    expect(room.a.argsOf('session/create'), isEmpty);
    expect(
      (await room.sessions.ensure(memoryArchiveId: 'phone-archive', memoryControlRevision: 3)).sessionId,
      'a-created',
    );
    expect(room.a.argsOf('session/create'), hasLength(1));

    expect(room.a.argsOf('workspace/archiveSession').single['request'], {
      'sessionId': 'a-existing',
      'stopActivity': false,
    });
    expect(room.a.calls.map((call) => call.$1), [
      'session/projections',
      'session/projections',
      'workspace/archiveSession',
      'session/create',
      'agentPresets/list',
      'agentPresets/select',
    ]);

    room.a.held['workspace/archiveSession'] = (_) async =>
        RpcError(DshRemoteException('archive/denied', 'archive refused'));
    expect(
      await _outcome(room.sessions.ensure(memoryArchiveId: 'phone-archive', memoryControlRevision: 4)),
      isA<DshRemoteException>().having((error) => error.code, 'code', 'archive/denied'),
    );
    expect(room.a.argsOf('session/create'), hasLength(1));
    expect(room.sessions.of(HostRef.local)?.sessionId, 'a-created');
    expect(room.sessions.of(HostRef.local)?.memoryControlRevision, 3);

    room.a.held['workspace/archiveSession'] = (_) async =>
        RpcError(DshRemoteException('session/not-found', 'gone'));
    final replacement = await room.sessions.ensure(memoryArchiveId: 'phone-archive', memoryControlRevision: 4);
    expect(replacement.sessionId, 'a-created');
    expect(replacement.memoryArchiveId, 'phone-archive');
    expect(replacement.memoryControlRevision, 4);
    expect(room.a.argsOf('session/create'), hasLength(2));

    final archive = Completer<RpcResult>();
    room.a.held['workspace/archiveSession'] = (_) => archive.future;
    final pending = _outcome(room.sessions.ensure(memoryArchiveId: 'phone-archive', memoryControlRevision: 5));
    await _flush();
    expect(room.a.argsOf('workspace/archiveSession'), hasLength(4));
    expect(room.a.argsOf('session/create'), hasLength(2));
    room.sessions.retirePending();
    archive.complete(const RpcOk({'archivedSessionIds': ['a-created']}));
    expect(await pending, isA<DshClosedException>());
    expect(room.a.argsOf('session/create'), hasLength(2));
    expect(room.sessions.of(HostRef.local), same(replacement));
  });

  test('forgetAll during startup prevents a delayed preference read from restoring old bindings', () async {
    _savedA();
    final room = _Room();
    await room.sessions.forgetAll();
    await _flush();
    expect(room.sessions.of(HostRef.local), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('companion_sessions')!), isEmpty);
  });

  test('a startup intent does not move to B while preferences load', () async {
    SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        'local:local': {'id': 'a-existing', 'full': true},
        '${_Room.bHost.kind.name}:${_Room.bHost.id}': {'id': 'b-existing', 'full': true},
      }),
    });
    final room = _Room();
    final pending = _outcome(room.sessions.ensure());
    room.host.change(_Room.bHost);
    final result = await pending;
    expect(room.b.argsOf('session/create'), isEmpty);
    expect(result, isA<DshClosedException>());
    expect(room.sessions.of(HostRef.local)?.sessionId, 'a-existing');
    expect(room.sessions.of(_Room.bHost)?.sessionId, 'b-existing');
    expect((await room.sessions.ensure()).sessionId, 'b-existing');
    expect(room.b.calls.map((call) => call.$1), ['session/projections']);
    room.host.change(HostRef.local);
    await _flush();
    expect((await room.sessions.ensure()).sessionId, 'a-existing');
    expect(room.a.calls.map((call) => call.$1), ['session/projections']);
  });

  test('a missing-session reply from A cannot create on B or bind its id to A', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    final projection = Completer<RpcResult>();
    room.a.held['session/projections'] = (_) => projection.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    expect(room.a.argsOf('session/projections'), hasLength(1));
    room.host.change(_Room.bHost);
    projection.complete(RpcError(DshRemoteException('session/not-found', 'gone')));
    final result = await pending;
    expect(
      {
        'createsOnB': room.b.argsOf('session/create').toList(),
        'configuredOnA': room.a.argsOf('commands/execute').map((args) => args['agentId']).toList(),
        'bindingForA': room.sessions.of(HostRef.local)?.sessionId,
      },
      {'createsOnB': isEmpty, 'configuredOnA': isEmpty, 'bindingForA': 'a-existing'},
    );
    expect(result, isA<DshClosedException>());
  });

  test('a created session finishing after a host switch is not configured or bound', () async {
    final room = _Room();
    await room.loaded();
    final creation = Completer<RpcResult>();
    room.a.held['session/create'] = (_) => creation.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    expect(room.a.argsOf('session/create'), hasLength(1));
    room.host.change(_Room.bHost);
    creation.complete(const RpcOk({'sessionId': 'a-late'}));
    final result = await pending;
    expect(room.a.argsOf('commands/execute'), isEmpty);
    expect(room.sessions.of(HostRef.local), isNull);
    expect(result, isA<DshClosedException>());
  });

  test('a late preset list cannot select or publish a retired binding', () async {
    final room = _Room();
    await room.loaded();
    final presets = Completer<RpcResult>();
    room.a.held['agentPresets/list'] = (_) => presets.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    expect(room.a.argsOf('agentPresets/list'), hasLength(1));
    room.host.change(_Room.bHost);
    presets.complete(
      const RpcOk({
        'presets': [
          {'id': companionPresetId},
        ],
      }),
    );
    final result = await pending;
    expect(room.a.argsOf('agentPresets/select'), isEmpty);
    expect(room.sessions.of(HostRef.local), isNull);
    expect(result, isA<DshClosedException>());
  });

  test('A to B to A invalidates the original session check', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    final projection = Completer<RpcResult>();
    room.a.held['session/projections'] = (_) => projection.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    room.host.change(_Room.bHost);
    await _flush();
    room.host.change(HostRef.local);
    projection.complete(RpcError(DshRemoteException('session/not-found', 'gone')));
    expect(await pending, isA<DshClosedException>());
    expect(room.a.argsOf('session/create'), isEmpty);
  });

  test('a replacement client for the same host invalidates old checks', () async {
    _savedA();
    final room = _Room();
    await room.loaded();
    final projection = Completer<RpcResult>();
    room.a.held['session/projections'] = (_) => projection.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    final replacement = _RpcHost('a-new');
    room.add(HostRef.local, replacement);
    room.container.invalidate(activeConnectionProvider);
    await _flush();
    projection.complete(RpcError(DshRemoteException('session/not-found', 'gone')));
    expect(await pending, isA<DshClosedException>());
    expect(replacement.argsOf('session/create'), isEmpty);
  });

  test('a retired intent waiting for workspace selection creates nothing', () async {
    final room = _Room();
    await room.loaded();
    final selection = Completer<String?>();
    room.selection.pending = selection.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    room.host.change(_Room.bHost);
    selection.complete(null);
    expect(await pending, isA<DshClosedException>());
    expect(room.a.argsOf('session/create'), isEmpty);
    expect(room.b.argsOf('session/create'), isEmpty);
  });

  test('workspace-not-found cannot retry a retired create in a fallback directory', () async {
    final room = _Room();
    await room.loaded();
    room.selection.selected = 'workspace-a';
    final creation = Completer<RpcResult>();
    room.a.held['session/create'] = (_) => creation.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    expect((room.a.argsOf('session/create').single['request']! as Map)['workspaceId'], 'workspace-a');
    room.host.change(_Room.bHost);
    creation.complete(RpcError(DshRemoteException(WorkspaceErrors.notFound, 'gone')));
    expect(await pending, isA<DshClosedException>());
    expect(room.a.argsOf('session/create'), hasLength(1));
  });

  test('an existing session is reused without a create or configuration call', () async {
    SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        'local:local': {
          'id': 'a-existing',
          'full': true,
          'memoryArchiveId': 'phone-archive',
          'memoryControlRevision': 2,
        },
      }),
    });
    final room = _Room();
    await room.loaded();
    final binding = await room.sessions.ensure();
    expect(binding.sessionId, 'a-existing');
    expect(room.a.calls.map((c) => c.$1), ['session/projections']);

    final projection = Completer<RpcResult>();
    room.a.held['session/projections'] = (_) => projection.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    expect(room.a.argsOf('session/projections'), hasLength(2));
    room.sessions.retirePending();
    expect(room.sessions.of(HostRef.local), same(binding));
    projection.complete(const RpcOk({'sessionId': 'a-existing'}));
    expect(await pending, isA<DshClosedException>());

    final reused = await room.sessions.ensure();
    expect(reused, same(binding));
    expect(reused.memoryArchiveId, 'phone-archive');
    expect(reused.memoryControlRevision, 2);
    expect(room.a.calls.map((call) => call.$1), [
      'session/projections',
      'session/projections',
      'session/projections',
    ]);
    expect(room.a.argsOf('session/create'), isEmpty);
    expect(room.a.argsOf('workspace/archiveSession'), isEmpty);
    expect(room.a.argsOf('agentPresets/list'), isEmpty);
    expect(room.a.argsOf('agentPresets/select'), isEmpty);
  });

  test('starting over retires an unfinished creation instead of restoring its binding', () async {
    final room = _Room();
    await room.loaded();
    final creation = Completer<RpcResult>();
    room.a.held['session/create'] = (_) => creation.future;
    final pending = _outcome(room.sessions.ensure());
    await _flush();
    await room.sessions.forget();
    creation.complete(const RpcOk({'sessionId': 'a-before-restart'}));
    expect(await pending, isA<DshClosedException>());
    expect(room.sessions.of(HostRef.local), isNull);
    expect(room.a.argsOf('commands/execute'), isEmpty);
  });

  test('a new session gets the full preset, keeps the host permissions, then persists', () async {
    final room = _Room();
    await room.loaded();
    final binding = await room.sessions.ensure();
    expect(binding.sessionId, 'a-created');
    expect(binding.inlinePersona, false);
    expect(binding.full, true);
    expect(room.a.calls.map((c) => c.$1), ['session/create', 'agentPresets/list', 'agentPresets/select']);
    expect(room.a.argsOf('commands/execute'), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('companion_sessions')!) as Map;
    expect((saved['local:local'] as Map)['id'], 'a-created');
  });

  test('an older host without the persona preset keeps the inline fallback', () async {
    final room = _Room();
    await room.loaded();
    room.a.hasPreset = false;
    final binding = await room.sessions.ensure();
    expect(binding.inlinePersona, true);
    expect(room.a.argsOf('agentPresets/select'), isEmpty);
    expect(room.a.argsOf('commands/execute'), isEmpty);
  });

  test('a persona-only conversation from before is left alone and a full one opened', () async {
    SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        'local:local': {'id': 'old-read-only'},
      }),
    });
    final room = _Room();
    await room.loaded();
    final binding = await room.sessions.ensure();
    expect(binding.sessionId, 'a-created');
    expect(binding.full, true);
    expect(room.a.argsOf('commands/execute'), isEmpty);
  });

  test('only her full sessions on this phone reach native phone control, and leave with the host', () async {
    SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        'local:local': {'id': 'a-whale', 'full': true},
        'character:"local:local":"import:x"': {'id': 'a-pack', 'full': true},
        'character:"local:local":"import:y"': {'id': 'a-inline', 'full': true, 'inline': true},
        'character:"local:local":"import:z"': {'id': 'a-old'},
        'ssh:b': {'id': 'b-whale', 'full': true},
      }),
    });
    final room = _Room();
    room.container.listen(companionPhoneSessionsBridgeProvider, (_, _) {});
    await room.loaded();
    final pushed = room.phone.pushed;
    expect(pushed.last, {'a-whale', 'a-pack'});
    final settled = pushed.length;
    await room.sessions.rememberModel(HostRef.local, companionBundledCharacterKey, 'a-whale',
        const ModelSelection(provider: 'p', model: 'm'));
    await _flush();
    expect(pushed, hasLength(settled), reason: 'the same ids are not pushed again');

    room.host.change(_Room.bHost);
    await _flush();
    expect(pushed.last, isEmpty, reason: "a computer's sessions never get the exemption");
    room.host.change(HostRef.local);
    await _flush();
    expect(pushed.last, {'a-whale', 'a-pack'});

    await room.sessions.forget();
    await _flush();
    expect(pushed.last, {'a-pack'});
    await room.container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    await _flush();
    expect(pushed.last, isEmpty, reason: 'light mode runs her on the phone bridge, not this session');
  });

  // Her diary, impression and merged cards bump the phone's control revision
  // on nearly every visit; opening her room runs that maintenance. Each send
  // after coming back used to archive her session and open a new one.
  group('her full room keeps one session across visits', () {
    const archive = 'phone-archive';
    const rebind = '/dsh-go/v1/companion/phone-memory/rebind';
    void saved(String id) => SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        'local:local': {
          'id': id,
          'full': true,
          'memoryArchiveId': archive,
          'memoryControlRevision': 2,
          'memoryHistoryAfterSeq': 0,
        },
      }),
    });
    Future<CompanionBinding> send(_Room room, {String? role, required int revision, int history = 0}) =>
        room.sessions.ensureForCharacter(role ?? companionBundledCharacterKey,
            memoryArchiveId: archive, memoryControlRevision: revision, memoryHistoryAfterSeq: history);

    test('coming back after her memory moved on sends to the same session, also after a restart', () async {
      saved('kept-room');
      final host = await _BridgeHost.open();
      final room = _Room(localClient: host.peer.client);
      await room.sessions.ready;
      final back = await send(room, revision: 5);
      expect(back.sessionId, 'kept-room');
      expect(back.memoryControlRevision, 5);
      expect(host.paths, ['/api/session/projections', rebind]);
      // Only a room this phone still holds is carried: never one another phone bound since.
      expect(host.peer.calls.last.body, {
        'sessionId': 'kept-room',
        'archiveId': archive,
        'controlRevision': 5,
        'historyAfterSeq': 0,
        'ifOwned': true,
      });

      final restarted = _Room(localClient: host.peer.client);
      await restarted.sessions.ready;
      expect((await send(restarted, revision: 5)).sessionId, 'kept-room');
      expect(host.paths, ['/api/session/projections', rebind, '/api/session/projections']);
    });

    test('a forget that moved the history cutoff still starts her clean', () async {
      saved('kept-room');
      final host = await _BridgeHost.open();
      final room = _Room(localClient: host.peer.client);
      await room.sessions.ready;
      final clean = await send(room, revision: 5, history: 9);
      expect(clean.sessionId, 'clean-room-1');
      expect(clean.memoryHistoryAfterSeq, 9);
      expect(host.paths, isNot(contains(rebind)));
      expect(host.archived, ['kept-room']);
    });

    test('once the person starts her over, later visits keep the new session; another role has its own', () async {
      saved('kept-room');
      final host = await _BridgeHost.open();
      final room = _Room(localClient: host.peer.client);
      await room.sessions.ready;
      final fresh = await room.sessions.startNewForCharacter(companionBundledCharacterKey,
          memoryArchiveId: archive, memoryControlRevision: 2, memoryHistoryAfterSeq: 0);
      expect(fresh.sessionId, 'clean-room-1');
      expect(host.archived, ['kept-room']);

      final restarted = _Room(localClient: host.peer.client);
      await restarted.sessions.ready;
      expect((await send(restarted, revision: 6)).sessionId, 'clean-room-1');
      expect(host.peer.calls.last.body?['sessionId'], 'clean-room-1');
      expect((await send(restarted, role: 'import:another', revision: 6)).sessionId, 'clean-room-2');
      expect((await send(restarted, revision: 6)).sessionId, 'clean-room-1');
      expect(host.archived, ['kept-room']);
    });

    test('a model chosen while the Host carries her forward is kept', () async {
      saved('kept-room');
      final host = await _BridgeHost.open();
      final entered = Completer<void>();
      final release = Completer<void>();
      host.beforeRebind = () {
        entered.complete();
        return release.future;
      };
      final room = _Room(localClient: host.peer.client);
      await room.sessions.ready;
      final back = send(room, revision: 5);
      await entered.future;
      await room.sessions.rememberModel(HostRef.local, companionBundledCharacterKey, 'kept-room',
          const ModelSelection(provider: 'p', model: 'chosen-meanwhile'));
      release.complete();
      final binding = await back;
      expect(binding.memoryControlRevision, 5);
      expect(binding.model?.model, 'chosen-meanwhile');
      final cached = jsonDecode((await SharedPreferences.getInstance()).getString('companion_sessions')!) as Map;
      expect(((cached['local:local'] as Map)['model'] as Map)['model'], 'chosen-meanwhile');
    });

    // 409: another phone bound this room since, or the cutoff moved there.
    // 400: an older bridge that does not know ifOwned.
    for (final (status, code) in [(409, 'companion/memory-context-stale'), (400, 'companion/invalid-request')]) {
      test('a Host that refuses to carry her forward ($status) gives her a clean session, not a stuck one', () async {
        saved('kept-room');
        final host = await _BridgeHost.open(refuseRebind: (status, code));
        final room = _Room(localClient: host.peer.client);
        await room.sessions.ready;
        final clean = await send(room, revision: 5);
        expect(clean.sessionId, 'clean-room-1');
        expect(clean.memoryControlRevision, 5);
        expect(host.archived, ['kept-room']);
      });
    }
  });
}

/// A loopback Host with the companion bridge: RPC over HTTP plus the phone
/// memory binding routes, which the default carrier cannot reach.
class _BridgeHost {
  _BridgeHost._(this.peer, {required (int, String)? refuseRebind}) {
    peer.respond = (request, body) async {
      final path = request.uri.path;
      if (path.startsWith('/dsh-go/v1/companion/phone-memory/')) {
        if (path.endsWith('/rebind')) await beforeRebind?.call();
        if (refuseRebind case (final status, final code) when path.endsWith('/rebind')) {
          await NotesPeer.json(request, {
            'error': {'code': code},
          }, status: status);
        } else {
          await NotesPeer.json(request, body!);
        }
        return;
      }
      final args = (body!['payload']! as Map)['args']! as Map;
      final Object? value = switch (path) {
        '/api/session/projections' => {
          'asOfSeq': 3,
          'values': {'agentPreset': companionPresetId},
        },
        '/api/session/create' => {'sessionId': 'clean-room-${++_created}'},
        '/api/workspace/archiveSession' => _archive((args['request']! as Map)['sessionId']! as String),
        '/api/agentPresets/list' => {
          'presets': [
            {'id': companionPresetId},
          ],
        },
        '/api/agentPresets/select' => companionPresetId,
        _ => null,
      };
      expect(value, isNotNull, reason: 'unexpected HTTP path $path');
      await NotesPeer.json(request, {
        'type': 'server-response',
        'rpcId': body['rpcId'],
        'result': {'ok': true, 'value': value},
      });
    };
  }

  static Future<_BridgeHost> open({(int, String)? refuseRebind}) async {
    final peer = await NotesPeer.open();
    addTearDown(peer.close);
    return _BridgeHost._(peer, refuseRebind: refuseRebind);
  }

  final NotesPeer peer;
  Future<void> Function()? beforeRebind;
  final archived = <String>[];
  int _created = 0;

  Map<String, Object?> _archive(String id) {
    archived.add(id);
    return {
      'archivedSessionIds': [id],
    };
  }

  List<String> get paths => [for (final call in peer.calls) call.uri.path];
}
