# Mechanical Sweep Checklists

Run these in Pass 1, before any adversarial hunting. Every item gets a log line: findings or `clean`. Severity defaults are noted per item — they are ceilings for style items (never escalate a guard-clause nit) and floors for test substance (insubstantial tests can escalate to blocker).

**Scope of the sweeps.** Run them on code the PR adds or changes. On code the PR only moves (extraction/refactor PRs: compare the new file against the old location before deciding), the only items that apply are F1 guard clause, F2 redundant check, F3 untested branch and T7 superseded tests, at most one comment per moved function, with a note that feedback on moved code is non-blocking. Comment wording, `else if` tidy-ups, fixture typing and naming in moved code are not findings; a moved function that is a mess gets one sentence suggesting a backlog issue, not a list. Not findings, ever: property names that collide with `Object.prototype` keys (`constructor`, `toString`, `__proto__`) on our own config objects; formatting and import order; micro-performance (`Set` vs array).

**A sweep hit is a finding.** Severity decides the label (`nit:` / `minor:`), never whether it is reported. "Harmless, not escalated", "noted", or "matches the design doc" are not outcomes; write the finding and cede it to the author if it is small. The PR description and any design doc are context for *why*, not the oracle for *shape*: a design that prescribed a copy, a guard, or a wrapper does not make the copy, guard, or wrapper clean.

## Per-function sweep

For EVERY new or moved function in the diff — including shared helpers, class methods, and moved code in extraction PRs, not just route handlers / entry points:

