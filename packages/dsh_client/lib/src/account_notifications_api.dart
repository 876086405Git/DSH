import 'endpoint_compat.dart';
import 'json.dart';
import 'session_api.dart';

/// The Host derives localized account request headers from this UI identity.
class AccountNotificationClientMetadata {
  const AccountNotificationClientMetadata({
    required this.version,
    required this.locale,
    required this.timezoneOffsetSeconds,
  });

  final String version;
  final String locale;

  /// Offset from UTC in seconds, positive east of Greenwich.
  final int timezoneOffsetSeconds;

  Map<String, Object?> toJson() => {
    'version': version,
    'locale': locale,
    'timezoneOffsetSeconds': timezoneOffsetSeconds,
  };
}

enum AccountNotificationEvent {
  displayed('displayed'),
  ctaClicked('cta_clicked'),
  dismissed('dismissed');

  const AccountNotificationEvent(this.wire);
  final String wire;
}

enum AccountNotificationTarget { account, dismiss }

class AccountNotificationAction {
  const AccountNotificationAction({required this.label, required this.style, required this.target});

  factory AccountNotificationAction.fromJson(Object? value) {
    final json = asMap(value);
    final label = json?['label'];
    final style = json?['style'];
    final target = asMap(json?['target']);
    final destination = switch (target) {
      {'type': 'app_route', 'name': 'account'} => AccountNotificationTarget.account,
      {'type': 'dismiss'} => AccountNotificationTarget.dismiss,
      _ => null,
    };
    if (label is! String ||
        style is! String ||
        !const {'primary', 'secondary'}.contains(style) ||
        destination == null) {
      throw const FormatException('account notification: invalid action');
    }
    return AccountNotificationAction(label: label, style: style, target: destination);
  }

  final String label;
  final String style;
  final AccountNotificationTarget target;
}

class AccountNotification {
  const AccountNotification({
    required this.id,
    required this.createdAt,
    required this.displayUntil,
    required this.title,
    required this.body,
    required this.actions,
    this.data,
  });

  factory AccountNotification.fromJson(Object? value) {
    final json = asMap(value);
    if (json case {
      'id': final String id,
      'createdAt': final String createdAt,
      'displayUntil': final Object? displayUntil,
      'title': final String title,
      'body': final String body,
      'actions': final List<Object?> actions,
    }) {
      if (displayUntil != null && displayUntil is! String) {
        throw const FormatException('account notification: invalid display deadline');
      }
      return AccountNotification(
        id: id,
        createdAt: createdAt,
        displayUntil: displayUntil as String?,
        title: title,
        body: body,
        actions: actions.map(AccountNotificationAction.fromJson).toList(growable: false),
        data: json['data'],
      );
    }
    throw const FormatException('account notification: invalid content');
  }

  final String id;
  final String createdAt;
  final String? displayUntil;
  final String title;
  final String body;
  final List<AccountNotificationAction> actions;
  final Object? data;
}

class AccountNotificationBatch {
  const AccountNotificationBatch({required this.nextPollAfterSeconds, required this.notifications});

  factory AccountNotificationBatch.fromJson(Object? value) {
    if (asMap(value) case {'nextPollAfterSeconds': final num delay, 'notifications': final List<Object?> entries}) {
      return AccountNotificationBatch(
        nextPollAfterSeconds: delay.toDouble(),
        notifications: entries.map(AccountNotification.fromJson).toList(growable: false),
      );
    }
    throw const FormatException('account/getNotifications: invalid batch');
  }

  final double nextPollAfterSeconds;
  final List<AccountNotification> notifications;
}

extension AccountNotificationsApi on DshClient {
  /// Null when unsupported, signed out, or the Host's account grant changed.
  /// Fetching does not report display or consume a notification.
  Future<AccountNotificationBatch?> getAccountNotifications({required AccountNotificationClientMetadata client}) async {
    const endpoint = 'account/getNotifications';
    if (!supportsEndpoint(endpoint)) return null;
    try {
      final value = await rpc.call(endpoint, {'client': client.toJson()});
      return value == null ? null : AccountNotificationBatch.fromJson(value);
    } on Object catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  /// Re-localizes even previously consumed content, without reporting an event.
  Future<AccountNotification?> getAccountNotificationContent(
    String id, {
    required AccountNotificationClientMetadata client,
  }) async {
    const endpoint = 'account/getNotificationContent';
    if (!supportsEndpoint(endpoint)) return null;
    try {
      final value = await rpc.call(endpoint, {'id': id, 'client': client.toJson()});
      return value == null ? null : AccountNotification.fromJson(value);
    } on Object catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  /// Report only the actual interaction: a presented frame, a non-dismiss
  /// action click, or explicit dismissal. Expiry is not dismissal. Acceptance
  /// does not assert consumption; the server owns that decision.
  Future<bool> reportAccountNotificationEvent(
    String id,
    AccountNotificationEvent event, {
    required AccountNotificationClientMetadata client,
  }) async {
    final value = await rpc.call('account/reportNotificationEvent', {
      'id': id,
      'event': event.wire,
      'client': client.toJson(),
    });
    if (value is! bool) throw const FormatException('account/reportNotificationEvent: invalid result');
    return value;
  }
}
