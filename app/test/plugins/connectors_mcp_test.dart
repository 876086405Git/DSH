// 连接器与 MCP: the Connectors bundle is switched on by the first change, the
// form sends the whole draft with the revision it was made on (and stops when
// its server changed elsewhere), a stored secret stays a reference, rows
// switch and delete by id, the import sends each pick's id and digest, the
// official connectors install at the Host's own version and switch here, and
// an account signs in where it belongs (its connector's sheet, its server's
// page), with the connector's own prompt once it is switched on. Servers in
// the Host's own settings are written whole through the engine settings,
// tool loading, timeouts and reconnecting included.

import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/ui/plugins/connectors_page.dart';
import 'package:dsh_app/ui/plugins/mcp/mcp_advanced_fields.dart';
import 'package:dsh_app/ui/plugins/mcp/mcp_server_advanced_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'support/fake_plugin_host.dart';

class _Host extends FakePluginCarrier {
  final streams = _Streams();

  /// Whether the Connectors bundle (and its service) is on.
  bool enabled = true;
  String revision = 'r1';
  List<Object?> rows = [];
  List<Object?> running = [];

  /// Bundles besides the Connectors bundle itself.
  List<Object?> bundles = [];
  List<Object?> accounts = [];

  /// `mcp-manager.servers` as the profile holds it; null for a Host without.
  Map<String, Object?>? hosted;
  int settingsRevision = 1;

  Map<String, Object?> managerView() => {
    'ns': 'mcp-manager',
    'schema': {
      'type': 'object',
      'dict': {
        'servers': {'type': 'dict', 'inner': {'type': 'any'}},
      },
    },
    'value': {'servers': hosted},
    'base': {'servers': <String, Object?>{}},
    'user': {'servers': hosted},
    'revision': settingsRevision,
  };

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => streams..host = this;
}

class _Streams extends FakeMuxLink {
  late _Host host;
  late DshMuxFrameHandler _frame;
  String? _servers;
  String? _accounts;

  /// The list as another client left it.
  void pushServers() =>
      _item(_servers!, {'available': true, 'revision': host.revision, 'servers': host.rows});

  void pushAccounts() => _item(_accounts!, {'accounts': host.accounts});

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    _frame = onFrame;
    super.start(onFrame: onFrame, onLost: onLost);
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    super.open(streamId, endpoint, payload);
    scheduleMicrotask(() {
      switch (endpoint) {
        case 'connectors/watchServers' when !host.enabled:
          _frame({
            'type': 'error',
            'streamId': streamId,
            'error': {
              'code': 'gateway/invocation-unavailable',
              'message': 'absent',
              'details': {'endpoint': endpoint},
            },
          });
        case 'connectors/watchServers':
          _servers = streamId;
          _item(streamId, {'available': true, 'revision': host.revision, 'servers': host.rows});
        case 'mcpManager/watch':
          _item(streamId, host.running);
        case 'connectorAccounts/watch':
          _accounts = streamId;
          _item(streamId, {'accounts': host.accounts});
      }
    });
  }

  void _item(String id, Object? value) => _frame({'type': 'item', 'streamId': id, 'value': value});
}

const _docs = {
  'id': 'mcp-server-docs',
  'name': 'docs',
  'inherited': false,
  'state': 'on',
  'raw': {
    'serverName': 'docs',
    'transport': 'streamable-http',
    'url': 'https://mcp.example.com/v1',
    'headers': {'Authorization': r'Bearer ${credential:MCP_DOCS_TOKEN}'},
  },
};

