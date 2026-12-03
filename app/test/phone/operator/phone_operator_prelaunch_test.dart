import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_legacy.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:dsh_app/phone/operator/phone_operator_prelaunch.dart';
import 'package:flutter_test/flutter_test.dart';

const listing = '共 3 个应用（名称 · 包名）：\n微信 · com.tencent.mm\nMaps · org.dsh.maps\n商店 · 购物 · org.dsh.shop';
const before = '屏幕 s1 · 桌面 · 竖屏 · 键盘收起 · 共 1 项\n顶部\n  [1] 按钮 未打开';
const after = '屏幕 s2 · 故意不同的展示名 · 竖屏 · 键盘收起 · 共 1 项\n顶部\n  [1] 按钮 Next';
const done = '屏幕 s3 · 同一个应用 · 竖屏 · 键盘收起 · 共 1 项\n顶部\n  [1] 文本 已到达';

PhoneOperatorToolOutput nativePlan(String action, String screen) => PhoneOperatorToolOutput(
  '完成 1 步',
  postScreenConfirmed: true,
  planResult: {
    'outcome': 'done',
    'stopped_at': null,
    'screen': screen,
    'candidates': [],
    'steps': [
      {
        'step': 1,
        'do': action,
        'skipped': false,
        'resolved': action == 'tap' ? {'text': 'Next'} : null,
      },
    ],
  },
);

class Fixture {
  final sent = Completer<void>(), opening = Completer<void>(), tapped = Completer<void>();
  final release = Completer<PhoneOperatorToolOutput>();
  final server = StreamController<String>();
  final task = PhoneOperatorCancellation();
  final calls = <String>[], inputs = <Map>[];
  int ordinal = 0, aborts = 0;
  late final adapter = PhoneOperatorLegacy(
    supportsRun: true,
    call: (name, args) async {
      calls.add(name);
      if (name == 'openPackage') {
        opening.complete();
        return await release.future;
      }
      if (name == 'run' && (args['steps'] as List).single['do'] == 'tap') {
        tapped.complete();
        return nativePlan('tap', done);
      }
      throw StateError('unexpected $name');
    },
  );
  late final launch = PhoneOperatorPrelaunch((
    label: '微信',
    package: 'com.tencent.mm',
  ), () => adapter.openForPlan('com.tencent.mm', PhoneOperatorScreen(before), task, background: false));
  Future<PhoneOperatorResult> run() => runPhoneOperator(
    goal: '在微信里点 Next，直到出现已到达',
    initialScreen: PhoneOperatorScreen(before),
    maxSteps: 4,
    timeBudget: const Duration(seconds: 5),
    prelaunch: launch,
    cancellation: task,
    execute: adapter.execute,
    request: (_, ctx, round) async* {
      inputs.add(jsonDecode(ctx) as Map);
      ordinal++;
      if (ordinal > 1) {
        yield '{"handoff":"按新屏重新规划"}\n';
        return;
      }
      final unlink = round.onCancel(() {
        aborts++;
        if (!server.isClosed) server.close();
      });
      try {
        sent.complete();
        launch.modelSent();
        yield* server.stream;
      } finally {
        unlink();
      }
    },
  );
}

