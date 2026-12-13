import 'endpoint_compat.dart';
import 'session_api.dart';

/// A missing optional export is distinct from an empty, supported snapshot.
Stream<T?> watchMcpRemote<T>(DshClient client, String endpoint, T Function(Object?) read) async* {
  if (!client.supportsEndpoint(endpoint)) {
    yield null;
    return;
  }
  try {
    await for (final value in client.mux.open(endpoint, const {}).items) {
      yield read(value);
    }
  } on Object catch (error) {
    if (!client.isOptionalEndpointAbsent(error, endpoint)) rethrow;
    yield null;
  }
}
