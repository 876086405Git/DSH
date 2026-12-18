// An hour of work on two devices, as their Hosts would tell it.
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';

/// 2026-12-16 10:00 UTC, in milliseconds: the sample's present.
const hiveNow = 1797415200000;

int _ago(double minutes) => hiveNow - (minutes * 60000).round();

class _Room {
  _Room(
    String title,
    List<String> agents,
    double ago, {
    Set<String> onPhone = const {},
    bool each = false,
    Map<String, String> names = const {},
  }) {
    put(ago, {
      'by': 'you',
      'open': {'title': title, 'cwd': '/work/dsh-app', if (each) 'each': true},
    });
    for (final agent in agents) {
      put(ago, {
        'by': 'you',
        'seat': {
          'id': agent,
          'agent': agent,
          'node': onPhone.contains(agent) ? 'phone' : 'pc',
          'label': agent == 'acp:agy' ? 'Antigravity' : hiveAgentName(agent, agent),
          'name': ?names[agent],
        },
      });
    }
  }

  final log = RoomLog();
  final _rev = <String, String>{};
  var _clock = 0;

  String put(double ago, Map<String, Object?> body) {
    final id = '${++_clock}.pc.$_clock';
    log.know(
      RoomRecord.fromJson({
        'id': id,
        'at': [_clock, 'pc'],
        'time': _ago(ago),
        ...body,
      }, host: () => 'pc')!,
    );
    return id;
  }

  void say(double ago, String by, String text, {String? to, String? asks, String? answers}) => put(ago, {
    'by': by,
    'say': text,
    'to': [?to],
    if (asks ?? answers case final ask?) ...{'kind': asks == null ? 'answer' : 'ask', 'ask': ask},
  });

  void add(double ago, String by, String id, String title, List<String> steps, [List<String> needs = const []]) =>
      _rev[id] = put(ago, {
        'by': by,
        'add': {
          'id': id,
          'title': title,
          'steps': steps,
          'needs': needs,
          if (id == 't5') 'details': '写进 CHANGELOG.md 的 1.4.1 一节，两三句话，说清用户会感觉到什么。',
        },
      });

  void change(double ago, String by, String id, Map<String, Object?> change) =>
      _rev[id] = put(ago, {'by': by, 'task': id, 'on': _rev[id], 'change': change});
}

HiveHostView _view(
  String name,
  List<String> agents, {
  List<HiveSession> sessions = const [],
  Map<String, RoomLog> rooms = const {},
  List<HiveTalk> talk = const [],
}) => HiveHostView(
  id: name,
  name: name,
  agents: [for (final id in agents) (id: id, label: hiveAgentName(id, id == 'acp:agy' ? 'Antigravity' : id))],
  sessions: sessions,
  rooms: rooms,
  talk: talk,
);

HiveSession hiveSession(
  String key, {
  String? room,
  bool busy = false,
  bool waiting = false,
  HiveDoing? doing,
  int? still,
  List<HiveAsk> asks = const [],
  String? mode,
  bool syntheticBypass = false,
}) => (
  key: key,
  agent: key.split('/').first,
  label: key,
  title: null,
  cwd: '/work/dsh-app',
  busy: busy,
  waiting: waiting,
  room: room,
  seat: room == null ? null : key.split('/').first,
  doing: doing,
  still: still,
  asks: asks,
  mode: mode,
  syntheticBypass: syntheticBypass,
);

const _found =
    '找到了：连点两次会发出两个请求。\n\n'
    '- **复现**：慢网下连点「登录」，能看到两个一样的请求，间隔约 180 毫秒。\n'
    '- **原因**：`submit()` 等返回时没有挡住第二次点击，按钮只是变灰，点击照样进来。\n'
    '- **影响**：第二个请求会让第一个的登录状态失效，登录后马上被退出。\n'
    '- **建议**：进入 `submit()` 就记下正在提交，返回或出错时再放开。\n\n没有改任何代码。';

