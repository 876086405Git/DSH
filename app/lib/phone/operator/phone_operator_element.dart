import 'dart:convert';

class PhoneOperatorElement {
  static final row = RegExp(r'^(?:(列表) |(\+\s*)?(⚠\s*)?)\[(\d+)\](?: (.*))?$');
  static final joined = RegExp(r' {3}(?=[+⚠]*\[\d+\])');
  static const _quotedOcr = r'("(?:[^"\\\x00-\x1f]|\\.)*")';
  static final ocrRow = RegExp(r'^\[(\d+)\] 文字区域 ' + _quotedOcr + r'(?: ⚠)?$');
  static final visualLine = RegExp(r'^V\d+ ' + _quotedOcr + r'(?= |$)');
  static final _input = RegExp(r'^输入框(?:\([^)]*\))?(?: |$)');
  static final _quotedString = RegExp(r'^"(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*"');
  static final _coordinates = RegExp(r' @-?\d+,-?\d+$');
  static final _labelBoundary = RegExp(r' = | · | @-?\d+,-?\d+$');
  static const roles = {
    'button': '按钮',
    'text': '文本',
    'input': '输入框',
    'list': '列表',
    'tab': '标签',
    'heading': '标题',
    'image': '图片',
    'switch': '开关',
    'checkbox': '勾选框',
    'radio': '单选',
    'slider': '滑块',
    'link': '链接',
    'combobox': '下拉框',
  };
  static const _states = {'空', '已聚焦', '已选', '已勾选', '不可用', '开', '关', '✓', '可上滑', '可下滑', '可上下滑', '可左滑', '可右滑', '可左右滑'};

  static const _backgroundStates = {..._states, '可滚动', '未勾选', '密码·不可代填'};
  // ScreenFormat.LABEL_CAP and BackgroundTree.LINE_CAP are both UTF-16 units.
  static const nativeLabelCap = 60;
  // l10n:keep BackgroundTree.redact masks a card or an ID after capping its label
  static final _backgroundMask = RegExp(r'«(?:银行卡|身份证) \*{4}[0-9]{3}[0-9Xx]»');

  // Native text does not report layout-dependent glyphs (for example, a soft hyphen at a line break).
  static final _evidenceText = RegExp(
    r'[^\s\p{Control}\p{Default_Ignorable_Code_Point}]',
    unicode: true,
  );

  static bool hasEvidenceText(String text) => _evidenceText.hasMatch(text);

  static bool mayBeClipped(String field, {required bool background}) {
    if (!field.endsWith('…')) return false;
    // A cut before the low surrogate yields one fewer unit. BackgroundTree may
    // subsequently replace a card number inside that prefix with a shorter mask.
    return field.length == nativeLabelCap ||
        field.length == nativeLabelCap - 1 ||
        (background && _backgroundMask.hasMatch(field));
  }

  // In an unmarked main-screen row a role-like prefix and a following state can
  // both be part of the app label. Check either reading at the actual cut point.
  static bool _clippedLegacyLabel(String text) {
    for (final length in [nativeLabelCap - 1, nativeLabelCap]) {
      if (text.length == length && text.endsWith('…')) return true;
      if (text.length > length && text.startsWith('… · ', length - 1)) return true;
    }
    return false;
  }

  static final _legacyInputEnd = RegExp(r'"(?: (?:已聚焦(?: · 不可用)?|不可用))?$');

  // In a roleless action stateDesc has at most 10 UTF-16 units. Check only
  // label boundaries the old producer can print, including its optional states.
  static final _legacyActionState = RegExp(r'^(?:已勾选 · )?(?:已选 · )?.{1,10}(?: · 不可用)?$');

  static String? _legacyActionLabel(String raw) {
    // Longer suffixes cannot be the formatter's optional checked/selected,
    // stateDesc and disabled fields. Never scan arbitrary app text as a state.
    final maxTail = 10 + '已勾选 · 已选 ·  · 不可用'.length;
    for (var i = 0; i <= nativeLabelCap && i < raw.length; i++) {
      if (raw.length - i - 3 > maxTail || !raw.startsWith(' · ', i)) continue;
      if (_legacyActionState.hasMatch(raw.substring(i + 3))) return raw.substring(0, i);
    }
    return null;
  }

  static final _legacyInputStates = RegExp(r'(?:^· | · )(?:空(?: · 已聚焦)?(?: · 不可用)?|已聚焦(?: · 不可用)?|不可用)$');

