# How the watcher behaves

What each event should and should not do, for telling a real bug from expected behaviour.

- **State** lives in `/tmp/watch-pr-activity-author-<slug>-<pr>/` (author) and `/tmp/watch-pr-activity-reviewer-<slug>-<pr>/` (reviewer); `WATCH_PR_ACTIVITY_STATE_ROOT` overrides the root. Stop the watcher, then delete the directory to start a new baseline. Deleting it under a live watcher ends that watch with no report: the next write into it fails under `set -e`. Existing comments and reviews are not re-reported. On a new baseline the author CI and PR lines follow the wake rule below, so a settled CI line or a `DIRTY` PR fires on the first poll.
- **The first run records a baseline** without reporting it: existing comments and reviews, and in reviewer mode the head, the requested reviewers and the reviewer's review states. Only changes after that fire.
- **One event per run.** The watcher exits on the first actionable poll; re-arming starts the next watch from the saved baseline.
- **Ids** (both roles): each new-comment or new-review count (PR comments, inline review comments, PR reviews) is followed by an `ids:` line listing those new ids.
- **Status lines** (author): `CI: P passed, F failing (names), C cancelled (names), S skipped, W pending of T checks`, with ` (G awaiting manual approval)` when manual gates exist, or `CI: no checks`; and `PR: <mergeStateStatus>, review <reviewDecision>`, with `none` when the decision is empty.
- **Wake rule** (author): a `DIRTY` PR line wakes at the first poll; `UNKNOWN` is skipped. Once nothing is pending, the CI line wakes when it changes (the settle). While checks run, a change in the failing set wakes. The PR line carries across heads; only the CI line resets on a new head. Manual gates are not pending. `CI: no checks` never wakes on its own (a PR with no checks is watched for comments, reviews and the PR line until checks appear).
- **Dismissals fire on the state change** (reviewer): a review already dismissed at baseline never fires.
- **Requested-reviewer changes fire on any change to the requested set** after the watch starts (🔔 when the reviewer is newly requested); a request already pending at baseline never fires.
- **A force-push or rebase** shows `force-push or rebase: <old> → <new>` first, followed by the new commits when GitHub lists them.
- **Failed polling calls** compare and advance nothing; five failed polls in a row end the watch with `## Watch error`; no checks reported is not a failure. A failed commit compare is not a failed poll: when listing a changed head's new commits, the report falls back to the force-push/rebase line and the new head is saved.
- **Known limitation (re-review anchor):** the anchor is the reviewer's latest non-pending review, so an empty-body COMMENTED review that GitHub creates for a single inline comment or thread reply can become the anchor and hide earlier commits from the range.
- **Known limitation (base branch):** a base-branch change with an unchanged head, such as a stacked PR retargeted when its parent merges, neither wakes the reviewer watcher nor changes the re-review range.
