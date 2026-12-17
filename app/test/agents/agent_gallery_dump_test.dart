// A screenshot tool, not a test: renders the external-agent pages (Agent 列表,
// an agent's settings, sign-in and API keys, its chat with the sheets and the
// details page) over fake providers, light and dark, and writes PNGs to a
// folder so the UI can be judged by eye on a machine with no phone. The DSH
// chat is drawn in the same states for side-by-side reference.
//
// Skipped unless DSH_AGENT_GALLERY_OUT names the output folder:
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_AGENT_GALLERY_OUT=<folder> \
//     flutter test --no-pub test/agents/agent_gallery_dump_test.dart
//
// Files are `<n>-<name>-<light|dark>.png`, 390×844 at 2x, zh_CN, the default
// theme. The state is built through the real model classes: the Host's backend
// list, API keys and sign-in answers from JSON, the conversation by feeding
// agent events to AgentTranscript.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/remote/ssh/agent_host_link.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/balance_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/commands_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/features_state.dart' show agentPresetsProvider, permissionStateProvider;
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/usage_state.dart';
import 'package:dsh_app/speech/voice_cloud.dart';
import 'package:dsh_app/ui/chat/agent/agent_mode_sheet.dart';
import 'package:dsh_app/ui/chat/agent/agent_model_sheet.dart';
import 'package:dsh_app/ui/chat/agent/agent_usage_sheet.dart';
import 'package:dsh_app/ui/chat/agent_chat_screen.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart' show AttachButton;
import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/remote/agent_api_key_form_page.dart';
import 'package:dsh_app/ui/remote/agent_api_keys_page.dart';
import 'package:dsh_app/ui/remote/agent_settings_page.dart';
import 'package:dsh_app/ui/remote/agent_sign_in_page.dart';
import 'package:dsh_app/ui/remote/model_channel_page.dart';
import 'package:dsh_app/ui/remote/model_channels_page.dart';
import 'package:dsh_app/ui/remote/agents_page.dart';
import 'package:dsh_app/ui/remote/host_switcher.dart';
import 'package:dsh_app/ui/session/agent_conversation_panel.dart';
import 'package:dsh_app/ui/wallpaper/wallpaper_backdrop.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/composer_fakes.dart' show FakeRpcCarrier;
import '../chat/support/harness.dart';
import '../chat/support/sample_chat.dart';

final _outDir = Platform.environment['DSH_AGENT_GALLERY_OUT'];

// ── the Host ────────────────────────────────────────────────────────────────

/// `GET /agent-backends` as the bridge answers it: Claude Agent on an API key,
/// Codex installed and not signed in, agy missing but installable (or, for
/// the pages that need it there, installed and not signed in), two ACP agents
/// that are not on the Host.
AgentBackendsSnapshot _backends({bool agyInstalled = false}) => AgentBackendsSnapshot.fromJson({
  'backends': [
    {
      'id': 'claude',
      'label': 'Claude Agent',
      'kind': 'native',
      'installed': true,
      'auth': 'missing',
      'version': '2.1.346',
      'resumable': true,
      'apiKey': {'id': 'k1', 'name': 'DeepSeek', 'baseUrl': 'https://api.deepseek.com/anthropic'},
    },
    {
      'id': 'codex',
      'label': 'Codex',
      'kind': 'native',
      'installed': true,
      'auth': 'missing',
      'version': '0.177.4',
      'resumable': true,
      'hint': '在主机上运行 codex login',
    },
    {
      'id': 'acp:agy',
      'label': 'Antigravity',
      'kind': 'acp',
      'installed': agyInstalled,
      if (agyInstalled) ...{'auth': 'missing', 'version': '1.24.2'} else 'install': {'version': '1.24.2'},
      'hint': 'curl -fsSL https://antigravity.google/install.sh | sh',
    },
    {'id': 'acp:pi', 'label': 'Pi', 'kind': 'acp', 'installed': true, 'auth': 'missing', 'version': '1.10.0'},
    {
      'id': 'acp:opencode',
      'label': 'OpenCode',
      'kind': 'acp',
      'installed': false,
      'hint': 'npm install -g opencode-ai',
    },
    {
      'id': 'acp:gemini',
      'label': 'Gemini CLI',
      'kind': 'acp',
      'installed': false,
      'hint': 'npm install -g @google/gemini-cli',
    },
  ],
  'live': const <Object?>[],
});

final _claudeKeys = AgentApiKeys.fromJson({
  'backend': 'claude',
  'active': 'k1',
  'keys': [
    {
      'id': 'k1',
      'name': 'DeepSeek',
      'baseUrl': 'https://api.deepseek.com/anthropic',
      'model': 'deepseek-flash[1m]',
      'keyTail': '9f3c',
    },
    {'id': 'k2', 'name': 'Anthropic', 'baseUrl': 'https://api.anthropic.com', 'keyTail': 'wxyz'},
  ],
});

/// pi's custom endpoints, as the Host lists them from its models.json.
final _piEndpoints = AgentApiKeys.fromJson({
  'backend': 'acp:pi',
  'keys': [
    {
      'id': 'dsh-go-siliconflow',
      'name': 'SiliconFlow',
      'baseUrl': 'https://api.siliconflow.cn/v1',
      'model': 'deepseek-ai/DeepSeek-V3, Qwen/Qwen3-Coder',
      'keyTail': 'k7Qd',
      'api': 'openai-completions',
    },
  ],
});

AgentApiKeys _keysOf(String backend) => switch (backend) {
  'claude' => _claudeKeys,
  'acp:pi' => _piEndpoints,
  _ => AgentApiKeys.fromJson({'backend': backend, 'keys': const <Object?>[]}),
};

/// pi's services, as its own sign-in lists them: one connected by key, one
/// by account, the rest waiting.
const _piProviders = <Map<String, Object?>>[
  {'id': 'anthropic', 'name': 'Anthropic', 'apiKey': 'Anthropic API key', 'state': 'missing'},
  {'id': 'cerebras', 'name': 'Cerebras', 'apiKey': 'Cerebras API key', 'state': 'missing'},
  {
    'id': 'deepseek',
    'name': 'DeepSeek',
    'apiKey': 'DeepSeek API key',
    'state': 'ready',
    'via': 'api_key',
    'source': 'stored',
  },
  {
    'id': 'github-copilot',
    'name': 'GitHub Copilot',
    'signIn': 'Sign in with GitHub',
    'subscription': true,
    'state': 'missing',
  },
  {'id': 'google', 'name': 'Google Gemini', 'apiKey': 'Gemini API key', 'state': 'missing'},
  {
    'id': 'google-ai-ultra',
    'name': 'Google AI Ultra plan',
    'signIn': 'Sign in with Google',
    'subscription': true,
    'state': 'missing',
  },
  {'id': 'groq', 'name': 'Groq', 'apiKey': 'Groq API key', 'state': 'missing'},
  {
    'id': 'kimi-coding',
    'name': 'Kimi Code',
    'signIn': 'Sign in with Kimi Code',
    'subscription': true,
    'apiKey': 'Kimi API key',
    'state': 'missing',
  },
  {'id': 'mistral', 'name': 'Mistral', 'apiKey': 'Mistral API key', 'state': 'missing'},
  {'id': 'moonshotai', 'name': 'Moonshot AI', 'apiKey': 'Moonshot API key', 'state': 'missing'},
  {'id': 'openai', 'name': 'OpenAI', 'apiKey': 'OpenAI API key', 'state': 'missing'},
  {
    'id': 'openai-codex',
    'name': 'ChatGPT (Codex)',
    'signIn': 'Sign in with ChatGPT',
    'subscription': true,
    'state': 'ready',
    'via': 'oauth',
    'source': 'OAuth',
  },
  {'id': 'openrouter', 'name': 'OpenRouter', 'apiKey': 'OpenRouter API key', 'state': 'missing'},
  {'id': 'zai', 'name': 'Z.AI', 'apiKey': 'Z.AI API key', 'state': 'missing'},
];

