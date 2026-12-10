# Briefing a fix for a misbehaving watcher

Open this only after the user agreed to a fix. Use whatever delegation your harness has (a subagent, a background worker). Without one, give this brief to the user to hand off.

The brief carries:

- **The symptom and the evidence:** the script output and the `gh` call that contradicts it.
- **The skill version:** the version the installed copy states, or its last-changed date when it states none.
- **The source:** find the skill's source repo. The fix lands there, and the installed copy stays untouched. If the source cannot be found, stop and give the user the symptom, the evidence and the skill version instead.
- **The script and its test:** the script under `scripts/` in the source, and the stubbed-`gh` test suite for it, if the source has one.
- **The rules:** work on a new branch or worktree. If the source has the scripts' test suite, write a failing test that reproduces the symptom first, then fix and run that suite. Run `shellcheck` on the script. Commit locally. Leave pushing and installing to the user. Report the commit SHA.

When it reports back, tell the user the commit and that the fix reaches the running watch only once the user installs it.
