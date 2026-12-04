// Companion room appearance: per-room accent color, brightness, and backdrop
// (ambient gradient, classic underwater scene, curated mood scenes, or a custom
// image stored inside the app's support directory). Persisted in SharedPreferences.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefsKey = 'companion_room_appearance_v1';

/// Light/dark preference for the companion room and its subpages.
enum CompanionBrightness { dark, light, system }

/// Accent choice for the companion room. [follow] inherits the app's own accent.
enum CompanionAccentChoice { follow, mist, daiqing, dusk, turquoise, amber, graphite, custom }

/// Backdrop style behind the Live2D stage and across the room's tabs.
enum CompanionBackdropKind { theme, water, scene, image }

/// Curated pure-gradient mood backdrops (zero bundled raster weight).
enum CompanionScenePreset { aurora, sunset, forest, sakura }

@immutable
class CompanionAppearance {
  const CompanionAppearance({
    this.brightness = CompanionBrightness.dark,
    this.accent = CompanionAccentChoice.follow,
    this.customHue = 225,
    this.backdrop = CompanionBackdropKind.theme,
    this.scene = CompanionScenePreset.aurora,
    this.imagePath,
    this.imageBlur = 6.0,
    this.imageDim = 0.28,
  });

  factory CompanionAppearance.fromJson(Map<String, Object?> json) {
    T pick<T extends Enum>(List<T> values, Object? raw, T fallback) {
      if (raw is String) {
        for (final value in values) {
          if (value.name == raw) return value;
        }
      }
      return fallback;
    }

    final rawHue = json['customHue'];
    final rawBlur = json['imageBlur'];
    final rawDim = json['imageDim'];
    final rawImage = json['imagePath'];
    return CompanionAppearance(
      brightness: pick(CompanionBrightness.values, json['brightness'], CompanionBrightness.dark),
      accent: pick(CompanionAccentChoice.values, json['accent'], CompanionAccentChoice.follow),
      customHue: rawHue is num ? rawHue.toDouble().clamp(0.0, 360.0) : 225,
      backdrop: pick(CompanionBackdropKind.values, json['backdrop'], CompanionBackdropKind.theme),
      scene: pick(CompanionScenePreset.values, json['scene'], CompanionScenePreset.aurora),
      imagePath: rawImage is String && rawImage.isNotEmpty ? rawImage : null,
      imageBlur: rawBlur is num ? rawBlur.toDouble().clamp(0.0, 24.0) : 6.0,
      imageDim: rawDim is num ? rawDim.toDouble().clamp(0.0, 0.68) : 0.28,
    );
  }

  final CompanionBrightness brightness;
  final CompanionAccentChoice accent;

  /// Custom OKLCH hue in degrees [0, 360) when [accent] is [CompanionAccentChoice.custom].
  final double customHue;
  final CompanionBackdropKind backdrop;
  final CompanionScenePreset scene;

  /// Absolute path to the app-owned copy of the user's chosen backdrop image.
  final String? imagePath;

  /// Gaussian blur sigma applied to the custom image backdrop [0, 24].
  final double imageBlur;

  /// Scrim opacity layered over the custom image backdrop [0, 0.68].
  final double imageDim;

  /// True when the Flutter layer draws the backdrop behind a transparent stage WebView.
  bool get usesCustomStageBackdrop => backdrop != CompanionBackdropKind.water;

  /// True when the custom image mode has a usable file path configured.
  bool get hasImage => imagePath != null && imagePath!.isNotEmpty;

  /// Resolves the effective [Brightness] given the device's [platformBrightness].
  /// The classic underwater scene stays dark so the water and sunlight stay legible.
  Brightness resolveBrightness(Brightness platformBrightness) {
    if (backdrop == CompanionBackdropKind.water) return Brightness.dark;
    return switch (brightness) {
      CompanionBrightness.dark => Brightness.dark,
      CompanionBrightness.light => Brightness.light,
      CompanionBrightness.system => platformBrightness,
    };
  }

  CompanionAppearance copyWith({
    CompanionBrightness? brightness,
    CompanionAccentChoice? accent,
    double? customHue,
    CompanionBackdropKind? backdrop,
    CompanionScenePreset? scene,
    String? imagePath,
    bool clearImage = false,
    double? imageBlur,
    double? imageDim,
  }) => CompanionAppearance(
    brightness: brightness ?? this.brightness,
    accent: accent ?? this.accent,
    customHue: customHue ?? this.customHue,
    backdrop: backdrop ?? this.backdrop,
    scene: scene ?? this.scene,
    imagePath: clearImage ? null : (imagePath ?? this.imagePath),
    imageBlur: imageBlur ?? this.imageBlur,
    imageDim: imageDim ?? this.imageDim,
  );

  Map<String, Object?> toJson() => {
    'brightness': brightness.name,
    'accent': accent.name,
    'customHue': customHue,
    'backdrop': backdrop.name,
    'scene': scene.name,
    if (imagePath != null) 'imagePath': imagePath,
    'imageBlur': imageBlur,
    'imageDim': imageDim,
  };

  @override
  bool operator ==(Object other) =>
      other is CompanionAppearance &&
      other.brightness == brightness &&
      other.accent == accent &&
      other.customHue == customHue &&
      other.backdrop == backdrop &&
      other.scene == scene &&
      other.imagePath == imagePath &&
      other.imageBlur == imageBlur &&
      other.imageDim == imageDim;

