import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/shell/system_entry_host.dart';
import 'package:dsh_app/ui/web/web_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../chat/support/harness.dart';
import 'support/fake_relay.dart';

const _host = SshHostConfig(id: 'ssh-saved', name: 'Saved SSH machine', host: 'machine.example.test', user: 'test');

class _Preferences extends InMemorySharedPreferencesStore {
  _Preferences()
    : super.withData({
        'flutter.${HostsController.prefsKey}': jsonEncode([_host.toJson()]),
      });
  bool unavailable = false;
  Completer<void>? readStarted;
  Completer<void>? releaseRead;

  @override
  Future<Map<String, Object>> getAll() async {
    if (unavailable) throw StateError('temporary preference failure');
    if (readStarted case final started? when !started.isCompleted) started.complete();
    await releaseRead?.future;
    return super.getAll();
  }
}

void main() {
  late _Preferences store;
  setUp(() {
    final previous = SharedPreferencesStorePlatform.instance;
    store = _Preferences();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });
  });

  test('an active SSH host with unreadable metadata finishes with a connection error', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    store.unavailable = true;
    container.read(activeHostProvider.notifier).select(HostRef.ssh(_host.id));
    await container.read(hostsProvider.notifier).ready;
    final connection = container.read(activeConnectionProvider);
    expect(connection.hasError, isTrue);
    expect(connection.isLoading, isFalse);
  });

  test('retrying the SSH connection reads recovered metadata before looking up a link', () async {
    final host = HostRef.ssh(_host.id);
    final container = ProviderContainer(overrides: [hostLinkProvider.overrideWith((ref, host) => null)]);
    addTearDown(container.dispose);
    store.unavailable = true;
    await container.read(hostsProvider.notifier).ready;
    store.unavailable = false;
    container.read(remoteConnectionProvider(host).notifier).retry();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(hostsProvider).sshById(_host.id)?.name, _host.name);
  });

  for (final (entry, newerChoice) in [
    for (final shortcut in ['native shortcut', 'web shortcut'])
      for (final choice in [null, 'host', 'session']) (shortcut, choice),
    ('host list', null),
    ('retry from the host list', null),
  ]) {
    final behavior = newerChoice == null
        ? 're-reads saved hosts'
        : 'leaves a newer manual $newerChoice selection alone';
    testWidgets('$entry $behavior after a failed initial load', (tester) async {
      for (final name in ['dsh/shortcuts', 'dsh/share']) {
        final channel = MethodChannel(name);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => true);
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      }
      final page = ValueNotifier<Widget>(const SizedBox());
      addTearDown(page.dispose);
      await tester.pumpWidget(
        testApp(
          ValueListenableBuilder<Widget>(
            valueListenable: page,
            builder: (_, child, _) => Scaffold(body: child),
          ),
          overrides: [
            ...ChatHarness().overrides,
            relayBackendProvider.overrideWithValue(FakeRelayBackend()),
            hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(HostLinkStatus.idle)),
          ],
        ),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
      SharedPreferences.resetStatic();
      store.unavailable = true;
      await container.read(hostsProvider.notifier).ready;
      expect(container.read(hostsProvider).loaded, isFalse);
      store.unavailable = false;
      final retryInPlace = entry == 'retry from the host list';
      if (retryInPlace) {
        // Keep only this preferences key unreadable while the rest of the page loads.
        await (await SharedPreferences.getInstance()).setInt(HostsController.prefsKey, 1);
      }
      page.value = switch (entry) {
        'native shortcut' => const SystemEntryHost(),
        'web shortcut' => const WebEntryHost(),
        _ => const RemoteScreen(),
      };
      await pumpFrames(tester);
      if (retryInPlace) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(HostsController.prefsKey, jsonEncode([_host.toJson()]));
        final retry = find.byKey(const ValueKey('retry-ssh-host-list'));
        await tester.scrollUntilVisible(retry, 200, scrollable: find.byType(Scrollable).first);
        await tester.tap(retry);
        await pumpFrames(tester);
      } else if (entry.endsWith('shortcut')) {
        Future<void> openChat(HostRef host, String id) async {
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'dsh/shortcuts',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('entry', {'kind': 'chat', 'host': host.encode(), 'sessionId': id}),
            ),
            (_) {},
          );
          await pumpFrames(tester);
        }

        if (newerChoice == null) {
          await openChat(HostRef.ssh(_host.id), 'chat-a');
          expect(container.read(activeHostProvider), HostRef.ssh(_host.id));
          expect(container.read(currentSessionProvider), 'chat-a');
        } else {
          // Warm the launcher and its independent startup reads before pausing SSH metadata.
          await openChat(HostRef.local, 'first-local-chat');
          SharedPreferences.resetStatic();
          final started = store.readStarted = Completer<void>();
          final release = store.releaseRead = Completer<void>();
          final wanted = newerChoice == 'host' ? const HostRef.relay('manual-host') : HostRef.local;
          try {
            await openChat(HostRef.ssh(_host.id), 'older-shortcut');
            expect(started.isCompleted, isTrue);
            if (newerChoice == 'host') container.read(activeHostProvider.notifier).select(wanted);
            container.read(currentSessionProvider.notifier).select('manual-chat');
          } finally {
            release.complete();
          }
          await pumpFrames(tester);
          expect(container.read(activeHostProvider), wanted);
          expect(container.read(currentSessionProvider), 'manual-chat');
        }
      }
      expect(container.read(hostsProvider).sshById(_host.id)?.name, _host.name);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });
  }
}
