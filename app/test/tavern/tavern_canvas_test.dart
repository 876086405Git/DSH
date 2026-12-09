import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_canvas_calls.dart';
import 'package:dsh_app/tavern/tavern_card_scripts.dart';
import 'package:dsh_app/tavern/tavern_jump.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_script_wire.dart' show tavernScriptKey;
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/tavern/tavern_tool_turns.dart';
import 'package:dsh_app/ui/tavern/tavern_canvas_view.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

class _PagingTavern extends PreviewTavern {
  final pages = <(String, int)>[];
  Completer<void>? pauseCursor, pauseReload;

  @override
  Future<List<TavernMessage>> path(String chatId, {int limit = 60, String? beforeNodeId}) async {
    final snapshot = await super.path(chatId, limit: limit, beforeNodeId: beforeNodeId);
    if (beforeNodeId != null) {
      pages.add((beforeNodeId, limit));
      if (pauseCursor case final gate?) {
        await gate.future;
      }
    } else if (limit == 61 && pauseReload != null) {
      final gate = pauseReload!;
      pauseReload = null;
      await gate.future;
    }
    return snapshot;
  }
}

/// What the canvas was last handed.
class _Canvas {
  List<TavernCanvasEntry> entries = const [];
  ValueListenable<(String, String)?>? streaming;
  void Function(String nodeId)? onMenu;
  Future<void> Function()? onOlder;
  TavernCanvasCalls? calls;
  double topInset = 0;
  var builds = 0;
}

class _HeldGroupTavern extends PreviewTavern {
  final active = StreamController<TavernGroupEvent>.broadcast(sync: true);
  @override
  Stream<TavernGroupEvent> sendGroup(String chatId, String text, {String? speakerCharacterId}) => active.stream;
  @override
  void stop(String chatId) => active.add(TavernGroupFinished(chatId: chatId, reason: TavernGroupEndReason.cancelled));
}

/// Record the per-message lookup made by a native transcript row.
class _ToolLookups extends MapView<String, List<TavernToolTurnView>> {
  _ToolLookups() : super(const {});

  final keysRead = <Object?>[];

  @override
  List<TavernToolTurnView>? operator [](Object? key) {
    keysRead.add(key);
    return super[key];
  }
}

/// The path projection and notifications of a script write, with the next reply held open.
class _ReplyPath extends PreviewTavern {
  _ReplyPath() : super(tick: Duration.zero);

  final events = StreamController<TavernEvent>.broadcast(sync: true);
  final changes = StreamController<void>.broadcast(sync: true);
  List<TavernMessage>? projection;
  int pathReads = 0;

  @override
  Stream<TavernEvent> continueReply(String chatId, String nodeId) => events.stream;

  @override
  Stream<void> pathChanges(String chatId) => changes.stream;

  @override
  Future<List<TavernMessage>> path(String chatId, {int limit = 60, String? beforeNodeId}) async {
    pathReads++;
    return projection ?? await super.path(chatId, limit: limit, beforeNodeId: beforeNodeId);
  }

  void publish(String nodeId, {String? name, TavernRole? role, String? text}) {
    projection = [
      for (final m in projection!)
        if (m.nodeId != nodeId)
          m
        else
          TavernMessage(
            nodeId: m.nodeId,
            parentId: m.parentId,
            role: role ?? m.role,
            speaker: name ?? m.speaker,
            text: text ?? m.text,
            reasoning: m.reasoning,
            at: m.at,
            siblingIndex: m.siblingIndex,
            siblingCount: m.siblingCount,
            hidden: m.hidden,
            speakerCharacterId: m.speakerCharacterId,
          ),
    ];
    changes.add(null);
  }
}

/// A script the chat runs: the card's, unless [kind] says otherwise.
TavernRunnableScript _script(
  String id, {
  TavernScriptOwnerKind kind = TavernScriptOwnerKind.character,
  List<String> buttons = const [],
}) => TavernRunnableScript(
  owner: TavernScriptOwner(
    kind: kind,
    scriptId: id,
    assetId: kind == TavernScriptOwnerKind.character ? 'sample-innkeeper' : null,
  ),
  name: id,
  content: 'x',
  buttons: [for (final b in buttons) TavernScriptButton(name: b, visible: true)],
);

/// Every chat runs [scripts].
Override _scripts(List<TavernRunnableScript> scripts) => tavernChatScriptsProvider.overrideWith(
  (ref, chat) => Stream.value(TavernChatScripts(chatId: chat.$1, characterId: chat.$2, scripts: scripts)),
);

Future<(PreviewTavern, String, _Canvas)> _chat(
  WidgetTester tester, {
  Map<String, Object> prefs = const {},
  bool group = false,
  Duration tick = Duration.zero,
  List<Override> overrides = const [],
  int lines = 0,
  PreviewTavern? source,
  PreviewTavern? backend,
}) async {
  SharedPreferences.setMockInitialValues({TavernSettingsController.canvasKey: true, ...prefs});
  final tavern = source ?? backend ?? PreviewTavern(tick: tick);
  final String chat;
  if (group) {
    chat = (await tester.runAsync(
      () => tavern.createGroupChat(
        ['sample-innkeeper', 'sample-navigator'],
        activation: TavernGroupActivation.listOrder,
        addGreetings: false,
      ),
    ))!;
  } else {
    chat = (await tester.runAsync(() => tavern.createChat('sample-innkeeper')))!;
    await tester.runAsync(() async {
      // [lines] of yours before the narration.
      for (var i = 1; i <= lines; i++) {
        await tavern.sendOnly(chat, '第$i句');
      }
      await tavern.narrate(chat, '*雨停了。*\n\n"进来吧，" 她说。');
    });
  }
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final canvas = _Canvas();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tavernProvider.overrideWith((ref) => tavern),
        ...overrides,
        tavernCanvasBuilderProvider.overrideWithValue(({required entries, required streaming, required onMenu, double topInset = 0, onOlder, calls}) {
          canvas
            ..topInset = topInset
            ..entries = entries
            ..streaming = streaming
            ..onMenu = onMenu
            ..onOlder = onOlder
            ..calls = calls
            ..builds += 1;
          return const SizedBox.expand(key: ValueKey('fake-canvas'));
        }),
      ],
      child: MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: TavernChatPage(chatId: chat),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (tavern, chat, canvas);
}

