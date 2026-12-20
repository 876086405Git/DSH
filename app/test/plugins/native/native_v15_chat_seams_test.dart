// Tests for NA v1.5 chat UI seams:
// - chat.header.actions + ui.json headerActions (wide <=2 / narrow <=1 + overflow)
// - emptyState.starters + ui.json suggestions (total <=6, backend filter, provenance)
// - composer.commands (app > host > plugin > skill priority, slash palette & execution)
// - composer.mentions (200ms debounce, 1.5s timeout, backend/prefix filter, insert token)
// - message.fences (zero-WebView v2 rendering, streaming guard, 4 auto-expanded budget, source toggle, LRU cache)
// - composer.docks (DockStack max 2 slots, collapse/expand, backend filter, interactive action)
// - composer.beforeSend guard (zero traffic without opt-in, 300ms fail-open, block/modify/confirm, slash guard)

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/commands_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/mention_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/dock/dock_stack.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/mention/mention_chip.dart';
import 'package:dsh_app/ui/chat/mention/mention_controller.dart';
import 'package:dsh_app/ui/chat/mention/mention_picker.dart';
import 'package:dsh_app/ui/chat/mention/mention_syntax.dart';
import 'package:dsh_app/ui/chat/mention/mention_text_controller.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/slash_palette.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/plugins/native/native_before_send_guard.dart';
import 'package:dsh_app/ui/plugins/native/native_dock_slot.dart';
import 'package:dsh_app/ui/plugins/native/native_empty_starters.dart';
import 'package:dsh_app/ui/plugins/native/native_fence_block.dart';
import 'package:dsh_app/ui/plugins/native/native_header_actions.dart';
import 'package:dsh_app/ui/plugins/native/native_message_scope.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui/plugins/view/plugin_view.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/support/harness.dart';
import 'support.dart';

class _V15ChatBridge extends FakeBridge {
  _V15ChatBridge([super.raw]);

  final fenceCalls = <({String pkg, String id, String language, String content, DshGoScope scope})>[];
  FutureOr<DshGoFenceResult> Function(String pkg, String id, String language, String content, DshGoScope scope)?
  onRenderFence;

  final beforeSendCalls = <({List<String> plugins, String text, DshGoScope scope, List<DshGoAttachmentMeta> attachments})>[];
  FutureOr<DshGoBeforeSendResult> Function(
    List<String> plugins,
    String text,
    DshGoScope scope,
    List<DshGoAttachmentMeta> attachments,
  )?
  onBeforeSend;

  final mentionCalls = <({String query, String? prefix, DshGoScope scope})>[];
  FutureOr<DshGoMentionResult> Function(String query, String? prefix, DshGoScope scope)? onQueryMentions;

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
    if (onRenderFence != null) return await onRenderFence!(pkg, id, language, content, scope);
    return DshGoFenceResult(
      pkg: pkg,
      id: id,
      view: {
        'type': 'stack',
        'children': [
          {'type': 'text', 'text': 'Rendered:${content.trim()}'},
        ],
      },
    );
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

  @override
  Future<DshGoMentionResult> queryMentions({
    required String query,
    String? prefix,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) async {
    mentionCalls.add((query: query, prefix: prefix, scope: scope));
    if (onQueryMentions != null) return await onQueryMentions!(query, prefix, scope);
    return super.queryMentions(query: query, prefix: prefix, scope: scope, locale: locale);
  }
}

Map<String, Object?> _v15Plugin(
  String pkg, {
  String title = 'DemoPlugin',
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

DshGoContributions _contribs(List<Map<String, Object?>> plugins) =>
    DshGoContributions.fromJson({'v': 1, 'bridge': '0.5.0', 'rev': 'v15', 'limits': {}, 'plugins': plugins})!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clearNativeFenceCache();
  });

