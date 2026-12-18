import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_agent_tools.dart';
import 'package:dsh_app/companion/companion_context.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_app/companion/companion_mind.dart';
import 'package:dsh_client/companion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

const _usage = {
  'input_tokens': 20,
  'cache_read_input_tokens': 0,
  'cache_creation_input_tokens': 0,
  'output_tokens': 12,
};

http.Response _reply(String text) => http.Response(
  [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 100},
      },
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': text},
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
      'usage': _usage,
    },
    {'type': 'message_stop'},
  ].map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
  200,
  headers: {'content-type': 'text/event-stream; charset=utf-8'},
);

class _Harness {
  _Harness(this.dir) {
    db = sqlite3.open('${dir.path}/memory.sqlite');
    store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    memory = CompanionMemoryOwner(
      store,
      CompanionLocal.at(Directory('${dir.path}/local')),
      nowMilliseconds: () => now,
    );
  }

  final Directory dir;
  late final Database db;
  late final CompanionMemoryStore store;
  late final CompanionMemoryOwner memory;
  int now = DateTime.utc(2026, 10, 2, 10).millisecondsSinceEpoch;

  void say(String id, String text, {int offsetMinutes = 0}) {
    store.submitMessage(
      id: id,
      sessionId: 'chat-1',
      text: text,
      saidAtUtc: now,
      offsetMinutes: offsetMinutes,
    );
  }

  void seedYesterdayCard(String id, String text, {int offsetMinutes = 0}) {
    say(id, text, offsetMinutes: offsetMinutes);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (t) => t.runes.length)!;
    final proposal = parseExtractionProposal(
      jsonEncode({
        'schema_version': 2,
        'batch_id': batch.id,
        'covered_message_ids': [id],
        'completion': 'complete',
        'operations': [
          {
            'op': 'create',
            'kind': 'episode',
            'text': text,
            'keywords': ['港口'],
            'evidence': [
              {'message_id': id, 'quote': text},
            ],
          },
        ],
      }),
      batch,
    );
    expect(store.commitExtraction(batch, proposal), isTrue);
  }

  CompanionMemoryWorker makeWorker(CompanionLightMemoryTransport Function() transport) => CompanionMemoryWorker(
    store: store,
    transport: transport,
    nowMilliseconds: () => now,
    estimateTokens: estimateCompanionMemoryTokens,
    maintenanceTools: (turn, current, committed) => CompanionAgentMemoryTools.maintenance(
      memory: memory,
      turn: turn,
      isCurrent: current,
      onMaintenanceCommitted: committed,
      forgottenNotice: '',
    ),
  );

  void close() {
    memory.dispose();
  }
}

void main() {
  test('organize idle short-circuits before merge/transport and invalidates on localDay rollover or store change', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-mem-idle-');
    final h = _Harness(dir);
    addTearDown(() {
      h.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    var transportCalls = 0;
    final route = CompanionLightMemoryTransport(
      mind: const CompanionMind.deepseek(apiKey: 'test-key'),
      client: () => MockClient((_) async => _reply('Done.')),
    );
    final worker = h.makeWorker(() {
      transportCalls++;
      return route;
    });

    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(transportCalls, 1);

    // Repeated ticks on the same unchanged day skip transport().
    h.now += const Duration(minutes: 5).inMilliseconds;
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(transportCalls, 1);

    // Advancing past local midnight invalidates the idle cache.
    h.now += const Duration(days: 1).inMilliseconds;
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(transportCalls, 2);

    // A new message bumps next_seq and invalidates the idle cache.
    h.say('fresh-source', '今天去海边看日落了。', offsetMinutes: 480);
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(transportCalls, 3);
  });

  test('organize idle short-circuit unlocks at DB claim created_at_ms + 24h even after worker restart', () async {
    final dir = Directory.systemTemp.createTempSync('dsh-mem-cooldown-');
    final h = _Harness(dir);
    addTearDown(() {
      h.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final t0 = DateTime.utc(2026, 10, 2, 0, 10).millisecondsSinceEpoch;
    h.now = t0 - const Duration(hours: 12).inMilliseconds;
    h.seedYesterdayCard('yesterday-source', '昨天在港口边听了一整晚潮声。');
    h.now = t0;

    var transportCalls = 0;
    final route = CompanionLightMemoryTransport(
      mind: const CompanionMind.deepseek(apiKey: 'test-key'),
      client: () => MockClient((_) async {
        // Simulate request sent_at_ms occurring 15s after claim.created_at_ms.
        h.now += const Duration(seconds: 15).inMilliseconds;
        return _reply('Nothing further to save.');
      }),
    );

    final beforeRestart = h.makeWorker(() {
      transportCalls++;
      return route;
    });
    expect(await beforeRestart.consolidate(offsetMinutes: 0), CompanionMemoryWork.committed);
    expect(transportCalls, 1);

    // Simulate app restart with a fresh CompanionMemoryWorker instance (no in-memory _lastOrganizeClaimAtMs).
    final afterRestart = h.makeWorker(() {
      transportCalls++;
      return route;
    });

    // At T0 + 23h in UTC-2, localDay is still 2026-10-01 and 24h cooldown blocks organize.
    h.now = t0 + const Duration(hours: 23).inMilliseconds;
    expect(await afterRestart.consolidate(offsetMinutes: -120), CompanionMemoryWork.idle);
    expect(transportCalls, 2);

    // Still inside 24h window: short-circuits without calling transport().
    h.now = t0 + const Duration(hours: 23, minutes: 30).inMilliseconds;
    expect(await afterRestart.consolidate(offsetMinutes: -120), CompanionMemoryWork.idle);
    expect(transportCalls, 2);

    // At T0 + 24h + 5s (after DB claim.created_at_ms + 24h, BEFORE sent_at_ms + 24h):
    // localDay in UTC-2 is still 2026-10-01, yet the DB claim cooldown expired -> must unlock!
    h.now = t0 + const Duration(hours: 24, seconds: 5).inMilliseconds;
    expect(await afterRestart.consolidate(offsetMinutes: -120), CompanionMemoryWork.idle);
    expect(transportCalls, 3);
  });
}
