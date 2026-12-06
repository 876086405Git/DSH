import 'dart:async';

import 'phone_operator_context.dart';
import 'phone_operator_loop.dart';
import 'phone_operator_plan.dart';

typedef PhoneLaunchApp = ({String label, String package});
typedef PhoneOperatorOpenRecovery = ({
  bool Function(Object?) matchesApp,
  PhoneOperatorScreen screen,
  bool Function(Map<String, Object?>) verifies,
  String notice,
});

/// Match only complete, unfiltered native listings. An app named in quoted data
/// or a negative clause does not authorize an optimistic open.
PhoneLaunchApp? phoneLaunchApp(String goal, String text) => phoneLaunchSelection(goal, text)?.app;

({PhoneLaunchApp app, List<PhoneLaunchApp> installed})? phoneLaunchSelection(String goal, String text) {
  // l10n:keep-begin public native app list and literal target expressions
  final lines = text.split('\n');
  final count = RegExp(r'^共 (\d+) 个应用（名称 · 包名）：$').firstMatch(lines.first);
  if (count == null || int.tryParse(count[1]!) != lines.length - 1) return null;
  const directPrefix = r'^(?:请\s*|please\s+)?(?:打开|启动|进入|使用|用|在|(?:open|launch|use|using|in)\s+)\s*';
  const searchPrefix = r'^(?:please\s+)?(?:search for|look up|find)\s+[^,.;!?，。；！？]+\s+in\s+';
  final quotes = RegExp(
    r"""“[^”]*(?:”|$)|「[^」]*(?:」|$)|《[^》]*(?:》|$)|"[^"]*(?:"|$)|‘[^’]*(?:’|$)|(?<![A-Za-z])'[^']*(?:'|$)""",
  );
  final raw = goal.trim();
  // Keep quote offsets while hiding all quoted words from the destination-prefix grammar.
  final shape = raw.replaceAllMapped(quotes, (m) => '"${' ' * (m.end - m.start - 1)}');
  final start = RegExp('(?:$directPrefix|$searchPrefix)', caseSensitive: false).firstMatch(shape)?.end;
  final quotedToken = start == null ? null : quotes.matchAsPrefix(raw, start)?[0];
  if (quotedToken != null) {
    final close = const {'"': '"', '“': '”', '「': '」'}[quotedToken[0]];
    if (close == null || quotedToken.length < 2 || !quotedToken.endsWith(close)) return null;
  }
  final quotedName = quotedToken?.substring(1, quotedToken.length - 1);
  final outside = raw.replaceAll(quotes, ' ');
  final instruction = quotedToken == null
      ? outside.trim()
      : raw.replaceAllMapped(quotes, (m) => m.start == start ? quotedToken : ' ').trim();
  // Speculate only on an affirmative first action. Let the model interpret
  // conditions, prohibitions, questions and explicit ordering on the original screen.
  if (RegExp(
    r"""不要|不得|不许|不(?:用|要|必|需|能|可|准)|别|禁止|无需|如果|假如|若|除非|否则|先|再|之前|待我|等我|稍后|待会|晚点|以后|明天|下周|[?？()（）]|\b(?:if|unless|before|after|not|never|don['’]t|without|avoid|except|otherwise|when|once|first|later|tomorrow)\b"""
    r'|\b(_*)next\s+week\1\b',
    caseSensitive: false,
  ).hasMatch(outside)) {
    return null;
  }
  final ascii = RegExp(r'[a-zA-Z0-9_.]');
  String word(String literal) {
    final left = ascii.hasMatch(literal[0]) ? r'(?<![a-zA-Z0-9_.])' : '';
    final right = ascii.hasMatch(literal[literal.length - 1]) ? r'(?![a-zA-Z0-9_]|\.[a-zA-Z0-9_])' : '';
    return '$left${RegExp.escape(literal)}$right';
  }

  bool firstAction(String literal) {
    if (quotedName != null && literal != quotedName) return false;
    final operand = quotedToken ?? literal;
    if (instruction == literal) return true;
    final target = '(${word(operand)})';
    // “在微信里查看…” / “打开 Maps，然后…”. In particular, a leading
    // subordinate “打开 Maps 前，…” does not identify the first action.
    final direct = RegExp(directPrefix + target, caseSensitive: false).firstMatch(instruction);
    if (direct?.group(1) == operand) {
      final tail = instruction.substring(direct!.end).trim();
      if (tail.isEmpty || RegExp(r'^[。.!！]$').hasMatch(tail)) return true;
      // A comma or conjunction alone does not authorize opening immediately.
      // Limit this fast path to an explicit next operation or in-app operation.
      return RegExp(
        r'^(?:[，,]?\s*(?:然后|并|and\b|then\b|to\b)|里|内|中)?\s*'
        r'(?:查看|查找|搜索|点击|点|发送|search\b|find\b|tap\b|click\b|check\b|read\b)'
        r'[^，,。.!！;；]*(?:[，,]\s*(?:直到出现|until\b)[^，,。.!！;；]+)?[。.!！]?$',
        caseSensitive: false,
      ).hasMatch(tail);
    }
    // A simple search in a named app is also an explicit destination.
    return RegExp(searchPrefix + target + r'\s*[.!]?$', caseSensitive: false).firstMatch(instruction)?.group(1) ==
        operand;
  }

  PhoneLaunchApp? candidate;
  final installed = <PhoneLaunchApp>[];
  for (final line in lines.skip(1)) {
    final divider = line.lastIndexOf(' · ');
    if (divider < 1) return null;
    final label = line.substring(0, divider);
    if (label.trim().isEmpty) return null;
    final package = line.substring(divider + 3);
    if (!RegExp(r'^[a-zA-Z0-9_]+(?:\.[a-zA-Z0-9_]+)*$').hasMatch(package)) return null;
    installed.add((label: label, package: package));
    if (quotedName == label ||
        quotedName == package ||
        RegExp(word(label)).hasMatch(outside) ||
        RegExp(word(package)).hasMatch(outside)) {
      if (candidate != null || !firstAction(label) && !firstAction(package)) return null;
      candidate = (label: label, package: package);
    }
  }
  return candidate == null ? null : (app: candidate, installed: installed);
  // l10n:keep-end
}

