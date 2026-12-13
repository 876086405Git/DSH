// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
part of 'tunnel_carrier.dart';

const _completeReadLimit = 32 * 1024 * 1024;
const _largeDownloadChunk = 1024 * 1024;
final _binaryTransferId = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

bool _isCompleteWorkspaceRead(Map<String, Object?> args) =>
    !args.containsKey('range') &&
    !args.containsKey('offset') &&
    !args.containsKey('length') &&
    !asMapOrEmpty(args['options']).containsKey('range');

int _workspaceTransferLimit(RemoteHostSession session) {
  final mode = session.rpc.channel.verifiedMode;
  if (mode == RemoteTransportMode.lan || mode == RemoteTransportMode.p2p) return 1024 * 1024 * 1024;
  final member = mode != null && session.capabilities.contains('workspace.upload.relay.100m.v1');
  return (member ? 100 : 20) * 1024 * 1024;
}

Future<JsonMap> _openBinaryRead(RemoteHostSession session, JsonMap args, Duration timeout) async {
  return asMapOrEmpty(
    await session.rpc.call('workspace.read.binary.open', {
      'payload': {'args': args},
    }, timeout: timeout),
  );
}

/// A range-less Gateway call returns the original metadata plus its raw bytes.
Future<Object?> _readWorkspaceBinary(RemoteHostSession session, Map<String, Object?> args, Duration timeout) async {
  final opened = await _openBinaryRead(session, args, timeout);
  if (opened['kind'] == 'inline') return opened['response'];
  final bytes = BytesBuilder(copy: false);
  await _receiveBinary(session, opened, timeout, download: false, onChunk: bytes.add);
  return {
    'ok': true,
    'value': {...asMap(opened['metadata'])!, 'data': bytes.takeBytes()},
  };
}

mixin _WorkspaceDownload on DshCarrier implements WorkspaceDownloadCarrier {
  RemoteHostSession? get session;
  Duration get callTimeout;
  RpcError _foldRpcFailure(String endpoint, RemoteRpcException error);

  @override
  Future<int?> downloadWorkspaceFile(
    String sessionId,
    String path,
    DshFileStat stat, {
    required FutureOr<void> Function(Uint8List chunk) onChunk,
    void Function(int received, int total)? onProgress,
    int? maxBytes,
  }) async {
    final live = session;
    if (live == null || live.isClosed) throw const DshTransportException('The file connection ended.');
    final download = live.capabilities.contains('workspace.download.binary.v1');
    final size = stat.bytes;
    // A preview-only Host cannot open an unbounded original file. Keep the
    // existing byte windows for those files and for pre-binary Hosts.
    final preview =
        live.capabilities.contains('workspace.read.binary.v1') &&
        size != null &&
        size <= _completeReadLimit &&
        size <= _workspaceTransferLimit(live);
    if (!download && !preview) return null;
    if (size != null && size > _workspaceTransferLimit(live)) throw _fileTooLarge;
    try {
      final opened = download
          ? asMapOrEmpty(
              await live.rpc.call('workspace.download.open', {
                'sessionId': sessionId,
                'path': path,
                if (live.capabilities.contains('workspace.download.chunk.1m.v1')) 'chunkBytes': _largeDownloadChunk,
              }, timeout: callTimeout),
            )
          : await _openBinaryRead(live, {'workspaceFileScopeId': sessionId, 'path': path}, callTimeout);
      if (!download && opened['kind'] == 'inline') {
        final response = asMapOrEmpty(opened['response']);
        if (response['ok'] == false) throw DshRemoteException.fromJson(response['error']);
        if (response['ok'] != true || asMap(response['value'])?['data'] != '') throw _invalidBinary;
        if (size != 0) throw _fileChanged;
        return 0;
      }
      return await _receiveBinary(
        live,
        opened,
        callTimeout,
        download: download,
        stat: stat,
        maxBytes: maxBytes,
        onChunk: onChunk,
        onProgress: onProgress,
      );
    } on RemoteRpcException catch (error) {
      if (error.code == 'WORKSPACE_TOO_LARGE') throw _fileTooLarge;
      if (error.code == 'WORKSPACE_CHANGED') throw _fileChanged;
      throw _foldRpcFailure('workspaceFiles/readBytes', error).error;
    }
  }
}

const _invalidBinary = DshProtocolException('Invalid binary workspace transfer.');
const _fileChanged = DshRemoteException('workspace-file/changed', 'The file changed while reading.');
const _fileTooLarge = DshRemoteException('workspace-file/too-large', 'The file exceeds the download limit.');

/// Only one chunk in flight. Keep the same RPC even for cleanup after a
/// failed write or reconnect; transfer IDs are scoped to one Noise channel.
Future<int> _receiveBinary(
  RemoteHostSession session,
  Map<String, Object?> opened,
  Duration timeout, {
  required bool download,
  required FutureOr<void> Function(Uint8List chunk) onChunk,
  DshFileStat? stat,
  int? maxBytes,
  void Function(int received, int total)? onProgress,
}) async {
  final id = opened['transferId'];
  if (id is! String || !_binaryTransferId.hasMatch(id)) throw _invalidBinary;
  final rpc = session.rpc;
  try {
    final total = asInt(opened['totalBytes']);
    if (total == null || total < 0) throw _invalidBinary;
    final large = download && session.capabilities.contains('workspace.download.chunk.1m.v1');
    final step = large ? _largeDownloadChunk : remoteTransferChunkBytes;
    if (download) {
      if (opened.length != (large ? 3 : 2) || (large && opened['chunkBytes'] != step)) throw _invalidBinary;
    } else {
      final metadata = asMap(opened['metadata']);
      if (opened['kind'] != 'chunked' ||
          total < 1 ||
          total > _completeReadLimit ||
          opened['totalChunks'] != (total + step - 1) ~/ step ||
          metadata == null ||
          metadata.containsKey('data')) {
        throw _invalidBinary;
      }
      final version = asString(metadata['version']);
      if (stat != null && stat.version.isNotEmpty && version != null && version != stat.version) throw _fileChanged;
    }
    if (maxBytes != null && total > maxBytes) throw _fileTooLarge;
    final expected = stat?.bytes;
    if (expected != null && expected != total) throw _fileChanged;
    final method = download ? 'workspace.download.chunk' : 'workspace.read.binary.chunk';
    var offset = 0;
    for (var index = 0; offset < total; index++) {
      if (total > _workspaceTransferLimit(session)) throw _fileTooLarge;
      final chunk = asMapOrEmpty(await rpc.call(method, {'transferId': id, 'index': index}, timeout: timeout));
      final data = chunk['data'];
      if (chunk['kind'] != 'workspace.binary.chunk' ||
          chunk['transferId'] != id ||
          chunk['index'] != index ||
          data is! Uint8List ||
          data.length != (total - offset).clamp(0, step)) {
        throw _invalidBinary;
      }
      if (total > _workspaceTransferLimit(session)) throw _fileTooLarge;
      await onChunk(data);
      offset += data.length;
      onProgress?.call(offset, total);
    }
    return total;
  } finally {
    final close = download ? 'workspace.download.close' : 'harness.remote.transfer.close';
    try {
      await rpc.call(close, {'transferId': id}, timeout: const Duration(seconds: 5));
    } on RemoteRpcException {
      // Final download chunks already retire the handle; cleanup is best effort.
    }
  }
}
