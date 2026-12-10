# How the watcher behaves

What each event should and should not do, for telling a real bug from expected behaviour.

- **State** lives in `/tmp/monitor-gh-pr-<slug>-<pr>/` (author) and `/tmp/monitor-gh-pr-review-<slug>-<pr>/` (reviewer); `MONITOR_GH_PR_STATE_ROOT` overrides the root. Deleting the directory resets the baseline, so the next run re-reports existing events.
- **The first run records a baseline** without reporting it: existing comments and reviews, and in reviewer mode the head, the requested reviewers and the reviewer's review states. Only changes after that fire.
- **One event per run.** The watcher exits on the first actionable poll; re-arming starts the next watch from the saved baseline.
- **Status lines** (author): `CI: P passed, F failing (names), C cancelled (names), S skipped, W pending of T checks`, with ` (G awaiting manual approval)` when manual gates exist, or `CI: no checks`; and `PR: <mergeStateStatus>, review <reviewDecision>`, with `none` when the decision is empty.
- **Wake rule** (author): a `DIRTY` PR line wakes at the first poll; `UNKNOWN` is skipped. Once nothing is pending, the CI line wakes when it changes (the settle). While checks run, only a new failure wakes. The PR line carries across heads; only the CI line resets on a new head. Manual gates are not pending. `CI: no checks` never wakes on its own (a PR with no checks is watched for comments, reviews and the PR line until checks appear).
- **Dismissals fire on the state change** (reviewer): a review already dismissed at baseline never fires.
- **Re-review requests fire when the reviewer enters the requested set** after the watch starts; a request already pending at baseline never fires.
- **A force-push or rebase** shows as `force-push or rebase: <old> → <new>` instead of a commit list.
- **Failed calls** compare and advance nothing; five failed polls in a row end the watch with `## Watch error`; no checks reported is not a failure.
