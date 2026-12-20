// The App's reading of a room against the Host's (runtime/tests/room-conformance.test.mjs).
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  final recordings = (jsonDecode(File('test/fixtures/room_conformance.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();

  for (final (i, recording) in recordings.indexed) {
    test('recording $i looks the same here', () {
      final log = RoomLog();
      for (final json in recording['records'] as List) {
        final record = RoomRecord.fromJson(json)!;
        expect(log.know(record), isTrue);
        expect(log.know(record), isFalse);
      }
      final view = log.view();
      expect((view.title, view.paused), (recording['title'], recording['paused']));
      expect([for (final record in view.records) record.id], recording['order']);
      expect([
        for (final seat in view.seats.values)
          {'id': seat.id, 'agent': seat.agent, 'node': seat.node, 'label': seat.label},
      ], recording['seats']);
      expect([
        for (final task in view.tasks.values)
          {
            'id': task.id,
            'title': task.title,
            'details': task.details,
            'steps': task.steps,
            'needs': task.needs,
            'by': task.by,
            'state': task.state.name,
            'who': task.who,
            'step': task.step,
            'result': task.result,
            'question': task.question,
            'options': task.options,
            'answer': task.answer,
            'why': task.why,
            'since': task.since,
            'rev': task.rev,
            'time': task.time,
            'others': [
              for (final other in task.others) {'who': other.who, 'result': other.result},
            ],
          },
      ], recording['board']);
    });
  }

  test('a room can be seen as it was', () {
    final log = RoomLog();
    for (final json in recordings.first['records'] as List) {
      log.know(RoomRecord.fromJson(json)!);
    }
    final early = log.view(until: 5000);
    expect(early.records.every((record) => record.time <= 5000), isTrue);
    expect(early.records.length, lessThan(log.view().records.length));
    expect(identical(log.view(), log.view()), isTrue);
  });

  test('seat initial mode and seatMode records follow last-writer-wins in causal order', () {
    final records = [
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'fix', 'cwd': '/w'},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'mode': 'acceptEdits'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'you',
        'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'you',
        'seatMode': {'seat': 'claude', 'mode': 'bypassPermissions'},
      },
      {
        'id': '4.pc.z',
        'at': [4, 'pc'],
        'time': 4001,
        'by': 'you',
        'seatMode': {'seat': 'claude', 'mode': 'plan'},
      },
      {
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 5000,
        'by': 'you',
        'seatMode': {'seat': 'codex', 'mode': 'full-access'},
      },
      {
        'id': '6.pc.a',
        'at': [6, 'pc'],
        'time': 6000,
        'by': 'you',
        'seatMode': {'seat': 'ghost', 'mode': 'bypassPermissions'},
      },
    ];

    // Feed records in reverse order to verify CRDT order-independence.
    final log = RoomLog();
    for (final raw in records.reversed) {
      log.know(RoomRecord.fromJson(raw)!);
    }

    final view = log.view();
    expect(view.seats['claude']?.mode, 'plan', reason: 'same clock tie breaks by id (4.pc.z > 4.pc.a)');
    expect(view.seats['codex']?.mode, 'full-access');
    expect(view.seats.containsKey('ghost'), isFalse);

    // Time-travel before seatMode records sees initial seat mode.
    final early = log.view(until: 3500);
    expect((early.seats['claude']?.mode, early.seats['codex']?.mode), ('acceptEdits', null));
  });

  test('follow ignores cyclic `on` references without overflowing the stack', () {
    final raw = [
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'cycles', 'cwd': '/w'},
      },
      // Self-loop on add record, plus a valid child change.
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'on': '2.pc.a',
        'add': {'id': 't1', 'title': 'self loop', 'steps': <String>[], 'needs': <String>[]},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'codex',
        'task': 't1',
        'on': '2.pc.a',
        'change': {'state': 'doing', 'who': 'codex'},
      },
      // Multi-node cycle: 4.pc.a -> 5.pc.a -> 6.pc.a -> 4.pc.a, plus a competing finish branch.
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'you',
        'on': '6.pc.a',
        'add': {'id': 't2', 'title': 'multi cycle', 'steps': <String>[], 'needs': <String>[]},
      },
      {
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 5000,
        'by': 'claude',
        'task': 't2',
        'on': '4.pc.a',
        'change': {'state': 'doing', 'who': 'claude'},
      },
      {
        'id': '6.pc.a',
        'at': [6, 'pc'],
        'time': 6000,
        'by': 'claude',
        'task': 't2',
        'on': '5.pc.a',
        'change': {'step': 1},
      },
      {
        'id': '7.pc.a',
        'at': [7, 'pc'],
        'time': 7000,
        'by': 'codex',
        'task': 't2',
        'on': '4.pc.a',
        'change': {'state': 'done', 'who': 'codex', 'result': 'finished cleanly'},
      },
    ];

    for (final order in [raw, raw.reversed.toList()]) {
      final log = RoomLog();
      for (final json in order) {
        log.know(RoomRecord.fromJson(json)!);
      }
      final tasks = log.view().tasks;
      expect((tasks['t1']!.state, tasks['t1']!.who), (RoomTaskState.doing, 'codex'));
      expect(
        (tasks['t2']!.state, tasks['t2']!.who, tasks['t2']!.result),
        (RoomTaskState.done, 'codex', 'finished cleanly'),
      );
    }
  });

  test('RoomTask exposes forSeat, ignores unknown change.state, and clears question/options/answer on drop', () {
    final log = RoomLog();
    for (final json in [
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'fields', 'cwd': '/w'},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'add': {
          'id': 't1',
          'title': 'assigned',
          'for': 'codex',
          'steps': ['a', 'b'],
          'needs': <String>[],
        },
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'you',
        'add': {'id': 't2', 'title': 'unassigned', 'steps': <String>[], 'needs': <String>[]},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'codex',
        'task': 't1',
        'on': '2.pc.a',
        'change': {'state': 'doing', 'who': 'codex'},
      },
      {
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 5000,
        'by': 'codex',
        'task': 't1',
        'on': '4.pc.a',
        'change': {
          'state': 'need',
          'question': 'pick one?',
          'options': ['opt1', 'opt2'],
        },
      },
      {
        'id': '6.pc.a',
        'at': [6, 'pc'],
        'time': 6000,
        'by': 'you',
        'task': 't1',
        'on': '5.pc.a',
        'change': {'state': 'doing', 'answer': 'opt1'},
      },
      {
        'id': '7.pc.a',
        'at': [7, 'pc'],
        'time': 7000,
        'by': 'codex',
        'task': 't1',
        'on': '6.pc.a',
        'change': {'state': 'future_unknown', 'step': 1},
      },
    ]) {
      log.know(RoomRecord.fromJson(json)!);
    }

    var view = log.view();
    expect((view.tasks['t1']!.forSeat, view.tasks['t2']!.forSeat), ('codex', null));
    expect(
      (view.tasks['t1']!.state, view.tasks['t1']!.step, view.tasks['t1']!.question, view.tasks['t1']!.answer),
      (RoomTaskState.doing, 1, 'pick one?', 'opt1'),
    );
    expect(view.tasks['t1']!.options, ['opt1', 'opt2']);

    // Drop back to open clears stale question/options/answer.
    log.know(
      RoomRecord.fromJson({
        'id': '8.pc.a',
        'at': [8, 'pc'],
        'time': 8000,
        'by': 'codex',
        'task': 't1',
        'on': '7.pc.a',
        'change': {
          'state': 'open',
          'who': null,
          'why': 'hand off',
          'question': null,
          'options': <String>[],
          'answer': null,
        },
      })!,
    );
    view = log.view();
    expect(
      (
        view.tasks['t1']!.state,
        view.tasks['t1']!.who,
        view.tasks['t1']!.why,
        view.tasks['t1']!.question,
        view.tasks['t1']!.answer,
      ),
      (RoomTaskState.open, null, 'hand off', null, null),
    );
    expect(view.tasks['t1']!.options, isEmpty);
  });

  test('RoomView tracks finished, allFinished, and settled across review and follow-up turns', () {
    final records = <Map<String, Object?>>[
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'review', 'cwd': '/w', 'each': true},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'add': {'id': 't1', 'title': 'a'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'you',
        'add': {'id': 't2', 'title': 'b'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'claude',
        'task': 't1',
        'on': '2.pc.a',
        'change': {'state': 'done', 'who': 'claude', 'result': 'ok1'},
      },
      {
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 5000,
        'by': 'dsh',
        'task': 't2',
        'on': '3.pc.a',
        'change': {'state': 'done', 'who': 'dsh', 'result': 'ok2'},
      },
    ];
    final log = RoomLog();
    for (final raw in records) {
      log.know(RoomRecord.fromJson(raw)!);
    }
    expect((log.view().finished, log.view().allFinished, log.view().settled), (0, false, false));

    // #finish triggers closing review: allFinished becomes true, settled stays false until closing word.
    log.know(
      RoomRecord.fromJson({
        'id': '6.pc.a',
        'at': [6, 'pc'],
        'time': 6000,
        'by': 'claude',
        'finished': 2,
      })!,
    );
    expect((log.view().finished, log.view().allFinished, log.view().settled), (2, true, false));

    // Intermediate peer question does not settle the room.
    log.know(
      RoomRecord.fromJson({
        'id': '7.pc.a',
        'at': [7, 'pc'],
        'time': 7000,
        'by': 'claude',
        'say': 'confirm detail?',
        'to': ['dsh'],
      })!,
    );
    expect(log.view().settled, isFalse);

    // Closing reply to the person settles the room.
    log.know(
      RoomRecord.fromJson({
        'id': '8.pc.a',
        'at': [8, 'pc'],
        'time': 8000,
        'by': 'claude',
        'say': 'combined conclusion',
        'to': ['you'],
      })!,
    );
    expect(log.view().settled, isTrue);

    // Adding a follow-up task reopens the room until a new finished + closing word arrives.
    log.know(
      RoomRecord.fromJson({
        'id': '9.pc.a',
        'at': [9, 'pc'],
        'time': 9000,
        'by': 'claude',
        'add': {'id': 't3', 'title': 'fix'},
      })!,
    );
    expect((log.view().finished, log.view().allFinished, log.view().settled), (2, false, false));

    log.know(
      RoomRecord.fromJson({
        'id': '10.pc.a',
        'at': [10, 'pc'],
        'time': 10000,
        'by': 'dsh',
        'task': 't3',
        'on': '9.pc.a',
        'change': {'state': 'done', 'who': 'dsh', 'result': 'fixed'},
      })!,
    );
    expect((log.view().allFinished, log.view().settled), (false, false));

    log.know(
      RoomRecord.fromJson({
        'id': '11.pc.a',
        'at': [11, 'pc'],
        'time': 11000,
        'by': 'claude',
        'finished': 3,
      })!,
    );
    expect((log.view().finished, log.view().allFinished, log.view().settled), (3, true, false));

    log.know(
      RoomRecord.fromJson({
        'id': '12.pc.a',
        'at': [12, 'pc'],
        'time': 12000,
        'by': 'claude',
        'trouble': 'quota exhausted',
      })!,
    );
    expect(log.view().settled, isTrue);

    // A new message from the person un-settles until answered.
    log.know(
      RoomRecord.fromJson({
        'id': '13.pc.a',
        'at': [13, 'pc'],
        'time': 13000,
        'by': 'you',
        'say': 'one more check',
        'to': <String>[],
      })!,
    );
    expect(log.view().settled, isFalse);

    // Order-independence check on full reversed log.
    final reversed = RoomLog();
    for (final rec in log.all.reversed) {
      reversed.know(rec);
    }
    expect((reversed.view().finished, reversed.view().allFinished, reversed.view().settled), (3, true, false));

    // Once answered after the person's follow-up, settled becomes true again.
    log.know(
      RoomRecord.fromJson({
        'id': '14.pc.a',
        'at': [14, 'pc'],
        'time': 14000,
        'by': 'claude',
        'say': 'checked, looks good',
        'to': ['you'],
      })!,
    );
    expect(log.view().settled, isTrue);
  });

  test('RoomView.settled recognizes closing say written immediately before finished', () {
    final log = RoomLog();
    for (final raw in [
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'say then finish', 'cwd': '/w', 'each': true},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'add': {'id': 't1', 'title': 'a'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'claude',
        'task': 't1',
        'on': '2.pc.a',
        'change': {'state': 'done', 'who': 'claude', 'result': 'ok'},
      },
      // rooms.js writes the closing say(to: ['you']) before emitting { finished: count }.
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'claude',
        'say': 'final synthesis',
        'to': ['you'],
      },
    ]) {
      log.know(RoomRecord.fromJson(raw)!);
    }
    expect((log.view().finished, log.view().allFinished, log.view().settled), (0, false, false));

    log.know(
      RoomRecord.fromJson({
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 5000,
        'by': 'claude',
        'finished': 1,
      })!,
    );
    expect((log.view().finished, log.view().allFinished, log.view().settled), (1, true, true));

    // A follow-up from the person after finished un-settles until answered.
    log.know(
      RoomRecord.fromJson({
        'id': '6.pc.a',
        'at': [6, 'pc'],
        'time': 6000,
        'by': 'you',
        'say': 'any caveats?',
        'to': <String>[],
      })!,
    );
    expect(log.view().settled, isFalse);

    log.know(
      RoomRecord.fromJson({
        'id': '7.pc.a',
        'at': [7, 'pc'],
        'time': 7000,
        'by': 'claude',
        'say': 'none',
        'to': ['you'],
      })!,
    );
    expect(log.view().settled, isTrue);

    // Order-independence when records arrive reversed.
    final reversed = RoomLog();
    for (final rec in log.all.reversed) {
      reversed.know(rec);
    }
    expect((reversed.view().finished, reversed.view().allFinished, reversed.view().settled), (1, true, true));
  });

  test('RoomView applies seatRemove, seatRebind, formerSeats, and deleted deterministically', () {
    final rawRecords = <Map<String, Object?>>[
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'seat ops', 'cwd': '/w'},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'cwd': '/w'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'you',
        'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'cwd': '/w'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'you',
        'seatRebind': {'seat': 'codex', 'agent': 'dsh', 'node': 'srv', 'label': 'DSH', 'mode': 'bypass'},
      },
      {'id': '5.pc.a', 'at': [5, 'pc'], 'time': 5000, 'by': 'you', 'seatRemove': 'claude'},
      {'id': '6.pc.a', 'at': [6, 'pc'], 'time': 6000, 'by': 'you', 'deleted': true},
    ];
    final fwd = RoomLog();
    final rev = RoomLog();
    for (final raw in rawRecords) {
      fwd.know(RoomRecord.fromJson(raw)!);
    }
    for (final raw in rawRecords.reversed) {
      rev.know(RoomRecord.fromJson(raw)!);
    }
    for (final log in [fwd, rev]) {
      final view = log.view();
      expect(view.deleted, isTrue);
      expect(view.seats.keys, ['codex']);
      final codex = view.seats['codex']!;
      expect((codex.agent, codex.node, codex.label, codex.mode), ('dsh', 'srv', 'DSH', 'bypass'));
      expect(view.formerSeats.keys, ['claude']);
      expect(view.formerSeats['claude']!.agent, 'claude');
    }
  });

  test('RoomView applies seatRebind.name updates and clears seat.name on empty string', () {
    final rawRecords = <Map<String, Object?>>[
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 1000,
        'by': 'you',
        'open': {'title': 'rename', 'cwd': '/w'},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 2000,
        'by': 'you',
        'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'name': 'Clover'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 3000,
        'by': 'you',
        'seatRebind': {'seat': 'claude', 'name': 'Reviewer'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 4000,
        'by': 'you',
        'seatRebind': {'seat': 'claude', 'mode': 'plan'},
      },
      {
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 5000,
        'by': 'you',
        'seatRebind': {'seat': 'claude', 'name': ''},
      },
    ];
    final fwd = RoomLog();
    final rev = RoomLog();
    for (final raw in rawRecords) {
      fwd.know(RoomRecord.fromJson(raw)!);
    }
    for (final raw in rawRecords.reversed) {
      rev.know(RoomRecord.fromJson(raw)!);
    }
    for (final log in [fwd, rev]) {
      expect(log.view(until: 2500).seats['claude']?.name, 'Clover');
      expect(log.view(until: 3500).seats['claude']?.name, 'Reviewer');
      expect((log.view(until: 4500).seats['claude']?.name, log.view(until: 4500).seats['claude']?.mode), ('Reviewer', 'plan'));
      expect(log.view().seats['claude']?.name, '');
    }
  });
}
