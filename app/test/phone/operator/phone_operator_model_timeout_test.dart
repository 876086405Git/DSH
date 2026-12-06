import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show ProviderApi;
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _IdleClient extends http.BaseClient {
  final chunks = StreamController<List<int>>(onCancel: () => Future<void>.microtask(() {}));
  var closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async => http.StreamedResponse(chunks.stream, 200);

  @override
  void close() => closed = true;
}

void main() {
  testWidgets('an idle physical response expires without waiting for its EOF', (tester) async {
    final client = _IdleClient();
    Object? error;
    var completed = false;
    streamPhoneOperatorModel(
      model: PhoneOperatorModel(
        endpoint: Uri.parse('https://model.example.invalid/v1/messages'),
        protocol: ProviderApi.anthropicMessages,
        model: 'fixture',
        apiKey: 'fixture',
      ),
      rules: 'rules',
      context: 'context',
      cancellation: PhoneOperatorCancellation(),
      clientFactory: () => client,
      idleTimeout: const Duration(seconds: 2),
    ).drain<void>().then<void>(
      (_) {
        completed = true;
      },
      onError: (Object value) {
        error = value;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1999));
    expect(error, isNull);
    expect(client.closed, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(error, isA<PhoneOperatorModelError>().having((value) => value.code, 'code', 'timeout'));
    expect(completed, isFalse);
    expect(client.closed, isTrue);
    unawaited(client.chunks.close());
    await tester.pump();
  });
}
