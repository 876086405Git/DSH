// 手机技能 (docs/design/phone-skills.md §6): the skills page, a draft's
// 收下 / 不要, and the draft card in the chat the task ran in.
import 'dart:async';

import 'package:dsh_app/phone/phone_skill.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/phone_skill_draft_target.dart';
import 'package:dsh_app/state/phone_skills_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/widgets/phone_skill_banner.dart';
import 'package:dsh_app/ui/common/list_page_row.dart';
import 'package:dsh_app/ui/phone/phone_skill_detail_page.dart';
import 'package:dsh_app/ui/phone/phone_skills_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'support.dart';

const _sections = {
  'entry': '打开微信',
  'steps': '1. 进入对话\n2. 按住说话',
  'pitfalls': '- 松手太快会取消',
  'success': '对话里出现语音条',
  'handoff': '找不到联系人时',
};

Map<String, Object?> _skill({String state = 'trial', int uses = 0}) => {
  'name': 'phone-wechat-voice',
  'display': '微信发语音',
  'description': '在微信里给某人发语音消息',
  'whenToUse': '用户要在微信里发语音时',
  'apps': ['com.tencent.mm'],
  'source': 'learned',
  'state': state,
  'uses': uses,
  'recent': <String>[],
  'updatedAt': 100,
  'sections': _sections,
  'history': <int>[],
};

Map<String, Object?> _draft({String session = 'session-A'}) => {
  'id': 'd1',
  'name': 'phone-wechat-voice',
  'display': '微信发语音',
  'description': '在微信里给某人发语音消息',
  'whenToUse': '用户要在微信里发语音时',
  'apps': ['com.tencent.mm'],
  'kind': 'new',
  'sections': _sections,
  'body': 'full draft',
  'from': {'sessionId': session, 'taskId': 7},
  'createdAt': 101,
};

