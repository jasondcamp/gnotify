import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:gnotify/models/pull_request.dart';
import 'package:gnotify/services/github_service.dart';
import 'package:gnotify/services/watcher_service.dart';

void main() {
  test('PullRequest parses a search item', () {
    final pr = PullRequest.fromSearchJson({
      'id': 1,
      'number': 42,
      'title': 'Fix things',
      'html_url': 'https://github.com/acme/widgets/pull/42',
      'repository_url': 'https://api.github.com/repos/acme/widgets',
      'user': {'login': 'octocat', 'avatar_url': 'https://avatars.githubusercontent.com/u/1?v=4'},
      'draft': false,
      'created_at': '2026-10-01T00:00:00Z',
      'updated_at': '2026-10-02T00:00:00Z',
      'pull_request': {},
    }, target: 'me');
    expect(pr.repoFullName, 'acme/widgets');
    expect(pr.repoName, 'widgets');
    expect(pr.requestedFrom, {'me'});
  });

  test('mergeTargets unions the requesting targets', () {
    final a = PullRequest.fromSearchJson(_item(1), target: 'me');
    final b = PullRequest.fromSearchJson(_item(1), target: 'acme/platform');
    expect(a.mergeTargets(b).requestedFrom, {'me', 'acme/platform'});
  });

  test('resolve reports the user only when named directly', () {
    final viaTeamOnly = RequestedReviewers.fromPullJson({
      'requested_reviewers': [],
      'requested_teams': [{'slug': 'platform'}],
    }, owner: 'acme');
    expect(viaTeamOnly.resolve(['acme/platform', 'jasondcamp']), {'acme/platform'});

    final both = RequestedReviewers.fromPullJson({
      'requested_reviewers': [{'login': 'JasonDCamp'}],
      'requested_teams': [{'slug': 'platform'}],
    }, owner: 'acme');
    expect(both.resolve(['acme/platform', 'jasondcamp']), {'acme/platform', 'jasondcamp'});

    // Requested via a team that is not configured: show the real team.
    final otherTeam = RequestedReviewers.fromPullJson({
      'requested_reviewers': [],
      'requested_teams': [{'slug': 'infra'}],
    }, owner: 'acme');
    expect(otherTeam.resolve(['jasondcamp']), {'acme/infra'});
  });

  test('OwnPullRequest.derive picks the right state', () {
    final pr = PullRequest.fromSearchJson(_item(7), target: '@me');
    OwnPullRequest d(Map<String, String> decisions, {Set<String> pending = const {}}) =>
        OwnPullRequest.derive(pr: pr, latestDecisions: decisions, pendingReviewers: pending);

    expect(d({}).state, ReviewState.awaiting);
    expect(d({'alice': 'APPROVED'}).state, ReviewState.approved);
    expect(d({'alice': 'APPROVED', 'bob': 'CHANGES_REQUESTED'}).state, ReviewState.changesRequested);
    expect(d({'alice': 'DISMISSED'}).state, ReviewState.awaiting);
    expect(d({'alice': 'APPROVED'}).approvers, ['alice']);

    final draft = PullRequest.fromSearchJson({..._item(8), 'draft': true}, target: '@me');
    expect(
      OwnPullRequest.derive(pr: draft, latestDecisions: {'alice': 'APPROVED'}, pendingReviewers: {}).state,
      ReviewState.draft,
    );
  });

  test('Copilot reviews are detected and reported separately from humans', () {
    final reviews = [
      {'id': 1, 'user': {'login': 'alice'}, 'state': 'COMMENTED'},
      {'id': 2, 'user': {'login': 'copilot-pull-request-reviewer[bot]'}, 'state': 'COMMENTED'},
      {'id': 3, 'user': {'login': 'copilot-pull-request-reviewer[bot]'}, 'state': 'PENDING'},
    ];
    expect(GitHubService.copilotReviewIds(reviews), {2});

    final pr = PullRequest.fromSearchJson(_item(9), target: '@me');
    final reviewing = OwnPullRequest.derive(
      pr: pr,
      latestDecisions: const {},
      pendingReviewers: {'copilot', 'bob'},
    );
    expect(reviewing.copilot, CopilotStatus.reviewing);
    expect(reviewing.pendingReviewers, {'bob'});

    final reviewed = OwnPullRequest.derive(
      pr: pr,
      latestDecisions: const {},
      pendingReviewers: const {},
      copilotReviewIds: {2},
    );
    expect(reviewed.copilot, CopilotStatus.reviewed);
    expect(reviewed.state, ReviewState.awaiting);
  });

  test('pollQuery covers own PRs and every target in one search', () {
    final q = GitHubService.pollQuery(org: 'acme', targets: ['jasondcamp', '@acme/platform']);
    expect(q, 'org:acme is:pr is:open ((author:@me) OR (-author:@me (review-requested:jasondcamp OR team-review-requested:acme/platform)))');
    expect(GitHubService.pollQuery(org: 'acme', targets: []), 'org:acme is:pr is:open ((author:@me))');
  });

  test('GraphQL node parses into a PullRequest with direct reviewers', () {
    final node = <String, dynamic>{
      '__typename': 'PullRequest',
      'databaseId': 77,
      'number': 12,
      'title': 'Add thing',
      'url': 'https://github.com/acme/widgets/pull/12',
      'isDraft': false,
      'createdAt': '2026-10-01T00:00:00Z',
      'updatedAt': '2026-10-02T00:00:00Z',
      'author': {'login': 'octocat', 'avatarUrl': 'https://avatars.githubusercontent.com/u/1?v=4'},
      'repository': {'nameWithOwner': 'acme/widgets'},
      'reviewRequests': {
        'nodes': [
          {'requestedReviewer': {'__typename': 'Team', 'slug': 'platform', 'organization': {'login': 'acme'}}},
          {'requestedReviewer': {'__typename': 'Bot', 'login': 'copilot-pull-request-reviewer'}},
        ]
      },
      'reviewThreads': {
        'nodes': [
          {'isResolved': false},
          {'isResolved': true},
          {'isResolved': false},
        ]
      },
    };
    final reviewers = RequestedReviewers.fromGraphNodes((node['reviewRequests'] as Map)['nodes'] as List);
    expect(reviewers.teams, {'acme/platform'});
    expect(reviewers.users, {'copilot-pull-request-reviewer'});
    final pr = PullRequest.fromGraphNode(node, requestedFrom: reviewers.resolve(['jasondcamp', 'acme/platform']));
    expect(pr.id, 77);
    expect(pr.repoName, 'widgets');
    expect(pr.requestedFrom, {'acme/platform'});
    expect(pr.unresolvedThreads, 2);
  });

  test('CopilotStatus.of prefers a pending request over a finished review', () {
    expect(CopilotStatus.of(pendingReviewers: {'octocat'}, hasReview: false), CopilotStatus.none);
    expect(CopilotStatus.of(pendingReviewers: {'octocat'}, hasReview: true), CopilotStatus.reviewed);
    expect(
      CopilotStatus.of(pendingReviewers: {'copilot-pull-request-reviewer'}, hasReview: true),
      CopilotStatus.reviewing,
    );
  });

  test('copilotUnresolvedThreads counts only open threads Copilot started', () {
    Map<String, dynamic> thread(String login, {required bool resolved}) => {
          'isResolved': resolved,
          'comments': {
            'nodes': [
              {'author': {'login': login}},
            ]
          },
        };
    final threads = {
      'nodes': [
        thread('copilot-pull-request-reviewer', resolved: false),
        thread('copilot-pull-request-reviewer', resolved: true),
        thread('octocat', resolved: false),
        thread('Copilot', resolved: false),
        {'isResolved': false, 'comments': {'nodes': []}},
      ]
    };
    expect(GitHubService.copilotUnresolvedThreads(threads), 2);
    expect(GitHubService.copilotUnresolvedThreads(null), 0);
  });

  test('a request that never answers times out instead of hanging the poll', () async {
    final never = Completer<http.Response>();
    final github = GitHubService(
      client: MockClient((_) => never.future),
      timeout: const Duration(milliseconds: 50),
    );
    await expectLater(github.poll(org: 'acme', targets: ['me']), throwsA(isA<TimeoutException>()));
  });

  test('pruneSeen forgets an id only after it has been missing for the threshold', () {
    final missing = <int, int>{};
    var seen = {1, 2, 3};
    // one blank poll: nothing is forgotten
    seen = WatcherService.pruneSeen(seen, {}, missing, 3);
    expect(seen, {1, 2, 3});
    // 2 comes back; its miss count resets, the others keep counting
    seen = WatcherService.pruneSeen(seen, {2}, missing, 3);
    expect(seen, {1, 2, 3});
    seen = WatcherService.pruneSeen(seen, {2}, missing, 3);
    expect(seen, {2}, reason: '1 and 3 missed three polls in a row');
    expect(missing.keys, isEmpty);
    // a fresh miss for 2 starts from one again
    seen = WatcherService.pruneSeen(seen, {}, missing, 3);
    expect(seen, {2});
    expect(missing[2], 1);
  });

  test('latestApprovers keeps only reviewers whose last decision is approval', () {
    final approvers = GitHubService.latestApprovers([
      _review('alice', 'APPROVED'),
      _review('bob', 'CHANGES_REQUESTED'),
      _review('bob', 'COMMENTED'),
      _review('carol', 'APPROVED'),
      _review('carol', 'DISMISSED'),
      _review('dave', 'COMMENTED'),
      _review('bob', 'APPROVED'),
    ]);
    expect(approvers, ['alice', 'bob']);
  });
}

Map<String, dynamic> _review(String login, String state) => {
      'user': {'login': login},
      'state': state,
    };

Map<String, dynamic> _item(int id) => {
      'id': id,
      'number': id,
      'title': 't',
      'html_url': 'u',
      'repository_url': 'https://api.github.com/repos/acme/widgets',
      'user': {'login': 'x'},
      'created_at': '2026-10-01T00:00:00Z',
      'updated_at': '2026-10-02T00:00:00Z',
      'pull_request': {},
    };
