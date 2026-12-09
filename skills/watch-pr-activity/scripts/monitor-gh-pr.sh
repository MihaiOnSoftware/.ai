#!/usr/bin/env bash
set -euo pipefail

# monitor-gh-pr.sh
# Poll a GitHub PR for CI status changes and new comments.
# Exits 0 with a summary on the first actionable event.
#
# Usage: monitor-gh-pr.sh <REPO> <PR_NUMBER> [--interval <seconds>]

usage() {
  cat >&2 <<'EOF'
Usage: monitor-gh-pr.sh <REPO> <PR_NUMBER> [--interval <seconds>]

Monitor a GitHub PR for CI failures, CI success, and new comments.

Arguments:
  REPO        Repository in owner/repo format (e.g. MaintainX/maintainx)
  PR_NUMBER   Pull request number
  --interval  Polling interval in seconds (default: 60)

Exits 0 with a human-readable summary when something actionable occurs:
  • A CI check fails
  • All CI checks pass
  • New PR comments appear
  • New inline review comments appear

State is stored in $MONITOR_GH_PR_STATE_ROOT/monitor-gh-pr-<slug>-<pr>/ (default
root: /tmp). Delete that directory to reset the comment baseline (so existing
comments are re-reported on next run). CI pass/fail results are reported once per
PR head commit; a new push resets them.
EOF
  exit 1
}

# ── Argument parsing ───────────────────────────────────────────────────────────
REPO=""
PR_NUMBER=""
INTERVAL=60

while [[ $# -gt 0 ]]; do
  case "$1" in
    --interval)
      [[ -z "${2:-}" ]] && { echo "--interval requires a value" >&2; usage; }
      INTERVAL="$2"
      shift 2
      ;;
    -h|--help) usage ;;
    -*)
      echo "Unknown option: $1" >&2
      usage
      ;;
    *)
      if   [[ -z "$REPO"      ]]; then REPO="$1"
      elif [[ -z "$PR_NUMBER" ]]; then PR_NUMBER="$1"
      else usage
      fi
      shift
      ;;
  esac
done

[[ -z "$REPO" || -z "$PR_NUMBER" ]] && usage

# ── State directory ────────────────────────────────────────────────────────────
SLUG=$(printf '%s' "$REPO" | tr '/' '-')
STATE_DIR="${MONITOR_GH_PR_STATE_ROOT:-/tmp}/monitor-gh-pr-${SLUG}-${PR_NUMBER}"
mkdir -p "$STATE_DIR"

REGULAR_IDS_FILE="$STATE_DIR/regular_ids"
REVIEW_IDS_FILE="$STATE_DIR/review_ids"
PR_REVIEWS_IDS_FILE="$STATE_DIR/pr_review_ids"
INITIALIZED_FILE="$STATE_DIR/initialized"
HEAD_SHA_FILE="$STATE_DIR/head_sha"
CI_PASS_REPORTED_FILE="$STATE_DIR/ci_pass_reported"
CI_FAIL_REPORTED_FILE="$STATE_DIR/ci_fail_reported"

CURRENT_REGULAR_TMP=$(mktemp)
CURRENT_REVIEW_TMP=$(mktemp)
CURRENT_PR_REVIEWS_TMP=$(mktemp)
trap 'rm -f "$CURRENT_REGULAR_TMP" "$CURRENT_REVIEW_TMP" "$CURRENT_PR_REVIEWS_TMP"' EXIT

# ── Helpers ────────────────────────────────────────────────────────────────────
now() { date '+%H:%M:%S'; }

fetch_regular_ids() {
  gh api "/repos/${REPO}/issues/${PR_NUMBER}/comments" --paginate \
    --jq '.[].id' 2>/dev/null
}

fetch_review_ids() {
  gh api "/repos/${REPO}/pulls/${PR_NUMBER}/comments" --paginate \
    --jq '.[].id' 2>/dev/null
}

fetch_pr_review_ids() {
  gh api "/repos/${REPO}/pulls/${PR_NUMBER}/reviews" --paginate \
    --jq '[.[] | select(.body != "" or .state != "COMMENTED")] | .[].id' 2>/dev/null
}

fetch_pr_meta() {
  local out
  out=$(gh pr view "$PR_NUMBER" --repo "$REPO" --json state,headRefOid 2>/dev/null) || return 1
  echo "$out" | jq -e 'type == "object" and (.state | type == "string")' >/dev/null 2>&1 || return 1
  echo "$out"
}

