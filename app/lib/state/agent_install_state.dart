// Agent installs running on the active Host. Kept here rather than in a page
// so an install outlives the sheet or page that started it (agy is a 100 MB
// download) and every surface listing the agent shows the same progress.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'agent_backend_state.dart';
import 'agent_settings_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';

/// By backend id: the installer's latest line, '' before its first.
class AgentInstalls extends Notifier<Map<String, String>> {
  /// The Host these installs run on; one started on another Host no longer
  /// reports here.
  Object _host = Object();

  @override
  Map<String, String> build() {
    ref.watch(activeHostProvider);
    _host = Object();
    return const {};
  }

  /// Installs [backend] and looks for it again. Null when it is there
  /// afterwards, else what went wrong in a line ('' when the Host gave none).
  /// A second call while one runs returns null at once.
  Future<String?> install(AgentBackendInfo backend) async {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null || state.containsKey(backend.id)) return null;
    final host = _host;
    void put(String? line) {
      if (!identical(host, _host)) return;
      state = line == null ? ({...state}..remove(backend.id)) : {...state, backend.id: line};
    }

    put('');
    String? failure;
    try {
      failure = await installAgentBackend(connection.client, backend.id, onLine: put);
    } catch (error) {
      failure = switch (error) {
        DshRemoteException(code: 'agent-backends/unsupported') => appL10n.agentSettingsUpdateUnsupported(backend.label),
        DshException(:final message) => message,
        _ => '$error',
      };
    }
    put(null);
    if (identical(host, _host)) ref.read(agentBackendsRefreshProvider.notifier).refresh();
    return failure;
  }
}

final agentInstallsProvider = NotifierProvider<AgentInstalls, Map<String, String>>(AgentInstalls.new);
