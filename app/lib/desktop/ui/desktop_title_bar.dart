// The window's top 40: part of the backdrop, not a bar on it. The sidebar's key on the
// left, the search in the middle, the window's own keys on the right.
//
// ```
//   [▣]                 ( ⌕ 搜索对话        Ctrl K )                  —   ▢   ✕
// ```

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import 'desktop_bits.dart';
import 'window_controls.dart';

class DesktopTitleBar extends ConsumerWidget {
  const DesktopTitleBar({
    super.key,
    required this.folded,
    this.bare = false,
    required this.onFold,
    required this.onSearch,
    required this.searchKeys,
  });

  static const height = 40.0;

  /// Where the sidebar's key stands: on the line the sidebar's icons stand on.
  static const foldKeyCentre = 34.0;

  final bool folded;

  /// Only the window's keys (the first run has nothing to fold or search).
  final bool bare;
  final VoidCallback onFold;
  final VoidCallback onSearch;

  /// How the search shortcut reads on this system.
  final String searchKeys;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, window = ref.watch(windowControlsProvider);
    // macOS draws its own three lights in the corner.
    final lead = window.drawsKeys ? 0.0 : 72.0;
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('desktop-title-drag-area'),
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => window.startDragging(),
              onDoubleTap: window.toggleMaximize,
            ),
          ),
          if (!bare) ...[
            Positioned(
              left: lead + foldKeyCentre - DesktopKey.defaultSize / 2,
              top: (height - DesktopKey.defaultSize) / 2,
              child: DesktopKey(
                icon: AppIcons.sidebar,
                tooltip: folded ? l10n.desktopUnfoldSidebar : l10n.desktopFoldSidebar,
                onPressed: onFold,
              ),
            ),
            Align(
              child: _SearchField(label: l10n.shellSearchChats, keys: searchKeys, onTap: onSearch),
            ),
          ],
          if (window.drawsKeys) Positioned(right: 0, top: 0, bottom: 0, child: _WindowKeys(window: window)),
        ],
      ),
    );
  }
}

/// A quiet field that opens the search: says what it does and how to get there by keys.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.label, required this.keys, required this.onTap});

  final String label;
  final String keys;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final hairline =
        DshSurfaces.maybeOf(context)?.card.hairline ??
        scheme.outlineVariant.withValues(alpha: dark ? 0.30 : 0.45);
    final restFill = dark ? Colors.white.withValues(alpha: 0.055) : Colors.white.withValues(alpha: 0.56);
    final hoverBorderColor = Color.alphaBlend(
      scheme.primary.withValues(alpha: dark ? 0.28 : 0.22),
      hairline,
    );
    final width = (MediaQuery.sizeOf(context).width * 0.32).clamp(220.0, 380.0);
    return Tooltip(
      message: '$label  $keys',
      waitDuration: const Duration(milliseconds: 600),
      child: DesktopHover(
        key: const ValueKey('desktop-title-search'),
        onTap: onTap,
        semanticLabel: label,
        borderRadius: AppShape.radiusSm,
        rest: restFill,
        border: BorderSide(color: hairline, width: 0.5),
        hoverBorder: BorderSide(color: hoverBorderColor, width: 0.5),
        duration: const Duration(milliseconds: 120),
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          width: width,
          height: 28,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Icon(AppIcons.search, size: 15, color: colors.textTertiary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                  ),
                ),
                KeyCaps(keys),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowKeys extends StatelessWidget {
  const _WindowKeys({required this.window});

  final WindowControls window;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ValueListenableBuilder<bool>(
      valueListenable: window.maximized,
      builder: (context, maximized, _) => Row(
        children: [
          _WindowKey(
            key: const ValueKey('desktop-window-minimize'),
            glyph: _Glyph.minimize,
            tooltip: l10n.desktopMinimize,
            onTap: window.minimize,
          ),
          _WindowKey(
            key: const ValueKey('desktop-window-maximize'),
            glyph: maximized ? _Glyph.restore : _Glyph.maximize,
            tooltip: maximized ? l10n.desktopRestore : l10n.desktopMaximize,
            onTap: window.toggleMaximize,
          ),
          _WindowKey(
            key: const ValueKey('desktop-window-close'),
            glyph: _Glyph.close,
            tooltip: l10n.desktopClose,
            onTap: window.close,
            closing: true,
          ),
        ],
      ),
    );
  }
}

