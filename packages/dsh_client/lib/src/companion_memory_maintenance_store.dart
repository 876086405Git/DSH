part of 'companion_memory_store.dart';

// A write after this receipt and before the attempted retry can replace a card
// or a topic control. A write after the failure cannot undo a completed retry.
const _unreplacedAgentCall = '''
  NOT EXISTS (
    SELECT 1 FROM memory_agent_calls later
    WHERE later.state='applied' AND later.before_control_revision!=later.after_control_revision
      AND later.after_control_revision>c.after_control_revision AND later.after_control_revision<=:through
      AND (later.target_id=c.target_id OR EXISTS (
        SELECT value FROM json_each(later.changed_cards) INTERSECT SELECT value FROM json_each(c.changed_cards)
      ))
  )
''';

typedef _ExtractionWritePosition = ({String shownCards, String omittedTargets, int controlRevision, String? topicMode});

// The query already fixes phone conversation, character and immediate order.
// Capture the host session name in source IDs; a later extraction route proves none of
// it. Use the same 30-minute recent-event window, measured between the sources.
String? _screenSourceHost(String id, String prefix) {
  final end = id.lastIndexOf(':');
  return id.startsWith(prefix) && end >= prefix.length && end < id.length - 1
      ? id.substring(prefix.length, end)
      : null;
}

bool _sameScreenReplyContext(MemoryRow user, MemoryRow screen) {
  final userHost = _screenSourceHost(user['id']! as String, 'user:');
  final age = (user['said_at_utc']! as int) - (screen['said_at_utc']! as int);
  return userHost != null &&
      userHost == _screenSourceHost(screen['id']! as String, 'screen:') &&
      age >= 0 &&
      age <= const Duration(minutes: 30).inMilliseconds;
}

extension CompanionMemoryMaintenanceStore on CompanionMemoryStore {
  /// Read-only timestamps (`created_at_ms`) of sent/active organize claims newer than [sinceMs],
  /// so cooldown unlock tracking matches [nextAgentMaintenance] even across app restarts.
  List<int> activeOrganizeClaimCreatedAtMs(int sinceMs) => [
    for (final row in _db.select(
      "SELECT created_at_ms FROM memory_agent_maintenance_claims WHERE kind='organize' AND state!='not_sent' AND created_at_ms>?",
      [sinceMs],
    ))
      if (row['created_at_ms'] case final int ts) ts,
  ];

  bool _screenSourcesShareHost(MemoryRow screen, Iterable<String> ids) {
    final id = screen['id'] as String;
    final hosts = _db.select('''
      SELECT host_key, MAX(message_id=?) AS has_screen FROM memory_message_hosts
      WHERE message_id IN (SELECT value FROM json_each(?)) GROUP BY host_key LIMIT 2
    ''', [id, jsonEncode(ids.toList())]);
    if (hosts.length != 1) return hosts.isEmpty;
    if (hosts.single['has_screen'] == 1) return true;
    // v20 captured exact screen sources in phone preferences. Only this
    // screen's own record can distinguish two hosts with the same room name.
    final session = _screenSourceHost(id, 'screen:');
    if (session == null || session.isEmpty) return true;
    final old = _legacyScreenHost?.call(archive['id'] as String, screen['character_id'] as String?, session, id);
    return old == null || old == hosts.single['host_key'];
  }

  /// A recent adjacent user reply is an observable response signal, not a
  /// semantic claim that every older screen line was answered. Use the same
  /// captured host identity and 30-minute window as maintenance pairing.
  bool screenMessageAnswered(String id) {
    final screen = _db.select('''
      SELECT * FROM memory_messages WHERE id=? AND role='assistant' AND scope='real'
        AND substr(id,1,7)='screen:' AND first_seq>? AND companion_screen_has_text(text)
    ''', [id, archive['history_after_seq']]);
    if (screen.isEmpty) return false;
    final row = screen.single;
    final next = _db.select('''
      SELECT m.* FROM memory_messages m WHERE m.session_id=? AND m.character_id IS ? AND m.scope='real'
        AND m.first_seq>? AND $_conversationText ORDER BY m.first_seq ASC LIMIT 1
    ''', [row['session_id'], row['character_id'], row['first_seq']]);
    return next.isNotEmpty && next.single['role'] == 'user' &&
        _sameScreenReplyContext(Map<String, Object?>.from(next.single), Map<String, Object?>.from(row)) &&
        _screenSourcesShareHost(row, [id, next.single['id'] as String]);
  }

