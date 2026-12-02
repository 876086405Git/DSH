import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/phone/phone_skill_script_text.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final words = ScriptStepText(lookupL10n(const Locale('zh')), appLabels: {'com.example.map': '地图'});

  test('steps read as plain words, with parameters as slots', () {
    expect(words.describe({'do': 'open', 'app': 'com.example.map'}), ('打开地图', null));
    expect(words.describe({'do': 'open', 'app': 'com.example.other'}).$1, '打开com.example.other');
    expect(
      words.describe({
        'do': 'type',
        'on': {'text': '搜索', 'role': 'input'},
        'text': {'parameter': 'query'},
        'submit': true,
        'expect': {
          'exists': {'text': '综合', 'role': 'tab'},
        },
      }),
      ('在「搜索」输入〔query〕并提交', '应看到：出现「综合」'),
    );
    expect(words.describe({'do': 'type', 'text': '例会'}).$1, '输入「例会」');
    expect(
      words.describe({
        'do': 'tap',
        'on': {'text': '以后再说'},
        'optional': true,
      }).$1,
      '点「以后再说」（有就做）',
    );
    expect(
      words.describe({
        'do': 'tap',
        'on': {'role': 'button'},
        'long': true,
      }).$1,
      '长按按钮',
    );
    expect(words.describe({'do': 'scroll', 'dir': 'up'}).$1, '向上滑');
    expect(words.describe({'do': 'key', 'key': 'back'}).$1, '按返回键');
    expect(words.describe({'do': 'read'}).$1, '读一下屏幕');
  });

  test('targets keep their container and position', () {
    expect(
      words.target({
        'text': '路线',
        'in': {'text': '科技园店', 'view_id': 'com.example.map:id/row'},
      }),
      '「科技园店」里的「路线」',
    );
    expect(words.target({'desc': '关闭', 'role': 'button', 'index': 0}), '第 1 个「关闭」');
    expect(words.target({'view_id': 'com.example:id/x'}), '某个控件');
  });

  test('waits, collections and combined conditions', () {
    expect(
      words.describe({
        'do': 'wait',
        'until': {
          'gone': {'text': '加载中'},
        },
      }).$1,
      '等到「加载中」消失',
    );
    expect(
      words.describe({
        'do': 'collect',
        'on': {'role': 'list'},
        'until': '结束',
      }).$1,
      '采集列表里的内容，直到出现「结束」',
    );
    expect(
      words.describe({
        'do': 'collect',
        'on': {'role': 'list'},
        'max_pages': 3,
        'until': '  ',
      }).$1,
      '采集列表里的内容，最多翻 3 页',
    );
    expect(
      words.describe({
        'do': 'scroll',
        'dir': 'down',
        'on': {'role': 'list'},
      }).$1,
      '在列表里向下滑',
    );
    expect(
      words.condition({
        'all': [
          {
            'exists': {'text': '订单'},
          },
          {
            'any': [
              {
                'exists': {'text': '已支付'},
              },
              {'changed': true},
            ],
          },
        ],
      }),
      '出现「订单」且（出现「已支付」或界面变化）',
    );
    expect(
      words.condition({
        'any': [
          {
            'exists': {'text': '已保存'},
          },
          {'changed': true},
        ],
      }),
      '出现「已保存」或界面变化',
    );
    expect(
      words.condition({
        'all': [
          {'app': 'com.example.map'},
          {
            'text_equals': {
              'on': {'role': 'input'},
              'text': {'parameter': 'title'},
            },
          },
        ],
      }),
      '进入地图且输入框显示为〔title〕',
    );
  });
}
