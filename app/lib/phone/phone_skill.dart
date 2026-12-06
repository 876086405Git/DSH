// Values exchanged by skills.* and the two skill events on dsh/phone/events.
typedef SkillWireMap = Map<Object?, Object?>;

T _field<T>(SkillWireMap map, String key) {
  final value = map[key];
  if (value is T) return value;
  throw FormatException('Invalid skill field: $key');
}

List<T> _items<T>(SkillWireMap map, String key, T Function(Object?) parse) =>
    List.unmodifiable(_field<List<Object?>>(map, key).map(parse));

T _enum<T extends Enum>(SkillWireMap map, String key, List<T> values) {
  final name = _field<String>(map, key);
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Invalid skill field: $key');
}

enum PhoneSkillState { trial, active, suspended }

enum PhoneSkillSuspensionReason { manual, misses }

enum PhoneSkillSource { learned, written }

enum PhoneSkillDraftKind { newSkill, update }

enum PhoneSkillOutcome { ok, miss, unscored }

enum PhoneSkillChange { promoted, suspended }

enum PhoneSkillDiffOperation { added, removed, unchanged }

class PhoneSkillOrigin {
  const PhoneSkillOrigin(this.sessionId, this.taskId);
  final String sessionId;
  final int taskId;

  factory PhoneSkillOrigin.fromMap(SkillWireMap map) =>
      PhoneSkillOrigin(_field(map, 'sessionId'), _field(map, 'taskId'));
}

class PhoneSkillSections {
  const PhoneSkillSections({
    required this.entry,
    required this.steps,
    required this.pitfalls,
    required this.success,
    required this.handoff,
  });
  final String entry, steps, pitfalls, success, handoff;

  factory PhoneSkillSections.fromMap(SkillWireMap map) => PhoneSkillSections(
    entry: _field(map, 'entry'),
    steps: _field(map, 'steps'),
    pitfalls: _field(map, 'pitfalls'),
    success: _field(map, 'success'),
    handoff: _field(map, 'handoff'),
  );

  Map<String, String> toMap() => {
    'entry': entry,
    'steps': steps,
    'pitfalls': pitfalls,
    'success': success,
    'handoff': handoff,
  };
}

/// The normalized content native would save, without persisting or running it.
class PhoneSkillImportPreview {
  PhoneSkillImportPreview.fromMap(SkillWireMap map)
    : name = _field(map, 'name'),
      display = _field(map, 'display'),
      description = _field(map, 'description'),
      whenToUse = _field(map, 'whenToUse'),
      apps = _items(map, 'apps', (v) => v as String),
      sections = PhoneSkillSections.fromMap(_field(map, 'sections'));

  final String name, display, description, whenToUse;
  final List<String> apps;
  final PhoneSkillSections sections;
}

class PhoneSkillScriptParameter {
  PhoneSkillScriptParameter.fromMap(SkillWireMap map) : name = _field(map, 'name'), label = _field(map, 'label');
  final String name, label;
}

class PhoneSkillScriptApp {
  PhoneSkillScriptApp.fromMap(SkillWireMap map)
    : packageName = _field(map, 'package'),
      version = map['version'] as int?,
      signature = map['signature'] as String?;
  final String packageName;
  final int? version;
  final String? signature;
}

/// Saved plan data for detail views. Parsing it does not execute or bind its parameters.
class PhoneSkillScript {
  PhoneSkillScript.fromMap(SkillWireMap map)
    : version = _field(map, 'version'),
      revision = _field(map, 'revision'),
      screen = map['screen'] as String? ?? 'main',
      parameters = _items(map, 'parameters', (v) => PhoneSkillScriptParameter.fromMap(v as SkillWireMap)),
      steps = _items(map, 'steps', (v) => Map<Object?, Object?>.unmodifiable(v as SkillWireMap)),
      apps = _items(map, 'apps', (v) => PhoneSkillScriptApp.fromMap(v as SkillWireMap));
  final int version, revision;
  final String screen;
  final List<PhoneSkillScriptParameter> parameters;
  final List<SkillWireMap> steps;
  final List<PhoneSkillScriptApp> apps;

