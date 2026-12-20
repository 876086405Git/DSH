// Ephemeral per-canvas loopback static server:
// - Pre-fetches plugin static assets exclusively via authenticated NativeBridge
//   (`fetchCanvasManifest` + `fetchCanvasAsset`), never exposing bridge origin
//   or DSH session cookies to the WebView.
// - Binds a fresh 127.0.0.1 ephemeral port + 192-bit random bearer path token
//   per launch and enforces `sandbox allow-scripts` (without `allow-same-origin`)
//   so the browser engine assigns an opaque `null` origin (isolating RFC 6265
//   cookies and storage across loopback ports).
// - Enforces strict zero-network CSP scoped to `http://127.0.0.1:<port>/<token>/`
//   (`connect-src 'none'`, no `unsafe-eval`) and injects a boot script
//   (`window.dshCanvas`) into every HTML asset ahead of plugin scripts.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../plugins/native/native_state.dart';
import 'canvas_protocol.dart';

/// Token-free strict fallback CSP applied to rejected/error responses so the
/// per-instance bearer token is never disclosed on 403/405/404 paths.
const canvasStrictCsp =
    "sandbox allow-scripts; "
    "default-src 'none'; "
    "connect-src 'none'; "
    "worker-src 'none'; "
    "frame-src 'none'; "
    "child-src 'none'; "
    "form-action 'none'; "
    "base-uri 'none'; "
    "frame-ancestors 'none'; "
    "object-src 'none'";

/// Builds the exact per-instance Content-Security-Policy scoped to
/// `http://127.0.0.1:<port>/<token>/`. HTML documents always enforce
/// `sandbox allow-scripts` (never `allow-same-origin`) so the engine assigns an
/// opaque `null` origin and blocks cross-port RFC 6265 cookie sharing.
String buildCanvasCsp({required int port, required String token, bool htmlDocument = true}) {
  final originPrefix = 'http://127.0.0.1:$port/$token/';
  return [
    if (htmlDocument) 'sandbox allow-scripts',
    'default-src $originPrefix',
    "connect-src 'none'",
    'img-src $originPrefix data: blob:',
    "style-src $originPrefix 'unsafe-inline'",
    'script-src $originPrefix',
    'font-src $originPrefix data:',
    'media-src $originPrefix data: blob:',
    "worker-src 'none'",
    "frame-src 'none'",
    "child-src 'none'",
    "form-action 'none'",
    "base-uri 'none'",
    "frame-ancestors 'none'",
    "object-src 'none'",
  ].join('; ');
}

/// Whether [path] is an HTML document asset (`.html` or `.htm`).
bool isCanvasHtmlPath(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.html') || lower.endsWith('.htm');
}

/// Reserved virtual path under `/<token>/` serving the App's sandbox boot stub.
const canvasBootScriptPath = '__dsh_canvas_boot__.js';

/// Allowed static asset extensions and exact MIME types (mirrors bridge `canvas-route.js`).
const Map<String, String> canvasAllowedMime = {
  '.html': 'text/html; charset=utf-8',
  '.htm': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.woff2': 'font/woff2',
};

/// One in-memory static file belonging to a running canvas instance.
class CanvasCachedAsset {
  const CanvasCachedAsset({required this.bytes, required this.mediaType});

  final Uint8List bytes;
  final String mediaType;
}

/// Validates a manifest/request relative path: no leading slash, dot segments,
/// hidden dotfiles, backslashes, control chars, or reserved boot path.
bool isSafeCanvasAssetPath(String path) {
  if (path.isEmpty || path.length > 512 || path.startsWith('/') || path.contains('\\')) return false;
  if (RegExp(r'[\u0000-\u001f\u007f]').hasMatch(path)) return false;
  if (path == canvasBootScriptPath) return false;
  final segments = path.split('/');
  for (final seg in segments) {
    if (seg.isEmpty || seg == '.' || seg == '..' || seg.startsWith('.')) return false;
  }
  return canvasMimeForPath(path) != null;
}

/// Returns the whitelisted MIME type for [path], or null if unsupported.
String? canvasMimeForPath(String path) {
  final lower = path.toLowerCase();
  final dot = lower.lastIndexOf('.');
  if (dot <= 0) return null;
  return canvasAllowedMime[lower.substring(dot)];
}

