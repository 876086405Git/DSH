// System selection adapter: mobile (Android/iOS/OHOS) uses the native
// `dsh/native-files` channel; desktop (Windows/macOS/Linux) uses `file_picker`
// with bounded streaming reads and per-owner revocation. Missing native code
// is unsupported, never a fake success.
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart' show isDesktop;
import '../../state/artifacts.dart' show mimeTypeOf;
import 'native_effects.dart';

class NativeSelectedFile {
  const NativeSelectedFile({
    required this.name,
    required this.length,
    required this.openRead,
    this.mediaType = 'application/octet-stream',
  });
  final String name;
  final int? length;
  final String mediaType;
  final Stream<List<int>> Function() openRead;
}

abstract interface class NativeFilePlatform {
  Future<bool> supported();
  Future<List<NativeSelectedFile>> pick(PickFileEffect effect);
  Future<void> cancel(String owner);
}

class MethodNativeFilePlatform implements NativeFilePlatform {
  static const channel = MethodChannel('dsh/native-files');

  @override
  Future<bool> supported() async {
    try {
      final value = await channel.invokeMethod<Object?>('capabilities');
      return value is Map && value['files'] == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<List<NativeSelectedFile>> pick(PickFileEffect effect) async {
    final value = await channel.invokeMethod<Object?>('pick', {
      'owner': effect.request,
      'images': effect.images,
      if (effect.visual) 'visual': true,
      if (effect.own) 'own': true,
      'maxFiles': effect.maxFiles,
      'maxBytes': effect.maxBytes,
      'maxTotalBytes': effect.maxTotalBytes,
      'userGesture': true,
    });
    if (value == null) return const [];
    if (value is! List || value.length > effect.maxFiles) throw const FormatException('invalid selection');
    final files = <NativeSelectedFile>[];
    for (final raw in value) {
      if (raw is! Map ||
          raw['handle'] is! String ||
          raw['name'] is! String ||
          (raw['bytes'] != null && raw['bytes'] is! int)) {
        throw const FormatException('invalid selected file');
      }
      final handle = raw['handle'] as String;
      files.add(
        NativeSelectedFile(
          name: raw['name'] as String,
          length: raw['bytes'] as int?,
          mediaType: raw['mediaType'] is String ? raw['mediaType'] as String : 'application/octet-stream',
          openRead: () => _read(effect.request, handle),
        ),
      );
    }
    return files;
  }

  Stream<List<int>> _read(String owner, String handle) async* {
    while (true) {
      final value = await channel.invokeMethod<Object?>('read', {'owner': owner, 'handle': handle});
      if (value == null) return;
      if (value is! Uint8List || value.isEmpty || value.length > 64 * 1024) {
        throw const FormatException('invalid file chunk');
      }
      yield value;
    }
  }

  @override
  Future<void> cancel(String owner) async {
    try {
      await channel.invokeMethod<void>('cancel', {'owner': owner});
    } on MissingPluginException {
      // Unsupported platforms hold no selected resource.
    } on PlatformException {
      // Native ownership is also revoked on detach and expiry.
    }
  }
}

/// One picked desktop file before streaming; injectable for unit tests.
class DesktopPickedFile {
  const DesktopPickedFile({
    required this.name,
    required this.openRead,
    this.path,
    this.length,
    this.readLength,
    this.mediaType,
  });

  final String name;
  final String? path;
  final int? length;
  final int? Function()? readLength;
  final String? mediaType;
  final Stream<List<int>> Function() openRead;
}

typedef DesktopFilePickerFn = Future<List<DesktopPickedFile>> Function({
  required bool multiple,
  required bool images,
});

class _DesktopLease {
  bool cancelled = false;
  final _subs = <StreamSubscription<List<int>>>{};
  final _controllers = <StreamController<List<int>>>{};

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    for (final sub in _subs.toList()) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    _subs.clear();
    for (final ctrl in _controllers.toList()) {
      if (!ctrl.isClosed) unawaited(ctrl.close().catchError((Object _) {}));
    }
    _controllers.clear();
  }
}

/// Desktop (`Windows` / `macOS` / `Linux`) file-selection adapter over the
/// existing `file_picker` plugin. Reads only user-selected regular files in
/// bounded chunks and revokes active readers on [cancel].
class DesktopNativeFilePlatform implements NativeFilePlatform {
  DesktopNativeFilePlatform({DesktopFilePickerFn? picker}) : _picker = picker ?? _defaultDesktopPick;

  final DesktopFilePickerFn _picker;
  final _leases = <String, _DesktopLease>{};

  static const _chunkSize = 64 * 1024;

