import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/util/bytes.dart';
import 'package:test/test.dart';

void main() {
  test('opens the fixed IK first message and returns its authenticated sender', () {
    final file = jsonDecode(File('test/fixtures/noise-ik.json').readAsStringSync()) as Map<String, Object?>;
    final vector = (file['vectors'] as List<Object?>).single as Map<String, Object?>;
    final keys = vector['staticKeys'] as Map<String, Object?>;
    final receiverKeys = keys['responder'] as Map<String, Object?>;
    final senderKeys = keys['initiator'] as Map<String, Object?>;
    final receiver = X25519KeyPair.fromPrivateKey(fromBase64Url(receiverKeys['privateKey'] as String));
    addTearDown(receiver.destroy);
    final prologueFields = vector['prologue'] as Map<String, Object?>;
    final prologue = fromBase64Url(prologueFields['bytes'] as String);
    final handshake = vector['handshake'] as Map<String, Object?>;
    final first = handshake['message1'] as Map<String, Object?>;
    final message = fromBase64Url(first['message'] as String);
    final result = NoiseIkSession.openFirstMessage(recipient: receiver, prologue: prologue, message: message);
    expect(toBase64Url(result.payload), first['payload']);
    expect(toBase64Url(result.senderPublicKey), senderKeys['publicKey']);
    expect(
      () => NoiseIkSession.openFirstMessage(recipient: receiver, prologue: [], message: message),
      throwsA(isA<NoiseSessionError>()),
    );
    final pinned = NoiseIkSession(
      role: NoiseRole.responder,
      localPrivateKey: receiver.privateKeyBase64Url,
      localPublicKey: receiver.publicKeyBase64Url,
      remotePublicKey: senderKeys['publicKey'] as String,
      prologue: prologue,
    );
    message.last ^= 1;
    expect(() => pinned.readHandshake(message), throwsA(isA<NoiseSessionError>()));
    expect(pinned.isDestroyed, isTrue);
    // The existing pinned session retains the decrypted static even when the
    // payload fails later and the session is destroyed.
    expect(toBase64Url(pinned.remoteStatic!), senderKeys['publicKey']);
    expect(
      () => NoiseIkSession.openFirstMessage(recipient: receiver, prologue: prologue, message: message),
      throwsA(isA<NoiseSessionError>()),
    );
  });
}