  /// A parent is an actual queue/day opportunity, not a fabricated user row.
  /// Its child contexts keep private roles separate and share one write budget.
  MemoryRow? nextAgentMaintenance({
    required String kind,
    int? offsetMinutes,
    required int Function(String) estimateTokens,
    bool forceTail = false,
    int Function(MemoryRow context)? estimateContextTokens,
  }) {
    if (!const ['extract', 'organize'].contains(kind) || (offsetMinutes != null && offsetMinutes.abs() > 1440)) {
      throw ArgumentError('Invalid maintenance opportunity');
    }
    final pendingEarlier = _pendingEarlierPhoneScreens?.call() ?? const <String>{};
    final probe = _originalRecoveryFailure != null
        ? _TranscriptProbe.pending : _probeTranscriptOriginal(pendingEarlierScreenIds: pendingEarlier);
    // Maintenance also settles confirmed usage while a screen still belongs
    // to its display callback. Probe the journal without waiting for a writer.
    _pollingRecoveryJournal = true;
    try {
      if (_maintenanceRecoveryLocked) _retryMaintenanceUsage();
      _retryDeferredScreenUsage(recoverOriginals: probe.needsReplay, observedOriginal: probe == _TranscriptProbe.pending,
          pendingEarlierScreenIds: pendingEarlier);
      if (_originalRecoveryFailure != null) return null;
    } finally {
      _pollingRecoveryJournal = false;
    }
    MemoryRow context(
      List<MemoryRow> sources,
      List<MemoryRow> cards,
      String? character, {
      String? localDay,
      String? zoneId,
      bool checked = false,
    }) => _planAgentMaintenanceContext(
      kind: kind,
      characterId: character,
      localDay: localDay,
      zoneId: zoneId,
      sources: sources,
      cards: cards,
      checked: checked,
      estimateTokens: estimateTokens,
      estimateContextTokens: estimateContextTokens,
    );
    int size(List<MemoryRow> sources, List<MemoryRow> cards, {String? localDay, String? zoneId}) {
      final scopes = <String?>{
        if (kind == 'organize') null,
        for (final source in sources) source['character_id'] as String?,
      };
      var maximum = 0;
      for (final character in scopes) {
        maximum = math.max(
          maximum,
          _agentContextTokens(
            context(sources, cards, character, localDay: localDay, zoneId: zoneId),
            estimateTokens,
            estimateContextTokens,
          ),
        );
      }
      return maximum;
    }

    final existing = _db.select(
      "SELECT * FROM memory_agent_maintenance_claims WHERE kind=? AND state='claimed' ORDER BY created_at_ms",
      [kind],
    );
    for (final claim in existing) {
      if (_agentParentCurrent(claim)) return _agentClaimView(claim);
      _transaction(() {
        for (final turn in _db.select('SELECT * FROM memory_agent_turns WHERE claim_id=? AND closed=0', [
          claim['id'],
        ])) {
          if (kind == 'organize' && _agentMaintenanceEffectPossible(turn)) {
            _markAgentOrganizeExamined(turn);
          }
        }
        _db.execute("UPDATE memory_agent_maintenance_claims SET state='interrupted' WHERE id=?", [claim['id']]);
        _db.execute('UPDATE memory_agent_turns SET closed=1 WHERE claim_id=?', [claim['id']]);
        if (kind == 'extract') _dropBatch(claim['id'] as String);
      });
    }
    // A body whose definitions alone do not fit is not a long user message.
    // Keep that pending input untouched and do not allocate a maintenance claim.
    if (kind == 'extract') {
      for (final row in _db.select('''
        SELECT DISTINCT m.character_id FROM memory_events e JOIN memory_messages m
          ON m.id=e.message_id AND m.source_rev=e.source_rev AND m.event_seq=e.seq
        WHERE e.state='pending'
      ''')) {
        if (_agentContextTokens(
              context(const [], const [], row['character_id'] as String?),
              estimateTokens,
              estimateContextTokens,
            ) >
            memoryBatchInputTokens) {
          return null;
        }
      }
    }
    // Keep the original queue/readiness/whole-source selection. Only its size
    // callback changes to the complete body that the actual scoped lane sends.
    final batch = kind == 'extract'
        ? _nextBatch(
            forceTail: forceTail,
            estimateTokens: estimateTokens,
            estimateInputTokens: (sources, cards) => size(sources, cards),
          )
        : null;
    if (kind == 'extract' && batch == null) return null;
    return _transaction(() {
      final at = _checkedNow();
      final meta = archive;
      if (kind == 'organize') {
        final retry = _resumeInterruptedOrganize(meta, at, estimateTokens, estimateContextTokens);
        if (retry != null) return retry;
      }
      final String id;
      final String? localDay;
      final String? zoneId;
      final sources = <MemoryRow>[];
      final examinedSources = <String, Map<String, int>>{};
      final contextOwners = <String, String>{};
      if (batch != null) {
        if (!isBatchCurrent(batch)) return null;
        id = batch.id;
        localDay = null;
        zoneId = null;
        sources.addAll(batch.sources);
        final queued = {for (final source in batch.sources) source['id']};
        void acceptContext(Iterable<MemoryRow> rows, String owner) {
          for (final row in rows) {
            final id = row['id'] as String;
            if (!queued.contains(id)) contextOwners.putIfAbsent(id, () => owner);
          }
        }
        if (screenMemoryEnabled) {
          // Start with the last selected user so one episode is priced whole,
          // not accepted as a shorter prefix before a later reply exceeds it.
          final users = batch.sources
              .where((source) => source['role'] == 'user' && source['character_id'] != null)
              .toList()
            ..sort((a, b) => (b['first_seq'] as int).compareTo(a['first_seq'] as int));
          // Reuse adjacent rows, including misses, only while building this claim.
          final adjacentRows = <(String, bool), MemoryRow?>{};
          final examined = <String>{};
          for (final user in users) {
            if (examined.contains(user['id'])) continue;
            final episode = _screenConversation(user, meta['history_after_seq'] as int, adjacentRows);
            if (episode.isEmpty) continue;
            final candidate = {
              for (final source in [...sources, ...episode]) source['id']: source,
            }.values.toList()
              ..sort((a, b) => (a['first_seq'] as int).compareTo(b['first_seq'] as int));
            if (size(candidate, const []) <= memoryBatchInputTokens) {
              examined.addAll(episode.where((source) => source['role'] == 'user').map((source) => source['id'] as String));
              acceptContext(episode, user['id'] as String);
              sources
                ..clear()
                ..addAll(candidate);
            }
          }
        }
        // The prior reply is optional context, never an invented question.
        // Its whole body and actual display ticket must fit the same request.
        for (final user in batch.sources) {
          if (user['role'] != 'user' || user['character_id'] == null) continue;
          final prior = _db.select(
            '''
            SELECT m.*,e.reason AS extraction_reason FROM memory_affinity_presentations p
            JOIN memory_messages m ON m.id=p.assistant_source_id JOIN memory_events e ON e.seq=m.event_seq
            WHERE p.character_id=? AND m.character_id=? AND m.session_id=?
              AND m.scope='real' AND m.role='assistant' AND m.first_seq>? AND m.first_seq<?
              AND $_conversationText AND (p.answer_from_seq<=? OR (p.answer_from_seq IS NULL AND p.presented_at_ms<=?))
              ORDER BY m.first_seq DESC LIMIT 1
          ''',
            [
              user['character_id'],
              user['character_id'],
              user['session_id'],
              meta['history_after_seq'],
              user['first_seq'],
              user['first_seq'],
              user['said_at_utc'],
            ],
          );
          if (prior.isEmpty || sources.any((source) => source['id'] == prior.single['id'])) continue;
          final presented = Map<String, Object?>.from(prior.single);
          final candidate = [...sources, presented]
            ..sort((a, b) => (a['first_seq'] as int).compareTo(b['first_seq'] as int));
          if (size(candidate, const []) <= memoryBatchInputTokens) {
            acceptContext([presented], user['id'] as String);
            sources
              ..clear()
              ..addAll(candidate);
          }
        }
      } else {
        // A changed timezone cannot buy a second daily model opportunity.
        final expired = _expiredFutureOrganizeReceipts(at);
        if (_db.select(
          "SELECT id FROM memory_agent_maintenance_claims WHERE kind='organize' AND state!='not_sent' AND created_at_ms>?",
          [at - Duration.millisecondsPerDay],
        ).any((row) => expired.isEmpty || !expired.contains('claim:${row['id']}'))) {
          return null;
        }
        // Route discovery may cross an offset change. Use the offset of the claim instant.
        final local = offsetMinutes == null
            ? DateTime.fromMillisecondsSinceEpoch(at)
            : DateTime.fromMillisecondsSinceEpoch(at + offsetMinutes * 60000, isUtc: true);
        zoneId = 'offset:${offsetMinutes ?? local.timeZoneOffset.inMinutes}';
        final today = DateTime.utc(local.year, local.month, local.day);
        localDay = today.subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
        if (_db.select(
          "SELECT 1 FROM memory_agent_maintenance_claims WHERE kind='organize' AND state!='not_sent' AND local_day=?",
          [localDay],
        ).isNotEmpty) {
          return null;
        }
        if (_agentContextTokens(
              context(const [], const [], null, localDay: localDay, zoneId: zoneId, checked: true),
              estimateTokens,
              estimateContextTokens,
            ) >
            memoryBatchInputTokens) {
          return null;
        }
        // Compare local calendar coordinates with each original source's
        // stored offset; today's offset may have changed at a DST boundary.
        final end = today.millisecondsSinceEpoch;
        for (final row in _db.select(
          '''
          SELECT m.*,e.reason AS extraction_reason FROM memory_messages m
          JOIN memory_events e ON e.seq=m.event_seq WHERE m.scope='real' AND m.first_seq>? AND $_conversationText
            AND m.said_at_utc+m.offset_minutes*60000>=?
            AND m.said_at_utc+m.offset_minutes*60000<? ORDER BY m.first_seq DESC
        ''',
          [meta['history_after_seq'], end - 86400000, end],
        )) {
          if (row['role'] == 'assistant' && row['character_id'] == null && !isCompanionScreenMemorySource(row)) continue;
          final candidate = [...sources, Map<String, Object?>.from(row)]
            ..sort((a, b) => (a['first_seq'] as int).compareTo(b['first_seq'] as int));
          if (size(candidate, const [], localDay: localDay, zoneId: zoneId) <=
              memoryBatchInputTokens) {
            sources
              ..clear()
              ..addAll(candidate);
          }
        }
        // No source of yesterday, every card checked, and no private role a
        // parent left unserved still has a current captured source that no
        // parent serving that role examined: no scope can have work. Skip the
        // whole history and domain read that an idle tick would repeat.
        if (sources.isEmpty &&
            _db
                .select("SELECT 1 FROM memory_cards WHERE status!='withdrawn' AND maintenance_row_rev!=row_rev LIMIT 1")
                .isEmpty &&
            _db
                .select(
                  '''
              SELECT 1 FROM memory_agent_maintenance_claims p, json_each(p.scope_characters) r,
                json_each(p.source_revisions) s JOIN memory_messages m ON m.id=s.key AND m.source_rev=s.value
              WHERE p.kind='organize' AND p.archive_id=?1 AND p.state!='not_sent' AND EXISTS(
                  SELECT value FROM json_each(p.scope_characters) WHERE type='text'
                  EXCEPT SELECT value FROM json_each(p.completed_scopes)
                )
                AND r.type='text' AND NOT EXISTS(SELECT 1 FROM json_each(p.completed_scopes) c WHERE c.value=r.value)
                AND m.scope='real' AND m.first_seq>?2 AND m.character_id=r.value AND NOT EXISTS(
                  SELECT 1 FROM memory_agent_maintenance_claims q, json_each(q.completed_scopes) c,
                    json_each(q.source_revisions) qs
                  WHERE q.kind='organize' AND q.archive_id=?1 AND q.state!='not_sent' AND c.value=r.value
                    AND qs.key=s.key AND qs.value=s.value
                )
              LIMIT 1
            ''',
                  [meta['id'], meta['history_after_seq']],
                )
                .isEmpty) {
          return null;
        }
        // These are the original captured IDs/revisions, not another queue or
        // a replay of a closed turn. A served scope consumes only its sources.
        final history = _db.select(
          "SELECT * FROM memory_agent_maintenance_claims WHERE kind='organize' AND archive_id=? "
          "AND state!='not_sent' ORDER BY created_at_ms,id",
          [meta['id']],
        );
        for (final prior in history) {
          final revisions = _agentRevisions(prior['source_revisions'] as String);
          for (final scope in _agentIds(prior['completed_scopes'] as String)) {
            final seen = examinedSources.putIfAbsent(scope, () => <String, int>{});
            for (final source in _agentMaintenanceSources(prior, scope.isEmpty ? null : scope)) {
              final sourceId = source['id'] as String;
              seen[sourceId] = math.max(seen[sourceId] ?? 0, revisions[sourceId]!);
            }
          }
        }
        // A three-card parent may finish before reaching another role. Keep
        // that role's still-current captured input, without giving its old day
        // to the shared diary scope or resending an already served revision.
        for (final prior in history) {
          final completed = _agentIds(prior['completed_scopes'] as String);
          for (final scope in (jsonDecode(prior['scope_characters'] as String) as List).cast<String?>()) {
            if (scope == null || completed.contains(scope)) continue;
            for (final source in _agentMaintenanceSources(prior, scope)) {
              if (examinedSources[scope]?[source['id']] == source['source_rev'] ||
                  sources.any((row) => row['id'] == source['id'])) {
                continue;
              }
              final candidate = [...sources, source]
                ..sort((a, b) => (a['first_seq'] as int).compareTo(b['first_seq'] as int));
              if (size(candidate, const [], localDay: localDay, zoneId: zoneId) <=
                  memoryBatchInputTokens) {
                sources
                  ..clear()
                  ..addAll(candidate);
              }
            }
          }
        }
        id = _createId();
      }
      if (_db.select('SELECT 1 FROM memory_agent_maintenance_claims WHERE id=?', [id]).isNotEmpty) return null;
      final possibleCharacters = <String?>{};
      if (kind == 'organize') possibleCharacters.add(null);
      if (kind == 'extract') {
        for (final source in sources) {
          possibleCharacters.add(source['character_id'] as String?);
        }
      }
      if (kind == 'organize') {
        for (final row in _db.select('''
          SELECT c.id,COALESCE(MAX(p.created_at_ms),0) AS examined
          FROM memory_characters c LEFT JOIN memory_agent_turns t ON t.character_id=c.id AND t.closed=1
          LEFT JOIN memory_agent_maintenance_claims p ON p.id=t.claim_id AND p.kind='organize'
          WHERE EXISTS(SELECT 1 FROM memory_messages m WHERE m.character_id=c.id AND m.scope='real')
            OR EXISTS(SELECT 1 FROM memory_cards m WHERE m.character_id=c.id AND m.status!='withdrawn')
          GROUP BY c.id ORDER BY examined,c.first_seen_at_ms,c.id
        ''')) {
          possibleCharacters.add(row['id'] as String);
        }
      }
      final characters = <String?>{};
      final selectedCards = <String, int>{};
      final scopedCards = <String, Map<String, int>>{};
      final scopedPresentations = <String, List<String>>{};
      for (final character in possibleCharacters) {
        final selected = <MemoryRow>[];
        for (final card in _memoryDomainCards(character)) {
          if (card['collection'] == 'recent' ||
              (kind == 'organize' ? !isMemoryContextEligible(card, nowMs: at) : card['status'] == 'withdrawn') ||
              !_memoryReferencesCurrent(card['id'] as String)) {
            continue;
          }
          final candidate = context(
            sources,
            [...selected, card],
            character,
            localDay: localDay,
            zoneId: zoneId,
            checked: true,
          );
          if (_agentContextTokens(candidate, estimateTokens, estimateContextTokens) > memoryBatchInputTokens) continue;
          selected.add(card);
        }
        final selectedContext = context(
          sources,
          selected,
          character,
          localDay: localDay,
          zoneId: zoneId,
          checked: true,
        );
        if (kind == 'organize') {
          final sourceWork = (selectedContext['sources'] as List<MemoryRow>).any(
            (source) => examinedSources[character ?? '']?[source['id']] != source['source_rev'],
          );
          final cardWork = selected.any(
            (card) => card['character_id'] == character && card['maintenance_row_rev'] != card['row_rev'],
          );
          if (!sourceWork && !cardWork) continue;
        }
        characters.add(character);
        for (final card in selected) {
          selectedCards[card['id'] as String] = card['row_rev'] as int;
        }
        scopedCards[character ?? ''] = {for (final card in selected) card['id'] as String: card['row_rev'] as int};
        scopedPresentations[character ?? ''] = [
          for (final ticket in selectedContext['presentations'] as List<MemoryRow>) ticket['id'] as String,
        ];
      }
      if (characters.isEmpty) return null;
      _db.execute(
        '''
        INSERT INTO memory_agent_maintenance_claims(
          id,kind,archive_id,control_revision,memory_revision,source_revisions,event_sequences,card_revisions,
          scope_card_revisions,scope_presentations,scope_characters,completed_scopes,changed_cards,local_day,zone_id,created_at_ms,state)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,'[]','[]',?,?,?,'claimed')
      ''',
        [
          id,
          kind,
          meta['id'],
          meta['control_revision'],
          meta['memory_revision'],
          _canonicalJson({for (final row in sources) row['id'] as String: row['source_rev']}),
          _canonicalJson({
            for (final row in batch?.sources ?? const <MemoryRow>[]) row['id'] as String: row['event_seq'],
          }),
          _canonicalJson(selectedCards),
          _canonicalJson(scopedCards),
          _canonicalJson(scopedPresentations),
          jsonEncode(characters.toList()),
          localDay,
          zoneId,
          at,
        ],
      );
      if (kind == 'organize') {
        _db.execute('INSERT INTO memory_organize_quota_wait(claim_id) VALUES(?)', [id]);
      }
      if (contextOwners.isNotEmpty) {
        _db.execute('INSERT INTO memory_agent_extraction_context(claim_id,owners) VALUES(?,?)', [id, _canonicalJson(contextOwners)]);
      }
      return _agentClaimView(_agentClaim(id));
    });
  }

