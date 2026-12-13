// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// parseGatewayRoute / isGatewayOrigin, ds-harness-remote 7487b22b.
part of 'server_api.dart';

/// Apply the same canonical origin check to discovery and cold-start cache hits.
Uri? gatewayOrigin(Uri server, Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty || uri.port == 0 || uri.port > 65535) return null;
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && value == server.origin)) return null;
  return uri.origin == value && !uri.host.contains('%') ? uri : null;
}

Uri _parseHostGateway(Uri server, Object? body) {
  const invalid = RemoteApiException('INVALID_MESSAGE', 'The Server returned an invalid Host gateway.');
  final route = asMap(body);
  if (route == null || (route['lane'] != 'standard' && route['lane'] != 'pro')) throw invalid;
  final standard = route['lane'] == 'standard';
  final api = route['apiBaseUrl'];
  if (route.containsKey('gatewayId')) {
    final id = route['gatewayId'];
    if (!standard || id is! String || id.trim().isEmpty) throw invalid;
  } else if (standard &&
      !route.containsKey('deviceWsUrl') &&
      (!route.containsKey('apiBaseUrl') || api == server.origin)) {
    return server; // Only a legacy, same-origin standard route can omit the WS endpoint.
  }

  // Only the authenticated endpoint pair chooses the origin, never the ID or lane.
  final origin = gatewayOrigin(server, api);
  if (origin == null || route['deviceWsUrl'] != controlSocketUrl(origin).toString()) throw invalid;
  return origin;
}
