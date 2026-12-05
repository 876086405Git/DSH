import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hosts_state.dart';
import 'phone_skills_state.dart';
import 'sessions_state.dart';

/// A notification selects a card only in the current local conversation.
class PhoneSkillDraftTarget {
  PhoneSkillDraftTarget(this.sessionId, this.draftId);
  final String sessionId;
  final String draftId;
}

class PhoneSkillDraftTargetController extends Notifier<PhoneSkillDraftTarget?> {
  @override
  PhoneSkillDraftTarget? build() {
    ref.watch(activeHostProvider);
    ref.watch(currentSessionProvider);
    return null;
  }

  void open(String sessionId, String? id) {
    if (id != null) ref.invalidate(phoneSkillsProvider);
    state = id == null ? null : PhoneSkillDraftTarget(sessionId, id);
  }
}

final phoneSkillDraftTargetProvider =
    NotifierProvider<PhoneSkillDraftTargetController, PhoneSkillDraftTarget?>(PhoneSkillDraftTargetController.new);