  @override
  int get hashCode => Object.hash(brightness, accent, customHue, backdrop, scene, imagePath, imageBlur, imageDim);
}

class CompanionAppearanceController extends Notifier<CompanionAppearance> {
  static int _importSeq = 0;
  bool _mutated = false;

  @override
  CompanionAppearance build() {
    unawaited(_load());
    return const CompanionAppearance();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || _mutated || !ref.mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return;
      var loaded = CompanionAppearance.fromJson(decoded);
      if (loaded.imagePath case final path? when !File(path).existsSync()) {
        loaded = loaded.copyWith(
          clearImage: true,
          backdrop: loaded.backdrop == CompanionBackdropKind.image ? CompanionBackdropKind.theme : null,
        );
      }
      if (!_mutated && ref.mounted) state = loaded;
    } on Object {
      // Unreadable preferences fall back to the default appearance.
    }
  }

  Future<bool> _apply(CompanionAppearance next) async {
    _mutated = true;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
    } on Object {
      // Keep the in-memory selection even if storage is unavailable.
      return false;
    }
  }

  Future<void> setBrightness(CompanionBrightness brightness) => _apply(state.copyWith(brightness: brightness));

  Future<void> setAccent(CompanionAccentChoice accent) => _apply(state.copyWith(accent: accent));

  Future<void> setCustomHue(double hue) =>
      _apply(state.copyWith(accent: CompanionAccentChoice.custom, customHue: hue.clamp(0.0, 360.0)));

  Future<void> setBackdrop(CompanionBackdropKind backdrop) => _apply(state.copyWith(backdrop: backdrop));

  Future<void> setScene(CompanionScenePreset scene) =>
      _apply(state.copyWith(backdrop: CompanionBackdropKind.scene, scene: scene));

  Future<void> setImageBlur(double blur) => _apply(state.copyWith(imageBlur: blur.clamp(0.0, 24.0)));

  Future<void> setImageDim(double dim) => _apply(state.copyWith(imageDim: dim.clamp(0.0, 0.68)));

  static const _maxImageBytes = 32 * 1024 * 1024;

  /// Copies [source] into the app's support directory so the backdrop survives
  /// gallery/picker cleanup, verifies it can be decoded, and activates
  /// [CompanionBackdropKind.image]. Leaves the previous wallpaper untouched if
  /// the candidate is unreadable or corrupt.
  Future<bool> importImage(File source, {@visibleForTesting Directory? supportDir}) async {
    File? target;
    try {
      if (!await source.exists()) return false;
      final length = await source.length();
      if (length <= 0 || length > _maxImageBytes) return false;
      final ext = _safeImageExtension(source.path);
      final support = supportDir ?? await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/companion');
      if (!await dir.exists()) await dir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      target = File('${dir.path}/backdrop_${stamp}_${++_importSeq}$ext');
      await source.copy(target.path);
      if (!await _canDecodeImage(target)) {
        await _deleteQuietly(target);
        return false;
      }
      final previous = state.imagePath;
      final persisted = await _apply(state.copyWith(backdrop: CompanionBackdropKind.image, imagePath: target.path));
      if (persisted && previous != null && previous != target.path) {
        unawaited(_deleteIfOwned(previous, dir.path));
      }
      return true;
    } on Object {
      if (target != null) unawaited(_deleteQuietly(target));
      return false;
    }
  }

  Future<void> clearImage() async {
    final previous = state.imagePath;
    final persisted = await _apply(
      state.copyWith(
        clearImage: true,
        backdrop: state.backdrop == CompanionBackdropKind.image ? CompanionBackdropKind.theme : null,
      ),
    );
    if (persisted && previous != null) {
      try {
        final support = await getApplicationSupportDirectory();
        await _deleteIfOwned(previous, '${support.path}/companion');
      } on Object {
        // Ignore cleanup failures.
      }
    }
  }

  Future<void> reset() async {
    final previous = state.imagePath;
    final persisted = await _apply(const CompanionAppearance());
    if (persisted && previous != null) {
      try {
        final support = await getApplicationSupportDirectory();
        await _deleteIfOwned(previous, '${support.path}/companion');
      } on Object {
        // Ignore cleanup failures.
      }
    }
  }

  static Future<bool> _canDecodeImage(File file) async {
    ui.Codec? codec;
    ui.FrameInfo? frame;
    try {
      final bytes = await file.readAsBytes();
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
      frame = await codec.getNextFrame();
      return frame.image.width > 0 && frame.image.height > 0;
    } on Object {
      return false;
    } finally {
      frame?.image.dispose();
      codec?.dispose();
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // Best-effort cleanup.
    }
  }

  static Future<void> _deleteIfOwned(String path, String ownerDir) async {
    try {
      final normalizedPath = path.replaceAll('\\', '/');
      final normalizedDir = ownerDir.replaceAll('\\', '/');
      if (!normalizedPath.startsWith('$normalizedDir/backdrop_')) return;
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on Object {
      // Best-effort cleanup.
    }
  }

  static String _safeImageExtension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return '.jpg';
    final ext = path.substring(dot).toLowerCase();
    return switch (ext) {
      '.png' || '.jpg' || '.jpeg' || '.webp' => ext,
      _ => '.jpg',
    };
  }
}
