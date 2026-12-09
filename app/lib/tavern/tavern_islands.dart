// 岛屿 (docs/design/roleplay-roadmap.md §1, level 1): a message that carries
// HTML — an ```html block, or raw <style>, <div>, <table>… — shows that part
// in a sandboxed web view of its own, as tall as its content; the rest of the
// message stays native Markdown. Cards' status bars and styled panels live
// here. Whole-page canvases (level 2) are another matter. Component tags
// (<dsh-letter>…, tavern_components.dart) outside an HTML block are parts of
// their own, drawn natively.

import 'dart:convert';
import 'dart:ui' show Color;

import 'tavern_code_spans.dart';
import 'tavern_components.dart';
import 'tavern_display_format.dart';
import 'tavern_font_styles.dart';
import 'tavern_page_perf.dart';

export 'tavern_code_spans.dart' show tavernFence, tavernStreamFence;

/// Where islands and 整页画布 are loaded from: their pages' origin, so a card's
/// localStorage works (a page with no base URL has the origin "null", which
/// has none) and is the tavern's own. `.invalid` never resolves: nothing a
/// relative URL names is fetched from anywhere.
const tavernFrameBaseUrl = 'https://tavern.dshgo.invalid/';

/// One part of a message.
sealed class TavernPart {
  const TavernPart();
}

/// Markdown, drawn natively.
final class TavernTextPart extends TavernPart {
  const TavernTextPart(this.markdown);
  final String markdown;
}

/// HTML, for an island.
final class TavernIslandPart extends TavernPart {
  const TavernIslandPart(this.html);
  final String html;
}

/// A component (`<dsh-letter>`…), drawn natively.
final class TavernComponentPart extends TavernPart {
  const TavernComponentPart(this.component);
  final TavernComponent component;
}

/// jQuery and lodash are always present in scripted islands. These two
/// additional globals follow the existing script and inline handler rules.
typedef TavernOptionalLibraries = ({bool zod, bool yaml});

/// Extract both kinds of code once, before testing the optional globals.
TavernOptionalLibraries tavernIslandOptionalLibraries(String html) {
  final scripts = _scriptsOf(html);
  return (zod: _wantsZod.hasMatch(scripts), yaml: _wantsYaml.hasMatch(scripts));
}

/// Whether [html] may use the bundled library [name].
bool tavernIslandNeeds(String name, String html) => switch (name) {
  'zod' => tavernIslandOptionalLibraries(html).zod,
  'YAML' => tavernIslandOptionalLibraries(html).yaml,
  _ => true,
};

/// The page's code: its script elements and its inline handlers (onclick=…).
String _scriptsOf(String html) => [
  for (final m in _scriptBody.allMatches(html)) m[1]!,
  if (_hasHandler.hasMatch(html))
    for (final tag in _startTag.allMatches(html))
      if (tag[1] != null)
        for (final m in _handler.allMatches(tag[0]!))
          if (m[1] != null) m[2] ?? m[3] ?? m[4]!,
].join('\n');
final _scriptBody = RegExp(r'<script\b[^>]*>([\s\S]*?)</script\s*>', caseSensitive: false);
// Skip comments and quoted values on other attributes when collecting handlers.
final _hasHandler = RegExp(r'\son[a-z]+\s*=', caseSensitive: false);
final _startTag = RegExp(r'''<!--[\s\S]*?(?:-->|$)|<([a-z][\w:.-]*)(?:[^<>"']|"[^"]*"|'[^']*')*>''', caseSensitive: false);
final _handler = RegExp(r'''"[^"]*"|'[^']*'|\s(on[a-z]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\t\n\f\r "'=<>`]+))''', caseSensitive: false);
const _module = r'''(?<![@.\w$])import\b\s*[\w${*'"(]|\bMvu\b|waitGlobalInitialized''';
// Any member of a bare `z` (z.object, z.coerce.number, z.infer…), or the global
// one by name (window.z); not another object's `x.z.`, nor `$z`.
final _wantsZod = RegExp(
  r'(?<![\w$.])z\s*\.\s*[A-Za-z_$]|\b(?:window|globalThis|self)\s*\.\s*z\b|'
  '$_module',
);
final _wantsYaml = RegExp('\\bYAML\\b|$_module');

