import 'dart:async';

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_mind.dart';
import 'package:dsh_app/companion/companion_screen_observer.dart';
import 'package:dsh_app/companion/companion_screen_pace.dart';
import 'package:dsh_app/notify/chat_alerts.dart' show companionHostKey;
import 'package:dsh_app/state/connection_state.dart' show HostConnection;
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

// These exercise the real local policy with explicit display/user events.
// They do not assert a real overlay acknowledgement, model call, or device capture.
CompanionScreenReading reading({
  double salience = .9,
  bool busy = false,
  String scene = 'other',
  String quip = '这一步很稳',
}) =>
    CompanionScreenReading(scene: scene, mood: 'calm', salience: salience, busy: busy, quip: quip, emotion: 'neutral');

void main() {
  test('screen speech repairs isolated surrogates and preserves complete characters', () {
    const input = '鲸🐋\uD800[表情:开心]出航\uDC00了。';
    const spoken = '鲸🐋�出航�了。';
    expect(companionScreenLineWords(input), spoken);
    expect(companionScreenLineWords(spoken), spoken);
  });

  test('glances follow the chosen frequency; only quiet backs off, and a newer user reply resets it', () {
    final beforeAnyScreenLine = CompanionScreenPace()
      ..cheapStarted(0)
      ..userSpoke(1000);
    expect(beforeAnyScreenLine.cheapDue(15999), isFalse);
    expect(
      beforeAnyScreenLine.cheapDue(16000),
      isTrue,
      reason: 'any recent real user reply applies, without a prior screen line',
    );
    beforeAnyScreenLine.cheapStarted(120000);
    expect(beforeAnyScreenLine.cheapDue(136000), isFalse, reason: 'the recent-user factor expires after two minutes');
    expect(beforeAnyScreenLine.cheapDue(140000), isTrue);
    final pace = CompanionScreenPace()..frequency = 'quiet';
    expect(pace.cheapDue(1000), isTrue);
    pace.cheapStarted(1000);
    expect(pace.unanswered, 0);
    expect(pace.cheapDue(60999), isFalse);
    expect(pace.cheapDue(61000), isTrue);
    pace.shown(1000, reading(), quip: true);
    pace.shown(2000, reading(), quip: true);
    expect(pace.unanswered, 2);
    expect(pace.cheapDue(75999), isFalse);
    expect(pace.cheapDue(76000), isTrue);
    for (final at in [3000, 4000, 5000, 6000]) {
      pace.shown(at, reading(), quip: true);
    }
    expect(pace.cheapDue(120999), isFalse);
    expect(pace.cheapDue(121000), isTrue, reason: 'unanswered lines slow her to twice at most');
    pace.frequency = 'live';
    expect(pace.cheapDue(5999), isFalse);
    expect(pace.cheapDue(6000), isTrue, reason: 'only quiet backs off');
    pace.frequency = 'quiet';
    pace.userSpoke(7000);
    expect(pace.unanswered, 0);
    pace.cheapStarted(7000);
    expect(pace.cheapDue(54999), isFalse);
    expect(pace.cheapDue(55000), isTrue, reason: 'recent genuine reply applies the 0.8 factor');
    pace.shown(8000, reading(), quip: true);
    pace.userSpoke(7000);
    expect(pace.unanswered, 1, reason: 'the same old user timestamp is not a new reply');
  });

  test('asides need an empty high-salience quip or a recent reply, with the existing timing and busy limits', () {
    final pace = CompanionScreenPace();
    expect(pace.seriousDue(100000, reading(), userBusy: false), isFalse,
      reason: 'a ready quip needs no second model request');
    expect(pace.seriousDue(100000, reading(quip: '', salience: .84), userBusy: false), isFalse);
    expect(pace.seriousDue(100000, reading(quip: '', salience: .85), userBusy: true), isTrue);
    expect(pace.waitsForIdle(reading(salience: .8)), isTrue);
    pace.userSpoke(100000);
    expect(pace.seriousDue(99999, reading(quip: '', salience: 1), userBusy: false), isFalse);
    expect(pace.seriousDue(102999, reading(salience: 1), userBusy: false), isFalse);
    expect(pace.seriousDue(103000, reading(salience: .69), userBusy: false), isFalse);
    expect(pace.seriousDue(103000, reading(salience: .7), userBusy: false), isTrue);
    expect(pace.seriousDue(103000, reading(salience: .84), userBusy: true), isFalse);
    expect(pace.seriousDue(103000, reading(salience: .85), userBusy: true), isTrue);
    expect(pace.seriousDue(103000, reading(salience: .8, busy: true), userBusy: false), isFalse);
    pace.shown(103000, reading(quip: ''), quip: false);
    expect(pace.seriousDue(150999, reading(), userBusy: false), isFalse);
    expect(pace.seriousDue(151000, reading(), userBusy: false), isTrue, reason: 'a recent reply applies 0.8');
    expect(pace.seriousDue(220000, reading(), userBusy: false), isTrue);
    expect(pace.seriousDue(220001, reading(), userBusy: false), isFalse,
      reason: 'the existing two-minute recent-user window has expired');
    expect(pace.seriousDue(220001, reading(quip: ''), userBusy: false), isTrue);

    for (final (frequency, gap) in [('normal', 60000), ('quiet', 180000)]) {
      final spaced = CompanionScreenPace()..frequency = frequency;
      expect(spaced.seriousDue(0, reading(salience: 1), userBusy: false), isFalse, reason: frequency);
      expect(spaced.seriousDue(0, reading(quip: '', salience: .84), userBusy: false), isFalse, reason: frequency);
      expect(spaced.seriousDue(0, reading(quip: '', salience: .85), userBusy: false), isTrue, reason: frequency);
      spaced.shown(0, reading(quip: ''), quip: false);
      expect(spaced.seriousDue(gap - 1, reading(quip: ''), userBusy: false), isFalse, reason: frequency);
      expect(spaced.seriousDue(gap, reading(quip: ''), userBusy: false), isTrue, reason: frequency);
    }
  });

  for (final frequency in ['quiet', 'normal']) {
    test('a high-salience $frequency reading can ask for an aside after an unpresentable quip', () {
      final pace = CompanionScreenPace()..frequency = frequency;
      for (final input in ['……', '！？', 'a${List.filled(50, '\u0301').join()}又有新进展']) {
        final sample = CompanionScreenReading.parse({'salience': .85, 'quip': input})!;
        expect(pace.quipIsNew(sample.quip), isFalse);
        expect(pace.seriousDue(0, sample, userBusy: true), isTrue);
        final quieter = CompanionScreenReading.parse({'salience': .84, 'quip': input})!;
        expect(pace.seriousDue(0, quieter, userBusy: false), isFalse);
      }
    });
  }

  test('invisible controls around screen punctuation leave the aside available', () {
    final pace = CompanionScreenPace();
    for (final words in ['！\u2060', '\u200d……', '（\ufe0f）']) {
      final sample = CompanionScreenReading.parse({'salience': 1, 'quip': words})!;
      expect(pace.quipIsNew(sample.quip), isFalse);
      expect(pace.seriousDue(0, sample, userBusy: false), isTrue);
    }
    for (final words in ['👩‍🚀！', '❤️', '新进展\u2060！']) {
      final sample = CompanionScreenReading.parse({'salience': 1, 'quip': words})!;
      expect(pace.quipIsNew(sample.quip), isTrue);
      expect(pace.seriousDue(0, sample, userBusy: false), isFalse);
    }
  });

  test('an old punctuation-only row does not match a visible subdivision flag', () {
    const tags = '\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}';
    const old = '！$tags';
    const flag = '🏴$tags';
    final pace = CompanionScreenPace()..shown(0, reading(quip: old), quip: true);
    expect(pace.quipIsNew(flag), isTrue);
    expect(companionScreenLineRepeats(flag, [(text: old, at: 0)]), isFalse);
    pace.shown(1, reading(quip: flag), quip: true);
    expect(pace.quipIsNew(flag), isFalse);
    expect(companionScreenLineRepeats(flag, [(text: flag, at: 1)]), isTrue);
  });

  test('a real quip or its repetition does not start a second request', () {
    final pace = CompanionScreenPace();
    final sample = CompanionScreenReading.parse({'salience': 1, 'quip': '🐋！'})!;
    expect(pace.quipIsNew(sample.quip), isTrue);
    expect(pace.seriousDue(0, sample, userBusy: false), isFalse);
    pace.shown(0, sample, quip: true);
    expect(pace.quipIsNew(sample.quip), isFalse);
    expect(pace.seriousDue(180000, sample, userBusy: false), isFalse);
    for (final frequency in ['chatty', 'live']) {
      pace.frequency = frequency;
      expect(pace.seriousDue(180000, reading(quip: '……'), userBusy: false), isFalse);
    }
  });

  test('a shown quip uses the quiet or normal line interval before a later aside', () {
    for (final (frequency, gap) in [('normal', 60000), ('quiet', 180000)]) {
      final pace = CompanionScreenPace()..frequency = frequency;
      pace.shown(1000, reading(), quip: true);
      expect(pace.seriousDue(1000 + gap - 1, reading(quip: ''), userBusy: false), isFalse,
        reason: frequency);
      expect(pace.seriousDue(1000 + gap, reading(quip: ''), userBusy: false), isTrue,
        reason: frequency);
    }
  });

  test('chatty and live never ask for an aside, even after a reply or an empty high-salience quip', () {
    for (final frequency in ['chatty', 'live']) {
      for (final int? replyAt in [null, 100000]) {
        final pace = CompanionScreenPace()
          ..frequency = frequency
          ..userSpoke(replyAt);
        expect(pace.seriousDue(103000, reading(quip: '', salience: 1), userBusy: false), isFalse,
          reason: '$frequency, reply: $replyAt');
        expect(pace.seriousDue(103000, reading(salience: 1), userBusy: false), isFalse,
          reason: '$frequency, reply: $replyAt');
        expect(pace.waitsForIdle(reading(salience: .5)), isFalse);
      }
    }
  });

  test('short structured readings and recent similar quips are bounded', () {
    final value = <String, Object?>{
      'scene': 'coding',
      'mood': 'calm',
      'salience': .9,
      'busy': false,
      'quip': '这一步很稳',
      'emotion': 'neutral',
    };
    final decoded = CompanionScreenReading.parse(value)!;
    expect(decoded.scene, 'coding');
    expect(CompanionScreenReading.parse({...value, 'salience': double.nan})?.salience, 0);
    expect(CompanionScreenReading.parse({...value, 'busy': 'false'})?.busy, isFalse);
    final sentence = '${List.filled(22, '鲸').join()}。';
    final long = CompanionScreenReading.parse({...value, 'quip': '$sentence${List.filled(40, '字').join()}'})!;
    expect(long.quip, sentence, reason: 'keep a complete sentence within the bubble instead of dropping the line');
    expect(long.scene, 'coding');
    final exact = List.filled(45, '🐳').join();
    expect(CompanionScreenReading.parse({...value, 'quip': exact})!.quip, exact);
    final unbroken = CompanionScreenReading.parse({...value, 'quip': '$exact🐳'})!.quip;
    expect(unbroken, '${List.filled(44, '🐳').join()}…', reason: 'no sentence boundary still leaves a bounded, readable line');
    final prefix = List.filled(43, '字').join();
    for (final glyph in ['🇨🇳', '👍🏽', 'e\u0301', '👩‍🚀']) {
      expect(CompanionScreenReading.parse({...value, 'quip': '$prefix$glyph继续'})!.quip, '$prefix…',
        reason: 'the ellipsis must not change the final visible character');
    }
    final joinedEnding = List.filled(40, '字').join();
    expect(CompanionScreenReading.parse({...value, 'quip': '$joinedEnding!\u0301然后继续说'})!.quip,
      '$joinedEnding!\u0301', reason: 'a sentence ending can also have a combining mark');
    final decimalAfterSentence = '好。${List.filled(41, '鲸').join()}1.5分';
    expect(CompanionScreenReading.parse({...value, 'quip': decimalAfterSentence})!.quip, '好。',
      reason: 'a decimal at the artificial cutoff must not replace the earlier complete sentence');
    final decimalWithoutSentence = '${List.filled(43, '鲸').join()}1.5分';
    expect(CompanionScreenReading.parse({...value, 'quip': decimalWithoutSentence})!.quip,
      '${List.filled(43, '鲸').join()}1…', reason: 'a decimal point is not a complete sentence at the cutoff');
    final pace = CompanionScreenPace();
    expect(pace.quipIsNew(decoded.quip), isTrue);
    pace.shown(1000, decoded, quip: true);
    expect(pace.quipIsNew('这一步，很稳！'), isFalse);
    expect(pace.quipIsNew('这一步很稳呀'), isFalse);
    expect(pace.quipIsNew('等这一局结束再聊'), isTrue);
  });

  test('short quips strip marks before applying the visible bubble limit and repeat checks', () {
    final value = <String, Object?>{
      'scene': 'coding',
      'mood': 'calm',
      'salience': .9,
      'busy': false,
      'quip': '[表情:开心]这一步很稳',
      'emotion': 'neutral',
    };
    final decoded = CompanionScreenReading.parse(value)!;
    expect(decoded.quip, '这一步很稳');
    expect(decoded.emotion, 'calm');
    final pace = CompanionScreenPace()..shown(1000, reading(), quip: true);
    expect(pace.quipIsNew(decoded.quip), isFalse);

    final marksOnly = CompanionScreenReading.parse({...value, 'quip': '[动作:点头]'})!;
    expect(marksOnly.quip, isEmpty);
    expect(marksOnly.scene, 'coding');
    expect(pace.quipIsNew(marksOnly.quip), isFalse);

    final visible = List.filled(40, '字').join();
    final rawLong = '[表情:开心]$visible';
    expect(rawLong.runes, hasLength(47));
    expect(CompanionScreenReading.parse({...value, 'quip': rawLong})!.quip, visible);
    // Removing the NUL must not join two lone halves into one emoji.
    expect(CompanionScreenReading.parse({...value, 'quip': '\uD83D\u0000\uDC0B'})!.quip, '��');
  });

  test('screen detail cleaning stays idempotent across whitespace, marks and the scalar limit', () {
    final cases = <String, String>{
      'Practical Gardening demo': 'Practical Gardening',
      '\ud800': '', '\udc00': '', '🐳': '🐳',
      '[表情:开\n心]灯塔': '灯塔',
      '\u0000[动作:点头]\t🐳标题': '🐳标题',
      '灯\u0080塔': '灯 塔',
      '${List.filled(20, '🐳').join()}后续': List.filled(20, '🐳').join(),
    };
    for (final entry in cases.entries) {
      final clean = companionScreenSaw(entry.key);
      expect(clean, entry.value);
      expect(companionScreenSaw(clean), clean, reason: 'parsing and later persistence must retain the same detail');
      expect(clean, clean.trim());
      expect(clean.runes.length, lessThanOrEqualTo(20));
    }
  });

  test('one malformed screen field does not discard her usable words', () {
    const value = <String, Object?>{
      'scene': 'coding', 'mood': 'calm', 'salience': .9, 'busy': false,
      'quip': '这次的报错终于定位到了。', 'emotion': 'happy',
    };
    for (final (key, input, expected) in <(String, Object?, Object)>[
      ('scene', 42, 'other'), ('scene', ' Coding ', 'coding'), ('scene', 'unknown', 'other'),
      ('mood', false, 'calm'), ('mood', List.filled(41, '🌙').join(), List.filled(40, '🌙').join()),
      ('salience', '0.8', .8), ('salience', 'bad', 0.0), ('salience', null, 0.0),
      ('salience', double.nan, 0.0), ('salience', double.infinity, 0.0),
      ('salience', -0.5, 0.0), ('salience', 1.5, 1.0),
      ('busy', ' true ', true), ('busy', 'FALSE', false), ('busy', null, false),
      ('quip', <String>['not a string'], ''), ('emotion', 42, 'calm'),
    ]) {
      final parsed = CompanionScreenReading.parse({...value, key: input});
      expect(parsed, isNotNull, reason: '$key: $input');
      final fields = <String, Object>{
        'scene': parsed!.scene, 'mood': parsed.mood, 'salience': parsed.salience,
        'busy': parsed.busy, 'quip': parsed.quip, 'emotion': parsed.emotion,
      };
      expect(fields[key], expected, reason: '$key: $input');
      if (key != 'quip') expect(parsed.quip, value['quip']);
    }
    expect(CompanionScreenReading.parse(null), isNull);
    expect(CompanionScreenReading.parse(const {}), isNull);
    expect(CompanionScreenReading.parse(const {'error': 'could not read the image'}), isNull,
      reason: 'an object with no reading field is not a quiet reading');
    final sceneOnly = CompanionScreenReading.parse(const {'scene': 'video'});
    expect(sceneOnly, isNotNull, reason: 'missing optional model fields become a quiet reading');
    expect((sceneOnly!.scene, sceneOnly.mood, sceneOnly.salience, sceneOnly.busy, sceneOnly.quip, sceneOnly.emotion),
      ('video', 'calm', 0.0, false, '', 'calm'));
  });

  test('screen emotions use the same Chinese names and legal faces as her replies', () {
    const names = {
      'happy': 'happy', 'shy': 'shy', 'sad': 'sad', 'angry': 'angry', 'surprised': 'surprised',
      'confused': 'confused', 'smug': 'smug', 'sleepy': 'sleepy', 'worried': 'worried', 'calm': 'calm',
      '开心': 'happy', '高兴': 'happy', '害羞': 'shy', '脸红': 'shy', '难过': 'sad', '伤心': 'sad',
      '生气': 'angry', '黑脸': 'angry', '惊讶': 'surprised', '疑惑': 'confused', '困惑': 'confused',
      '得意': 'smug', '困': 'sleepy', '犯困': 'sleepy', '担心': 'worried', '平静': 'calm',
      ' HAPPY ': 'happy', 'neutral': 'calm', 'unrecognized': 'calm', '': 'calm',
    };
    for (final entry in names.entries) {
      final parsed = CompanionScreenReading.parse({
        'scene': 'reading', 'mood': 'calm', 'salience': .9, 'busy': false,
        'quip': '这一段有个有趣的转折。', 'emotion': entry.key,
      });
      expect(parsed?.emotion, entry.value, reason: entry.key);
      expect(parsed?.quip, '这一段有个有趣的转折。');
    }
  });

  test('a line she said lately, kept on the phone, is not said again', () {
    final earlier = [(text: 'Star 又涨了，好厉害！', at: 0), (text: '这一轮测试还剩 18 个失败。', at: 0)];
    expect(companionScreenLineRepeats('star又涨了 好厉害', earlier), isTrue);
    expect(companionScreenLineRepeats('这一轮测试，还剩18个失败！', earlier), isTrue);
    // Progress is news, however alike the words; the newest such line decides.
    expect(companionScreenLineRepeats('这一轮测试还剩 1 个失败。', earlier), isFalse);
    final back = [...earlier, (text: '这一轮测试还剩 1 个失败。', at: 0)];
    expect(companionScreenLineRepeats('这一轮测试还剩 18 个失败。', back), isFalse);
    expect(companionScreenLineRepeats('这一轮测试，还剩1个失败！', back), isTrue);
    expect(companionScreenLineRepeats('CPU 占用 18%', [(text: 'CPU 占用 1.8%', at: 0)]), isFalse);
    expect(companionScreenLineRepeats('CPU占用1.8%！', [(text: 'CPU 占用 1.8%', at: 0)]), isTrue);
    expect(companionScreenLineRepeats('室外 18°C', [(text: '室外 -18°C', at: 0)]), isFalse);
    expect(companionScreenLineRepeats('室外-18°C！', [(text: '室外 -18°C', at: 0)]), isTrue);
    // The same thing in other words is left to her model, which is shown these.
    expect(companionScreenLineRepeats('Star 又涨了呀', earlier), isFalse);
    expect(companionScreenLineRepeats('这关的 Boss 好难打', earlier), isFalse);
    expect(companionScreenLineRepeats('！！', earlier), isFalse);
    expect(companionScreenLineRepeats('Star 又涨了，好厉害！', const []), isFalse);
  });

  test('recent quips last thirty minutes instead of twelve presentations', () {
    const line = '紫藤绕过石桥了。';
    final pace = CompanionScreenPace()..shown(0, reading(quip: line), quip: true);
    for (var i = 1; i <= 13; i++) {
      pace.shown(i * 1000, reading(quip: '画面中第$i处新变化。'), quip: true);
    }
    expect(pace.quipIsNew(line), isFalse, reason: 'thirteen newer lines cannot erase a recent observation');
    pace.shown(30 * 60000, reading(quip: ''), quip: false);
    expect(pace.quipIsNew(line), isFalse, reason: 'the thirty-minute boundary is inclusive');
    pace.shown(30 * 60000 + 1, reading(quip: ''), quip: false);
    expect(pace.quipIsNew(line), isTrue, reason: 'elapsed time, not a presentation count, ends the window');
  });

  test('spoken scores distinguish both teams without recounting an unchanged score', () {
    for (final (before, after, repeats) in [
      ('右边的记分牌：十一比九，比赛还在继续。', '右边的记分牌：十二比九，比赛还在继续。', false),
      ('右边的记分牌：十一比九，比赛还在继续。', '右边的记分牌：11:9，比赛还在继续。', true),
      ('右边的记分牌：两比零，比赛还在继续。', '右边的记分牌：二比〇，比赛还在继续。', true),
      ('记分牌显示一百零二比九十九。', '记分牌显示102:99。', true),
      ('记分牌显示一百二比九十九。', '记分牌显示一百零二比九十九。', false),
      ('把这两张照片拿来一比，第二张的站位就看清楚了。', '把这两张照片拿来一比，第三张的站位就看清楚了。', true),
      ('看台前排的孩子们来给球员加油，这队的配合一场比一场好，连场边的教练都跟着鼓掌。', '看台前排的孩子们来给球员加油，这队的配合一场比一场更好，连场边的教练都跟着鼓掌。', true),
      ('晚上九点，右边的记分牌是一比零。', '晚上十点，右边的记分牌是一比零。', true),
      ('晚上九点，右边的记分牌是一比零。', '晚上十点，右边的记分牌是一比一。', false),
    ]) {
      expect(companionScreenLineRepeats(after, [(text: before, at: 0)]), repeats, reason: '$before → $after');
      final pace = CompanionScreenPace()..shown(0, reading(quip: before), quip: true);
      expect(pace.quipIsNew(after, now: 1000), !repeats, reason: '$before → $after');
    }
  });

  test('the scoreboard keeps word boundaries, spacing and display padding', () {
    for (final (before, after, repeats) in [
      ('主队以二比一一度领先，这次轮到客队反击。', '主队以2:1一度领先，这次轮到客队反击。', true),
      ('主队以十二比十一一举反超。', '主队以12:11一举反超。', true),
      ('右上角的比分是一比零，观众席一片红色。', '右上角的比分是1 : 0，观众席一片红色。', true),
      ('右上角的比分是一比零，观众席一片红色。', '右上角的比分是01:00，观众席一片红色。', true),
      ('大屏幕上的比分仍然是一比零，球迷们还站在看台等着。', '大屏幕上的比分仍然是01:00，球迷们还站在看台等着。', true),
      ('记分牌显示十一　比　九，比赛还在继续。', '记分牌显示０１１　：　０９，比赛还在继续。', true),
      ('记分牌显示十一　比　九，比赛还在继续。', '记分牌显示十二　比　九，比赛还在继续。', false),
      ('晚上01:00，右上角的比分是一比零。', '晚上01:01，右上角的比分是01:00。', true),
      ('晚上01:00，右上角的比分是一比零。', '晚上01:01，右上角的比分是01:01。', false),
      ('倒计时还在走，时间是01:00。', '倒计时还在走，时间是01:01。', false),
    ]) {
      for (final (old, next) in [(before, after), (after, before)]) {
        expect(companionScreenLineRepeats(next, [(text: old, at: 0)]), repeats, reason: '$old → $next');
        final pace = CompanionScreenPace()..shown(0, reading(quip: old), quip: true);
        expect(pace.quipIsNew(next, now: 1000), !repeats, reason: '$old → $next');
      }
    }
  });

  for (final (left, right, repeats) in [
    ('二比一十分胶着', '2:1十分胶着', true),
    ('二比一十分胶着', '2:10十分胶着', false),
    ('十一比九十分激烈', '11:9十分激烈', true),
    ('九比十二十分精彩', '9:12十分精彩', true),
    ('二比十十分胶着', '2:10十分胶着', true),
    ('十一比九', '11:9', true),
    ('十一比二十分', '11:20分', true),
    ('十一比二十分出胜负', '11:20分出胜负', true),
    ('三十比二十分以上', '30:20分以上', true),
    ('三十比二十分左右', '30:20分左右', true),
    ('十一比二十分差九分', '11:20分差九分', true),
    ('十一比二十分差九分', '11:2分差九分', false),
    ('三十一比二十分获胜', '31:20分获胜', true),
    ('三十一比二十分获胜', '31:2分获胜', false),
    ('十一比二十分非常激烈', '11:20非常激烈', true),
    ('二比一十分胶着，双方都还在争取下一球', '2:1很胶着，双方都还在争取下一球', true),
    ('二比一十分胶着，双方都还在争取下一球', '2:10很胶着，双方都还在争取下一球', false),
    ('十一比二十分紧张，场边的球迷都站起来了', '11:2特别紧张，场边的球迷都站起来了', true),
    ('十一比二十分紧张，场边的球迷都站起来了', '11:20特别紧张，场边的球迷都站起来了', false),
  ]) {
    test('a score before the next Chinese word keeps the digits in $left and $right', () {
      final first = '比赛还没结束，现场的比分$left。';
      final second = '比赛还没结束，现场的比分$right。';
      for (final (old, next) in [(first, second), (second, first)]) {
        expect(companionScreenLineRepeats(next, [(text: old, at: 0)]), repeats, reason: '$old → $next');
        final pace = CompanionScreenPace()..shown(0, reading(quip: old), quip: true);
        expect(pace.quipIsNew(next, now: 1000), !repeats, reason: '$old → $next');
      }
    });
  }

  test('a reordered score belongs to its own team when reading tens', () {
    const first = '甲队比分二比二十分左右，乙队比分2:2很胶着，球迷仍在看台等待。';
    const second = '乙队比分2:2很胶着，甲队比分2:2分左右，球迷仍在看台等待。';
    for (final (old, next) in [(first, second), (second, first)]) {
      expect(companionScreenLineRepeats(next, [(text: old, at: 0)]), isFalse);
      final pace = CompanionScreenPace()..shown(0, reading(quip: old), quip: true);
      expect(pace.quipIsNew(next, now: 1000), isTrue);
    }
  });

  test('generic prefixes do not turn scores or ratios into clock times', () {
    for (final (earlier, line) in [
      ('现在1:10，落后不少。', '现在2:10，落后不少。'),
      ('已经1:10，比分还没追上。', '已经2:10，比分还没追上。'),
      ('都1:10了，分差拉大了。', '都2:10了，分差拉大了。'),
      ('现在1:10，比例差距太大。', '现在2:10，比例差距太大。'),
    ]) {
      expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), isFalse, reason: '$earlier → $line');
      final pace = CompanionScreenPace()..shown(0, reading(quip: earlier), quip: true);
      expect(pace.quipIsNew(line, now: 1000), isTrue, reason: '$earlier → $line');
    }
  });

  test('lap times and results keep their numbers while a clock can tick past midnight', () {
    for (final (earlier, line, repeats) in [
      ('这一圈跑完了，时间是1:10。', '这一圈跑完了，时间是1:05。', false),
      ('上一圈的成绩出来了，时间是１：１０。', '上一圈的成绩出来了，时间是１：０５。', false),
      ('刚才的用时，时间是1:10。', '刚才的用时，时间是1:05。', false),
      ('这一圈跑完了，时间是1:10。', '这一圈跑完了，时间是１：１０。', true),
      ('这一圈跑完了，时间已经23:59。', '这一圈跑完了，时间已经00:01。', true),
      ('这一圈跑完了，时钟显示23:59。', '这一圈跑完了，时钟显示00:01。', true),
      ('抬头看了一眼，时间是23:59。', '抬头看了一眼，时间是00:01。', true),
      ('打开应用时，时间是23:59。', '打开应用时，时间是00:01。', true),
      ('使用时，时间是23:59。', '使用时，时间是00:01。', true),
      ('启用时，时间是23:59。', '启用时，时间是00:01。', true),
      ('墙上挂着成绩单和时钟，时间是23:59。', '墙上挂着成绩单和时钟，时间是00:01。', true),
      ('用时刚出来，时间是1:10。', '用时刚出来，时间是1:05。', false),
      ('总用时出来了，时间是1:10。', '总用时出来了，时间是1:05。', false),
      ('这一圈快了-1.5秒，时间是1:10。', '这一圈快了-1.5秒，时间是1:09。', false),
      ('这一圈跑了1,234米，时间是1:10。', '这一圈跑了1,234米，时间是1:09。', false),
      ('上一圈跑了1,234.5米，时间是1:10。', '上一圈跑了1,234.5米，时间是１：１０。', true),
      ('这一圈快了１．５秒，时间是１：１０。', '这一圈快了1.5秒，时间是1:09。', false),
      ('这一圈用了1.5秒.抬头看表，时间是23:59。', '这一圈用了1.5秒.抬头看表，时间是00:01。', true),
      ('这一圈跑了1,234米,抬头看表，时间是23:59。', '这一圈跑了1,234米,抬头看表，时间是00:01。', true),
      ('这一圈快了1.5秒，时钟显示23:59。', '这一圈快了1.5秒，时钟显示00:01。', true),
      ('时间是1:10 ，本圈成绩。', '时间是1:05 ，本圈成绩。', false),
      ('时间是1:10　,\t这是本圈的成绩。', '时间是1:05　,\t这是本圈的成绩。', false),
      ('时间是23:59\n，本圈成绩。', '时间是00:01\n，本圈成绩。', true),
      ('时间是23:59，\n本圈成绩。', '时间是00:01，\n本圈成绩。', true),
      ('时间是23:59 ，本圈成绩刚刚公布。', '时间是00:01 ，本圈成绩刚刚公布。', true),
      ('时间是1:10，本圈成绩。', '时间是1:05，本圈成绩。', false),
      ('时间是1:10，这是本圈的成绩。', '时间是１：０５，这是本圈的成绩。', false),
      ('时间是1:10，这是本圈的成绩。', '时间是１：１０，这是本圈的成绩。', true),
      ('时间是23:59，本圈成绩刚刚公布。', '时间是00:01，本圈成绩刚刚公布。', true),
      ('时间是23:59，这是本圈的成绩单。', '时间是00:01，这是本圈的成绩单。', true),
      ('时钟显示23:59，本圈成绩。', '时钟显示00:01，本圈成绩。', true),
      ('时间已经23:59，这是本圈的成绩。', '时间已经00:01，这是本圈的成绩。', true),
      ('时间是23:59。这是本圈的成绩。', '时间是00:01。这是本圈的成绩。', true),
      ('时间是23:59，抬头看表，这是本圈的成绩。', '时间是00:01，抬头看表，这是本圈的成绩。', true),
      ('上一圈有成绩了。看一眼墙上的表，时间是23:59。', '上一圈有成绩了。看一眼墙上的表，时间是00:01。', true),
    ]) {
      expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), repeats, reason: line);
      final pace = CompanionScreenPace()..shown(0, reading(quip: earlier), quip: true);
      expect(pace.quipIsNew(line, now: 1000), !repeats, reason: line);
    }
  });

  test('punctuated time labels keep the same clock and duration rules', () {
    for (final (first, second, repeats) in [
      ('抬头看了一眼，时间是：23:59。', '抬头看了一眼，时间是：00:01。', true),
      ('屏幕亮着，时间是 : 23:59。', '屏幕亮着，时间是00:01。', true),
      ('抬头看了一眼，时间是\u2009：\t２３：５９。', '抬头看了一眼，时间是００：０１。', true),
      ('这一圈结束了，时间已经：23:59。', '这一圈结束了，时间已经：00:01。', true),
      ('这一圈跑完了，时间是 : 1:10。', '这一圈跑完了，时间是 : 1:05。', false),
      ('时间是：1:10，这是本圈的成绩。', '时间是：1:05，这是本圈的成绩。', false),
      ('剩余时间是：1:10，快点。', '剩余时间是：1:05，快点。', false),
      ('倒计时，时间是:1:10。', '倒计时，时间是:1:05。', false),
      ('倒计时，时间是1:10。', '倒计时，时间是1:05。', false),
      ('计时器，时间是：1:10。', '计时器，时间是：1:05。', false),
      ('计时器还在走，时间是：1:10。', '计时器还在走，时间是：1:05。', false),
      ('倒计时还在走，时间是1:10。', '倒计时还在走，时间是1:05。', false),
      ('还没结束的倒计时还在走，时间是1:10。', '还没结束的倒计时还在走，时间是1:05。', false),
      ('没有停止的计时器，时间是1:10。', '没有停止的计时器，时间是1:05。', false),
      ('没有还没结束的倒计时，时间是23:59。', '没有还没结束的倒计时，时间是00:01。', true),
      ('画面里并不存在还没结束的倒计时，时间是23:59。', '画面里并不存在还没结束的倒计时，时间是00:01。', true),
      ('这不是还没结束的倒计时，时间是23:59。', '这不是还没结束的倒计时，时间是00:01。', true),
      ('看这边。还没结束的倒计时还在走，时间是1:10。', '看这边。还没结束的倒计时还在走，时间是1:05。', false),
      ('还没结束的倒计时还在走，现在时间是23:59。', '还没结束的倒计时还在走，现在时间是00:01。', true),
      ('倒计时结束了，时间是23:59。', '倒计时结束了，时间是00:01。', true),
      ('倒计时已经归零，时间是：23:59。', '倒计时已经归零，时间是：00:01。', true),
      ('倒计时跑了2.5分钟后结束，时间是：23:59。', '倒计时跑了2.5分钟后结束，时间是：00:01。', true),
      ('倒计时上方有个时钟，时间是：23:59。', '倒计时上方有个时钟，时间是：00:01。', true),
      ('计时器旁边的墙上有一只钟，时间是23:59。', '计时器旁边的墙上有一只钟，时间是00:01。', true),
      ('画面里没有计时器显示，时间是23:59。', '画面里没有计时器显示，时间是00:01。', true),
      ('画面里没有一个计时器，时间是23:59。', '画面里没有一个计时器，时间是00:01。', true),
      ('屏幕右上角的计时器，时间是1:10。', '屏幕右上角的计时器，时间是1:05。', false),
      ('画面里没有计时器，时间是23:59。', '画面里没有计时器，时间是00:01。', true),
      ('时间：1:10。', '时间：1:05。', false),
      ('时间是：23:59，比分12:11。', '时间是：00:01，比分12:12。', false),
      ('时间是：\n1:10。', '时间是：\n1:05。', false),
    ]) {
      for (final (earlier, line) in [(first, second), (second, first)]) {
        expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), repeats, reason: '$earlier → $line');
        final pace = CompanionScreenPace()..shown(0, reading(quip: earlier), quip: true);
        expect(pace.quipIsNew(line, now: 1000), !repeats, reason: '$earlier → $line');
      }
    }
  });

  test('screen repeats compare fullwidth numbers without treating a ticking clock as progress', () {
    for (final (earlier, line, repeats) in [
      ('这一轮构建跑完后还剩１８个失败用例。', '这一轮构建跑完后还剩１９个失败用例。', false),
      ('这一轮构建跑完后还剩１８个失败用例。', '这一轮构建跑完后还剩18个失败用例。', true),
      ('CPU占用１．８%。', 'CPU占用1.8%。', true),
      ('服务器的平均占用一直显示１．８%。', '服务器的平均占用一直显示１８%。', false),
      ('时钟显示１２：０１，队伍比分１８：１１。', '时钟显示12:02，队伍比分18:11。', true),
      ('时钟显示１２：０１，队伍比分１８：１１。', '时钟显示１２：０２，队伍比分１８：１２。', false),
      ('室外气温－１８°C', '室外气温-18°C', true),
      ('室外气温－１８°C', '室外气温18°C', false),
      ('室外气温−18°C', '室外气温-18°C', true),
      ('室外气温－１８°C', '室外气温−18°C', true),
      ('温度−．５°C', '温度-.5°C', true),
      ('室外气温−18°C', '室外气温18°C', false),
      ('温度−.5°C', '温度−.6°C', false),
      ('还剩１，５项。', '还剩15项。', false),
      ('占用．５%', '占用５%', false),
      ('占用＋５%', '占用+5%', true),
      ('时钟显示：１２：０１', '时钟显示：１２：０２', true),
      ('时钟显示：１２：０１', '时钟显示12:02', true),
      ('比分：１８：１１，比分差距拉大。', '比分：１８：１２，比分差距拉大。', false),
      ('剩余时间是：１：１０，快点。', '剩余时间是：０：５０，快点。', false),
      ('室外探头一直显示当前温度－．５°C', '室外探头一直显示当前温度．５°C', false),
      ('温度－．５°C', '温度-.5°C', true),
      ('温度＋.５°C', '温度+.5°C', true),
      ('这一圈跑完了，时间是：1:10。', '这一圈跑完了，时间是：1:05。', false),
      ('这一圈跑完了，时间是：１：１０。', '这一圈跑完了，时间是：１：０５。', false),
      ('构建跑完了，18项失败。', '构建跑完了...18项失败。', true),
      ('构建跑完了，１８项失败。', '构建跑完了．．．１８项失败。', true),
      ('占用.5%', '占用5%', false),
      ('还有...18项。', '还有...19项。', false),
      ('时钟显示：１２：０１。', '时钟显示：１２：０２。', true),
    ]) {
      expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), repeats, reason: '$earlier → $line');
      final pace = CompanionScreenPace()..shown(0, reading(quip: earlier), quip: true);
      expect(pace.quipIsNew(line, now: 1000), !repeats, reason: '$earlier → $line');
    }
  });

  for (final (description, previous, latest, repeats) in [
    ('score changes', '比赛直播右边的计分板显示客队已经得到 १८ 分了。', '比赛直播右边的计分板显示客队已经得到 १९ 分了。', false),
    ('fraction changes', '直播画面的仪表显示当前水位是 ১.৫ 米。', '直播画面的仪表显示当前水位是 ১৫ 米。', false),
    ('digit style changes', '比赛的计分板显示客队领先 𝟙𝟠 分。', '比赛的计分板显示客队领先 １８ 分。', true),
    ('only the clock advances', '时钟显示 ๑๒:๐๑。', '时钟显示 12:02。', true),
  ]) {
    test('screen compares decimal digits when $description', () {
      expect(companionScreenLineRepeats(latest, [(text: previous, at: 0)]), repeats);
      final pace = CompanionScreenPace()..shown(0, reading(quip: previous), quip: true);
      expect(pace.quipIsNew(latest, now: 1000), !repeats);
    });
  }

  test('screen repeats compare Arabic-Indic scores, progress and clocks', () {
    for (final (earlier, line, repeats) in [
      ('这一轮构建跑完后还剩١٢个失败用例。', '这一轮构建跑完后还剩١٣个失败用例。', false),
      ('这一轮构建跑完后还剩۱۲个失败用例。', '这一轮构建跑完后还剩۱۳个失败用例。', false),
      ('比分١٢:١١。', '比分１２：１１。', true),
      ('比分۱۲:۱۱。', '比分12:11。', true),
      ('这一轮比赛现在的比分١٢:١١。', '这一轮比赛现在的比分١٢:١٢。', false),
      ('这一轮倒计时的剩余时间是۱:۱۰。', '这一轮倒计时的剩余时间是۱:۰۹。', false),
      ('当前的完成进度是١٫٢%。', '当前的完成进度是１．２%。', true),
      ('当前的完成进度是۱٫۲%。', '当前的完成进度是۱۲%。', false),
      ('当前的完成进度是－٫٥%。', '当前的完成进度是-.5%。', true),
      ('累计完成١٬٢٣٤项。', '累计完成1,234项。', true),
      ('进度表显示۹٬۸۷۶٬۵۴۳。', '进度表显示9,876,543。', true),
      ('累计里程١٬٢٣٤٫٥公里。', '累计里程1,234.5公里。', true),
      ('两组分别完成١،٢٣٤项。', '两组分别完成1,234项。', false),
      ('两组分别完成۱，۲۳۴项。', '两组分别完成1,234项。', false),
      ('刻度٬١٢', '刻度,12', false),
      ('时钟显示：۱۲:۰۱。', '时钟显示：١٢:٠٢。', true),
      ('时钟显示١٢:٠١，队伍比分۱۲:۱۱。', '时钟显示12:02，队伍比分12:12。', false),
      ('这张地图终于完整地显示出来了！', '这张地图终于完整地显示出来了。', true),
    ]) {
      expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), repeats, reason: '$earlier → $line');
      final pace = CompanionScreenPace()..shown(0, reading(quip: earlier), quip: true);
      expect(pace.quipIsNew(line, now: 1000), !repeats, reason: '$earlier → $line');
    }
  });

  test('clock changes are the same observation while other numbers remain news', () {
    for (final (earlier, line) in [
      ('都1点了还不睡。', '都1点05了还不睡。'),
      ('都1点钟了还不睡。', '都1点05了还不睡。'),
      ('凌晨1点了还不睡。', '凌晨01:05了还不睡。'),
      ('都一点了还不睡。', '都一点零五分了还不睡。'),
      ('都二十三点了还不睡。', '都零点零五分了还不睡。'),
      ('时间已经23:59了，该休息了。', '时间已经00:01了，该休息了。'),
      ('现在9点半，窗外真亮。', '现在10点一刻，窗外真亮。'),
      ('时钟显示12：01：04，服务器还剩18个失败。', '时钟显示12:02:05，服务器还剩18个失败。'),
      ('已经凌晨1:10了，还在刷。', '已经凌晨1:12了，还在刷。'),
      ('都到了深夜23:58了，还在刷。', '都到了深夜23:59了，还在刷。'),
      ('已经凌晨1点10分了，还在刷。', '已经凌晨1点12分了，还在刷。'),
      ('屏幕右上角的时钟显示12:01，服务器正常。', '屏幕右上角的时钟显示12:02，服务器正常。'),
    ]) {
      expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), isTrue, reason: '$earlier → $line');
    }
    for (final (earlier, line) in [
      ('时钟显示12:01，服务器还剩18个失败。', '时钟显示12:02，服务器还剩1个失败。'),
      ('CPU占用1.8%。', 'CPU占用18%。'),
      ('还剩1分钟就结束。', '还剩5分钟就结束。'),
      ('第1点建议很实用。', '第2点建议很实用。'),
      ('比分1:10，落后不少。', '比分2:10，落后不少。'),
      ('剩余时间是1:10，快点。', '剩余时间是0:50，快点。'),
      ('税率1点5%，还不算高。', '税率2点5%，还不算高。'),
      ('还剩1点5分钟就结束。', '还剩2点5分钟就结束。'),
      ('这12点建议很实用。', '这13点建议很实用。'),
      ('已经1点5小时了。', '已经2点5小时了。'),
      ('已经1点5分钟了。', '已经2点5分钟了。'),
      ('已经1点五分钟了。', '已经2点五分钟了。'),
      ('已经01:10:05分钟了。', '已经02:10:05分钟了。'),
      ('已经1点5 分钟了。', '已经2点5 分钟了。'),
      ('已经1点5 小时了。', '已经2点5 小时了。'),
      ('已经1点5 %了。', '已经2点5 %了。'),
      ('已经1点5分 钟了。', '已经2点5分 钟了。'),
      ('已经1点5 小 时了。', '已经2点5 小 时了。'),
      ('已经01:10:05　分钟了。', '已经02:10:05　分钟了。'),
      ('现在还剩1 5项。', '现在还剩15项。'),
      ('已经1点5元了。', '已经2点5元了。'),
      ('现在1点5公斤了。', '现在2点5公斤了。'),
      ('都1点伤害了。', '都2点伤害了。'),
      ('都二十九点了。', '都三十九点了。'),
      ('价格已经1点05了。', '价格已经2点05了。'),
    ]) {
      expect(companionScreenLineRepeats(line, [(text: earlier, at: 0)]), isFalse, reason: '$earlier → $line');
    }
  });

  test('her screen lines go to her model with how many minutes ago', () {
    const now = 10 * 60 * 60 * 1000;
    final lines = [(text: '第一句。', at: now - 25 * 60 * 1000 - 5), (text: '第二句。', at: now + 3000)];
    expect(companionScreenLinesInput(lines, now: now), [
      {'text': '第一句。', 'minutes_ago': 25},
      {'text': '第二句。', 'minutes_ago': 0},
    ]);
    expect(companionScreenLinesSaid(lines, now: now), '「第一句。」（25 分钟前）「第二句。」（0 分钟前）');
    expect(companionScreenLinesSaid(const [], now: now), isEmpty);
  });

  for (final (words, expectedOp) in [
    ('别看了', 'pause'),
    ('别看我屏幕了', 'pause'),
    ('请你先别再看我的屏幕了，好吗？！', 'pause'),
    ('麻烦你，不要看屏幕了，可以吗？', 'pause'),
    ('  你能不能先别看我屏幕了 ？ ', 'pause'),
    ('麻烦你，能不能先别看我的屏幕了？', 'pause'),
    ('请你,能不能别看我屏幕了，好吗？', 'pause'),
    ('先别吵', 'mute'),
    ('安静会儿', 'mute'),
    ('请先安静一会儿，好吗？', 'mute'),
    ('麻烦你，先别吵我了。', 'mute'),
    ('  能不能安静一会？  ', 'mute'),
    ('请你，能不能先安静会儿？', 'mute'),
    ('麻烦你,能不能安静一会儿？', 'mute'),
    ('不要停止看我的屏幕。', null),
    ('别安静，继续陪我聊。', null),
    ('不是让你别看我屏幕了。', null),
    ('我刚才说的是“别看我屏幕了”。', null),
    ('“安静会儿”', null),
    ('请解释一下“先别吵”的意思。', null),
    ('别看我屏幕了这句话听起来凶吗？', null),
    ('我们来聊聊安静会儿这句话。', null),
    ('请你不要安静会儿。', null),
    ('不要别看我屏幕了。', null),
    ('麻烦你，能不能解释一下“先别看我的屏幕了”？', null),
    ('请你,能不能不要停止看我的屏幕？', null),
  ]) {
    testWidgets('a direct screen request controls watching without treating discussion as an order: $words', (tester) async {
      const phone = MethodChannel('dsh/phone');
      const states = MethodChannel('dsh/companion_screen/state');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final release = Completer<void>();
      final operations = <String>[];
      var enabled = true;
      var resident = false;
      var generation = 0;
      var mutedUntil = 0;
      var captures = 0;
      messenger.setMockMethodCallHandler(states, (_) async => null);
      messenger.setMockMethodCallHandler(phone, (call) async {
        final args = call.arguments as Map?;
        if (call.method == 'companionScreenState') {
          final op = args?['op'];
          if (op == 'resident') {
            resident = args?['active'] == true;
            generation++;
          } else if (op == 'pause' || op == 'mute') {
            operations.add(op as String);
            await release.future;
            if (op == 'pause') enabled = false;
            if (op == 'mute') mutedUntil = DateTime.now().millisecondsSinceEpoch + 3600000;
            generation++;
          } else if (op == 'configure' && args?['enabled'] == true) {
            enabled = true;
            mutedUntil = 0;
            generation++;
          } else if (op == 'unmute') {
            mutedUntil = 0;
            generation++;
          }
          return {'enabled': enabled, 'resident_active': resident, 'generation': generation,
            'frequency': 'live', 'vision_enabled': false, 'muted_until_ms': mutedUntil};
        }
        if (call.method == 'companionScreenSample') {
          captures++;
          return {'status': 'unknown_application'};
        }
        return null;
      });
      final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
      final observer = CompanionScreenObserver(agent: agent);
      try {
        observer.start();
        await tester.pump();
        expect(agent.onScreenUserText, isNotNull);
        agent.onScreenUserText!(words);
        // Local quiet must take effect before the native acknowledgement.
        expect(observer.state.value['enabled'], expectedOp != 'pause');
        expect(observer.state.value['muted_until_ms'], expectedOp == 'mute'
            ? greaterThan(DateTime.now().millisecondsSinceEpoch) : 0);
        await tester.pump();
        expect(operations, expectedOp == null ? isEmpty : [expectedOp]);
        await tester.pump(const Duration(seconds: 2));
        expect(captures, expectedOp == null ? 1 : 0);
        release.complete();
        await tester.pump();
        if (expectedOp != null) {
          if (expectedOp == 'pause') {
            await observer.configure(enabled: true);
          } else {
            await observer.unmute();
          }
          expect(observer.state.value['enabled'], isTrue);
          expect(observer.state.value['muted_until_ms'], 0);
          await tester.pump(const Duration(seconds: 2));
          expect(captures, 1, reason: 'the existing settings and unmute entry points restore watching');
        }
      } finally {
        if (!release.isCompleted) release.complete();
        observer.dispose();
        await tester.pump();
        agent.dispose();
        messenger.setMockMethodCallHandler(phone, null);
        messenger.setMockMethodCallHandler(states, null);
      }
    });
  }

  for (final (words, op) in [('别看了', 'pause'), ('先别吵', 'mute')]) {
    for (final external in [false, true]) {
      testWidgets('a late snapshot respects $op then resumes watching (native action: $external)', (tester) async {
        const phone = MethodChannel('dsh/phone');
        const states = MethodChannel('dsh/companion_screen/state');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final outstanding = <Completer<Map<String, Object?>>>[];
        final get = Completer<Map<String, Object?>>();
        var generation = 1;
        var captures = 0;
        final deadline = DateTime.now().millisecondsSinceEpoch + 3600000;
        Map<String, Object?> snapshot({bool enabled = true, int mute = 0, double cost = 0}) => {
          'enabled': enabled, 'muted_until_ms': mute, 'resident_active': true, 'generation': generation,
          'frequency': 'live', 'vision_enabled': false, 'today_estimated_cny': cost,
        };
        messenger.setMockMethodCallHandler(states, (_) async => null);
        messenger.setMockMethodCallHandler(phone, (call) async {
          final args = call.arguments as Map?;
          if (call.method == 'companionScreenSample') {
            captures++;
            return {'status': 'unknown_application'};
          }
          if (call.method != 'companionScreenState') return null;
          final command = args?['op'];
          if (command == null) return get.future;
          if (command == 'mute' || command == 'pause') {
            final pending = Completer<Map<String, Object?>>();
            outstanding.add(pending);
            return pending.future;
          }
          if (command == 'configure' || command == 'unmute') generation++;
          return snapshot();
        });
        final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
        final observer = CompanionScreenObserver(agent: agent);
        bool quiet() => op == 'pause' ? observer.state.value['enabled'] == false :
            (observer.state.value['muted_until_ms']! as int) > DateTime.now().millisecondsSinceEpoch;
        try {
          observer.start();
          await tester.pump();
          final stale = snapshot(cost: 2.5);
          final refresh = observer.refresh();
          agent.onScreenUserText!(words);
          await tester.pump();
          get.complete(stale);
          await refresh;
          expect(observer.state.value['today_estimated_cny'], 2.5);
          expect(quiet(), isTrue);
          await tester.pump(const Duration(seconds: 2));
          expect(captures, 0);

          // A later quiet command owns its field even if the first reply arrives.
          agent.onScreenUserText!(words);
          await tester.pump();
          expect(outstanding, hasLength(2));
          outstanding.first.complete(snapshot(enabled: op != 'pause', mute: op == 'mute' ? deadline : 0));
          await tester.pump();
          await messenger.handlePlatformMessage(states.name,
              const StandardMethodCodec().encodeSuccessEnvelope(snapshot(cost: 3.5)), (_) {});
          await tester.pump(const Duration(seconds: 2));
          expect(observer.state.value['today_estimated_cny'], 3.5);
          expect(quiet(), isTrue);
          expect(captures, 0);

          generation++;
          if (external) {
            // Other settings can advance the generation without serving this command.
            await messenger.handlePlatformMessage(states.name,
                const StandardMethodCodec().encodeSuccessEnvelope(snapshot(cost: 4.5)), (_) {});
            await tester.pump();
            expect(quiet(), isTrue);
            expect(observer.state.value['today_estimated_cny'], 4.5);
          }
          generation++;
          final oldReply = snapshot(enabled: !external && op != 'pause', mute: op == 'mute' ? deadline : 0);
          if (external) {
            // Native applied quiet, then the owner chose to watch again in the
            // float. Both events may deliver the latest snapshot before the RPC reply.
            generation++;
            await messenger.handlePlatformMessage(states.name,
                const StandardMethodCodec().encodeSuccessEnvelope(snapshot(cost: 5.5, mute: op == 'pause' ? 1 : 0)), (_) {});
            await tester.pump();
            expect(quiet(), isTrue, reason: 'the later generation alone cannot confirm which command ran');
          } else if (op == 'pause') {
            await observer.configure(enabled: true);
          } else {
            await observer.unmute();
          }
          outstanding.last.complete(oldReply);
          await tester.pump(const Duration(seconds: 2));
          expect(observer.state.value['enabled'], isTrue);
          expect(observer.state.value['muted_until_ms'], external && op == 'pause' ? 1 : 0);
          expect(captures, 1);
          if (external) expect(observer.state.value['today_estimated_cny'], 5.5);
        } finally {
          if (!get.isCompleted) get.complete(snapshot());
          for (final reply in outstanding) {
            if (!reply.isCompleted) reply.complete(snapshot());
          }
          observer.dispose();
          await tester.pump();
          agent.dispose();
          messenger.setMockMethodCallHandler(phone, null);
          messenger.setMockMethodCallHandler(states, null);
        }
      });
    }
  }

  for (final (words, command) in [('别看了', 'pause'), ('先别吵', 'mute')]) {
    for (final outcome in ['quiet', 'new quiet', 'retry', 'superseded']) {
      testWidgets('settings recovery after $command follows the latest native state ($outcome)', (tester) async {
        const phone = MethodChannel('dsh/phone');
        const events = MethodChannel('dsh/companion_screen/state');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final writes = <Completer<Map<String, Object?>>>[];
        final reads = <Completer<Map<String, Object?>>>[];
        var settings = 0;
        var samples = 0;
        final deadline = DateTime.now().millisecondsSinceEpoch + 3600000;
        Map<String, Object?> snapshot(int generation, {bool quiet = false}) => {
          'enabled': !(quiet && command == 'pause'),
          'muted_until_ms': quiet && command == 'mute' ? deadline : 0,
          'resident_active': true, 'generation': generation, 'frequency': 'live',
          'vision_enabled': false, 'today_estimated_cny': generation.toDouble(),
        };
        messenger.setMockMethodCallHandler(events, (_) async => null);
        messenger.setMockMethodCallHandler(phone, (call) async {
          if (call.method == 'companionScreenSample') {
            samples++;
            return {'status': 'unknown_application'};
          }
          if (call.method != 'companionScreenState') return null;
          final op = (call.arguments as Map?)?['op'];
          if (op == command || op == null) {
            final reply = Completer<Map<String, Object?>>();
            (op == null ? reads : writes).add(reply);
            return reply.future;
          }
          if (op == 'configure' || op == 'unmute') {
            if (++settings > 1) return snapshot(5);
            if (op == 'unmute') throw PlatformException(code: 'unsaved');
            return {...snapshot(2), 'error': 'invalid_or_unsaved_settings'};
          }
          return snapshot(1);
        });
        final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
        final observer = CompanionScreenObserver(agent: agent);
        final retire = agent.onScreenCancelled!;
        var cancellations = 0;
        agent.onScreenCancelled = () { cancellations++; retire(); };
        bool quiet() => command == 'pause' ? observer.state.value['enabled'] == false :
            (observer.state.value['muted_until_ms']! as num) > DateTime.now().millisecondsSinceEpoch;
        Future<void> event(int generation) async {
          await messenger.handlePlatformMessage(events.name,
              const StandardMethodCodec().encodeSuccessEnvelope(snapshot(generation)), (_) {});
          await tester.pump();
        }
        try {
          observer.start();
          await tester.pump();
          agent.onScreenUserText!(words);
          await tester.pump();
          final setting = command == 'pause' ? observer.configure(enabled: true) :
              expectLater(observer.unmute(), throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'unsaved')));
          await tester.pump(const Duration(seconds: 2));
          expect(quiet(), isTrue);
          expect(samples, 0);
          if (command == 'pause') expect(observer.state.value['today_estimated_cny'], 2);
          if (outcome == 'quiet') {
            // The failed setting left native quiet. A later float action really did resume it.
            if (reads.isNotEmpty) reads.single.complete(snapshot(2, quiet: true));
            await setting;
            expect(quiet(), isTrue);
            await event(4);
            writes.first.complete(snapshot(2, quiet: true));
            await tester.pump(const Duration(seconds: 2));
            expect(quiet(), isFalse);
            expect(observer.state.value['today_estimated_cny'], 4);
            expect(samples, 1);
            expect(reads, hasLength(1));
          } else {
            expect(reads, hasLength(1));
            final refresh = Future.wait([observer.refresh(), if (outcome == 'superseded') observer.refresh()]);
            await tester.pump();
            expect(reads, hasLength(1), reason: 'settings joins the outstanding state read');
            if (outcome == 'new quiet') {
              agent.onScreenUserText!(words);
              await tester.pump();
              reads.first.complete(snapshot(3));
              await refresh;
              await setting;
              await event(4);
              await tester.pump(const Duration(seconds: 2));
              expect(quiet(), isTrue);
              expect(samples, 0);
              writes.last.complete(snapshot(5, quiet: true));
              await tester.pump();
              await event(6);
              expect(quiet(), isFalse);
            } else if (outcome == 'retry') {
              reads.first.completeError(PlatformException(code: 'read_failed'));
              await tester.pump();
              expect(reads, hasLength(2));
              reads.last.completeError(PlatformException(code: 'still_unavailable'));
              await refresh;
              await setting;
              await tester.pump(const Duration(seconds: 2));
              expect(reads, hasLength(2));
              expect(quiet(), isTrue);
              expect(samples, 0);
              await event(4);
              expect(reads, hasLength(3));
              reads.last.complete(snapshot(4));
              await tester.pump();
              expect(quiet(), isFalse);
            } else {
              await observer.configure(enabled: true);
              expect(quiet(), isFalse);
              final before = cancellations;
              reads.first.completeError(PlatformException(code: 'late_failure'));
              await tester.pump();
              expect(reads, hasLength(1), reason: 'both refreshes already have the newer settings acknowledgement');
              await refresh;
              await setting;
              expect(cancellations, before, reason: 'an obsolete failure cannot retire current observation');
              expect(quiet(), isFalse);
            }
          }
          expect(settings, outcome == 'superseded' ? 2 : 1);
        } finally {
          agent.onScreenCancelled = retire;
          observer.dispose();
          for (final reply in [...writes, ...reads]) {
            if (!reply.isCompleted) reply.complete(snapshot(7));
          }
          await tester.pump();
          agent.dispose();
          messenger.setMockMethodCallHandler(phone, null);
          messenger.setMockMethodCallHandler(events, null);
        }
      });
    }
  }

  for (final (words, op, earlier) in [
    ('别看了', 'pause', 'refresh'), ('先别吵', 'mute', 'refresh'),
    ('别看了', 'pause', 'cost'), ('先别吵', 'mute', 'cost'),
    ('别看了', 'pause', 'unmute'), ('先别吵', 'mute', 'configure'),
    ('别看了', 'pause', 'request_projection'), ('先别吵', 'mute', 'request_usage_access'),
  ]) {
    testWidgets('an earlier $earlier reply cannot confirm a later $op', (tester) async {
      const phone = MethodChannel('dsh/phone');
      const states = MethodChannel('dsh/companion_screen/state');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final pendingState = Completer<Map<String, Object?>>();
      final command = Completer<Map<String, Object?>>();
      final deadline = DateTime.now().millisecondsSinceEpoch + 3660000;
      var stateCalls = 0;
      var samples = 0;
      var probes = 0;
      Map<String, Object?> snapshot(int generation, {bool quiet = false}) => {
        'generation': generation, 'resident_active': true, 'frequency': 'live',
        'enabled': !(quiet && op == 'pause'), 'muted_until_ms': quiet && op == 'mute' ? deadline : 0,
        'vision_enabled': false, 'today_estimated_cny': generation.toDouble(),
      };
      messenger.setMockMethodCallHandler(states, (_) async => null);
      messenger.setMockMethodCallHandler(phone, (call) async {
        if (call.method == 'companionScreenSample') {
          if ((call.arguments as Map?)?['probe'] == true) {
            probes++;
            return {'status': 'unknown_application'};
          }
          samples++;
          return {'status': 'unknown_application'};
        }
        if (call.method != 'companionScreenState') return null;
        final operation = (call.arguments as Map?)?['op'];
        if ((operation ?? 'refresh') == earlier) { stateCalls++; return pendingState.future; }
        if (operation == op) return command.future;
        return snapshot(1);
      });
      final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
      final observer = CompanionScreenObserver(agent: agent);
      bool quiet() => op == 'pause' ? observer.state.value['enabled'] == false :
          (observer.state.value['muted_until_ms']! as num) > DateTime.now().millisecondsSinceEpoch;
      Future<void> event(Map<String, Object?> value) async {
        await messenger.handlePlatformMessage(states.name, const StandardMethodCodec().encodeSuccessEnvelope(value), (_) {});
        await tester.pump();
      }
      try {
        observer.start();
        await tester.pump();
        final Future<void>? reply;
        if (earlier == 'cost') {
          agent.onScreenCost!('prior-screen-request', 1000, .25);
          reply = null;
        } else {
          reply = switch (earlier) {
            'unmute' => observer.unmute(),
            'configure' => observer.configure(frequency: 'live'),
            'request_projection' => observer.requestProjection(),
            'request_usage_access' => observer.requestUsageAccess(),
            _ => observer.refresh(),
          };
        }
        await tester.pump();
        expect(stateCalls, 1);
        final readBeforeCommand = snapshot(2, quiet: true);
        final restoredBeforeCommand = snapshot(3);
        agent.onScreenUserText!(words);
        await tester.pump();
        pendingState.complete(readBeforeCommand);
        if (reply != null) await reply;
        await tester.pump();
        await event(restoredBeforeCommand);
        await tester.pump(const Duration(seconds: 2));
        expect(quiet(), isTrue);
        expect(samples, 0);
        expect(probes, 0);
        expect(observer.state.value['today_estimated_cny'], 3);
        command.complete(snapshot(4, quiet: true));
        await tester.pump();
        await event(snapshot(5));
        await tester.pump(const Duration(seconds: 2));
        expect(quiet(), isFalse);
        expect(samples, 1, reason: 'native watching can resume after the current command is confirmed');
        expect(stateCalls, 1);
      } finally {
        if (!command.isCompleted) command.complete(snapshot(4));
        if (!pendingState.isCompleted) pendingState.complete(snapshot(2));
        observer.dispose();
        await tester.pump();
        agent.dispose();
        messenger.setMockMethodCallHandler(phone, null);
        messenger.setMockMethodCallHandler(states, null);
      }
    });
  }

  for (final (words, op) in [('别看了', 'pause'), ('先别吵', 'mute')]) {
    for (final finish in ['clean', 'new command', 'disposed', 'other field', 'other setting']) {
      testWidgets('failed quiet reads back off for $op until $finish', (tester) async {
        const phone = MethodChannel('dsh/phone');
        final messenger = tester.binding.defaultBinaryMessenger;
        final reads = <Completer<Object?>>[];
        final laterCommand = Completer<Object?>();
        final deadline = DateTime.now().millisecondsSinceEpoch + 3600000;
        final other = op == 'pause' ? 'mute' : 'pause';
        var writes = 0;
        Map<String, Object?> snapshot(int generation, {bool enabled = true, int muted = 0}) => {
          'generation': generation, 'enabled': enabled, 'muted_until_ms': muted, 'resident_active': false,
          'today_estimated_cny': generation.toDouble(),
        };
        messenger.setMockMethodCallHandler(phone, (call) async {
          if (call.method != 'companionScreenState') return null;
          final operation = (call.arguments as Map?)?['op'];
          if (operation == null) {
            final result = Completer<Object?>();
            reads.add(result);
            return result.future;
          }
          if (operation == op && writes++ == 0) throw PlatformException(code: 'unsaved');
          if (operation == other) return laterCommand.future;
          if (operation == 'configure') return snapshot(30, enabled: (call.arguments as Map)['enabled'] == true);
          return snapshot(30);
        });
        final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
        final observer = CompanionScreenObserver(agent: agent);
        bool quiet(String field) => field == 'pause' ? observer.state.value['enabled'] == false :
            (observer.state.value['muted_until_ms'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch;
        try {
          agent.onScreenUserText!(words);
          await tester.pump();
          expect(reads, hasLength(1));
          reads.single.completeError(PlatformException(code: 'read_failed'));
          await tester.pump();
          expect(quiet(op), isTrue);
          if (finish == 'new command' || finish == 'disposed') {
            if (finish == 'disposed') {
              observer.dispose();
            } else if (op == 'pause') {
              await observer.configure(enabled: true);
            } else {
              await observer.unmute();
            }
            await tester.pump(const Duration(minutes: 2));
            expect(reads, hasLength(1));
            return;
          }

          for (final (index, delay) in [4, 8, 16, 30, 30].indexed) {
            await tester.pump(Duration(milliseconds: delay * 1000 - 1));
            expect(reads, hasLength(index + 1), reason: 'no early retry');
            await tester.pump(const Duration(milliseconds: 1));
            expect(reads, hasLength(index + 2), reason: 'the pending command retries without another event');
            await tester.pump(const Duration(seconds: 40));
            expect(reads, hasLength(index + 2), reason: 'one read stays in flight');
            final read = reads.last;
            if (finish == 'other setting') {
              if (op == 'pause') {
                await observer.unmute();
              } else {
                await observer.configure(enabled: false);
              }
              final before = quiet(other);
              read.complete(snapshot(30, muted: op == 'pause' ? deadline : 0));
              await tester.pump();
              expect(quiet(other), before, reason: 'one command recovers while the other keeps its own acknowledgement');
              break;
            }
            if (finish == 'other field') {
              agent.onScreenUserText!(other == 'pause' ? '别看了' : '先别吵');
              await tester.pump();
              expect(quiet(other), isTrue);
              read.complete(snapshot(10, enabled: true, muted: 0));
              await tester.pump();
              expect(quiet(op), isFalse);
              expect(quiet(other), isTrue, reason: 'the recovering read predates a command on this field');
              expect(observer.state.value['today_estimated_cny'], 10.0);
              laterCommand.complete(snapshot(11, enabled: other != 'pause', muted: other == 'mute' ? deadline : 0));
              break;
            }
            if (index == 0) {
              read.complete({...snapshot(10), 'error': 'unavailable'});
            } else if (index == 1) {
              read.complete(snapshot(10)..remove('muted_until_ms'));
            } else if (index == 2) {
              read.complete(snapshot(10)..remove('generation'));
            } else if (index == 3) {
              read.complete(null);
            } else {
              read.complete(snapshot(12));
            }
            await tester.pump();
            expect(quiet(op), index < 4);
          }
          final count = reads.length;
          await tester.pump(const Duration(minutes: 2));
          expect(reads, hasLength(count), reason: 'a clean confirmation ends the retry chain');
          expect(quiet(op), isFalse);
        } finally {
          observer.dispose();
          if (!laterCommand.isCompleted) laterCommand.complete(snapshot(40));
          for (final read in reads) {
            if (!read.isCompleted) read.complete(snapshot(40));
          }
          await tester.pump();
          agent.dispose();
          messenger.setMockMethodCallHandler(phone, null);
        }
      });
    }
  }

  testWidgets('failed quiet reads reuse an earlier in-flight scope after the other field changes', (tester) async {
    const phone = MethodChannel('dsh/phone');
    final messenger = tester.binding.defaultBinaryMessenger;
    final reads = <Completer<Object?>>[];
    final unmute = Completer<Object?>();
    Map<String, Object?> snapshot() => {'enabled': true, 'muted_until_ms': 0, 'resident_active': false, 'generation': 1};
    messenger.setMockMethodCallHandler(phone, (call) async {
      final operation = (call.arguments as Map?)?['op'];
      if (operation == 'pause' || operation == 'mute') throw PlatformException(code: 'unsaved');
      if (operation == 'unmute') return unmute.future;
      if (operation != null) return snapshot();
      final read = Completer<Object?>();
      reads.add(read);
      return read.future;
    });
    final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
    final observer = CompanionScreenObserver(agent: agent);
    try {
      agent.onScreenUserText!('别看了');
      await tester.pump();
      agent.onScreenUserText!('先别吵');
      await tester.pump();
      expect(reads, hasLength(2), reason: 'the first read cannot confirm the later mute');
      final setting = observer.unmute();
      final refresh = Future.wait([observer.refresh(), observer.refresh()]);
      await tester.pump();
      expect(reads, hasLength(2), reason: 'an outstanding read already covers the same pause command');
      unmute.complete(snapshot());
      for (final read in reads) { read.complete(snapshot()); }
      await setting;
      await refresh;
      await tester.pump(const Duration(minutes: 2));
      expect(reads, hasLength(2));
      expect(observer.state.value['enabled'], true);
      expect(observer.state.value['muted_until_ms'], 0);
    } finally {
      observer.dispose();
      if (!unmute.isCompleted) unmute.complete(snapshot());
      for (final read in reads) {
        if (!read.isCompleted) read.complete(snapshot());
      }
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
    }
  });

  testWidgets('inactive screen polling backs off, skips vision checks and resumes after wake or restart', (tester) async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var resident = false;
    var enabled = true;
    var generation = 0;
    var sampleStatus = 'inactive';
    var samples = 0;
    var visionChecks = 0;
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          resident = args?['active'] == true;
          generation++;
        }
        if (args?['op'] == 'configure' && args?['enabled'] is bool) {
          enabled = args!['enabled'] as bool;
          generation++;
        }
        return {
          'enabled': enabled,
          'resident_active': resident,
          'generation': generation,
          'frequency': 'live',
          'vision_enabled': true,
          'image_capture_supported': true,
        };
      }
      if (call.method == 'companionScreenSample') {
        samples++;
        return {'status': sampleStatus};
      }
      return null;
    });
    // No widgets, room, Host or model are opened. The real Observer uses fake
    // timer time; its bare Agent makes each vision refresh report unavailable.
    final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
    final observer = CompanionScreenObserver(agent: agent);
    observer.state.addListener(() {
      if (observer.state.value['vision_status'] == 'unavailable') visionChecks++;
    });
    try {
      observer.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 1);
      expect(visionChecks, 1, reason: 'the first probe has not learned that native is inactive yet');
      await tester.pump(const Duration(seconds: 10));
      expect(samples, 1, reason: 'inactive must not keep the normal two-second polling cadence');
      expect(visionChecks, 1);

      agent.onScreenRouteChanged?.call();
      await tester.pump();
      await observer.refresh();
      expect(observer.state.value['vision_status'], 'unchecked');
      expect(visionChecks, 1, reason: 'route changes and explicit refresh also respect known inactivity');

      sampleStatus = 'unknown_application';
      await tester.pump(const Duration(seconds: 20));
      expect(samples, 2, reason: 'the next 30-second text probe detects waking');
      expect(visionChecks, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 3, reason: 'a non-inactive reply restores normal polling');
      expect(visionChecks, 2);

      sampleStatus = 'inactive';
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 4);
      observer.stop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
      expect(samples, 4);
      sampleStatus = 'unknown_application';
      observer.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 5, reason: 'a new resident start does not inherit the old inactive delay');

      sampleStatus = 'inactive';
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 6);
      await observer.configure(enabled: false);
      await tester.pump(const Duration(seconds: 30));
      expect(samples, 6);
      sampleStatus = 'unknown_application';
      await observer.configure(enabled: true);
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 7, reason: 'switching watching back on starts with the normal cadence');

      observer.setReducedPower(true);
      sampleStatus = 'inactive';
      await tester.pump(const Duration(seconds: 4));
      expect(samples, 8);
      await tester.pump(const Duration(seconds: 10));
      expect(samples, 8, reason: 'reduced power also uses the inactive backoff');
      sampleStatus = 'unknown_application';
      await tester.pump(const Duration(seconds: 20));
      expect(samples, 9);
      await tester.pump(const Duration(seconds: 3));
      expect(samples, 9);
      await tester.pump(const Duration(seconds: 1));
      expect(samples, 10, reason: 'waking restores the existing four-second reduced-power cadence');

      observer.dispose();
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(samples, 10, reason: 'disposing leaves no polling timer behind');
    } finally {
      observer.dispose();
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
      messenger.setMockMethodCallHandler(states, null);
    }
  });

  for (final blocked in ['unchanged', 'protected', 'phone_busy', 'ocr_unavailable']) {
    testWidgets('active $blocked capture backs off, then recovers and cancels its retry', (tester) async {
      const phone = MethodChannel('dsh/phone');
      const states = MethodChannel('dsh/companion_screen/state');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var resident = false;
      var generation = 0;
      var status = blocked;
      var captures = 0;
      var app = 'test.first';
      String? nextApp;
      var packageKnown = true;
      var visionAttempts = 0;
      final permits = <String>[];
      messenger.setMockMethodCallHandler(states, (_) async => null);
      messenger.setMockMethodCallHandler(phone, (call) async {
        final args = call.arguments as Map?;
        if (call.method == 'companionScreenState') {
          if (args?['op'] == 'permit') permits.add(args!['tier'] as String);
          if (args?['op'] == 'resident') {
            resident = args?['active'] == true;
            generation++;
          }
          return {'enabled': true, 'resident_active': resident, 'generation': generation,
            'frequency': 'live', 'vision_enabled': true, 'image_capture_supported': true};
        }
        if (call.method == 'companionScreenSample') {
          if (args?['probe'] == true) {
            return status == 'phone_busy' ? {'status': 'phone_busy'} : {'status': 'active', 'package_name': app};
          }
          captures++;
          final capturedApp = app;
          if (nextApp != null) {
            app = nextApp!;
            nextApp = null;
          }
          return {
            'status': status,
            if (packageKnown && status != 'observed' && status != 'phone_busy') 'package_name': capturedApp,
            if (status == 'observed') ...{
              'sample_id': 'readable', 'text': '阅读页', 'package_name': 'reader',
              'capture_method': 'tree', 'observed_at_ms': 1000,
            },
          };
        }
        return null;
      });
      final agent = CompanionAgent(client: http.Client.new, mind: () => const CompanionMind.deepseek());
      final observer = CompanionScreenObserver(agent: agent);
      // The bare Agent has no live image route. This counts the observable
      // capability preflight, not an HTTP GET or a device capture.
      observer.state.addListener(() {
        if (observer.state.value['vision_status'] == 'unavailable') visionAttempts++;
      });
      Future<void> advance(int seconds) async {
        for (var second = 0; second < seconds; second++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }
      try {
        observer.start();
        await tester.pump();
        await advance(2);
        expect(captures, 1);
        expect(visionAttempts, 1);
        await advance(2);
        expect(captures, 1, reason: 'a known blocked capture is not retried at the next two-second tick');
        expect(visionAttempts, 1, reason: 'backoff precedes capability discovery as well as capture');
        await advance(60);
        expect(captures, inInclusiveRange(3, 7), reason: 'retry is bounded but still discovers recovery');
        expect(visionAttempts, captures);
        expect(permits, isEmpty, reason: 'an unreadable sample has no model or presentation permit');

        // A foreground app is available again once the phone controls have closed.
        if (blocked == 'phone_busy') status = 'unchanged';
        final beforeSwitch = captures;
        app = 'test.second';
        await advance(2);
        expect(captures, beforeSwitch + 1);
        await advance(2);
        expect(captures, beforeSwitch + 1, reason: 'the second blocked app has its own backoff');

        // A real native generation change retires the old retry. An active
        // non-backoff response then retains the ordinary polling cadence.
        final before = captures;
        generation++;
        status = 'unknown_application';
        await observer.refresh();
        await advance(2);
        expect(captures, before + 1);
        await advance(2);
        expect(captures, before + 2);
        status = 'observed';
        await advance(2);
        expect(permits, ['cheap'], reason: 'a readable tree can request its first glance after recovery');
        status = blocked;
        await advance(2);
        final stopped = captures;
        observer.stop();
        await tester.pump();
        await advance(60);
        expect(captures, stopped, reason: 'a pending retry cannot capture after stop');
        status = 'ocr_unavailable';
        nextApp = 'test.third';
        observer.start();
        await tester.pump();
        await advance(2);
        expect(captures, stopped + 1, reason: 'a new resident does not inherit the previous backoff');
        await advance(2);
        expect(captures, stopped + 2, reason: 'a switch during the failed capture leaves the new app eligible');
        await advance(2);
        expect(captures, stopped + 2, reason: 'the new app backs off only after its own failed capture');
        if (blocked == 'protected') {
          // The unreadable front window has no package. A probe sees a window behind it.
          status = 'protected';
          packageKnown = false;
          generation++;
          await observer.refresh();
          final beforeUnknown = captures;
          await advance(2);
          expect(captures, beforeUnknown + 1);
          await advance(2);
          expect(captures, beforeUnknown + 1, reason: 'the probed window cannot identify the blocked capture');
          // When both timers are due together, the poll may run before the retry expires.
          await advance(4);
          expect(captures, beforeUnknown + 2, reason: 'an unidentified window still gets its timed retry');
        }
        final beforeDispose = captures;
        observer.dispose();
        await tester.pump();
        await advance(60);
        expect(captures, beforeDispose);
      } finally {
        observer.dispose();
        await tester.pump();
        agent.dispose();
        messenger.setMockMethodCallHandler(phone, null);
        messenger.setMockMethodCallHandler(states, null);
      }
    });
  }

  for (final throws in [false, true]) {
    testWidgets('a retired validation cannot discard the next queued capture (error: $throws)', (tester) async {
      const channel = MethodChannel('dsh/phone');
      const events = MethodChannel('dsh/companion_screen/state');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final finishFirst = Completer<void>(), releasePhoneIo = Completer<void>(), finishNext = Completer<void>();
      var io = Future<void>.value();
      var requested = 0, checked = 0;
      var resident = false;
      final permits = <Object?>[];
      final replied = <String>[];
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map?;
        if (call.method == 'companionScreenState') {
          if (args?['op'] == 'resident') resident = args?['active'] == true;
          if (args?['op'] == 'permit') permits.add(args?['sample_id']);
          return {'enabled': true, 'resident_active': resident, 'generation': 1,
            'frequency': 'live', if (args?['op'] == 'permit') 'allowed': true};
        }
        if (call.method != 'companionScreenSample') return null;
        final validate = args?['validate'];
        final id = validate == null ? 'sample-${++requested}' : validate as String;
        // Android runs validate and capture on the same serial phone executor.
        final firstCheck = validate != null && id == 'sample-1' && ++checked == 1;
        final reply = io.then((_) async {
          if (validate != null) {
            if (id == 'sample-1') {
              if (firstCheck) await finishFirst.future;
              if (!firstCheck && throws) throw PlatformException(code: 'phone_failed');
              return {'status': 'stale'};
            }
            return {'status': 'valid'};
          }
          if (id == 'sample-2') await finishNext.future;
          return {'status': 'observed', 'sample_id': id, 'text': id, 'package_name': 'test.reader',
            'observed_at_ms': 1, 'capture_method': 'tree', 'busy': false};
        });
        io = reply.then<void>((_) {}, onError: (Object _) {});
        // A phone self-check may occupy this same lane between the two validations.
        if (firstCheck) io = io.then((_) => releasePhoneIo.future);
        return reply.whenComplete(() => replied.add(validate == null ? 'read $id' : 'check $id'));
      });
      final agent = _StillClockAgent();
      final observer = CompanionScreenObserver(agent: agent);
      try {
        observer.start();
        await tester.pump();
        await tester.pump(const Duration(seconds: 2)); // A is awaiting its own validation.
        await tester.pump(const Duration(seconds: 2)); // A's occupancy check queues behind it.
        finishFirst.complete();
        await tester.pump(); // A no longer owns an in-flight sample.
        await tester.pump(const Duration(seconds: 2)); // B queues behind the old check.
        expect(requested, 2);
        expect(checked, 2);
        releasePhoneIo.complete();
        await tester.pump();
        finishNext.complete();
        await tester.pump();
        expect(replied.take(4), ['read sample-1', 'check sample-1', 'check sample-1', 'read sample-2']);
        expect(permits, ['sample-1', 'sample-2']);
      } finally {
        if (!finishFirst.isCompleted) finishFirst.complete();
        if (!releasePhoneIo.isCompleted) releasePhoneIo.complete();
        if (!finishNext.isCompleted) finishNext.complete();
        observer.dispose();
        await tester.pump();
        agent.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(events, null);
      }
    });
  }

  testWidgets('a missing reading leaves a same-app change eligible on the next tick', (tester) async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var resident = false;
    var page = 'A';
    final sampled = <String>[];
    final finished = <Map>[];
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') resident = args?['active'] == true;
        if (args?['op'] == 'finish') finished.add(Map.of(args!));
        return {
          'enabled': true, 'resident_active': resident, 'generation': 1,
          'frequency': 'live', 'vision_enabled': false,
          if (args?['op'] == 'permit') 'allowed': true,
        };
      }
      if (call.method == 'companionScreenSample') {
        if (args?['probe'] == true) return {'status': 'active', 'package_name': 'test.reader'};
        if (args?['validate'] != null) return {'status': 'valid'};
        sampled.add(page);
        return {
          'status': 'observed', 'sample_id': 'sample-${sampled.length}',
          'text': 'Page $page', 'package_name': 'test.reader',
          'observed_at_ms': DateTime.now().millisecondsSinceEpoch,
          'capture_method': 'tree', 'busy': false,
        };
      }
      return null;
    });
    // No room is attached, so the real classifier returns null. Timer time is
    // controlled and the elapsed clock stands still, so the old interval stays pending.
    final agent = _StillClockAgent();
    final observer = CompanionScreenObserver(agent: agent);
    try {
      observer.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(sampled, ['A']);
      expect(finished, isEmpty);
      page = 'B';
      await tester.pump(const Duration(seconds: 2));
      expect(sampled, ['A', 'B'], reason: 'no valid reading or presentation consumed the first glance');
      expect(finished, isEmpty, reason: 'a missing classifier result is not an explicit skip');
    } finally {
      observer.dispose();
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
      messenger.setMockMethodCallHandler(states, null);
    }
  });

  testWidgets('observer cancels timer during mute and screen-off, and skips isPresenting during retry backoff', (
    tester,
  ) async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var resident = false;
    var generation = 0;
    var muteUntil = 0;
    var status = 'unchanged';
    var app = 'test.same';
    var probes = 0;
    var captures = 0;
    var presentingChecks = 0;
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          resident = args?['active'] == true;
          generation++;
        } else if (args?['op'] == 'mute') {
          muteUntil = DateTime.now().millisecondsSinceEpoch + 10000;
          generation++;
        } else if (args?['op'] == 'unmute') {
          muteUntil = 0;
          generation++;
        }
        return {
          'enabled': true,
          'resident_active': resident,
          'generation': generation,
          'muted_until_ms': muteUntil,
          'frequency': 'live',
          'vision_enabled': false,
        };
      }
      if (call.method == 'companionScreenSample') {
        if (args?['probe'] == true) {
          probes++;
          return {'status': 'active', 'package_name': app};
        }
        captures++;
        return {'status': status, 'package_name': app};
      }
      return null;
    });
    final agent = _StillClockAgent();
    final observer = CompanionScreenObserver(
      agent: agent,
      isPresenting: () async {
        presentingChecks++;
        return false;
      },
    );
    try {
      observer.start();
      await tester.pump();
      // First tick triggers capture ('unchanged'), entering 4s retry backoff.
      await tester.pump(const Duration(seconds: 2));
      expect(captures, 1);
      expect(presentingChecks, 1);

      // During retry backoff on the same package, probe checks package switch without calling isPresenting().
      await tester.pump(const Duration(seconds: 2));
      expect(probes, 1);
      expect(captures, 1);
      expect(presentingChecks, 1, reason: 'skip overlay.status() during retry backoff when package is unchanged');

      // Screen off (interactive == false) cancels the polling timer completely (no 30s fallback probes).
      observer.setInteractive(false);
      await tester.pump();
      final probesBeforeOff = probes;
      final capturesBeforeOff = captures;
      await tester.pump(const Duration(seconds: 90));
      expect(probes, probesBeforeOff);
      expect(captures, capturesBeforeOff);

      // Screen on (interactive == true) resumes normal polling immediately.
      observer.setInteractive(true);
      await tester.pump(const Duration(seconds: 2));
      expect(captures, capturesBeforeOff + 1);

      // Muting cancels the 2s timer; no ticks wake while muted, and unmute resumes immediately.
      agent.onScreenUserText?.call('先别吵');
      await tester.pump();
      final probesWhileMuted = probes;
      final capturesWhileMuted = captures;
      await tester.pump(const Duration(seconds: 6));
      expect(probes, probesWhileMuted);
      expect(captures, capturesWhileMuted);

      await observer.unmute();
      await tester.pump();
      app = 'test.next';
      await tester.pump(const Duration(seconds: 2));
      expect(captures, greaterThan(capturesWhileMuted));

      // When a timed mute expires on its own (without calling unmute()), _scheduleMuteEnd()
      // must re-arm the sampling timer automatically.
      muteUntil = DateTime.now().millisecondsSinceEpoch + 40;
      generation++;
      await observer.refresh();
      await tester.pump();
      final capturesBeforeExpiry = captures;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 60));
      app = 'test.after_mute';
      await tester.pump(const Duration(seconds: 2));
      expect(
        captures,
        greaterThan(capturesBeforeExpiry),
        reason: 'sampling must resume automatically when a timed mute expires',
      );
    } finally {
      observer.dispose();
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
      messenger.setMockMethodCallHandler(states, null);
    }
  });

  testWidgets('skips companionScreenSample when isPresenting turns true while async prepareScreenVision resolves null', (
    tester,
  ) async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/phone/companion_screen_state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const selection = ModelSelection(provider: 'deepseek', model: 'deepseek-chat');
    final catalog = ModelCatalog.fromJson({
      'groups': [
        {
          'id': 'deepseek',
          'name': 'DeepSeek',
          'models': [
            {'id': 'deepseek-chat', 'name': 'DeepSeek Chat'},
          ],
        },
      ],
    });
    var nativeGeneration = 1;
    var captures = 0;
    var presentingChecks = 0;
    var presenting = false;
    final capabilityStarted = Completer<void>();
    final capabilityGate = Completer<void>();
    final dshClient = DshClient(_DelayedNotFoundConnection(capabilityStarted, capabilityGate));
    addTearDown(dshClient.close);

    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      if (call.method == 'companionScreenState') {
        return {
          'enabled': true,
          'resident_active': true,
          'generation': nativeGeneration,
          'muted_until_ms': 0,
          'frequency': 'live',
          'vision_enabled': true,
          'image_capture_supported': true,
          'vision_host': companionHostKey(HostRef.local),
          'vision_selection': selection.toJson(),
        };
      }
      if (call.method == 'companionScreenSample') {
        captures++;
        return {'status': 'unchanged', 'package_name': 'test.app'};
      }
      return null;
    });

    final agentProvider = Provider<_StillClockAgent>((ref) => _StillClockAgent(ref: ref));
    final container = ProviderContainer(
      overrides: [
        readListLiveConnectionProvider.overrideWithValue(HostConnection(client: dshClient, isLocal: true)),
        currentModelCatalogProvider.overrideWithValue(catalog),
        modelSelectionScopeProvider.overrideWithValue(Object()),
      ],
    );
    addTearDown(container.dispose);
    final agent = container.read(agentProvider);
    final observer = CompanionScreenObserver(
      agent: agent,
      isPresenting: () async {
        presentingChecks++;
        return presenting;
      },
    );
    try {
      observer.start();
      await tester.pump();
      // First tick triggers async prepareScreenVision() over the mocked DshClient.
      await tester.pump(const Duration(seconds: 2));
      expect(capabilityStarted.isCompleted, isTrue);
      expect(presentingChecks, 1);

      // While prepareScreenVision() is in flight, presentation begins AND native
      // state generation bumps so _refreshVision() returns null.
      presenting = true;
      nativeGeneration = 2;
      final refreshing = observer.refresh();
      await tester.pump();
      capabilityGate.complete();
      await refreshing;
      await tester.pump();
      await tester.pump();

      expect(presentingChecks, 2, reason: 'must re-check isPresenting after async prepareScreenVision returns null');
      expect(captures, 0, reason: 'must not capture screen when presentation started during prepareScreenVision');
    } finally {
      if (!capabilityGate.isCompleted) capabilityGate.complete();
      observer.dispose();
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
      messenger.setMockMethodCallHandler(states, null);
    }
  });
}

class _StillClockAgent extends CompanionAgent {
  _StillClockAgent({super.ref}) : super(client: http.Client.new, mind: () => const CompanionMind.deepseek());

  @override
  int get screenElapsedMs => 0;
}

class _DelayedNotFoundConnection extends DshConnection {
  _DelayedNotFoundConnection(this._started, this._gate) : super(Uri.parse('http://127.0.0.1:1'));

  final Completer<void> _started;
  final Completer<void> _gate;

  @override
  Future<DshHttpResponse> get(
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Duration? timeout,
    bool followRedirects = true,
    int? maxResponseBytes,
  }) async {
    if (!_started.isCompleted) _started.complete();
    await _gate.future;
    return DshHttpResponse(404, 'text/plain', Uint8List(0));
  }
}