/// Local ephemeral static server hosting one offline plugin canvas instance.
class CanvasServer {
  CanvasServer._(this._server, this._token, this.entry, this._bootScript, this._assets);

  /// Downloads manifest + all whitelisted assets via [bridge], validates budgets,
  /// and binds an ephemeral loopback server with an isolated 192-bit token.
  static Future<CanvasServer> startFromBridge({
    required NativeBridge bridge,
    required String pkg,
    required String canvasId,
    required String rpcNonce,
    bool initialHidden = false,
  }) async {
    final manifest = await bridge.fetchCanvasManifest(pkg, canvasId);
    if (!isSafeCanvasAssetPath(manifest.entry)) {
      throw const FormatException('invalid canvas entry path');
    }
    if (manifest.files.isEmpty || manifest.files.length > CanvasLimits.maxFiles) {
      throw const FormatException('canvas file count exceeds budget');
    }
    if (!manifest.files.any((f) => f.path == manifest.entry)) {
      throw const FormatException('canvas entry missing from manifest');
    }
    final assets = <String, CanvasCachedAsset>{};
    var totalBytes = 0;
    for (final file in manifest.files) {
      if (!isSafeCanvasAssetPath(file.path)) {
        throw FormatException('unsafe canvas asset path: ${file.path}');
      }
      if (file.bytes < 0 || file.bytes > CanvasLimits.maxFileBytes) {
        throw FormatException('canvas asset exceeds per-file budget: ${file.path}');
      }
      final binary = await bridge.fetchCanvasAsset(pkg, canvasId, file.path);
      if (binary.bytes.length > CanvasLimits.maxFileBytes) {
        throw FormatException('canvas asset exceeds per-file budget: ${file.path}');
      }
      totalBytes += binary.bytes.length;
      if (totalBytes > CanvasLimits.maxTotalBytes) {
        throw const FormatException('canvas total bytes exceed budget');
      }
      final mime = canvasMimeForPath(file.path)!;
      assets[file.path] = CanvasCachedAsset(bytes: binary.bytes, mediaType: mime);
    }
    return startFromAssets(
      entry: manifest.entry,
      assets: assets,
      rpcNonce: rpcNonce,
      initialHidden: initialHidden,
    );
  }

  /// Starts an ephemeral loopback server directly from preloaded [assets].
  static Future<CanvasServer> startFromAssets({
    required String entry,
    required Map<String, CanvasCachedAsset> assets,
    required String rpcNonce,
    bool initialHidden = false,
  }) async {
    if (!isSafeCanvasAssetPath(entry)) throw const FormatException('invalid canvas entry path');
    final entryAsset = assets[entry];
    if (entryAsset == null) throw const FormatException('canvas entry missing');
    if (assets.length > CanvasLimits.maxFiles) throw const FormatException('canvas file count exceeds budget');
    var total = 0;
    for (final e in assets.entries) {
      if (!isSafeCanvasAssetPath(e.key)) throw FormatException('unsafe canvas asset path: ${e.key}');
      if (e.value.bytes.length > CanvasLimits.maxFileBytes) {
        throw FormatException('canvas asset exceeds per-file budget: ${e.key}');
      }
      total += e.value.bytes.length;
      if (total > CanvasLimits.maxTotalBytes) throw const FormatException('canvas total bytes exceed budget');
    }

    final token = generateCanvasSecret(24);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bootScript = Uint8List.fromList(utf8.encode(buildCanvasBootScript(rpcNonce: rpcNonce, hidden: initialHidden)));
    // Inject the sandbox boot tag into every HTML asset, not only the entry
    // document, as defense-in-depth alongside WebView navigation restrictions.
    final prepared = <String, CanvasCachedAsset>{};
    for (final e in assets.entries) {
      if (isCanvasHtmlPath(e.key)) {
        final rawHtml = utf8.decode(e.value.bytes, allowMalformed: true);
        final injected = Uint8List.fromList(utf8.encode(injectCanvasBootTag(rawHtml, token)));
        prepared[e.key] = CanvasCachedAsset(bytes: injected, mediaType: 'text/html; charset=utf-8');
      } else {
        prepared[e.key] = e.value;
      }
    }

    return CanvasServer._(server, token, entry, bootScript, Map.unmodifiable(prepared)).._listen();
  }

