# Addressing an author-mode wake

What to do each time `watch-as-author.sh` reports on a PR you authored, until the stop rule in [policy.md](policy.md) is met.

## Comments and reviews

Read every new comment and review, including bots. Sort each one by the rules in [policy.md](policy.md).

Commands (`<repo>` is `owner/repo`):

```bash
# 👍 on an inline review comment, or on a PR conversation comment
gh api -X POST "repos/<repo>/pulls/comments/<comment-id>/reactions" -f content=+1
gh api -X POST "repos/<repo>/issues/comments/<comment-id>/reactions" -f content=+1

# thread ids, to resolve the thread of a given comment
gh api graphql -f query='query { repository(owner: "<owner>", name: "<name>") { pullRequest(number: <n>) {
  reviewThreads(first: 100) { nodes { id isResolved comments(first: 1) { nodes { databaseId author { login } body } } } } } } }'
gh api graphql -f query='mutation { resolveReviewThread(input: { threadId: "<thread-id>" }) { thread { isResolved } } }'
```

## CI

Read the CI and PR lines and judge what they need. On a failing check, find it with `gh pr checks <n> --repo <repo> --json name,state,link`. For a GitHub Actions check, read its log with `gh run view <run-id> --repo <repo> --log-failed`. A check that is not on Actions has no run; follow its link. Then apply the rule for failing checks in [policy.md](policy.md).

## Re-requesting review

Check the state after each push and on each wake:

```bash
gh pr view <n> --repo <repo> --json reviewDecision,latestReviews,reviewRequests
```

When [policy.md](policy.md) says to re-request review from a reviewer, run `gh pr edit <n> --repo <repo> --add-reviewer <login>`. A push or a rebase that dismisses an approval shows as `DISMISSED` where `latestReviews` had `APPROVED`.

## Re-arm until done

Re-arm the watcher after every wake until the stop rule in [policy.md](policy.md) is met.
