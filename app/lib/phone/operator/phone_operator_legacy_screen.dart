part of 'phone_operator_legacy.dart';

// l10n:keep-begin native ScreenFormat fields and model result reasons
// Only public, policy-filtered ScreenFormat/BackgroundTree rows are available here.
// ScreenFormat uses one delimiter throughout the header. BackgroundTree still uses spaced dots.
final _header = RegExp(r'^屏幕 ([sb]\d+)( · |·)(?:.*\2)?(?:横屏|竖屏)\2(?:键盘弹出|键盘收起|键盘状态未知)\2共 (\d+) 项(（歧义原文加引号）)?$');
final _headerStart = RegExp(r'^屏幕 [sb]\d+(?: · |·)');
final _backgroundHeaderTail = RegExp(r' · (?:横屏|竖屏) · (?:键盘弹出|键盘收起|键盘状态未知) · 共 \d+ 项(?:（歧义原文加引号）)?$');
final _bareCarriageReturn = RegExp(r'\r(?!\n)');
final _row = RegExp(r'^(?:(列表) |(\+\s*)?(⚠\s*)?)\[(\d+)\](?: (.*))?$');
final _joined = RegExp(r' {3}(?=[+⚠]*\[\d+\])');
final _delta = RegExp(r'^（(?:与 [sb]\d+ 相同，编号不变|(?:只列变化|变化摘要)：其余 \d+ 项与 [sb]\d+ 相同，编号不变)）$');
// LocalOcrVisual appends same-capture visual records after the counted native rows.
const _numberedOcr = '本机文字区域（方括号编号可用于 tap，仍走原坐标确认；V 行只读，文字不证明页面完整或目标可点击）：';
final _readOnlyOcr = RegExp(r'^本机文字区域（截图像素 \d+×\d+）：V 编号不是 tap 的原生 id；坐标仅供 tap_xy，仍须原有确认。文字不证明完整、安全或可点击。$');
const _quotedOcr = r'("(?:[^"\\\x00-\x1f]|\\.)*")';
final _ocrRow = RegExp(r'^\[(\d+)\] 文字区域 ' + _quotedOcr + r'(?: ⚠)?$');
final _ocrVisualLine = RegExp(r'^V\d+ ' + _quotedOcr + r'(?= |$)');
final _input = RegExp(r'^输入框(?:\([^)]*\))?(?: |$)');
final _quotedString = RegExp(r'^"(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*"');
final _coordinates = RegExp(r' @-?\d+,-?\d+$');
final _labelBoundary = RegExp(r' = | · | @-?\d+,-?\d+$');
const _roles = {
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
const _states = {'空', '已聚焦', '已选', '已勾选', '不可用', '开', '关', '✓', '可上滑', '可下滑', '可上下滑', '可左滑', '可右滑', '可左右滑'};

bool _ambiguousHeaders(List<String> lines) {
  final first = lines.indexWhere(_headerStart.hasMatch);
  return first >= 0 && lines.skip(first + 1).any(_header.hasMatch);
}

bool _protectedScreen(String text) {
  final unreadable = RegExp(
    r'(?:^|\n)屏幕 [sb]\d+[^\n]*\n(?:安全窗口（禁止截屏 / 读取）。要操作请 handoff。|当前应用隐藏了无障碍内容，无法读取或操作。请 handoff。)(?:$|\n)',
  ).hasMatch(text);
  final protected =
      text.contains('\n提示：这是系统权限 / 安全相关页面，DSH 只看不操作；需要的话用 handoff 交给用户。') ||
      RegExp(r'(?:^|\n)屏幕 b\d+ · 后台屏 · (?:受保护页面（支付或密码）|应用隐藏了无障碍内容)，已交还用户(?:$|\n)').hasMatch(text);
  return unreadable || protected;
}

class _Element {
  _Element(this.id, this.role, this.label, this.value, this.focused, this.risky);
  final int id;
  final String role, label;
  final String? value;
  final bool focused, risky;

  static _Element? parse(String part, bool background, {bool quoted = false}) {
    final m = _row.firstMatch(part);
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
      if (_roles.values.contains(first)) {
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
    if (quoted) return _parseQuoted(id, role, body, m[3] != null);
    final states = <String>[];
    if (background) {
      final suffix = RegExp(r'（([^（）]*)）$').firstMatch(body);
      if (suffix != null && suffix[1]!.split('，').every(_states.contains)) {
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
    return _Element(id, role, body, value, states.contains('已聚焦'), m[3] != null);
  }

  static _Element? _parseQuoted(int id, String role, String body, bool risky) {
    try {
      String label;
      var tail = body;
      if (tail.startsWith('"')) {
        final match = _quotedString.firstMatch(tail);
        if (match == null) return null;
        label = jsonDecode(match[0]!) as String;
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
        value = jsonDecode(match[0]!) as String;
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
      if (role == '输入框' && value == null && states.contains('空')) value = '';
      return _Element(id, role, label, value, role == '输入框' && states.contains('已聚焦'), risky);
    } on FormatException {
      return null;
    }
  }
}

// Only the native rows can supply legacy tap targets. The visual labels distinguish
// possible matches and prevent a later native-only read from proving visual absence.
class _OcrAppendix {
  _OcrAppendix(this.numbered, this.firstId);
  final bool numbered;
  final int firstId;
  final coordinateLabels = <String>{}, readOnlyLabels = <String>{};
  int coordinates = 0;
  bool truncated = false;

  bool mentions(Object? text) => truncated || coordinateLabels.contains(text) || readOnlyLabels.contains(text);

  // LocalOcrVisual.numbered applies ScreenFormat.LABEL_CAP to each coordinate
  // label without marking the appendix truncated. V records keep their full text.
  bool couldBeClipped(String text) {
    const cap = 60;
    if (text.length <= cap) return false;
    final prefix = text.substring(0, cap - 1);
    if (coordinateLabels.contains('$prefix…')) return true;
    // The current producer keeps surrogate pairs whole; older UTF-8 output may
    // replace a high surrogate clipped away from its low surrogate.
    if (prefix.codeUnitAt(prefix.length - 1) & 0xfc00 != 0xd800) return false;
    final intact = prefix.substring(0, prefix.length - 1);
    return coordinateLabels.contains('$intact…') ||
        coordinateLabels.contains('$intact?…') ||
        coordinateLabels.contains('$intact�…');
  }

  bool readLine(String line) {
    if (line.isEmpty) return true;
    if (line == '文字识别列表已截断，结果不完整；不能据此证明页面安全。') {
      truncated = true;
      return true;
    }
    final region = _ocrRow.firstMatch(line);
    final row = region ?? _ocrVisualLine.firstMatch(line);
    if (row == null || region != null && (!numbered || region[1] != '${firstId + coordinates}')) return false;
    try {
      final label = jsonDecode(row[region == null ? 1 : 2]!) as String;
      if (region == null) {
        readOnlyLabels.add(label);
      } else {
        coordinates++;
        coordinateLabels.add(label);
      }
      return true;
    } on FormatException {
      return false;
    }
  }
}

class _Frame extends PhoneOperatorScreen {
  _Frame(super.text, this.id, this.elements, this.partial, this.structure, this.fromRead, this.ocr, this.quotedLabels);
  final String id, structure;
  final List<_Element> elements;
  final bool partial, fromRead, quotedLabels;
  final _OcrAppendix? ocr;

  static _Frame? parse(String text, {bool fromRead = false}) {
    final lines = const LineSplitter().convert(text);
    if (_ambiguousHeaders(lines)) return null;
    // PhoneCore appends an observation after a blank line, following any tool receipt.
    final start = lines.lastIndexWhere((line) => _header.hasMatch(line));
    if (start < 0 || start > 0 && lines[start - 1].isNotEmpty) return null;
    final header = _header.firstMatch(lines[start])!;
    final id = header[1]!;
    final background = id.startsWith('b');
    if (background && header[2] != ' · ') return null;
    final body = lines.sublist(start);
    if (body.any(_delta.hasMatch)) return null;
    String? rawBackground;
    if (background && _bareCarriageReturn.hasMatch(text)) {
      final offset = start == 0 ? 0 : RegExp(r'\r\n|\r|\n').allMatches(text).elementAt(start - 1).end;
      final raw = text.substring(offset);
      // Keep this ambiguity through a later parse of frame.text; joining lines would erase it.
      if (_bareCarriageReturn.hasMatch(raw)) rawBackground = raw;
    }
    final rows = <_Element>[];
    final identity = [body.first.substring('屏幕 $id'.length)];
    final count = int.tryParse(header[3]!);
    _OcrAppendix? ocr;
    var backgroundStatuses = 0;
    var backgroundComplete = false;
    for (final line in body.skip(1)) {
      if (line == _numberedOcr || _readOnlyOcr.hasMatch(line)) {
        if (ocr != null || rows.length != count) return null;
        ocr = _OcrAppendix(line == _numberedOcr, rows.length + 1);
        continue;
      }
      if (ocr != null) {
        if (!ocr.readLine(line)) return null;
        continue;
      }
      final trimmed = line.trimLeft();
      // Only one exact native status can prove completeness. OCR and labels cannot supply it.
      if (background && trimmed.startsWith('（树扫描')) {
        backgroundStatuses++;
        if (line == '（树扫描完整；已读元素全列出）' && rows.length == count) backgroundComplete = true;
        continue;
      }
      if (!_row.hasMatch(trimmed)) continue;
      // BackgroundTree emits one node per line and preserves spaces in its label.
      for (final part in background ? [trimmed] : trimmed.split(_joined)) {
        final element = _Element.parse(part, background, quoted: header[4] != null);
        if (element == null || element.id != rows.length + 1) return null;
        rows.add(element);
        identity.add(part.replaceFirst(RegExp(r'^\+\s*'), ''));
      }
    }
    if (rows.length != count) return null;
    final partial =
        rows.isEmpty ||
        background &&
            (backgroundStatuses != 1 ||
                !backgroundComplete ||
                rawBackground != null ||
                // An old app name can forge a first header, but the producer still appends its real tail.
                body.skip(1).any(_backgroundHeaderTail.hasMatch)) ||
        body.any(
          (line) =>
              line.trimLeft().startsWith('…另有 ') ||
              line.startsWith('提示：部分窗口或元素读不到') ||
              line.startsWith('提示：页面元素太多') ||
              line.startsWith('（本次已读取的元素中另有 ') ||
              line == '（控件树扫描未完整结束；未读取的节点数量未知）',
        );
    final frameText = rawBackground ?? body.join('\n') + (ocr != null && text.endsWith('\n') ? '\n' : '');
    return _Frame(frameText, id, rows, partial, identity.join('\n'), fromRead, ocr, header[4] != null);
  }
}

class _StepStop implements Exception {
  const _StepStop(this.outcome, this.detail);
  final PhoneOperatorOutcome outcome;
  final String detail;
}

const _unsupported = _StepStop(PhoneOperatorOutcome.unknown, '旧版读屏没有核对该条件或选择器所需的属性'); // l10n:keep
const _absent = _StepStop(PhoneOperatorOutcome.notFound, '当前屏幕没有目标'); // l10n:keep

_Element? _target(_Frame frame, Map<String, Object?> sel, {bool membership = false}) {
  if (sel.containsKey('id')) {
    if (sel['screen'] != frame.id) throw const _StepStop(PhoneOperatorOutcome.unknown, '目标编号属于旧屏幕'); // l10n:keep
    final id = sel['id'] as int;
    final ocr = frame.ocr;
    if (ocr != null && id >= ocr.firstId && id < ocr.firstId + ocr.coordinates) throw _unsupported;
    return id <= frame.elements.length ? frame.elements[id - 1] : null;
  }
  if (sel.containsKey('view_id') || sel.containsKey('desc') || sel.containsKey('in')) throw _unsupported;
  final role = _roles[sel['role']] ?? sel['role'];
  if (role != null && !_roles.values.contains(role)) throw _unsupported;
  final text = sel['text'];
  final matches = frame.elements
      .where((e) => (role == null || e.role == role) && (text == null || e.label == text))
      .toList();
  final index = sel['index'] as int?;
  // Existence does not require a unique match. Visible matches prove presence
  // even when an incomplete tree cannot prove absence or a specific identity.
  if (membership && matches.length > (index ?? 0)) return matches[index ?? 0];
  if (index == null && matches.length > 1) {
    final candidates = matches.map((e) => '[${e.id}]').join(' ');
    throw _StepStop(PhoneOperatorOutcome.ambiguous, '候选 $candidates'); // l10n:keep
  }
  // ScreenFormat may omit the middle of a list while retaining its footer. Hidden
  // duplicates can change uniqueness and every subsequent literal-match index.
  if (frame.partial) throw _unsupported;
  final ocr = frame.ocr;
  if (role == null && ocr != null) {
    if (matches.isEmpty && ocr.mentions(text)) throw _unsupported;
    if (index == null && (ocr.coordinateLabels.contains(text) || ocr.numbered && ocr.truncated)) throw _unsupported;
    if (index != null && index >= matches.length && ocr.mentions(text)) throw _unsupported;
  }
  if (index != null && index < matches.length) return matches[index];
  if (index == null && matches.length == 1) return matches.single;
  return null;
}

// A condition can name a numbered target on the frame used to issue this step.
// Convert only an unambiguous visible literal, never reuse its number on a new frame.
_Element? _conditionTarget(Map<String, Object?> selector, _Frame frame, _Frame before, {bool membership = false}) {
  if (!selector.containsKey('id') || selector['screen'] == frame.id) {
    return _target(frame, selector, membership: membership);
  }
  final original = _target(before, selector);
  if (original == null || original.label.isEmpty || original.label.endsWith('…')) throw _unsupported;
  final literal = {'text': original.label, if (original.role.isNotEmpty) 'role': original.role};
  _target(before, literal);
  return _target(frame, literal, membership: membership);
}

bool _canCheck(Map<String, Object?> condition) {
  final entry = condition.entries.single;
  switch (entry.key) {
    case 'app':
      return false; // The header normally names the app by its display label.
    case 'changed':
      return true;
    case 'all':
    case 'any':
      final children = (entry.value as List).cast<Map<String, Object?>>();
      return entry.key == 'all' ? children.every(_canCheck) : children.any(_canCheck);
    default:
      final value = entry.value as Map<String, Object?>;
      final sel = entry.key == 'text_equals' ? value['on'] as Map<String, Object?> : value;
      return !sel.containsKey('in') && !sel.containsKey('view_id') && !sel.containsKey('desc');
  }
}

// Only the marked main producer gives exact native labels in reading order.
// LocalOcrVisual appends numbered targets after them; V lines have no ordinal.
bool _nativeGoneIndex(Map<String, Object?> selector, _Frame frame, _Frame before) {
  final index = selector['index'];
  final ocr = before.ocr;
  return index is int &&
      index >= 0 &&
      before.id.startsWith('s') &&
      frame.id.startsWith('s') &&
      before.quotedLabels &&
      frame.quotedLabels &&
      !before.partial &&
      !frame.partial &&
      ocr != null &&
      ocr.numbered &&
      !ocr.truncated &&
      !ocr.readOnlyLabels.contains(selector['text']) &&
      index < before.elements.where((element) => element.label == selector['text']).length;
}

bool _matches(Map<String, Object?> condition, _Frame frame, _Frame before, {bool allowIndexedNativeGone = false}) {
  final entry = condition.entries.single;
  switch (entry.key) {
    case 'changed':
      return !before.partial && !frame.partial && before.structure != frame.structure;
    case 'exists':
    case 'gone':
      final selector = entry.value as Map<String, Object?>;
      final text = selector['text'];
      // A later native-only read cannot disprove a visual match from the earlier capture.
      if (entry.key == 'gone' &&
          selector['role'] == null &&
          text is String &&
          (before.ocr?.mentions(text) == true &&
                  !(allowIndexedNativeGone && _nativeGoneIndex(selector, frame, before)) ||
              before.ocr?.couldBeClipped(text) == true ||
              frame.ocr?.couldBeClipped(text) == true)) {
        throw _unsupported;
      }
      final present = _conditionTarget(selector, frame, before, membership: true) != null;
      return entry.key == 'exists' ? present : !present;
    case 'text_equals':
      final args = entry.value as Map<String, Object?>;
      final element = _conditionTarget(args['on'] as Map<String, Object?>, frame, before);
      if (element == null) return false;
      final text = element.role == '输入框' ? element.value : element.label;
      if (text == null || text.endsWith('…')) throw _unsupported;
      return text == args['text'];
    case 'any':
    case 'all':
      final any = entry.key == 'any';
      _StepStop? undecided;
      for (final child in entry.value as List) {
        try {
          if (_matches(child as Map<String, Object?>, frame, before) == any) {
            return any;
          }
        } on _StepStop catch (error) {
          undecided = error;
        }
      }
      if (undecided != null) throw undecided;
      return !any;
    default:
      throw _unsupported;
  }
}

// Called only for a satisfied condition. A clock change or a marker that already
// existed cannot establish the outcome of a submit or a native-marked sensitive tap.
bool _newExpectedState(
  Map<String, Object?> condition,
  _Frame after,
  _Frame before, {
  bool allowIndexedNativeGone = false,
}) {
  try {
    if (_matches(condition, before, before, allowIndexedNativeGone: allowIndexedNativeGone)) return false;
  } on _StepStop {
    return false;
  }
  final entry = condition.entries.single;
  if (entry.key == 'changed') return false;
  if (entry.key == 'all' || entry.key == 'any') {
    for (final child in (entry.value as List).cast<Map<String, Object?>>()) {
      try {
        if (_matches(child, after, before) && _newExpectedState(child, after, before)) {
          return true;
        }
      } on _StepStop {
        // An unsupported alternative is not evidence for this write.
      }
    }
    return false;
  }
  return true;
}
// l10n:keep-end
