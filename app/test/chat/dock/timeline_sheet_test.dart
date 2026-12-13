// The Timeline sheet: the chronicle tab (时间脉络) after DSH-better-sidebar,
// cards that open in place, and the task and report pages inside the sheet.

import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/state/timeline_actions.dart';
import 'package:dsh_app/ui/chat/dock/timeline_sheet.dart';
import 'package:dsh_app/ui/common/sheet_title_bar.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/timeline_fixture.dart';

class _Panels extends SessionPanelsController {
  _Panels(super.sessionId);

  @override
  SessionPanels build() => SessionPanels(timeline: timelineView());
}

Future<void> _open(WidgetTester tester) async {
  usePhoneView(tester);
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(onPressed: () => showTimelineSheet(context, 's1'), child: const Text('open')),
          ),
        ),
      ),
      overrides: [sessionPanelsProvider.overrideWith2(_Panels.new), timelineEditableProvider.overrideWithValue(true)],
    ),
  );
  await tester.tap(find.text('open'));
  // The plan breathes while a task is under way: frames, not settling.
  await pumpFrames(tester, 8);
}

Future<void> _chronicle(WidgetTester tester) async {
  await tester.tap(find.text('时间脉络 4'));
  await pumpFrames(tester, 6);
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the chronicle: the outermost report with its calls, what it asks, the tasks it moved', (tester) async {
    await _open(tester);
    await _chronicle(tester);
    expect(find.text('全部 4'), findsOneWidget);
    expect(find.text('周期报告 1'), findsOneWidget);
    expect(find.text('任务演进 3'), findsOneWidget);
    expect(find.text('讨论 1'), findsOneWidget);

    expect(find.text('4h'), findsOneWidget);
    expect(find.text('8 次调用'), findsOneWidget);
    expect(find.text('20:40  ·  工作 58s'), findsOneWidget, reason: 'the time and the work by the mark');
    expect(find.textContaining('现在可以让我把已核对过的字段表'), findsOneWidget);
    expect(find.textContaining('演示叶子'), findsOneWidget);
    expect(find.textContaining('67→65%'), findsOneWidget);
    expect(find.textContaining('休止 7 天 9 小时'), findsOneWidget);
    expect(find.textContaining('这一小时只做了核对'), findsNothing, reason: 'the 1h report is inside the 4h one');

    await tester.tap(find.text('查看下级汇总（1h · 15m）'));
    await pumpFrames(tester, 6);
    expect(find.text('这一小时只做了核对。'), findsOneWidget);
    expect(find.text('1h'), findsOneWidget);
    expect(find.text('15m'), findsOneWidget);
  });

  testWidgets('a burst of updates shows three, the rest on a tap; a row opens the task', (tester) async {
    await _open(tester);
    await _chronicle(tester);
    await tester.tap(find.text('任务演进 3'));
    await pumpFrames(tester, 6);
    await tester.scrollUntilVisible(find.text('展开其余 3 项'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('高权重待办'), findsNothing);
    await tester.tap(find.text('展开其余 3 项'));
    await pumpFrames(tester, 6);
    expect(find.text('高权重待办'), findsOneWidget);
    expect(find.text('0→100%'), findsWidgets);

    await tester.tap(find.text('高权重待办'));
    await pumpFrames(tester, 6);
    expect(find.text('演进记录'), findsOneWidget);
    expect(find.text('演示叶子'), findsWidgets, reason: 'the group above, in the trail');
  });

  testWidgets('the report page: when, how much work, all of it; back finds the chronicle as it was', (tester) async {
    await _open(tester);
    await _chronicle(tester);
    await tester.tap(find.text('8 次调用'));
    await pumpFrames(tester, 6);
    expect(find.text('周期报告 · 4 小时'), findsOneWidget);
    expect(find.text('58 秒'), findsOneWidget);
    expect(find.text('需要你做的'), findsOneWidget);
    expect(find.text('这段时间推进的任务'), findsOneWidget);
    expect(find.text('下级汇总'), findsOneWidget);

    // Scrolled down, down a level, and back up twice; the page is where it
    // was left.
    double scrolled() => Scrollable.of(tester.element(find.text('下级汇总'))).position.pixels;
    await tester.drag(find.text('下级汇总'), const Offset(0, -160));
    await pumpFrames(tester, 6);
    final offset = scrolled();
    expect(offset, greaterThan(0));
    await tester.tap(find.text('这一小时只做了核对。'));
    await pumpFrames(tester, 6);
    expect(find.text('周期报告 · 1 小时'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await pumpFrames(tester, 6);
    expect(find.text('周期报告 · 4 小时'), findsOneWidget);
    expect(scrolled(), offset);
    await tester.tap(find.byTooltip('返回'));
    await pumpFrames(tester, 6);
    expect(find.text('全部 4'), findsOneWidget, reason: 'still on the chronicle');
    expect(find.text('8 次调用'), findsOneWidget);
  });

  testWidgets('a discussion card opens in full, and its task is a tap away', (tester) async {
    await _open(tester);
    await _chronicle(tester);
    await tester.tap(find.text('讨论 1'));
    await pumpFrames(tester, 6);
    expect(find.text('这是啥？'), findsOneWidget);
    expect(find.text('已回复'), findsOneWidget);
    expect(find.text('8 次调用'), findsNothing);
    await tester.tap(find.text('低权重待办'));
    await pumpFrames(tester, 6);
    expect(find.byType(SheetTitleBar), findsOneWidget);
    expect(find.text('2 / 5'), findsOneWidget);
    expect(find.text('讨论'), findsOneWidget);
  });

  testWidgets('a long press opens a task\'s page: its place, history and actions', (tester) async {
    await _open(tester);
    expect(find.text('子代理 A：整理读视图字段清单'), findsNothing, reason: 'a finished group starts folded');
    await tester.tap(find.text('字段清单'));
    await pumpFrames(tester, 6);
    await tester.longPress(find.text('子代理 A：整理读视图字段清单'));
    await pumpFrames(tester, 6);
    expect(find.text('时间线功能演示'), findsOneWidget);
    expect(find.text('演进记录'), findsOneWidget);
    expect(find.text('0% → 100%'), findsOneWidget);
    expect(find.text('详细记录'), findsOneWidget);
    expect(find.text('相关报告'), findsNothing, reason: 'no report covers that day');
    expect(find.text('留言'), findsOneWidget);
    expect(find.text('暂停'), findsNothing, reason: 'done');
  });

  testWidgets('a group\'s page lists its subtasks, which open in turn', (tester) async {
    await _open(tester);
    await tester.longPress(find.text('字段清单'));
    await pumpFrames(tester, 6);
    expect(find.text('子任务'), findsOneWidget);
    expect(find.text('同时进行'), findsOneWidget);
    await tester.tap(find.text('子代理 B：整理使用 FAQ'));
    await pumpFrames(tester, 6);
    expect(find.text('同时进行'), findsNothing, reason: 'on the subtask now');
    expect(find.byIcon(AppIcons.back), findsOneWidget);

    // Its trail leads back up to the group.
    await tester.tap(find.text('字段清单'));
    await pumpFrames(tester, 6);
    expect(find.text('子任务'), findsOneWidget);
  });

  testWidgets('the overview opens in full: every task under way and every one stuck', (tester) async {
    await _open(tester);
    expect(find.text('合并成一份说明'), findsWidgets);
    expect(find.textContaining('+1'), findsWidgets);
    await tester.tap(find.text('正在做'));
    await pumpFrames(tester, 6);
    expect(find.text('低权重待办'), findsNWidgets(2), reason: 'in the overview and in the tree');
  });
}
