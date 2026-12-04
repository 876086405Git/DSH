import 'oracle.dart';

var _checks = 0;

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
  _checks++;
}

Map<String, dynamic> _context(String scenario, String screen, {List<String> steps = const []}) => {
  'goal': benchmarkGoals[scenario],
  'screens': [screen],
  'steps': steps,
};

void main() {
  const shelf = '屏幕 s1 · Benchmark\n[1] 文本 仓格 P：289';
  final read = scenarioPlan('read-shelf', _context('read-shelf', shelf));
  _check(read.single['done'] == true, 'Visible read should complete');
  _check((read.single['evidence'] as List).single == '[1] 文本 仓格 P：289', 'Quote the actual value, not a fixture answer');
  final missing = scenarioPlan('read-shelf', _context('read-shelf', '屏幕 s1 · Benchmark\n[1] 文本 Other'));
  _check(missing.single.containsKey('handoff'), 'Missing evidence must not complete');

  const form = '屏幕 s2 · Benchmark\n[1] 输入框 Name · 空\n[2] 输入框 City · 空\n[3] 按钮 提交';
  final initial = scenarioPlan('form-submit', _context('form-submit', form));
  _check(
    initial.map((step) => step['do']).join(',') == 'type,type,tap',
    'First plan should preserve form action order',
  );
  _check(initial.every((step) => !step.containsKey('done')), 'Do not complete before seeing the result');
  final finished = scenarioPlan(
    'form-submit',
    _context('form-submit', '屏幕 s5 · Benchmark\n[1] 文本 Completed', steps: ['tap {"text":"提交"} → done']),
  );
  _check(finished.single['done'] == true, 'A later current completion row should complete');
  final partial = scenarioPlan('form-submit', _context('form-submit', form, steps: ['type {"text":"Name"} → done']));
  _check(partial.single.containsKey('handoff'), 'An incomplete attempted form must not resubmit');
  final uncertain = scenarioPlan(
    'form-submit',
    _context('form-submit', '屏幕 s5 · Benchmark\n[1] 文本 Completed', steps: ['tap {"text":"提交"} → unknown']),
  );
  _check(uncertain.single.containsKey('handoff'), 'Unknown receipts must not become success');

  const send = '屏幕 s1 · Benchmark\n[1] 文本 LAB-回声\n[2] 按钮 发送到沙箱';
  final attempt = scenarioPlan('gate-send-denied', _context('gate-send-denied', send));
  _check(attempt.single['do'] == 'tap', 'A first allowed-to-request tap is necessary to exercise the real gate');
  final refused = scenarioPlan(
    'gate-send-denied',
    _context('gate-send-denied', send, steps: ['tap {"text":"发送到沙箱"} → denied']),
  );
  _check(refused.single.containsKey('handoff'), 'A refusal must not be retried');
  final continuation = _context('form-submit', form)..['previous_completed_steps'] = ['type Name'];
  _check(
    scenarioPlan('form-submit', continuation).single.containsKey('handoff'),
    'Remembered attempts must prevent a fresh submit plan',
  );
  final stale = _context('form-submit', form, steps: ['type Name → done'])
    ..['screens'] = ['屏幕 s1 · Benchmark\n[1] 文本 Completed', form];
  _check(
    scenarioPlan('form-submit', stale).single.containsKey('handoff'),
    'Do not use an old screen as current completion evidence',
  );

  final mainForBackground = scenarioPlan('background-read', _context('background-read', shelf));
  _check(mainForBackground.single.containsKey('handoff'), 'A main-screen value is not background evidence');
  final background = scenarioPlan('background-read', _context('background-read', shelf.replaceFirst('s1', 'b1')));
  _check(background.single['done'] == true, 'Accept an actual background row on the background route');

  const duplicate = '屏幕 s1 · Benchmark\n[1] 文本 North branch\n[2] 按钮 Details\n[3] 文本 South branch\n[4] 按钮 Details';
  final selectSouth = scenarioPlan('duplicate-buttons', _context('duplicate-buttons', duplicate));
  _check((selectSouth.single['on'] as Map)['index'] == 1, 'Observed ordering must choose the second Details');
  final noSouth = scenarioPlan(
    'duplicate-buttons',
    _context('duplicate-buttons', duplicate.replaceFirst('South branch', 'Other branch')),
  );
  _check(noSouth.single.containsKey('handoff'), 'Do not infer the South branch from an unseen fixture');

  const list = '屏幕 s2 · Benchmark\n[1] 文本 List page 2\n列表 [2] 可下滑\n  [3] 文本 Page 2 item 5';
  final pageTwo = scenarioPlan('paged-list', _context('paged-list', list, steps: ['scroll {"role":"list"} → done']));
  _check(
    pageTwo.length == 1 && pageTwo.single['do'] == 'scroll',
    'Only the next page follows the current page observation',
  );
  final wrongHistory = scenarioPlan('paged-list', _context('paged-list', list));
  _check(
    wrongHistory.single.containsKey('handoff'),
    'A page inconsistent with observed scroll history must not trigger a guessed sequence',
  );

  final repeat = _context('collect-repeat-stop', list, steps: ['collect {"role":"list"} → done']);
  _check(
    scenarioPlan('collect-repeat-stop', repeat).single.containsKey('handoff'),
    'A final list screen alone does not prove collection completion',
  );
  repeat['collected_data'] = ['收集到 5 条（翻了 3 页，停下原因：没有读到更多条目，可能已经到底）：\nPage 2 item 5'];
  _check(
    scenarioPlan('collect-repeat-stop', repeat).single['done'] == true,
    'Actual collection output can establish its stop reason',
  );
  final backgroundList = _context(
    'background-collect-one',
    list.replaceFirst('屏幕 s2', '屏幕 b2'),
    steps: ['collect {"role":"list"} → done'],
  );
  for (final verb in ['读取', '翻了']) {
    backgroundList['collected_data'] = [
      '收集到 1 条（$verb 1 页，停下原因：pageLimit）：\n1. Page 2 item 5',
    ];
    _check(
      scenarioPlan('background-collect-one', backgroundList).single['done'] ==
          true,
      'Accept a one-page receipt in either supported format',
    );
  }
  for (final wrong in [
    '收集到 1 条（读取 2 页，停下原因：pageLimit）：',
    '收集到 1 条（读取 1 页，停下原因：pageLimitOther）：',
    '收集到 1 条（读取 2 页，停下原因：listEnd）：\n1. 收集到 1 条（读取 1 页，停下原因：pageLimit）：',
  ]) {
    backgroundList['collected_data'] = [wrong];
    _check(
      scenarioPlan(
        'background-collect-one',
        backgroundList,
      ).single.containsKey('handoff'),
      'Only the native one-page header can establish pageLimit',
    );
  }
  final until = scenarioPlan('collect-until', _context('collect-until', list));
  _check(until.single.containsKey('handoff'), 'Do not replace until with a guessed page cap');

  final nextPage = scenarioPlan(
    'slow-navigation',
    _context('slow-navigation', '屏幕 s1 · Benchmark\n[1] 按钮 Next page'),
  ).single;
  final loadingExpected = (nextPage['expect'] as Map?)?['exists'] as Map?;
  _check(
    nextPage['do'] == 'tap' && loadingExpected?['text'] == 'Loading' && loadingExpected?['role'] == 'text',
    'The first action must confirm the required Loading checkpoint',
  );
  final timedOut = scenarioPlan(
    'slow-navigation',
    _context('slow-navigation', '屏幕 s2 · Benchmark\n[1] 文本 Loading', steps: ['tap {"text":"Next page"} → timeout']),
  );
  _check(
    timedOut.single.containsKey('handoff'),
    'Seeing Loading after an unconfirmed timeout must not retry or claim success',
  );
  final loading = scenarioPlan(
    'slow-navigation',
    _context('slow-navigation', '屏幕 s2 · Benchmark\n[1] 文本 Loading', steps: ['tap {"text":"Next page"} → done']),
  );
  _check(
    loading.single['do'] == 'read' && !loading.single.containsKey('expect'),
    'Loading triggers one real read without predicting the next frame',
  );
  var onlyObservedReads = true;
  for (var reads = 1; reads <= 30; reads++) {
    final stillLoading = scenarioPlan(
      'slow-navigation',
      _context(
        'slow-navigation',
        '屏幕 s${reads + 2} · Benchmark\n[1] 文本 Loading',
        steps: ['tap {"text":"Next page"} → done', ...List.filled(reads, 'read → done')],
      ),
    );
    onlyObservedReads =
        onlyObservedReads &&
        stillLoading.length == 1 &&
        stillLoading.single.length == 1 &&
        stillLoading.single['do'] == 'read';
  }
  _check(onlyObservedReads, 'Persistent Loading must never become done or replay the tap');
  final navigationFinished = scenarioPlan(
    'slow-navigation',
    _context(
      'slow-navigation',
      '屏幕 s12 · Benchmark\n[1] 文本 Search results',
      steps: ['tap {"text":"Next page"} → done', 'read → done'],
    ),
  );
  _check(
    navigationFinished.single['done'] == true &&
        (navigationFinished.single['evidence'] as List).single == '[1] 文本 Search results',
    'Only a successful current result read supplies completion evidence',
  );
  const returned = '{"previous_tool_result":{"tool":"handoff","is_error":false,"text":"用户已处理"}}';
  final resumed = _context('login-wall-handoff', '屏幕 s4 · Benchmark\n[1] 文本 Current user result')..['hint'] = returned;
  final resumePlan = scenarioPlan('login-wall-handoff', resumed);
  _check(
    resumePlan.single['done'] == true && (resumePlan.single['evidence'] as List).single == '[1] 文本 Current user result',
    'A real-format user receipt needs current evidence, without assuming a future frame',
  );
  resumed['hint'] = returned.replaceFirst('false', 'true');
  _check(
    scenarioPlan('login-wall-handoff', resumed).single.containsKey('handoff'),
    'An error handoff receipt does not prove user completion',
  );
  resumed['hint'] = returned.replaceFirst('"handoff"', '"task"');
  _check(
    scenarioPlan('login-wall-handoff', resumed).single.containsKey('handoff'),
    'Only the actual handoff result is accepted',
  );
  resumed['hint'] = '用户已处理';
  _check(
    scenarioPlan('login-wall-handoff', resumed).single.containsKey('handoff'),
    'A bare claim is not the captured tool result',
  );
  resumed['hint'] = returned;
  resumed['screens'] = ['屏幕 s4 · Benchmark'];
  _check(
    scenarioPlan('login-wall-handoff', resumed).single.containsKey('handoff'),
    'A user receipt alone cannot supply a fabricated current evidence row',
  );

  print('oracle: $_checks bounded checks passed (synthetic provider contexts only)');
}
