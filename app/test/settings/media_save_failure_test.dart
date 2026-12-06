import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/launch/custom_launch.dart';
import 'package:dsh_app/launch/launch_import.dart';
import 'package:dsh_app/state/launch_screen_state.dart';
import 'package:dsh_app/state/wallpaper_state.dart';
import 'package:dsh_app/wallpaper/custom_wallpaper.dart';
import 'package:dsh_app/wallpaper/wallpaper_import.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

enum _Write { success, refused, throwsError }

/// Android's commit may update its memory before reporting a disk failure.
/// Reloading that backend is deliberately different from a cold reopen.
class _Preferences extends SharedPreferencesStorePlatform {
  _Preferences(Map<String, Object> saved) : durable = Map.of(saved), cached = Map.of(saved);

  final Map<String, Object> durable;
  final Map<String, Object> cached;
  var write = _Write.success;
  var writes = 0;

  @override
  Future<Map<String, Object>> getAll() async => Map.of(cached);

  @override
  Future<bool> clear() => throw UnsupportedError('not used by media replacement');

  @override
  Future<bool> remove(String key) => throw UnsupportedError('not used by media replacement');

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writes++;
    cached[key] = value;
    if (write == _Write.refused) return false;
    if (write == _Write.throwsError) throw const FileSystemException('preferences write failed');
    durable[key] = value;
    return true;
  }
}

class _LaunchImport extends LaunchImport {
  _LaunchImport(this.next);

  final CustomLaunch next;

  @override
  Future<(CustomLaunch?, LaunchImportProblem?)> pick({CustomLaunch? previous}) async => (next, null);
}

class _WallpaperImport extends WallpaperImport {
  _WallpaperImport(this.next);

  final CustomWallpaper next;

  @override
  Future<(CustomWallpaper?, LaunchImportProblem?)> pick({CustomWallpaper? previous}) async => (next, null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final wallpaper in [false, true]) {
    for (final write in _Write.values) {
      test('${wallpaper ? 'wallpaper' : 'launch'} replacement: ${write.name}', () async {
        final originalStore = SharedPreferencesStorePlatform.instance;
        addTearDown(() {
          SharedPreferences.resetStatic();
          SharedPreferencesStorePlatform.instance = originalStore;
        });
        final dir = Directory.systemTemp.createTempSync('media-save-failure');
        addTearDown(() => dir.deleteSync(recursive: true));
        final old = File('${dir.path}/old.png')..writeAsBytesSync(const [1]);
        final next = File('${dir.path}/next.png')..writeAsBytesSync(const [2]);
        final oldLaunch = CustomLaunch(kind: LaunchMediaKind.image, path: old.path, width: 1, height: 1);
        final nextLaunch = CustomLaunch(kind: LaunchMediaKind.image, path: next.path, width: 1, height: 1);
        final oldWallpaper = CustomWallpaper(path: old.path, width: 1, height: 1);
        final nextWallpaper = CustomWallpaper(path: next.path, width: 1, height: 1);
        final key = wallpaper ? CustomWallpaper.prefsKey : CustomLaunch.prefsKey;
        final saved = jsonEncode(wallpaper ? oldWallpaper.toJson() : oldLaunch.toJson());
        final store = _Preferences({'flutter.$key': saved})..write = write;
        SharedPreferencesStorePlatform.instance = store;
        SharedPreferences.resetStatic();
        final container = ProviderContainer(
          overrides: [
            launchImportProvider.overrideWithValue(_LaunchImport(nextLaunch)),
            wallpaperImportProvider.overrideWithValue(_WallpaperImport(nextWallpaper)),
          ],
        );
        addTearDown(container.dispose);
        final before = wallpaper
            ? (await container.read(customWallpaperProvider.future))?.path
            : (await container.read(customLaunchProvider.future))?.path;
        expect(before, old.path);

        final problem = wallpaper
            ? await container.read(customWallpaperProvider.notifier).choose()
            : await container.read(customLaunchProvider.notifier).choose();
        final failed = write != _Write.success;
        expect(problem, failed ? LaunchImportProblem.unreadable : null);
        expect(store.writes, 1, reason: 'a failed save does not start a second persistence attempt');
        expect(old.existsSync(), failed, reason: 'the durable original survives every failed replacement');
        expect(next.existsSync(), isTrue, reason: 'the live state and cache can still use the new picture');
        final live = wallpaper
            ? container.read(customWallpaperProvider).value?.path
            : container.read(customLaunchProvider).value?.path;
        expect(live, next.path);
        final prefs = await SharedPreferences.getInstance();
        expect(jsonDecode(prefs.getString(key)!)['path'], next.path);
        await prefs.reload();
        expect(jsonDecode(prefs.getString(key)!)['path'], next.path, reason: 'reload still sees the platform cache');
        if (write == _Write.refused) {
          // Framing an existing picture keeps its established per-run behavior:
          // a refused preference write must not become an uncaught exception.
          if (wallpaper) {
            await container.read(customWallpaperProvider.notifier).frame(zoom: 2, alignX: 0, alignY: 0);
          } else {
            await container.read(customLaunchProvider.notifier).frame(zoom: 2, alignX: 0, alignY: 0);
          }
        }
        if (failed) expect(store.durable['flutter.$key'], saved);

        // A fresh platform cache and provider read only the persisted values.
        SharedPreferencesStorePlatform.instance = _Preferences(store.durable);
        SharedPreferences.resetStatic();
        final reopened = ProviderContainer();
        addTearDown(reopened.dispose);
        final restored = wallpaper
            ? (await reopened.read(customWallpaperProvider.future))?.path
            : (await reopened.read(customLaunchProvider.future))?.path;
        expect(restored, failed ? old.path : next.path);
      });
    }
  }
}
