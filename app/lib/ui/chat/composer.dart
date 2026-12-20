// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: chrome-tier glass with a 28 radius; a solid primary send
// key; model picking lives in the header chip; one send action, since DSH
// queues prompts sent mid-turn.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_paste.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../common/expand_reveal.dart';
import '../common/fluid_bits.dart';
import '../common/smooth_size.dart';
import '../fx/voice_glow/voice_beam.dart';
import '../pets/pet_perch.dart';
import '../settings/voice_settings_page.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'fullscreen_draft.dart';
import 'voice/voice_controller.dart';
import 'voice/voice_widgets.dart';
import 'widgets/quote_chip.dart' show ClosingTrayChild;

/// The editor's line height, as a multiple of its font size.
const _lineHeight = 1.45;

/// 输入条:chrome 玻璃 + 28 圆角,1–6 行自动增高,右下角发送 / 停止。
///
/// 两颗 36 圆键是胶囊的"端盖":四周都留 [_keyGap],单行时胶囊高 48、
/// 圆角 28 = 键半径 20 + 8,圆键与胶囊两端同心;文字在 40 高里居中。
/// 一行放不下时文字独占上面的整宽,键在下面自成一排,底边和侧边仍是 8。
///
/// 语音([voice]):空输入框或麦克风按住说、松手停;麦克风、发送、停止共用右边
/// 这一颗键,有草稿时长按它([onSendOptions])接着说。
/// 听写时 ＋ 换成 ✕(取消)、发送键换成主色的停止键,中间文字处显示
/// 识别结果,停止键左边是音量条。
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    this.footer,
    this.fullscreen = false,
    this.onFullscreenChanged,
    this.keyboardInset = 0,
    required this.controller,
    required this.connected,
    required this.running,
    required this.onSend,
    required this.onStop,
    this.focusNode,
    this.groupId = EditableText,
    this.busy = false,
    this.stopping = false,
    this.sessionReady = true,
    this.accessory,
    this.enhance,
    this.leading,
    this.tray,
    this.hasAttachments = false,
    this.onSendOptions,
    this.voice,
    this.onKeyEvent,
    this.placeholder,
    this.waiting = false,
    this.waitHint,
    this.runningHint,
    this.modeLabel,
    this.onContentInserted,
    this.onDesktopPaste,
    this.hasDesktopClipboardAttachment,
    this.maxLines = 6,
    this.hardwareEnterSends = false,
    this.sendWhenEmpty = false,
    this.emptySendLabel,
    this.sendSound = true,
  }) : assert(!fullscreen || onFullscreenChanged != null);

  final TextEditingController controller;
  final FocusNode? focusNode;

  /// The main conversation can move its field out of the bottom dock.
  final bool fullscreen;
  final ValueChanged<bool>? onFullscreenChanged;

  /// The text field and its attached controls share this tap region.
  final Object groupId;

  /// 已连上 DSH。没连上时可以先打字,但发不出去。
  final bool connected;

  /// 本轮正在生成:输入为空时发送键变成停止键。
  final bool running;

  /// 正在建会话 / 提交中:挡住连点。
  final bool busy;

  /// Stop was asked for: the stop key turns busy until the turn ends.
  final bool stopping;

  /// Ordinary send/stop controls require an applied session snapshot.
  final bool sessionReady;
  final VoidCallback onSend;
  final VoidCallback onStop;

  /// 发送键左边的小件,40dp 高,底对齐。
  final Widget? accessory;

  /// 发送键左边的第二个小件(提示词增强 ✨),放在 [accessory] 之前。
  final Widget? enhance;

  /// 输入框左边的 40dp 件(＋ 附件)。
  final Widget? leading;

  /// 输入框上方的一条(引文、待发送的附件):出现时展开,拿掉时收起。
  final Widget? tray;

  /// 有附件时,没有文字也能发送。
  final bool hasAttachments;

  /// 长按发送键:生成中可选插话 / 停下先处理 / 排队。
  final VoidCallback? onSendOptions;

  /// 语音输入;null 或不可用时没有麦克风。
  final VoiceInputController? voice;

  /// Hardware keys in the text field first go here (the `@` picker's
  /// arrows / Enter / Esc).
  final FocusOnKeyEventCallback? onKeyEvent;

  /// The idle hint (「给 Chief 发消息…」 in a Bot chat); 「给 DSH 发消息…」
  /// by default.
  final String? placeholder;

  /// An approval or a question is waiting: the stop key steps back (the
  /// card's button is the one primary key) and the hint stops saying the
  /// turn is generating.
  final bool waiting;

  /// What the placeholder says while [waiting] (「等你回答」); null keeps the
  /// plain one.
  final String? waitHint;

  /// What the placeholder says while a turn runs; null: the message can be
  /// told to it (「可直接插话」).
  final String? runningHint;

  /// Persistent send intent, separate from the placeholder that typing hides.
  final String? modeLabel;

  /// Images from the keyboard (screenshots, stickers); null takes none.
  final ValueChanged<KeyboardInsertedContent>? onContentInserted;

  /// Desktop Ctrl/Cmd+V and right-click Paste hook for clipboard images/files.
  /// Returns `true` if clipboard held an attachment, `false` to fall back to
  /// normal text paste.
  final Future<bool> Function()? onDesktopPaste;

  /// Optional fast probe so right-click menu still offers Paste when the
  /// desktop clipboard holds only an image or files (no plain text).
  final Future<bool> Function()? hasDesktopClipboardAttachment;

  /// Visible editor lines. Multiline text remains scrollable when limited.
  final int maxLines;

  /// Opt-in physical Enter-to-send; never changes the software IME action.
  final bool hardwareEnterSends;

  /// An empty box sends too (the tavern: the character speaks next). The key
  /// is drawn quietly then, and labelled [emptySendLabel]; the mic, when
  /// there is one, still comes first.
  final bool sendWhenEmpty;
  final String? emptySendLabel;

  /// The send key plays the send sound with its haptic. Off where the page plays it itself, only
  /// once something really goes (the work chat: not for a slash command or an @ pick).
  final bool sendSound;

  /// Shown beside the keys while the field is being typed in: the capsule opens into a
  /// rounded rectangle, the text on a line of its own and the keys and this in a row
  /// below. It closes again when the keyboard goes, unless the draft takes more than
  /// one line between the keys. Null: only such a draft opens it.
  final Widget? footer;

  /// The keyboard's height, from a page that still knows it: how [footer] tells the
  /// keyboard going down from the field losing focus.
  final double keyboardInset;

  /// Editor lines for a page whose [pageContext] still carries the keyboard
  /// inset: six, or as many as fit in two fifths of the height above the
  /// keyboard at the current text size, never under two (two keep newlines
  /// and the field's own scrolling). A phone on its side with the keyboard
  /// up, or very large text, would otherwise push the chat to nothing; an
  /// upright phone under a tall keyboard keeps six up to about 1.2× text.
  static int linesFor(BuildContext pageContext) {
    final available = MediaQuery.sizeOf(pageContext).height - MediaQuery.viewInsetsOf(pageContext).bottom;
    final line = MediaQuery.textScalerOf(pageContext).scale(_fontSize) * _lineHeight;
    if (line <= 0 || available <= 0) return 2;
    return (available * 0.4 / line).floor().clamp(2, 6);
  }

  /// Clears remembered editor focus before a [footer] sheet opens while the
  /// keyboard is already down, so closing the sheet does not pop the keyboard
  /// back up.
  static void prepareFooterAction(BuildContext context) =>
      context.findAncestorStateOfType<_ComposerState>()?._clearHiddenKeyboardFocus();

  @override
  State<Composer> createState() => _ComposerState();
}