/// A page's colours as CSS variables (`--dsh-<name>`), and the scheme its form
/// controls take: light text, a dark page; so a control a card styled without
/// a text colour (ST gives it the body's) is not black. Set again in place on a
/// theme change ([tavernPageColorsJs]): reloading the page would run a card's
/// scripts, and what they write, once more.
Map<String, String> tavernPageColors(Map<String, Color> colors) => {
  for (final MapEntry(:key, :value) in colors.entries)
    '--dsh-$key':
        'rgba(${(value.r * 255).round()},${(value.g * 255).round()},${(value.b * 255).round()},${value.a.toStringAsFixed(3)})',
  '--dsh-scheme': (colors['text']?.computeLuminance() ?? 0) > 0.5 ? 'dark' : 'light',
};

/// JavaScript that sets [colors] ([tavernPageColors]) on a loaded page.
String tavernPageColorsJs(Map<String, Color> colors) =>
    '(function(s){${tavernPageColors(colors).entries.map((e) => 's.setProperty(${jsonEncode(e.key)},${jsonEncode(e.value)});').join()}})(document.documentElement.style)';

/// Whether a code block with [info] (its info string) and [body] is a page
/// to show rather than code: an ```html block, or — whatever its language,
/// or none — a whole page, as 酒馆助手 renders any code block whose text has
/// `html>`, `<head>` or `<body` in it.
bool tavernFenceIsHtml(String info, String body) =>
    info.trim().toLowerCase().startsWith(RegExp(r'html\b')) || tavernIsFrontend(body);

/// 酒馆助手's test for a front end (its isFrontend).
bool tavernIsFrontend(String code) => code.contains('html>') || code.contains('<head>') || code.contains('<body');

/// Elements whose text a blank line does not end: style and script (their
/// CSS and code), pre and textarea (their text as written), and comments.
final _rawBound = RegExp(
  r'<(style|script|pre|textarea)\b[^>]*>|</(style|script|pre|textarea)\s*>|<!--|-->',
  caseSensitive: false,
);

/// [text]'s blocks, as blank lines part them; never inside a style, script,
/// pre, textarea or comment, whose blank lines are its own.
List<String> tavernHtmlBlocks(String text) {
  final blocks = <String>[];
  String? open;
  var start = 0;
  var at = 0;
  for (final blank in RegExp(r'\n[ \t]*\n').allMatches(text)) {
    final part = text.substring(at, blank.start);
    for (final m in _rawBound.allMatches(part)) {
      final tag = m[0]!;
      if (open == null) {
        if (tag == '<!--') {
          open = '-->';
        } else if (m[1] != null) {
          open = m[1]!.toLowerCase();
        }
      } else if (open == '-->' ? tag == '-->' : m[2]?.toLowerCase() == open) {
        open = null;
      }
    }
    if (open == null) {
      // A raw block keeps its original blank lines. Slice it once at the end.
      blocks.add(start == at ? part : text.substring(start, blank.start));
      start = blank.end;
    }
    at = blank.end;
  }
  blocks.add(text.substring(start));
  return blocks;
}

final _blockHtml = RegExp(
  r'<(style|script|div|table|details|svg|section|article|center|iframe|canvas|form|button)\b',
  caseSensitive: false,
);

bool _hasBlockOutsideCode(String text) {
  if (!_blockHtml.hasMatch(text)) return false;
  if (!text.contains('`') && !text.contains('~')) return true;
  final spans = tavernLiteralRanges(text);
  var span = 0;
  return _blockHtml.allMatches(text).any((tag) {
    while (span < spans.length && tag.start >= spans[span].end) {
      span++;
    }
    return span == spans.length || tag.start < spans[span].start;
  });
}

