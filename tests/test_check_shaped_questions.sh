#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/../skills/review-pipeline/scripts/check-shaped-questions.sh"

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

TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# ── Fixtures ──────────────────────────────────────────────────────────────────
# Each fixture is a shaped-comments file: a triage log table, then comments.

shaped() {
    local name="$1"; shift
    printf '%s\n' "$@" > "$TEST_DIR/$name.md"
    echo "$TEST_DIR/$name.md"
}

TRIAGE_HEADER=(
    "# Shaped comments: org/repo#1 at abc123"
    ""
    "## Triage log"
    ""
    "| # | Finding (draft) | Decision | Reason |"
    "|---|---|---|---|"
)

NO_QUESTIONS="$(shaped no-questions "${TRIAGE_HEADER[@]}" \
    '| 1 | untested branch | **Post** as `minor:` | Verified at L12. |' \
    "" "## Comments" "" \
    '`src/a.ts:12` — minor: I think the fallback is untested, what test fails if it breaks?')"

QUESTION_WITH_DECISION="$(shaped with-decision "${TRIAGE_HEADER[@]}" \
    '| 1 | org list before policy check | **Post** as `question:` | author decision: whether discovery metadata is exempt from the killswitch. Checked PR body, commits, README. |' \
    "" "## Comments" "" \
    '`src/server.ts:227` — question: is it intended that the organization list goes back before the policy check runs?')"

QUESTION_WITHOUT_DECISION="$(shaped without-decision "${TRIAGE_HEADER[@]}" \
    '| 1 | tri-state vs README helper | **Post** as `question:` (borderline) | Reason inferable but not stated anywhere. |' \
    "" "## Comments" "" \
    '`src/policy.ts:4` — question: is the tri-state here only for the distinct message or not really important?')"

DISCUSSION_WITHOUT_DECISION="$(shaped discussion "${TRIAGE_HEADER[@]}" \
    '| 1 | in-flight import misattributed | **Post** `discussion:` | Pre-existing worker weakness. Expects an answer, not a change. |' \
    "" "## Comments" "" \
    '`db/migrate.ts:67` — discussion: is a rollout note enough or worth a ticket to pin the version id?')"

TWO_QUESTIONS_ONE_DECISION="$(shaped two-one "${TRIAGE_HEADER[@]}" \
    '| 1 | org list before policy check | **Post** as `question:` | author decision: metadata exemption. |' \
    '| 2 | tri-state vs README helper | **Post** as `question:` | Reason inferable but not stated. |' \
    "" "## Comments" "" \
    '`src/server.ts:227` — question: is it intended that the list goes back before the check?' \
    '`src/policy.ts:4` — question: is the tri-state only for the message?')"

QUOTED_QUESTION_WITH_DECISION="$(shaped quoted "${TRIAGE_HEADER[@]}" \
    '| 1 | fix placement | **Post** as `question:` reply in the existing thread | author decision: which PR carries the fix. |' \
    "" "## Reply" "" \
    '> `spec.ts:391` — question: should this land in #60382 instead?')"

DECISION_OUTSIDE_LOG="$(shaped outside-log "${TRIAGE_HEADER[@]}" \
    '| 1 | tri-state vs README helper | **Post** as `question:` | Reason inferable. |' \
    "" "## Comments" "" \
    '`src/policy.ts:4` — question: is the tri-state only for the message? (author decision: none)')"

DECISION_ON_DROPPED_ROW="$(shaped dropped-row "${TRIAGE_HEADER[@]}" \
    '| 1 | exported constants | **Drop** | author decision: none needed, sibling exports the same. |' \
    '| 2 | tri-state vs README helper | **Post** as `question:` | Reason inferable. |' \
    "" "## Comments" "" \
    '`src/policy.ts:4` — question: is the tri-state only for the message?')"

NEGATED_BRANCH="$(shaped negated "${TRIAGE_HEADER[@]}" \
    '| 1 | tri-state vs README helper | **Post** as `question:` | answered: README L23; not an author decision: none remains. |' \
    "" "## Comments" "" \
    '`src/policy.ts:4` — question: is the tri-state only for the message?')"

MAJOR_IN_QUESTION_FORM="$(shaped major-question-form "${TRIAGE_HEADER[@]}" \
    '| 1 | cross-org bypass | **Post** as `major:` | Verified, holds. |' \
    "" "## Comments" "" \
    '`src/server.ts:237` — major: I think the policy is only checked for the selected org, should the check also cover the org the arguments target?')"

# ── Tests ─────────────────────────────────────────────────────────────────────

echo "check-shaped-questions"
echo ""

assert "passes a file with no question or discussion comments" "$SCRIPT" "$NO_QUESTIONS"
assert "passes a question whose triage line has an author decision branch" "$SCRIPT" "$QUESTION_WITH_DECISION"
assert "passes a quoted (reply) question with an author decision branch" "$SCRIPT" "$QUOTED_QUESTION_WITH_DECISION"
assert_not "fails a question whose triage line calls the answer inferable" "$SCRIPT" "$QUESTION_WITHOUT_DECISION"
assert_not "fails a discussion with no author decision branch" "$SCRIPT" "$DISCUSSION_WITHOUT_DECISION"
assert_not "fails when two questions share one author decision line" "$SCRIPT" "$TWO_QUESTIONS_ONE_DECISION"
assert_not "ignores 'author decision' written outside the triage log table" "$SCRIPT" "$DECISION_OUTSIDE_LOG"
assert_not "ignores 'author decision' on a dropped row when the posting row lacks it" "$SCRIPT" "$DECISION_ON_DROPPED_ROW"
assert_not "ignores 'author decision' that does not start the reason cell" "$SCRIPT" "$NEGATED_BRANCH"
assert "leaves a major: phrased as a question alone" "$SCRIPT" "$MAJOR_IN_QUESTION_FORM"
assert "names the offending anchor on failure" bash -c '"$1" "$2" 2>&1 | grep -q "src/policy.ts:4 (question)"' _ "$SCRIPT" "$QUESTION_WITHOUT_DECISION"
assert "exits 2 on a missing file" bash -c '"$1" /nonexistent; [ $? -eq 2 ]' _ "$SCRIPT"

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo "Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
