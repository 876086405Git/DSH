// Host operation wire behavior through an in-memory AgentChannel; no agent process.
import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket() : this._(StreamController<dynamic>(sync: true));
  _Socket._(this.incoming) : super(incoming.stream);
  final StreamController<dynamic> incoming;
  final sent = <Map<String, Object?>>[];
  Object? result;
  Map<String, Object?>? error;
  void Function(Map<String, Object?>)? handle;
  void push(Map<String, Object?> frame) => incoming.add(jsonEncode(frame));
  void reply(Map<String, Object?> request, Object? value) => push({'id': request['id'], 'ok': true, 'result': value});
  @override
  void add(dynamic data) {
    final request = jsonDecode(data as String) as Map<String, Object?>;
    sent.add(request);
    if (handle != null) { handle!(request); } else if (error != null) {
      push({'id': request['id'], 'ok': false, 'error': error});
    } else { reply(request, result); }
  }
  @override
  Future<void> close([int? code, String? reason]) => incoming.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

(_Socket, AgentChannel) fixture() {
  final socket = _Socket();
  final channel = AgentChannel(() async => socket);
  addTearDown(channel.dispose);
  return (socket, channel);
}

void main() {
  test('backend auth preserves the host view and names one explicit action per request', () async {
    final (socket, channel) = fixture();
    const base = {'backend': 'codex', 'method': 'device-code', 'command': 'codex login --device-auth', 'login': true};
    socket.result = {...base, 'auth': 'missing'};
    final status = await channel.backendAuthStatus('codex');
    expect((status.backend, status.method, status.command, status.canLogin, status.auth), ('codex', 'device-code', 'codex login --device-auth', true, 'missing'));
    socket.result = {...base, 'loginId': 'job', 'state': 'waiting', 'url': 'https://auth.openai.com/codex/device', 'code': 'AB-CD'};
    final waiting = await channel.loginBackend('codex');
    expect((waiting.loginId, waiting.state, waiting.url, waiting.code, waiting.input), ('job', 'waiting', 'https://auth.openai.com/codex/device', 'AB-CD', null));
    socket.result = {...base, 'loginId': 'job', 'state': 'failed', 'error': 'auth-command-failed'};
    final failed = await channel.backendAuthStatus('codex', loginId: 'job');
    expect((failed.state, failed.error, failed.url, failed.code), ('failed', 'auth-command-failed', null, null));
    socket.result = {...base, 'loginId': 'job', 'state': 'cancelled'};
    expect((await channel.cancelBackendLogin('codex', 'job')).state, 'cancelled');
    expect(socket.sent.map((r) => (r['op'], r['backend'], r['action'], r['loginId'])), [
      ('auth', 'codex', 'status', null), ('auth', 'codex', 'login', null), ('auth', 'codex', 'status', 'job'), ('auth', 'codex', 'cancel', 'job'),
    ]);
    socket.result = {'backend': 'acp:agy', 'method': 'paste-code', 'command': 'agy acp --login', 'login': false, 'requiresTerminal': true, 'auth': 'unknown'};
    final terminal = await channel.backendAuthStatus('acp:agy');
    expect((terminal.canLogin, terminal.requiresTerminal, terminal.auth), (false, true, 'unknown'));
  });

  test('agy waits for the code the user brings back, which goes up with its login id', () async {
    final (socket, channel) = fixture();
    const base = {'backend': 'acp:agy', 'method': 'paste-code', 'command': 'agy acp --login', 'login': true};
    const url = 'https://accounts.google.com/o/oauth2/auth?state=s';
    socket.result = {...base, 'loginId': 'job', 'state': 'waiting', 'url': url, 'input': 'code'};
    final waiting = await channel.loginBackend('acp:agy');
    expect((waiting.canLogin, waiting.requiresTerminal, waiting.state, waiting.url, waiting.input, waiting.code),
      (true, false, 'waiting', url, 'code', null));
    socket.result = {...base, 'loginId': 'job', 'state': 'failed', 'error': 'auth-command-failed',
      'tail': ['Error: invalid authorization code [redacted]']};
    final failed = await channel.submitBackendLoginCode('acp:agy', 'job', '4/0Awrong');
    expect((failed.state, failed.input), ('failed', null));
    expect(failed.tail, ['Error: invalid authorization code [redacted]']);
    socket.result = {...base, 'loginId': 'job2', 'state': 'completed'};
    expect((await channel.submitBackendLoginCode('acp:agy', 'job2', '4/0Aright')).state, 'completed');
    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {'op': 'auth', 'backend': 'acp:agy', 'action': 'login'},
      {'op': 'auth', 'backend': 'acp:agy', 'action': 'submit', 'loginId': 'job', 'code': '4/0Awrong'},
      {'op': 'auth', 'backend': 'acp:agy', 'action': 'submit', 'loginId': 'job2', 'code': '4/0Aright'},
    ]);
  });

  test('switching accounts forces a new login; a failed one carries the Host\'s cleaned output', () async {
    final (socket, channel) = fixture();
    const base = {'backend': 'codex', 'method': 'device-code', 'command': 'codex login --device-auth', 'login': true};
    socket.result = {...base, 'loginId': 'job', 'state': 'failed', 'error': 'auth-command-failed', 'tail': ['Error: logout failed', 'exit 1']};
    final failed = await channel.loginBackend('codex', force: true);
    expect((failed.state, failed.error), ('failed', 'auth-command-failed'));
    expect(failed.tail, ['Error: logout failed', 'exit 1']);
    socket.result = {...base, 'loginId': 'job2', 'state': 'starting'};
    expect((await channel.loginBackend('codex')).tail, isEmpty);
    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {'op': 'auth', 'backend': 'codex', 'action': 'login', 'force': true},
      {'op': 'auth', 'backend': 'codex', 'action': 'login'},
    ]);
    socket.result = {'backend': 'claude', 'method': 'host', 'command': 'claude login', 'login': false, 'auth': 'unknown'};
    final claude = await channel.backendAuthStatus('claude');
    expect((claude.method, claude.command, claude.canLogin, claude.requiresTerminal), ('host', 'claude login', false, false));
  });

  test('a session with its own sign-in offers login, which runs on that session', () async {
    expect(AgentSessionCapabilities.fromJson({'auth': {'login': true}}).login, true);
    expect(AgentSessionCapabilities.fromJson({'auth': {'login': false}}).login, false);
    expect(AgentSessionCapabilities.fromJson({}).login, false);
    final (socket, channel) = fixture();
    await channel.login('k1');
    expect(socket.sent.single, {'id': socket.sent.single['id'], 'op': 'auth', 'key': 'k1', 'action': 'login'});
  });

  test('a session that queues input sent during a turn says so; an older Host reads as one that does not', () {
    expect(AgentSessionCapabilities.fromJson({'queues': true}).queues, true);
    expect(AgentSessionCapabilities.fromJson({}).queues, false);
    expect(AgentSessionCapabilities.fromJson({'queues': true}).copyWith(model: 'm').queues, true);
  });

  test('a session flags each control it has; an older Host reads as having none', () {
    const flags = ['goals', 'subagents', 'subagentHistory', 'mcpReconnect', 'mcpToggle', 'rename', 'fork', 'rewind'];
    List<bool> read(AgentSessionCapabilities c) =>
        [c.goals, c.subagents, c.subagentHistory, c.mcpReconnect, c.mcpToggle, c.rename, c.fork, c.rewind];
    final all = AgentSessionCapabilities.fromJson({for (final flag in flags) flag: true});
    expect(read(all), List.filled(flags.length, true));
    expect(read(all.copyWith(mode: 'plan')), List.filled(flags.length, true));
    expect(read(AgentSessionCapabilities.fromJson({})), List.filled(flags.length, false));
  });

  test('goals, subagents, MCP servers and the title go up as one op each', () async {
    final (socket, channel) = fixture();
    socket.result = {};
    await channel.setGoal('k1', 'ship it', tokenBudget: 50000);
    await channel.setGoal('k1', 'ship it');
    await channel.pauseGoal('k1');
    await channel.resumeGoal('k1');
    await channel.clearGoal('k1');
    await channel.reconnectMcpServer('k1', 'github');
    await channel.setMcpServerEnabled('k1', 'github', enabled: false);
    await channel.rename('k1', 'Release prep');
    socket.result = {'stopped': true};
    expect(await channel.stopSubagent('k1', 'task1'), true);
    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {'op': 'goal', 'key': 'k1', 'action': 'set', 'objective': 'ship it', 'tokenBudget': 50000},
      {'op': 'goal', 'key': 'k1', 'action': 'set', 'objective': 'ship it'},
      {'op': 'goal', 'key': 'k1', 'action': 'pause'},
      {'op': 'goal', 'key': 'k1', 'action': 'resume'},
      {'op': 'goal', 'key': 'k1', 'action': 'clear'},
      {'op': 'mcp-reconnect', 'key': 'k1', 'server': 'github'},
      {'op': 'mcp-toggle', 'key': 'k1', 'server': 'github', 'enabled': false},
      {'op': 'rename', 'key': 'k1', 'title': 'Release prep'},
      {'op': 'subagent-stop', 'key': 'k1', 'agentId': 'task1'},
    ]);
  });

  test('a subagent transcript pages back from where the last page began', () async {
    final (socket, channel) = fixture();
    socket.result = {
      'events': [{'type': 'assistant.message', 'parentCallId': 'task1', 'text': 'looked'}],
      'parentAgentId': null, 'uuids': ['u1'], 'hasOlder': true, 'skippedFromStart': 40, 'sourceCursor': 'next',
    };
    final newest = await channel.subagentHistory('k1', 'task1');
    expect((newest.events.single['text'], newest.parentAgentId, newest.hasOlder, newest.skippedFromStart, newest.sourceCursor),
      ('looked', null, true, 40, 'next'));
    socket.result = {'events': [], 'hasOlder': false, 'skippedFromStart': 20};
    final older = await channel.subagentHistory('k1', 'task1', before: newest, count: 20);
    expect((older.events.length, older.hasOlder, older.sourceCursor), (0, false, null));
    expect(socket.sent.map((r) => r['window']), [
      null, {'count': 20, 'skipFromStart': 40, 'sourceCursor': 'next'},
    ]);
  });

  test('context usage asks for the full detail only when told, and keeps the summary shape either way', () async {
    final (socket, channel) = fixture();
    socket.result = {'used': 10, 'max': 100, 'categories': [{'name': 'Messages', 'tokens': 6, 'kind': 'messages'}]};
    final summary = await channel.contextUsage('k1');
    expect((summary.used, summary.max), (10, 100));
    expect(summary.categories, [(name: 'Messages', tokens: 6)]);
    expect([...summary.sections, ...summary.files, ...summary.skills, ...summary.tools], isEmpty);
    socket.result = {
      'used': 10, 'categories': [],
      'sections': [{'name': 'Tone', 'tokens': 2}], 'files': [{'path': '/work/CLAUDE.md', 'tokens': 4}],
      'skills': [{'name': 'review', 'tokens': 1}],
      'tools': [{'name': 'Read', 'tokens': 3}, {'name': 'search', 'tokens': 5, 'server': 'github'}],
    };
    final full = await channel.contextUsage('k1', full: true);
    expect(full.sections, [(name: 'Tone', tokens: 2)]);
    expect(full.files, [(path: '/work/CLAUDE.md', tokens: 4)]);
    expect(full.skills, [(name: 'review', tokens: 1)]);
    expect(full.tools, [(name: 'Read', tokens: 3, server: null), (name: 'search', tokens: 5, server: 'github')]);
    expect(socket.sent.map((r) => r['detail']), [null, 'full']);
  });

  test('a session that takes pictures says how many and how large; they go up as base64 with the input', () async {
    final caps = AgentSessionCapabilities.fromJson({
      'images': {
        'mediaTypes': ['image/png', 'image/jpeg', 7],
        'maxImageBytes': 2097152,
        'maxMessageImageBytes': 2097152,
        'maxImagesPerMessage': 20,
        'maxImageDimension': 2000,
        'maxImagePixels': 4000000,
      },
    });
    final limits = caps.imageLimits!;
    expect(caps.images, true);
    expect(limits.mediaTypes, ['image/png', 'image/jpeg']);
    expect((limits.maxImageBytes, limits.maxImagesPerMessage, limits.maxImageDimension), (2097152, 20, 2000));
    expect(AgentSessionCapabilities.fromJson({'images': null}).images, false);
    expect(AgentSessionCapabilities.fromJson({'images': {'maxImageBytes': 1}}).images, false);
    expect(caps.copyWith(model: 'm').imageLimits, same(limits));

    final (socket, channel) = fixture();
    socket.result = {'accepted': true};
    await channel.submit('k1', 'look', clientMessageId: 'c1');
    await channel.submit('k1', 'look', clientMessageId: 'c2', images: [
      (mediaType: 'image/png', bytes: [1, 2, 3], name: 'a.png'),
      (mediaType: 'image/jpeg', bytes: [4], name: null),
    ]);
    expect(socket.sent.map((r) => r['input']), [
      {'text': 'look', 'clientMessageId': 'c1'},
      {
        'text': 'look',
        'clientMessageId': 'c2',
        'images': [
          {'mediaType': 'image/png', 'base64': 'AQID', 'name': 'a.png'},
          {'mediaType': 'image/jpeg', 'base64': 'BA=='},
        ],
      },
    ]);
  });

  test('a handoff keeps the facts a new agent needs and drops reads and searches', () async {
    final (socket, channel) = fixture();
    socket.result = {
      'goals': [
        {'objective': 'ship it'},
      ],
      'userMessages': [
        {'text': 'fix the build'},
        {'text': ' '},
      ],
      'completed': [
        {'text': 'tests'},
      ],
      'todo': [
        {'text': 'docs'},
      ],
      'files': [
        {'path': 'a.dart', 'kind': 'changed'},
        {'path': 'a.dart', 'kind': 'changed'},
        {'path': 'b.md', 'kind': 'read'},
        {'path': 'c.png', 'kind': 'deliverable'},
      ],
      'verifications': [
        {'title': 'npm test', 'exitCode': 1, 'isError': true},
      ],
    };
    final handoff = await channel.handoff('k1');
    expect(socket.sent.single['op'], 'handoff');
    expect(handoff.goal, 'ship it');
    expect(handoff.userMessages, ['fix the build']);
    expect(handoff.completed, ['tests']);
    expect(handoff.todo, ['docs']);
    expect(handoff.changedFiles, ['a.dart', 'c.png']);
    expect(handoff.checks.single, (title: 'npm test', exitCode: 1, failed: true));
  });

  test('custom agents retain their host ids and literal argument arrays', () async {
    final (socket, channel) = fixture();
    const row = {'id': 'acp:custom-one', 'label': 'Local', 'command': '/a path/agent', 'args': ['--name', 'two words']};
    socket.result = {'agents': [row]};
    final listed = (await channel.customAgents()).single;
    expect((listed.id, listed.label, listed.command), ('acp:custom-one', 'Local', '/a path/agent'));
    socket.result = row;
    final added = await channel.addCustomAgent(label: listed.label, command: listed.command, args: listed.args);
    socket.result = {};
    await channel.removeCustomAgent(added.id);
    expect(socket.sent.map((r) => r['op']), ['custom-agents', 'custom-agent-add', 'custom-agent-remove']);
    expect(socket.sent[1]['agent'], {'label': 'Local', 'command': '/a path/agent', 'args': ['--name', 'two words']});
    expect(socket.sent[2]['backend'], 'acp:custom-one');
  });

  test('API keys: the key goes up once, only its tail comes back, and null switches to the account', () async {
    final (socket, channel) = fixture();
    const key = {'id': 'deepseek', 'name': 'DeepSeek', 'baseUrl': 'https://api.deepseek.com/anthropic', 'model': 'deepseek-flash[1m]', 'keyTail': 'wxyz'};
    socket.result = {'backend': 'claude', 'active': 'deepseek', 'keys': [key]};
    final saved = await channel.saveApiKey('claude', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com/anthropic', key: 'sk-secret');
    expect((saved.active, saved.current?.name, saved.current?.model, saved.current?.keyTail), ('deepseek', 'DeepSeek', 'deepseek-flash[1m]', 'wxyz'));
    socket.result = {'backend': 'claude', 'active': null, 'keys': [key]};
    final account = await channel.useApiKey('claude', null);
    expect((account.active, account.current, account.keys.single.id), (null, null, 'deepseek'));
    await channel.useApiKey('claude', 'deepseek');
    await channel.removeApiKey('claude', 'deepseek');
    await channel.apiKeys('codex');
    // A Gemini key for agy is a name and the key alone.
    await channel.saveApiKey('acp:agy', name: 'Gemini', key: 'AIza-secret');
    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {'op': 'api-key-save', 'backend': 'claude', 'name': 'DeepSeek', 'baseUrl': 'https://api.deepseek.com/anthropic', 'key': 'sk-secret'},
      {'op': 'api-key-use', 'backend': 'claude', 'keyId': null},
      {'op': 'api-key-use', 'backend': 'claude', 'keyId': 'deepseek'},
      {'op': 'api-key-remove', 'backend': 'claude', 'keyId': 'deepseek'},
      {'op': 'api-keys', 'backend': 'codex'},
      {'op': 'api-key-save', 'backend': 'acp:agy', 'name': 'Gemini', 'key': 'AIza-secret'},
    ]);
  });

  test('a backend running on an API key needs no sign-in, whatever its account says', () {
    final row = {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'auth': 'missing'};
    expect(AgentBackendInfo.fromJson(row).signInMissing, true);
    final keyed = AgentBackendInfo.fromJson({...row, 'apiKey': {'id': 'kimi', 'name': 'Kimi'}});
    expect((keyed.signInMissing, keyed.apiKey?.name, keyed.apiKey?.keyTail), (false, 'Kimi', null));
  });

  test('install broadcasts progress before the result, preserves legacy results and closes its stream', () async {
    final socket = _Socket();
    final channel = AgentChannel(() async => socket);
    final closed = Completer<void>();
    final seen = <AgentInstallProgress>[];
    channel.installProgress.listen(seen.add, onDone: closed.complete);
    try {
      final progress = channel.installProgress.first;
      socket.handle = (r) => socket.push({'op': 'install-progress', 'backend': 'codex', 'requestId': r['id'], 'stage': 'output', 'manager': 'npm', 'text': 'working', 'registry': 'https://registry.npmjs.org'});
      var completed = false;
      final install = channel.installBackend('codex').then((value) { completed = true; return value; });
      final event = await progress;
      expect(completed, false);
      expect((event.backend, event.requestId, event.stage, event.manager, event.text, event.registry), ('codex', socket.sent.single['id'], 'output', 'npm', 'working', 'https://registry.npmjs.org'));
      expect(seen.single, same(event));
      socket.reply(socket.sent.single, {'ok': false, 'tail': ['failed']});
      final result = await install;
      expect(result.ok, false);
      expect(result.tail, ['failed']);
      socket.handle = null;
      socket.result = {'ok': true};
      expect((await channel.installBackend('codex')).ok, true);
      expect(socket.sent.map((r) => (r['op'], r['backend'])), [('install', 'codex'), ('install', 'codex')]);
    } finally { await channel.dispose(); }
    await closed.future;
  });

  test('live snapshots, attachments and events retain whole nullable cost reports', () async {
    final (socket, channel) = fixture();
    const zero = {'amount': 0, 'currency': 'JPY', 'source': 'backend'};
    const credit = {'amount': -1.25, 'currency': 'EUR', 'source': 'estimate'};
    socket.result = {'backends': [], 'live': [{'key': 'codex/s', 'cost': zero}, {'key': 'codex/unknown'}]};
    final live = (await channel.list()).live;
    expect((live.first.cost?.amount, live.first.cost?.currency, live.first.cost?.source), (0, 'JPY', 'backend'));
    expect(live.last.cost, null);
    socket.result = {'key': 'codex/s', 'cost': credit};
    final attached = await channel.attach('codex/s');
    expect((attached.session.cost?.amount, attached.session.cost?.currency, attached.session.cost?.source), (-1.25, 'EUR', 'estimate'));
    for (final fields in <Map<String, Object?>>[{'cost': zero}, {'cost': credit}, {'cost': null}, {}]) {
      final next = channel.pushes.first;
      socket.push({'op': 'events', 'key': 'codex/s', 'events': [], ...fields});
      final cost = ((await next) as AgentEventsPush).cost;
      final raw = fields['cost'] as Map<String, Object?>?;
      expect((cost?.amount, cost?.currency, cost?.source), (raw?['amount'], raw?['currency'], raw?['source']));
    }
  });

  test('inventory keeps what each row names, and instruction files go up and come back by path', () async {
    final (socket, channel) = fixture();
    socket.result = {
      'mcpServers': [{'name': 'github', 'status': 'connected', 'toolCount': 12, 'scope': 'user'}, {'name': 'figma', 'status': 'needs-auth', 'toolCount': null, 'scope': null}, {'status': 'failed'}],
      'skills': [{'name': 'pdf', 'description': 'Read PDFs', 'scope': 'user'}],
      'subagents': [{'name': 'reviewer'}],
      'instructionFiles': [{'path': '/w/CLAUDE.md', 'scope': 'project', 'exists': false}],
    };
    final inventory = await channel.inventory('claude/s');
    expect(inventory.mcpServers.map((s) => (s.name, s.status, s.toolCount, s.scope)), [('github', 'connected', 12, 'user'), ('figma', 'needs-auth', null, null)]);
    expect((inventory.skills.single.description, inventory.subagents.single.description), ('Read PDFs', null));
    expect(inventory.instructionFiles.map((f) => (f.path, f.scope, f.exists)), [('/w/CLAUDE.md', 'project', false)]);
    socket.result = {'path': '/w/CLAUDE.md', 'text': '# Notes'};
    expect(await channel.instructionFile('claude/s', '/w/CLAUDE.md'), '# Notes');
    socket.result = {'path': '/w/CLAUDE.md'};
    await channel.saveInstructionFile('claude/s', '/w/CLAUDE.md', '# Notes\n');
    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {'op': 'inventory', 'key': 'claude/s'},
      {'op': 'instruction-file', 'key': 'claude/s', 'path': '/w/CLAUDE.md'},
      {'op': 'instruction-file-save', 'key': 'claude/s', 'path': '/w/CLAUDE.md', 'text': '# Notes\n'},
    ]);
  });

  test('a file goes up whole or in chunks a frame carries, and comes back as its path on the Host', () async {
    final (socket, channel) = fixture();
    socket.result = {'upload': 'u1', 'path': '/w/.dsh-go/uploads/a.bin'};
    expect(await channel.putFile('claude/s', 'a.bin', Uint8List(3)), '/w/.dsh-go/uploads/a.bin');
    expect(await channel.putFile('claude/s', 'a.bin', Uint8List(5 * 1024 * 1024)), '/w/.dsh-go/uploads/a.bin');
    expect(socket.sent.map((r) => (r['op'], r['name'], base64Decode(r['data']! as String).length, r['upload'], r['more'])), [
      ('put-file', 'a.bin', 3, null, null),
      ('put-file', 'a.bin', 2 * 1024 * 1024, null, true),
      ('put-file', 'a.bin', 2 * 1024 * 1024, 'u1', true),
      ('put-file', 'a.bin', 1024 * 1024, 'u1', null),
    ]);
  });

  test('a preview is the saved history; null says the Host could not read it, not that it is empty', () async {
    final (socket, channel) = fixture();
    socket.result = {'events': [{'type': 'user.message', 'id': 'u1', 'text': 'hi'}], 'hasEarlier': true};
    final preview = await channel.preview('claude', 's1', cwd: '/work');
    expect((preview!.events.single['id'], preview.hasEarlier), ('u1', true));
    expect(socket.sent.single, {'id': 1, 'op': 'preview', 'backend': 'claude', 'sessionId': 's1', 'cwd': '/work'});
    socket.result = null;
    expect(await channel.preview('claude', 's2'), isNull);
    socket.result = {'events': <Object?>[], 'hasEarlier': false};
    expect((await channel.preview('claude', 's3'))!.events, isEmpty);
  });

  test('model channels: one key, who can use it and who does; changes name the channel, never the request', () async {
    final (socket, channel) = fixture();
    const row = {'id': 'deepseek', 'name': 'DeepSeek', 'endpoints': {'anthropic': 'https://api.deepseek.com/anthropic'},
      'models': ['deepseek-chat'], 'keyTail': 'wxyz', 'piProvider': 'deepseek', 'dsh': 'custom-deepseek',
      'fits': ['claude', 'acp:pi'], 'uses': ['claude']};
    socket.result = {'channels': [row], 'targets': [
      {'backend': 'claude', 'label': 'Claude Agent', 'installed': true, 'mode': 'one', 'account': 'missing'},
      {'backend': 'acp:pi', 'label': 'Pi', 'installed': true, 'mode': 'many', 'account': 'unknown'}]};
    final all = await channel.modelChannels();
    final one = all.channels.single;
    expect((one.keyTail, one.piProvider, one.dsh), ('wxyz', 'deepseek', 'custom-deepseek'));
    expect([one.fits, one.uses], [{'claude', 'acp:pi'}, {'claude'}]);
    expect(all.targets.map((t) => (t.backend, t.many, t.account)), [('claude', false, 'missing'), ('acp:pi', true, 'unknown')]);
    expect(all.usedBy('claude')?.id, 'deepseek');
    socket.result = {'channel': row};
    await channel.saveModelChannel(name: 'DeepSeek', endpoints: one.endpoints, models: one.models, key: 'sk-test');
    await channel.saveModelChannel(id: 'deepseek', name: 'DeepSeek', endpoints: one.endpoints);
    await channel.useModelChannel('deepseek', 'acp:pi', on: true);
    await channel.noteModelChannelDsh('deepseek', null);
    await channel.removeModelChannel('deepseek');
    socket.result = {'models': ['a', 'b']};
    expect(await channel.listChannelModels(one.endpoints, key: 'sk-test'), ['a', 'b']);
    expect(await channel.listChannelModels(one.endpoints, id: 'deepseek'), ['a', 'b']);
    expect(socket.sent.skip(6).map((r) => (r['op'], r['channelId'], r['key'])), [
      ('channel-models', null, 'sk-test'), ('channel-models', 'deepseek', null)]);
    expect(socket.sent.last['endpoints'], one.endpoints);
    expect(socket.sent.skip(1).take(5).map((r) => (r['op'], r['channelId'], r['key'], r['backend'], r['on'], r.containsKey('route'))), [
      ('channel-save', null, 'sk-test', null, null, false), ('channel-save', 'deepseek', null, null, null, false),
      ('channel-use', 'deepseek', null, 'acp:pi', true, false), ('channel-dsh', 'deepseek', null, null, null, true),
      ('channel-remove', 'deepseek', null, null, null, false),
    ]);
  });

  test('outer request failures stay exceptions and never become successful operation results', () async {
    final (socket, channel) = fixture();
    socket.error = {'code': 'unsupported', 'message': 'host refused'};
    final failure = throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'agent-backends/unsupported').having((e) => e.message, 'message', 'host refused'));
    await expectLater(channel.loginBackend('other'), failure);
    await expectLater(channel.installBackend('other'), failure);
    expect(socket.sent.length, 2);
  });

  test('setMode returns effective mode and synthetic flag, defaulting safely for older Hosts', () async {
    final (socket, channel) = fixture();
    socket.result = {'mode': 'bypassPermissions', 'synthetic': true};
    expect(await channel.setMode('claude/s1', 'bypassPermissions'), (mode: 'bypassPermissions', synthetic: true));

    socket.result = {'mode': 'acceptEdits'};
    expect(await channel.setMode('claude/s1', 'acceptEdits'), (mode: 'acceptEdits', synthetic: false));

    // Older Hosts return an empty map `{}`.
    socket.result = <String, Object?>{};
    expect(await channel.setMode('claude/s1', 'plan'), (mode: 'plan', synthetic: false));

    expect(socket.sent.map((r) => (r['op'], r['key'], r['mode'])), [
      ('mode', 'claude/s1', 'bypassPermissions'),
      ('mode', 'claude/s1', 'acceptEdits'),
      ('mode', 'claude/s1', 'plan'),
    ]);
  });

  test('create and resume pass optional mode and parse syntheticBypass capabilities', () async {
    final (socket, channel) = fixture();
    socket.handle = (r) {
      if (r['op'] == 'link') {
        socket.push({'id': r['id'], 'ok': false, 'error': {'code': 'unknown-op', 'message': 'no links'}});
        return;
      }
      socket.reply(r, {
        'key': 'claude/s1',
        'backendId': 'claude',
        'sessionId': 's1',
        'cwd': '/w',
        'status': 'idle',
        'capabilities': {
          'permissions': true,
          'modes': {
            'current': 'bypassPermissions',
            'options': [
              {'id': 'default', 'label': 'Default'},
              {'id': 'bypassPermissions', 'label': 'Bypass'},
            ],
          },
          'syntheticBypass': true,
        },
        'events': <Object?>[],
      });
    };
    final created = await channel.create('claude', cwd: '/w', mode: 'bypassPermissions');
    expect((created.capabilities.mode, created.capabilities.syntheticBypass), ('bypassPermissions', true));
    expect(created.capabilities.copyWith(mode: 'default', syntheticBypass: false).syntheticBypass, isFalse);

    final resumed = await channel.resume('claude', 's1', cwd: '/w', mode: 'acceptEdits');
    expect(resumed.capabilities.syntheticBypass, isTrue);

    final opens = socket.sent.where((r) => r['op'] == 'open').toList();
    expect(opens.map((r) => r['mode']), ['bypassPermissions', 'acceptEdits']);

    // Also supports top-level syntheticBypass on attachment snapshot.
    final fromTop = AgentAttachment.fromJson({'key': 'claude/s2', 'syntheticBypass': true, 'capabilities': {}});
    expect(fromTop.capabilities.syntheticBypass, isTrue);
  });

  test('respondPermission includes non-empty reject message and omits blank ones', () async {
    final (socket, channel) = fixture();
    socket.result = <String, Object?>{};
    await channel.respondPermission('claude/s1', 'p1', 'reject', message: 'not now');
    await channel.respondPermission('claude/s1', 'p2', 'reject', message: '   ');
    expect(socket.sent.map((r) => r['decision']), [
      {'kind': 'reject', 'message': 'not now'},
      {'kind': 'reject'},
    ]);
  });

  test('setMode over remote carrier returns {mode, synthetic} and falls back cleanly on {}', () async {
    final calls = <Map<String, Object?>>[];
    Object? nextResult = {'mode': 'bypassPermissions', 'synthetic': true};
    final carrier = _RemoteCarrier((endpoint, args) {
      expect(endpoint, agentBackendsCallEndpoint);
      final req = (args['request']! as Map).cast<String, Object?>();
      calls.add(req);
      return {'ok': true, 'result': nextResult};
    });
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final channel = client.openAgentChannel();
    addTearDown(channel.dispose);

    expect(await channel.setMode('claude/s1', 'bypassPermissions'), (mode: 'bypassPermissions', synthetic: true));
    nextResult = <String, Object?>{};
    expect(await channel.setMode('claude/s1', 'default'), (mode: 'default', synthetic: false));
    expect(calls, [
      {'op': 'mode', 'key': 'claude/s1', 'mode': 'bypassPermissions'},
      {'op': 'mode', 'key': 'claude/s1', 'mode': 'default'},
    ]);
  });
}

class _RemoteCarrier extends DshCarrier {
  _RemoteCarrier(this._onCall);

  final Object? Function(String endpoint, Map<String, Object?> args) _onCall;

  @override
  String get kind => 'remote-test';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      RpcOk(_onCall(endpoint, args));

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Future.error(const DshTransportException('no mux'));

  @override
  Future<void> close() async {}
}
