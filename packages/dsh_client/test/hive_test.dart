import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/src/hive/feed.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:test/test.dart';

/// A node fed the recorded steps; what it answers is collected in [out].
class _Replayed {
  _Replayed(this.id) {
    start([]);
  }

  final String id;
  late HiveNode node;
  var out = <Object?>[];
  var _clock = 0, _minted = 0;
  num at = 0;

  void start(List<List<Map<String, Object?>>> journal) => node = HiveNode(
    id,
    journal: journal,
    now: () => at,
    clock: () => ++_clock,
    mint: () => '$id${++_minted}',
    onMessage: (from, body) {
      out.add(['message', from, body]);
      return body;
    },
  );

  void run(List<Object?> what) {
    switch (what) {
      case ['link', final String peer]:
        node.link(peer, (frame) => out.add(['frame', peer, frame]));
      case ['down', final String peer]:
        node.links[peer]?.down();
      case ['receive', final String from, final List<Object?> frame]:
        node.links[from]?.receive(frame);
      case ['put', final String feed, final body, final notes]:
        node.feed(feed, maxEntries: 6).append(body, notes as Map<String, Object?>?);
      case ['send', final String to, final body]:
        node.send(to, body);
      case ['listen', final String from]:
        node.listen(from);
      case ['read', final String feed]:
        node.subscribe(
          feed,
          (entries, change) => out.add(['entries', feed, entries, change.reset, change.head]),
          onGone: () => out.add(['gone', feed]),
        );
      case ['restart', final List<Object?> journal]:
        start(_journal(journal));
      default:
        throw StateError('unknown step $what');
    }
  }
}

List<List<Map<String, Object?>>> _journal(Object? json) => [
  for (final rows in json! as List<Object?>)
    [for (final row in rows! as List<Object?>) (row! as Map<String, Object?>).cast<String, Object?>()],
];

