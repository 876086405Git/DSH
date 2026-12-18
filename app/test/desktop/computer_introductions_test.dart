// Two computers meeting through the device that is connected to both, over two real hosts.

@Timeout(Duration(minutes: 3))
library;

import 'package:dsh_app/state/computer_introductions.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/real_host.dart';

void main() {
  final skip = missingForRealHost();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('introduces two computers once, and leaves it at that', () async {
    final a = await RealHost.start(), b = await RealHost.start();
    addTearDown(a.stop);
    addTearDown(b.stop);
    final idA = (await a.connection.gatewayState()).id, idB = (await b.connection.gatewayState()).id;
    final introducer = ComputerIntroducer();

    final done = await introducer.run({idA: a.connection, idB: b.connection});
    expect(done, hasLength(1));
    final known = (await a.connection.gatewayState()).devices.map((d) => d.id);
    expect(known, contains(idB));
    expect((await b.connection.gatewayState()).devices.map((d) => d.id), contains(idA));

    // Not again, not even by a new run of the app.
    expect(await introducer.run({idA: a.connection, idB: b.connection}), isEmpty);
    expect(await ComputerIntroducer().run({idA: a.connection, idB: b.connection}), isEmpty);
  }, skip: skip);

  test('two that know each other already are only noted', () async {
    final a = await RealHost.start(), b = await RealHost.start();
    addTearDown(a.stop);
    addTearDown(b.stop);
    final idA = (await a.connection.gatewayState()).id, idB = (await b.connection.gatewayState()).id;
    await ComputerIntroducer().run({idA: a.connection, idB: b.connection});
    SharedPreferences.setMockInitialValues({});
    final before = (await a.connection.gatewayState()).devices.length;
    expect(await ComputerIntroducer().run({idA: a.connection, idB: b.connection}), hasLength(1));
    expect((await a.connection.gatewayState()).devices, hasLength(before));
  }, skip: skip);

  test('one computer is nobody to meet, and a failure is not tried again at once', () async {
    final a = await RealHost.start();
    addTearDown(a.stop);
    final introducer = ComputerIntroducer();
    expect(await introducer.run({'only': a.connection}), isEmpty);
    // The other one is a connection that goes nowhere.
    final nowhere = DshConnection(Uri.parse('http://127.0.0.1:1'));
    addTearDown(nowhere.close);
    expect(await introducer.run({'a': a.connection, 'b': nowhere}), isEmpty);
    expect(await introducer.run({'a': a.connection, 'b': nowhere}), isEmpty);
  }, skip: skip);
}
