// Start wrangler dev in services/share-worker, then from packages/dsh_remote:
// Set PUB_HOSTED_URL to the hosted URL in packages/dsh_remote/pubspec.lock
// (currently https://pub.flutter-io.cn); a different mirror fails locked setup.
//   dart pub get --enforce-lockfile
//   dart --packages=.dart_tool/package_config.json ../../services/share-worker/scripts/fish-mail-e2e.dart [origin]
// Retry an incomplete cleanup with the same command and --cleanup <recovery.json>.
// Cleanup checks current state; let earlier unconfirmed writes finish before
// relying on that snapshot to discard the recovery credentials.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'package:dsh_remote/dsh_remote.dart'
    show NoiseIkSession, NoiseRole, X25519KeyPair;

typedef Json = Map<String, dynamic>;
typedef _SigningIdentity = ({String id, SimpleKeyPair signing});

final _ed = Ed25519();
String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
List<int> _bytes(String value) => base64Url.decode(base64Url.normalize(value));
String _fishId(List<int> key) => hashes.sha256
    .convert([...utf8.encode('dsh.fish.id.v1\n'), ...key])
    .toString()
    .substring(0, 20);

enum _Punctuation {
  comma(','),
  colon(':'),
  closeArray(']'),
  closeObject('}');

  const _Punctuation(this.text);
  final String text;
}

String _canonical(Object? value) {
  final output = StringBuffer();
  final pending = <Object?>[value];
  // Emit even deeply nested, size-compliant cards without recursive calls.
  while (pending.isNotEmpty) {
    final item = pending.removeLast();
    if (item is _Punctuation) {
      output.write(item.text);
    } else if (item is Map<String, dynamic>) {
      output.write('{');
      pending.add(_Punctuation.closeObject);
      final keys = item.keys.toList()..sort();
      for (var i = keys.length - 1; i >= 0; i--) {
        final key = keys[i];
        pending.add(item[key]);
        pending.add(_Punctuation.colon);
        pending.add(key);
        if (i != 0) pending.add(_Punctuation.comma);
      }
    } else if (item is List) {
      output.write('[');
      pending.add(_Punctuation.closeArray);
      for (var i = item.length - 1; i >= 0; i--) {
        pending.add(item[i]);
        if (i != 0) pending.add(_Punctuation.comma);
      }
    } else if (item == null || item is String || item is bool || item is int) {
      output.write(jsonEncode(item));
    } else {
      throw const FormatException('unexpected signed JSON value');
    }
  }
  return output.toString();
}

void _check(bool ok, String step) {
  if (!ok) throw StateError(step);
}

class _Fish {
  _Fish(this.signing, this.box, this.card);
  final SimpleKeyPair signing;
  final X25519KeyPair box;
  final Json card;
  String get id => card['fishId'] as String;

  static Future<_Fish> create(String name) async {
    final signing = await _ed.newKeyPair();
    final public = await signing.extractPublicKey();
    final box = X25519KeyPair.generate();
    final card = <String, dynamic>{
      'schema': 'dsh.fish.card.v2',
      'fishId': _fishId(public.bytes),
      'publicKey': box.publicKeyBase64Url,
      'signingKey': _b64(public.bytes),
      'fishName': name,
      'ownerAlias': 'E2E',
      'publicPersona': '邻里演练',
      'greetingLine': '你好',
      'tags': ['🐳'],
      'whaleIsland': null,
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
    };
    final signature = await _ed.sign(
      utf8.encode(_canonical(card)),
      keyPair: signing,
    );
    card['signature'] = _b64(signature.bytes);
    return _Fish(signing, box, card);
  }

  NoiseIkSession session(NoiseRole role, Json peer, String recipient) =>
      NoiseIkSession(
        role: role,
        localPrivateKey: box.privateKeyBase64Url,
        localPublicKey: box.publicKeyBase64Url,
        remotePublicKey: peer['publicKey'] as String,
        prologue: utf8.encode('dsh.fish.mail.v1\n$recipient'),
      );
}