  List<MemoryRow> _screenConversation(
    MemoryRow user,
    int cutoff,
    Map<(String, bool), MemoryRow?> adjacentRows,
  ) {
    final host = _screenSourceHost(user['id']! as String, 'user:');
    if (host == null || (user['first_seq'] as int) <= cutoff) return const [];
    MemoryRow? adjacent(MemoryRow source, {bool after = false}) {
      final key = (source['id']! as String, after);
      if (adjacentRows.containsKey(key)) return adjacentRows[key];
      final rows = _db.select(
        '''
        SELECT m.*,e.reason AS extraction_reason FROM memory_messages m
        JOIN memory_events e ON e.seq=m.event_seq
        WHERE m.session_id=? AND m.character_id=? AND m.scope='real' AND m.first_seq>?
          AND m.first_seq${after ? '>' : '<'}? AND $_conversationText ORDER BY m.first_seq ${after ? 'ASC' : 'DESC'} LIMIT 1
        ''',
        [user['session_id'], user['character_id'], cutoff, source['first_seq']],
      );
      return adjacentRows[key] = rows.isEmpty ? null : Map<String, Object?>.from(rows.single);
    }

    bool recent(MemoryRow first, MemoryRow last) {
      final gap = (last['said_at_utc'] as int) - (first['said_at_utc'] as int);
      return gap >= 0 && gap <= const Duration(minutes: 30).inMilliseconds;
    }

    bool available(MemoryRow source) =>
        source['extraction_reason'] != 'history_cutoff' && source['extraction_reason'] != 'screen_memory_disabled';

    // Every reachable episode starts at the latest screen line before this
    // user. Check its immediate reply before walking an ordinary conversation.
    final screen = _db.select('''
      SELECT m.id,m.first_seq,m.said_at_utc,e.reason AS extraction_reason FROM memory_messages m
      JOIN memory_events e ON e.seq=m.event_seq
      WHERE m.session_id=? AND m.character_id=? AND m.scope='real' AND m.role='assistant'
        AND m.first_seq>? AND m.first_seq<? AND substr(m.id,1,7)='screen:' AND companion_screen_has_text(m.text)
      ORDER BY m.first_seq DESC LIMIT 1
    ''', [user['session_id'], user['character_id'], cutoff, user['first_seq']]).firstOrNull;
    if (screen == null || !available(screen) || _screenSourceHost(screen['id']! as String, 'screen:') != host) {
      return const [];
    }
    final first = adjacent(screen, after: true);
    if (first == null || first['role'] != 'user' || !available(first) || !_sameScreenReplyContext(first, screen)) {
      return const [];
    }

    final reversed = <MemoryRow>[user];
    final replies = <MemoryRow>[];
    var cursor = user;
    while (true) {
      final prior = adjacent(cursor);
      if (prior == null || !available(prior) || !recent(prior, cursor)) return const [];
      if (isCompanionScreenMemorySource(prior)) {
        // The first response is still immediately after the spoken screen line.
        if (replies.isNotEmpty || cursor['role'] != 'user' || !_sameScreenReplyContext(cursor, prior)) {
          return const [];
        }
        reversed.add(prior);
        break;
      }
      if (prior['role'] == 'user') {
        if (_screenSourceHost(prior['id']! as String, 'user:') != host ||
            replies.any((reply) => !(reply['id']! as String).startsWith('reply:${prior['id']}:'))) {
          return const [];
        }
        replies.clear();
      } else {
        if (!(prior['id']! as String).startsWith('reply:user:')) return const [];
        replies.add(prior);
      }
      reversed.add(prior);
      cursor = prior;
    }
    final sources = reversed.reversed.toList();
    cursor = user;
    while (true) {
      final reply = adjacent(cursor, after: true);
      if (reply == null ||
          reply['role'] != 'assistant' ||
          !(reply['id']! as String).startsWith('reply:${user['id']}:') ||
          !available(reply) ||
          !recent(cursor, reply)) {
        break;
      }
      sources.add(reply);
      cursor = reply;
    }
    return _screenSourcesShareHost(sources.first, sources.map((row) => row['id'] as String)) ? sources : const [];
  }

  int _agentContextTokens(
    MemoryRow context,
    int Function(String) estimateTokens,
    int Function(MemoryRow)? estimateContextTokens,
  ) {
    final value = estimateContextTokens?.call(context) ?? estimateTokens(jsonEncode(context));
    if (value < 0) throw ArgumentError('Negative maintenance token estimate');
    return value;
  }

  MemoryRow _planAgentMaintenanceContext({
    required String kind,
    required String? characterId,
    required String? localDay,
    required String? zoneId,
    required List<MemoryRow> sources,
    required List<MemoryRow> cards,
    required int Function(String) estimateTokens,
    required int Function(MemoryRow)? estimateContextTokens,
    bool checked = false,
  }) {
    final scopedSources = _agentSourcesForScope(sources, characterId, kind, localDay: localDay);
    // [checked]: the claim's own selection, already taken from this scope's
    // domain in its order and filtered the same way, in this transaction.
    // Reading the domain again per tried card made one selection O(cards²).
    List<MemoryRow> current() {
      final revisions = {for (final card in cards) card['id']: card['row_rev']};
      return [
        for (final card in _memoryDomainCards(characterId))
          if (card['collection'] != 'recent' &&
              revisions[card['id']] == card['row_rev'] &&
              card['status'] != 'withdrawn' &&
              _memoryReferencesCurrent(card['id'] as String))
            card,
      ];
    }

    // No cards to match: the domain read could only come back empty.
    final selected = checked || cards.isEmpty ? cards : current();
    final context = _agentContext(characterId, localDay, zoneId, scopedSources, selected, const []);
    if (_agentContextTokens(context, estimateTokens, estimateContextTokens) > memoryBatchInputTokens) return context;
    final tickets = <MemoryRow>[];
    // Presentation metadata is optional, selected newest first and then sent
    // chronologically. Save only its real IDs so begin sees this exact selection.
    for (final ticket in _agentPresentationCandidates(scopedSources, characterId).reversed) {
      final candidate = [...tickets, ticket]
        ..sort((a, b) => (a['presented_at_ms'] as int).compareTo(b['presented_at_ms'] as int));
      final withTicket = {...context, 'presentations': candidate};
      if (_agentContextTokens(withTicket, estimateTokens, estimateContextTokens) <= memoryBatchInputTokens) {
        tickets
          ..clear()
          ..addAll(candidate);
      }
    }
    return {...context, 'presentations': tickets};
  }

  MemoryRow _agentContext(
    String? characterId,
    String? localDay,
    String? zoneId,
    List<MemoryRow> sources,
    List<MemoryRow> cards,
    List<MemoryRow> presentations,
  ) {
    final cutoff = archive['history_after_seq'] as int;
    return {
      'character_id': characterId,
      'local_day': localDay,
      'zone_id': zoneId,
      'processed_at_utc': DateTime.fromMillisecondsSinceEpoch(_checkedNow(), isUtc: true).toIso8601String(),
      'source_coverage': 'selected_original_messages',
      'sources': [for (final source in sources) Map<String, Object?>.from(source)..remove('quote_parts')],
      'cards': [
        for (final card in cards)
          {
            ...card,
            // Independent facts keep their full local proofs. A model input
            // may only see complete AND groups beyond the current cutoff;
            // other legal OR groups, including our_story assistant proofs,
            // remain intact. This projection never changes stored evidence.
            'evidence': [
              for (final group in _supportGroups(card).values)
                if (group.every((proof) => (proof['first_seq'] as int) > cutoff)) ...group,
            ],
          },
      ],
      'presentations': presentations,
    };
  }

  MemoryRow beginAgentMaintenance({required String kind, required String claimId, String? characterId}) =>
      _transaction(() {
        _checkMemoryCharacter(characterId);
        final claim = _agentClaim(claimId);
        if (claim['kind'] != kind ||
            !_agentParentCurrent(claim) ||
            !(jsonDecode(claim['scope_characters'] as String) as List).contains(characterId)) {
          throw _conflict;
        }
        final existing = _db.select('SELECT * FROM memory_agent_turns WHERE claim_id=? AND character_id IS ?', [
          claimId,
          characterId,
        ]);
        if (existing.isNotEmpty) return _agentMaintenanceView(existing.single);
        if (_db.select('SELECT 1 FROM memory_agent_turns WHERE claim_id=? AND closed=0', [claimId]).isNotEmpty ||
            _agentIds(claim['changed_cards'] as String).length >= 3) {
          throw _conflict;
        }
        final completed = _agentIds(claim['completed_scopes'] as String);
        final remaining = (jsonDecode(claim['scope_characters'] as String) as List)
            .where((scope) => !completed.contains(scope ?? ''))
            .toList();
        if (remaining.isEmpty || remaining.first != characterId) throw _conflict;
        final id = _createId();
        _db.execute(
          '''
      INSERT INTO memory_agent_turns(id,origin_kind,claim_id,character_id,archive_id,memory_revision,
        control_revision,shown_cards,changed_cards)
      VALUES(?,?,?,?,?,?,?,'{}','[]')
    ''',
          [id, kind, claimId, characterId, claim['archive_id'], claim['memory_revision'], claim['control_revision']],
        );
        if (kind == 'organize') {
          _db.execute("INSERT INTO memory_organize_write_outcomes VALUES(?,'idle')", [id]);
        }
        return _agentMaintenanceView(_agentTurn(id));
      });

  /// Reading a saved receipt is permitted after close; issuing a new tool or
  /// physical request requires this exact live source/claim watermark.
  bool isAgentTurnCurrent(String turnId) {
    try {
      _agentCheckCurrent(_agentTurn(turnId));
      return true;
    } on _AgentMemoryRejected {
      return false;
    } on DshRemoteException {
      return false;
    }
  }

  /// A returned maintenance response still owns its accounting after its sources change.
  /// Its durable request-to-turn link stays available after cold-open claim recovery.
  void deferAgentMaintenanceUsage({
    required String archiveId,
    required String turnId,
    required String requestId,
    required String provider,
    required String model,
    required Map<String, Object?> usage,
    int? observedSentAtMs,
    bool notSent = false,
  }) {
    _writeScreenReceipt((journal) {
      final table = notSent ? 'maintenance_unsent_receipts' : 'maintenance_receipts';
      journal.execute('''CREATE TABLE IF NOT EXISTS $table (
        archive_id TEXT NOT NULL, turn_id TEXT NOT NULL, request_id TEXT NOT NULL,
        provider TEXT NOT NULL, model TEXT NOT NULL, raw_usage TEXT NOT NULL,
        observed_sent_at_ms INTEGER, checksum TEXT NOT NULL, PRIMARY KEY(archive_id,request_id))''');
      final receipt = [archiveId, turnId, requestId, provider, model, jsonEncode(usage), observedSentAtMs];
      journal.execute('INSERT OR IGNORE INTO $table VALUES(?,?,?,?,?,?,?,?)', [
        ...receipt,
        _screenUsageChecksum([...receipt, if (notSent) false]),
      ]);
    }, retryAfterIsolation: true);
  }

  void _retryMaintenanceUsage() {
    _maintenanceRecoveryLocked = false;
    _withScreenUsageJournal(create: false, onFailure: (error) {
      if (error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED) {
        _maintenanceRecoveryLocked = true;
      }
    }, (journal) {
      _retryMaintenanceReceiptTable(journal, 'maintenance_receipts', notSent: false);
      _retryMaintenanceReceiptTable(journal, 'maintenance_unsent_receipts', notSent: true);
    });
  }

  void _retryMaintenanceReceiptTable(Database journal, String table, {required bool notSent}) {
    if (journal.select("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", [table]).isEmpty) return;
    final archiveId = archive['id'];
    for (final saved in _usageReceiptsForArchive(journal, table, archiveId)) {
      final receipt = _journalUsage(table, saved);
      if (receipt == null) continue;
      final usage = receipt.usage, terminal = usage['terminal'] as String;
      _transaction(() {
        final rows = _db.select(
          '''
          SELECT r.* FROM memory_requests r
          JOIN memory_agent_maintenance_requests a ON a.request_id=r.id
          JOIN memory_agent_turns t ON t.id=a.turn_id AND t.claim_id=a.claim_id
          WHERE r.id=? AND a.turn_id=? AND r.batch_id=a.claim_id AND t.archive_id=?
            AND r.category=t.origin_kind AND r.category IN ('extract','organize') AND r.provider=? AND r.model=?
        ''',
          [saved['request_id'], saved['turn_id'], archiveId, saved['provider'], saved['model']],
        );
        if (rows.isEmpty) return;
        final row = rows.single;
        if (row['state'] == 'released' || (row['sent_at_ms'] == null && row['uncertain_at_ms'] == null)) return;
        if (row['raw_usage'] != null && row['raw_usage'] != saved['raw_usage']) return;
        final oldTerminal = row['terminal'];
        final interrupted = row['state'] == 'interrupted' &&
            (oldTerminal == 'interrupted' || oldTerminal == 'dispatch_unknown');
        if (oldTerminal != null && oldTerminal != terminal && !interrupted) return;
        final sentAt = row['sent_at_ms'] ?? saved['observed_sent_at_ms'];
        final released = notSent && sentAt == null;
        final turn = row['category'] == 'organize' ? _agentTurn(saved['turn_id'] as String) : null;
        final unexamined = released || (terminal == 'http_error' && usage['http_status'] == 429) ||
            (terminal == 'provider_error' && usage['http_status'] == 200 &&
             const {'rate_limit_error', 'overloaded_error'}.contains(usage['initial_provider_rejection']));
        final mayReopen = !unexamined || turn == null || turn['closed'] == 0 ||
            !_screenScopeRequiresMarker(turn) || _ownsPendingScreenScope(turn['id'] as String);
        if (released) {
          _recordUnsentUsage(row, usage);
          // A first reader may already have retired the claim while the
          // journal was busy. Other sent children still own their daily slot.
          if (mayReopen) {
            _db.execute('''UPDATE memory_agent_maintenance_claims SET state='not_sent' WHERE id=? AND state='interrupted'
            AND changed_cards='[]' AND NOT EXISTS(SELECT 1 FROM memory_requests WHERE batch_id=?
              AND category IN ('extract','organize') AND state!='released'
              AND (sent_at_ms IS NOT NULL OR uncertain_at_ms IS NOT NULL))''', [row['batch_id'], row['batch_id']]);
          }
        } else {
          _recordUsage(row, usage);
        }
        if (sentAt != null && (oldTerminal == null || interrupted)) {
          _db.execute("UPDATE memory_requests SET sent_at_ms=?,state='finished',terminal=? WHERE id=?", [
            sentAt,
            terminal,
            row['id'],
          ]);
        }
        if (turn != null && (unexamined || sentAt != null || terminal != 'preflight_error')) {
          final turnId = turn['id'] as String;
          _settlePendingCardReview(turnId, unexamined: unexamined);
          if ((!unexamined || !_agentMaintenanceEffectPossible(turn)) && _ownsPendingScreenScope(turnId)) {
            _db.execute('DELETE FROM memory_agent_pending_screen_scopes WHERE turn_id=?', [turnId]);
          }
        }
        if (turn != null && unexamined && mayReopen) {
          final role = turn['character_id'] as String?;
          if (turn['closed'] != 0 && !_agentMaintenanceEffectPossible(turn)) {
            // A cold reader may already have retired this scope before the
            // side journal became readable. Preserve the charged daily claim.
            final claim = _agentClaim(turn['claim_id'] as String);
            final completed = _agentIds(claim['completed_scopes'] as String);
            if (completed.remove(role ?? '')) {
              _db.execute("UPDATE memory_agent_maintenance_claims SET completed_scopes=?,"
                  "state=CASE WHEN ? IS NULL AND state='finished' THEN 'interrupted' ELSE state END WHERE id=?",
                  [jsonEncode(completed), role, claim['id']]);
            }
          }
        }
      });
      _deleteReplayedReceipt(journal, false, (table: table, id: saved['request_id'] as String,
        hostRequest: null, checksum: saved['checksum'] as String));
    }
  }

