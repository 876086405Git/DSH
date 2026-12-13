import 'errors.dart';
import 'session_api.dart' show DshClient;

/// Only evidence that this exact Remote endpoint has no active export.
/// Permission, service lifecycle, protocol and business failures stay visible.
bool isRemoteEndpointAbsent(Object error, String endpoint) => switch (error) {
  DshHttpException(statusCode: 404) => true,
  DshRemoteException(code: 'gateway/invocation-unavailable', :final details) => details['endpoint'] == endpoint,
  _ => false,
};

extension OptionalEndpointSupport on DshClient {
  /// Only opt-in features may treat a refusal by the tunnel itself as
  /// absence. The same code inside a Gateway result can be a business error.
  bool isOptionalEndpointAbsent(Object error, String endpoint) =>
      isRemoteEndpointAbsent(error, endpoint) ||
      (carrier.kind == 'remote-relay' &&
          error is DshRemoteException &&
          error.code == 'METHOD_NOT_ALLOWED' &&
          error.details['remote'] == true &&
          error.details['endpoint'] == endpoint);
}
