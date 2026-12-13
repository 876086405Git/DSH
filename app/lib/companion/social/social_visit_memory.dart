import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../companion_memory.dart';
import '../companion_roster.dart';
import 'companion_social_roster.dart';

/// A real social-event port, separate from chat, screen and notification input.
/// The memory owner supplies the archive, role and deletion boundary in [capture].
abstract interface class SocialVisitMemory {
  Future<String?> capture({required String? rosterKey});
  bool isCurrent(String scope);

  /// One eligible local excerpt. The controller reads it only with explicit
  /// sharing enabled and redacts it before handing it to the runner.
  Future<String?> recentContext(String scope);

  /// Uses the original scope and an event receipt that survives memory deletion.
  /// False means the captured scope was withdrawn; the caller drops this task.
  Future<bool> remember({required String scope, required String eventId, required DateTime at, required String text});
}

/// Both room modes and social events use the same phone memory owner. Opening
/// stays lazy, including when a persisted visit resumes before a room opens.
final socialVisitMemoryProvider = Provider<SocialVisitMemory?>((ref) => _PhoneVisitMemory(ref));

class _PhoneVisitMemory implements SocialVisitMemory {
  _PhoneVisitMemory(this.ref);
  final Ref ref;
  String? _rootPath;
  String? _observedRoster;
  int? _observedEpoch;

  Future<CompanionMemoryOwner> _open() async {
    final path = _rootPath ??= Directory('${(await getApplicationSupportDirectory()).path}/companion').absolute.path;
    if (!ref.mounted) throw const DshClosedException('Social memory closed');
    final provider = companionMemoryOwnerProvider(path);
    if (ref.read(provider).hasError) ref.invalidate(provider);
    // A read alone cannot keep default retries active while the room is closed.
    final loading = ref.container.listen(provider.future, (_, _) {});
    final removeDispose = ref.onDispose(loading.close);
    try {
      final owner = await loading.read();
      if (!ref.mounted) throw const DshClosedException('Social memory closed');
      return owner;
    } finally {
      removeDispose();
      loading.close();
    }
  }

  Future<String?> _roster() async {
    final key = await currentSocialRosterOwner();
    if (!ref.mounted) throw const DshClosedException('Social memory closed');
    _observedRoster = key;
    _observedEpoch = ref.read(socialRosterChangeProvider);
    return key;
  }

  CompanionMemoryOwner? _loadedOwner() {
    final path = _rootPath;
    if (!ref.mounted || path == null) return null;
    final state = ref.read(companionMemoryOwnerProvider(path));
    // A refreshing AsyncData can still contain its disposed owner's value.
    return state.isLoading || state.hasError ? null : state.asData?.value;
  }

  void _checkOwner(CompanionMemoryOwner owner) {
    if (!identical(_loadedOwner(), owner)) {
      throw const DshClosedException('Social memory owner replaced');
    }
  }

  @override
  Future<String?> capture({required String? rosterKey}) async {
    final source = _sourceKey(rosterKey);
    if (source == null || await _roster() != rosterKey) return null;
    final owner = await _open();
    if (await _roster() != rosterKey) return null;
    _checkOwner(owner);
    final character = owner.store.ensureCompanionCharacter(sourceKey: source)['id']! as String;
    final archive = owner.store.archive;
    return jsonEncode([1, archive['id'], archive['control_revision'], character, rosterKey]);
  }

  bool _matches(_MemoryScope scope, CompanionMemoryOwner owner) {
    if (_observedRoster != scope.roster || _observedEpoch != ref.read(socialRosterChangeProvider)) return false;
    final archive = owner.store.archive;
    return archive['id'] == scope.archive &&
        archive['control_revision'] == scope.control &&
        owner.store.companionCharacter(scope.character)?['source_key'] == _sourceKey(scope.roster);
  }

  @override
  bool isCurrent(String scope) {
    final captured = _MemoryScope.read(scope);
    if (!ref.mounted || captured == null) return false;
    // A rebuilt or unopened owner is unknown. Async operations below open it
    // before deciding whether the original permission has been withdrawn.
    final owner = _loadedOwner();
    return owner != null && _matches(captured, owner);
  }

  @override
  Future<String?> recentContext(String scope) async {
    final captured = _MemoryScope.read(scope);
    if (captured == null) return null;
    final owner = await _open();
    if (await _roster() != captured.roster) return null;
    _checkOwner(owner);
    if (!_matches(captured, owner)) return null;
    // No peer wording is treated as an explicit invitation to a private topic.
    // A past visit's record opens with fixed headings, not a moment of their own.
    final candidates = [
      for (final card in owner.store.memoryRetrievalCandidates(characterId: captured.character))
        if ((card['source'] as Map?)?['kind'] != 'social_visit') card,
    ]..sort((a, b) {
        final order = (b['source_at_ms']! as int).compareTo(a['source_at_ms']! as int);
        return order != 0 ? order : (a['id']! as String).compareTo(b['id']! as String);
      });
    return candidates.isEmpty ? null : candidates.first['text']! as String;
  }

  @override
  Future<bool> remember({
    required String scope,
    required String eventId,
    required DateTime at,
    required String text,
  }) async {
    final captured = _MemoryScope.read(scope);
    if (captured == null) return false;
    final owner = await _open();
    if (await _roster() != captured.roster) return false;
    _checkOwner(owner);
    if (!_matches(captured, owner)) return false;
    final revision = owner.store.archive['memory_revision'];
    try {
      owner.store.rememberSocialVisit(
        eventId: eventId,
        characterId: captured.character,
        text: text,
        observedAtMs: at.millisecondsSinceEpoch,
        expectedArchiveId: captured.archive,
        expectedControlRevision: captured.control,
      );
    } on DshRemoteException catch (error) {
      if (error.code == 'companion/conflict') return false;
      rethrow;
    }
    if (owner.store.archive['memory_revision'] != revision) owner.changed();
    return true;
  }
}

String? _sourceKey(String? roster) {
  if (roster == null) return null;
  try {
    final value = jsonDecode(roster);
    if (value is List && value.length == 2 && value[0] is int && value[0] >= 0 && value[1] is String) {
      final key = value[1] as String;
      if (key.isNotEmpty && key.trim() == key && key.length <= 4096 && !key.contains('\u0000')) return key;
    }
  } on FormatException {
    // A captured local scope never takes identity from untrusted visit text.
  }
  return null;
}

class _MemoryScope {
  const _MemoryScope(this.archive, this.control, this.character, this.roster);
  final String archive;
  final int control;
  final String character;
  final String roster;

  static _MemoryScope? read(String raw) {
    try {
      final value = jsonDecode(raw);
      if (value is List &&
          value.length == 5 &&
          value[0] == 1 &&
          value[1] is String &&
          value[1].isNotEmpty &&
          value[2] is int &&
          value[2] >= 0 &&
          value[3] is String &&
          value[3].isNotEmpty &&
          value[4] is String &&
          _sourceKey(value[4] as String) != null) {
        return _MemoryScope(value[1] as String, value[2] as int, value[3] as String, value[4] as String);
      }
    } on FormatException {
      // Old or malformed local scopes are not recaptured with fresh permission.
    }
    return null;
  }
}