  String? reserveAgentMaintenanceRequest({
    required String turnId,
    required String provider,
    required String model,
    required int inputTokens,
    required int outputTokens,
  }) => _transaction(() {
    final turn = _agentTurn(turnId);
    _agentCheckCurrent(turn);
    if (turn['origin_kind'] == 'chat') throw _conflict;
    if (_db
        .select(
          '''
      SELECT 1 FROM memory_agent_maintenance_requests a JOIN memory_requests r ON r.id=a.request_id
      WHERE a.claim_id=? AND r.state IN ('reserved','sent') AND r.terminal IS NULL LIMIT 1
    ''',
          [turn['claim_id']],
        )
        .isNotEmpty) {
      return null;
    }
    final id = _reserveMemoryRequest(
      category: turn['origin_kind'] as String,
      provider: provider,
      model: model,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      batchId: turn['claim_id'] as String,
      maintenanceClaimId: turn['claim_id'] as String,
    );
    if (id != null) {
      _db.execute('INSERT INTO memory_agent_maintenance_requests(request_id,turn_id,claim_id) VALUES(?,?,?)', [
        id,
        turnId,
        turn['claim_id'],
      ]);
    }
    return id;
  });

  /// A failed local write may be retried only when replaying its pending
  /// sources cannot repeat an earlier committed change, even after reopening.
  bool extractionAlreadyChangedMemory(String turnId) => _db.select('''
    SELECT 1 FROM memory_agent_turns current JOIN memory_agent_calls call ON call.turn_id=current.id
    WHERE current.id=? AND current.origin_kind='extract' AND call.state='applied'
      AND (call.before_control_revision!=call.after_control_revision OR call.changed_cards!='[]')
    UNION ALL
    SELECT 1 FROM memory_agent_turns current
    JOIN memory_agent_maintenance_claims active ON active.id=current.claim_id
    JOIN json_each(active.event_sequences) event
    JOIN memory_events e ON e.seq=event.value AND e.message_id=event.key AND e.state='pending'
    JOIN memory_agent_turns prior ON prior.id=e.applied_extraction_turn
      AND prior.archive_id=current.archive_id AND prior.character_id IS current.character_id
    WHERE current.id=? AND current.origin_kind='extract'
    LIMIT 1
  ''', [turnId, turnId]).isNotEmpty || _previousExtractionInvitations(turnId).isNotEmpty;

  // Earlier v23 receipts still identify the actual invitation. Consult them
  // on a full-store retry, even if that opportunity has since been closed.
  Set<String> _previousExtractionInvitations(String turnId) => {
    for (final row in _db.select('''
    SELECT m.id FROM memory_agent_turns active
    JOIN memory_agent_maintenance_claims current ON current.id=active.claim_id
    JOIN json_each(current.event_sequences) event
    CROSS JOIN memory_events e ON e.seq=event.value AND e.message_id=event.key AND e.state='pending'
    JOIN memory_messages m ON m.id=e.message_id AND m.event_seq=e.seq AND m.character_id IS active.character_id
    JOIN memory_followups f ON f.message_id=m.id AND f.source_rev=m.source_rev AND f.agent_origin=1
    JOIN memory_agent_calls c ON c.target_id=f.id AND c.state='applied' AND c.tool_name='ask_later'
    JOIN memory_agent_turns t ON t.id=c.turn_id AND t.origin_kind='extract'
      AND t.archive_id=active.archive_id AND t.character_id IS active.character_id
    JOIN memory_agent_maintenance_claims p ON p.id=t.claim_id
    WHERE active.id=? AND active.origin_kind='extract' AND e.applied_extraction_turn IS NULL
      AND EXISTS (SELECT 1 FROM json_each(p.event_sequences) old WHERE old.key=m.id AND old.value=e.seq)
    ''', [turnId])) row['id']! as String,
  };

  void _recordExtractionWrites(Row turn, String eventSequences, Set<String> cards, [MemoryRow? invitationSource]) {
    final events = _agentRevisions(eventSequences);
    for (final source in [..._agentProofSources(cards), ?invitationSource]) {
      if (source['character_id'] == turn['character_id'] && events[source['id']] == source['event_seq']) {
        _db.execute("UPDATE memory_events SET applied_extraction_turn=? WHERE seq=? AND state='pending'", [
          turn['id'], source['event_seq'],
        ]);
      }
    }
  }

  // A v22 receipt names changed cards but does not preserve their old proof.
  // Recover only revisions still present, including the referenced parents.
  void _backfillExtractionWrites() {
    for (final turn in _db.select('''
      SELECT t.*,p.event_sequences FROM memory_agent_turns t
      JOIN memory_agent_maintenance_claims p ON p.id=t.claim_id
      WHERE t.origin_kind='extract' AND t.changed_cards!='[]'
        AND t.archive_id=(SELECT id FROM memory_archive WHERE singleton=1)
        AND EXISTS (
          SELECT 1 FROM json_each(p.event_sequences) old
          JOIN memory_events e ON e.seq=old.value AND e.message_id=old.key WHERE e.state='pending'
        )
    ''')) {
      final shown = _agentRevisions(turn['shown_cards'] as String);
      final unchanged = <String>{
        for (final card in _db.select('SELECT id,row_rev FROM memory_cards WHERE id IN (SELECT value FROM json_each(?))',
            [turn['changed_cards']]))
          if (shown[card['id']] == card['row_rev'] && _memoryReferencesCurrent(card['id'] as String))
            card['id'] as String,
      };
      _recordExtractionWrites(turn, turn['event_sequences'] as String, unchanged);
    }
  }

  // A grouped edit can use several source messages and referenced cards.
  // Resolve all of them before deciding which original can be released.
  ({Set<String> sources, Set<String> references})? _fullWriteProofs(String tool, MemoryRow input, Set<String> scope) {
    if (tool == 'quiet') return (sources: <String>{}, references: <String>{});
    if (tool == 'ask_later') {
      final id = input['source'];
      return id is String && scope.contains(id) ? (sources: {id}, references: <String>{}) : null;
    }
    if (!const ['remember', 'person', 'impression', 'revise'].contains(tool)) return null;
    final changes = input['changes'];
    final writes = changes is List && (tool == 'revise' || input['card'] != null) ? changes : [input];
    if (writes.isEmpty) return null;
    final proofs = <String>{}, references = <String>{};
    for (final write in writes) {
      if (write is! Map || write['forget'] == true) return null;
      final refs = write['references'];
      if (refs != null) {
        if (refs is! List || refs.any((id) => id is! String)) return null;
        references.addAll(refs.cast<String>());
      }
      final ids = write['sources'] ?? (write['source'] == null ? const [] : [write['source']]);
      if (ids is! List || !ids.every(scope.contains)) return null;
      if (ids.isEmpty && (refs is! List || refs.isEmpty)) return null;
      proofs.addAll(ids.cast<String>());
    }
    return (sources: proofs, references: references);
  }

  // Completed screen lines and presentation messages enter the claim through
  // a pending user reply. Only the queued originals can cause a future retry.
  Set<String> _fullWriteOwners(Row claim, Set<String> proofs, Map<String, int> events, List<MemoryRow> sources) {
    final originals = {for (final source in sources) if (events.containsKey(source['id'])) source['id'] as String};
    if (proofs.isEmpty) return originals;
    final owners = proofs.intersection(originals);
    final context = proofs.difference(owners);
    if (context.isEmpty) return owners;
    final row = _db.select('SELECT owners FROM memory_agent_extraction_context WHERE claim_id=?', [claim['id']]);
    // Older claims have no acceptance record. Keep their scoped queue available.
    if (row.isEmpty) return originals;
    final accepted = jsonDecode(row.single['owners'] as String) as Map;
    for (final id in context) {
      final owner = accepted[id];
      if (owner is! String || !originals.contains(owner)) return originals;
      owners.add(owner);
    }
    return owners;
  }

  _ExtractionWritePosition _extractionWritePosition(Row turn, String tool, MemoryRow input) {
    final id = input['topic'] ?? input['card'];
    final topic = tool == 'quiet' && id is String ? _db.select('''
      SELECT mode FROM memory_topics WHERE id=COALESCE(?, (SELECT topic_id FROM memory_cards WHERE id=?))
    ''', [input['topic'] == null ? null : id, id]).firstOrNull : null;
    // Read an omitted target only as internal settlement evidence. This does
    // not grant it, reveal it to the model, or let it serve as a reference.
    final shown = turn['shown_cards'] as String;
    final missing = <String>{};
    if (tool == 'revise' || input['card'] != null) {
      final granted = _agentRevisions(shown);
      final changes = input['changes'];
      for (final entry in changes is List ? changes.whereType<Map<Object?, Object?>>() : [input]) {
        final target = entry['card'];
        if (target is String && !granted.containsKey(target)) missing.add(target);
      }
    }
    final omitted = missing.isEmpty ? '{}' : jsonEncode({
      for (final row in _db.select('SELECT id,row_rev FROM memory_cards WHERE id IN (SELECT value FROM json_each(?))',
          [jsonEncode(missing.toList())])) row['id'] as String: row['row_rev'] as int,
    });
    return (shownCards: shown, omittedTargets: omitted, controlRevision: turn['control_revision'] as int,
        topicMode: topic?['mode'] as String?);
  }