/// The Host's sign-in for each CLI (`auth` / `status`), as login.js answers.
Map<String, Object?> _authStatus(String backend) => switch (backend) {
  'claude' => {
    'backend': 'claude',
    'method': 'paste-code',
    'command': 'claude auth login',
    'login': true,
    'auth': 'missing',
  },
  'codex' => {
    'backend': 'codex',
    'method': 'device-code',
    'command': 'codex login --device-auth',
    'login': true,
    'auth': 'missing',
  },
  'acp:pi' => {
    'backend': 'acp:pi',
    'method': 'providers',
    'command': 'pi auth login',
    'login': true,
    'auth': 'ready',
    'providers': _piProviders,
  },
  _ => {'backend': backend, 'method': 'paste-code', 'command': 'agy acp --login', 'login': true, 'auth': 'missing'},
};

/// The Host's model channels: one shared by two agents and DSH's sibling,
/// one nobody uses yet, one custom address pi runs on.
const _channels = <String, Object?>{
  'channels': [
    {
      'id': 'deepseek',
      'name': 'DeepSeek',
      'endpoints': {'anthropic': 'https://api.deepseek.com/anthropic', 'openai': 'https://api.deepseek.com'},
      'models': ['deepseek-flash[1m]'],
      'keyTail': '9f3c',
      'piProvider': 'deepseek',
      'fits': ['claude', 'acp:pi'],
      'uses': ['claude', 'acp:pi'],
    },
    {
      'id': 'openai',
      'name': 'OpenAI',
      'endpoints': {'responses': 'https://api.openai.com/v1', 'openai': 'https://api.openai.com/v1'},
      'models': <String>[],
      'keyTail': 'wxyz',
      'piProvider': 'openai',
      'fits': ['codex', 'acp:pi'],
      'uses': <String>[],
    },
    {
      'id': 'siliconflow',
      'name': 'SiliconFlow',
      'endpoints': {'openai': 'https://api.siliconflow.cn/v1'},
      'models': ['deepseek-ai/DeepSeek-V3', 'Qwen/Qwen3-Coder'],
      'keyTail': 'k7Qd',
      'dsh': 'custom-siliconflow',
      'fits': ['acp:pi'],
      'uses': ['acp:pi'],
    },
  ],
  'targets': [
    {'backend': 'claude', 'label': 'Claude Agent', 'installed': true, 'mode': 'one', 'account': 'missing'},
    {'backend': 'codex', 'label': 'Codex', 'installed': true, 'mode': 'one', 'account': 'ok'},
    {'backend': 'acp:agy', 'label': 'Antigravity', 'installed': false, 'mode': 'one', 'account': 'unknown'},
    {'backend': 'acp:pi', 'label': 'Pi', 'installed': true, 'mode': 'many', 'account': 'ok'},
  ],
};

/// The agent channel's answers, op by op.
Object? _answer(String op, Map<String, Object?> args) {
  final backend = args['backend'] as String? ?? '';
  switch (op) {
    case 'auth':
      return switch (args['action']) {
        'login' => {
          ..._authStatus(backend),
          'loginId': 'login-1',
          'state': 'waiting',
          if (backend == 'codex') ...{
            'url': 'https://auth.openai.com/codex/device',
            'code': 'ABCD-EFGH',
          } else if (backend == 'acp:pi' && args['type'] == 'api_key') ...{
            'provider': args['provider'],
            'prompt': {'type': 'secret', 'message': 'Enter your Anthropic API key', 'placeholder': 'sk-ant-…'},
          } else if (backend == 'acp:pi') ...{
            'provider': args['provider'],
            'url': 'https://github.com/login/device',
            'code': '5F2A-9C1E',
            'message': 'Waiting for authentication...',
          } else ...{
            'url': 'https://accounts.google.com/o/oauth2/v2/auth?client_id=agy',
            'input': 'code',
          },
        },
        'cancel' => {..._authStatus(backend), 'state': 'cancelled'},
        _ => _authStatus(backend),
      };
    case 'channels':
      return _channels;
    case 'channel-models':
      return {
        'models': [
          'deepseek-ai/DeepSeek-V3',
          'deepseek-ai/DeepSeek-R2',
          'moonshotai/Kimi-K3',
          'Qwen/Qwen3-Coder',
          'Qwen/Qwen3-Max',
          'THUDM/GLM-5.4',
          'THUDM/GLM-5.4-Flash',
          'MiniMaxAI/MiniMax-M3',
          'baidu/ERNIE-5',
          'stepfun/Step-3',
        ],
      };
    case 'api-keys':
      return {
        'backend': backend,
        'active': _keysOf(backend).active,
        'keys': [
          for (final key in _keysOf(backend).keys)
            {
              'id': key.id,
              'name': key.name,
              'baseUrl': key.baseUrl,
              'model': key.model,
              'keyTail': key.keyTail,
              'api': key.api,
            },
        ],
      };
  }
  return const <String, Object?>{};
}

/// The channel's socket: every request is answered at once from [_answer].
class _FakeSocket extends Stream<dynamic> implements WebSocket {
  final _out = StreamController<dynamic>();

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _out.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  void add(dynamic data) {
    final message = jsonDecode(data as String) as Map<String, Object?>;
    // Anything else on this socket (DSH's own mux, from the drawer) goes unanswered.
    final op = message['op'];
    if (_out.isClosed || op is! String) return;
    _out.add(jsonEncode({'id': message['id'], 'ok': true, 'result': _answer(op, message)}));
  }

  @override
  Future<dynamic> close([int? code, String? reason]) async {
    if (!_out.isClosed) unawaited(_out.close());
  }

  @override
  Duration? pingInterval;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A connection whose agent channel is [_FakeSocket]; nothing else is asked.
class _FakeAgentHost extends DshConnection {
  _FakeAgentHost() : super(Uri.parse('http://127.0.0.1:9'));

