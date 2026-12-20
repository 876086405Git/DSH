// Following a Host's agents and rooms, against a Host made of the same node.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:test/test.dart';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket(_Host host) : this._(host, StreamController<dynamic>());
  _Socket._(this.host, this.incoming) : super(incoming.stream);

  final _Host host;
  final StreamController<dynamic> incoming;
  HiveLink? link;

  void send(Object? message) {
    if (!incoming.isClosed) incoming.add(jsonEncode(message));
  }

  @override
  void add(dynamic data) {
    final message = jsonDecode(data as String);
    if (message is List<Object?>) return link!.receive(message);
    final request = message as Map<String, Object?>;
    void answer(Object? result) => send({'id': request['id'], 'ok': true, 'result': result});
    if (request['op'] == 'link') {
      answer({'v': 1, 'node': host.node.id});
      link = host.node.link(request['node']! as String, send);
    } else {
      host.asked.add(request);
      answer(host.replies[request['op']] ?? {'room': 'r2'});
    }
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    link?.down();
    unawaited(incoming.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host {
  var node = HiveNode('host-1');
  final asked = <Map<String, Object?>>[];
  final replies = <Object?, Object?>{};
  _Socket? socket;

  void here(
    bool busy, {
    List<Map<String, Object?>>? asks,
    Map<String, Object?>? files,
    String? mode,
    bool syntheticBypass = false,
  }) => node.append(
    'hive',
    {
      'here': {
        'id': 'pc',
        'name': 'study',
        'files': ?files,
        'agents': [
          {'id': 'codex', 'label': 'Codex'},
        ],
        'sessions': [
          {
            'key': 'codex/1',
            'agent': 'codex',
            'label': 'Codex',
            'cwd': '/w',
            'busy': busy,
            'room': 'r1',
            'seat': 'codex',
            'mode': ?mode,
            if (syntheticBypass) 'syntheticBypass': true,
            if (asks != null) ...{'waiting': true, 'asks': asks},
          },
        ],
      },
    },
    {'k': 'here', 'x': 'here'},
  );

  void room(String id) {
    node.append('hive', {'room': id, 'title': 'fix it'}, {'k': 'r/$id', 'x': 'r/$id'});
    record(id, 1, {
      'by': 'you',
      'open': {'title': 'fix it', 'cwd': '/w'},
    });
  }

  void record(String room, int n, Map<String, Object?> body) => node.append('t/$room', {
    'id': '$n.pc.$n',
    'at': [n, 'pc'],
    'time': n,
    ...body,
  });
}

void main() {
  late _Host host;
  late HiveWatch watch;
  setUp(() {
    host = _Host();
    watch = HiveWatch(AgentChannel(() async => host.socket = _Socket(host)));
  });
  tearDown(() => watch.dispose());

  Future<HiveHostView> until(bool Function(HiveHostView) test) async =>
      test(watch.view) ? watch.view : await watch.changes.firstWhere(test).timeout(const Duration(seconds: 5));

  test('who is here, what they say and their rooms, as it happens and after a restart', () async {
    host
      ..here(false)
      ..room('r1');
    host.node.append('talk', {'time': 5, 'from': 'dsh/1', 'to': 'codex/1', 'kind': 'ask', 'ask': 'a1', 'text': 'hi'});
    expect(await watch.start(), isTrue);
    var view = await until((view) => view.rooms['r1']?.all.length == 1 && view.talk.length == 1);
    expect((view.id, view.name, view.agents.single.label), ('pc', 'study', 'Codex'));
    expect((view.sessions.single.busy, view.sessions.single.seat), (false, 'codex'));
    expect((view.talk.single.kind, view.talk.single.text), (PeerMessageKind.ask, 'hi'));

    host
      ..here(true)
      ..record('r1', 2, {'by': 'codex', 'say': 'on it', 'to': <String>[]});
    view = await until((view) => view.sessions.single.busy && view.rooms['r1']!.all.length == 2);
    expect(view.rooms['r1']!.view().title, 'fix it');

    // The Host starts again: another node, with what it kept.
    final old = host.socket!;
    host.node = HiveNode('host-2');
    host
      ..here(false)
      ..room('r1')
      ..record('r1', 2, {'by': 'codex', 'say': 'on it', 'to': <String>[]})
      ..record('r1', 3, {'by': 'you', 'say': 'thanks', 'to': <String>[]});
    await old.close();
    view = await until((view) => view.rooms['r1']!.all.length == 3);
    expect([for (final record in view.rooms['r1']!.all) ?record.say], ['on it', 'thanks']);
    expect(view.talk, isEmpty);
  });

  test('live talk keeps the latest 500 across batches', () async {
    host.here(false);
    void say(int i) => host.node.append('talk', {'time': i, 'from': 'a', 'to': 'b'});
    say(0);
    await watch.start();
    await until((view) => view.talk.isNotEmpty);
    for (var i = 1; i <= 505; i++) {
      say(i);
    }
    final view = await until((view) => view.talk.lastOrNull?.time == 505);
    expect(view.talk, hasLength(500));
    expect(view.talk.first.time, 6);
  });

  test('speaks in rooms', () async {
    host.here(false);
    await watch.start();
    expect(await watch.openRoom(text: 'go', agents: ['codex'], cwd: '/w'), 'r2');
    await watch.say('r2', 'more', to: 'codex');
    expect(
      [for (final each in host.asked) (each['op'], each['to'] ?? each['cwd'])],
      [('room-open', '/w'), ('room-say', 'codex')],
    );
  });

  test(
    'pictures and files said along: sent as base64, kept in the record, fetched back from the Host that has them',
    () async {
      host.here(false, files: {'maxFiles': 6, 'maxFileBytes': 2097152, 'maxMessageBytes': 2621440});
      host.room('r1');
      host.record('r1', 2, {
        'by': 'you',
        'say': 'look',
        'to': <String>[],
        'files': [
          {'id': 'f1', 'name': 'pic.png', 'mediaType': 'image/png', 'size': 70, 'width': 2, 'height': 3, 'host': 'pc'},
          {'id': 'f2', 'name': 'a.txt', 'mediaType': 'text/plain', 'size': 3, 'host': 'laptop'},
          {'name': 'has no id'},
        ],
      });
      host.record('r1', 3, {'by': 'codex', 'say': 'no files', 'to': <String>[]});
      await watch.start();
      final view = await until((view) => view.rooms['r1']?.all.length == 3 && view.attachments != null);
      expect(view.attachments, (maxFiles: 6, maxFileBytes: 2097152, maxMessageBytes: 2621440));
      final [pic, text] = view.rooms['r1']!.all[1].files;
      expect(
        (pic.name, pic.mediaType, pic.size, pic.width, pic.height, pic.here),
        ('pic.png', 'image/png', 70, 2, 3, true),
      );
      expect(
        (text.name, text.width, text.here),
        ('a.txt', null, false),
        reason: 'known, but its bytes are on another device',
      );
      expect(view.rooms['r1']!.all.last.files, isEmpty);

      await watch.say(
        'r1',
        'see',
        to: 'codex',
        attachments: [
          (name: 'pic.png', mediaType: 'image/png', bytes: Uint8List.fromList([1, 2, 3])),
        ],
      );
      await watch.say('r1', 'plain');
      final [withFiles, plain] = host.asked.where((each) => each['op'] == 'room-say').toList();
      expect(withFiles['files'], [
        {'name': 'pic.png', 'mediaType': 'image/png', 'data': 'AQID'},
      ]);
      expect(plain.containsKey('files'), isFalse, reason: 'an older Host sees what it always saw');

      host.replies['room-file'] = {'name': 'pic.png', 'mediaType': 'image/png', 'size': 3, 'data': 'AQID'};
      expect(await watch.roomFile('r1', 'f1'), [1, 2, 3]);
      expect(host.asked.last, containsPair('file', 'f1'));
    },
  );

  test(
    'the files a finished task made: listed in its record, `here` by the Host, the bytes fetched with room-made',
    () async {
      host.here(false);
      host.room('r1');
      host.record('r1', 2, {
        'by': 'codex',
        'add': {'id': 't1', 'title': 'write it'},
      });
      host.record('r1', 3, {
        'by': 'codex',
        'task': 't1',
        'on': '2.pc.2',
        'change': {
          'state': 'done',
          'who': 'codex',
          'result': 'ok',
          'made': [
            {'path': 'out/a.md', 'size': 6, 'host': 'pc'},
            {'path': '/x/b.txt', 'size': 2, 'host': 'laptop'},
            {'size': 1},
          ],
        },
      });
      host.record('r1', 4, {
        'by': 'codex',
        'add': {'id': 't2', 'title': 'plain'},
      });
      await watch.start();
      final view = await until((view) => view.rooms['r1']?.all.length == 4);
      final tasks = view.rooms['r1']!.view().tasks;
      expect(tasks['t1']!.made, [(path: 'out/a.md', size: 6, here: true), (path: '/x/b.txt', size: 2, here: false)]);
      expect(tasks['t2']!.made, isEmpty);

      host.replies['room-made'] = {'name': 'a.md', 'mediaType': 'text/markdown', 'size': 3, 'data': 'AQID'};
      expect(await watch.roomMade('r1', 't1', 'out/a.md'), [1, 2, 3]);
      expect(
        host.asked.last,
        allOf(containsPair('op', 'room-made'), containsPair('task', 't1'), containsPair('path', 'out/a.md')),
      );
    },
  );

  test('an older Host takes no attachments: nothing in its entry says it does', () async {
    host
      ..here(false)
      ..room('r1');
    await watch.start();
    final view = await until((view) => view.rooms['r1'] != null);
    expect(view.attachments, isNull);
  });

  test('what a session waits for, as it is asked and answered; an older Host says nothing of it', () async {
    host.here(false);
    await watch.start();
    var view = await until((view) => view.sessions.isNotEmpty);
    expect(view.sessions.single.waiting, isFalse);
    expect(view.sessions.single.asks, isEmpty);

    host.here(
      true,
      asks: [
        {
          'id': 'p1',
          'kind': 'permission',
          'title': 'Run a command',
          'text': 'npm test',
          'free': false,
          'options': [
            {'id': 'allow-once', 'label': 'Allow', 'kind': 'allow-once'},
            {'id': 'reject', 'label': 'Reject', 'kind': 'reject'},
          ],
        },
        {
          'id': 'q1#0',
          'kind': 'question',
          'title': 'Branch',
          'free': true,
          'options': [
            {'id': '0', 'label': 'main', 'kind': 'choice'},
            {'label': 'has no id'},
          ],
        },
        {'title': 'has no id either'},
      ],
    );
    view = await until((view) => view.sessions.single.asks.isNotEmpty);
    final [permission, question] = view.sessions.single.asks;
    expect(view.sessions.single.waiting, isTrue);
    expect(
      (permission.id, permission.kind, permission.title, permission.text, permission.free),
      ('p1', 'permission', 'Run a command', 'npm test', false),
    );
    expect(
      [for (final option in permission.options) (option.id, option.label, option.kind)],
      [('allow-once', 'Allow', 'allow-once'), ('reject', 'Reject', 'reject')],
    );
    expect((question.id, question.text, question.free, question.options.single.kind), ('q1#0', null, true, 'choice'));

    await watch.answerAsk('codex/1', 'p1', option: 'allow-once');
    await watch.answerAsk('codex/1', 'q1#0', text: 'my own words');
    expect(
      [
        for (final each in host.asked.skip(host.asked.length - 2))
          (each['op'], each['ask'], each['option'], each['text']),
      ],
      [('ask-answer', 'p1', 'allow-once', null), ('ask-answer', 'q1#0', null, 'my own words')],
    );
  });

  test('a Host without rooms is told apart', () async {
    expect(await watch.start(), isFalse);
  });

  test('room-open carries per-agent modes, setSeatMode sends room-seat-mode, and HiveSession reads mode/syntheticBypass', () async {
    host.here(false, mode: 'bypassPermissions', syntheticBypass: true);
    await watch.start();
    final view = await until((view) => view.sessions.isNotEmpty);
    expect((view.sessions.single.mode, view.sessions.single.syntheticBypass), ('bypassPermissions', true));

    await watch.openRoom(
      text: 'ship',
      agents: ['claude', 'codex'],
      cwd: '/w',
      modes: {'claude': 'bypassPermissions', 'codex': 'full-access'},
    );
    await watch.openRoom(text: 'plain', agents: ['codex'], cwd: '/w');
    await watch.setSeatMode('r2', 'claude', 'acceptEdits');
    await watch.answerAsk('codex/1', 'p1', option: 'reject', text: 'do not delete');

    final [withModes, withoutModes, seatMode, rejectAsk] = host.asked.skip(host.asked.length - 4).toList();
    expect(withModes['op'], 'room-open');
    expect(withModes['modes'], {'claude': 'bypassPermissions', 'codex': 'full-access'});
    expect(withoutModes.containsKey('modes'), isFalse, reason: 'older Hosts see no extra key when modes is empty');
    expect((seatMode['op'], seatMode['room'], seatMode['seat'], seatMode['mode']), (
      'room-seat-mode',
      'r2',
      'claude',
      'acceptEdits',
    ));
    expect((rejectAsk['op'], rejectAsk['option'], rejectAsk['text']), ('ask-answer', 'reject', 'do not delete'));
  });

  test(
    'discovers reachable mesh neighbours behind the linked Host, follows live updates, and cleans up on disconnect',
    () async {
      void Function() linkNodes(HiveNode a, HiveNode b) {
        var up = true;
        late HiveLink linkA;
        late HiveLink linkB;
        void forward(HiveLink Function() target, List<Object?> frame) {
          final wire = jsonDecode(jsonEncode(frame)) as List<Object?>;
          scheduleMicrotask(() {
            if (up) target().receive(wire);
          });
        }

        linkA = a.link(b.id, (frame) => forward(() => linkB, frame));
        linkB = b.link(a.id, (frame) => forward(() => linkA, frame));
        return () {
          up = false;
          linkA.down();
          linkB.down();
        };
      }

      void publishPhone(HiveNode node, {required bool busy}) {
        node.append(
          'hive',
          {
            'here': {
              'id': 'phone-1',
              'name': 'Pixel',
              'phone': true,
              'agents': [
                {'id': 'dsh', 'label': 'DSH'},
              ],
              'sessions': [
                {
                  'key': 'dsh/1',
                  'agent': 'dsh',
                  'label': 'DSH',
                  'cwd': '/phone',
                  'busy': busy,
                  'room': 'r-cross',
                  'seat': 'dsh',
                },
              ],
            },
          },
          {'k': 'here', 'x': 'here'},
        );
      }

      host.here(false);
      final phoneBridge = HiveNode('phone-bridge-1');
      publishPhone(phoneBridge, busy: false);
      phoneBridge.append('hive', {'room': 'r-cross', 'title': 'cross'}, {'k': 'r/r-cross', 'x': 'r/r-cross'});
      phoneBridge.append('t/r-cross', {
        'id': '1.phone-1.1',
        'at': [1, 'phone-1'],
        'time': 10,
        'by': 'you',
        'open': {'title': 'cross', 'cwd': '/phone'},
      });
      phoneBridge.append('talk', {
        'time': 12,
        'from': 'dsh/1',
        'to': 'codex/1@pc',
        'kind': 'ask',
        'ask': 'a1@phone-1',
        'text': 'from phone',
      });
      phoneBridge.append('s/dsh/1', {'type': 'user.message', 'text': 'private'});

      final relayAllowed = RegExp(r'^[^/]+/(hive$|talk$|t/|to/)');
      final phoneRelay = HiveNode('phone-relay-1', may: (_, feed) => relayAllowed.hasMatch(feed));
      final cutBridge = linkNodes(phoneBridge, phoneRelay);
      final cutDesktop = linkNodes(phoneRelay, host.node);

      expect(await watch.start(), isTrue);
      var view = await until(
        (v) =>
            v.neighbours.length == 1 &&
            v.neighbours.single.rooms['r-cross']?.all.length == 1 &&
            v.neighbours.single.talk.length == 1,
      );
      final phone = view.neighbours.single;
      expect((phone.id, phone.name, phone.isPhone), ('phone-1', 'Pixel', true));
      expect(phone.agents.single, (id: 'dsh', label: 'DSH'));
      expect((phone.sessions.single.busy, phone.sessions.single.room), (false, 'r-cross'));
      expect(phone.talk.single.text, 'from phone');

      for (var i = 1; i <= 502; i++) {
        phoneBridge.append('talk', {'time': i, 'from': 'dsh/1', 'to': 'codex/1'});
      }
      view = await until((v) => v.neighbours.single.talk.lastOrNull?.time == 502);
      expect(view.neighbours.single.talk, hasLength(500));
      expect(view.neighbours.single.talk.first.time, 3);

      // Live updates from the neighbour propagate automatically.
      publishPhone(phoneBridge, busy: true);
      view = await until((v) => v.neighbours.length == 1 && v.neighbours.single.sessions.single.busy);
      expect(view.neighbours.single.sessions.single.busy, isTrue);

      // Disconnecting the phone removes it cleanly from neighbours.
      cutDesktop();
      cutBridge();
      view = await until((v) => v.neighbours.isEmpty);
      expect(view.neighbours, isEmpty);

      // Reconnecting after a phone restart (brand new node id, same host id) shows it once without duplicates.
      final phoneBridge2 = HiveNode('phone-bridge-2');
      publishPhone(phoneBridge2, busy: false);
      final phoneRelay2 = HiveNode('phone-relay-2', may: (_, feed) => relayAllowed.hasMatch(feed));
      final cut2a = linkNodes(phoneBridge2, phoneRelay2);
      final cut2b = linkNodes(phoneRelay2, host.node);
      addTearDown(() {
        cut2b();
        cut2a();
      });
      view = await until((v) => v.neighbours.length == 1 && v.neighbours.single.id == 'phone-1');
      expect(view.neighbours.single.sessions.single.busy, isFalse);
    },
  );

  test('shared HiveNode only surfaces neighbours routed behind each watch\'s own Host', () async {
    void linkNodes(HiveNode a, HiveNode b) {
      late HiveLink linkA;
      late HiveLink linkB;
      void forward(HiveLink Function() target, List<Object?> frame) {
        final wire = jsonDecode(jsonEncode(frame)) as List<Object?>;
        scheduleMicrotask(() => target().receive(wire));
      }

      linkA = a.link(b.id, (frame) => forward(() => linkB, frame));
      linkB = b.link(a.id, (frame) => forward(() => linkA, frame));
    }

    final shared = HiveNode('app-shared', may: (_, feed) => RegExp(r'^[^/]+/(hive$|talk$|t/|to/)').hasMatch(feed));
    final hostA = _Host()..node = HiveNode('node-a');
    hostA.node.append('hive', {
      'here': {'id': 'host-a', 'name': 'A', 'agents': <Object?>[], 'sessions': <Object?>[]},
    }, {'k': 'here', 'x': 'here'});
    final hostB = _Host()..node = HiveNode('node-b');
    hostB.node.append('hive', {
      'here': {'id': 'host-b', 'name': 'B', 'agents': <Object?>[], 'sessions': <Object?>[]},
    }, {'k': 'here', 'x': 'here'});
    final hostC = HiveNode('node-c');
    hostC.append('hive', {
      'here': {'id': 'host-c', 'name': 'C', 'agents': <Object?>[], 'sessions': <Object?>[]},
    }, {'k': 'here', 'x': 'here'});
    linkNodes(hostB.node, hostC);

    final watchA = HiveWatch(AgentChannel(() async => hostA.socket = _Socket(hostA), node: shared));
    final watchB = HiveWatch(AgentChannel(() async => hostB.socket = _Socket(hostB), node: shared));
    addTearDown(() async {
      await watchA.dispose();
      await watchB.dispose();
    });

    await watchA.start();
    await watchB.start();
    final viewB = await (watchB.view.neighbours.isNotEmpty
        ? Future.value(watchB.view)
        : watchB.changes.firstWhere((v) => v.neighbours.length == 1).timeout(const Duration(seconds: 5)));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(viewB.neighbours.map((n) => n.id), ['host-c']);
    expect(watchA.view.neighbours, isEmpty);
  });

  test('removeSeat, rebindSeat, and deleteRoom send expected ops and hide deleted rooms from feeds', () async {
    host
      ..here(false)
      ..room('r1')
      ..room('r2');
    expect(await watch.start(), isTrue);
    await until((v) => v.rooms.containsKey('r1') && v.rooms.containsKey('r2'));

    await watch.removeSeat('r1', 'codex');
    await watch.renameSeat('r1', 'codex', 'Reviewer');
    await watch.renameSeat('r1', 'codex', '');
    await watch.rebindSeat('r1', 'codex', agent: 'dsh', session: 'dsh/9', cwd: '/alt', mode: 'bypass');
    await watch.deleteRoom('r2');

    expect(
      host.asked.map((req) => (req['op'], req['room'], req['seat'], req['name'], req['agent'], req['session'], req['cwd'], req['mode'])),
      [
        ('room-seat-remove', 'r1', 'codex', null, null, null, null, null),
        ('room-seat-rename', 'r1', 'codex', 'Reviewer', null, null, null, null),
        ('room-seat-rename', 'r1', 'codex', '', null, null, null, null),
        ('room-seat-rebind', 'r1', 'codex', null, 'dsh', 'dsh/9', '/alt', 'bypass'),
        ('room-delete', 'r2', null, null, null, null, null, null),
      ],
    );

    // Tombstone on hive index drops r2 and records it in deletedRooms.
    host.node.append('hive', {'room': 'r2', 'deleted': true}, {'k': 'r/r2', 'x': 'r/r2'});
    var view = await until((v) => !v.rooms.containsKey('r2') && v.deletedRooms.contains('r2'));
    expect(view.rooms.keys, ['r1']);

    // Tombstone record on t/r1 drops r1 as well.
    host.record('r1', 2, {'by': 'you', 'deleted': true});
    view = await until((v) => !v.rooms.containsKey('r1') && v.deletedRooms.contains('r1'));
    expect(view.rooms, isEmpty);
    expect(view.deletedRooms, containsAll(['r1', 'r2']));
  });
}
