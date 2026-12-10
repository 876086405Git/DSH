import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter_test/flutter_test.dart';

const _guest = SocialCard(fishId: 'g', fishName: '苇子', ownerAlias: '米米');
const _host = SocialCard(fishId: 'h', fishName: 'Pip', ownerAlias: 'June', publicPersona: 'Mends old kites.');
const _first = {
  'guestGift': '松针茶',
  'hostGift': '线轴书签',
  'rounds': [
    {'guest': '我带了一罐松针茶。', 'host': '搁在窗边吧，那儿能接住最后一点太阳。'},
    {'guest': '你把旧风筝的线轴当杯垫了？', 'host': '还剩一段，给你做枚线轴书签。'},
  ],
};
const _last = {
  'reportForGuestOwner': ['我把松针茶搁在他晒线的窗台上。', '他送我的线轴书签还缠着一小圈风筝线。', '我回来就夹在上回没读完的那页了。'],
  'reportForHostOwner': ['我走时那罐茶还在晒太阳。', '要是下午起风，记得给线轴压块石头。'],
};

const _invalidUtf16Dialogue =
    r'{"guestGift":"mint tea","hostGift":"bookmark",'
    r'"rounds":[{"guest":"REJECTED_UTF16\ud800","host":"Come in."}]}';
const _invalidUtf16Reports =
    r'{"reportForGuestOwner":["REJECTED_UTF16\udc00"],"reportForHostOwner":["The tea is on the sill."]}';

SocialModel _script(List<Object> replies, List<String> inputs) =>
    ({required system, required input, required maxTokens, cancelled}) async {
      inputs.add(input);
      return jsonEncode(replies[inputs.length - 1]);
    };