/// An account as a connector registers it: disconnected, with 连接 and the
/// prompt shown once its plugin is switched on.
Map<String, Object?> _account(String key, {String? package, String title = '飞书账号'}) => {
  'key': key,
  'packageName': ?package,
  'copy': {
    'title': {'en': title, 'zh': title},
    'hint': {'en': 'Shared with the CLI', 'zh': '与终端里的 CLI 共用'},
    'activation': {
      'title': {'en': 'Connect', 'zh': '连接你的账号'},
      'body': {'en': 'Connect to use it', 'zh': '连接后就能在对话里用'},
      'connect': {'en': 'Connect', 'zh': '去连接'},
    },
  },
  'display': {
    'phase': 'disconnected',
    'status': {'en': 'Not connected', 'zh': '未连接'},
    'buttons': [
      {
        'label': {'en': 'Connect', 'zh': '连接账号'},
        'variant': 'primary',
        'command': {'kind': 'start', 'operation': 'connect'},
      },
      {
        'label': {'en': 'Open', 'zh': '打开插件页'},
        'command': {'kind': 'open'},
      },
    ],
    'notes': [],
    'connect': {'kind': 'start', 'operation': 'connect'},
  },
};

void main() {
  setUpAll(loadTestFonts);
  late _Host host;
  late DshClient client;

  setUp(() {
    host = _Host();
    client = DshClient.withCarrier(host);
    // As rc.2 lists it: carried by the installation, not a profile dependency.
    host.handlers['pluginManager/listBundles'] = (_) => [
      bundleJson(
        connectorsBundle,
        version: '0.3.0-rc.2',
        installed: false,
        enabled: host.enabled,
        official: true,
        optional: true,
        removable: false,
        availability: 'installation',
      ),
      ...host.bundles,
    ];
    host.handlers['pluginManager/setBundleEnabled'] = (args) {
      if (args['name'] == connectorsBundle) host.enabled = args['enabled'] == true;
      return {'application': 'applied', 'changed': true};
    };
    host.handlers['connectors/saveServer'] = (_) => null;
    host.handlers['connectors/setServerEnabled'] = (_) => null;
    host.handlers['connectors/removeServer'] = (_) => null;
    host.handlers['connectorAccounts/start'] = (_) => 'op-1';
    host.handlers['settings/describe'] = (_) => {
      'namespaces': [if (host.hosted != null) host.managerView()],
    };
    host.handlers['settings/mutate'] = (args) {
      final servers = {...?host.hosted};
      for (final op in (args['ops']! as List).cast<Map<String, Object?>>()) {
        final path = (op['path']! as List).cast<String>();
        if (path.length == 2 && op['op'] == 'set') servers[path[1]] = op['value'];
        if (path.length == 2 && op['op'] == 'unset') servers.remove(path[1]);
        if (path.length == 3) servers[path[1]] = {...(servers[path[1]]! as Map), path[2]: op['value']};
      }
      host.hosted = servers;
      host.settingsRevision++;
      return host.managerView();
    };
  });
  tearDown(() => client.close());

  Future<void> show(WidgetTester tester, {List<Override> overrides = const []}) async {
    usePhoneView(tester);
    await client.mux.ready();
    await tester.pumpWidget(
      testApp(const ConnectorsPage(), overrides: [...pluginOverrides(fakeHost(client)), ...overrides]),
    );
    await pumpFrames(tester);
  }

  Future<void> tapShown(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await pumpFrames(tester, 2);
    await tester.tap(finder);
    await pumpFrames(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpFrames(tester, 2);
  }

  testWidgets('adding a local command switches the bundle on, then saves the whole draft', (tester) async {
    host.enabled = false;
    await show(tester);
    await tapShown(tester, find.text('添加 MCP 服务器'));
    expect(host.argsOf('pluginManager/setBundleEnabled').single, {'name': connectorsBundle, 'enabled': true});
    expect(find.text('名称保存后不能改'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('mcp-name')), 'docs');
    await tester.tap(find.text('本地命令'));
    await pumpFrames(tester);
    expect(find.text('命令以你的权限在主机上运行，不在沙箱里'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('mcp-command')), 'npx');
    for (final (index, arg) in ['-y', '@acme/docs-mcp'].indexed) {
      await tapShown(tester, find.text('添加参数'));
      await tester.enterText(find.byKey(ValueKey('mcp-arg-$index')), arg);
    }
    await tapShown(tester, find.text('添加环境变量'));
    await tester.enterText(find.byKey(const ValueKey('mcp-env-key-0')), 'API_KEY');
    await tester.enterText(find.byKey(const ValueKey('mcp-env-value-0')), 'fixture-key');
    await tapShown(tester, find.text('添加环境变量'));
    await tester.enterText(find.byKey(const ValueKey('mcp-env-key-1')), 'REGION');
    await tester.enterText(find.byKey(const ValueKey('mcp-env-value-1')), 'cn');
    await pumpFrames(tester);
    await tester.tap(find.text('保存'));
    await pumpFrames(tester);

    expect(host.argsOf('connectors/saveServer').single, {
      'draft': {
        'name': 'docs',
        'transport': 'stdio',
        'url': '',
        'headers': [],
        'command': 'npx',
        'args': ['-y', '@acme/docs-mcp'],
        // A secret-looking name starts out a secret; the rest stay plain.
        'env': [
          {'key': 'API_KEY', 'value': 'fixture-key', 'secret': true},
          {'key': 'REGION', 'value': 'cn', 'secret': false},
        ],
        'cwd': '',
        'auth': 'none',
        'token': '',
        'clientId': '',
        'scope': '',
      },
      'revision': 'r1',
    });
    expect(find.text('添加 MCP 服务器'), findsOneWidget);
    await close(tester);
  });

  testWidgets('rows switch by id; an edit keeps the stored token by reference; a conflict says so', (tester) async {
    host.rows = [
      _docs,
      {'id': 'odd', 'name': 'odd', 'inherited': true, 'state': 'off'},
    ];
    host.running = [
      {
        'name': 'docs',
        'configured': true,
        'status': {'state': 'connected', 'toolCount': 2},
      },
      {
        'name': 'feishu',
        'configured': true,
        'status': {'state': 'connected'},
      },
    ];
    var saves = 0;
    host.handlers['connectors/saveServer'] = (_) {
      if (saves++ == 0) throw const DshRemoteException('connectors/conflict', 'changed', {'server': 'docs'});
      return null;
    };
    await show(tester);
    expect(find.text('已连接 · 2 个工具 · mcp.example.com'), findsOneWidget);
    expect(find.text('已关闭 · 无法识别的配置，只能在主机上改'), findsOneWidget);
    // A connector's server has no row of its own: status and the menu only.
    expect(find.text('feishu'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2));
    expect(tester.widget<Switch>(find.byType(Switch).last).onChanged, isNull);

    await tester.tap(find.byType(Switch).first);
    await pumpFrames(tester);
    expect(host.argsOf('connectors/setServerEnabled').single, {
      'id': 'mcp-server-docs',
      'enabled': false,
      'revision': 'r1',
    });

    await tester.tap(find.text('docs'));
    await pumpFrames(tester);
    expect(find.text('名称保存后不能改'), findsOneWidget);
    expect(find.text('已保存，留空就不变'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await pumpFrames(tester);
    expect(find.text('服务器列表刚变过，请再试一次'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await pumpFrames(tester);
    final save = host.argsOf('connectors/saveServer').last;
    expect(save['id'], 'mcp-server-docs');
    expect(save['draft'], containsPair('tokenRef', 'MCP_DOCS_TOKEN'));
    expect(save['draft'], containsPair('token', ''));
    expect(save['draft'], containsPair('auth', 'token'));
    expect(save['draft'], containsPair('headers', []));
    expect(find.text('添加 MCP 服务器'), findsOneWidget);
    await close(tester);
  });

  testWidgets('deleting asks first and names the row by id', (tester) async {
    host.rows = [_docs];
    await show(tester);
    await tester.tap(find.text('docs'));
    await pumpFrames(tester);
    await tapShown(tester, find.text('删除服务器'));
    expect(find.text('删除「docs」？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await pumpFrames(tester);
    expect(host.argsOf('connectors/removeServer').single, {'id': 'mcp-server-docs', 'revision': 'r1'});
    await close(tester);
  });

  testWidgets('import opens on the file with servers and sends each pick with its digest', (tester) async {
    host.handlers['connectors/scanImports'] = (_) => [
      {'kind': 'codex', 'path': '/home/me/.codex/config.toml', 'state': 'missing'},
      {
        'kind': 'claude-code',
        'path': '/home/me/.claude.json',
        'state': 'read',
        'servers': [
          {'id': 'docs-id', 'digest': 'd1', 'name': 'docs', 'disabled': false},
          {
            'id': 'local-id',
            'digest': 'd2',
            'name': 'local',
            'project': '/work/app',
            'command': 'node server.mjs',
            'disabled': false,
          },
          {
            'id': 'sse-id',
            'digest': 'd3',
            'name': 'stream',
            'disabled': false,
            'blocked': {'kind': 'transport', 'detail': 'sse'},
          },
        ],
      },
    ];
    host.handlers['connectors/importServers'] = (args) => [
      for (final pick in (args['picks']! as List).cast<Map<String, Object?>>()) {'id': pick['id'], 'status': 'imported'},
    ];
    await show(tester);
    await tester.tap(find.text('从 Codex / Claude Code 导入'));
    await pumpFrames(tester);
    // Local-scope servers start unpicked; blocked ones say why.
    expect(find.text('导入 1 个'), findsOneWidget);
    expect(find.text('仅项目 app'), findsOneWidget);
    expect(find.text('node server.mjs'), findsOneWidget);
    expect(find.text('不支持 sse 连接方式'), findsOneWidget);
    await tester.tap(find.text('local'));
    await pumpFrames(tester);
    await tester.tap(find.text('导入 2 个'));
    await pumpFrames(tester);
    expect(host.argsOf('connectors/importServers').single, {
      'picks': [
        {'id': 'docs-id', 'digest': 'd1'},
        {'id': 'local-id', 'digest': 'd2'},
      ],
    });
    expect(find.text('导入了 2 个服务器'), findsOneWidget);
    expect(find.text('导入 MCP 服务器'), findsNothing);
    await close(tester);
  });

  testWidgets('a form open while its server changed elsewhere does not put the old values back', (tester) async {
    host.rows = [_docs];
    host.handlers['connectors/saveServer'] = (_) => null;
    await show(tester);
    await tapShown(tester, find.text('docs'));
    host
      ..revision = 'r2'
      ..rows = [
        {
          ..._docs,
          'raw': {...(_docs['raw']! as Map<String, Object?>), 'url': 'https://mcp.example.com/v2'},
        },
      ];
    host.streams.pushServers();
    await pumpFrames(tester);
    await tester.tap(find.text('保存'));
    await pumpFrames(tester);
    expect(find.text('这个服务器刚在别处改过，关掉重新打开再改'), findsOneWidget);
    expect(host.argsOf('connectors/saveServer'), isEmpty);
    await close(tester);
  });

  testWidgets('official connectors install at the Host version and switch as bundles', (tester) async {
    host.bundles = [
      bundleJson('@deepseek-ai/dsh-feishu', version: '0.3.0-rc.2', official: true, title: {'zh': '飞书'}),
    ];
    host.handlers['pluginManager/installBundle'] = (_) => installResult(target: '@deepseek-ai/dsh-dingtalk');
    await show(tester);
    await tester.scrollUntilVisible(find.text('官方连接器'), 200);
    await pumpFrames(tester);
    final feishu = find.byKey(const ValueKey('connector-feishu'));
    final dingtalk = find.byKey(const ValueKey('connector-dingtalk'));
    expect(find.descendant(of: feishu, matching: find.byType(Switch)), findsOneWidget);
    await tapShown(tester, find.descendant(of: feishu, matching: find.byType(Switch)));
    expect(host.argsOf('pluginManager/setBundleEnabled').last, {'name': '@deepseek-ai/dsh-feishu', 'enabled': false});

    await tapShown(tester, find.descendant(of: dingtalk, matching: find.text('安装')));
    await pumpFrames(tester, 4);
    expect(host.argsOf('pluginManager/installBundle').single['spec'], '@deepseek-ai/dsh-dingtalk@0.3.0-rc.2');
    await close(tester);
  });

  testWidgets("a connector's account signs in on its sheet, not under 账号", (tester) async {
    host.bundles = [bundleJson('@deepseek-ai/dsh-feishu', version: '0.3.0-rc.2', title: {'zh': '飞书'})];
    host.accounts = [
      _account('@deepseek-ai/dsh-feishu', package: '@deepseek-ai/dsh-feishu'),
      _account('mcp:docs', title: 'docs'),
    ];
    await show(tester);
    expect(find.byKey(const ValueKey('account-mcp:docs')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-@deepseek-ai/dsh-feishu')), findsNothing);
    // Its row says how the account stands; no way out to the web version.
    final feishu = find.byKey(const ValueKey('connector-feishu'));
    await tester.scrollUntilVisible(feishu, 200);
    expect(find.descendant(of: feishu, matching: find.text('未连接')), findsOneWidget);
    expect(find.textContaining('网页版'), findsNothing);

    await tapShown(tester, find.descendant(of: feishu, matching: find.text('飞书')));
    final account = find.byKey(const ValueKey('account-@deepseek-ai/dsh-feishu'));
    expect(account, findsOneWidget);
    expect(find.descendant(of: account, matching: find.text('与终端里的 CLI 共用')), findsOneWidget);
    // Already on its page: no 打开.
    expect(find.descendant(of: account, matching: find.text('打开插件页')), findsNothing);
    await tapShown(tester, find.descendant(of: account, matching: find.text('连接账号')));
    expect(host.argsOf('connectorAccounts/start').single, {'key': '@deepseek-ai/dsh-feishu', 'operation': 'connect'});
    await close(tester);
  });

  testWidgets("switched on, a connector offers its account's own prompt", (tester) async {
    host.handlers['pluginManager/installBundle'] = (_) {
      host.bundles = [bundleJson('@deepseek-ai/dsh-dingtalk', version: '0.3.0-rc.2', title: {'zh': '钉钉'})];
      host.accounts = [_account('dingtalk', package: '@deepseek-ai/dsh-dingtalk', title: '钉钉账号')];
      scheduleMicrotask(host.streams.pushAccounts);
      return installResult(target: '@deepseek-ai/dsh-dingtalk');
    };
    await show(tester);
    final dingtalk = find.byKey(const ValueKey('connector-dingtalk'));
    await tester.scrollUntilVisible(dingtalk, 200);
    await tapShown(tester, find.descendant(of: dingtalk, matching: find.text('安装')));
    await pumpFrames(tester, 6);
    expect(find.text('连接你的账号'), findsOneWidget);
    final launched = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        launched.add((call.arguments as Map)['url']);
        return true;
      },
    );
    await tester.tap(find.text('去连接'));
    await pumpFrames(tester);
    expect(host.argsOf('connectorAccounts/start').single, {'key': 'dingtalk', 'operation': 'connect'});
    // The sign-in page comes after the prompt is gone, with no account on
    // screen: it still opens, once.
    host.accounts = [
      {
        ..._account('dingtalk', package: '@deepseek-ai/dsh-dingtalk', title: '钉钉账号'),
        'operation': {'id': 'op-1', 'authorizationUrl': 'https://auth.example.com/dingtalk'},
      },
    ];
    host.streams.pushAccounts();
    await pumpFrames(tester);
    host.streams.pushAccounts();
    await pumpFrames(tester);
    expect(launched, ['https://auth.example.com/dingtalk']);
    await close(tester);
  });

  testWidgets("an OAuth server's page signs in to its grant", (tester) async {
    host.rows = [
      {
        ..._docs,
        'raw': {
          'serverName': 'docs',
          'transport': 'streamable-http',
          'url': 'https://mcp.example.com/v1',
          'headers': <String, Object?>{},
          'oauth': {'credentialKey': 'mcp-client/docs'},
        },
      },
    ];
    host.accounts = [_account('mcp:docs', title: 'docs')];
    await show(tester);
    await tapShown(tester, find.text('docs').first);
    await tester.scrollUntilVisible(find.text('连接账号'), 200);
    await tapShown(tester, find.text('连接账号'));
    expect(host.argsOf('connectorAccounts/start').single, {'key': 'mcp:docs', 'operation': 'connect'});
    await close(tester);
  });

  testWidgets("a server in the Host's settings saves whole, with how its tools load", (tester) async {
    host.hosted = {
      'hosted': {'transport': 'streamable-http', 'url': 'https://mcp.example.com/v1', 'headers': <String, Object?>{}},
    };
    await show(tester);
    final row = find.byKey(const ValueKey('mcp-host-hosted'));
    expect(row, findsOneWidget);
    await tapShown(tester, find.descendant(of: row, matching: find.text('hosted')));
    await tapShown(tester, find.text('用到时再加载'));
    final toolCall = find.widgetWithText(TextField, '60');
    await tester.ensureVisible(toolCall);
    await tester.enterText(toolCall, '90');
    final attempts = find.widgetWithText(TextField, '10');
    await tester.ensureVisible(attempts);
    await tester.enterText(attempts, '3');
    await tester.tap(find.byKey(const ValueKey('mcp-host-save')));
    await pumpFrames(tester);
    expect(host.argsOf('settings/mutate').single['ops'], [
      {
        'op': 'set',
        'path': ['servers', 'hosted'],
        'value': {
          'transport': 'streamable-http',
          'url': 'https://mcp.example.com/v1',
          'headers': <String, Object?>{},
          'enabled': true,
          'toolLoading': 'on-demand',
          'toolCallTimeoutMs': 90000,
          'reconnect': {'enabled': true, 'maxAttempts': 3},
        },
      },
    ]);
    await close(tester);
  });

  testWidgets("one is added to the Host's settings, switched, and the Host's refusal shown", (tester) async {
    host.hosted = {};
    await show(tester);
    await tapShown(tester, find.text('添加到主机设置'));
    await tester.enterText(find.byKey(const ValueKey('mcp-host-name')), 'local-tools');
    await tester.tap(find.text('本地命令'));
    await pumpFrames(tester);
    await tester.enterText(find.byKey(const ValueKey('mcp-host-command')), 'npx');
    await tester.tap(find.byKey(const ValueKey('mcp-host-save')));
    await pumpFrames(tester);
    final added = host.argsOf('settings/mutate').single['ops']! as List;
    expect((added.single as Map)['path'], ['servers', 'local-tools']);
    expect((added.single as Map)['value'], {
      'transport': 'stdio',
      'enabled': true,
      'command': 'npx',
      'args': <Object?>[],
      'env': <String, Object?>{},
      'toolLoading': 'eager',
      'reconnect': {'enabled': true},
    });

    final row = find.byKey(const ValueKey('mcp-host-local-tools'));
    await tapShown(tester, find.descendant(of: row, matching: find.byType(Switch)));
    expect(host.argsOf('settings/mutate').last['ops'], [
      {
        'op': 'set',
        'path': ['servers', 'local-tools', 'enabled'],
        'value': false,
      },
    ]);

    host.handlers['settings/mutate'] = (_) =>
        throw const DshRemoteException('settings/rejected', r'$.servers.local-tools.command expected a string');
    await tapShown(tester, find.descendant(of: row, matching: find.text('local-tools')));
    await tester.tap(find.byKey(const ValueKey('mcp-host-save')));
    await pumpFrames(tester);
    expect(find.text('值不合法'), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp-host-save')), findsOneWidget);
    await close(tester);
  });

  testWidgets('an edit keeps untouched arguments exactly and stops on a server changed elsewhere', (tester) async {
    final original = {
      'transport': 'stdio',
      'command': 'tool',
      'args': ['--sep', ' ', ''],
      'env': {'PAD': '  padded  '},
      'expandTemplates': true,
    };
    host.hosted = {'tool': original};
    await show(tester);
    final row = find.byKey(const ValueKey('mcp-host-tool'));
    await tapShown(tester, find.descendant(of: row, matching: find.text('tool')));
    final toolCall = find.widgetWithText(TextField, '60');
    await tester.ensureVisible(toolCall);
    await tester.enterText(toolCall, '45');
    await tester.tap(find.byKey(const ValueKey('mcp-host-save')));
    await pumpFrames(tester);
    final value = (host.argsOf('settings/mutate').single['ops']! as List).single['value'] as Map;
    expect(value['args'], ['--sep', ' ', '']);
    expect(value['env'], {'PAD': '  padded  '});
    expect(value['expandTemplates'], isTrue);
    expect(value['toolCallTimeoutMs'], 45000);

    // Another client changes it while the page is open: no write over it.
    await tapShown(tester, find.descendant(of: row, matching: find.text('tool')));
    host.hosted = {
      'tool': {...original, 'command': 'other'},
    };
    host.settingsRevision++;
    final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold).last));
    await container.read(engineSettingsProvider.notifier).refresh();
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('mcp-host-save')));
    await pumpFrames(tester);
    expect(find.text('这个服务器刚在别处改过，关掉重新打开再改'), findsOneWidget);
    expect(host.argsOf('settings/mutate'), hasLength(1));
    await close(tester);
  });

  testWidgets("a custom server's advanced options come from its row, and only changes go back", (tester) async {
    host.rows = [_docs];
    final writes = <List<Map<String, Object?>>>[];
    PluginConfigEntryDetail row(Map<String, Object?> value) => PluginConfigEntryDetail(
      entryId: 'mcp-server-docs',
      revision: 'r1',
      schema: SchemaNode.fromJson({'type': 'object'}),
      value: value,
    );
    final McpServerRowApi api = (
      read: (id) async => row({'toolLoading': 'eager', 'startupTimeoutMs': 30000, 'oauth': <String, Object?>{}}),
      write: (id, revision, ops) async {
        expect((id, revision), ('mcp-server-docs', 'r1'));
        writes.add([for (final op in ops) op.toJson()]);
        return row(const {});
      },
    );
    await show(tester, overrides: [mcpServerRowApiProvider.overrideWithValue(api)]);
    await tapShown(tester, find.text('docs'));
    await tapShown(tester, find.byKey(const ValueKey('mcp-advanced')));
    // A server that signs in also shows its OAuth timeouts.
    expect(find.text('等待授权（秒）'), findsOneWidget);
    await tester.tap(find.text('用到时再加载'));
    await pumpFrames(tester);
    final toolCall = find.widgetWithText(TextField, '60');
    await tester.ensureVisible(toolCall);
    await tester.enterText(toolCall, '45');
    await tester.tap(find.byKey(const ValueKey('mcp-advanced-save')));
    await pumpFrames(tester);
    expect(writes, [
      [
        {'op': 'set', 'path': ['toolLoading'], 'value': 'on-demand'},
        {'op': 'set', 'path': ['toolCallTimeoutMs'], 'value': 45000},
      ],
    ]);
    expect(find.byKey(const ValueKey('mcp-advanced')), findsOneWidget);
    await close(tester);
  });

  testWidgets('a connection that cannot reach the bridge offers no advanced options', (tester) async {
    host.rows = [_docs];
    await show(tester);
    await tapShown(tester, find.text('docs'));
    expect(find.byKey(const ValueKey('mcp-advanced')), findsNothing);
    await close(tester);
  });

  testWidgets('after an advanced save the form saves over the new row, unless its other fields moved', (tester) async {
    host.rows = [_docs];
    final raw = _docs['raw']! as Map<String, Object?>;
    var elsewhere = <String, Object?>{};
    final McpServerRowApi api = (
      read: (id) async => PluginConfigEntryDetail(
        entryId: id,
        revision: 'r1',
        schema: SchemaNode.fromJson({'type': 'object'}),
        value: const {'toolLoading': 'eager'},
      ),
      write: (id, revision, ops) async {
        host.rows = [
          {
            ..._docs,
            'raw': {...raw, 'toolLoading': 'on-demand', ...elsewhere},
          },
        ];
        return PluginConfigEntryDetail(entryId: id, revision: 'r2', schema: SchemaNode.fromJson({'type': 'object'}));
      },
    );
    await show(tester, overrides: [mcpServerRowApiProvider.overrideWithValue(api)]);
    Future<void> advancedThenSave() async {
      await tapShown(tester, find.text('docs'));
      await tapShown(tester, find.byKey(const ValueKey('mcp-advanced')));
      await tester.tap(find.text('用到时再加载'));
      await pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('mcp-advanced-save')));
      await pumpFrames(tester);
      await tester.tap(find.text('保存'));
      await pumpFrames(tester);
    }

    await advancedThenSave();
    expect(host.argsOf('connectors/saveServer'), hasLength(1));

    // Another client moved the address meanwhile: the form must not put the old one back.
    host.rows = [_docs];
    host.streams.pushServers();
    await pumpFrames(tester);
    elsewhere = {'url': 'https://mcp.example.com/v2'};
    await advancedThenSave();
    expect(find.text('这个服务器刚在别处改过，关掉重新打开再改'), findsOneWidget);
    expect(host.argsOf('connectors/saveServer'), hasLength(1));
    await close(tester);
  });

  group('an emptied reconnect field', () {
    final l10n = lookupL10n(AppLocale.zhCN);
    McpAdvancedFields fields(Map<String, Object?> reconnect, Map<String, Object?> below) =>
        McpAdvancedFields({'reconnect': reconnect}, inherited: {'reconnect': below});
    List<Map<String, Object?>> opsOf(McpAdvancedFields fields) {
      final result = fields.changes(l10n);
      expect(result.problem, isNull);
      return [for (final op in result.ops) op.toJson()];
    }

    test('is unset alone, so it falls back to what the layers below hold', () {
      final page = fields({'enabled': true, 'maxAttempts': 7, 'initialDelayMs': 1000}, {'maxAttempts': 3});
      page.attempts.clear();
      expect(opsOf(page), [
        {'op': 'unset', 'path': ['reconnect', 'maxAttempts']},
      ]);
      page.dispose();
    });

    test('all emptied are each unset', () {
      final page = fields(
        {'enabled': true, 'maxAttempts': 7, 'initialDelayMs': 1000, 'maxDelayMs': 8000},
        {'initialDelayMs': 2000, 'maxDelayMs': 20000},
      );
      for (final field in [page.attempts, page.initialDelay, page.maxDelay]) {
        field.clear();
      }
      expect(opsOf(page), [
        {'op': 'unset', 'path': ['reconnect', 'maxAttempts']},
        {'op': 'unset', 'path': ['reconnect', 'initialDelayMs']},
        {'op': 'unset', 'path': ['reconnect', 'maxDelayMs']},
      ]);
      page.dispose();
    });

    test('is checked with the kept wait as the Host will see them', () {
      // The first wait falls back to the 5 s held below, which a 10 s longest wait allows.
      final page = fields({'initialDelayMs': 1000, 'maxDelayMs': 10000}, {'initialDelayMs': 5000});
      page.initialDelay.clear();
      expect(opsOf(page), [
        {'op': 'unset', 'path': ['reconnect', 'initialDelayMs']},
      ]);
      // A 4 s longest wait would put that 5 s first wait out of order: nothing is written.
      page.maxDelay.text = '4';
      final refused = page.changes(l10n);
      expect(refused.problem, l10n.mcpReconnectOrder);
      expect(refused.ops, isEmpty);
      page.dispose();

      // With nothing below, an emptied first wait is the Host's 0.5 s.
      final bare = fields({'initialDelayMs': 100, 'maxDelayMs': 300}, const {});
      bare.initialDelay.clear();
      expect(bare.changes(l10n).problem, l10n.mcpReconnectOrder);
      bare.maxDelay.text = '0.5';
      expect(opsOf(bare), [
        {'op': 'unset', 'path': ['reconnect', 'initialDelayMs']},
        {'op': 'set', 'path': ['reconnect', 'maxDelayMs'], 'value': 500},
      ]);
      bare.dispose();
    });
  });
}
