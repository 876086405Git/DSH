// A Timeline projection shaped like a real session's: a plan with groups and
// a saved history per task, a 4h rollup holding a 1h one holding a 15m one,
// two bursts of task updates and a discussion the agent answered, spread over
// a week and more so the chronicle has days and idle gaps.

import 'package:dsh_app/state/timeline_state.dart';

const _minute = 60000;

int at(int month, int day, int hour, int minute, [int second = 0]) =>
    DateTime(2026, month, day, hour, minute, second).millisecondsSinceEpoch;

/// 11-24 17:35: the plan is set up and a burst of updates lands.
final planned = at(11, 24, 17, 35);

/// 11-24 17:36: a note on one task; the agent answers half a minute later.
final noted = at(11, 24, 17, 36);

/// 11-25 10:40: two subagents' tasks finish.
final delegated = at(11, 25, 10, 40);

/// 12-02 20:40: the latest report's turns end.
final reported = at(12, 2, 20, 40);

/// One saved revision of a task.
Map<String, Object?> revisionJson(int when, String status, double progress, double? previous, {String note = ''}) => {
  'at': when,
  'status': status,
  'progress': progress,
  'previousProgress': previous,
  'title': '',
  'description': '',
  'done': [progress, 1],
  'weight': 1,
  'note': note,
  'details': '',
  'priority': null,
  'parent': null,
};

/// A task as the projection sends it.
Map<String, Object?> taskJson(
  String id,
  String title, {
  String? parent,
  String status = 'pending',
  List<num> done = const [0, 1],
  List<Map<String, Object?>> history = const [],
  String note = '',
  String details = '',
  String mode = 'serial',
  int? updatedAt,
}) => {
  'id': id,
  'parent': parent,
  'title': title,
  'description': '',
  'status': status,
  'done': done,
  'timeShare': 1,
  'remaining': null,
  'mode': mode,
  'note': note,
  'details': details,
  'priority': null,
  'createdAt': planned,
  'updatedAt': updatedAt ?? (history.isEmpty ? planned : history.last['at']),
  'history': history,
};

/// A saved report as the projection sends it.
Map<String, Object?> reportJson(
  String id,
  int level, {
  required int start,
  required int end,
  required List<String> progress,
  List<String> children = const [],
  List<String> userActions = const [],
  List<String> uncertainties = const [],
  List<List<int>>? ranges,
  int toolCount = 8,
  int? workMs,
  String source = 'model',
}) => {
  'id': id,
  'level': level,
  'start': start,
  'end': end,
  'createdAt': end,
  'policy': '[900000,4,4]',
  'children': children,
  'source': source,
  'toolCount': toolCount,
  'covered': toolCount,
  'contextSeq': 1,
  'workMs': ?workMs,
  'ranges': ?ranges,
  'summary': {'progress': progress, 'uncertainties': uncertainties, 'userActions': userActions},
};

/// The burst at [planned]: six leaves moved, more than a card shows folded.
final _plannedLeaves = [
  taskJson('w1', '高权重待办', status: 'done', history: [revisionJson(planned, 'done', 1, 0)]),
  taskJson('w2', '低权重待办', status: 'active', done: [2, 5], history: [revisionJson(planned + 20000, 'active', 0.4, 0)]),
  taskJson('w3', '父子层级可任意加深', status: 'done', history: [revisionJson(planned + 40000, 'done', 1, null)]),
  taskJson(
    'w4',
    '串行只能用 blocked 表达',
    status: 'blocked',
    note: '等字段清单',
    history: [revisionJson(planned + 50000, 'blocked', 0, null, note: '等字段清单')],
  ),
  taskJson('w5', '六种状态', status: 'done', history: [revisionJson(planned + 60000, 'done', 1, null)]),
  taskJson('w6', '优先级标记', status: 'done', history: [revisionJson(planned + 70000, 'done', 1, null)]),
];

