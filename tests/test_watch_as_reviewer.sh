#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${WATCH_REVIEWER_SCRIPT:-$SCRIPT_DIR/../skills/watch-pr-activity/scripts/watch-as-reviewer.sh}"

PASS=0
FAIL=0

pass() { echo "✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "✗ $1"; FAIL=$((FAIL + 1)); }

assert() {
    local desc="$1"; shift
    if "$@" 2>/dev/null; then pass "$desc"; else fail "$desc"; fi
}

assert_not() {
    local desc="$1"; shift
    if ! "$@" 2>/dev/null; then pass "$desc"; else fail "$desc"; fi
}

# ── Setup ─────────────────────────────────────────────────────────────────────
# `gh` is stubbed with a PATH shim that serves fixture files.
# `sleep` is stubbed to exit 1 unless $FIX/sleeps holds a positive count, so
# under `set -e` an idle poll ends the run once the count is used up:
#   exit 0 → the script reported something actionable
#   exit 1 → the script found nothing new
# A call matching $FIX/fail fails; if $FIX/fail_calls lists "fail"/"ok" lines,
# each matching call consumes the first line and fails only on "fail".

TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

BIN="$TEST_DIR/bin"
FIX="$TEST_DIR/fixtures"
mkdir -p "$BIN" "$FIX"

cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
should_fail() {
  [ -s "$FIX/fail_calls" ] || return 0
  verdict=$(head -n 1 "$FIX/fail_calls")
  sed 1d "$FIX/fail_calls" > "$FIX/fail_calls.next"
  mv "$FIX/fail_calls.next" "$FIX/fail_calls"
  [ "$verdict" = fail ]
}
if [ -s "$FIX/fail" ]; then
  case "$*" in
    *"$(cat "$FIX/fail")"*)
      if should_fail; then echo '{"message":"Server Error"}'; exit 1; fi ;;
  esac
fi
case "$*" in
  "api graphql"*"after=cursor-1"*) cat "$FIX/threads_p2" ;;
  "api graphql"*)           cat "$FIX/threads" ;;
  *"/issues/"*"/comments"*) cat "$FIX/regular" ;;
  *"/pulls/"*"/comments"*)  cat "$FIX/review" ;;
  *"/pulls/"*"/reviews"*)   cat "$FIX/pr_reviews" ;;
  *"/compare/"*)            cat "$FIX/compare"; [ ! -e "$FIX/compare_fails" ] ;;
  "pr view"*)               cat "$FIX/pr_meta" ;;
  "api user"*)              echo "mihai" ;;
  *) echo "unexpected gh call: $*" >&2; exit 2 ;;
esac
EOF
cat > "$BIN/sleep" <<'EOF'
#!/usr/bin/env bash
sleeps=$(cat "$FIX/sleeps" 2>/dev/null || echo 0)
[ "$sleeps" -gt 0 ] || exit 1
echo $((sleeps - 1)) > "$FIX/sleeps"
EOF
chmod +x "$BIN/gh" "$BIN/sleep"

pr_meta() {
    local state="$1" head="$2" requested="${3:-}"
    local reviewers="[]"
    if [[ -n "$requested" ]]; then
        reviewers=$(printf '%s' "$requested" | awk -F, '{
            printf "["
            for (i = 1; i <= NF; i++) printf "%s{\"login\":\"%s\"}", (i > 1 ? "," : ""), $i
            printf "]"
        }')
    fi
    printf '{"state":"%s","headRefOid":"%s","reviewRequests":%s}\n' "$state" "$head" "$reviewers" > "$FIX/pr_meta"
}

# Each argument is one review: "<id> <login> <state> <commit>", oldest first.
pr_reviews() {
    printf '%s\n' "$@" | jq -Rn '[inputs | select(length > 0) | split(" ")
        | {id: (.[0] | tonumber), user: {login: .[1]}, state: .[2], commit_id: .[3]}]' > "$FIX/pr_reviews"
}

# threads_page <file> <next-cursor or ""> then one argument per review thread:
# "<resolved> <outdated> <path> <line> <comments> <starter> <body>".
threads_page() {
    local file="$1" next="$2"
    shift 2
    printf '%s\n' "$@" | jq -Rn --arg next "$next" '[inputs | select(length > 0) | split(" ")
        | {isResolved: (.[0] == "true"), isOutdated: (.[1] == "true"), path: .[2],
           line: (if .[1] == "true" then null else (.[3] | tonumber) end), originalLine: (.[3] | tonumber),
           comments: {totalCount: (.[4] | tonumber), nodes: [{author: {login: .[5]}, body: (.[6:] | join(" "))}]}}]
        | {data: {repository: {pullRequest: {reviewThreads: {nodes: ., pageInfo: {hasNextPage: ($next != ""), endCursor: (if $next == "" then null else $next end)}}}}}}' > "$file"
}