void main() {
  test('selected package opens use a private operation and never retry an old host refusal', () async {
    for (final background in [false, true]) {
      final calls = <(String, Map<String, Object?>)>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, arguments) async {
          calls.add((name, arguments));
          return const PhoneOperatorToolOutput('手机任务已停止或已结束，后续步骤没有执行。', isError: true);
        },
      );
      final initial = PhoneOperatorScreen(background ? before.replaceFirst('s1', 'b1') : before);
      final result = await adapter.openForPlan(
        'org.example.maps',
        initial,
        PhoneOperatorCancellation(),
        background: background,
      );
      expect(result.outcome, PhoneOperatorOutcome.unknown);
      expect(identical(result.screen, initial), isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.$1, 'openPackage');
      expect(calls.single.$2, {'app': 'org.example.maps', if (background) 'background': true});
    }
  });

  test('an accepted prelaunch with hidden accessibility content clears the old screen without another read', () async {
    for (final background in [false, true]) {
      final calls = <String>[];
      final id = background ? 'b2' : 's2';
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, arguments) async {
          calls.add(name);
          return PhoneOperatorToolOutput(
            'opened\n\n屏幕 $id · Maps\n当前应用隐藏了无障碍内容，无法读取或操作。请 handoff。',
            openedPackage: 'org.dsh.maps',
          );
        },
      );
      final initial = PhoneOperatorScreen(background ? before.replaceFirst('s1', 'b1') : before);
      final result = await adapter.openForPlan(
        'org.dsh.maps',
        initial,
        PhoneOperatorCancellation(),
        background: background,
      );
      expect(result.outcome, PhoneOperatorOutcome.sensitive);
      expect(result.screen.text, isEmpty);
      expect(calls, ['openPackage']);
    }
  });

  test('an attested complete background detail frame releases the buffered key without another read', () async {
    // Matches BackgroundCompactCompletenessTest's real detailed renderer rows and coordinates.
    const detail = '屏幕 b2 · 后台屏 · Maps · 竖屏 · 键盘收起 · 共 5 项\n中部\n'
        '  [1] 按钮 Item 1 @[0,10,100,20]\n'
        '  [2] 按钮 Item 2 @[0,20,100,30]\n'
        '  [3] 按钮 Item 3 @[0,30,100,40]\n'
        '  [4] 按钮 Item 4 @[0,40,100,50]\n'
        '  [5] 按钮 Item 5 @[0,50,100,60]';
    for (final (status, complete) in [
      ('\n（树扫描完整；已读元素全列出）', true),
      ('', false), // Old detail has no positive scan/serialization evidence.
      ('\n（树扫描未知；已读元素省略数未知）', false),
      ('\n（树扫描未完整；已读元素全列出）\n（控件树扫描未完整结束；未读取的节点数量未知）', false),
      ('\n（树扫描完整；另有 3 项已读元素未列出）\n（本次已读取的元素中另有 3 项未列出；未列出的元素没有可用编号）', false),
    ]) {
      final task = PhoneOperatorCancellation();
      final calls = <String>[];
      final initial = PhoneOperatorScreen('屏幕 b1 · 后台屏 · 竖屏 · 键盘收起 · 共 0 项');
      final opened = '$detail$status';
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, args) async {
          calls.add(name);
          if (name == 'openPackage') {
            expect(args, {'app': 'org.dsh.maps', 'background': true});
            return PhoneOperatorToolOutput(opened, openedPackage: 'org.dsh.maps');
          }
          expect(name, 'run');
          expect(args, {'screen': 'background', 'steps': [{'do': 'key', 'key': 'back'}]});
          return nativePlan('key', opened.replaceFirst('b2', 'b3'));
        },
      );
      final launch = PhoneOperatorPrelaunch((
        label: 'Maps',
        package: 'org.dsh.maps',
      ), () => adapter.openForPlan('org.dsh.maps', initial, task, background: true));
      var requests = 0;
      final result = await runPhoneOperator(
        goal: '打开后台地图后返回',
        initialScreen: initial,
        maxSteps: 3,
        timeBudget: const Duration(seconds: 5),
        cancellation: task,
        prelaunch: launch,
        execute: adapter.execute,
        request: (_, _, _) async* {
          requests++;
          launch.modelSent();
          yield '{"do":"key","key":"back"}\n{"handoff":"核对结果"}\n';
        },
      );
      expect(calls, complete ? ['openPackage', 'run'] : ['openPackage']);
      expect(requests, 1);
      expect(result.confirmedActions, complete ? ['open', 'key'] : isEmpty);
      if (complete) expect(result.reason, '核对结果');
    }
  });

  for (final afterFirst in [false, true]) {
    test(
      'prelaunch cancellation closes a silent stream ${afterFirst ? 'between commands' : 'before its first command'}',
      () async {
        var sourceCancellations = 0;
        final source = StreamController<PhoneOperatorCommand>(
          onCancel: () {
            sourceCancellations++;
          },
        );
        final round = PhoneOperatorCancellation();
        final recorded = Completer<void>();
        final launch = PhoneOperatorPrelaunch((
          label: 'Maps',
          package: 'org.dsh.maps',
        ), () async => PhoneOperatorStepResult(PhoneOperatorOutcome.done, PhoneOperatorScreen(after)));
        final guarded = StreamIterator(launch.guard(source.stream, round, (_) => recorded.complete()));
        launch.modelSent();
        try {
          var pending = guarded.moveNext();
          await recorded.future;
          if (afterFirst) {
            source.add(PhoneOperatorCommand.parse({'do': 'key', 'key': 'back'}));
            expect(await pending, isTrue);
            expect(guarded.current, isA<PhoneOperatorStep>());
            pending = guarded.moveNext();
          }
          await Future<void>.delayed(Duration.zero);
          round.cancel();
          await Future<void>.delayed(Duration.zero);
          expect(sourceCancellations, 1);
          expect(await pending, isFalse);
        } finally {
          await source.close();
          await guarded.cancel();
        }
      },
    );
  }

  test('a failed pre-open stream cannot replace an attested canvas observation', () async {
    const canvas = '屏幕 s2 · 画布 · 竖屏 · 键盘收起 · 共 0 项\n（没有可读的元素）';
    final f = Fixture();
    final running = f.run();
    await f.opening.future;
    f.server.addError(StateError('first model stream failed'));
    await f.server.close();
    // Let the buffered read finish its error path while the native OPEN is held.
    await Future<void>(() {});
    f.release.complete(const PhoneOperatorToolOutput(canvas, openedPackage: 'com.tencent.mm'));
    final result = await running;
    expect(f.inputs.length, 2);
    expect(f.inputs.last['screens'].last, canvas);
    expect(f.calls, ['openPackage']);
    expect(result.confirmedActions, ['open']);
    expect(result.reason, '按新屏重新规划');
  });

  test('an attested empty canvas discards the pre-open plan and reaches the model', () async {
    const canvas = '屏幕 s2 · 画布 · 竖屏 · 键盘收起 · 共 0 项\n（没有可读的元素）';
    final f = Fixture();
    final running = f.run();
    await f.opening.future;
    f.server.add('{"do":"key","key":"back"}\n');
    f.release.complete(const PhoneOperatorToolOutput(canvas, openedPackage: 'com.tencent.mm'));
    final result = await running;
    expect(f.calls, ['openPackage']);
    expect(f.inputs.length, 2);
    expect(f.inputs.last['screens'].last, canvas);
    expect(result.confirmedActions, ['open']);
    expect(result.completed, isFalse);
    expect(result.reason, '按新屏重新规划');
  });

  test('unchanged canvas text still allows the model to receive this launch’s new capture', () async {
    const canvas = ' · 画布 · 竖屏 · 键盘收起 · 共 0 项\n（没有可读的元素）';
    final initial = PhoneOperatorScreen('屏幕 s1$canvas');
    final task = PhoneOperatorCancellation();
    final adapter = PhoneOperatorLegacy(
      call: (tool, _) async {
        expect(tool, 'openPackage');
        return const PhoneOperatorToolOutput('屏幕 s3$canvas', openedPackage: 'org.maps');
      },
    );
    final launch = PhoneOperatorPrelaunch((
      label: 'Maps',
      package: 'org.maps',
    ), () => adapter.openForPlan('org.maps', initial, task, background: false));
    var samples = 0;
    final requests = <String>[];
    final result = await runPhoneOperator(
      goal: '查看画布',
      initialScreen: initial,
      maxSteps: 3,
      timeBudget: const Duration(seconds: 5),
      cancellation: task,
      prelaunch: launch,
      observeForRequest: (_, _) async =>
          PhoneOperatorStepResult(PhoneOperatorOutcome.done, PhoneOperatorScreen('屏幕 s${++samples * 2}$canvas')),
      request: (_, input, _) async* {
        requests.add((jsonDecode(input)['screens'] as List).last as String);
        if (requests.length == 1) launch.modelSent();
        yield '{"handoff":"交还"}\n';
      },
      execute: (_, _, _) async => throw StateError('unexpected device action'),
    );
    expect(requests, ['屏幕 s2$canvas', '屏幕 s4$canvas']);
    expect(result.confirmedActions, ['open']);
    expect(result.reason, '交还');
  });

  test('an explicit open from a new request still runs after the prelaunch plan ends', () async {
    final calls = <String>[];
    final initial = PhoneOperatorScreen(before);
    final opened = PhoneOperatorScreen(after);
    final settings = PhoneOperatorScreen('屏幕 s4 · 设置 · 竖屏 · 键盘收起 · 共 1 项\n顶部\n  [1] 文本 设置');
    final launch = PhoneOperatorPrelaunch((label: '微信', package: 'com.tencent.mm'), () async {
      calls.add('prelaunch');
      return PhoneOperatorStepResult(PhoneOperatorOutcome.done, opened);
    });
    var requests = 0;
    final result = await runPhoneOperator(
      goal: '回到微信',
      initialScreen: initial,
      maxSteps: 3,
      timeBudget: const Duration(seconds: 5),
      cancellation: PhoneOperatorCancellation(),
      prelaunch: launch,
      observeForRequest: (current, _) async =>
          identical(current, opened) ? PhoneOperatorStepResult(PhoneOperatorOutcome.done, settings) : null,
      request: (_, input, _) async* {
        if (++requests == 1) {
          launch.modelSent();
          yield '{"do":"tap","on":{"screen":"s1","id":1}}\n';
        } else {
          expect((jsonDecode(input)['screens'] as List).last, settings.text);
          yield '{"do":"open","app":"com.tencent.mm"}\n{"handoff":"核对结果"}\n';
        }
      },
      execute: (step, current, _) async {
        calls.add(step.action);
        expect(current, same(settings));
        return PhoneOperatorStepResult(PhoneOperatorOutcome.done, PhoneOperatorScreen(done));
      },
    );
    expect(requests, 2);
    expect(calls, ['prelaunch', 'open']);
    expect(result.confirmedActions, ['open', 'open']);
  });

  test('a quoted launch target must name the whole installed app', () {
    expect(phoneLaunchApp('Open "Maps and search for cafes"', listing), isNull);
    expect(phoneLaunchApp('Open "Maps" and search for cafes', listing)?.package, 'org.dsh.maps');
    expect(phoneLaunchApp('Open “org.dsh.maps” and search for cafes', listing)?.package, 'org.dsh.maps');
    expect(phoneLaunchApp('打开「微信并搜索咖啡」', listing), isNull);
    expect(phoneLaunchApp('Search for "微信" in "Maps"', listing)?.package, 'org.dsh.maps');
    const overlap = '共 2 个应用（名称 · 包名）：\nMaps · org.short\nMaps and search for cafes · org.long';
    expect(phoneLaunchApp('Open "Maps and search for cafes"', overlap)?.package, 'org.long');
    expect(phoneLaunchApp('Open "Next Week"', '共 1 个应用（名称 · 包名）：\nNext Week · org.calendar')?.package, 'org.calendar');
  });

  test('complete installation list plus literal unique positive target', () {
    expect(phoneLaunchApp('在微信里查看内容', listing)?.package, 'com.tencent.mm');
    expect(phoneLaunchApp('打开“微信”并搜索 “Maps”', listing)?.package, 'com.tencent.mm');
    expect(phoneLaunchApp('Search for a place in Maps', listing)?.package, 'org.dsh.maps');
    expect(phoneLaunchApp('打开商店 · 购物', listing)?.package, 'org.dsh.shop');
    for (final g in [
      '把“微信”输入到框内',
      '不要打开微信',
      'open org.dsh.maps.beta',
      '微信和Maps',
      'MapsExtra',
      '别用微信',
      '打开微信读书',
      '输入微信',
      'type Maps',
      '在浏览器搜索有关微信的资料',
      'Search for the history of Maps',
      '搜索“微信',
    ]) {
      expect(phoneLaunchApp(g, listing), null, reason: g);
    }
    expect(phoneLaunchApp('微信', listing.replaceFirst('共 3', '共 4')), null);
    expect(phoneLaunchApp('微信', '共 2 个应用（名称 · 包名）：\n微信 · x.a\n微信 · x.b'), null);
  });

  test('explicit deferment is not a first action but quoted search data stays literal', () {
    for (final goal in [
      'Open Maps to search for cafés later',
      'Open Maps to search for cafés tomorrow',
      'Open Maps to search for cafés next week',
      'Open Maps to search for cafés _next week_',
      'Open Maps to search for cafés __NEXT WEEK__',
      '打开微信搜索咖啡 下周执行',
      '打开微信搜索咖啡（稍后）',
      '打开微信搜索咖啡（晚点）',
      'Open Maps to search for cafés (wait for my go-ahead to open Maps)',
      '打开 Maps 搜索咖啡（收到我的许可才开始操作）',
    ]) {
      expect(phoneLaunchApp(goal, listing), isNull, reason: goal);
    }
    for (final goal in [
      'Open Maps to search for "later"',
      'Open Maps to search for "next week"',
      'Open Maps to search for "_next week_"',
      'Open Maps to search for authors of _next weekend_',
      'Open Maps to search for tag foo_next week_bar',
      '打开微信搜索“下周”',
      '打开微信搜索“稍后”',
      'Open Maps to search for "cafés (wait for my go-ahead to open Maps)"',
      '打开 Maps 搜索“咖啡（收到我的许可才开始操作）”',
    ]) {
      expect(phoneLaunchApp(goal, listing), isNotNull, reason: goal);
    }
  });

  test(
    'one early step waits for actual open, duplicate is suppressed, next dispatch need not wait for end of stream',
    () async {
      final f = Fixture();
      final future = f.run();
      await Future.wait([f.sent.future, f.opening.future]);
      f.server.add(
        '{"do":"open","app":"微信"}\n{"do":"tap","on":{"text":"Next","role":"button"},"expect":{"exists":{"text":"已到达"}}}\n',
      );
      await Future<void>.delayed(Duration.zero);
      expect(f.calls, ['openPackage']);
      f.release.complete(const PhoneOperatorToolOutput(after, openedPackage: 'com.tencent.mm'));
      await Future.any<void>([
        f.tapped.future,
        future.then<void>((r) => fail('Operator exited before tap: ${r.reason}')),
      ]);
      expect(f.calls, ['openPackage', 'run']);
      expect(f.server.isClosed, isFalse);
      f.server.add('{"done":true,"evidence":["[1] 文本 已到达"]}\n');
      await f.server.close();
      final r = await future;
      expect(r.completed, true);
      expect(r.steps.length, 2);
      expect(f.inputs.single['opening_app'], {'package': 'com.tencent.mm', 'screens_before_open': true});
    },
  );

  test('model errors before first command retain confirmed same-call open and screen', () async {
    final f = Fixture();
    final future = f.run();
    await f.opening.future;
    f.server.addError(StateError('model disconnected'));
    await f.server.close();
    f.release.complete(const PhoneOperatorToolOutput(after, openedPackage: 'com.tencent.mm'));
    final r = await future;
    expect(r.completed, false);
    expect(r.screen.text, after);
    expect(r.steps.single, contains('open com.tencent.mm → done'));
    expect(f.calls, ['openPackage']);
  });

  test('parent stop retains only the attested successful open and never runs a buffered key', () async {
    const package = 'com.tencent.mm';
    for (final (response, confirmed) in [
      (const PhoneOperatorToolOutput(after, openedPackage: package), true),
      (const PhoneOperatorToolOutput(after, openedPackage: 'other.app'), false),
      (const PhoneOperatorToolOutput(after, isError: true, openedPackage: package), false),
      (const PhoneOperatorToolOutput(after, readRestricted: true, openedPackage: package), false),
      (const PhoneOperatorToolOutput('opened', openedPackage: package), false),
      (PhoneOperatorToolOutput(after.replaceFirst('s2', 'b2'), openedPackage: package), false),
      (const PhoneOperatorToolOutput('$after\n提示：页面元素太多', openedPackage: package), false),
      (
        const PhoneOperatorToolOutput(
          '$after\n提示：这是系统权限 / 安全相关页面，DSH 只看不操作；需要的话用 handoff 交给用户。',
          openedPackage: package,
        ),
        false,
      ),
      (const PhoneOperatorToolOutput(after, openedPackage: package, userInterjections: ['暂停']), false),
    ]) {
      final f = Fixture();
      final work = f.run();
      await f.opening.future;
      f.server.add('{"do":"key","key":"back"}\n');
      f.task.cancel();
      f.release.complete(response);
      final result = await work;
      expect(result.completed, isFalse);
      expect(result.reason, contains('任务已停止'));
      expect(result.steps.single.contains('open $package → done'), confirmed);
      if (confirmed) expect(result.screen.text, after);
      expect(f.calls, ['openPackage']);
    }
  });

  test('no first token is needed to reject failed, redirected, missing, truncated or wrong-plane opens', () async {
    for (final response in [
      const PhoneOperatorToolOutput(after, openedPackage: 'different.package'),
      const PhoneOperatorToolOutput(after),
      const PhoneOperatorToolOutput('这一条手机动作已取消，没有执行；本轮其他手机操作不受影响。', isError: true),
      const PhoneOperatorToolOutput('打开成功', openedPackage: 'com.tencent.mm'),
      PhoneOperatorToolOutput(after.replaceFirst('s2', 'b2'), openedPackage: 'com.tencent.mm'),
      const PhoneOperatorToolOutput('$after\n  …另有 2 项', openedPackage: 'com.tencent.mm'),
    ]) {
      final f = Fixture();
      final future = f.run();
      await f.opening.future;
      f.release.complete(response);
      final r = await future;
      expect(r.completed, false);
      expect(r.steps.length, 1);
      expect(r.reason, isNotEmpty);
      expect(r.steps.single, endsWith(' ${r.reason}'), reason: 'handoff must report the recorded OPEN failure');
      expect(f.calls, ['openPackage']);
      expect(f.aborts, 1);
    }
  });
  test('nested numeric screen selector invalidates the whole remaining first response', () async {
    final f = Fixture();
    final future = f.run();
    await f.opening.future;
    f.server.add(
      '{"do":"tap","on":{"text":"Next","role":"button"},"expect":{"any":[{"exists":{"screen":"s2","id":1}}]}}\n{"do":"key","key":"home"}\n',
    );
    f.release.complete(const PhoneOperatorToolOutput(after, openedPackage: 'com.tencent.mm'));
    final r = await future;
    expect(r.reason, '按新屏重新规划');
    expect(r.steps.length, 1);
    expect(f.calls, ['openPackage']);
    expect(f.inputs.last['opening_app'], isNull);
    expect((f.inputs.last['screens'] as List).last, after);
  });
}
