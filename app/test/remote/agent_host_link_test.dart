// The agent host on a computer, for real: the app's scripts run in this
// machine's own shell with a home of their own, its Node runs the host, and
// the "SSH" tunnel is a plain socket.

@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/remote/ssh/agent_host_link.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/remote/ssh/windows_shell.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_host_sources.dart';
import 'support/local_computer.dart';

void main() {
  final skip = missingForAgentHost();

  group('on a computer', () {
    late Directory home;
    late LocalComputer computer;
    late AgentHostLink link;
    final package = AgentHostPackage(id: '2.0.0+5', files: agentHostSources());

    setUp(() {
      home = Directory.systemTemp.createTempSync("agent host's ");
      computer = LocalComputer(home);
      link = AgentHostLink(() async => computer);
    });
    tearDown(() async {
      if ((await link.find()).service != null) await link.stop();
      await link.close();
      await computer.discard();
    });

    test('installed, started, found again by another phone, stopped and removed', () async {
      var seen = await link.find();
      expect([seen.installed, seen.service], [null, null]);

      await link.install(package);
      seen = await link.find();
      expect([seen.installed?.id, seen.installed?.hash, seen.service], ['2.0.0+5', package.hash, null]);
      expect(home.listSync(recursive: true).where((f) => f.path.contains('incoming')), isEmpty);

      expect((await link.start(package.hash)).build, package.hash);
      final channel = AgentChannel(() => link.connection!.connectWebSocket(agentBackendsChannelPath));
      expect((await channel.settings()).maxLive, greaterThan(0));
      await channel.dispose();

      final other = AgentHostLink(() async => computer);
      final scripts = computer.scripts;
      expect((await other.find()).service?.build, package.hash);
      expect(computer.scripts, scripts + 1);
      await other.close();

      await link.stop();
      expect((await link.find()).service, isNull);
      await link.uninstall(package.hash);
      expect((await link.find()).installed, isNull);
      expect(Directory('${home.path}/.dsh-go/agents').existsSync(), isTrue);
    });

    test('a newer app replaces the running version, which keeps its address', () async {
      await link.install(package);
      await link.start(package.hash);
      final before = link.connection!;
      final next = AgentHostPackage(
        id: '2.0.1+6',
        files: {...package.files, 'lib/note.js': ascii.encode('// newer\n')},
      );
      await link.install(next);
      for (var i = 0; ; i++) {
        try {
          if ((await before.agentHostService()).build == next.hash) break;
        } on DshException {
          // Changing over.
        }
        if (i == 100) fail('the new version did not take over');
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      await link.find();
    });

    test('a host that cannot start says why', () async {
      final broken = {...package.files, 'lib/server.js': utf8.encode('${utf8.decode(package.files['lib/server.js']!)}\nthrow new Error("broken here");\n')};
      await expectLater(
        link.install(AgentHostPackage(id: '2.0.0+5', files: broken)),
        throwsA(isA<AgentHostException>().having((e) => e.detail, 'detail', contains('broken here'))),
      );
      expect((await link.find()).installed, isNull);
    });

    test('no Node on the computer', () async {
      // The shell's own tools, and nothing that has Node.
      final without = AgentHostLink(() async => LocalComputer(home, path: Platform.isWindows ? r'D:\Tools\Git\usr\bin' : '/nowhere'));
      await expectLater(
        without.install(package),
        throwsA(isA<AgentHostException>().having((e) => e.kind, 'kind', AgentHostFailure.noNode)),
      );
      expect(Directory('${home.path}/.dsh-go').existsSync(), isFalse);
      await without.close();
    }, skip: Platform.isWindows ? null : 'Node may be in /usr/bin, which is looked at by name');
  }, skip: skip);

  test('a file reaches a Windows computer whole', () async {
    final home = Directory.systemTemp.createTempSync('receive ');
    final bytes = Uint8List.fromList([for (var i = 0; i < 300000; i++) (i * 7 + i ~/ 256) & 0xff]);
    final process = await Process.start('cmd', [
      '/c',
      ...windowsReceiveCommand('.dsh-go', 'incoming-1.tgz').split(' '),
    ], environment: {'USERPROFILE': home.path});
    process.stdin.add(windowsReceiveInput(bytes));
    await process.stdin.close();
    final error = await process.stderr.transform(utf8.decoder).join();
    expect(await process.exitCode, 0, reason: error);
    expect(File('${home.path}/.dsh-go/incoming-1.tgz').readAsBytesSync(), bytes);
    home.deleteSync(recursive: true);
  }, skip: Platform.isWindows ? null : 'PowerShell');
}
