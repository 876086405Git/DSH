// Notices from the DeepSeek account the Host is signed in to (DSH 0.3
// account notifications): fetched at the pace the server asks, shown one at
// a time, and their display, button press or dismissal reported once.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'app_info.dart';
import 'connection_state.dart' show activeConnectionProvider;

AccountNotificationClientMetadata _metadata() => AccountNotificationClientMetadata(
  version: AppInfo.version.split('+').first,
  locale: AppLocale.current.toLanguageTag(),
  timezoneOffsetSeconds: DateTime.now().timeZoneOffset.inSeconds,
);

class AccountNoticesController extends Notifier<List<AccountNotification>> {
  Timer? _next;

  /// Reported as displayed this run; a notice is reported once.
  final _shown = <String>{};

  /// Dismissed or acted on here: gone before the next fetch says so.
  final _gone = <String>{};

  DshClient? _client;

  @override
  List<AccountNotification> build() {
    _client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    ref.onDispose(() => _next?.cancel());
    final client = _client;
    if (client != null) unawaited(_fetch(client));
    return const [];
  }

  Future<void> _fetch(DshClient client) async {
    _next?.cancel();
    var wait = const Duration(minutes: 10);
    try {
      final batch = await client.getAccountNotifications(client: _metadata());
      if (!identical(client, _client)) return;
      if (batch == null) {
        state = const [];
        return; // Unsupported or signed out: nothing to come back for.
      }
      wait = Duration(seconds: batch.nextPollAfterSeconds.clamp(60, 6 * 3600).round());
      final now = DateTime.now();
      state = [
        for (final notice in batch.notifications)
          if (!_gone.contains(notice.id) && (DateTime.tryParse(notice.displayUntil ?? '')?.isAfter(now) ?? true))
            notice,
      ];
    } catch (_) {
      // A failed fetch keeps what is shown and tries again later.
    }
    if (identical(client, _client)) _next = Timer(wait, () => unawaited(_fetch(client)));
  }

  void _report(String id, AccountNotificationEvent event) {
    final client = _client;
    if (client == null) return;
    unawaited(client.reportAccountNotificationEvent(id, event, client: _metadata()).then((_) {}, onError: (_) {}));
  }

  /// The notice was on screen.
  void displayed(String id) {
    if (_shown.add(id)) _report(id, AccountNotificationEvent.displayed);
  }

  /// A button that goes somewhere was pressed.
  void acted(String id) {
    _report(id, AccountNotificationEvent.ctaClicked);
    _drop(id);
  }

  /// Closed, or its dismiss button pressed.
  void dismissed(String id) {
    _report(id, AccountNotificationEvent.dismissed);
    _drop(id);
  }

  void _drop(String id) {
    _gone.add(id);
    state = [
      for (final notice in state)
        if (notice.id != id) notice,
    ];
  }
}

final accountNoticesProvider = NotifierProvider<AccountNoticesController, List<AccountNotification>>(
  AccountNoticesController.new,
);
