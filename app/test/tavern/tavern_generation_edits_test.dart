import 'dart:async';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_generation.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _context = TavernGenerationController.contextKey;
const _reply = TavernGenerationController.replyKey;
const _temperature = TavernGenerationController.temperatureKey;

Map<String, Object?> _preset(Map<String, Object?> settings) => settings['preset']! as Map<String, Object?>;

class _HeldSave extends PreviewTavern {
  final first = Completer<void>();
  final release = Completer<void>();
  final writes = <Map<String, Object?>>[];
  bool failRefresh = false;
  bool _failNextRead = false;

  @override
  Future<Map<String, Object?>> readSettings({String? chatId}) {
    if (_failNextRead) {
      _failNextRead = false;
      throw StateError('refresh unavailable');
    }
    return super.readSettings(chatId: chatId);
  }

  Future<void> seed(Map<String, Object?> preset) => super.setSettings({'preset': preset});

  final queue = TavernPresetWriteQueue();

  @override
  Future<void> updateDefaultPresetNumbers(Map<String, num> fields) => queue.updateNumbers(fields, (changes) async {
    writes.add(changes);
    if (writes.length == 1) {
      first.complete();
      await release.future;
    }
    await super.setSettings({'preset': changes});
    _failNextRead = failRefresh;
  });
}

class _Refused extends PreviewTavern {
  var refuse = true;

  @override
  Future<void> updateDefaultPresetNumbers(Map<String, num> fields) {
    if (refuse) throw StateError('engine is closing');
    return super.updateDefaultPresetNumbers(fields);
  }
}

class _HeldReceipt extends PreviewTavern {
  _HeldReceipt(this.engine);
  final Tavern engine;
  final committed = Completer<void>();
  final release = Completer<void>();
  var first = true;

  @override
  Future<Map<String, Object?>> readSettings({String? chatId}) => engine.readSettings(chatId: chatId);