threads() { threads_page "$FIX/threads" "" "$@"; }

# compare_json <behind_by> then one argument per commit: "<sha> <subject>".
compare_json() {
    local behind="$1"
    shift
    printf '%s\n' "$@" | jq -Rn --argjson behind "$behind" '{behind_by: $behind, commits: [inputs | select(length > 0) | split(" ")
        | {sha: .[0], commit: {message: (.[1:] | join(" "))}}]}' > "$FIX/compare"
}

reset_state() {
    rm -rf "$TEST_DIR/state"
    mkdir -p "$TEST_DIR/state"
    : > "$FIX/regular"
    : > "$FIX/review"
    compare_json 0
    rm -f "$FIX/compare_fails" "$FIX/fail" "$FIX/fail_calls" "$FIX/sleeps" "$FIX/threads_p2"
    pr_reviews
    threads
    pr_meta OPEN sha-1
}

OUT="$TEST_DIR/out"
ERR="$TEST_DIR/err"
run_monitor() {
    set +e
    PATH="$BIN:$PATH" FIX="$FIX" WATCH_PR_ACTIVITY_STATE_ROOT="$TEST_DIR/state" \
        bash "$SCRIPT" owner/repo 42 "$@" > "$OUT" 2> "$ERR"
    STATUS=$?
    set -e
}

reported() { grep -q "$1" "$OUT"; }
line_under_heading() { grep -A1 -F "$1" "$OUT" | grep -qxF "$2"; }

echo "watch-as-reviewer.sh"
echo ""

# ── Baseline ──────────────────────────────────────────────────────────────────

reset_state
run_monitor
assert "baseline: first run is idle" [ "$STATUS" -eq 1 ]
assert "state directory is named after the skill and the reviewer role" [ -d "$TEST_DIR/state/watch-pr-activity-reviewer-owner-repo-42" ]

# ── Merge / close ─────────────────────────────────────────────────────────────

reset_state
run_monitor
pr_meta MERGED sha-1
run_monitor
assert "merged PR is reported" reported "PR is MERGED"
assert "merged PR exits actionable" [ "$STATUS" -eq 0 ]

reset_state
run_monitor
pr_meta CLOSED sha-1
run_monitor
assert "closed PR is reported" reported "PR is CLOSED"

# ── New commits ───────────────────────────────────────────────────────────────

reset_state
run_monitor
pr_meta OPEN sha-2
compare_json 0 "abc123def45 Fix the thing"
run_monitor
assert "new head is reported" reported "New commit(s) — head sha-1 → sha-2"
assert "new commit subject is listed" reported "Fix the thing"
assert_not "a linear compare prints no rewrite note" reported "force-push or rebase"

run_monitor
assert "same head is not re-reported" [ "$STATUS" -eq 1 ]

pr_meta OPEN sha-3
compare_json 1
run_monitor
assert "unreachable compare falls back to force-push note" reported "force-push or rebase: sha-2 → sha-3"

pr_meta OPEN sha-4
echo '{"message":"Not Found","status":"404"}' > "$FIX/compare"
touch "$FIX/compare_fails"
run_monitor
assert "a failed compare falls back to the force-push note" reported "force-push or rebase: sha-3 → sha-4"
assert_not "a failed compare does not print the error body" reported "Not Found"

reset_state
run_monitor
pr_meta OPEN sha-2
compare_json 2 "aaa111bbb22 First rewritten commit" "ccc333ddd44 Second rewritten commit"
run_monitor
expected="  •  (force-push or rebase: sha-1 → sha-2)
  •  aaa111bbb22 First rewritten commit
  •  ccc333ddd44 Second rewritten commit"
assert "a diverged compare prints the rewrite note, then both commits" [ "$(grep -A2 'force-push or rebase' "$OUT")" = "$expected" ]

# ── Review requests ───────────────────────────────────────────────────────────

reset_state
run_monitor
pr_meta OPEN sha-1 other-person
run_monitor
assert "reviewer-set change is reported" reported "Review requests changed — was \[none\], now \[other-person\]"
assert_not "other reviewer is not flagged as re-review" reported "Re-review requested from mihai"

pr_meta OPEN sha-1 mihai,other-person
run_monitor
assert "newly requested watched reviewer is flagged" reported "Re-review requested from mihai"

run_monitor
assert "unchanged reviewer set is not re-reported" [ "$STATUS" -eq 1 ]