/// One speculative request. The HTTP client starts the native call only after
/// send() has been invoked. No model command crosses a failed native receipt.
class PhoneOperatorPrelaunch {
  PhoneOperatorPrelaunch(this.app, this.open, {this.installedApps = const []});
  final PhoneLaunchApp app;
  final List<PhoneLaunchApp> installedApps;
  final Future<PhoneOperatorStepResult> Function() open;
  final _sent = Completer<void>();
  Future<PhoneOperatorStepResult>? _opening;

  // Match SystemApi.AppMatch on the complete listing already used to authorize this prelaunch.
  bool _matchesApp(Object? target) {
    if (target is! String || target.trim().isEmpty) return false;
    final query = target.trim();
    final apps = installedApps.isEmpty ? [app] : installedApps;
    for (final entry in apps) {
      if (entry.package == query) return entry.package == app.package;
    }
    String norm(String value) => value.toLowerCase().replaceAll(' ', '');
    final key = norm(query);
    final exact = apps.where((entry) => norm(entry.label) == key).toList();
    if (exact.isNotEmpty) return exact.length == 1 && exact.single.package == app.package;
    final partial = apps.where((entry) {
      final label = norm(entry.label);
      return label.contains(key) || key.length >= 2 && label.length >= 2 && key.contains(label);
    }).toList();
    return partial.length == 1 && partial.single.package == app.package;
  }

  void modelSent() {
    if (_sent.isCompleted) return;
    _opening = Future.sync(open);
    _opening!.ignore(); // The parser can fail or the parent can cancel before we await this.
    _sent.complete();
  }

  Stream<PhoneOperatorCommand> guard(
    Stream<PhoneOperatorCommand> stream,
    PhoneOperatorCancellation round,
    PhoneOperatorScreen requestScreen,
    void Function(PhoneOperatorStepResult) record, {
    void Function(PhoneOperatorOpenRecovery)? onUnverifiedOpen,
  }) async* {
    final commands = StreamIterator(stream);
    final cancelled = Completer<void>();
    final unlink = round.onCancel(cancelled.complete);
    final stopped = cancelled.future.then((_) => false);
    Object? firstError;
    final buffered = commands.moveNext().then(
      (ready) => ready,
      onError: (Object error) {
        firstError = error;
        return false;
      },
    );
    try {
      await Future.any<void>([_sent.future, buffered.then((_) {}), cancelled.future]);
      final opening = _opening;
      if (opening == null) {
        if (round.isCancelled) return;
        throw firstError ?? StateError('Model request did not start');
      }
      final result = await opening;
      record(result);
      if (result.outcome != PhoneOperatorOutcome.done) {
        round.cancel();
        yield PhoneOperatorHandoff(result.detail);
        return;
      }
      if (result.replanAfterOpen) {
        onUnverifiedOpen?.call((
          matchesApp: _matchesApp,
          screen: result.screen,
          verifies: (_) => false,
          notice: '目标应用已打开，启动回执没有可读元素。请根据新屏幕核对，不要重复打开。', // l10n:keep
        ));
        return;
      }
      var ready = await Future.any([buffered, stopped]);
      if (firstError != null) throw firstError!;
      var first = true;
      while (ready && !round.isCancelled) {
        final command = commands.current;
        if (command is PhoneOperatorStep && command.action == 'open') {
          final json = command.json;
          if (!first || !_matchesApp(json['app'])) return;
          final condition = json['expect'] as Map<String, Object?>?;
          bool verifies(Map<String, Object?> expected) =>
              !_numbered(expected) && result.openExpectationMet?.call(expected, requestScreen) == true;
          if (condition != null && !verifies(condition)) {
            onUnverifiedOpen?.call((
              matchesApp: _matchesApp,
              screen: result.screen,
              verifies: verifies,
              notice: '目标应用已打开，但打开步骤的预期未核实。请核对当前屏幕，不要重复打开。', // l10n:keep
            ));
            return;
          }
          // The attested native open already ran. Only its verified tail is eligible for dispatch.
        } else {
          if (command is PhoneOperatorStep && _numbered(command.json)) return;
          yield command;
        }
        first = false;
        ready = await Future.any([commands.moveNext(), stopped]);
      }
    } finally {
      unlink();
      round.cancel();
      try {
        await commands.cancel();
      } catch (_) {
        /* The selected native result takes precedence. */
      }
    }
  }
}

bool _numbered(Object? value) => switch (value) {
  Map() => value.containsKey('screen') || value.values.any(_numbered),
  List() => value.any(_numbered),
  _ => false,
};
