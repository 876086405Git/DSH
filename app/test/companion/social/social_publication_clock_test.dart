import 'dart:async';

import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _ClockStore extends MemorySecretStore {
  int reads = 0;
  int writes = 0;
  bool failRead = false;
  bool failWrite = false;
  bool failAfterWrite = false;
  Completer<void>? writeStarted;
  Completer<void>? releaseWrite;

  @override
  Future<String?> read(String key) async {
    if (key != socialIdentityKey) {
      reads++;
      if (failRead) throw StateError('Clock unavailable');
    }
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (key == socialIdentityKey) return super.write(key, value);
    writes++;
    final started = writeStarted;
    if (started != null) {
      writeStarted = null;
      started.complete();
      await releaseWrite!.future;
    }
    if (failWrite) throw StateError('Clock unavailable');
    await super.write(key, value);
    if (failAfterWrite) throw StateError('Clock acknowledgement lost');
  }
}

String _clockKey(SocialIdentity identity) => 'companion.social.publication.v1.${identity.fishId}';

void main() {
  test('a retained identity advances its publication time after a clock rollback', () async {
    final store = _ClockStore();
    final first = await SocialIdentity.load(store);
    final keys = store.values[socialIdentityKey];
    expect(await first.nextPublicationTime(1000), 1000);
    final restored = await SocialIdentity.load(store);
    expect(identical(first, restored), isFalse);
    expect(
      (restored.fishId, restored.publicKey, restored.signingKey),
      (first.fishId, first.publicKey, first.signingKey),
    );
    expect(await restored.nextPublicationTime(900), 1001);
    expect(store.values[socialIdentityKey], keys);
    expect(store.values[_clockKey(first)], '1001');
  });

  test('separate identity loads wait for the previous durable reservation', () async {
    final store = _ClockStore();
    final first = await SocialIdentity.load(store);
    final second = await SocialIdentity.load(store);
    final started = store.writeStarted = Completer<void>();
    final release = store.releaseWrite = Completer<void>();
    var firstDone = false;
    var secondDone = false;
    final a = first.nextPublicationTime(1000).then((stamp) {
      firstDone = true;
      return stamp;
    });
    await started.future.timeout(const Duration(seconds: 5));
    final b = second.nextPublicationTime(1000).then((stamp) {
      secondDone = true;
      return stamp;
    });
    await Future<void>.delayed(Duration.zero);
    expect((firstDone, secondDone, store.reads, store.writes), (false, false, 1, 1));
    expect(store.values[_clockKey(first)], isNull);
    release.complete();
    expect(await Future.wait([a, b]), [1000, 1001]);
    expect(store.values[_clockKey(first)], '1001');
  });

  test('opening imports the database floor without consuming extra versions', () async {
    final store = _ClockStore();
    final identity = await SocialIdentity.load(store);
    await identity.preservePublicationTime(null);
    expect((store.reads, store.writes), (0, 0));
    await identity.preservePublicationTime(400);
    await identity.preservePublicationTime(300);
    await identity.preservePublicationTime(400);
    expect(store.values[_clockKey(identity)], '400');
    expect(store.writes, 1);
    await identity.preservePublicationTime(600);
    expect(store.values[_clockKey(identity)], '600');
    expect(store.writes, 2);
    expect(await identity.nextPublicationTime(500, after: 700), 701);
    expect(await identity.nextPublicationTime(800), 800);
  });

  for (final failure in ['read', 'write', 'acknowledgement']) {
    test('a failed clock $failure is retried from durable state', () async {
      final store = _ClockStore();
      final identity = await SocialIdentity.load(store);
      await identity.preservePublicationTime(500);
      store.failRead = failure == 'read';
      store.failWrite = failure == 'write';
      store.failAfterWrite = failure == 'acknowledgement';
      await expectLater(identity.nextPublicationTime(400), throwsStateError);
      expect(store.values[_clockKey(identity)], failure == 'acknowledgement' ? '501' : '500');
      store.failRead = store.failWrite = store.failAfterWrite = false;
      expect(await identity.nextPublicationTime(400), failure == 'acknowledgement' ? 502 : 501);
    });
  }

  test('a malformed clock does not stop her from publishing', () async {
    final store = _ClockStore();
    final identity = await SocialIdentity.load(store);
    final key = _clockKey(identity);
    store.values[key] = 'broken clock';
    expect(await identity.nextPublicationTime(1000, after: 1500), 1501);
    expect(store.values[key], '1501');
  });

  test('replacing an identity leaves its old clock separate', () async {
    final store = _ClockStore();
    final first = await SocialIdentity.load(store);
    expect(await first.nextPublicationTime(500), 500);
    await store.delete(socialIdentityKey);
    final replacement = await SocialIdentity.load(store);
    expect(replacement.fishId, isNot(first.fishId));
    expect(await replacement.nextPublicationTime(100), 100);
    expect(store.values[_clockKey(first)], '500');
    expect(store.values[_clockKey(replacement)], '100');
  });
}
