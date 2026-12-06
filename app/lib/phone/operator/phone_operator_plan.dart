import 'dart:convert';

/// A generated field constraint, without any model-supplied field value.
final class PhoneOperatorTargetException extends FormatException {
  const PhoneOperatorTargetException(super.message);
}

/// One validated record from a phone model response.
sealed class PhoneOperatorCommand {
  const PhoneOperatorCommand({this.warnings = const []});

  /// Parser adjustments, separate from screen facts and action acknowledgements.
  final List<String> warnings;

  factory PhoneOperatorCommand.parse(Object? value, {bool? background}) =>
      PhoneOperatorPlanReader(background: background).read(value);
}

final class PhoneOperatorStep extends PhoneOperatorCommand {
  const PhoneOperatorStep._(this.action, this.json, {this.verificationOnly = false, super.warnings});
  static bool isAction(Object? name) => _actionFields.containsKey(name);
  final String action;
  final Map<String, Object?> json;
  // Invocation state supplied by the loop after an uncertain write, outside the model's JSON.
  final bool verificationOnly;

  PhoneOperatorStep forVerification() {
    if (action != 'read' && action != 'wait') throw StateError('verification requires an observation');
    return PhoneOperatorStep._(action, json, verificationOnly: true, warnings: warnings);
  }
}

final class PhoneOperatorFinish extends PhoneOperatorCommand {
  const PhoneOperatorFinish(this.evidence, {this.ignoreRowNumber = false, super.warnings});
  final List<String> evidence;
  final bool ignoreRowNumber;
}

final class PhoneOperatorHandoff extends PhoneOperatorCommand {
  const PhoneOperatorHandoff(this.reason, {super.warnings});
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
  late _PlanWarnings _warnings;

  PhoneOperatorCommand read(Object? value) {
    final object = _object(value);
    _warnings = _PlanWarnings();
    if (const ['do', 'done', 'handoff'].where(object.containsKey).length != 1) {
      throw const FormatException('expected one phone command');
    }
    if (object.containsKey('done')) {
      if (object.containsKey('evidence') && object.containsKey('evidence_rows')) {
        throw const FormatException('expected one completion evidence form');
      }
      final field = object.containsKey('evidence_rows') ? 'evidence_rows' : 'evidence';
      final json = _fields(object, {'done', field}, 'plan');
      final lines = json[field];
      if (json['done'] != true || lines is! List || lines.isEmpty) throw const FormatException('invalid completion');
      final evidence = [for (final line in lines) _string(line, maxTextChars)];
      if (evidence.any((line) => line.contains(RegExp(r'[\r\n]')))) {
        throw const FormatException('expected evidence lines');
      }
      return PhoneOperatorFinish(
        List.unmodifiable(evidence),
        ignoreRowNumber: field == 'evidence_rows',
        warnings: _warnings.messages(),
      );
    }
    if (object.containsKey('handoff')) {
      final json = _fields(object, const {'handoff'}, 'plan');
      return PhoneOperatorHandoff(_string(json['handoff'], maxTextChars), warnings: _warnings.messages());
    }
    if (++_steps > 30) throw const FormatException('too many steps in one phone plan');
    final path = 'plan.steps[${_steps - 1}]';
    final action = _string(object['do'], 16);
    final fields = _actionFields[action];
    if (fields == null) throw const FormatException('unknown phone action');
    final json = _fields(object, {...fields, 'do', 'expect', 'optional', 'timeout_ms'}, path);
    if (json.containsKey('on')) json['on'] = _selector(json['on'], '$path.on');
    if (json.containsKey('expect')) json['expect'] = _condition(json['expect'], '$path.expect');
    if (json.containsKey('optional') && json['optional'] is! bool) throw const FormatException('invalid optional');
    if (json.containsKey('timeout_ms')) {
      json['timeout_ms'] = _integer(json['timeout_ms'], 1, 60000, path, 'timeout_ms', clamp: true);
    }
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
        json['until'] = _condition(json['until'], '$path.until');
      case 'collect':
        if (!json.containsKey('on')) throw const FormatException('collect requires a list');
        if (json.containsKey('max_pages')) {
          json['max_pages'] = _integer(json['max_pages'], 1, 30, path, 'max_pages', clamp: true);
        }
        if (json.containsKey('until')) _string(json['until'], 2000, empty: true);
    }
    return PhoneOperatorStep._(action, Map<String, Object?>.unmodifiable(json), warnings: _warnings.messages());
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