pr_meta OPEN sha-1 other-person
run_monitor
assert "reviewer removal is reported without the re-review flag" reported "now \[other-person\]"
assert_not "reviewer removal does not flag re-review" reported "Re-review requested from mihai"

reset_state
pr_meta OPEN sha-1 other-person
run_monitor
echo "pr view" > "$FIX/fail"
run_monitor
assert_not "a failed pr view does not report a changed review-request set" reported "Review requests changed"

reset_state
run_monitor
echo /issues/ > "$FIX/fail"
echo 4 > "$FIX/sleeps"
run_monitor
assert "five failed polls in a row end the watch with exit 0" [ "$STATUS" -eq 0 ]
assert "five failed polls in a row print the actionable header" reported "=== Actionable: owner/repo#42"
assert "five failed polls in a row report a watch error naming the call" reported "## Watch error — GitHub calls failed 5 polls in a row: comments"

reset_state
run_monitor
echo /issues/ > "$FIX/fail"
printf 'fail\nfail\nok\nfail\nfail\nok\nfail\n' > "$FIX/fail_calls"
echo 6 > "$FIX/sleeps"
run_monitor
assert "five failed polls never in a row leave the watcher idle" [ "$STATUS" -eq 1 ]
assert_not "five failed polls never in a row do not report a watch error" reported "## Watch error"

# ── Comma-containing team names must not fool membership checks ─────────────

reset_state
run_monitor
printf '{"state":"OPEN","headRefOid":"sha-1","reviewRequests":[{"name":"Gates: x,mihai"}]}\n' > "$FIX/pr_meta"
run_monitor
assert "comma-containing team name is reported as a set change" reported "Review requests changed"
assert_not "comma-containing team name does not fake a re-review flag" reported "Re-review requested from mihai"

# ── Comments and reviews ──────────────────────────────────────────────────────

reset_state
printf '101\n' > "$FIX/regular"
run_monitor
assert "existing comments are not re-reported" [ "$STATUS" -eq 1 ]

printf '101\n102\n' > "$FIX/regular"
echo 7 > "$FIX/review"
pr_reviews "9 other COMMENTED sha-1"
run_monitor
assert "new PR comment is reported" reported "1 new PR comment(s)"
assert "new PR comment's id is listed under its heading" line_under_heading "## 1 new PR comment(s) on owner/repo#42" "ids: 102"
assert "new inline review comment is reported" reported "1 new inline review comment(s)"
assert "new inline review comment's id is listed under its heading" line_under_heading "## 1 new inline review comment(s) on owner/repo#42" "ids: 7"
assert "new PR review is reported" reported "1 new PR review(s)"
assert "new PR review's id is listed under its heading" line_under_heading "## 1 new PR review(s) on owner/repo#42" "ids: 9"

run_monitor
assert "handled comments are not re-reported" [ "$STATUS" -eq 1 ]

reset_state
run_monitor
printf '100\n9\n10\n' > "$FIX/review"
run_monitor
assert "unsorted mixed-width inline comment ids are listed numerically sorted and comma-separated" line_under_heading "## 3 new inline review comment(s) on owner/repo#42" "ids: 9, 10, 100"

reset_state
echo 7 > "$FIX/review"
run_monitor
printf '7\n9\n' > "$FIX/review"
run_monitor
assert "baseline inline review comment ids are not listed on the ids line" line_under_heading "## 1 new inline review comment(s) on owner/repo#42" "ids: 9"

reset_state
run_monitor
pr_meta OPEN sha-2
run_monitor
assert "a report with nothing new to list has a report to check" reported "=== Actionable: owner/repo#42"
assert_not "a report with no new comments or reviews has no ids line" reported "^ids:"

# ── Dismissed reviews ─────────────────────────────────────────────────────────

reset_state
pr_reviews "9 mihai APPROVED sha-1"
run_monitor
pr_reviews "9 mihai DISMISSED sha-1"
run_monitor
assert "dismissal of the watched reviewer's approval is reported" reported "mihai's APPROVED review 9 was dismissed"
assert "dismissal exits actionable" [ "$STATUS" -eq 0 ]

run_monitor
assert "a handled dismissal is not re-reported" [ "$STATUS" -eq 1 ]

reset_state
pr_reviews "9 mihai APPROVED sha-1"
run_monitor
echo '{"message":"Server Error"}' > "$FIX/pr_reviews"
run_monitor
assert "an API error body on the reviews call leaves the watcher idle" [ "$STATUS" -eq 1 ]
pr_reviews "9 mihai DISMISSED sha-1"
run_monitor
assert "a dismissal after an API error is still reported" reported "mihai's APPROVED review 9 was dismissed"

