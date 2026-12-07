import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_canvas_calls.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_script_host.dart';
import 'package:dsh_app/tavern/tavern_script_wire.dart' show tavernScriptKey;
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("a page's calls run in its chat's own context, opened once, and closed with it", () async {
    final dir = await Directory.systemTemp.createTemp('canvas-calls');
    final tavern = await openTavern(dir.path);
    addTearDown(() async {
      await tavern.close();
      await dir.delete(recursive: true);
    });
    final card = await File('assets/tavern/sample_innkeeper.json').readAsBytes();
    final character = await tavern.importCard(card, fileName: 'sample_innkeeper.json');
    final chat = await tavern.createChat(character.id);
    final calls = TavernCanvasCalls(tavern.scripts, chatId: chat, characterId: () => character.id);

    // No context named: this chat's own is used.
    final saved = await calls.handle({
      'id': 1,
      'method': 'replaceVariables',
      'params': {
        'target': {'scope': 'chat'},
        'value': {'met': true},
      },
    });
    expect(saved['ok'], isTrue, reason: '${saved['error']}');
    final target = (saved['result']! as Map)['target']! as Map;
    expect(target['chatId'], chat);
    final read = await calls.handle({
      'id': 2,
      'method': 'getVariables',
      'params': {
        'target': {'scope': 'chat'},
      },
    });
    expect((read['result']! as Map)['value'], {'met': true});
    final messages = await calls.handle({'id': 3, 'method': 'getChatMessages', 'params': <String, Object?>{}});
    expect(((messages['result']! as Map)['messages']! as List).first, containsPair('role', 'assistant'));
    // Asking what is there needs no context.
    expect((await calls.handle({'id': 4, 'method': 'capabilities'}))['ok'], isTrue);

    // Closed with the page; a later call opens a new one and still works.
    await calls.close();
    final again = await calls.handle({
      'id': 5,
      'method': 'getVariables',
      'params': {
        'target': {'scope': 'chat'},
      },
    });
    expect((again['result']! as Map)['value'], {'met': true});
    await calls.close();
  });

  for (final script in [true, false]) {
    test('a delayed closed-context reply preserves the replacement ${script ? "script" : "page"}', () async {
      final dir = await Directory.systemTemp.createTemp('canvas-retired-context');
      final tavern = await openTavern(dir.path);
      addTearDown(() async {
        await tavern.close();
        await dir.delete(recursive: true);
      });
      final card = await File('assets/tavern/sample_innkeeper.json').readAsBytes();
      final character = await tavern.importCard(card, fileName: 'sample_innkeeper.json');
      final chat = await tavern.createChat(character.id);
      final bridge = _PausedSnapshot(tavern.scripts);
      final pages = _Pages();
      final calls = TavernCanvasCalls(bridge, chatId: chat, characterId: () => character.id, pages: pages);
      addTearDown(calls.close);
      String? key;
      if (script) {
        await tavern.importGlobalScripts(
          jsonEncode({'id': 'reader', 'type': 'script', 'enabled': true, 'name': 'Reader', 'content': 'void 0'}),
        );
        final chosen = await tavern.chatScripts(chat, characterId: character.id);
        calls.setScripts(chosen);
        key = tavernScriptKey(chosen.scripts.firstWhere((s) => s.owner.scriptId == 'reader').owner);
      }
      Future<Map<String, Object?>> snapshot(int id) => calls.handle({
        'id': id,
        'method': 'snapshot',
        'params': {'asScript': ?key},
      });

      final delayed = snapshot(1);
      final first = await bridge.started.future;
      if (script) {
        await tavern.setGlobalScriptEnabled('reader', false);
        calls.setScripts(await tavern.chatScripts(chat, characterId: character.id));
        await bridge.firstClosed.future;
        await tavern.setGlobalScriptEnabled('reader', true);
        calls.setScripts(await tavern.chatScripts(chat, characterId: character.id));
      } else {
        await calls.close();
      }
      expect((await snapshot(2))['ok'], isTrue);
      final second = bridge.opened.last;
      expect(second, isNot(first));
      bridge.resume.complete();
      expect((await delayed)['error'], containsPair('code', 'closedContext'));
      // The replacement engine handle is still live, even if the host drops it.
      expect((await tavern.scripts.snapshot(second)).context.id, second);
      expect((await snapshot(3))['ok'], isTrue);
      expect(bridge.opened, [first, second]);
      if (!script) expect(pages.removed, [first]);
      await calls.close();
      expect(bridge.closed, [first, second]);
    });
  }

  test('no context to be had (the preview): told so; asked again, it tries again', () async {
    final preview = PreviewTavern(tick: Duration.zero);
    final chat = await preview.createChat('sample-innkeeper');
    final calls = TavernCanvasCalls(preview.scripts, chatId: chat, characterId: () => 'sample-innkeeper');
    for (final id in [1, 2]) {
      final reply = await calls.handle({
        'id': id,
        'method': 'getVariables',
        'params': {
          'target': {'scope': 'chat'},
        },
      });
      expect(reply['id'], id);
      expect((reply['error']! as Map)['code'], 'unsupportedCapability');
    }
    await calls.close();
  });

  test("the character's picture: the app's to give, as a data: URL; none for a group", () async {
    final preview = PreviewTavern(tick: Duration.zero);
    final chat = await preview.createChat('sample-innkeeper');
    final asked = <String>[];
    String? character = 'sample-innkeeper';
    final calls = TavernCanvasCalls(
      preview.scripts,
      chatId: chat,
      characterId: () => character,
      avatar: (id) async {
        asked.add(id);
        return 'data:image/png;base64,AAAA';
      },
    );
    final reply = await calls.handle({'id': 7, 'method': 'characterAvatar', 'params': <String, Object?>{}});
    expect(reply, {'id': 7, 'ok': true, 'result': 'data:image/png;base64,AAAA'});
    expect(asked, ['sample-innkeeper']);

    character = null;
    expect(await calls.handle({'id': 8, 'method': 'characterAvatar'}), {'id': 8, 'ok': true, 'result': null});
    expect(asked, ['sample-innkeeper']);

    // No reader, or one that fails: no picture, not an error.
    final bare = TavernCanvasCalls(preview.scripts, chatId: chat, characterId: () => 'sample-innkeeper');
    expect((await bare.handle({'id': 9, 'method': 'characterAvatar'}))['result'], isNull);
    final failing = TavernCanvasCalls(
      preview.scripts,
      chatId: chat,
      characterId: () => 'sample-innkeeper',
      avatar: (_) async => throw const FileSystemException('gone'),
    );
    expect(await failing.handle({'id': 10, 'method': 'characterAvatar'}), {'id': 10, 'ok': true, 'result': null});
  });

  test('a picture file as a data: URL, its type known by its first bytes', () async {
    final dir = await Directory.systemTemp.createTemp('dsh-avatar');
    addTearDown(() => dir.delete(recursive: true));
    Future<String?> of(String name, List<int> bytes) async {
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes);
      return tavernImageDataUrl(file.path);
    }

    expect(await of('a.png', [0x89, 0x50, 0x4E, 0x47, 1]), 'data:image/png;base64,iVBORwE=');
    expect(await of('a.jpg', [0xFF, 0xD8, 0xFF, 0xE0]), startsWith('data:image/jpeg;base64,'));
    expect(await of('a.gif', 'GIF89a'.codeUnits), startsWith('data:image/gif;base64,'));
    expect(await of('a.webp', [...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits]), startsWith('data:image/webp;'));
    expect(await of('a.txt', 'not a picture'.codeUnits), isNull);
    expect(await tavernImageDataUrl('${dir.path}/missing.png'), isNull);
    expect(await tavernImageDataUrl(null), isNull);
  });

  test("the personas' pictures go to the page once each, and again only as they change", () async {
    final reads = <String?>[];
    final avatars = TavernCanvasPersonaAvatars(
      read: (path) async {
        reads.add(path);
        if (path == '/broken.png') throw const FileSystemException('gone');
        return path == null ? null : 'data:image/png;base64,$path';
      },
    );
    TavernPersona persona(String id, [String? avatar]) => TavernPersona(id: id, name: id, avatarPath: avatar);

    expect(await avatars.changes([persona('p1', '/a.png'), persona('p2')]), [('p1', 'data:image/png;base64,/a.png')]);
    expect(reads, ['/a.png']);
    expect(await avatars.changes([persona('p1', '/a.png'), persona('p2')]), isEmpty);
    expect(reads, ['/a.png']);

    // A new picture, one taken away, one that cannot be read (none, not an error).
    expect(await avatars.changes([persona('p1'), persona('p2', '/b.png'), persona('p3', '/broken.png')]), [
      ('p1', null),
      ('p2', 'data:image/png;base64,/b.png'),
      ('p3', null),
    ]);

    // A fresh page has none of them.
    avatars.reset();
    expect(await avatars.changes([persona('p2', '/b.png')]), [('p2', 'data:image/png;base64,/b.png')]);
  });

  test('a picture changed again while the last one was read: only the newer goes', () async {
    final slow = Completer<String?>();
    final avatars = TavernCanvasPersonaAvatars(read: (path) => path == '/old.png' ? slow.future : Future.value(path));
    final first = avatars.changes([TavernPersona(id: 'p1', name: 'a', avatarPath: '/old.png')]);
    expect(await avatars.changes([TavernPersona(id: 'p1', name: 'a', avatarPath: '/new.png')]), [('p1', '/new.png')]);
    slow.complete('/old.png');
    expect(await first, isEmpty);
  });

  test('a slow second persona cannot send the first persona’s replaced image back to the canvas', () async {
    final dir = await Directory.systemTemp.createTemp('dsh-avatar-batch-');
    addTearDown(() => dir.delete(recursive: true));
    final red = File('${dir.path}/red.png');
    final green = File('${dir.path}/green.png');
    await red.writeAsBytes(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
    ));
    await green.writeAsBytes(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+M8AAAICAQB7CYF4AAAAAElFTkSuQmCC',
    ));
    final gate = Completer<void>(), started = Completer<void>();
    final avatars = TavernCanvasPersonaAvatars(read: (path) async {
      if (path == 'slow') {
        started.complete();
        await gate.future;
        return null;
      }
      return tavernImageDataUrl(path);
    });
    TavernPersona persona(String id, String path) => TavernPersona(id: id, name: id, avatarPath: path);
    final previous = avatars.changes([persona('p', red.path), persona('q', 'slow')]);
    await started.future;
    final latest = await avatars.changes([persona('p', green.path), persona('q', 'slow')]);
    expect(latest.toList(), [('p', await tavernImageDataUrl(green.path))]);
    gate.complete();
    expect((await previous).toList(), [('q', null)]);
  });

  test('a page reset invalidates an unread batch even when its paths are the same', () async {
    final avatars = TavernCanvasPersonaAvatars(read: (path) async => path);
    final personas = [for (final id in ['a', 'b']) TavernPersona(id: id, name: id, avatarPath: '/$id.png')];
    final old = (await avatars.updates(personas)).iterator;
    expect(old.moveNext(), isTrue);
    avatars.reset();
    expect((await avatars.changes(personas)).toList(), [('a', '/a.png'), ('b', '/b.png')]);
    expect(old.moveNext(), isFalse);
  });

  test('removing and restoring a persona discards its pending picture and rereads the same path', () async {
    final slow = Completer<String?>();
    var reads = 0;
    final avatars = TavernCanvasPersonaAvatars(read: (path) {
      if (path == '/kept.png') return Future.value('kept');
      return ++reads == 1 ? slow.future : Future.value('fresh');
    });
    final kept = TavernPersona(id: 'p', name: 'P', avatarPath: '/kept.png');
    final returning = TavernPersona(id: 'q', name: 'Q', avatarPath: '/same.png');
    expect(await avatars.changes([kept]), [('p', 'kept')]);
    final previous = avatars.changes([kept, returning]);
    expect(await avatars.changes([kept]), isEmpty);
    expect(await avatars.changes([kept, returning]), [('q', 'fresh')]);
    slow.complete('retired');
    expect(await previous, isEmpty);
    expect(reads, 2);
  });

  test('pictures follow a successful roster, including after a failed or overtaken selection', () async {
    final reads = <String?>[];
    final avatars = TavernCanvasPersonaAvatars(read: (path) async {
      reads.add(path);
      return path;
    });
    final p = TavernPersona(id: 'p', name: 'P', avatarPath: '/p.png');
    final q = TavernPersona(id: 'q', name: 'Q', avatarPath: '/q.png');
    final first = Completer<void>();
    final stale = avatars.updates([p], selection: first.future);
    expect(await avatars.updates([q], selection: Future.error(StateError('unavailable'))), isEmpty);
    expect(reads, isEmpty);
    expect((await avatars.updates([q], selection: Future.value())).toList(), [('q', '/q.png')]);
    first.complete();
    expect(await stale, isEmpty);
    expect(reads, ['/q.png']);

    final removed = Completer<void>();
    final removing = avatars.updates([], selection: removed.future);
    final returned = avatars.updates([q], selection: Future.value());
    removed.complete();
    expect(await removing, isEmpty);
    expect((await returned).toList(), [('q', '/q.png')]);
    expect(reads, ['/q.png', '/q.png']);
  });

  test('changing a picture invalidates the old read while its replacement roster is pending', () async {
    final file = Completer<String?>();
    final reads = <String?>[];
    final avatars = TavernCanvasPersonaAvatars(read: (path) {
      reads.add(path);
      return reads.length == 1 ? file.future : Future.value(path);
    });
    TavernPersona persona(String? path) => TavernPersona(id: 'p', name: 'P', avatarPath: path);
    final old = avatars.updates([persona('/a')]);
    final roster = Completer<void>();
    final superseded = avatars.updates([persona('/b')], selection: roster.future);
    file.complete('old');
    expect(await old, isEmpty);
    final returned = avatars.updates([persona('/a')], selection: Future.value());
    roster.complete();
    expect(await superseded, isEmpty);
    expect((await returned).toList(), [('p', '/a')]);
    expect((await avatars.updates([persona(null)], selection: Future.value())).toList(), [('p', null)]);
    expect(reads, ['/a', '/a', null]);
  });

  test('queued selection and picture commands only reach the canvas they belong to', () async {
    final dir = await Directory.systemTemp.createTemp('dsh-canvas-personas-');
    addTearDown(() => dir.delete(recursive: true));
    final page = tavernCanvasDocument(
      text: const Color(0xff112233),
      accent: const Color(0xff445566),
      muted: const Color(0xff778899),
      quote: const Color(0xffaa5500),
      emphasis: const Color(0xff556677),
      userTint: const Color(0x22445566),
      fontSize: 15,
      lineHeight: 1.6,
      nonce: 'n0nce',
      page: 7,
    );
    final pictured = [for (final id in ['p', 'q']) TavernPersona(id: id, name: id, avatarPath: '/$id.png')];
    Map<String, Object?> selection(String id) => {...tavernCanvasPersonas(pictured, null), 'current': id};
    final fixture = File('${dir.path}/personas.json');
    await fixture.writeAsString(jsonEncode({
      'page': page,
      'current': [
        tavernCanvasPersonasJs(7, selection('q')),
        tavernCanvasPersonaAvatarJs(7, 'q', 'green'),
        tavernCanvasPersonaAvatarJs(7, 'p', 'red'),
      ],
      'previous': [
        tavernCanvasPersonaAvatarJs(6, 'q', 'old'),
        tavernCanvasPersonasJs(6, selection('p')),
      ],
      'clear': tavernCanvasPersonaAvatarJs(7, 'q', null),
    }));
    final result = await Process.run('node', ['test/tavern/support/canvas_avatars_test.mjs', fixture.path]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('a page closed while its context is still opening leaves nothing with the host', () async {
    final bridge = _SlowOpen();
    final pages = _Pages();
    final calls = TavernCanvasCalls(bridge, chatId: 'chat', characterId: () => 'c', pages: pages);
    final reply = calls.handle({
      'id': 1,
      'method': 'getVariables',
      'params': {
        'target': {'scope': 'chat'},
      },
    });
    final closing = calls.close();
    bridge.opening.complete(const TavernScriptContext(id: 'ctx', engineEpoch: 'e', instanceId: 'canvas'));
    await closing;
    await reply;
    expect(pages.added, isEmpty);
    expect(bridge.closed, ['ctx']);
  });

  test('a page that is up registers with the host with no call of its own, once; its SPreset reaches it', () async {
    final bridge = _SlowOpen();
    final pages = _Pages();
    final calls = TavernCanvasCalls(bridge, chatId: 'chat', characterId: () => 'c', pages: pages);
    final sent = <Map<String, Object?>>[];
    calls.deliver = (d) async {
      sent.add(d);
      return true;
    };
    calls.pageReady();
    calls.pageReady();
    bridge.opening.complete(const TavernScriptContext(id: 'ctx', engineEpoch: 'e', instanceId: 'canvas'));
    await pumpEventQueue();
    expect(pages.added, ['ctx']);
    final answer = pages.evaluateSPreset(
      TavernSPresetEvaluationRequest(
        requestId: 'r',
        chatId: 'chat',
        generationId: 'g',
        sessionId: 'g:s',
        stage: 'FinalRequestProcessing',
        source: '(x) => x',
      ),
      _Never(),
    );
    await pumpEventQueue();
    expect(sent.single['kind'], 'spreset');
    calls.spreset({'requestId': 'r', 'value': true});
    expect((await answer).value, true);
  });
}

class _Never implements TavernScriptCancellation {
  @override
  bool get isCancelled => false;

  @override
  Future<void> get whenCancelled => Completer<void>().future;
}

/// A bridge whose context opens only when told; closes are noted.
class _SlowOpen implements TavernScriptBridge {
  final opening = Completer<TavernScriptContext>();
  final closed = <String>[];

  @override
  Future<TavernScriptContext> openContext(TavernScriptContextSpec spec) => opening.future;

  @override
  Future<void> closeContext(String contextId) async => closed.add(contextId);

  @override
  void attachHost(TavernScriptHost? host) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Only the first snapshot waits. Its response, context creation and closure
/// all come from the real engine, including its closedContext error.
class _PausedSnapshot implements TavernScriptBridge {
  _PausedSnapshot(this.inner);

  final TavernScriptBridge inner;
  final started = Completer<String>();
  final resume = Completer<void>();
  final firstClosed = Completer<void>();
  final opened = <String>[];
  final closed = <String>[];

  @override
  Future<TavernScriptContext> openContext(TavernScriptContextSpec spec) async {
    final context = await inner.openContext(spec);
    opened.add(context.id);
    return context;
  }

  @override
  Future<TavernScriptSnapshot> snapshot(String contextId) async {
    if (!started.isCompleted) {
      started.complete(contextId);
      await resume.future;
    }
    return inner.snapshot(contextId);
  }

  @override
  Future<void> closeContext(String contextId) async {
    await inner.closeContext(contextId);
    closed.add(contextId);
    if (!firstClosed.isCompleted) firstClosed.complete();
  }

  @override
  void attachHost(TavernScriptHost? host) => inner.attachHost(host);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Pages extends TavernScriptPages {
  final added = <String>[];
  final removed = <String>[];

  @override
  void remove(String contextId) {
    removed.add(contextId);
    super.remove(contextId);
  }


  @override
  void add(String contextId, TavernScriptPage page, {TavernScriptInteractor? interact, String? chatId}) {
    added.add(contextId);
    super.add(contextId, page, interact: interact, chatId: chatId);
  }
}