Uri _origin(String value) {
  final uri = Uri.parse(value);
  _check(
    (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty,
    'origin must be an HTTP(S) URL',
  );
  return uri;
}

Future<File> _saveRecovery(Uri origin, List<_Fish> fish) async {
  final directory = await Directory.systemTemp.createTemp('dsh-fish-smoke-');
  try {
    // Windows inherits the user's temp directory ACL; use a private per-user
    // TEMP there. On POSIX restrict both modes before writing any seed bytes.
    if (!Platform.isWindows) {
      final result = await Process.run('chmod', ['700', directory.path]);
      _check(result.exitCode == 0, 'could not restrict recovery directory');
    }
    final temporary = File.fromUri(directory.uri.resolve('recovery.tmp'));
    await temporary.create(exclusive: true);
    if (!Platform.isWindows) {
      final result = await Process.run('chmod', ['600', temporary.path]);
      _check(result.exitCode == 0, 'could not restrict recovery file');
    }
    final identities = await Future.wait(
      fish.map(
        (f) async => {
          'fishId': f.id,
          'signingKey': f.card['signingKey'],
          'seed': _b64(await f.signing.extractPrivateKeyBytes()),
        },
      ),
    );
    await temporary.writeAsString(
      jsonEncode({
        'version': 1,
        'origin': origin.toString(),
        'identities': identities,
      }),
      flush: true,
    );
    return await temporary.rename(
      File.fromUri(directory.uri.resolve('recovery.json')).path,
    );
  } catch (_) {
    await directory.delete(recursive: true);
    rethrow;
  }
}

Future<({Uri origin, List<_SigningIdentity> identities})> _loadRecovery(
  File file,
) async {
  final identities = <_SigningIdentity>[];
  try {
    final data = jsonDecode(await file.readAsString()) as Json;
    final origin = _origin(data['origin'] as String);
    final entries = data['identities'] as List;
    _check(data['version'] == 1 && entries.length == 2, 'recovery format');
    for (final entry in entries) {
      final seed = _bytes(entry['seed'] as String);
      _check(seed.length == 32, 'recovery seed length');
      final signing = await _ed.newKeyPairFromSeed(seed);
      final public = await signing.extractPublicKey();
      final id = _fishId(public.bytes);
      identities.add((id: id, signing: signing));
      _check(
        entry['fishId'] == id && entry['signingKey'] == _b64(public.bytes),
        'recovery identity mismatch',
      );
    }
    _check(identities[0].id != identities[1].id, 'recovery identities overlap');
    return (origin: origin, identities: identities);
  } catch (_) {
    for (final identity in identities) {
      identity.signing.destroy();
    }
    // JSON/base64 FormatException includes its source: never echo that source.
    throw const FormatException('recovery file is invalid or unreadable');
  }
}

Future<void> _verifyCard(Json card, String expectedId) async {
  final payload = Map<String, dynamic>.from(card);
  final sig = _bytes(payload.remove('signature') as String);
  final key = SimplePublicKey(
    _bytes(card['signingKey'] as String),
    type: KeyPairType.ed25519,
  );
  _check(
    card['schema'] == 'dsh.fish.card.v2' &&
        card['fishId'] == expectedId &&
        _fishId(key.bytes) == expectedId,
    'card identity mismatch',
  );
  _check(
    await _ed.verify(
      utf8.encode(_canonical(payload)),
      signature: Signature(sig, publicKey: key),
    ),
    'card signature mismatch',
  );
}

class _Mailbox {
  _Mailbox(this.origin);
  final Uri origin;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  int lastTime = 0;
  int unconfirmedWrites = 0;

  Future<dynamic> request(
    String method,
    String fishId,
    String action, {
    SimpleKeyPair? signer,
    List<int> body = const [],
    int expected = 204,
  }) async {
    final createsData =
        (method == 'PUT' && action == 'card') ||
        (method == 'POST' && action == 'mail');
    if (createsData) unconfirmedWrites++;
    final uri = origin.resolve('/api/fish/v1/$fishId/$action');
    final req = await client.openUrl(method, uri);
    req.followRedirects = false;
    if (signer != null) {
      // Identical reads in the same millisecond would have identical signatures.
      final time = math.max(
        lastTime + 1,
        DateTime.now().millisecondsSinceEpoch,
      );
      lastTime = time;
      final message =
          'dsh.fish.req.v1\n$method\n${uri.path}\n$time\n${hashes.sha256.convert(body)}';
      final sig = await _ed.sign(utf8.encode(message), keyPair: signer);
      req.headers.set(
        'X-Fish-Key',
        _b64((await signer.extractPublicKey()).bytes),
      );
      req.headers.set('X-Fish-Time', time);
      req.headers.set('X-Fish-Sig', _b64(sig.bytes));
    }
    if (body.isNotEmpty) {
      req.headers.contentType = action == 'mail'
          ? ContentType.binary
          : ContentType.json;
      req.add(body);
    }
    HttpClientResponse res;
    try {
      res = await req.close().timeout(const Duration(seconds: 20));
    } on TimeoutException catch (error, stack) {
      req.abort(error, stack);
      rethrow;
    }
    if (createsData && res.statusCode == 204) unconfirmedWrites--;
    final output = StringBuffer();
    final subscription = res.transform(utf8.decoder).listen(output.write);
    try {
      await subscription.asFuture<void>().timeout(const Duration(seconds: 20));
    } finally {
      // The response is already available, so request.abort no longer applies.
      await subscription.cancel();
    }
    final text = output.toString();
    _check(
      res.statusCode == expected,
      '$method $action expected $expected, got ${res.statusCode}',
    );
    return text.isEmpty ? null : jsonDecode(text);
  }

  Future<List<String>> cleanup(String fishId, SimpleKeyPair signing) async {
    final failures = <String>[];
    Future<void> attempt(String step, Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        failures.add('$fishId $step: $error');
      }
    }

    await attempt('acknowledge remaining mail', () async {
      final inbox = await request(
        'GET',
        fishId,
        'mail',
        signer: signing,
        expected: 200,
      );
      final frames = inbox['frames'] as List;
      if (frames.isNotEmpty) {
        await request(
          'POST',
          fishId,
          'mail/ack',
          signer: signing,
          body: utf8.encode(
            jsonEncode({'ids': frames.map((frame) => frame['id']).toList()}),
          ),
        );
      }
    });
    await attempt('verify empty mailbox', () async {
      final inbox = await request(
        'GET',
        fishId,
        'mail',
        signer: signing,
        expected: 200,
      );
      _check((inbox['frames'] as List).isEmpty, 'mail remains after cleanup');
    });
    await attempt('delete card', () async {
      await request('DELETE', fishId, 'card', signer: signing);
    });
    await attempt('verify missing card', () async {
      await request('GET', fishId, 'card', expected: 404);
    });
    return failures;
  }

  Future<void> exchange(
    _Fish sender,
    Json peerCard,
    _Fish recipient,
    Json senderCard,
  ) async {
    // Both parties have already fetched and verified their neighbor's card.
    final outgoing = sender.session(
      NoiseRole.initiator,
      peerCard,
      recipient.id,
    );
    final message = {
      'v': 1,
      'kind': 'card',
      'from': sender.card,
      'at': DateTime.now().millisecondsSinceEpoch,
      'body': <String, dynamic>{},
    };
    try {
      final frame = outgoing.writeHandshake(utf8.encode(jsonEncode(message)));
      await request('POST', recipient.id, 'mail', body: frame);
    } finally {
      outgoing.destroy();
    }

    final inbox = await request(
      'GET',
      recipient.id,
      'mail',
      signer: recipient.signing,
      expected: 200,
    );
    final frames = inbox['frames'] as List;
    _check(frames.length == 1, 'recipient expected exactly one new frame');
    final frame = frames.single as Json;
    final incoming = recipient.session(
      NoiseRole.responder,
      senderCard,
      recipient.id,
    );
    try {
      final envelope = jsonDecode(
        utf8.decode(incoming.readHandshake(_bytes(frame['body'] as String))),
      ) as Json;
      final from = envelope['from'] as Json;
      await _verifyCard(from, sender.id);
      _check(
        _b64(incoming.remoteStatic!) == from['publicKey'],
        'handshake/card X25519 identity mismatch',
      );
      _check(
        _canonical(envelope) == _canonical(message),
        'decrypted mail differs from the sent envelope',
      );
    } finally {
      incoming.destroy();
    }

    await request(
      'POST',
      recipient.id,
      'mail/ack',
      signer: recipient.signing,
      body: utf8.encode(
        jsonEncode({
          'ids': [frame['id']],
        }),
      ),
    );
    final empty = await request(
      'GET',
      recipient.id,
      'mail',
      signer: recipient.signing,
      expected: 200,
    );
    _check(
      (empty['frames'] as List).isEmpty,
      'acknowledged frame remains in mailbox',
    );
  }
}

