/// The task board is owned by a subagent tree's root Session. It is a
/// projection, not an `agentTeams/listTasks` Remote method.
library;

import 'agents_api.dart';
import 'endpoint_compat.dart';
import 'errors.dart';
import 'rpc.dart';
import 'session_api.dart';

/// A read or one `session/control` cut of the root's shared task board.
final class AgentTeamBoard {
  const AgentTeamBoard({
    required this.rootSessionId,
    required this.asOfSeq,
    required this.team,
    this.isBaseline = false,
  });

  final String rootSessionId;
  final int asOfSeq;

  /// Null clears a previous board (projection absent or removed).
  final TeamSnapshot? team;

  /// A complete new control baseline replaces the previous generation,
  /// even when its sequence is lower than the previous Host's value.
  final bool isBaseline;

  /// Reuse an App's existing shared control stream without opening another.
  static AgentTeamBoard? fromControl(String rootSessionId, SessionControlUpdate update) => switch (update) {
    SessionControlBaseline(:final projections) => AgentTeamBoard(
      rootSessionId: rootSessionId,
      asOfSeq: projections[rootSessionId]?.asOfSeq ?? -1,
      team: projections[rootSessionId]?.agentTeam,
      isBaseline: true,
    ),
    SessionControlProjection(:final sessionId, key: 'agentTeam', :final value, :final seq)
        when sessionId == rootSessionId =>
      AgentTeamBoard(rootSessionId: rootSessionId, asOfSeq: seq, team: TeamSnapshot.fromJson(value)),
    _ => null,
  };
}

extension AgentTeamApi on DshClient {
  /// Changes the supplied root's Team mode; the Host validates ownership.
  /// Keeps void success as [RpcOk] and refusal details as [RpcError]. Null
  /// means the endpoint is absent or refused by the remote tunnel allow-list.
  Future<RpcResult?> setAgentTeamEnabled(String rootSessionId, bool enabled) async {
    const endpoint = 'agentTeams/setEnabled';
    try {
      final result = await rpc.callResult(endpoint, {'agentId': rootSessionId, 'enabled': enabled});
      if (result is RpcError &&
          (isRemoteEndpointAbsent(result.error, endpoint) ||
              (carrier.kind == 'remote-relay' && result.error.code == 'METHOD_NOT_ALLOWED'))) {
        return null;
      }
      return result;
    } on DshHttpException catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  /// Passive read. The caller supplies the tree root, not an arbitrary child.
  /// Null means the Session or its Team projection is absent.
  Future<AgentTeamBoard?> readAgentTeam(String rootSessionId) async {
    if (!supportsEndpoint('session/projections')) return null;
    final value = await projections(rootSessionId);
    final team = value?.agentTeam;
    if (value == null || team == null) return null;
    return AgentTeamBoard(rootSessionId: rootSessionId, asOfSeq: value.asOfSeq, team: team, isBaseline: true);
  }

  /// Receives complete baselines and this root's board replacements. The
  /// underlying control stream handles reconnect and cancellation. A caller
  /// already listening to control can use [AgentTeamBoard.fromControl].
  Stream<AgentTeamBoard> watchAgentTeam(String rootSessionId) {
    if (!supportsEndpoint('session/control')) {
      return Stream.value(AgentTeamBoard(rootSessionId: rootSessionId, asOfSeq: -1, team: null, isBaseline: true));
    }
    return watchSessionControl().expand((update) {
      final board = AgentTeamBoard.fromControl(rootSessionId, update);
      return board == null ? const <AgentTeamBoard>[] : [board];
    });
  }
}
