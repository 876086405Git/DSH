import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/plugins/native/native_capabilities.dart';
import 'package:dsh_app/plugins/native/native_effects.dart';
import 'package:dsh_app/plugins/native/native_file_platform.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_platform.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/plugins/native/native_surface.dart';
import 'package:dsh_app/state/agent_backend_state.dart' show agentBackendChoiceProvider, AgentBackendChoiceController;
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/attachments.dart' show DraftAttachment;
import 'package:dsh_app/state/chat_reveal.dart';
import 'package:dsh_app/state/chat_state.dart' show ChatState;
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/files/files_page.dart';
import 'package:dsh_app/ui/plugins/native/native_message_scope.dart';
import 'package:dsh_app/ui/plugins/native/native_plugin_section.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui/session/session_artifacts.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/support/harness.dart';
import 'support.dart';

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _FixedAgentChoice extends AgentBackendChoiceController {
  _FixedAgentChoice(this._choice);
  final String? _choice;
  @override
  String? build() => _choice;
}

Map<String, Object?> _v15Plugin(
  String pkg, {
  String title = 'Power',
  List<String> wants = const [],
  List<String> capabilities = const [],
  Map<String, Object?> extraContributes = const {},
}) => {
  'pkg': pkg,
  'version': '1.0.0',
  'title': title,
  'wants': wants,
  'capabilities': capabilities,
  'state': 'ok',
  'native': true,
  'contributes': {
    'composer.actions': [
      {'id': 'act', 'label': 'Run', 'ready': true, 'backends': ['*']},
    ],
    'message.actions': const [],
    'composer.strip': const [],
    'panels': [
      {'id': 'fallback', 'title': 'Fallback', 'ready': true, 'live': false, 'placement': ['session.tab']},
    ],
    ...extraContributes,
  },
  'issues': const [],
};

