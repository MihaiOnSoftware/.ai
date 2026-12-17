# Addressing an author-mode wake

What to do each time `watch-as-author.sh` reports on a PR you authored, until the stop rule in [policy.md](policy.md) is met.

## Comments and reviews

Read every new comment and review, including bots. Sort each one by the rules in [policy.md](policy.md).

The wake report lists the ids of what is new under each count (`ids: 101, 102`). Fetch exactly those ids with `gh api` GET calls (`<repo>` is `owner/repo`):

- PR comment: `gh api repos/<repo>/issues/comments/<id>`
- inline review comment: `gh api repos/<repo>/pulls/comments/<id>`
- review: `gh api repos/<repo>/pulls/<n>/reviews/<id>`

Commands (`<repo>` is `owner/repo`):

```bash
# 👍 on an inline review comment, or on a PR conversation comment
gh api -X POST "repos/<repo>/pulls/comments/<comment-id>/reactions" -f content=+1
gh api -X POST "repos/<repo>/issues/comments/<comment-id>/reactions" -f content=+1

# resolve the thread whose id you found below
gh api graphql -f query='mutation { resolveReviewThread(input: { threadId: "<thread-id>" }) { thread { isResolved } } }'
```

### Finding a comment's thread

A thread is identified by its first comment. For a reply, its `in_reply_to_id` is the first comment of the thread. If the comment has no `in_reply_to_id`, the output is empty and the comment is the first comment itself:

```bash
gh api repos/<repo>/pulls/comments/<comment-id> --jq .in_reply_to_id
```

Page through the threads, 100 per page, until one thread's first comment has that id as its `databaseId`. Leave out `after:` on the first page. On each next page, use the `endCursor` of the last page while `hasNextPage` is `true`:

```bash
gh api graphql -f query='query { repository(owner: "<owner>", name: "<name>") { pullRequest(number: <n>) {
  reviewThreads(first: 100, after: "<end-cursor>") { pageInfo { hasNextPage endCursor } nodes { id isResolved comments(first: 1) { nodes { databaseId } } } } } } }'
```

The matching thread's `id` is the `<thread-id>` to resolve. If `hasNextPage` is `false` and no thread matches, stop and tell the user.

## CI

1. Read the CI and PR lines and judge what they need.
2. On a failing check, find it with `gh pr checks <n> --repo <repo> --json name,state,link`.
3. For a GitHub Actions check, read its log with `gh run view <run-id> --repo <repo> --log-failed`. A check that is not on Actions has no run; follow its link.
4. Apply the rule for failing checks in [policy.md](policy.md).

## Re-requesting review

Check the state after each push and on each wake:

```bash
gh pr view <n> --repo <repo> --json reviewDecision,latestReviews,reviewRequests
```

When [policy.md](policy.md) says to re-request review from a reviewer, run `gh pr edit <n> --repo <repo> --add-reviewer <login>`. A push or a rebase that dismisses an approval shows as `DISMISSED` where `latestReviews` had `APPROVED`.

## Re-arm until done

Re-arm the watcher after every wake until the stop rule in [policy.md](policy.md) is met.
