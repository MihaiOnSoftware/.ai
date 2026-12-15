#!/usr/bin/env bash
# Usage: check-shaped-questions.sh <shaped-comments.md>
#
# Phase 3 done check for the question test. A count check, not a pairing:
#   1. every triage-log row that posts a `question:` or `discussion:` must start
#      its reason cell with `author decision:`;
#   2. the number of surviving `question:` / `discussion:` comment anchors must
#      not exceed the number of rows carrying that branch.
# Prints the offenders and exits 1 on either failure; exits 0 otherwise.

set -euo pipefail

if [ $# -ne 1 ] || [ ! -f "$1" ]; then
    echo "Usage: $(basename "$0") <shaped-comments.md>" >&2
    exit 2
fi

FILE="$1"

surviving_questions() {
    grep -E '^(> )?`[^`]+:[0-9]+` — (question|discussion):' "$FILE" |
        sed -E 's/^(> )?`([^`]+)` — (question|discussion):.*/\2 (\3)/' || true
}

# Table rows: | # | finding | decision | reason |. Decision is cell 3, reason cell 4.
posting_question_rows() {
    awk -F'|' 'NF >= 5 && $4 ~ /[Pp]ost/ && $4 ~ /question|discussion/ { print }' "$FILE"
}

rows_without_branch() {
    posting_question_rows | awk -F'|' '$5 !~ /^[[:space:]]*author decision:/ { print }'
}

rows_with_branch() {
    posting_question_rows | awk -F'|' '$5 ~ /^[[:space:]]*author decision:/ { print }'
}

status=0

unbranched="$(rows_without_branch)"
if [ -n "$unbranched" ]; then
    echo "triage rows posting a question/discussion whose reason does not start with 'author decision:':" >&2
    echo "$unbranched" >&2
    status=1
fi

questions="$(surviving_questions)"
if [ -n "$questions" ]; then
    question_count="$(wc -l <<<"$questions" | tr -d ' ')"
    branch_count="$(rows_with_branch | grep -c . || true)"
    if [ "$branch_count" -lt "$question_count" ]; then
        echo "$question_count question/discussion comment(s) but $branch_count triage row(s) starting with 'author decision:':" >&2
        echo "$questions" >&2
        status=1
    fi
fi

exit "$status"
