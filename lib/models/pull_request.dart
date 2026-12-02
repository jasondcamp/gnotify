class PullRequest {
  final int id;
  final int number;
  final String title;
  final String htmlUrl;
  final String repoFullName;
  final String author;
  final String? authorAvatarUrl;
  final bool draft;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Which configured targets (user or team) this PR is requesting review from.
  final Set<String> requestedFrom;

  /// Review threads not yet marked resolved. Conversation comments are not
  /// counted; they have no resolved state.
  final int unresolvedThreads;

  /// Whether Copilot is reviewing or has reviewed this PR. Only filled in for
  /// other people's PRs; your own carry it on [OwnPullRequest].
  final CopilotStatus copilot;

  /// Unresolved review threads that Copilot started. Zero when Copilot has
  /// not reviewed, or when the follow-up request that counts them failed.
  final int copilotUnresolved;

  const PullRequest({
    required this.id,
    required this.number,
    required this.title,
    required this.htmlUrl,
    required this.repoFullName,
    required this.author,
    required this.authorAvatarUrl,
    required this.draft,
    required this.createdAt,
    required this.updatedAt,
    required this.requestedFrom,
    this.unresolvedThreads = 0,
    this.copilot = CopilotStatus.none,
    this.copilotUnresolved = 0,
  });

  /// Parses an item from the GitHub search API (`/search/issues`).
  factory PullRequest.fromSearchJson(Map<String, dynamic> j, {required String target}) {
    final repoUrl = j['repository_url'] as String? ?? '';
    final repoFullName = repoUrl.replaceFirst(RegExp(r'^.*/repos/'), '');
    final user = j['user'] as Map<String, dynamic>?;
    return PullRequest(
      id: j['id'] as int,
      number: j['number'] as int,
      title: j['title'] as String? ?? '',
      htmlUrl: j['html_url'] as String? ?? '',
      repoFullName: repoFullName,
      author: user?['login'] as String? ?? '',
      authorAvatarUrl: user?['avatar_url'] as String?,
      draft: j['draft'] as bool? ?? false,
      createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? '') ?? DateTime.now(),
      requestedFrom: {target},
    );
  }

  /// Parses a `PullRequest` node from the GraphQL search used for polling.
  factory PullRequest.fromGraphNode(
    Map<String, dynamic> n, {
    Set<String> requestedFrom = const {},
    CopilotStatus copilot = CopilotStatus.none,
    int copilotUnresolved = 0,
  }) {
    final author = n['author'] as Map<String, dynamic>?;
    return PullRequest(
      id: n['databaseId'] as int,
      number: n['number'] as int,
      title: n['title'] as String? ?? '',
      htmlUrl: n['url'] as String? ?? '',
      repoFullName: (n['repository'] as Map<String, dynamic>?)?['nameWithOwner'] as String? ?? '',
      author: author?['login'] as String? ?? '',
      authorAvatarUrl: author?['avatarUrl'] as String?,
      draft: n['isDraft'] as bool? ?? false,
      createdAt: DateTime.tryParse(n['createdAt'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(n['updatedAt'] as String? ?? '') ?? DateTime.now(),
      requestedFrom: requestedFrom,
      unresolvedThreads: _unresolved(n['reviewThreads']),
      copilot: copilot,
      copilotUnresolved: copilotUnresolved,
    );
  }

  static int _unresolved(dynamic threads) {
    final nodes = (threads as Map<String, dynamic>?)?['nodes'] as List?;
    if (nodes == null) return 0;
    return nodes.whereType<Map<String, dynamic>>().where((t) => t['isResolved'] != true).length;
  }

  PullRequest mergeTargets(PullRequest other) => PullRequest(
        id: id,
        number: number,
        title: title,
        htmlUrl: htmlUrl,
        repoFullName: repoFullName,
        author: author,
        authorAvatarUrl: authorAvatarUrl,
        draft: draft,
        createdAt: createdAt,
        updatedAt: updatedAt,
        requestedFrom: {...requestedFrom, ...other.requestedFrom},
        unresolvedThreads: unresolvedThreads,
        copilot: copilot,
        copilotUnresolved: copilotUnresolved,
      );

  PullRequest withRequestedFrom(Set<String> targets) => PullRequest(
        id: id,
        number: number,
        title: title,
        htmlUrl: htmlUrl,
        repoFullName: repoFullName,
        author: author,
        authorAvatarUrl: authorAvatarUrl,
        draft: draft,
        createdAt: createdAt,
        updatedAt: updatedAt,
        requestedFrom: targets,
        unresolvedThreads: unresolvedThreads,
        copilot: copilot,
        copilotUnresolved: copilotUnresolved,
      );

  String get repoName => repoFullName.contains('/') ? repoFullName.split('/').last : repoFullName;
}

enum ReviewState { draft, awaiting, approved, changesRequested }

enum CopilotStatus {
  none,
  reviewing,
  reviewed;

  /// A pending request to Copilot wins over an earlier finished review: it
  /// re-reviews on every push.
  static CopilotStatus of({required Iterable<String> pendingReviewers, required bool hasReview}) {
    if (pendingReviewers.any((r) => r.toLowerCase().contains('copilot'))) return CopilotStatus.reviewing;
    return hasReview ? CopilotStatus.reviewed : CopilotStatus.none;
  }
}

/// One of the user's own PRs with its current review situation.
class OwnPullRequest {
  final PullRequest pr;
  final ReviewState state;
  final List<String> approvers;
  final List<String> changesRequestedBy;

  /// Who is still being asked, as logins and `owner/team` slugs. Copilot is
  /// excluded here and reported through [copilot] instead.
  final Set<String> pendingReviewers;

  final CopilotStatus copilot;

  /// Ids of Copilot's submitted reviews on this PR.
  final Set<int> copilotReviewIds;

  const OwnPullRequest({
    required this.pr,
    required this.state,
    this.approvers = const [],
    this.changesRequestedBy = const [],
    this.pendingReviewers = const {},
    this.copilot = CopilotStatus.none,
    this.copilotReviewIds = const {},
  });

  /// Derives the state from the PR's draft flag, the latest decision of each
  /// reviewer and the outstanding requests.
  factory OwnPullRequest.derive({
    required PullRequest pr,
    required Map<String, String> latestDecisions,
    required Set<String> pendingReviewers,
    Set<int> copilotReviewIds = const {},
  }) {
    final humans = pendingReviewers.where((r) => !r.toLowerCase().contains('copilot')).toSet();
    final copilot = CopilotStatus.of(pendingReviewers: pendingReviewers, hasReview: copilotReviewIds.isNotEmpty);
    final approvers = [
      for (final e in latestDecisions.entries)
        if (e.value == 'APPROVED') e.key,
    ];
    final changes = [
      for (final e in latestDecisions.entries)
        if (e.value == 'CHANGES_REQUESTED') e.key,
    ];
    final state = pr.draft
        ? ReviewState.draft
        : changes.isNotEmpty
            ? ReviewState.changesRequested
            : approvers.isNotEmpty
                ? ReviewState.approved
                : ReviewState.awaiting;
    return OwnPullRequest(
      pr: pr,
      state: state,
      approvers: approvers,
      changesRequestedBy: changes,
      pendingReviewers: humans,
      copilot: copilot,
      copilotReviewIds: copilotReviewIds,
    );
  }
}
