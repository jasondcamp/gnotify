# Status
_Last updated: 2026-12-04, request timeout so a poll cannot hang; Copilot rows merged; app at 1.0.12_

## Current state
- Released: v1.0.12, notarized DMG + zip on GitHub Releases. Site live at
  https://gnotify.dev (Pages from `main` `/docs`, custom domain, HTTPS enforced).
- Polling: one GraphQL `ISSUE_ADVANCED` request per tick covers both tabs with
  requested reviewers and latest reviews; cost 3 of a 5,000/hour budget (dry-run
  measured), plus about 1 per PR on the occasional thread follow-up below.
  Rate-limit backoff (60 s doubling to 15 min), 10 s debounce on popover opens.
  Every request times out after 20 s (unreleased: on a branch after 1.0.12).
- Each PR row shows its unresolved review-thread count (right-aligned, with a
  comment icon), taken from `reviewThreads` in the same poll request.
- To Review rows show "Copilot reviewing" / "Copilot reviewed" for other
  people's PRs, from the same poll request. Both tabs show "Copilot: N
  unresolved" for open threads Copilot started; that count comes from a
  follow-up request, cached per PR. Unreleased: merged after 1.0.12.
- Announced PRs survive blank search results (forgotten after 5 consecutive
  misses). Copilot announced once per PR. Persisted ids are at scheme 3.
- Token lives in the macOS Keychain (`KeychainStore` in AppDelegate), other
  settings in sandboxed UserDefaults. Local log at
  `Application Support/gnotify.log`, opened from Settings → Log.
- Token permissions: a fine-grained token without Members: Read on the org
  still polls fine but cannot read team review requests; the footer and log
  say so (1.0.9).

## Recent decisions
- 20 s timeout on every GitHub request: a connection that died during sleep
  never returned, the in-flight poll never finished, and the one-poll-at-a-time
  guard then skipped every later poll until the app was restarted.
- Copilot on someone else's PR is shown in the list only, never notified:
  it is context for the reviewer, not something to act on.
- Copilot's unresolved threads are counted in a second request, only for PRs
  Copilot reviewed that have unresolved threads and changed since last counted:
  asking for thread authors in the main search took a poll from 3 points to
  103, more than the hourly budget at 60 s polling.
- To Review includes draft PRs (marked Draft): the org requests reviews on
  drafts, and excluding them hid real requests.
- Draft rows use a dashed outline, washed background and grey title on both
  tabs: a badge alone was too easy to miss.
- GraphQL single request instead of REST searches + per-PR calls: the REST
  pattern tripped GitHub's secondary (burst) limits at 30 s polling.
- 5-poll grace before forgetting an announced PR: the search index returns a
  blank result ~1.5% of polls, and forgetting on one miss replayed everything.
- Copilot once per PR, not per review: it re-reviews on every push.
- Token moved to Keychain: it was plaintext in the prefs plist.
- Popover hosts the Flutter view in a container VC and forwards left-click
  events via a local monitor: AppKit drops popover clicks under
  Reduce Transparency (flutter/flutter#115015). Confirmed on macOS 26.
- Release script bumps the patch version; build number stays at 9.
- Site: Fraunces + IBM Plex Mono, dark/light, no JS beyond the footer year;
  mock popover data is fictional so nothing from a real org appears.

## Known issues
- A PR the search index returns but the token cannot read is dropped; since
  1.0.11 the log counts these and the footer hints at repository access.
- `reviewThreads` is fetched 100 per PR, so a PR with more threads than that
  reports a lower bound.
- Debug builds are ad hoc signed, so each rebuild triggers a Keychain access
  prompt; release builds (Developer ID) do not.
- The Copilot thread follow-up has only been tested against fixtures and a
  cost dry run, not against a PR with real Copilot threads. It covers at most
  100 changed PRs per poll and the first 100 threads of each.
- Copilot detection (`login contains "copilot"`) not yet confirmed against a
  live Copilot review in the work org.
- Footer says "All rights reserved" while the repo is MIT; user is fine with it.
- The site's OG image is commented out in `docs/index.html` pending a real
  screenshot.

## Open threads
- Confirm on the laptop that polling resumes after lid-close sleep with the
  timeout in place; the fix is reasoned from the code and a unit test, the hang
  itself was not reproduced.
- Confirm the Members: Read footer warning clears on a token that has it.
- Merged feature branches are still on origin and can be deleted.