reset_state
pr_reviews "9 other APPROVED sha-1"
run_monitor
pr_reviews "9 other DISMISSED sha-1"
run_monitor
assert "another reviewer's dismissal is not reported" [ "$STATUS" -eq 1 ]

# ── Review threads ────────────────────────────────────────────────────────────

reset_state
threads "false false src/a.ts 10 1 mihai minor: untested"
run_monitor
threads "true false src/a.ts 10 1 mihai minor: untested"
run_monitor
assert "a resolved reviewer thread wakes the watcher" [ "$STATUS" -eq 0 ]
assert "a resolved reviewer thread is reported as changed" reported "Review threads changed"
assert "the changed thread is shown as resolved" reported "now:.*resolved"

reset_state
threads "false false src/a.ts 10 1 mihai minor: untested"
run_monitor
run_monitor
assert "unchanged reviewer threads across a re-arm stay idle" [ "$STATUS" -eq 1 ]
assert_not "unchanged reviewer threads are not reported as changed" reported "Review threads changed"

reset_state
threads "false false src/a.ts 10 1 mihai minor: untested"
echo '{"errors":[{"message":"boom"}],"data":null}' > "$FIX/threads"
run_monitor
assert "a failed first threads poll is idle" [ "$STATUS" -eq 1 ]
threads "false false src/a.ts 10 1 mihai minor: untested"
run_monitor
assert "a failed first threads poll records no baseline, so the recovered poll is the baseline" [ "$STATUS" -eq 1 ]
assert_not "the recovered baseline poll does not report the existing thread as changed" reported "Review threads changed"
threads "true false src/a.ts 10 1 mihai minor: untested"
run_monitor
assert "a thread resolved after the recovered baseline wakes the watcher" reported "Review threads changed"

# ── Re-review mode ────────────────────────────────────────────────────────────

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
run_monitor
pr_meta OPEN sha-2
run_monitor
assert_not "without --rereview there is no re-review block" reported "Re-review"

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
threads "false false src/a.ts 10 2 mihai minor: untested ?? []" \
        "true true src/b.ts 20 1 mihai nit: rename this" \
        "false false src/c.ts 30 1 other unrelated thread" \
        "false false src/d.ts 40 1 mihai $(printf 'x%.0s' {1..150})"
run_monitor --rereview confirm
assert "re-review baseline is idle" [ "$STATUS" -eq 1 ]
pr_meta OPEN sha-2
run_monitor --rereview confirm
assert "re-review block names the mode" reported "## Re-review (mode: confirm)"
assert "re-review block shows the last verdict and its commit" reported "Last review by mihai: CHANGES_REQUESTED on sha-1 (review 9)"
assert "re-review range runs from the reviewed commit to the new head" reported "Re-review range: sha-1...sha-2"
assert "an open reviewer thread is listed with its location and reply count" reported "open .*src/a.ts:10 .*(2 comments) minor: untested ?? \[\]"
assert "a resolved outdated thread is listed at its original line" reported "resolved, outdated .*src/b.ts:20 .*(1 comment) nit: rename this"
assert_not "threads started by someone else are not listed" reported "unrelated thread"
assert "a long thread opener is cut short" reported "src/d.ts:40 .*(1 comment) $(printf 'x%.0s' {1..100})…$"
assert "confirm mode says nothing gets posted without a go" reported "Post nothing without mihai's explicit go"

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
threads_page "$FIX/threads" cursor-1 "false false src/a.ts 10 1 mihai first page thread"
threads_page "$FIX/threads_p2" "" "false false src/z.ts 99 1 mihai second page thread"
run_monitor --rereview confirm
pr_meta OPEN sha-2
run_monitor --rereview confirm
assert "a reviewer thread on the first page is listed" reported "src/a.ts:10 .*first page thread"
assert "a reviewer thread on a later page is listed" reported "src/z.ts:99 .*second page thread"

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
threads_page "$FIX/threads" cursor-1 "false false src/a.ts 10 1 mihai first page thread"
threads_page "$FIX/threads_p2" "" "false false src/z.ts 99 1 mihai second page thread"
run_monitor --rereview confirm
pr_meta OPEN sha-2
echo '{"errors":[{"message":"boom"}],"data":null}' > "$FIX/threads_p2"
run_monitor --rereview confirm
assert "a failing later threads page leaves the watcher idle" [ "$STATUS" -eq 1 ]
assert_not "a failing later threads page reports no re-review block" reported "Re-review"
assert_not "a failing later threads page reports no new commit" reported "New commit"
assert_not "a failing later threads page lists no partial threads" reported "first page thread"
threads_page "$FIX/threads_p2" "" "false false src/z.ts 99 1 mihai second page thread"
run_monitor --rereview confirm
assert "a new head is reported once the later threads page recovers" reported "New commit"
assert "the first page's threads are listed once the later page recovers" reported "src/a.ts:10 .*first page thread"
assert "the later page's threads are listed once the later page recovers" reported "src/z.ts:99 .*second page thread"