  @override
  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async => _FakeSocket();
}

HostConnection _connection() => HostConnection(client: DshClient(_FakeAgentHost()), isLocal: true);

// ── the conversation ────────────────────────────────────────────────────────

final _t0 = DateTime(2026, 10, 23, 14, 30);
int _at(int seconds) => _t0.add(Duration(seconds: seconds)).millisecondsSinceEpoch;

const _thinking = '用户说登录会重复提交。先读 login_controller.dart，再搜一下 submit 的调用点，确认是不是进入时没有上锁。';

const _longReply = '''## 原因和修法

两次点击之间的 `await` 让第二次也进了 `submit()`，**进入时先上锁**就行，见 [异步指南](https://dart.dev/libraries/async/async-await)。

- 进入时先判断 `_submitting`
- 上锁后再发请求
- 成功失败都复位

```dart
Future<void> submit() async {
  if (_submitting) return; // 已在提交
  _submitting = true;
  await _api
      .login(email, password)
      .whenComplete(_unlock);
}
```''';

const _readResult = '''    40→Future<void> submit() async {
    41→  final result = await _api.login(email, password);
    42→  _submitting = false;
    43→  state = result;
    44→}''';

const _claudeModels = [
  {'id': 'claude-opus-4-5', 'label': 'Opus 4.5', 'description': '最强，适合复杂任务'},
  {'id': 'claude-sonnet-4-5', 'label': 'Sonnet 4.5', 'description': '日常编码'},
  {'id': 'claude-haiku-4-5', 'label': 'Haiku 4.5', 'description': '最快，简单任务'},
];
const _claudeModes = [
  {'id': 'default', 'label': '默认'},
  {'id': 'acceptEdits', 'label': '自动接受编辑'},
  {'id': 'plan', 'label': '计划模式'},
  {'id': 'bypassPermissions', 'label': '跳过权限确认'},
];
const _claudeEfforts = [
  {'id': 'low', 'label': 'Low'},
  {'id': 'medium', 'label': 'Medium'},
  {'id': 'high', 'label': 'High'},
  {'id': 'max', 'label': 'Max'},
];

/// What an open Claude Agent session offers (`open` → `capabilities`).
AgentSessionCapabilities _claudeCaps({String mode = 'default'}) => AgentSessionCapabilities.fromJson({
  'permissions': true,
  'questions': true,
  'images': {
    'mediaTypes': ['image/png', 'image/jpeg'],
    'maxImageBytes': 5 << 20,
    'maxMessageImageBytes': 20 << 20,
    'maxImagesPerMessage': 8,
    'maxImageDimension': 8000,
    'maxImagePixels': 32000000,
  },
  'models': {'current': 'claude-sonnet-4-5', 'options': _claudeModels},
  'modes': {'current': mode, 'options': _claudeModes},
  'effort': {'current': 'high', 'levels': _claudeEfforts},
  'commands': [
    {'name': 'review', 'description': 'Review a pull request', 'argumentHint': '<PR>'},
    {'name': 'security-review', 'description': 'Complete a security review of the pending changes'},
    {'name': 'memory', 'description': 'Edit Claude memory files'},
    {'name': 'pr-comments', 'description': 'Get comments from a GitHub pull request'},
    {'name': 'todos', 'description': 'List current todo items'},
    {'name': 'mcp', 'description': 'Manage MCP servers'},
  ],
  'compact': true,
  'goals': true,
  'subagents': true,
  'rename': true,
  'queues': true,
  'init': true,
  'context': true,
  'tasks': true,
  'account': true,
});

Map<String, Object?> _ready({String mode = 'default'}) => {
  'type': 'session.ready',
  'model': 'claude-sonnet-4-5',
  'cwd': '/root/workspace/dsh-app',
  'permissionMode': mode,
  'effort': 'high',
  'backendVersion': '2.1.346',
  'contextWindow': 200000,
  'title': '修复登录重复提交',
};

/// The first turn, finished: a question and a one-line answer.
List<Map<String, Object?>> _firstTurn() => [
  {'type': 'turn.start', 'turn': 1, 'time': _at(0)},
  {'type': 'user.message', 'id': 'm1', 'seq': 1, 'text': '先跑一下登录相关的测试。', 'time': _at(0)},
  {
    'type': 'assistant.message',
    'attemptId': 'a1',
    'seq': 2,
    'turn': 1,
    'blocks': [
      {'type': 'text', 'text': '跑过了，有 1 个失败：连点会重复提交。'},
    ],
    'usage': {'input': 12400, 'output': 310, 'cacheRead': 9800},
    'model': 'claude-sonnet-4-5',
    'time': _at(24),
  },
  {
    'type': 'turn.end',
    'turn': 1,
    'reason': {'kind': 'completed'},
    'cost': {'amount': 0.11, 'currency': 'USD'},
    'time': _at(24),
  },
];

/// The second turn up to its two tool calls: thinking, a line, Read and Grep
/// (both finished).
List<Map<String, Object?>> _secondTurnOpening() => [
  {'type': 'turn.start', 'turn': 2, 'time': _at(60)},
  {'type': 'user.message', 'id': 'm2', 'seq': 3, 'text': '帮我看看怎么修。', 'time': _at(60)},
  {
    'type': 'assistant.message',
    'attemptId': 'a2',
    'seq': 4,
    'turn': 2,
    'blocks': [
      {'type': 'reasoning', 'text': _thinking},
      {'type': 'text', 'text': '先看一下登录控制器和相关的调用点。'},
    ],
    'usage': {'input': 13100, 'output': 420, 'cacheRead': 12400},
    'model': 'claude-sonnet-4-5',
    'time': _at(66),
  },
  {
    'type': 'tool.call',
    'callId': 'c1',
    'seq': 5,
    'turn': 2,
    'name': 'Read',
    'argsJson': jsonEncode({'file_path': '/root/workspace/dsh-app/lib/auth/login_controller.dart'}),
    'time': _at(67),
  },
  {'type': 'tool.result', 'callId': 'c1', 'turn': 2, 'text': _readResult, 'time': _at(68)},
];

Map<String, Object?> _grepCall() => {
  'type': 'tool.call',
  'callId': 'c2',
  'seq': 6,
  'turn': 2,
  'name': 'Grep',
  'argsJson': jsonEncode({'pattern': r'submit\(', 'path': '/root/workspace/dsh-app/lib'}),
  'time': _at(69),
};

/// [fiveHour]: from 80% on, the limit bar stands over the composer.
List<Map<String, Object?>> _usageFacts({double fiveHour = 0.42}) => [
  {'type': 'context.usage', 'used': 68200, 'max': 200000},
  {
    'type': 'rate-limit',
    'info': {
      'windows': [
        {'name': 'five_hour', 'utilization': fiveHour, 'resetsAt': DateTime(2026, 10, 23, 18).millisecondsSinceEpoch},
        {'name': 'seven_day', 'utilization': 0.31, 'resetsAt': DateTime(2026, 10, 27, 9).millisecondsSinceEpoch},
      ],
    },
  },
];

/// Two finished turns: the second thought, read a file, searched, and
/// answered in Markdown.
List<Map<String, Object?>> _talkEvents({String mode = 'default', double fiveHour = 0.42}) => [
  _ready(mode: mode),
  ..._firstTurn(),
  ..._secondTurnOpening(),
  _grepCall(),
  {
    'type': 'tool.result',
    'callId': 'c2',
    'turn': 2,
    'text': 'lib/auth/login_page.dart:52:  onPressed: controller.submit,',
    'time': _at(70),
  },
  {
    'type': 'assistant.message',
    'attemptId': 'a3',
    'seq': 7,
    'turn': 2,
    'blocks': [
      {'type': 'text', 'text': _longReply},
    ],
    'usage': {'input': 15800, 'output': 2260, 'cacheRead': 13100},
    'model': 'claude-sonnet-4-5',
    'time': _at(107),
  },
  {
    'type': 'turn.end',
    'turn': 2,
    'reason': {'kind': 'completed'},
    'cost': {'amount': 0.42, 'currency': 'USD'},
    'time': _at(107),
  },
  ..._usageFacts(fiveHour: fiveHour),
];

/// The second turn still going: thinking, Read finished, a test run still
/// running, a todo list; off the default permission mode.
List<Map<String, Object?>> _runningEvents() => [
  _ready(mode: 'bypassPermissions'),
  ..._firstTurn(),
  ..._secondTurnOpening(),
  {
    'type': 'todo.write',
    'items': [
      {'content': '读登录控制器', 'status': 'completed'},
      {'content': '跑登录相关测试', 'status': 'in_progress'},
      {'content': '给 submit() 上锁', 'status': 'pending'},
    ],
  },
  {
    'type': 'tool.call',
    'callId': 'c3',
    'seq': 6,
    'turn': 2,
    'name': 'Bash',
    'argsJson': jsonEncode({'command': 'flutter test test/auth', 'description': '运行登录相关测试'}),
    'time': _at(70),
  },
  {'type': 'tool.output', 'callId': 'c3', 'text': '00:03 +4: login_controller_test.dart: submits once\n'},
  {'type': 'session.status', 'status': 'running'},
  ..._usageFacts(fiveHour: 0.86),
];

const _claudeSession = AgentLiveSession(
  key: 'claude/s1',
  backendId: 'claude',
  sessionId: 's1',
  cwd: '/root/workspace/dsh-app',
  status: 'idle',
  model: 'claude-sonnet-4-5',
  title: '修复登录重复提交',
);

AgentChatView _sessionView(List<Map<String, Object?>> events, {String mode = 'default'}) => AgentChatView(
  backendId: 'claude',
  transcript: AgentTranscript()..reset(events),
  revision: 1,
  session: _claudeSession,
  capabilities: _claudeCaps(mode: mode),
);

AgentChatView _talk({String mode = 'default', double fiveHour = 0.42}) => _sessionView(
  _talkEvents(mode: mode, fiveHour: fiveHour),
  mode: mode,
);
AgentChatView _running() => _sessionView(_runningEvents(), mode: 'bypassPermissions');

/// A busier run: a plan that was approved, a team of subagents that send out
/// their own and tell each other things.
List<Map<String, Object?>> _teamEvents() {
  Map<String, Object?> start(String call, String agent, String what, {String? parent, int depth = 1}) => {
    'type': 'subagent.start',
    'agentId': agent,
    'parentCallId': call,
    'description': what,
    'kind': agent,
    'model': 'haiku',
    'parentAgentId': ?parent,
    'depth': depth,
    'time': _at(40),
  };
  Map<String, Object?> relay(String id, String text, String state, {String? from, required String to}) => {
    'type': 'agent.message',
    'message': {
      'messageId': id,
      'from': ?from,
      'to': to,
      'text': text,
      'via': 'agent-relay',
      'state': state,
      'observedAt': _at(60),
    },
  };
  return [
    ..._runningEvents(),
    {
      'type': 'question.request',
      'time': _at(30),
      'request': {
        'requestId': 'plan1',
        'questions': [
          {
            'question': '按这个计划做？',
            'detail': '# 登录防重复提交\n\n1. `submit()` 加锁，进行中直接返回\n2. 按钮在提交时禁用\n3. 补两条回归测试\n\n改动只在 `lib/auth`。',
            'options': [
              {'label': '开始做'},
              {'label': '继续规划'},
            ],
            'intent': {'kind': 'plan-review', 'approve': '开始做', 'decline': '继续规划'},
          },
        ],
      },
    },
    {'type': 'question.settled', 'requestId': 'plan1'},
    start('a1', 'explorer', '梳理登录流程和调用方'),
    start('a2', 'tester', '补登录回归测试'),
    start('a3', 'explorer-2', '查 token 刷新路径', parent: 'explorer', depth: 2),
    {
      'type': 'subagent.progress',
      'agentId': 'tester',
      'lastTool': 'Bash',
      'usage': {'toolUses': 6, 'durationMs': 48000},
      'time': _at(50),
    },
    {
      'type': 'subagent.end',
      'agentId': 'explorer-2',
      'status': 'completed',
      'summary': '刷新只在拦截器里触发',
      'usage': {'toolUses': 4, 'durationMs': 21000},
      'time': _at(55),
    },
    relay('m1', '登录入口有两处：页面和快捷登录，测试都要盖到。', 'delivered', from: 'explorer', to: 'tester'),
    relay('m2', '先别动 token 刷新，只改提交。', 'queued', to: 'tester'),
  ];
}

AgentChatView _team() => _sessionView(_teamEvents(), mode: 'bypassPermissions');

const _goal = <String, Object?>{
  'type': 'goal.change',
  'operation': 'create',
  'goal': {
    'objective': '登录相关测试全部通过，并补上重复提交的回归用例',
    'phase': 'active',
    'budget': {'tokensUsed': 48000, 'tokenBudget': 200000},
  },
};

/// Codex asked for a review, asks back, is answered, and its answer comes home;
/// then the DSH session next door leaves a note and an ask.
AgentChatView _peers() => _sessionView([
  _ready(mode: 'default'),
  {'type': 'user.message', 'id': 'p1', 'seq': 1, 'time': _at(0), 'source': 'user', 'text': '让 Codex 审一下刚改的登录逻辑。'},
  {'type': 'turn.start', 'turn': 1, 'time': _at(1)},
  for (final (index, (tool, args, result)) in [
    ('send', {'to': 'codex', 'message': '审一下 lib/auth 里刚改的登录逻辑，指出会重复提交的地方。'}, 'a1 is with Codex (codex/01a2).'),
    (
      'wait',
      <String, Object?>{},
      'While you wait, you are asked:\n\na2 from Codex (codex/01a2), another agent working for the same person:\n\n'
          '看哪个分支？基线是 main 吗？\n\nAnswer with send(reply_to: "a2") before you go on.',
    ),
    ('send', {'reply_to': 'a2', 'message': '看 hive 分支，基线是 main。'}, 'a2 is answered, back to Codex (codex/01a2).'),
  ].indexed) ...[
    {
      'type': 'tool.call',
      'callId': 'p$index',
      'seq': 2 + index,
      'turn': 1,
      'name': 'mcp__peers__$tool',
      'argsJson': jsonEncode(args),
      'time': _at(2 + index),
    },
    {'type': 'tool.result', 'callId': 'p$index', 'turn': 1, 'text': result, 'time': _at(3 + index)},
  ],
  {
    'type': 'assistant.message',
    'attemptId': 'p1',
    'seq': 8,
    'turn': 1,
    'blocks': [
      {'type': 'text', 'text': 'Codex 还在看，有结果我会接着处理。'},
    ],
    'time': _at(20),
  },
  {
    'type': 'turn.end',
    'turn': 1,
    'reason': {'kind': 'completed'},
    'time': _at(20),
  },
  {
    'type': 'user.message',
    'id': 'peer-1-x',
    'seq': 9,
    'time': _at(90),
    'source': 'user',
    'text':
        'A note from DSH (dsh/s1):\n我把 AuthApi 的超时改成了 15 秒。\n\n'
        'Codex (codex/01a2) answered a1:\n\n有一处会重复提交：submit() 在等待返回时没有上锁，连点两次会发出两个请求。'
        '建议在进入时设置 _submitting，结束时在 finally 里复位。其余没有问题。',
  },
  {'type': 'turn.start', 'turn': 2, 'time': _at(91)},
  {
    'type': 'assistant.message',
    'attemptId': 'p2',
    'seq': 10,
    'turn': 2,
    'blocks': [
      {'type': 'text', 'text': 'Codex 找到一处重复提交，我现在给 `submit()` 上锁。'},
    ],
    'time': _at(96),
  },
  {
    'type': 'turn.end',
    'turn': 2,
    'reason': {'kind': 'completed'},
    'time': _at(97),
  },
  {
    'type': 'user.message',
    'id': 'peer-2-x',
    'seq': 11,
    'time': _at(120),
    'source': 'user',
    'text':
        'a3 from DSH (dsh/s1), another agent working for the same person:\n\n改完以后能把测试也跑一遍吗？\n\n'
        'What you say last in this turn goes back as the answer. If something is unclear, ask back with send(to: "dsh/s1").',
  },
]);

/// Two asked at once: one has answered, the other is still at it.
AgentChatView _peersMany() => _sessionView([
  _ready(mode: 'default'),
  {'type': 'user.message', 'id': 'p1', 'seq': 1, 'time': _at(0), 'source': 'user', 'text': '让 Codex 和 DSH 各看一遍登录逻辑。'},
  {'type': 'turn.start', 'turn': 1, 'time': _at(1)},
  for (final (index, (tool, args, result)) in [
    ('send', {'to': 'codex', 'message': '找出登录里会重复提交的地方。'}, 'a1 is with Codex (codex/01a2).'),
    ('send', {'to': 'dsh', 'message': '看一下登录接口的超时设得合不合适。'}, 'a2 is with DSH (dsh/s1).'),
    (
      'wait',
      <String, Object?>{},
      'DSH (dsh/s1) answered a2:\n\n现在是 60 秒，太长了，建议改成 15 秒。\n\n${'登录接口正常在两秒内返回。超过十五秒基本是网络断了，继续等只会让人以为卡住。' * 12}',
    ),
    ('wait', <String, Object?>{}, null),
  ].indexed) ...[
    {
      'type': 'tool.call',
      'callId': 'm$index',
      'seq': 2 + index,
      'turn': 1,
      'name': 'mcp__peers__$tool',
      'argsJson': jsonEncode(args),
      'time': _at(2 + index),
    },
    if (result != null) {'type': 'tool.result', 'callId': 'm$index', 'turn': 1, 'text': result, 'time': _at(3 + index)},
  ],
  {'type': 'session.status', 'status': 'running'},
]);

/// The same talk while Codex is still looking.
AgentChatView _peersLive() => _sessionView([
  _ready(mode: 'default'),
  {'type': 'user.message', 'id': 'p1', 'seq': 1, 'time': _at(0), 'source': 'user', 'text': '让 Codex 审一下刚改的登录逻辑。'},
  {'type': 'turn.start', 'turn': 1, 'time': _at(1)},
  {
    'type': 'tool.call',
    'callId': 'l0',
    'seq': 2,
    'turn': 1,
    'name': 'mcp__peers__send',
    'argsJson': jsonEncode({'to': 'codex', 'message': '审一下 lib/auth 里刚改的登录逻辑，指出会重复提交的地方。'}),
    'time': _at(2),
  },
  {
    'type': 'tool.result',
    'callId': 'l0',
    'turn': 1,
    'text': 'a1 is with Codex (codex/01a2). Call wait if you need the answer now.',
    'time': _at(3),
  },
  {
    'type': 'tool.call',
    'callId': 'l1',
    'seq': 3,
    'turn': 1,
    'name': 'mcp__peers__wait',
    'argsJson': '{}',
    'time': _at(4),
  },
  {
    'type': 'tool.result',
    'callId': 'l1',
    'turn': 1,
    'text':
        'While you wait, you are asked:\n\na2 from Codex (codex/01a2), another agent working for the same person:\n\n'
        '看哪个分支？基线是 main 吗？\n\nAnswer with send(reply_to: "a2") before you go on.',
    'time': _at(20),
  },
  {
    'type': 'tool.call',
    'callId': 'l2',
    'seq': 4,
    'turn': 1,
    'name': 'mcp__peers__send',
    'argsJson': jsonEncode({'reply_to': 'a2', 'message': '看 hive 分支，基线是 main。'}),
    'time': _at(22),
  },
  {
    'type': 'tool.result',
    'callId': 'l2',
    'turn': 1,
    'text': 'a2 is answered, back to Codex (codex/01a2).',
    'time': _at(23),
  },
  {
    'type': 'tool.call',
    'callId': 'l3',
    'seq': 5,
    'turn': 1,
    'name': 'mcp__peers__wait',
    'argsJson': '{}',
    'time': _at(24),
  },
  {'type': 'session.status', 'status': 'running'},
]);

/// One message waiting for the turn and one that did not go out.
AgentChatView _queue() => _sessionView([
  ..._runningEvents(),
  {
    'type': 'pending.changed',
    'items': [
      {'id': 'q1', 'text': '顺便看一下注册页', 'placement': 'followup'},
      {'id': 'q2', 'text': '跑完后提交', 'placement': 'followup'},
    ],
  },
  {
    'type': 'pending.changed',
    'items': [
      {'id': 'q2', 'text': '跑完后提交', 'placement': 'followup'},
    ],
    'dropped': ['q1'],
  },
], mode: 'bypassPermissions');

/// Serves a fixed [AgentChatView]; nothing reaches a Host.
class _FakeAgentChat extends AgentChatController {
  _FakeAgentChat(this.view);

