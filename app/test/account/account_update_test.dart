import 'package:dsh_app/state/account_api.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_client/test/support/fake_dsh.dart';

void main() {
  for (final type in [null, 'snapshot', 'credentials-changed']) {
    for (final status in ['signed-out', 'credential-stored']) {
      test(
        '$type account update preserves $status and the current attempt',
        () {
          final state = {
            'status': status,
            'attempt': {
              'id': 'login',
              'phase': 'waiting-browser',
              'authorizeUrl': 'https://platform.deepseek.com/login',
            },
            'links': {
              'usageUrl': 'https://platform.deepseek.com/usage',
              'topUpUrl': 'https://platform.deepseek.com/top_up',
            },
          };
          final view = AccountView.fromJson(
            type == null ? state : {'type': type, 'state': state},
          );
          expect(view.signedIn, status == 'credential-stored');
          expect(view.attempt?.id, 'login');
          expect(view.attempt?.phase, SignInPhase.waitingBrowser);
          expect(view.links?.usageUrl, 'https://platform.deepseek.com/usage');
        },
      );
    }
  }

  for (final update in [
    {'type': 'snapshot'},
    {'type': 'snapshot', 'state': null},
    {'type': 'credentials-changed', 'state': <Object?>[]},
    {
      'type': 'snapshot',
      'state': {'status': 'unknown'},
    },
    {
      'type': 'unknown',
      'state': {'status': 'credential-stored'},
    },
  ]) {
    test('malformed account update stays a protocol failure: $update', () {
      expect(
        () => AccountView.fromJson(update),
        throwsA(isA<DshProtocolException>()),
      );
    });
  }

  for (final modern in [false, true]) {
    test(
      'account watch consumes ${modern ? 'wrapped' : 'legacy'} frames without restarting',
      () async {
        final host = await FakeDsh.start();
        addTearDown(host.close);
        var opened = 0;
        host.onOpen = (socket, id, endpoint, payload) {
          expect(endpoint, 'account/watch');
          opened++;
          for (final (type, status) in [
            ('snapshot', 'signed-out'),
            ('credentials-changed', 'credential-stored'),
          ]) {
            final state = {'status': status};
            socket.item(id, modern ? {'type': type, 'state': state} : state);
          }
        };
        final client = await DshClient.connect(
          baseUri: host.baseUri,
          token: FakeDsh.token,
        );
        addTearDown(client.close);
        final api = DshAccountApi(
          client,
          callbackOrigin: host.baseUri.toString(),
        );
        final views = await api
            .watch()
            .take(2)
            .toList()
            .timeout(const Duration(seconds: 3));
        expect(views.map((view) => view.signedIn), [false, true]);
        expect(opened, 1);
      },
    );
  }

  test('default model initialization uses the new endpoint', () async {
    final host = await FakeDsh.start();
    addTearDown(host.close);
    host.handlers['models/initializeDefaultModel'] = (_) => {'ok': true};
    final client = await DshClient.connect(
      baseUri: host.baseUri,
      token: FakeDsh.token,
    );
    addTearDown(client.close);
    await DshAccountApi(
      client,
      callbackOrigin: host.baseUri.toString(),
    ).initializeDefaultModel();
    expect(host.rpcCalls.map((call) => call['method']), [
      'models/initializeDefaultModel',
    ]);
  });
}
