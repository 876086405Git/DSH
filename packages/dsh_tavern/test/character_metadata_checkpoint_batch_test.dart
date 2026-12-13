import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Uint8List _png(int width, int height) => Uint8List.fromList(img.encodePng(img.Image(width: width, height: height)));

Uint8List _charx(Map<String, Object?> card, Map<String, Uint8List> assets) {
  final archive = Archive()
    ..addFile(ArchiveFile.bytes('card.json', utf8.encode(jsonEncode(card))))
    ..addFile(ArchiveFile.bytes('other/note.txt', utf8.encode('keep')));
  for (final entry in assets.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Map<String, Object?> _cardDoc({String name = 'MetaCard', List<Map<String, Object?>> assets = const []}) => {
  'spec': 'chara_card_v3',
  'spec_version': '3.0',
  'data': {
    'name': name,
    'description': 'desc',
    'personality': '',
    'scenario': '',
    'first_mes': 'hello',
    'mes_example': '',
    'creator_notes': '',
    'system_prompt': '',
    'post_history_instructions': '',
    'alternate_greetings': <String>[],
    'tags': <String>[],
    'creator': '',
    'character_version': '1.0',
    'extensions': <String, Object?>{},
    if (assets.isNotEmpty) 'assets': assets,
  },
};

void main() {
  group('CharacterLibrary metadata-only reads', () {
    late Directory root;
    late CharacterLibrary library;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('dsh-meta-read-');
      library = CharacterLibrary(root);
    });

    tearDown(() async {
      await root.delete(recursive: true);
    });

    test('readMetadata populates assetPaths and hasPng without loading binary payloads', () async {
      final sprite = _png(3, 3);
      final rawCharx = _charx(
        _cardDoc(
          assets: [
            {'type': 'emotion', 'name': 'smile', 'uri': 'embeded://smile.png', 'ext': 'png'},
            {'type': 'icon', 'name': 'main', 'uri': 'ccdefault:', 'ext': 'png'},
          ],
        ),
        {'smile.png': sprite},
      );
      final imported = await library.importCard(rawCharx, fileName: 'vn.charx');
      final meta = (await library.readMetadata(imported.id))!;
      expect(meta.card.assets, isEmpty);
      expect(meta.card.png, isNull);
      expect(meta.card.avatar, isNull);
      expect(meta.card.originalBytes, isNull);
      expect(meta.assetPaths, containsAll(['smile.png', 'other/note.txt']));
      expect(meta.hasPng, isFalse);

      final projected = meta.toCharacter();
      expect(projected.assets.first.localPath, '${imported.directoryPath}/resources/smile.png');
      expect(projected.assets.last.localPath, isNull);

      // PNG card sets hasPng=true and resolves ccdefault: without loading PNG bytes.
      final pngBytes = const CardCodec().encode(
        TavernCard(
          json: _cardDoc(
            name: 'PortraitCard',
            assets: [
              {'type': 'icon', 'name': 'main', 'uri': 'ccdefault:', 'ext': 'png'},
            ],
          ),
          png: _png(2, 2),
        ),
        format: TavernCardFormat.png,
      );
      final pngCard = await library.importCard(pngBytes, fileName: 'portrait.png');
      final pngMeta = (await library.readMetadata(pngCard.id))!;
      expect(pngMeta.hasPng, isTrue);
      expect(pngMeta.card.png, isNull);
      expect(pngMeta.card.originalBytes, isNull);
      expect(pngMeta.toCharacter().assets.single.localPath, '${pngCard.directoryPath}/source.png');

      // Full export still packs complete binary media and original bytes.
      final exported = const CardCodec().decode(await library.exportCard(imported.id, format: TavernCardFormat.charx));
      expect(exported.assets['smile.png'], orderedEquals(sprite));
      expect((await library.read(imported.id))!.card.originalBytes, orderedEquals(rawCharx));
    });

    test('metadata edits and script variable writes succeed without reading media payloads', () async {
      final engine = await TavernEngine.open(
        root,
        config: TavernModelConfig(apiKey: () async => 'k', baseUrl: 'https://example.invalid/v1', model: 'm'),
      );
      addTearDown(engine.close);

      final sprite = _png(4, 4);
      final rawCharx = _charx(
        _cardDoc(
          assets: [
            {'type': 'emotion', 'name': 'smile', 'uri': 'embeded://smile.png', 'ext': 'png'},
          ],
        ),
        {'smile.png': sprite},
      );
      final imported = await engine.importCard(rawCharx, fileName: 'vn.charx');
      final chatId = await engine.createChat(imported.id);

      // Open a script context and write character-scoped variables.
      final ctx = await engine.scripts.openContext(
        TavernScriptContextSpec(instanceId: 'test', chatId: chatId, characterId: imported.id),
      );
      await engine.scripts.replaceVariables(
        ctx.id,
        TavernVariableTarget(scope: TavernVariableScope.character, characterId: imported.id),
        {'hp': 99},
      );

      final loaded = (await engine.character(imported.id))!;
      expect(loaded.assets.single.localPath, isNotNull);
      final exported = const CardCodec().decode(await engine.exportCard(imported.id, format: TavernCardFormat.charx));
      expect(exported.assets['smile.png'], orderedEquals(sprite));
      final helper = (exported.data['extensions']! as Map)['tavern_helper']! as Map;
      expect(helper['variables'], {'hp': 99});
    });
  });

  group('bodyOnly streaming checkpoints', () {
    test('ChatStore preserves displayStructureVersion on bodyOnly while advancing displayVersion', () async {
      final dir = await Directory.systemTemp.createTemp('dsh-bodyonly-store-');
      addTearDown(() => dir.delete(recursive: true));
      final db = sqlite3.open('${dir.path}/chat.sqlite3');
      final store = ChatStore.fromDatabase(db);
      addTearDown(store.close);

      final chat = store.createChat(characterId: 'card', title: 'chat');
      final node = store.append(chat, parentId: null, role: TavernRole.character, speaker: 'S', text: 'start');
      final structBefore = store.displayStructureVersion(chat);
      final viewBefore = store.displayVersion(chat);

      store.beginStreamingWrites();
      store.writeStreamingBody(chat, node.nodeId, text: 'chunk 1');
      expect(identical(store.displayStructureVersion(chat), structBefore), isTrue);
      expect(identical(store.displayVersion(chat), viewBefore), isFalse);
      store.endStreamingWrites();

      store.updateMessage(chat, node.nodeId, text: 'final');
      expect(identical(store.displayStructureVersion(chat), structBefore), isFalse);
    });

    test('TavernEngine suppresses pathChanges during 500ms bodyOnly checkpoints and notifies on turn bounds', () async {
      final dir = await Directory.systemTemp.createTemp('dsh-bodyonly-engine-');
      addTearDown(() => dir.delete(recursive: true));
      final controller = StreamController<List<int>>();
      final connected = Completer<void>();
      final client = _FakeClient(() {
        if (!connected.isCompleted) connected.complete();
        return http.StreamedResponse(controller.stream, 200);
      });
      final engine = await TavernEngine.open(
        dir,
        config: TavernModelConfig(apiKey: () async => 'k', baseUrl: 'https://example.invalid/v1', model: 'm'),
        modelClient: TavernModelClient(clientFactory: () => client),
      );
      addTearDown(() async {
        if (!controller.isClosed) await controller.close();
        await engine.close();
      });

      final card = await engine.importCard(
        utf8.encode(
          jsonEncode({
            ..._cardDoc(),
            'data': {
              ...(_cardDoc()['data']! as Map<String, Object?>),
              'extensions': {
                'regex_scripts': [
                  {
                    'id': 'last',
                    'scriptName': 'last',
                    'findRegex': 'LAST',
                    'replaceString': '{{lastMessage}}',
                    'placement': [RegexPlacement.aiOutput],
                    'markdownOnly': true,
                  },
                ],
              },
            },
          }),
        ),
      );
      final chatId = await engine.createChat(card.id);
      final pathEvents = <int>[];
      final sub = engine.pathChanges(chatId).listen((_) => pathEvents.add(pathEvents.length));
      addTearDown(sub.cancel);

      final turnEvents = <TavernEvent>[];
      final done = Completer<void>();
      final turnSub = engine.send(chatId, 'hi').listen(
        turnEvents.add,
        onDone: done.complete,
      );
      addTearDown(turnSub.cancel);

      await connected.future;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final countAfterStart = pathEvents.length;
      expect(countAfterStart, greaterThanOrEqualTo(1));

      // Emit deltas across >1.1s so the 500ms checkpoint timer fires at least twice.
      controller.add(utf8.encode('data: ${jsonEncode({'choices': [{'index': 0, 'delta': {'content': 'alpha '}}]})}\n\n'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      controller.add(utf8.encode('data: ${jsonEncode({'choices': [{'index': 0, 'delta': {'content': 'beta'}}]})}\n\n'));
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(pathEvents.length, countAfterStart, reason: 'bodyOnly checkpoints must not trigger pathChanges');

      // Live display still overlays the active streaming text on {{lastMessage}}.
      final history = await engine.path(chatId);
      final displayed = await engine.displayText(
        chatId,
        text: 'LAST',
        nodeId: history.first.nodeId,
        role: TavernRole.character,
      );
      expect(displayed.text, 'alpha beta');

      controller.add(utf8.encode('data: ${jsonEncode({'choices': [{'index': 0, 'delta': <String, Object?>{}, 'finish_reason': 'stop'}]})}\n\n'));
      controller.add(utf8.encode('data: [DONE]\n\n'));
      await controller.close();
      await done.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(pathEvents.length, greaterThan(countAfterStart), reason: 'terminal commit must emit pathChanges');
    });
  });

  group('RegexEngine pure display rule batching', () {
    RegexScript rule(String pattern, String replacement, {String id = 'r', Map<String, Object?> patch = const {}}) =>
        RegexScript.fromJson({
          'id': id,
          'scriptName': id,
          'findRegex': pattern,
          'replaceString': replacement,
          'placement': [RegexPlacement.aiOutput],
          'trimStrings': <String>[],
          'markdownOnly': true,
          ...patch,
        });

    test('batches contiguous pure display rules into one Isolate round-trip with identical output and warnings', () async {
      final sent = <Map<String, Object?>>[];
      final worker = RegexWorker(spawner: _countingSpawner(sent));
      addTearDown(worker.close);

      final scripts = <RegexScript>[
        rule('/a/g', 'b', id: 'r0'),
        rule('/(b)/g', r'[$1]', id: 'r1', patch: {'trimStrings': ['x']}),
        rule('/c/y', 'C', id: 'r2'), // literal-fallback
        rule('/(/', 'bad', id: 'r3'), // incompatible-pattern
        rule('/\\[b\\]/g', 'Z', id: 'r4', patch: {'minDepth': 0, 'maxDepth': 5}),
        rule('/Z/g', 'Q', id: 'r5', patch: {'minDepth': 3}), // filtered out at depth 1
        rule('/Z/g', 'OK', id: 'r6'),
      ];
      final engine = RegexEngine(characterScripts: scripts);
      final ctx = MacroContext(userName: 'Alice');
      String expand(String text, {String? characterOverride, Object? Function(Object?)? postProcess}) =>
          const MacroEngine().expand(text, ctx, characterOverride: characterOverride, postProcess: postProcess);

      final batched = await engine.applyDisplay(
        'a /c/y a',
        placement: RegexPlacement.aiOutput,
        worker: worker,
        depth: 1,
        expand: expand,
        pureMacroExpand: true,
      );
      expect(sent.where((m) => m['operation'] == 'displayBatch'), hasLength(1));
      expect(sent, hasLength(1));

      sent.clear();
      final unbatched = await engine.applyDisplay(
        'a /c/y a',
        placement: RegexPlacement.aiOutput,
        worker: worker,
        depth: 1,
        expand: expand,
        pureMacroExpand: false,
      );
      expect(sent.length, greaterThan(1));
      expect(batched.text, unbatched.text);
      expect(batched.replacements, unbatched.replacements);
      expect(batched.depthLimits, unbatched.depthLimits);
      expect(
        batched.warnings.map((w) => w.toJson()).toList(),
        unbatched.warnings.map((w) => w.toJson()).toList(),
      );
    });

    test('yields cleanly to host expand when a captured group contains macro syntax', () async {
      final sent = <Map<String, Object?>>[];
      final worker = RegexWorker(spawner: _countingSpawner(sent));
      addTearDown(worker.close);

      final engine = RegexEngine(
        characterScripts: [
          rule('foo', 'bar', id: 'r0'),
          rule(r'/(bar \{\{user\}\})/', r'<b>$1</b>', id: 'r1'),
          rule('Alice', 'ALICE', id: 'r2'),
          rule('ALICE', 'WON', id: 'r3'),
        ],
      );
      final ctx = MacroContext(userName: 'Alice');
      String expand(String text, {String? characterOverride, Object? Function(Object?)? postProcess}) =>
          const MacroEngine().expand(text, ctx, characterOverride: characterOverride, postProcess: postProcess);

      final result = await engine.applyDisplay(
        'foo {{user}}',
        placement: RegexPlacement.aiOutput,
        worker: worker,
        expand: expand,
        pureMacroExpand: true,
      );
      expect(result.text, '<b>bar WON</b>');
      expect(result.warnings, isEmpty);
      expect(result.replacements, 4);
    });

    test('stops cleanly when a batched rule empties text without leaking later depthLimits', () async {
      final worker = RegexWorker();
      addTearDown(worker.close);
      final engine = RegexEngine(
        characterScripts: [
          rule('/^x\$/', '', id: 'clear'),
          rule('y', 'z', id: 'after', patch: {'minDepth': 2, 'maxDepth': 4}),
        ],
      );
      final result = await engine.applyDisplay('x', placement: RegexPlacement.aiOutput, worker: worker, depth: 3);
      expect(result.text, '');
      expect(result.depthLimits, isEmpty);
      expect(result.replacements, 1);
    });

    test('falls back to per-rule attribution on timeout inside a pure batch', () async {
      final worker = RegexWorker(
        limits: const RegexLimits(timeout: Duration(milliseconds: 120)),
        spawner: _blockPatternInBatch('HANG'),
      );
      addTearDown(worker.close);
      final engine = RegexEngine(
        characterScripts: [
          rule('x', 'A', id: 'r0'),
          rule('HANG', 'never', id: 'slow'),
          rule('A', 'B', id: 'r2'),
        ],
      );
      final result = await engine.applyDisplay('x', placement: RegexPlacement.aiOutput, worker: worker);
      expect(result.text, 'B');
      expect(result.warnings.single.reason, 'timeout');
      expect(result.warnings.single.ruleId, 'slow');
      expect(result.warnings.single.ruleIndex, 1);
    });
  });
}

class _FakeClient extends http.BaseClient {
  _FakeClient(this.handler);
  final http.StreamedResponse Function() handler;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async => handler();
}

RegexWorkerSpawner _countingSpawner(List<Map<String, Object?>> sent) => (entry, replies, errors, exits) async {
  final responses = ReceivePort();
  final incoming = ReceivePort();
  final observedExit = ReceivePort();
  SendPort? actual;
  incoming.listen((Object? value) {
    if (value is Map<String, Object?>) sent.add(value);
    actual!.send(value);
  });
  responses.listen((Object? value) {
    if (value is SendPort) {
      actual = value;
      replies.send(incoming.sendPort);
    } else {
      replies.send(value);
    }
  });
  observedExit.listen((value) {
    responses.close();
    incoming.close();
    observedExit.close();
    exits.send(value);
  });
  return Isolate.spawn(entry, responses.sendPort, onError: errors, onExit: observedExit.sendPort, errorsAreFatal: true);
};

RegexWorkerSpawner _blockPatternInBatch(String blocked) => (entry, replies, errors, exits) async {
  final responses = ReceivePort();
  final incoming = ReceivePort();
  final observedExit = ReceivePort();
  SendPort? actual;
  incoming.listen((Object? value) {
    final map = value! as Map<String, Object?>;
    final op = map['operation'];
    final hasBlocked = op == 'displayBatch'
        ? (map['rules']! as List).cast<Map<String, Object?>>().any((r) => r['pattern'] == blocked)
        : map['pattern'] == blocked;
    if (!hasBlocked) {
      actual!.send(value);
    }
  });
  responses.listen((Object? value) {
    if (value is SendPort) {
      actual = value;
      replies.send(incoming.sendPort);
    } else {
      replies.send(value);
    }
  });
  observedExit.listen((value) {
    responses.close();
    incoming.close();
    observedExit.close();
    exits.send(value);
  });
  return Isolate.spawn(entry, responses.sendPort, onError: errors, onExit: observedExit.sendPort, errorsAreFatal: true);
};