/// A room over both devices: DSH on the phone, the others on the computer, one of them silent.
List<HiveSource> hiveSampleAcross({bool away = false, HiveWatch? watch}) {
  final room = _Room('出差 App 上线', ['claude', 'codex', 'dsh'], 26, onPhone: {'dsh'});
  room
    ..say(26, 'you', '出差记账 App 今晚上线，帮我收尾')
    ..say(25, 'claude', '分成三件：电脑上改代码，手机上试装，最后写说明。')
    ..add(24.8, 'claude', 't1', '修导出报表', [])
    ..add(24.8, 'claude', 't2', '手机上试装', ['装上', '记一笔', '导出'])
    ..add(24.8, 'claude', 't3', '写上架说明', [], ['t1'])
    ..change(24, 'codex', 't1', {'state': 'doing', 'who': 'codex'})
    ..change(23, 'dsh', 't2', {'state': 'doing', 'who': 'dsh'})
    ..change(15, 'dsh', 't2', {'step': 1})
    ..say(14.6, 'dsh', '装好了，能记账；导出还是旧的，等你那边改完。', to: 'codex', asks: 'a3@phone')
    ..say(14, 'codex', '快了，改好就告诉你。', to: 'dsh', answers: 'a3@phone');
  const doing = (name: 'shell', args: {'command': 'npm run build'}, title: null);
  return [
    if (!away)
      HiveSource(
        host: HostRef.local,
        name: '这台手机',
        phone: true,
        watch: watch ?? HiveWatch(AgentChannel(() => throw const DshClosedException('a sample'))),
        view: _view(
          'phone',
          ['dsh'],
          sessions: [
            hiveSession(
              'dsh/1',
              room: 'r9',
              busy: true,
              doing: (name: 'read', args: {'file_path': 'a.csv'}, title: null),
            ),
          ],
          rooms: {'r9': room.log},
        ),
      ),
    HiveSource(
      host: const HostRef.ssh('pc'),
      name: '书房电脑',
      phone: false,
      watch: watch ?? HiveWatch(AgentChannel(() => throw const DshClosedException('a sample'))),
      view: _view(
        'pc',
        ['claude', 'codex', 'acp:agy'],
        sessions: [
          hiveSession('claude/1', room: 'r9'),
          hiveSession('codex/1', room: 'r9', busy: true, doing: doing, still: _ago(6.2)),
        ],
        rooms: {'r9': room.log},
        talk: [
          (
            time: _ago(40),
            from: 'claude/1',
            to: 'dsh/1@phone',
            kind: PeerMessageKind.ask,
            text: '手机上的系统版本是多少？',
            ask: 'a1@pc',
          ),
        ],
      ),
    ),
  ];
}

/// Everybody on the same question, one still at it; all have answered when [over].
List<HiveSource> hiveSampleEach({bool over = false}) {
  final room = _Room('错误处理有什么问题', ['claude', 'codex', 'dsh'], 4, each: true);
  room.say(4, 'you', '看一下这个项目的错误处理有什么问题，先不要改代码。');
  for (final agent in ['claude', 'codex', 'dsh']) {
    room
      ..add(3.9, 'you', 'e-$agent', agent, [])
      ..change(3.9, 'you', 'e-$agent', {'state': 'doing', 'who': agent});
  }
  room
    ..change(2.2, 'claude', 'e-claude', {
      'state': 'done',
      'result': '接口层把失败原因丢了，登录页又把错误吞掉。\n\n依据：`api.js` 只抛 `HTTP 401`，响应里的说明没带出来；`login.js` 用 `String(error)` 直接显示给用户。',
    })
    ..change(1.4, 'codex', 'e-codex', {
      'state': 'done',
      'result': '同一类失败在三个地方长得不一样。\n\n依据：超时是 `DOMException`，断网是 `TypeError`，其余是普通 `Error`。',
    });
  if (over) {
    room
      ..change(0.8, 'dsh', 'e-dsh', {'state': 'done', 'result': '连点两次会发两个请求，后到的会盖掉先到的结果。'})
      ..say(0.2, 'claude', '先统一错误类型，再修连点，最后改提示文案。\n\n三家都认为错误信息在接口层丢了；只有 DSH 看到了连点，我核对过，确实会发生。', to: 'you');
  }
  HiveSession at(String agent, {bool busy = false}) => hiveSession(
    '$agent/1',
    room: 'r7',
    busy: busy,
    doing: busy ? (name: 'read', args: {'file_path': 'src/order.js'}, title: null) : null,
  );
  return [
    HiveSource(host: HostRef.local, name: '这台手机', phone: true, view: _view('phone', ['dsh'])),
    HiveSource(
      host: const HostRef.ssh('pc'),
      name: '书房电脑',
      phone: false,
      watch: HiveWatch(AgentChannel(() => throw const DshClosedException('a sample'))),
      view: _view(
        'pc',
        ['claude', 'codex', 'dsh'],
        sessions: [
          at('claude'),
          at('codex'),
          at('dsh', busy: !over),
        ],
        rooms: {'r7': room.log},
      ),
    ),
  ];
}