Map<String, Object?> timelineJson({bool withError = false}) => {
  'trees': [
    {
      'id': 'tree-1',
      'title': '时间线功能演示',
      'description': '把 Timeline 的每一种能力都摆出来看一遍',
      'createdAt': planned,
      'tasks': [
        taskJson('g1', '字段清单', status: 'active', mode: 'parallel'),
        taskJson(
          'a',
          '子代理 A：整理读视图字段清单',
          parent: 'g1',
          status: 'done',
          details: '14 个字段的归属表',
          history: [revisionJson(delegated - 3 * _minute, 'active', 0, 0), revisionJson(delegated, 'done', 1, 0)],
        ),
        taskJson(
          'b',
          '子代理 B：整理使用 FAQ',
          parent: 'g1',
          status: 'done',
          history: [revisionJson(delegated - _minute, 'done', 1, 0)],
        ),
        taskJson('g2', '演示叶子', status: 'active', history: [revisionJson(reported - 3 * _minute, 'active', 0.65, 0.67)]),
        for (final leaf in _plannedLeaves) {...leaf, 'parent': 'g2'},
        taskJson(
          'c',
          '合并成一份说明',
          parent: 'g2',
          status: 'active',
          done: [1, 4],
          note: '先核对字段表',
          history: [revisionJson(reported - 3 * _minute, 'active', 0.25, 0)],
        ),
      ],
    },
  ],
  'annotations': [
    {
      'id': 'note-00000000000000a1',
      'target': {'kind': 'task', 'tree': 'tree-1', 'task': 'w2'},
      'text': '这是啥？',
      'createdAt': noted,
      'reply': {'text': '这是你给示例叶子「低权重待办」留的任务级评论，不是聊天消息。', 'createdAt': noted + 30000},
    },
  ],
  'activeTreeId': 'tree-1',
  'reports': [
    reportJson(
      'r15',
      0,
      start: reported - 15 * _minute,
      end: reported,
      ranges: [
        [reported - 5 * _minute, reported],
      ],
      workMs: 58000,
      progress: ['本轮没有新的改动；任务树共 17 个叶子，完成度 0.6675。', '已核实：两个并行子代理的产物已归档。'],
      userActions: ['现在可以让我把已核对过的字段表和问答清单合并成一份说明。'],
    ),
    reportJson(
      'r1h',
      1,
      start: reported - 60 * _minute,
      end: reported,
      ranges: [
        [reported - 5 * _minute, reported],
      ],
      workMs: 58000,
      children: ['r15'],
      progress: ['这一小时只做了核对。'],
    ),
    reportJson(
      'r4h',
      2,
      start: reported - 240 * _minute,
      end: reported,
      ranges: [
        [reported - 5 * _minute, reported],
      ],
      workMs: 58000,
      children: ['r1h'],
      progress: [
        '本轮没有新的改动；「时间线功能演示」任务树共 17 个叶子，8 个未完成，完成度 0.6675，此数据仍可参考。',
        '已核实：两个并行子代理的产物已归档；字段清单子代理交回 14 个字段的归属表，复核改正 2 处分类错误后写入树。',
      ],
      userActions: ['现在可以让我把已核对过的字段表和问答清单合并成一份说明，方便以后查阅。'],
    ),
    reportJson(
      'quiet',
      0,
      start: reported + 15 * _minute,
      end: reported + 30 * _minute,
      source: 'no-activity',
      toolCount: 0,
      progress: ['这段时间没有活动。'],
    ),
  ],
  'error': withError ? 'model timed out' : null,
};

TimelineView timelineView({bool withError = false}) => TimelineView.fromJson(timelineJson(withError: withError))!;

/// A one-plan projection of a test's own making.
TimelineView viewOf({
  List<Map<String, Object?>> tasks = const [],
  List<Map<String, Object?>> reports = const [],
  List<Map<String, Object?>> annotations = const [],
}) => TimelineView.fromJson({
  'trees': [
    {'id': 'tree-1', 'title': 'plan', 'description': '', 'createdAt': planned, 'tasks': tasks},
  ],
  'annotations': annotations,
  'activeTreeId': 'tree-1',
  'reports': reports,
})!;