  static String? _legacyInputEvidence(String raw, String? fragment) {
    const inputRole = '输入框';
    const inputPrefix = '$inputRole ';
    final readings = <(String, String)>[];
    if (raw == inputRole || raw.startsWith(inputPrefix)) {
      final maxLength = nativeLabelCap * 2 + ' "" 已聚焦 · 不可用'.length;
      if (raw.length > inputPrefix.length + maxLength) return null;
      final body = raw == inputRole ? '' : raw.substring(inputPrefix.length);
      // A no-value input prints its name followed by zero or more native states.
      // The earliest feasible suffix gives the shortest possible actual name.
      final states = _legacyInputStates.firstMatch(body);
      final name = body.substring(0, states?.start ?? body.length);
      if (name.length <= nativeLabelCap) readings.add((name, ''));

      // Only the bare input role can carry a value. Its legacy quotes were
      // unescaped, so every opening the native cap permits must be considered.
      final end = _legacyInputEnd.firstMatch(body)?.start;
      if (end != null) {
        for (var opening = 0; opening < end && opening <= nativeLabelCap + 1; opening++) {
          if (body[opening] != '"' || opening > 0 && body[opening - 1] != ' ' || opening == 1) continue;
          final length = end - opening - 1;
          if (length <= 0 || length > nativeLabelCap || body[opening + 1] == ' ' || body[end - 1] == ' ') continue;
          final label = body.substring(0, opening == 0 ? 0 : opening - 1);
          readings.add((label, body.substring(opening + 1, end)));
        }
      }
    } else if (raw.contains('，不可代填)')) {
      // The parenthesized native password and secret roles never expose a value.
      return null;
    }

    // A child can supply a role-looking label to an action with no role.
    final actionLabel = _legacyActionLabel(raw);
    if (actionLabel != null) {
      readings.add((actionLabel, ''));
    } else if (raw.length <= nativeLabelCap) {
      readings.add((raw, ''));
    }
    if (readings.isEmpty ||
        readings.any((pair) => mayBeClipped(pair.$1, background: false) || mayBeClipped(pair.$2, background: false))) {
      return null;
    }
    bool common(String part) => readings.every((pair) => pair.$1.contains(part) || pair.$2.contains(part));
    if (fragment != null) return common(fragment) ? fragment : '';
    // For an exact source row, one visible character in every reading suffices.
    for (final field in [readings.first.$1, readings.first.$2]) {
      for (final rune in field.runes) {
        final part = String.fromCharCode(rune);
        if (hasEvidenceText(part) && common(part)) return part;
      }
    }
    return '';
  }

  PhoneOperatorElement(this.id, this.role, this.label, this.value, this.focused, this.risky);
  final int id;
  final String role, label;
  final String? value;
  final bool focused, risky;

  static final _legacyCoordinates = RegExp(r' @(?:-?\d+,-?\d+|\[-?\d+,-?\d+(?:,-?\d+,-?\d+)?\])$');

  /// Only the label and input value are visible evidence. OCR coordinates and
  /// native row decorations stay in the source row we return to the caller.
  static List<String>? visibleFields(
    String source, {
    required bool background,
    required bool quoted,
    String? fragment,
    List<(String, String)>? quotedFields,
  }) {
    final line = source.trim();
    final region = ocrRow.firstMatch(line);
    final ocr = region ?? visualLine.firstMatch(line);
    if (ocr != null) {
      try {
        final token = ocr[region == null ? 1 : 2]!;
        final label = jsonDecode(token) as String;
        if (region != null && mayBeClipped(label, background: false)) return null;
        quotedFields?.add((token, label));
        return [label];
      } on FormatException {
        return null;
      }
    }
    final fields = <String>[];
    for (final part in background ? [line] : line.split(joined)) {
      final content = quoted ? part : part.replaceFirst(_legacyCoordinates, '');
      final element = parse(content, background, quoted: quoted, quotedFields: background ? null : quotedFields);
      if (element == null) continue;
      var label = element.label;
      if (mayBeClipped(label, background: background)) return null;
      if (!background && !quoted) {
        // Legacy ScreenFormat did not escape its label/state separator.
        // The clipped label may precede a short, app-provided state description.
        final rawLabel = row.firstMatch(content)?[5] ?? '';
        if (_clippedLegacyLabel(label) || _clippedLegacyLabel(rawLabel)) return null;
        if (element.role == '输入框') {
          final confirmed = _legacyInputEvidence(rawLabel, fragment);
          if (confirmed == null) return null;
          if (confirmed.isNotEmpty) fields.add(confirmed);
          continue;
        }
        if (label.startsWith('· ')) label = '';
        final separator = label.indexOf(' · ');
        if (separator >= 0) label = label.substring(0, separator);
      }
      if (label.isNotEmpty) fields.add(label);
      if (element.value case final value? when value.isNotEmpty) {
        if (mayBeClipped(value, background: background)) return null;
        fields.add(value);
      }
    }
    return fields;
  }

