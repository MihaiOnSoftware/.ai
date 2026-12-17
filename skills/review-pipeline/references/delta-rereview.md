# Delta re-review

A `watch-pr-activity` re-review wake runs this pipeline on the author's new commits only. The `## Re-review` block decides the work as watch-pr-activity's `references/rereview.md` "On each wake" says: what follows is the range case, and with `Re-review range: none` only Phase 1b runs, for the resolution check. What changes:

- **Target** is the range `<reviewed-sha>..<head-sha>` from the watcher's `## Re-review` block. The reviewers review the delta and may read the whole PR at `<head-sha>` for context.
- **Phase 1b also runs the resolution check.** It alone gets the reviewer's earlier comments with their replies, and returns one status per comment (ADDRESSED / ANSWERED / DEFERRED / OPEN, defined in watch-pr-activity's `references/rereview.md`) with its evidence. The other reviewers do not see the earlier comments, so they do not anchor on them.
- **Phase 2** appends the resolution table to the merged draft unchanged. The shaper drops findings the earlier review already made.
- **The checkpoint** surfaces the resolution table, the shaped delta comments and the gate result, and asks for the go the way watch-pr-activity's `references/rereview.md` says. The gate and the default proposal for each result are in watch-pr-activity's `references/policy.md`.

Everything else, including "nothing is posted without the user's go" (except the one approval an armed auto-approve may post, as watch-pr-activity's `references/rereview.md` says), is unchanged.