/// Text that is only a little punctuation: what follows a component in the
/// same sentence (「…`</dsh-item>`。」) goes back onto the text before it.
final _trailing = RegExp(r'^[\s\p{P}]{1,3}$', unicode: true);

/// [text] cut into parts: each component tag outside an HTML block a part of
/// its own; with [islands], each ```html block (or code block holding a
/// whole page, [tavernFenceIsHtml]) an island and text around them that
/// carries block HTML an island too (as SillyTavern would show it); the rest
/// Markdown. One text part, [text] as it is, when there is nothing else.
List<TavernPart> tavernParts(String text, {bool islands = true}) {
  final source = text.replaceAll('\r\n', '\n');
  final parts = <TavernPart>[];
  void prose(String segment) {
    if (segment.trim().isEmpty) return;
    // 「她递给你<dsh-item …>…</dsh-item>。」: the 。 ends 她递给你, not a
    // paragraph of its own under the card.
    if (_trailing.hasMatch(segment) && parts.length >= 2 && parts.last is TavernComponentPart) {
      if (parts[parts.length - 2] case TavernTextPart(:final markdown)) {
        parts[parts.length - 2] = TavernTextPart(markdown + segment.trim());
        return;
      }
    }
    parts.add(
      islands && _hasBlockOutsideCode(segment) ? TavernIslandPart(_htmlOf(segment)) : TavernTextPart(segment.trim()),
    );
  }

  void outside(String segment) {
    for (final piece in tavernSplitComponents(segment)) {
      switch (piece) {
        case TavernComponent component:
          parts.add(TavernComponentPart(component));
        case String words:
          prose(words);
      }
    }
  }

  var at = 0;
  if (islands) {
    for (final fence in tavernProseFences(source)) {
      final html = fence[3]!;
      // Other code stays in the text, Markdown's to draw.
      if (!tavernFenceIsHtml(fence[2]!, html)) continue;
      outside(source.substring(at, fence.start));
      if (html.trim().isNotEmpty) parts.add(TavernIslandPart(html));
      at = fence.end;
    }
  }
  outside(source.substring(at));
  if (parts.every((p) => p is TavernTextPart)) return [TavernTextPart(text)];
  return parts;
}

/// Text with HTML in it, as a page: HTML blocks as they are, code blocks as
/// code, each other paragraph a <p> with its line breaks and *actions* in
/// italics.
String _htmlOf(String segment) {
  final out = <String>[];
  final emphasis = RegExp(r'\*([^*\n]+)\*');
  String prose(String text) {
    String words(String s) => s.replaceAllMapped(emphasis, (m) => '<em>${m[1]}</em>').replaceAll('\n', '<br>');
    final result = StringBuffer();
    var at = 0;
    for (final span in tavernCodeSpans(text)) {
      result.write(words(text.substring(at, span.start)));
      final code = tavernCodeText(text, span).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
      result.write('<code>$code</code>');
      at = span.end;
    }
    return (result..write(words(text.substring(at)))).toString();
  }

  void blocks(String text) {
    for (final block in tavernHtmlBlocks(text.trim())) {
      if (block.trim().isEmpty) continue;
      out.add(block.trimLeft().startsWith('<') ? tavernHtmlBlockCode(block) : '<p>${prose(block.trim())}</p>');
    }
  }

  var at = 0;
  for (final fence in tavernProseFences(segment)) {
    blocks(segment.substring(at, fence.start));
    final code = fence[3]!.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    out.add('<pre><code>$code</code></pre>');
    at = fence.end;
  }
  blocks(segment.substring(at));
  return out.join('\n');
}

/// Whether [html]'s scripts read the story or use 酒馆助手's interfaces (a
/// status bar drawing its floor's variables, a notice by toastr): then its
/// island is told the story and given them (tavern_island_story.dart).
bool tavernIslandReadsStory(String html) => _readsStory.hasMatch(html) || tavernIslandFormatsMessages(html);

