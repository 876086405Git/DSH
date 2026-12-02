part of 'phone_operator_legacy.dart';

// l10n:keep-begin native ScreenFormat fields and model result reasons
// Only public, policy-filtered ScreenFormat/BackgroundTree rows are available here.
// ScreenFormat uses one delimiter throughout the header. BackgroundTree still uses spaced dots.
final _header = RegExp(r'^屏幕 ([sb]\d+)( · |·)(?:.*\2)?(?:横屏|竖屏)\2(?:键盘弹出|键盘收起|键盘状态未知)\2共 (\d+) 项$');
final _row = RegExp(r'^(?:(列表) |(\+\s*)?(⚠\s*)?)\[(\d+)\](?: (.*))?$');
final _joined = RegExp(r' {3}(?=[+⚠]*\[\d+\])');
final _delta = RegExp(r'^（(?:与 [sb]\d+ 相同，编号不变|只列变化：其余 \d+ 项与 [sb]\d+ 相同，编号不变)）$');
final _input = RegExp(r'^输入框(?:\([^)]*\))?(?: |$)');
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

bool _protectedScreen(String text) {
  final secure = RegExp(r'(?:^|\n)屏幕 [sb]\d+[^\n]*\n安全窗口（禁止截屏 / 读取）。要操作请 handoff。(?:$|\n)').hasMatch(text);
  final protected =
      text.contains('\n提示：这是系统权限 / 安全相关页面，DSH 只看不操作；需要的话用 handoff 交给用户。') ||
      RegExp(r'(?:^|\n)屏幕 b\d+ · 后台屏 · 受保护页面（支付或密码），已交还用户').hasMatch(text);
  return secure || protected;
}

class _Element {
  _Element(this.id, this.role, this.label, this.value, this.focused, this.risky);
  final int id;
  final String role, label;
  final String? value;
  final bool focused, risky;

  static _Element? parse(String part, bool background) {
    final m = _row.firstMatch(part);
    if (m == null) return null;
    final id = int.parse(m[4]!);
    var body = m[5] ?? '';
    var role = '';
    if (m[1] != null) {
      role = '列表';
    } else if (_input.firstMatch(body) case final match?) {
      role = '输入框';
      body = body.substring(match.end).trimLeft();
    } else {
      final first = body.split(' ').first.split('（').first;
      if (_roles.values.contains(first)) {
        role = first;
        body = body.substring(first.length).trimLeft();
      }
    }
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
}

class _Frame extends PhoneOperatorScreen {
  _Frame(super.text, this.id, this.elements, this.partial, this.structure, this.fromRead);
  final String id, structure;
  final List<_Element> elements;
  final bool partial, fromRead;

  static _Frame? parse(String text, {bool fromRead = false}) {
    final lines = const LineSplitter().convert(text);
    // PhoneCore appends an observation after a blank line, following any tool receipt.
    final start = lines.lastIndexWhere((line) => _header.hasMatch(line));
    if (start < 0 || start > 0 && lines[start - 1].isNotEmpty) return null;
    final header = _header.firstMatch(lines[start])!;
    final id = header[1]!;
    final background = id.startsWith('b');
    if (background && header[2] != ' · ') return null;
    final body = lines.sublist(start);
    if (body.any(_delta.hasMatch)) return null;
    final rows = <_Element>[];
    final identity = [body.first.substring('屏幕 $id'.length)];
    for (final line in body.skip(1)) {
      final trimmed = line.trimLeft();
      if (!_row.hasMatch(trimmed)) continue;
      // BackgroundTree emits one node per line and preserves spaces in its label.
      for (final part in background ? [trimmed] : trimmed.split(_joined)) {
        final element = _Element.parse(part, background);
        if (element == null || element.id != rows.length + 1) return null;
        rows.add(element);
        identity.add(part.replaceFirst(RegExp(r'^\+\s*'), ''));
      }
    }
    if (rows.length != int.tryParse(header[3]!)) return null;
    final partial =
        rows.isEmpty ||
        body.any(
          (line) =>
              line.trimLeft().startsWith('…另有 ') ||
              line.startsWith('提示：部分窗口或元素读不到') ||
              line.startsWith('提示：页面元素太多') ||
              line == '（控件树扫描未完整结束；未读取的节点数量未知）',
        );
    return _Frame(body.join('\n'), id, rows, partial, identity.join('\n'), fromRead);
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

bool _matches(Map<String, Object?> condition, _Frame frame, _Frame before) {
  final entry = condition.entries.single;
  switch (entry.key) {
    case 'changed':
      return !before.partial && !frame.partial && before.structure != frame.structure;
    case 'exists':
    case 'gone':
      final present = _conditionTarget(entry.value as Map<String, Object?>, frame, before, membership: true) != null;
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
          if (_matches(child as Map<String, Object?>, frame, before) == any) return any;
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
bool _newExpectedState(Map<String, Object?> condition, _Frame after, _Frame before) {
  try {
    if (_matches(condition, before, before)) return false;
  } on _StepStop {
    return false;
  }
  final entry = condition.entries.single;
  if (entry.key == 'changed') return false;
  if (entry.key == 'all' || entry.key == 'any') {
    for (final child in (entry.value as List).cast<Map<String, Object?>>()) {
      try {
        if (_matches(child, after, before) && _newExpectedState(child, after, before)) return true;
      } on _StepStop {
        // An unsupported alternative is not evidence for this write.
      }
    }
    return false;
  }
  return true;
}
// l10n:keep-end
