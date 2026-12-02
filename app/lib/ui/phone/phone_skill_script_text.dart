import '../../l10n/l10n.dart';

/// Plain words for one step of a learned script (runtime plan format, see
/// docs/design/phone-runtime.md), for people reading it. Never parsed back.
class ScriptStepText {
  const ScriptStepText(this.l10n, {this.appLabels = const {}});

  final L10n l10n;

  /// Installed app names by package; a package without one is shown as is.
  final Map<String, String> appLabels;

  /// The step itself, and what it waits to see afterwards (null when nothing).
  (String, String?) describe(Map<Object?, Object?> step) {
    final optional = step['optional'] == true ? l10n.phoneSkillStepOptional : '';
    final expect = step['expect'];
    return ('${_action(step)}$optional', expect is Map ? l10n.phoneSkillStepExpect(condition(expect)) : null);
  }

  String _action(Map<Object?, Object?> step) {
    final on = step['on'];
    switch (step['do']) {
      case 'open':
        return l10n.phoneSkillStepOpen(_app(step['app']) ?? _value(step['url']));
      case 'tap':
        final shown = target(on);
        return step['long'] == true ? l10n.phoneSkillStepLongPress(shown) : l10n.phoneSkillStepTap(shown);
      case 'type':
        final text = _value(step['text']);
        final typed = on is Map ? l10n.phoneSkillStepType(target(on), text) : l10n.phoneSkillStepTypeFocused(text);
        return step['submit'] == true ? '$typed${l10n.phoneSkillStepSubmit}' : typed;
      case 'scroll':
        final dir = _direction(step['dir']);
        return on is Map ? l10n.phoneSkillStepScrollIn(target(on), dir) : l10n.phoneSkillStepScroll(dir);
      case 'key':
        return l10n.phoneSkillStepKey(_key(step['key']));
      case 'wait':
        final until = step['until'];
        return l10n.phoneSkillStepWait(until is Map ? condition(until) : l10n.phoneSkillConditionChanged);
      case 'collect':
        // A blank stop text is no stop text; the page cap always applies.
        final until = switch (step['until']) {
          final String text when text.trim().isEmpty => null,
          final value => value,
        };
        final collect = until == null
            ? l10n.phoneSkillStepCollect(target(on))
            : l10n.phoneSkillStepCollectUntil(target(on), _value(until));
        final pages = step['max_pages'];
        return pages is int ? '$collect${l10n.phoneSkillStepPageCap(pages)}' : collect;
      case 'read':
        return l10n.phoneSkillStepRead;
      default:
        return '${step['do']}';
    }
  }

  String condition(Map<Object?, Object?> raw) {
    if (raw['exists'] case final Map on) return l10n.phoneSkillConditionExists(target(on));
    if (raw['gone'] case final Map on) return l10n.phoneSkillConditionGone(target(on));
    if (raw.containsKey('app')) return l10n.phoneSkillConditionApp(_app(raw['app']) ?? _value(raw['app']));
    if (raw['changed'] == true) return l10n.phoneSkillConditionChanged;
    if (raw['text_equals'] case final Map equals) {
      return l10n.phoneSkillConditionTextEquals(target(equals['on']), _value(equals['text']));
    }
    if (raw['any'] case final List any) return any.whereType<Map>().map(_part).join(l10n.phoneSkillConditionOr);
    if (raw['all'] case final List all) return all.whereType<Map>().map(_part).join(l10n.phoneSkillConditionAnd);
    return '$raw';
  }

  /// A nested any/all inside another one, grouped so "A and (B or C)" keeps its meaning.
  String _part(Map<Object?, Object?> raw) {
    final text = condition(raw);
    final group = raw['any'] ?? raw['all'];
    return group is List && group.length > 1 ? l10n.phoneSkillConditionGroup(text) : text;
  }

  String target(Object? raw) {
    if (raw is! Map) return l10n.phoneSkillTargetFocused;
    final label = raw['text'] ?? raw['desc'];
    final role = _role(raw['role']);
    var shown = label != null ? _value(label) : role ?? l10n.phoneSkillTargetAny;
    if (raw['index'] case final int index) shown = l10n.phoneSkillTargetIndex(shown, index + 1);
    if (raw['in'] case final Map within) shown = l10n.phoneSkillTargetWithin(shown, target(within));
    return shown;
  }

  /// A literal in quotes, or a parameter slot as 〔name〕.
  String _value(Object? raw) => switch (raw) {
    {'parameter': final String name} => '〔$name〕',
    final String text => l10n.phoneSkillQuoted(text),
    _ => l10n.phoneSkillQuoted('$raw'),
  };

  String? _app(Object? raw) => raw is String ? appLabels[raw] ?? raw : null;

  String? _role(Object? raw) => switch (raw) {
    null => null,
    'button' => l10n.phoneSkillRoleButton,
    'input' => l10n.phoneSkillRoleInput,
    'list' => l10n.phoneSkillRoleList,
    'tab' => l10n.phoneSkillRoleTab,
    'switch' => l10n.phoneSkillRoleSwitch,
    'checkbox' => l10n.phoneSkillRoleCheckbox,
    'image' => l10n.phoneSkillRoleImage,
    'link' => l10n.phoneSkillRoleLink,
    _ => '$raw',
  };

  String _direction(Object? raw) => switch (raw) {
    'up' => l10n.phoneSkillDirUp,
    'left' => l10n.phoneSkillDirLeft,
    'right' => l10n.phoneSkillDirRight,
    _ => l10n.phoneSkillDirDown,
  };

  String _key(Object? raw) => switch (raw) {
    'back' => l10n.phoneSkillKeyBack,
    'home' => l10n.phoneSkillKeyHome,
    'enter' => l10n.phoneSkillKeyEnter,
    _ => '$raw',
  };
}