void main() {
  for (final confirmed in [false, true]) {
    testWidgets('an explicit retry keeps the current draft edits (confirmed: $confirmed)', (tester) async {
      await pumpPhone(tester, PhoneSkillEditPage.draft(draft: PhoneSkillDraft.fromMap(_draft())));
      final requests = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (call) async {
        if (call.method == 'skills.accept') {
          requests.add(call);
          return {'error': 'io', 'detail': 'Storage unavailable.', if (confirmed) 'acceptedFingerprint': 'version-a'};
        }
        throw MissingPluginException(call.method);
      });
      final field = find.byType(TextField).first;
      final save = find.byKey(const ValueKey('phone-skill-save'));
      await tester.enterText(field, 'Open the book');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect((requests.single.arguments as Map).containsKey('acceptedFingerprint'), isFalse);
      await tester.enterText(field, 'Open the second chapter');
      await tester.pump();
      expect(requests, hasLength(1));
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      final retry = requests.last.arguments as Map;
      expect(retry['draftId'], 'd1');
      expect(retry['edited']['entry'], 'Open the second chapter');
      expect(retry.containsKey('acceptedFingerprint'), confirmed);
      if (confirmed) expect(retry['acceptedFingerprint'], 'version-a');
    });
  }

  for (final field in [0, 4, -1]) {
    testWidgets('saved form sends only the edited field ($field)', (tester) async {
      final initial = _skill();
      final name = initial['name']! as String;
      final native = FakePhoneNative()..results['skills.save'] = {...initial, 'description': '另一版的说明'};
      await pumpPhone(tester, PhoneSkillEditPage.skill(skill: PhoneSkill.fromMap(initial)), native: native);
      if (field >= 0) {
        final input = find.byType(TextField).at(field);
        await tester.ensureVisible(input);
        await tester.enterText(input, '  新内容  ');
      }
      await tester.tap(find.byKey(const ValueKey('phone-skill-save')));
      await settlePhone(tester);
      expect(native.callsOf('skills.save').single.arguments, {
        'name': name,
        if (field == 0) 'display': '新内容',
        if (field == 4) 'sectionEdits': {'steps': '新内容'},
      });
      expect(native.callsOf('skills.get'), isEmpty);
    });
  }

  for (final leave in [false, true]) {
    testWidgets('a deleted skill closes only its current detail page (leave=$leave)', (tester) async {
      const name = 'phone-wechat-voice';
      final native = FakePhoneNative()..skills[name] = _skill();
      await pumpPhone(tester, Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneSkillsPage())),
        child: const Text('Open skills'),
      ))), native: native);
      await tester.tap(find.text('Open skills'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('微信发语音'));
      await tester.pumpAndSettle();
      final response = Completer<void>();
      var deletes = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (call) async {
        switch (call.method) {
          case 'skills.delete':
            expect(call.arguments, {'name': name});
            deletes++;
            await response.future;
            native.skills.remove(name);
            return <String, Object?>{};
          case 'skills.list':
            return {'learn': true, 'skills': native.skills.values.toList(), 'drafts': [], 'legacy': [], 'archived': []};
          case 'skills.get':
            return native.skills[name] ?? {'error': 'missing', 'detail': 'Skill not found.'};
          case 'appInfo':
            return <String, Object?>{};
          default:
            throw MissingPluginException(call.method);
        }
      });
      await tester.tap(find.byKey(const ValueKey('phone-skill-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await tester.pumpAndSettle();
      expect(deletes, 1);
      if (leave) {
        await tester.binding.handlePopRoute();
        await tester.pump();
      }
      response.complete();
      await tester.pumpAndSettle();
      expect(native.skills, isEmpty);
      expect(find.byType(PhoneSkillsPage), findsOneWidget);
      expect(find.byType(PhoneSkillDetailPage), findsNothing);
    });
  }

  testWidgets('draft editing still submits all five sections when accepted', (tester) async {
    final native = FakePhoneNative()..results['skills.accept'] = _skill();
    await pumpPhone(tester, PhoneSkillEditPage.draft(draft: PhoneSkillDraft.fromMap(_draft())), native: native);
    await tester.enterText(find.byType(TextField).first, '新的起点');
    await tester.tap(find.byKey(const ValueKey('phone-skill-save')));
    await settlePhone(tester);
    expect(native.callsOf('skills.accept').single.arguments, {
      'draftId': 'd1', 'edited': {..._sections, 'entry': '新的起点'},
    });
    expect(native.callsOf('skills.save'), isEmpty);
  });

  for (final (saved, timing, fails) in [
    (false, 'current', false), (false, 'current', true),
    (false, 'leaving', false), (false, 'leaving', true),
    (false, 'left', false), (false, 'left', true),
    (true, 'current', false), (true, 'leaving', false),
  ]) {
    testWidgets('an edit reply acts on its own route (saved=$saved, $timing, fails=$fails)', (tester) async {
      final native = FakePhoneNative()
        ..drafts['d1'] = _draft()
        ..skills['phone-wechat-voice'] = _skill();
      await pumpPhone(
        tester,
        Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => PhoneSkillsPage(drafts: !saved)),
          ),
          child: const Text('Open skills'),
        ))),
        native: native,
      );
      await tester.tap(find.text('Open skills'));
      await tester.pumpAndSettle();
      if (saved) {
        await tester.tap(find.text('微信发语音'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(ValueKey(saved ? 'phone-skill-edit' : 'phone-skill-draft-edit')));
      await tester.pumpAndSettle();
      final editor = tester.state(find.byType(PhoneSkillEditPage));
      final write = Completer<Map<String, Object?>>();
      final changes = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (call) async {
        if (call.method == 'skills.save' || call.method == 'skills.accept') {
          changes.add(call);
          return write.future;
        }
        if (call.method == 'skills.list') {
          return {'learn': true, 'skills': [_skill()], 'drafts': [if (fails) _draft()], 'legacy': [], 'archived': []};
        }
        if (call.method == 'skills.get') return _skill();
        if (call.method == 'appInfo') return <String, Object?>{};
        throw MissingPluginException(call.method);
      });
      await tester.tap(find.byKey(const ValueKey('phone-skill-save')));
      await tester.pump();
      expect(changes.single.method, saved ? 'skills.save' : 'skills.accept');
      if (timing != 'current') {
        await tester.binding.handlePopRoute();
        await tester.pump();
        if (timing == 'leaving') {
          expect(editor.mounted, isTrue);
          expect(ModalRoute.of(editor.context)!.isCurrent, isFalse);
        } else {
          await tester.pumpAndSettle();
          expect(editor.mounted, isFalse);
        }
      }
      write.complete(fails ? {'error': 'changed', 'detail': 'The skill changed.'} : _skill());
      await tester.pump(const Duration(milliseconds: 25));
      await tester.pumpAndSettle();

      final staysInEditor = timing == 'current' && fails;
      expect(find.byType(PhoneSkillEditPage), staysInEditor ? findsOneWidget : findsNothing);
      if (!staysInEditor) {
        expect(find.byType(saved ? PhoneSkillDetailPage : PhoneSkillsPage), findsOneWidget);
      }
      final notice = fails ? '这项技能在你改的时候变了，这次修改没有覆盖它。回去重新看看。' :
          saved ? '已保存' : '已收下「微信发语音」，先试用';
      expect(find.text(notice), timing == 'current' ? findsOneWidget : findsNothing);
      expect(changes, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  for (final saved in [true, false]) {
    testWidgets('an editor keeps later keyboard edits for an explicit save (saved=$saved)', (tester) async {
      await pumpPhone(tester, Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => saved
            ? PhoneSkillEditPage.skill(skill: PhoneSkill.fromMap(_skill()))
            : PhoneSkillEditPage.draft(draft: PhoneSkillDraft.fromMap(_draft())))),
        child: const Text('Open editor'),
      ))));
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();
      final input = find.byType(TextField).at(saved ? 3 : 0);
      if (saved) await tester.enterText(find.byType(TextField).first, '亲手改名');
      await tester.enterText(input, '第');
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '第一次', selection: TextSelection.collapsed(offset: 3), composing: TextRange(start: 0, end: 3),
      ));
      await tester.pump();
      final requests = <MethodCall>[];
      final replies = List.generate(3, (_) => Completer<Map<String, Object?>>());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (call) async {
        if (call.method == 'skills.save' || call.method == 'skills.accept') {
          requests.add(call);
          return replies[requests.length - 1].future;
        }
        if (call.method == 'skills.list') {
          return {'learn': true, 'skills': [_skill()], 'drafts': [], 'legacy': [], 'archived': []};
        }
        throw MissingPluginException(call.method);
      });
      final save = find.byKey(const ValueKey('phone-skill-save'));
      await tester.tap(save);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '第二', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2),
      ));
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.value.composing, const TextRange(start: 0, end: 2));
      // A completed IME edit may also deliberately return the text to the opening value.
      tester.testTextInput.enterText(_sections['entry']!);
      await tester.pump();
      expect(requests.single.method, saved ? 'skills.save' : 'skills.accept');
      expect((requests.single.arguments as Map)[saved ? 'sectionEdits' : 'edited']['entry'], '第一次');
      if (saved) expect((requests.single.arguments as Map)['display'], '亲手改名');
      replies[0].complete({..._skill(), 'display': '后来改的名称', 'description': '另一处改的说明'});
      await settlePhone(tester);
      await tester.pumpAndSettle();
      expect(find.byType(PhoneSkillEditPage), findsOneWidget);
      expect(tester.widget<TextField>(input).controller!.text, _sections['entry']);
      expect(requests, hasLength(1));

      await tester.tap(save);
      await tester.pump();
      expect(requests, hasLength(2));
      expect(requests.last.method, 'skills.save');
      expect(requests.last.arguments, {'name': _skill()['name'], 'sectionEdits': {'entry': _sections['entry']}});
      replies[1].complete({'error': 'changed', 'detail': 'The skill changed.'});
      await settlePhone(tester);
      expect(find.byType(PhoneSkillEditPage), findsOneWidget);
      await tester.enterText(input, '明确重试');
      await tester.tap(save);
      await tester.pump();
      expect(requests.last.arguments, {'name': _skill()['name'], 'sectionEdits': {'entry': '明确重试'}});
      replies[2].complete(_skill());
      await tester.pumpAndSettle();
      expect(find.text('Open editor'), findsOneWidget);
      expect(find.byType(PhoneSkillEditPage), findsNothing);
      expect(requests, hasLength(3));
    });
  }

  testWidgets('the page: 从做过的事里学 on by default, a learned skill with its state, turning learning off', (tester) async {
    final native = FakePhoneNative()..skills['phone-wechat-voice'] = _skill(state: 'active', uses: 12);
    await pumpPhone(tester, const PhoneSkillsPage(), native: native);
    expect(find.text('从做过的事里学'), findsOneWidget);
    expect(find.text('微信发语音'), findsOneWidget);
    expect(find.text('常用 · 用了 12 次'), findsOneWidget);
    await tester.tap(find.text('从做过的事里学'));
    await settlePhone(tester);
    expect(native.learn, isFalse);
    expect(find.text('关着时不再起草新技能，已收下的照常用'), findsOneWidget);
  });

  testWidgets('adding a tied skill leaves the other rows in place', (tester) async {
    String name(int index) => 'phone-reader-${String.fromCharCodes([97 + index ~/ 26, 97 + index % 26])}';
    Map<String, Object?> row(int index) => {
      ..._skill(), 'name': name(index), 'display': name(index), 'apps': <String>[],
    };
    final native = FakePhoneNative();
    for (var index = 0; index < 33; index++) {
      native.skills[name(index)] = row(index);
    }
    native.drafts['draft-new'] = {..._draft(), 'id': 'draft-new', 'name': name(33), 'display': name(33)};
    await pumpPhone(tester, const PhoneSkillsPage(), native: native);
    List<String> shown() => [
      for (final item in tester.widgetList<ListPageRow>(find.byType(ListPageRow)))
        if (item.title case final String title when title.startsWith('phone-reader-')) title,
    ];
    final before = shown();
    expect(before, hasLength(33));

    native.results['skills.accept'] = row(33);
    await containerOf(tester).read(phoneSkillsProvider.notifier).accept('draft-new');
    await settlePhone(tester);
    expect(shown(), hasLength(34));
    expect(shown().where((entry) => entry != name(33)), orderedEquals(before));

    final first = native.skills[name(0)]!;
    native.skills[name(0)] = {...first, 'state': 'active', 'uses': 1};
    native.skills[name(5)] = {...native.skills[name(5)]!, 'state': 'active', 'uses': 4};
    native.skills[name(1)] = {...native.skills[name(1)]!, 'state': 'suspended', 'uses': 8};
    await containerOf(tester).read(phoneSkillsProvider.notifier).reload();
    await settlePhone(tester);
    final ranked = shown();
    expect(ranked.take(2), orderedEquals([name(5), name(0)]));
    expect(ranked.last, name(1));
    final changed = {name(0), name(1), name(5), name(33)};
    expect(ranked.where((entry) => !changed.contains(entry)),
        orderedEquals(before.where((entry) => !changed.contains(entry))));
  });

  testWidgets('a switch rereads the saved state when writing its native mirror reports IO', (tester) async {
    const name = 'phone-wechat-voice';
    final native = FakePhoneNative()..skills[name] = _skill();
    await pumpPhone(tester, const PhoneSkillsPage(), native: native);
    final toggle = find.descendant(of: find.byKey(const ValueKey('phone-skill-$name')), matching: find.byType(Switch));
    expect(tester.widget<Switch>(toggle).value, isTrue);
    final reads = native.callsOf('skills.list').length;

    // The store already committed the suspension. Only a subsequent list exposes it to the page.
    native.skills[name] = _skill(state: 'suspended');
    native.results['skills.setEnabled'] = {'error': 'io', 'detail': 'Phone skill storage is unavailable.'};
    await tester.tap(toggle);
    await settlePhone(tester);

    expect(native.callsOf('skills.setEnabled').single.arguments, {'name': name, 'on': false});
    expect(native.callsOf('skills.list').length, reads + 1);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(find.text('手机技能暂时用不了，稍后再试。'), findsOneWidget);
  });

  for (final (host, selected) in [
    (HostRef.local, 'prior-session'),
    (const HostRef.ssh('lab'), 'prior-session'),
    (const HostRef.ssh('lab'), 'session-A'),
    (const HostRef.relay('other-device'), 'prior-session'),
  ]) {
    testWidgets('a native draft opens its source chat on this phone from ${host.kind} with $selected', (tester) async {
      final native = FakePhoneNative()..drafts['d1'] = _draft();
      String? displayedSession;
      await pumpPhone(tester, Consumer(builder: (context, ref, _) {
        displayedSession = ref.watch(currentSessionProvider);
        return Scaffold(body: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneSkillsPage(drafts: true))),
          child: const Text('Review drafts'),
        ));
      }), native: native, host: host);
      final container = containerOf(tester);
      container.read(currentSessionProvider.notifier).select(selected);
      final sessionsAtHostChange = <String?>[];
      final subscription = container.listen(activeHostProvider, (_, next) {
        if (next.isLocal) sessionsAtHostChange.add(displayedSession);
      });
      addTearDown(subscription.close);
      await tester.tap(find.text('Review drafts'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-skill-draft-source')));
      await tester.pumpAndSettle();
      expect(find.text('Review drafts'), findsOneWidget);
      expect(container.read(activeHostProvider), HostRef.local);
      expect(container.read(currentSessionProvider), 'session-A');
      if (!host.isLocal) expect(sessionsAtHostChange, [null]);
    });
  }

  testWidgets('待确认: 收下 accepts the draft natively', (tester) async {
    final native = FakePhoneNative()
      ..drafts['d1'] = _draft()
      ..results['skills.accept'] = _skill();
    await pumpPhone(tester, const PhoneSkillsPage(drafts: true), native: native);
    expect(find.text('待确认 1'), findsOneWidget);
    expect(find.text('DSH 学会了一个新做法'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone-skill-draft-accept')));
    await settlePhone(tester);
    expect(native.calls.where((c) => c.method == 'skills.accept'), hasLength(1));
    expect(native.drafts, isEmpty);
    expect(find.text('没有要确认的草稿'), findsOneWidget);
  });

  for (final (error, expired, extraReads) in [('changed', true, 1), ('changed', false, 1), ('sensitive', false, 0)]) {
    testWidgets('accepting a draft reloads its actual presence on conflict ($error, expired=$expired)', (tester) async {
      final native = FakePhoneNative()..drafts['d1'] = _draft();
      await pumpPhone(tester, const Scaffold(body: PhoneSkillBanner(sessionId: 'session-A')), native: native);
      final reads = native.callsOf('skills.list').length;
      expect(find.byType(PhoneSkillDraftCard), findsOneWidget);
      if (expired) native.drafts.remove('d1');
      native.results['skills.accept'] = {'error': error, 'detail': 'Draft could not be accepted.'};

      await tester.tap(find.byKey(const ValueKey('phone-skill-draft-accept')));
      await settlePhone(tester);
      expect(native.callsOf('skills.accept'), hasLength(1));
      expect(find.byType(PhoneSkillDraftCard), expired ? findsNothing : findsOneWidget);
      expect(native.callsOf('skills.list'), hasLength(reads + extraReads));
    });
  }

  testWidgets('discard keeps the draft hidden until native confirms its absence, even after a failed refresh', (tester) async {
    final native = FakePhoneNative()..drafts['d1'] = _draft();
    await pumpPhone(tester, const PhoneSkillsPage(drafts: true), native: native);
    final container = containerOf(tester);
    final reads = native.callsOf('skills.list').length;
    await tester.tap(find.byKey(const ValueKey('phone-skill-draft-discard')));
    await tester.pumpAndSettle();
    expect(container.read(hiddenSkillDraftsProvider), {'d1'});
    expect(native.callsOf('skills.discard'), isEmpty);
    native.results['skills.list'] = {'error': 'io', 'detail': 'Cannot read drafts.'};
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(native.callsOf('skills.discard'), hasLength(1));
    expect(native.drafts, isEmpty);
    expect(native.callsOf('skills.list'), hasLength(reads + 1));
    expect(container.read(hiddenSkillDraftsProvider), {'d1'});
    expect(find.byType(PhoneSkillDraftCard), findsNothing);

    native.results.remove('skills.list');
    native.pushSkill({'type': 'skillDraft', 'draft': <String, Object?>{}});
    await settlePhone(tester);
    expect(native.callsOf('skills.list'), hasLength(reads + 2));
    expect(container.read(hiddenSkillDraftsProvider), isEmpty);
  });

  testWidgets('the chat shows only its own task\'s draft', (tester) async {
    final native = FakePhoneNative()..drafts['d1'] = _draft();
    await pumpPhone(
      tester,
      const Scaffold(
        body: Column(
          children: [
            PhoneSkillBanner(sessionId: 'session-A'),
            PhoneSkillBanner(sessionId: 'session-B'),
          ],
        ),
      ),
      native: native,
    );
    expect(find.text('微信发语音'), findsOneWidget);
    expect(find.byType(PhoneSkillDraftCard), findsOneWidget);
  });

  testWidgets('a notified draft is exact until handled, including a second tap in the same chat', (tester) async {
    const older = '11111111-1111-4111-8111-111111111111';
    const newer = '22222222-2222-4222-8222-222222222222';
    final native = FakePhoneNative()
      ..drafts[older] = {..._draft(), 'id': older}
      ..drafts[newer] = {..._draft(), 'id': newer, 'name': 'phone-send-note', 'createdAt': 2000}
      ..results['skills.accept'] = _skill();
    await pumpPhone(tester, const Scaffold(body: PhoneSkillBanner(sessionId: 'session-A')), native: native);
    final selected = containerOf(tester).read(phoneSkillDraftTargetProvider.notifier);
    final card = find.byType(PhoneSkillDraftCard);
    String shown() => tester.widget<PhoneSkillDraftCard>(card).draft.id;
    expect(shown(), newer);
    selected.open('session-A', newer);
    await settlePhone(tester);
    selected.open('session-A', older);
    await settlePhone(tester);
    expect(shown(), older);
    expect(native.callsOf('skills.accept'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('phone-skill-draft-accept')));
    await settlePhone(tester);
    expect(native.callsOf('skills.accept').single.arguments, {'draftId': older});
    expect(shown(), newer);
    selected.open('session-A', older);
    await settlePhone(tester);
    expect(card, findsNothing);
    selected.open('session-A', null);
    await settlePhone(tester);
    expect(shown(), newer);
  });

  testWidgets('replacing a visible notified draft waits for another opening', (tester) async {
    const older = '11111111-1111-4111-8111-111111111111';
    const newer = '22222222-2222-4222-8222-222222222222';
    final native = FakePhoneNative()..drafts[older] = {..._draft(), 'id': older};
    await pumpPhone(tester, const Scaffold(body: PhoneSkillBanner(sessionId: 'session-A')), native: native);
    final scope = containerOf(tester);
    final selected = scope.read(phoneSkillDraftTargetProvider.notifier);
    selected.open('session-A', older);
    await settlePhone(tester);
    final card = find.byType(PhoneSkillDraftCard);
    expect(tester.widget<PhoneSkillDraftCard>(card).draft.id, older);

    native.drafts.remove(older);
    native.drafts[newer] = {..._draft(), 'id': newer};
    await scope.read(phoneSkillsProvider.notifier).reload();
    await settlePhone(tester);
    expect(card, findsNothing);
    expect(native.callsOf('skills.accept'), isEmpty);
    expect(native.callsOf('skills.discard'), isEmpty);

    selected.open('session-A', null);
    await settlePhone(tester);
    expect(tester.widget<PhoneSkillDraftCard>(card).draft.id, newer);
  });

  testWidgets('above the keyboard the chat draft keeps its name and buttons and drops the details', (tester) async {
    final native = FakePhoneNative()..drafts['d1'] = _draft();
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    // Like ChatScreen, rebuild from above the Scaffold when the keyboard moves.
    await pumpPhone(
      tester,
      Builder(
        builder: (context) {
          MediaQuery.viewInsetsOf(context);
          return Scaffold(body: PhoneSkillBanner(sessionId: 'session-A'));
        },
      ),
      native: native,
    );
    expect(find.text('微信发语音'), findsOneWidget);
    expect(find.text('在微信里给某人发语音消息'), findsNothing);
    expect(find.byKey(const ValueKey('phone-skill-draft-accept')), findsOneWidget);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('在微信里给某人发语音消息'), findsOneWidget);
  });

  for (final (presses, undo) in [(1, false), (1, true), (2, false), (2, true)]) {
    testWidgets('one discard decision per displayed draft (presses=$presses, undo=$undo)', (tester) async {
      final native = FakePhoneNative()
        ..drafts['d1'] = _draft()
        ..drafts['d2'] = {..._draft(session: 'session-B'), 'id': 'd2', 'name': 'phone-read-calendar', 'display': '另一份草稿'};
      final session = ValueNotifier('session-A');
      addTearDown(session.dispose);
      await pumpPhone(
        tester,
        Scaffold(body: ValueListenableBuilder<String>(
          valueListenable: session,
          builder: (_, value, _) => PhoneSkillBanner(sessionId: value),
        )),
        native: native,
      );
      final discard = find.byKey(const ValueKey('phone-skill-draft-discard'));
      for (var i = 0; i < presses; i++) {
        // The same enabled row can receive another pointer event before its next frame.
        await tester.tap(discard);
      }
      await tester.pumpAndSettle();
      expect(native.callsOf('skills.discard'), isEmpty);
      session.value = 'session-B';
      await settlePhone(tester);
      expect(find.text('另一份草稿'), findsOneWidget);
      if (undo) {
        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
      }
      // Drive both potential windows, including their enter and exit animations.
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
      }
      expect([for (final call in native.callsOf('skills.discard')) call.arguments], undo ? [] : [{'draftId': 'd1'}]);
      expect(native.drafts.keys, unorderedEquals(undo ? ['d1', 'd2'] : ['d2']));
      expect(find.text('另一份草稿'), findsOneWidget);
      session.value = 'session-A';
      await settlePhone(tester);
      expect(find.byType(PhoneSkillDraftCard), undo ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a malformed skill event refreshes the listing and later outcomes still reach the banner', (tester) async {
    final native = FakePhoneNative();
    await pumpPhone(
      tester,
      const Scaffold(body: PhoneSkillBanner(sessionId: 'session-A')),
      native: native,
    );
    final reads = native.callsOf('skills.list').length;
    native.drafts['d1'] = _draft();
    native.pushSkill({'type': 'skillDraft', 'draft': <String, Object?>{}});
    await settlePhone(tester);
    expect(tester.takeException(), isNull);
    expect(native.callsOf('skills.list').length, reads + 1);
    expect(find.byType(PhoneSkillDraftCard), findsOneWidget);

    native.pushSkill({
      'type': 'skillOutcome',
      'name': 'phone-wechat-voice',
      'display': '微信发语音',
      'state': 'active',
      'change': 'promoted',
      'from': {'sessionId': 'session-A', 'taskId': 7},
    });
    await settlePhone(tester);
    expect(tester.takeException(), isNull);
    expect(native.callsOf('skills.list').length, reads + 2);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(native.listening, isTrue);
  });

  testWidgets('entering the skills page again reads drafts missed while the page was closed', (tester) async {
    final native = FakePhoneNative();
    await pumpPhone(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            key: const ValueKey('open-skills'),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const PhoneSkillsPage(drafts: true)),
            ),
            child: const Text('Open skills'),
          ),
        ),
      ),
      native: native,
    );
    expect(containerOf(tester).read(hiddenSkillDraftsProvider), isEmpty);
    expect(native.callsOf('skills.list'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('open-skills')));
    await tester.pumpAndSettle();
    expect(find.text('没有要确认的草稿'), findsOneWidget);
    final reads = native.callsOf('skills.list').length;
    expect(reads, 1);
    Navigator.of(tester.element(find.byType(PhoneSkillsPage))).pop();
    await tester.pumpAndSettle();

    native.drafts['d1'] = _draft(); // No event was delivered while the page was closed.
    await tester.tap(find.byKey(const ValueKey('open-skills')));
    await tester.pumpAndSettle();
    expect(native.callsOf('skills.list').length, reads + 1);
    expect(find.text('待确认 1'), findsOneWidget);
    expect(find.byType(PhoneSkillDraftCard), findsOneWidget);
  });

  for (final outcome in ['restores the skill', 'shows the native error', 'outlives its scope']) {
    final refused = outcome == 'shows the native error';
    final disposeScope = outcome == 'outlives its scope';
    testWidgets('the suspension action $outcome after leaving the chat', (tester) async {
      final native = FakePhoneNative()
        ..skills['phone-wechat-voice'] = _skill(state: 'suspended')
        ..results['skills.setEnabled'] = refused ? {'error': 'changed', 'detail': 'changed'} : _skill(state: 'active');
      final inChat = ValueNotifier(true);
      addTearDown(inChat.dispose);
      await pumpPhone(
        tester,
        Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: inChat,
            builder: (_, visible, _) {
              if (!visible) return const SizedBox();
              const banner = PhoneSkillBanner(sessionId: 'session-A');
              return disposeScope ? const ProviderScope(child: banner) : banner;
            },
          ),
        ),
        native: native,
      );
      final banner = tester.state(find.byType(PhoneSkillBanner));
      native.pushSkill({
        'type': 'skillOutcome',
        'name': 'phone-wechat-voice',
        'display': '微信发语音',
        'state': 'suspended',
        'change': 'suspended',
        'from': {'sessionId': 'session-A', 'taskId': 7},
      });
      await settlePhone(tester);
      inChat.value = false;
      await tester.pumpAndSettle();
      expect(banner.mounted, isFalse);
      await tester.tap(find.text('恢复'));
      await settlePhone(tester);
      if (disposeScope) {
        expect(native.callsOf('skills.setEnabled'), isEmpty);
        expect(tester.takeException(), isNull);
        return;
      }
      expect(native.callsOf('skills.setEnabled').single.arguments, {'name': 'phone-wechat-voice', 'on': true});
      expect(native.skills['phone-wechat-voice']!['state'], refused ? 'suspended' : 'active');
      expect(find.text('这项技能在你改的时候变了，这次修改没有覆盖它。回去重新看看。'), refused ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final draft in [false, true]) {
    testWidgets('only paired line endings are normalized in edited sections (draft: $draft)', (tester) async {
      final initial = _skill();
      final native = FakePhoneNative()..results[draft ? 'skills.accept' : 'skills.save'] = {'error': 'invalid', 'detail': 'steps'};
      final page = draft
          ? PhoneSkillEditPage.draft(draft: PhoneSkillDraft.fromMap(_draft()))
          : PhoneSkillEditPage.skill(skill: PhoneSkill.fromMap(initial));
      await pumpPhone(tester, page, native: native);
      final fields = find.byType(TextField);
      const examples = {
        'entry': ('First\r\nSecond\nLast', 'First\nSecond\nLast'),
        'steps': ('First\r\r\nLast', 'First\r\r\nLast'),
        'pitfalls': ('Lone\rreturn', 'Lone\rreturn'),
        'success': ('One\nline', 'One\nline'),
        'handoff': ('Open\r\nBook', 'Open\nBook'),
      };
      for (final (i, example) in examples.values.indexed) {
        final field = fields.at((draft ? 0 : 3) + i);
        await tester.ensureVisible(field);
        await tester.enterText(field, example.$1);
      }
      await tester.tap(find.byKey(const ValueKey('phone-skill-save')));
      await settlePhone(tester);
      final call = native.callsOf(draft ? 'skills.accept' : 'skills.save').single;
      expect((call.arguments as Map)[draft ? 'edited' : 'sectionEdits'], {
        for (final entry in examples.entries) entry.key: entry.value.$2,
      });
    });
  }

  testWidgets('a successful native restore still returns after the skills scope is disposed', (tester) async {
    await pumpPhone(tester, const PhoneSkillsPage());
    final container = containerOf(tester);
    final pending = Completer<Map<String, Object?>>();
    final methods = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (
      call,
    ) async {
      methods.add(call.method);
      if (call.method == 'skills.setEnabled') return pending.future;
      throw MissingPluginException(call.method);
    });
    final restore = container.read(phoneSkillsProvider.notifier).setEnabled('phone-wechat-voice', true);
    await tester.pump();
    expect(methods, ['skills.setEnabled']);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(find.byType(ProviderScope), findsNothing);
    pending.complete(_skill(state: 'active'));
    expect((await restore).name, 'phone-wechat-voice');
    expect(methods, ['skills.setEnabled']);
  });
}
