#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${WATCH_AUTHOR_SCRIPT:-$SCRIPT_DIR/../skills/watch-pr-activity/scripts/watch-as-author.sh}"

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
# The reviews endpoint serves $FIX/pr_reviews through the --jq filter it is given.
# A PR with no checks is served when $FIX/no_checks exists.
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
  *"/issues/"*"/comments"*) cat "$FIX/regular" ;;
  *"/pulls/"*"/comments"*)  cat "$FIX/review" ;;
  *"/pulls/"*"/reviews"*)
    filter=.
    while [ $# -gt 0 ]; do
      [ "$1" = --jq ] && filter=$2
      shift
    done
    jq "$filter" "$FIX/pr_reviews" ;;
  "pr checks"*)
    if [ -e "$FIX/no_checks" ]; then
      echo "no checks reported on the 'x' branch" >&2; exit 1
    fi
    cat "$FIX/checks" ;;
  "pr view"*)               cat "$FIX/pr_meta" ;;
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

pr_reviews() {
    local spec id state body
    for spec in "$@"; do
        read -r id state body <<< "$spec"
        jq -n --argjson id "$id" --arg state "$state" --arg body "$body" \
            '{id: $id, state: $state, body: $body}'
    done | jq -s . > "$FIX/pr_reviews"
}

pr_meta() {
    printf '{"state":"%s","headRefOid":"%s","mergeStateStatus":"%s","reviewDecision":"%s"}\n' \
        "$1" "$2" "${3:-BLOCKED}" "${4:-}" > "$FIX/pr_meta"
}

reset_state() {
    rm -rf "$TEST_DIR/state"
    mkdir -p "$TEST_DIR/state"
    : > "$FIX/regular"
    : > "$FIX/review"
    : > "$FIX/pr_reviews"
    rm -f "$FIX/fail" "$FIX/fail_calls" "$FIX/sleeps" "$FIX/no_checks"
    echo '[]' > "$FIX/checks"
    pr_meta OPEN sha-1
}

OUT="$TEST_DIR/out"
run_monitor() {
    set +e
    PATH="$BIN:$PATH" FIX="$FIX" WATCH_PR_ACTIVITY_STATE_ROOT="$TEST_DIR/state" \
        bash "$SCRIPT" owner/repo 42 > "$OUT" 2>/dev/null
    STATUS=$?
    set -e
}

reported() { grep -q "$1" "$OUT"; }
line_under_heading() { grep -A1 -F "$1" "$OUT" | grep -qxF "$2"; }

echo "watch-as-author.sh"
echo ""

# ── Comments: empty baseline ──────────────────────────────────────────────────

reset_state
run_monitor
assert "empty baseline: first run is idle" [ "$STATUS" -eq 1 ]
assert "state directory is named after the skill and the author role" [ -d "$TEST_DIR/state/watch-pr-activity-author-owner-repo-42" ]

echo 101 > "$FIX/regular"
run_monitor
assert "empty baseline: first comment is reported" [ "$STATUS" -eq 0 ]
assert "empty baseline: count is 1" reported "1 new PR comment(s)"
assert "empty baseline: the new comment's id is listed under its heading" line_under_heading "## 1 new PR comment(s) on owner/repo#42" "ids: 101"

# ── Comments: non-empty baseline ──────────────────────────────────────────────

reset_state
printf '101\n102\n' > "$FIX/regular"
run_monitor
assert "existing comments are not re-reported" [ "$STATUS" -eq 1 ]

printf '101\n102\n103\n' > "$FIX/regular"
run_monitor
assert "only the new comment is counted" reported "1 new PR comment(s)"
assert "baseline PR comment ids are not listed on the ids line" line_under_heading "## 1 new PR comment(s) on owner/repo#42" "ids: 103"