  final HttpServer _server;
  final String _token;
  final String entry;
  final Uint8List _bootScript;
  final Map<String, CanvasCachedAsset> _assets;
  final _requests = <Future<void>>{};
  Future<void>? _closing;
  bool _closed = false;

  int get port => _server.port;

  String get token => _token;

  bool get isClosed => _closed;

  /// Ephemeral origin (`http://127.0.0.1:<port>`).
  Uri get origin => Uri(scheme: 'http', host: '127.0.0.1', port: port);

  /// Entry document URL scoped under the 192-bit token prefix.
  Uri get entryUrl => urlOf(entry);

  /// Token-scoped URL for a static asset [relPath] within this canvas.
  Uri urlOf(String relPath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: port,
    pathSegments: [_token, ...relPath.split('/').where((s) => s.isNotEmpty)],
  );

  /// Whether [url] stays strictly within this canvas instance's ephemeral origin and token prefix.
  bool owns(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != port) return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (_hasRawTraversal(uri.path)) return false;
    final segments = uri.pathSegments;
    if (segments.length < 2 || !canvasConstantTimeEquals(segments.first, _token)) return false;
    final relSegments = segments.sublist(1);
    for (final seg in relSegments) {
      if (seg.isEmpty || seg == '.' || seg == '..' || seg.startsWith('.') || seg.contains('\\') || seg.contains('\u0000')) {
        return false;
      }
    }
    return true;
  }

  /// Whether [url] points strictly to this canvas instance's entry document
  /// (ignoring query/fragment). Blocks navigation to secondary `.html`/`.htm` assets.
  bool isEntryUrl(String url) {
    if (!owns(url)) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.length < 2) return false;
    return uri.pathSegments.sublist(1).join('/') == entry;
  }

  /// Stops listening and releases the ephemeral port.
  Future<void> close() => _closing ??= () async {
    _closed = true;
    await _server.close(force: true);
    await Future.wait(List.of(_requests));
  }();

  void _listen() {
    _server.listen((request) {
      final task = _handle(request).catchError((Object _) {});
      _requests.add(task);
      unawaited(task.whenComplete(() => _requests.remove(task)));
    });
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    _setSecurityHeaders(response);

    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      return response.close();
    }

    final hostHeader = request.headers.value(HttpHeaders.hostHeader);
    if (hostHeader != null && hostHeader.toLowerCase() != '127.0.0.1:$port') {
      response.statusCode = HttpStatus.forbidden;
      return response.close();
    }

    // Reject encoded or raw traversal sequences before segment lookup.
    final rawUriPath = request.uri.toString().split('?').first.split('#').first;
    if (_hasRawTraversal(request.uri.path) || _hasRawTraversal(rawUriPath)) {
      response.statusCode = HttpStatus.forbidden;
      return response.close();
    }

    final segments = request.uri.pathSegments;
    if (segments.length < 2 || !canvasConstantTimeEquals(segments.first, _token)) {
      response.statusCode = HttpStatus.forbidden;
      return response.close();
    }

    final relSegments = segments.sublist(1);
    for (final seg in relSegments) {
      if (seg.isEmpty || seg == '.' || seg == '..' || seg.startsWith('.') || seg.contains('\\') || seg.contains('\u0000')) {
        response.statusCode = HttpStatus.forbidden;
        return response.close();
      }
    }

    final relPath = relSegments.join('/');
    if (relPath == canvasBootScriptPath) {
      _setSecurityHeaders(response, csp: buildCanvasCsp(port: port, token: _token, htmlDocument: false), allowCors: true);
      response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.parse('text/javascript; charset=utf-8')
        ..contentLength = _bootScript.length;
      if (request.method != 'HEAD') response.add(_bootScript);
      return response.close();
    }

    final asset = _assets[relPath];
    if (asset == null) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }

    final isHtml = isCanvasHtmlPath(relPath);
    _setSecurityHeaders(
      response,
      csp: buildCanvasCsp(port: port, token: _token, htmlDocument: isHtml),
      allowCors: !isHtml,
    );
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.parse(asset.mediaType)
      ..contentLength = asset.bytes.length;
    if (request.method != 'HEAD') response.add(asset.bytes);
    return response.close();
  }

  static void _setSecurityHeaders(HttpResponse response, {String csp = canvasStrictCsp, bool allowCors = false}) {
    response.headers
      ..set('Content-Security-Policy', csp)
      ..set('X-Content-Type-Options', 'nosniff')
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('Permissions-Policy', 'camera=(), microphone=(), geolocation=(), payment=(), usb=()');
    if (allowCors) {
      // Opaque-origin sandboxed documents send `Origin: null` for module scripts/fonts.
      response.headers.set('Access-Control-Allow-Origin', '*');
    }
  }

  static bool _hasRawTraversal(String rawPath) {
    final lower = rawPath.toLowerCase();
    return lower.contains('..') ||
        lower.contains('%2e') ||
        lower.contains('%2f') ||
        lower.contains('%5c') ||
        lower.contains('\\') ||
        lower.contains('\u0000') ||
        lower.contains('%00');
  }
}

