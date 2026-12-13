import 'package:dsh_app/state/timeline_state.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _task(
  String id, {
  String? parent,
  String status = 'pending',
  List<num> done = const [0, 1],
  num share = 1,
}) => {'id': id, 'parent': parent, 'title': id, 'status': status, 'done': done, 'timeShare': share};

TimelineTree _tree(List<Map<String, Object?>> tasks) => TimelineView.fromJson({
  'trees': [
    {'id': 't', 'title': 'Plan', 'tasks': tasks},
  ],
  'reports': <Object?>[],
  'activeTreeId': 't',
})!.shown!;

void main() {
  test('weights compare siblings: a done task of weight 3 and an unstarted one of weight 1 are 75%', () {
    final whole = measureTimeline(_tree([_task('a', status: 'done', share: 3), _task('b', share: 1)]))[null]!;
    expect(whole.progress, closeTo(0.75, 1e-9));
    expect(whole.parts['done'], closeTo(0.75, 1e-9));
    expect(whole.parts['pending'], closeTo(0.25, 1e-9));
  });

  test('a group shares its parent slot however many subtasks it is split into', () {
    final measures = measureTimeline(
      _tree([
        _task('a', status: 'done'),
        _task('b', status: 'active'),
        _task('b1', parent: 'b', status: 'done'),
        _task('b2', parent: 'b', status: 'active', done: [1, 2]),
        _task('b3', parent: 'b'),
        _task('b4', parent: 'b'),
      ]),
    );
    expect(measures['b']!.progress, closeTo((1 + 0.5) / 4, 1e-9));
    expect(measures[null]!.progress, closeTo((1 + 1.5 / 4) / 2, 1e-9));
    expect(measures[null]!.status, 'active');
  });

  test('only a finished plan reaches 100%, and retired tasks do not count', () {
    final almost = measureTimeline(
      _tree([
        _task('a', status: 'done'),
        _task('b', status: 'active', done: [99999, 100000]),
      ]),
    );
    expect(almost[null]!.progress, lessThan(1));
    final done = measureTimeline(_tree([_task('a', status: 'done'), _task('b', status: 'retired')]));
    expect(done[null]!.progress, 1);
    expect(done[null]!.status, 'done');
  });

  test('the tasks being worked on are the active leaves, not the groups above them', () {
    final tree = _tree([
      _task('b', status: 'active'),
      _task('b1', parent: 'b', status: 'active'),
      _task('b2', parent: 'b', status: 'done'),
      _task('c', status: 'active'),
    ]);
    expect(tree.working.map((t) => t.id), ['b1', 'c']);
  });

  test('notes are matched to the plan or the task they were left on, and an unreadable one is skipped', () {
    final view = TimelineView.fromJson({
      'trees': <Object?>[],
      'reports': <Object?>[],
      'annotations': [
        {
          'id': 'n1',
          'target': {'kind': 'tree', 'tree': 't'},
          'text': 'plan',
          'createdAt': 1,
        },
        {
          'id': 'n2',
          'target': {'kind': 'task', 'tree': 't', 'task': 'a'},
          'text': 'task',
          'createdAt': 2,
        },
        {
          'id': 'n3',
          'target': {'kind': 'nonsense'},
          'text': 'x',
          'createdAt': 3,
        },
      ],
    })!;
    expect(view.annotations.map((n) => n.id), ['n1', 'n2']);
    expect(view.notesOn('t').map((n) => n.text), ['plan']);
    expect(view.notesOn('t', 'a').map((n) => n.text), ['task']);
  });

  test('an older host or a session without the plugin has no timeline', () {
    expect(TimelineView.fromJson(null), isNull);
    expect(TimelineView.fromJson({'trees': [], 'reports': [], 'activeTreeId': null})!.shown, isNull);
  });
}
