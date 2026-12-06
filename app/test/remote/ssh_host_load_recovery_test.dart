import 'dart:async';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/read_list_epoch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _Store extends InMemorySharedPreferencesStore {
  _Store() : super.empty();

  bool unavailable = false;
  Completer<void>? readStarted;
  Completer<void>? resumeRead;

  @override
  Future<Map<String, Object>> getAll() async {
    if (unavailable) throw StateError('preferences temporarily unreadable');
    readStarted?.complete();
    await resumeRead?.future;
    return super.getAll();
  }
}

const _a = SshHostConfig(id: 'ssh-a', name: 'A', host: 'a.example.test', user: 'test');
const _b = SshHostConfig(id: 'ssh-b', name: 'B', host: 'b.example.test', user: 'test');
const _c = SshHostConfig(id: 'ssh-c', name: 'C', host: 'c.example.test', user: 'test');

void main() {
  late _Store store;
  late MemorySecretStore secrets;
  late ProviderContainer container;

  ProviderContainer open() {
    SharedPreferences.resetStatic();
    return ProviderContainer(overrides: [secretStoreProvider.overrideWithValue(secrets)]);
  }

  setUp(() {
    final original = SharedPreferencesStorePlatform.instance;
    store = _Store();
    secrets = MemorySecretStore();
    SharedPreferencesStorePlatform.instance = store;
    container = open();
    addTearDown(() {
      container.dispose();
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = original;
    });
  });

  Future<HostsController> reopen({bool unavailable = false}) async {
    container.dispose();
    store.unavailable = unavailable;
    container = open();
    final hosts = container.read(hostsProvider.notifier);
    await hosts.ready;
    return hosts;
  }

  Future<void> seed() async {
    final hosts = container.read(hostsProvider.notifier);
    expect(await hosts.saveSsh(_a, secrets: const SshSecrets(password: 'fixture-A')), isTrue);
    expect(await hosts.saveSsh(_b), isTrue);
  }

  List<String> savedIds() => container.read(hostsProvider).ssh.map((host) => host.id).toList();

  test('a genuinely empty store accepts its first SSH host', () async {
    final hosts = container.read(hostsProvider.notifier);
    await hosts.ready;
    expect(container.read(hostsProvider).loaded, isTrue);
    expect(await hosts.saveSsh(_c), isTrue);
    await reopen();
    expect(savedIds(), [_c.id]);
  });

  test('a save retries a failed initial read and preserves existing SSH hosts', () async {
    await seed();
    final hosts = await reopen(unavailable: true);
    final loadedAfterFailure = container.read(hostsProvider).loaded;
    store.unavailable = false;
    expect(await hosts.saveSsh(_c), isTrue);
    await reopen();
    expect(savedIds(), [_a.id, _b.id, _c.id]);
    expect(loadedAfterFailure, isFalse);
  });

  test('unreadable metadata leaves credentials and existing hosts untouched', () async {
    await seed();
    final hosts = await reopen(unavailable: true);
    final before = Map.of(secrets.values);
    final epoch = container.read(readListCredentialEpochProvider);
    expect(await hosts.saveSsh(_c, secrets: const SshSecrets(password: 'fixture-C')), isFalse);
    await hosts.removeSsh(_a.id);
    expect(secrets.values, before);
    expect(container.read(readListCredentialEpochProvider), epoch);
    expect(container.read(hostsProvider).loaded, isFalse);
    await reopen();
    expect(savedIds(), [_a.id, _b.id]);
  });

  test('overlapping add, removal and pin use the recovered host list', () async {
    await seed();
    final hosts = await reopen(unavailable: true);
    store.unavailable = false;
    final started = store.readStarted = Completer<void>();
    final resume = store.resumeRead = Completer<void>();
    final saving = hosts.saveSsh(_c);
    await started.future;
    final removing = hosts.removeSsh(_b.id);
    final pinning = hosts.pinHostKey(_a.id, const PresentedHostKey('ssh-ed25519', 'fixture-pin'));
    resume.complete();
    expect(await saving, isTrue);
    await removing;
    await pinning;
    store.readStarted = null;
    store.resumeRead = null;
    await reopen();
    expect(savedIds(), [_a.id, _c.id]);
    expect(container.read(hostsProvider).sshById(_a.id)?.hostKeyFingerprint, 'fixture-pin');
  });

  test('resetting a saved pin can itself recover from an earlier read failure', () async {
    await seed();
    await container.read(hostsProvider.notifier).pinHostKey(_a.id, const PresentedHostKey('ssh-ed25519', 'fixture-pin'));
    final hosts = await reopen(unavailable: true);
    store.unavailable = false;
    await hosts.resetHostKey(_a.id);
    await reopen();
    expect(savedIds(), [_a.id, _b.id]);
    expect(container.read(hostsProvider).sshById(_a.id)?.hostKeyFingerprint, isNull);
  });
}