  static PhoneOperatorElement? parse(
    String part,
    bool background, {
    bool quoted = false,
    List<(String, String)>? quotedFields,
  }) {
    final m = row.firstMatch(part);
    if (m == null) return null;
    final id = int.parse(m[4]!);
    var body = m[5] ?? '';
    var role = '';
    if (m[1] != null) {
      role = '列表';
    } else if (_input.firstMatch(body) case final match?) {
      role = '输入框';
      body = body.substring(match.end);
      if (!quoted) body = body.trimLeft();
    } else {
      final first = body.split(' ').first.split('（').first;
      if (roles.values.contains(first)) {
        role = first;
        body = body.substring(first.length);
        // The marked producer inserts one ASCII separator. Other leading characters
        // can belong to an uncleaned idTail fallback, including a BOM in an input name.
        if (quoted) {
          if (body.startsWith(' ')) body = body.substring(1);
        } else {
          body = body.trimLeft();
        }
      }
    }
    if (quoted) return _parseQuoted(id, role, body, m[3] != null, quotedFields);
    final states = <String>[];
    if (background) {
      final suffix = RegExp(r'（([^（）]*)）$').firstMatch(body);
      if (suffix != null && suffix[1]!.split('，').every(_backgroundStates.contains)) {
        states.addAll(suffix[1]!.split('，'));
        body = body.substring(0, suffix.start);
      }
    } else {
      final parts = (body.startsWith('· ') ? ' $body' : body).split(' · ');
      while (parts.length > 1 && _states.contains(parts.last)) {
        states.add(parts.removeLast());
      }
      if (parts.length == 1 && role == '列表' && parts.single.startsWith('可') && _states.contains(parts.single)) {
        states.add(parts.removeLast());
      }
      body = parts.join(' · ');
    }
    String? value;
    if (role == '输入框') {
      // ScreenFormat does not escape quotes in its display of a field's value.
      final content = RegExp(r'^(?:(.*?) )?"([^"]*)"(?: ((?:已聚焦|不可用)(?: · (?:已聚焦|不可用))*))?$').firstMatch(body);
      if (content != null && !(content[1] ?? '').contains('"')) {
        body = content[1] ?? '';
        value = content[2];
        if (content[3] != null) states.addAll(content[3]!.split(' · '));
      } else if (states.contains('空')) {
        value = '';
      }
    }
    if (role.isNotEmpty && body == '(无文字)') body = '';
    return PhoneOperatorElement(id, role, body, value, states.contains('已聚焦'), m[3] != null);
  }

  static PhoneOperatorElement? _parseQuoted(
    int id,
    String role,
    String body,
    bool risky,
    List<(String, String)>? quotedFields,
  ) {
    try {
      String label;
      String? labelToken, valueToken;
      var tail = body;
      if (tail.startsWith('"')) {
        final match = _quotedString.firstMatch(tail);
        if (match == null) return null;
        labelToken = match[0]!;
        label = jsonDecode(labelToken) as String;
        tail = tail.substring(match.end);
      } else {
        final end = _labelBoundary.firstMatch(tail)?.start ?? tail.length;
        label = tail.substring(0, end);
        if (label.isEmpty) return null;
        tail = tail.substring(end);
      }
      String? value;
      if (tail.startsWith(' = ')) {
        if (role != '输入框') return null;
        tail = tail.substring(3);
        final match = _quotedString.firstMatch(tail);
        if (match == null) return null;
        valueToken = match[0]!;
        value = jsonDecode(valueToken) as String;
        tail = tail.substring(match.end);
      }
      final states = <String>[];
      if (tail.startsWith(' · ')) {
        // A state description may itself be "@1,2". Split the state delimiter
        // before removing the producer's optional final detail coordinates.
        states.addAll(tail.substring(3).split(' · '));
        final coordinates = _coordinates.firstMatch(states.last);
        if (coordinates != null) states[states.length - 1] = states.last.substring(0, coordinates.start);
        if (states.any((state) => state.isEmpty)) return null;
      } else if (tail.isNotEmpty) {
        final coordinates = _coordinates.firstMatch(tail);
        if (coordinates == null || coordinates.start != 0) return null;
      }
      if (labelToken != null) quotedFields?.add((labelToken, label));
      if (valueToken != null && value != null) quotedFields?.add((valueToken, value));
      if (role == '输入框' && value == null && states.contains('空')) value = '';
      return PhoneOperatorElement(id, role, label, value, role == '输入框' && states.contains('已聚焦'), risky);
    } on FormatException {
      return null;
    }
  }
}
