/// One validated record from a phone model response.
sealed class PhoneOperatorCommand {
  const PhoneOperatorCommand();

  factory PhoneOperatorCommand.parse(Object? value, {bool? background}) =>
      PhoneOperatorPlanReader(background: background).read(value);
}

final class PhoneOperatorStep extends PhoneOperatorCommand {
  const PhoneOperatorStep._(this.action, this.json);
  static bool isAction(Object? name) => _actionFields.containsKey(name);
  final String action;
  final Map<String, Object?> json;
}

final class PhoneOperatorFinish extends PhoneOperatorCommand {
  const PhoneOperatorFinish(this.evidence, {this.ignoreRowNumber = false});
  final List<String> evidence;
  final bool ignoreRowNumber;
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
  'collect': {'on', 'max_pages', 'until'},
  'read': {},
};

// Kotlin Char.isWhitespace includes Java's space separators and file/group/record/unit separators.
final _nonWhitespace = RegExp(r'[^\u0009-\u000d\u001c-\u0020\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]');
final _screenId = RegExp(r'^[sb][1-9][0-9]*$');
const _maxInt32 = 0x7fffffff;

/// One per response. The limits and UTF-16 counts follow PhonePlanParser at the native boundary.
final class PhoneOperatorPlanReader {
  // An omitted screen is main; only an explicitly supplied native screen name consumes text.
  PhoneOperatorPlanReader({bool? background})
    : background = background ?? false,
      _textChars = background == null ? 0 : (background ? 'background' : 'main').length;

  static const maxTextChars = 65536;
  final bool background;
  int _textChars;
  int _conditions = 0;
  int _steps = 0;

  PhoneOperatorCommand read(Object? value) {
    final json = _object(value);
    if (json.containsKey('done')) {
      final field = json.containsKey('evidence_rows') ? 'evidence_rows' : 'evidence';
      _fields(json, {'done', field});
      final lines = json[field];
      if (json['done'] != true || lines is! List || lines.isEmpty) throw const FormatException('invalid completion');
      final evidence = [for (final line in lines) _string(line, maxTextChars)];
      if (evidence.any((line) => line.contains(RegExp(r'[\r\n]')))) {
        throw const FormatException('expected evidence lines');
      }
      return PhoneOperatorFinish(List.unmodifiable(evidence), ignoreRowNumber: field == 'evidence_rows');
    }
    if (json.containsKey('handoff')) {
      _fields(json, const {'handoff'});
      return PhoneOperatorHandoff(_string(json['handoff'], maxTextChars));
    }
    if (++_steps > 30) throw const FormatException('too many steps in one phone plan');
    final action = _string(json['do'], 16);
    final fields = _actionFields[action];
    if (fields == null) throw const FormatException('unknown phone action');
    _fields(json, {...fields, 'do', 'expect', 'optional', 'timeout_ms'});
    if (json.containsKey('on')) _selector(json['on']);
    if (json.containsKey('expect')) _condition(json['expect']);
    if (json.containsKey('optional') && json['optional'] is! bool) throw const FormatException('invalid optional');
    if (json.containsKey('timeout_ms')) _integer(json['timeout_ms'], 1, 60000);
    switch (action) {
      case 'open':
        if (json.containsKey('app') == json.containsKey('url')) throw const FormatException('expected one open target');
        if (json.containsKey('app')) {
          _string(json['app'], 512);
        } else {
          _string(json['url'], 2048);
        }
      case 'tap':
        if (!json.containsKey('on') || json.containsKey('long') && json['long'] is! bool) {
          throw const FormatException('invalid tap');
        }
      case 'type':
        final text = _string(json['text'], background ? 500 : 2000, empty: true);
        if (background && text.contains('\u0000') || json.containsKey('submit') && json['submit'] is! bool) {
          throw const FormatException('invalid type');
        }
      case 'scroll':
        if (!const {'up', 'down', 'left', 'right'}.contains(_string(json['dir'], 8))) {
          throw const FormatException('invalid direction');
        }
      case 'key':
        if (!const {'back', 'home', 'recents', 'notifications'}.contains(_string(json['key'], 16))) {
          throw const FormatException('invalid key');
        }
      case 'wait':
        _condition(json['until']);
      case 'collect':
        if (!json.containsKey('on')) throw const FormatException('collect requires a list');
        if (json.containsKey('max_pages')) _integer(json['max_pages'], 1, 30);
        if (json.containsKey('until')) _string(json['until'], 2000, empty: true);
    }
    return PhoneOperatorStep._(action, Map.unmodifiable(json));
  }

  String _string(Object? value, int max, {bool empty = false}) {
    if (value is! String || value.length > max || !empty && !_nonWhitespace.hasMatch(value)) {
      throw const FormatException('invalid phone plan string');
    }
    if (value.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) {
      throw const FormatException('unpaired surrogate in phone plan');
    }
    _textChars += value.length;
    if (_textChars > maxTextChars) throw const FormatException('too much phone plan text');
    return value;
  }

  void _selector(Object? value, [int depth = 1]) {
    if (depth > 8) throw const FormatException('selector nested too deeply');
    final sel = _object(value);
    if (sel.containsKey('id') || sel.containsKey('screen')) {
      _fields(sel, const {'screen', 'id'});
      final screen = _string(sel['screen'], 64);
      if (!_screenId.hasMatch(screen) || !screen.startsWith(background ? 'b' : 's')) {
        throw const FormatException('invalid selector screen');
      }
      _integer(sel['id'], 1, _maxInt32);
      return;
    }
    const literals = {'text', 'desc', 'view_id', 'role'};
    _fields(sel, const {...literals, 'in', 'index'});
    if (!literals.any(sel.containsKey)) throw const FormatException('expected a literal selector');
    for (final field in literals) {
      if (sel.containsKey(field)) _string(sel[field], field == 'role' ? 64 : 300);
    }
    if (sel.containsKey('index')) _integer(sel['index'], 0, _maxInt32);
    if (sel.containsKey('in')) _selector(sel['in'], depth + 1);
  }

  void _condition(Object? value, [int depth = 1]) {
    if (depth > 8 || ++_conditions > 256) throw const FormatException('phone condition limit exceeded');
    final condition = _object(value);
    if (condition.length != 1) throw const FormatException('expected one condition');
    final entry = condition.entries.single;
    switch (entry.key) {
      case 'exists':
      case 'gone':
        _selector(entry.value);
      case 'app':
        _string(entry.value, 512);
      case 'changed':
        if (entry.value != true) throw const FormatException('expected changed:true');
      case 'any':
      case 'all':
        final children = entry.value;
        if (children is! List || children.isEmpty || children.length > 30) {
          throw const FormatException('invalid condition list');
        }
        for (final child in children) {
          _condition(child, depth + 1);
        }
      case 'text_equals':
        final equals = _object(entry.value);
        _fields(equals, const {'on', 'text'});
        _selector(equals['on']);
        _string(equals['text'], 2000, empty: true);
      default:
        throw const FormatException('unknown phone condition');
    }
  }
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) throw const FormatException('expected a JSON object');
  return value;
}

void _fields(Map<String, Object?> value, Set<String> allowed) {
  if (!value.keys.every(allowed.contains)) throw const FormatException('unknown phone plan field');
}

void _integer(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) throw const FormatException('invalid phone plan integer');
}