  // A previous claim must have seen the same revisions of *all* named proofs,
  // including optional context, while owning the same queued originals.
  bool _priorExtractionCall(Row turn, String tool, String digest, Map<String, int> revisions,
      ({Set<String> sources, Set<String> references}) proofs, Map<String, int> events, Set<String> owners,
      {required bool sameTurn, required bool editsCard, required _ExtractionWritePosition at,
      Object? expectedMode, void Function()? onOwnerChanged}) {
    if (owners.isEmpty) return false;
    final shown = _agentRevisions(at.shownCards);
    if (!proofs.references.every(shown.containsKey)) return false;
    final originals = jsonEncode({for (final id in owners) id: events[id]});
    final receipts = _db.select('''
      SELECT c.turn_id,c.after_control_revision,c.changed_cards,t.shown_cards
      FROM memory_agent_calls c JOIN memory_agent_turns t ON t.id=c.turn_id
      JOIN memory_agent_maintenance_claims p ON p.id=t.claim_id
      LEFT JOIN memory_agent_extraction_references snap ON snap.turn_id=c.turn_id AND snap.call_id=c.call_id
      WHERE c.state='applied' AND (c.changed_cards!='[]' OR (c.tool_name='quiet' AND c.before_control_revision!=c.after_control_revision))
        AND c.tool_name=?1 AND c.input_sha256=?2
        AND t.origin_kind='extract' AND (t.closed=1 OR t.id=?3) AND t.archive_id=?4 AND t.character_id IS ?5
        AND NOT EXISTS (SELECT key,value FROM json_each(?6) EXCEPT SELECT key,value FROM json_each(p.source_revisions))
        AND EXISTS (SELECT key,value FROM json_each(?7) INTERSECT SELECT key,value FROM json_each(p.event_sequences))
        AND (?8=1 OR NOT EXISTS (SELECT key,value FROM json_each(?7) EXCEPT SELECT key,value FROM json_each(p.event_sequences)))
        AND (?9='{}' OR (snap.revisions IS NOT NULL AND NOT EXISTS (
          SELECT key,value FROM json_each(?9) EXCEPT SELECT key,value FROM json_each(snap.revisions)
        )) OR (snap.revisions IS NULL AND c.tool_name IN ('remember','person','impression') AND NOT EXISTS (
          SELECT key,value FROM json_each(?9) EXCEPT
          SELECT r.parent_card_id,r.parent_row_rev FROM memory_cards original
          JOIN memory_card_references r ON r.card_id=original.id
          WHERE original.id=c.target_id AND original.row_rev=1
        )))
        AND (?10=0 OR $_unreplacedAgentCall)
      ORDER BY c.after_control_revision DESC LIMIT 1
    ''', [tool, digest, sameTurn ? turn['id'] : null, turn['archive_id'], turn['character_id'],
      jsonEncode({for (final id in proofs.sources) id: revisions[id]}), originals,
      proofs.sources.isEmpty && tool != 'quiet' ? 1 : 0,
      jsonEncode({for (final id in proofs.references) id: shown[id]}), editsCard ? 1 : 0, at.controlRevision]);
    if (receipts.isEmpty) return false;
    final receipt = receipts.single;
    if (!editsCard || (receipt['after_control_revision'] as int) >= at.controlRevision) return true;
    // A closed turn retains the grants produced by its own writes. Later Agent
    // writes were checked above. A different grant on a reopened attempt can
    // therefore include an owner's intervening edit. Topic mode can change
    // without revising a card, so compare the mode at the attempted write.
    final previous = _agentRevisions(receipt['shown_cards'] as String);
    final omitted = _agentRevisions(at.omittedTargets);
    final replaced = tool == 'quiet'
        ? at.topicMode != expectedMode
        : receipt['turn_id'] != turn['id'] &&
            _agentIds(receipt['changed_cards'] as String).any((id) => (shown[id] ?? omitted[id]) != previous[id]);
    if (replaced) onOwnerChanged?.call();
    return !replaced;
  }

  Set<String> _fullWriteSources(Row turn, Row claim, Map<String, int> events,
      List<({String tool, MemoryRow input})> failures, List<MemoryRow> sources) {
    if (failures.isEmpty) return const {};
    final scope = {for (final source in sources) source['id']! as String};
    final revisions = _agentRevisions(claim['source_revisions'] as String);
    final failed = <String>{};
    for (final call in failures) {
      final digest = sha256.convert(utf8.encode(_canonicalJson(call.input))).toString();
      // A single input can fail against different grants during the same turn.
      final attempts = _fullExtractionWrites[turn['id']]?[(call.tool, digest)] ?? {_extractionWritePosition(turn, call.tool, call.input)};
      final proofs = _fullWriteProofs(call.tool, call.input, scope);
      if (proofs == null) {
        if (attempts.every((at) => _db.select('''
          SELECT 1 FROM memory_agent_calls c WHERE c.turn_id=? AND c.tool_name=? AND c.input_sha256=?
            AND c.state='applied' AND $_unreplacedAgentCall LIMIT 1
        ''', [turn['id'], call.tool, digest, at.controlRevision]).isNotEmpty)) {
          continue;
        }
        return scope;
      }
      final owners = _fullWriteOwners(claim, proofs.sources, events, sources);
      if (call.tool != 'ask_later') {
        if (attempts.every((at) => _priorExtractionCall(turn, call.tool, digest, revisions, proofs, events, owners,
            sameTurn: true, editsCard: call.tool == 'revise' || call.tool == 'quiet' || call.input['card'] != null,
            at: at, expectedMode: call.input['mode']))) {
          continue;
        }
      }
      if (call.tool == 'ask_later') {
        final id = call.input['source'];
        final card = call.input['card'], when = call.input['whenMs'];
        if (id is String && proofs.sources.contains(id) && card is String && when is int) {
          final source = sources.firstWhere((row) => row['id'] == id);
          if (_appliedExtractionInvitation(turn, source, card, when) != null) continue;
        }
      }
      failed.addAll(owners.isEmpty ? scope : owners);
    }
    return failed;
  }

  bool _pendingOrganizeWrite(String turnId, String callId) => _db.select("""
      SELECT 1 FROM memory_organize_write_outcomes r JOIN memory_agent_turns t ON t.id=r.turn_id
      WHERE r.turn_id=?1 AND t.closed=0 AND NOT EXISTS(
        SELECT 1 FROM memory_agent_calls c WHERE c.turn_id=?1 AND c.call_id=?2
          AND c.state!='pending' AND COALESCE(c.code,'') NOT IN ('storage_full','storage_full_retry'))
    """, [turnId, callId]).isNotEmpty;

  /// A rolled-back tool has no normal receipt. Keep its original identity and
  /// input digest, without copying source or diary text into another queue.
  void _recordFullOrganizeWrite(String turnId, String callId, String tool, MemoryRow input) {
    if (_repairingOrganizeTurn != turnId) _unrecordedOrganizeWrites.clear();
    _repairingOrganizeTurn = turnId;
    try {
      _transaction(() {
        final turn = _agentTurn(turnId);
        _agentCheckCurrent(turn);
        final (call, _) = _agentCall(turn, callId, tool, input);
        if (call['state'] != 'pending' && call['code'] != 'storage_full' && call['code'] != 'storage_full_retry') return;
        final revision = archive['control_revision'] as int;
        _finishAgentCall(turnId, callId, state: 'ignored', before: revision, after: revision, code: 'storage_full');
      });
    } on SqliteException catch (error) {
      if (error.resultCode != SqlError.SQLITE_FULL) rethrow;
      final digest = sha256.convert(utf8.encode(_canonicalJson(input))).toString();
      _unrecordedOrganizeWrites.add((tool, digest));
      // The caller still sees any failure other than FULL from the phase
      // update. The live turn can settle the original write after contention.
      try {
        _db.execute("UPDATE memory_organize_write_outcomes SET phase='full' WHERE turn_id=?", [turnId]);
      } on SqliteException catch (markError) {
        if (markError.resultCode != SqlError.SQLITE_FULL) rethrow;
      }
    }
  }

  void _finishFullOrganizeWrite(String turnId, String tool, String digest) {
    _db.execute("UPDATE memory_agent_calls SET code='storage_full_recovered' WHERE turn_id=? "
        "AND tool_name=? AND input_sha256=? AND code IN ('storage_full','storage_full_retry')", [turnId, tool, digest]);
  }

  void _discardOrganizeRepair(String turnId) {
    _db.execute('DELETE FROM memory_organize_repair WHERE turn_id=?', [turnId]);
    _db.execute('DELETE FROM memory_agent_organize_references WHERE turn_id=?', [turnId]);
  }

  bool hasFullOrganizeWrite(String turnId) =>
      (_repairingOrganizeTurn == turnId && _unrecordedOrganizeWrites.isNotEmpty) || _db.select(
    "SELECT 1 FROM memory_agent_calls WHERE turn_id=?1 AND code='storage_full' "
    "UNION ALL SELECT 1 FROM memory_organize_write_outcomes WHERE turn_id=?1 AND phase='full' LIMIT 1", [turnId],
  ).isNotEmpty;

