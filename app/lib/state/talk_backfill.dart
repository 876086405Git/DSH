// Reads back, once per source, the turns from before 过去一年的对话 began
// counting (talk_days_state.dart): the tavern's own records, the companion
// room's, and the chats each host keeps — the person's own prompts, not the
// context the app adds, and in a fork only those after it split off. It runs
// when the heatmap is opened, and the squares fill in as each chat is read. A
// host that can't be read is tried again the next time.

import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../companion/companion_memory.dart';
import '../companion/companion_state.dart';
import '../tavern/tavern_provider.dart';
import 'connection_state.dart';
import 'fork_prompt_receipt.dart';
import 'hosts_state.dart';
import 'talk_days_state.dart';
import 'visit_days_state.dart';

final talkBackfillProvider = Provider<TalkBackfill>(TalkBackfill.new);

class TalkBackfill {
  TalkBackfill(this._ref);

  final Ref _ref;
  Future<void>? _running;

  static const _tavern = 'tavern';
  static const _companion = 'companion';

  /// A bound on one host's reading back: pages of history, across its chats.
  static const _pages = 2000;

  /// Reads back what hasn't been yet: the tavern, the companion room, and the
  /// active host's chats. One run at a time.
  Future<void> run() => _running ??= _run().whenComplete(() => _running = null);

  Future<void> _run() async {
    final talk = _ref.read(talkDaysProvider.notifier);
    await talk.ready;
    final now = _ref.read(visitClockProvider)();
    // The heatmap's 53 weeks; counting has covered everything since [to].
    final from = DateTime(now.year, now.month, now.day - 7 * 53);
    final to = talk.since;
    final host = _ref.read(activeHostProvider);
    final hostSource = 'host:${host.kind.name}:${host.id}';
    if (!to.isAfter(from) || (talk.filled(_tavern) && talk.filled(_companion) && talk.filled(hostSource))) return;
    talk.filling = true;
    try {
      String? support;
      try {
        support = (await getApplicationSupportDirectory()).path;
      } on Object {
        // No app folder here (tests): only the host's chats.
      }
      if (support != null && !talk.filled(_tavern)) await _guard(() => _fillTavern(talk, support!, from, to));
      // Her lines are counted from her own records, so her sessions (any she
      // was ever bound to) are skipped on the host.
      var hers = <String>{};
      if (support != null) {
        await _guard(() async {
          final lines = await _companionLines(support!, from, to);
          hers = {
            for (final line in lines) ...[line.sessionId, ?line.hostSessionId],
          };
          if (!talk.filled(_companion)) {
            talk.fill(_companion, _byDay([
              for (final line in lines)
                // The day where she was, as she heard it.
                DateTime.fromMillisecondsSinceEpoch(line.saidAtUtc + line.offsetMinutes * 60000, isUtc: true),
            ]), done: true);
          }
        });
      }
      if (!talk.filled(hostSource)) await _guard(() => _fillHost(talk, hostSource, host, hers, from, to));
    } finally {
      if (_ref.mounted) talk.filling = false;
    }
  }

  /// A source that fails is left for next time; the others go on.
  static Future<void> _guard(Future<void> Function() read) async {
    try {
      await read();
    } on Object {
      // Not marked as read back: tried again the next time.
    }
  }

  static Map<int, int> _byDay(Iterable<DateTime> times) {
    final days = <int, int>{};
    for (final time in times) {
      final day = dayKey(time);
      days[day] = (days[day] ?? 0) + 1;
    }
    return days;
  }

  Future<void> _fillTavern(TalkDaysController talk, String support, DateTime from, DateTime to) async {
    // Never opened: nothing to read yet, and opening it would make one. Left
    // for next time, in case a backup brings one back.
    if (!File('$support/tavern/tavern.sqlite3').existsSync()) return;
    final times = await _ref.read(tavernProvider).sentTimes(from, to);
    talk.fill(_tavern, _byDay(times.map((time) => time.toLocal())), done: true);
  }

  Future<List<({int saidAtUtc, int offsetMinutes, String sessionId, String? hostSessionId})>> _companionLines(
    String support,
    DateTime from,
    DateTime to,
  ) async {
    final root = '$support/companion';
    if (!File('$root/memory.sqlite').existsSync()) return const [];
    final memory = await _ref.read(companionMemoryOwnerProvider(root).future);
    return memory.store.sentLines(from.millisecondsSinceEpoch, to.millisecondsSinceEpoch);
  }

  Future<void> _fillHost(
    TalkDaysController talk,
    String source,
    HostRef host,
    Set<String> hers,
    DateTime from,
    DateTime to,
  ) async {
    // Read back from [host] only while it is the one connected.
    bool current() => _ref.mounted && _ref.read(activeHostProvider) == host;
    if (!current()) return;
    final client = _ref.read(activeConnectionProvider).value?.client;
    if (client == null) return; // Not connected yet: next time.
    final isHers = _ref.read(companionSessionFilterProvider);
    final turns = <int, int>{};
    var pages = 0;
    for (final session in await client.listSessions()) {
      if (session.blank || session.isSubagent || session.updatedAt.isBefore(from)) continue;
      if (hers.contains(session.sessionId) || isHers(host, session.sessionId)) continue;
      try {
        pages += await _readSession(client, session.sessionId, from, to, turns, _pages - pages);
      } on DshRemoteException catch (error) {
        // Gone from the host: the others still count. Anything else may pass,
        // so the host is read again next time.
        if (error.code != 'session/not-found') rethrow;
      }
      if (!current()) return;
      talk.fill(source, turns);
      // Bounded, so a vast history can't keep it reading: what's past it stays out.
      if (pages >= _pages) break;
    }
    if (current()) talk.fill(source, turns, done: true);
  }

  /// Adds one chat's own prompts in [from, to) to [turns], newest first, and
  /// returns the pages it took.
  static Future<int> _readSession(
    DshClient client,
    String sessionId,
    DateTime from,
    DateTime to,
    Map<int, int> turns,
    int budget,
  ) async {
    final cut = await client.projections(sessionId);
    if (cut == null || cut.asOfSeq < 0) return 0;
    int? before;
    var pages = 0;
    while (pages < budget) {
      final page = await client.history(sessionId, throughSeq: cut.asOfSeq, beforeSeq: before, maxMessages: 500);
      pages++;
      if (page.events.isEmpty) break;
      final events = [...page.events]..sort((a, b) => b.seq.compareTo(a.seq));
      if (!countOwnPrompts(events, from, to, turns)) break;
      final oldest = events.last.seq;
      if (!page.hasMore || (before != null && oldest >= before)) break;
      before = oldest;
    }
    return pages;
  }
}

/// Adds the person's own prompts among [newestFirst] (a page of one chat's
/// history) sent in [from, to) to [turns], by day. False once the rest is
/// older: copied in by a fork, or before [from].
@visibleForTesting
bool countOwnPrompts(Iterable<SessionLogEvent> newestFirst, DateTime from, DateTime to, Map<int, int> turns) {
  for (final event in newestFirst) {
    if (event.type == forkSeedBoundary || event.time.isBefore(from)) return false;
    if (event is UserMessageEvent && isOwnPrompt(event) && event.time.isBefore(to)) {
      final day = dayKey(event.time.toLocal());
      turns[day] = (turns[day] ?? 0) + 1;
    }
  }
  return true;
}
