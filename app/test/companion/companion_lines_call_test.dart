// Her own lines (from a pack), her marks kept out of the main chat, and a
// call in her room ending each turn once.

import 'dart:convert';

import 'package:dsh_app/companion/companion_call.dart';
import 'package:dsh_app/companion/companion_lines.dart';
import 'package:dsh_app/companion/companion_mind.dart';
import 'package:dsh_app/companion/companion_reply.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a pack brings lines for known moments only', () {
    final lines = CompanionLines.parse({
      'pat': ['  嘿嘿 ', ''],
      'tapTail': '别碰我的翅膀！',
      'dance': ['不认识的场景'],
    });
    expect(lines['pat'], ['嘿嘿']);
    expect(lines['tapTail'], ['别碰我的翅膀！']);
    expect(lines['dance'], isNull);
    expect(CompanionLines.parse(null).isEmpty, isTrue);
  });

  test('pack lines repair lone surrogates and keep valid Unicode', () {
    final json = jsonDecode(
      r'{"tapHead":" A \ud800. ","pat":[" B \udfff. "," \ud83d\udc0b Cafe\u0301 \u200b "," ",7],'
      r'"dance":["Ignored"]}',
    );
    final lines = CompanionLines.parse(json);
    expect(lines['tapHead'], ['A \uFFFD.']);
    expect(lines['pat'], ['B \uFFFD.', '🐋 Cafe\u0301 \u200B']);
    expect(lines['dance'], isNull);
    expect(CompanionLines.parse(lines.toJson()).toJson(), lines.toJson());
  });

  test('cached lines repair display text without rewriting the old cache', () async {
    const key = 'companion_lines_v1:reader';
    const raw = r'{"fingerprint":"rain","lines":{"snack":[" Tea \ud800 and \udc00. "]}}';
    SharedPreferences.setMockInitialValues({key: raw});

    final lines = await companionLinesCached('reader', 'rain');

    expect(lines?['snack'], ['Tea \uFFFD and \uFFFD.']);
    expect((await SharedPreferences.getInstance()).getString(key), raw);
  });

  test('written lines repair escaped surrogates before returning and caching', () async {
    SharedPreferences.setMockInitialValues({});
    const words = r'{"tapHead":["Model \ud800 \ud83d\udc0b."]}';
    var posts = 0;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      posts++;
      final frames = [
        {'type': 'message_start', 'message': {'usage': {'input_tokens': 28}}},
        {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}},
        {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': words}},
        {'type': 'content_block_stop', 'index': 0},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': {'input_tokens': 28, 'output_tokens': 6},
        },
        {'type': 'message_stop'},
      ];
      return http.Response(
        frames.map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    });
    addTearDown(client.close);

    final lines = await companionLinesWrite(
      client: client,
      mind: const CompanionMind.deepseek(apiKey: 'local'),
      character: 'reader',
      fingerprint: 'rain',
      persona: 'A quiet companion.',
      language: 'en',
    );

    expect(posts, 1);
    expect(lines?['tapHead'], ['Model \uFFFD 🐋.']);
    expect((await companionLinesCached('reader', 'rain'))?['tapHead'], ['Model \uFFFD 🐋.']);
    final raw = (await SharedPreferences.getInstance()).getString('companion_lines_v1:reader')!;
    final saved = jsonDecode(raw) as Map;
    expect((saved['lines'] as Map)['tapHead'], ['Model \uFFFD 🐋.']);
  });

  test('her marks come out of the words, half- and full-width', () {
    const text = '【表情：歪头】嗯？[动作:点头] 好呀。';
    expect(companionHasMarks(text), isTrue);
    expect(companionWithoutMarks(text), '嗯？好呀。');
    expect(companionHasMarks('普通的话'), isFalse);
    // While she is still talking, a mark half arrived stays out of sight.
    expect(companionWithoutMarks('好呀。[表情:开', streaming: true), '好呀。');
    expect(companionWithoutMarks('好呀。[表情:开'), '好呀。[表情:开');
  });

  test('a tool-only call completes without words and follows the live room binding', () async {
    String? session;
    var waiting = false;
    final call = CompanionCallConversation((_) async => true, () async {},
        session: () => session, waitingForOwner: () => waiting, fullMode: () => true);
    expect(call.sessionId, isNull);
    await call.send('检查一下');
    session = 'owner-session';
    waiting = true;
    expect(call.sessionId, 'owner-session');
    expect(call.waiting, isTrue);
    final terminal = call.replies.first;
    call.reply('', running: false);
    expect((await terminal).done, isTrue);
    call.dispose();
  });

  test('a call hears each reply once and ends the turn when she stops', () async {
    final sent = <String>[];
    final call = CompanionCallConversation((text) async {
      sent.add(text);
      return true;
    }, () async {});
    final replies = <CallReplyView>[];
    final sub = call.replies.listen((r) => replies.add((r.text, r.done)));
    call.reply('早', running: true);
    expect(await call.send('你好'), isTrue);
    call.reply('你', running: true);
    call.reply('你好呀', running: false);
    call.reply('你好呀', running: false);
    await Future<void>.delayed(Duration.zero);
    expect(sent, ['你好']);
    expect(replies, [('你', false), ('你好呀', false), ('你好呀', true)]);
    await sub.cancel();
    call.dispose();
  });
}

typedef CallReplyView = (String, bool);