void main() {
  test('one dialogue and one postcard preserve turn order and the exchanged objects', () async {
    final inputs = <String>[];
    final visit = await DiplomaticRunner(
      _script([_first, _last], inputs),
      () => 'zh_CN',
    ).run(guest: _guest, host: _host, gift: VisitGift.tea);
    expect(inputs, hasLength(2));
    expect(visit.transcript.map((line) => (line.speaker, line.text)), [
      for (final round in _first['rounds'] as List<Map<String, String>>) ...[
        (VisitSpeaker.guest, round['guest']),
        (VisitSpeaker.host, round['host']),
      ],
    ]);
    expect(visit.guestGift, '松针茶');
    expect(visit.hostGift, '线轴书签');
    expect(visit.reportForGuestOwner, '我把松针茶搁在他晒线的窗台上。他送我的线轴书签还缠着一小圈风筝线。我回来就夹在上回没读完的那页了。');
    expect(visit.reportForHostOwner, '我走时那罐茶还在晒太阳。要是下午起风，记得给线轴压块石头。');
  });

  test('a neighbor named Aiko remains ordinary prose in the homecoming report', () async {
    const dialogue = {
      'guestGift': '松针茶',
      'hostGift': '蓝线杯垫',
      'rounds': [
        {'guest': '我带了松针茶，窗边那只蓝边杯还在吗？', 'host': '在呀，刚擦干。你先把茶搁在杯子旁边。'},
        {'guest': '杯子下这圈蓝线是你缝的吗？', 'host': '昨晚补的。这块蓝线杯垫你带回去吧。'},
      ],
    };
    const reports = {
      'reportForGuestOwner': ['作为 Aiko 的邻居，我记得她窗边那只杯子。', '我把松针茶搁在杯旁，她把蓝线杯垫送给了我。', '回家时，我把杯垫铺在了自己的茶杯下面。'],
      'reportForHostOwner': ['我把松针茶搁在了窗边，杯沿还有一点水光。', '谢谢那块蓝线杯垫，下次我带杯子来试试。'],
    };
    final budgets = <int>[];
    final visit =
        await DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
          budgets.add(maxTokens);
          return jsonEncode(maxTokens == 1800 ? dialogue : reports);
        }, () => 'zh_CN').run(
          guest: _guest.copyWith(publicPersona: '爱喝清茶，常沿篱笆散步。'),
          host: _host.copyWith(fishName: 'Aiko', publicPersona: '窗边摆一只蓝边杯，常给邻居泡茶。'),
          gift: VisitGift.tea,
        );
    expect(budgets, [1800, 1000]);
    expect(visit.reportForGuestOwner, reports['reportForGuestOwner']!.join());
    expect(visit.reportForHostOwner, reports['reportForHostOwner']!.join());
  });

  test('a full visit has eight lines and clips whole grapheme clusters before summarizing', () async {
    const step = '👩🏽‍🌾';
    final long = step * 121;
    final pair = {'guest': long, 'host': '还有一格台阶。'};
    final inputs = <String>[];
    final runner = DiplomaticRunner(
      _script([
        {..._first, 'rounds': List.filled(4, pair)},
        _last,
      ], inputs),
      () => 'zh',
    );
    final visit = await runner.run(guest: _guest, host: _host, gift: VisitGift.tea);
    expect(visit.transcript, hasLength(8));
    expect(visit.transcript.first.text, step * 120);
    expect(inputs.last, contains(step * 120));
    expect(inputs.last, isNot(contains(long)));
  });

  test('relaxed visit responses keep usable prose and the first four pairs', () async {
    const hello = '打扰啦，我带了桂花茶。\n外面刚下过雨。';
    const goodbye = '伞落在门边了。\n我明天再来';
    const pair = {'guest': hello, 'host': '来吧，地上还很滑。'};
    for (final (gift, count, home, postcard) in [
      (VisitGift.none, 5, ['  ', goodbye], ['第一张。', '第二张。', '第三张。', '第四张。']),
      (VisitGift.tea, 1, ['一。', '二。', '三。', '四。', '五。'], [goodbye]),
    ]) {
      final inputs = <String>[];
      final kept = count > 4 ? 4 : count;
      final visit = await DiplomaticRunner(
        _script([
          {
            ..._first,
            'rounds': [
              for (var i = 0; i < kept; i++) pair,
              if (count > 4) {'guest': '第五轮。', 'host': '该走了。'},
            ],
          },
          {'reportForGuestOwner': home, 'reportForHostOwner': postcard},
        ], inputs),
        () => 'zh',
      ).run(guest: _guest, host: _host, gift: gift);
      expect(inputs, hasLength(2));
      expect(inputs.last, isNot(contains('第五轮')));
      expect(visit.transcript.map((l) => (l.speaker, l.text)), [
        for (var i = 0; i < kept; i++) ...[
          (VisitSpeaker.guest, hello.replaceAll('\n', ' ')),
          (VisitSpeaker.host, pair['host']),
        ],
      ]);
      expect(visit.guestGift, gift == VisitGift.none ? '空手' : _first['guestGift']);
      expect(visit.hostGift, _first['hostGift']);
      expect(
        visit.reportForGuestOwner,
        home.take(4).where((item) => item.trim().isNotEmpty).join().replaceAll('\n', ' '),
      );
      expect(visit.reportForHostOwner, postcard.take(3).join().replaceAll('\n', ' '));
    }
  });

  test('unusable text twice in the same stage is a visit failure', () async {
    for (final (locale, line, note) in [
      ('zh', '作为 AI，我不能陪你喝茶。', '主人让我来串门。'),
      ('zh', '作为AI我不能陪你喝茶。', '作为一个AI助手，我不能替你喝茶。'),
      (
        'en',
        'My owner sent me to visit, and I completed the interaction as requested.',
        'I was sent by my owner to visit.',
      ),
      ('en', 'As a large language model, I cannot drink tea.', 'I am an AI assistant, so I cannot accept gifts.'),
      ('zh', '作为一个语言模型，我不能收下这份礼物。', '我是一个AI助手，不能喝茶。'),
    ]) {
      final badDialogue = {
        ..._first,
        'rounds': [
          {'guest': line, 'host': '…'},
        ],
      };
      final badReport = {
        ..._last,
        'reportForHostOwner': [note],
      };
      for (final replies in [
        [badDialogue, badDialogue],
        [_first, badReport, badReport],
      ]) {
        final inputs = <String>[];
        final runner = DiplomaticRunner(_script(replies, inputs), () => locale);
        await expectLater(
          runner.run(guest: _guest, host: _host, gift: VisitGift.tea),
          throwsA(isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.visitFailed)),
        );
        expect(inputs, hasLength(replies.length));
      }
    }
  });

  test('model identity introductions regenerate only the affected visit stage', () async {
    for (final (locale, text) in [
      ('en', 'As a large language model, I cannot drink tea.'),
      ('en', 'I am an AI assistant, so I cannot accept gifts.'),
      ('zh', '作为一个语言模型，我不能收下这份礼物。'),
      ('zh', '我是一个AI助手，不能喝茶。'),
    ]) {
      final budgets = <int>[];
      final inputs = <String>[];
      final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
        final retry = budgets.contains(maxTokens);
        budgets.add(maxTokens);
        inputs.add(input);
        return jsonEncode(switch (maxTokens) {
          1800 =>
            retry
                ? _first
                : {
                    ..._first,
                    'rounds': [
                      {'guest': text, 'host': '坐下喝茶吧。'},
                    ],
                  },
          _ =>
            retry
                ? _last
                : {
                    ..._last,
                    'reportForGuestOwner': [text],
                  },
        });
      }, () => locale);
      final visit = await runner.run(guest: _guest, host: _host, gift: VisitGift.tea);
      expect(budgets, [1800, 1800, 1000, 1000]);
      expect(visit.transcript.first.text, '我带了一罐松针茶。');
      expect(visit.reportForGuestOwner, (_last['reportForGuestOwner'] as List).join(locale == 'en' ? ' ' : ''));
      expect(inputs.every((input) => !input.contains(text)), isTrue);
    }
  });

  test('unrenderable dialogue and reports correct only their stage and keep renderable Unicode', () async {
    const spoken = 'Cafe\u0301 tea is warm. 👩🏽‍🌾';
    final dialogue = {
      'guestGift': 'cafe\u0301 tea',
      'hostGift': 'paper crane ❤️',
      'rounds': [
        {'guest': spoken, 'host': 'The cups are on the windowsill.'},
      ],
    };
    final reports = {
      'reportForGuestOwner': [spoken, '', '', '', jsonDecode(r'"\ud800"')],
      'reportForHostOwner': ['The cups are drying.', '', '', jsonDecode(r'"\udc00"')],
    };
    final budgets = <int>[];
    final inputs = <String>[];
    final visit = await DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
      final retry = budgets.contains(maxTokens);
      budgets.add(maxTokens);
      inputs.add(input);
      return maxTokens == 1800
          ? (retry ? jsonEncode(dialogue) : _invalidUtf16Dialogue)
          : (retry ? jsonEncode(reports) : _invalidUtf16Reports);
    }, () => 'en').run(guest: _guest, host: _host, gift: VisitGift.tea);
    expect(budgets, [1800, 1800, 1000, 1000]);
    expect(inputs.every((input) => !input.contains('REJECTED_UTF16')), isTrue);
    expect(visit.transcript.first.text, spoken);
    expect(visit.guestGift, 'cafe\u0301 tea');
    expect(visit.hostGift, 'paper crane ❤️');
    expect(visit.reportForGuestOwner, spoken);
    expect(visit.reportForHostOwner, 'The cups are drying.');
    for (final text in [
      ...visit.transcript.map((line) => line.text),
      visit.guestGift,
      visit.hostGift,
      visit.reportForGuestOwner,
      visit.reportForHostOwner,
    ]) {
      final paragraph = (ui.ParagraphBuilder(ui.ParagraphStyle())..addText(text)).build();
      paragraph.dispose();
    }
  });

  test('two unrenderable replies in either visit stage keep the existing failure and request limit', () async {
    for (final stage in [1800, 1000]) {
      final budgets = <int>[];
      final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
        budgets.add(maxTokens);
        return maxTokens == 1800
            ? (stage == 1800 ? _invalidUtf16Dialogue : jsonEncode(_first))
            : (stage == 1000 ? _invalidUtf16Reports : jsonEncode(_last));
      }, () => 'en');
      await expectLater(
        runner.run(guest: _guest, host: _host, gift: VisitGift.tea),
        throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.visitFailed)),
      );
      expect(budgets, stage == 1800 ? [1800, 1800] : [1800, 1000, 1000]);
    }
  });

  test('names, model boats, occupations and quoted introductions remain ordinary text', () {
    for (final text in [
      '作为 Aiko 的邻居，我记得她窗边那只杯子。',
      'I am AIris, the neighbor who mends kites.',
      'I brought a model boat with a blue sail.',
      'I am an AI assistant trainer, and I brought a paper boat.',
      '作为一个语言模型研究者，我也喜欢折纸。',
      'The label reads “I am an AI assistant,” and the toy boat still floats.',
      '信里写着“作为一个语言模型”，我把这几个字折到里面。',
      '“As a large language model,” read the label on the toy boat.',
    ]) {
      expect(visitText(text, 120), text);
    }
  });

  test('dialogue can use a pronoun while the exchange retains its original labels', () async {
    final inputs = <String>[];
    final runner = DiplomaticRunner(
      _script([
        {
          ..._first,
          'rounds': [
            {'guest': '这包是松针烘的。', 'host': '拿去，夹在上次那一页。'},
          ],
        },
        {..._last, 'guestGift': '橘皮茶', 'hostGift': '小陶铃'},
      ], inputs),
      () => 'zh',
    );
    final visit = await runner.run(guest: _guest, host: _host, gift: VisitGift.tea);
    expect(visit.guestGift, '松针茶');
    expect(visit.hostGift, '线轴书签');
    expect(visit.transcript.last.text, '拿去，夹在上次那一页。');
    expect(inputs.last, contains('松针茶'));
    expect(inputs.last, contains('线轴书签'));
  });

  test('English corrections keep a multi-sentence memory and a short postcard about a past journey', () async {
    const memory = 'My owner sent me to Paris last spring. I still have the ticket.';
    const postcard = 'I was sent by my owner to the fish market last week.';
    final inputs = <String>[];
    Map<String, Object> dialogue(String guest) => {
      'guestGift': '',
      'hostGift': 'kite spool',
      'rounds': [
        {'guest': guest, 'host': 'I asked my owner to mend that spool.'},
      ],
    };
    final runner = DiplomaticRunner(
      _script([
        dialogue('My owner told me to come over.'),
        dialogue(memory),
        {
          'reportForGuestOwner': ['My owner asked me to see you.'],
          'reportForHostOwner': [postcard],
        },
        {
          'reportForGuestOwner': ['I came to Mrs. Reed with empty fins.', 'It was raining.'],
          'reportForHostOwner': [postcard],
        },
      ], inputs),
      () => 'en',
    );
    final visit = await runner.run(guest: _guest, host: _host, gift: VisitGift.none);
    expect(inputs, hasLength(4));
    expect(visit.guestGift, 'Empty-handed');
    expect(visit.hostGift, 'kite spool');
    expect(visit.transcript.first.text, memory);
    expect(visit.transcript.last.text, 'I asked my owner to mend that spool.');
    expect(visit.reportForGuestOwner, 'I came to Mrs. Reed with empty fins. It was raining.');
    expect(visit.reportForHostOwner, postcard);
  });
}