  @override
  Future<void> updateDefaultPresetNumbers(Map<String, num> fields) async {
    final hold = first;
    first = false;
    await engine.updateDefaultPresetNumbers(fields);
    if (hold) {
      committed.complete();
      await release.future;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('preview preserves the original and each separately confirmed numeric record', () async {
    final store = PreviewTavern();
    final original = (await store.importPreset(
      '{"temperature":0.77,"openai_max_tokens":300}',
      fileName: 'Story.json',
    )).preset;
    await store.setDefaultPreset(original.id);
    await store.updateDefaultPresetNumbers({_context: 16384});
    final a = (await store.presetSelection()).defaultPresetId!;
    final first = (await store.preset(a))!.raw;
    await store.updateDefaultPresetNumbers({_temperature: 1.5});
    final b = (await store.presetSelection()).defaultPresetId!;
    expect({original.id, a, b}, hasLength(3));
    expect(await store.listPresets(), hasLength(3));
    expect((await store.preset(original.id))!.raw, original.raw);
    expect((await store.preset(a))!.raw, first);
    expect((await store.preset(b))!.raw, {...first, _temperature: 1.5});
  });

  test('synchronous admission refusal rolls back the optimistic number and later edits still work', () async {
    final store = _Refused();
    final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => store)]);
    addTearDown(container.dispose);
    await container.read(tavernGenerationProvider.future);
    final edit = container.read(tavernGenerationProvider.notifier);
    await expectLater(edit.setMaxContext(16384), throwsStateError);
    expect(container.read(tavernGenerationProvider).requireValue.maxContext, 4095);

    store.refuse = false;
    await edit.setTemperature(1.5);
    final view = container.read(tavernGenerationProvider).requireValue;
    expect((view.maxContext, view.temperature), (4095, 1.5));
  });

  for (final editAfterSelection in [false, true]) {
    test(
      'a later default selection separates numeric edits while an earlier receipt is held ($editAfterSelection)',
      () async {
        final dir = await Directory.systemTemp.createTemp('preset-selection-');
        addTearDown(() => dir.delete(recursive: true));
        final engine = await openTavern(dir.path);
        addTearDown(engine.close);
        final story = (await engine.importPreset(
          '{"temperature":0.77,"openai_max_tokens":300,"source":"story"}',
          fileName: 'Story.json',
        )).preset;
        final store = _HeldReceipt(engine);
        final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => store)]);
        addTearDown(container.dispose);
        await container.read(tavernGenerationProvider.future);
        final edit = container.read(tavernGenerationProvider.notifier);
        final a = edit.setMaxContext(16384);
        await store.committed.future;
        final b = edit.setMaxReply(2000);
        final select = engine.setDefaultPreset(story.id);
        final c = editAfterSelection ? edit.setTemperature(1.5) : Future<void>.value();
        await select;
        store.release.complete();
        await Future.wait([a, b, c]);
        await engine.close();
        final reopened = await openTavern(dir.path);
        addTearDown(reopened.close);
        final selected = (await reopened.presetSelection()).defaultPresetId;
        final saved = _preset(await reopened.readSettings());
        expect(selected == story.id, !editAfterSelection);
        expect((saved['source'], saved[_reply], saved[_temperature]), ('story', 300, editAfterSelection ? 1.5 : 0.77));
        expect((await reopened.preset(story.id))!.raw[_temperature], 0.77);
        final view = container.read(tavernGenerationProvider).requireValue;
        expect((view.maxReply, view.temperature), (300, editAfterSelection ? 1.5 : 0.77));
      },
    );
  }

  test('overlapping generation edits keep the latest value per field when SQLite reopens', () async {
    final dir = await Directory.systemTemp.createTemp('generation-edits-');
    addTearDown(() => dir.delete(recursive: true));
    final engine = await openTavern(dir.path);
    final stored = {...ChatPreset.stDefault().raw, 'mine': true};
    await engine.setSettings({'preset': stored});
    final before = (await engine.listPresets()).length;
    final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => engine)]);
    await container.read(tavernGenerationProvider.future);
    final edit = container.read(tavernGenerationProvider.notifier);
    late (int, int, double) shown;
    try {
      await Future.wait([
        edit.setMaxContext(16384),
        edit.setMaxContext(32768),
        edit.setMaxReply(1000),
        edit.setTemperature(0.7),
      ]);
      final view = container.read(tavernGenerationProvider).requireValue;
      shown = (view.maxContext, view.maxReply, view.temperature);
    } finally {
      container.dispose();
      await engine.close();
    }
    final reopened = await openTavern(dir.path);
    addTearDown(reopened.close);
    final preset = _preset(await reopened.readSettings());
    expect(
      (shown, preset[_context], preset[_reply], preset[_temperature], (await reopened.listPresets()).length - before),
      ((32768, 1000, 0.7), 32768, 1000, 0.7, 1),
    );
    expect(preset, {...stored, _context: 32768, _reply: 1000, _temperature: 0.7});
  });

  test('changes arriving during a write are saved together without copying an already selected preset', () async {
    final tavern = _HeldSave();
    await tavern.seed({_context: 4095, _reply: 300, _temperature: 1, 'mine': 'original'});
    final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    addTearDown(container.dispose);
    await container.read(tavernGenerationProvider.future);
    final edit = container.read(tavernGenerationProvider.notifier);
    final first = edit.setMaxContext(32768);
    await tavern.first.future;
    final later = [edit.setTemperature(0.7), edit.setMaxReply(2000), edit.setTemperature(1.5)];
    // A separate preset edit made while the write was held must survive.
    await tavern.seed({'mine': 'edited elsewhere'});
    tavern.release.complete();
    await Future.wait([first, ...later]);

    expect(tavern.writes, [
      {_context: 32768},
      {_temperature: 1.5, _reply: 2000},
    ]);
    expect(_preset(await tavern.readSettings()), {
      _context: 32768,
      _reply: 2000,
      _temperature: 1.5,
      'mine': 'edited elsewhere',
    });
  });

  test('choices remain editable during a save and can switch back to their previous value', () async {
    final tavern = _HeldSave();
    await tavern.seed({_context: 4095, _reply: 300, _temperature: 1});
    final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    addTearDown(container.dispose);
    await container.read(tavernGenerationProvider.future);
    final edit = container.read(tavernGenerationProvider.notifier);
    final first = edit.setMaxContext(16384);
    await tavern.first.future;
    expect(container.read(tavernGenerationProvider).requireValue.maxContext, 16384);
    final restore = edit.setMaxContext(4095);
    await tavern.seed({_temperature: 1.5});
    tavern.release.complete();
    await Future.wait([first, restore]);
    final shown = container.read(tavernGenerationProvider).requireValue;
    expect((shown.maxContext, shown.temperature), (4095, 1.5));
    expect(_preset(await tavern.readSettings()), {_context: 4095, _reply: 300, _temperature: 1.5});
  });

  for (final failRefresh in [false, true]) {
    test(
      'the last save refreshes the committed view without rejecting a durable write (refresh fails: $failRefresh)',
      () async {
        final tavern = _HeldSave()..failRefresh = failRefresh;
        await tavern.seed({_context: 4095, _temperature: 1});
        final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => tavern)]);
        addTearDown(container.dispose);
        await container.read(tavernGenerationProvider.future);
        final edit = container.read(tavernGenerationProvider.notifier);
        final saving = edit.setMaxContext(16384);
        await tavern.first.future;
        await tavern.seed({_temperature: 1.5});
        tavern.release.complete();
        await saving;

        final shown = container.read(tavernGenerationProvider).requireValue;
        expect((shown.maxContext, shown.temperature), (16384, failRefresh ? 1.0 : 1.5));
        expect(_preset(await tavern.readSettings()), {_context: 16384, _temperature: 1.5});
      },
    );
  }

  test('a failed batch rejects its callers while the next batch commits from the saved preset', () async {
    final tavern = _HeldSave();
    await tavern.seed({_context: 4095, _reply: 300, _temperature: 1, 'mine': true});
    final container = ProviderContainer(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    addTearDown(container.dispose);
    await container.read(tavernGenerationProvider.future);
    final edit = container.read(tavernGenerationProvider.notifier);
    final failed = expectLater(edit.setMaxContext(32768), throwsStateError);
    await tavern.first.future;
    final retry = edit.setMaxReply(2000);
    tavern.release.completeError(StateError('storage refused first edit'));
    await failed;
    await retry;
    final shown = container.read(tavernGenerationProvider).requireValue;
    expect((shown.maxContext, shown.maxReply), (4095, 2000));
    expect(_preset(await tavern.readSettings()), {_context: 4095, _reply: 2000, _temperature: 1, 'mine': true});
  });
}