/// Injects the external boot script tag ahead of every executable plugin script:
/// skips leading BOM, whitespace, HTML comments (`<!-- ... -->`), `<!doctype>`,
/// and `<html ...>`, then inserts right after a genuine leading `<head ...>` or
/// immediately before the first other tag/content so comment or pre-`<head>`
/// `<script>` tricks cannot execute before the sandbox boot stub.
String injectCanvasBootTag(String html, String token) {
  final tag = '<script src="/$token/$canvasBootScriptPath"></script>';
  final len = html.length;
  var i = html.startsWith('\uFEFF') ? 1 : 0;

  while (i < len) {
    final c = html.codeUnitAt(i);
    // ASCII whitespace
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C) {
      i++;
      continue;
    }
    // HTML comment: skip completely so `<!-- <head> -->` is never mistaken for `<head>`.
    if (html.startsWith('<!--', i)) {
      final close = html.indexOf('-->', i + 4);
      if (close < 0) break;
      i = close + 3;
      continue;
    }
    // `<!doctype ...>` must remain at the top to preserve standards mode.
    if (_matchesTagPrefix(html, i, '<!doctype')) {
      final gt = html.indexOf('>', i + 9);
      if (gt < 0) break;
      i = gt + 1;
      continue;
    }
    // `<html ...>`: step inside it.
    if (_matchesTagPrefix(html, i, '<html')) {
      final end = _findTagEnd(html, i + 5);
      if (end < 0) break;
      i = end;
      continue;
    }
    // Genuine `<head ...>` before any other content: inject immediately inside `<head>`.
    if (_matchesTagPrefix(html, i, '<head')) {
      final end = _findTagEnd(html, i + 5);
      if (end < 0) break;
      return '${html.substring(0, end)}$tag${html.substring(end)}';
    }
    // Any other tag (including `<script>`, `<body>`, `<svg>`, etc.) or text:
    // stop and inject right before it so boot runs first.
    break;
  }
  return '${html.substring(0, i)}$tag${html.substring(i)}';
}

bool _matchesTagPrefix(String html, int offset, String lowerPrefix) {
  final end = offset + lowerPrefix.length;
  if (end > html.length) return false;
  if (html.substring(offset, end).toLowerCase() != lowerPrefix) return false;
  if (end == html.length) return true;
  final next = html.codeUnitAt(end);
  return next == 0x3E || // '>'
      next == 0x2F || // '/'
      next == 0x20 ||
      next == 0x09 ||
      next == 0x0A ||
      next == 0x0D ||
      next == 0x0C;
}

int _findTagEnd(String html, int start) {
  var quote = 0;
  for (var i = start; i < html.length; i++) {
    final c = html.codeUnitAt(i);
    if (quote != 0) {
      if (c == quote) quote = 0;
    } else if (c == 0x22 || c == 0x27) {
      quote = c;
    } else if (c == 0x3E) {
      return i + 1;
    }
  }
  return -1;
}

