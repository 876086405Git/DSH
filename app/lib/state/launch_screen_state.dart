// 设置 › 主题 › 启动画面: the user's own launch screen (lib/launch/custom_launch.dart), and
// whether it is the one in use.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../launch/custom_launch.dart';
import '../launch/launch_import.dart';

final launchImportProvider = Provider<LaunchImport>((ref) => LaunchImport());

/// The stored custom launch screen (null: none chosen yet).
final customLaunchProvider = AsyncNotifierProvider<CustomLaunchController, CustomLaunch?>(CustomLaunchController.new);

typedef _Choice<T> = ({int revision, T value});

T? _changedSince<T>(_Choice<T>? choice, int revision) =>
    choice != null && choice.revision > revision ? choice.value : null;

class CustomLaunchController extends AsyncNotifier<CustomLaunch?> {
  int _revision = 0;
  _Choice<bool>? _mode;
  _Choice<LaunchFit>? _fit;
  _Choice<LaunchBackdrop>? _backdrop;
  _Choice<bool>? _sound;
  Future<void> _pendingSave = Future.value();

  @override
  Future<CustomLaunch?> build() => CustomLaunch.load();

  /// The system picker; the pick becomes the launch screen in use. Null when it did, else why not
  /// ([LaunchImportProblem.cancelled] included).
  Future<LaunchImportProblem?> choose() async {
    final atStart = _revision;
    final previous = state.value;
    final (custom, problem) = await ref.read(launchImportProvider).pick(previous: previous);
    if (custom == null) return problem ?? LaunchImportProblem.unreadable;
    // Keep each new media type's import defaults unless the user chose that setting during the pick.
    try {
      final saved = await _store(
        custom.copyWith(
          on: _changedSince(_mode, atStart),
          fit: _changedSince(_fit, atStart),
          backdrop: _changedSince(_backdrop, atStart),
          sound: custom.kind == LaunchMediaKind.video ? _changedSince(_sound, atStart) : null,
        ),
      );
      if (!saved) return LaunchImportProblem.unreadable;
    } on Object {
      // The preferences cache may already use the new path; keep both copies.
      return LaunchImportProblem.unreadable;
    }
    // Only now: until the new choice is saved, the old files are the one the next launch reads.
    await LaunchImport.removeFiles(previous, except: custom);
    return null;
  }

  /// The custom one in use (true) or the default (false); the file stays either way.
  Future<void> use(bool custom) async {
    _mode = (revision: ++_revision, value: custom);
    final current = state.value;
    if (current == null || current.on == custom) return;
    await _store(current.copyWith(on: custom));
  }

  Future<void> setFit(LaunchFit fit) async {
    final current = state.value;
    if (current == null) return;
    _fit = (revision: ++_revision, value: fit);
    if (current.fit == fit) return;
    await _store(current.copyWith(fit: fit));
  }

  Future<void> setBackdrop(LaunchBackdrop backdrop) async {
    final current = state.value;
    if (current == null) return;
    _backdrop = (revision: ++_revision, value: backdrop);
    if (current.backdrop == backdrop) return;
    await _store(current.copyWith(backdrop: backdrop));
  }

  /// A clip's sound on or off.
  Future<void> setSound(bool sound) async {
    final current = state.value;
    if (current == null) return;
    _sound = (revision: ++_revision, value: sound);
    if (current.sound == sound) return;
    await _store(current.copyWith(sound: sound));
  }

  /// Where the screen sits in a [LaunchFit.fill] picture.
  Future<void> frame({required double zoom, required double alignX, required double alignY}) async {
    final current = state.value;
    if (current == null) return;
    await _store(
      current.copyWith(
        zoom: zoom.clamp(1.0, CustomLaunch.maxZoom),
        alignX: alignX.clamp(-1.0, 1.0),
        alignY: alignY.clamp(-1.0, 1.0),
      ),
    );
  }

  Future<bool> _store(CustomLaunch custom) {
    // Path encoding may finish out of order. Queue before notifying listeners, which can select again.
    final save = _pendingSave.then((_) => CustomLaunch.save(custom));
    _pendingSave = save.then<void>((_) {}, onError: (Object _) {});
    state = AsyncData(custom);
    return save;
  }
}