final _readsStory = RegExp(
  r'(<script\b|\son[a-z]+\s*=)[\s\S]*\b(getVariables|getAllVariables|Mvu|getChatMessages|getCurrentMessageId|'
  r'TavernHelper|formatAsDisplayedMessage|refreshOneMessage|eventOnButton|getButtonEvent|getLastMessageId|waitGlobalInitialized|initializeGlobal|SillyTavern|getContext|toastr|eventOn|eventOnce)\b',
  caseSensitive: false,
);

/// Dynamic namespace or imported scripts can call the synchronous formatter.
bool tavernIslandFormatsMessages(String html) => _formatsMessages.hasMatch(_scriptsOf(html)) || _externalScript.hasMatch(html);
final _formatsMessages = RegExp(r'\b(?:formatAsDisplayedMessage|import)\b|\bTavernHelper\b(?!\s*(?:\.|\?\.)\s*[a-zA-Z_$])');
final _externalScript = RegExp(r'<script\b[^>]*\ssrc\s*=', caseSensitive: false);

/// Whether [html] carries a script of its own, or an inline handler.
bool tavernIslandHasScript(String html) => _script.hasMatch(html) && !_onlyJsonData.hasMatch(html);

// A stand-alone JSON data block has no card code to observe globals. Accept only
// this entire element: extra attributes, siblings or markup in its raw text
// keep the previous library selection for scripts, handlers and subdocuments.
final _onlyJsonData = RegExp(
  r'^[\t\n\f\r ]*<script[\t\n\f\r ]+type[\t\n\f\r ]*=[\t\n\f\r ]*'
  r'''(?:"application/json"|'application/json')[\t\n\f\r ]*>[^<]*</script[\t\n\f\r ]*>[\t\n\f\r ]*$''',
  caseSensitive: false,
);

final _script = RegExp(r'<script\b|\son[a-z]+\s*=', caseSensitive: false);

/// The page an island loads: [html] in the story's colours and size on a
/// see-through ground, and a small script of ours (allowed by [nonce]) that
/// reports the content's height to the `TavernIsland` channel. [noScripts]
/// keeps the card's own scripts from running; [offline] keeps the page from
/// loading anything off the network (only what is inline or data:).
/// [libraries] (jQuery, lodash, zod, YAML) come first, for its scripts; [story] is
/// what they may read of the story (TavernIslandStory.forMessage): read
/// only, as 酒馆助手's and MVU's getters give it. Neither when scripts do not
/// run. [lowPower] is 省电渲染 ([tavernCalmJs]); [perf] the frame log
/// ([tavernPerfJs]), posted to the channel as JSON.
String tavernIslandDocument(
  String html, {
  required Color text,
  required Color accent,
  required double fontSize,
  required String nonce,
  int page = 0,
  bool noScripts = false,
  bool offline = false,
  List<String> libraries = const [],
  Map<String, Object?>? story,
  bool lowPower = false,
  bool perf = false,
}) {
  final content = tavernIslandFontStyles(html, offline: offline);
  final fonts = !offline && content != html;
  final preload = noScripts
      ? ''
      : [
          for (final code in libraries) '<script nonce="$nonce">${code.replaceAll('</script', r'<\/script')}</script>',
          if (story != null)
            '<script nonce="$nonce">var dshStory=${jsonEncode(story).replaceAll('<', r'\u003c')};$_storyJs</script>',
        ].join('\n');
  final policy = noScripts || offline
      ? [
          if (offline) "default-src 'none'",
          if (offline) 'img-src data: blob:',
          if (offline) 'media-src data: blob:',
          if (offline) 'font-src data:',
          if (offline) "style-src 'unsafe-inline' data:",
          // With scripts on, no nonce: next to one, 'unsafe-inline' counts for
          // nothing and a card's own scripts and handlers would be refused.
          if (noScripts) "script-src 'nonce-$nonce'" else "script-src 'unsafe-inline' 'unsafe-eval'",
          if (noScripts) "script-src-attr 'none'",
        ].join('; ')
      : null;
  return '''<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
${policy == null ? '' : '<meta http-equiv="Content-Security-Policy" content="$policy">'}
<style>
:root{${tavernPageColors({'text': text, 'accent': accent}).entries.map((e) => '${e.key}:${e.value};').join()}}
html,body{margin:0;padding:0;background:transparent;}
#dsh-island{display:flow-root;}
body{color:var(--dsh-text);font:${fontSize}px/1.5 system-ui,-apple-system,"Noto Sans CJK SC",sans-serif;overflow-wrap:anywhere;}
a{color:var(--dsh-accent);}
button,input,select,textarea{color-scheme:var(--dsh-scheme);}
img,video,svg{max-width:100%;height:auto;}
p{margin:0 0 .6em;}
${lowPower ? tavernCalmCss : ''}
</style></head>
<body>$preload<div id="dsh-island">
$content
</div>
<script nonce="$nonce">
(function(){
${fonts ? "$tavernFontStylesJs document.addEventListener('DOMContentLoaded',function(){dshLoadFontStyles(document,false);},{once:true});" : ''}
  // The first height is also the readiness signal, including for empty cards.
  var page=window.dshIslandPage=$page,last=null;
  function report(){
    var h=Math.ceil(document.getElementById('dsh-island').getBoundingClientRect().height);
    if(h!==last&&window.TavernIsland){last=h;TavernIsland.postMessage(JSON.stringify({type:'height',page:page,height:h}));}
  }
  if(window.ResizeObserver){new ResizeObserver(report).observe(document.getElementById('dsh-island'));}
  window.addEventListener('load',report);
  document.addEventListener('toggle',report,true);
  setTimeout(report,0);setTimeout(report,300);setTimeout(report,1200);
})();
</script>${lowPower ? '\n<script nonce="$nonce">(function(){$tavernCalmJs  dshCalm();})();</script>' : ''}${perf ? '\n<script nonce="$nonce">(function(){$tavernPerfJs  dshPerf(function(o){TavernIsland.postMessage(JSON.stringify(o));},function(){return {};});})();</script>' : ''}</body></html>''';
}

