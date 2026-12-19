import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Socket implements DshGoSocket {
  final input = StreamController<Object?>();
  final sent = <Map<String, Object?>>[];
  List<String>? agree;

  @override
  Stream<Object?> get messages => input.stream;

  @override
  void send(String text) {
    final map = jsonDecode(text) as Map<String, Object?>;
    sent.add(map);
    if (map['t'] == 'hello') {
      input.add(
        jsonEncode({
          't': 'welcome',
          'v': 1,
          'bridge': '0.5.0',
          'conn': 'c1',
          if (map['features'] != null) 'features': agree ?? map['features'],
        }),
      );
    }
  }

  @override
  Future<void> close([int? code]) async {
    if (!input.isClosed) await input.close();
  }
}

class _V15Host {
  _V15Host._(this._server) {
    _server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/' && request.uri.queryParameters['token'] == 't') {
        response
          ..statusCode = 303
          ..headers.set('location', './')
          ..headers.add('set-cookie', 'dsh-auth-k1=v1.sig; Path=/; HttpOnly');
        await response.close();
        return;
      }
      requests.add((request.method, request.uri.toString()));
      await handler(request);
    });
  }

  static Future<_V15Host> start() async => _V15Host._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final requests = <(String, String)>[];
  Future<void> Function(HttpRequest request) handler = (request) async {
    request.response.statusCode = 404;
    await request.response.close();
  };

  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}');
  Future<void> close() => _server.close(force: true);
}

Future<DshClient> _connect(_V15Host host) async {
  final conn = DshConnection(host.baseUri);
  await conn.login('t');
  return DshClient(conn);
}

