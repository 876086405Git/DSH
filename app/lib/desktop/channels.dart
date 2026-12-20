// The phone's native channels (`dsh/…`) on a computer. Their native sides are Android, iOS and
// HarmonyOS code; the desktop runner has none, so every call would fail with
// MissingPluginException. One messenger answers them here instead:
//
//  - a channel with a handler below gets a real Dart implementation;
//  - an event channel is silent: it listens and nothing ever comes (no phone events here);
//  - any other call is left to the engine, which answers "not implemented", the answer every
//    caller already treats as "this platform has no such thing".

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale, WidgetsBinding;

import 'platform.dart';
import 'window.dart';

import '../l10n/l10n.dart';
import 'native/app_channel.dart';
import 'native/feel_channel.dart';
import 'native/files_channel.dart';

/// Answers one method call of a channel; [DesktopChannels.notAvailable] is "not implemented".
typedef ChannelHandler = Future<Object?> Function(String method, Object? arguments);

Future<Object?> _handleNotifyChannel(String method, Object? arguments) async {
  // Keep `status` / `show` / `live` unavailable so NotifyChannel treats desktop as having
  // no phone notification service, while still refreshing tray labels on language switches.
  if (method == 'updateChannels') {
    final locale = arguments is Map ? arguments['locale'] : null;
    final resolved = switch (locale) {
      String code when code.isNotEmpty => AppLocale.resolve(Locale(code), null),
      // AppLanguage.system sends null before MaterialApp rebuilds AppLocale.current.
      _ => AppLocale.resolve(null, WidgetsBinding.instance.platformDispatcher.locales),
    };
    await DesktopWindow.instance.refreshTrayMenu(locale: resolved);
    return null;
  }
  return DesktopChannels.notAvailable;
}

abstract final class DesktopChannels {
  /// What a handler returns for a method that has no desktop version.
  static const notAvailable = _NotAvailable();

  static final Map<String, ChannelHandler> handlers = {
    'dsh/app': handleAppChannel,
    'dsh/feel': handleFeelChannel,
    'dsh/files': handleFilesChannel,
    'dsh/notify': _handleNotifyChannel,
  };

  /// The phone's event streams (`EventChannel`s): listening works, nothing is ever sent.
  static const silentEvents = {
    'dsh/companion_screen/state',
    'dsh/guest/events',
    'dsh/notify/actions',
    'dsh/notify/taps',
    'dsh/performance/events',
    'dsh/phone/events',
    'dsh/phone/preview',
    'dsh/phone_link/events',
    'dsh/native-media/events',
    'dsh/root/events',
    'dsh/runtime/events',
    'dsh/voice/events',
  };
}

class _NotAvailable {
  const _NotAvailable();
}

/// [inner] with the desktop answers on a computer, as it is on a phone. Every binding's
/// `createBinaryMessenger` goes through this.
BinaryMessenger withDesktopChannels(BinaryMessenger inner) => isDesktop ? DesktopMessenger(inner) : inner;

/// Wraps [inner], the engine's messenger, with the desktop answers above.
class DesktopMessenger implements BinaryMessenger {
  DesktopMessenger(this._inner);

  final BinaryMessenger _inner;

  static const _codec = StandardMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (message == null) return _inner.send(channel, message);
    final handler = DesktopChannels.handlers[channel];
    if (handler != null) return _answer(handler, message);
    if (DesktopChannels.silentEvents.contains(channel)) return Future.value(_codec.encodeSuccessEnvelope(null));
    return _inner.send(channel, message);
  }

  Future<ByteData?> _answer(ChannelHandler handler, ByteData message) async {
    final call = _codec.decodeMethodCall(message);
    try {
      final result = await handler(call.method, call.arguments);
      // A null reply is what an embedder with no such method sends: MissingPluginException.
      if (identical(result, DesktopChannels.notAvailable)) return null;
      return _codec.encodeSuccessEnvelope(result);
    } on PlatformException catch (e) {
      return _codec.encodeErrorEnvelope(code: e.code, message: e.message, details: e.details);
    }
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _inner.setMessageHandler(channel, handler);
}