const double _keySize = 36;
const double _keyGap = 6;

/// Under this height above the keyboard (a sliver of a split screen) the text
/// stays between the keys: a row of their own would push it off the top.
const double _rowsMinHeight = 150;

/// The composer's own text, a step under body text.
const double _fontSize = 15.0;

class _ComposerState extends State<Composer> with SingleTickerProviderStateMixin {
  Duration? _lastEscape;
  bool _pasting = false;
  // Keep the editor and its input connection when the footer changes the layout.
  final _fieldKey = GlobalKey();
  late final _draftEmpty = ValueNotifier(widget.controller.text.trim().isEmpty);

  void _draftChanged() {
    _draftEmpty.value = widget.controller.text.trimLeft().isEmpty;
    if (!_typing) _syncOpen(fromDraft: true);
  }

  // One value for everything that moves when the composer opens: the corners, the text's
  // width, the height, the keys and the footer's fade. One motion, not several in step.
  late final AnimationController _openController = AnimationController(vsync: this, duration: AppMotion.collapse);
  late final CurvedAnimation _open = CurvedAnimation(parent: _openController, curve: AppMotion.collapseCurve);
  late final CurvedAnimation _footerFade = CurvedAnimation(
    parent: _open,
    curve: const Interval(0.35, 1.0, curve: Curves.easeOut),
    reverseCurve: const Interval(0.0, 0.55, curve: Curves.easeIn),
  );
  String? _lastModeLabel;

  /// The keyboard went down with the field still focused.
  bool _keyboardDown = false;
  double _keyboardPeak = 0;

  /// Width the field would have on one row, between the leading and trailing keys.
  /// Updated by [_RenderComposerRows.performLayout].
  double? _restWidth;

  /// Guards against queueing duplicate post-frame draft-wrap checks in one frame.
  bool _measureScheduled = false;

  /// Set when a draft or width update arrives mid-frame while a post-frame check
  /// is already queued, so we re-measure once the new text has actually rendered.
  bool _recheckAfterMeasure = false;

  /// Being typed in, which opens a composer with a [Composer.footer] to show.
  bool get _typing => widget.footer != null && (widget.focusNode?.hasFocus ?? false) && !_keyboardDown;

  void _clearHiddenKeyboardFocus() {
    if (_keyboardDown && (widget.focusNode?.hasFocus ?? false)) {
      widget.focusNode!.unfocus();
    }
  }

  void _applyOpen(bool open) {
    _openController.duration = AppMotion.of(context, AppMotion.collapse);
    if (open && _openController.status != AnimationStatus.forward && !_openController.isCompleted) {
      unawaited(_openController.forward());
    } else if (!open && _openController.status != AnimationStatus.reverse && !_openController.isDismissed) {
      unawaited(_openController.reverse());
    }
  }

