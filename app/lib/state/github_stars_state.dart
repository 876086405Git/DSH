// The project's star count on GitHub, for the foot of 来过的日子, asked only
// when the calendar opens: nothing is sent while nobody looks.
//
// First the share host (GET /api/github/stars, which keeps GitHub's answer ten
// minutes), since phones reach it where GitHub may not. It has no count while
// GitHub turns it away (Workers share their addresses, and GitHub's anonymous
// allowance with them); then the phone asks GitHub itself, as the update check
// does, on an allowance of its own.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../update/update_config.dart' show updateRepo;
import '../whale_island/whale_island_client.dart' show whaleIslandOriginProvider;

/// Null until a count has come.
final githubStarsProvider = NotifierProvider<GithubStars, int?>(GithubStars.new);

class GithubStars extends Notifier<int?> {
  DateTime? _asked;

  @override
  int? build() => null;

  /// Asks at most once in ten minutes, answered or not. Offline, or with
  /// neither in reach, the last count stays.
  Future<void> refresh() async {
    final now = DateTime.now();
    final asked = _asked;
    if (asked != null && now.difference(asked) < const Duration(minutes: 10)) return;
    _asked = now;
    final stars =
        await _count(ref.read(whaleIslandOriginProvider).resolve('/api/github/stars'), 'stars') ??
        await _count(Uri.https('api.github.com', '/repos/$updateRepo'), 'stargazers_count');
    if (stars != null && ref.mounted) state = stars;
  }

  static Future<int?> _count(Uri url, String field) async {
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final stars = (jsonDecode(response.body) as Map<String, Object?>)[field];
      return stars is int && stars >= 0 ? stars : null;
    } on Object {
      return null;
    }
  }
}