reset_state
echo 7 > "$FIX/review"
pr_reviews "9 COMMENTED first note"
run_monitor
echo 8 >> "$FIX/review"
pr_reviews "9 COMMENTED first note" "10 COMMENTED second note"
run_monitor
assert "new inline review comment is reported" reported "1 new inline review comment(s)"
assert "baseline inline review comment ids are not listed on the ids line" line_under_heading "## 1 new inline review comment(s) on owner/repo#42" "ids: 8"
assert "new PR review is reported" reported "1 new PR review(s)"

reset_state
run_monitor
printf '10\n9\n' > "$FIX/review"
run_monitor
assert "new inline review comments' ids are listed numerically ascending on one line under their heading" line_under_heading "## 2 new inline review comment(s) on owner/repo#42" "ids: 9, 10"

reset_state
pr_reviews "9 COMMENTED first note"
run_monitor
pr_reviews "9 COMMENTED first note" "301 COMMENTED second note"
run_monitor
assert "new PR review's id is listed under its heading" line_under_heading "## 1 new PR review(s) on owner/repo#42" "ids: 301"

reset_state
echo '[{"name":"lint","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
assert "a report with nothing new to list has a report to check" reported "=== Actionable: owner/repo#42"
assert_not "a report with no new comments or reviews has no ids line" reported "^ids:"

reset_state
pr_reviews "9 COMMENTED first note"
run_monitor
pr_reviews "9 COMMENTED first note" "10 APPROVED"
run_monitor
assert "new bodyless approval is reported" reported "1 new PR review(s)"

reset_state
pr_reviews "9 COMMENTED first note"
run_monitor
pr_reviews "9 COMMENTED first note" "10 CHANGES_REQUESTED"
run_monitor
assert "new bodyless changes-requested is reported" reported "1 new PR review(s)"

reset_state
pr_reviews "9 COMMENTED first note"
run_monitor
pr_reviews "9 COMMENTED first note" "10 COMMENTED"
run_monitor
assert "new empty-body commented review stays idle" [ "$STATUS" -eq 1 ]

# ── Failed gh call ────────────────────────────────────────────────────────────

reset_state
run_monitor
echo 101 > "$FIX/regular"
echo /reviews > "$FIX/fail"
run_monitor
assert "a poll with a failed gh call reports nothing, even a new comment" [ "$STATUS" -eq 1 ]

rm "$FIX/fail"
run_monitor
assert "the comment is reported once the failed call recovers" reported "1 new PR comment(s)"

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

reset_state
echo 101 > "$FIX/regular"
echo "pr view" > "$FIX/fail"
run_monitor
assert "a failed first poll is idle" [ "$STATUS" -eq 1 ]

echo 102 >> "$FIX/regular"
rm "$FIX/fail"
run_monitor
assert "a failed first poll records no baseline, so a comment that arrives before recovery is not new" [ "$STATUS" -eq 1 ]

reset_state
touch "$FIX/no_checks"
echo 4 > "$FIX/sleeps"
run_monitor
assert "five polls on a PR with no checks leave the watcher idle" [ "$STATUS" -eq 1 ]
assert_not "five polls on a PR with no checks do not report a watch error" reported "## Watch error"

# ── CI: pass ──────────────────────────────────────────────────────────────────

reset_state
echo '[{"name":"lint","state":"COMPLETED","bucket":"pass"}]' > "$FIX/checks"
run_monitor
assert "CI pass is reported" reported "CI: 1 passed, 0 failing, 0 cancelled, 0 skipped, 0 pending of 1 checks"

run_monitor
assert "CI pass is not re-reported on the same head" [ "$STATUS" -eq 1 ]

pr_meta OPEN sha-2
run_monitor
assert "CI pass is reported again after a new push" reported "CI: 1 passed, 0 failing, 0 cancelled, 0 skipped, 0 pending of 1 checks"

# ── CI: fail ──────────────────────────────────────────────────────────────────