  /// Whether the draft wraps past one line if laid out at the collapsed single-row width.
  /// Must run post-frame so `RenderEditable` already holds the latest text and inline chips.
  bool _draftWrapsOnOneRow() {
    final rest = _restWidth;
    if (rest == null || rest <= 0 || widget.maxLines <= 1) return false;
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return false;
    final line = MediaQuery.textScalerOf(context).scale(_fontSize) * _lineHeight;
    final textPad = math.max(4.0, (_keySize - line) / 2);
    final singleLine = line + 2 * textPad;
    final height = box.getDryLayout(BoxConstraints.tightFor(width: rest)).height;
    return height > singleLine + line * 0.5;
  }

  void _scheduleMeasure({bool fromDraft = false}) {
    if (_measureScheduled) {
      final phase = WidgetsBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.postFrameCallbacks || (fromDraft && phase == SchedulerPhase.persistentCallbacks)) {
        _recheckAfterMeasure = true;
      }
      return;
    }
    _measureScheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _measureScheduled = false;
        if (_recheckAfterMeasure) {
          _recheckAfterMeasure = false;
          _scheduleMeasure();
          return;
        }
        _syncOpen(canMeasure: true);
      })
      ..ensureVisualUpdate();
  }

  void _onRestWidthChanged(double width) {
    final prev = _restWidth;
    _restWidth = width;
    if (prev != null && (width - prev).abs() <= 0.5) return;
    if (!_typing && widget.controller.text.isNotEmpty) _scheduleMeasure();
  }

  void _syncOpen({bool canMeasure = false, bool fromDraft = false}) {
    if (!mounted || widget.fullscreen) return;
    // A page or sheet over it (the model sheet) takes the focus and the keyboard for a
    // moment: they come back with it, and the composer waits as it is.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (_typing) {
      _applyOpen(true);
      return;
    }
    final text = widget.controller.text;
    if (text.isEmpty || MediaQuery.sizeOf(context).height - widget.keyboardInset < _rowsMinHeight) {
      _applyOpen(false);
      return;
    }
    if (widget.maxLines > 1 && text.contains('\n')) {
      _applyOpen(true);
      return;
    }
    if (!canMeasure) {
      _scheduleMeasure(fromDraft: fromDraft);
      return;
    }
    _applyOpen(_draftWrapsOnOneRow());
  }

  void _focusChanged() {
    if (widget.focusNode?.hasFocus ?? false) _keyboardDown = false;
    _syncOpen();
  }

  void _keyboardMoved(double before) {
    final inset = widget.keyboardInset;
    if (inset == before || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (inset > before) {
      _keyboardDown = false;
      if (inset > _keyboardPeak) _keyboardPeak = inset;
    } else if (inset < _keyboardPeak * 0.5) {
      // Most of the way down, so not the keyboard just changing height.
      _keyboardDown = true;
      _keyboardPeak = 0;
    }
    _syncOpen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncOpen(canMeasure: true));
  }

  void _send() {
    if (!widget.connected || !widget.sessionReady || widget.busy) return;
    Feel.moment(Haptic.send, widget.sendSound ? Cue.send : null);
    widget.onSend();
  }

  void _stop() {
    if (!widget.connected || !widget.sessionReady || widget.busy || widget.stopping) return;
    Feel.moment(Haptic.stopped, Cue.stopped);
    widget.onStop();
  }

  /// Hardware keyboards: Ctrl/⌘+Enter sends; optionally plain Enter does too.
  /// Shift+Enter remains a new line. IME composition never sends.
  /// Two consecutive Esc presses within 500 ms stop the turn. The pair is
  /// local to the focused, eligible editor; a single Esc never leaves it.
  KeyEventResult _hardwareKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final composing = widget.controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      _lastEscape = null;
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final onDesktopPaste = widget.onDesktopPaste;
    final dictating = widget.voice?.active ?? false;
    if (isDesktop && onDesktopPaste != null && !dictating && isDesktopPasteKeyEvent(event)) {
      if (!_pasting) {
        _pasting = true;
        final editable =
            (FocusManager.instance.primaryFocus ?? widget.focusNode)?.context?.findAncestorStateOfType<EditableTextState>();
        unawaited(
          performDesktopPaste(
            editable: editable,
            onPasteAttachment: onDesktopPaste,
            cause: SelectionChangedCause.keyboard,
          ).whenComplete(() => _pasting = false),
        );
      }
      return KeyEventResult.handled;
    }
    // Enter is always for editing here. Esc closes instead of stopping the turn.
    if (widget.fullscreen) {
      if (key != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
      if (event is KeyDownEvent) widget.onFullscreenChanged!(false);
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.escape) _lastEscape = null;
    final sendEnter =
        keys.isControlPressed ||
        keys.isMetaPressed ||
        (widget.hardwareEnterSends && !keys.isShiftPressed && !keys.isAltPressed);
    if (sendEnter && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      final draft = widget.controller.text.trim().isNotEmpty || widget.hasAttachments || widget.sendWhenEmpty;
      final dictating = widget.voice?.active ?? false;
      if (draft && widget.connected && !widget.busy && !dictating) _send();
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;
    if (key != LogicalKeyboardKey.escape || !widget.running) {
      _lastEscape = null;
      return KeyEventResult.ignored;
    }
    if (!widget.sessionReady || !widget.connected || widget.busy || widget.stopping) {
      _lastEscape = null;
      return KeyEventResult.handled;
    }
    final last = _lastEscape;
    _lastEscape = event.timeStamp;
    if (last != null && event.timeStamp - last <= const Duration(milliseconds: 500)) {
      _lastEscape = null;
      _stop();
    }
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_draftChanged);
    widget.voice?.onMessage = _voiceMessage;
    widget.focusNode?.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_draftChanged);
      widget.controller.addListener(_draftChanged);
      _draftChanged();
    }
    if (oldWidget.sessionReady != widget.sessionReady ||
        oldWidget.fullscreen != widget.fullscreen ||
        oldWidget.connected != widget.connected ||
        oldWidget.running != widget.running ||
        oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode ||
        oldWidget.busy != widget.busy ||
        oldWidget.stopping != widget.stopping) {
      _lastEscape = null;
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_focusChanged);
      widget.focusNode?.addListener(_focusChanged);
    }
    if (oldWidget.keyboardInset != widget.keyboardInset) _keyboardMoved(oldWidget.keyboardInset);
    if (oldWidget.fullscreen != widget.fullscreen) {
      // Resizing a long draft changes the visible lines without a selection event.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.controller.selection.isValid) return;
        final editor = widget.focusNode?.context?.findAncestorStateOfType<EditableTextState>();
        editor?.bringIntoView(widget.controller.selection.extent);
      });
    }
    if ((oldWidget.footer == null) != (widget.footer == null) || (oldWidget.fullscreen && !widget.fullscreen)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncOpen(canMeasure: true));
    } else if (oldWidget.maxLines != widget.maxLines && !_typing) {
      _scheduleMeasure();
    }
    if (oldWidget.voice != widget.voice) {
      if (oldWidget.voice?.onMessage == _voiceMessage) {
        oldWidget.voice?.onMessage = null;
      }
      widget.voice?.onMessage = _voiceMessage;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_draftChanged);
    _draftEmpty.dispose();
    widget.focusNode?.removeListener(_focusChanged);
    _footerFade.dispose();
    _open.dispose();
    _openController.dispose();
    if (widget.voice?.onMessage == _voiceMessage) {
      widget.voice?.onMessage = null;
    }
    super.dispose();
  }

  void _voiceMessage(VoiceMessage message) {
    if (!mounted) return;
    final voice = widget.voice;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message.text),
          persist: false,
          action: message.openSettings && voice != null
              ? SnackBarAction(label: appL10n.chatGoToSettings, onPressed: () => voice.bridge.openSettings())
              : message.change
              ? SnackBarAction(
                  label: appL10n.nearbyChange,
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoiceSettingsPage())),
                )
              : null,
        ),
      );
  }

  void _startVoice({bool hold = false}) {
    final voice = widget.voice;
    if (voice == null) return;
    // Dictation shows the text in the field; the keyboard only covers it.
    (widget.focusNode ?? FocusManager.instance.primaryFocus)?.unfocus();
    unawaited(voice.start(hold: hold));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final textStyle = theme.textTheme.bodyLarge?.copyWith(fontSize: _fontSize, height: _lineHeight);
    // One line centred in the keys' 40: the padding that makes it so, at
    // the current text size (very large text just grows the row).
    final line = MediaQuery.textScalerOf(context).scale(_fontSize) * _lineHeight;
    final textPad = math.max(4.0, (_keySize - line) / 2);
    final voice = widget.voice;
    voice?.ensureFresh();
    final themeStyle = DshThemeStyle.of(context);
    final themeHint = themeStyle.localized(themeStyle.components.composerHint);

    // The chat page's pet stands on the composer's top edge (outside a pet
    // stage this is a plain pass-through).
    return PetPerch(
      kind: PerchKind.composer,
      child: _ComposerGlass(
        open: _open,
        child: ListenableBuilder(
          // The editor listens to text, selection and composing changes itself.
          // Its surrounding controls only need the draft's empty/nonempty edge.
          listenable: Listenable.merge([_draftEmpty, ?voice]),
          builder: (context, _) {
            final fullscreen = widget.fullscreen;
            final phase = voice?.phase ?? VoicePhase.idle;
            final dictating = phase == VoicePhase.listening || phase == VoicePhase.transcribing;
            final empty = _draftEmpty.value && !widget.hasAttachments;
            final showStop = widget.running && empty && !dictating;
            final micAvailable = !dictating && !showStop && !widget.busy && (voice?.available ?? false);
            final showMic = micAvailable && empty;
            final enabled =
                !widget.busy && widget.connected && widget.sessionReady && (showStop || !empty || widget.sendWhenEmpty);
            final emptySend = empty && widget.sendWhenEmpty && !showStop && !showMic && !dictating;
            final waiting = widget.waiting || widget.waitHint != null;
            final hint = switch (phase) {
              VoicePhase.listening => l10n.chatListeningEllipsis,
              VoicePhase.transcribing => l10n.chatTranscribingEllipsis,
              _ =>
                !widget.connected
                    ? l10n.chatConnectToSend
                    : !widget.sessionReady
                    ? l10n.stateChatSynchronizing
                    : widget.waitHint ??
                          (widget.running && !waiting
                              ? widget.runningHint ?? l10n.chatGeneratingSteerHint
                              : widget.placeholder ?? themeHint ?? l10n.chatComposerHint),
            };
            final leading = dictating
                ? VoiceCancelKey(key: const ValueKey('voice-cancel'), onPressed: voice!.cancel)
                : widget.leading;
            final accessory = dictating
                ? VoiceWaveform(level: voice!.level, active: phase == VoicePhase.listening)
                : widget.accessory;

            final _KeyMode mode;
            if (dictating) {
              mode = _KeyMode.stopVoice;
            } else if (showStop) {
              mode = _KeyMode.stopRun;
            } else if (showMic) {
              mode = _KeyMode.mic;
            } else {
              mode = _KeyMode.send;
            }
            final keyBusy =
                widget.busy ||
                (showStop && widget.stopping) ||
                phase == VoicePhase.transcribing ||
                phase == VoicePhase.starting;
            // Keep the same recognizer until release, even after partial text arrives.
            final holdTarget = voice?.holding == true || (_draftEmpty.value && micAvailable && !keyBusy);

            final leadingKey = leading == null
                ? null
                : AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(scale: anim, child: child),
                    ),
                    child: KeyedSubtree(key: ValueKey(dictating), child: leading),
                  );
            final field = Focus(
              key: _fieldKey,
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _hardwareKey,
              onFocusChange: (hasFocus) {
                if (!hasFocus) _lastEscape = null;
              },
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: fullscreen ? null : widget.onKeyEvent,
                child: VoicePressTarget(
                  onStart: holdTarget && !fullscreen ? () => _startVoice(hold: true) : null,
                  onEnd: (interrupted) => voice?.releaseHold(interrupted: interrupted),
                  child: TextField(
                    groupId: widget.groupId,
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    contentInsertionConfiguration: switch (widget.onContentInserted) {
                      final onInserted? => ContentInsertionConfiguration(
                        onContentInserted: onInserted,
                        allowedMimeTypes: const ['image/png', 'image/jpeg', 'image/gif', 'image/webp'],
                      ),
                      null => null,
                    },
                    contextMenuBuilder: (context, editableTextState) {
                      final onDesktopPaste = widget.onDesktopPaste;
                      if (isDesktop && onDesktopPaste != null && !dictating && phase != VoicePhase.starting) {
                        return buildDesktopPasteContextMenu(
                          context,
                          editableTextState,
                          onPasteAttachment: onDesktopPaste,
                          hasAttachment: widget.hasDesktopClipboardAttachment,
                        );
                      }
                      return AdaptiveTextSelectionToolbar.editableText(editableTextState: editableTextState);
                    },
                    readOnly: dictating || phase == VoicePhase.starting,
                    expands: fullscreen,
                    minLines: fullscreen ? null : 1,
                    maxLines: fullscreen ? null : widget.maxLines,
                    textAlignVertical: fullscreen ? TextAlignVertical.top : null,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    style: textStyle,
                    cursorColor: theme.colorScheme.primary,
                    decoration: InputDecoration(
                      hintText: fullscreen ? l10n.chatComposerHint : hint,
                      hintMaxLines: 1,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: _fontSize,
                        color: dsh.textTertiary,
                        height: 1.45,
                      ),
                      filled: false,
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: textPad),
                    ),
                  ),
                ),
              ),
            );
            if (fullscreen) {
              // Reparent the keyed editor in this frame: no second input connection or draft.
              return FullscreenDraft(
                groupId: widget.groupId,
                onDone: () => widget.onFullscreenChanged!(false),
                child: field,
              );
            }
            final sendKey = _SendButton(
              mode: mode,
              busy: keyBusy,
              quiet: (showStop && waiting && !widget.stopping) || emptySend,
              sendLabel: emptySend ? widget.emptySendLabel : null,
              enabled: switch (mode) {
                _KeyMode.mic => true,
                _KeyMode.stopVoice => phase == VoicePhase.listening,
                _ => enabled,
              },
              onLongPress: mode != _KeyMode.send || !enabled ? null : widget.onSendOptions,
              onTap: () {
                switch (mode) {
                  case _KeyMode.stopRun:
                    _stop();
                  case _KeyMode.send:
                    _send();
                  case _KeyMode.mic:
                    _startVoice();
                  case _KeyMode.stopVoice:
                    voice?.stop();
                }
              },
            );
            final footer = widget.footer;
            final accessorySlot = SmoothSize(
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              alignment: AlignmentDirectional.centerEnd,
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.quick),
                switchInCurve: AppMotion.std,
                switchOutCurve: AppMotion.std,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(anim), child: child),
                ),
                child: accessory == null
                    ? const SizedBox.shrink(key: ValueKey('none'))
                    : Padding(
                        key: ValueKey(dictating ? 'voice-wave' : 'accessory'),
                        padding: EdgeInsets.only(right: footer == null ? 2 : _keyGap),
                        child: accessory,
                      ),
              ),
            );
            final actions = <Widget>[
                if (widget.enhance != null) ...[widget.enhance!, const SizedBox(width: _keyGap)],
              accessorySlot,
              // Holding the mic talks, as holding the empty field does.
              VoicePressTarget(
                onStart: voice?.holding == true || (mode == _KeyMode.mic && !keyBusy)
                    ? () => _startVoice(hold: true)
                    : null,
                onEnd: (interrupted) => voice?.releaseHold(interrupted: interrupted),
                child: sendKey,
              ),
            ];
            final row = _ComposerRows(
              open: _open,
              onRestWidthChanged: _onRestWidthChanged,
              // A new line grows the glass here: opening is its own motion, with no
              // second one chasing it.
              text: SmoothSize(
                duration: AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.std,
                alignment: Alignment.bottomCenter,
                child: field,
              ),
              leading: leadingKey ?? const SizedBox.shrink(),
              footer: dictating || footer == null
                  ? const SizedBox.shrink()
                  : FadeTransition(
                      opacity: _footerFade,
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) => _clearHiddenKeyboardFocus(),
                        child: footer,
                      ),
                    ),
              // Exactly a key tall, whatever sits beside the key: the row's height is
              // what keeps the gaps around it even.
              trailing: SizedBox(
                height: _keySize,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            );
            if (widget.modeLabel case final label?) _lastModeLabel = label;
            // The tray unfolds above the text and folds away again: the
            // glass grows and shrinks, the text row never jumps.
            final content = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExpandReveal(
                  open: widget.modeLabel != null,
                  child: _lastModeLabel == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(_keyGap, 2, _keyGap, _keyGap),
                          child: Text(
                            _lastModeLabel!,
                            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                ),
                ExpandReveal(
                  open: widget.tray != null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(_keyGap, 2, _keyGap, _keyGap),
                    child: ClosingTrayChild(widget.tray),
                  ),
                ),
                row,
              ],
            );
            final padded = Padding(
              padding: EdgeInsets.fromLTRB(leading == null ? 18 : _keyGap, _keyGap, _keyGap, _keyGap),
              child: content,
            );
            final closedBeamRadius = themeStyle.pack == null ? AppShape.xl : themeStyle.composerRadius;
            final openedBeamRadius = themeStyle.pack == null ? AppShape.lg : themeStyle.scaleRadius(AppShape.lg);
            Widget buildVoiceBeam(double radius) => VoiceBeam(
              active: dictating,
              level: voice!.level,
              levelScale: voice.engine == VoiceEngine.system ? VoiceLevelScale.linear : VoiceLevelScale.playback,
              borderRadius: radius,
              child: const SizedBox.expand(),
            );
            // Dictating: the pet steps away from the voice controls, and a soft light
            // (Libraries.dev Voice) rises from the glass's bottom edge with the voice,
            // under the text and keys.
            return PetCover(
              active: dictating,
              child: voice == null
                  ? padded
                  : Stack(
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedBuilder(
                              animation: _open,
                              builder: (_, _) =>
                                  buildVoiceBeam(ui.lerpDouble(closedBeamRadius, openedBeamRadius, _open.value)!),
                            ),
                          ),
                        ),
                        padded,
                      ],
                    ),
            );
          },
        ),
      ),
    );
  }
}

