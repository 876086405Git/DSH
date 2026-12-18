// Visual drop zone for desktop file drag-and-drop.
//
// Registers with [DesktopFileDrop] only while this screen is visible (not
// hidden in an offstage DesktopFrame tab) and on top of its Navigator stack.

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../file_drop.dart';
import '../platform.dart';

class DesktopDropOverlay extends StatefulWidget {
  const DesktopDropOverlay({
    super.key,
    required this.enabled,
    required this.onDrop,
    required this.child,
    this.imagesOnly = false,
  });

  final bool enabled;
  final bool imagesOnly;
  final ValueChanged<List<String>> onDrop;
  final Widget child;

  @override
  State<DesktopDropOverlay> createState() => _DesktopDropOverlayState();
}

class _DesktopDropOverlayState extends State<DesktopDropOverlay> {
  final _id = Object();
  bool _registered = false;

  void _syncRegistration() {
    if (!mounted) return;
    final active =
        isDesktop && widget.enabled && TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    if (active) {
      DesktopFileDrop.instance.register(DesktopDropTargetEntry(id: _id, onDrop: _handleDrop));
      _registered = true;
    } else if (_registered) {
      DesktopFileDrop.instance.unregister(_id);
      _registered = false;
    }
  }

  void _handleDrop(List<String> paths) {
    if (!mounted || !widget.enabled) return;
    widget.onDrop(paths);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRegistration();
  }

  @override
  void didUpdateWidget(DesktopDropOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled || oldWidget.onDrop != widget.onDrop) {
      _syncRegistration();
    }
  }

  @override
  void dispose() {
    if (_registered) {
      DesktopFileDrop.instance.unregister(_id);
      _registered = false;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: ValueListenableBuilder<DesktopDropHover>(
            valueListenable: DesktopFileDrop.instance.hover,
            builder: (context, hover, _) {
              final visible = widget.enabled && hover.active && identical(hover.targetId, _id);
              final duration = AppMotion.of(context, AppMotion.quick);
              return IgnorePointer(
                child: AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: AppMotion.std,
                  switchOutCurve: AppMotion.std,
                  child: visible
                      ? _DropCurtain(
                          key: const ValueKey('drop-curtain'),
                          count: hover.count,
                          imagesOnly: widget.imagesOnly,
                        )
                      : const SizedBox.shrink(key: ValueKey('drop-idle')),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DropCurtain extends StatelessWidget {
  const _DropCurtain({super.key, required this.count, required this.imagesOnly});

  final int count;
  final bool imagesOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final title = count > 0 ? l10n.desktopDropTitleCount(count) : l10n.desktopDropTitle;
    final subtitle = imagesOnly ? l10n.desktopDropImagesOnlyHint : l10n.desktopDropHint;

    return ColoredBox(
      color: scheme.surface.withValues(alpha: dark ? 0.86 : 0.90),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.45), width: 1.5),
            color: scheme.primary.withValues(alpha: dark ? 0.08 : 0.05),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const CircleBorder(),
                    color: scheme.primaryContainer.withValues(alpha: 0.9),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Icon(
                      imagesOnly ? AppIcons.gallery : AppIcons.files,
                      size: 26,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
