import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Socket implements DshGoSocket {
  final input = StreamController<Object?>();
  final sent = <Map<String, Object?>>[];
  List<String>? agree;

  @override
  Stream<Object?> get messages => input.stream;

  @override
  void send(String text) {
    final map = jsonDecode(text) as Map<String, Object?>;
    sent.add(map);
    if (map['t'] == 'hello') {
      receive({
        't': 'welcome',
        'v': 1,
        'conn': 'c1',
        if (map['features'] != null) 'features': agree ?? map['features'],
      });
    }
  }

  void receive(Map<String, Object?> data) {
    if (!input.isClosed) input.add(jsonEncode(data));
  }

  @override
  Future<void> close([int? code]) async {
    if (!input.isClosed) await input.close();
  }
}

void main() {
  test('host-root capability survives filtering and negotiates on caps and stream', () async {
    expect(dshGoFeatures, contains('host-root'));
    expect(const DshGoCaps(features: ['host-root']).query['features'], 'host-root');

    final contributions = DshGoContributions.fromJson({
      'v': 1,
      'plugins': [
        {
          'pkg': 'host-root-plugin',
          'state': 'ok',
          'native': true,
          'capabilities': ['host-root', 'unknown-future'],
          'contributes': {
            'composer.tools': [
              {
                'id': 'root-term',
                'label': 'Root',
                'requires': ['host-root'],
              },
            ],
          },
        },
      ],
    });
    expect(contributions!.plugins.single.capabilities, {'host-root'});
    expect(contributions.plugins.single.composerTools.single.requires, ['host-root']);

    final socket = _Socket();
    final stream = DshGoStream(() async => socket, features: const ['host-root']);
    addTearDown(stream.close);
    await stream.hold();
    expect(socket.sent.first['features'], ['host-root']);
    expect(stream.negotiatedFeatures, {'host-root'});
    stream.release();
  });

  test('DshGoHostRootEffect parses closed ops and safely drops invalid payloads', () {
    for (final op in const [
      DshGoHostRootEffect.authorize,
      DshGoHostRootEffect.terminal,
      DshGoHostRootEffect.settings,
    ]) {
      final parsed = DshGoHostRootEffect.fromJson({'type': 'hostRoot', 'op': op, 'extra': true});
      expect(parsed, DshGoHostRootEffect(op));
      expect(parsed!.toJson(), {'type': 'hostRoot', 'op': op});
    }

    for (final bad in <Object?>[
      null,
      'hostRoot',
      <String, Object?>{},
      {'type': 'hostRoot'},
      {'type': 'hostRoot', 'op': ''},
      {'type': 'hostRoot', 'op': 'exec'},
      {'type': 'hostRoot', 'op': 42},
      {'type': 'toast', 'op': 'authorize'},
    ]) {
      expect(DshGoHostRootEffect.fromJson(bad), isNull, reason: '$bad');
    }
  });
}
