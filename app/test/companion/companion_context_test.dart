import 'package:dsh_app/companion/companion_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('assist page text is a separate block for the submitted turn', () {
    const history = [(role: 'assistant', text: 'Hello'), (role: 'user', text: 'When does this train arrive?')];
    final messages = companionRequestMessages(history, assistantPage: 'Train arrives at 9:30');
    expect(messages.first['content'], 'Hello');
    final blocks = messages.last['content'] as List<Map<String, Object?>>;
    expect(blocks.first['text'], 'When does this train arrive?');
    expect(blocks.last['text'], contains('"Train arrives at 9:30"'));
    expect(companionRequestMessages(history).last['content'], 'When does this train arrive?');
  });

  test('a full backlog keeps the newest eight, oldest first', () {
    final now = DateTime.utc(2026, 11, 8, 12);
    final events = [
      for (var i = 0; i < 10; i++)
        CompanionContextEvent(
          id: 'e$i',
          kind: 'pet',
          at: now.subtract(Duration(minutes: 10 - i)),
          detail: 'touch $i',
        ),
    ];
    final kept = companionRecentEvents(events, now: now);
    expect(kept.map((e) => e.id), ['e2', 'e3', 'e4', 'e5', 'e6', 'e7', 'e8', 'e9']);
  });

  test('the observation and the quoted aside each end at a whole visible character', () {
    final oversized = 'e${'\u0301' * 20}';
    expect(companionScreenNote('一起走', saw: oversized), companionScreenNote('一起走'));
    for (final observed in [false, true]) {
      for (final glyph in ['🇲🇽', '👍🏾', 'e\u0301', '👩‍👩‍👧‍👦']) {
        for (final remaining in [glyph.runes.length - 1, glyph.runes.length]) {
          final detail = '${'蓝' * (20 - remaining)}$glyph门';
          final seen = '${'蓝' * (20 - remaining)}${remaining == glyph.runes.length ? glyph : ''}';
          final opening = '你看着对方的屏幕${observed ? '（看到：$seen）' : ''}主动说了：「';
          final prefix = '灯' * (158 - opening.runes.length - remaining);
          final line = '$prefix$glyph再往前走。';
          final retained = remaining == glyph.runes.length ? glyph : '';
          final note = companionScreenNote(line, saw: observed ? detail : null);
          expect(note, '$opening$prefix$retained…」');
          expect(note.runes.length, lessThanOrEqualTo(160));
        }
      }
    }
  });

  test('her line about the screen is a valid event, on one line and within bounds', () {
    final now = DateTime.utc(2026, 11, 8, 12);
    final note = companionScreenNote('又在刷\n短视频\t呀', app: 'tv.danmaku.bili', scene: 'video');
    expect(note, '你看着对方的屏幕（tv.danmaku.bili，video）主动说了：「又在刷 短视频 呀」');
    expect(companionScreenNote('早点睡'), '你看着对方的屏幕主动说了：「早点睡」');
    final long = companionScreenNote('话' * 400, app: 'example.app');
    expect(long.runes, hasLength(160));
    expect(long, endsWith('…」'));
    // Where she said it gives way before any of her words do.
    final words = '话' * 140;
    expect(
      companionScreenNote(words, app: 'com.example.a.long.package.name', scene: 'reading'),
      '你看着对方的屏幕主动说了：「$words」',
    );
    for (final detail in [note, long]) {
      expect(CompanionContextEvent(id: 's', kind: 'screen', at: now, detail: detail).toJson()['detail'], detail);
    }
  });
}