  static Future<List<DesktopPickedFile>> _defaultDesktopPick({
    required bool multiple,
    required bool images,
  }) async {
    final type = images ? FileType.image : FileType.any;
    final List<PlatformFile> picked;
    if (multiple) {
      picked = await FilePicker.pickFiles(type: type);
    } else {
      final one = await FilePicker.pickFile(type: type);
      picked = one == null ? const [] : [one];
    }
    return [
      for (final file in picked)
        DesktopPickedFile(
          name: file.name,
          path: file.path,
          // Defer lengthSync() until after pick() validates `followLinks: false`.
          readLength: file.lengthSync,
          openRead: file.readAsByteStream,
        ),
    ];
  }

  @override
  Future<bool> supported() async => true;

  @override
  Future<List<NativeSelectedFile>> pick(PickFileEffect effect) async {
    if (_leases.containsKey(effect.request)) {
      throw PlatformException(code: 'busy', message: 'selection already active');
    }
    final lease = _DesktopLease();
    _leases[effect.request] = lease;
    final List<DesktopPickedFile> picked;
    try {
      picked = await _picker(multiple: effect.maxFiles > 1, images: effect.images);
    } catch (_) {
      _leases.remove(effect.request)?.cancel();
      rethrow;
    }
    if (lease.cancelled) {
      _leases.remove(effect.request);
      return const [];
    }
    if (picked.isEmpty) {
      _leases.remove(effect.request)?.cancel();
      return const [];
    }
    if (picked.length > effect.maxFiles) {
      _leases.remove(effect.request)?.cancel();
      throw PlatformException(code: 'too-large', message: 'too many files selected');
    }
    var total = 0;
    final out = <NativeSelectedFile>[];
    for (final item in picked) {
      if (item.path case final path? when path.isNotEmpty) {
        // Reject directories, symlinks, FIFOs and device nodes before calling lengthSync().
        final entityType = FileSystemEntity.typeSync(path, followLinks: false);
        if (entityType != FileSystemEntityType.file) {
          _leases.remove(effect.request)?.cancel();
          throw PlatformException(code: 'invalid-file', message: 'not a regular file');
        }
      }
      final int? length;
      try {
        length = item.length ?? item.readLength?.call();
      } catch (_) {
        _leases.remove(effect.request)?.cancel();
        rethrow;
      }
      if (length != null) {
        if (length < 0 || length > effect.maxBytes || total + length > effect.maxTotalBytes) {
          _leases.remove(effect.request)?.cancel();
          throw PlatformException(code: 'too-large', message: 'selected file exceeds budget');
        }
        total += length;
      }
      final safeName = item.name.trim().isEmpty ? 'file' : item.name.trim();
      final mediaType = item.mediaType ?? mimeTypeOf(safeName);
      out.add(
        NativeSelectedFile(
          name: safeName,
          length: length,
          mediaType: mediaType,
          openRead: () => _boundedStream(lease, item.openRead),
        ),
      );
    }
    return out;
  }

  Stream<List<int>> _boundedStream(_DesktopLease lease, Stream<List<int>> Function() open) {
    late final StreamController<List<int>> controller;
    StreamSubscription<List<int>>? sub;
    controller = StreamController<List<int>>(
      onListen: () {
        if (lease.cancelled) {
          unawaited(controller.close());
          return;
        }
        lease._controllers.add(controller);
        try {
          sub = open().listen(
            (chunk) {
              if (lease.cancelled || controller.isClosed) {
                unawaited(sub?.cancel());
                return;
              }
              if (chunk.length <= _chunkSize) {
                controller.add(chunk);
              } else {
                for (var i = 0; i < chunk.length; i += _chunkSize) {
                  if (lease.cancelled || controller.isClosed) break;
                  final end = i + _chunkSize < chunk.length ? i + _chunkSize : chunk.length;
                  controller.add(chunk.sublist(i, end));
                }
              }
            },
            onError: (Object error, StackTrace stack) {
              lease._controllers.remove(controller);
              if (sub != null) lease._subs.remove(sub);
              if (!controller.isClosed) controller.addError(error, stack);
              unawaited(controller.close());
            },
            onDone: () {
              lease._controllers.remove(controller);
              if (sub != null) lease._subs.remove(sub);
              if (!controller.isClosed) unawaited(controller.close());
            },
            cancelOnError: true,
          );
          lease._subs.add(sub!);
        } catch (error, stack) {
          lease._controllers.remove(controller);
          if (!controller.isClosed) {
            controller.addError(error, stack);
            unawaited(controller.close());
          }
        }
      },
      onCancel: () {
        lease._controllers.remove(controller);
        if (sub != null) {
          lease._subs.remove(sub);
          return sub!.cancel();
        }
        return null;
      },
    );
    return controller.stream;
  }

  @override
  Future<void> cancel(String owner) async {
    _leases.remove(owner)?.cancel();
  }
}

final nativeFilePlatformProvider = Provider<NativeFilePlatform>(
  (ref) => isDesktop ? DesktopNativeFilePlatform() : MethodNativeFilePlatform(),
);
final nativeFileSupportedProvider = FutureProvider<bool>((ref) => ref.watch(nativeFilePlatformProvider).supported());
