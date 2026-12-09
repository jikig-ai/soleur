---
title: The row I added could never pass, because it asked the verb for a command the verb refuses
date: 2026-12-03
category: test-failures
module: review-seat-guard, soleur-sandbox
tags: [review, mutation-testing, getopt, test-design, fix-round]
issues: [13331, 13391]
---

# Learning: a fix-round row that measures through the thing under test

## Problem

PR #13391 (review-seat guard, ADR-339) went through two targeted fix rounds and a full panel of
11 seats. The fix round for that panel added a sandbox-suite row proving the sandbox `git` verb
pins `GIT_DIR`: count commits, commit with a hostile `GIT_DIR` inherited, count again. The count
used `bash scripts/soleur-sandbox.sh git "$GS" -- rev-list --count HEAD`. The verb's own
allowlist (`SANDBOX_GIT_SUBCOMMANDS`) does not contain `rev-list`, so both counts were empty and
the assertion `"" == "$((GN_BEFORE + 1))"` was `"" == "1"`: false on every run. The operator had
asked that suites run in CI only, so the row was never executed before push. Direct probes of the
verb (commit, refused options, symlinks) all passed, because they probed the verb, not the row.
A verifier seat reading the fix diff caught it.

The same round produced two sibling defects of one family:

- **Mutant anchor collision.** A new launcher branch in `isolated_scan` reused the substring
  `(( d + 1 < ${#A[@]} )) && exec_scan`, which was M39's exact-once anchor. The suite's mutate
  helper exits non-zero on a non-unique anchor, so CI would have reported "the mutation did not
  land". Caught by re-checking every `mut` anchor's count after the edit.
- **Exact-string option matching (the recurring escape class).** Every round found another
  spelling the guard read differently from the real tool: `xargs -rd`, `--max-a`, `timeout --sig`,
  `env -vu`, `exec -la`, `flock -nc`, `git grep -nO`, and the sandbox verb's `apply --unsa`. Each
  was a parser matching `"$wrapper $option"` as a whole string, where the tool uses getopt.

## Solution

- Count through an allowed subcommand (`-- log --format=%H | wc -l`) and assert the new commit's
  subject, so the row cannot pass vacuously (`GN_BEFORE -ge 1`).
- Re-check `grep -cF -- "<anchor>"` for every `mut` row after any hook edit. A new branch must not
  copy an existing anchor's text: write it differently (`(( d + 1 >= … )) || exec_scan`).
- Parse options the way getopt does. Walk a short cluster letter by letter: a value letter that is
  not last takes the rest of the word, and one that is last takes the next word. Match a long option
  by any prefix of its name. Treat an option that takes only an attached value (`xargs --eof`) as
  taking no next word. The shared helper is `wopt_val` in `plugins/soleur/hooks/review-seat-guard.sh`;
  `flock_c` applies the same walk to a deny.
- Allow exact names that are real options (`diff --text`) before refusing prefixes of a refused
  name (`--textconv`), and scope apply-only refusals (`--directory`) to `apply`.

## Key Insight

When suites are deferred to CI, a new test row is code that has never run. Probing the product
proves the product, not the row: the row's own helper commands (here, the count) need one direct
run too, and the cheapest one to miss is the helper that goes through the subject under test.

## Session Errors

1. **The GIT_DIR pin row could never pass** (it counted with `rev-list`, which the verb refuses). Recovery: count with `log`, assert the subject. **Prevention:** before pushing a fix round under a no-local-suites hold, run each new row's helper commands once by hand; routed to `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`.
2. **M39's anchor became non-unique** after a new branch reused its text. Recovery: reworded the branch, added M47/M48. **Prevention:** the suite already fails on a non-unique anchor in CI; re-run the anchor-count check locally after each hook edit.
3. **Plan Test Scenario 2 was stale** (`cd "$SBX" && git init` → allow) after review round 2 made the sandbox verb the only git-write path. Recovery: rewrote the scenario at QA. **Prevention:** existing QA note (re-derive plan claims by running them); the fix round should update a scenario when its ruling changes the designed behaviour.
4. **Ratchet vs guard conflict**: the plugin-root ratchet denied bare `bash scripts/…`, the guard denies `bash "$ROOT/…"`. Recovery: a narrow `rootAnchored` exemption (repo-root `scripts/` operand only, no `..`, cd opens the segment). **Prevention:** ship the verb inside the plugin and drop the exemption (#13435).
5. **CI gates on first push**: credential-path literals in docs, an undeclared suite scope, a `git tag v9` row tripping battery-tag-authorship, a missing env key in the A-1 golden. Recovery: fixed each. **Prevention:** none new; each gate named its fix.
6. **CI mechanics**: a CONFLICTING PR suppressed CI; `gh pr ready` was gated by net-issue-flow; `gh run rerun --job` was refused while the run was in progress. Recovery: merged main, added the override with reasons, used `--failed` after completion. **Prevention:** known; one-off.
7. **Probe harness read PREFIX from a fixed line number**, so every probe returned RS-PREFIX. Recovery: extract by pattern. **Prevention:** one-off; never address a source line by number (cq-cite-content-anchor-not-line-number).
8. **A scratch `rm -rf` inside `bash -c` was blocked** by the harness safety check. Recovery: left the scratch dir for the operator. **Prevention:** remove scratch dirs with a literal path outside `bash -c`.
9. **A static row count sliced a multi-line `for` loop**, and the suite had a pre-existing duplicate row id (`git-remote-update`). Recovery: counted the region up to `judge_row()`; renamed the row. **Prevention:** one-off.
10. **`\u` in Bash tool command text was interpreted.** Recovery: built the backslash with `printf '\x5c'`. **Prevention:** one-off tool quirk.
11. **A review seat's probe wrote `/var/tmp/zz-trav3.txt`** (it deleted and disclosed it). **Prevention:** none beyond the existing report-only conduct line; one-off.

## Tags
category: test-failures
module: review-seat-guard, soleur-sandbox
