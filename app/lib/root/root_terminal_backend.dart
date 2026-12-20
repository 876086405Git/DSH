// The interactive UID 0 terminals of `RootPtyManager.kt` behind the same
// [TerminalBackend] seam as a Host's terminals, so `TerminalPage` and xterm
// work unchanged. Native frames are rewritten into the Host's attach frames
// (`snapshot` / `output` / `state` / `ack`) and checked by [TerminalAttachment].

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';

import '../state/terminal_state.dart';
import 'root_channel.dart';

/// Where a session id goes: the phone's own Root terminals, never a Host's.
const rootTerminalOwner = '@android-root';

/// Native PTY codes as the terminal workspace reads them.
Object rootTerminalError(Object error) => switch (error) {
  PlatformException(code: 'maxPtysReached') => const DshRemoteException('terminal/limit-reached', 'Root terminal limit'),
  PlatformException(code: 'notFound' || 'terminalClosed') =>
    const DshRemoteException('terminal/unavailable', 'Root terminal is gone'),
  PlatformException(:final code) => DshRemoteException('root/$code', 'Root terminal failed'),
  MissingPluginException() => const DshRemoteException('root/nativeUnavailable', 'Root is unavailable'),
  _ => error,
};

class NativeRootTerminalBackend implements TerminalBackend {
  NativeRootTerminalBackend(this.channel, {required this.supported});

  final RootChannel channel;

  /// False once Root is locked (plugin off or removed, safe mode): nothing is
  /// listed or started, and the page says so instead of offering a new one.
  @override
  final bool supported;

  @override
  bool get offOnHost => false;

  /// In-process: there is no link to come back.
  @override
  Stream<void> get reconnected => const Stream.empty();

  Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on Object catch (error) {
      throw rootTerminalError(error);
    }
  }

  @override
  Future<TerminalEnvironment> environment() async =>
      TerminalEnvironment.fromJson(await _call(channel.ptyEnvironment));

  @override
  Future<List<TerminalShell>> shells() async => [for (final shell in await _call(channel.ptyShells)) ?TerminalShell.fromJson(shell)];

  @override
  Future<List<TerminalInfo>> list() async => [for (final info in await _call(channel.ptyList)) ?TerminalInfo.fromJson(info)];

  @override
  Future<TerminalInfo> create(String id, {required int cols, required int rows, String? shellPath, String? cwd}) async {
    final info = await _call(() => channel.ptyCreate(id, cols: cols, rows: rows, shellPath: shellPath, cwd: cwd));
    return TerminalInfo.fromJson(info) ??
        TerminalInfo(id: id, title: '', shell: TerminalShell(path: shellPath ?? '', name: ''), cols: cols, rows: rows);
  }

  @override
  Future<void> rename(String id, String title) async {
    if (!await _call(() => channel.ptyRename(id, title))) {
      throw const DshRemoteException('root/renameFailed', 'Root terminal rename refused');
    }
  }

  @override
  Future<void> close(String id) => _call(() => channel.ptyClose(id));

  /// Native terminals live until closed or revoked; holding them is only a
  /// check that the id is still known.
  @override
  Stream<void> retain(String id) {
    late final StreamController<void> out;
    out = StreamController<void>(
      onListen: () async {
        try {
          await channel.ptyRetain(id);
          if (!out.isClosed) out.add(null);
        } on Object catch (error) {
          if (out.isClosed) return;
          out.addError(rootTerminalError(error));
          unawaited(out.close());
        }
      },
    );
    return out.stream;
  }

  @override
  TerminalAttachment attach(String id, TerminalEnvironment environment) {
    final link = _RootAttachLink(channel, id);
    return TerminalAttachment.over(items: link.items, send: link.send, cancel: link.cancel, environment: environment);
  }
}

/// One `ptyAttach`: events for [id] are buffered until the snapshot is known,
/// so output that raced the attach reply is neither lost nor replayed.
class _RootAttachLink {
  _RootAttachLink(this.channel, this.id) {
    _items = StreamController<Object?>(onListen: _open, onCancel: cancel);
  }