  Map<String, Object?> _selector(Object? value, String path, [int depth = 1]) {
    if (depth > 8) throw const FormatException('selector nested too deeply');
    final object = _object(value);
    const literals = {'text', 'desc', 'view_id', 'role'};
    if (object.containsKey('id') || object.containsKey('screen')) {
      if (const {...literals, 'in', 'index'}.any(object.containsKey)) {
        throw const FormatException('mixed numbered and literal selector');
      }
      final sel = _fields(object, const {'screen', 'id'}, path);
      final screen = sel['screen'];
      final prefix = background ? 'b' : 's';
      if (screen is! String || screen.length > 64 || !_screenId.hasMatch(screen) || !screen.startsWith(prefix)) {
        throw PhoneOperatorTargetException(
          '$path.screen: expected $prefix followed by a positive integer (at most 64 characters)',
        );
      }
      _string(screen, 64);
      sel['id'] = _integer(sel['id'], 1, _maxInt32, path, 'id');
      return Map<String, Object?>.unmodifiable(sel);
    }
    final sel = _fields(object, const {...literals, 'in', 'index'}, path);
    if (!literals.any(sel.containsKey)) throw const FormatException('expected a literal selector');
    for (final field in literals) {
      if (sel.containsKey(field)) _string(sel[field], field == 'role' ? 64 : 300);
    }
    if (sel.containsKey('index')) sel['index'] = _integer(sel['index'], 0, _maxInt32, path, 'index');
    if (sel.containsKey('in')) sel['in'] = _selector(sel['in'], '$path.in', depth + 1);
    return Map<String, Object?>.unmodifiable(sel);
  }

  Map<String, Object?> _condition(Object? value, String path, [int depth = 1]) {
    if (depth > 8 || ++_conditions > 256) throw const FormatException('phone condition limit exceeded');
    final condition = _fields(_object(value), const {
      'exists',
      'gone',
      'app',
      'changed',
      'any',
      'all',
      'text_equals',
    }, path);
    if (condition.length != 1) throw const FormatException('expected one condition');
    final entry = condition.entries.single;
    switch (entry.key) {
      case 'exists':
      case 'gone':
        condition[entry.key] = _selector(entry.value, '$path.${entry.key}');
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
        condition[entry.key] = List<Map<String, Object?>>.unmodifiable([
          for (var i = 0; i < children.length; i++) _condition(children[i], '$path.${entry.key}[$i]', depth + 1),
        ]);
      case 'text_equals':
        final equals = _fields(_object(entry.value), const {'on', 'text'}, '$path.text_equals');
        equals['on'] = _selector(equals['on'], '$path.text_equals.on');
        _string(equals['text'], 2000, empty: true);
        condition[entry.key] = Map<String, Object?>.unmodifiable(equals);
      default:
        throw const FormatException('unknown phone condition');
    }
    return Map<String, Object?>.unmodifiable(condition);
  }

  Map<String, Object?> _fields(Map<String, Object?> value, Set<String> allowed, String path) {
    final ignored = value.keys.where((key) => !allowed.contains(key)).toList();
    if (ignored.isNotEmpty) {
      final adjustment = _warnings.at(path);
      adjustment.ignored += ignored.length;
      for (final key in ignored.take(6)) {
        final points = key.runes.take(65).toList();
        adjustment.names.add(points.length <= 64 ? key : '${String.fromCharCodes(points.take(63))}…');
      }
    }
    return {
      for (final entry in value.entries)
        if (allowed.contains(entry.key)) entry.key: entry.value,
    };
  }

  int _integer(Object? value, int min, int max, String path, String field, {bool clamp = false}) {
    if (value is! int) throw const FormatException('invalid phone plan integer');
    if (!clamp && (value < min || value > max)) {
      throw PhoneOperatorTargetException('$path.$field: integer outside $min..$max');
    }
    final normalized = value.clamp(min, max);
    if (normalized != value) {
      // l10n:keep parser adjustment for the calling model
      _warnings.at(path).numbers.add('$field 从 $value 调整为 $normalized（范围 $min..$max）');
    }
    return normalized;
  }
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) throw const FormatException('expected a JSON object');
  return value;
}

final class _PlanAdjustment {
  var ignored = 0;
  final names = <String>[];
  final numbers = <String>[];
  int get count => ignored + numbers.length;

  // l10n:keep parser adjustment for the calling model
  String get message => [
    if (ignored > 0)
      '已忽略 $ignored 个未知字段（${jsonEncode(names)}${ignored > names.length ? '，另有 ${ignored - names.length} 个' : ''}）',
    ...numbers,
  ].join('；');
}

final class _PlanWarnings {
  final _paths = <String, _PlanAdjustment>{};
  _PlanAdjustment at(String path) => _paths.putIfAbsent(path, _PlanAdjustment.new);

  List<String> messages() {
    final omitted = _paths.values.skip(12);
    // l10n:keep-begin parser adjustments for the calling model
    return List.unmodifiable([
      for (final entry in _paths.entries.take(12)) '${entry.key}：${entry.value.message}',
      if (_paths.length > 12)
        '另有 ${_paths.length - 12} 处路径的 ${omitted.fold(0, (sum, adjustment) => sum + adjustment.count)} 项调整，详情已省略。',
    ]);
    // l10n:keep-end
  }
}