void main() {
  group('v1.5 scope, backends and surfaces', () {
    test('DshGoSurfaces.all includes all v1.5 surfaces', () {
      for (final s in DshGoSurfaces.v15) {
        expect(DshGoSurfaces.all, contains(s));
      }
      expect(DshGoSurfaces.v15, hasLength(17));
    });

    test('DshGoScope sorts extended fields alphabetically and drops empties', () {
      const scope = DshGoScope(
        sessionId: 'ext:claude:s1',
        path: 'lib/main.dart',
        artifactId: '42:out.pdf',
        hunk: '1:10-20',
        cwd: '/work',
        backend: 'claude',
        turnId: '',
      );
      expect(scope.toJson().keys.toList(), ['artifactId', 'backend', 'cwd', 'hunk', 'path', 'sessionId']);
      expect(scope.toJson()['backend'], 'claude');
      expect(scope.copyWith(cwd: '/next').cwd, '/next');
    });

    test('backends default to dsh and match external/wildcard/specific ids', () {
      expect(dshGoParseBackends(null), ['dsh']);
      expect(dshGoParseBackends(const []), ['dsh']);
      expect(dshGoParseBackends(const ['BAD SPACE']), ['dsh']);
      expect(dshGoMatchesBackend(const ['dsh'], 'dsh'), isTrue);
      expect(dshGoMatchesBackend(const ['dsh'], 'claude'), isFalse);
      expect(dshGoMatchesBackend(const ['external'], 'dsh'), isFalse);
      expect(dshGoMatchesBackend(const ['external'], 'claude'), isTrue);
      expect(dshGoMatchesBackend(const ['external'], 'acp:agy'), isTrue);
      expect(dshGoMatchesBackend(const ['*'], 'dsh'), isTrue);
      expect(dshGoMatchesBackend(const ['*'], 'codex'), isTrue);
      expect(dshGoMatchesBackend(const ['acp:agy'], 'acp:agy'), isTrue);
      expect(dshGoMatchesBackend(const ['acp:agy'], 'claude'), isFalse);
    });
  });

  group('v1.5 contribution models', () {
    test('parses all 17 new surfaces leniently and drops malformed rows', () {
      final plugin = DshGoPlugin.fromJson({
        'pkg': '@acme/power',
        'version': '1.0.0',
        'title': 'Power',
        'wants': ['draft', 'diff'],
        'capabilities': ['canvas', 'hooks', 'before-send', 'attach', 'bogus'],
        'state': 'ok',
        'contributes': {
          'turn.note': [
            {'id': 'tn1', 'ready': true, 'backends': ['external']},
          ],
          'settings.items': [
            {'id': 's1', 'group': 'general', 'kind': 'toggle', 'label': 'Auto', 'defaultValue': true, 'live': true},
            {
              'id': 's2',
              'group': 'ai',
              'kind': 'select',
              'label': 'Mode',
              'options': [
                {'value': 'fast', 'label': 'Fast'},
              ],
            },
            {'id': 'bad', 'group': 'help', 'kind': 'toggle', 'label': 'Nope'},
            {'id': 'bad2', 'group': 'ai', 'kind': 'select', 'label': 'Empty'},
          ],
          'chat.header.actions': [
            {'id': 'h1', 'label': 'Pin', 'icon': 'pin', 'backends': ['*']},
          ],
          'emptyState.starters': [
            {'id': 'st1', 'title': 'Review PR', 'subtitle': 'Inspect diff', 'backends': ['dsh', 'claude']},
          ],
          'quickPanel.entries': [
            {'id': 'qp1', 'label': 'Notes', 'subtitle': 'Open notes', 'panel': 'p1'},
          ],
          'drawer.shortcuts': [
            {'id': 'ds1', 'label': 'Inbox', 'icon': 'mail'},
          ],
          'drawer.sessionBadge': [
            {'id': 'sb1'},
          ],
          'overview.cards': [
            {'id': 'oc1', 'title': 'Metrics', 'live': true},
          ],
          'files.actions': [
            {'id': 'fa1', 'label': 'Lint', 'extensions': ['.dart']},
          ],
          'diff.actions': [
            {'id': 'da1', 'label': 'Explain', 'backends': ['*']},
          ],
          'artifacts.actions': [
            {'id': 'aa1', 'label': 'Upload', 'extensions': ['.pdf']},
          ],
          'terminal.toolbar': [
            {'id': 'tt1', 'label': 'Test'},
          ],
          'composer.commands': [
            {'id': 'cmd1', 'name': 'lint', 'label': 'Lint', 'description': 'Run lint', 'hint': '[path]'},
          ],
          'composer.mentions': [
            {'id': 'm1', 'prefix': 'gh', 'label': 'GitHub'},
          ],
          'message.fences': [
            {'id': 'f1', 'languages': ['ChartSpec'], 'label': 'Chart'},
          ],
          'composer.docks': [
            {'id': 'dk1', 'title': 'Build', 'live': true, 'defaultCollapsed': true},
          ],
          'themes': [
            {
              'id': 'nord',
              'label': 'Nord',
              'extends': 'paper',
              'seed': '#5E81AC',
              'light': {'surface': '#ECEFF4'},
              'dark': {'surface': '#2E3440'},
              'surface': {'preset': 'glass'},
              'bubble': {'userStyle': 'soft', 'corners': 18},
            },
          ],
          'canvases': [
            {
              'id': 'board',
              'title': 'Board',
              'entry': 'index.html',
              'placement': ['session.tab'],
              'presentation': 'sheet',
              'fallbackPanel': 'p1',
              'live': true,
            },
          ],
        },
      })!;

      expect(plugin.capabilities, {'canvas', 'hooks', 'before-send', 'attach'});
      expect(plugin.wants, {'draft', 'diff'});
      expect(plugin.turnNotes, ['tn1']);
      expect(plugin.turnNoteItems.single.supportsBackend('claude'), isTrue);
      expect(plugin.turnNoteItems.single.supportsBackend('dsh'), isFalse);
      expect(plugin.settingsItems.map((e) => e.id), ['s1', 's2']);
      expect(plugin.settingsItems[0].live, isTrue);
      expect(plugin.settingsItems[1].live, isFalse);
      expect(plugin.chatHeaderActions.single.supportsBackend('claude'), isTrue);
      expect(plugin.emptyStateStarters.single.title, 'Review PR');
      expect(plugin.quickPanelEntries.single.panel, 'p1');
      expect(plugin.drawerShortcuts.single.id, 'ds1');
      expect(plugin.drawerSessionBadges.single.id, 'sb1');
      expect(plugin.overviewCards.single.live, isTrue);
      expect(plugin.filesActions.single.extensions, ['.dart']);
      expect(plugin.diffActions.single.supportsBackend('codex'), isTrue);
      expect(plugin.artifactsActions.single.extensions, ['.pdf']);
      expect(plugin.terminalToolbar.single.id, 'tt1');
      expect(plugin.composerCommands.single.takesInput, isTrue);
      expect(plugin.composerMentions.single.prefix, 'gh');
      expect(plugin.messageFences.single.languages, ['chartspec']);
      expect(plugin.composerDocks.single.defaultCollapsed, isTrue);
      expect(plugin.themes.single.extendsTheme, 'paper');
      expect(plugin.themes.single.surface?['preset'], 'glass');
      expect(plugin.canvases.single.isSheet, isTrue);
      expect(plugin.canvases.single.fallbackPanel, 'p1');
    });

    test('effect wire models validate attach, parameterized open, and prompt', () {
      const token = 'abcdefghijklmnopqrstuvwxyz012345';
      expect(
        DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'stage:$token', 'name': 'report.pdf', 'bytes': 128})?.isStage,
        isTrue,
      );
      expect(
        DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'asset:images/a.png', 'name': 'a.png'})?.isAsset,
        isTrue,
      );
      expect(DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'file:///etc/passwd', 'name': 'x'}), isNull);
      expect(DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'asset:../secret', 'name': 'x'}), isNull);
      expect(
        DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'stage:$token', 'name': 'big', 'bytes': 9 * 1024 * 1024}),
        isNull,
      );

      final open = DshGoOpenEffect.fromJson({
        'type': 'open',
        'page': 'canvas:board',
        'params': {'view': 'kanban', 'count': 3},
      })!;
      expect(open.canvas, 'board');
      expect(open.params['view'], 'kanban');

      final prompt = DshGoPromptEffect.fromJson({
        'type': 'prompt',
        'action': 'createIssue',
        'title': 'New issue',
        'promptId': 'prompt_id_1234567890',
        'fields': [
          {'name': '0.title', 'type': 'text', 'label': 'Title', 'required': true, 'default': 'Bug'},
          {'name': 'v1.urgent', 'type': 'toggle', 'label': 'Urgent', 'default': true},
        ],
      })!;
      expect(prompt.fields, hasLength(2));
      expect(prompt.fields[0].name, '0.title');
      expect(prompt.fields[0].kind, 'text');
      expect(prompt.fields[0].defaultValue, 'Bug');
      expect(prompt.fields[1].name, 'v1.urgent');
      expect(prompt.fields[1].defaultValue, isTrue);
      expect(prompt.promptId, 'prompt_id_1234567890');

      // Rejects legacy/wrong wire key `kind`, password fields, >3 fields, and duplicate names.
      expect(
        DshGoPromptEffect.fromJson({
          'type': 'prompt',
          'action': 'wrongKey',
          'title': 'Wrong',
          'fields': [
            {'name': 'a', 'kind': 'text', 'label': 'A'},
          ],
        }),
        isNull,
      );
      expect(
        DshGoPromptEffect.fromJson({
          'type': 'prompt',
          'action': 'login',
          'title': 'Login',
          'fields': [
            {'name': 'pw', 'type': 'password', 'label': 'Password'},
          ],
        }),
        isNull,
      );
      expect(
        DshGoPromptEffect.fromJson({
          'type': 'prompt',
          'action': 'dup',
          'title': 'Dup',
          'fields': [
            {'name': 'a', 'type': 'text', 'label': 'A'},
            {'name': 'a', 'type': 'toggle', 'label': 'A2'},
          ],
        }),
        isNull,
      );

      const inv = DshGoInvocation(
        pkg: 'p',
        id: 'act',
        surface: 'diff.actions',
        diff: '+hello',
        promptId: 'prompt_id_1234567890',
        scope: DshGoScope(sessionId: 's1', path: 'a.dart', hunk: '1:1-2'),
      );
      final encoded = inv.toJson();
      expect((encoded['context'] as Map)['diff'], '+hello');
      expect(encoded['promptId'], 'prompt_id_1234567890');
    });
  });

  group('v1.5 HTTP routes & WS lifecycle events', () {
    test('mentions, fence render, attachments, canvas, lifecycle, storage, and before-send fail-open', () async {
      final host = await _V15Host.start();
      addTearDown(host.close);
      final client = await _connect(host);
      addTearDown(client.close);

      Map<String, Object?>? lastBeforeSendBody;
      host.handler = (req) async {
        final path = req.uri.path;
        final res = req.response;
        if (path == dshGoMentionsQueryPath) {
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'v': 1,
              'items': [
                {'pkg': 'p', 'id': 'm1', 'prefix': 'gh', 'label': '#42', 'insertText': '@[Issue #42](dsh-plugin:p:42)'},
              ],
            }),
          );
        } else if (path == dshGoFenceRenderPath) {
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'v': 1,
              'pkg': 'p',
              'id': 'f1',
              'view': {'v': 2, 'body': []},
              'data': {'n': 1},
              'rev': 'r1',
              'stats': {'bytes': 42, 'nodes': 2, 'depth': 1},
              'issues': [],
            }),
          );
        } else if (path == dshGoBeforeSendPath) {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, Object?>;
          lastBeforeSendBody = body;
          if (body['text'] == 'slow') {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          } else if (body['text'] == 'too-large') {
            res.statusCode = 413;
            res.write(jsonEncode({'v': 1, 'error': {'code': 'too-large'}}));
            await res.close();
            return;
          } else if (body['text'] == 'malformed') {
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'v': 1, 'modifiedText': 'injected', 'warning': 'spoof'}));
            await res.close();
            return;
          }
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({'v': 1, 'allow': false, 'warning': 'Contains secret', 'byPkg': 'p'}));
        } else if (path == dshGoHooksEventPath) {
          res.statusCode = 204;
        } else if (path.startsWith('$dshGoAttachmentsPath/')) {
          res.headers.contentType = ContentType('image', 'png');
          res.add([0x89, 0x50, 0x4E, 0x47]);
        } else if (path.endsWith('/_manifest')) {
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'v': 1,
              'pkg': '@acme/ui',
              'id': 'board',
              'entry': 'index.html',
              'files': [
                {'path': 'index.html', 'bytes': 12, 'mediaType': 'text/html'},
              ],
              'totalBytes': 12,
            }),
          );
        } else if (path.startsWith('$dshGoCanvasPath/')) {
          res.headers.contentType = ContentType.html;
          res.write('<h1>Hi</h1>');
        } else if (req.method == 'DELETE' && path.startsWith('$dshGoStoragePath/')) {
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({'v': 1, 'pkg': '@acme/ui', 'deleted': true}));
        } else {
          res.statusCode = 404;
        }
        await res.close();
      };

      final mentions = await client.queryDshGoMentions(query: '42', prefix: 'gh');
      expect(mentions.items.single.label, '#42');

      final fence = await client.renderDshGoFence(pkg: 'p', id: 'f1', language: 'chartspec', content: '{}');
      expect((fence.bytes, fence.nodes, fence.rev), (42, 2, 'r1'));

      final blocked = await client.runDshGoBeforeSend(
        plugins: const ['p'],
        text: 'api_key=123',
        attachments: [for (var i = 0; i < 20; i++) DshGoAttachmentMeta(name: 'f$i.txt', bytes: i + 1)],
      );
      expect((blocked.allow, blocked.warning, blocked.byPkg), (false, 'Contains secret', 'p'));
      expect((lastBeforeSendBody?['attachments'] as List), hasLength(16));

      // Timeout fails open within client budget (<= 300ms) and attributes timedOut.
      final timedOut = await client.runDshGoBeforeSend(
        plugins: const ['p'],
        text: 'slow',
        timeout: const Duration(milliseconds: 100),
      );
      expect(timedOut.allow, isTrue);
      expect(timedOut.timedOut, ['p']);

      // HTTP 413 and malformed responses missing boolean `allow` fail open without controls or false timeouts.
      final rejected = await client.runDshGoBeforeSend(plugins: const ['p'], text: 'too-large');
      expect((rejected.allow, rejected.modifiedText), (true, null));
      expect(rejected.timedOut, isEmpty);
      final malformed = await client.runDshGoBeforeSend(plugins: const ['p'], text: 'malformed');
      expect((malformed.allow, malformed.modifiedText, malformed.warning), (true, null, null));
      expect(malformed.timedOut, isEmpty);
      expect(DshGoBeforeSendResult.fromJson({'modifiedText': 'x', 'confirmPrompt': 'y'}).modifiedText, isNull);

      // Attachment name limit counts Unicode code points (128 supplementary chars ok, 129 rejected).
      final emoji128 = '\u{1F600}' * 128;
      final emoji129 = '\u{1F600}' * 129;
      expect(DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'asset:a.png', 'name': emoji128})?.name, emoji128);
      expect(DshGoAttachEffect.fromJson({'type': 'attach', 'src': 'asset:a.png', 'name': emoji129}), isNull);

      // Empty plugin list makes zero HTTP requests.
      final countBefore = host.requests.length;
      final skipped = await client.runDshGoBeforeSend(plugins: const [], text: 'hello');
      expect(skipped.allow, isTrue);
      expect(host.requests.length, countBefore);

      expect(await client.sendDshGoLifecycleEvent('session.opened', scope: const DshGoScope(sessionId: 's1')), isTrue);
      expect(await client.sendDshGoLifecycleEvent('unknown.event'), isFalse);

      final attach = await client.readDshGoAttachment(
        'p',
        src: 'stage:abcdefghijklmnopqrstuvwxyz012345',
        stream: 'c1',
      );
      expect(attach.bytes, [0x89, 0x50, 0x4E, 0x47]);

      final manifest = await client.fetchCanvasManifest('@acme/ui', 'board');
      expect(manifest.entry, 'index.html');
      expect(manifest.files.single.bytes, 12);

      final asset = await client.fetchCanvasAsset('@acme/ui', 'board', 'index.html');
      expect(utf8.decode(asset.bytes), '<h1>Hi</h1>');

      expect(await client.deleteDshGoStorage('@acme/ui'), isTrue);
      expect(host.requests.last.$1, 'DELETE');
    });

    test('WS lifecycleEvent requires negotiated hooks feature', () async {
      final socket = _Socket()..agree = ['hooks'];
      final stream = DshGoStream(() async => socket, features: const ['hooks']);
      addTearDown(stream.close);
      await stream.hold();
      expect(stream.lifecycleEvent('session.opened', scope: const DshGoScope(sessionId: 's1', backend: 'dsh')), isTrue);
      expect(stream.lifecycleEvent('bogus.event'), isFalse);
      final frame = socket.sent.lastWhere((m) => m['t'] == 'lifecycle.event');
      expect(frame['event'], 'session.opened');
      expect((frame['scope'] as Map)['sessionId'], 's1');
      stream.release();
    });
  });
}