fetch_ci_checks() {
  local out err_file status=1
  err_file=$(mktemp)
  out=$(gh pr checks "$PR_NUMBER" --repo "$REPO" --json name,state,bucket 2>"$err_file") || true
  if echo "$out" | jq -e 'type == "array"' >/dev/null 2>&1; then
    echo "$out"
    status=0
  elif grep -q 'no checks reported' "$err_file"; then
    echo '[]'
    status=0
  fi
  rm -f "$err_file"
  return "$status"
}

# CI pass/fail is reported once per head commit. A new push starts a new CI run,
# so its result must be reported even if it matches the previous head's.
reset_ci_reports_on_new_head() {
  local head="$1" prev
  prev=$(cat "$HEAD_SHA_FILE" 2>/dev/null || true)
  if [[ "$head" != "$prev" ]]; then
    rm -f "$CI_PASS_REPORTED_FILE" "$CI_FAIL_REPORTED_FILE"
    echo "$head" > "$HEAD_SHA_FILE"
  fi
}

failure_signature() {
  echo "$1" | jq -c '[.[] | select(.bucket == "fail") | .name] | sort'
}

failure_already_reported() {
  [[ "$1" == "$(cat "$CI_FAIL_REPORTED_FILE" 2>/dev/null || true)" ]]
}

# IDs present in $2 but absent from $1 (both are file paths).
# FILENAME==ARGV[1] (not NR==FNR) so an empty baseline file still reports new IDs.
new_ids() {
  awk 'FILENAME==ARGV[1] { seen[$1]=1; next } !seen[$1] { print }' "$1" "$2"
}

# Count non-empty lines in a variable; returns 0 for empty string.
count_lines() {
  local s="$1"
  if [[ -z "$s" ]]; then echo 0; return; fi
  echo "$s" | wc -l | tr -d ' '
}

echo "[$(now)] Watching ${REPO}#${PR_NUMBER} every ${INTERVAL}s. Ctrl+C to stop." >&2

print_summary_and_exit() {
  printf '\n=== Actionable: %s#%s at %s ===\n' "$REPO" "$PR_NUMBER" "$(now)"
  printf '%s\n' "${SUMMARY[@]}"
  exit 0
}

MAX_CONSECUTIVE_FAILED_POLLS=5
CONSECUTIVE_FAILED_POLLS=0

