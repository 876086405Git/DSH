import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

const _metadata = AccountNotificationClientMetadata(version: '0.1.0', locale: 'zh-CN', timezoneOffsetSeconds: 28800);
const _wireClient = {'version': '0.1.0', 'locale': 'zh-CN', 'timezoneOffsetSeconds': 28800};
const _notification = {
  'id': 'notice-1',
  'createdAt': '2026-12-12T12:00:00+08:00',
  'displayUntil': null,
  'title': '账户通知',
  'body': '通知正文',
  'actions': [
    {
      'label': '查看账户',
      'style': 'primary',
      'target': {'type': 'app_route', 'name': 'account'},
    },
    {
      'label': '忽略',
      'style': 'secondary',
      'target': {'type': 'dismiss'},
    },
  ],
  'data': {'kind': 'example'},
};

void main() {
  late FakeDsh host;
  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect() async {
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token);
    addTearDown(client.close);
    return client;
  }

  test('notification reads retain server order, fractional poll delay and localized content', () async {
    host.handlers['account/getNotifications'] = (args) {
      expect(args, {'client': _wireClient});
      return {
        'ok': true,
        'value': {
          'nextPollAfterSeconds': 1.5,
          'notifications': [_notification],
        },
      };
    };
    host.handlers['account/getNotificationContent'] = (args) {
      expect(args, {'id': 'notice-1', 'client': _wireClient});
      return {
        'ok': true,
        'value': {..._notification, 'title': 'New language'},
      };
    };
    final client = await connect();
    final batch = (await client.getAccountNotifications(client: _metadata))!;
    expect(batch.nextPollAfterSeconds, 1.5);
    final notice = batch.notifications.single;
    expect(notice.id, 'notice-1');
    expect(notice.createdAt, '2026-12-12T12:00:00+08:00');
    expect(notice.displayUntil, isNull);
    expect(notice.title, '账户通知');
    expect(notice.body, '通知正文');
    expect(notice.actions.first.target, AccountNotificationTarget.account);
    expect(notice.actions.last.target, AccountNotificationTarget.dismiss);
    expect(notice.actions.first.style, 'primary');
    expect(notice.data, {'kind': 'example'});
    expect((await client.getAccountNotificationContent('notice-1', client: _metadata))!.title, 'New language');
    expect(host.rpcCalls, hasLength(2)); // Reading never reports an interaction.
  });

  test('reports only explicit events and preserves Host true/false', () async {
    final events = <String>[];
    host.handlers['account/reportNotificationEvent'] = (args) {
      expect(args['id'], 'notice-1');
      expect(args['client'], _wireClient);
      events.add(args['event']! as String);
      return {'ok': true, 'value': args['event'] != 'dismissed'};
    };
    final client = await connect();
    expect(
      await client.reportAccountNotificationEvent('notice-1', AccountNotificationEvent.displayed, client: _metadata),
      isTrue,
    );
    expect(
      await client.reportAccountNotificationEvent('notice-1', AccountNotificationEvent.ctaClicked, client: _metadata),
      isTrue,
    );
    expect(
      await client.reportAccountNotificationEvent('notice-1', AccountNotificationEvent.dismissed, client: _metadata),
      isFalse,
    );
    expect(events, ['displayed', 'cta_clicked', 'dismissed']);
  });

  test('signed-out responses and absent old Host endpoints remain null', () async {
    final client = await connect();
    expect(await client.getAccountNotifications(client: _metadata), isNull); // HTTP 404.
    host.handlers['account/getNotifications'] = (_) => {'ok': true, 'value': null};
    expect(await client.getAccountNotifications(client: _metadata), isNull);
    host.handlers['account/getNotificationContent'] = (_) => _absent('account/getNotificationContent');
    expect(await client.getAccountNotificationContent('notice-1', client: _metadata), isNull);
  });

  test('permission, lifecycle, protocol and mismatched missing errors stay visible', () async {
    final client = await connect();
    for (final code in ['METHOD_NOT_ALLOWED', 'account/query-failed', 'gateway/service-unavailable']) {
      host.handlers['account/getNotifications'] = (_) => {
        'ok': false,
        'error': {'code': code, 'message': 'refused'},
      };
      await expectLater(
        client.getAccountNotifications(client: _metadata),
        throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', code)),
      );
    }
    host.handlers['account/getNotifications'] = (_) => _absent('account/getProfile');
    await expectLater(client.getAccountNotifications(client: _metadata), throwsA(isA<DshRemoteException>()));
    host.handlers['account/getNotifications'] = (_) => {
      'ok': true,
      'value': {'notifications': []},
    };
    await expectLater(client.getAccountNotifications(client: _metadata), throwsA(isA<FormatException>()));
    host.handlers['account/reportNotificationEvent'] = (_) => {'ok': true, 'value': null};
    await expectLater(
      client.reportAccountNotificationEvent('notice-1', AccountNotificationEvent.displayed, client: _metadata),
      throwsA(isA<FormatException>()),
    );
  });

  test('a carrier that cannot reach the reads returns null without sending them', () async {
    final client = DshClient.withCarrier(_DeniedCarrier());
    addTearDown(client.close);
    expect(await client.getAccountNotifications(client: _metadata), isNull);
    expect(await client.getAccountNotificationContent('notice-1', client: _metadata), isNull);
  });
}

Map<String, Object?> _absent(String endpoint) => {
  'ok': false,
  'error': {
    'code': 'gateway/invocation-unavailable',
    'message': 'no active export',
    'details': {'endpoint': endpoint},
  },
};

class _DeniedCarrier extends DshCarrier {
  @override
  String get kind => 'remote-relay';
  @override
  DshTracer? get tracer => null;
  @override
  bool allowsEndpoint(String endpoint) => false;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      throw StateError('unexpected call');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => throw StateError('unexpected stream');
  @override
  Future<void> close() async {}
}
