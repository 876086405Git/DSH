import 'package:dsh_app/companion/social/social_public_text.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('public text preserves single word slashes and rejects redacted path shapes', () {
    final samples = {
      for (final text in [
        '热茶/冷茶',
        '盐/糖各一撮',
        '公里/小时',
        '元/杯',
        '十二月/九日',
        'café/thé',
        'e\u0301/a',
        'お茶/水',
        for (final separator in ['；', '？', '！', '、', ' ']) '热茶/冷茶$separator晴天/雨天',
        'tea/coffee',
        '2026/12/09',
        'https://example.org/a',
        '文件在/secret.txt',
        '看/账本',
        '看/home。',
        '看/tmp。',
      ])
        text: text,
      for (final path in [
        '/home/Fern/report.md',
        '/tmp/tea.txt',
        '/账本/备忘.txt',
        r'C:\Notes\tea.txt',
        r'\\host\share\tea.txt',
        '~/Notes/tea.txt',
        './Notes/tea.txt',
        '../Notes/tea.txt',
        'file:///leaf/tea.txt',
      ])
        '文件在$path': '文件在•••',
      '看 /secret.txt': '看 •••',
      '路径：/备忘': '路径：•••',
      '热茶 /冷茶': '热茶 •••',
      '红/蓝/绿': '红•••',
      '热茶/冷茶;晴天/雨天': '热茶•••',
      '热茶/冷茶,晴天/雨天': '热茶•••',
    };
    final rejected = throwsA(
      isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.privateText),
    );
    for (final entry in samples.entries) {
      expect(socialPublicText(entry.key), entry.value, reason: entry.key);
      expect(
        () => requirePublicText([entry.key]),
        entry.key == entry.value ? returnsNormally : rejected,
        reason: entry.key,
      );
    }
  });
}