/// The composer's glass. With [open], its corners tighten as the composer opens, from
/// the capsule into a rounded rectangle.
class _ComposerGlass extends StatelessWidget {
  const _ComposerGlass({required this.open, required this.child});

  final Animation<double> open;
  final Widget child;

  static const _opened = BorderRadius.all(Radius.circular(AppShape.lg));

  @override
  Widget build(BuildContext context) {
    final open = this.open;
    final themeStyle = DshThemeStyle.of(context);
    final closedRadius = themeStyle.pack == null
        ? AppShape.radiusXl
        : BorderRadius.all(Radius.circular(themeStyle.composerRadius));
    final openedRadius = themeStyle.pack == null ? _opened : themeStyle.scaledBorderRadius(AppShape.lg);
    final scheme = Theme.of(context).colorScheme;
    final GlassStyle? variantStyle = switch (themeStyle.components.composerStyle) {
      ThemeComposerStyle.floatingGlass => null,
      ThemeComposerStyle.solidPaper => GlassStyle(
        fill: scheme.surfaceContainerLowest,
        fallbackFill: scheme.surfaceContainerLowest,
        hairline: scheme.outlineVariant,
        hairlineWidth: themeStyle.borderWidth.clamp(0.5, 2.5),
        rim: Colors.transparent,
      ),
      ThemeComposerStyle.outlined => GlassStyle(
        fill: scheme.surface.withValues(alpha: 0.92),
        fallbackFill: scheme.surface,
        hairline: scheme.outline,
        hairlineWidth: themeStyle.borderWidth.clamp(1.0, 2.5),
        rim: Colors.transparent,
      ),
    };
    final fill = themeStyle.composerFill;
    final border = themeStyle.composerBorder;
    final overrideStyle = fill == null && border == null
        ? variantStyle
        : (variantStyle ?? DshSurfaces.of(context).chrome).copyWith(
            fill: fill,
            // Without blur the fill has to be opaque: flattened onto the page.
            fallbackFill: fill == null ? null : Color.alphaBlend(fill, scheme.surface),
            hairline: border,
          );
    return AnimatedBuilder(
      animation: open,
      builder: (context, child) => GlassSurface(
        tier: GlassTier.chrome,
        style: overrideStyle,
        borderRadius: BorderRadius.lerp(closedRadius, openedRadius, open.value),
        child: child,
      ),
      child: child,
    );
  }
}

