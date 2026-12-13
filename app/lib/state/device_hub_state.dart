// Devices signed in to the active host (DSH 0.3 `deviceHub/*`).

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'read_list_identity.dart';

/// The active host's signed-in devices; null when nothing live is connected,
/// the host predates the device hub, or a remote tunnel does not carry it.
/// The entry and its page hide on null.
final deviceHubProvider = FutureProvider.autoDispose<DeviceHubList?>((ref) async {
  final client = ref.watch(readListLiveConnectionProvider)?.client;
  if (client == null) return null;
  return client.listDevices();
});