  final AgentChatView view;

  @override
  AgentChatView build() => view;

  @override
  Future<bool> send(String text, {bool steer = false, List<DraftAttachment> images = const []}) async => true;

  @override
  Future<void> stop() async {}

  @override
  Future<void> setModel(String model) async {}

  @override
  Future<String?> setMode(String mode) async => null;

  @override
  Future<void> setEffort(String? effort) async {}

  @override
  Future<void> newChat() async {}

  @override
  Future<AgentContextUsage?> contextUsage() async => view.session == null
      ? null
      : AgentContextUsage.fromJson({
          'used': 68200,
          'max': 200000,
          'categories': [
            {'name': 'System prompt', 'tokens': 3100},
            {'name': 'System tools', 'tokens': 14800},
            {'name': 'MCP tools', 'tokens': 6200},
            {'name': 'Memory files', 'tokens': 1900},
            {'name': 'Messages', 'tokens': 42200},
            {'name': 'Free space', 'tokens': 131800},
          ],
          'files': [
            {'path': '/root/workspace/dsh-app/CLAUDE.md', 'tokens': 1400},
            {'path': '/root/.claude/CLAUDE.md', 'tokens': 500},
          ],
          'skills': [
            {'name': 'code-review', 'tokens': 320},
          ],
          'tools': [
            {'name': 'Bash', 'tokens': 5200},
            {'name': 'Edit', 'tokens': 2100},
            {'name': 'create_issue', 'tokens': 900, 'server': 'github'},
          ],
        });