  /// Carry the actions leading up to the last use. Other parameters may be renamed in another view.
  Map<String, Object?> renameTarget(PhoneSkillScriptParameter parameter) {
    bool uses(Object? value) => switch (value) {
      Map() => value['parameter'] == parameter.name || value.values.any(uses),
      List() => value.any(uses),
      _ => false,
    };
    final last = steps.lastIndexWhere(uses);
    return {
      'label': parameter.label,
      'screen': screen,
      'apps': [for (final app in apps) app.packageName],
      'steps': [
        ...steps.take(last < 0 ? 0 : last),
        if (last >= 0) Map.of(steps[last])..removeWhere((key, value) => key == 'expect' && !uses(value)),
      ],
    };
  }
}

class PhoneSkill {
  PhoneSkill.fromMap(SkillWireMap map)
    : name = _field(map, 'name'),
      display = _field(map, 'display'),
      description = _field(map, 'description'),
      whenToUse = _field(map, 'whenToUse'),
      apps = _items(map, 'apps', (v) => v as String),
      source = _enum(map, 'source', PhoneSkillSource.values),
      state = _enum(map, 'state', PhoneSkillState.values),
      suspensionReason = map['suspensionReason'] == null
          ? null
          : _enum(map, 'suspensionReason', PhoneSkillSuspensionReason.values),
      uses = _field(map, 'uses'),
      updatedAt = _field(map, 'updatedAt'),
      recent = _items(
        map,
        'recent',
        (v) => switch (v) {
          'ok' => PhoneSkillOutcome.ok,
          'miss' => PhoneSkillOutcome.miss,
          'void' => PhoneSkillOutcome.unscored,
          _ => throw const FormatException('Invalid skill outcome'),
        },
      ),
      learnedFrom = map['learnedFrom'] == null ? null : PhoneSkillOrigin.fromMap(_field(map, 'learnedFrom')),
      hasScript = map['hasScript'] as bool? ?? false,
      scriptParameters = map['scriptParameters'] == null
          ? const []
          : _items(map, 'scriptParameters', (v) => PhoneSkillScriptParameter.fromMap(v as SkillWireMap)),
      needsRelearn = map['needsRelearn'] as bool? ?? false,
      script = map['script'] == null ? null : PhoneSkillScript.fromMap(_field(map, 'script')),
      body = map['body'] as String?,
      sections = map['sections'] == null ? null : PhoneSkillSections.fromMap(_field(map, 'sections')),
      history = map['history'] == null ? const [] : _items(map, 'history', (v) => v as int);

  final String name, display, description, whenToUse;
  final List<String> apps;
  final PhoneSkillSource source;
  final PhoneSkillState state;
  final PhoneSkillSuspensionReason? suspensionReason;
  final int uses, updatedAt;
  final List<PhoneSkillOutcome> recent;
  final PhoneSkillOrigin? learnedFrom;
  final bool hasScript, needsRelearn;
  final List<PhoneSkillScriptParameter> scriptParameters;

  /// Present in the detail returned by skills.get and successful edits.
  final PhoneSkillScript? script;
  final String? body;
  final PhoneSkillSections? sections;
  final List<int> history;
}

class PhoneSkillDiffLine {
  PhoneSkillDiffLine.fromMap(SkillWireMap map)
    : text = _field(map, 'text'),
      operation = switch (map['op']) {
        '+' => PhoneSkillDiffOperation.added,
        '-' => PhoneSkillDiffOperation.removed,
        ' ' => PhoneSkillDiffOperation.unchanged,
        _ => throw const FormatException('Invalid skill diff operation'),
      };
  final PhoneSkillDiffOperation operation;
  final String text;
}

