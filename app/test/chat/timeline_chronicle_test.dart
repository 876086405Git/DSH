// The chronicle (时间脉络): reports, task updates and discussions on one axis,
// and the fields of the Timeline projection it is built from.

import 'package:dsh_app/state/timeline_chronicle.dart';
import 'package:dsh_app/state/timeline_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/timeline_fixture.dart';

const _minute = 60000;

void main() {
  test('the projection keeps each task\'s saved history and each report\'s work figures', () {
    final view = timelineView(withError: true);
    final tree = view.shown!;
    final a = tree.task('a')!;
    expect(a.history, hasLength(2));
    expect(a.history.first.previousProgress, 0);
    expect(a.history.last.status, 'done');
    expect(a.createdAt, planned);
    expect(tree.task('g1')!.parallel, isTrue);
    expect(tree.pathTo(a).map((t) => t.id), ['g1']);
    expect(tree.isGroup('g1'), isTrue);
    expect(tree.isGroup('a'), isFalse);

    final r15 = view.report('r15')!;
    expect(r15.toolCount, 8);
    expect(r15.workMs, 58000);
    expect(r15.window, (start: reported - 5 * _minute, end: reported, burst: true));
    expect(r15.periodMs, 15 * _minute);
    expect(view.report('r1h')!.periodMs, 60 * _minute);
    expect(view.report('r4h')!.periodMs, 240 * _minute);
    expect(view.report('r4h')!.children, ['r1h']);
    expect(view.report('quiet')!.quiet, isTrue);
    expect(view.error, 'model timed out');
  });

  test('a report without turn ranges or a readable cadence falls back to its period', () {
    final report = TimelineReport.fromJson({
      'id': 'r',
      'level': 0,
      'start': 1000,
      'end': 61000,
      'policy': 'not json',
      'summary': {
        'progress': ['p', '  '],
      },
    })!;
    expect(report.window, (start: 1000, end: 61000, burst: false));
    expect(report.periodMs, isNull);
    expect(report.workedMs, 60000);
    expect(report.progress, ['p'], reason: 'blank lines are dropped');
  });

  test('rollups hold the reports they sum up, newest first, the rest stand alone', () {
    final view = timelineView();
    final branches = reportBranches(view.reports);
    expect(branches.map((b) => b.report.id), ['quiet', 'r4h']);
    final rollup = branches.last;
    expect(rollup.children.single.report.id, 'r1h');
    expect(rollup.descendants.map((r) => r.id), ['r1h', 'r15']);
  });

  test('all: the outermost report, loose bursts of task updates and the discussion, newest first', () {
    final chronicle = buildChronicle(timelineView(), ChronicleFilter.all);
    expect(chronicle.entries.map((e) => e.runtimeType), [
      ChronicleReport,
      ChronicleMilestone,
      ChronicleDiscussion,
      ChronicleMilestone,
    ]);
    final report = chronicle.entries.first as ChronicleReport;
    expect(report.report.id, 'r4h', reason: 'the 1h and 15m reports sit inside it');
    expect(report.at, reported);

    // The task the report's turns moved is listed on it, not as a burst of its own.
    expect(report.tasks.map((t) => t.taskId), containsAll(['c', 'g2']));
    final group = report.tasks.firstWhere((t) => t.taskId == 'g2');
    expect((group.from, group.to, group.moved), (0.67, 0.65, true));

    final delegatedBurst = chronicle.entries[1] as ChronicleMilestone;
    expect(delegatedBurst.events.map((e) => e.taskId), ['a', 'b']);
    // A task edited twice in one burst: where it began and where it ended up.
    final a = delegatedBurst.events.first;
    expect((a.from, a.to, a.status), (0.0, 1.0, 'done'));

    final firstBurst = chronicle.entries.last as ChronicleMilestone;
    expect(firstBurst.events, hasLength(6));
    expect(firstBurst.events.first.taskId, 'w6', reason: 'newest first');

    expect(chronicle.counts, {
      ChronicleFilter.all: 4,
      ChronicleFilter.reports: 1,
      ChronicleFilter.milestones: 3,
      ChronicleFilter.discussions: 1,
    });
  });

  test('a pause of half an hour or more shows as a gap after the newer entry', () {
    final chronicle = buildChronicle(timelineView(), ChronicleFilter.all);
    final entries = chronicle.entries;
    expect(chronicle.gaps[0], entries[0].start - entries[1].at);
    expect(chronicle.gaps[0], greaterThan(7 * 24 * 60 * _minute));
    expect(chronicle.gaps[1], greaterThan(16 * 60 * _minute));
    expect(chronicle.gaps[2], 0, reason: 'the note came a few seconds after the first updates');
    expect(chronicle.gaps[3], 0, reason: 'nothing older');
  });

  test('each filter shows its own kind; idle reports never show', () {
    final view = timelineView();
    final reports = buildChronicle(view, ChronicleFilter.reports);
    expect(reports.entries.map((e) => (e as ChronicleReport).report.id), ['r4h']);
    final bursts = buildChronicle(view, ChronicleFilter.milestones);
    expect(bursts.entries, hasLength(3), reason: 'with the burst the report already lists');
    expect(bursts.entries.every((e) => e is ChronicleMilestone), isTrue);
    final talk = buildChronicle(view, ChronicleFilter.discussions);
    expect((talk.entries.single as ChronicleDiscussion).at, noted + 30000, reason: 'placed by its reply');
  });

  test('a task links to the reports whose period holds one of its edits', () {
    final view = timelineView();
    final c = view.shown!.task('c')!;
    expect(reportsForTask(c, view.reports).map((r) => r.id), ['r15', 'r1h', 'r4h']);
    expect(reportsForTask(view.shown!.task('w1')!, view.reports), isEmpty);
  });

  group('read against the review', () {
    final nine = at(12, 5, 9, 0);

    test('a report with turns but no tool calls is work, not an idle period', () {
      final view = viewOf(
        reports: [
          reportJson(
            'idle',
            0,
            start: nine,
            end: nine + 15 * _minute,
            source: 'no-activity',
            toolCount: 0,
            progress: ['-'],
          ),
          reportJson(
            'talk',
            0,
            start: nine + 15 * _minute,
            end: nine + 30 * _minute,
            source: 'no-activity',
            toolCount: 0,
            workMs: 40000,
            ranges: [
              [nine + 20 * _minute, nine + 21 * _minute],
            ],
            progress: ['answered a question'],
          ),
        ],
      );
      expect(view.report('idle')!.quiet, isTrue);
      expect(view.report('talk')!.quiet, isFalse);
      expect(buildChronicle(view, ChronicleFilter.reports).entries.map((e) => e.id), ['report:talk']);
    });

    test('an update a report finds across its whole period is not shown again on its own', () {
      final view = viewOf(
        tasks: [
          taskJson('t', 'early edit', status: 'active', history: [revisionJson(nine + 15 * _minute, 'active', 0.5, 0)]),
        ],
        reports: [
          reportJson(
            'r',
            1,
            start: nine,
            end: nine + 60 * _minute,
            ranges: [
              [nine + 50 * _minute, nine + 55 * _minute],
            ],
            progress: ['read files'],
          ),
        ],
      );
      expect(tasksInReport(view.trees, view.report('r')!).map((e) => e.taskId), ['t']);
      final all = buildChronicle(view, ChronicleFilter.all);
      expect(all.entries.map((e) => e.id), ['report:r']);
    });

    test('discussions inside a report\'s working stretch have no pause between them', () {
      Map<String, Object?> note(String id, int when) => {
        'id': id,
        'target': {'kind': 'task', 'tree': 'tree-1', 'task': 't'},
        'text': id,
        'createdAt': when,
      };
      final view = viewOf(
        tasks: [taskJson('t', 'task')],
        reports: [
          reportJson(
            'r',
            1,
            start: nine,
            end: nine + 60 * _minute,
            ranges: [
              [nine, nine + 60 * _minute],
            ],
            progress: ['work'],
          ),
        ],
        annotations: [note('n1', nine + 50 * _minute), note('n2', nine + 10 * _minute)],
      );
      final all = buildChronicle(view, ChronicleFilter.all);
      expect(all.entries.map((e) => e.id), ['report:r', 'discussion:n1', 'discussion:n2']);
      expect(all.gaps, everyElement(0));
    });

    test('an older report shows the note its update had, not one written later', () {
      final view = viewOf(
        tasks: [
          taskJson(
            't',
            'task',
            status: 'blocked',
            note: 'waiting on review',
            history: [
              revisionJson(nine + 10 * _minute, 'active', 0.5, 0),
              revisionJson(nine + 90 * _minute, 'blocked', 0.5, 0.5, note: 'waiting on review'),
            ],
          ),
        ],
        reports: [
          reportJson('early', 0, start: nine, end: nine + 15 * _minute, progress: ['-']),
          reportJson('late', 0, start: nine + 75 * _minute, end: nine + 90 * _minute, progress: ['-']),
        ],
      );
      expect(tasksInReport(view.trees, view.report('early')!).single.note, isEmpty);
      expect(tasksInReport(view.trees, view.report('late')!).single.note, 'waiting on review');
    });
  });
}
