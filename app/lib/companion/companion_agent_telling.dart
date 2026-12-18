part of 'companion_agent.dart';

/// A line of hers about something the person asked for, said without being spoken to.
/// [note] is what her next reply knows of it.
typedef CompanionTelling = ({String id, String text, String note, String emotion});

/// A window of hers such a line can be said in: her room, or her around the person.
abstract interface class CompanionTellingUi {
  /// Somebody would hear her, and she interrupts nothing.
  bool get canTell;

  /// True once it was really shown.
  Future<bool> tell(CompanionTelling telling);
}

extension CompanionAgentTelling on CompanionAgent {
  CompanionTellingUi? get _teller {
    final visit = _visit;
    if (visit == null || !visit.active || running || visit.preparing || visit.clearing) return null;
    return switch (visit.initiativeUi) {
      final CompanionTellingUi ui when ui.canTell => ui,
      _ => null,
    };
  }

  bool get canTell => _teller != null;

  Future<bool> tell(CompanionTelling telling) async {
    final ui = _teller;
    if (ui == null) return false;
    final visit = _visit!;
    if (!await ui.tell(telling)) return false;
    visit.remember('hive', telling.note);
    final characterId = visit.characterId, now = DateTime.now();
    try {
      // Part of their conversation, like her replies.
      final owner = await visit.openMemory();
      owner.finishChatWrite(() {
        owner.store.submitMessage(
          id: 'hive:${telling.id}',
          sessionId: owner.store.lightSessionId,
          role: 'assistant',
          text: telling.text,
          saidAtUtc: now.toUtc().millisecondsSinceEpoch,
          offsetMinutes: now.timeZoneOffset.inMinutes,
          characterId: characterId,
        );
        owner.changed();
      });
    } on Object catch (error) {
      // It has been said; saying it again would be worse than a gap in the log.
      debugPrint('Companion telling could not be kept (${error.runtimeType})');
    }
    return true;
  }

  /// Who she is, for a line written outside a conversation.
  Future<String> tellingPersona() async {
    final visit = _visit!, ref = visit.ref;
    await ref.read(companionPersonaProvider.notifier).ready;
    final persona = ref.read(companionPersonaProvider);
    return companionPersonaPart(
          custom: persona.custom,
          name: ref.read(companionNameProvider) ?? visit.character.name,
          callMe: persona.callMe,
          whale: companionIsWhale(visit.characterSourceKey, visit.character.name),
        ) +
        (visit.memory?.relationshipContext(visit.characterId) ?? '');
  }
}
