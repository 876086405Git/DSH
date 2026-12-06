// 自定义壁纸的导入（启动画面那条链路，换成壁纸的预算）和持久化：照片 15 MB 以内、
// PNG / JPEG / WebP（动图记成动图）、坏文件拒收、换图删旧文件、取景和观感的读写与回退。只收照片的
// 时候（酒馆背景、鸿蒙）视频也拒收；能播视频的平台收 30 MB 以内的视频，第一帧当 poster、记下有没有
// 声音，图片照旧 15 MB。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/launch/launch_import.dart' show ClipProbe, ClipProber;
import 'package:dsh_app/plugins/native/native_effects.dart';
import 'package:dsh_app/plugins/native/native_file_platform.dart';
import 'package:dsh_app/state/wallpaper_state.dart';
import 'package:dsh_app/wallpaper/custom_wallpaper.dart';
import 'package:dsh_app/wallpaper/wallpaper_import.dart';
import 'package:dsh_app/wallpaper/wallpaper_render.dart' show WallpaperFrame;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class _Platform implements NativeFilePlatform {
  _Platform(this.files, {this.throwing});

  final List<NativeSelectedFile> files;
  final Object? throwing;
  PickFileEffect? asked;
  final cancelled = <String>[];

  @override
  Future<bool> supported() async => true;

  @override
  Future<List<NativeSelectedFile>> pick(PickFileEffect effect) async {
    asked = effect;
    if (throwing != null) throw throwing!;
    return files;
  }

  @override
  Future<void> cancel(String owner) async => cancelled.add(owner);
}

NativeSelectedFile _file(Uint8List bytes, {int? length}) => NativeSelectedFile(
  name: 'pick',
  length: length ?? bytes.length,
  openRead: () => Stream.fromIterable([
    for (var i = 0; i < bytes.length; i += 4096) bytes.sublist(i, i + 4096 > bytes.length ? bytes.length : i + 4096),
  ]),
);

