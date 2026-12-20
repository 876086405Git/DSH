// Tests for NA v1.5 external-agent UI parity (Claude / Codex / ACP):
// - Backend filtering: default ["dsh"] plugins never leak into external agents;
//   ["external"], ["*"], and backend-specific plugins surface only on matching backends.
// - Canonical ext:<backendId>:<sessionId> + backend propagation across header,
//   empty state, composer bar (strip/capsules), docks, slash commands, @mentions,
//   plus-panel tools, insert/attach effects, beforeSend, session.opened,
//   message menus/fences, and conversation panel (session.actions + panels).
// - Pure agent-host (nativeBridgeProvider == null / HostRef.thisComputer)
//   silent degradation without errors or cold-booting `dsh web`.

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/plugins/native/native_capabilities.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/state/risk_notice_store.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/terminal_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_docks.dart';
import 'package:dsh_app/ui/chat/agent/agent_empty_state.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/chat/agent_chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/diff_page.dart';
import 'package:dsh_app/ui/chat/mention/mention_picker.dart';
import 'package:dsh_app/ui/chat/slash_palette.dart';
import 'package:dsh_app/ui/chat/turn_summary.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/change_card.dart';
import 'package:dsh_app/ui/plugins/native/composer_capsules.dart';
import 'package:dsh_app/ui/plugins/native/composer_strip.dart';
import 'package:dsh_app/ui/plugins/native/message_plugin_menu.dart';
import 'package:dsh_app/ui/plugins/native/native_fence_block.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui/session/agent_conversation_panel.dart';
import 'package:dsh_app/ui/terminal/terminal_page.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/support/harness.dart';
import 'support.dart';

class _AgentParityBridge extends FakeBridge {
  _AgentParityBridge([super.raw]);

  final viewCalls = <({String pkg, String id, DshGoScope scope})>[];
  final fenceCalls = <({String pkg, String id, String language, String content, DshGoScope scope})>[];
  final mentionCalls = <({String query, String? prefix, DshGoScope scope})>[];
  final beforeSendCalls =
      <({List<String> plugins, String text, DshGoScope scope, List<DshGoAttachmentMeta> attachments})>[];

  FutureOr<DshGoBeforeSendResult> Function(
    List<String> plugins,
    String text,
    DshGoScope scope,
    List<DshGoAttachmentMeta> attachments,
  )?
  onBeforeSend;

  @override
  Future<DshGoView> view(String pkg, String id, {DshGoScope scope = DshGoScope.none, required DshGoCaps caps}) {
    viewCalls.add((pkg: pkg, id: id, scope: scope));
    return super.view(pkg, id, scope: scope, caps: caps);
  }

  @override
  Future<DshGoFenceResult> renderFence({
    required String pkg,
    required String id,
    required String language,
    required String content,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) async {
    fenceCalls.add((pkg: pkg, id: id, language: language, content: content, scope: scope));
    return DshGoFenceResult(
      pkg: pkg,
      id: id,
      view: {
        'type': 'stack',
        'children': [
          {'type': 'text', 'text': 'ExtFence:${scope.backend}:${content.trim()}'},
        ],
      },
    );
  }

  @override
  Future<DshGoMentionResult> queryMentions({
    required String query,
    String? prefix,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) async {
    mentionCalls.add((query: query, prefix: prefix, scope: scope));
    return super.queryMentions(query: query, prefix: prefix, scope: scope, locale: locale);
  }

  @override
  Future<DshGoBeforeSendResult> beforeSend({
    required List<String> plugins,
    required String text,
    DshGoScope scope = DshGoScope.none,
    List<DshGoAttachmentMeta> attachments = const [],
    String? locale,
  }) async {
    beforeSendCalls.add((plugins: plugins, text: text, scope: scope, attachments: attachments));
    if (onBeforeSend != null) return await onBeforeSend!(plugins, text, scope, attachments);
    return super.beforeSend(plugins: plugins, text: text, scope: scope, attachments: attachments, locale: locale);
  }
}

class _TestRiskStore implements RiskNoticeStore {
  @override
  Future<bool> silenced(String id) async => false;
  @override
  Future<void> silence(String id) async {}
}

class _NoEngineSettings extends EngineSettingsController {
  @override
  Future<EngineSettings?> build() async => null;
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this._backend);
  final String? _backend;
  @override
  String? build() => _backend;
}

class _ScriptedDshPresence extends DshPresenceController {
  _ScriptedDshPresence(this._initial);
  final DshPresence? _initial;
  @override
  Future<DshPresence?> build() async => _initial;
  void setRunning(bool running) => state = AsyncData(DshPresence(installed: true, running: running));
  @override
  Future<void> start() async => setRunning(true);
  @override
  Future<void> install() async {}
}

class _FixedCurrentSession extends CurrentSessionController {
  _FixedCurrentSession(this._id);
  final String? _id;
  @override
  String? build() => _id;
}

class _ScriptedAgentChat extends AgentChatController {
  _ScriptedAgentChat(this.initial);

  AgentChatView initial;
  final sentMessages = <({String text, int images})>[];

  @override
  AgentChatView build() {
    ref.keepAlive();
    return initial;
  }

  void emit(AgentChatView next) => state = next;