reset_state
run_monitor --rereview confirm
pr_meta OPEN sha-2
echo '{"errors":[{"message":"boom"}],"data":null}' > "$FIX/threads"
run_monitor --rereview confirm
assert "a GraphQL error body on the threads call leaves the watcher idle" [ "$STATUS" -eq 1 ]
assert_not "a GraphQL error body reports no re-review block" reported "Re-review"
assert_not "a GraphQL error body reports no new commit" reported "New commit"
threads
run_monitor --rereview confirm
assert "a new head is still reported after the threads call recovers" reported "New commit"
assert "the re-review block is present after the threads call recovers" reported "## Re-review (mode: confirm)"

reset_state
pr_reviews "9 mihai APPROVED sha-1"
run_monitor --rereview auto-approve
pr_reviews "9 mihai DISMISSED sha-1"
pr_meta OPEN sha-2
run_monitor --rereview auto-approve
assert "auto-approve mode is named" reported "## Re-review (mode: auto-approve)"
assert "a dismissed last review shows what it was" reported "Last review by mihai: DISMISSED (was APPROVED) on sha-1"
assert "auto-approve mode limits itself to the approval gate" reported "Only an empty-body approval may go up without asking"

reset_state
run_monitor --rereview confirm
pr_meta OPEN sha-2
run_monitor --rereview confirm
assert "no earlier review means nothing to re-review" reported "No review by mihai yet: nothing to re-review"

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
run_monitor --rereview confirm
printf '101\n' > "$FIX/regular"
run_monitor --rereview confirm
assert "a comment-only wake has an empty re-review range" reported "Re-review range: none (head sha-1 is the reviewed commit)"

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
run_monitor --rereview confirm
pr_meta OPEN sha-2
compare_json 2 "aaa111bbb22 First rewritten commit" "ccc333ddd44 Second rewritten commit"
run_monitor --rereview confirm
assert "an anchor that diverged from head names the rewrite instead of a range" [ "$(grep 'Re-review range' "$OUT")" = "  Re-review range: unknown (history rewritten): review the whole PR" ]

reset_state
pr_reviews "9 mihai CHANGES_REQUESTED sha-1"
run_monitor --rereview confirm
pr_meta OPEN sha-2
touch "$FIX/compare_fails"
run_monitor --rereview confirm
assert "an anchor whose compare failed names the rewrite instead of a range" [ "$(grep 'Re-review range' "$OUT")" = "  Re-review range: unknown (history rewritten): review the whole PR" ]

reset_state
run_monitor --rereview always
assert "an unknown re-review mode is rejected with usage" grep -q "Unknown --rereview mode: always" "$ERR"
assert_not "an unknown re-review mode does not start watching" grep -q "Watching" "$ERR"

reset_state
run_monitor --reviewer someone
assert "--reviewer is rejected as an unknown option" grep -q "Unknown option: --reviewer" "$ERR"
assert "--reviewer exits with usage status" [ "$STATUS" -eq 1 ]

reset_state
echo "api user" > "$FIX/fail"
run_monitor
assert "an unresolvable gh user exits 1" [ "$STATUS" -eq 1 ]
assert "an unresolvable gh user tells the user to check gh auth" grep -q "cannot resolve the gh user: run gh auth status" "$ERR"
assert_not "an unresolvable gh user does not start watching" grep -q "Watching" "$OUT" "$ERR"

reset_state
run_monitor --rereview auto-approve
assert "an auto-approve launch announces it on stdout, naming the PR and the approver" \
    grep -q "Auto-approve is on for owner/repo#42.*approves as mihai" "$OUT"
assert "the auto-approve launch notice points at the approval gate in references/policy.md instead of stating the rule" \
    bash -c "grep -qF 'the approval gate in references/policy.md' \"\$1\" && ! grep -qF 'resolved (fixed, answered, deferred, or a nit)' \"\$1\"" _ "$OUT"

reset_state
run_monitor --rereview confirm
assert_not "a confirm launch does not announce auto-approve" grep -q "Auto-approve is on" "$OUT" "$ERR"

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo "Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
