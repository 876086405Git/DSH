// Desktop clipboard attachment reading (images and copied files) via the
// Windows runner's `dsh/windows` channel.
//
// Plain text stays on Flutter's own Clipboard path: when the clipboard holds
// meaningful text alongside a bitmap (e.g. copied spreadsheet cells), the
// native reader reports [DesktopClipboardNone] so text paste runs as usual.

import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/attachments.dart';
import 'windows_channel.dart';

sealed class DesktopClipboardAttachment {
  const DesktopClipboardAttachment();
}

final class DesktopClipboardNone extends DesktopClipboardAttachment {
  const DesktopClipboardNone();
}

final class DesktopClipboardImage extends DesktopClipboardAttachment {
  const DesktopClipboardImage(this.bytes, {this.mimeType = 'image/png'});

  final Uint8List bytes;
  final String mimeType;
}

final class DesktopClipboardFiles extends DesktopClipboardAttachment {
  const DesktopClipboardFiles(this.paths);

  final List<String> paths;
}

final class DesktopClipboardImageTooLarge extends DesktopClipboardAttachment {
  const DesktopClipboardImageTooLarge();
}

abstract class DesktopClipboardReader {
  Future<bool> hasAttachment();
  Future<DesktopClipboardAttachment> readAttachment({int maxImageBytes = maxImageBytes});
}

class WindowsDesktopClipboardReader implements DesktopClipboardReader {
  const WindowsDesktopClipboardReader({MethodChannel? channel, this.isWindows}) : _channel = channel ?? windowsChannel;

  final MethodChannel _channel;
  final bool? isWindows;

  bool get _supported => isWindows ?? Platform.isWindows;

  @override
  Future<bool> hasAttachment() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('hasClipboardAttachment') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<DesktopClipboardAttachment> readAttachment({int maxImageBytes = maxImageBytes}) async {
    if (!_supported) return const DesktopClipboardNone();
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'readClipboardAttachment',
        {'maxImageBytes': maxImageBytes},
      );
      if (raw == null) return const DesktopClipboardNone();
      return switch (raw['kind']) {
        'files' => switch (raw['paths']) {
          final List<Object?> paths => DesktopClipboardFiles([
            for (final item in paths)
              if (item is String && item.isNotEmpty) item,
          ]),
          _ => const DesktopClipboardNone(),
        },
        'image' => switch (raw['bytes']) {
          final Uint8List bytes when bytes.isNotEmpty => DesktopClipboardImage(
            bytes,
            mimeType: raw['mimeType'] is String ? raw['mimeType']! as String : 'image/png',
          ),
          _ => const DesktopClipboardNone(),
        },
        'image_too_large' => const DesktopClipboardImageTooLarge(),
        _ => const DesktopClipboardNone(),
      };
    } on MissingPluginException {
      return const DesktopClipboardNone();
    } on PlatformException {
      return const DesktopClipboardNone();
    }
  }
}

final desktopClipboardProvider = Provider<DesktopClipboardReader>((ref) => const WindowsDesktopClipboardReader());

/// Reads an image or copied files from the desktop clipboard into draft
/// attachments. Returns `null` when the clipboard has no attachment (or holds
/// text that should paste normally into the editor).
Future<PickedAttachments?> readDesktopClipboardAttachments(
  DesktopClipboardReader reader, {
  required int limit,
  required int heldBytes,
  int maxFile = maxFileBytes,
  int maxImage = maxImageBytes,
  int maxTotal = maxMessageBytes,
  int maxCount = maxAttachments,
  bool imagesOnly = false,
  String? countLimitMessage,
  String? imageLimitMessage,
  String? fileLimitMessage,
  String? totalLimitMessage,
}) async {
  final clip = await reader.readAttachment(maxImageBytes: maxImage);
  switch (clip) {
    case DesktopClipboardNone():
      return null;
    case DesktopClipboardImageTooLarge():
      return PickedAttachments(
        const [],
        problem: imageLimitMessage ?? appL10n.stateAttachmentImageLimit('${appL10n.fileImageName}.png'),
      );
    case DesktopClipboardImage(:final bytes, :final mimeType):
      if (limit <= 0) {
        return PickedAttachments(const [], problem: countLimitMessage ?? appL10n.chatAttachmentLimit(maxCount));
      }
      final ext = switch (mimeType) {
        'image/jpeg' => 'jpg',
        'image/gif' => 'gif',
        'image/webp' => 'webp',
        _ => 'png',
      };
      final draft = DraftAttachment.sniff('${appL10n.fileImageName}.$ext', bytes);
      if (draft.size == 0) {
        return PickedAttachments(const [], problem: appL10n.stateAttachmentEmpty(draft.name));
      }
      if (draft.size > maxImage) {
        return PickedAttachments(
          const [],
          problem: imageLimitMessage ?? appL10n.stateAttachmentImageLimit(draft.name),
        );
      }
      if (heldBytes + draft.size > maxTotal) {
        return PickedAttachments(const [], problem: totalLimitMessage ?? appL10n.stateAttachmentTotalLimit);
      }
      return PickedAttachments([draft]);
    case DesktopClipboardFiles(:final paths):
      if (paths.isEmpty) return null;
      return readAttachmentFilePaths(
        paths,
        limit: limit,
        heldBytes: heldBytes,
        maxFile: maxFile,
        maxImage: maxImage,
        maxTotal: maxTotal,
        maxCount: maxCount,
        imagesOnly: imagesOnly,
        countLimitMessage: countLimitMessage,
        imageLimitMessage: imageLimitMessage,
        fileLimitMessage: fileLimitMessage,
        totalLimitMessage: totalLimitMessage,
      );
  }
}