void main() {
  final traces = jsonDecode(File('test/fixtures/hive_conformance.json').readAsStringSync()) as List<Object?>;

  for (final (index, trace) in traces.cast<Map<String, Object?>>().indexed) {
    test('does what the Host does, recording $index', () async {
      final replayed = _Replayed(trace['node']! as String);
      for (final (n, step) in (trace['steps']! as List<Object?>).cast<Map<String, Object?>>().indexed) {
        replayed
          ..at = step['at']! as num
          ..out = []
          ..run(step['do']! as List<Object?>);
        await Future<void>.delayed(Duration.zero);
        expect(jsonDecode(jsonEncode(replayed.out)), step['out'], reason: 'step $n: ${step['do']}');
      }
      expect(jsonDecode(jsonEncode(replayed.node.journal)), trace['journal']);
    });
  }

  test('a compacted feed still leads a late reader to the current state', () {
    final feed = Feed(epoch: 'e')
      ..append('a', {'k': 'draft'})
      ..append('b', {'k': 'draft'})
      ..append('ab', {'x': 'draft'})
      ..append('next');
    expect([for (final entry in feed.after(1)) entry.body], ['ab', 'next']);
    expect([for (final entry in feed.after(0)) entry.pos], [3, 4]);
  });

  test('who may not read a feed does not get it through this node either', () async {
    final a = HiveNode('A'), c = HiveNode('C');
    final b = HiveNode('B', may: (peer, feed) => peer != 'C' || !feed.endsWith('/s'));
    a.feed('s').append('not for C');
    a.feed('hive').append('for all');
    _wire(a, b);
    _wire(b, c);
    await _settle();
    final got = <Object?>[];
    var gone = false;
    c
      ..subscribe(
        'A/s',
        (entries, _) => got.addAll([for (final entry in entries) entry.body]),
        onGone: () => gone = true,
      )
      ..subscribe('A/hive', (entries, _) => got.addAll([for (final entry in entries) entry.body]));
    await _settle();
    expect(got, ['for all']);
    expect(gone, isTrue, reason: 'to C there is no such feed');
  });

  test('clock rollback on restart raises self-card seq above earlier life and ignores duplicate stale card', () async {
    final b = HiveNode('B'), c = HiveNode('C');
    // Both B and C hold an earlier life of A with seq far ahead of A's rolled-back clock.
    final seedB = b.link('seed', (_) {});
    seedB.receive([
      'node',
      'A',
      1000,
      ['B'],
      'old-boot',
    ]);
    seedB.down();
    final seedC = c.link('seed', (_) {});
    seedC.receive([
      'node',
      'A',
      1000,
      ['B'],
      'old-boot',
    ]);
    seedC.down();

    var rivalFired = false;
    final a = HiveNode('A', clock: () => 500, mint: () => 'new-boot', onRival: () => rivalFired = true);
    a.feed('hive').append('alive');

    _wire(a, b);
    await _settle();

    expect(a.retired, isFalse);
    expect(rivalFired, isFalse);
    expect(a.cards['A']!.seq, greaterThan(1000));
    expect(b.cards['A']!.seq, a.cards['A']!.seq);
    expect(b.cards['A']!.boot, 'new-boot');

    final received = <Object?>[];
    b.subscribe('A/hive', (entries, _) => received.addAll([for (final e in entries) e.body]));
    await _settle();
    expect(received, ['alive']);

    // A duplicate delivery of the same dead earlier-life card from another peer must not retire A.
    _wire(a, c);
    await _settle();
    expect(a.retired, isFalse);
    expect(rivalFired, isFalse);
    expect(c.cards['A']!.boot, 'new-boot');
    expect(c.cards['A']!.seq, greaterThan(1000));

    // A genuinely live rival answering back with a higher seq still retires A.
    a.links['B']!.receive([
      'node',
      'A',
      a.cards['A']!.seq + 1,
      ['B'],
      'old-boot',
    ]);
    expect(a.retired, isTrue);
    expect(rivalFired, isTrue);
  });

  test('same-seq earlier-life card with a different boot still triggers seq bump', () async {
    final b = HiveNode('B');
    // Seed B with an earlier life of A whose seq exactly equals A's post-link self seq (501).
    final seed = b.link('seed', (_) {});
    seed.receive([
      'node',
      'A',
      501,
      ['B'],
      'old-boot',
    ]);
    seed.down();

    final a = HiveNode('A', clock: () => 500, mint: () => 'new-boot');
    a.feed('hive').append('same-ms-alive');

    _wire(a, b);
    await _settle();

    expect(a.retired, isFalse);
    expect(a.cards['A']!.seq, greaterThan(501));
    expect(b.cards['A']!.seq, a.cards['A']!.seq);
    expect(b.cards['A']!.boot, 'new-boot');

    final received = <Object?>[];
    b.subscribe('A/hive', (entries, _) => received.addAll([for (final e in entries) e.body]));
    await _settle();
    expect(received, ['same-ms-alive']);
  });

  test('closing a full subscription releases the link for a waiting one', () async {
    final a = HiveNode('A'), out = <List<Object?>>[];
    a.feed('big').append('x' * 20000);
    a.feed('small').append('next');
    final link = a.link('B', out.add);
    link.receive(['open', 1, 'A/big']);
    link.receive(['open', 2, 'A/small']);
    await _settle();
    bool delivered() => out.any((f) => f[0] == 'data' && f[1] == 2 && (f[2]! as List).isNotEmpty);
    expect(delivered(), isFalse);
    link.receive(['close', 1]);
    await _settle();
    expect(delivered(), isTrue);
  });

  test('a relay only acknowledges upstream and trims addressed entries after the slowest reader finishes', () async {
    final a = HiveNode('A'), relay = HiveNode('R');
    a.send('B', 'first');
    a.send('B', 'second');
    _wire(a, relay);
    final link = relay.link('B', (_) {});
    await _settle();
    link.receive(['open', 1, 'A/to/B']);
    link.receive(['open', 2, 'A/to/B']);
    await _settle();
    final epoch = a.feed('to/B').epoch;

    // Fast reader finishes both entries; slow reader has not acknowledged anything yet.
    link.receive(['ack', 1, epoch, 2]);
    await _settle();
    expect(a.feed('to/B').floor, 0);

    // Slow reader advances to 1: upstream and relay may forget 1, but must retain 2.
    link.receive(['ack', 2, epoch, 1]);
    await _settle();
    expect(a.feed('to/B').floor, 1);

    // Slow reader leaves: remaining reader already finished 2, so upstream and relay trim to 2.
    link.receive(['close', 2]);
    await _settle();
    expect(a.feed('to/B').floor, 2);

    final late = <List<Object?>>[];
    final other = relay.link('C', late.add);
    other.receive(['open', 3, 'A/to/B']);
    await _settle();
    expect(late.where((f) => f.first == 'data').first[2], isEmpty);
  });

  test('stale acks and closes during an epoch reset cannot trim or acknowledge new entries', () async {
    final relay = HiveNode('R');
    final toA = <List<Object?>>[];
    final toB = <List<Object?>>[];
    final upstream = relay.link('A', toA.add);
    final down = relay.link('B', toB.add);
    down.receive(['open', 1, 'A/to/B']);
    final openFrame = toA.firstWhere((f) => f[0] == 'open' && f[2] == 'A/to/B');
    final subCh = openFrame[1]! as int;

    upstream.receive([
      'data',
      subCh,
      [
        [1, 'old-1'],
        [2, 'old-2'],
        [3, 'old-3'],
      ],
      {'head': 3, 'epoch': 'e1', 'floor': 0},
    ]);
    await _settle();
    down.receive(['ack', 1, 'e1', 3]);
    expect(toA.where((f) => f[0] == 'ack').last, ['ack', subCh, 'e1', 3]);

    // A second reader joins at the old watermark; then upstream resets to a new epoch.
    down.receive([
      'open',
      2,
      'A/to/B',
      {'epoch': 'e1', 'after': 3, 'done': 3},
    ]);
    upstream.receive([
      'data',
      subCh,
      [
        [1, 'new-1'],
      ],
      {'head': 1, 'epoch': 'e2', 'floor': 0},
    ]);

    // Before the pump runs, both a stale ack from the old epoch and closing reader 2 must be harmless.
    down.receive(['ack', 1, 'e1', 3]);
    down.receive(['close', 2]);
    await _settle();
    expect(toA.where((f) => f[0] == 'ack' && f[2] == 'e2'), isEmpty);

    // The new entry is still held for reader 1 (and a fresh reader).
    final check = <List<Object?>>[];
    final observer = relay.link('C', check.add);
    observer.receive(['open', 9, 'A/to/B']);
    await _settle();
    expect(check.where((f) => f[0] == 'data').first[2], [
      [1, 'new-1'],
    ]);
    observer.receive(['close', 9]);

    // Only an ack for the new epoch advances upstream.
    down.receive(['ack', 1, 'e1', 1]);
    expect(toA.where((f) => f[0] == 'ack' && f[2] == 'e2'), isEmpty);
    down.receive(['ack', 1, 'e2', 1]);
    expect(toA.where((f) => f[0] == 'ack' && f[2] == 'e2').single, ['ack', subCh, 'e2', 1]);
  });

  test('epoch reset with non-zero floor aligns reader done to floor and still waits for slowest reader', () async {
    final relay = HiveNode('R');
    final toA = <List<Object?>>[];
    final upstream = relay.link('A', toA.add);
    final down1 = relay.link('B1', (_) {});
    final down2 = relay.link('B2', (_) {});
    down1.receive(['open', 1, 'A/to/B']);
    down2.receive(['open', 1, 'A/to/B']);
    final subCh = toA.firstWhere((f) => f[0] == 'open' && f[2] == 'A/to/B')[1]! as int;

    upstream.receive([
      'data',
      subCh,
      [
        [6, 'sixth'],
      ],
      {'head': 6, 'epoch': 'e2', 'floor': 5},
    ]);
    await _settle();

    // Fast reader acks 6; slow reader has only been reset to floor 5, so 6 must NOT be acked upstream yet.
    down1.receive(['ack', 1, 'e2', 6]);
    expect(toA.where((f) => f[0] == 'ack' && f[2] == 'e2' && (f[3]! as int) >= 6), isEmpty);

    // Slow reader acks 6: upstream now receives ack 6.
    down2.receive(['ack', 1, 'e2', 6]);
    expect(toA.where((f) => f[0] == 'ack' && f[2] == 'e2').last, ['ack', subCh, 'e2', 6]);
  });

  test('unknown frame on an active channel does not trim an addressed feed', () async {
    final a = HiveNode('A');
    a.send('B', 'keep-me');
    final link = a.link('B', (_) {});
    link.receive(['open', 1, 'A/to/B', <String, Object?>{}]);
    await _settle();

    final epoch = a.feed('to/B').epoch;
    link.receive(['future-frame', 1, epoch, 1]);
    await _settle();
    expect(a.feed('to/B').floor, 0);

    link.receive(['ack', 1, epoch, 1]);
    await _settle();
    expect(a.feed('to/B').floor, 1);
  });
}

void _wire(HiveNode x, HiveNode y) {
  late final HiveLink toX;
  final toY = x.link(
    y.id,
    (frame) => scheduleMicrotask(() => toX.receive(jsonDecode(jsonEncode(frame)) as List<Object?>)),
  );
  toX = y.link(x.id, (frame) => scheduleMicrotask(() => toY.receive(jsonDecode(jsonEncode(frame)) as List<Object?>)));
}

Future<void> _settle() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