class PhoneSkillDraft {
  PhoneSkillDraft.fromMap(SkillWireMap map)
    : id = _field(map, 'id'),
      name = _field(map, 'name'),
      display = _field(map, 'display'),
      description = _field(map, 'description'),
      whenToUse = _field(map, 'whenToUse'),
      apps = _items(map, 'apps', (v) => v as String),
      sections = PhoneSkillSections.fromMap(_field(map, 'sections')),
      body = _field(map, 'body'),
      createdAt = _field(map, 'createdAt'),
      from = PhoneSkillOrigin.fromMap(_field(map, 'from')),
      kind = switch (map['kind']) {
        'new' => PhoneSkillDraftKind.newSkill,
        'update' => PhoneSkillDraftKind.update,
        _ => throw const FormatException('Invalid skill draft kind'),
      },
      target = map['target'] as String?,
      baseFingerprint = map['baseFingerprint'] as String?,
      hasScript = map['hasScript'] as bool? ?? false,
      scriptParameters = map['scriptParameters'] == null
          ? const []
          : _items(map, 'scriptParameters', (v) => PhoneSkillScriptParameter.fromMap(v as SkillWireMap)),
      script = map['script'] == null ? null : PhoneSkillScript.fromMap(_field(map, 'script')),
      diff = map['diff'] == null ? const [] : _items(map, 'diff', (v) => PhoneSkillDiffLine.fromMap(v as SkillWireMap));
  final String id, name, display, description, whenToUse, body;
  final List<String> apps;
  final PhoneSkillSections sections;
  final int createdAt;
  final PhoneSkillOrigin from;
  final PhoneSkillDraftKind kind;
  final String? target, baseFingerprint;
  final bool hasScript;
  final List<PhoneSkillScriptParameter> scriptParameters;
  final PhoneSkillScript? script;
  final List<PhoneSkillDiffLine> diff;
}

class PhoneLegacySkill {
  PhoneLegacySkill.fromMap(SkillWireMap map) : name = _field(map, 'name'), path = _field(map, 'path');
  final String name, path;
}

class PhoneSkillListing {
  PhoneSkillListing.fromMap(SkillWireMap map)
    : learn = _field(map, 'learn'),
      skills = _items(map, 'skills', (v) => PhoneSkill.fromMap(v as SkillWireMap)),
      drafts = _items(map, 'drafts', (v) => PhoneSkillDraft.fromMap(v as SkillWireMap)),
      legacy = _items(map, 'legacy', (v) => PhoneLegacySkill.fromMap(v as SkillWireMap)),
      archived = _items(map, 'archived', (v) => v as String);
  final bool learn;
  final List<PhoneSkill> skills;
  final List<PhoneSkillDraft> drafts;
  final List<PhoneLegacySkill> legacy;
  final List<String> archived;
}

sealed class PhoneSkillEvent {
  const PhoneSkillEvent();
}

final class PhoneSkillDraftEvent extends PhoneSkillEvent {
  PhoneSkillDraftEvent.fromMap(SkillWireMap map) : draft = PhoneSkillDraft.fromMap(_field(map, 'draft'));
  final PhoneSkillDraft draft;
}

final class PhoneSkillOutcomeEvent extends PhoneSkillEvent {
  PhoneSkillOutcomeEvent.fromMap(SkillWireMap map)
    : name = _field(map, 'name'),
      display = _field(map, 'display'),
      state = _enum(map, 'state', PhoneSkillState.values),
      change = _enum(map, 'change', PhoneSkillChange.values),
      from = PhoneSkillOrigin.fromMap(_field(map, 'from'));
  final String name, display;
  final PhoneSkillState state;
  final PhoneSkillChange change;
  final PhoneSkillOrigin from;
}

/// Domain failures are returned as {error, detail} by native. Transport failures use unavailable.
class PhoneSkillException implements Exception {
  const PhoneSkillException(this.code, this.detail, {this.acceptedFingerprint});
  final String code, detail;
  final String? acceptedFingerprint;
}
