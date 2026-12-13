// Bringing DeepSeek conversations into a workspace as work sessions (DSH 0.3
// `deepseekChatImport`). The tavern has its own import for role-play chats.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'read_list_identity.dart';

/// What the active host accepts; null when it has no DeepSeek import or the
/// connection can't stream it (a remote tunnel). The entry hides on null.
final deepSeekImportLimitsProvider = FutureProvider.autoDispose<DeepSeekImportLimits?>((ref) async {
  final client = ref.watch(readListLiveConnectionProvider)?.client;
  if (client == null) return null;
  try {
    return await client.deepSeekImportLimits();
  } catch (_) {
    return null;
  }
});
