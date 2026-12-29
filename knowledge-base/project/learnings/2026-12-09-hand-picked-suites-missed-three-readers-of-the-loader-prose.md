---
title: Hand-picked suites missed three readers of the loader's prose
date: 2026-12-09
category: test-failures
module: .github/actions/infra-credentials
tags: [ci, affected-tests, loader, review-fix-round, prose-as-input]
issues: [13626, 13623, 13788, 13837, 13832]
---

# Learning: hand-picked suites missed three readers of the loader's prose

## Problem

PR #13788 reworded operator-facing messages and comments in `.github/actions/infra-credentials/action.yml`
and in two test files. Locally, the suites run were the ones I selected by name (loader test, census,
doppler-read, the two rotate-workflow suites). CI then reddened three suites outside that set, each of
which reads the loader's or a test's TEXT as input:

- `inngest-host-replace-preflight.test.sh` flagged `VIOL:step-order`: its `RUN_RE` matched the words
  "terraform plan" inside a refusal message, not a `run:` step.
- `git-data-wipe-access.test.sh` reported "mutation did not apply": its mutant anchor (the mask loop)
  now occurred twice, because the new R2 arm carries the same loop.
- `trio-baseline-census` T1 counted a test label "call doppler (" as a Doppler read shape.

All three ARE mapped to the loader in `scripts/lib/test-affected-paths.sh`. The miss was the selection
method, not the map.

## Solution

Reworded the message ("runs Terraform (plan, apply, destroy, import or refresh)"), re-anchored the
mutant on the narrow arm's comment plus the loop (unique), and reworded the label ("DOES invoke the
Doppler stub"). Ran the affected set through `scripts/test-all.sh --affected`, then relied on CI.

## Key Insight

When a file's prose is someone else's input (a regex over messages, a mutant anchor, a census of
read shapes), a by-name suite selection cannot know it. Use the affected runner, which reads the edge
map, before pushing a change to a shared action's message text; a hand list is a claim about who reads
the file, and the map already records the answer.

Second shape, same PR: both review fix rounds reintroduced the class they fixed (status codes matched
on bare digits so `x509` read as a 5xx; `description:` skipped at any depth rather than at schema
positions). The review skill's "a fix commit is the least-audited surface" rule caught both in the next
round; residual P3s are #13837.

## Session Errors

1. **plan-sharp-edges.md over the read limit (plan phase)** — Recovery: read the relevant entries only. **Prevention:** grep the catalogue for the topic before reading it whole.
2. **CTO briefed on a wrong premise ("new GitHub environment impossible")** — Recovery: corrected before the ruling. **Prevention:** verify a capability claim with one API call before putting it in a ruling brief (`hr-verify-repo-capability-claim-before-assert`).
3. **`gh issue create` blocked by hook (body file as a variable), twice** — Recovery: literal path plus a `meta/machinery` label. **Prevention:** already hook-enforced; write the body to a literal scratchpad path first.
4. **guard-vacuity-floor 18 vs ratchet 17** — Recovery: reshaped the doppler-read floor. **Prevention:** covered by the work skill's whole-repo ratchet rule; run `guard-vacuity-floor.test.sh` after adding any floor.
5. **shell-trace deep-nest failed under PyYAML 6.0.4** — Recovery: pinned 6.0.3 locally. **Prevention:** one-off environment drift; none.
6. **trio-baseline T1 read a test label as a read shape** — Recovery: reworded the label. **Prevention:** run `test-all.sh --affected`, not a hand-picked list (this learning).
7. **CI inngest-host-replace-preflight `VIOL:step-order` from message text** — Recovery: reworded. **Prevention:** same as 6.
8. **CI git-data-wipe-access mutant anchor duplicated** — Recovery: re-anchored uniquely. **Prevention:** same as 6; when duplicating a code block, grep mutant anchors for it.
9. **Fix-round trailer recorded coverage `unknown`** — Recovery: re-emitted with `--agents-ran 14 --agents-expected 14`. **Prevention:** pass the counts explicitly on every trailer emit.
10. **Hook blocked `rm` with a glob** — Recovery: literal paths. **Prevention:** already hook-enforced.
11. **CodeQL `Analyze (go)` failed** — Recovery: confirmed not required and no Go files in the diff. **Prevention:** none (default setup, non-required).
12. **Fix rounds reintroduced the classes they fixed** — Recovery: caught by the next round. **Prevention:** covered by the review skill's fix-commit rule; grade each fix commit for its own class first.
13. **Two more readers failed on the ready CI run: the P1b ratchet `fixture-relative-assert.test.sh` and `.claude/hooks/grep-q-pipe-guard.test.sh`** (the guard: a `producer | grep -qF` in the census, and two new producer triples from the `doppler-read.sh` jq pipe, pinned as PJ_TRIPLES 441). The ratchet — two new test writes (`: > "$INHERIT_LOG"` inside `p_r2i_13`, and the `u-standin` stub write in `key-rotate-workflow.test.sh`) sat under a mktemp root the scanner could not prove absolute; the draft CI run never ran that shard. Recovery: an `assert_fixture_dir` guard at each site, so both files match the baseline again (no baseline edit); the census pipe became `grep -qF P < <(producer)`. **Prevention:** same as 6; any new file write in a test suite needs `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative <file>` to report no new site before push.

## Tags
category: test-failures
module: infra-credentials loader
