import 'dart:convert';
import 'dart:io';

import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:test/test.dart';

void main() {
  test('reordering keeps entry metadata and accepts inherited prompt identifiers after a rejection', () async {
    final dir = await Directory.systemTemp.createTemp('ordered-prompt-ids-');
    addTearDown(() => dir.delete(recursive: true));
    final engine = await openTavern(dir.path);
    addTearDown(engine.close);
    final otherGroup = {
      'character_id': 9,
      'order': [
        {'identifier': 'local', 'enabled': true},
      ],
    };
    final data = jsonEncode({
      'main_prompt': 'legacy main',
      'prompts': [
        {'identifier': 'local', 'role': 'system', 'content': 'the local prompt'},
      ],
      'prompt_order': [
        otherGroup,
        {
          'character_id': 100001,
          'custom': 'group',
          'order': [
            {
              'identifier': 'local',
              'enabled': false,
              'custom': ['kept'],
            },
          ],
        },
      ],
      'extensions': {
        'opaque': [1, 2, 3],
      },
    });
    final preset = (await engine.importPreset(data)).preset;
    final initial = preset.raw;
    final invalid = engine.setPresetOrder(preset.id, ['main', 'absent', 'also-absent']);
    await expectLater(invalid, throwsA(isA<ArgumentError>().having((e) => e.invalidValue, 'first unknown', 'absent')));
    expect((await engine.preset(preset.id))!.raw, initial);
    final requested = ['main', 'local'];
    final save = engine.setPresetOrder(preset.id, requested);
    requested.clear();
    await save;
    await engine.close();

    final reopened = await openTavern(dir.path);
    addTearDown(reopened.close);
    final saved = (await reopened.preset(preset.id))!;
    expect(saved.sourceText, data);
    expect(saved.raw, {
      ...initial,
      'prompt_order': [
        otherGroup,
        {
          'character_id': 100001,
          'custom': 'group',
          'order': [
            {'identifier': 'main', 'enabled': true},
            {
              'identifier': 'local',
              'enabled': false,
              'custom': ['kept'],
            },
          ],
        },
      ],
    });
    await reopened.setPresetOrder(preset.id, []);
    final groups = (await reopened.preset(preset.id))!.raw['prompt_order'] as List;
    expect(groups.first, otherGroup);
    expect((groups.last as Map)['order'], isEmpty);
  });
}
