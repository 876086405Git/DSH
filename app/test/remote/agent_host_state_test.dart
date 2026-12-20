// Whether this phone uses a computer's agent host, over the real thing
// (support/local_computer.dart).

@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/remote/ssh/ssh_link.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/agent_host_sources.dart';
import 'support/local_computer.dart';

class _Link extends SshHostLink {
  _Link(this._computer, SshDshMode mode)
    : super(
        config: SshHostConfig(id: 'ssh-1', name: 'pc', host: 'pc', user: 'me', dshMode: mode),
        loadSecrets: () async => const SshSecrets(),
      );
  final LocalComputer _computer;
  @override
  Future<SshTransport> get transport async => _computer;
}

void main() {
  const host = HostRef.ssh('ssh-1');
  final files = agentHostSources();
  late LocalComputer computer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    computer = LocalComputer(Directory.systemTemp.createTempSync('agent host '));
  });

  /// A phone with the app version [id] of the host, connected to the computer.
  ({AgentHostController controller, AgentHostView Function() view}) phone(String id, {SshDshMode mode = SshDshMode.managed}) {
    final container = ProviderContainer(
      overrides: [
        hostLinkProvider.overrideWith((ref, host) => _Link(computer, mode)),
        agentHostPackageProvider.overrideWith(
          (ref) async => AgentHostPackage(id: id, files: {...files, 'lib/id.js': Uint8List.fromList(id.codeUnits)}),
        ),
      ],
    );
    container.listen(agentHostProvider(host), (_, _) {});
    addTearDown(container.dispose);
    return (
      controller: container.read(agentHostProvider(host).notifier),
      view: () => container.read(agentHostProvider(host)),
    );
  }

  test('attach-only and agents-only SSH hosts both support the agent host', () async {
    final attached = phone('2.0.0+5', mode: SshDshMode.attachOnly);
    expect(attached.view().supported, isTrue);
    expect(await attached.controller.connect(), isNull, reason: 'not opted in and none running');
    expect(computer.scripts, 1, reason: 'probed once without installing');

    final agentsOnly = phone('2.0.0+5', mode: SshDshMode.none);
    expect(agentsOnly.view().supported, isTrue);
    await computer.discard();
  });

  test('agents-only SSH host brings up the agent host without prior opt-in', () async {
    final agentsOnly = phone('2.0.0+5', mode: SshDshMode.none);
    expect(await agentsOnly.controller.connect(), isNotNull);
    expect(agentsOnly.view().on, isTrue);
    expect(agentsOnly.view().service?.build, agentsOnly.view().installed?.hash);
    await agentsOnly.controller.setOn(false);
    await computer.discard();
  }, skip: missingForAgentHost());

  test('off until chosen; on for the phones after it; off again ends it', () async {
    final first = phone('2.0.0+5');
    expect(await first.controller.connect(), isNull);
    expect(await first.controller.connect(), isNull);
    expect(computer.scripts, 1, reason: 'looked once');
    expect(Directory('${computer.home.path}/.dsh-go').existsSync(), isFalse);

    await first.controller.setOn(true);
    expect(first.view().error, isNull);
    expect(first.view().service?.build, first.view().installed?.hash);
    expect(await first.controller.connect(), isNotNull);

    // Another phone with an older app uses what is there and does not put its own over it.
    SharedPreferences.setMockInitialValues({});
    final second = phone('1.9.9+9');
    expect(await second.controller.connect(), isNotNull);
    expect([second.view().on, second.view().installed?.id, second.view().updateReady], [true, '2.0.0+5', false]);

    // One with a newer app that was told not to update says there is something newer.
    SharedPreferences.setMockInitialValues({'agent_host.auto_update.ssh-1': false});
    final third = phone('2.1.0+6');
    expect(await third.controller.connect(), isNotNull);
    expect([third.view().installed?.id, third.view().updateReady], ['2.0.0+5', true]);

    await first.controller.setOn(false);
    expect([first.view().on, first.view().error, first.view().service], [false, null, null]);
    expect(await first.controller.connect(), isNull);

    await third.controller.setOn(true);
    expect(third.view().installed?.id, '2.1.0+6', reason: 'nothing was running to wait for');
    await third.controller.remove();
    expect([third.view().on, third.view().error, third.view().installed], [false, null, null]);
    expect(Directory('${computer.home.path}/.dsh-go/host').existsSync(), isFalse);
    await computer.discard();
  }, skip: missingForAgentHost());

  test('why it could not be set up, and an agent request that fails the usual way', () async {
    await computer.discard();
    final broken = phone('2.0.0+5');
    // Nothing can be put in a home that is a file.
    File(computer.home.path).writeAsStringSync('');
    await broken.controller.setOn(true);
    expect([broken.view().on, broken.view().work, broken.view().service], [true, null, null]);
    expect(broken.view().error, isNotNull);
    await expectLater(broken.controller.connect(), throwsA(isA<DshException>()));
    File(computer.home.path).deleteSync();
  }, skip: missingForAgentHost());
}
