import 'dart:convert';
import 'dart:io';

import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:test/test.dart';

import 'p2_script_test_support.dart';

void main() {
  for (final withSiblings in [false, true]) {
    test(
      'a native export carrier survives a numeric edit to replaced working fields (siblings: $withSiblings)',
      () async {
        final h = await ScriptFixture.open();
        final imported = (await h.engine.importPreset(
          jsonEncode({
            'format': 'dsh-preset-enhance',
            'version': 1,
            'metadata': {'name': 'Story'},
            'outerNote': 'keep package',
            'preset': {
              'format': 'sillytavern',
              'wrapperNote': 'keep wrapper',
              'data': {
                'main_prompt': 'library',
                'removeField': true,
                'extensions': {
                  'removeExtension': true,
                  'dshgo': {'removeSetting': true},
                },
              },
            },
          }),
        )).preset;
        final native = (await h.engine.importPreset(await h.engine.exportPreset(imported.id))).preset;
        final carrier = scriptMap(scriptMap(native.raw['extensions'])['dshgo'])['presetEnvelope'];
        expect(carrier, isA<Map<String, Object?>>());
        await h.engine.setDefaultPreset(native.id);
        h.bridge.attachHost(ScriptHost());
        final ctx = await h.bridge.openContext(const TavernScriptContextSpec(instanceId: 'native-working'));
        const current = TavernScriptPresetRef.current();
        final before = await h.bridge.readPreset(ctx.id, current);
        await h.bridge.replacePreset(ctx.id, current, {
          'main_prompt': 'working',
          if (withSiblings)
            'extensions': {
              'extensionNote': 11,
              'dshgo': {'workingNote': 'new'},
            },
        }, expectedVersion: before.version);
        await h.engine.updateDefaultPresetNumbers({'temperature': 0.7});
        await h.close();
        await h.openEngine();
        final selected = (await h.engine.presetSelection()).defaultPresetId!;
        expect(selected, isNot(native.id));
        final copy = (await h.engine.preset(selected))!;
        expect(copy.raw, {
          'main_prompt': 'working',
          'temperature': 0.7,
          'extensions': {
            if (withSiblings) 'extensionNote': 11,
            'dshgo': {'presetEnvelope': carrier, if (withSiblings) 'workingNote': 'new'},
          },
        });
        expect((await h.engine.preset(native.id))!.raw, native.raw);
        final roundTrip = (await h.engine.importPreset(await h.engine.exportPreset(selected))).preset;
        expect(roundTrip.raw, copy.raw);
        expect(roundTrip.envelope!['outerNote'], 'keep package');
        expect(scriptMap(roundTrip.envelope!['preset'])['wrapperNote'], 'keep wrapper');
      },
    );
  }

  test('numeric saves keep the whole selected working preset and preserve an explicitly bound original', () async {
    final h = await ScriptFixture.open();
    final original = (await h.engine.importPreset(
      jsonEncode({
        'format': 'dsh-preset-enhance',
        'version': 1,
        'metadata': {'name': 'Story'},
        'outerUnknown': 'keep package',
        'preset': {
          'format': 'sillytavern',
          'wrapperUnknown': 7,
          'data': {
            'main_prompt': 'library',
            'custom': {'remove': true, 'keep': 'old'},
          },
        },
      }),
    )).preset;
    await h.engine.setDefaultPreset(original.id);
    final chat = await h.engine.createChat(await h.card('Reader'));
    await h.engine.bindPreset(chat, original.id);
    h.bridge.attachHost(ScriptHost());
    final context = await h.bridge.openContext(const TavernScriptContextSpec(instanceId: 'working-numeric'));
    const current = TavernScriptPresetRef.current();
    final before = await h.bridge.readPreset(context.id, current);
    final working = {
      ...before.raw,
      'main_prompt': 'working',
      'custom': {'keep': 'new'},
    };
    await h.bridge.replacePreset(context.id, current, working, expectedVersion: before.version);
    expect((await h.bridge.readPreset(context.id, current)).raw['main_prompt'], 'working');
    await h.engine.updateDefaultPresetNumbers({'openai_max_context': 32768});
    final live = (await h.bridge.readPreset(context.id, current)).raw;
    expect((live['main_prompt'], live['openai_max_context']), ('working', 32768));
    expect(live['custom'], {'keep': 'new'});
    await h.close();
    await h.openEngine();
    final id = (await h.engine.presetSelection()).defaultPresetId!;
    expect(id, isNot(original.id));
    final copy = (await h.engine.preset(id))!;
    expect(copy.name, original.name);
    expect(copy.envelope!['outerUnknown'], 'keep package');
    final wrapper = copy.envelope!['preset'] as Map;
    expect(wrapper['wrapperUnknown'], 7);
    expect((wrapper['data'] as Map)['main_prompt'], 'working');
    expect((copy.raw['main_prompt'], copy.raw['openai_max_context']), ('working', 32768));
    expect(copy.raw['custom'], {'keep': 'new'});
    expect((await h.engine.presetSelection(chatId: chat)).effectivePresetId, original.id);
    expect((await h.engine.preset(original.id))!.raw, original.raw);
  });

  test('separately confirmed numeric edits keep each published library record unchanged', () async {
    final dir = await Directory.systemTemp.createTemp('numeric-separate-');
    addTearDown(() => dir.delete(recursive: true));
    final engine = await openTavern(dir.path);
    addTearDown(engine.close);
    await engine.updateDefaultPresetNumbers({'openai_max_context': 16384});
    final first = (await engine.presetSelection()).defaultPresetId!;
    final snapshot = (await engine.preset(first))!.raw;
    await engine.updateDefaultPresetNumbers({'temperature': 1.5});
    final second = (await engine.presetSelection()).defaultPresetId!;
    expect(second, isNot(first));
    expect(await engine.listPresets(), hasLength(2));
    expect((await engine.preset(first))!.raw, snapshot);
    expect((await engine.preset(second))!.raw, {...snapshot, 'temperature': 1.5});
  });

  test('a default selection separates coalesced numeric patches and leaves both original presets alone', () async {
    final dir = await Directory.systemTemp.createTemp('default-number-queue-');
    addTearDown(() => dir.delete(recursive: true));
    final engine = await openTavern(dir.path);
    addTearDown(engine.close);
    final first = (await engine.importPreset('{"source":"first","temperature":0.55}', fileName: 'First.json')).preset;
    final story = (await engine.importPreset('{"source":"story","temperature":0.77}', fileName: 'Story.json')).preset;
    await engine.setDefaultPreset(first.id);
    final changes = <String, num>{'openai_max_tokens': 1000};
    final a = engine.updateDefaultPresetNumbers(changes);
    changes['openai_max_tokens'] = 9999;
    final b = engine.updateDefaultPresetNumbers({'openai_max_context': 32768});
    final switchToStory = engine.setDefaultPreset(story.id);
    final c = engine.updateDefaultPresetNumbers({'temperature': 1.5});
    await Future.wait([a, b, switchToStory, c]);
    await engine.close();

    final reopened = await openTavern(dir.path);
    addTearDown(reopened.close);
    final rows = await reopened.listPresets();
    expect(rows, hasLength(4));
    final firstCopy = rows.singleWhere((p) => p.name == first.name && p.id != first.id);
    final savedFirst = (await reopened.preset(firstCopy.id))!.raw;
    expect(
      (savedFirst['source'], savedFirst['openai_max_tokens'], savedFirst['openai_max_context']),
      ('first', 1000, 32768),
    );
    final selected = (await reopened.presetSelection()).defaultPresetId!;
    final savedStory = (await reopened.preset(selected))!.raw;
    expect((savedStory['source'], savedStory['temperature'], savedStory['openai_max_tokens']), ('story', 1.5, null));
    expect((await reopened.preset(story.id))!.raw['temperature'], 0.77);
    expect((await reopened.preset(first.id))!.raw['openai_max_tokens'], isNull);
  });

  test('the first numeric change materializes the default ST prompts once', () async {
    final dir = await Directory.systemTemp.createTemp('default-number-seed-');
    addTearDown(() => dir.delete(recursive: true));
    final engine = await openTavern(dir.path);
    addTearDown(engine.close);
    await Future.wait([
      engine.updateDefaultPresetNumbers({'openai_max_context': 32768}),
      engine.updateDefaultPresetNumbers({'openai_max_context': 65536, 'temperature': 0.7}),
    ]);
    expect(await engine.listPresets(), hasLength(1));
    final selected = (await engine.presetSelection()).defaultPresetId!;
    final raw = (await engine.preset(selected))!.raw;
    expect(raw['openai_max_context'], 65536);
    expect(raw['temperature'], 0.7);
    expect(raw['prompts'], ChatPreset.stDefault().raw['prompts']);
    expect(raw['prompt_order'], ChatPreset.stDefault().raw['prompt_order']);
  });
}