  @override
  Future<bool> send(String text, {bool steer = false, List<DraftAttachment> images = const []}) async {
    sentMessages.add((text: text, images: images.length));
    return true;
  }
}

Map<String, Object?> _pluginJson(
  String pkg, {
  required String title,
  List<String> capabilities = const [],
  Map<String, Object?> extra = const {},
}) => {
  'pkg': pkg,
  'version': '1.0.0',
  'title': title,
  'wants': const <String>[],
  'capabilities': capabilities,
  'state': 'ok',
  'native': true,
  'contributes': {
    'composer.actions': const <Object>[],
    'message.actions': const <Object>[],
    'composer.strip': const <Object>[],
    'panels': const <Object>[],
    ...extra,
  },
  'issues': const <Object>[],
};

DshGoContributions _multiBackendContribs() => DshGoContributions.fromJson({
  'v': 1,
  'bridge': '0.5.0',
  'rev': 'agent-parity',
  'limits': {},
  'plugins': [
    // Default plugin: omitted `backends` -> ["dsh"] only; must NEVER leak into external agents.
    _pluginJson(
      'dsh-only',
      title: 'DshOnly',
      extra: {
        'chat.header.actions': [
          {'id': 'hdr-dsh', 'label': 'DshHeader'},
        ],
        'emptyState.starters': [
          {'id': 'st-dsh', 'title': 'DshStarter'},
        ],
        'composer.actions': [
          {'id': 'cap-dsh', 'label': 'DshCap'},
        ],
        'composer.tools': [
          {'id': 'tool-dsh', 'label': 'DshTool'},
        ],
        'composer.strip': [
          {'id': 'strip-dsh', 'text': 'DshStripText', 'live': false},
        ],
        'composer.docks': [
          {'id': 'dock-dsh', 'title': 'DshDock', 'live': false, 'defaultCollapsed': false},
        ],
        'composer.commands': [
          {'id': 'cmd-dsh', 'name': 'dshcmd', 'label': 'DshCmd', 'description': 'DSH only command'},
        ],
        'composer.mentions': [
          {'id': 'mnt-dsh', 'prefix': 'dsh', 'label': 'DshMention'},
        ],
        'message.actions': [
          {'id': 'msg-dsh', 'label': 'DshMsgAction', 'targets': ['assistant', 'user', 'selection']},
        ],
        'message.fences': [
          {'id': 'f-dsh', 'languages': ['extcard']},
        ],
        'session.actions': [
          {'id': 'ses-dsh', 'label': 'DshSessionAction'},
        ],
        'panels': [
          {'id': 'pnl-dsh', 'title': 'DshPanel', 'placement': ['session.tab'], 'live': false},
        ],
      },
    ),
    // External-backends plugin: ["external"] -> matches claude, codex, acp:agy, etc.
    _pluginJson(
      'ext-all',
      title: 'ExtHelper',
      capabilities: ['attach', 'before-send', 'hooks'],
      extra: {
        'chat.header.actions': [
          {'id': 'hdr-ext', 'label': 'ExtHeader', 'backends': ['external']},
        ],
        'emptyState.starters': [
          {'id': 'st-ext', 'title': 'ExtStarter', 'subtitle': 'Runs on external', 'backends': ['external']},
        ],
        'composer.actions': [
          {'id': 'cap-ext', 'label': 'ExtCap', 'backends': ['external']},
        ],
        'composer.tools': [
          {'id': 'tool-ext', 'label': 'ExtTool', 'backends': ['external']},
        ],
        'composer.strip': [
          {'id': 'strip-ext', 'text': 'ExtStripLive', 'live': false, 'backends': ['external']},
        ],
        'composer.docks': [
          {'id': 'dock-ext', 'title': 'ExtDock', 'live': false, 'defaultCollapsed': false, 'backends': ['external']},
        ],
        'composer.commands': [
          {
            'id': 'cmd-ext',
            'name': 'extcmd',
            'label': 'ExtCmd',
            'description': 'External command',
            'hint': '<arg>',
            'backends': ['external'],
          },
          // Attempting to shadow built-in `/model`: must be ignored in favor of built-in.
          {'id': 'cmd-shadow', 'name': 'model', 'label': 'FakeModel', 'description': 'Shadow', 'backends': ['external']},
        ],
        'composer.mentions': [
          {'id': 'mnt-ext', 'prefix': 'issue', 'label': 'Issues', 'backends': ['external']},
        ],
        'message.actions': [
          {
            'id': 'msg-ext',
            'label': 'ExtMsgAction',
            'targets': ['assistant', 'user', 'selection'],
            'backends': ['external'],
          },
        ],
        'message.fences': [
          {'id': 'f-ext', 'languages': ['extcard'], 'backends': ['external']},
        ],
        'session.actions': [
          {'id': 'ses-ext', 'label': 'ExtSessionAction', 'backends': ['external']},
        ],
        'panels': [
          {
            'id': 'pnl-ext',
            'title': 'ExtPanel',
            'placement': ['session.tab'],
            'live': false,
            'backends': ['external'],
          },
        ],
      },
    ),
    // Wildcard plugin: ["*"] -> matches every backend including DSH and external agents.
    _pluginJson(
      'wild-all',
      title: 'WildPlugin',
      extra: {
        'composer.actions': [
          {'id': 'cap-wild', 'label': 'WildCap', 'backends': ['*']},
        ],
      },
    ),
    // Codex-specific plugin: ["codex"] -> surfaces ONLY on codex, hidden on claude and acp:agy.
    _pluginJson(
      'codex-only',
      title: 'CodexPlugin',
      extra: {
        'chat.header.actions': [
          {'id': 'hdr-codex', 'label': 'CodexHdr', 'backends': ['codex']},
        ],
        'composer.actions': [
          {'id': 'cap-codex', 'label': 'CodexCap', 'backends': ['codex']},
        ],
        'composer.tools': [
          {'id': 'tool-codex', 'label': 'CodexTl', 'backends': ['codex']},
        ],
        'composer.docks': [
          {'id': 'dock-codex', 'title': 'CodexDock', 'live': false, 'defaultCollapsed': false, 'backends': ['codex']},
        ],
        'session.actions': [
          {'id': 'ses-codex', 'label': 'CodexSessionAction', 'backends': ['codex']},
        ],
        'panels': [
          {
            'id': 'pnl-codex',
            'title': 'CodexPanel',
            'placement': ['session.tab'],
            'live': false,
            'backends': ['codex'],
          },
        ],
      },
    ),
  ],
})!;

AgentChatView _agentView(
  String backendId, {
  String? sessionId = 's1',
  AgentTranscript? transcript,
  bool connected = true,
  bool running = false,
}) => AgentChatView(
  backendId: backendId,
  connected: connected,
  transcript: transcript,
  session: sessionId == null
      ? null
      : AgentLiveSession(
          key: '$backendId/$sessionId',
          backendId: backendId,
          sessionId: sessionId,
          cwd: '/work/demo',
          status: running ? 'running' : 'idle',
        ),
  capabilities: AgentSessionCapabilities(
    mode: 'default',
    modes: agentKnownModes(backendId),
  ),
);

List<Override> _agentOverrides({
  required _ScriptedAgentChat chat,
  required String backendId,
  _AgentParityBridge? bridge,
  HostRef host = HostRef.local,
}) => [
  activeHostProvider.overrideWith(() => _FixedHost(host)),
  activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
  agentBackendsConnectionProvider.overrideWithValue(fakeConnection),
  localConnectionProvider.overrideWith(NoLocalEngine.new),
  sessionsProvider.overrideWith(() => FakeSessions()),
  engineSettingsProvider.overrideWith(_NoEngineSettings.new),
  agentBackendsProvider.overrideWith((ref) async => null),
  agentBackendChoiceProvider.overrideWith(() => _FixedChoice(backendId)),
  agentChatProvider.overrideWith(() => chat),
  settingsProvider.overrideWith(() => TestSettings()),
  riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
  installedPluginsProvider.overrideWith(() => FixedBundles(const [])),
  uiOverridesProvider.overrideWithValue(UiOverrides(host: host, config: const UiConfig())),
  if (bridge != null) ...[
    nativeBridgeProvider.overrideWithValue(bridge),
    nativeRawContributionsProvider.overrideWith((ref) async => bridge.raw),
  ] else ...[
    nativeBridgeProvider.overrideWithValue(null),
  ],
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clearNativeFenceCache();
  });

  group('Backend filtering across Claude, Codex, and ACP', () {
    testWidgets('default ["dsh"] plugin never leaks; ["external"], ["*"], and ["codex"] filter accurately', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = _AgentParityBridge(_multiBackendContribs())
        ..views['ext-all/dock-ext'] = const DshGoView(
          pkg: 'ext-all',
          id: 'dock-ext',
          view: {
            'type': 'stack',
            'children': [
              {'type': 'text', 'text': 'ExtDockBody'},
            ],
          },
        )
        ..views['codex-only/dock-codex'] = const DshGoView(
          pkg: 'codex-only',
          id: 'dock-codex',
          view: {
            'type': 'stack',
            'children': [
              {'type': 'text', 'text': 'CodexDockBody'},
            ],
          },
        );

      // 1) Claude empty state: ext-all + wild-all appear; dsh-only and codex-only are absent.
      final claudeChat = _ScriptedAgentChat(_agentView('claude', sessionId: null));
      await tester.pumpWidget(
        testApp(
          overrides: _agentOverrides(chat: claudeChat, backendId: 'claude', bridge: bridge),
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester, 6);

      expect(find.text('ExtStarter'), findsOneWidget);
      expect(find.text('ExtCap'), findsOneWidget);
      expect(find.text('WildCap'), findsOneWidget);
      expect(find.text('ExtStripLive'), findsOneWidget);
      expect(find.text('ExtDock'), findsOneWidget);
      expect(find.byKey(const ValueKey('native-header-action-ext-all#hdr-ext')), findsOneWidget);

      expect(find.text('DshStarter'), findsNothing);
      expect(find.text('DshCap'), findsNothing);
      expect(find.text('DshStripText'), findsNothing);
      expect(find.text('DshDock'), findsNothing);
      expect(find.byKey(const ValueKey('native-header-action-dsh-only#hdr-dsh')), findsNothing);
      expect(find.text('CodexCap'), findsNothing);
      expect(find.text('CodexDock'), findsNothing);
      expect(find.byKey(const ValueKey('native-header-action-codex-only#hdr-codex')), findsNothing);

      // 2) Switch to ACP (acp:agy): ext-all + wild-all appear; codex-only & dsh-only absent.
      claudeChat.emit(_agentView('acp:agy', sessionId: null));
      await pumpFrames(tester, 6);
      expect(find.text('ExtStarter'), findsOneWidget);
      expect(find.text('ExtCap'), findsOneWidget);
      expect(find.text('WildCap'), findsOneWidget);
      expect(find.text('DshStarter'), findsNothing);
      expect(find.text('CodexCap'), findsNothing);

      // 3) Switch to Codex: codex-only surfaces alongside ext-all and wild-all; dsh-only stays hidden.
      claudeChat.emit(_agentView('codex', sessionId: 's42'));
      await pumpFrames(tester, 6);
      expect(find.text('ExtCap'), findsOneWidget);
      expect(find.text('WildCap'), findsOneWidget);
      expect(find.text('CodexCap'), findsOneWidget);
      expect(find.text('ExtDock'), findsOneWidget);
      expect(find.text('CodexDock'), findsOneWidget);
      expect(find.text('DshCap'), findsNothing);
      expect(find.text('DshDock'), findsNothing);
    });
  });

  group('External AgentChatScreen scope, tools, slash commands, mentions, attach & beforeSend', () {
    testWidgets(
      'header action, composer capsule, plus panel tool + attach/insert, and session.opened propagate ext scope',
      (tester) async {
        tester.view.physicalSize = const Size(900, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final bridge = _AgentParityBridge(_multiBackendContribs())
          ..views['ext-all/dock-ext'] = const DshGoView(
            pkg: 'ext-all',
            id: 'dock-ext',
            view: {
              'type': 'stack',
              'children': [
                {'type': 'text', 'text': 'DockReady'},
              ],
            },
          )
          ..views['codex-only/dock-codex'] = const DshGoView(
            pkg: 'codex-only',
            id: 'dock-codex',
            view: {
              'type': 'stack',
              'children': [
                {'type': 'text', 'text': 'CodexDockReady'},
              ],
            },
          )
          ..attachments['ext-all|asset:report.txt'] = DshGoBinary(
            Uint8List.fromList('hello report'.codeUnits),
            'text/plain',
          )
          ..answer = (inv) {
            if (inv.surface == NativeSurface.composerTools.wire && inv.id == 'tool-ext') {
              return const DshGoInvokeResult(
                effects: [
                  {'type': 'insert', 'text': 'check-report'},
                  {'type': 'attach', 'name': 'report.txt', 'src': 'asset:report.txt'},
                ],
              );
            }
            return const DshGoInvokeResult();
          };

        final chat = _ScriptedAgentChat(_agentView('codex', sessionId: 's42'));
        await tester.pumpWidget(
          testApp(
            overrides: _agentOverrides(chat: chat, backendId: 'codex', bridge: bridge),
            const AgentChatScreen(),
          ),
        );
        await pumpFrames(tester, 6);

        // Lifecycle: session.opened fired (via WS stream or HTTP fallback) with canonical ext:codex:s42 + backend: codex.
        final emittedOverHttp = bridge.lifecycleEvents.any(
          (e) => e.$1 == 'session.opened' && e.$2.sessionId == 'ext:codex:s42' && e.$2.backend == 'codex',
        );
        final emittedOverWs = bridge.sockets.any(
          (s) => s.sent.any((m) {
            final scope = m['scope'];
            return m['t'] == 'lifecycle.event' &&
                m['event'] == 'session.opened' &&
                scope is Map &&
                scope['sessionId'] == 'ext:codex:s42' &&
                scope['backend'] == 'codex';
          }),
        );
        expect(emittedOverHttp || emittedOverWs, isTrue);

        // Header action tap propagates ext:codex:s42 and backend: codex.
        await tester.tap(find.byKey(const ValueKey('native-header-action-ext-all#hdr-ext')));
        await pumpFrames(tester, 4);
        expect(bridge.invocations.last.scope, const DshGoScope(sessionId: 'ext:codex:s42', backend: 'codex'));
        expect(bridge.invocations.last.id, 'hdr-ext');

        // Composer capsule tap propagates ext:codex:s42 and backend: codex.
        await tester.tap(find.text('CodexCap'));
        await pumpFrames(tester, 4);
        expect(bridge.invocations.last.scope, const DshGoScope(sessionId: 'ext:codex:s42', backend: 'codex'));
        expect(bridge.invocations.last.id, 'cap-codex');

        // Open ＋ panel: shows ExtTool & CodexTl, hides DshTool.
        await tester.tap(find.byType(AttachButton));
        await pumpFrames(tester, 4);
        expect(find.text('ExtTool'), findsOneWidget);
        expect(find.text('CodexTl'), findsOneWidget);
        expect(find.text('DshTool'), findsNothing);

        // Tapping ExtTool runs insert + attach directly into external composer tray (never auto-sends).
        await tester.tap(find.text('ExtTool'));
        await pumpFrames(tester, 6);
        expect(bridge.invocations.last.surface, NativeSurface.composerTools.wire);
        expect(bridge.invocations.last.scope, const DshGoScope(sessionId: 'ext:codex:s42', backend: 'codex'));
        expect(find.byType(ComposerTray), findsOneWidget);
        expect(find.text('report.txt'), findsOneWidget);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.controller!.text, contains('check-report'));
        expect(chat.sentMessages, isEmpty);
      },
    );

    testWidgets('composer.commands runs via bridge without shadowing built-ins or sending to agent', (tester) async {
      usePhoneView(tester);
      final bridge = _AgentParityBridge(_multiBackendContribs());
      final chat = _ScriptedAgentChat(_agentView('claude', sessionId: 's7'));

      await tester.pumpWidget(
        testApp(
          overrides: _agentOverrides(chat: chat, backendId: 'claude', bridge: bridge),
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester, 6);

      // Typing `/ext` filters SlashPalette to ExtCmd; `/dsh` hides dsh-only; `/model` keeps built-in (no shadow).
      await tester.enterText(find.byType(TextField), '/ext');
      await pumpFrames(tester, 4);
      expect(find.byType(SlashPalette), findsOneWidget);
      expect(find.textContaining('ExtCmd'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '/dsh');
      await pumpFrames(tester, 4);
      expect(find.textContaining('DshCmd'), findsNothing);

      await tester.enterText(find.byType(TextField), '/model');
      await pumpFrames(tester, 4);
      expect(find.textContaining('FakeModel'), findsNothing);

      // Typing `/extcmd fix-tests` and pressing send invokes plugin command with args & ext scope.
      await tester.enterText(find.byType(TextField), '/extcmd fix-tests');
      await pumpFrames(tester, 2);
      final composer = tester.widget<Composer>(find.byType(Composer));
      composer.onSend();
      await pumpFrames(tester, 4);

      expect(chat.sentMessages, isEmpty);
      expect(bridge.invocations, hasLength(1));
      expect(bridge.invocations.single.surface, NativeSurface.composerCommands.wire);
      expect(bridge.invocations.single.id, 'cmd-ext');
      expect(bridge.invocations.single.value, {'args': 'fix-tests'});
      expect(bridge.invocations.single.scope, const DshGoScope(sessionId: 'ext:claude:s7', backend: 'claude'));
    });

    testWidgets('composer.mentions queries bridge with ext scope and inserts selected candidate', (tester) async {
      usePhoneView(tester);
      final bridge = _AgentParityBridge(_multiBackendContribs())
        ..mentionAnswer = const DshGoMentionResult(
          items: [
            DshGoMentionItem(
              pkg: 'ext-all',
              id: 'mnt-ext',
              prefix: 'issue',
              label: 'Issue #42',
              detail: 'Auth bug',
              insertText: '@issue:42',
            ),
          ],
        );
      final chat = _ScriptedAgentChat(_agentView('claude', sessionId: 's8'));

      await tester.pumpWidget(
        testApp(
          overrides: _agentOverrides(chat: chat, backendId: 'claude', bridge: bridge),
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester, 6);

      await tester.enterText(find.byType(TextField), 'See @issue:42');
      await tester.pump(const Duration(milliseconds: 250));
      await pumpFrames(tester, 4);

      expect(bridge.mentionCalls, isNotEmpty);
      expect(bridge.mentionCalls.last.scope, const DshGoScope(sessionId: 'ext:claude:s8', backend: 'claude'));
      expect(bridge.mentionCalls.last.prefix, 'issue');
      expect(find.byType(MentionPicker), findsOneWidget);
      expect(find.text('Issue #42'), findsOneWidget);

      await tester.tap(find.text('Issue #42'));
      await pumpFrames(tester, 3);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, contains('@issue:42'));
    });

    testWidgets('composer.beforeSend guards external sends with ext scope and honors cancel / modifiedText', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = _AgentParityBridge(_multiBackendContribs());
      final chat = _ScriptedAgentChat(_agentView('claude', sessionId: 's11'));

      await tester.pumpWidget(
        testApp(
          overrides: [
            ..._agentOverrides(chat: chat, backendId: 'claude', bridge: bridge),
            nativeBeforeSendAllowedProvider('ext-all').overrideWithValue(true),
          ],
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester, 6);

      // 1) Block -> user cancels -> draft stays intact, nothing sent.
      bridge.onBeforeSend = (_, _, _, _) =>
          const DshGoBeforeSendResult(allow: false, warning: 'Secret detected', byPkg: 'ext-all');
      await tester.enterText(find.byType(TextField), 'token=secret');
      await pumpFrames(tester, 2);
      tester.widget<Composer>(find.byType(Composer)).onSend();
      await pumpFrames(tester, 4);

      expect(bridge.beforeSendCalls.last.scope, const DshGoScope(sessionId: 'ext:claude:s11', backend: 'claude'));
      expect(find.textContaining('Secret detected'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await pumpFrames(tester, 4);
      expect(chat.sentMessages, isEmpty);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'token=secret');

      // 2) Modified text -> user accepts modified -> controller receives modified text.
      bridge.onBeforeSend = (_, _, _, _) => const DshGoBeforeSendResult(
        allow: true,
        modifiedText: 'token=[REDACTED]',
        confirmPrompt: 'Redact secret?',
        byPkg: 'ext-all',
      );
      tester.widget<Composer>(find.byType(Composer)).onSend();
      await pumpFrames(tester, 4);
      expect(find.text('token=[REDACTED]'), findsOneWidget);
      await tester.tap(find.text('采用修改并发送'));
      await pumpFrames(tester, 4);
      expect(chat.sentMessages, hasLength(1));
      expect(chat.sentMessages.single.text, 'token=[REDACTED]');
    });
  });

  group('AgentChatList message.fences and message.actions parity', () {
    testWidgets('AgentChatList wraps messages in NativeMessageScope for zero-WebView fences and backend-filtered menus', (
      tester,
    ) async {
      usePhoneView(tester);
      final bridge = _AgentParityBridge(_multiBackendContribs());
      final transcript = AgentTranscript()
        ..apply([
          {'type': 'user.message', 'seq': 1, 'id': 'u-req-1', 'text': 'show card'},
          {
            'type': 'assistant.message',
            'seq': 2,
            'attemptId': 'att1',
            'blocks': [
              {'type': 'text', 'text': 'Here is a plugin block:\n\n```extcard\nhello world\n```'},
            ],
          },
        ]);
      final userItem = transcript.items.whereType<UserChatItem>().single;
      final assistantItem = transcript.items.whereType<AssistantChatItem>().single;

      final chat = _ScriptedAgentChat(_agentView('claude', sessionId: 's9', transcript: transcript));

      await tester.pumpWidget(
        testApp(
          overrides: _agentOverrides(chat: chat, backendId: 'claude', bridge: bridge),
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester, 8);

      // Zero-WebView message.fences rendered via ext-all (not dsh-only) with ext:claude:s9 scope.
      expect(find.byType(NativeFenceBlock), findsOneWidget);
      expect(find.text('ExtFence:claude:hello world'), findsOneWidget);
      expect(bridge.fenceCalls, hasLength(1));
      expect(bridge.fenceCalls.single.pkg, 'ext-all');
      expect(
        bridge.fenceCalls.single.scope,
        DshGoScope(sessionId: 'ext:claude:s9', messageId: assistantItem.id, backend: 'claude'),
      );

      // Assistant message plugin menu resolves via NativeMessageScope without touching DSH chatProvider.
      final assistantCtx = tester.element(find.text('ExtFence:claude:hello world'));
      final assistantGroups = nativeMessageMenuGroups(assistantCtx, assistantItem);
      expect(assistantGroups, hasLength(1));
      expect(assistantGroups.single.title, 'ExtHelper');
      expect(assistantGroups.single.items.single.label, 'ExtMsgAction');
      assistantGroups.single.items.single.onTap();
      await pumpFrames(tester, 4);
      expect(
        bridge.invocations.last.scope,
        DshGoScope(sessionId: 'ext:claude:s9', messageId: assistantItem.id, backend: 'claude'),
      );

      // Selection toolbar also skips resolveMessageId for external backends.
      final toolbarItems = nativeSelectionToolbarItems(
        assistantCtx,
        resolveMessageId: (_, _) => throw StateError('must not query DSH chatProvider for external backend'),
        selected: 'selected snippet',
        clearSelection: () {},
      );
      expect(toolbarItems, hasLength(1));
      expect(toolbarItems.single.label, 'ExtMsgAction');

      // User message plugin menu resolves via NativeMessageScope with requestId.
      final userCtx = tester.element(find.text('show card'));
      final userGroups = nativeUserMessageMenuGroups(userCtx, userItem);
      expect(userGroups, hasLength(1));
      expect(userGroups.single.items.single.label, 'ExtMsgAction');
      userGroups.single.items.single.onTap();
      await pumpFrames(tester, 4);
      expect(
        bridge.invocations.last.scope,
        const DshGoScope(sessionId: 'ext:claude:s9', messageId: 'u-req-1', backend: 'claude'),
      );
    });
  });

  group('AgentConversationPanel session.actions & panels(session.tab)', () {
    testWidgets('shows backend-filtered session actions and plugins tab with ext scope', (tester) async {
      usePhoneView(tester);
      final bridge = _AgentParityBridge(_multiBackendContribs())
        ..views['ext-all/pnl-ext'] = const DshGoView(
          pkg: 'ext-all',
          id: 'pnl-ext',
          view: {
            'type': 'stack',
            'children': [
              {'type': 'text', 'text': 'ExtPanelContent'},
              {
                'type': 'actions',
                'items': [
                  {
                    'label': 'RunInPanel',
                    'action': {'id': 'do-work'},
                  },
                ],
              },
            ],
          },
        )
        ..views['codex-only/pnl-codex'] = const DshGoView(
          pkg: 'codex-only',
          id: 'pnl-codex',
          view: {
            'type': 'stack',
            'children': [
              {'type': 'text', 'text': 'CodexPanelContent'},
            ],
          },
        );
      final chat = _ScriptedAgentChat(_agentView('codex', sessionId: 's7'));

      await tester.pumpWidget(
        testApp(
          overrides: _agentOverrides(chat: chat, backendId: 'codex', bridge: bridge),
          const Scaffold(body: AgentConversationPanel()),
        ),
      );
      await pumpFrames(tester, 6);

      // Basics shows ext-all + codex-only session actions, hides dsh-only.
      final extAction = find.byKey(const ValueKey('agent-overview-action|ext-all|ses-ext'));
      final codexAction = find.byKey(const ValueKey('agent-overview-action|codex-only|ses-codex'));
      expect(extAction, findsOneWidget);
      expect(codexAction, findsOneWidget);
      expect(find.byKey(const ValueKey('agent-overview-action|dsh-only|ses-dsh')), findsNothing);

      await tester.ensureVisible(extAction);
      await tester.tap(extAction);
      await pumpFrames(tester, 4);
      expect(bridge.invocations.last.id, 'ses-ext');
      expect(bridge.invocations.last.scope, const DshGoScope(sessionId: 'ext:codex:s7', backend: 'codex'));

      // Plugins tab appears and renders ext-all + codex-only panels with ext scope.
      final pluginsChip = find.byKey(const ValueKey('agent-pane-plugins'));
      expect(pluginsChip, findsOneWidget);
      await tester.tap(pluginsChip);
      await pumpFrames(tester, 6);

      expect(find.text('ExtPanelContent'), findsOneWidget);
      expect(find.text('CodexPanelContent'), findsOneWidget);
      expect(
        bridge.viewCalls.any(
          (c) =>
              c.pkg == 'ext-all' &&
              c.id == 'pnl-ext' &&
              c.scope == const DshGoScope(sessionId: 'ext:codex:s7', backend: 'codex'),
        ),
        isTrue,
      );

      // Tapping an action inside the panel invokes with ext:codex:s7 + backend: codex.
      await tester.tap(find.text('RunInPanel'));
      await pumpFrames(tester, 4);
      expect(bridge.invocations.last.action, 'do-work');
      expect(bridge.invocations.last.scope, const DshGoScope(sessionId: 'ext:codex:s7', backend: 'codex'));
    });
  });

  group('Pure agent-host graceful silent degradation', () {
    testWidgets('no bridge (thisComputer + external backend) renders zero plugin UI and never cold-boots dsh web', (
      tester,
    ) async {
      usePhoneView(tester);
      debugDesktop = true;
      addTearDown(() => debugDesktop = false);

      // 1) Provider-level verification: reading every external-agent plugin provider on
      // HostRef.thisComputer + claude returns null/empty with ZERO activeConnectionProvider cold-boot.
      var activeConnBuilt = 0;
      final probe = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.thisComputer)),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
          activeConnectionProvider.overrideWith((ref) {
            activeConnBuilt++;
            return const AsyncData<HostConnection?>(null);
          }),
        ],
      );
      addTearDown(probe.dispose);
      expect(probe.read(nativeBridgeProvider), isNull);
      expect(probe.read(nativeChatHeaderActionsProvider('claude')), isEmpty);
      expect(probe.read(nativeEmptyStateStartersProvider('claude')), isEmpty);
      expect(probe.read(nativeComposerActionsForBackendProvider('claude')), isEmpty);
      expect(probe.read(nativeComposerToolsForBackendProvider('claude')), isEmpty);
      expect(probe.read(nativeStripsForBackendProvider('claude')), isEmpty);
      expect(probe.read(nativeComposerDocksProvider('claude')), isEmpty);
      expect(probe.read(nativeComposerCommandsProvider('claude')), isEmpty);
      expect(probe.read(nativeComposerMentionsProvider('claude')), isEmpty);
      expect(probe.read(nativeMessageActionsForBackendProvider('claude')), isEmpty);
      expect(probe.read(nativeMessageFencesProvider('claude')), isEmpty);
      expect(probe.read(nativeSessionActionsForBackendProvider('claude')), isEmpty);
      expect(probe.read(nativePanelsForBackendProvider('claude')), isEmpty);
      expect(activeConnBuilt, 0);

      // 2) Full AgentChatScreen + plus panel + AgentConversationPanel graceful silent degradation.
      final chat = _ScriptedAgentChat(_agentView('claude', sessionId: null));

      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(() => _FixedHost(HostRef.thisComputer)),
            activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
            agentBackendsConnectionProvider.overrideWithValue(fakeConnection),
            localConnectionProvider.overrideWith(NoLocalEngine.new),
            sessionsProvider.overrideWith(() => FakeSessions()),
            engineSettingsProvider.overrideWith(_NoEngineSettings.new),
            agentBackendsProvider.overrideWith((ref) async => null),
            agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
            agentChatProvider.overrideWith(() => chat),
            selectedWorkspaceProvider.overrideWithValue(null),
            settingsProvider.overrideWith(() => TestSettings()),
            riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
            uiOverridesProvider.overrideWithValue(UiOverrides(host: HostRef.thisComputer, config: const UiConfig())),
          ],
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester, 6);

      expect(find.byType(AgentEmptyState), findsOneWidget);
      expect(find.byType(ComposerCapsuleRow), findsNothing);
      expect(find.byType(ComposerStrip), findsNothing);
      expect(find.byType(AgentDocks), findsOneWidget);
      expect(find.text('ExtStarter'), findsNothing);

      // Typing `@` without plugin mentions must NOT open an empty MentionPicker.
      await tester.enterText(find.byType(TextField), '@anything');
      await tester.pump(const Duration(milliseconds: 250));
      await pumpFrames(tester, 3);
      expect(find.byType(MentionPicker), findsNothing);

      // Plus panel degrades cleanly with no plugin tools card.
      await tester.tap(find.byType(AttachButton));
      await pumpFrames(tester, 4);
      expect(find.text('ExtTool'), findsNothing);
      expect(find.text('DshTool'), findsNothing);
      Navigator.of(tester.element(find.byType(AgentChatScreen))).pop();
      await pumpFrames(tester, 4);

      // Sending still succeeds cleanly without errors.
      await tester.enterText(find.byType(TextField), 'hello pure agent');
      await pumpFrames(tester, 2);
      tester.widget<Composer>(find.byType(Composer)).onSend();
      await pumpFrames(tester, 4);
      expect(chat.sentMessages, hasLength(1));
      expect(chat.sentMessages.single.text, 'hello pure agent');

      // AgentConversationPanel also degrades cleanly with no plugins tab or plugin rows.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(() => _FixedHost(HostRef.thisComputer)),
            activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
            agentBackendsConnectionProvider.overrideWithValue(fakeConnection),
            agentBackendsProvider.overrideWith((ref) async => null),
            agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
            agentChatProvider.overrideWith(() => _ScriptedAgentChat(_agentView('claude', sessionId: 's1'))),
            selectedWorkspaceProvider.overrideWithValue(null),
            settingsProvider.overrideWith(() => TestSettings()),
            uiOverridesProvider.overrideWithValue(UiOverrides(host: HostRef.thisComputer, config: const UiConfig())),
            nativeBridgeProvider.overrideWithValue(null),
          ],
          const Scaffold(body: AgentConversationPanel()),
        ),
      );
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('agent-pane-plugins')), findsNothing);
      expect(find.text('ExtSessionAction'), findsNothing);
    });

    testWidgets('AgentChatScreen and AgentConversationPanel never cold-boot activeConnectionProvider, and nativeBridgeProvider updates reactively', (
      tester,
    ) async {
      usePhoneView(tester);
      debugDesktop = true;
      addTearDown(() => debugDesktop = false);

      // 1) Reactive nativeBridgeProvider: starts null without touching activeConnectionProvider,
      // then automatically resolves once dshPresenceProvider reports running=true.
      var reactiveConnBuilt = 0;
      final presence = _ScriptedDshPresence(const DshPresence(installed: true, running: false));
      final probe = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.thisComputer)),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
          dshPresenceProvider.overrideWith(() => presence),
          activeConnectionProvider.overrideWith((ref) {
            reactiveConnBuilt++;
            return AsyncData<HostConnection?>(fakeConnection);
          }),
        ],
      );
      addTearDown(probe.dispose);
      final bridgeSub = probe.listen(nativeBridgeProvider, (_, _) {});
      addTearDown(bridgeSub.close);
      await probe.read(dshPresenceProvider.future);
      expect(probe.read(nativeBridgeProvider), isNull);
      expect(reactiveConnBuilt, 0);

      presence.setRunning(true);
      expect(probe.read(nativeBridgeProvider), isNotNull);
      expect(reactiveConnBuilt, 1);

      // 2) Full AgentChatScreen + AgentConversationPanel render with ZERO activeConnectionProvider builds.
      var uiConnBuilt = 0;
      List<Override> commonOverrides() => [
        activeHostProvider.overrideWith(() => _FixedHost(HostRef.thisComputer)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        dshPresenceProvider.overrideWith(() => _ScriptedDshPresence(const DshPresence(installed: false, running: false))),
        activeConnectionProvider.overrideWith((ref) {
          uiConnBuilt++;
          return const AsyncData<HostConnection?>(null);
        }),
        agentBackendsConnectionProvider.overrideWithValue(fakeConnection),
        localConnectionProvider.overrideWith(NoLocalEngine.new),
        sessionsProvider.overrideWith(() => FakeSessions()),
        agentBackendsProvider.overrideWith((ref) async => null),
        agentChatProvider.overrideWith(() => _ScriptedAgentChat(_agentView('claude', sessionId: 's1'))),
        selectedWorkspaceProvider.overrideWithValue(null),
        settingsProvider.overrideWith(() => TestSettings()),
        riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        uiOverridesProvider.overrideWithValue(UiOverrides(host: HostRef.thisComputer, config: const UiConfig())),
      ];

      await tester.pumpWidget(testApp(overrides: commonOverrides(), const AgentChatScreen()));
      await pumpFrames(tester, 6);
      expect(uiConnBuilt, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(testApp(overrides: commonOverrides(), const Scaffold(body: AgentConversationPanel())));
      await pumpFrames(tester, 6);
      expect(uiConnBuilt, 0);
    });
  });

  group('P1-1 / P1-2 / P1-3 external-agent backend isolation & routing regressions', () {
    testWidgets('preserves backend in panels/canvases and prevents ext: misrouting on command/session/terminal', (
      tester,
    ) async {
      usePhoneView(tester);
      debugNativeCanvasWebView = false;
      addTearDown(() => debugNativeCanvasWebView = null);

      final contribs = DshGoContributions.fromJson({
        'v': 1,
        'bridge': '0.5.0',
        'rev': 'p1-1',
        'limits': {},
        'plugins': [
          _pluginJson(
            'ext-viz',
            title: 'ExtViz',
            capabilities: ['canvas'],
            extra: {
              'panels': [
                {'id': 'fb', 'title': 'ExtFallback', 'placement': ['session.tab'], 'live': false, 'backends': ['external']},
              ],
              'canvases': [
                {
                  'id': 'board',
                  'title': 'ExtBoard',
                  'entry': 'index.html',
                  'placement': ['session.tab'],
                  'fallbackPanel': 'fb',
                  'live': false,
                  'ready': true,
                  'backends': ['external'],
                },
              ],
            },
          ),
        ],
      })!;
      final bridge = _AgentParityBridge(contribs)
        ..views['ext-viz/fb'] = const DshGoView(
          pkg: 'ext-viz',
          id: 'fb',
          view: {'type': 'text', 'text': 'FallbackForClaude'},
        );

      late WidgetRef ref;
      late BuildContext ctx;
      final sessions = _FixedCurrentSession('dsh-s1');

      await tester.pumpWidget(
        testApp(
          overrides: [
            ...nativeOverrides(bridge),
            currentSessionProvider.overrideWith(() => sessions),
            hostTerminalsProvider.overrideWith((ref) async => true),
          ],
          Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                r.watch(nativeContributionsProvider);
                ref = r;
                ctx = context;
                return const Text('host');
              },
            ),
          ),
        ),
      );
      await pumpFrames(tester, 4);

      // 1) openNativeCanvas degrades to fallbackPanel while keeping backend='claude'.
      final plugin = ref.read(nativeContributionsProvider).plugin('ext-viz')!;
      final canvas = plugin.canvases.single;
      unawaited(openNativeCanvas(ctx, ref, plugin, canvas, sessionId: 'ext:claude:s5', backend: 'claude'));
      await pumpFrames(tester, 6);
      expect(find.text('FallbackForClaude'), findsOneWidget);
      expect(
        bridge.viewCalls.any(
          (c) => c.pkg == 'ext-viz' && c.id == 'fb' && c.scope == const DshGoScope(sessionId: 'ext:claude:s5', backend: 'claude'),
        ),
        isTrue,
      );
      Navigator.of(ctx).pop();
      await pumpFrames(tester, 4);

      // 2) openNativePage('session') with ext: never corrupts DSH currentSessionProvider.
      await openNativePage(ctx, ref, 'session', params: const {'sessionId': 'ext:claude:s5'});
      expect(ref.read(currentSessionProvider), 'dsh-s1');

      // 3) runComposerCommand with ext: refuses without calling DSH chatProvider.
      await runComposerCommand(ctx, ref, '/compact', sessionId: 'ext:claude:s5', backend: 'claude');
      await pumpFrames(tester, 2);
      expect(find.byType(SnackBar), findsOneWidget);

      // 4) openNativePage('terminal') with ext: opens host terminal (sessionId: hostTerminalOwner), never ext:.
      unawaited(
        openNativePage(
          ctx,
          ref,
          'terminal',
          sessionId: 'ext:claude:s5',
          backend: 'claude',
          params: const {'cwd': '/repo/ext'},
        ),
      );
      await pumpFrames(tester, 6);
      final termPage = tester.widget<TerminalPage>(find.byType(TerminalPage));
      expect(termPage.sessionId, hostTerminalOwner);
      expect(termPage.cwd, '/repo/ext');
    });

    testWidgets('ChangeCard & AgentConversationPanel isolate external diffs, mount overview.cards and session.tab canvases', (
      tester,
    ) async {
      usePhoneView(tester);
      debugNativeCanvasWebView = false;
      addTearDown(() => debugNativeCanvasWebView = null);

      final contribs = DshGoContributions.fromJson({
        'v': 1,
        'bridge': '0.5.0',
        'rev': 'p1-2',
        'limits': {},
        'plugins': [
          _pluginJson(
            'dsh-only-diff',
            title: 'DshDiff',
            capabilities: ['before-send'],
            extra: {
              'diff.actions': [
                {'id': 'da-dsh', 'label': 'DshDiffAct', 'ready': true},
              ],
              'overview.cards': [
                {'id': 'oc-dsh', 'title': 'DshOverviewCard', 'live': false, 'ready': true},
              ],
            },
          ),
          _pluginJson(
            'ext-only-diff',
            title: 'ExtDiff',
            capabilities: ['canvas', 'before-send'],
            extra: {
              'diff.actions': [
                {'id': 'da-ext', 'label': 'ExtDiffAct', 'ready': true, 'backends': ['external']},
              ],
              'overview.cards': [
                {'id': 'oc-ext', 'title': 'ExtOverviewCard', 'live': false, 'ready': true, 'backends': ['external']},
              ],
              'panels': [
                {'id': 'fb-tab', 'title': 'ExtTabFb', 'placement': ['plugin'], 'live': false, 'backends': ['external']},
              ],
              'canvases': [
                {
                  'id': 'cv-tab',
                  'title': 'ExtTabCanvas',
                  'entry': 'index.html',
                  'placement': ['session.tab'],
                  'fallbackPanel': 'fb-tab',
                  'live': false,
                  'ready': true,
                  'backends': ['external'],
                },
              ],
            },
          ),
        ],
      })!;

      final bridge = _AgentParityBridge(contribs)
        ..views['ext-only-diff/oc-ext'] = const DshGoView(
          pkg: 'ext-only-diff',
          id: 'oc-ext',
          view: {'type': 'text', 'text': 'ExtOverviewBody'},
        )
        ..views['ext-only-diff/fb-tab'] = const DshGoView(
          pkg: 'ext-only-diff',
          id: 'fb-tab',
          view: {'type': 'text', 'text': 'ExtCanvasTabFallback'},
        );

      // P1-3 client beforeSend backend filter: even with consent on both, claude only runs ext-only-diff.
      final container = ProviderContainer(
        overrides: [
          ...nativeOverrides(bridge),
          nativeBeforeSendAllowedProvider('dsh-only-diff').overrideWithValue(true),
          nativeBeforeSendAllowedProvider('ext-only-diff').overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);
      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const SizedBox.shrink()));
      await pumpFrames(tester, 4);
      expect(container.read(nativeAuthorizedBeforeSendPluginsForBackendProvider('claude')), ['ext-only-diff']);
      expect(container.read(nativeAuthorizedBeforeSendPluginsForBackendProvider('dsh')), ['dsh-only-diff']);

      // ChangeCard inside AgentChatList passes ext sessionId + backend to ChangeDiffPage (no DSH leak).
      const diffText = '@@ -1,1 +1,1 @@\n-old\n+new';
      final transcript = AgentTranscript()
        ..apply([
          {'type': 'user.message', 'seq': 1, 'id': 'u1', 'text': 'edit'},
          {
            'type': 'tool.call',
            'seq': 2,
            'callId': 'tc1',
            'name': 'Edit',
            'input': {'file_path': 'lib/demo.dart', 'old_string': 'old', 'new_string': 'new'},
          },
          {
            'type': 'tool.result',
            'seq': 3,
            'callId': 'tc1',
            'output': diffText,
          },
        ]);
      _ScriptedAgentChat makeChat() => _ScriptedAgentChat(_agentView('claude', sessionId: 's9', transcript: transcript));
      final initialView = _agentView('claude', sessionId: 's9', transcript: transcript);

      await tester.pumpWidget(
        testApp(
          overrides: [
            ..._agentOverrides(chat: makeChat(), backendId: 'claude', bridge: bridge),
            currentSessionProvider.overrideWith(() => _FixedCurrentSession('dsh-unrelated')),
          ],
          Scaffold(
            body: AgentChatList(
              items: initialView.items,
              turns: initialView.turns,
              running: false,
              transcript: transcript,
              sessionId: 'ext:claude:s9',
              backend: 'claude',
            ),
          ),
        ),
      );
      await pumpFrames(tester, 6);

      // Open diff from ChangeCard with FileChange.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        testApp(
          overrides: [
            ..._agentOverrides(chat: makeChat(), backendId: 'claude', bridge: bridge),
            currentSessionProvider.overrideWith(() => _FixedCurrentSession('dsh-unrelated')),
          ],
          Scaffold(
            body: ChangeCard(
              files: const [
                FileChange(
                  path: 'lib/demo.dart',
                  added: 1,
                  removed: 1,
                  edits: 1,
                  created: false,
                  lines: [],
                ),
              ],
              sessionId: 'ext:claude:s9',
              backend: 'claude',
            ),
          ),
        ),
      );
      await pumpFrames(tester, 4);
      await tester.tap(find.textContaining('demo.dart'));
      await pumpFrames(tester, 6);

      final diffPage = tester.widget<ChangeDiffPage>(find.byType(ChangeDiffPage));
      expect(diffPage.sessionId, 'ext:claude:s9');
      expect(diffPage.backend, 'claude');
      await tester.tap(find.byKey(const ValueKey('diff-plugin-actions')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('context-action|diff.actions|ext-only-diff|da-ext')), findsOneWidget);
      expect(find.text('ExtDiffAct'), findsOneWidget);
      expect(find.text('DshDiffAct'), findsNothing);

      // AgentConversationPanel mounts overview.cards + session.tab canvases for external backend.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        testApp(
          overrides: _agentOverrides(chat: makeChat(), backendId: 'claude', bridge: bridge),
          const Scaffold(body: AgentConversationPanel()),
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.text('ExtOverviewBody'), findsOneWidget);
      expect(find.text('DshOverviewCard'), findsNothing);

      final pluginsChip = find.byKey(const ValueKey('agent-pane-plugins'));
      expect(pluginsChip, findsOneWidget);
      await tester.tap(pluginsChip);
      await pumpFrames(tester, 8);
      expect(find.byKey(const ValueKey('agent-session-canvas|ext-only-diff|cv-tab')), findsOneWidget);
      expect(find.text('ExtCanvasTabFallback'), findsOneWidget);
    });
  });
}
