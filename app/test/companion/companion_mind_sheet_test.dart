// 她的模型: what can be picked, and 别的模型 from a typed address to her next round.

import 'dart:convert';

import 'package:dsh_app/companion/companion_mind.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/companion/companion_mind_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const companionMindSamples = [
  CompanionMind(
    provider: 'custom-kimi',
    service: 'Kimi',
    label: 'Kimi K3',
    api: ProviderApi.openaiCompletions,
    baseUrl: 'https://api.kimi.example/v1',
    model: 'kimi-k3',
    readsImages: true,
    keyRef: 'custom-kimi',
    apiKey: 'kimi-key',
  ),
  CompanionMind(
    provider: 'custom-kimi',
    service: 'Kimi',
    label: 'kimi-k3-fast',
    api: ProviderApi.openaiCompletions,
    baseUrl: 'https://api.kimi.example/v1',
    model: 'kimi-k3-fast',
    keyRef: 'custom-kimi',
    apiKey: 'kimi-key',
  ),
];

void main() {
  final asked = <http.Request>[];
  late http.Response Function(http.Request) answer;

  Future<ProviderContainer> open(WidgetTester tester) async {
    usePhoneView(tester);
    mockClipboard(tester);
    asked.clear();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'sk-old'});
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showCompanionMindSheet(context), child: const Text('open')),
          ),
        ),
        overrides: [
          companionProviderMindsProvider.overrideWith((ref) async => companionMindSamples),
          companionLightClientProvider.overrideWithValue(
            () => MockClient((request) async {
              asked.add(request);
              return answer(request);
            }),
          ),
        ],
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('open')));
    container.read(settingsProvider);
    await pumpFrames(tester);
    await tester.tap(find.text('open'));
    await pumpFrames(tester, 10);
    return container;
  }

  Finder at(String key) => find.byKey(ValueKey('companion-mind-$key'));
  CompanionMind mindOf(ProviderContainer container) => container.read(settingsProvider).companionMind;

  testWidgets('lists DeepSeek, then the phone\'s providers, then the rest', (tester) async {
    final container = await open(tester);
    expect(mindOf(container), const CompanionMind.deepseek(apiKey: 'sk-old'));
    final order = [
      for (final text in ['DeepSeek Flash', 'DeepSeek V4 Pro', 'Kimi', 'Kimi K3', '别的模型']) find.text(text),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(tester.getTopLeft(order[i - 1]).dy, lessThan(tester.getTopLeft(order[i]).dy));
    }
    await tester.tap(find.text('Kimi K3'));
    await pumpFrames(tester, 10);
    expect(mindOf(container), companionMindSamples.first);

    await tester.tap(find.text('open'));
    await pumpFrames(tester, 10);
    await tester.tap(find.text('DeepSeek V4 Pro'));
    await pumpFrames(tester, 10);
    expect(mindOf(container), const CompanionMind.deepseek(apiKey: 'sk-old', model: 'deepseek-v4-pro'));
  });

  testWidgets('another service: fetches its list, tries a round, says what is wrong, then she uses it', (tester) async {
    final container = await open(tester);
    await tester.tap(at('other'));
    await pumpFrames(tester, 12);

    // Nothing leaves without an address.
    await tester.tap(at('try'));
    await pumpFrames(tester);
    expect(asked, isEmpty);

    await tester.enterText(at('url'), 'https://api.example.com');
    await tester.enterText(at('key'), 'sk-new');
    answer = (request) => request.url.path == '/v1/models'
        ? http.Response(
            jsonEncode({
              'data': [
                {'id': 'big-1'},
                {'id': 'big-2'},
              ],
            }),
            200,
          )
        : http.Response('', 404);
    await tester.tap(at('list'));
    await pumpFrames(tester, 12);
    expect([for (final request in asked) request.url.path], ['/models', '/v1/models']);
    expect(asked.last.headers['Authorization'], 'Bearer sk-new');
    await tester.tap(find.text('big-2').last);
    await pumpFrames(tester, 12);

    asked.clear();
    answer = (_) => http.Response('{"error":{"message":"no such key"}}', 401);
    await tester.tap(at('try'));
    await pumpFrames(tester, 12);
    final body = jsonDecode(asked.single.body) as Map;
    expect('${asked.single.url}', 'https://api.example.com/v1/chat/completions');
    expect([body['model'], (body['tools'] as List).length], ['big-2', 1]);
    expect(find.text('API Key 好像不对，或者已经失效了。'), findsOneWidget);

    answer = (_) => http.Response('{"error":{"message":"big-2 does not support tools"}}', 400);
    await tester.tap(at('try'));
    await pumpFrames(tester, 12);
    expect(find.text('没试成：big-2 does not support tools'), findsOneWidget);

    answer = (_) =>
        http.Response('data: {"choices":[{"delta":{"content":"Hi"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n', 200);
    await tester.tap(at('try'));
    // The stream's own clean-up runs outside the test's clock.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await pumpFrames(tester, 12);
    expect(find.text('通了，可以用。'), findsOneWidget);
    expect(mindOf(container).provider, 'deepseek', reason: 'trying changes nothing');

    await tester.tap(at('use'));
    await pumpFrames(tester, 12);
    final mind = mindOf(container);
    expect(
      ['${mind.endpoint}', mind.model, mind.apiKey, mind.provider],
      ['https://api.example.com/v1/chat/completions', 'big-2', 'sk-new', 'api.example.com'],
    );

    // It is there to pick again, and to change.
    await tester.tap(find.text('open'));
    await pumpFrames(tester, 10);
    expect(find.text('big-2'), findsOneWidget);
    await tester.tap(at('other'));
    await pumpFrames(tester, 12);
    expect(tester.widget<TextField>(at('url')).controller!.text, 'https://api.example.com/v1');
  });
}