  @override
  Future<Map<String, Object?>?> account() async =>
      view.session == null ? null : {'provider': 'firstParty', 'tokenSource': 'channel', 'apiKeySource': 'none'};

  @override
  Future<AgentInventory?> inventory() async => view.session == null
      ? null
      : AgentInventory.fromJson({
          'mcpServers': [
            {'name': 'github', 'status': 'connected', 'toolCount': 26, 'scope': 'user'},
            {'name': 'playwright', 'status': 'needs-auth', 'scope': 'project'},
          ],
          'skills': [
            {'name': 'code-review', 'description': 'Review the current diff', 'scope': 'user'},
            {'name': 'release-notes', 'description': 'Draft release notes', 'scope': 'project'},
          ],
          'subagents': [
            {'name': 'Explore', 'description': 'Read-only search agent'},
          ],
          'instructionFiles': [
            {'path': '/root/workspace/dsh-app/CLAUDE.md', 'scope': 'project', 'exists': true},
            {'path': '/root/.claude/CLAUDE.md', 'scope': 'user', 'exists': false},
          ],
        });
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this.choice);
  final String? choice;

  @override
  String? build() => choice;

  @override
  Future<void> select(String? backendId) async => state = backendId;
}

/// New-chat defaults as kept on the phone: Claude and agy have had a session
/// (their choices are known), Codex has not.
AgentChatDefaults _defaultsOf(String backend) => switch (backend) {
  'claude' => AgentChatDefaults.fromJson({
    'model': 'claude-sonnet-4-5',
    'effort': 'high',
    'learned': true,
    'models': _claudeModels,
    'modes': _claudeModes,
    'efforts': _claudeEfforts,
    'images': true,
  }),
  'acp:agy' => AgentChatDefaults.fromJson({
    'model': 'gemini-3-pro',
    'learned': true,
    'models': [
      {'id': 'gemini-3-pro', 'label': 'Gemini 3 Pro'},
      {'id': 'gemini-3-flash', 'label': 'Gemini 3 Flash'},
    ],
    'modes': [
      for (final mode in agentKnownModes('acp:agy')) {'id': mode.id, 'label': mode.label},
    ],
    'images': true,
  }),
  _ => AgentChatDefaults(modes: agentKnownModes(backend)),
};

