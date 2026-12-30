---
title: PQC claim guard delimiter-union scanning, jq-stream duplicate-key checks, and merge-queue env isolation
date: 2026-12-30
category: security-issues
module: pqc-public-claim-guard, cla-archival-anchor, r2-cla-evidence-move
tags: [pqc, guard, jq-stream, merge-queue, redos, delimiter-stripping, r-8]
issue: '#13779'
pr: '#14961'
---

# Learning: PQC claim guard delimiter-union scanning, jq-stream duplicate-key checks, and merge-queue env isolation

## Problem

While hardening Wave 4 PQC archival timestamps (`apps/cla-evidence/scripts/cla-archival-anchor.sh`, `scripts/r2-cla-evidence-move.sh`, `.github/workflows/cla-evidence-timestamp.yml`) and wiring `scripts/pqc-public-claim-guard.test.sh` into CI's always-on `guards-ruleset`, multi-agent review and fix-round testing surfaced five non-obvious failure modes:

1. **Duplicate-key PII smuggling past `jq` object parsing:** Standard `jq 'keys'` collapses duplicate JSON object keys (last-key-wins), so a hand-crafted `chain-anchor.json` carrying a duplicate key or hidden PII field with a colliding key passes a standard `keys == [...]` allowlist check.
2. **Process substitution breaking an R-8 `$!` invariant:** Adding `< <(...)` process substitution inside `scripts/r2-cla-evidence-move.sh` violated its own R-8 static guard (`$!` must remain unset; no background child subshells).
3. **Ambient CI merge-queue env leaking into synthetic repo fixtures:** When `pqc-public-claim-guard.test.sh` ran inside a GitHub Actions `merge_group` run, `CI=true`, `GITHUB_EVENT_NAME=merge_group`, and `MERGE_GROUP_BASE_SHA=<real repo sha>` leaked into the suite's synthetic `git init` fixture repos. Inside the fixture repo, `<real repo sha>` did not exist, causing the synthetic control to fail closed on `merge-base` and red the merge queue.
4. **Delimited comment strippers dropping file tails or hiding claims cross-format:** A single-pass stripper for `{# ... #}` and `{/* ... */}` that stopped on an unclosed opener silently discarded the rest of the file (so a single stray `{#` hid every banned PQC claim below it), and stripping `{# ... #}` unconditionally on `.md`/`.tsx` files let banned copy hide inside template-comment syntax that renders verbatim in non-Nunjucks surfaces.
5. **Word-boundary regex `\b` failing on non-word shell tokens like `:`:** Checking for `|| :` swallow patterns with `(true|:)\b` never matched `:` because `:` is not a `\w` character, leaving `|| :` unguarded until matched with `(?:true\b|:(?=\s|;|$))`.

## Solution

- **Duplicate-key-proof JSON schema validation:** Parse `chain-anchor.json` with `jq -n --stream` to inspect every streamed `[path, value]` pair before object folding, rejecting duplicate top-level keys, nested containers, non-string/non-integer types, and any key outside the closed 9-key allowlist.
- **Process-substitution-free R-8 piping:** Replace `< <(...)` in `r2-cla-evidence-move.sh` with synchronous command capture `a_tsv="$(...)"` fed via here-string `<<<"$a_tsv"`, keeping `$!` unset.
- **Scrub ambient CI env in synthetic fixture harnesses:** Invoke guard CLI subprocesses against synthetic temp git repos through `env -u CI -u GITHUB_EVENT_NAME -u GITHUB_BASE_REF -u MERGE_GROUP_BASE_SHA`, and add an explicit regression test that invokes the suite under live `CI=true GITHUB_EVENT_NAME=merge_group MERGE_GROUP_BASE_SHA=<bogus>`.
- **Append-on-unclosed + union scanning + O(N) indexing:** Preserve the unclosed tail verbatim in `_strip_delimited_linear`, scan the union of unstripped and stripped text (so only genuine HTML/format-native comments are ignored, never cross-format syntax), replace O(N²) `str.find` loops in `_strip_marker_blocks_linear` with a two-pass indexed O(N) scanner, and verify linear scaling via warm-up + scaling ratio `< 3.5` + `500 ms` CPU cap instead of a brittle fixed wall-clock cutoff.
- **Token-class-aware shell regex:** Match `|| :` with `(?:true\b|:(?=\s|;|$))` and pin it with a negative mutation row.

## Key Insight

Guards promoted into `guards-ruleset` execute under both `pull_request` and `merge_group` environments, and security parsers face adversarial inputs (duplicate JSON keys, unclosed comment openers, non-word shell operators) that ordinary happy-path unit tests never hit. Always test synthetic repo fixtures with ambient CI/merge-queue variables populated, validate closed JSON schemas at the stream layer rather than the folded-object layer, and pin every regex/stripper edge case with an explicit failing mutation row.

## Session Errors