enum _Glyph { minimize, maximize, restore, close }

/// Windows' own proportions (46 × the bar, 10 px glyphs of hairlines), so the corner reads
/// as the system's; the close key turns the system's red under the pointer.
class _WindowKey extends StatefulWidget {
  const _WindowKey({super.key, required this.glyph, required this.tooltip, required this.onTap, this.closing = false});

  final _Glyph glyph;
  final String tooltip;
  final VoidCallback onTap;
  final bool closing;

  @override
  State<_WindowKey> createState() => _WindowKeyState();
}

class _WindowKeyState extends State<_WindowKey> {
  bool _hover = false;
  bool _down = false;

  /// Windows 11 close button hover and pressed reds.
  static const _closeHover = Color(0xFFE81123);
  static const _closePressed = Color(0xFFC42B1C);
  static const _hoverDuration = Duration(milliseconds: 120);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final fill = widget.closing
        ? _down
              ? _closePressed
              : _hover
              ? _closeHover
              : const Color(0x00E81123)
        : scheme.onSurface.withValues(
            alpha: _down
                ? (dark ? 0.13 : 0.095)
                : _hover
                ? (dark ? 0.08 : 0.055)
                : 0,
          );
    final ink = widget.closing && (_hover || _down)
        ? Colors.white
        : scheme.onSurface.withValues(
            alpha: (_hover || _down) ? (dark ? 0.96 : 0.94) : (dark ? 0.84 : 0.80),
          );
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = _down = false),
          child: GestureDetector(
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTap: () {
              setState(() => _down = false);
              widget.onTap();
            },
            child: RepaintBoundary(
              child: AnimatedContainer(
                duration: AppMotion.of(context, _hoverDuration),
                curve: AppMotion.std,
                width: 46,
                height: DesktopTitleBar.height,
                color: fill,
                child: CustomPaint(painter: _GlyphPainter(widget.glyph, ink)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final c = size.center(Offset.zero);
    const h = 5.0;
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(c + const Offset(-h, 0.5), c + const Offset(h, 0.5), paint);
      case _Glyph.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: 2 * h, height: 2 * h), const Radius.circular(1.5)),
          paint,
        );
      case _Glyph.restore:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: c + const Offset(-1, 1), width: 8, height: 8),
            const Radius.circular(1.5),
          ),
          paint,
        );
        final back = Path()
          ..moveTo(c.dx - 3, c.dy - 3)
          ..lineTo(c.dx - 3, c.dy - 4)
          ..arcToPoint(Offset(c.dx - 1.5, c.dy - 5.5), radius: const Radius.circular(1.5))
          ..lineTo(c.dx + 4, c.dy - 5.5)
          ..arcToPoint(Offset(c.dx + 5.5, c.dy - 4), radius: const Radius.circular(1.5))
          ..lineTo(c.dx + 5.5, c.dy + 2.5)
          ..arcToPoint(Offset(c.dx + 4, c.dy + 4), radius: const Radius.circular(1.5))
          ..lineTo(c.dx + 3, c.dy + 4);
        canvas.drawPath(back, paint);
      case _Glyph.close:
        paint.strokeCap = StrokeCap.round;
        canvas.drawLine(c + const Offset(-h, -h), c + const Offset(h, h), paint);
        canvas.drawLine(c + const Offset(h, -h), c + const Offset(-h, h), paint);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// Ctrl on Windows and Linux, ⌘ on a Mac.
bool get desktopUsesMeta => defaultTargetPlatform == TargetPlatform.macOS;

/// How [key] with the system's command modifier reads: 「Ctrl K」, 「⌘K」.
String commandKeys(String key) => desktopUsesMeta ? '⌘$key' : 'Ctrl $key';

/// The activator for the system's command modifier and [key].
SingleActivator commandKey(LogicalKeyboardKey key) =>
    SingleActivator(key, control: !desktopUsesMeta, meta: desktopUsesMeta);
