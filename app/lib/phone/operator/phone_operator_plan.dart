/// One model-produced NDJSON record. Screen text only occurs inside JSON string values.
sealed class PhoneOperatorCommand {
  const PhoneOperatorCommand();

  factory PhoneOperatorCommand.parse(Object? value) {
    final json = _object(value);
    if (json.containsKey('done')) {
      _fields(json, const {'done', 'evidence'});
      final lines = json['evidence'];
      if (json['done'] != true ||
          lines is! List ||
          lines.isEmpty ||
          !lines.every((line) => _nonBlank(line) && !(line as String).contains(RegExp(r'[\r\n]')))) {
        throw const FormatException('done requires original evidence lines');
      }
      return PhoneOperatorFinish(List<String>.unmodifiable(lines));
    }
    if (json.containsKey('handoff')) {
      _fields(json, const {'handoff'});
      if (!_nonBlank(json['handoff'])) throw const FormatException('handoff requires a reason');
      return PhoneOperatorHandoff(json['handoff'] as String);
    }
    final action = json['do'];
    final fields = _actionFields[action];
    if (action is! String || fields == null) throw const FormatException('unknown phone action');
    _fields(json, {...fields, 'do', 'expect', 'optional', 'timeout_ms'});
    if (json.containsKey('on')) _selector(json['on']);
    if (json.containsKey('expect')) _condition(json['expect']);
    if (json.containsKey('optional') && json['optional'] is! bool) throw const FormatException('invalid optional');
    if (json.containsKey('timeout_ms') && !_integer(json['timeout_ms'], min: 0)) {
      throw const FormatException('invalid timeout_ms');
    }
    switch (action) {
      case 'open':
        if (json.containsKey('app') == json.containsKey('url') || !_nonBlank(json['app'] ?? json['url'])) {
          throw const FormatException('open requires app or url');
        }
      case 'tap':
        if (!json.containsKey('on') || (json.containsKey('long') && json['long'] is! bool)) {
          throw const FormatException('invalid tap');
        }
      case 'type':
        if (json['text'] is! String || (json.containsKey('submit') && json['submit'] is! bool)) {
          throw const FormatException('invalid type');
        }
      case 'scroll':
        if (!const {'up', 'down', 'left', 'right'}.contains(json['dir'])) throw const FormatException('invalid dir');
      case 'key':
        if (!const {'back', 'home', 'recents', 'notifications'}.contains(json['key'])) {
          throw const FormatException('invalid key');
        }
      case 'wait':
        _condition(json['until']);
      case 'collect':
        if (!json.containsKey('on') ||
            (json.containsKey('max_pages') && !_integer(json['max_pages'], min: 1, max: 30))) {
          throw const FormatException('invalid collect');
        }
    }
    return PhoneOperatorStep._(action, Map.unmodifiable(json));
  }
}

final class PhoneOperatorStep extends PhoneOperatorCommand {
  const PhoneOperatorStep._(this.action, this.json);
  final String action;
  final Map<String, Object?> json;
}

final class PhoneOperatorFinish extends PhoneOperatorCommand {
  const PhoneOperatorFinish(this.evidence);
  final List<String> evidence;
}

final class PhoneOperatorHandoff extends PhoneOperatorCommand {
  const PhoneOperatorHandoff(this.reason);
  final String reason;
}

const _actionFields = <String, Set<String>>{
  'open': {'app', 'url'},
  'tap': {'on', 'long'},
  'type': {'on', 'text', 'submit'},
  'scroll': {'dir', 'on'},
  'key': {'key'},
  'wait': {'until'},
  'collect': {'on', 'max_pages'},
  'read': {},
};

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) throw const FormatException('expected a JSON object');
  return value;
}

void _fields(Map<String, Object?> value, Set<String> allowed) {
  if (!value.keys.every(allowed.contains)) throw const FormatException('unknown phone plan field');
}

bool _nonBlank(Object? value) => value is String && value.trim().isNotEmpty;
bool _integer(Object? value, {required int min, int? max}) =>
    value is int && value >= min && (max == null || value <= max);

// The native phone bridge JSON reader accepts nesting up to depth 64.
void _checkDepth(int depth) {
  if (depth > 64) throw const FormatException('phone plan nesting too deep');
}

final _screenId = RegExp(r'^[sb][0-9]+$');
const _literalFields = {'text', 'desc', 'view_id', 'role'};

void _selector(Object? value, [int depth = 1]) {
  _checkDepth(depth);
  final sel = _object(value);
  if (sel.containsKey('id') || sel.containsKey('screen')) {
    _fields(sel, const {'screen', 'id'});
    final screen = sel['screen'];
    if (screen is! String || !_screenId.hasMatch(screen) || !_integer(sel['id'], min: 1)) {
      throw const FormatException('invalid numbered selector');
    }
    return;
  }
  _fields(sel, const {..._literalFields, 'in', 'index'});
  final literals = sel.keys.where(_literalFields.contains);
  if (literals.isEmpty || !literals.every((key) => _nonBlank(sel[key]))) {
    throw const FormatException('expected literal selector');
  }
  if (sel.containsKey('index') && !_integer(sel['index'], min: 0)) throw const FormatException('invalid index');
  if (sel.containsKey('in')) _selector(sel['in'], depth + 1);
}

void _condition(Object? value, [int depth = 1]) {
  _checkDepth(depth);
  final condition = _object(value);
  if (condition.length != 1) throw const FormatException('expected one condition');
  final entry = condition.entries.first;
  switch (entry.key) {
    case 'exists':
    case 'gone':
      _selector(entry.value, depth + 1);
    case 'app':
      if (!_nonBlank(entry.value)) throw const FormatException('expected app package');
    case 'changed':
      if (entry.value != true) throw const FormatException('expected changed:true');
    case 'any':
    case 'all':
      final conditions = entry.value;
      if (conditions is! List || conditions.isEmpty) throw const FormatException('expected a condition list');
      for (final child in conditions) {
        _condition(child, depth + 2);
      }
    case 'text_equals':
      final equals = _object(entry.value);
      _fields(equals, const {'on', 'text'});
      if (equals['text'] is! String) throw const FormatException('expected comparison text');
      _selector(equals['on'], depth + 2);
    default:
      throw const FormatException('unknown phone condition');
  }
}