  final RootChannel channel;
  final String id;
  late final StreamController<Object?> _items;
  StreamSubscription<Map<Object?, Object?>>? _events;
  final List<Map<Object?, Object?>> _early = [];
  String? _attachmentId;
  int _sequence = 0;
  bool _closed = false;

  /// Writes and resizes go out one at a time: the acks must come back in order.
  Future<void> _tail = Future.value();

  // PTY output is raw bytes; a code point may be split across batches.
  final _text = StringBuffer();
  late final ByteConversionSink _utf8 = const Utf8Decoder(
    allowMalformed: true,
  ).startChunkedConversion(StringConversionSink.fromStringSink(_text));

  Stream<Object?> get items => _items.stream;

  String _decode(Object? bytes) {
    _utf8.add(switch (bytes) {
      final Uint8List list => list,
      final List<Object?> list => list.whereType<int>().toList(),
      _ => const <int>[],
    });
    final text = _text.toString();
    _text.clear();
    return text;
  }

  Future<void> _open() async {
    _events = channel.events.listen(_onEvent, onError: _fail);
    try {
      final reply = await channel.ptyAttach(id);
      if (_closed) return;
      final attachmentId = reply['attachmentId'];
      if (attachmentId is! String) throw PlatformException(code: 'invalidResponse');
      _attachmentId = attachmentId;
      _sequence = reply['sequence'] is int ? reply['sequence']! as int : 0;
      _items.add({
        'type': 'snapshot',
        'sequence': _sequence,
        'screen': _decode(reply['snapshot']),
        'info': reply['info'],
        'writable': reply['writable'] == true,
      });
      for (final event in _early) {
        _deliver(event);
      }
      _early.clear();
    } on Object catch (error) {
      _fail(rootTerminalError(error));
    }
  }

  void _onEvent(Map<Object?, Object?> event) {
    if (_closed || event['kind'] != 'pty' || event['id'] != id) return;
    if (_attachmentId == null) {
      _early.add(event);
    } else {
      _deliver(event);
    }
  }

  void _deliver(Map<Object?, Object?> event) {
    if (_closed) return;
    switch (event['type']) {
      case 'output':
        final sequence = event['sequence'];
        // Another attachment's output, or batches already in the snapshot.
        if (event['attachmentId'] != _attachmentId || sequence is! int || sequence <= _sequence) return;
        _sequence = sequence;
        _items.add({'type': 'output', 'sequence': sequence, 'data': _decode(event['bytes'])});
      case 'state':
        _items.add({'type': 'state', 'info': event['info'], 'writable': event['writable'] == true});
      case 'closed':
        // Closed here or revoked natively: the tab ends where it is.
        unawaited(cancel());
    }
  }

  void send(Object? value) {
    if (value is! Map) return;
    final sequence = value['sequence'];
    if (sequence is! int) return;
    final Future<bool> Function() call = switch (value['type']) {
      'write' => () => channel.ptyWrite(id, value['data'] is String ? value['data'] as String : ''),
      'resize' => () => channel.ptyResize(id, value['cols'] as int, value['rows'] as int),
      _ => () async => false,
    };
    _tail = _tail.then((_) async {
      if (_closed) return;
      try {
        final ok = await call();
        if (!_closed) _items.add({'type': 'ack', 'sequence': sequence, if (!ok) 'refusal': 'not-running'});
      } on Object catch (error) {
        _fail(rootTerminalError(error));
      }
    });
  }

  void _fail(Object error) {
    if (_closed) return;
    _items.addError(error);
    unawaited(cancel());
  }

  Future<void> cancel() async {
    if (_closed) return;
    _closed = true;
    await _events?.cancel();
    final attachmentId = _attachmentId;
    if (attachmentId != null) {
      try {
        await channel.ptyDetach(id, attachmentId);
      } on Object {
        // Gone already: nothing is held.
      }
    }
    if (!_items.isClosed) unawaited(_items.close());
  }
}