  group('chat.header.actions + ui.json headerActions', () {
    testWidgets('wide shows at most 2 direct actions + overflow; narrow shows 1 + overflow and runs sheet action', (
      tester,
    ) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'p1',
            title: 'Alpha',
            extra: {
              'chat.header.actions': [
                {'id': 'a1', 'label': 'Pin', 'icon': 'pin', 'ready': true, 'backends': ['*']},
              ],
            },
          ),
          _v15Plugin(
            'p2',
            title: 'Beta',
            extra: {
              'chat.header.actions': [
                {'id': 'a2', 'label': 'Sync', 'icon': 'refresh', 'ready': true, 'backends': ['dsh']},
              ],
            },
          ),
        ]),
      );
      final composer = FakeComposer(sessionId: 's1');
      final uiHeader = [
        const UiHeaderCustomItem(id: 'u1', icon: 'bolt', label: 'Quick', action: UiSendAction('hello from header')),
      ];

      Widget buildHeader({required bool narrow, String backend = 'dsh'}) => testApp(
        Scaffold(
          body: withComposer(
            composer,
            Column(
              children: [
                ChatHeader(
                  title: 'Test Chat',
                  status: const HeaderStatus(StatusTone.ok, 'Connected'),
                  sessionId: 's1',
                  backend: backend,
                  onNewChat: () {},
                ),
                NativeHeaderActions(sessionId: 's1', backend: backend, narrow: narrow),
              ],
            ),
          ),
        ),
        overrides: [
          nativeBridgeProvider.overrideWithValue(bridge),
          activeHostProvider.overrideWith(LocalHost.new),
          installedPluginsProvider.overrideWith(() => FixedBundles(const [])),
          uiOverridesProvider.overrideWithValue(
            UiOverrides(
              host: HostRef.local,
              config: UiConfig(headerActions: uiHeader),
            ),
          ),
        ],
      );

      // Wide: 1 ui.json + 2 plugins = 3 total -> 2 direct + 1 overflow.
      await tester.pumpWidget(buildHeader(narrow: false));
      await tester.pumpAndSettle();

      final standalone = find.byType(NativeHeaderActions).last;
      expect(
        find.descendant(of: standalone, matching: find.byKey(const ValueKey('native-header-action-ui:u1'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: standalone, matching: find.byKey(const ValueKey('native-header-action-p1#a1'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: standalone, matching: find.byKey(const ValueKey('native-header-action-p2#a2'))),
        findsNothing,
      );
      expect(
        find.descendant(of: standalone, matching: find.byKey(const ValueKey('native-header-overflow'))),
        findsOneWidget,
      );

      // Narrow: 1 direct + overflow containing the rest.
      await tester.pumpWidget(buildHeader(narrow: true));
      await tester.pumpAndSettle();
      final narrowStandalone = find.byType(NativeHeaderActions).last;
      expect(
        find.descendant(of: narrowStandalone, matching: find.byKey(const ValueKey('native-header-action-ui:u1'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: narrowStandalone, matching: find.byKey(const ValueKey('native-header-action-p1#a1'))),
        findsNothing,
      );

      // Open overflow sheet and invoke p1#a1.
      await tester.tap(find.descendant(of: narrowStandalone, matching: find.byKey(const ValueKey('native-header-overflow'))));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('native-header-overflow-p1#a1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('native-header-overflow-p1#a1')));
      await tester.pumpAndSettle();
      expect(bridge.invocations, hasLength(1));
      expect(bridge.invocations.single.surface, 'chat.header.actions');
      expect(bridge.invocations.single.scope.backend, 'dsh');

      // External backend filters out DSH-only p2#a2 and keeps p1#a1 (`*`).
      await tester.pumpWidget(buildHeader(narrow: false, backend: 'claude'));
      await tester.pumpAndSettle();
      final extStandalone = find.byType(NativeHeaderActions).last;
      expect(
        find.descendant(of: extStandalone, matching: find.byKey(const ValueKey('native-header-action-p1#a1'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: extStandalone, matching: find.byKey(const ValueKey('native-header-overflow'))),
        findsNothing,
      );
    });
  });

  group('emptyState.starters + ui.json suggestions', () {
    testWidgets('merges defaults and plugin starters up to 6 and executes starter effect', (tester) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'starters-a',
            title: 'StarterKit',
            extra: {
              'emptyState.starters': [
                {
                  'id': 'st1',
                  'title': 'Daily brief',
                  'subtitle': 'Summarize today',
                  'icon': 'bolt',
                  'ready': true,
                  'effect': [
                    {'type': 'insert', 'text': 'Summarize my day'},
                  ],
                },
                {'id': 'st2', 'title': 'Audit repo', 'ready': true},
              ],
            },
          ),
          _v15Plugin(
            'starters-b',
            title: 'Extra',
            extra: {
              'emptyState.starters': [
                {'id': 'st3', 'title': 'Overflow starter', 'ready': true},
              ],
            },
          ),
        ]),
      );
      final composer = FakeComposer(sessionId: null);
      late List<ChatSuggestion> merged;

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: withComposer(
              composer,
              Consumer(
                builder: (context, ref, _) {
                  merged = mergedEmptyStateSuggestions(context, ref, defaults: defaultSuggestions);
                  return ChatEmptyState(
                    connected: true,
                    suggestions: merged,
                    tips: const [],
                    onSuggestion: (s) => composer.insert(s.prompt),
                  );
                },
              ),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await tester.pumpAndSettle();

      // 4 defaults + 2 plugin starters = 6 (capped at NativeLimits.startersTotal).
      expect(merged, hasLength(NativeLimits.startersTotal));
      expect(merged.any((s) => s.label == 'Daily brief' && s.source == 'StarterKit'), isTrue);
      expect(merged.any((s) => s.label == 'Overflow starter'), isFalse);

      // Tapping static-effect starter inserts into composer without sending.
      await tester.tap(find.text('Daily brief'));
      await tester.pumpAndSettle();
      expect(composer.inserted, ['Summarize my day']);
      expect(bridge.invocations, isEmpty);
    });
  });

  group('composer.commands', () {
    test('mergeSlashCommands keeps app > host > plugin > skill priority', () {
      const host = [
        SlashCommand(name: 'compact', label: 'Compact', description: 'Host compact'),
      ];
      final plugins = [
        const SlashCommand(
          name: 'new',
          label: 'Fake New',
          description: 'Must be dropped',
          kind: SlashCommandKind.plugin,
        ),
        const SlashCommand(
          name: 'compact',
          label: 'Fake Compact',
          description: 'Must be dropped',
          kind: SlashCommandKind.plugin,
        ),
        const SlashCommand(
          name: 'lint',
          label: 'Lint',
          description: 'Run linter',
          kind: SlashCommandKind.plugin,
          pluginTitle: 'CodeTools',
        ),
      ];
      const skills = [
        SlashCommand(name: 'lint', label: 'lint', description: 'Skill lint', kind: SlashCommandKind.skill),
        SlashCommand(name: 'review', label: 'review', description: 'Skill review', kind: SlashCommandKind.skill),
      ];

      final merged = mergeSlashCommands(host, plugins: plugins, skills: skills);
      expect(merged.where((c) => c.name == 'new').single.kind, SlashCommandKind.app);
      expect(merged.where((c) => c.name == 'compact').single.kind, SlashCommandKind.host);
      expect(merged.where((c) => c.name == 'lint').single.kind, SlashCommandKind.plugin);
      expect(merged.where((c) => c.name == 'review').single.kind, SlashCommandKind.skill);
    });

    testWidgets('runNativeSlashCommand invokes composer.commands with args and renders in SlashPalette', (tester) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'cmd-pkg',
            title: 'DevKit',
            extra: {
              'composer.commands': [
                {
                  'id': 'lint',
                  'name': 'lint',
                  'label': 'Lint',
                  'description': 'Check style',
                  'hint': '<path>',
                  'takesInput': true,
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      );
      final composer = FakeComposer(sessionId: 's1');
      late WidgetRef capturedRef;
      late BuildContext capturedCtx;

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: withComposer(
              composer,
              Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  capturedCtx = context;
                  final cmds = ref.watch(nativeSlashCommandsProvider('dsh'));
                  final content = PaletteContent.of(cmds, '/lin');
                  if (content == null) return const SizedBox.shrink();
                  return SlashPalette(content: content, onPick: (_) {});
                },
              ),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await tester.pumpAndSettle();

      final cmds = capturedRef.read(nativeSlashCommandsProvider('dsh'));
      expect(cmds, hasLength(1));
      expect(slashPickInsertsText(cmds.single, hasSuffix: false), isTrue);
      expect(find.textContaining('DevKit'), findsOneWidget);

      await runNativeSlashCommand(
        capturedCtx,
        capturedRef,
        cmds.single.nativeCommand!,
        args: 'lib/main.dart',
        sessionId: 's1',
        composer: composer,
      );
      expect(bridge.invocations, hasLength(1));
      expect(bridge.invocations.single.surface, 'composer.commands');
      expect(bridge.invocations.single.value, {'args': 'lib/main.dart'});
    });
  });

  group('composer.mentions', () {
    test('pluginMentionPattern round-trips in MentionToken and parseMessageMentions', () {
      final raw = formatPluginMention('gh:42', 'Issue #42');
      final token = MentionToken.fromRaw(raw, 0);
      expect(token, isNotNull);
      expect(token!.kind, MentionKind.plugin);
      expect(token.label, 'Issue #42');

      final parsed = parseMessageMentions('Check $raw now');
      expect(parsed, hasLength(1));
      expect(parsed.single.kind, MentionKind.plugin);
      expect(parsed.single.label, 'Issue #42');
    });

    testWidgets('debounces 200ms, passes scope.backend & prefix, handles timeout, and inserts mention', (tester) async {
      final input = MentionTextController();
      addTearDown(input.dispose);
      final calls = <({String query, String? prefix, DshGoScope scope})>[];

      final controller = MentionPickerController(
        input: input,
        source: () => null,
        sessionId: () => 's1',
        localSessions: () async => const [],
        recents: MentionRecents(),
        backend: () => 'claude',
        pluginDebounce: const Duration(milliseconds: 200),
        pluginTimeout: const Duration(milliseconds: 150),
        pluginSources: () => const [
          NativeMentionSource(package: 'gh', id: 'issues', prefix: 'gh', label: 'GitHub', backends: ['*']),
        ],
        queryPluginMentions: ({required query, prefix, required scope}) async {
          calls.add((query: query, prefix: prefix, scope: scope));
          if (query == 'slow') {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          return DshGoMentionResult(
            items: [
              DshGoMentionItem(
                pkg: 'gh',
                id: 'issues',
                prefix: 'gh',
                label: 'Fix login #42',
                detail: 'open',
                insertText: formatPluginMention('gh:42', 'Fix login #42'),
              ),
            ],
          );
        },
      );
      addTearDown(controller.dispose);

      // Type `@gh:42` and confirm 200ms debounce prevents premature query.
      input.value = const TextEditingValue(text: '@gh:42', selection: TextSelection.collapsed(offset: 6));
      await tester.pump(const Duration(milliseconds: 100));
      expect(calls, isEmpty);

      await tester.pump(const Duration(milliseconds: 120));
      expect(calls, hasLength(1));
      expect(calls.single.prefix, 'gh');
      expect(calls.single.query, '42');
      expect(calls.single.scope.backend, 'claude');
      expect(controller.sections, hasLength(1));
      expect(controller.sections.single.title, 'GitHub');

      // Render picker and verify pick inserts chip token.
      await tester.pumpWidget(testApp(Scaffold(body: MentionPicker(controller: controller))));
      await tester.pump();
      expect(find.text('Fix login #42'), findsOneWidget);
      controller.pick(controller.items.single);
      expect(input.text, '${formatPluginMention('gh:42', 'Fix login #42')} ');
      expect(input.tokens.single.kind, MentionKind.plugin);
      expect(MentionChip.iconFor(MentionKind.plugin), isNotNull);

      // Timeout fails gracefully without throwing.
      input.value = const TextEditingValue(text: '@gh:slow', selection: TextSelection.collapsed(offset: 8));
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump(const Duration(milliseconds: 200));
      expect(controller.loading, isFalse);
      expect(controller.items, isEmpty);
      // Drain the delayed test future cleanly.
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('message.fences', () {
    testWidgets('skips streaming render, caches closed v2 view, toggles source, and enforces 4-fence expand budget', (
      tester,
    ) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'chart-pkg',
            title: 'ChartBox',
            extra: {
              'message.fences': [
                {
                  'id': 'chart',
                  'languages': ['chartbox'],
                  'label': 'Chart',
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      );

      // 1. Streaming unclosed fence never invokes bridge.
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: NativeMessageScope(
              sessionId: 's1',
              messageId: 'm1',
              backend: 'dsh',
              child: MarkdownBody(text: '```chartbox\npartial', streaming: true),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(bridge.fenceCalls, isEmpty);

      // 2. Five closed fences in one message: first 4 auto-expand, 5th stays collapsed until tapped.
      final fiveFences = [for (var i = 1; i <= 5; i++) '```chartbox\nitem-$i\n```'].join('\n\n');
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(
              child: NativeMessageScope(
                sessionId: 's1',
                messageId: 'm2',
                backend: 'dsh',
                child: MarkdownBody(text: fiveFences),
              ),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await tester.pumpAndSettle();

      expect(bridge.fenceCalls, hasLength(4));
      expect(bridge.fenceCalls.first.scope.sessionId, 's1');
      expect(bridge.fenceCalls.first.scope.messageId, 'm2');
      expect(bridge.fenceCalls.first.scope.backend, 'dsh');
      expect(find.text('Rendered:item-1'), findsOneWidget);
      expect(find.text('Rendered:item-4'), findsOneWidget);
      expect(find.text('Rendered:item-5'), findsNothing);
      expect(find.byKey(const ValueKey('native-fence-collapsed-chart')), findsOneWidget);

      // Toggle source on first rendered fence and back.
      await tester.tap(find.byKey(const ValueKey('native-fence-source-chart')).first);
      await tester.pumpAndSettle();
      expect(find.byType(CodeBlock), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('native-fence-source-chart')).first);
      await tester.pumpAndSettle();
      expect(find.text('Rendered:item-1'), findsOneWidget);
      // Cache hit: still only 4 bridge calls.
      expect(bridge.fenceCalls, hasLength(4));

      // Expand 5th fence on demand.
      await tester.tap(find.byKey(const ValueKey('native-fence-expand-chart')));
      await tester.pumpAndSettle();
      expect(bridge.fenceCalls, hasLength(5));
      expect(find.text('Rendered:item-5'), findsOneWidget);
    });

    testWidgets('degrades fences exceeding 16384 bytes directly to CodeBlock without invoking bridge', (tester) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'chart-pkg',
            title: 'ChartBox',
            extra: {
              'message.fences': [
                {
                  'id': 'chart',
                  'languages': ['chartbox'],
                  'label': 'Chart',
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      );
      final oversized = 'x' * 16385;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(
              child: NativeMessageScope(
                sessionId: 's1',
                messageId: 'm-big',
                backend: 'dsh',
                child: MarkdownBody(text: '```chartbox\n$oversized\n```'),
              ),
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await tester.pumpAndSettle();
      expect(bridge.fenceCalls, isEmpty);
      expect(find.byType(CodeBlock), findsOneWidget);
    });

    testWidgets('standalone MarkdownBody outside NativeMessageScope never activates native bridge', (tester) async {
      var bridgeEvaluated = false;
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: MarkdownBody(text: '```chartbox\nitem-1\n```')),
          overrides: [
            nativeBridgeProvider.overrideWith((ref) {
              bridgeEvaluated = true;
              return null;
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(bridgeEvaluated, isFalse);
      expect(find.byType(NativeFenceBlock), findsNothing);
      expect(find.byType(CodeBlock), findsOneWidget);
    });
  });

  group('composer.docks', () {
    testWidgets('caps at 2 slots in DockStack, supports collapse/expand and action tap', (tester) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'dock-a',
            title: 'Build',
            extra: {
              'composer.docks': [
                {'id': 'd1', 'title': 'Build Status', 'collapsible': true, 'defaultCollapsed': true, 'ready': true},
              ],
            },
          ),
          _v15Plugin(
            'dock-b',
            title: 'Metrics',
            extra: {
              'composer.docks': [
                {'id': 'd2', 'title': 'Live Cost', 'collapsible': true, 'defaultCollapsed': false, 'ready': true},
              ],
            },
          ),
          _v15Plugin(
            'dock-c',
            title: 'Third',
            extra: {
              'composer.docks': [
                {'id': 'd3', 'title': 'Dropped Third', 'ready': true},
              ],
            },
          ),
        ]),
      );
      bridge.views['dock-a/d1'] = const DshGoView(
        pkg: 'dock-a',
        id: 'd1',
        view: {
          'type': 'stack',
          'children': [
            {'type': 'text', 'text': 'All green'},
            {
              'type': 'actions',
              'items': [
                {
                  'label': 'Rerun',
                  'action': {'id': 'rerun'},
                },
              ],
            },
          ],
        },
      );
      bridge.views['dock-b/d2'] = const DshGoView(
        pkg: 'dock-b',
        id: 'd2',
        view: {
          'type': 'stack',
          'children': [
            {'type': 'text', 'text': 'Cost \$0.02'},
          ],
        },
      );

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: DockStack(cards: nativeDockSlots(sessionId: 's1', backend: 'dsh')),
              ),
            ),
          ),
          overrides: [
            ...nativeOverrides(bridge),
            dockFoldedProvider.overrideWith(_UnfoldedDock.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Build Status'), findsOneWidget);
      expect(find.text('Live Cost'), findsOneWidget);
      expect(find.text('Dropped Third'), findsNothing);
      // dock-a starts collapsed (`defaultCollapsed: true`), only dock-b's view is open initially.
      expect(find.byType(PluginView), findsOneWidget);

      // Expand dock-a (started collapsed) and tap its action button.
      await tester.tap(find.byKey(const ValueKey('native-dock-header-d1')));
      await tester.pumpAndSettle();
      expect(find.byType(PluginView), findsNWidgets(2));
      await tester.tap(find.text('Rerun'));
      await tester.pumpAndSettle();

      expect(bridge.invocations, hasLength(1));
      expect(bridge.invocations.single.surface, 'composer.docks');
      expect(bridge.invocations.single.action, 'rerun');
    });
  });

  group('composer.beforeSend guard', () {
    test('sanitizeBeforeSendModifiedText blocks slash-command injection', () {
      expect(sanitizeBeforeSendModifiedText(original: 'hello', modified: '/compact'), isNull);
      expect(sanitizeBeforeSendModifiedText(original: 'hello', modified: '   /new'), isNull);
      expect(sanitizeBeforeSendModifiedText(original: 'hello', modified: 'hello'), isNull);
      expect(sanitizeBeforeSendModifiedText(original: 'hello', modified: '   '), isNull);
      expect(sanitizeBeforeSendModifiedText(original: 'hello', modified: 'hello redacted'), 'hello redacted');
    });

    testWidgets('zero network without opt-in; handles block, modify, and 300ms fail-open', (tester) async {
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin('guard', title: 'SecretGuard', capabilities: ['before-send']),
        ]),
      );
      late BuildContext ctx;
      late WidgetRef ref;

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                ctx = context;
                ref = r;
                // Keep contributions warm just like NativeComposerBar does on ChatScreen.
                r.watch(nativeContributionsProvider);
                return const SizedBox.shrink();
              },
            ),
          ),
          overrides: nativeOverrides(bridge),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Default opt-out: zero bridge calls.
      final d0 = await runNativeBeforeSendGuard(ctx, ref, text: 'hi', sessionId: 's1');
      expect(d0, isA<BeforeSendProceed>());
      expect((d0 as BeforeSendProceed).text, 'hi');
      expect(bridge.beforeSendCalls, isEmpty);

      // Enable explicit opt-in for guard.
      await ref.read(nativeBeforeSendConsentProvider.notifier).setAllowed(HostRef.local, 'guard', true);
      await tester.pump();

      // 2. Timeout > 300ms fails open (advance FakeAsync clock past 300ms).
      bridge.onBeforeSend = (_, _, _, _) async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return const DshGoBeforeSendResult(allow: false, warning: 'late');
      };
      final timeoutFuture = runNativeBeforeSendGuard(
        ctx,
        ref,
        text: 'send fast',
        attachments: [DraftAttachment(name: 'a.txt', bytes: Uint8List.fromList([1, 2, 3]))],
        sessionId: 's1',
      );
      await tester.pump(const Duration(milliseconds: 350));
      final dTimeout = await timeoutFuture;
      expect(dTimeout, isA<BeforeSendProceed>());
      expect((dTimeout as BeforeSendProceed).text, 'send fast');
      expect(bridge.beforeSendCalls.single.attachments.single.name, 'a.txt');
      await tester.pump(const Duration(milliseconds: 200));

      // 3. allow: false -> user can override with "Ignore and send".
      bridge.onBeforeSend = (_, _, _, _) => const DshGoBeforeSendResult(
        allow: false,
        warning: 'Found API key',
        byPkg: 'guard',
      );
      final blockFuture = runNativeBeforeSendGuard(ctx, ref, text: 'secret=123', sessionId: 's1');
      await tester.pumpAndSettle();
      expect(find.textContaining('Found API key'), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      final dOverride = await blockFuture;
      expect(dOverride, isA<BeforeSendProceed>());
      expect((dOverride as BeforeSendProceed).text, 'secret=123');

      // 4. modifiedText -> user chooses "Use changes and send".
      bridge.onBeforeSend = (_, _, _, _) => const DshGoBeforeSendResult(
        allow: true,
        modifiedText: 'secret=[REDACTED]',
        confirmPrompt: 'Redact secret?',
        byPkg: 'guard',
      );
      final modFuture = runNativeBeforeSendGuard(ctx, ref, text: 'secret=123', sessionId: 's1');
      await tester.pumpAndSettle();
      expect(find.text('secret=[REDACTED]'), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      final dMod = await modFuture;
      expect(dMod, isA<BeforeSendProceed>());
      expect((dMod as BeforeSendProceed).text, 'secret=[REDACTED]');
      expect(dMod.modified, isTrue);
    });
  });

  group('ChatScreen integration: attach, ComposerInsert.attachments, and session.opened', () {
    testWidgets('receives ComposerInsert.attachments without stray text and emits session.opened on open', (
      tester,
    ) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin('hooks-pkg', title: 'Lifecycle', capabilities: ['hooks', 'attach']),
        ]),
      );
      final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            nativeBridgeProvider.overrideWithValue(bridge),
            installedPluginsProvider.overrideWith(() => FixedBundles(const [])),
          ],
        ),
      );
      await pumpFrames(tester, 10);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      // Contributions loaded via NativeComposerBar; switching sessions emits `session.opened`.
      container.read(currentSessionProvider.notifier).select('s2');
      await pumpFrames(tester, 4);
      expect(
        bridge.lifecycleEvents.any((e) => e.$1 == 'session.opened' && e.$2.sessionId == 's2' && e.$2.backend == 'dsh'),
        isTrue,
      );

      // ComposerInsert.attachments lands in tray without injecting stray space into input text.
      final draft = DraftAttachment(name: 'report.txt', bytes: Uint8List.fromList([65, 66, 67]));
      container.read(composerInsertProvider.notifier).request(ComposerInsert.attachments([draft], sessionId: 's2'));
      await pumpFrames(tester, 6);
      final field = tester.widget<TextField>(find.byType(TextField)).controller!;
      expect(field.text, isEmpty);
      expect(tester.widget<Composer>(find.byType(Composer)).hasAttachments, isTrue);

      // NativeComposerScope exposes NativeAttachmentComposerHost & NativeBackendComposerHost.
      final scope = NativeComposerScope.of(tester.element(find.byType(Composer)))!;
      expect(scope.host, isA<NativeAttachmentComposerHost>());
      expect(scope.host, isA<NativeBackendComposerHost>());
      expect((scope.host as NativeBackendComposerHost).backend, 'dsh');
    });

    testWidgets('ChatScreen plugin slash command with Chinese label alias preserves full args', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final bridge = _V15ChatBridge(
        _contribs([
          _v15Plugin(
            'tr-pkg',
            title: '译者',
            extra: {
              'composer.commands': [
                {
                  'id': 'translate',
                  'name': 'translate',
                  'label': '翻译',
                  'description': '翻译文本',
                  'hint': '<内容>',
                  'takesInput': true,
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      );
      final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            nativeBridgeProvider.overrideWithValue(bridge),
            installedPluginsProvider.overrideWith(() => FixedBundles(const [])),
          ],
        ),
      );
      await pumpFrames(tester, 10);

      await tester.enterText(find.byType(TextField), '/翻译 hello world');
      await pumpFrames(tester, 3);
      tester.widget<Composer>(find.byType(Composer)).onSend();
      await pumpFrames(tester, 6);

      expect(bridge.invocations, hasLength(1));
      expect(bridge.invocations.single.surface, 'composer.commands');
      expect(bridge.invocations.single.id, 'translate');
      expect(bridge.invocations.single.value, {'args': 'hello world'});
    });

    testWidgets('ChatList re-renders existing DSH reply when message.fences loads late or toggles off', (tester) async {
      usePhoneView(tester);
      clearNativeFenceCache();
      final bridge = _V15ChatBridge(_contribs(const []));
      final item = AssistantChatItem(
        id: 'm-fence-1',
        seq: 2,
        text: 'Chart:\n\n```chart\npoints=1,2,3\n```',
        reasoning: '',
      );
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': ChatState(loading: false, items: [item]),
        },
      );
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 0, bottomInset: 0)),
          overrides: [
            ...harness.overrides,
            ...nativeOverrides(bridge),
          ],
        ),
      );
      await pumpFrames(tester, 6);

      // Initially no message.fences contributed -> renders as raw CodeBlock.
      expect(find.byType(CodeBlock), findsOneWidget);
      expect(find.byType(NativeFenceBlock), findsNothing);

      // Late arrival of message.fences contribution -> already-rendered reply upgrades to NativeFenceBlock.
      bridge.raw = _contribs([
        _v15Plugin(
          'viz-pkg',
          title: 'Viz',
          extra: {
            'message.fences': [
              {
                'id': 'chart',
                'languages': ['chart'],
                'label': 'Chart',
                'ready': true,
              },
            ],
          },
        ),
      ]);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatList)));
      container.invalidate(nativeRawContributionsProvider);
      await pumpFrames(tester, 8);

      expect(find.byType(NativeFenceBlock), findsOneWidget);
      expect(find.textContaining('Rendered:points=1,2,3'), findsOneWidget);

      // Toggling message.fences off -> degrades cleanly back to CodeBlock.
      await container.read(nativeSurfacePrefsProvider.notifier).set(HostRef.local, 'viz-pkg', NativeSurface.messageFences, false);
      await pumpFrames(tester, 8);
      expect(find.byType(NativeFenceBlock), findsNothing);
      expect(find.byType(CodeBlock), findsOneWidget);
    });
  });
}

class _UnfoldedDock extends DockFoldController {
  @override
  bool build() => false;
}