  // A new opportunity can revisit this original date and budget. An ordinary
  // completed or uncertain run never becomes a new planner after reopening.
  MemoryRow? _resumeInterruptedOrganize(
    MemoryRow current, int at, int Function(String) estimate, int Function(MemoryRow)? estimateContext,
  ) {
    // A prior diary can spend today's allowance while finishing its original day.
    // Use the reservation's observed blocker. Older writers only left dated receipts.
    // Selecting the old capture again still passes the normal reservation check.
    final rows = _db.select('''
      SELECT p.id AS claim_id,t.id AS turn_id,c.reason FROM (
        SELECT turn_id,'full' AS reason FROM memory_agent_calls WHERE code='storage_full'
        UNION SELECT turn_id,'full' FROM memory_organize_write_outcomes WHERE phase='full'
        UNION SELECT a.turn_id,'rejection' FROM memory_requests r
          JOIN memory_agent_maintenance_requests a ON a.request_id=r.id
          JOIN memory_agent_turns shared ON shared.id=a.turn_id
          WHERE r.category='organize' AND r.terminal IN ('http_error','provider_error','dispatch_unknown')
            AND shared.character_id IS NULL AND CASE WHEN json_valid(r.raw_usage) THEN ($_initialOrganizeRejection) END
        UNION SELECT t.id,'quota' FROM memory_agent_maintenance_claims q
          JOIN memory_agent_turns t ON t.claim_id=q.id AND t.character_id IS NULL
          LEFT JOIN memory_organize_quota_wait w ON w.claim_id=q.id
          WHERE q.kind='organize' AND q.state='not_sent' AND q.archive_id=?1
            AND NOT EXISTS(SELECT 1 FROM memory_agent_maintenance_claims claimed
              WHERE claimed.kind='organize' AND claimed.state!='not_sent' AND claimed.local_day=q.local_day)
            AND (EXISTS(SELECT 1 FROM memory_requests blocker WHERE blocker.id=w.request_id
                  AND blocker.terminal IS NOT NULL AND blocker.state!='released')
              OR (w.claim_id IS NULL AND NOT EXISTS(SELECT 1 FROM memory_agent_maintenance_requests own WHERE own.claim_id=q.id)
                AND EXISTS(SELECT 1 FROM memory_requests r
                  JOIN memory_agent_maintenance_claims older ON older.id=r.batch_id
                  WHERE r.category='organize' AND r.terminal IS NOT NULL AND r.state!='released'
                    AND COALESCE(r.sent_at_ms,r.uncertain_at_ms)>q.created_at_ms-86400000
                    AND COALESCE(r.sent_at_ms,r.uncertain_at_ms)<=q.created_at_ms
                    AND older.archive_id=q.archive_id AND older.local_day<q.local_day)))
      ) c JOIN memory_agent_turns t ON t.id=c.turn_id
      JOIN memory_agent_maintenance_claims p ON p.id=t.claim_id
      WHERE p.kind='organize' AND p.state=CASE WHEN c.reason='quota' THEN 'not_sent' ELSE 'interrupted' END
        AND t.closed=1 AND p.archive_id=?1 AND t.control_revision=p.control_revision
        AND (c.reason!='full' OR NOT EXISTS(SELECT 1 FROM json_each(p.source_revisions) src
          LEFT JOIN memory_messages m ON m.id=src.key AND m.source_rev=src.value
          WHERE m.id IS NULL OR m.scope!='real' OR m.first_seq<=?2))
        AND NOT EXISTS(SELECT 1 FROM memory_agent_maintenance_requests a
          JOIN memory_requests r ON r.id=a.request_id
          LEFT JOIN memory_organize_clock o ON o.receipt='request:'||r.id
            AND o.recorded_ms=COALESCE(r.sent_at_ms,r.uncertain_at_ms) AND o.recorded_ms>?3
          WHERE a.claim_id=p.id AND r.state!='released' AND
            COALESCE(o.observed_ms,r.sent_at_ms,r.uncertain_at_ms,r.reserved_at_ms)>?4)
      ORDER BY p.created_at_ms,t.rowid,(c.reason='full') DESC
    ''', [current['id'], current['history_after_seq'], at, at - Duration.millisecondsPerDay]);
    for (final row in rows) {
      final claim = _agentClaim(row['claim_id'] as String);
      final turn = _agentTurn(row['turn_id'] as String);
      final role = turn['character_id'] as String?;
      final full = row['reason'] == 'full';
      if (!full && _agentMaintenanceEffectPossible(turn)) continue;
      // Only the scope the worker would start next. A scope pruned from the
      // claim (screen memory turned off) or already finished stays closed.
      final completed = _agentIds(claim['completed_scopes'] as String);
      final unfinished = [
        for (final scope in (jsonDecode(claim['scope_characters'] as String) as List).cast<String?>())
          if (!completed.contains(scope ?? '')) scope,
      ];
      if (!unfinished.contains(role)) {
        final turnId = turn['id'] as String;
        _discardOrganizeRepair(turnId);
        _db.execute("UPDATE memory_agent_calls SET code='storage_full_retired' WHERE turn_id=? AND code='storage_full'", [turnId]);
        continue;
      }
      if (unfinished.first != role) continue;
      final day = claim['local_day'] as String;
      final zone = claim['zone_id'] as String;
      final sources = _agentMaintenanceSources(claim, role);
      // Retry a rejected shared diary on its captured date when that scope
      // still has sources, including ordinary conversation.
      if (row['reason'] == 'quota') {
        // A private child may retain material that the shared context cannot use.
        final privateWork = unfinished.whereType<String>();
        if (sources.isEmpty && !privateWork.any((child) => _agentMaintenanceSources(claim, child).isNotEmpty)) {
          continue;
        }
      } else if (!full && sources.isEmpty) {
        continue;
      }
      final scopes = jsonDecode(claim['scope_card_revisions'] as String) as Map<String, dynamic>;
      final grants = (scopes[role ?? ''] as Map<String, dynamic>).cast<String, int>();
      final savedTickets = jsonDecode(claim['scope_presentations'] as String) as Map<String, dynamic>;
      final selected = <MemoryRow>[];
      final tickets = <MemoryRow>[];
      bool fits(List<MemoryRow> cards, List<MemoryRow> displays) =>
          _agentContextTokens(_agentContext(role, day, zone, sources, cards, displays), estimate, estimateContext) <=
          memoryBatchInputTokens;
      if (!fits(selected, tickets)) continue;
      for (final card in _memoryDomainCards(role)) {
        if (grants[card['id']] == card['row_rev'] && isMemoryContextEligible(card, nowMs: at) &&
            _memoryReferencesCurrent(card['id'] as String) && fits([...selected, card], tickets)) {
          selected.add(card);
        }
      }
      for (final ticket in _agentMaintenancePresentations(claim, role).reversed) {
        if (fits(selected, [ticket, ...tickets])) tickets.insert(0, ticket);
      }
      scopes[role ?? ''] = {for (final card in selected) card['id'] as String: card['row_rev']};
      savedTickets[role ?? ''] = [for (final ticket in tickets) ticket['id']];
      _db.execute("UPDATE memory_agent_maintenance_claims SET state='claimed', control_revision=?, memory_revision=?, "
          'scope_card_revisions=?,scope_presentations=? WHERE id=?', [current['control_revision'],
            current['memory_revision'], _canonicalJson(scopes), _canonicalJson(savedTickets), claim['id']]);
      // Only a resumed diary can spend the next diary's daily opportunity.
      // A first request dated in the future keeps its ordinary clock cooldown.
      _db.execute('INSERT OR IGNORE INTO memory_organize_resumed_claims VALUES(?)', [claim['id']]);
      final turnId = row['turn_id'] as String;
      _db.execute("UPDATE memory_agent_turns SET closed=0,control_revision=?,memory_revision=?,shown_cards='{}' WHERE id=?",
          [current['control_revision'], current['memory_revision'], turnId]);
      if (full) {
        _db.execute("INSERT INTO memory_organize_write_outcomes VALUES(?,'idle') "
            "ON CONFLICT(turn_id) DO UPDATE SET phase='redo' WHERE phase='full'", [turnId]);
        _db.execute("UPDATE memory_agent_calls SET code='storage_full_retry' WHERE turn_id=? AND code='storage_full'", [turnId]);
        _unrecordedOrganizeWrites.clear();
        _repairingOrganizeTurn = turnId;
      }
      return _agentClaimView(_agentClaim(row['claim_id'] as String));
    }
    return null;
  }

  bool finishAgentMaintenance({
    required String turnId,
    required bool complete,
    List<({String tool, MemoryRow input})> storageFullWrites = const [],
  }) {
    final settled = _transaction(() => _settleAgentMaintenance(
      turnId, complete, [
        ...storageFullWrites,
        for (final (tool, input) in _overriddenExtractionWrites[turnId] ?? const <(String, String)>{})
          (tool: tool, input: jsonDecode(input) as MemoryRow),
      ],
    ));
    _overriddenExtractionWrites.remove(turnId);
    _fullExtractionWrites.remove(turnId);
    return settled;
  }

  bool _settleAgentMaintenance(String turnId, bool complete, List<({String tool, MemoryRow input})> storageFullWrites) {
    final turn = _agentTurn(turnId);
    if (turn['origin_kind'] == 'chat') throw _conflict;
    if (turn['closed'] != 0) return false;
    if (_db
        .select(
          '''
      SELECT 1 FROM memory_agent_maintenance_requests a JOIN memory_requests r ON r.id=a.request_id
      WHERE a.turn_id=? AND r.state IN ('reserved','sent') AND r.terminal IS NULL LIMIT 1
    ''',
          [turnId],
        )
        .isNotEmpty) {
      throw _conflict;
    }
    final claim = _agentClaim(turn['claim_id'] as String);
    final current = _agentParentCurrent(claim) && turn['control_revision'] == archive['control_revision'];
    final successful =
        complete &&
        current &&
        _db.select("SELECT 1 FROM memory_agent_calls WHERE turn_id=? AND state='pending' LIMIT 1", [turnId]).isEmpty;
    var waitingForSpace = false;
    if (successful && claim['kind'] == 'extract') {
      final events = _agentRevisions(claim['event_sequences'] as String);
      final sources = _agentMaintenanceSources(claim, turn['character_id'] as String?);
      final failed = _fullWriteSources(turn, claim, events, storageFullWrites, sources);
      for (final source in sources) {
        final seq = events[source['id']];
        if (seq == null) continue;
        if (failed.contains(source['id'])) {
          waitingForSpace = true;
          continue;
        }
        _db.execute(
          "UPDATE memory_events SET state='done',reason=NULL,batch_id=NULL "
          "WHERE seq=? AND message_id=? AND source_rev=? AND state='pending'",
          [seq, source['id'], source['source_rev']],
        );
      }
      _advanceCursor();
    }
    if (turn['origin_kind'] == 'organize' && _repairingOrganizeTurn == turnId) {
      // A completed fresh assessment can choose different words or no write.
      // Another actual FULL, or interruption, keeps the old opportunity open.
      final reviewed = successful && !hasFullOrganizeWrite(turnId);
      if (!reviewed) {
        // Space can return after both post-rollback receipts failed. This
        // owner still knows which write was not recovered at settlement.
        _db.execute("UPDATE memory_organize_write_outcomes SET phase='full' WHERE turn_id=? "
            "AND (phase='redo' OR (phase='idle' AND ?))", [turnId, _unrecordedOrganizeWrites.isNotEmpty]);
      }
      _db.execute("UPDATE memory_agent_calls SET code=? WHERE turn_id=? AND code='storage_full_retry'",
          [reviewed ? 'storage_full_reviewed' : 'storage_full', turnId]);
    }
    final deferred = turn['origin_kind'] == 'organize' && hasFullOrganizeWrite(turnId);
    final examined = !deferred && (successful || _agentMaintenanceEffectPossible(turn));
    if (turn['origin_kind'] == 'organize' && !deferred) {
      _discardOrganizeRepair(turnId);
      if (examined) _markAgentOrganizeExamined(turn, successful: successful);
    }
    _db.execute('UPDATE memory_agent_turns SET closed=1 WHERE id=?', [turnId]);
    final completed = {
      ..._agentIds(_agentClaim(claim['id'] as String)['completed_scopes'] as String),
      if (turn['origin_kind'] != 'organize' || examined) turn['character_id'] as String? ?? '',
    };
    final scopes = (jsonDecode(claim['scope_characters'] as String) as List).map((value) => value ?? '').toSet();
    final finished = completed.containsAll(scopes) || _agentIds(claim['changed_cards'] as String).length >= 3;
    final notSent =
        !complete &&
        _agentIds(claim['changed_cards'] as String).isEmpty &&
        _db
            .select(
              '''
      SELECT 1 FROM memory_agent_maintenance_requests a JOIN memory_requests r ON r.id=a.request_id
      WHERE a.claim_id=? AND r.state!='released'
      LIMIT 1
    ''',
              [claim['id']],
            )
            .isEmpty;
    _db.execute('UPDATE memory_agent_maintenance_claims SET completed_scopes=?,state=? WHERE id=?', [
      jsonEncode(completed.toList()),
      notSent
          ? 'not_sent'
          : !current || (turn['origin_kind'] == 'organize' && !examined)
          ? 'interrupted'
          : finished
          ? 'finished'
          : 'claimed',
      claim['id'],
    ]);
    if ((notSent || !current || finished) && claim['kind'] == 'extract') _dropBatch(claim['id'] as String);
    return successful && !waitingForSpace && !deferred;
  }

  // A confirmed unsent Host preflight keeps its uncertainty timestamp for audit.
  // Its released reservation cannot establish that this scope was examined.
  // A returned HTTP 429 or an initial busy frame also leaves it unexamined.
  // The sent request still counts toward its original daily budget and cooldown.
  // The same preflight payload may accompany either an unknown or a proven
  // negative dispatch verdict. Keep tentative ownership until that verdict arrives.
  static const _pendingHostPreflight = r'''r.sent_at_ms IS NULL AND CASE WHEN json_valid(r.raw_usage)
    THEN json_extract(r.raw_usage,'$.terminal') IS 'preflight_error' ELSE 0 END''';

  static const _initialOrganizeRejection = r'''
    (json_extract(r.raw_usage,'$.terminal') IS 'http_error' AND json_extract(r.raw_usage,'$.http_status') IS 429)
    OR (json_extract(r.raw_usage,'$.terminal') IS 'provider_error' AND json_extract(r.raw_usage,'$.http_status') IS 200
      AND COALESCE(json_extract(r.raw_usage,'$.initial_provider_rejection') IN ('rate_limit_error','overloaded_error'),0))
  ''';

  bool _agentMaintenanceEffectPossible(Row turn, {bool includeMissingUsage = true}) =>
      _agentIds(turn['changed_cards'] as String).isNotEmpty ||
      _db
          .select(
            '''
        SELECT 1 FROM memory_agent_maintenance_requests a JOIN memory_requests r ON r.id=a.request_id
        WHERE a.turn_id=?1 AND r.state!='released' AND (r.sent_at_ms IS NOT NULL OR r.uncertain_at_ms IS NOT NULL)
          AND (?2 OR ((r.raw_usage IS NOT NULL OR r.terminal NOT IN ('interrupted','dispatch_unknown'))
            AND NOT ($_pendingHostPreflight)))
          AND CASE WHEN json_valid(r.raw_usage) THEN
            NOT ($_initialOrganizeRejection)
            ELSE 1 END LIMIT 1
      ''',
            [turn['id'], includeMissingUsage ? 1 : 0],
          )
          .isNotEmpty;