/// A phone's composer, between one row and two, as [open] goes from 0 to 1:
///
/// ```
/// (+) text…          (key)      →      text…
///                                      (+) (footer)      (key)
/// ```
///
/// It lays out rather than rebuilds on every step, and the keys travel with the bottom
/// edge, so they slide down as the text takes the width.
class _ComposerRows extends MultiChildRenderObjectWidget {
  _ComposerRows({
    required this.open,
    this.onRestWidthChanged,
    required Widget text,
    required Widget leading,
    required Widget footer,
    required Widget trailing,
  }) : super(children: [text, leading, footer, trailing]);

  final Animation<double> open;
  final ValueChanged<double>? onRestWidthChanged;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderComposerRows(open, onRestWidthChanged);

  @override
  void updateRenderObject(BuildContext context, _RenderComposerRows renderObject) {
    renderObject
      ..open = open
      ..onRestWidthChanged = onRestWidthChanged;
  }
}

class _ComposerRowsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderComposerRows extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ComposerRowsParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ComposerRowsParentData> {
  _RenderComposerRows(this._open, this.onRestWidthChanged);

  ValueChanged<double>? onRestWidthChanged;

  /// Beside the text, on one row.
  static const _gap = 8.0;

  /// Between the pieces of the second row: what the glass leaves around them.
  static const _rowGap = _keyGap;