/// Same-origin bootstrap script served at `/<token>/__dsh_canvas_boot__.js`:
/// - Neutralizes browser persistent storage (`localStorage`, `sessionStorage`,
///   `indexedDB`, `caches`, `document.cookie`) to prevent cross-plugin leaks.
/// - Installs an eval-free off-screen quiet shim pausing timers/rAF/media.
/// - Exposes `window.dshCanvas` over `DshGoCanvas` with private closure nonce + monotonic seq.
String buildCanvasBootScript({required String rpcNonce, bool hidden = false}) {
  final nonceJson = jsonEncode(rpcNonce);
  final channelJson = jsonEncode(canvasJsChannel);
  return '''
(function(W,D){
"use strict";
var NONCE=$nonceJson,CH=$channelJson,SEQ=0,REQ=0,Q=$hidden;
var pending={},listeners={init:[],patch:[],theme:[],quiet:[]},lastInit=null,lastTheme=null;

function memStore(){
  var m=Object.create(null);
  return Object.freeze({
    get length(){return Object.keys(m).length},
    key:function(i){return Object.keys(m)[i]||null},
    getItem:function(k){k=String(k);return Object.prototype.hasOwnProperty.call(m,k)?m[k]:null},
    setItem:function(k,v){m[String(k)]=String(v)},
    removeItem:function(k){delete m[String(k)]},
    clear:function(){for(var k in m)delete m[k]}
  });
}
var _ls=memStore(),_ss=memStore();
var _wp=typeof Window==="function"?Window.prototype:null;
var _dp=typeof Document==="function"?Document.prototype:null;
var _hdp=typeof HTMLDocument==="function"?HTMLDocument.prototype:null;
function _lock(o,k,desc){if(!o)return;try{Object.defineProperty(o,k,desc)}catch(_){}}
var _lsD={configurable:false,get:function(){return _ls}};
var _ssD={configurable:false,get:function(){return _ss}};
var _unD={configurable:false,get:function(){return undefined}};
var _ckD={configurable:false,get:function(){return ""},set:function(){}};
_lock(_wp,"localStorage",_lsD);_lock(W,"localStorage",_lsD);
_lock(_wp,"sessionStorage",_ssD);_lock(W,"sessionStorage",_ssD);
_lock(_wp,"indexedDB",_unD);_lock(W,"indexedDB",_unD);
_lock(_wp,"caches",_unD);_lock(W,"caches",_unD);
_lock(_dp,"cookie",_ckD);_lock(_hdp,"cookie",_ckD);_lock(D,"cookie",_ckD);

var N=1,T={},F={},M=[],sT=W.setTimeout,cT=W.clearTimeout,sI=W.setInterval,cI=W.clearInterval;
var rA=W.requestAnimationFrame,cA=W.cancelAnimationFrame;
var P=Object.getOwnPropertyDescriptor(Document.prototype,"hidden");
function realHid(){try{return!!(P&&P.get&&P.get.call(D))}catch(_){return false}}
function isHid(){return Q||realHid()}
function rest(a){return Array.prototype.slice.call(a,2)}
function fire(id,t){if(T[id]!==t)return;if(Q){t.d=1;return}t.d=0;if(t.i)t.at=Date.now();else delete T[id];t.f.apply(W,t.a)}
function later(id,t){sT.call(W,function(){fire(id,t)},0)}
function arm(id,t){t.n=sI.call(W,function(){fire(id,t)},t.ms)}
W.setTimeout=function(f,ms){if(typeof f!=="function")return 0;var id=N++,t={f:f,a:rest(arguments)};T[id]=t;t.n=sT.call(W,function(){fire(id,t)},ms);return id};
W.setInterval=function(f,ms){if(typeof f!=="function")return 0;var id=N++,t={f:f,a:rest(arguments),ms:Math.max(+ms||0,0),i:1,at:Date.now()};T[id]=t;if(!Q)arm(id,t);return id};
W.clearTimeout=W.clearInterval=function(id){var t=T[id];if(!t)return;delete T[id];if(t.n!=null)(t.i?cI:cT).call(W,t.n)};
function frame(id,f){f.n=rA.call(W,function(ts){if(F[id]!==f)return;if(Q){f.n=null;return}delete F[id];f.cb(ts)})}
W.requestAnimationFrame=function(cb){if(typeof cb!=="function")return 0;var id=N++,f={cb:cb};F[id]=f;if(!Q)frame(id,f);return id};
W.cancelAnimationFrame=function(id){var f=F[id];if(!f)return;delete F[id];if(f.n!=null)cA.call(W,f.n)};
try{
  Object.defineProperty(D,"hidden",{configurable:true,get:isHid});
  Object.defineProperty(D,"visibilityState",{configurable:true,get:function(){return isHid()?"hidden":"visible"}});
}catch(_){}
function emitVis(){
  var e;
  try{e=new Event("visibilitychange",{bubbles:true})}catch(_){e=D.createEvent("Event");e.initEvent("visibilitychange",true,false)}
  D.dispatchEvent(e);
}
function media(q){
  var i,m;
  if(q){M=[];m=D.querySelectorAll("audio,video");for(i=0;i<m.length;i++)if(!m[i].paused){m[i].pause();M.push(m[i])}}
  else{for(i=0;i<M.length;i++){try{var p=M[i].play();if(p&&p.catch)p.catch(function(){})}catch(_){}}M=[]}
}
function setQuiet(q){
  q=!!q;if(q===Q)return;
  var was=isHid(),now=Date.now(),id,t;Q=q;
  for(id in T){t=T[id];if(t.i){if(q){if(t.n!=null)cI.call(W,t.n);t.n=null}else{arm(id,t);if(now-t.at>=t.ms)later(id,t)}}else if(!q&&t.d)later(id,t)}
  if(!q)for(id in F)if(F[id].n==null)frame(id,F[id]);
  try{media(q)}catch(_){}
  if(isHid()!==was)emitVis();
  notify("quiet",{hidden:q});
}

function post(obj){
  var ch=W[CH];
  if(!ch||typeof ch.postMessage!=="function")return false;
  var payload=Object.assign({},obj,{nonce:NONCE,seq:++SEQ});
  try{ch.postMessage(JSON.stringify(payload));return true}catch(_){return false}
}
function notify(kind,payload){
  var list=listeners[kind]||[];
  for(var i=0;i<list.length;i++){try{list[i](payload)}catch(_){}}
}
function sub(kind,fn,replay){
  if(typeof fn!=="function")return function(){};
  listeners[kind].push(fn);
  if(replay!==null&&replay!==undefined){try{fn(replay)}catch(_){}}
  return function(){var i=listeners[kind].indexOf(fn);if(i>=0)listeners[kind].splice(i,1)};
}
function applyTheme(t){
  if(!t||typeof t!=="object")return;
  lastTheme=t;
  var root=D.documentElement;
  if(root){
    root.dataset.dshTheme=t.dark?"dark":"light";
    var tokens=t.tokens||{};
    for(var k in tokens){if(k.indexOf("--dsh-")===0)root.style.setProperty(k,String(tokens[k]))}
  }
  notify("theme",t);
}
function deliver(msg){
  if(!msg||typeof msg!=="object")return;
  var t=msg.t,p=msg.p;
  if(t==="ping"){post({t:"pong",id:(p&&typeof p.id==="number")?p.id:0});return}
  if(t==="quiet"){setQuiet(!!(p&&p.hidden));return}
  if(t==="theme.tokens"){applyTheme(p);return}
  if(t==="init"){lastInit=p;if(p&&p.theme)applyTheme(p.theme);notify("init",p);return}
  if(t==="state.patch"){notify("patch",p);return}
  if(t==="invoke.result"&&p&&typeof p.reqId==="string"){
    var entry=pending[p.reqId];
    if(entry){delete pending[p.reqId];if(p.ok)entry.resolve(p);else entry.reject(new Error(p.error||"invoke-failed"))}
  }
}

W.addEventListener("error",function(e){post({t:"error",message:String((e&&e.message)||"script error")})});
W.addEventListener("unhandledrejection",function(e){post({t:"error",message:String((e&&e.reason)||"unhandled rejection")})});

Object.defineProperty(W,"__dshGoCanvas",{configurable:false,enumerable:false,value:Object.freeze({_deliver:deliver})});
Object.defineProperty(W,"dshCanvas",{configurable:false,enumerable:true,value:Object.freeze({
  ready:function(height){post(height!=null?{t:"ready",height:height}:{t:"ready"})},
  resize:function(height){post({t:"resize",height:height})},
  invoke:function(actionId,payload){
    var reqId="r"+(++REQ);
    return new Promise(function(resolve,reject){
      pending[reqId]={resolve:resolve,reject:reject};
      if(!post({t:"invoke",reqId:reqId,actionId:String(actionId||""),payload:payload})){
        delete pending[reqId];
        reject(new Error("channel-unavailable"));
      }
    });
  },
  openLink:function(url){post({t:"openLink",url:String(url||"")})},
  onInit:function(fn){return sub("init",fn,lastInit)},
  onPatch:function(fn){return sub("patch",fn,null)},
  onTheme:function(fn){return sub("theme",fn,lastTheme)},
  onQuiet:function(fn){return sub("quiet",fn,{hidden:Q})}
})});
})(window,document);
''';
}
