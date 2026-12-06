// A branch's pull request read from GitHub's REST API: which one, how its checks,
// review and merge stand, cached answers, and what each refusal means.

import 'dart:convert';

import 'package:dsh_app/state/pull_request/github_pulls.dart';
import 'package:dsh_app/state/pull_request/workspace_git.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _repo = GitHubRepo('octo', 'app');
const _git = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo]);

Map<String, Object?> _pull({
  int number = 12,
  String state = 'open',
  bool draft = false,
  String? mergedAt,
  String updated = '2026-11-29T10:00:00Z',
  String label = 'octo:feat/x',
  String sha = 'abc123',
  List<Object?> reviewers = const [],
}) => {
  'number': number,
  'title': 'Add the PR row',
  'html_url': 'https://github.com/octo/app/pull/$number',
  'state': state,
  'draft': draft,
  'merged_at': mergedAt,
  'updated_at': updated,
  'head': {'ref': label.split(':').last, 'label': label, 'sha': sha},
  'base': {'ref': 'main'},
  'requested_reviewers': reviewers,
  'requested_teams': <Object?>[],
};

/// GitHub answering [routes] by path (`/repos/octo/app` cut off).
MockClient _github(Map<String, Object? Function(http.Request request)> routes, {List<http.Request>? seen}) =>
    MockClient((request) async {
      seen?.add(request);
      final path = request.url.path.replaceFirst('/repos/octo/app', '');
      final route = routes[path];
      if (route == null) return http.Response('{"message":"Not Found"}', 404);
      final answer = route(request);
      if (answer is http.Response) return answer;
      return http.Response(jsonEncode(answer), 200, headers: {'content-type': 'application/json'});
    });

Map<String, Object? Function(http.Request)> _openRoutes({Object? pulls}) => {
  '/pulls': (_) => pulls ?? [_pull()],
  '/pulls/12': (_) => {..._pull(), 'mergeable_state': 'blocked'},
  '/commits/abc123/check-runs': (_) => {
    'total_count': 4,
    'check_runs': [
      {
        'name': 'test',
        'status': 'completed',
        'conclusion': 'failure',
        'html_url': 'https://github.com/octo/app/runs/1',
      },
      {
        'name': 'build',
        'status': 'completed',
        'conclusion': 'success',
        'html_url': 'https://github.com/octo/app/runs/2',
      },
      {'name': 'lint', 'status': 'in_progress', 'conclusion': null},
      {'name': 'docs', 'status': 'completed', 'conclusion': 'skipped'},
    ],
  },
  '/commits/abc123/status': (_) => {
    'statuses': [
      {'context': 'CodeRabbit', 'state': 'success', 'target_url': 'http://not-https.example'},
    ],
  },
  '/pulls/12/reviews': (_) => [
    {
      'user': {'id': 1},
      'state': 'APPROVED',
    },
    {
      'user': {'id': 1},
      'state': 'COMMENTED',
    },
    {
      'user': {'id': 2},
      'state': 'CHANGES_REQUESTED',
    },
    {
      'user': {'id': 2},
      'state': 'DISMISSED',
    },
  ],
};