DshGoContributions _v15Contributions(List<Map<String, Object?>> plugins) =>
    DshGoContributions.fromJson({'v': 1, 'bridge': '0.5.0', 'rev': 'r15', 'limits': {}, 'plugins': plugins})!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugNativeCanvasWebView = null;
  });
  tearDown(() => debugNativeCanvasWebView = null);

  group('models, pins, before-send consent, and backend filtering', () {
    test('all 24 NativeSurface entries resolve labels and backend filters', () {
      for (final surface in NativeSurface.values) {
        expect(surface.label, isNotEmpty, reason: surface.wire);
        expect(NativeSurface.byWire(surface.wire), surface);
      }

      final raw = _v15Contributions([
        _v15Plugin(
          'p1',
          wants: ['draft', 'diff'],
          capabilities: ['canvas', 'hooks', 'before-send', 'attach'],
          extraContributes: {
            'chat.header.actions': [
              {'id': 'h1', 'label': 'All', 'icon': 'pin', 'ready': true, 'backends': ['*']},
            ],
            'composer.docks': [
              {'id': 'dk1', 'title': 'Build', 'ready': true, 'live': true, 'backends': ['external']},
            ],
            'composer.commands': [
              {'id': 'c1', 'name': 'lint', 'label': 'Lint', 'description': 'Run', 'ready': true},
            ],
            'themes': [
              {'id': 'nord', 'label': 'Nord'},
            ],
            'canvases': [
              {'id': 'board', 'title': 'Board', 'fallbackPanel': 'fallback', 'ready': true},
            ],
          },
        ),
      ]);
      final shaped = nativeContributionsFrom(raw, features: {'canvas', 'hooks', 'before-send', 'attach'});
      final p = shaped.plugin('p1')!;
      expect(p.wantsDiff, isTrue);
      expect(p.hasV15Surface, isTrue);
      expect(p.declared, containsAll([
        NativeSurface.chatHeaderActions,
        NativeSurface.composerDocks,
        NativeSurface.composerCommands,
        NativeSurface.themes,
        NativeSurface.canvases,
      ]));
      expect(p.composerDocks.single.supportsBackend('dsh'), isFalse);
      expect(p.composerDocks.single.supportsBackend('claude'), isTrue);
      expect(p.themes.single.qualifiedId, 'plugin:p1:nord');
    });

    test('NativeSurfacePins enforces maxPins and sorts pinned plugins first', () async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin('a', extraContributes: {'composer.docks': [{'id': 'd1', 'title': 'A', 'ready': true}]}),
          _v15Plugin('b', extraContributes: {'composer.docks': [{'id': 'd2', 'title': 'B', 'ready': true}]}),
          _v15Plugin('c', extraContributes: {'composer.docks': [{'id': 'd3', 'title': 'C', 'ready': true}]}),
        ]),
      );
      final container = ProviderContainer(
        overrides: [...nativeOverrides(bridge), nativeLocaleProvider.overrideWithValue('zh-CN')],
      );
      addTearDown(container.dispose);
      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      await container.read(nativeRawContributionsProvider.future);

      final pins = container.read(nativeSurfacePinsProvider.notifier);
      expect(await pins.setPinned(HostRef.local, 'c', NativeSurface.composerDocks, true), isTrue);
      expect(await pins.setPinned(HostRef.local, 'b', NativeSurface.composerDocks, true), isTrue);
      expect(await pins.setPinned(HostRef.local, 'a', NativeSurface.composerDocks, true), isFalse);

      final docks = container.read(nativeComposerDocksProvider('dsh'));
      expect(docks.map((d) => d.package), ['c', 'b']);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(NativeSurfacePins.prefsKey), contains('composer.docks'));
    });

    test('beforeSend consent is OFF by default and persists when enabled', () async {
      final bridge = FakeBridge(_v15Contributions([_v15Plugin('guard', capabilities: ['before-send'])]));
      final container = ProviderContainer(
        overrides: [...nativeOverrides(bridge), nativeLocaleProvider.overrideWithValue('zh-CN')],
      );
      addTearDown(container.dispose);
      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      await container.read(nativeRawContributionsProvider.future);

      expect(container.read(nativeAuthorizedBeforeSendPluginsProvider), isEmpty);
      await container.read(nativeBeforeSendConsentProvider.notifier).setAllowed(HostRef.local, 'guard', true);
      expect(container.read(nativeAuthorizedBeforeSendPluginsProvider), ['guard']);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(NativeBeforeSendConsents.prefsKey), contains('local:local|guard'));
    });

    test('pure agent-host desktop mode does not cold-boot activeConnectionProvider', () {
      var connectionBuilt = false;
      final container = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.thisComputer)),
          agentBackendChoiceProvider.overrideWith(() => _FixedAgentChoice('claude')),
          activeConnectionProvider.overrideWith((ref) {
            connectionBuilt = true;
            return const AsyncData(null);
          }),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(nativeBridgeProvider), isNull);
      expect(connectionBuilt, isFalse);
    });

    test('connections with hasDsh == false return null nativeBridgeProvider', () {
      final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:9')));
      addTearDown(client.close);
      final container = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(LocalHost.new),
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'h1', hasDsh: false)),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(nativeBridgeProvider), isNull);
    });
  });

  group('v1.5 effects parsing and capability discovery', () {
    test('validates attach, prompt, and parameterized open including terminal newline rejection', () {
      final issues = <NativeIssue>[];
      final effects = parseNativeEffects([
        {'type': 'attach', 'src': 'asset:doc.txt', 'name': 'doc.txt'},
        {'type': 'open', 'page': 'terminal', 'params': {'cwd': '/work', 'initialInput': 'git status'}},
        {'type': 'open', 'page': 'terminal', 'params': {'initialInput': 'rm -rf /\n'}},
        {'type': 'open', 'page': 'session', 'params': {'sessionId': 's2'}},
        {'type': 'open', 'page': 'session'},
        {'type': 'open', 'page': 'files', 'params': {'path': '../etc/passwd'}},
        {'type': 'open', 'page': 'canvas:board', 'params': {'tab': 'a'}},
        {
          'type': 'prompt',
          'action': 'ask',
          'title': 'Need details',
          'promptId': 'prompt_id_1234567890',
          'fields': [
            {'name': '0.msg', 'type': 'text', 'label': 'Message', 'required': true, 'default': 'hi'},
          ],
        },
        {
          'type': 'prompt',
          'action': 'bad',
          'title': 'Secret',
          'fields': [
            {'name': 'pw', 'type': 'password', 'label': 'PW'},
          ],
        },
      ], issues);

      expect(effects.map((e) => e.runtimeType), [AttachEffect, OpenEffect, OpenEffect, OpenEffect, PromptEffect]);
      expect((effects[1] as OpenEffect).params['initialInput'], 'git status');
      expect((effects[2] as OpenEffect).page, 'session');
      expect((effects[3] as OpenEffect).canvas, 'board');
      expect((effects[4] as PromptEffect).effect.fields.single.defaultValue, 'hi');
      expect(issues, hasLength(4));
    });

    test('capability discovery toggles canvas by WebView availability on v1.5 bridge', () async {
      debugNativeCanvasWebView = false;
      final bridge = FakeBridge(_v15Contributions([_v15Plugin('p', capabilities: ['canvas', 'hooks'])]));
      final container = ProviderContainer(
        overrides: [...nativeOverrides(bridge), nativeLocaleProvider.overrideWithValue('zh-CN')],
      );
      addTearDown(container.dispose);
      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      final sub = container.listen(nativeCapabilityDiscoveryProvider, (_, _) {});
      await container.read(nativeRawContributionsProvider.future);
      await container.read(nativeCapabilityDiscoveryProvider.future);
      expect(container.read(nativeFeatureStateProvider), containsAll(['hooks', 'before-send', 'attach', 'prompt', 'open-params']));
      expect(container.read(nativeFeatureStateProvider), isNot(contains('canvas')));
      sub.close();

      debugNativeCanvasWebView = true;
      container.invalidate(nativeCapabilityDiscoveryProvider);
      await container.read(nativeCapabilityDiscoveryProvider.future);
      expect(container.read(nativeFeatureStateProvider), contains('canvas'));
    });
  });

  group('DesktopNativeFilePlatform', () {
    const effect = PickFileEffect(
      request: '12345678901234567890123456789012',
      action: 'picked',
      images: false,
      maxFiles: 2,
      maxBytes: 16,
      maxTotalBytes: 24,
    );

    test('reads selected regular files, enforces size budgets, rejects dirs, and honors cancel', () async {
      final dir = await Directory.systemTemp.createTemp('dsh_desktop_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      final regular = File('${dir.path}/note.txt')..writeAsBytesSync(utf8.encode('hello'));

      final platform = DesktopNativeFilePlatform(
        picker: ({required multiple, required images}) async => [
          DesktopPickedFile(
            name: 'note.txt',
            path: regular.path,
            length: 5,
            openRead: () => regular.openRead(),
          ),
        ],
      );
      expect(await platform.supported(), isTrue);
      final selected = await platform.pick(effect);
      expect(selected, hasLength(1));
      expect(selected.single.mediaType, 'text/plain');
      final chunks = await selected.single.openRead().toList();
      expect(utf8.decode(chunks.expand((c) => c).toList()), 'hello');

      // Cancelling revokes active lease so late reads yield nothing.
      await platform.cancel(effect.request);
      expect(await selected.single.openRead().toList(), isEmpty);

      // Rejects non-regular directory path.
      final dirPlatform = DesktopNativeFilePlatform(
        picker: ({required multiple, required images}) async => [
          DesktopPickedFile(name: 'dir', path: dir.path, length: 0, openRead: () => const Stream.empty()),
        ],
      );
      await expectLater(
        () => dirPlatform.pick(effect),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid-file')),
      );

      // Rejects files exceeding maxBytes.
      final bigPlatform = DesktopNativeFilePlatform(
        picker: ({required multiple, required images}) async => [
          DesktopPickedFile(name: 'big.txt', length: 100, openRead: () => const Stream.empty()),
        ],
      );
      await expectLater(
        () => bigPlatform.pick(effect),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'too-large')),
      );
    });
  });

  group('widget flows: prompt sheet, attach effect, canvas fallback, and plugin settings UI', () {
    testWidgets('prompt sheet collects values, submits with promptId, and rejects nested prompt', (tester) async {
      usePhoneView(tester);
      final bridge = FakeBridge(_v15Contributions([_v15Plugin('p')]));
      var calls = 0;
      bridge.answer = (inv) {
        calls++;
        if (calls == 1) {
          return const DshGoInvokeResult(
            effects: [
              {
                'type': 'prompt',
                'action': 'create',
                'title': 'Create note',
                'promptId': 'prompt_id_1234567890',
                'fields': [
                  {'name': 'title', 'type': 'text', 'label': 'Title', 'required': true},
                  {'name': 'pin', 'type': 'toggle', 'label': 'Pin', 'default': true},
                ],
              },
            ],
          );
        }
        // Nested prompt in callback must be dropped as bad-effect.
        return const DshGoInvokeResult(
          effects: [
            {
              'type': 'prompt',
              'action': 'loop',
              'title': 'Again',
              'fields': [
                {'name': 'x', 'type': 'text', 'label': 'X'},
              ],
            },
          ],
        );
      };

      final composer = FakeComposer();
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: withComposer(
              composer,
              Consumer(
                builder: (context, ref, _) {
                  ref.watch(nativeContributionsProvider);
                  return ElevatedButton(
                    onPressed: () => unawaited(
                      runNativeTap(
                        context,
                        ref,
                        package: 'p',
                        surface: NativeSurface.composerActions,
                        id: 'act',
                        scope: const DshGoScope(sessionId: 's1'),
                      ),
                    ),
                    child: const Text('Go'),
                  );
                },
              ),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester);

      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(find.text('Create note'), findsOneWidget);
      expect(find.text('来自「Power」'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('native-prompt-field-title')), 'Hello');
      await tester.tap(find.byKey(const ValueKey('native-prompt-submit')));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(2));
      final callback = bridge.invocations.last;
      expect(callback.action, 'create');
      expect(callback.promptId, 'prompt_id_1234567890');
      expect(callback.userGesture, isTrue);
      expect(callback.value, {'submitted': true, 'values': {'title': 'Hello', 'pin': true}});
      // No second prompt sheet opened.
      expect(find.text('Again'), findsNothing);
    });

    testWidgets('attach effect sniffs bytes and injects into composer without auto-sending', (tester) async {
      usePhoneView(tester);
      final bridge = FakeBridge(_v15Contributions([_v15Plugin('p', capabilities: ['attach'])]));
      bridge.attachments['p|asset:chart.png'] = DshGoBinary(
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        'image/png',
      );
      bridge.answer = (_) => const DshGoInvokeResult(
        effects: [
          {'type': 'attach', 'src': 'asset:chart.png', 'name': 'chart.png'},
        ],
      );

      final composer = FakeComposer();
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: withComposer(
              composer,
              Consumer(
                builder: (context, ref, _) {
                  ref.watch(nativeContributionsProvider);
                  return ElevatedButton(
                    onPressed: () => unawaited(
                      runNativeTap(
                        context,
                        ref,
                        package: 'p',
                        surface: NativeSurface.composerActions,
                        id: 'act',
                        scope: const DshGoScope(sessionId: 's1'),
                      ),
                    ),
                    child: const Text('Attach'),
                  );
                },
              ),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester);
      await tester.tap(find.text('Attach'));
      await pumpFrames(tester);

      expect(composer.attached, hasLength(1));
      expect(composer.attached.single.name, 'chart.png');
      expect(composer.attached.single.isImage, isTrue);
    });

    testWidgets('canvas open calls opener when supported and falls back to panel otherwise', (tester) async {
      usePhoneView(tester);
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'p',
            capabilities: ['canvas'],
            extraContributes: {
              'canvases': [
                {'id': 'board', 'title': 'Board', 'fallbackPanel': 'fallback', 'ready': true},
              ],
            },
          ),
        ]),
      );
      bridge.answer = (_) => const DshGoInvokeResult(
        effects: [
          {'type': 'open', 'page': 'canvas:board', 'params': {'tab': 'main'}},
        ],
      );

      NativeCanvas? opened;
      Map<String, Object?>? openedParams;
      debugNativeCanvasWebView = true;

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: withRef(
              (ref) {
                ref.watch(nativeContributionsProvider);
                return Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => unawaited(
                      runNativeTap(context, ref, package: 'p', surface: NativeSurface.composerActions, id: 'act'),
                    ),
                    child: const Text('OpenCanvas'),
                  ),
                );
              },
            ),
          ),
          overrides: [
            ...nativeOverrides(bridge),
            nativeCanvasOpenerProvider.overrideWithValue((
              context,
              ref,
              canvas, {
              sessionId,
              backend = 'dsh',
              params = const {},
            }) async {
              opened = canvas;
              openedParams = params;
            }),
          ],
        ),
      );
      await pumpFrames(tester);
      await tester.tap(find.text('OpenCanvas'));
      await pumpFrames(tester);
      expect(opened?.id, 'board');
      expect(openedParams, {'tab': 'main'});

      // When WebView is unavailable, openNativeCanvas falls back to `fallbackPanel` seamlessly.
      debugNativeCanvasWebView = false;
      opened = null;
      bridge.views['p/fallback'] = const DshGoView(
        pkg: 'p',
        id: 'fallback',
        title: 'Fallback',
        view: {
          'type': 'stack',
          'children': [
            {'type': 'text', 'text': 'Fallback Panel Body'},
          ],
        },
      );
      await tester.tap(find.text('OpenCanvas'));
      await tester.pumpAndSettle();
      expect(opened, isNull);
      expect(find.text('Fallback Panel Body'), findsOneWidget);
    });

    testWidgets('NativePluginSection shows v1.5 surface switches, pin row, and before-send opt-in', (tester) async {
      usePhoneView(tester);
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'p',
            capabilities: ['before-send'],
            extraContributes: {
              'composer.docks': [
                {'id': 'dk1', 'title': 'Build', 'ready': true},
              ],
            },
          ),
        ]),
      );
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: SingleChildScrollView(child: NativePluginSection(package: 'p')),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester);

      expect(find.byKey(const ValueKey('native-switch-composer.docks')), findsOneWidget);
      expect(find.byKey(const ValueKey('native-pin-composer.docks')), findsOneWidget);
      expect(find.byKey(const ValueKey('native-switch-before-send')), findsOneWidget);

      final container = ProviderScope.containerOf(tester.element(find.byType(NativePluginSection)));
      expect(container.read(nativeBeforeSendAllowedProvider('p')), isFalse);
      await tester.tap(find.byKey(const ValueKey('native-switch-before-send')));
      await pumpFrames(tester);
      expect(container.read(nativeBeforeSendAllowedProvider('p')), isTrue);
    });

    testWidgets('NativeMessageScope exposes session, message and backend to descendants', (tester) async {
      NativeMessageScope? found;
      await tester.pumpWidget(
        NativeMessageScope(
          sessionId: 'ext:claude:s1',
          messageId: 'm42',
          backend: 'claude',
          child: Builder(
            builder: (context) {
              found = NativeMessageScope.maybeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect((found?.sessionId, found?.messageId, found?.backend), ('ext:claude:s1', 'm42', 'claude'));
    });

    test('ComposerInsert.attachments preserves attachment list for cross-page attach', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final draft = DraftAttachment.sniff('a.txt', Uint8List.fromList([65, 66]));
      container.read(composerInsertProvider.notifier).request(ComposerInsert.attachments([draft], sessionId: 's1'));
      final taken = container.read(composerInsertProvider.notifier).take();
      expect(taken?.sessionId, 's1');
      expect(taken?.attachments, [draft]);
      expect(container.read(composerInsertProvider), isNull);
    });

    test('drawer.sessionBadge uses one host-level subscription per plugin', () async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'badge-plugin',
            extraContributes: {
              'drawer.sessionBadge': [
                {'id': 'status', 'ready': true},
              ],
            },
          ),
        ]),
      );
      final container = ProviderContainer(
        overrides: [...nativeOverrides(bridge), nativeLocaleProvider.overrideWithValue('zh-CN')],
      );
      addTearDown(container.dispose);
      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      await container.read(nativeRawContributionsProvider.future);

      final s1Sub = container.listen(nativeSessionBadgeProvider('s1'), (_, _) {});
      final s2Sub = container.listen(nativeSessionBadgeProvider('s2'), (_, _) {});
      addTearDown(s1Sub.close);
      addTearDown(s2Sub.close);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final subs = bridge.socket.sent.where((m) => m['t'] == 'sub' && m['id'] == 'status').toList();
      expect(subs, hasLength(1), reason: 'must share 1 host-level subscription across all session rows');
      final subId = subs.single['sub'] as String;
      bridge.socket.push({
        't': 'data',
        'sub': subId,
        'rev': 'r1',
        'data': {
          's1': {'text': 'PR #42', 'tone': 'accent'},
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(container.read(nativeSessionBadgeProvider('s1'))?.text, 'PR #42');
      expect(container.read(nativeSessionBadgeProvider('s2')), isNull);
    });

    test('turn.note preserves backends and filters subscriptions per backend', () async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'note-plugin',
            extraContributes: {
              'turn.note': [
                {'id': 'ext-note', 'ready': true, 'backends': ['external']},
              ],
            },
          ),
        ]),
      );
      final container = ProviderContainer(
        overrides: [...nativeOverrides(bridge), nativeLocaleProvider.overrideWithValue('zh-CN')],
      );
      addTearDown(container.dispose);
      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      await container.read(nativeRawContributionsProvider.future);

      final dshSub = container.listen(nativeTurnNoteProvider(('s1', 0)), (_, _) {});
      addTearDown(dshSub.close);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bridge.sockets.expand((s) => s.sent).where((m) => m['t'] == 'sub' && m['id'] == 'ext-note'), isEmpty);

      final extSub = container.listen(nativeTurnNoteForBackendProvider(('s1', 0, 'claude')), (_, _) {});
      addTearDown(extSub.close);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final subs = bridge.socket.sent.where((m) => m['t'] == 'sub' && m['id'] == 'ext-note').toList();
      expect(subs, hasLength(1));
      bridge.socket.push({
        't': 'data',
        'sub': subs.single['sub'],
        'rev': 'r1',
        'data': {
          '0': {'text': '2.1s', 'tone': 'info'},
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(nativeTurnNoteForBackendProvider(('s1', 0, 'claude')))?.text, '2.1s');
      expect(container.read(nativeTurnNoteProvider(('s1', 0))), isNull);
    });

    test('DesktopNativeFilePlatform cancel unblocks openRead, checks symlink before lengthSync, and cleans empty pick', () async {
      final tmp = await Directory.systemTemp.createTemp('dsh_file_p17_');
      addTearDown(() => tmp.delete(recursive: true));
      final regular = File('${tmp.path}/sample.txt')..writeAsStringSync('hello world');
      final dirPath = '${tmp.path}/subdir';
      Directory(dirPath).createSync();

      // 1. Cancelling a lease closes the bounded StreamController so await-for finishes promptly (no deadlock).
      final hangingSource = StreamController<List<int>>();
      addTearDown(hangingSource.close);
      final cancelPlatform = DesktopNativeFilePlatform(
        picker: ({required multiple, required images}) async => [
          DesktopPickedFile(
            name: 'sample.txt',
            path: regular.path,
            length: 11,
            openRead: () => hangingSource.stream,
          ),
        ],
      );
      const effect = PickFileEffect(
        request: 'req-cancel-1',
        action: 'picked',
        images: false,
        maxFiles: 1,
        maxBytes: 1024,
        maxTotalBytes: 2048,
      );
      final picked = await cancelPlatform.pick(effect);
      expect(picked, hasLength(1));
      final chunks = <List<int>>[];
      final drainFuture = () async {
        await for (final c in picked.single.openRead()) {
          chunks.add(c);
        }
      }();
      hangingSource.add([1, 2, 3]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await cancelPlatform.cancel('req-cancel-1');
      await drainFuture.timeout(const Duration(seconds: 2));
      expect(chunks, [
        [1, 2, 3],
      ]);

      // 2. Non-regular file (directory / symlink) rejected BEFORE readLength (lengthSync) is ever called.
      var lengthCalled = false;
      final symlinkPlatform = DesktopNativeFilePlatform(
        picker: ({required multiple, required images}) async => [
          DesktopPickedFile(
            name: 'subdir',
            path: dirPath,
            readLength: () {
              lengthCalled = true;
              return 10;
            },
            openRead: () => const Stream.empty(),
          ),
        ],
      );
      await expectLater(
        symlinkPlatform.pick(
          const PickFileEffect(
            request: 'req-dir-1',
            action: 'picked',
            images: false,
            maxFiles: 1,
            maxBytes: 1024,
            maxTotalBytes: 2048,
          ),
        ),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid-file')),
      );
      expect(lengthCalled, isFalse);

      // 3. Empty selection cleans up _leases so reusing the same request id does not throw `busy`.
      final emptyPlatform = DesktopNativeFilePlatform(picker: ({required multiple, required images}) async => const []);
      const emptyEffect = PickFileEffect(
        request: 'req-empty-1',
        action: 'picked',
        images: false,
        maxFiles: 1,
        maxBytes: 1024,
        maxTotalBytes: 2048,
      );
      expect(await emptyPlatform.pick(emptyEffect), isEmpty);
      expect(await emptyPlatform.pick(emptyEffect), isEmpty);
    });

    testWidgets('openNativePage consumes settings.section, session-detail.tab, files.path, artifacts.path, session.messageId', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = FakeBridge(_v15Contributions(const []));
      final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
      late WidgetRef capturedRef;
      late BuildContext capturedCtx;
      final artifacts = [
        const TurnArtifacts(
          turn: 1,
          endSeq: 5,
          files: [Artifact(path: '/ws/out/report.md', origin: ArtifactOrigin.delivered, turn: 1, seq: 5)],
        ),
      ];

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                capturedCtx = context;
                return const Text('home');
              },
            ),
          ),
          overrides: [
            ...harness.overrides,
            ...nativeOverrides(bridge),
            sessionArtifactsProvider('s1').overrideWithValue(artifacts),
          ],
        ),
      );
      await pumpFrames(tester, 4);

      // 1. settings.section
      unawaited(openNativePage(capturedCtx, capturedRef, 'settings', params: const {'section': 'appearance'}));
      await pumpFrames(tester, 6);
      expect(tester.widget<SettingsScreen>(find.byType(SettingsScreen)).initialSection, 'appearance');
      Navigator.of(capturedCtx).pop();
      await pumpFrames(tester, 4);

      // 2. session-detail.tab
      unawaited(
        openNativePage(
          capturedCtx,
          capturedRef,
          'session-detail',
          sessionId: 's1',
          params: const {'sessionId': 's1', 'tab': 'progress'},
        ),
      );
      await pumpFrames(tester, 6);
      expect(tester.widget<SessionDetailPage>(find.byType(SessionDetailPage)).initialTab, SessionTab.progress);
      Navigator.of(capturedCtx).pop();
      await pumpFrames(tester, 4);

      // 3. files.path
      unawaited(
        openNativePage(
          capturedCtx,
          capturedRef,
          'files',
          sessionId: 's1',
          params: const {'sessionId': 's1', 'path': 'lib/src'},
        ),
      );
      await pumpFrames(tester, 6);
      expect(tester.widget<WorkspaceFilesPage>(find.byType(WorkspaceFilesPage)).initialPath, 'lib/src');
      Navigator.of(capturedCtx).pop();
      await pumpFrames(tester, 4);

      // 4. artifacts.path
      unawaited(
        openNativePage(
          capturedCtx,
          capturedRef,
          'artifacts',
          sessionId: 's1',
          params: const {'sessionId': 's1', 'path': 'out/report.md'},
        ),
      );
      await pumpFrames(tester, 6);
      expect(tester.widget<SessionArtifactsPage>(find.byType(SessionArtifactsPage)).initialPath, 'out/report.md');
      expect(find.byKey(const ValueKey('artifact-focused|/ws/out/report.md')), findsOneWidget);
      Navigator.of(capturedCtx).pop();
      await pumpFrames(tester, 4);

      // 5. session.messageId
      await openNativePage(
        capturedCtx,
        capturedRef,
        'session',
        params: const {'sessionId': 's2', 'messageId': 'm42'},
      );
      await pumpFrames(tester, 4);
      final container = ProviderScope.containerOf(capturedCtx);
      expect(container.read(currentSessionProvider), 's2');
      final reveal = container.read(chatRevealProvider);
      expect(reveal?.sessionId, 's2');
      expect(reveal?.messageId, 'm42');
      expect(reveal?.toTurn, isTrue);
    });
  });
}