# ── Poll loop ──────────────────────────────────────────────────────────────────
while true; do
  echo "[$(now)] Polling ${REPO}#${PR_NUMBER}..." >&2

  ACTIONABLE=false
  SUMMARY=()

  FAILED_CALLS=()
  PR_META=$(fetch_pr_meta) || FAILED_CALLS+=("pr-meta")
  CI_JSON=$(fetch_ci_checks) || FAILED_CALLS+=("checks")
  fetch_regular_ids   > "$CURRENT_REGULAR_TMP"    || FAILED_CALLS+=("comments")
  fetch_review_ids    > "$CURRENT_REVIEW_TMP"     || FAILED_CALLS+=("review-comments")
  fetch_pr_review_ids > "$CURRENT_PR_REVIEWS_TMP" || FAILED_CALLS+=("reviews")

  if [[ ${#FAILED_CALLS[@]} -gt 0 ]]; then
    CONSECUTIVE_FAILED_POLLS=$((CONSECUTIVE_FAILED_POLLS + 1))
    if [[ "$CONSECUTIVE_FAILED_POLLS" -ge "$MAX_CONSECUTIVE_FAILED_POLLS" ]]; then
      SUMMARY+=("## Watch error — GitHub calls failed ${CONSECUTIVE_FAILED_POLLS} polls in a row: ${FAILED_CALLS[*]}")
      print_summary_and_exit
    fi
    echo "[$(now)] GitHub call(s) failed: ${FAILED_CALLS[*]} — sleeping ${INTERVAL}s." >&2
    sleep "$INTERVAL"
    continue
  fi
  CONSECUTIVE_FAILED_POLLS=0

  PR_STATE=$(echo "$PR_META" | jq -r '.state')
  if [[ "$PR_STATE" != "OPEN" ]]; then
    SUMMARY+=("## PR is ${PR_STATE}")
    print_summary_and_exit
  fi

  if [[ ! -f "$INITIALIZED_FILE" ]]; then
    cp "$CURRENT_REGULAR_TMP"    "$REGULAR_IDS_FILE"
    cp "$CURRENT_REVIEW_TMP"     "$REVIEW_IDS_FILE"
    cp "$CURRENT_PR_REVIEWS_TMP" "$PR_REVIEWS_IDS_FILE"
    touch "$INITIALIZED_FILE"
    R=$(wc -l < "$REGULAR_IDS_FILE"    | tr -d ' ')
    V=$(wc -l < "$REVIEW_IDS_FILE"     | tr -d ' ')
    P=$(wc -l < "$PR_REVIEWS_IDS_FILE" | tr -d ' ')
    echo "[$(now)] Baseline: ${R} regular comment(s), ${V} inline review comment(s), ${P} PR review(s)." >&2
  fi

  HEAD_SHA=$(echo "$PR_META" | jq -r '.headRefOid')
  reset_ci_reports_on_new_head "$HEAD_SHA"

  # CI checks
  TOTAL=$(echo "$CI_JSON" | jq 'length')

  if [[ "$TOTAL" -gt 0 ]]; then
    FAILED=$(echo "$CI_JSON" | jq '[.[] | select(.bucket == "fail")] | length')
    # Exclude state=WAITING (manual approval gates) — they never self-resolve
    PENDING=$(echo "$CI_JSON" | jq '[.[] | select(
      .bucket != "pass" and .bucket != "fail" and
      .bucket != "skipping" and .bucket != "cancel" and
      .state != "WAITING"
    )] | length')
    WAITING=$(echo "$CI_JSON" | jq '[.[] | select(.state == "WAITING")] | length')

    if [[ "$FAILED" -gt 0 ]]; then
      FAIL_SIG=$(failure_signature "$CI_JSON")
      if ! failure_already_reported "$FAIL_SIG"; then
        SUMMARY+=("## CI Failing — ${FAILED} of ${TOTAL} checks failed")
        while IFS= read -r name; do
          SUMMARY+=("  ❌  ${name}")
        done < <(echo "$CI_JSON" | jq -r '.[] | select(.bucket == "fail") | .name')
        SUMMARY+=("")
        echo "$FAIL_SIG" > "$CI_FAIL_REPORTED_FILE"
        rm -f "$CI_PASS_REPORTED_FILE"
        ACTIONABLE=true
      fi
    elif [[ "$PENDING" -eq 0 ]]; then
      if [[ ! -f "$CI_PASS_REPORTED_FILE" ]]; then
        PASSED=$(echo "$CI_JSON" | jq '[.[] | select(.bucket == "pass")] | length')
        if [[ "$WAITING" -gt 0 ]]; then
          SUMMARY+=("## CI Passed — ${PASSED} of ${TOTAL} checks ✅ (${WAITING} manual gate(s) awaiting approval)")
        else
          SUMMARY+=("## CI Passed — ${PASSED} of ${TOTAL} checks ✅")
        fi
        SUMMARY+=("")
        touch "$CI_PASS_REPORTED_FILE"
        rm -f "$CI_FAIL_REPORTED_FILE"
        ACTIONABLE=true
      fi
    fi
  fi

  # Regular PR comments
  NEW_REGULAR=$(new_ids "$REGULAR_IDS_FILE" "$CURRENT_REGULAR_TMP")

  if [[ -n "$NEW_REGULAR" ]]; then
    N=$(count_lines "$NEW_REGULAR")
    SUMMARY+=("## ${N} new PR comment(s) on ${REPO}#${PR_NUMBER}")
    SUMMARY+=("")
    cp "$CURRENT_REGULAR_TMP" "$REGULAR_IDS_FILE"
    ACTIONABLE=true
  fi

  # Inline review comments
  NEW_REVIEW=$(new_ids "$REVIEW_IDS_FILE" "$CURRENT_REVIEW_TMP")

  if [[ -n "$NEW_REVIEW" ]]; then
    N=$(count_lines "$NEW_REVIEW")
    SUMMARY+=("## ${N} new inline review comment(s) on ${REPO}#${PR_NUMBER}")
    SUMMARY+=("")
    cp "$CURRENT_REVIEW_TMP" "$REVIEW_IDS_FILE"
    ACTIONABLE=true
  fi

  # PR reviews (top-level review submissions, e.g. bugbot, approve/request-changes)
  NEW_PR_REVIEWS=$(new_ids "$PR_REVIEWS_IDS_FILE" "$CURRENT_PR_REVIEWS_TMP")

  if [[ -n "$NEW_PR_REVIEWS" ]]; then
    N=$(count_lines "$NEW_PR_REVIEWS")
    SUMMARY+=("## ${N} new PR review(s) on ${REPO}#${PR_NUMBER}")
    SUMMARY+=("")
    cp "$CURRENT_PR_REVIEWS_TMP" "$PR_REVIEWS_IDS_FILE"
    ACTIONABLE=true
  fi

  if $ACTIONABLE; then
    print_summary_and_exit
  fi

  echo "[$(now)] Nothing new — sleeping ${INTERVAL}s." >&2
  sleep "$INTERVAL"
done
