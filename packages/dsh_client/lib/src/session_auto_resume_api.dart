/// Host-wide recovery decisions after a restart. `watch` publishes whole
/// views; these are not user-question waterfalls or Session projections.
library;

import 'dart:async';

import 'endpoint_compat.dart';
import 'errors.dart';
import 'json.dart';
import 'mux.dart';
import 'session_api.dart';

final class SessionAutoResumeItem {
  const SessionAutoResumeItem({required this.sessionId, required this.status, this.title, this.error, this.errorCode});

  factory SessionAutoResumeItem.fromJson(Object? json) {
    final map = _map(json, 'item');
    return SessionAutoResumeItem(
      sessionId: _string(map['sessionId'], 'sessionId'),
      status: _string(map['status'], 'status'),
      title: asString(map['title']),
      error: asString(map['error']),
      errorCode: asString(map['errorCode']),
    );
  }

  final String sessionId;
  final String? title;

  /// awaiting-decision, queued, resuming, resumed or failed. Unknown future
  /// states remain visible; only awaiting-decision offers resume/dismiss.
  final String status;

  /// A resumed item may still report SESSION_AUTO_RESUME_UNFLUSHED.
  final String? error;
  final String? errorCode;
}

final class SessionAutoResumeEarlierRun {
  const SessionAutoResumeEarlierRun({required this.runId, required this.startedAt, required this.items});

  factory SessionAutoResumeEarlierRun.fromJson(Object? json) {
    final map = _map(json, 'earlier run');
    final startedAt = asEpochMs(map['startedAt']);
    if (startedAt == null) throw const DshProtocolException('sessionAutoResume: invalid startedAt');
    return SessionAutoResumeEarlierRun(
      runId: _string(map['runId'], 'runId'),
      startedAt: startedAt,
      items: _list(map['items'], 'items').map(SessionAutoResumeItem.fromJson).toList(growable: false),
    );
  }

  final String runId;
  final DateTime startedAt;

  /// Settled report items (resumed or failed on current Hosts).
  final List<SessionAutoResumeItem> items;
}

final class SessionAutoResumeView {
  const SessionAutoResumeView({
    required this.previousRun,
    required this.selectionLimit,
    required this.items,
    required this.earlierRuns,
  });

  factory SessionAutoResumeView.fromJson(Object? json) {
    final map = _map(json, 'view');
    final limit = asInt(map['selectionLimit']);
    if (limit == null) throw const DshProtocolException('sessionAutoResume: invalid selectionLimit');
    return SessionAutoResumeView(
      previousRun: _string(map['previousRun'], 'previousRun'),
      selectionLimit: limit,
      items: _list(map['items'], 'items').map(SessionAutoResumeItem.fromJson).toList(growable: false),
      earlierRuns: _list(
        map['earlierRuns'],
        'earlierRuns',
      ).map(SessionAutoResumeEarlierRun.fromJson).toList(growable: false),
    );
  }

  /// settled or unsettled; the Host selects the recovery policy from this.
  final String previousRun;
  final int selectionLimit;
  final List<SessionAutoResumeItem> items;
  final List<SessionAutoResumeEarlierRun> earlierRuns;
}

final class SessionAutoResumeDecision {
  const SessionAutoResumeDecision({this.resume = const [], this.dismiss = const [], this.acknowledge});

  /// Undecided Session ids to restore.
  final List<String> resume;

  /// Undecided Sessions to forget or settled items to remove from the report.
  /// Queued and resuming items are unaffected.
  final List<String> dismiss;

  /// Earlier run ids whose reports the user closed.
  final List<String>? acknowledge;

  Map<String, Object?> toJson() => {'resume': resume, 'dismiss': dismiss, 'acknowledge': ?acknowledge};
}

extension SessionAutoResumeApi on DshClient {
  /// Null then done means the carrier or Host lacks this endpoint. Other
  /// errors remain errors. A carrier loss reopens only this read stream;
  /// every frame replaces the old view, including after reconnect.
  Stream<SessionAutoResumeView?> watchSessionAutoResume() {
    const endpoint = 'sessionAutoResume/watch';
    if (!supportsEndpoint(endpoint)) return Stream.value(null);
    late final StreamController<SessionAutoResumeView?> controller;
    var stopped = false;
    MuxStream? current;

    Future<void> run() async {
      while (!stopped) {
        try {
          await mux.ready();
        } on DshClosedException {
          break;
        } on Object catch (error, stack) {
          // A failed mux handshake is transport evidence, not evidence that
          // this particular recovery endpoint is absent.
          if (!stopped) controller.addError(error, stack);
          break;
        }
        if (stopped) break;
        try {
          final stream = mux.open(endpoint, const {});
          current = stream;
          await for (final value in stream.items) {
            if (stopped) break;
            controller.add(SessionAutoResumeView.fromJson(value));
          }
          break;
        } on DshCarrierLostException {
          continue;
        } on DshClosedException {
          break;
        } on Object catch (error, stack) {
          if (!stopped) {
            if (isOptionalEndpointAbsent(error, endpoint)) {
              controller.add(null);
            } else {
              controller.addError(error, stack);
            }
          }
          break;
        }
      }
      if (!controller.isClosed) unawaited(controller.close());
    }

    controller = StreamController<SessionAutoResumeView?>(
      onListen: () => unawaited(run()),
      onCancel: () async {
        stopped = true;
        await current?.cancel();
      },
    );
    return controller.stream;
  }

  /// True means the Host accepted the decision; watch reports eventual
  /// restoration. Null means unsupported. Never automatically replays a
  /// decision after a timeout, disconnect, or ambiguous response.
  Future<bool?> decideSessionAutoResume(SessionAutoResumeDecision decision) async {
    const endpoint = 'sessionAutoResume/decide';
    if (!supportsEndpoint(endpoint)) return null;
    try {
      await rpc.call(endpoint, {'decision': decision.toJson()});
      return true;
    } on Object catch (error) {
      if (isOptionalEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }
}

Map<String, Object?> _map(Object? value, String field) =>
    asMap(value) ?? (throw DshProtocolException('sessionAutoResume: invalid $field'));

String _string(Object? value, String field) =>
    asString(value) ?? (throw DshProtocolException('sessionAutoResume: invalid $field'));

List<Object?> _list(Object? value, String field) =>
    asList(value) ?? (throw DshProtocolException('sessionAutoResume: invalid $field'));