/// What the hive page is drawn from.
/// What Claude waits to be allowed, when [hiveSample] is [asking].
const HiveAsk hiveSampleAsk = (
  id: 'p1',
  kind: 'permission',
  title: '运行命令',
  text: 'flutter test test/auth/login_controller_test.dart',
  options: [
    (id: 'a', label: 'Allow', kind: 'allow-once'),
    (id: 'b', label: 'Always allow', kind: 'allow-always'),
    (id: 'c', label: 'Reject', kind: 'reject-once'),
  ],
  free: false,
);

/// [named]: the members of 登录重构 have names of their own, as a Host that gives them tells it.
List<HiveSource> hiveSample({bool quiet = false, int more = 0, bool asking = false, bool named = false}) {
  final login = _Room(
    '登录重构',
    ['claude', 'codex', 'dsh'],
    57,
    names: named ? const {'claude': '洋槐', 'codex': '椴树', 'dsh': '枇杷'} : const {},
  );
  login
    ..say(57, 'you', '登录重做一下，重点是别重复提交')
    ..say(55.6, 'claude', '看完了，分成五件事，谁有空谁认领。')
    ..add(55.5, 'claude', 't1', '找出重复提交', ['读登录代码', '找调用它的地方', '复现一次'])
    ..add(55.5, 'claude', 't2', '给提交按钮上锁', ['加锁', '出错时解开'], ['t1'])
    ..add(55.5, 'claude', 't3', '补登录测试', ['搭好测试', '测连点', '测超时', '测出错重试', '全部跑一遍'])
    ..add(55.5, 'claude', 't4', '改接口超时', ['改超时', '加重试提示', '试一次'])
    ..add(55.5, 'claude', 't5', '写更新说明', ['写草稿', '定稿'])
    ..change(54, 'codex', 't1', {'state': 'doing', 'who': 'codex'})
    ..change(53, 'dsh', 't4', {'state': 'doing', 'who': 'dsh'})
    ..say(46, 'codex', '只看 lib/auth 就够吗？', to: 'claude', asks: 'a1')
    ..say(45.4, 'claude', '够，别的地方没调用它。', to: 'codex', answers: 'a1')
    ..change(40, 'codex', 't1', {
      'state': 'done',
      'step': 3,
      'result': '连点两次会发出两个请求',
      'made': [
        {'path': 'notes/duplicate-submit.md', 'size': 2140, 'host': 'pc'},
        {'path': 'lib/auth/submit.dart', 'size': 5310, 'host': 'pc'},
        {'path': 'test/submit_twice_test.dart', 'size': 1890, 'host': 'pc'},
        {'path': 'notes/trace.png', 'size': 48200, 'host': 'pc'},
      ],
    })
    ..say(39.6, 'codex', _found)
    ..change(38, 'claude', 't2', {'state': 'doing', 'who': 'claude'})
    ..change(21, 'claude', 't2', {
      'state': 'done',
      'step': 2,
      'result': '锁好了，出错也会解开。',
      'made': [
        {'path': 'lib/auth/submit_button.dart', 'size': 3020, 'host': 'elsewhere'},
      ],
    })
    ..say(20.8, 'claude', '锁好了，出错也会解开。')
    ..change(19, 'codex', 't3', {'state': 'doing', 'who': 'codex'})
    ..say(12, 'dsh', '超时从 60 秒改成 15 秒，测试要跟着改。', to: 'codex', asks: 'a2')
    ..say(11.4, 'codex', '好，我这边一起改。', to: 'dsh', answers: 'a2')
    ..change(9, 'codex', 't3', {'step': 2})
    ..change(1, 'codex', 't3', {'step': 3});
  if (more > 0) login.say(0, 'claude', '我看过了，这样改没问题。');
  if (more > 2) login.put(0, {'by': 'codex', 'trouble': '额度用完了'});
  if (more > 1) login.change(0, 'dsh', 't4', {'state': 'done', 'step': 3, 'result': '失败会提示重试'});
  final ship = _Room('发版检查', ['dsh', 'acp:agy'], 35);
  ship
    ..say(35, 'you', '今晚想发版，帮我过一遍')
    ..add(34.4, 'dsh', 'r1', '查安装包大小', ['打包', '和上一版比'])
    ..add(34.4, 'dsh', 'r2', '选签名密钥', [])
    ..change(33, 'acp:agy', 'r1', {'state': 'doing', 'who': 'acp:agy'})
    ..change(24, 'acp:agy', 'r1', {'state': 'done', 'step': 2, 'result': '小了 1.2 MB'})
    ..say(23.8, 'acp:agy', '安装包小了 1.2 MB，没有异常。')
    ..change(6, 'dsh', 'r2', {'state': 'doing', 'who': 'dsh'})
    ..change(5.8, 'dsh', 'r2', {
      'state': 'need',
      'question': '这次用哪一把签名密钥？',
      'options': ['正式密钥', '测试密钥'],
    });
  return [
    HiveSource(host: HostRef.local, name: '这台手机', phone: true, view: _view('phone', ['dsh'])),
    HiveSource(
      host: const HostRef.ssh('pc'),
      name: '书房电脑',
      phone: false,
      // Never started: it only lets the pages offer to speak.
      watch: HiveWatch(AgentChannel(() => throw const DshClosedException('a sample'))),
      view: quiet
          ? _view('pc', ['dsh', 'claude', 'codex'])
          : _view(
              'pc',
              ['claude', 'codex', 'dsh', 'acp:agy'],
              sessions: [
                hiveSession(
                  'claude/1',
                  room: 'r1',
                  waiting: more > 3 || asking,
                  asks: asking ? const [hiveSampleAsk] : const [],
                ),
                hiveSession(
                  'codex/1',
                  room: 'r1',
                  busy: true,
                  doing: (name: 'Edit', args: {'file_path': '/work/dsh-app/test/login_test.dart'}, title: null),
                ),
                hiveSession(
                  'dsh/1',
                  room: 'r1',
                  busy: true,
                  doing: more > 0
                      ? (name: 'bash', args: {'command': 'flutter test test/api_test.dart'}, title: null)
                      : (name: 'read', args: {'file_path': 'lib/api.dart'}, title: null),
                ),
                hiveSession('dsh/2', room: 'r2', waiting: true),
                hiveSession('acp:agy/1', room: 'r2'),
              ],
              rooms: {'r1': login.log, 'r2': ship.log},
              talk: [
                (
                  time: _ago(0.05),
                  from: 'codex/1',
                  to: 'claude/1',
                  kind: PeerMessageKind.ask,
                  text: '锁放在 submit 里，还是放在按钮上？',
                  ask: 'a9',
                ),
              ],
            ),
    ),
  ];
}

/// [hiveSample] on Hosts that take pictures and files with what is said.
List<HiveSource> hiveSampleFiles() => [
  for (final source in hiveSample())
    HiveSource(
      host: source.host,
      name: source.name,
      phone: source.phone,
      client: source.client,
      watch: source.watch,
      view: HiveHostView(
        id: source.view.id,
        name: source.view.name,
        agents: source.view.agents,
        sessions: source.view.sessions,
        rooms: source.view.rooms,
        talk: source.view.talk,
        attachments: (maxFiles: 6, maxFileBytes: 2 << 20, maxMessageBytes: 5 << 19),
      ),
    ),
];
