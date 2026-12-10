import 'dart:convert';

import 'package:dsh_app/state/github_stars_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Refreshes once with [answer] standing in for the network; returns the hosts asked.
Future<List<String>> _refresh(ProviderContainer container, http.Response Function(Uri url) answer) async {
  final asked = <String>[];
  await http.runWithClient(
    () => container.read(githubStarsProvider.notifier).refresh(),
    () => MockClient((request) async {
      asked.add(request.url.host);
      return answer(request.url);
    }),
  );
  return asked;
}

void main() {
  test('the share host answers, and GitHub is not asked', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final asked = await _refresh(container, (_) => http.Response(jsonEncode({'stars': 41460}), 200));
    expect(container.read(githubStarsProvider), 41460);
    expect(asked, ['go.chimneys.ai']);
  });

  test('with the share host turned away by GitHub, the phone asks GitHub itself', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final asked = await _refresh(
      container,
      (url) => url.host == 'api.github.com'
          ? http.Response(jsonEncode({'stargazers_count': 41461}), 200)
          : http.Response(jsonEncode({'error': 'unavailable'}), 503),
    );
    expect(container.read(githubStarsProvider), 41461);
    expect(asked, ['go.chimneys.ai', 'api.github.com']);
  });

  test('asks at most once in ten minutes, answered or not', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await _refresh(container, (_) => http.Response('', 503)), hasLength(2));
    expect(container.read(githubStarsProvider), isNull);
    expect(await _refresh(container, (_) => http.Response(jsonEncode({'stars': 1}), 200)), isEmpty);
  });
}
