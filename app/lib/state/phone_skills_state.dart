import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_state.dart';
import 'phone_state.dart';

// Until the first list succeeds, deliver each live outcome before that event can refresh the listing.
final _skillOutcomesProvider = Provider<StreamController<PhoneSkillOutcomeEvent>>((ref) {
  final outcomes = StreamController<PhoneSkillOutcomeEvent>.broadcast(sync: true);
  ref.onDispose(outcomes.close);
  return outcomes;
});

/// 手机技能 (docs/design/phone-skills.md §6): the learned skills, the drafts
/// waiting for the person, and the 「从做过的事里学」 switch, as the native side
/// keeps them. A new draft or a promotion / suspension reloads the listing.
class PhoneSkillsController extends AsyncNotifier<PhoneSkillListing> {
  PhoneChannel get _channel => ref.read(phoneChannelProvider);
  Stream<PhoneSkillOutcomeEvent> get outcomes => ref.read(_skillOutcomesProvider).stream;

  @override
  Future<PhoneSkillListing> build() async {
    final owner = ref;
    // Installation can make a previously unreadable skill home available after
    // the initial retries are exhausted. Ordinary engine starts do not reread it.
    owner.watch(localRuntimeProvider.select((s) => s.status.installedVersion));
    final channel = owner.read(phoneChannelProvider);
    final outcomes = owner.read(_skillOutcomesProvider);
    var initialRead = true;
    var changed = false;
    var refreshing = false;
    Future<void> refresh() async {
      if (initialRead || refreshing) {
        changed = true;
        return;
      }
      refreshing = true;
      try {
        // Events received during one read need one more snapshot after it.
        do {
          changed = false;
          await reload();
        } while (changed && owner.mounted);
      } finally {
        refreshing = false;
      }
    }

    StreamSubscription<PhoneSkillEvent> listen() {
      final sub = channel.skillEvents.listen((event) {
        if (event is PhoneSkillOutcomeEvent) outcomes.add(event);
        refresh();
      }, onError: (_) => refresh());
      owner.onDispose(sub.cancel);
      return sub;
    }

    // A registered event source can start before the snapshot. Other hosts first establish that the native channel exists.
    final early = channel.canListenBeforeSkillListing ? listen() : null;
    late final PhoneSkillListing listing;
    try {
      listing = await channel.listSkills();
    } catch (_) {
      // Release the listener now. The original list error starts the retry timer.
      unawaited(early?.cancel());
      rethrow;
    }
    if (!owner.mounted) return listing;
    initialRead = false;
    if (early == null) listen();
    return changed ? channel.listSkills() : listing;
  }

  Future<void> reload() async {
    final owner = ref;
    final channel = owner.read(phoneChannelProvider);
    final next = await AsyncValue.guard(channel.listSkills);
    if (owner.mounted) state = next;
  }

  Future<void> setLearn(bool on) async {
    await _channel.setSkillLearning(on);
    await reload();
  }

  Future<PhoneSkill> importMarkdown(String markdown) => _then(_channel.importSkillMarkdown(markdown));

  Future<PhoneSkill> accept(String draftId, {PhoneSkillSections? edited, String? acceptedFingerprint}) =>
      _then(_channel.acceptSkill(draftId, edited: edited, acceptedFingerprint: acceptedFingerprint), reloadOnChanged: true);

  Future<void> discard(String draftId) => _then(_channel.discardSkill(draftId));

  Future<PhoneSkill> save(
    String name, {
    String? display,
    String? description,
    String? whenToUse,
    PhoneSkillSections? sections,
    Map<String, String>? sectionEdits,
  }) => _then(
    _channel.saveSkill(name, display: display, description: description, whenToUse: whenToUse,
        sections: sections, sectionEdits: sectionEdits),
  );

  Future<PhoneSkill> setEnabled(String name, bool on) => _then(_channel.setSkillEnabled(name, on));

  Future<PhoneSkill> restore(String name, {int? expectedVersion}) =>
      _then(_channel.restoreSkill(name, expectedVersion: expectedVersion));

  Future<PhoneSkill> removeScript(String name) => _then(_channel.removeScript(name));

  Future<PhoneSkill> renameScriptParameter(String name, String parameter, String newName, {SkillWireMap? expectedTarget}) =>
      _then(_channel.renameScriptParameter(name, parameter, newName, expectedTarget: expectedTarget));

  Future<void> delete(String name) => _then(_channel.deleteSkill(name));

  Future<T> _then<T>(Future<T> action, {bool reloadOnChanged = false}) async {
    final owner = ref;
    final T result;
    try {
      result = await action;
    } on PhoneSkillException catch (e) {
      // A guest state mirror can report IO after the authoritative record is committed.
      // Accept can prune an expired draft before reporting a conflict.
      if (owner.mounted && (e.code == 'io' || (reloadOnChanged && e.code == 'changed'))) await reload();
      rethrow;
    }
    if (owner.mounted) await reload();
    return result;
  }
}

/// Kept for the app's life (not auto-disposed): a discard after 「撤销」 times out, a save or a
/// 「恢复」 still finish when the page or chat that started them is gone.
final phoneSkillsProvider = AsyncNotifierProvider<PhoneSkillsController, PhoneSkillListing>(PhoneSkillsController.new);

/// One skill in full (its five sections and history), for the detail page.
final phoneSkillDetailProvider = FutureProvider.autoDispose.family<PhoneSkill, String>((ref, name) {
  // A change made anywhere (accept, restore, an outcome) reloads the listing; follow it.
  ref.watch(phoneSkillsProvider);
  return ref.read(phoneChannelProvider).getSkill(name);
});

/// Installed apps' names and icons, by the packages a skill names (sorted, joined by commas).
final phoneAppInfoProvider = FutureProvider.autoDispose.family<Map<String, ({String label, Uint8List icon})>, String>(
  (ref, packages) => ref.read(phoneChannelProvider).appInfo(packages.isEmpty ? const [] : packages.split(',')),
);

String appInfoKey(Iterable<String> packages) => (packages.toSet().toList()..sort()).join(',');