| # | Check | Default severity |
|---|---|---|
| F1 | Body wrapped in a conditional (`if (x) { ...whole body... }`) → guard clause would read better. Flag each occurrence separately, even when repetitive across siblings. | `nit:` |
| F2 | A check tests a condition the type signature already rules out, or that an earlier check / throw already established → redundant AND untestable (you cannot write a test that reaches it). Double finding: dead code and an unreachable branch. Report it even when it is "harmless"; propose removing the check or narrowing the type. | `nit:`/`minor:` |
| F3 | A branch, `?.`, or `?? default` with no test that fails if it breaks. Ask literally: "what test fails if this breaks?" A fallback on an optional field of an external response is only worth a comment when it silently changes the outcome (empty map written, validation skipped); plain coverage-chasing on such fallbacks is not, and neither are race-only paths (row disappears between two lookups) or "the sibling route has a test for this" parity requests at integration level. | `minor:` |
| F3b | New behavior with no test that fails when it breaks → missing test (blocker). A new helper consumed from more than one caller, or exported from a shared module (`backend/common`, a domain `libs/` package, a `utils/` module), that is covered only incidentally through one caller's spec → ask for one direct spec (`minor:`), even when it has a single consumer today; route A's integration test does not prove the helper for route B. A helper with a single consumer whose spec exercises it is not a finding on its own: check its branches under F3 instead of calling it "zero coverage". | **blocker** / `minor:` |
| F4 | Multi-clause inline expression that obscures the flow → worth a named function. | `minor:` |
| F5 | Helper ownership. (a) One exported function in a shared file accumulating several private helpers only it calls → a concept is trying to emerge; propose its own file (optionally re-exported through the shared file to keep the interface). A shared `common.ts` hosting one function's private empire is the classic case. (b) A `private` method that never reads instance state (`this.*`) is a free function wearing a method coat; one that takes the whole `context`/`services` to dig out two things should take those two. Propose module-level or a utils module, citing the nearest utils precedent. (c) Before proposing a move, check where the siblings keep the same kind of code: when every sibling route keeps `*View` in `common.ts`, do not propose a move. | `minor:` |
| F6 | Duplication beyond literals. A new function that mirrors a sibling line for line (same loop, same try/catch, same aggregation) is a copy, not a precedent match → the two should share. A block repeated across create/patch/upsert handlers, a try/catch or validation pattern that will recur, a check expressed the same way in several places (`"$ref" in value`), six props repeated verbatim in a neighbouring type → propose the shared helper, type, or spread; it is fine to say "wait for one more example" when there are only two. Error messages / literals duplicated with a sibling file count too. | `minor:` |
| F7 | Defensive code away from an external boundary. Classify each guard, fallback, try/catch, or re-parse by what it defends against: **external input or response** (HTTP body, third-party API, env, DB rows of unknown shape) → fine, once per case; **our own data or code** (a value our own repository wrote, a scalar the GraphQL layer already parsed, a field provisioning writes together with its sibling, an invariant an earlier step established) → flag it: "we shouldn't add extra checks just in case for our own code". Prefer encoding the fact in a type (`{ projectId, folderId } | null`) over a runtime `if (x === null) { warn; return }`. A `?? []` / `?? {}` that silently turns a missing value into success is the worst shape: it also makes the branch untestable (F3). Mihai's rule: defensive programming only when interacting with external systems, only once per case. | `minor:` |
| F8 | Dead code and leftovers in the change: unused imports, params, variables, exports nobody imports (`export` on a type whose only consumer is the same file and which is not part of an exported function's signature), casts the types do not need (`{} as X` where the param is optional), optional-chaining on a non-nullable, branches made unreachable by this PR. | `nit:`/`minor:` |
| F9 | Bigger than the outcome needs. A new abstraction with one consumer (a union, a wrapper, a config knob), a shared type or schema widened for every consumer when `.extend`/`.pick` on the one path would do, a code path "nothing calls yet", a 30-line orchestration helper that reads as 12 once params are destructured and own-data guards (F7) go. Ask whether the smaller change gives the same outcome; cede when the author has a reason. | `minor:`/`question:` |
| F10 | A one-line function whose name says no more than the line it wraps, used once → inline it. (The inverse, a named function replacing a comment or a reused line, is the goal, not a finding.) | `nit:` |

## Per-test-file sweep

For EVERY test file in the diff:

| # | Check | Default severity |
|---|---|---|
| T1 | Test naming, where it applies. Under `backend/` it always applies: `should <behavior> when <condition>` (`backend/AGENTS.md` states it today and the convention predates that line, so do not read an older checkout as having no rule). Elsewhere (`frontend/`, `domains/<x>/`) it applies when the tree's AGENTS.md asks for it or the file's own / nearest sibling specs already use `should … when …`; where neither holds and the siblings use another consistent style (`returns …`, `maps X to …`), there is no finding. Where the rule applies, flag new names that depart from it ONCE per review, listing the files, even when the sibling spec the author copied is also off (he still asks, and cedes). Quote the offending name; a name that already reads `should … when …` is not a hit. Exception: a fixed phrase for a fixed case that 15+ sibling specs share verbatim ("without a valid bearer key") is the pattern, leave it. | `nit:` |
| T2 | Vacuous assertions: could this pass even when the behavior breaks? Fixture lacks the data that proves the negative case (flag off + no data = false pass); a lookup silently returning `null` makes `x?.field` falsy-assertions trivially true (soft-delete `getById` without `includeDeleted`); a fixture whose order or single value makes a wrong algorithm pass (ascending dates where "last" and "max" coincide; only the prod URL so a hardcoded host passes). Name the mutation that would survive. When several specs exercise one shared mapper or path, say it once at the strongest spec instead of once per spec. | `minor:` |
| T3 | Can any change to the code this spec belongs to actually fail each test? Ask it per `it`: for a REST route spec, does the assertion pin something the route code does (status mapping, response shape, org scoping, param coercion, the call into the mutation) or something only the mutation/service does (what a no-op leaves untouched, permission semantics, side effects on other rows)? The latter cannot be failed by REST code: it belongs on the mutation spec (add it there first if it is missing) and the REST copy goes. Same for a caller spec asserting a helper's internals. Do not "strengthen" a test that belongs elsewhere; move it. | `minor:` |
| T4 | Low-value tests: asserting the code against itself (schema vs literal copy), testing the openapi spec, `toHaveBeenCalled` echoing the expected result, testing another unit's internals. | `nit:` |
| T5 | Assertion quality: one rich assertion (`toEqual` on the whole payload, `toHaveBeenCalledExactlyOnceWith`) over many simple ones or true/false/`toHaveLength`/`typeof`; expected results as literals, not references to the input ("if the mutation result shape changes the rest result shouldn't necessarily change with it"); a failure test asserts the recovered state (dialog still open, button re-enabled), not just that nothing threw. | `nit:` |
| T6 | Edge values for id/number coercion code: zero, negatives, overflow (`2147483648`), leading-zero strings (`"05"`). | `minor:` |
| T7 | Extraction/refactor PRs: new unit specs supersede existing integration spec cases → itemize them with file/line links and recommend deletion (deletion is the default; keeping wiring coverage is the author's call). Also: callers' integration specs should slim down. | `minor:` |
| T8 | Test substance: the test file exists but asserts nothing substantive about what it builds (checks existence but none of the wiring, config values, or payload fields). This one is a **blocker** — it counts as a missing test. | **blocker** |
| T9 | Missing coverage vs siblings: comparable code elsewhere has a test this change lacks (e.g. other flag-gated columns have E2E coverage). Call out the gap without demanding it. | `minor:` |
| T10 | Branching inside a test body: `if`/`else`, ternaries, loops with conditions, conditional `expect`s, an `it.each` whose cases need different assertions. We control the inputs, so split into straight-line `it`s. The inverse too: an `it.each([true, false])` or a case matrix where one value already pins the behavior. | `nit:` |
| T11 | Duplicate and oversized tests: two tests that fail on the same mutation; three or more near-identical cases that differ by one value (→ one table or one case; two cases are fine as two `it`s); assertions already pinned by an earlier test in the same file (URL re-asserted in three tests, a spy checked in the empty-input case); multi-step setup (`vi.fn` + fake logger + `new Service(...)`, seed + context + row fetch) repeated per test when a helper or the sibling spec's fixture would do; hand-rolled deferred promises / "entered" signals where a tick suffices at unit level. Threshold for setup sharing: the same block of roughly eight or more lines repeated three or more times in one file, and not the way the sibling specs already arrange themselves. A one-line factory call, a per-test random value, a two-or-three-call setup, or fixtures copied the way every sibling spec copies them are not findings; neither is sharing fixtures across files. | `nit:`/`minor:` |
| T12 | Tests reaching into internals: private methods called directly, members exported or made public only for the test, `as any` to reach private state, a caller's spec asserting a helper's private steps. Test through the public interface; if a private method needs its own test, that is an extraction smell (F5), not a test fix. | `minor:` |
| T13 | Determinism and isolation: a test that passes only because an earlier test seeded shared state (label bundles, caches), depends on wall-clock time or unseeded randomness where a fixed value would do, or asserts order the code does not promise. | `minor:` |

## Comment sweep

For EVERY comment added or moved in the diff:

| # | Check | Default severity |
|---|---|---|
| C1 | Comment explains what a block does → "a function with a good name could replace the comment" / "a function trying to manifest". | `nit:` |
| C2 | Comment repeats what the code says, or justifies a choice the reader would not have questioned → remove. | `nit:` |
| C3 | Comment references module names, ticket numbers, or other code → "going to go stale very fast". | `nit:` |
| C4 | Comment documents behavior → "This should be enforced via tests not in a comment". | `minor:` |
| C5 | Comment is author's-context material (flake history, why the agent did X) → better on the commit message / PR description. | `nit:` |
| C6 | Inverse check: a non-obvious intentional value (`null` slot, deliberate omission) with NO comment where a sibling has one → ask for it. | `nit:` |
| C7 | Comment contradicts the code it documents (doc says X, code does Y) → flag; may reveal a real bug underneath. | `minor:`+ |

## Leftovers / metadata sweep

Once per PR:

| # | Check | Default severity |
|---|---|---|
| L1 | Changelog honesty: ANY behaviour change — however small, however beneficial — contradicting "no behaviour change"; availability field accuracy ("technically not GA"); internal names ("Pantry Card") in user-facing text. | `minor:` (expected fix) |
| L2 | Orphaned leftovers from the change itself: config fields nothing reads, deps left in the old package.json after their consumer moved, dead mock data, stale TODOs referencing the current ticket. | `minor:` |
| L3 | Unrelated files carried in the PR. Generated files or API surface belonging to another team → revert (`major:`). A small ride-along the author needed to get CI green (a flaky-test fix, a one-line unrelated tidy) → `nit:` at most ("I'd have split this out, totally fine to leave as is"); it never blocks. | **`major:`** / `nit:` |
| L4 | Migration filenames mention everything the migration does; migration safety rules (`docs/rules/database-migration-standards.md`); idempotency of data seeds (`onConflict`). | `minor:`/`question:` |
| L5 | Ticket satisfied: does the PR cover what the ticket names (e.g. native UI called out but absent)? If deferred, is there a ticket? | `question:` |
| L6 | Names match what the thing is (error names, a function that no longer writes what its name says); module-level constants follow the codebase case convention (SCREAMING_SNAKE_CASE) — check every new `const` at module scope, including regexes, against the nearest siblings before flagging. | `nit:` |
| L7 | Debug and lint leftovers: `console.log`/`debugger`, `.only`/`.skip`, commented-out code, `eslint-disable` without a reason, stray debug files or fixtures, `@ts-ignore`/`as any` added by the PR. Formatting and import order are the tooling's job: do not comment on them. | `nit:` (expected fix) |

## Precedent-diff checklist (Pass 2)

For each piece of new infrastructure or UI, after finding the nearest sibling implementation:

- File/module location matches the sibling's layout
- Config shape and placement (domain config lib vs service config; duplication with existing config classes)
- Types: alias the real package type (`SqsMessageProducer<Payload>`) over hand-rolled interfaces
- Env vars and envelope fields the pattern reads (`DD_SERVICE_NAME`)
- Logging parity: success/info logs the sibling emits; warn-vs-info semantics for disabled paths
- Test utilities the sibling's tests reuse (test-kit loggers, factories, fixtures)
- Repo helpers the sibling uses that the new code hand-rolls (`emitMetricSafely`, `#requestEntityRoute`, existing type guards)
- **UI components: props/pattern alignment with sibling components** (the other cards/rows/pages that do the same thing — spacing props, wrapper elements, analytics implications of reused components, derivation living in the component that owns the data)
- Import paths via the established aliases, not relative reaches across packages
- **Match is not the end of the check.** When the new code matches the sibling, ask next: is it a *copy* of the sibling? A mirrored loop/try-catch/aggregation is an F6 finding (share it), not a clean precedent match. Consistency with a sibling never cancels a duplication finding.
- **Convention outranks preference.** When the diff does what 10+ siblings do (placement, naming phrase, header plumbing, response envelope), that is the codebase pattern: say so once if it matters and do not raise it as a divergence.

Link every divergence to the precedent's exact file/line. When the codebase is inconsistent, say so and pick the closest/most common pattern without blocking.