class _FixedDefaults extends AgentChatDefaultsController {
  // ignore: use_super_parameters
  _FixedDefaults(String backend) : _id = backend, super(backend);
  final String _id;

  @override
  AgentChatDefaults build() => _defaultsOf(_id);

  @override
  Future<void> pick({Object? model, Object? mode, Object? effort}) async {}

  @override
  Future<void> learn(AgentSessionCapabilities caps) async {}
}

/// What the agent pages read, over fakes: [backend] is the chat's agent
/// (null: DSH), [chat] its conversation.
List<Override> _overrides({
  String? backend = 'claude',
  AgentChatView? chat,
  AgentBackendsSnapshot? backends,
  bool noAgents = false,
  AppSettings settings = const AppSettings(loaded: true, apiKey: testKey),
}) => [
  accountWalletBalanceProvider.overrideWithValue(null),
  activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(_connection())),
  localConnectionProvider.overrideWith(NoLocalEngine.new),
  localRuntimeProvider.overrideWith(StaticRuntime.new),
  modelCatalogProvider.overrideWith((ref) async => testCatalog),
  attachmentPickerProvider.overrideWithValue(FakePicker()),
  settingsProvider.overrideWith(() => TestSettings(settings)),
  voiceCloudProvider.overrideWithValue((_) async => null),
  voiceCloudLikelyProvider.overrideWithValue(() => false),
  balanceFetcherProvider.overrideWithValue((key) async => healthyBalance),
  hostCommandsProvider.overrideWith((ref, sessionId) async => testHostCommands),
  agentPresetsProvider.overrideWith((ref) async => null),
  permissionStateProvider.overrideWith((ref, sessionId) async => null),
  sessionUsageProvider.overrideWith2((id) => FakeUsage(id, SessionUsage.empty)),
  sessionsProvider.overrideWith(FakeSessions.new),
  currentSessionProvider.overrideWith(() => FixedSession(null)),
  chatProvider.overrideWith2((id) => FakeChatController(id, const ChatState(loading: false))),
  agentBackendsProvider.overrideWith((ref) async => noAgents ? null : backends ?? _backends()),
  agentBackendChoiceProvider.overrideWith(() => _FixedChoice(backend)),
  agentChatProvider.overrideWith(() => _FakeAgentChat(chat ?? AgentChatView(backendId: backend ?? ''))),
  agentApiKeysProvider.overrideWith((ref, backend) async => _keysOf(backend)),
  agentChatDefaultsProvider.overrideWith2(_FixedDefaults.new),
];

// ── the DSH page in the same states ─────────────────────────────────────────

const _dshModel = ModelSelection(provider: 'deepseek-official', model: 'deepseek-v4-pro', reasoningEffort: 'high');

TraceSpan _modelSpan(
  int step,
  int seq,
  int from,
  int to, {
  required int input,
  required int output,
  required int cached,
}) => TraceSpan(
  kind: TraceKind.model,
  step: step,
  seq: seq,
  start: _t0.add(Duration(seconds: from)),
  end: _t0.add(Duration(seconds: to)),
  usage: TokenUsage(inputTokens: input, outputTokens: output, cacheReadTokens: cached),
  provider: 'deepseek-official',
  model: 'deepseek-v4-pro',
);

/// The theme gallery's conversation with what [_talkEvents] has besides: the
/// second turn's thinking and two tool calls, and both turns' traces (so each
/// ends in its footnote).
ChatState _dshConversation() => ChatState(
  items: [
    user(10, '先跑一下登录相关的测试。'),
    assistant(12, '跑过了，有 1 个失败：连点会重复提交。'),
    user(20, '帮我看看怎么修。'),
    assistant(22, '先看一下登录控制器和相关的调用点。', reasoning: _thinking),
    ToolChatItem(
      callId: 'c1',
      name: 'read',
      arguments: jsonEncode({'file_path': '/root/workspace/dsh-app/lib/auth/login_controller.dart'}),
      status: ToolStatus.succeeded,
      seq: 23,
      resultParts: const [TextPart(_readResult)],
    ),
    ToolChatItem(
      callId: 'c2',
      name: 'grep',
      arguments: jsonEncode({'pattern': r'submit\(', 'path': '/root/workspace/dsh-app/lib'}),
      status: ToolStatus.succeeded,
      seq: 24,
      resultParts: const [TextPart('lib/auth/login_page.dart:52:  onPressed: controller.submit,')],
    ),
    assistant(25, _longReply),
  ],
  title: '修复登录重复提交',
  loading: false,
  model: _dshModel,
  turns: [
    TurnTrace(
      turn: 1,
      startSeq: 11,
      start: _t0,
      endSeq: 13,
      end: _t0.add(const Duration(seconds: 24)),
      endReason: const TurnEndReason('completed'),
      spans: [_modelSpan(0, 12, 0, 24, input: 12400, output: 310, cached: 9800)],
    ),
    TurnTrace(
      turn: 2,
      startSeq: 21,
      start: _t0.add(const Duration(seconds: 60)),
      endSeq: 26,
      end: _t0.add(const Duration(seconds: 107)),
      endReason: const TurnEndReason('completed'),
      spans: [
        _modelSpan(0, 22, 60, 66, input: 13100, output: 420, cached: 12400),
        _modelSpan(1, 25, 70, 107, input: 15800, output: 2260, cached: 13100),
      ],
    ),
  ],
);

/// A DSH Host that lists its presets and permission presets, so the new chat
/// has the chips a real one shows (the chat harness leaves them out).
HostConnection _dshHost() => HostConnection(
  client: DshClient.withCarrier(
    FakeRpcCarrier({
      'agentPresets/list': (_) => {
        'presets': [
          {'id': 'standard', 'isDefault': true},
          {'id': 'minimal'},
        ],
      },
      'permissionPresets/catalog': (_) => {
        'options': [
          {'value': 'read-only', 'name': 'Read only'},
          {'value': 'workspace-write', 'name': 'Workspace write'},
          {'value': 'danger-full-access', 'name': 'Full access'},
        ],
        'defaultPreset': 'workspace-write',
      },
      'settings/describe': (_) => {'namespaces': <Object?>[]},
    }),
  ),
  isLocal: true,
);

// ── drawing ─────────────────────────────────────────────────────────────────

/// `testApp` with the page inside the boundary that is captured.
Widget _app(GlobalKey shot, Brightness brightness, List<Override> overrides, Widget home) => RepaintBoundary(
  key: shot,
  child: ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(Brightness.light),
      darkTheme: testTheme(Brightness.dark),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MirroredSideInsets(child: child!),
      home: home,
    ),
  ),
);