Uint8List _bytes(String path) => File(path).readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wallpaper-import');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Photos only, unless [videos] (the app's wallpaper where clips play).
  WallpaperImport importer(_Platform platform, {bool videos = false, ClipProber? probe}) =>
      WallpaperImport(platform: platform, directory: () async => dir, videos: videos, probeClip: probe);

  group('import', () {
    test('asks the picker for photos only, 15 MB, and keeps a checked copy', () async {
      final platform = _Platform([_file(_bytes(brightFixture))]);
      final (wallpaper, problem) = await importer(platform).pick();
      expect(problem, isNull);
      expect(platform.asked!.images, isTrue);
      expect(platform.asked!.visual, isFalse, reason: 'no videos in the picker');
      expect(platform.asked!.maxBytes, 15 * 1024 * 1024);
      expect(platform.asked!.own, isTrue, reason: 'a plugin\'s 8 MB budget would refuse 15 MB natively');
      expect(platform.asked!.action, 'wallpaper');
      expect(platform.cancelled, hasLength(1));
      expect((wallpaper!.width, wallpaper.height), (720, 1280));
      expect(wallpaper.path, startsWith(dir.path));
      expect(wallpaper.path, endsWith('.jpg'));
      expect(File(wallpaper.path).readAsBytesSync(), _bytes(brightFixture));
      // The edge colour (the launch chain's), drawn while it bakes.
      expect(wallpaper.edge, isNotNull);
      expect(wallpaper.on, isTrue);
      expect((wallpaper.zoom, wallpaper.alignX, wallpaper.alignY), (1.0, 0.0, 0.0));
    });

    test('PNG, JPEG and WebP are known by their bytes', () async {
      for (final (path, ext) in [(pngFixture, '.png'), (brightFixture, '.jpg'), (darkFixture, '.webp')]) {
        final (wallpaper, problem) = await importer(_Platform([])).keep(Stream.value(_bytes(path)));
        expect(problem, isNull, reason: path);
        expect(wallpaper!.path, endsWith(ext));
      }
    });

    test('an animation is known as one (its first frame is what bakes); a still is not', () async {
      final (wallpaper, problem) = await importer(_Platform([])).keep(Stream.value(_bytes(gifFixture)));
      expect(problem, isNull);
      expect((wallpaper!.width, wallpaper.height), (120, 200));
      expect((wallpaper.animated, wallpaper.play), (true, true));
      // Replaced by a still: the choices stay, the animation doesn't.
      final tuned = wallpaper.copyWith(guard: false, play: false);
      final (still, _) = await importer(_Platform([])).keep(Stream.value(_bytes(pngFixture)), previous: tuned);
      expect((still!.animated, still.play, still.guard), (false, false, false));
    });

    test('over 15 MB: refused before and while copying, nothing left behind', () async {
      final big = _file(Uint8List(16), length: 15 * 1024 * 1024 + 1);
      expect((await importer(_Platform([big])).pick()).$2, LaunchImportProblem.tooLarge);
      // The size the picker said was wrong: the copy stops at the limit.
      final lying = NativeSelectedFile(
        name: 'pick',
        length: 10,
        openRead: () => Stream.fromIterable(List.generate(16, (_) => Uint8List(1024 * 1024))),
      );
      expect((await importer(_Platform([lying])).pick()).$2, LaunchImportProblem.tooLarge);
      expect(dir.listSync(), isEmpty);
    });

    test('a video, a PDF, a broken picture: refused, nothing left behind', () async {
      final mp4 = Uint8List.fromList([0, 0, 0, 0x18, ...'ftypmp42'.codeUnits, ...List.filled(64, 0)]);
      expect((await importer(_Platform([_file(mp4)])).pick()).$2, LaunchImportProblem.unsupported);
      final pdf = Uint8List.fromList([...'%PDF-1.7'.codeUnits, ...List.filled(64, 0)]);
      expect((await importer(_Platform([_file(pdf)])).pick()).$2, LaunchImportProblem.unsupported);
      expect((await importer(_Platform([_file(_bytes(brokenFixture))])).pick()).$2, LaunchImportProblem.unreadable);
      expect((await importer(_Platform([_file(Uint8List(0))])).pick()).$2, LaunchImportProblem.unreadable);
      expect(dir.listSync(), isEmpty);
    });

    test('the picker refusing a large file, or failing: says which', () async {
      final big = _Platform([], throwing: PlatformException(code: 'too-large'));
      expect((await importer(big).pick()).$2, LaunchImportProblem.tooLarge);
      final broken = _Platform([], throwing: PlatformException(code: 'busy'));
      expect((await importer(broken).pick()).$2, LaunchImportProblem.unavailable);
      expect(big.cancelled, hasLength(1), reason: 'the request is let go either way');
    });

    test('closed picker, or none: says so', () async {
      expect((await importer(_Platform([])).pick()).$2, LaunchImportProblem.cancelled);
      final unsupported = _UnsupportedPlatform();
      final (_, problem) = await WallpaperImport(
        platform: unsupported,
        directory: () async => dir,
        videos: false,
      ).pick();
      expect(problem, LaunchImportProblem.unavailable);
    });

    test('a new picture keeps the look, starts the framing over, and leaves the old file to the save', () async {
      final (first, _) = await importer(_Platform([])).keep(Stream.value(_bytes(brightFixture)));
      final tuned = first!.copyWith(zoom: 2, alignX: 0.5, blur: 0.7, lighten: 0.1, dim: 0.6);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final (second, problem) = await importer(_Platform([])).keep(Stream.value(_bytes(darkFixture)), previous: tuned);
      expect(problem, isNull);
      expect(File(first.path).existsSync(), isTrue, reason: 'the controller removes it once the new one is saved');
      expect(File(second!.path).existsSync(), isTrue);
      expect((second.blur, second.lighten, second.dim), (0.7, 0.1, 0.6));
      expect((second.zoom, second.alignX), (1.0, 0.0));
      // A refused pick keeps the old one.
      final (none, refused) = await importer(_Platform([_file(_bytes(brokenFixture))])).pick(previous: second);
      expect(none, isNull);
      expect(refused, LaunchImportProblem.unreadable);
      expect(File(second.path).existsSync(), isTrue);
    });
  });

  group('clips, where the platform plays them', () {
    final mp4 = Uint8List.fromList([0, 0, 0, 0x18, ...'ftypmp42'.codeUnits, ...List.filled(64, 0)]);

    /// A probe that finds a 1080 × 1920 clip, with or without sound, and writes its first frame.
    ClipProber probe({bool audio = true}) => (path, poster) async {
      File(poster).writeAsBytesSync(_bytes(brightFixture));
      return ClipProbe(duration: const Duration(seconds: 6), width: 1080, height: 1920, audio: audio);
    };

    test('asks for photos and videos, 30 MB; a picture is still held to 15 MB', () async {
      final platform = _Platform([_file(_bytes(brightFixture))]);
      expect((await importer(platform, videos: true).pick()).$2, isNull);
      expect(platform.asked!.visual, isTrue);
      expect(platform.asked!.maxBytes, 30 * 1024 * 1024);
      final picture = Uint8List(15 * 1024 * 1024 + 1)..setAll(0, _bytes(brightFixture).sublist(0, 16));
      expect((await importer(_Platform([_file(picture)]), videos: true).pick()).$2, LaunchImportProblem.tooLarge);
      final clip = _file(mp4, length: 30 * 1024 * 1024 + 1);
      expect((await importer(_Platform([clip]), videos: true).pick()).$2, LaunchImportProblem.overLimit);
    });

    test('a clip: its first frame stands for it, its sound is noted and starts silent', () async {
      final (wallpaper, problem) = await importer(_Platform([_file(mp4)]), videos: true, probe: probe()).pick();
      expect(problem, isNull);
      expect(wallpaper!.video, isTrue);
      expect(wallpaper.path, endsWith('.mp4'));
      expect(wallpaper.poster, isNotNull);
      expect(wallpaper.still, wallpaper.poster);
      expect(wallpaper.files, [wallpaper.path, wallpaper.poster]);
      expect((wallpaper.width, wallpaper.height), (1080, 1920));
      expect((wallpaper.audio, wallpaper.volume, wallpaper.animated), (true, 0.0, false));
      final (silent, _) = await importer(
        _Platform([_file(mp4)]),
        videos: true,
        probe: probe(audio: false),
      ).pick(previous: wallpaper.copyWith(volume: 0.6, blur: 0.8));
      // The look comes along; the sound starts silent again (and this clip has none).
      expect((silent!.audio, silent.volume, silent.blur), (false, 0.0, 0.8));
    });

    test('a clip the platform can\'t read: refused, nothing left behind', () async {
      final (wallpaper, problem) = await importer(
        _Platform([_file(mp4)]),
        videos: true,
        probe: (path, poster) async => null,
      ).pick();
      expect(wallpaper, isNull);
      expect(problem, LaunchImportProblem.unreadable);
      expect(dir.listSync(), isEmpty);
    });

    test('a clip plays on this screen unless motion is reduced, it is switched off, or the phone is light', () {
      final clip = CustomWallpaper(path: '/c.mp4', width: 1080, height: 1920, poster: '/c.png');
      final frame = phoneFrame(Brightness.light);
      final moving = WallpaperFrame(size: frame.size, pixelRatio: frame.pixelRatio, look: frame.look, motion: true);
      expect(moving.plays(clip), isTrue);
      expect(moving.plays(clip.copyWith(play: false)), isFalse);
      expect(moving.copyWith(lightweight: true).plays(clip), isFalse);
      expect(frame.plays(clip), isFalse, reason: 'motion reduced');
    });

    for (final action in ['ordinary', 'default without a prior picture', 'edit while importing']) {
      test('a late video import respects the wallpaper choice: $action', () async {
        final existing = File('${dir.path}/old.png');
        if (action != 'default without a prior picture') {
          existing.writeAsBytesSync(_bytes(pngFixture));
          await CustomWallpaper.save(
            CustomWallpaper(path: existing.path, width: 10, height: 10, on: action != 'ordinary'),
          );
        }
        final probing = Completer<void>();
        final release = Completer<void>();
        final container = ProviderContainer(
          overrides: [
            wallpaperImportProvider.overrideWithValue(
              importer(
                _Platform([_file(mp4)]),
                videos: true,
                probe: (path, poster) async {
                  probing.complete();
                  await release.future;
                  return probe()(path, poster);
                },
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        final notifier = container.read(customWallpaperProvider.notifier);
        final pick = notifier.choose();
        await probing.future;
        if (action != 'ordinary') await notifier.use(false);
        if (action == 'edit while importing') {
          await notifier.setBlur(0.75);
          await notifier.setTone(Brightness.dark, 0.6);
          await notifier.setGuard(false);
          await notifier.setPlay(false);
          await notifier.frame(zoom: 2, alignX: 0.5, alignY: -1);
          await notifier.setVolume(0.3);
        }
        release.complete();
        expect(await pick, isNull);
        final stored = (await CustomWallpaper.load())!;
        expect(stored, container.read(customWallpaperProvider).value);
        expect(stored.on, action == 'ordinary');
        expect(stored.video, isTrue);
        expect((stored.zoom, stored.alignX, stored.alignY, stored.volume), (1.0, 0.0, 0.0, 0.0));
        if (action == 'edit while importing') {
          expect((stored.blur, stored.dim, stored.guard, stored.play), (0.75, 0.6, false, false));
        }
        expect(dir.listSync().map((e) => e.path), unorderedEquals(stored.files));
      });
    }

    for (final newerSucceeds in [true, false]) {
      test('a pending video leaves the later successful selection in place: $newerSucceeds', () async {
        final platform = _Platform([_file(mp4)]);
        final probing = Completer<void>();
        final release = Completer<void>();
        final container = ProviderContainer(
          overrides: [
            wallpaperImportProvider.overrideWithValue(
              importer(
                platform,
                videos: true,
                probe: (path, poster) async {
                  probing.complete();
                  await release.future;
                  return probe()(path, poster);
                },
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        final notifier = container.read(customWallpaperProvider.notifier);
        final video = notifier.choose();
        await probing.future;
        platform.files.clear();
        if (newerSucceeds) platform.files.add(_file(_bytes(pngFixture)));
        expect(await notifier.choose(), newerSucceeds ? isNull : LaunchImportProblem.cancelled);
        final newer = container.read(customWallpaperProvider).value;
        release.complete();
        expect(await video, newerSucceeds ? LaunchImportProblem.cancelled : isNull);
        final stored = (await CustomWallpaper.load())!;
        expect(stored.video, !newerSucceeds);
        if (newerSucceeds) expect(stored, newer);
        expect(dir.listSync().map((e) => e.path), unorderedEquals(stored.files));
      });
    }

    test('the controller: a new clip drops the old one\'s files and starts silent', () async {
      final container = ProviderContainer(
        overrides: [
          wallpaperImportProvider.overrideWithValue(
            WallpaperImport(
              platform: _Platform([_file(mp4)]),
              directory: () async => dir,
              videos: true,
              probeClip: probe(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(customWallpaperProvider.notifier);
      expect(await notifier.choose(), isNull);
      final first = container.read(customWallpaperProvider).value!;
      await notifier.setVolume(0.4);
      expect(container.read(customWallpaperProvider).value!.volume, 0.4);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      expect(await notifier.choose(), isNull);
      final second = container.read(customWallpaperProvider).value!;
      expect(second.volume, 0);
      for (final f in first.files) {
        expect(File(f).existsSync(), isFalse, reason: f);
      }
      for (final f in second.files) {
        expect(File(f).existsSync(), isTrue, reason: f);
      }
      expect(await CustomWallpaper.load(), second);
    });
  });

  group('stored', () {
    test('a clip round-trips: its poster, its sound, its volume; without the poster on disk, none', () async {
      final clip = File('${dir.path}/c.mp4')..writeAsBytesSync(const [0]);
      final poster = File('${dir.path}/c.png')..writeAsBytesSync(_bytes(pngFixture));
      final w = CustomWallpaper(
        path: clip.path,
        width: 1080,
        height: 1920,
        poster: poster.path,
        audio: true,
        volume: 0.35,
      );
      await CustomWallpaper.save(w);
      expect(await CustomWallpaper.load(), w);
      expect(jsonOf(w), contains('"volume":0.35'));
      // A picture says nothing of sound.
      expect(CustomWallpaper(path: clip.path, width: 1, height: 1).toJson().keys, isNot(contains('volume')));
      poster.deleteSync();
      expect(await CustomWallpaper.load(), isNull);
    });

    test('round-trips; out-of-range values come back in range', () async {
      final file = File('${dir.path}/w.png')..writeAsBytesSync(_bytes(pngFixture));
      final w = CustomWallpaper(
        path: file.path,
        width: 300,
        height: 200,
        edge: 0xFF336699,
        zoom: 2.5,
        alignX: -0.4,
        alignY: 0.8,
        blur: 0.6,
        lighten: 0.15,
        dim: 0.45,
        guard: false,
        animated: true,
        play: false,
        on: false,
      );
      await CustomWallpaper.save(w);
      expect(await CustomWallpaper.load(), w);
      // Stored before these existed: guarded, a still, and it would play.
      final old = CustomWallpaper.fromJson(
        w.toJson()..removeWhere((k, _) => const {'guard', 'animated', 'play'}.contains(k)),
      )!;
      expect((old.guard, old.animated, old.play), (true, false, true));
      SharedPreferences.setMockInitialValues({
        CustomWallpaper.prefsKey: jsonEncode({
          ...w.toJson(),
          'zoom': 40,
          'alignX': -9,
          'blur': 'soft',
          'dim': double.nan.toString(),
        }),
      });
      final read = (await CustomWallpaper.load())!;
      expect(read.zoom, CustomWallpaper.maxZoom);
      expect(read.alignX, -1);
      expect(read.blur, CustomWallpaper.defaultBlur);
      expect(read.dim, CustomWallpaper.defaultDim);
    });

    test('its file gone, or nonsense stored: none (the default backdrop)', () async {
      SharedPreferences.setMockInitialValues({
        CustomWallpaper.prefsKey: jsonEncode({'path': '${dir.path}/gone.png', 'width': 10, 'height': 10}),
      });
      expect(await CustomWallpaper.load(), isNull);
      SharedPreferences.setMockInitialValues({CustomWallpaper.prefsKey: '{not json'});
      expect(await CustomWallpaper.load(), isNull);
      SharedPreferences.setMockInitialValues({
        CustomWallpaper.prefsKey: jsonEncode({'path': '', 'width': 0, 'height': 10}),
      });
      expect(await CustomWallpaper.load(), isNull);
    });

    test('the controller: choose, switch off and back (the picture stays), frame, blur, tone per mode', () async {
      final container = ProviderContainer(
        overrides: [
          wallpaperImportProvider.overrideWithValue(
            WallpaperImport(
              platform: _Platform([_file(_bytes(brightFixture))]),
              directory: () async => dir,
              videos: false,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(await container.read(customWallpaperProvider.future), isNull);
      final notifier = container.read(customWallpaperProvider.notifier);
      expect(await notifier.choose(), isNull);
      final chosen = container.read(customWallpaperProvider).value!;
      expect(chosen.on, isTrue);

      await notifier.use(false);
      expect(container.read(customWallpaperProvider).value!.on, isFalse);
      expect(File(chosen.path).existsSync(), isTrue, reason: 'back to the default keeps the picture');
      await notifier.use(true);

      await notifier.frame(zoom: 9, alignX: 0.25, alignY: -2);
      await notifier.setBlur(0.55);
      await notifier.setTone(Brightness.light, 0.3);
      await notifier.setTone(Brightness.dark, 0.65);
      await notifier.setGuard(false);
      await notifier.setPlay(false);
      final now = container.read(customWallpaperProvider).value!;
      expect((now.guard, now.play), (false, false));
      expect((now.zoom, now.alignX, now.alignY), (CustomWallpaper.maxZoom, 0.25, -1.0));
      expect((now.blur, now.lighten, now.dim), (0.55, 0.3, 0.65));
      expect(now.toneFor(Brightness.light), 0.3);
      expect(now.toneFor(Brightness.dark), 0.65);
      // What the next launch reads.
      expect(await CustomWallpaper.load(), now);
    });
  });

  group('framing', () {
    const w = CustomWallpaper(path: 'p', width: 1000, height: 1000);
    const phone = Size(400, 800);

    test('zoom 1 covers the screen, centred', () {
      final r = w.window(phone);
      expect(r.height, 1000);
      expect(r.width, 500);
      expect(r.left, 250);
      expect(r.top, 0);
    });

    test('alignment moves the window within the spare picture; zoom shrinks it', () {
      expect(w.copyWith(alignX: -1).window(phone).left, 0);
      expect(w.copyWith(alignX: 1).window(phone).right, 1000);
      final zoomed = w.copyWith(zoom: 2, alignX: 1, alignY: -1).window(phone);
      expect((zoomed.width, zoomed.height), (250, 500));
      expect((zoomed.right, zoomed.top), (1000, 0));
    });

    test('the same framing in a smaller decode of the picture', () {
      final full = w.copyWith(zoom: 1.5, alignX: 0.3, alignY: 0.6).window(phone);
      final half = w.copyWith(zoom: 1.5, alignX: 0.3, alignY: 0.6).windowIn(const Size(500, 500), phone);
      expect(half.left * 2, moreOrLessEquals(full.left));
      expect(half.width * 2, moreOrLessEquals(full.width));
    });
  });
}

class _UnsupportedPlatform implements NativeFilePlatform {
  @override
  Future<bool> supported() async => false;

  @override
  Future<List<NativeSelectedFile>> pick(PickFileEffect effect) async => const [];

  @override
  Future<void> cancel(String owner) async {}
}