  /// The text's own inset once it has the line to itself.
  static const _inset = 8.0;

  /// Between the text and the row under it.
  static const _rows = 2.0;

  Animation<double> _open;
  set open(Animation<double> value) {
    if (identical(value, _open)) return;
    if (attached) _open.removeListener(markNeedsLayout);
    _open = value;
    if (attached) _open.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _open.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _open.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ComposerRowsParentData) child.parentData = _ComposerRowsParentData();
  }

  /// The footer answers and is read out once it is mostly there.
  bool get _footerLive => _open.value > 0.5;

  double _restWidth(double width, double leading, double trailing) =>
      math.max(0.0, width - (leading > 0 ? leading + _gap : 0) - _gap - trailing);

  double _textWidth(double width, double leading, double trailing) {
    final rest = _restWidth(width, leading, trailing);
    return math.max(0.0, ui.lerpDouble(rest, width - 2 * _inset, _open.value)!);
  }

  Size _measure(BoxConstraints constraints, ChildLayouter layoutChild) {
    final [text, leading, footer, trailing] = getChildrenAsList();
    final width = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: width);
    final lead = layoutChild(leading, loose);
    final trail = layoutChild(trailing, loose);
    final foot = layoutChild(
      footer,
      BoxConstraints(maxWidth: math.max(0.0, width - lead.width - trail.width - 2 * _rowGap)),
    );
    final field = layoutChild(text, BoxConstraints.tightFor(width: _textWidth(width, lead.width, trail.width)));
    final keys = math.max(math.max(lead.height, trail.height), foot.height);
    final height = ui.lerpDouble(math.max(field.height, keys), field.height + _rows + keys, _open.value)!;
    return constraints.constrain(Size(width, height));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _measure(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  void performLayout() {
    size = _measure(constraints, ChildLayoutHelper.layoutChild);
    final [text, leading, footer, trailing] = getChildrenAsList();
    onRestWidthChanged?.call(_restWidth(size.width, leading.size.width, trailing.size.width));
    final t = _open.value;
    void place(RenderBox child, double x, double y) =>
        (child.parentData! as _ComposerRowsParentData).offset = Offset(x, y);
    final restX = leading.size.width > 0 ? leading.size.width + _gap : 0.0;
    final keys = math.max(math.max(leading.size.height, trailing.size.height), footer.size.height);
    final restTop = math.max(0.0, math.max(text.size.height, keys) - text.size.height);
    place(text, ui.lerpDouble(restX, _inset, t)!, ui.lerpDouble(restTop, 0, t)!);
    // On one centre line, whatever their heights.
    double centred(RenderBox child) => size.height - keys + (keys - child.size.height) / 2;
    place(leading, 0, centred(leading));
    place(footer, leading.size.width + _rowGap, centred(footer));
    place(trailing, size.width - trailing.size.width, centred(trailing));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in getChildrenAsList()) {
      if (child == childAfter(childAfter(firstChild!)!) && _open.value == 0) continue;
      context.paintChild(child, (child.parentData! as _ComposerRowsParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final footer = childAfter(childAfter(firstChild!)!);
    for (final child in getChildrenAsList().reversed) {
      if (child == footer && !_footerLive) continue;
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as _ComposerRowsParentData).offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final footer = childAfter(childAfter(firstChild!)!);
    for (final child in getChildrenAsList()) {
      if (child != footer || _footerLive) visitor(child);
    }
  }
}

/// What the right-hand key does.
enum _KeyMode {
  /// ↑ send.
  send,

  /// ■ stop the running turn.
  stopRun,

  /// 🎙 start dictating (draft empty).
  mic,

  /// ■ stop dictating and keep the text.
  stopVoice,
}

/// 40 圆键:↑ 发送 / ■ 停止(实心主色);🎙 麦克风是 ＋ 键那样的淡底圆。
/// 禁用时是 onSurface 12% 的底。
class _SendButton extends StatefulWidget {
  const _SendButton({
    required this.mode,
    required this.busy,
    required this.enabled,
    required this.onTap,
    this.onLongPress,
    this.quiet = false,
    this.sendLabel,
  });

  final _KeyMode mode;

  /// In place of 发送, for what sending does just now.
  final String? sendLabel;

  /// Drawn like the mic key (something else on screen is primary).
  final bool quiet;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_SendButton> createState() => _SendButtonState();
}

class _SendButtonState extends State<_SendButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final fluid = AppMotion.fluid(context);
    final enabled = widget.enabled && !widget.busy;
    final mode = widget.mode;
    final themeStyle = DshThemeStyle.of(context);
    final sendStyle = themeStyle.components.sendButtonStyle;
    final inkMic = mode == _KeyMode.mic && sendStyle == ThemeSendButtonStyle.ink;
    final tonalKey = sendStyle == ThemeSendButtonStyle.tonal;
    final outlinedKey = sendStyle == ThemeSendButtonStyle.outlined;
    final mic = mode == _KeyMode.mic || widget.quiet;
    final active = enabled || widget.busy;
    final bg = inkMic
        ? colors.onSurface
        : mic
        ? colors.onSurface.withValues(alpha: 0.06)
        : active
        ? (themeStyle.sendButton ??
              (outlinedKey
                  ? Colors.transparent
                  : tonalKey
                  ? colors.primaryContainer
                  : colors.primary))
        : colors.onSurface.withValues(alpha: 0.12);
    final fg = inkMic
        ? colors.surface
        : mic
        ? colors.onSurface
        : active
        ? (themeStyle.onSendButton ??
              (outlinedKey
                  ? colors.primary
                  : tonalKey
                  ? colors.onPrimaryContainer
                  : colors.onPrimary))
        : colors.onSurface.withValues(alpha: 0.38);
    // The outline belongs to the filled state: the mic and the disabled key keep their own look.
    final outline = outlinedKey && !inkMic && !mic && active
        ? BorderSide(color: colors.primary, width: 1.5)
        : BorderSide.none;
    final keyShape = themeStyle.keyShape;
    final (icon, size, label) = switch (mode) {
      _KeyMode.send => (AppIcons.send, 20.0, widget.sendLabel ?? l10n.commonSend),
      _KeyMode.stopRun => (AppIcons.stopGenerating, 18.0, l10n.chatStopGenerating),
      _KeyMode.mic => (AppIcons.voice, 20.0, l10n.chatVoiceInput),
      _KeyMode.stopVoice => (AppIcons.stopGenerating, 18.0, l10n.chatStopVoiceInput),
    };
    final button = Semantics(
      button: true,
      enabled: enabled,
      label: widget.busy && mode == _KeyMode.stopRun ? l10n.commonStopping : label,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: enabled ? widget.onTap : null,
          onLongPress: widget.onLongPress == null
              ? null
              : () {
                  setState(() => _pressed = false);
                  Feel.press();
                  widget.onLongPress!();
                },
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.9 : 1,
            duration: fluid && !_pressed ? AppMotion.thumbCurve.duration : AppMotion.of(context, AppMotion.press),
            curve: fluid && !_pressed ? AppMotion.thumbCurve : AppMotion.std,
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.quick),
              width: _keySize,
              height: _keySize,
              decoration: keyShape != null
                  ? ShapeDecoration(
                      color: bg,
                      shape: keyShape.copyWith(side: outline),
                    )
                  : outlinedKey
                  ? BoxDecoration(color: bg, shape: BoxShape.circle, border: Border.fromBorderSide(outline))
                  : BoxDecoration(color: bg, shape: BoxShape.circle),
              child: AnimatedSwitcher(
                duration: fluid ? AppMotion.standard : AppMotion.of(context, AppMotion.quick),
                switchInCurve: fluid ? Curves.linear : AppMotion.enter,
                switchOutCurve: Curves.linear,
                transitionBuilder: (child, anim) =>
                    fluid ? _FluidKeySwap(animation: anim, child: child) : ScaleTransition(scale: anim, child: child),
                child: widget.busy
                    ? fluid
                          ? Center(
                              key: const ValueKey('busy'),
                              child: QuietArc(size: 16, color: fg),
                            )
                          : Padding(
                              key: const ValueKey('busy'),
                              padding: const EdgeInsets.all(11),
                              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                            )
                    : Icon(icon, key: ValueKey(mode), size: size, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
    if (!isDesktop) return button;
    return Tooltip(
      message: widget.busy && mode == _KeyMode.stopRun ? l10n.commonStopping : label,
      waitDuration: const Duration(milliseconds: 500),
      child: button,
    );
  }
}

/// The fluid send key's icon swap: the plane that was sent flies off up and to the
/// right, and what comes next pops in on a spring.
class _FluidKeySwap extends StatelessWidget {
  const _FluidKeySwap({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  static const _flight = 16.0;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final v = animation.value.clamp(0.0, 1.0);
      final leaving = animation.status == AnimationStatus.reverse;
      final flies = leaving && this.child.key == const ValueKey(_KeyMode.send);
      final away = flies ? _flight * Curves.easeIn.transform(1 - v) : 0.0;
      final scale = flies
          ? 1.0
          : leaving
          ? 0.4 + 0.6 * v
          : 0.4 + 0.6 * AppMotion.thumbCurve.transform(v);
      return Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(away, -away),
          child: Transform.scale(scale: scale, child: child),
        ),
      );
    },
  );
}