  void _removeAgentScreenSources(Row claim, String? activeRole) {
    final completed = _agentIds(claim['completed_scopes'] as String);
    final retained = completed.toSet();
    // A scope closed with a pending physical receipt can later turn out to
    // have received only a 429. Opting out retires its captured screen sources
    // even when the receipt journal cannot yet be read.
    for (final turn in _db.select('''SELECT t.* FROM memory_agent_turns t WHERE t.claim_id=?
      AND t.origin_kind='organize' AND EXISTS(
        SELECT 1 FROM memory_agent_maintenance_requests a JOIN memory_requests r ON r.id=a.request_id
        WHERE a.turn_id=t.id AND r.state!='released' AND (r.raw_usage IS NULL OR ($_pendingHostPreflight))
          AND (r.terminal IS NULL OR r.terminal IN ('interrupted','dispatch_unknown')))
      ''', [claim['id']])) {
      if (!_agentMaintenanceEffectPossible(turn, includeMissingUsage: false)) {
        retained.remove(turn['character_id'] as String? ?? '');
      }
    }
    final screenIds = {
      for (final row in _db.select(
        '''
        SELECT m.id,m.character_id FROM json_each(?) s JOIN memory_messages m ON m.id=s.key
        WHERE m.role='assistant' AND substr(m.id,1,7)='screen:'
      ''',
        [claim['source_revisions']],
      ))
        // A completed role's identity is also its proof against older unserved
        // parents. Shared completion does not complete another private role.
        if (!retained.contains(row['character_id'] as String? ?? '')) row['id'],
    };
    final sources = _agentRevisions(claim['source_revisions'] as String)
      ..removeWhere((id, _) => screenIds.contains(id));
    final events = _agentRevisions(claim['event_sequences'] as String)..removeWhere((id, _) => screenIds.contains(id));
    _db.execute('UPDATE memory_agent_maintenance_claims SET source_revisions=?,event_sequences=? WHERE id=?', [
      _canonicalJson(sources),
      _canonicalJson(events),
      claim['id'],
    ]);
    final current = _agentClaim(claim['id'] as String);
    final cards = jsonDecode(claim['scope_card_revisions'] as String) as Map<String, dynamic>;
    final scopes = [
      for (final role in (jsonDecode(claim['scope_characters'] as String) as List).cast<String?>())
        if (role == activeRole ||
            completed.contains(role ?? '') ||
            _agentMaintenanceSources(current, role).isNotEmpty ||
            (claim['kind'] == 'organize' &&
                _db
                    .select(
                      '''
                  SELECT 1 FROM json_each(?) r JOIN memory_cards c ON c.id=r.key AND c.row_rev=r.value
                  WHERE c.character_id IS ? AND c.status!='withdrawn' AND c.maintenance_row_rev!=c.row_rev LIMIT 1
                ''',
                      [jsonEncode(cards[role ?? '']), role],
                    )
                    .isNotEmpty))
          role,
    ];
    // Keep the same parent, completed roles, write budget and physical receipts.
    // Only unserved screen-only scopes disappear; card-only organize still runs.
    _db.execute('UPDATE memory_agent_maintenance_claims SET scope_characters=? WHERE id=?', [
      jsonEncode(scopes),
      claim['id'],
    ]);
  }

  void _markUnconfirmedCardReview(String id, int revision, String turnId) {
    final rows = _db.select('''SELECT c.maintenance_row_rev AS checked, p.previous_rev FROM memory_cards c
      LEFT JOIN memory_agent_pending_card_reviews p ON p.card_id=c.id AND p.row_rev=c.row_rev
      WHERE c.id=? AND c.row_rev=? LIMIT 1''', [id, revision]);
    if (rows.isEmpty) return;
    final checked = rows.single['checked'] as int;
    final previous = rows.single['previous_rev'] as int? ?? checked;
    if (previous == revision) return; // This revision already had an independent review.
    if (checked != revision) {
      _db.execute('UPDATE memory_cards SET maintenance_row_rev=row_rev WHERE id=? AND row_rev=?', [id, revision]);
    }
    _db.execute('INSERT OR IGNORE INTO memory_agent_pending_card_reviews VALUES(?,?,?,?)',
        [turnId, id, revision, previous]);
  }

  void _settlePendingCardReview(String turnId, {required bool unexamined}) {
    if (_db.select("SELECT 1 FROM sqlite_master WHERE name='memory_agent_pending_card_reviews'").isEmpty) return;
    final marks = _db.select('SELECT * FROM memory_agent_pending_card_reviews WHERE turn_id=?', [turnId]);
    if (marks.isEmpty) return;
    if (!unexamined) {
      // A single confirmed examination of this revision is enough.
      _db.execute('''DELETE FROM memory_agent_pending_card_reviews WHERE card_id IN
        (SELECT card_id FROM memory_agent_pending_card_reviews WHERE turn_id=?)''', [turnId]);
      return;
    }
    if (_agentMaintenanceEffectPossible(_agentTurn(turnId))) return;
    _db.execute('DELETE FROM memory_agent_pending_card_reviews WHERE turn_id=?', [turnId]);
    for (final mark in marks) {
      _db.execute('''UPDATE memory_cards SET maintenance_row_rev=?1 WHERE id=?2 AND row_rev=?3
        AND maintenance_row_rev=?3 AND NOT EXISTS(
          SELECT 1 FROM memory_agent_pending_card_reviews WHERE card_id=?2)''',
        [mark['previous_rev'], mark['card_id'], mark['row_rev']]);
    }
  }

  // Earlier readers only wrote a pending marker for a screen line with this
  // exact role. A missing marker has no meaning for their other shared lines.
  bool _screenScopeRequiresMarker(Row turn) => _db.select('''
    SELECT 1 FROM memory_agent_maintenance_claims p JOIN json_each(p.source_revisions) captured
      JOIN memory_messages m ON m.id=captured.key
    WHERE p.id=? AND m.role='assistant' AND m.character_id IS ? AND substr(m.id,1,7)='screen:' LIMIT 1
  ''', [turn['claim_id'], turn['character_id']]).isNotEmpty;

  bool _ownsPendingScreenScope(String turnId) =>
      _db.select("SELECT 1 FROM sqlite_master WHERE name='memory_agent_pending_screen_scopes'").isNotEmpty &&
      _db.select('SELECT 1 FROM memory_agent_pending_screen_scopes WHERE turn_id=?', [turnId]).isNotEmpty;

  void _rememberPendingScreenScope(Row turn) {
    // Older v24 readers rewrite these columns on opt-out, even if a completed
    // role makes the resulting JSON identical. A later receipt cannot reinstate it.
    _db.execute('''CREATE TABLE IF NOT EXISTS memory_agent_pending_screen_scopes(
      turn_id TEXT PRIMARY KEY REFERENCES memory_agent_turns(id) ON DELETE CASCADE,
      claim_id TEXT NOT NULL REFERENCES memory_agent_maintenance_claims(id) ON DELETE CASCADE);
      CREATE INDEX IF NOT EXISTS memory_agent_pending_screen_claim ON memory_agent_pending_screen_scopes(claim_id);
      CREATE TRIGGER IF NOT EXISTS memory_agent_retire_pending_screen_scope
        AFTER UPDATE OF source_revisions,event_sequences ON memory_agent_maintenance_claims
        BEGIN DELETE FROM memory_agent_pending_screen_scopes WHERE claim_id=NEW.id; END''');
    _db.execute('INSERT OR IGNORE INTO memory_agent_pending_screen_scopes VALUES(?,?)', [turn['id'], turn['claim_id']]);
  }

  void _markAgentOrganizeExamined(Row turn, {bool successful = false}) {
    // Only this actually served scope, never the parent's unserved roles.
    final cards = _agentRevisions(turn['shown_cards'] as String);
    final provisional = !successful && !_agentMaintenanceEffectPossible(turn, includeMissingUsage: false);
    if (provisional && _screenScopeRequiresMarker(turn)) _rememberPendingScreenScope(turn);
    if (provisional && cards.isNotEmpty) {
      _db.execute('''CREATE TABLE IF NOT EXISTS memory_agent_pending_card_reviews(
        turn_id TEXT NOT NULL REFERENCES memory_agent_turns(id) ON DELETE CASCADE,
        card_id TEXT NOT NULL REFERENCES memory_cards(id) ON DELETE CASCADE,
        row_rev INTEGER NOT NULL, previous_rev INTEGER NOT NULL, PRIMARY KEY(turn_id,card_id));
        CREATE INDEX IF NOT EXISTS memory_agent_pending_card_review_id ON memory_agent_pending_card_reviews(card_id);
        CREATE TRIGGER IF NOT EXISTS memory_agent_replace_pending_card_review
          AFTER UPDATE OF maintenance_row_rev ON memory_cards
          BEGIN DELETE FROM memory_agent_pending_card_reviews WHERE card_id=NEW.id; END;
        CREATE TRIGGER IF NOT EXISTS memory_agent_drop_stale_card_review
          AFTER UPDATE OF row_rev ON memory_cards WHEN NEW.row_rev!=OLD.row_rev
          BEGIN DELETE FROM memory_agent_pending_card_reviews WHERE card_id=NEW.id; END''');
    }
    for (final card in cards.entries) {
      if (provisional) {
        _markUnconfirmedCardReview(card.key, card.value, turn['id'] as String);
      } else {
        _db.execute('UPDATE memory_cards SET maintenance_row_rev=row_rev WHERE id=? AND row_rev=?',
            [card.key, card.value]);
      }
    }
    final claim = _agentClaim(turn['claim_id'] as String);
    final completed = {..._agentIds(claim['completed_scopes'] as String), turn['character_id'] as String? ?? ''};
    _db.execute('UPDATE memory_agent_maintenance_claims SET completed_scopes=? WHERE id=?', [
      jsonEncode(completed.toList()),
      claim['id'],
    ]);
  }

  void _retireAgentMaintenanceOnOpen() {
    for (final turn in _db.select("SELECT * FROM memory_agent_turns WHERE origin_kind!='chat' AND closed=0")) {
      if (turn['origin_kind'] != 'organize') continue;
      final turnId = turn['id'] as String;
      _db.execute("UPDATE memory_organize_write_outcomes SET phase='full' WHERE turn_id=? AND phase='redo'", [turnId]);
      _db.execute("UPDATE memory_agent_calls SET code='storage_full' WHERE turn_id=? AND code='storage_full_retry'", [turnId]);
      if (!hasFullOrganizeWrite(turnId)) {
        _discardOrganizeRepair(turnId);
        if (_agentMaintenanceEffectPossible(turn)) _markAgentOrganizeExamined(turn);
      }
    }
    for (final claim in _db.select("SELECT * FROM memory_agent_maintenance_claims WHERE state='claimed'")) {
      final sent = _db
          .select(
            '''
        SELECT 1 FROM memory_agent_maintenance_requests a JOIN memory_requests r ON r.id=a.request_id
        WHERE a.claim_id=? AND r.state!='released' AND (r.sent_at_ms IS NOT NULL OR r.uncertain_at_ms IS NOT NULL) LIMIT 1
      ''',
            [claim['id']],
          )
          .isNotEmpty;
      final notSent = !sent && _agentIds(claim['changed_cards'] as String).isEmpty;
      _db.execute('UPDATE memory_agent_maintenance_claims SET state=? WHERE id=?', [
        notSent ? 'not_sent' : 'interrupted',
        claim['id'],
      ]);
      if (claim['kind'] == 'extract') _dropBatch(claim['id'] as String);
    }
  }

  Row _agentClaim(String id) {
    final rows = _db.select('SELECT * FROM memory_agent_maintenance_claims WHERE id=?', [id]);
    if (rows.isEmpty) throw _conflict;
    return rows.single;
  }

  bool _agentParentCurrent(Row claim) =>
      claim['state'] == 'claimed' &&
      claim['archive_id'] == archive['id'] &&
      claim['control_revision'] == archive['control_revision'];

  MemoryRow _agentClaimView(Row row) => {
    ...row,
    'scope_characters': (jsonDecode(row['scope_characters'] as String) as List).cast<String?>(),
    'completed_scopes': _agentIds(row['completed_scopes'] as String),
    'changed_cards': _agentIds(row['changed_cards'] as String),
    'source_revisions': _agentRevisions(row['source_revisions'] as String),
    'card_revisions': _agentRevisions(row['card_revisions'] as String),
  };

  MemoryRow _agentMaintenanceView(Row turn) {
    final claim = _agentClaim(turn['claim_id'] as String);
    final character = turn['character_id'] as String?;
    final byScope = jsonDecode(claim['scope_card_revisions'] as String) as Map<String, Object?>;
    final revisions = (byScope[character ?? ''] as Map<String, dynamic>).cast<String, int>();
    final current = turn['closed'] == 0 && _agentParentCurrent(claim);
    final sources = current ? _agentMaintenanceSources(claim, character) : const <MemoryRow>[];
    return {
      ..._agentTurnView(turn),
      ..._agentContext(character, claim['local_day'] as String?, claim['zone_id'] as String?, sources, [
        if (current)
          for (final card in _memoryDomainCards(character))
            if (card['collection'] != 'recent' &&
                revisions[card['id']] == card['row_rev'] &&
                card['status'] != 'withdrawn' &&
                _memoryReferencesCurrent(card['id'] as String))
              card,
      ], current ? _agentMaintenancePresentations(claim, character) : const <MemoryRow>[]),
    };
  }