/// The agent chat as the shell shows it: over the page backdrop.
const _agentChat = WallpaperBackdrop(child: AgentChatScreen());

/// What a page is pushed over (the pages draw a back key).
const _under = Scaffold(body: SizedBox.expand());

/// Frames, then the pictures on screen decoded (agent marks are assets: the
/// test clock never finishes an image on its own), then frames again.
Future<void> _settle(WidgetTester tester, [int frames = 10]) async {
  await pumpFrames(tester, frames);
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate().toList()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await pumpFrames(tester, 4);
}

Future<void> _push(WidgetTester tester, Route<void> route) async {
  unawaited(tester.state<NavigatorState>(find.byType(Navigator).first).push(route));
  await _settle(tester);
}

Future<void> _dump(WidgetTester tester, GlobalKey shot, String name) async {
  final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$_outDir/$name').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

BuildContext _chatContext(WidgetTester tester) => tester.element(find.byType(AgentChatScreen));

void main() {
  group('agent gallery', skip: _outDir == null ? 'set DSH_AGENT_GALLERY_OUT=<folder> to render the PNGs' : false, () {
    setUpAll(() async {
      await loadTestFonts();
      await WhaleSprites.load();
      chatClock = () => DateTime(2026, 10, 23, 15, 20);
      runClock = () => DateTime(2026, 10, 23, 14, 31, 25);
      Directory(_outDir!).createSync(recursive: true);
    });

    for (final brightness in Brightness.values) {
      final mode = brightness == Brightness.dark ? 'dark' : 'light';

      /// One shot: [home] (or [route] pushed over a blank page) under
      /// [overrides], [act] to get it into its state, then the PNG.
      void shot(
        String name, {
        required List<Override> Function() overrides,
        Widget? home,
        Route<void> Function()? route,
        Future<void> Function(WidgetTester tester)? act,
      }) {
        testWidgets('$name $mode', (tester) async {
          usePhoneView(tester);
          mockClipboard(tester);
          final key = GlobalKey();
          await tester.pumpWidget(_app(key, brightness, overrides(), home ?? _under));
          await _settle(tester);
          if (route != null) await _push(tester, route());
          if (act != null) {
            await act(tester);
            await _settle(tester);
          }
          await _dump(tester, key, '$name-$mode.png');
          expect(tester.takeException(), isNull);
        });
      }

      // 1. Agent 列表
      shot('1-agents', overrides: _overrides, route: AgentsPage.route);

      // 1b. The same on a computer, whose agents have a host of their own
      const installed = AgentHostInstalled(id: '2.0.0+12161200', hash: 'a');
      void computer(String name, AgentHostView view, {bool down = false}) => shot(
        '1-computer-$name',
        overrides: () => [
          ..._overrides(noAgents: down),
          agentHostProvider.overrideWith2((host) => _FixedAgentHost(host, view)),
        ],
        route: AgentsPage.route,
        act: down ? null : (tester) async {
          await tester.drag(find.byType(Scrollable).last, const Offset(0, -3000));
          await _settle(tester);
        },
      );
      computer('off', const AgentHostView(supported: true), down: true);
      computer('installing', const AgentHostView(supported: true, on: true, work: AgentHostWork.installing), down: true);
      computer(
        'old-node',
        const AgentHostView(supported: true, on: true, error: AgentHostException(AgentHostFailure.oldNode, '18.19.1')),
        down: true,
      );
      computer(
        'failed',
        const AgentHostView(
          supported: true,
          on: true,
          installed: installed,
          error: AgentHostException(AgentHostFailure.failed, 'the agent host did not start: Error: listen EACCES: permission denied 127.0.0.1:4100'),
        ),
        down: true,
      );
      computer(
        'on',
        const AgentHostView(
          supported: true,
          on: true,
          installed: installed,
          service: AgentHostService(build: 'a', autostartSupported: true, autostart: true),
        ),
      );

      // 2. An agent's settings
      shot(
        '2-settings-claude',
        overrides: () => _overrides(chat: _talk()),
        route: () => AgentSettingsPage.route('claude'),
      );
      shot('2-settings-agy', overrides: _overrides, route: () => AgentSettingsPage.route('acp:agy'));

      // 3. Sign-in
      shot('3-signin-claude', overrides: _overrides, route: () => AgentSignInPage.route('claude'));
      shot('3-signin-codex', overrides: _overrides, route: () => AgentSignInPage.route('codex'));
      shot(
        '3-signin-agy',
        overrides: () => _overrides(backends: _backends(agyInstalled: true)),
        route: () => AgentSignInPage.route('acp:agy'),
      );
      shot(
        '3-signin-agy-code',
        overrides: () => _overrides(backends: _backends(agyInstalled: true)),
        route: () => AgentSignInPage.route('acp:agy'),
        act: (tester) async => tester.tap(find.text('登录').last),
      );
      shot(
        '3-signin-codex-code',
        overrides: _overrides,
        route: () => AgentSignInPage.route('codex'),
        act: (tester) async => tester.tap(find.text('登录').last),
      );

      shot('3-signin-pi', overrides: _overrides, route: () => AgentSignInPage.route('acp:pi'));
      shot(
        '3-signin-pi-key',
        overrides: _overrides,
        route: () => AgentSignInPage.route('acp:pi'),
        act: (tester) async => tester.tap(find.text('Anthropic')),
      );
      shot(
        '3-signin-pi-device',
        overrides: _overrides,
        route: () => AgentSignInPage.route('acp:pi'),
        act: (tester) async => tester.tap(find.text('GitHub Copilot')),
      );

      // 4. API keys
      shot('4-endpoints-pi', overrides: _overrides, route: () => AgentApiKeysPage.route('acp:pi'));
      shot(
        '4-endpoint-form',
        overrides: _overrides,
        route: () => MaterialPageRoute<void>(
          builder: (_) => AgentApiKeyFormPage(backend: 'acp:pi', saved: _piEndpoints),
        ),
      );
      shot('4-keys-claude', overrides: _overrides, route: () => AgentApiKeysPage.route('claude'));
      shot(
        '4-key-form',
        overrides: _overrides,
        route: () => MaterialPageRoute<void>(
          builder: (_) => AgentApiKeyFormPage(backend: 'claude', saved: _claudeKeys),
        ),
      );

      shot('6-channels', overrides: _overrides, route: ModelChannelsPage.route);
      shot('6-channels-claude', overrides: _overrides, route: () => ModelChannelsPage.route('claude'));
      shot('6-channels-pi', overrides: _overrides, route: () => ModelChannelsPage.route('acp:pi'));
      shot(
        '6-channel-new',
        overrides: _overrides,
        route: () => MaterialPageRoute<void>(
          builder: (_) => ModelChannelPage(targets: ModelChannels.fromJson(_channels).targets),
        ),
      );
      shot(
        '6-channel-edit',
        overrides: _overrides,
        route: () => MaterialPageRoute<void>(
          builder: (_) {
            final all = ModelChannels.fromJson(_channels);
            return ModelChannelPage(existing: all.channels.first, targets: all.targets);
          },
        ),
      );
      Route<void> customChannel() => MaterialPageRoute<void>(
        builder: (_) {
          final all = ModelChannels.fromJson(_channels);
          return ModelChannelPage(existing: all.channels[2], targets: all.targets);
        },
      );
      shot('6-channel-custom', overrides: _overrides, route: customChannel);
      shot(
        '6-channel-models',
        overrides: _overrides,
        route: customChannel,
        act: (tester) => tester.tap(find.text('选择')),
      );

      // 5. A new chat
      shot('5-chat-new-claude', overrides: _overrides, home: _agentChat);
      shot(
        '5-chat-new-codex',
        overrides: () => _overrides(backend: 'codex'),
        home: _agentChat,
      );
      shot(
        '5-chat-new-agy',
        overrides: () => _overrides(backend: 'acp:agy', backends: _backends(agyInstalled: true)),
        home: _agentChat,
      );
      shot(
        '5-chat-new-focused',
        overrides: _overrides,
        home: _agentChat,
        act: (tester) async => tester.tap(find.byType(TextField)),
      );

      // 6. A conversation
      shot(
        '6-chat-talk',
        overrides: () => _overrides(chat: _talk()),
        home: _agentChat,
      );
      shot(
        '6-chat-talk-open',
        overrides: () => _overrides(
          chat: _talk(),
          settings: const AppSettings(loaded: true, apiKey: testKey, foldCompletedTurns: false),
        ),
        home: _agentChat,
      );
      // Off the default mode, and a usage limit nearly spent: the capsule and the limit bar.
      shot(
        '6-chat-talk-plan',
        overrides: () => _overrides(chat: _talk(mode: 'plan', fiveHour: 0.86)),
        home: _agentChat,
      );
      shot(
        '6-chat-running',
        overrides: () => _overrides(chat: _running()),
        home: _agentChat,
      );

      // 7. The sheets and the palette
      shot(
        '7-sheet-model',
        overrides: () => _overrides(chat: _talk()),
        home: _agentChat,
        act: (tester) async => unawaited(showAgentModelSheet(_chatContext(tester))),
      );
      shot(
        '7-sheet-mode',
        overrides: () => _overrides(chat: _talk()),
        home: _agentChat,
        act: (tester) async => unawaited(showAgentModeSheet(_chatContext(tester))),
      );
      shot(
        '7-sheet-usage',
        overrides: () => _overrides(chat: _talk(fiveHour: 0.86)),
        home: _agentChat,
        act: (tester) async => unawaited(showAgentUsageSheet(_chatContext(tester))),
      );
      shot(
        '7-plus',
        overrides: () => _overrides(chat: _talk()),
        home: _agentChat,
        act: (tester) => tester.tap(find.byType(AttachButton)),
      );
      shot(
        '7-slash',
        overrides: () => _overrides(chat: _talk()),
        home: _agentChat,
        act: (tester) async {
          await tester.tap(find.byType(TextField));
          await pumpFrames(tester, 6);
          await tester.enterText(find.byType(TextField), '/');
        },
      );

      // 8. 对话详情, as the title opens it on a phone
      shot(
        '8-detail',
        overrides: () => _overrides(chat: _talk(fiveHour: 0.86)),
        home: _agentChat,
        act: (tester) async => openAgentDetail(_chatContext(tester)),
      );
      shot(
        '8-detail-running',
        overrides: () => _overrides(chat: _running()),
        home: _agentChat,
        act: (tester) async => openAgentDetail(_chatContext(tester), pane: AgentConversationPanel.progress),
      );
      shot(
        '8-detail-team-usage-open',
        overrides: () => _overrides(chat: _team()),
        home: _agentChat,
        act: (tester) async {
          openAgentDetail(_chatContext(tester), pane: AgentConversationPanel.usage);
          await _settle(tester);
          await tester.tap(find.text('看明细'));
        },
      );
      shot(
        '7-queue',
        overrides: () => _overrides(chat: _queue()),
        home: _agentChat,
      );
      shot(
        '7-peers',
        overrides: () => _overrides(chat: _peers()),
        home: _agentChat,
      );
      shot(
        '7-peers-open',
        overrides: () => _overrides(chat: _peers()),
        home: _agentChat,
        act: (tester) => tester.tap(find.textContaining('商量').first),
      );
      shot(
        '7-peers-live',
        overrides: () => _overrides(chat: _peersLive()),
        home: _agentChat,
      );
      shot(
        '7-peers-many',
        overrides: () => _overrides(chat: _peersMany()),
        home: _agentChat,
      );
      shot(
        '7-goal',
        overrides: () => _overrides(chat: _sessionView([..._talkEvents(), _goal])),
        home: _agentChat,
        act: (tester) async => tester.tap(find.text('目标').first),
      );
      for (final pane in [
        AgentConversationPanel.progress,
        AgentConversationPanel.subagents,
        AgentConversationPanel.usage,
      ]) {
        shot(
          '8-detail-team-$pane',
          overrides: () => _overrides(chat: _team()),
          home: _agentChat,
          act: (tester) async => openAgentDetail(_chatContext(tester), pane: pane),
        );
      }

      // 9. The host sheet (its 「Agent 引擎」 group)
      shot(
        '9-host-sheet',
        overrides: _overrides,
        home: _agentChat,
        act: (tester) async => unawaited(showHostSheet(_chatContext(tester), onManage: () {})),
      );

      // 11. The drawer: the engine bar over the agent's conversations
      shot(
        '11-drawer',
        overrides: () => [..._overrides(), knownAgentsProvider.overrideWith(_Known.new)],
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 330,
              child: SessionsDrawer(onClose: () {}, onOpen: (_) {}),
            ),
          ),
        ),
      );

      // 10. DSH's own page in the same states
      testWidgets('10-dsh-new $mode', (tester) async {
        usePhoneView(tester);
        final key = GlobalKey();
        await tester.pumpWidget(
          _app(key, brightness, [
            accountWalletBalanceProvider.overrideWithValue(null),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(_dshHost())),
            ...ChatHarness(newChatCatalogs: true).overrides.skip(1),
          ], const ChatScreen()),
        );
        await _settle(tester);
        await _dump(tester, key, '10-dsh-new-$mode.png');
        await tester.tap(find.byType(TextField));
        await _settle(tester);
        await _dump(tester, key, '10-dsh-new-focused-$mode.png');
        expect(tester.takeException(), isNull);
      });

      for (final open in [false, true]) {
        testWidgets('10-dsh-talk${open ? '-open' : ''} $mode', (tester) async {
          usePhoneView(tester);
          mockClipboard(tester);
          final key = GlobalKey();
          final harness = ChatHarness(
            session: 's1',
            states: {'s1': _dshConversation()},
            usage: const {
              's1': SessionUsage(uncachedInput: 41300, output: 2990, pressureTokens: 68200, contextWindow: 200000),
            },
            settings: AppSettings(loaded: true, apiKey: testKey, foldCompletedTurns: !open),
          );
          await tester.pumpWidget(
            _app(key, brightness, [
              accountWalletBalanceProvider.overrideWithValue(null),
              ...harness.overrides,
            ], const ChatScreen()),
          );
          await _settle(tester);
          await _dump(tester, key, '10-dsh-talk${open ? '-open' : ''}-$mode.png');
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}

class _Known extends KnownAgents {
  @override
  List<KnownAgent> build() => const [
    KnownAgent(id: 'claude', label: 'Claude Agent'),
    KnownAgent(id: 'codex', label: 'Codex', signInMissing: true),
    KnownAgent(id: 'acp:agy', label: 'Antigravity'),
  ];
}

class _FixedAgentHost extends AgentHostController {
  _FixedAgentHost(super.host, this._view);
  final AgentHostView _view;
  @override
  AgentHostView build() => _view;
}