1. **`guard-vacuity-floor.test.sh` failed pre-commit (`cla-archival-anchor.test.sh:no-longer-floor-bearing`).** Recovery: committed the new test file before running the floor check (`git ls-files '*.test.sh'` only sees tracked files). **Prevention:** stage/commit new `*.test.sh` files (or verify with `git ls-files`) before running repo-wide tracked-file floor checks.
2. **`pqc-public-claim-guard.test.sh` ReDoS fixed 50 ms wall-clock cutoff flaked under host load (`63ms`, `86ms`) and masked an O(N²) scan in `_strip_marker_blocks_linear` (`ratio=4.04`).** Recovery: replaced with two-pass O(N) indexed stripping (`0.64ms -> 1.04ms`) and warm-up + scaling-ratio `< 3.5` + `500 ms` CPU cap. **Prevention:** test algorithmic linearity with warm-up + N-vs-4N CPU scaling ratios rather than fixed wall-clock millisecond thresholds, which flake under load and miss quadratic loops on small inputs.
3. **`test-affected-kb-consumers.test.sh` failed on 2 rows (`lint-orphan-test-suites` new audit ref; bare `knowledge-base/legal` string in test fixture).** Recovery: added the expected baseline row and replaced bare `mkdir -p .../knowledge-base/legal` with `mkdir -p "$(dirname ".../public-security-claim-ledger.md")"`. **Prevention:** avoid bare `knowledge-base/<dir>` directory literals in `*.test.sh` fixtures when a specific file path can be derived via `dirname`, and run `test-affected-kb-consumers.test.sh` whenever adding a suite referencing KB paths.
4. **`fixture-dir-operand-assert.test.sh` failed on inline helper drift (`"$1"` on the root `/` branch in 3 rewritten scripts).** Recovery: diffed the helper byte-for-byte against `plugins/soleur/test/test-helpers.sh` and synced all three (`71/71 PASS`). **Prevention:** copy canonical guard helpers verbatim from `plugins/soleur/test/test-helpers.sh` instead of retyping them from memory.
5. **`markdown-lint.sh --repo-sweep` flagged `MD032` (missing blank line before list) in `2026-12-29-counsel-review-13779-pqc-wave4.md`.** Recovery: inserted the blank line (`2219 clean`). **Prevention:** run `markdown-lint.sh --repo-sweep` after authoring new KB markdown artifacts.
6. **`review-scan-gate.sh` timed out on `scripts/test-all.sh` during initial panel under high host load (`load=21.38/16`).** Recovery: reran once and verified `unscannable=0` on the fix-round scan gate. **Prevention:** check host load before scan-gate runs and re-run once per the script's `next:` directive when load drops.
7. **Fix-Round 1 catch: `pqc-public-claim-guard.test.sh` leaked ambient `MERGE_GROUP_BASE_SHA` / `GITHUB_EVENT_NAME` into synthetic git fixtures.** Recovery: wrapped fixture subprocesses with `env -u CI -u GITHUB_EVENT_NAME -u GITHUB_BASE_REF -u MERGE_GROUP_BASE_SHA` and added a merge-queue env regression test. **Prevention:** every guard test spawning synthetic git repos must scrub CI/merge-queue env vars via `env -u` and include a test running under simulated `merge_group` env.
8. **Fix-Round 1 catch: `_strip_delimited_linear` dropped file tails on unclosed `{#`/`{/*` and stripped `{# #}` in non-Nunjucks files.** Recovery: appended unclosed tails verbatim and switched to union scanning of unstripped + format-appropriate stripped text with adversarial regression rows. **Prevention:** never silently discard trailing bytes on an unclosed comment delimiter in a denylist scanner; fail toward scanning the tail.
9. **Fix-Round 1 catch: `r2-cla-evidence-move.sh` added `< <(...)` process substitution violating its R-8 `$!` invariant.** Recovery: replaced with `a_tsv="$(...)"` and `<<<"$a_tsv"` and verified R-8 assertions green (`1160/1160 PASS`). **Prevention:** check script-level static invariants (like R-8 no-process-substitution) before introducing bash subshell redirects.
10. **Fix-Round 1 catch: `lint-orphan-test-suites.sh` flagged double coverage `(1 5)` after wiring `pqc-public-claim-guard.test.sh` into `guards-ruleset`.** Recovery: registered the intentional dual coverage in `DOUBLE_COVERED_ACK`. **Prevention:** whenever adding an existing `test-scripts` suite to `guards-ruleset`, update `DOUBLE_COVERED_ACK` and run `lint-orphan-test-suites.sh` in the same commit.
11. **Fix-Round 1 catch: `cla-archival-anchor.test.sh` regex `(true|:)\b` failed to match `|| :` because `:` is a non-word character.** Recovery: changed to `(?:true\b|:(?=\s|;|$))` with a dedicated mutation test row. **Prevention:** never attach `\b` to punctuation/operator tokens in regexes; pair every regex assertion with a mutation test that proves the exact failing token trips it.
12. **Stray untracked file `24` in worktree root from a shell redirection typo.** Recovery: removed with `rm -f -- ./24`. **Prevention:** run `git status --short` after shell experiments before staging or moving phases.

## Tags
category: security-issues
module: pqc-public-claim-guard, cla-archival-anchor, r2-cla-evidence-move