  List<MemoryRow> _agentMaintenanceSources(Row claim, String? characterId) {
    final captured = _agentRevisions(claim['source_revisions'] as String);
    final cutoff = archive['history_after_seq'] as int;
    // Only the live extraction may finish retained pending originals. Old
    // claims and optional/organize history still obey the model cutoff.
    final pendingExtract = claim['kind'] == 'extract' && _agentParentCurrent(claim);
    final sources = <MemoryRow>[];
    for (final entry in captured.entries) {
      final rows = _db.select('SELECT m.*,e.reason AS extraction_reason FROM memory_messages m '
          'JOIN memory_events e ON e.seq=m.event_seq '
          'WHERE m.id=? AND m.source_rev=? AND m.scope=? AND $_conversationText '
          'AND (m.first_seq>? OR (?=1 AND e.state=\'pending\'))', [
        entry.key,
        entry.value,
        'real',
        cutoff,
        pendingExtract ? 1 : 0,
      ]);
      if (rows.isNotEmpty) sources.add(Map<String, Object?>.from(rows.single));
    }
    sources.sort((a, b) => (a['first_seq'] as int).compareTo(b['first_seq'] as int));
    return _agentSourcesForScope(
      sources,
      characterId,
      claim['kind'] as String,
      localDay: claim['local_day'] as String?,
    );
  }

  List<MemoryRow> _agentMaintenancePresentations(Row claim, String? characterId) {
    final scopes = jsonDecode(claim['scope_presentations'] as String) as Map<String, dynamic>;
    final captured = (scopes[characterId ?? ''] as List).cast<String>().toSet();
    return [
      for (final ticket in _agentPresentationCandidates(_agentMaintenanceSources(claim, characterId), characterId))
        if (captured.contains(ticket['id'])) ticket,
    ];
  }

  List<MemoryRow> _agentPresentationCandidates(List<MemoryRow> sources, String? characterId) {
    if (characterId == null) return const [];
    final sourceIds = sources.map((row) => row['id']).toSet();
    final users = sources.where((row) => row['role'] == 'user').toList();
    if (users.isEmpty) return const [];
    final latest = users.map((row) => row['said_at_utc'] as int).reduce(math.max);
    final latestSeq = users.map((row) => row['first_seq'] as int).reduce(math.max);
    final result = <MemoryRow>[];
    for (final ticket in _db.select(
      'SELECT * FROM memory_affinity_presentations WHERE character_id=? '
      'AND (answer_from_seq<=? OR (answer_from_seq IS NULL AND presented_at_ms<=?)) ORDER BY presented_at_ms,id',
      [characterId, latestSeq, latest],
    )) {
      if (ticket['assistant_source_id'] != null) {
        if (sourceIds.contains(ticket['assistant_source_id'])) result.add(Map<String, Object?>.from(ticket));
        continue;
      }
      final followup = _db.select(
        '''
        SELECT c.id FROM memory_followups f JOIN memory_cards c ON c.id=f.card_id
          JOIN memory_messages m ON m.id=f.message_id
          LEFT JOIN memory_messages support ON support.id=f.support_message_id
        WHERE f.id=? AND f.state='asked' AND c.status!='withdrawn'
          AND (c.character_id IS NULL OR c.character_id=?)
          AND (m.character_id IS NULL OR m.character_id=?)
          AND (f.support_message_id IS NULL OR support.character_id IS NULL OR support.character_id=?)
      ''',
        [ticket['opportunity_id'], characterId, characterId, characterId],
      );
      if (followup.isNotEmpty && _memoryReferencesCurrent(followup.single['id'] as String)) {
        result.add(Map<String, Object?>.from(ticket));
      }
    }
    return result;
  }

  List<MemoryRow> _agentSourcesForScope(
    List<MemoryRow> sources,
    String? characterId,
    String kind, {
    String? localDay,
  }) {
    final screenEnabled = screenMemoryEnabled;
    return [
      for (final source in sources)
        if (source['extraction_reason'] != 'history_cutoff' &&
            (!isCompanionScreenMemorySource(source) ||
                (screenEnabled && source['extraction_reason'] != 'screen_memory_disabled')) &&
            (characterId == null
                ? (source['role'] == 'user' || isCompanionScreenMemorySource(source)) &&
                      (kind == 'organize' ? _agentSourceOnDay(source, localDay!) : source['character_id'] == null)
                : source['character_id'] == characterId))
          if (_memorySourceView(source) case final view when !_hasEmptyExcludedQuotes(view)) view,
    ];
  }

  bool _agentSourceOnDay(MemoryRow source, String localDay) =>
      source['scope'] == 'real' &&
      _memoryLocalDay(source['said_at_utc'] as int, source['offset_minutes'] as int) == localDay;

  void _advanceAgentMaintenanceCommit(Row turn, Set<String> changed, MemoryRow? invitationSource) {
    if (turn['origin_kind'] == 'chat') return;
    final claim = _agentClaim(turn['claim_id'] as String);
    if (turn['origin_kind'] == 'extract' && changed.isNotEmpty) {
      _recordExtractionWrites(turn, claim['event_sequences'] as String, changed, invitationSource);
    }
    final ids = {..._agentIds(claim['changed_cards'] as String), ...changed};
    final revisions = _agentRevisions(claim['card_revisions'] as String);
    final scopes = (jsonDecode(claim['scope_card_revisions'] as String) as Map<String, dynamic>).map(
      (key, value) => MapEntry(key, (value as Map<String, dynamic>).cast<String, int>()),
    );
    for (final id in changed) {
      final cards = _db.select('SELECT row_rev,character_id FROM memory_cards WHERE id=?', [id]);
      if (cards.isEmpty) {
        revisions.remove(id);
        for (final scope in scopes.values) {
          scope.remove(id);
        }
      } else {
        if (turn['origin_kind'] == 'organize') {
          // The keeper's own output is not a fresh input on tomorrow's tick.
          _db.execute('UPDATE memory_cards SET maintenance_row_rev=row_rev WHERE id=?', [id]);
        }
        revisions[id] = cards.single['row_rev'] as int;
        for (final scope in scopes.entries) {
          if (cards.single['character_id'] == null || cards.single['character_id'] == scope.key) {
            scope.value[id] = cards.single['row_rev'] as int;
          }
        }
      }
    }
    _db.execute(
      'UPDATE memory_agent_maintenance_claims SET control_revision=?,memory_revision=?,changed_cards=?,'
      'card_revisions=?,scope_card_revisions=? WHERE id=?',
      [
        archive['control_revision'],
        archive['memory_revision'],
        jsonEncode(ids.toList()..sort()),
        _canonicalJson(revisions),
        _canonicalJson(scopes),
        claim['id'],
      ],
    );
  }

  void _migrateAgentMemory16() {
    // Back up values without FKs, then drop the child before its parent. This
    // does not rely on SQLite rename rewriting a live call/task reference.
    _db.execute('CREATE TEMP TABLE agent_turns_before16 AS SELECT * FROM memory_agent_turns');
    _db.execute('CREATE TEMP TABLE agent_calls_before16 AS SELECT * FROM memory_agent_calls');
    _db.execute('DROP TABLE memory_agent_calls');
    _db.execute('DROP TABLE memory_agent_turns');
    _db.execute(_agentMaintenanceSchema16);
    _db.execute('''
      INSERT INTO memory_agent_turns(
        id,origin_kind,source_message_id,source_rev,claim_id,character_id,archive_id,memory_revision,
        control_revision,shown_cards,changed_cards,closed)
      SELECT t.id,'chat',t.source_message_id,t.source_rev,NULL,m.character_id,a.id,a.memory_revision,
        t.control_revision,t.shown_cards,t.changed_cards,t.closed
      FROM agent_turns_before16 t JOIN memory_messages m ON m.id=t.source_message_id
        CROSS JOIN memory_archive a
    ''');
    _db.execute('''
      INSERT INTO memory_agent_calls(
        turn_id,call_id,tool_name,input_sha256,item_no,state,code,target_id,changed_cards,
        before_control_revision,after_control_revision,task_id,task_rev)
      SELECT turn_id,call_id,tool_name,input_sha256,item_no,state,code,target_id,changed_cards,
        before_control_revision,after_control_revision,task_id,task_rev FROM agent_calls_before16
    ''');
    _db.execute('DROP TABLE agent_calls_before16');
    _db.execute('DROP TABLE agent_turns_before16');
  }
}

const _agentMaintenanceSchema16 = '''
CREATE TABLE memory_agent_maintenance_claims (
  id TEXT PRIMARY KEY, kind TEXT NOT NULL CHECK(kind IN ('extract','organize')),
  archive_id TEXT NOT NULL, control_revision INTEGER NOT NULL, memory_revision INTEGER NOT NULL,
  source_revisions TEXT NOT NULL, event_sequences TEXT NOT NULL, card_revisions TEXT NOT NULL,
  scope_card_revisions TEXT NOT NULL, scope_presentations TEXT NOT NULL, scope_characters TEXT NOT NULL, completed_scopes TEXT NOT NULL,
  changed_cards TEXT NOT NULL, local_day TEXT, zone_id TEXT,
  created_at_ms INTEGER NOT NULL,
  state TEXT NOT NULL CHECK(state IN ('claimed','finished','interrupted','not_sent')),
  CHECK(kind!='organize' OR local_day IS NOT NULL)
);
CREATE UNIQUE INDEX memory_agent_organize_day
  ON memory_agent_maintenance_claims(local_day) WHERE kind='organize' AND state!='not_sent';
CREATE TABLE memory_agent_turns (
  id TEXT PRIMARY KEY, origin_kind TEXT NOT NULL CHECK(origin_kind IN ('chat','extract','organize')),
  source_message_id TEXT REFERENCES memory_messages(id) ON DELETE CASCADE, source_rev INTEGER,
  claim_id TEXT REFERENCES memory_agent_maintenance_claims(id),
  character_id TEXT REFERENCES memory_characters(id),
  archive_id TEXT NOT NULL, memory_revision INTEGER NOT NULL, control_revision INTEGER NOT NULL,
  shown_cards TEXT NOT NULL, changed_cards TEXT NOT NULL,
  closed INTEGER NOT NULL DEFAULT 0 CHECK(closed IN (0,1)),
  UNIQUE(source_message_id,source_rev),
  CHECK((origin_kind='chat' AND source_message_id IS NOT NULL AND source_rev IS NOT NULL AND claim_id IS NULL)
    OR (origin_kind IN ('extract','organize') AND source_message_id IS NULL AND source_rev IS NULL AND claim_id IS NOT NULL))
);
CREATE UNIQUE INDEX memory_agent_claim_scope
  ON memory_agent_turns(claim_id,COALESCE(character_id,'')) WHERE claim_id IS NOT NULL;
CREATE TABLE memory_agent_calls (
  turn_id TEXT NOT NULL REFERENCES memory_agent_turns(id) ON DELETE CASCADE,
  call_id TEXT NOT NULL, tool_name TEXT NOT NULL, input_sha256 TEXT NOT NULL,
  item_no INTEGER NOT NULL, state TEXT NOT NULL CHECK(state IN ('pending','applied','ignored','accepted')),
  code TEXT, target_id TEXT, changed_cards TEXT NOT NULL,
  before_control_revision INTEGER NOT NULL, after_control_revision INTEGER NOT NULL,
  task_id TEXT, task_rev INTEGER,
  PRIMARY KEY(turn_id,call_id)
);
CREATE TABLE memory_agent_maintenance_requests (
  request_id TEXT PRIMARY KEY REFERENCES memory_requests(id),
  turn_id TEXT NOT NULL REFERENCES memory_agent_turns(id),
  claim_id TEXT NOT NULL REFERENCES memory_agent_maintenance_claims(id)
);
CREATE INDEX memory_agent_claim_requests ON memory_agent_maintenance_requests(claim_id,request_id);
''';
