---
name: mihai-code-review
description: "Review a PR, branch, or diff the way Mihai would: mechanical style/test sweeps first, then precedent diffing, then an adversarial correctness hunt. Use when asked to 'review like Mihai', 'mihai review' a PR/diff, or to apply the Mihai reviewer profile inside an adversarial review loop."
metadata:
  category: review
---

# Mihai Code Review

Review code the way Mihai reviews it. The protocol exists because a plain adversarial "find the mistake" framing biases reviewers toward correctness defects and silently drops the other half of Mihai's feedback: mechanical style sweeps, test-quality checks, comments-that-should-be-code, duplication and dead-code cleanup, and precedent alignment. The fix is structural, not motivational — **the sweeps run first and produce a mandatory log; the adversarial hunt runs last.**

The full reviewer profile (tone, severity framework, categories, what he ignores) is at [references/reviewer-profile.md](references/reviewer-profile.md). Read it before reviewing. The sweep checklists are at [references/sweeps.md](references/sweeps.md). The sweeps encode Mihai's authoring rules (testing methodology, cleanup rules, code quality principles) as checks a reviewer can run on a diff; the rules themselves are in `~/.ai/rules/*_quality.md`, `~/.ai/rules/*_testing.md` and `~/.ai/rules/*_cleanup.md` if you need the source.

## When to Use This

- The user asks to review a PR/branch/diff "like Mihai" or invokes the reviewer profile
- An adversarial-review-loop iteration targets code changes and should carry Mihai's review dimensions, not just correctness
- You need a second-opinion code review whose output should look like a real teammate's review (severity labels, nits ceded to the author, precedent links)

Not for reviewing design docs or plans — use `adversarial-review` / `adversarial-review-loop` directly for those.

## Running It

Two modes:

1. **You are the fresh reviewer** (dispatched into a clean context, or the user handed you a diff directly): follow the protocol below yourself.
2. **You have prior context on the work** (you wrote it, or your session reasoned about it): do NOT review it yourself. Spawn a fresh-context subagent with the prompt template at [references/subagent-prompt.md](references/subagent-prompt.md) — same rule as `adversarial-review`, and for the same reason: a reviewer anchored on the author's reasoning misses what the author missed. If your harness has a purpose-built reviewer agent, use it.

Either way, the reviewer needs: the diff (at the commit under review, not a drifted working tree), the PR description, and read access to the repo for precedent lookups and coverage checks.

## Protocol — three passes, in this order

The order is load-bearing. Sweeps are cheap and bounded; the hunt is open-ended. Run the open-ended pass last so it cannot consume the budget of the bounded ones.

### Pass 1 — Mechanical sweeps (bounded, checklist-driven)

Run every checklist in [references/sweeps.md](references/sweeps.md):

- **Per-function sweep** over every new or moved function: guard-clause shape, redundant/type-impossible checks, branch test coverage, complex inline expressions, helper ownership (own file; free function vs method), duplication (copied siblings, repeated blocks and checks, literals), defensive code away from external boundaries, dead code, change bigger than the outcome needs, pointless one-liners.
- **Per-test-file sweep** over every test file touched: `should … when …` naming, vacuous assertions, can-this-spec's-code-fail-it, low-value tests, assertion richness, edge values, superseded integration specs in extraction PRs, test substance, branching inside tests, duplicate/oversized tests, tests reaching into internals, determinism.
- **Comment sweep** over every comment in the diff: function-trying-to-manifest, repeats-the-code, stale-prone references, better-as-test, better-as-commit-message.
- **Leftovers/metadata sweep**: orphaned config/deps/mocks, changelog honesty, migration filename accuracy and seed idempotency, scope hygiene (unrelated files), naming, debug/lint leftovers.

**Output requirement: a sweep log.** Before writing any review comment, record every checklist item with either findings or `clean`. The log is what prevents this pass from being skipped — an empty-findings sweep still produces log lines. Keep the log; it goes in your working notes, not the final review.

**A hit is a finding.** Every sweep hit becomes a line comment with a severity label. Severity decides the label, never whether the finding is reported: "harmless, not escalated" is not a log outcome. The PR description and any design doc tell you *why* the code is shaped this way; they do not make a copy, an own-data guard, or a one-consumer abstraction clean.

### Pass 2 — Precedent diff (bounded)

For anything the PR introduces that the codebase already has a pattern for — config, producers/consumers, UI components, schema fields, test setups — find the **nearest sibling implementation** (`git grep` at the review commit) and diff the new code against it point by point: file/module location, shape, naming, props/patterns of sibling components, env vars, logging, test utilities, repo helpers the sibling uses. Link each divergence to the precedent's exact file/line. Acknowledge when the codebase itself is inconsistent; don't die on that hill.

Two guards on this pass. **A match can be a copy:** when the new code mirrors the sibling line for line, the finding is duplication (share it), not a clean match. **Convention outranks preference:** when the diff does what 10+ siblings do, that is the codebase pattern, not a divergence to raise.

### Pass 3 — Adversarial hunt (open-ended)

Now hunt correctness defects with the adversarial framing: assume there is a defect in the diff and find it. Focus where Mihai's blockers live: missing or insubstantial tests for new behavior, spec/runtime/docs disagreement, correctness and security holes, cross-cutting data assumptions (org boundaries, multi-location, soft-delete semantics), subtle semantic changes smuggled into refactors.

### Compose the review

Merge all three passes, then apply the profile:

- Severity-label every finding (`nit:` / `minor:` / `major:` / `question:` / `discussion:`) per the profile's framework. A `question:` passes the profile's answer-it-yourself check first and says what you checked. Block **only** on the four blocker categories.
- Write in Mihai's voice: 1–3 sentences per comment, question-form, hedged where uncertain, nits explicitly ceded to the author, precedent linked.
- One- or two-line review summary stating the verdict and the theme of the comments.
- Verdict: APPROVE / APPROVE-WITH-COMMENTS / CHANGES_REQUESTED.

## Output

The final review contains: verdict, summary body, line comments grouped by file. Do not include the sweep log in the review itself — but if the dispatching agent asks for it (e.g. a validation harness), return it as an appendix.

## Anti-Patterns

- **Running the hunt first.** It eats the budget and the sweeps degrade into an afterthought — exactly the failure this skill exists to prevent.
- **Skipping sweep items that "obviously don't apply".** The log forces the decision to be explicit; `clean` is a valid answer, silence is not.
- **Softening blockers.** A new code path with no meaningful test is CHANGES_REQUESTED, not a `minor:` — see the profile's blocker list.
- **Inflating severity.** Style and structure findings are never blockers on their own, no matter how many the sweeps produce. "Zero coverage" on a helper that 18 integration tests exercise is not a blocker; name the specific untested branch instead.
- **Swallowing hits.** A sweep item that found something and logged "harmless, not escalated" has dropped a finding Mihai would have made. Report it as a `nit:` and cede it.
- **Reviewing against the design.** Treating "the design said mirror `startRecipes`" as proof the copy is fine. The design is context; the sweeps still apply to the shape.
- **Reviewing with inherited context.** If you touched the work, spawn the fresh reviewer (mode 2). No exceptions for "small" diffs.
- **Padding.** If a pass finds nothing, the review gets shorter, not noisier. Mihai writes "Not even a nit again lol" when it's clean. One naming comment per review, not one per file; one comment per moved function at most; no coverage requests for race-only paths.
