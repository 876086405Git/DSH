// What the desktop screens are made of: a surface that answers the pointer and the
// keyboard, a small key, key caps.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/theme/theme.dart';
import 'right_click.dart';

/// The fill under a hovered row or key: the same faint ink in every place.
Color desktopHoverFill(BuildContext context, {bool pressed = false}) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: pressed ? 0.08 : 0.045);

/// A field set into the page: a touch darker in light, lighter in dark.
Color desktopWell(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.06 : 0.045);
}

/// The ring around whatever the keyboard is on.
Color desktopFocusRing(BuildContext context) => Theme.of(context).colorScheme.primary.withValues(alpha: 0.55);

/// A surface that answers the pointer (fill on hover, a little more while pressed), the
/// keyboard (a ring while focused, Enter and Space press it) and a right click.
class DesktopHover extends StatefulWidget {
  const DesktopHover({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondary,
    this.semanticLabel,
    this.selected = false,
    this.borderRadius = AppShape.radiusSm,
    this.rest,
    this.border,
    this.hoverBorder,
    this.duration,
    this.cursor,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// A right click; where it lands, for a menu.
  final void Function(Offset global)? onSecondary;
  final String? semanticLabel;
  final bool selected;
  final BorderRadius borderRadius;

  /// The fill when nothing is on it.
  final Color? rest;

  /// Quiet hairline border at rest (overridden by the keyboard focus ring when focused).
  final BorderSide? border;

  /// Optional border when hovered or pressed while enabled and unselected.
  final BorderSide? hoverBorder;

  /// Hover/press transition duration; defaults to [AppMotion.quick].
  final Duration? duration;
  final MouseCursor? cursor;

  @override
  State<DesktopHover> createState() => _DesktopHoverState();
}

class _DesktopHoverState extends State<DesktopHover> {
  bool _hover = false;
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final rest = widget.rest ?? Colors.transparent;
    final fill = !enabled || widget.selected
        ? rest
        : _down
        ? Color.alphaBlend(desktopHoverFill(context, pressed: true), rest)
        : _hover
        ? Color.alphaBlend(desktopHoverFill(context), rest)
        : rest;
    final side = _focus
        ? BorderSide(color: desktopFocusRing(context), width: 1.5, strokeAlign: BorderSide.strokeAlignOutside)
        : (enabled && !widget.selected && (_hover || _down) ? widget.hoverBorder : null) ?? widget.border;
    final surface = Semantics(
      button: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: widget.cursor ?? (enabled ? SystemMouseCursors.click : MouseCursor.defer),
        onShowHoverHighlight: (value) => setState(() => _hover = value),
        onShowFocusHighlight: (value) => setState(() => _focus = value),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapCancel: () => setState(() => _down = false),
          onTap: enabled
              ? () {
                  setState(() => _down = false);
                  widget.onTap!();
                }
              : null,
          onSecondaryTapUp: widget.onSecondary == null ? null : (d) => widget.onSecondary!(d.globalPosition),
          child: RepaintBoundary(
            child: AnimatedContainer(
              duration: AppMotion.of(context, widget.duration ?? AppMotion.quick),
              curve: AppMotion.std,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: widget.borderRadius,
                border: side == null ? null : Border.fromBorderSide(side),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
    return widget.onSecondary == null ? surface : TakesRightClick(child: surface);
  }
}

/// A 28 square key with one icon: title bar, sidebar, list headers.
class DesktopKey extends StatelessWidget {
  const DesktopKey({super.key, required this.icon, required this.tooltip, required this.onPressed, this.size = 28});

  static const double defaultSize = 28;

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    waitDuration: const Duration(milliseconds: 500),
    child: DesktopHover(
      onTap: onPressed,
      semanticLabel: tooltip,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: size,
        child: Icon(icon, size: 17, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// 「Ctrl K」 in small caps: what to press, quietly.
class KeyCaps extends StatelessWidget {
  const KeyCaps(this.keys, {super.key});

  final String keys;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final hairline = DshSurfaces.maybeOf(context)?.card.hairline ?? colors.textTertiary.withValues(alpha: 0.28);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: 0.055) : Colors.white.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: hairline, width: 0.5),
      ),
      child: Text(
        keys,
        style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary, fontSize: 10.5)),
      ),
    );
  }
}

/// Shift+Enter breaks the line in any text field with more than one line, whatever its
/// Enter does (sends, mostly). IME composition is never interrupted.
KeyEventResult desktopNewLine(FocusNode node, KeyEvent event) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.enter && key != LogicalKeyboardKey.numpadEnter) return KeyEventResult.ignored;
  if (!HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
  // The field's focus node is built inside its EditableText.
  final editable = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
  if (editable == null || editable.widget.maxLines == 1 || editable.widget.readOnly) return KeyEventResult.ignored;
  final value = editable.textEditingValue;
  if (value.composing.isValid && !value.composing.isCollapsed) return KeyEventResult.ignored;
  final selection = value.selection.isValid ? value.selection : TextSelection.collapsed(offset: value.text.length);
  editable.userUpdateTextEditingValue(
    value
        .replaced(selection, '\n')
        .copyWith(
          selection: TextSelection.collapsed(offset: selection.start + 1),
          composing: TextRange.empty,
        ),
    SelectionChangedCause.keyboard,
  );
  return KeyEventResult.handled;
}

/// Whether the currently focused text editor has an active IME composition (e.g. Pinyin/Kana).
bool desktopImeComposing() {
  final editable = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
  final composing = editable?.textEditingValue.composing;
  return composing != null && composing.isValid && !composing.isCollapsed;
}
