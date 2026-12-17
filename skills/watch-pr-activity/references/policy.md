# Policy: defaults for judgement calls

These are the skill's defaults for judgement calls. To change them, edit this file in your own copy of the skill. No other file and no script restates them.

## As author

### Sorting a comment

- **Non-controversial:** a clear, local change you agree with (a nit, a rename, a missing test, a typo, a real bug in this PR). Fix it, commit and push, then react 👍 on the comment and resolve its thread. No reply text.
- **Controversial:** you disagree, the fix changes scope, behaviour or design, reviewers disagree with each other, or it asks about intent. Investigate (read the code, history, precedent) and bring what you found to the user: in your session, or through your supervisor if you have one. Leave code and thread alone until the user decides.

Verify a bot finding before fixing it. A false positive goes to the user as controversial, with the evidence.

### Failing checks

If this PR caused a failing check, fix it like a non-controversial comment. If it looks unrelated or flaky, tell the user instead of changing code for it.

### Re-requesting review

- Once every comment is addressed (fixed and resolved, or settled by the user) and the PR is not approved, re-request review from the reviewers who commented.
- When a push or a rebase dismisses an approval, re-request that reviewer too. The command is in [address-comments.md](address-comments.md).

### Stop rule

The watch stops, and the agent reports, once all three hold or the PR merges or closes:

- `reviewDecision` is `APPROVED`
- no unresolved review threads
- nothing in the CI and PR lines you judge blocking

If the user, or whoever started the watch, set a different stop point (a time cap, report-only), theirs wins.

## As reviewer

### Severity

Label each new finding with the same severity vocabulary your review uses: `nit`, `minor`, `major` or `question`. Findings your review drops do not count.

### Approval gate

Both halves must hold:

- **Comments resolved:** nothing is OPEN except a `nit` the author left untouched, and every comment that blocked (a `major`, or the reason for the reviewer's CHANGES_REQUESTED) is ADDRESSED. ANSWERED and DEFERRED on the others count. Untouched nits and the ANSWERED and DEFERRED comments are listed for the reviewer to judge.
- **Only nits or nothing:** every new finding is a `nit`, or there are none.

The four statuses and their evidence are defined in [rereview.md](rereview.md).

### What to propose

| The reviewer's current review | Gate | Propose |
|---|---|---|
| CHANGES_REQUESTED, COMMENTED or DISMISSED | pass | APPROVE, empty body, no inline comments |
| APPROVED, still standing | pass | nothing to post: the reviewer's approval stands |
| any | fail | the shaped drafts for the new findings and the OPEN items, and let the reviewer pick |

By default, an approval goes up with an empty body and no inline comments, not "LGTM", unless the reviewer asks otherwise. Nits ride along only when the reviewer says so.
