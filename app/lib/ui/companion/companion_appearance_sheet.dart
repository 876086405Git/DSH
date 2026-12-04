// Live-preview appearance sheet for 伙伴小屋: lets the user pick light/dark mode,
// accent color (follow app, 6 curated OKLCH palettes, or custom 360° hue), and
// room backdrop (ambient glow, classic ocean scene, 4 curated scenes, or a
// custom image with blur & scrim controls).

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/appearance_state.dart';
import '../../state/companion_appearance_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/expand_reveal.dart';
import '../common/pressable.dart';
import '../common/segmented_pill.dart';
import '../settings/appearance/hue_slider.dart';
import '../theme/accent.dart';
import '../theme/app_icons.dart';
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';
import '../theme/shapes.dart';
import '../theme/surfaces.dart';
import 'companion_backdrop.dart';

/// Opens the live appearance editor for 伙伴小屋.
Future<void> showCompanionAppearanceSheet(BuildContext context, {String? companionName}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (_) => _CompanionAppearanceSheet(companionName: companionName),
);

/// Short summary shown on the "小屋外观" row in her panel / page.
String companionAppearanceSummary(BuildContext context, CompanionAppearance appearance) {
  final l10n = context.l10n;
  final backdrop = switch (appearance.backdrop) {
    CompanionBackdropKind.theme => l10n.companionBackdropTheme,
    CompanionBackdropKind.water => l10n.companionBackdropWater,
    CompanionBackdropKind.scene => _sceneLabel(l10n, appearance.scene),
    CompanionBackdropKind.image => l10n.companionBackdropImage,
  };
  final accent = switch (appearance.accent) {
    CompanionAccentChoice.follow => l10n.companionAppearanceFollowApp,
    CompanionAccentChoice.custom => l10n.phoneAccentCustom,
    _ => appearance.resolveAccent(AppAccent.mist).label,
  };
  return '$accent · $backdrop';
}

String _sceneLabel(L10n l10n, CompanionScenePreset scene) => switch (scene) {
  CompanionScenePreset.aurora => l10n.companionSceneAurora,
  CompanionScenePreset.sunset => l10n.companionSceneSunset,
  CompanionScenePreset.forest => l10n.companionSceneForest,
  CompanionScenePreset.sakura => l10n.companionSceneSakura,
};

class _CompanionAppearanceSheet extends ConsumerStatefulWidget {
  const _CompanionAppearanceSheet({this.companionName});

  final String? companionName;

  @override
  ConsumerState<_CompanionAppearanceSheet> createState() => _CompanionAppearanceSheetState();
}

class _CompanionAppearanceSheetState extends ConsumerState<_CompanionAppearanceSheet> {
  bool _pickingImage = false;

