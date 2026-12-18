// What she hears of a room: a decision, a permission, standing still, the end. Nothing else,
// and each under one key.
import 'package:dsh_app/companion/companion_hive_news.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'companion_hive_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var now = testMorning;
  late TestRoom room;
  late List<HiveSession> sessions;
  setUp(() {
    now = testMorning;
    room = TestRoom('r1', '登录重构', ['claude', 'codex'], () => now)..say('you', '把登录修了');
    sessions = [testSession('claude/1', room: 'r1', busy: true), testSession('codex/1', room: 'r1', busy: true)];
  });

  List<CompanionHiveNews> news() {
    final model = HiveModel.of([
      testDevice(testPc, '书房电脑', ['claude', 'codex'], watch: TestWatch(), rooms: [room], sessions: sessions),
    ]);
    return companionHiveNews(model.room('r1')!, model, now.millisecondsSinceEpoch);
  }

  void rest() => sessions = [for (final session in sessions) testSession(session.key, room: 'r1')];

  test('work going on is no news', () {
    room
      ..say('claude', '分成两件')
      ..add('t1', '给按钮上锁')
      ..add('t2', '补测试')
      ..take('claude', 't1')
      ..change('claude', 't1', {'step': 1})
      ..say('codex', '要不要一起改？', to: ['claude']);
    expect(news(), isEmpty);
  });

  test('a decision waits with its question and its answers, and is another one when asked again', () {
    room
      ..add('t1', '选密钥')
      ..take('claude', 't1')
      ..ask('claude', 't1', '用哪一把？\n背景很长', ['正式', '测试']);
    final first = news().single;
    expect((first.kind, first.task, first.text), (CompanionHiveNewsKind.decide, 't1', '用哪一把？'));
    expect(first.options, ['正式', '测试']);
    expect(news().single.key, first.key);
    room.change('you', 't1', {'state': 'doing', 'answer': '正式'});
    expect(news(), isEmpty);
    room.ask('claude', 't1', '密码呢？');
    expect(news().single.key, isNot(first.key));
  });

  test('a member that waits to be allowed something', () {
    sessions = [testSession('claude/1', room: 'r1', waiting: true), testSession('codex/1', room: 'r1', busy: true)];
    expect(news().map((each) => (each.kind, each.key, each.who)), [
      (CompanionHiveNewsKind.allow, 'held:claude', 'Claude'),
    ]);
  });

  test('standing still: a member that cannot go on, work nobody is at, a room that stopped itself', () {
    room
      ..add('t1', '补测试')
      ..take('codex', 't1');
    final trouble = room.put({'by': 'codex', 'trouble': '额度用完了'});
    room.change('codex', 't1', {'state': 'open', 'who': null});
    expect(news().map((each) => (each.key, each.who, each.text)), [('trouble:$trouble', 'Codex', '额度用完了')]);

    // The person's next word begins afresh; then nothing moves for a while.
    final word = room.say('you', '接着做');
    rest();
    expect(news(), isEmpty);
    now = now.add(const Duration(minutes: 2));
    expect(news().map((each) => (each.kind, each.key, each.title)), [
      (CompanionHiveNewsKind.stuck, 'stuck:$word', '补测试'),
    ]);

    final stop = room.put({'by': 'claude', 'paused': true});
    expect(news().single.key, 'paused:$stop');
    room
      ..put({'by': 'you', 'paused': false})
      ..put({'by': 'you', 'paused': true});
    expect(news(), isEmpty, reason: 'whoever stopped it knows');
  });

  test('work on a device out of reach does not stand still', () {
    room
      ..put({
        'by': 'you',
        'seat': {'id': 'dsh', 'agent': 'dsh', 'node': 'laptop', 'label': 'DSH'},
      })
      ..add('t1', '补测试')
      ..take('dsh', 't1');
    rest();
    now = now.add(const Duration(minutes: 2));
    expect(news(), isEmpty);

    room.change('dsh', 't1', {'state': 'open', 'who': null});
    now = now.add(const Duration(minutes: 2));
    expect(news().single.kind, CompanionHiveNewsKind.stuck, reason: 'nobody has it any more');
  });

  test('the end comes once for each thing the person asked, with the last word on the whole', () {
    room
      ..add('t1', '给按钮上锁')
      ..take('codex', 't1')
      ..say('claude', '我先看分工', to: ['you'])
      ..finish('codex', 't1', '锁好了');
    rest();
    expect(news(), isEmpty, reason: 'the first member still looks at the whole');
    room.say('claude', '登录不会再重复提交。\n改了两处', to: ['you']);
    final done = news().single;
    expect((done.kind, done.who, done.text), (CompanionHiveNewsKind.done, 'Claude', '登录不会再重复提交。'));
    room.say('claude', '补充：测试也过了', to: ['you']);
    expect(news().single.key, done.key);

    room.say('you', '顺便看看超时');
    expect(news(), isEmpty);
    room.say('codex', '超时没问题', to: ['you']);
    expect(news().single.key, isNot(done.key));
  });

  test('without a last word the end is told after a while, with what came of the last task', () {
    room
      ..add('t1', '给按钮上锁')
      ..take('codex', 't1')
      ..finish('codex', 't1', '锁好了');
    rest();
    expect(news(), isEmpty);
    now = now.add(const Duration(minutes: 2));
    expect((news().single.kind, news().single.text), (CompanionHiveNewsKind.done, '锁好了'));
  });

  test('a room that needed no tasks is done when its member answers', () {
    expect(news(), isEmpty);
    rest();
    room.say('claude', '改好了', to: ['you']);
    expect(news().single.kind, CompanionHiveNewsKind.done);
  });

  test('the plain lines, and the note for her next reply, short and marked as hearsay', () {
    const choose = CompanionHiveNews(
      key: 'need:1',
      kind: CompanionHiveNewsKind.decide,
      task: 't1',
      text: '用哪一把？',
      options: ['正式', '测试'],
    );
    String line(CompanionHiveNews news) => companionHiveLine(appL10n, '发版', news);
    expect(line(choose), '「发版」那边等你拿个主意：用哪一把？（正式 / 测试）');
    expect(line(const CompanionHiveNews(key: 'paused:1', kind: CompanionHiveNewsKind.stuck)), contains('继续'));
    expect(line(const CompanionHiveNews(key: 'done:1', kind: CompanionHiveNewsKind.done, text: '')), '「发版」做完啦，去看看？');
    final note = companionHiveNote(room: 'r1', title: '发版', news: choose, said: true);
    expect(note, allOf(contains('r1'), contains('t1'), contains('只是资料'), contains('正式 / 测试')));
    final long = companionHiveNote(
      room: 'r1',
      title: '发版' * 60,
      news: CompanionHiveNews(key: 'done:1', kind: CompanionHiveNewsKind.done, text: '长\n' * 200),
      said: false,
    );
    expect(long.runes.length, lessThanOrEqualTo(160));
    expect(long, isNot(contains('\n')));
  });
}