reset_state
echo '[{"name":"lint","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
assert "CI fail is reported" reported "CI: 0 passed, 1 failing (lint), 0 cancelled, 0 skipped, 0 pending of 1 checks"

run_monitor
assert "same CI fail is not re-reported on the same head" [ "$STATUS" -eq 1 ]

pr_meta OPEN sha-2
run_monitor
assert "same CI fail is reported again after a new push" reported "CI: 0 passed, 1 failing (lint), 0 cancelled, 0 skipped, 0 pending of 1 checks"

echo '[{"name":"lint","state":"COMPLETED","bucket":"fail"},{"name":"unit","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
assert "changed failing set is reported on the same head" reported "2 failing (lint, unit)"

# ── CI: fail signature is not fooled by commas in check names ─────────────────

reset_state
echo '[{"name":"a,b","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
echo '[{"name":"a","state":"COMPLETED","bucket":"fail"},{"name":"b","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
assert "comma-containing check name does not collide with split names" reported "2 failing (a, b)"

# ── CI: fail → pass → fail transitions ───────────────────────────────────────

reset_state
echo '[{"name":"lint","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
echo '[{"name":"lint","state":"COMPLETED","bucket":"pass"}]' > "$FIX/checks"
run_monitor
assert "fail then pass on the same head reports the pass" reported "1 passed, 0 failing"
echo '[{"name":"lint","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
assert "pass then fail on the same head reports the fail" reported "0 passed, 1 failing (lint)"

# ── CI: settled with no pass and no failure ──────────────────────────────────

reset_state
echo '[{"name":"e2e","state":"COMPLETED","bucket":"cancel"},{"name":"docs","state":"COMPLETED","bucket":"skipping"}]' > "$FIX/checks"
run_monitor
assert "a settled set with no pass and no failure reports its cancelled and skipped counts" reported "CI: 0 passed, 0 failing, 1 cancelled (e2e), 1 skipped, 0 pending of 2 checks"
assert_not "a settled set with no pass and no failure is not reported as CI Passed" reported "CI Passed"

# ── CI: pending churn ───────────────────────────────────────────────────────

reset_state
echo '[{"name":"a","state":"COMPLETED","bucket":"pass"},{"name":"b","state":"IN_PROGRESS","bucket":"pending"},{"name":"c","state":"IN_PROGRESS","bucket":"pending"}]' > "$FIX/checks"
run_monitor
assert "a fresh run with 2 pending and 1 passed is idle" [ "$STATUS" -eq 1 ]

echo '[{"name":"a","state":"COMPLETED","bucket":"pass"},{"name":"b","state":"COMPLETED","bucket":"pass"},{"name":"c","state":"IN_PROGRESS","bucket":"pending"}]' > "$FIX/checks"
run_monitor
assert "the next run with 1 pending and 2 passed is idle" [ "$STATUS" -eq 1 ]

# ── CI: new failure while checks still run ─────────────────────────────────

reset_state
echo '[{"name":"unit","state":"COMPLETED","bucket":"fail"},{"name":"b","state":"IN_PROGRESS","bucket":"pending"},{"name":"c","state":"IN_PROGRESS","bucket":"pending"}]' > "$FIX/checks"
run_monitor
assert "a new failure while checks still run is reported" reported "CI: 0 passed, 1 failing (unit), 0 cancelled, 0 skipped, 2 pending of 3 checks"

# ── CI: the same run settling with the same failing set ───────────────────

reset_state
echo '[{"name":"unit","state":"COMPLETED","bucket":"fail"},{"name":"b","state":"IN_PROGRESS","bucket":"pending"},{"name":"c","state":"IN_PROGRESS","bucket":"pending"}]' > "$FIX/checks"
run_monitor
echo '[{"name":"unit","state":"COMPLETED","bucket":"fail"},{"name":"b","state":"COMPLETED","bucket":"pass"},{"name":"c","state":"COMPLETED","bucket":"pass"}]' > "$FIX/checks"
run_monitor
assert "the same run settling with the same failing set is reported once" reported "CI: 2 passed, 1 failing (unit), 0 cancelled, 0 skipped, 0 pending of 3 checks"

