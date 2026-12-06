import 'package:dsh_app/phone/phone_skill.dart';
import 'package:flutter_test/flutter_test.dart';

const parameters = [
  {'name': 'query', 'label': 'Search text'},
];
const script = {
  'version': 1,
  'revision': 2,
  'parameters': parameters,
  'steps': [
    {
      'do': 'type',
      'text': {'parameter': 'query'},
      'on': {'role': 'input'},
    },
  ],
  'apps': [
    {'package': 'example.shop', 'version': 7, 'signature': 'original'},
    {'package': 'example.other'},
  ],
};
Map<String, Object?> saved() => {
  'name': 'phone-search',
  'display': 'Search',
  'description': 'Search a list',
  'whenToUse': 'Find an item',
  'apps': ['example.shop'],
  'source': 'learned',
  'state': 'trial',
  'uses': 0,
  'recent': <String>[],
  'updatedAt': 100,
};
Map<String, Object?> draft() => {
  ...saved(),
  'id': 'pending',
  'kind': 'new',
  'body': 'Full draft',
  'sections': {
    'entry': 'Open app',
    'steps': 'Search',
    'pitfalls': 'Check selection',
    'success': 'Result visible',
    'handoff': 'Ask if ambiguous',
  },
  'from': {'sessionId': 'chat', 'taskId': 7},
  'createdAt': 100,
};

void main() {
  test('older saved skills and drafts do not require any script fields', () {
    final skill = PhoneSkill.fromMap(saved());
    expect(skill.hasScript, isFalse);
    expect(skill.scriptParameters, isEmpty);
    expect(skill.needsRelearn, isFalse);
    expect(skill.script, isNull);
    final pending = PhoneSkillDraft.fromMap(draft());
    expect(pending.hasScript, isFalse);
    expect(pending.scriptParameters, isEmpty);
    expect(pending.script, isNull);
  });

  test('summary metadata does not require the full script', () {
    final skill = PhoneSkill.fromMap({
      ...saved(),
      'hasScript': true,
      'scriptParameters': parameters,
      'needsRelearn': true,
    });
    expect(skill.hasScript, isTrue);
    expect(skill.scriptParameters.single.name, 'query');
    expect(skill.scriptParameters.single.label, 'Search text');
    expect(skill.needsRelearn, isTrue);
    expect(skill.script, isNull);
  });

  test('detail preserves template steps, parameters and optional app identities', () {
    final skill = PhoneSkill.fromMap({
      ...saved(),
      'hasScript': true,
      'scriptParameters': parameters,
      'script': script,
    });
    final plan = skill.script!;
    expect(plan.version, 1);
    expect(plan.revision, 2);
    expect(plan.screen, 'main');
    expect(plan.parameters.single.name, 'query');
    expect(plan.parameters.single.label, 'Search text');
    expect(plan.steps.single, (script['steps'] as List).single);
    expect(plan.steps.single['text'], {'parameter': 'query'});
    expect(plan.apps.first.packageName, 'example.shop');
    expect(plan.apps.first.version, 7);
    expect(plan.apps.first.signature, 'original');
    expect(plan.apps.last.version, isNull);
    expect(plan.apps.last.signature, isNull);
    expect(() => plan.steps.clear(), throwsUnsupportedError);
    expect(() => plan.steps.single['do'] = 'tap', throwsUnsupportedError);
  });

  test('scripted draft cards parse the same plan metadata as saved detail', () {
    final pending = PhoneSkillDraft.fromMap({
      ...draft(),
      'hasScript': true,
      'scriptParameters': parameters,
      'script': script,
    });
    expect(pending.hasScript, isTrue);
    expect(pending.scriptParameters.single.name, 'query');
    expect(pending.script!.revision, 2);
    expect(pending.script!.screen, 'main');
    expect(pending.script!.steps.single['text'], {'parameter': 'query'});
  });

  test('saved detail and drafts preserve the background screen', () {
    final backgroundScript = {...script, 'screen': 'background'};
    final skill = PhoneSkill.fromMap({...saved(), 'script': backgroundScript});
    final pending = PhoneSkillDraft.fromMap({...draft(), 'script': backgroundScript});
    expect(skill.script!.screen, 'background');
    expect(pending.script!.screen, 'background');
  });
}