void main() {
  test('an open PR with its checks, review and merge state', () async {
    final seen = <http.Request>[];
    final pulls = GitHubPulls(_github(_openRoutes(), seen: seen), token: 'gho_secret');
    final pull = (await pulls.find(_git))!;
    expect(pull.number, 12);
    expect(pull.state, PullState.open);
    expect(pull.url, Uri.parse('https://github.com/octo/app/pull/12'));
    expect((pull.head, pull.base), ('feat/x', 'main'));
    expect(
      [for (final c in pull.checks) (c.name, c.outcome)],
      [
        ('test', CheckOutcome.failed),
        ('lint', CheckOutcome.running),
        ('CodeRabbit', CheckOutcome.passed),
        ('build', CheckOutcome.passed),
        ('docs', CheckOutcome.skipped),
      ],
    );
    // Only https links open.
    expect(pull.checks.firstWhere((c) => c.name == 'CodeRabbit').url, isNull);
    expect(pull.counted, 4);
    expect(pull.count(CheckOutcome.passed), 2);
    // A dismissal undoes a request for changes; a later comment keeps an approval.
    expect(pull.review, ReviewDecision.approved);
    expect(pull.merge, MergeState.blocked);
    final list = seen.first.url;
    expect(list.queryParameters['head'], 'octo:feat/x');
    expect(list.queryParameters['state'], 'all');
    expect(seen.every((r) => r.headers['authorization'] == 'Bearer gho_secret'), isTrue);
  });

  test('an open PR is picked over a newer closed one; a merged one asks nothing more', () async {
    final routes = _openRoutes(
      pulls: [
        _pull(state: 'closed'),
        _pull(),
      ],
    );
    expect((await GitHubPulls(_github(routes)).find(_git))!.state, PullState.open);

    final seen = <http.Request>[];
    final merged = await GitHubPulls(
      _github({
        '/pulls': (_) => [_pull(state: 'closed', mergedAt: '2026-11-29T10:00:00Z')],
      }, seen: seen),
    ).find(_git);
    expect(merged!.state, PullState.merged);
    expect(merged.checks, isEmpty);
    expect(seen, hasLength(1));
  });

  test('a draft, and a review still asked for', () async {
    final draft = _pull(
      draft: true,
      reviewers: [
        {'login': 'b'},
      ],
    );
    final routes = {
      ..._openRoutes(pulls: [draft]),
      '/pulls/12': (_) => {...draft, 'mergeable_state': 'blocked'},
      '/pulls/12/reviews': (_) => <Object?>[],
    };
    final pull = (await GitHubPulls(_github(routes)).find(_git))!;
    expect(pull.state, PullState.draft);
    expect(pull.review, ReviewDecision.required);
  });

  test('a push after the list uses the head and metadata of the PR detail', () async {
    final seen = <http.Request>[];
    final detail = _pull(
      sha: 'new456',
      draft: true,
      reviewers: [
        {'login': 'b'},
      ],
    );
    final routes = {
      ..._openRoutes(),
      '/pulls/12': (_) => {...detail, 'title': 'Amended work', 'mergeable_state': 'dirty'},
      '/commits/new456/check-runs': (_) => {
        'check_runs': [
          {'name': 'new check', 'status': 'completed', 'conclusion': 'failure'},
        ],
      },
      '/commits/new456/status': (_) => {
        'statuses': [
          {'context': 'new status', 'state': 'success'},
        ],
      },
      '/pulls/12/reviews': (_) => <Object?>[],
    };
    final pull = (await GitHubPulls(_github(routes, seen: seen)).find(_git))!;
    expect(
      (pull.title, pull.state, pull.review, pull.merge),
      ('Amended work', PullState.draft, ReviewDecision.required, MergeState.conflicts),
    );
    expect(
      [for (final c in pull.checks) (c.name, c.outcome)],
      [('new check', CheckOutcome.failed), ('new status', CheckOutcome.passed)],
    );
    expect(seen.where((r) => r.url.path.contains('/commits/abc123/')), isEmpty);
  });

  for (final merged in [false, true]) {
    test('the PR closed after the list (merged: $merged)', () async {
      final seen = <http.Request>[];
      final routes = _openRoutes()
        ..['/pulls/12'] = (_) => _pull(state: 'closed', mergedAt: merged ? '2026-11-30T00:00:00Z' : null);
      final pull = (await GitHubPulls(_github(routes, seen: seen)).find(_git))!;
      expect(pull.state, merged ? PullState.merged : PullState.closed);
      expect(pull.checks, isEmpty);
      expect(seen.map((r) => r.url.path), ['/repos/octo/app/pulls', '/repos/octo/app/pulls/12']);
    });
  }

  test('a just-closed PR is ranked by its detail among the closed candidates', () async {
    final routes = _openRoutes(
      pulls: [
        _pull(number: 13, state: 'closed', updated: '2026-11-29T12:00:00Z'),
        _pull(updated: '2026-11-29T10:00:00Z'),
      ],
    )..['/pulls/12'] = (_) => _pull(state: 'closed', updated: '2026-11-29T14:00:00Z');
    final pull = (await GitHubPulls(_github(routes)).find(_git))!;
    expect((pull.number, pull.state), (12, PullState.closed));
  });

  for (final (code, failure) in [(404, GitHubFailure.notFound), (503, GitHubFailure.unavailable)]) {
    test('a failed detail read keeps its GitHub failure ($code)', () async {
      final routes = _openRoutes()..['/pulls/12'] = (_) => http.Response('{}', code);
      await expectLater(
        GitHubPulls(_github(routes)).find(_git),
        throwsA(isA<GitHubException>().having((e) => e.failure, 'failure', failure)),
      );
    });
  }

  test('no PR on the branch is null; a fork falls back from a private parent', () async {
    expect(
      await GitHubPulls(
        _github({
          '/pulls': (_) => <Object?>[],
          '': (_) => {'fork': false},
        }),
      ).find(_git),
      isNull,
    );

    const fork = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [GitHubRepo('parent', 'app'), _repo]);
    final pull = await GitHubPulls(_github(_openRoutes())).find(fork);
    expect(pull?.repo, _repo);
  });

  test("a fork's clone with only origin finds its PR on the parent", () async {
    final seen = <Uri>[];
    final client = MockClient((request) async {
      seen.add(request.url);
      return switch (request.url.path) {
        '/repos/octo/app/pulls' => http.Response('[]', 200),
        '/repos/octo/app' => http.Response(
          jsonEncode({
            'fork': true,
            'parent': {'full_name': 'up/app'},
          }),
          200,
        ),
        '/repos/up/app/pulls' => http.Response(
          jsonEncode([_pull(state: 'closed', mergedAt: '2026-11-29T10:00:00Z')]),
          200,
        ),
        _ => http.Response('', 404),
      };
    });
    final pull = await GitHubPulls(client).find(_git);
    expect(pull?.repo, const GitHubRepo('up', 'app'));
    expect(pull?.state, PullState.merged);
    expect(seen.last.queryParameters['head'], 'octo:feat/x');
  });

  test("an open PR on origin wins over the upstream's older closed one", () async {
    const fork = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [GitHubRepo('up', 'app'), _repo]);
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/repos/up/app/pulls') {
        return http.Response(jsonEncode([_pull(number: 3, state: 'closed', updated: '2026-01-01T00:00:00Z')]), 200);
      }
      if (path.startsWith('/repos/octo/app')) {
        final route = _openRoutes()[path.replaceFirst('/repos/octo/app', '')];
        if (route != null) return http.Response(jsonEncode(route(request)), 200);
      }
      return http.Response('', 404);
    });
    final pull = (await GitHubPulls(client).find(fork))!;
    expect((pull.number, pull.repo, pull.state), (12, _repo, PullState.open));
  });

  test("only PRs whose head is the branch count, whatever GitHub lists", () async {
    final pulls = GitHubPulls(
      _github({
        '/pulls': (_) => [_pull(label: 'someone:feat/x'), _pull(label: 'octo:feat/other')],
        '': (_) => {'fork': false},
      }),
    );
    expect(await pulls.find(_git), isNull);
  });

  test("a closed PR shows only when it has the branch's commit", () async {
    const ahead = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo], sha: 'new999');
    const behind = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo], sha: 'old111');
    final routes = <String, Object? Function(http.Request)>{
      '/pulls': (_) => [_pull(number: 9, state: 'closed', mergedAt: '2026-11-01T00:00:00Z', sha: 'merged9')],
      '/pulls/9/commits': (_) => [
        {'sha': 'old111'},
        {'sha': 'merged9'},
      ],
      '': (_) => {'fork': false},
    };
    // New work on a reused branch name: that old PR is not its.
    expect(await GitHubPulls(_github(routes)).find(ahead), isNull);
    // Behind what was merged (GitHub updated the branch): still its PR.
    expect((await GitHubPulls(_github(routes)).find(behind))?.state, PullState.merged);
    // The head itself needs no more asking.
    final seen = <http.Request>[];
    const exact = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo], sha: 'merged9');
    expect((await GitHubPulls(_github(routes, seen: seen)).find(exact))?.number, 9);
    expect(seen, hasLength(1));
    // An exact head counts however many older PRs the name had.
    final many = {
      ...routes,
      '/pulls': (_) => [
        for (var n = 1; n <= 4; n++)
          _pull(number: n, state: 'closed', updated: '2026-11-0${5 - n}T00:00:00Z', sha: n == 4 ? 'merged9' : 'x$n'),
      ],
      for (var n = 1; n <= 3; n++) '/pulls/$n/commits': (_) => <Object?>[],
    };
    expect((await GitHubPulls(_github(many)).find(exact))?.number, 4);
    // Still newest first: a newer PR that has the commit wins over an older one headed at it.
    final newer = {
      ...routes,
      '/pulls': (_) => [
        _pull(number: 20, state: 'closed', updated: '2026-11-20T00:00:00Z', sha: 'later'),
        _pull(number: 10, state: 'closed', updated: '2026-11-10T00:00:00Z', sha: 'merged9'),
      ],
      '/pulls/20/commits': (_) => [
        {'sha': 'merged9'},
        {'sha': 'later'},
      ],
    };
    expect((await GitHubPulls(_github(newer)).find(exact))?.number, 20);
  });

  test("a gh-checked-out PR by its number, unless it is closed without the branch's commit", () async {
    const pinned = WorkspaceGit(branch: 'pr-12', head: _repo, bases: [_repo], pinned: (repo: _repo, number: 12));
    final asked = <http.Request>[];
    expect((await GitHubPulls(_github(_openRoutes(), seen: asked)).find(pinned))?.number, 12);
    expect(asked.every((r) => r.url.path != '/repos/octo/app/pulls'), isTrue);
    expect(asked.where((r) => r.url.path == '/repos/octo/app/pulls/12'), hasLength(1));

    const moved = WorkspaceGit(
      branch: 'feat/x',
      head: _repo,
      bases: [_repo],
      sha: 'new999',
      pinned: (repo: _repo, number: 9),
    );
    final routes = <String, Object? Function(http.Request)>{
      '/pulls/9': (_) => _pull(number: 9, state: 'closed', sha: 'old'),
      '/pulls/9/commits': (_) => [
        {'sha': 'old'},
      ],
    };
    // Past PR 9: the branch's open PR is looked for as usual.
    final open = _openRoutes()..addAll(routes);
    expect((await GitHubPulls(_github(open)).find(moved))?.number, 12);
  });

  test("a fork's old closed PR does not stop the look on its parent", () async {
    const git = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo], sha: 'new999');
    final client = MockClient((request) async {
      final body = switch (request.url.path) {
        '/repos/octo/app/pulls' => [_pull(number: 8, state: 'closed', sha: 'old')],
        '/repos/octo/app/pulls/8/commits' => [
          {'sha': 'old'},
        ],
        '/repos/octo/app' => {
          'fork': true,
          'parent': {'full_name': 'up/app'},
        },
        '/repos/up/app/pulls' => [_pull(number: 42)],
        '/repos/up/app/pulls/42' => _pull(number: 42),
        _ => null,
      };
      if (body != null) return http.Response(jsonEncode(body), 200);
      // The parent's checks and reviews: nothing to report.
      return http.Response(request.url.path.endsWith('/reviews') ? '[]' : '{}', 200);
    });
    final pull = await GitHubPulls(client).find(git);
    expect((pull?.number, pull?.repo), (42, const GitHubRepo('up', 'app')));
  });

  test("a closed PR's commits are read past the first page", () async {
    const git = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo], sha: 'c150');
    final pages = <String>[];
    final routes = <String, Object? Function(http.Request)>{
      '/pulls': (_) => [_pull(number: 9, state: 'closed', mergedAt: '2026-11-01T00:00:00Z', sha: 'c200')],
      '/pulls/9/commits': (request) {
        final page = int.parse(request.url.queryParameters['page']!);
        pages.add('$page');
        return [
          for (var i = (page - 1) * 100 + 1; i <= (page * 100).clamp(0, 200); i++) {'sha': 'c$i'},
        ];
      },
      '': (_) => {'fork': false},
    };
    expect((await GitHubPulls(_github(routes)).find(git))?.state, PullState.merged);
    expect(pages, ['1', '2']);
  });

  test('an unchanged answer comes back from the cache on 304', () async {
    var asked = 0;
    final client = MockClient((request) async {
      asked++;
      if (request.headers['if-none-match'] == '"v1"') return http.Response('', 304);
      return http.Response(jsonEncode([_pull(state: 'closed')]), 200, headers: {'etag': '"v1"'});
    });
    final pulls = GitHubPulls(client);
    expect((await pulls.find(_git))!.state, PullState.closed);
    expect((await pulls.find(_git))!.state, PullState.closed);
    expect(asked, 2);
  });

  test('a renamed repository is followed on api.github.com only', () async {
    final seen = <http.Request>[];
    final client = MockClient((request) async {
      seen.add(request);
      if (request.url.path == '/repos/octo/app/pulls') {
        return http.Response(
          '',
          301,
          headers: {'location': 'https://api.github.com/repositories/7/pulls?head=octo:feat/x'},
        );
      }
      if (request.url.path == '/repositories/7/pulls') return http.Response(jsonEncode(<Object?>[]), 200);
      if (request.url.path == '/repos/octo/app') return http.Response('{}', 200);
      return http.Response('', 404);
    });
    expect(await GitHubPulls(client, token: 't').find(_git), isNull);
    expect(seen.last.headers['authorization'], 'Bearer t');

    final elsewhere = MockClient(
      (request) async => http.Response('', 301, headers: {'location': 'https://evil.example/pulls'}),
    );
    await expectLater(
      GitHubPulls(elsewhere, token: 't').find(_git),
      throwsA(isA<GitHubException>().having((e) => e.failure, 'failure', GitHubFailure.unavailable)),
    );
  });

  test('refusals: not found, signed out, rate limited, offline', () async {
    Matcher fails(GitHubFailure failure) =>
        throwsA(isA<GitHubException>().having((e) => e.failure, 'failure', failure));

    await expectLater(GitHubPulls(_github({})).find(_git), fails(GitHubFailure.notFound));
    // A secondary limit is a 403 with quota left and no retry-after.
    final now = DateTime(2026, 11, 30, 12);
    await expectLater(
      GitHubPulls(
        MockClient(
          (_) async => http.Response(
            '{"message":"You have exceeded a secondary rate limit. Please wait a few minutes before you try again."}',
            403,
            headers: {'x-ratelimit-remaining': '4000'},
          ),
        ),
        token: 't',
        now: () => now,
      ).find(_git),
      throwsA(
        isA<GitHubException>()
            .having((e) => e.failure, 'failure', GitHubFailure.rateLimited)
            .having((e) => e.resetAt, 'resetAt', now.add(const Duration(minutes: 1))),
      ),
    );
    // An organization that has not approved the app answers 403 even to a token.
    await expectLater(
      GitHubPulls(
        MockClient((_) async => http.Response('', 403, headers: {'x-ratelimit-remaining': '4000'})),
        token: 't',
      ).find(_git),
      fails(GitHubFailure.notFound),
    );
    await expectLater(
      GitHubPulls(MockClient((_) async => http.Response('', 401)), token: 'old').find(_git),
      fails(GitHubFailure.unauthorized),
    );

    final limited = GitHubPulls(
      MockClient(
        (_) async => http.Response('', 403, headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1800000000'}),
      ),
    );
    await expectLater(
      limited.find(_git),
      throwsA(
        isA<GitHubException>()
            .having((e) => e.failure, 'failure', GitHubFailure.rateLimited)
            .having((e) => e.resetAt, 'resetAt', DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000)),
      ),
    );
    expect(limited.remaining, 0);

    await expectLater(
      GitHubPulls(
        MockClient((_) async => http.Response('', 429, headers: {'retry-after': '30'})),
        now: () => now,
      ).find(_git),
      throwsA(isA<GitHubException>().having((e) => e.resetAt, 'resetAt', now.add(const Duration(seconds: 30)))),
    );

    await expectLater(
      GitHubPulls(MockClient((_) async => throw http.ClientException('offline'))).find(_git),
      fails(GitHubFailure.unavailable),
    );
    expect('${const GitHubException(GitHubFailure.unauthorized)}', isNot(contains('gho_')));
  });

  test('checkRunOutcome treats anything unsettled as running', () {
    expect(checkRunOutcome('queued', null), CheckOutcome.running);
    expect(checkRunOutcome('completed', 'timed_out'), CheckOutcome.failed);
    expect(checkRunOutcome('completed', 'cancelled'), CheckOutcome.cancelled);
    expect(checkRunOutcome('completed', 'neutral'), CheckOutcome.skipped);
    expect(checkRunOutcome('completed', 'stale'), CheckOutcome.running);
  });
}
