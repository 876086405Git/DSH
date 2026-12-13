// The phone side of a live card (`"v": 2`): the person's edits, the card
// drawn again from them, quiz answers, and a form sent as `[dsh-ui reply]`.
// Edits never reach the model; they are kept in memory per message, so a
// card scrolled away and back (or rebuilt) still shows them.

import 'package:flutter/widgets.dart';

import '../../../l10n/l10n.dart';
import 'dsh_ui_bind.dart';
import 'dsh_ui_live_controls.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_plugin.dart';
import 'dsh_ui_plugin_controls.dart';
import 'dsh_ui_plugin_controls_state.dart';
import 'dsh_ui_reply.dart';

/// What a live card remembers: its drafts and its quiz picks.
final class _Remembered {
  Map<String, Object?> drafts = const {};
  Map<String, DshUiQuizPick> quiz = const {};
}

final _remembered = <String, _Remembered>{};
const _rememberedCapacity = 64;

_Remembered? _recall(String? key) {
  if (key == null) return null;
  final hit = _remembered.remove(key);
  if (hit != null) _remembered[key] = hit;
  return hit;
}

_Remembered _keep(String key) {
  final kept = _recall(key) ?? _Remembered();
  _remembered[key] = kept;
  if (_remembered.length > _rememberedCapacity) _remembered.remove(_remembered.keys.first);
  return kept;
}

/// Forgets every live card's edits (tests).
@visibleForTesting
void resetDshUiLiveMemory() => _remembered.clear();

/// One quiz's state: what is picked, and whether it was checked.
@immutable
final class DshUiQuizPick {
  const DshUiQuizPick(this.picked, {this.checked = false});

  static const none = DshUiQuizPick({});

  final Set<int> picked;
  final bool checked;
}

/// The quiz answers of the live card around it.
class DshUiQuizState extends ChangeNotifier {
  DshUiQuizState([Map<String, DshUiQuizPick> picks = const {}]) : _picks = {...picks};

  final Map<String, DshUiQuizPick> _picks;

  Map<String, DshUiQuizPick> get picks => Map.unmodifiable(_picks);

  DshUiQuizPick of(String path) => _picks[path] ?? DshUiQuizPick.none;

  void set(String path, DshUiQuizPick pick) {
    _picks[path] = pick;
    notifyListeners();
  }

  static DshUiQuizState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_QuizScope>()?.notifier;
}

class _QuizScope extends InheritedNotifier<DshUiQuizState> {
  const _QuizScope({required DshUiQuizState state, required super.child}) : super(notifier: state);
}

/// Hosts a live card: re-draws [view] from its template whenever an input
/// changes and hands the current view to [builder].
class DshUiLiveHost extends StatefulWidget {
  const DshUiLiveHost({
    super.key,
    required this.view,
    required this.builder,
    this.memoryKey,
    this.onSubmit,
    this.submits = false,
    this.formsOpen = true,
    this.submitNote,
  });

  /// The card as first parsed; [DshUiView.live] must be set.
  final DshUiView view;
  final Widget Function(BuildContext context, DshUiView current) builder;

  /// Where the card's edits are kept (session, message, source); null keeps
  /// them only while this widget lives.
  final String? memoryKey;

  /// Sends a form; false when it did not go (the form stays editable).
  final Future<bool> Function(DshUiReply reply)? onSubmit;
  final bool submits;
  final bool formsOpen;
  final String? submitNote;

  @override
  State<DshUiLiveHost> createState() => _DshUiLiveHostState();
}

class _DshUiLiveHostState extends State<DshUiLiveHost> {
  late final DshUiLive _live = widget.view.live!;
  late final PluginDraftController _drafts = PluginDraftController(data: _live.data)
    ..holdFormsWhileSending = true
    ..handler = _act
    ..restoreDrafts(_recall(widget.memoryKey)?.drafts ?? const {})
    ..addListener(_edited);
  late final DshUiQuizState _quiz = DshUiQuizState(_recall(widget.memoryKey)?.quiz ?? const {})..addListener(_answered);

  /// The view for the current drafts; null after an edit until the next build.
  DshUiView? _current;

  void _edited() {
    if (!mounted) return;
    if (widget.memoryKey case final key?) _keep(key).drafts = _drafts.draftValues;
    setState(() => _current = null);
  }

  void _answered() {
    if (widget.memoryKey case final key?) _keep(key).quiz = _quiz.picks;
  }

  Future<bool> _act(PluginAction action) async {
    // Only a form leaves the phone; every other change is already drawn.
    if (action.source != PluginActionSource.submit) return true;
    final send = widget.onSubmit;
    if (send == null) return false;
    // The submit itself notified (the form is busy): draw the latest edits now.
    final view = _current ??= _draw();
    // The form's fields are held still from its checks until now
    // (holdFormsWhileSending): the drafts are what passed them.
    return send(dshUiFormReply(view, action.path, _drafts));
  }

  DshUiView _draw() => switch (parseDshUiLive(_live, _drafts.data)) {
    DshUiParsed(:final view) => view,
    // The template parsed once already; a later failure keeps the first.
    DshUiInvalid() => widget.view,
  };

  @override
  void dispose() {
    _drafts
      ..removeListener(_edited)
      ..dispose();
    _quiz
      ..removeListener(_answered)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Read on every build, set without notifying: they follow the message's
    // state, which rebuilds this anyway.
    _drafts
      ..submits = widget.submits
      ..formsOpen = widget.formsOpen
      ..submitNote = widget.submitNote;
    final current = _current ??= _draw();
    _drafts.syncInputs(current.nodes.whereType<DshUiInput>());
    return DshUiLiveMarker(
      child: PluginControlsScope(
        controller: _drafts,
        child: _QuizScope(state: _quiz, child: widget.builder(context, current)),
      ),
    );
  }
}

/// The `[dsh-ui reply]` for the form at [formPath] in [view]: each field's
/// label and the value as the card shows it. No binding names, no hidden values.
DshUiReply dshUiFormReply(DshUiView view, String formPath, PluginDraftController drafts) {
  final form = view.nodes.whereType<DshUiControlContainer>().firstWhere((n) => n.path == formPath);
  return DshUiReply.form([
    for (final input in form.inputs)
      if (!input.readOnly) (input.label, dshUiShownValue(input, drafts.value(input))),
  ], title: view.title);
}

/// [value] of [input] in words: option labels, yes / no, numbers with their
/// prefix and unit.
String dshUiShownValue(DshUiInput input, Object? value) {
  String label(Object? v) => input.options.where((o) => o.value == v).firstOrNull?.label ?? '$v';
  return switch (value) {
    null || DshUiMissing() => dshUiMissingText,
    final String s when s.trim().isEmpty => dshUiMissingText,
    final bool b => b ? appL10n.viewUiYes : appL10n.viewUiNo,
    final num n when input.kind == 'rating' => '${n.round()}/${input.max.round()}',
    // A slider or stepper says what it shows; a typed number keeps its digits.
    final num n when input.kind == 'slider' || input.kind == 'stepper' => dshUiLiveNumber(input, n.toDouble()),
    final num n => dshUiInputShown(input, formatDshUiValue(n.toDouble())),
    final List<Object?> list when input.range && list.length == 2 => dshUiInputShown(
      input,
      list.map((v) => v is num ? formatDshUiNumber(v.toDouble()) : '$v').join(' – '),
    ),
    final List<Object?> list => list.map(label).join('、'), // l10n:keep reply selection protocol delimiter
    final String s when input.options.isNotEmpty => label(s),
    final String s => s,
    _ => '$value',
  };
}