  Future<void> _pickImage() async {
    if (_pickingImage) return;
    setState(() => _pickingImage = true);
    try {
      final picked = await FilePicker.pickFile(type: FileType.image);
      final path = picked?.path;
      if (path == null || !mounted) return;
      final ok = await ref.read(companionAppearanceProvider.notifier).importImage(File(path));
      if (!mounted) return;
      if (ok) {
        Feel.tick();
      } else {
        showBriefNotice(context, context.l10n.companionBackdropImageFailed);
      }
    } on Object {
      if (mounted) showBriefNotice(context, context.l10n.companionBackdropImageFailed);
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final appearance = ref.watch(companionAppearanceProvider);
    final controller = ref.read(companionAppearanceProvider.notifier);
    final appAccent = ref.watch(accentProvider);
    final surfaces = DshSurfaces.of(context);
    final previewTheme = companionRoomTheme(
      appearance: appearance,
      appAccent: appAccent,
      platformBrightness: MediaQuery.platformBrightnessOf(context),
      blur: surfaces.blurEnabled,
      fluid: AppMotion.fluid(context),
    );
    final isDefault = appearance == const CompanionAppearance();

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              l10n.companionAppearanceTitle,
              actions: [
                if (!isDefault)
                  TextButton(
                    onPressed: _pickingImage
                        ? null
                        : () {
                            Feel.tick();
                            unawaited(controller.reset());
                          },
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 36),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(l10n.companionAppearanceReset),
                  ),
              ],
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 2, kSheetGutter, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Live room miniature preview ──────────────────────────────
                    Theme(
                      data: previewTheme,
                      child: _RoomPreviewCard(
                        appearance: appearance,
                        name: widget.companionName ?? l10n.companionDefaultName,
                      ),
                    ),
                    const SizedBox(height: 18),

                    // ── Room backdrop ────────────────────────────────────────────
                    _SectionHeading(l10n.companionAppearanceBackdrop),
                    const SizedBox(height: 8),
                    _BackdropKindRow(
                      appearance: appearance,
                      onPick: (kind) {
                        Feel.tick();
                        if (kind == CompanionBackdropKind.image && !appearance.hasImage) {
                          unawaited(_pickImage());
                        } else {
                          unawaited(controller.setBackdrop(kind));
                        }
                      },
                    ),
                    ExpandReveal(
                      open: appearance.backdrop == CompanionBackdropKind.scene,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _ScenePresetGrid(
                          appearance: appearance,
                          selected: appearance.scene,
                          onSelect: (scene) {
                            Feel.tick();
                            unawaited(controller.setScene(scene));
                          },
                        ),
                      ),
                    ),
                    ExpandReveal(
                      open: appearance.backdrop == CompanionBackdropKind.image,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _CustomImageControls(
                          appearance: appearance,
                          picking: _pickingImage,
                          onPick: _pickImage,
                          onClear: () {
                            Feel.tick();
                            unawaited(controller.clearImage());
                          },
                          onBlurChanged: (v) => unawaited(controller.setImageBlur(v)),
                          onDimChanged: (v) => unawaited(controller.setImageDim(v)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // ── Accent color ─────────────────────────────────────────────
                    _SectionHeading(l10n.companionAppearanceTheme),
                    const SizedBox(height: 10),
                    _AccentPaletteStrip(
                      appearance: appearance,
                      appAccent: appAccent,
                      onSelect: (choice) {
                        Feel.tick();
                        unawaited(controller.setAccent(choice));
                      },
                    ),
                    ExpandReveal(
                      open: appearance.accent == CompanionAccentChoice.custom,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: GlassSurface(
                          tier: GlassTier.card,
                          borderRadius: AppShape.radiusMd,
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                          child: HueSlider(
                            hue: appearance.customHue,
                            brightness: previewTheme.brightness,
                            onChanged: (hue) => unawaited(controller.setCustomHue(hue)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // ── Brightness ───────────────────────────────────────────────
                    _SectionHeading(l10n.companionAppearanceBrightness),
                    const SizedBox(height: 8),
                    SegmentedPill<CompanionBrightness>(
                      key: const ValueKey('companion-brightness-pill'),
                      segments: [
                        PillSegment(CompanionBrightness.dark, l10n.commonDark),
                        PillSegment(CompanionBrightness.light, l10n.commonLight),
                        PillSegment(CompanionBrightness.system, l10n.commonFollowSystem),
                      ],
                      selected: appearance.brightness,
                      onChanged: appearance.backdrop == CompanionBackdropKind.water
                          ? null
                          : (value) => unawaited(controller.setBrightness(value)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Text(label, style: groupTitleStyle(context)),
  );
}

/// Miniature live preview of the companion room showing backdrop, top nameplate,
/// her speech card, user bubble, and floating bottom nav.
class _RoomPreviewCard extends StatelessWidget {
  const _RoomPreviewCard({required this.appearance, required this.name});

  final CompanionAppearance appearance;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final cardStyle = companionCardGlass(context);

    return ClipRSuperellipse(
      borderRadius: AppShape.radiusLg,
      child: SizedBox(
        height: 158,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CompanionBackdropSwatch(appearance: appearance),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Mini top nameplate
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: ShapeDecoration(
                        color: DshSurfaces.of(context).chrome.fallbackFill.withValues(alpha: 0.78),
                        shape: StadiumBorder(
                          side: BorderSide(color: DshSurfaces.of(context).chrome.hairline, width: 0.5),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            name,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  // Mini user bubble
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      width: 78,
                      height: 18,
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [scheme.primary, Color.lerp(scheme.primary, scheme.primaryContainer, 0.25)!],
                        ),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(10),
                          topRight: Radius.circular(10),
                          bottomLeft: Radius.circular(10),
                          bottomRight: Radius.circular(4),
                        ),
                      ),
                    ),
                  ),
                  // Mini speech card
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: cardStyle.fallbackFill.withValues(alpha: dark ? 0.84 : 0.88),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cardStyle.hairline, width: 0.6),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 5),
                            Container(
                              width: 34,
                              height: 5,
                              decoration: BoxDecoration(
                                color: scheme.onSurface.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 156,
                          height: 6,
                          decoration: BoxDecoration(
                            color: scheme.onSurface.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Mini floating bottom nav
                  Center(
                    child: Container(
                      width: 172,
                      height: 22,
                      padding: const EdgeInsets.all(2.5),
                      decoration: ShapeDecoration(
                        color: DshSurfaces.of(context).chrome.fallbackFill.withValues(alpha: 0.84),
                        shape: StadiumBorder(
                          side: BorderSide(color: DshSurfaces.of(context).chrome.hairline, width: 0.5),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Container(
                              decoration: ShapeDecoration(
                                color: scheme.primary.withValues(alpha: dark ? 0.24 : 0.16),
                                shape: const StadiumBorder(),
                              ),
                            ),
                          ),
                          const Expanded(child: SizedBox()),
                          const Expanded(child: SizedBox()),
                          const Expanded(child: SizedBox()),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: RoundedSuperellipseBorder(
                    borderRadius: AppShape.radiusLg,
                    side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7), width: 0.7),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackdropKindRow extends StatelessWidget {
  const _BackdropKindRow({required this.appearance, required this.onPick});

  final CompanionAppearance appearance;
  final ValueChanged<CompanionBackdropKind> onPick;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = [
      (CompanionBackdropKind.theme, AppIcons.generating, l10n.companionBackdropTheme),
      (CompanionBackdropKind.water, AppIcons.companionInvite, l10n.companionBackdropWater),
      (CompanionBackdropKind.scene, AppIcons.theme, l10n.companionBackdropScene),
      (CompanionBackdropKind.image, AppIcons.image, l10n.companionBackdropImage),
    ];
    return Row(
      children: [
        for (final (i, (kind, icon, label)) in items.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _BackdropKindCard(
              kind: kind,
              icon: icon,
              label: label,
              appearance: appearance,
              selected: appearance.backdrop == kind,
              onTap: () => onPick(kind),
            ),
          ),
        ],
      ],
    );
  }
}

class _BackdropKindCard extends StatelessWidget {
  const _BackdropKindCard({
    required this.kind,
    required this.icon,
    required this.label,
    required this.appearance,
    required this.selected,
    required this.onTap,
  });

  final CompanionBackdropKind kind;
  final IconData icon;
  final String label;
  final CompanionAppearance appearance;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview = appearance.copyWith(backdrop: kind);
    final duration = AppMotion.of(context, AppMotion.quick);

    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: duration,
            height: 54,
            decoration: ShapeDecoration(
              shape: RoundedSuperellipseBorder(
                borderRadius: AppShape.radiusMd,
                side: BorderSide(
                  color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.55),
                  width: selected ? 1.8 : 0.6,
                ),
              ),
            ),
            padding: const EdgeInsets.all(2),
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(AppShape.md - 2),
              child: CompanionBackdropSwatch(
                appearance: preview,
                child: Center(
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.24),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, size: 14, color: Colors.white.withValues(alpha: 0.92)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedDefaultTextStyle(
              duration: duration,
              style: theme.textTheme.labelSmall!.copyWith(
                color: selected ? scheme.primary : DshColors.of(context).textTertiary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              child: Text(label, maxLines: 1),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScenePresetGrid extends StatelessWidget {
  const _ScenePresetGrid({required this.appearance, required this.selected, required this.onSelect});

  final CompanionAppearance appearance;
  final CompanionScenePreset selected;
  final ValueChanged<CompanionScenePreset> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = AppMotion.of(context, AppMotion.quick);

    return Row(
      children: [
        for (final (i, preset) in CompanionScenePreset.values.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Pressable(
              onTap: () => onSelect(preset),
              semanticLabel: _sceneLabel(l10n, preset),
              child: AnimatedContainer(
                duration: duration,
                height: 66,
                decoration: ShapeDecoration(
                  shape: RoundedSuperellipseBorder(
                    borderRadius: AppShape.radiusMd,
                    side: BorderSide(
                      color: selected == preset ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5),
                      width: selected == preset ? 1.8 : 0.6,
                    ),
                  ),
                ),
                padding: const EdgeInsets.all(2),
                child: ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(AppShape.md - 2),
                  child: CompanionBackdropSwatch(
                    appearance: appearance.copyWith(backdrop: CompanionBackdropKind.scene, scene: preset),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(7, 4, 6, 5),
                        child: Text(
                          _sceneLabel(l10n, preset),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.brightness == Brightness.dark ? Colors.white : scheme.onSurface,
                            fontWeight: FontWeight.w600,
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CustomImageControls extends StatelessWidget {
  const _CustomImageControls({
    required this.appearance,
    required this.picking,
    required this.onPick,
    required this.onClear,
    required this.onBlurChanged,
    required this.onDimChanged,
  });

  final CompanionAppearance appearance;
  final bool picking;
  final VoidCallback onPick;
  final VoidCallback onClear;
  final ValueChanged<double> onBlurChanged;
  final ValueChanged<double> onDimChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final hasImage = appearance.hasImage;

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusMd,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: picking ? null : onPick,
                  icon: Icon(AppIcons.gallery, size: 17),
                  label: Text(hasImage ? l10n.companionBackdropChangeImage : l10n.companionBackdropPickImage),
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 40),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
              if (hasImage) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: picking ? null : onClear,
                  style: OutlinedButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 40),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: colors.danger,
                    side: BorderSide(color: colors.danger.withValues(alpha: 0.4)),
                  ),
                  child: Text(l10n.companionBackdropClearImage),
                ),
              ],
            ],
          ),
          if (hasImage) ...[
            const SizedBox(height: 12),
            _SliderRow(
              label: l10n.companionBackdropBlur,
              valueText: '${appearance.imageBlur.round()}',
              value: appearance.imageBlur,
              min: 0,
              max: 24,
              onChanged: onBlurChanged,
            ),
            const SizedBox(height: 4),
            _SliderRow(
              label: l10n.companionBackdropDim,
              valueText: '${(appearance.imageDim * 100).round()}%',
              value: appearance.imageDim,
              min: 0,
              max: 0.68,
              onChanged: onDimChanged,
            ),
          ],
          if (!hasImage)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'PNG / JPG / WebP',
                style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
              ),
            ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(label, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
            ),
            child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
          ),
        ),
      ],
    );
  }
}

class _AccentPaletteStrip extends StatelessWidget {
  const _AccentPaletteStrip({
    required this.appearance,
    required this.appAccent,
    required this.onSelect,
  });

  final CompanionAppearance appearance;
  final AppAccent appAccent;
  final ValueChanged<CompanionAccentChoice> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final brightness = Theme.of(context).brightness;
    final choices = <(CompanionAccentChoice, String, Color?, bool)>[
      (CompanionAccentChoice.follow, l10n.companionAppearanceFollowApp, appAccent.seedFor(brightness), false),
      (CompanionAccentChoice.mist, AppAccent.mist.label, AppAccent.mist.seedFor(brightness), false),
      (CompanionAccentChoice.daiqing, AppAccent.daiqing.label, AppAccent.daiqing.seedFor(brightness), false),
      (CompanionAccentChoice.dusk, AppAccent.dusk.label, AppAccent.dusk.seedFor(brightness), false),
      (CompanionAccentChoice.turquoise, AppAccent.turquoise.label, AppAccent.turquoise.seedFor(brightness), false),
      (CompanionAccentChoice.amber, AppAccent.amber.label, AppAccent.amber.seedFor(brightness), false),
      (CompanionAccentChoice.graphite, AppAccent.graphite.label, AppAccent.graphite.seedFor(brightness), false),
      (CompanionAccentChoice.custom, l10n.phoneAccentCustom, null, true),
    ];

    Widget rowOf(List<(CompanionAccentChoice, String, Color?, bool)> row) => Row(
      children: [
        for (final (choice, label, color, rainbow) in row)
          Expanded(
            child: _AccentDotChoice(
              label: label,
              color: rainbow
                  ? AppAccent.guardedSeed(AppAccent.hueColor(appearance.customHue % 360), brightness)
                  : color!,
              rainbow: rainbow,
              selected: appearance.accent == choice,
              onTap: () => onSelect(choice),
            ),
          ),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        rowOf(choices.sublist(0, 4)),
        const SizedBox(height: 12),
        rowOf(choices.sublist(4, 8)),
      ],
    );
  }
}

class _AccentDotChoice extends StatelessWidget {
  const _AccentDotChoice({
    required this.label,
    required this.color,
    required this.rainbow,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool rainbow;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = AppMotion.of(context, AppMotion.quick);
    final onDot = ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : Colors.black87;

    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: duration,
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.45),
                width: selected ? 1.8 : 0.7,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: rainbow ? null : color,
                gradient: rainbow
                    ? const SweepGradient(
                        colors: [
                          Color(0xFFE07A7A),
                          Color(0xFFE5B96F),
                          Color(0xFF75BA96),
                          Color(0xFF6BA6D9),
                          Color(0xFFA788D6),
                          Color(0xFFE07A7A),
                        ],
                      )
                    : null,
              ),
              child: AnimatedSwitcher(
                duration: duration,
                child: selected
                    ? Icon(AppIcons.selected, key: const ValueKey('on'), size: 15, color: onDot)
                    : const SizedBox.shrink(key: ValueKey('off')),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: selected ? scheme.primary : DshColors.of(context).textTertiary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
