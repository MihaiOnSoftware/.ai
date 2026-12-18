# watch-pr-activity

This skill watches one GitHub PR in the background, as author or reviewer, and wakes the agent when something changes.

The defaults for judgement calls live in [references/policy.md](references/policy.md): what the author-side agent fixes without asking, when the watch stops, and when a re-review may approve. To change them, copy the skill and edit that file. No other file or script states these rules.