void main() {
  for (final settled in [true, false]) {
    testWidgets('a hidden canvas releases removed floors (layout settled: $settled)', (tester) async {
      final (tavern, chat, canvas) = await _chat(tester, lines: 4);
      final page = find.byType(TavernChatPage);
      final settings = ProviderScope.containerOf(tester.element(page)).read(tavernSettingsProvider.notifier);
      final before = {for (final entry in canvas.entries) entry.nodeId: entry.html};
      final removed = canvas.entries[2].nodeId;
      int cachedFloors() => tester
          .state(page)
          .toDiagnosticsNode()
          .getProperties()
          .whereType<IntProperty>()
          .singleWhere((property) => property.name == 'cached canvas floors')
          .value!;

      expect(cachedFloors(), before.length);
      await settings.setCanvas(false);
      if (settled) await tester.pumpAndSettle();
      final token = (await tester.runAsync(() => tavern.deleteFrom(chat, removed)))!;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fake-canvas')), findsNothing);
      expect(cachedFloors(), 2);
      expect(await tester.runAsync(() => tavern.undoDeleteFrom(chat, token)), isTrue);
      await tester.pumpAndSettle();
      expect(cachedFloors(), 2);

      await settings.setCanvas(true);
      await tester.pumpAndSettle();
      expect({for (final entry in canvas.entries) entry.nodeId: entry.html}, before);
      expect(cachedFloors(), before.length);
    });
  }

  test(
    "the personas as the page is told them: each one's id, name, description, position; this chat's, the default",
    () {
      final traveller = TavernPersona(id: 'p1', name: '旅人', description: '背着包');
      final quiet = TavernPersona(id: 'p2', name: '阿青', descriptionPosition: PersonaDescriptionPosition.atDepth);
      expect(
        tavernCanvasPersonas(
          [traveller, quiet],
          PersonaSelection(
            persona: traveller,
            source: PersonaSelectionSource.chat,
            boundPersonaId: 'p1',
            defaultPersonaId: 'p2',
          ),
        ),
        {
          'list': [
            {'id': 'p1', 'name': '旅人', 'description': '背着包', 'position': 0},
            {'id': 'p2', 'name': '阿青', 'description': '', 'position': 4},
          ],
          'current': 'p1',
          'default': 'p2',
        },
      );
      expect(tavernCanvasPersonas(const [], null), {'list': <Object?>[], 'current': null, 'default': null});
    },
  );

  test("a card's toastr reads title over text, cut when long, up longer for more and for trouble", () {
    expect(tavernToast({'type': 'toast', 'level': 'info', 'title': '', 'message': '  '}), isNull);
    expect(tavernToast({'type': 'toast'}), isNull);
    final short = tavernToast({'level': 'success', 'title': ' 存档 ', 'message': '已保存'})!;
    expect((short.title, short.message), ('存档', '已保存'));
    expect(short.duration, const Duration(milliseconds: 2000));
    final text = tavernToast({'level': 'info', 'message': '只有内容'})!;
    expect((text.title, text.message), ('', '只有内容'));
    final title = tavernToast({'level': 'info', 'title': '只有标题', 'message': 3})!;
    expect((title.title, title.message), ('只有标题', ''));
    expect(tavernToast({'level': 'error', 'message': '坏了'})!.duration, const Duration(milliseconds: 4000));
    expect(tavernToast({'level': 'warning', 'message': '小心'})!.duration, const Duration(milliseconds: 4000));
    final long = tavernToast({'level': 'info', 'title': '题' * 80, 'message': '长' * 400})!;
    expect(long.title, '${'题' * tavernToastTitleMax}…');
    expect(long.message, '${'长' * tavernToastMax}…');
    expect(long.duration, const Duration(milliseconds: 6000));
    expect(tavernToast({'level': 'error', 'message': '长' * 400})!.duration, const Duration(milliseconds: 8000));
    // Characters, not UTF-16 units: an emoji is not split.
    expect(tavernToast({'level': 'info', 'message': '😀' * 301})!.message, '${'😀' * 300}…');
  });

  test('inline code, preformatted children and nested SVG keep their streaming boundaries', () {
    String draft(String text) => tavernStoryHtml(text, streaming: true);

    const inline = '用 `<b title="字">标记</b>` 表示。';
    const escaped = '<p>用 <code>&lt;b title=&quot;字&quot;&gt;标记&lt;/b&gt;</code> 表示。</p>';
    expect(draft(inline), escaped);
    expect(tavernStoryHtml(inline), escaped);
    const styleCode = '用 `<style>.card{display:none}</style>` 表示。';
    for (final rendered in [draft(styleCode), tavernStoryHtml(styleCode)]) {
      final nodes = html.parseFragment(rendered);
      expect(nodes.querySelectorAll('style'), isEmpty);
      expect(nodes.querySelector('code')?.text, '<style>.card{display:none}</style>');
    }
    expect(draft('名字 <span title="`名字`">标签</span>。'), '<p>名字 <span title="`名字`">标签</span>。</p>');
    expect(draft('<pre>一行\n另一行</pre>'), '<pre>一行\n另一行</pre>');
    expect(draft('<pre>纯文本 &lt;svg&gt;</pre>'), '<pre>纯文本 &lt;svg&gt;</pre>');
    expect(draft('<pre><svg><circle/></svg>'), isEmpty);
    expect(draft('<pre><svg><circle/></svg></pre>\n后文。'), '<p>后文。</p>');
    expect(draft('<svg><svg/><svg><svg /></svg></svg>\n**后文**'), '<p><strong>后文</strong></p>');
    expect(draft('<div><div/>后文。'), isEmpty);
  });

  test('a message reads as ST would draw it: paragraphs, emphasis, what is said in <q>', () {
    expect(
      tavernStoryHtml('她笑了。\n第二行\n\n*点头*，**很重要**。'),
      '<p>她笑了。<br>第二行</p>\n<p><em>点头</em>，<strong>很重要</strong>。</p>',
    );
    expect(tavernStoryHtml('"进来吧，" 她说。「好。」'), '<p><q>"进来吧，"</q> 她说。<q>「好。」</q></p>');
    // A tag's attributes are left as written; its words are formatted.
    expect(tavernStoryHtml('看<span title="a *b*">"这里"</span>'), '<p>看<span title="a *b*"><q>"这里"</q></span></p>');
    // Code keeps its marks; an ```html block and block HTML go as written.
    expect(tavernStoryHtml('用 `*x*` 吧'), '<p>用 <code>*x*</code> 吧</p>');
    expect(
      tavernStoryHtml('```js\nif (a < b) *c*\n```'),
      '<pre><code class="language-js">if (a &lt; b) *c*</code></pre>',
    );
    final fenced = html.parseFragment(tavernStoryHtml('```html\n<div class="bar">"x"</div>\n```'));
    expect(fenced.querySelector('template')?.text, '<div class="bar">"x"</div>');
    expect(tavernStoryHtml('<div class="bar">\n"好感" 42\n</div>'), '<div class="bar">\n"好感" 42\n</div>');
    expect(tavernStoryHtml('## 第一章'), '<h2>第一章</h2>');
    expect(tavernStoryHtml('> 引文\n> 第二行'), '<blockquote><p>引文<br>第二行</p></blockquote>');
    expect(tavernStoryHtml('a_b_c 和 _斜_'), '<p>a_b_c 和 <em>斜</em></p>');
  });

  test("a front-end card's pages go as written, in a code block of any language or bare", () {
    const page = '<!DOCTYPE html>\n<html><head><style>\n.a{}\n\n.b{}\n</style></head><body><div>状态</div></body></html>';
    // No language: 酒馆助手 draws a whole page whatever the block says.
    expect(html.parseFragment(tavernStoryHtml('```\n$page\n```')).querySelector('template')?.text, page);
    expect(html.parseFragment(tavernStoryHtml('```text\n$page\n```')).querySelector('template')?.text, page);
    expect(tavernStoryHtml('```\n<div>x</div>\n```'), '<pre><code>&lt;div&gt;x&lt;/div&gt;</code></pre>');
    final mixed = html.parseFragment(tavernStoryHtml('前文。\n\n$page\n\n中间。\n\n$page\n\n后文。'));
    expect(mixed.querySelectorAll('template').map((el) => el.text), [page, page]);
    expect(mixed.querySelectorAll('p').map((el) => el.text), ['前文。', '中间。', '后文。']);
    // Bare, its CSS and code across blank lines kept whole.
    expect(html.parseFragment(tavernStoryHtml(page)).querySelector('template')?.text, page);
    expect(
      tavernStoryHtml('<script>\nvar a = 1;\n\nvar b = a*2*3;\n</script>\n\n她*笑*了。'),
      '<script>\nvar a = 1;\n\nvar b = a*2*3;\n</script>\n<p>她<em>笑</em>了。</p>',
    );
  });

  test('bare card boundaries keep quoted end tags inside and render following prose', () {
    const body = '''<body><div title="x > </html>" data-end='</body>'>panel</div></body>''';
    for (final end in ['', '</html>', '<!--tail--><script>log(1)</script></html>']) {
      final card = '<!DOCTYPE html><html>$body$end';
      final source = 'before\n\n$card\n\n**after**';
      final stored = html.parseFragment(tavernStoryHtml(source));
      expect(stored.querySelector('template')?.text, card);
      expect(stored.querySelector('strong')?.text, 'after');
      expect(tavernStoryHtml(source, streaming: true), '<p>before</p>\n<p><strong>after</strong></p>');
    }
    for (final prefix in ['<span title="<div>">label</span>', '<!-- marker <div> -->']) {
      final draft = html.parseFragment(tavernStoryHtml('$prefix\n\n**tail**', streaming: true));
      expect(draft.querySelector('strong')?.text, 'tail');
    }
    const embeddedFence = '<html><body><script>/*\n```html\nexample\n```\n*/</script></body></html>';
    expect(html.parseFragment(tavernStoryHtml(embeddedFence)).querySelector('template')?.text, embeddedFence);
    expect(tavernStoryHtml('before\n\n```html\n<body>', streaming: true), '<p>before</p>');
  });

  test('the page has ST structure and colour variables, our script by nonce, and the chosen guards', () {
    String page({
      bool noScripts = false,
      bool offline = false,
      List<String> libraries = const [],
      String themeCss = '',
    }) => tavernCanvasDocument(
      text: const Color(0xff112233),
      accent: const Color(0xff445566),
      muted: const Color(0xff778899),
      quote: const Color(0xffaa5500),
      emphasis: const Color(0xff556677),
      userTint: const Color(0x22445566),
      fontSize: 15,
      lineHeight: 1.65,
      nonce: 'n0nce',
      userLabel: '你',
      labels: const TavernCanvasLabels(letterFrom: '{from}的信', taken: '获得'),
      noScripts: noScripts,
      offline: offline,
      libraries: libraries,
      themeCss: themeCss,
    );
    final open = page();
    expect(open, contains('<div id="chat"></div>'));
    // A long story: only the latest messages are always drawn, the rest while
    // in sight (tavern_page_perf_test.dart), and one drawn as it was is kept
    // (the script itself was checked in Edge).
    expect(open, contains('.mes.dsh-off{content-visibility:auto;}'));
    expect(open, contains('sight.watch(m,i>=list.length-$tavernCanvasTail)'));
    // A card's scripts run unless 不运行卡的脚本 is on; never with our nonce.
    expect(open, contains('var runScripts=true'));
    expect(page(noScripts: true), contains('var runScripts=false'));
    expect(open, contains("if(at.name!=='nonce')"));
    // The libraries card scripts expect go in first, under our nonce; not
    // when card scripts do not run. A stray closing tag in one cannot end it.
    final withLibs = page(libraries: ['window.__lib=1', 'var s="</script>"']);
    expect(withLibs, contains('<script nonce="n0nce">window.__lib=1</script>'));
    expect(withLibs, contains(r'var s="<\/script>"'));
    expect(withLibs.indexOf('window.__lib=1'), lessThan(withLibs.indexOf('window.dsh={')));
    expect(page(noScripts: true, libraries: ['window.__lib=1']), isNot(contains('window.__lib=1')));
    // 酒馆助手's page API, from the page's own copy (checked in Edge).
    for (final name in ['getVariables', 'replaceVariables', 'getChatMessages', 'eventOn', 'tavern_events']) {
      expect(open, contains('if(!window.$name)window.$name='));
    }
    for (final name in [
      'setChatMessages',
      'createChatMessages',
      'deleteChatMessages',
      'rotateChatMessages',
      'updateVariablesWith',
      'insertOrAssignVariables',
      'insertVariables',
      'deleteVariable',
    ]) {
      expect(open, contains("['$name',$name]"));
    }
    // Colours are variables, so a theme change sets them in place (tavernPageColorsJs).
    expect(open, contains('--dsh-quote:rgba(170,85,0,1.000)'));
    expect(open, contains('--SmartThemeQuoteColor:var(--dsh-quote)'));
    expect(open, contains('--dsh-emphasis:rgba(85,102,119,1.000)'));
    expect(open, contains('--SmartThemeEmColor:var(--dsh-emphasis)'));
    expect(open, contains('font:var(--mainFontSize)/1.65'));
    expect(open, contains('<script nonce="n0nce">'));
    expect(open, contains("m.className='mes'"));
    expect(open, contains("m.setAttribute('mesid'"));
    expect(open, contains('DshTavern.postMessage'));
    expect(open, contains('var userLabel="你"'));
    expect(open, isNot(contains('Content-Security-Policy')));
    // Component tags are Web Components there, in the reader's words.
    for (final tag in ['dsh-letter', 'dsh-item', 'dsh-clue', 'dsh-phone', 'dsh-roll', 'dsh-notice', 'dsh-game']) {
      expect(open, contains("define('$tag'"));
    }
    expect(open, contains('"letterFrom":"{from}的信"'));
    expect(open, contains('"taken":"获得"'));
    // To a screen reader (roleplay-ui §12; the tree itself was read in
    // Edge): each message an article named by who speaks; a component a
    // group named by its head, the head not said twice; the reply being
    // written busy, and only its arrival said, in a live region.
    expect(open, contains("m.setAttribute('role','article');"));
    expect(open, contains("m.setAttribute('aria-label',nameText.textContent);"));
    expect(open, contains('<div id="dsh-live" aria-live="polite" aria-atomic="true"></div>'));
    expect(open, contains("stream.setAttribute('aria-busy','true')"));
    expect(open, contains("say(fill(L.replied,'name',last.getAttribute('aria-label')||''))"));
    expect(open, contains('"replied":"{name} replied"'));
    expect(open, contains("if(!this.hasAttribute('role'))this.setAttribute('role',a[0]);"));
    expect('<div part="head" aria-hidden="true">'.allMatches(open).length, 4);
    expect(open, contains(r'content:"\25CF" / "";'));
    // Prompt injections and asking the model, 酒馆助手's names (the page's
    // behaviour was checked in Edge against a stub engine).
    for (final name in ['generate', 'generateRaw', 'stopGenerationById', 'stopAllGeneration']) {
      expect(open, contains("['$name',"));
    }
    expect(open, contains("if(d.kind==='helperState'){helperIds=d.activeIds||[];return;}"));
    expect(open, contains("if(d.kind==='invoke'){invoke(d);return;}"));
    // The whole config goes to the engine's Helper requests; the engine's
    // iframe-namespace events are 酒馆助手's js_ ones.
    expect(open, contains("return ask(kind,{config:json});"));
    expect(open, contains("var name=d.namespace==='iframe'?'js_'+String(d.name||'').toLowerCase():(d.name||'');"));
    expect(open, contains('if(!window.iframe_events)window.iframe_events=iframe_events;'));
    expect(open, contains('if(!window.injectPrompts)window.injectPrompts=injectPrompts;'));
    // The rest of 酒馆助手's events and its displayed messages (their
    // behaviour checked in Edge); floors numbered as ST numbers them; a
    // message's script gone from it once run.
    for (final name in [
      'eventMakeFirst',
      'eventMakeLast',
      'eventEmitAndWait',
      'eventClearEvent',
      'eventClearListener',
      'eventClearAll',
      'retrieveDisplayedMessage',
      'renderOneMessage',
    ]) {
      expect(open, contains("['$name',$name]"));
    }
    expect(open, contains('if(loaded)renumber();'));
    expect(open, contains('var gone=function(){s.remove();};'));
    // SillyTavern: only what the page can truly give (checked in Edge).
    expect(open, contains("Object.defineProperty(SillyTavern,'chat',{get:function(){return msgs.map(stMessage);}"));
    expect(open, contains('if(!window.SillyTavern)window.SillyTavern=SillyTavern;'));
    // The chat's scripts come later (dsh.setScripts), each kept in its frame
    // by its whole owner's key while its code stays the same.
    expect(open, contains('var scripts=[],scriptCatalog=Object.create(null),frames={},frameAt=[],started=null,drawn=false;'));
    expect(open, contains('scripts=list;scriptCatalog=next;\n    if(started)started.then(syncFrames);else startScripts();'));
    expect(open, contains('if(!scriptCatalog[k]||scriptCatalog[k].content!==frames[k].content)stopFrame(k);'));
    String withScripts({
      bool noScripts = false,
      Map<String, Object?> card = const {'name': '林晚', 'description': '店主</script>'},
    }) => tavernCanvasDocument(
      text: const Color(0xff112233),
      accent: const Color(0xff445566),
      muted: const Color(0xff778899),
      quote: const Color(0xffaa5500),
      emphasis: const Color(0xff556677),
      userTint: const Color(0x22445566),
      fontSize: 15,
      lineHeight: 1.65,
      nonce: 'n0nce',
      noScripts: noScripts,
      card: card,
      characterId: 'char-1',
    );
    // The chat's card likewise (its questions checked in Edge); none for a
    // group, or when scripts do not run.
    expect(withScripts(), contains(r'var card={"name":"林晚","description":"店主\u003c/script>"},cardId="char-1";'));
    // A comment opener and a script opener in a card's text cannot derail ours.
    final opener = withScripts(card: const {'description': '<!--<script>'});
    expect(opener, isNot(contains('<!--<script>')));
    expect(opener, contains(r'"description":"\u003c!--\u003cscript>"'));
    expect(withScripts(noScripts: true), contains('var card=null,cardId=null;'));
    expect(open, contains('var card=null,cardId=null;'));
    expect(open, contains(r"el.textContent=withoutMvuImport(s.content)+'\n//# sourceURL=dsh-script-'+f.n+'.js';"));
    // MVU: on for a card that uses it, Mvu shared once the engine has it on;
    // off otherwise, and when scripts do not run.
    expect(open, contains('var mvuWanted=false;'));
    final mvu = withScripts(
      card: const {
        'name': '林晚',
        'extensions': {
          'dshgo': {
            'mvu': {'enabled': true},
          },
        },
      },
    );
    expect(mvu, contains('var mvuWanted=true;'));
    expect(mvu, contains("ask('setMvuEnabled',{enabled:true})"));
    expect(mvu, contains("initializeGlobal('Mvu',Mvu)"));
    expect(mvu, contains('started=dsh.scripts.ready().then(go,go);'));
    // Its events answered with the candidate; the engine's resources kept
    // from the snapshot and each delivery, including a data-only revision.
    expect(mvu, contains('if(mvu)ack.mvu=mvu;'));
    expect(mvu, contains('adoptResources(s.resourceRefs,s.context);'));
    expect(mvu, contains('adoptResources(x.resourceRefs);'));
    for (final name in [
      'getWorldbook',
      'replaceWorldbook',
      'getLorebookEntries',
      'getPreset',
      'replaceTavernRegexes',
      'replaceScriptButtons',
      'substitudeMacros',
      'formatAsTavernRegexedString',
      'replaceCharacter',
      'waitGlobalInitialized',
    ]) {
      expect(mvu, matches(RegExp("share\\('$name'|\\['$name',")), reason: name);
    }
    expect(page(noScripts: true), contains("script-src 'nonce-n0nce'"));
    expect(page(offline: true), contains("default-src 'none'"));
    // Offline with scripts on: no nonce beside 'unsafe-inline', or a card's
    // own scripts and handlers would be refused.
    expect(page(offline: true), contains("script-src 'unsafe-inline' 'unsafe-eval'\">"));
    expect(page(offline: true), isNot(contains("'unsafe-eval' 'nonce-")));
    // A card's inline script is named after its message, for its floor.
    expect(open, contains(r"s.text=old.text+'\n//# sourceURL=dsh-mes-'+m._dshMark+'.js'"));
    for (final name in ['getLastMessageId', 'getCurrentMessageId', 'getIframeName', 'getMessageId']) {
      expect(open, contains("['$name',$name]"));
    }
    // toastr is the app's notice, its HTML read apart from the page.
    expect(open, contains("post({type:'toast',level:level,title:t,message:m,id:id})"));
    // clear and remove put away the notice a call showed, or with none named whichever is up.
    expect(open, contains('clear:clearToast,remove:clearToast'));
    expect(open, contains("new DOMParser().parseFromString(String(s),'text/html')"));
    expect(open, contains('if(!window.toastr)window.toastr=toastr;'));
    // An ST theme's custom CSS comes after our styles, so it wins as in ST;
    // a closing tag in it cannot end it. None given, none there.
    expect(open, isNot(contains('st-theme-css')));
    expect(page(themeCss: '  \n'), isNot(contains('st-theme-css')));
    final themed = page(themeCss: '#chat .mes{border:1px solid gold}</STYLE><script>x()</script>');
    final ours = themed.indexOf('</style>');
    final theirs = themed.indexOf('<style id="st-theme-css">');
    expect(ours, greaterThan(0));
    expect(theirs, greaterThan(ours));
    expect(theirs, lessThan(themed.indexOf('</head>')));
    expect(
      themed,
      contains('<style id="st-theme-css">#chat .mes{border:1px solid gold}<\\/style><script>x()</script></style>'),
    );

    final json = jsonDecode(
      tavernCanvasJson(const [
        TavernCanvasEntry(mesid: 0, nodeId: 'n1', name: '林晚', html: '<p>好</p>'),
        TavernCanvasEntry(mesid: 1, nodeId: 'n2', name: '你', html: '<p>嗯</p>', isUser: true),
      ]),
    );
    expect(json, [
      {'mesid': 0, 'node': 'n1', 'name': '林晚', 'html': '<p>好</p>', 'user': false, 'system': false},
      {'mesid': 1, 'node': 'n2', 'name': '你', 'html': '<p>嗯</p>', 'user': true, 'system': false},
    ]);
  });

  testWidgets('history attribution updates while an existing reply is being continued', (tester) async {
    final source = _ReplyPath();
    addTearDown(source.events.close);
    addTearDown(source.changes.close);
    final (_, chat, canvas) = await _chat(tester, source: source);
    await tester.runAsync(() => source.send(chat, 'Earlier question').drain<void>());
    final path = (await tester.runAsync(() => source.path(chat)))!;
    source.projection = path;
    source.changes.add(null);
    await tester.pumpAndSettle();
    final earlier = path.singleWhere((m) => m.text == 'Earlier question');
    final reply = path.last;
    TavernCanvasEntry entry() => canvas.entries.singleWhere((e) => e.nodeId == earlier.nodeId);
    expect(entry().isUser, isTrue);

    await tester.tap(find.byKey(const ValueKey('tavern-continue')));
    await tester.pump();
    expect(source.events.hasListener, isTrue);
    // A generation-start handler can commit non-structural patches before the first token.
    source.publish(earlier.nodeId, name: 'Editor');
    await tester.pump();
    await tester.pump();
    expect(entry().name, 'Editor');
    expect(entry().isUser, isTrue);
    source.publish(earlier.nodeId, role: TavernRole.system);
    await tester.pump();
    await tester.pump();
    expect((entry().isUser, entry().isSystem), (false, true));

    source.events.add(TavernTurnStarted(reply));
    source.events.add(TavernTextDelta(reply.nodeId, ' more'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(canvas.streaming!.value!.$2, contains('more'));
    final builds = canvas.builds;
    final reads = source.pathReads;
    // The stored copy of the live row changes alone; the draft already draws it.
    source.publish(reply.nodeId, text: '${reply.text} more');
    await tester.pump();
    await tester.pump();
    expect(source.pathReads, greaterThan(reads));
    expect(canvas.builds, builds);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('with 整页画布 on, the story is the canvas, each message as shown', (tester) async {
    final (tavern, chat, canvas) = await _chat(tester);
    expect(find.byKey(const ValueKey('fake-canvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-transcript')), findsNothing);
    final path = (await tester.runAsync(() => tavern.path(chat)))!;
    expect(canvas.entries.map((e) => e.nodeId), path.map((m) => m.nodeId));
    expect(canvas.entries.map((e) => e.mesid), List.generate(path.length, (i) => i));
    final narration = canvas.entries.last;
    expect(narration.isSystem, isTrue);
    expect(narration.name, '旁白');
    expect(narration.html, '<p><em>雨停了。</em></p>\n<p><q>"进来吧，"</q> 她说。</p>');
    expect(canvas.streaming!.value, isNull);

    // The page's dsh.call is answered: here the preview, which says it
    // simulates no card scripts.
    final reply = (await tester.runAsync(
      () => canvas.calls!.handle({
        'id': 1,
        'method': 'getVariables',
        'params': {
          'target': {'scope': 'chat'},
        },
      }),
    ))!;
    expect(reply['id'], 1);
    expect((reply['error']! as Map)['code'], 'unsupportedCapability');

    // Holding a message on the canvas opens the app's own menu for it.
    canvas.onMenu!(narration.nodeId);
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
  });

  testWidgets('the canvas requests an older page once and hides the control on an exact boundary', (tester) async {
    final backend = _PagingTavern();
    final (_, _, canvas) = await _chat(tester, lines: 118, backend: backend);
    expect(canvas.entries, hasLength(60));
    final header = tester.getRect(find.byKey(const ValueKey('tavern-chrome-top')));
    final view = tester.getRect(find.byKey(const ValueKey('fake-canvas')));
    expect(view.top + canvas.topInset, greaterThanOrEqualTo(header.bottom));
    final cursor = canvas.entries.first.nodeId;
    final newest = canvas.entries.last.nodeId;
    final load = canvas.onOlder!;
    await tester.runAsync(() => Future.wait([load(), load()]));
    await tester.pumpAndSettle();
    expect(canvas.entries, hasLength(120));
    expect(backend.pages, [(cursor, 61)]);
    expect(canvas.entries.last.nodeId, newest);
    expect(canvas.onOlder, isNull);
  });

  testWidgets('a failed older cursor preserves the larger search window on the next reload', (tester) async {
    final backend = _PagingTavern();
    final (_, chat, canvas) = await _chat(tester, lines: 119, backend: backend);
    final full = await backend.path(chat, limit: 160);
    final hit = full[5].nodeId;
    final cursor = backend.pauseCursor = Completer<void>();
    final pending = canvas.onOlder!();
    await tester.pump();
    expect(backend.pages, hasLength(1));
    final context = tester.element(find.byType(TavernChatPage));
    ProviderScope.containerOf(context).read(tavernJumpProvider(chat).notifier).go(hit);
    await tester.pumpAndSettle();
    expect(canvas.entries, hasLength(120));
    expect(canvas.entries.map((e) => e.nodeId), contains(hit));

    cursor.completeError(Exception('cursor read failed'));
    await pending;
    await tester.pump();
    await backend.sendOnly(chat, 'next message');
    await tester.pumpAndSettle();
    expect(canvas.entries, hasLength(120));
    expect(canvas.entries.map((e) => e.nodeId), contains(hit));
    await tester.pump(const Duration(milliseconds: 1600)); // The search marker fades.
  });

  testWidgets('changing branch while an older page is in flight keeps the selected path', (tester) async {
    final backend = _PagingTavern();
    final (_, chat, canvas) = await _chat(tester, lines: 118, backend: backend);
    final selected = canvas.entries[10].nodeId;
    final cursor = backend.pauseCursor = Completer<void>();
    final pending = canvas.onOlder!();
    await tester.pump();
    expect(backend.pages, [(canvas.entries.first.nodeId, 61)]);
    final reload = backend.pauseReload = Completer<void>();
    try {
      await backend.selectNode(chat, selected);
      // The path change reaches the widget's subscription on its test clock.
      await tester.pump();
      expect(backend.pauseReload, isNull);
      cursor.complete();
      await pending;
    } finally {
      if (!cursor.isCompleted) cursor.complete();
      reload.complete();
    }
    await tester.pumpAndSettle();
    expect(canvas.entries.last.nodeId, selected);
    expect(canvas.entries, hasLength(71));
    expect(canvas.onOlder, isNull);
  });

  testWidgets('a page of display passes, one a frame, is taken in together: not a canvas build each', (tester) async {
    final (_, _, canvas) = await _chat(tester, lines: 58);
    expect(canvas.entries, hasLength(60));
    expect(canvas.entries.where((e) => e.html == '<p>第58句</p>'), hasLength(1));
    expect(canvas.builds, lessThan(15));
  });

  testWidgets('settled display passes rebuild the canvas only when the shown text changes', (tester) async {
    final plain = Completer<void>();
    final rewritten = Completer<void>();
    var passes = 0;
    final (_, _, canvas) = await _chat(
      tester,
      lines: 58,
      overrides: [
        tavernShownTextProvider.overrideWith((ref, key) async {
          passes++;
          final raw = key.$3;
          if (raw == '第58句') {
            await rewritten.future;
            return '新内容';
          }
          await plain.future;
          return raw;
        }),
      ],
    );
    expect(passes, 60);
    final before = canvas.builds;
    plain.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(canvas.builds, before);
    rewritten.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(canvas.entries.where((entry) => entry.html == '<p>新内容</p>'), hasLength(1));
    expect(canvas.builds, greaterThan(before));
    expect(passes, 60);
  });

  testWidgets('held drafts across ordinary rebuilds, group changes and cancellation', (tester) async {
    final held = _HeldGroupTavern();
    final (_, chat, canvas) = await _chat(tester, group: true, source: held);
    final prefs = ProviderScope.containerOf(tester.element(find.byType(TavernChatPage)))
        .read(tavernSettingsProvider.notifier);
    TavernGroupProgress speaking(String id) => TavernGroupProgress(
      chatId: chat,
      roundId: 'round',
      startedAt: DateTime.utc(2026),
      phase: TavernGroupPhase.speaking,
      speakerCharacterId: id,
      plannedCharacterIds: ['sample-innkeeper', 'sample-navigator'],
      remainingCharacterIds: [],
      completedNodeIds: [],
    );
    Future<void> begin() async {
      await tester.enterText(find.byType(TextField), '大家好');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('发送'));
      await tester.pump();
    }

    Future<void> show(String id, String draft) async {
      final progress = speaking(id);
      held.active.add(TavernGroupProgressChanged(progress));
      held.active.add(
        TavernGroupMemberEvent(progress: progress, characterId: id, event: TavernTextDelta('draft', draft)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 150));
    }

    const a = 'sample-innkeeper', b = 'sample-navigator';
    await begin();
    final body = '草木清风。' * (102400 ~/ 5);
    final draft = '$body**末**';
    await show(a, draft);
    final initial = canvas.streaming!.value!;
    expect(initial.$1, '林晚');
    expect(initial.$2, contains('<strong>末</strong>'));

    for (var i = 0; i < 12; i++) {
      await prefs.setTextSpeed(i.isEven ? TavernTextSpeed.fast : TavernTextSpeed.normal);
      await tester.pump(const Duration(milliseconds: 70));
    }

    held.active.add(TavernGroupProgressChanged(speaking(b)));
    await tester.pump(const Duration(milliseconds: 70));
    final changed = canvas.streaming!.value!;
    expect(changed.$1, '星图');
    expect(changed.$2, initial.$2);
    // A new writer still gets the existing draft HTML. Real UI rebuilds have
    // not replaced it with an identical, freshly formatted string.
    expect(identical(changed.$2, initial.$2), isTrue);
    held.stop(chat);
    await tester.pump(const Duration(milliseconds: 70));
    expect(canvas.streaming!.value, isNull);
    await begin();
    await show(a, '短稿一');
    final old = canvas.streaming!;
    await prefs.setCanvas(false);
    await tester.pump(const Duration(milliseconds: 70));
    expect(old.value, isNull);
    held.stop(chat);
    await tester.pump(const Duration(milliseconds: 70));
    await prefs.setCanvas(true);
    await tester.pump(const Duration(milliseconds: 70));
    expect(canvas.streaming!.value, isNull);
    await begin();
    await show(a, '短稿二');
    final gone = canvas.streaming!;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 150));
    expect(gone.value, isNull);
    await held.active.close();
  });

  testWidgets('in a group, the reply being written goes under whoever speaks now', (tester) async {
    final (tavern, chat, canvas) = await _chat(tester, group: true, tick: const Duration(milliseconds: 1));
    final writers = <String>{};
    void seen() {
      if (canvas.streaming!.value case (final name, _)) writers.add(name);
    }

    canvas.streaming!.addListener(seen);
    addTearDown(() => canvas.streaming!.removeListener(seen));
    await tester.enterText(find.byType(TextField), '大家好');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 5));
    }
    await tester.pumpAndSettle();

    // Each member under their own name; never the group's title (林晚、星图).
    expect(writers, containsAll(['林晚', '星图']));
    expect(writers, isNot(contains('林晚、星图')));
    final path = (await tester.runAsync(() => tavern.path(chat)))!;
    expect(path.map((m) => m.speakerCharacterId), [null, 'sample-innkeeper', 'sample-navigator']);
    expect(canvas.entries.skip(1).map((e) => e.name), ['林晚', '星图']);
    expect(canvas.streaming!.value, isNull);
  });

  testWidgets('视觉小说 keeps its own view', (tester) async {
    await _chat(tester, prefs: {TavernSettingsController.layoutKey: TavernLayout.visualNovel.name});
    expect(find.byKey(const ValueKey('fake-canvas')), findsNothing);
  });

  testWidgets('with the switch off, the native list', (tester) async {
    await _chat(tester, prefs: {TavernSettingsController.canvasKey: false});
    expect(find.byKey(const ValueKey('fake-canvas')), findsNothing);
    expect(find.byKey(const ValueKey('tavern-transcript')), findsOneWidget);
  });

  testWidgets("the chat's script buttons sit above the composer, before 掷骰; a tap is pressed in the page, by owner", (
    tester,
  ) async {
    final global = _script('s1', kind: TavernScriptOwnerKind.global, buttons: ['全局']);
    final card = _script('s1', buttons: ['前往', '查看背包']);
    final (_, _, canvas) = await _chat(
      tester,
      overrides: [
        _scripts([global, card, _script('s2')]),
      ],
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('tavern-quick-replies'));
    expect(find.descendant(of: row, matching: find.text('前往')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('查看背包')), findsOneWidget);
    // In order: global, then the card's, then 掷骰.
    final first = tester.getTopLeft(find.byKey(const ValueKey('tavern-script-button-0'))).dx;
    final second = tester.getTopLeft(find.byKey(const ValueKey('tavern-script-button-1'))).dx;
    final dice = tester.getTopLeft(find.byKey(const ValueKey('tavern-dice'))).dx;
    expect(first < second && second < dice, isTrue);

    final pressed = <Map<String, Object?>>[];
    canvas.calls!.deliver = (d) async {
      pressed.add(d);
      return true;
    };
    // The same script id in two places: each button goes to its own.
    await tester.tap(find.byKey(const ValueKey('tavern-script-button-2')));
    await tester.tap(find.byKey(const ValueKey('tavern-script-button-0')));
    await tester.pump();
    expect(pressed, [
      {'kind': 'button', 'key': tavernScriptKey(card.owner), 'name': '查看背包'},
      {'kind': 'button', 'key': tavernScriptKey(global.owner), 'name': '全局'},
    ]);
  });

  testWidgets('script and page button updates rebuild the quick replies without rebuilding the canvas', (tester) async {
    final card = _script('choices', buttons: ['初始']);
    final (_, _, canvas) = await _chat(tester, overrides: [_scripts([card])]);
    await tester.pumpAndSettle();
    final calls = canvas.calls!;
    final key = tavernScriptKey(card.owner);
    final builds = canvas.builds;
    calls.showButtons(key, ['准备']);
    calls.hostButtons.value = [(id: '7', label: '网页')];
    calls.showButtons(key, ['背包']);
    await tester.pump();
    expect(find.text('初始'), findsNothing);
    expect(find.text('准备'), findsNothing);
    expect(find.text('背包'), findsOneWidget);
    expect(find.text('网页'), findsOneWidget);
    expect(canvas.builds, builds);

    calls.showButtons(key, ['背包']); // The later acknowledgement can repeat the optimistic names.
    await tester.pump();
    expect(canvas.builds, builds);
    final pressed = <Map<String, Object?>>[];
    calls.deliver = (d) async {
      pressed.add(d);
      return true;
    };
    await tester.tap(find.byKey(const ValueKey('tavern-script-button-0')));
    await tester.tap(find.byKey(const ValueKey('tavern-script-button-1')));
    await tester.pump();
    expect(pressed, [
      {'kind': 'button', 'key': key, 'name': '背包'},
      {'kind': 'press', 'id': '7'},
    ]);

    final input = find.byType(TextField);
    await tester.enterText(input, '/');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tavern-quick-replies')), findsNothing);
    final whileHidden = canvas.builds;
    calls.showButtons(key, ['重开']);
    calls.hostButtons.value = const [];
    await tester.pump();
    expect(canvas.builds, whileHidden);
    await tester.enterText(input, '');
    await tester.pumpAndSettle();
    expect(find.text('重开'), findsOneWidget);
    expect(find.text('网页'), findsNothing);
  });

  testWidgets("what scripts put in ST's QR bar sits after their own buttons; a tap is pressed in the page", (
    tester,
  ) async {
    final (_, _, canvas) = await _chat(
      tester,
      overrides: [
        _scripts([
          _script('s1', buttons: ['前往']),
        ]),
      ],
    );
    await tester.pumpAndSettle();
    canvas.calls!.hostButtons.value = [(id: '7', label: '猫神·剧场')];
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('tavern-quick-replies'));
    expect(find.descendant(of: row, matching: find.text('猫神·剧场')), findsOneWidget);
    final own = tester.getTopLeft(find.byKey(const ValueKey('tavern-script-button-0'))).dx;
    final host = tester.getTopLeft(find.byKey(const ValueKey('tavern-script-button-1'))).dx;
    expect(own < host, isTrue);

    final pressed = <Map<String, Object?>>[];
    canvas.calls!.deliver = (d) async {
      pressed.add(d);
      return true;
    };
    await tester.tap(find.byKey(const ValueKey('tavern-script-button-1')));
    await tester.pump();
    expect(pressed, [
      {'kind': 'press', 'id': '7'},
    ]);
    // A new page: none until it says.
    canvas.calls!.hostButtons.value = const [];
    await tester.pumpAndSettle();
    expect(find.text('猫神·剧场'), findsNothing);
  });

  testWidgets('no script buttons where the scripts do not run: 不运行卡的脚本 on, or the native list', (tester) async {
    final override = _scripts([
      _script('s1', buttons: ['前往']),
    ]);
    await _chat(tester, prefs: {TavernSettingsController.islandNoScriptsKey: true}, overrides: [override]);
    expect(find.byKey(const ValueKey('tavern-script-button-0')), findsNothing);
    expect(find.byKey(const ValueKey('tavern-dice')), findsOneWidget);

    await _chat(tester, prefs: {TavernSettingsController.canvasKey: false}, overrides: [override]);
    expect(find.byKey(const ValueKey('tavern-script-button-0')), findsNothing);
  });

  testWidgets("with the switch off, a card's scripts are said to wait on it; 打开 turns it on", (tester) async {
    // The card's own are counted; a global one is not the card's.
    final override = _scripts([_script('g', kind: TavernScriptOwnerKind.global), _script('s1'), _script('s2')]);
    final (_, _, canvas) = await _chat(
      tester,
      prefs: {TavernSettingsController.canvasKey: false},
      overrides: [override],
    );
    await tester.pumpAndSettle();
    final hint = find.byKey(const ValueKey('tavern-scripts-hint'));
    expect(find.descendant(of: hint, matching: find.text('2 个卡片脚本要在整页画布里运行')), findsOneWidget);
    expect(find.byKey(const ValueKey('fake-canvas')), findsNothing);

    await tester.tap(find.descendant(of: hint, matching: find.text('打开')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fake-canvas')), findsOneWidget);
    expect(canvas.builds, greaterThan(0));
    expect(hint, findsNothing);
    // For this card only: 酒馆设置 stay as they were.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(TavernCharacterRenderController.keyFor('sample-innkeeper')), 'canvas');
    expect(prefs.getBool(TavernSettingsController.canvasKey), isFalse);
  });

  testWidgets("a character's own 整页画布 puts its chat on the canvas, the settings' off", (tester) async {
    await _chat(
      tester,
      prefs: {
        TavernSettingsController.canvasKey: false,
        TavernCharacterRenderController.keyFor('sample-innkeeper'): 'canvas',
      },
    );
    expect(find.byKey(const ValueKey('fake-canvas')), findsOneWidget);
  });

  testWidgets("a character's own 文字 keeps it off the canvas, the settings' on", (tester) async {
    await _chat(tester, prefs: {TavernCharacterRenderController.keyFor('sample-innkeeper'): 'text'});
    expect(find.byKey(const ValueKey('fake-canvas')), findsNothing);
  });

  testWidgets('put away, it is not said again for that card', (tester) async {
    final override = _scripts([_script('s1')]);
    await _chat(tester, prefs: {TavernSettingsController.canvasKey: false}, overrides: [override]);
    await tester.pumpAndSettle();
    final hint = find.byKey(const ValueKey('tavern-scripts-hint'));
    expect(find.descendant(of: hint, matching: find.text('1 个卡片脚本要在整页画布里运行')), findsOneWidget);
    await tester.tap(find.descendant(of: hint, matching: find.byType(IconButton)));
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    expect((await SharedPreferences.getInstance()).getBool('${tavernScriptsHintOffKey}sample-innkeeper'), isTrue);

    // Opened again, as kept: not said.
    await _chat(
      tester,
      prefs: {TavernSettingsController.canvasKey: false, '${tavernScriptsHintOffKey}sample-innkeeper': true},
      overrides: [override],
    );
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
  });

  testWidgets('editing a canvas row strips markers once per version of its text', (tester) async {
    final (tavern, chat, canvas) = await _chat(tester, lines: 1);
    final node = canvas.entries.singleWhere((e) => e.isUser).nodeId;
    Future<String> edit(String text) async {
      await tester.runAsync(() => tavern.edit(chat, node, text));
      await tester.pumpAndSettle();
      return canvas.entries.singleWhere((e) => e.nodeId == node).html;
    }

    // The first edit forms a new marker across the characters it removes.
    expect(await edit('[expr[emotion:x]ession:y]'), '<p>[expression:y]</p>');
    expect(await edit('[expression:y]'), isEmpty);
    expect(await edit('【表情：开心】\n*正文*'), '<p><em>正文</em></p>');
    final marked = await edit('[emotion:joy]\n*正文*');
    expect(marked, '<p><em>正文</em></p>');
    // Removing just the marker keeps the already-rendered HTML.
    expect(await edit('*正文*'), same(marked));
  });

  testWidgets('not said where it would not help: no scripts, 不运行卡的脚本 on, or 视觉小说', (tester) async {
    final override = _scripts([_script('s1')]);
    final hint = find.byKey(const ValueKey('tavern-scripts-hint'));
    await _chat(tester, prefs: {TavernSettingsController.canvasKey: false}, overrides: [_scripts(const [])]);
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    await _chat(
      tester,
      prefs: {TavernSettingsController.canvasKey: false, TavernSettingsController.islandNoScriptsKey: true},
      overrides: [override],
    );
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    await _chat(
      tester,
      prefs: {TavernSettingsController.canvasKey: false, 'tavern.layout': 'visualNovel'},
      overrides: [override],
    );
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    // On: they run, nothing to say.
    await _chat(tester, overrides: [override]);
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
  });

  testWidgets('canvas and visual novel skip native row work and restore it when the transcript opens', (tester) async {
    final lookups = _ToolLookups();
    final (_, chat, canvas) = await _chat(
      tester,
      lines: 4,
      overrides: [tavernChatToolTurnsProvider.overrideWith((ref, id) async => lookups)],
    );
    final page = tester.element(find.byType(TavernChatPage));
    final container = ProviderScope.containerOf(page, listen: false);
    final layout = container.read(tavernChatLayoutProvider(chat).notifier);
    final settings = container.read(tavernSettingsProvider.notifier);
    final users = canvas.entries.where((e) => e.isUser).map((e) => e.nodeId).toSet();
    expect(users, hasLength(4));

    // The shared footer can read the latest character's tools on the canvas
    // or stage. None of the four user rows is drawn there.
    lookups.keysRead.clear();
    await settings.setShowUsage(!container.read(tavernSettingsProvider).showUsage);
    await tester.pumpAndSettle();
    expect(lookups.keysRead.where(users.contains), isEmpty);

    await layout.set(TavernLayout.visualNovel);
    await tester.pumpAndSettle();
    expect(lookups.keysRead.where(users.contains), isEmpty);

    await settings.setCanvas(false);
    await layout.set(TavernLayout.novel);
    await tester.pumpAndSettle();
    expect(lookups.keysRead, containsAll(users));
    expect(find.byKey(const ValueKey('tavern-transcript')), findsOneWidget);
  });

  test('the setting is off until chosen, and kept', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(tavernSettingsProvider);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(tavernSettingsProvider).canvas, isFalse);
    await container.read(tavernSettingsProvider.notifier).setCanvas(true);
    expect(container.read(tavernSettingsProvider).canvas, isTrue);
    expect((await SharedPreferences.getInstance()).getBool(TavernSettingsController.canvasKey), isTrue);
  });
}