Future<void> _finishCleanup(
  _Mailbox api,
  List<_SigningIdentity> identities,
  File recovery,
) async {
  final results = await Future.wait(
    identities.map((identity) => api.cleanup(identity.id, identity.signing)),
  );
  final failures = results.expand((result) => result).toList();
  if (api.unconfirmedWrites != 0) {
    failures.add(
      'a business write did not return 204. It may complete after this cleanup. '
      'Keep the recovery file until that write has finished.',
    );
  }
  if (failures.isEmpty) {
    try {
      await recovery.delete();
    } catch (error) {
      failures.add('remove recovery file: $error');
    }
  }
  if (failures.isNotEmpty) {
    stderr.writeln('cleanup incomplete:\n${failures.join('\n')}');
    stderr.writeln('retry cleanup with --cleanup ${jsonEncode(recovery.path)}');
    exitCode = 1;
  }
}

Future<void> main(List<String> args) async {
  if (args.length == 2 && args.first == '--cleanup') {
    final file = File(args[1]);
    final recovered = await _loadRecovery(file);
    final api = _Mailbox(recovered.origin);
    try {
      await _finishCleanup(api, recovered.identities, file);
    } finally {
      for (final identity in recovered.identities) {
        identity.signing.destroy();
      }
      api.client.close(force: true);
    }
    if (exitCode == 0) {
      stdout.writeln('ok - 原身份当前可见的邮箱已清空，名片均返回 404，恢复文件已删除');
    }
    return;
  }
  if (args.length > 1 || (args.isNotEmpty && args.first == '--cleanup')) {
    throw ArgumentError(
      'usage: fish-mail-e2e.dart [origin] | --cleanup <recovery.json>',
    );
  }
  final api = _Mailbox(
    _origin(args.isEmpty ? 'http://127.0.0.1:8787' : args.single),
  );
  final fish = await Future.wait([_Fish.create('小汐'), _Fish.create('泡泡')]);
  File? recovery;
  try {
    recovery = await _saveRecovery(api.origin, fish);
    stderr.writeln('recovery file: ${recovery.path}');
    final cards = <Json>[];
    for (final f in fish) {
      await api.request(
        'PUT',
        f.id,
        'card',
        signer: f.signing,
        body: utf8.encode(jsonEncode(f.card)),
      );
      final card =
          await api.request('GET', f.id, 'card', expected: 200) as Json;
      await _verifyCard(card, f.id);
      _check(
        _canonical(card) == _canonical(f.card),
        'hosted card differs from published card',
      );
      cards.add(card);
    }
    stdout.writeln('ok - 两份独立身份，双方托管名片均已验签');
    await api.exchange(fish[0], cards[1], fish[1], cards[0]);
    await api.exchange(fish[1], cards[0], fish[0], cards[1]);
    stdout.writeln('ok - 双向 Noise IK 投信、解密、发送者校验、ack 与空箱复读');
  } finally {
    try {
      if (recovery != null) {
        await _finishCleanup(
          api,
          fish.map((f) => (id: f.id, signing: f.signing)).toList(),
          recovery,
        );
      }
    } finally {
      for (final f in fish) {
        f.box.destroy();
        f.signing.destroy();
      }
      api.client.close(force: true);
    }
  }
  if (exitCode == 0) {
    stdout.writeln('ok - 双方邮箱已清空，名片均返回 404');
  }
}
