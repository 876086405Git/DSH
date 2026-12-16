import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_host_sources.dart';

void main() {
  testWidgets('the app carries every file of the host', (tester) async {
    final package = await tester.runAsync(() => AgentHostPackage.load(rootBundle, id: '2.0.0+5'));
    expect(package!.files.keys.toSet(), agentHostSources().keys.toSet());
    expect(package.hash, AgentHostPackage(id: 'x', files: agentHostSources()).hash);
  });

  test('which version is newer', () {
    bool newer(String a, String? b) => AgentHostPackage(id: a, files: const {}).isNewerThan(b);
    expect(newer('2.0.0+12161200', null), isTrue);
    expect(newer('2.0.0+12161200', '1.9.2+12140330'), isTrue);
    expect(newer('2.0.1+1', '2.0.0+12161200'), isTrue);
    expect(newer('2.0.0+12170000', '2.0.0+12161200'), isTrue);
    expect(newer('2.0.0+12161200', '2.0.0+12161200'), isFalse);
    expect(newer('1.9.2+12990000', '2.0.0+12161200'), isFalse);
    expect(newer('2.0.0-beta.1+12161300', '2.0.0+12161200'), isTrue);
  });
}