/// Delayed platform evaluations can land after a navigation on the same controller.
String tavernIslandStoryUpdateJs(int page, Map<String, Object?> story) =>
    'window.dshIslandPage===$page&&window.dshStoryUpdate&&dshStoryUpdate(${jsonEncode(story)});';

/// An island's helpers over dshStory, as 酒馆助手's pages have them: its
/// getters (variables, floors, SillyTavern's context) and MVU's, its events
/// (MVU's update events fire when the app tells the page the story moved,
/// window.dshStoryUpdate; others are kept and never fire), its globals, and
/// toastr as the app's own notice. A write is refused, said where it can be
/// done.
const _storyJs = r'''
(function(){
  var d=dshStory;
  function clone(v){return v===undefined?undefined:JSON.parse(JSON.stringify(v));}
  function refusal(){
    var e=new Error('Read only in an island: writing to the story is 整页画布\'s');
    e.code='unsupportedCapability';e.committed=false;return e;
  }
  function readOnly(){return Promise.reject(refusal());}
  function readOnlyNow(){throw refusal();}
  function floor(id){
    if(id===undefined||id==='latest')return d.last;
    return typeof id==='number'&&id<0?d.last+1+id:id;
  }
  function floorData(f){
    if(f===d.messageId)return d.data;
    if(f===d.last)return d.latest;
    var x=d.floors&&d.floors[f];return x?x.data:{};
  }
  function getVariables(o){
    var t=(o&&o.type)||'chat';
    if(t==='chat')return clone(d.chat)||{};
    if(t==='global')return clone(d.global)||{};
    if(t==='character')return clone(d.character)||{};
    if(t!=='message')return {};
    var id=o&&o.message_id;
    // A visible sibling may share the selected tail's floor number.
    if((id===undefined||id==='latest'||id===-1)&&d.latest!==undefined)return clone(d.latest)||{};
    return clone(floorData(floor(id)))||{};
  }
  // 酒馆助手's getAllVariables: the global ones, the character's, the chat's,
  // then this floor's, each over the one before. Arrays are replaced, not
  // merged by index, as 酒馆助手 does since 3.5.1.
  function plain(v){return !!v&&typeof v==='object'&&!Array.isArray(v);}
  function merge(a,b){
    if(!plain(a)||!plain(b))return b===undefined?a:b;
    for(var k in b)a[k]=merge(a[k],b[k]);
    return a;
  }
  function getAllVariables(){
    return [d.character,d.chat,d.data].reduce(function(a,v){return merge(a,clone(v)||{});},clone(d.global)||{});
  }
  function steps(p){var out=[];String(p).replace(/[^.[\]]+|\[(\d+)\]/g,function(m,i){out.push(i===undefined?m:+i);return m;});return out;}
  function vwd(v){return Array.isArray(v)&&v.length===2&&typeof v[1]==='string'?v[0]:v;}
  var Mvu={
    events:{VARIABLE_INITIALIZED:'mag_variable_initialized',VARIABLE_UPDATE_STARTED:'mag_variable_update_started',
      COMMAND_PARSED:'mag_command_parsed',VARIABLE_UPDATE_ENDED:'mag_variable_update_ended'},
    getMvuData:function(o){return getVariables(o||{type:'chat'});},
    getCurrentMvuData:function(){return clone(d.data)||{};},
    getMvuVariable:function(data,p,o){
      o=o||{};var v=(data||{})[(o.category||'stat')+'_data'];
      steps(p).forEach(function(k){v=v==null?undefined:v[k];});
      return vwd(v===undefined?o.default_value:v);
    },
    getRecordFromMvuData:function(data,c){return (data||{})[(c||'stat')+'_data']||{};},
    replaceMvuData:readOnly,replaceCurrentMvuData:readOnly,parseMessage:readOnly,setMvuVariable:readOnly,
    reloadInitVar:function(){return Promise.resolve(false);}
  };
  // The floors this page has (its own, the first, the latest), as
  // getChatMessages gives them: a number, 'n', or 'a-b'. Negative endpoints
  // count from the end; {{lastMessageId}} names the current last floor.
  function rangeEndpoint(s){return s==='{{lastMessageId}}'?d.last:parseInt(s,10);}
  function getChatMessages(range,o){
    o=o||{};
    var a,b;
    if(typeof range==='number'){a=b=range;}
    else{
      var m=/^\s*(-?\d+|\{\{lastMessageId\}\})\s*(?:-\s*(-?\d+|\{\{lastMessageId\}\})\s*)?$/.exec(String(range));
      if(!m)throw new Error('getChatMessages: not a floor or a range: '+range);
      a=rangeEndpoint(m[1]);b=m[2]===undefined?a:rangeEndpoint(m[2]);
    }
    a=floor(a);b=floor(b);
    if(a>b){var t=a;a=b;b=t;}
    var role=o.role||'all',hide=o.hide_state||'all',out=[];
    // A range can cover hundreds of messages while this island holds only
    // a few floors. A single-floor getter still needs just one lookup.
    var floors=d.floors||{},ids=a===b?[Math.max(a,0)]:Object.keys(floors).filter(function(k){
      return /^(0|[1-9]\d*)$/.test(k);
    }).map(Number).sort(function(x,y){return x-y;});
    for(var i=0;i<ids.length;i++){
      var f=ids[i];
      if(!(f>=0&&f>=a&&f<=b))continue;
      var x=floors[f];
      if(!x||(role!=='all'&&x.role!==role))continue;
      if((hide==='hidden'&&!x.is_hidden)||(hide==='unhidden'&&x.is_hidden))continue;
      var r={message_id:f,name:x.name,role:x.role,is_hidden:!!x.is_hidden,message:x.message,data:clone(x.data)||{},extra:{}};
      if(o.include_swipes){r.swipe_id=0;r.swipes=[x.message];r.swipes_data=[clone(x.data)||{}];}
      out.push(r);
    }
    return out;
  }
  // SillyTavern's context, as far as this page knows the story: the chat as
  // ST keeps it (the floors above, the rest holes), the two names, the
  // character (by its id here, not ST's list index), the chat's variables.
  function stMessage(x){
    return {name:x.name,is_user:x.role==='user',is_system:!!x.is_hidden,mes:x.message,extra:{},swipe_id:0,
      swipes:[x.message],variables:[clone(x.data)||{}]};
  }
  function contextVariable(scope,name){
    var value=(scope||{})[name];
    return value!==null&&typeof value==='object'?clone(value):value;
  }
  var context={
    getContext:function(){return context;},
    getCurrentChatId:function(){return d.chatId||undefined;},
    variables:{
      local:{get:function(n){return contextVariable(d.chat,n);},set:readOnlyNow},
      global:{get:function(n){return contextVariable(d.global,n);},set:readOnlyNow}
    }
  };
  Object.defineProperties(context,{
    chat:{enumerable:true,get:function(){
      var c=[];c.length=d.last+1;
      for(var k in d.floors||{})c[+k]=stMessage(d.floors[k]);
      return c;
    }},
    chatId:{enumerable:true,get:function(){return d.chatId||undefined;}},
    name1:{enumerable:true,get:function(){return d.name1||undefined;}},
    name2:{enumerable:true,get:function(){return d.name2||undefined;}},
    characterId:{enumerable:true,get:function(){return d.characterId==null?undefined:d.characterId;}},
    chatMetadata:{enumerable:true,get:function(){return {variables:clone(d.chat)||{}};}}
  });
  // Events: kept by name; MVU's update events fire when the story moves.
  var listeners=Object.create(null);
  function removeEntry(list,entry){
    var at=list.indexOf(entry);
    if(at>=0)list.splice(at,1);
  }
  function listen(name,fn,position,once){
    var list=listeners[name]||(listeners[name]=[]);
    var at=list.findIndex(function(item){return item.fn===fn;});
    var entry=at<0?{fn:fn,once:once,called:false}:list[at];
    if(at<0||position){
      if(at>=0)list.splice(at,1);
      if(position==='first')list.unshift(entry);
      else list.push(entry);
    }
    return {stop:function(){removeEntry(list,entry);}};
  }
  function eventOn(name,fn){return listen(name,fn);}
  function eventOnce(name,fn){return listen(name,fn,null,true);}
  function eventMakeFirst(name,fn){return listen(name,fn,'first');}
  function eventMakeLast(name,fn){return listen(name,fn,'last');}
  function eventRemoveListener(name,fn){
    var list=listeners[name];
    var at=list?list.findIndex(function(item){return item.fn===fn;}):-1;
    if(at>=0)list.splice(at,1);
  }
  function eventEmit(name){
    var args=[].slice.call(arguments,1),list=listeners[name]||[];
    return list.slice().reduce(function(p,entry){
      return p.then(function(){
        if(entry.once){
          if(entry.called)return;
          entry.called=true;
          removeEntry(list,entry);
        }
        return entry.fn.apply(null,args);
      });
    },Promise.resolve()).then(function(){});
  }
  // Getters see the new snapshot immediately. Each notification carries the
  // values of its own update, even when another snapshot arrives mid-handler.
  var updates=Promise.resolve();
  function sharedVars(s){return JSON.stringify([s.latest,s.chat,s.global,s.character]);}
  window.dshStoryUpdate=function(next){
    var prev=d;d=next;
    var shared=sharedVars(prev)!==sharedVars(next);
    if(!shared&&JSON.stringify(prev.data)===JSON.stringify(next.data))return;
    var key=shared?'latest':'data',before=clone(prev[key])||{},after=clone(next[key])||{};
    function notify(){
      return eventEmit(Mvu.events.VARIABLE_UPDATE_STARTED,clone(after),clone(before))
        .then(function(){return eventEmit(Mvu.events.VARIABLE_UPDATE_ENDED,clone(after),clone(before));});
    }
    updates=updates.then(notify,notify);
  };
  // Globals: what initializeGlobal shares, and what this page has (Mvu, z,
  // YAML); waiting for any other waits until it is shared.
  var globals={Mvu:Mvu},waiters=Object.create(null);
  ['z','YAML'].forEach(function(n){if(window[n]!==undefined)globals[n]=window[n];});
  function initializeGlobal(n,v){
    n=String(n);globals[n]=v;window[n]=v;
    var w=waiters[n]||[];delete waiters[n];w.forEach(function(ok){ok(v);});
  }
  function waitGlobalInitialized(n){
    n=String(n);
    if(Object.prototype.hasOwnProperty.call(globals,n))return Promise.resolve(globals[n]);
    return new Promise(function(ok){(waiters[n]||(waiters[n]=[])).push(ok);});
  }
  // toastr: the app's own notice, as on the canvas (its text only).
  function plainText(s){
    if(s==null)return '';
    var x=new DOMParser().parseFromString(String(s),'text/html');
    if(!x.body)return '';
    [].forEach.call(x.body.querySelectorAll('script,style,template,noscript'),function(e){e.remove();});
    [].forEach.call(x.body.querySelectorAll('br,p,div,li,tr,h1,h2,h3,h4,h5,h6'),function(e){e.before(' ');e.after(' ');});
    return String(x.body.textContent).replace(/\s+/g,' ').trim();
  }
  function post(o){window.TavernIsland.postMessage(JSON.stringify(o));}
  var toastSeq=0;
  function toast(level){
    return function(message,title){
      var m=plainText(message),t=plainText(title),id=++toastSeq;
      if(m||t)post({type:'toast',level:level,title:t,message:m,id:id});
      var shown=window.jQuery?jQuery():undefined;
      if(shown)shown.dshToast=id;
      return shown;
    };
  }
  function clearToast(shown){
    if(shown==null)post({type:'toastClear',id:null});
    else if(shown.dshToast)post({type:'toastClear',id:shown.dshToast});
  }
  var toastr={options:{},info:toast('info'),success:toast('success'),warning:toast('warning'),error:toast('error'),
    clear:clearToast,remove:clearToast,subscribe:function(){}};
  function getLastMessageId(){return d.last;}
  function getCurrentPersonaName(){return d.name1;}
  function getCurrentCharacterName(){return d.name2;}
  function messageVariables(){return d.data||{};}
  function displayRules(){
    if(!d.display)throw displayError('Display regexes were not requested by this island.');
    return d.display.rules;
  }
  function displayMessage(id){return d.floors&&d.floors[id];}
  function lastDisplayRole(role){return d.display?d.display[role]:-1;}
''' + tavernDisplayFormatJs + r'''
  var api={formatAsDisplayedMessage:formatAsDisplayedMessage,refreshOneMessage:readOnly,
    getButtonEvent:readOnlyNow,eventOnButton:readOnlyNow,Mvu:Mvu,getVariables:getVariables,getAllVariables:getAllVariables,
    getCurrentMessageId:function(){return d.messageId;},getLastMessageId:function(){return d.last;},
    getChatMessages:getChatMessages,getContext:context.getContext,SillyTavern:context,toastr:toastr,
    waitGlobalInitialized:waitGlobalInitialized,initializeGlobal:initializeGlobal,
    eventOn:eventOn,eventOnce:eventOnce,eventMakeFirst:eventMakeFirst,eventMakeLast:eventMakeLast,
    eventRemoveListener:eventRemoveListener,eventEmit:eventEmit,
    tavern_events:{},replaceVariables:readOnly,insertOrAssignVariables:readOnly,insertVariables:readOnly,
    updateVariablesWith:readOnly,deleteVariable:readOnly};
  window.TavernHelper=api;
  for(var k in api)if(window[k]===undefined)window[k]=api[k];
})();
''';