# ── CI: the failing set shrinking while the run stays settled ─────────────

reset_state
echo '[{"name":"A","state":"COMPLETED","bucket":"fail"},{"name":"B","state":"COMPLETED","bucket":"fail"},{"name":"C","state":"COMPLETED","bucket":"fail"},{"name":"lint","state":"COMPLETED","bucket":"pass"}]' > "$FIX/checks"
run_monitor
echo '[{"name":"A","state":"COMPLETED","bucket":"pass"},{"name":"B","state":"COMPLETED","bucket":"fail"},{"name":"C","state":"COMPLETED","bucket":"fail"},{"name":"lint","state":"COMPLETED","bucket":"pass"}]' > "$FIX/checks"
run_monitor
assert "a shrinking failing set on the same head is reported" reported "CI: 2 passed, 2 failing (B, C), 0 cancelled, 0 skipped, 0 pending of 4 checks"

# ── PR line: a fresh watch on a conflicted PR ────────────────────────────────

reset_state
pr_meta OPEN sha-1 DIRTY
run_monitor
assert "a fresh watch on a DIRTY PR reports it on the first run" reported "PR: DIRTY, review none"

# ── PR line: a change on the same head ───────────────────────────────────────

reset_state
run_monitor
pr_meta OPEN sha-1 CLEAN APPROVED
run_monitor
assert "a PR going from BLOCKED to CLEAN with approval is reported on the same head" reported "PR: CLEAN, review APPROVED"

# ── PR line: reported together with a CI wake ────────────────────────────────

reset_state
echo '[{"name":"lint","state":"IN_PROGRESS","bucket":"pending"}]' > "$FIX/checks"
run_monitor
echo '[{"name":"lint","state":"COMPLETED","bucket":"fail"}]' > "$FIX/checks"
run_monitor
assert "a CI wake also reports the unchanged PR line" reported "## PR: BLOCKED, review none"

# ── PR line: an UNKNOWN merge state is skipped, not stored ──────────────────

reset_state
pr_meta OPEN sha-1 DIRTY
run_monitor
pr_meta OPEN sha-1 UNKNOWN
run_monitor
assert "an UNKNOWN merge state after a reported DIRTY is idle" [ "$STATUS" -eq 1 ]

pr_meta OPEN sha-1 DIRTY
run_monitor
assert "a DIRTY poll after an UNKNOWN one is idle, as the last known DIRTY was kept" [ "$STATUS" -eq 1 ]

# ── PR line: a new head carries the stored PR line over ─────────────────────

reset_state
echo '[{"name":"unit","state":"IN_PROGRESS","bucket":"pending"}]' > "$FIX/checks"
pr_meta OPEN sha-1 DIRTY
run_monitor
pr_meta OPEN sha-2 BLOCKED
run_monitor
assert "a push that resolves a conflict reports the PR line while checks still run" reported "PR: BLOCKED, review none"

# ── PR state ──────────────────────────────────────────────────────────────────

reset_state
run_monitor
pr_meta MERGED sha-1
run_monitor
assert "a merged PR ends the watch with exit 0" [ "$STATUS" -eq 0 ]
assert "a merged PR is reported and ends the watch" reported "## PR is MERGED"

reset_state
run_monitor
pr_meta CLOSED sha-1
run_monitor
assert "a closed PR ends the watch with exit 0" [ "$STATUS" -eq 0 ]
assert "a closed PR is reported and ends the watch" reported "## PR is CLOSED"

reset_state
pr_meta CLOSED sha-1
run_monitor
assert "a PR already closed on the first run ends the watch with exit 0" [ "$STATUS" -eq 0 ]
assert "a PR already closed on the first run is reported" reported "## PR is CLOSED"

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo "Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
