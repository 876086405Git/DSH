// AgentChannel reading sessions as feeds, against a Host made of the same node.
// dart test test/agent_feeds_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:test/test.dart';

const key = 'claude/s1';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket(_Host host) : this._(host, StreamController<dynamic>());
  _Socket._(this.host, this.incoming) : super(incoming.stream);

  final _Host host;
  final StreamController<dynamic> incoming;
  HiveLink? link;

  void send(Object? message) {
    if (incoming.isClosed) return;
    final text = jsonEncode(message);
    host.bytes += text.length;
    incoming.add(text);
  }

  @override
  void add(dynamic data) {
    final message = jsonDecode(data as String);
    if (message is List<Object?>) return link!.receive(message);
    final request = message as Map<String, Object?>, op = request['op'];
    host.ops.add(op);
    void answer(Object? result) => send({'id': request['id'], 'ok': true, 'result': result});
    switch (op) {
      case 'link' when host.links:
        answer({'v': 1, 'node': host.node.id});
        link = host.node.link(request['node']! as String, send);
      case 'attach':
        answer({
          'key': key,
          'sessionId': 's1',
          'backendId': 'claude',
          ...?host.attachFields,
          if (request['feed'] == true) 'feed': '${host.node.id}/s/$key' else 'events': host.events,
        });
      case 'permission':
        answer(host.already == null ? {} : {'already': host.already});
      case 'detach':
        answer({});
      default:
        send({
          'id': request['id'],
          'ok': false,
          'error': {'code': 'unknown-op', 'message': 'unknown op $op'},
        });
    }
  }

  void drop() {
    link?.down();
    unawaited(incoming.close());
  }

  @override
  Future<void> close([int? code, String? reason]) async => drop();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host {
  _Host({this.links = true});

  final bool links;
  final node = HiveNode('host');
  final ops = <Object?>[];
  final events = <Object?>[];
  var bytes = 0;
  String? already;
  Map<String, Object?>? attachFields;
  late _Socket socket;

  AgentChannel channel() {
    final channel = AgentChannel(() async => socket = _Socket(this));
    addTearDown(channel.dispose);
    return channel;
  }

  void say(Object? text, [Map<String, Object?>? notes]) {
    final event = {'type': 'notice', 'text': text};
    events.add(event);
    node.feed('s/$key').append(event, notes);
  }

  void tell(Map<String, Object?> event) => node.feed('s/$key').append(event);
}

Iterable<Object?> texts(List<Map<String, Object?>> events) => events.map((event) => event['text']);
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('attaching brings the log, then what follows, each once', () async {
    final host = _Host()
          ..say('one')
          ..say('two'),
        channel = host.channel(),
        pushed = <Object?>[];
    channel.pushes.listen((push) => pushed.addAll(texts((push as AgentEventsPush).events)));
    final attachment = await channel.attach(key);
    host.say('three'); // before anybody could have taken the attachment in
    expect(texts(attachment.events), ['one', 'two']);
    await settle();
    host.say('four');
    await settle();
    expect(pushed, ['three', 'four']);
  });

  test('after a dropped socket only what was missed is sent', () async {
    final host = _Host();
    for (var i = 0; i < 400; i++) {
      host.say('event $i, long enough to be worth not sending twice');
    }
    final channel = host.channel(), downs = <AgentChannelPush>[];
    channel.pushes.listen((push) => push is AgentChannelDown ? downs.add(push) : null);
    await channel.attach(key);
    await settle();
    final whole = host.bytes;
    host.socket.drop();
    await settle();
    expect(downs, hasLength(1));
    host.say('missed');
    host.bytes = 0;
    final again = await channel.attach(key);
    expect(texts(again.events).last, 'missed');
    expect(again.events, hasLength(401));
    expect(host.bytes, lessThan(whole ~/ 50));
  });

  test('the running turn and the end of the session come along the feed', () async {
    final host = _Host()..say('one');
    host.tell({
      'type': 'host.state',
      'instanceId': 'i1',
      'activeTurn': {'turn': 1, 'turnToken': 4},
    });
    final channel = host.channel(), pushed = <AgentChannelPush>[];
    channel.pushes.listen(pushed.add);
    final attachment = await channel.attach(key);
    expect(attachment.session.turn, (instanceId: 'i1', turnToken: 4));
    expect(attachment.events, hasLength(1));
    await settle();
    host.tell({'type': 'host.state', 'instanceId': 'i1', 'activeTurn': null});
    host.tell({'type': 'host.closed', 'reason': 'ended'});
    await settle();
    expect((pushed.whereType<AgentEventsPush>().last).turn, isNull);
    expect((pushed.last as AgentClosedPush).reason, 'ended');
  });

  test('a session that is gone when it is read says so', () async {
    final channel = _Host().channel();
    await expectLater(
      channel.attach(key),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'agent-backends/not-live')),
    );
  });

  test('an older Host is read as before, and asked about links once', () async {
    final host = _Host(links: false)..say('one'), channel = host.channel();
    expect(texts((await channel.attach(key)).events), ['one']);
    await channel.attach(key);
    expect(host.ops, ['link', 'attach', 'attach']);
  });

  test('an approval another client answered first says how', () async {
    final host = _Host(), channel = host.channel();
    expect(await channel.respondPermission(key, 'r1', 'allow-once'), isNull);
    host.already = 'rejected';
    expect(await channel.respondPermission(key, 'r1', 'allow-once'), 'rejected');
  });

  test('attaching to a feed without host.state preserves attach turn target across subsequent pushes', () async {
    final host = _Host()
      ..attachFields = {
        'instanceId': 'i-trimmed',
        'activeTurn': {'turn': 2, 'turnToken': 9},
      }
      ..say('mid-turn');
    final channel = host.channel(), pushed = <AgentEventsPush>[];
    channel.pushes.listen((push) {
      if (push is AgentEventsPush) pushed.add(push);
    });
    final attachment = await channel.attach(key);
    expect(attachment.session.turn, (instanceId: 'i-trimmed', turnToken: 9));
    await settle();
    host.say('next delta');
    await settle();
    expect(pushed, hasLength(1));
    expect(pushed.single.turn, (instanceId: 'i-trimmed', turnToken: 9));
  });
}
