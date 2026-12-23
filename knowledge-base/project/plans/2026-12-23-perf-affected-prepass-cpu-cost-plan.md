---
title: "perf(test-all): cut the CPU cost of the affected-suite selection pre-pass with byte-identical selection"
type: perf
date: 2026-12-23
slug: perf-affected-prepass-cpu-cost
branch: feat-one-shot-13221-faster-suite-selection
issue: 13221
closes: 13221
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# perf(test-all): cut the CPU cost of the affected-suite selection pre-pass

Spec lacks valid `lane:` (no spec.md on this branch), so it defaulted to cross-domain (TR2 fail-closed).

## Overview

`scripts/test-all.sh --print-selection` works out which files can affect each registered suite. The walk is pure bash. With cold
caches it burns minutes of CPU, and the caches are always cold inside the pre-push ratchet lane, which uses a fresh worktree each run.

This plan makes the walk itself cheaper and leaves every selection row byte-identical. It removes three places where the work grows with
the square of the input, plus two constant costs. It adds no new cache. It also fixes a bug in the existing cache that sits in the
lines being rewritten.

**Decision: (a), a cheaper derive only.** The shared cache tier (b) is dropped (ruling D1):

- Any edit to `scripts/lib/test-affected-paths.sh` flushes every record, and most PRs that add a suite edit that file.
- It reverses ADR-242 decision 21.
- It would copy records with the bug below into every worktree.

**Not claimed:** no log shows that the lane caused the machine restarts. The measured problem is CPU, not memory (60 MB peak).

## Research Insights

### Premise validation

- #13221 is open and has no merged fix. #14170 is open. #14437 is closed; it added the shared selection cache, which helps only when the
  same merged tree is selected twice. PR #14605 is this branch's own draft.
- The ADR corpus: ADR-242 decision 16 makes the bench the contract for pre-pass changes. Decision 21 makes the derive cache per-worktree.
- #13221's lane 1 (skip tokens that contain `$(`) does not hold: `$(dirname …)` and `$(cd …)` tokens carry real edges.
- **One finding in the brief does not hold.** It says the growing record strings are not the main cost, because a run with the cache off was
  also slow. That run shows the walk is slow as well. It does not show that recording is cheap. Measured directly, recording is one of the
  two largest costs, and it is on in the lane.

### Where the time goes

CPU time was read from `/proc/self/schedstat`, capped at one core, with no tracing. The host ran at 1.2 to 1.7 GHz of 5 GHz under load 20 to 68, so
absolute figures are inflated, and the same code varied by up to 2x between runs.

| Hot spot | Evidence, untraced | Grows with |
|---|---|---|
| Probe recording: `_affected_probe` and the memo replay search `_ADC_REC_PSET`, a string that grows with every probe | One real record's 3,673 probes through the committed function: 0.48 s with recording off, 20.0 s with it on. The largest record has 8,568 probes. | probes², per registration |
| Variable scan in `_affected_resolve_vars` | About 9.5M possible steps over 94,831 assignment lines. On the file sample, 3.4 s fell to 0.8 s with an index. | variables × tokens, per file |
| Memo scan of `_FE_FILES` in `_affected_file_edges` | 6,193 lookups in a list that reaches 2,022 files, at about 15 µs per step. The brief's 45 s trace covered only 56 registrations, so it could not show this. | files² |
| Regex compile on every token | About 225 µs per `[[ =~ ]]` in a UTF-8 locale, 40 µs in the C locale | constant |
| `sed` fork in `_affected_normpath` | 400 fuzz inputs through the committed function: about 6 CPU-s in forks | constant |

Eight registrations took 888 s of the committed run's 1,691 s wall. They are the ones with the largest recorded probe sets:
`scripts/pre-push-ratchet-lane`, `scripts/ci-parked-hold`, `ship-battery-owed`, `scratch-residue`, `ready-ratchet-lane-fence`, `ci-kb-archive-gate`,
`argv-bearer-sweep` and `infra-credentials-loader`.

### What the scratch prototype showed

- **Cost.** The committed walk was killed by its deadline after 1,266 CPU-s with 639 of 891 registrations done. The prototype covered the
  same registrations in about 309 CPU-s. The two were not interleaved, the prototype figure leaves out the per-record store forks, and that
  variant also carried the assignment parser that is now ruled out.
- **With and without the parser.** Two interleaved pairs on one registration could not separate the variants (20.7 and 10.5 CPU-s without it,
  19.6 and 20.3 with it). That is why the parser stays out unless the target is missed.
- **Identity on bash 5.3.** All 639 rows that could be compared (class and ordered edges) match the records the committed derive wrote for the
  same tree.
- **Identity on bash 3.2.57** (`bash:3.2` container with GNU grep and sed): 25 files, identical edge lists.
- The diff is in `knowledge-base/project/specs/feat-one-shot-13221-faster-suite-selection/prototype-diff.md`, with a list of what it still lacks.

### The cache bug

When file A in a record has already probed a missing path, and file B probes the same path, B's saved probe slice leaves it out. A second
suite that reaches only B then stores a record without that probe. If the missing file is created later, that suite's cached, narrower
selection is still served. Reproduced with two one-line files: the second record holds `f 0 b.sh` and lacks `e 1 lib/missing.sh`.

### Property list

1. A cold selection pass costs at least 3x less CPU than today.
2. Every selection row is byte-identical, on bash 5 and on bash 3.2.
3. A cached record lists every input its result depended on.
4. A later edit that brings back the quadratic growth fails a test.

### Cut list

- Shared cache tier → property 1 → covered by the cheaper derive, which also works when the cache is flushed.
- Associative arrays behind a version guard → property 1 → covered by scalar index variables, which run on 3.2 and 5 through one code path.
- A CI job for the bench → property 2 → covered by the differential in Phase 4 and the suites CI already runs.

### Constraints found in the code

- Suites extract the derive from column-0 `_AC_CLASS=""` to the end of `_affected_derive`. New helpers must sit inside that span and be named
  `_affected_*` (census row T10 and the cache's code hash depend on it). Nothing new may go between `_affected_in_list` and the end of
  `_affected_add_edge`, which `scripts/test-all-affected.test.sh` extracts separately.
- Mutation arms pin exact source lines. In the functions edited here these are the `2[>](/dev/null|&1)` group in `_affected_edge_token` and
  `_inv_words=`. Neither may change.
- The R2, R3 and R3e rows set `_vn` and `_vv` directly and have no index. They must pass unedited.
- `_adc_init` hashes the derive code from the repo root, not from the runner being run. Two runners in one worktree therefore share cache keys, and
  the second can replay the first one's records. An identity check done that way proves nothing.
- `scripts/test-all.sh` is on the CI oracle surface, so the PR needs the admin review that `oracle-review-required` checks.
- A diff that edits the runner turns a local `--affected` run into the full battery (`_aff_fallback="runner-changed"`). Do not run it locally on this branch.

### Relevant learnings

- `2026-10-01-the-pre-pass-cost-was-first-touch-attribution-…`: attribute cost by unit of work, and re-time after every change.
- `test-failures/2026-10-09-a-memo-that-replays-output-but-not-recorded-inputs-…`: the earlier half of the cache bug.
- `2026-12-16-affected-derive-tab-token-cache-poisoning-…`: a bad token can silently stop caching, so check the hit count too.
- `test-failures/2026-12-21-selection-cache-seed-flag-drift-…`: guard array lengths under `set -u`.

### Tooling notes

The repo matches the `soleur:typescript-node` and `soleur:nextjs-react` signatures, but this diff has no TypeScript. No external research and no
community-registry search were done: the subject is private bash functions.

## Research Reconciliation: brief vs. codebase

| Claim | Reality | Plan response |
|---|---|---|
| Growing record strings are not the main cost | 0.48 s against 20.0 s for one real record | Recording is lever 1 |
| CPU time is a fair measure on a loaded host | Better than wall time, but the same code varied by up to 2x with frequency and contention | Targets are ratios, never absolute seconds |
| Associative arrays behind a guard, old path as fallback | Scalar index variables do the same job on 3.2 | One code path, no guard |
| Any runner edit flushes the derive cache | Only edits inside the derive span or to the three libs do | No cache schema bump needed |

## Acceptance target

Two ratios bind. Absolute CPU-seconds do not (ruling D3).

1. **CI:** in the `test-scripts` job that runs `scripts/test-affected-kb-consumers`, `select+enum / tail` is at most **2.2** on the PR head.
   - `select+enum` runs from the log line `--- scripts/test-affected-kb-consumers ---` to `== test-affected-kb-consumers: dropped-consumer ratchet ==`. It is one cold
     pass plus the 1 s enumerate.
   - `tail` runs from there to `[ok] scripts/test-affected-kb-consumers`. This change does not touch that code, so it cancels runner speed.
   - On main it is 281.3 s / 39.0 s = 7.2 at this branch's base (run 51379084922, read from the log). Seven main runs range from 5.5 to 7.3.
2. **Local:** base CPU / head CPU is at least **3.0** over the same registrations, cold, recording on, key and store forks included. Sum over
   alternating slices, because one slice can be off by 2x.

**Why this is reachable.** Rough shares of the committed run's 1,266 CPU-s:

| Part | Committed (s) | After (s) |
|---|---|---|
| Probe recording | about 400 | about 5 |
| Memo scan | about 50 | about 2 |
| Scan of each file's text | about 700 | about 300 |
| Edge replay, key and store forks | about 100 | about 100 |
| Total | about 1,250 | about 410 |

That is about 3x, with little margin locally. If either ratio is missed, add the assignment-line parser from the prototype (Phase 3, step 6)
before anything else.

**Confirming each hot spot untraced.** Before each lever, read `/proc/self/schedstat` around the function in a harness that sources the extracted
derive span, and run committed and new code alternately on the same input. Do not use `bash -x` timings: tracing inflates cheap lines.

## User-Brand Impact

- **If this lands broken, the user experiences:** a contributor's local gate or ratchet lane skips a suite it should have run, so a defect is
  caught later, by CI's full run.
- **If this leaks, the user's data is exposed via:** no route. The code reads repository files and writes a private cache inside the worktree.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** `none`, because CI runs the full battery whatever the local selection says.

## Observability

```yaml
liveness_signal:
  what: "AFFECTED_DERIVE_CACHE state=/hits=/misses=/derived= line on stderr at the end of every selection walk (existing, unchanged)"
  cadence: "per selection run"
  alert_target: "the person or agent running the gate; CI log of test-affected-kb-consumers"
  configured_in: "scripts/test-all.sh, the walk's cache telemetry line"
error_reporting:
  destination: "stderr of the run; cache degradation prints one [affected-cache] note per process"
  fail_loud: "AFFECTED_UNRESOLVED on stdout with exit 4, or fallback=enumerate-unavailable"
failure_modes:
  - mode: "a record is refused at store time (malformed probe entry or awk failure)"
    detection: "misses stays above 0 on a warm rerun"
    alert_route: "scripts/test-affected-derive-cache fails in CI"
  - mode: "the walk becomes slow again"
    detection: "the work-count rows in scripts/test-affected-derive.test.sh"
    alert_route: "required CI test check on the pull request"
logs:
  where: "stderr of the run; CI job log"
  retention: "GitHub Actions log retention"
discoverability_test:
  command: grep -cF 'AFFECTED_DERIVE_CACHE\tstate=%s' scripts/test-all.sh
  expected_output: "1"
```

## Files to Edit

- `scripts/test-all.sh`: `_affected_probe`, `_affected_normpath`, `_affected_edge_token`, `_affected_resolve_vars`, `_affected_file_edges`, `_affected_file_edges_uncached`,
  and one new helper, `_affected_memo_key`. All inside the derive span.
- `scripts/lib/test-affected-derive-cache.sh`: `_adc_store` (dedupe and shape check), `_affected_classify_cached` and the slot declarations (drop
  `_ADC_REC_PSET`). Revert the uncommitted prototype first.
- `scripts/test-affected-derive.test.sh`: normpath oracle rows, index safety rows, work-count rows.
- `scripts/test-affected-derive-cache.test.sh`: two rows for the under-recorded slice, one for the store's shape check.
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`: amendment.
- `knowledge-base/project/specs/feat-one-shot-13221-faster-suite-selection/measurements.md` (created in Phase 4): run identifiers, counts and hashes.

Not edited: `scripts/lib/test-affected-paths.sh` (both open PRs touch it, and an edit flushes every record), `scripts/affected-prepass-bench.sh`,
`scripts/suite-durations.tsv` (its generator owns it) and `scripts/pre-push-ratchet-lane.sh`.

## Open Code-Review Overlap

None. Two open code-review issues mention nearby files. #14072 covers workflow-consumer selector residuals and #7942 covers mutation batteries
that no gate runs. Neither touches the derive.

## Implementation Phases

**Local load rules for every phase.** One capped command at a time:
`systemd-run --user --scope -q -p MemoryMax=1500M -p CPUQuota=100% -p MemorySwapMax=0 timeout … `. About a minute each in the foreground. The two stream passes in
Phase 4 are the exception and run as capped background units, one after the other. Never start the ratchet lane, the full battery, an
`--affected` run or the full bench. Never stop a process you did not start.

### Phase 1: failing tests first

1. Revert `scripts/lib/test-affected-derive-cache.sh` to `HEAD` (the patch stays in `.soleur/prof/prototype-shared-tier.patch`).
2. In `scripts/test-affected-derive-cache.test.sh`, next to T13:
   - **T13b:** suite 1 reaches A then B, and both name one missing path. Suite 2 reaches only B. Create the path. Suite 2 must re-derive and gain the edge.
     This fails today.
   - **T13c:** a file whose extraction meets a tab operand is replayed for a second suite. The second suite must not store a record. The CTO found this
     route by reading the code. If the row passes on today's code, record that and keep it as a guard.
   - **T13d:** a probe entry that does not have exactly three fields makes `_adc_store` write no record.
3. In `scripts/test-affected-derive.test.sh`:
   - **Work count:** count `bash -x` trace lines for one file with N and 2N variables, and for a walk over N and 2N memo files. Growth must be at most 2.5x. The
     fixture must make every lookup hit late in the list, or the committed code passes too. This fails today.
   - **Recording:** assert that no code line of the runner's derive span or the cache lib assigns or reads `_ADC_REC_PSET`. This fails today.
   - **Normpath oracle:** keep the old `sed` body in the test and compare over a table: `../../x`, `//../x`, `a/././b`, `a/b/..`, `a//../b`, a non-ASCII path, and
     segments that contain `*`, `[`, `&` and `\`.
   - **Index safety:** an inherited `_vx_NAME` or `_fx_KEY` environment variable holding a wrong, huge or non-numeric value changes no edge and does not abort
     under `set -euo pipefail`. Two paths with one mangled key (`a-b.sh` and `a_b.sh`) keep their own edges. A name defined twice resolves to its first
     value. A non-ASCII name falls back to the scan.

### Phase 2: the three quadratic costs (one commit each)

Start from `prototype-diff.md`. Re-time after each commit.

1. **Recording.** `_affected_probe` appends every probe. The memo replay appends the saved slice as one element. `_adc_store` pipes everything through one
   `LC_ALL=C awk -F'\t'`, which refuses the record unless every line has exactly three fields and prints the first line for each kind and path.
   An awk failure refuses the store. This replaces both per-probe loops there. Remove `_ADC_REC_PSET`.
   - A slice is now everything the extraction probed, which fixes the bug.
   - An extraction that sets `_ADC_REC_BAD` marks its memo entry `_FE_RECTRACKED=0`.
2. **Memo index.** `_affected_memo_key` turns a path into an identifier under `LC_ALL=C`. `printf -v` stores the array index under it. A lookup counts only if the
   slot is all digits, in range, and names the same path. A mismatch falls back to the linear scan.
3. **Variable index.** While `_affected_file_edges_uncached` fills `_vn`, it also sets a function-local `_vx_<name>` to the first index for that name.
   `_affected_resolve_vars` checks the slot the same way (digits, range, `_vn[idx]` equals the name). An empty slot means "no such variable" only when the indexed
   count equals `${#_vn[@]}`. Otherwise it scans.

### Phase 3: the two constant costs (one commit each)

4. **Normpath without a fork.** Pure bash for ASCII input. The committed `sed` stays for anything else.
5. **Prefilters in `_affected_edge_token`.** Put a plain string test in front of an existing pattern, only where the tested literal must be present for the
   pattern to match: `$(dirname "$`, `" || `, `$(cd`, `$`, and "no slash and a dot" before the dotted-module regex. No pattern is changed or removed.
6. **Only if a target is missed:** the assignment-line parser from the prototype. It replaces two regexes with a second parser, so it needs its own
   line-by-line comparison against those regexes over every assignment line in the tree, including the 221 files with non-ASCII ones.

### Phase 4: prove identity without the full local bench

Ruling D5. Write run ids, counts and hashes to `measurements.md`. **One unexplained difference stops the work, and the full bench then runs before merge.**

1. **Per file, bash 5.** Committed functions against new ones over every file the walk reaches (about 2,020) on the same tree, in resumable
   one-minute slices.
   - Compare the ordered edge list, and the deduplicated `(kind, rc, path)` probe set starting from empty state. Both must be equal.
   - Run all files in the host's UTF-8 locale and a sample under `LC_ALL=C`.
   - A path that is normalised wrongly but does not exist changes no edge. It does corrupt the cache record, which is why probes are compared.
2. **Per registration.** Class and ordered edges equal. Head's probes may only be a superset, and each extra must come from a replayed slice.
3. **Whole stream.** One base pass and one head pass of `--print-selection --paths=README.md`, compared with `scripts/affected-prepass-bench.sh --compare-only`, which runs
   no pass itself.
   - Use two separate worktrees of the merge-base tree. Head differs only in the runner and the cache lib.
   - Set `SOLEUR_SELECTION_CACHE=0` on both, and raise `SOLEUR_ENUM_DEADLINE_S` (the default killed the planning run).
   - Head must report `hits=0`. Base may resume from its own worktree's records.
   - The two trees differ in the text of the two edited files. Any row that differs must be explained by a path named in that text and nothing else.
   - This is the only step that runs the new code under the runner's own `set -euo pipefail`.
4. **bash 3.2.57.** Same per-file comparison in the `bash:3.2` container with GNU grep, sed and coreutils, `--cpus=1`, repository mounted read-only.
   - Cover every file with a `/..` path (1,044), a non-ASCII assignment line (221) or more than 100 assignments (261). The groups overlap.
   - Add 40 registrations through `_affected_classify_cached`, cold and then warm.
   - The container cannot `source <(…)`. Extract the span to a file first.
5. **Local ratio.** Alternate the base and head slices of steps 1 and 3 and sum each side. Record peak memory for both.

**Where the full bench belongs.** It stays an operator-run tool with no CI job. It is still the contract for changes that are meant to alter selection
(`--leaf-files` mode) and for changes with no function-level oracle.

### Phase 5: record the decision and ship

1. Amend ADR-242 (see below).
2. Run `scripts/test-affected-derive.test.sh` and `scripts/test-affected-derive-cache.test.sh` directly, capped. CI measures them at 4.4 s and 1.4 s. Everything else
   runs in CI on the pushed head.
3. Read the CI ratio from the PR's own run at one test job at a time. #14581 changes that setting, so compare only runs with the same one.
4. Put both ratios, the run id and the identity counts in the PR body.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-242 with a dated section (#13221):

- **Decision 16:** a pre-pass change that keeps selection identical may be certified by the function-level differential, one compared stream pair and the
  bash 3.2 differential. The full bench stays the contract for the two cases named in Phase 4. Record two traps: runners started in one worktree
  share cache keys, and the bench's median mixes warm repeats with its one cold run.
- **Decision 21:** the per-worktree cache stands. The shared tier was considered again and rejected, with the reasons in the Overview. Recording is append-only and
  deduplicated at store time, and a memo slice carries every probe its extraction made.

### C4 views

No C4 change. The change stays inside a local developer script. It adds no external person, no vendor, no data store and no access path. `model.c4`,
`views.c4` and `spec.c4` have no element for the test runner, the ratchet lane or the selection cache (searched by those names). The model's
embedded counts do not move, because no workflow, monitor or skill is added. `plugins/soleur/test/c4-count-parity.test.sh` passes, 13 of 13.

### Sequencing

The amendment ships in this PR.

## Guard Contract

### Guard 1: lookup and recording work grows linearly

**Property.** Doubling the variables in a file, the files in a walk, or the probes in a record at most about doubles the work done on them. The edge and read
sets (`_AC_ESET`, `_ADC_REC_RSET`) are outside this property: they stay small and are not changed (ruling D2).

**Assembly.** Every loop or string search in the derive span whose length depends on an accumulator that grows during the walk: the variable map, the
file memo and the recorded probe list. The entry points are the two lookup functions and the one probe function. The span is extracted by content
anchor, so a helper added inside it is covered.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Make the variable lookup always take the linear scan | RED: variable work count |
| 2 | Make the memo lookup always take the linear scan | RED: memo work count |
| 3 | Bring back a growing dedupe string in the probe function only | RED: recording row |
| 4 | Keep the probe function clean and bring the string back in the memo replay, the second member | RED: recording row |
| 5 | Point the extraction at an anchor that matches nothing | RED: the suite's extraction floor, not "0 checked" |

**Harness rows.** Shrinking the 2N fixture to N must turn the suite RED (the row asserts both sizes and a minimum trace count). Must pass: a file with no
variables, and a walk with one memo file.

**Anchor.** The growth limit and the fixture sizes sit in the suite, so one diff could weaken both. The CI ratio in the acceptance criteria comes from the job
log of a suite this PR does not edit.

### Guard 2: a stored record lists every input

**Property.** A record is stored only if it contains every probe made while its result was computed, whether made directly or replayed from the memo.

**Assembly.** The one probe function writes entries, the memo stores and replays slices, and the store writes the file. Every record passes through the store.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Save only the probes not seen earlier in the record | RED: T13b |
| 2 | Mark a poisoned extraction as tracked | RED: T13c |
| 3 | Drop the three-field check in the store | RED: T13d |
| 4 | Ignore the awk exit status in the store | RED: T13d |
| 5 | Take the slice's start position after the extraction instead of before it (reorder) | RED: T13 and T13b |

**Harness rows.** Removing the step that creates the missing file must turn T13b RED, because it asserts a re-derive. Must pass: a record with no probe
misses still gives a warm hit.

**Anchor.** T13 and the census row T10 predate this change and stay unedited.

### Guard 3: the fork-free normaliser equals the `sed` it replaces

**Property.** For every input, `_affected_normpath` returns what the committed `sed` chain returned.

**Assembly.** The single normaliser function. Both call sites in `_affected_edge_token` go through it.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Skip the empty-segment case (`//../x`) | RED: oracle table |
| 2 | Treat `..` as not removable (`../../x`) | RED: oracle table |
| 3 | Leave out the trailing `/..` step | RED: oracle table |
| 4 | Drop the quotes around the removed segment, so `*` or `[` acts as a pattern | RED: oracle table |
| 5 | Send non-ASCII input through the bash branch and break it there, a second branch after a correct first | RED: the non-ASCII row, which also asserts that the branch taken was `sed` |

**Harness rows.** Replacing the oracle body with a call to the function under test must turn the suite RED (the row asserts that the two bodies differ).
Must pass: `a/b/c.sh`, which neither implementation changes.

**Anchor.** The oracle is a copy of the committed `sed` line, and Phase 4 step 1 compares against the merge base itself.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Make the affected-suite selection pre-pass (`scripts/test-all.sh --print-selection`) much cheaper in CPU time" [brief] | Phases 2 and 3 | mapped |
| 2 | "Selection output must be byte-identical before and after" [brief] | Phase 4, Guard 3 | mapped |
| 3 | "Runner code stays bash 3.2-safe" [brief] | Phase 2 (one code path), Phase 4 step 4 | mapped |
| 4 | "Check extraction before moving code." [brief] | Constraints found in the code | mapped |
| 5 | "Do not drop, skip or weaken any test or gate to save time." [brief] | Phase 1 adds rows, existing rows stay unedited | mapped |
| 6 | "Prefer the smallest change that meets the target." [brief] | Decision (a), Cut list | mapped |
| 7 | "Memoize the variable-resolution loop across tokens" [issue #13221] | Phase 2 step 3 | mapped |
| 8 | "Bound the enumeration by indexing once per suite file instead of per token." [issue #13221] | Phase 2 steps 2 and 3 | mapped |
| 9 | "Skip tokens that cannot be paths before the variable-resolution loop" [issue #13221] | — | descoped — justification: tokens containing `$(` carry real `$(dirname …)` and `$(cd …)` edges, so skipping them narrows selection |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/test-all.sh` derive edits | asks 1, 7 and 8 | asked |
| `scripts/lib/test-affected-derive-cache.sh` store edit | ask 1 | asked |
| Under-recorded slice fix (T13b, T13c, T13d) | — | inferred — justification: the recording change rewrites these exact lines, and leaving the bug would keep a route to stale, narrower selection |
| Tests in the two derive suites | ask 5 | asked |
| Work-count rows | — | inferred — justification: without them a later edit can bring back the quadratic scan unnoticed, as #13221 did |
| ADR-242 amendment | — | inferred — justification: decision 16 names the full bench as the contract, and this PR proves identity another way |
| `measurements.md` | "Selection output must be byte-identical before and after" | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 6 | Estimated changed lines: 450
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (CI cost).** On the PR head, `select+enum / tail` for `scripts/test-affected-kb-consumers` is at most 2.2. The PR body quotes both times and the run id.
- [ ] **AC2 (local cost).** Summed base CPU / head CPU over alternating slices of the same registrations is at least 3.0, cold, recording on.
- [ ] **AC3 (identity, bash 5).** Zero differences in ordered edges and in probe sets over every file the walk reaches, and `affected-prepass-bench.sh --compare-only` exits 0
      on the stream pair with head `hits=0`. Any difference caused by the two edited files' own text is listed path by path.
- [ ] **AC4 (identity, bash 3.2.57).** Zero differences over the file groups in Phase 4 step 4, and over 40 registrations cold and warm.
- [ ] **AC5 (cache bug).** T13b fails on the merge base and passes on the head. T13c and T13d pass on the head.
- [ ] **AC6 (no regrowth).** The work-count and recording rows fail on the merge base and pass on the head. Each mutation in the Guard Contract was applied once
      and turned its row RED.
- [ ] **AC7 (nothing weakened).** No existing row in the two derive suites, `scripts/test-all-affected.test.sh` or `scripts/test-affected-kb-consumers.test.sh` is edited or removed.
- [ ] **AC8 (memory).** Head's peak memory for one pass is recorded next to base's and stays under 150 MB (base: 60 MB).
- [ ] **AC9 (overlap).** The PR diff does not touch `scripts/lib/test-affected-paths.sh`.
- [ ] **AC10 (issue link).** `Closes #13221` only if AC1, AC3 and AC4 hold and `select+enum` is at most 135 s. If the ratio holds and the seconds do not, use
      `Ref #13221` and leave the issue open. `Ref #14170` in either case.

## What stays with #14170

- The `test-affected-kb-consumers` member's 900 s bound, whether it is refitted or justified.
- The timeout teardown that deletes the suite's scratch tree while the suite is still running.

This PR makes the timeout less likely by making the pass cheaper. It does not change the bound or the teardown, and must not claim to.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on every technical fork (`decision-challenges.md`, D1 to D8). The risks it raised are carried into Phase 2 and the table below.

No other domain is affected. This is a local developer tool with no UI, no regulated data, no new infrastructure and no new data store.

## Risks

| Risk | Mitigation |
|---|---|
| A wrong index slot is trusted, for example one inherited from the environment | Every slot is checked for shape, range and name. Anything else falls back to the scan. |
| "No slot" is read as "no variable" when the index is incomplete | Valid only when the indexed count equals the array length |
| A replayed slice contains newlines, which the current store check refuses, so nothing would be cached | The shape check moves into the store's awk and the old loop goes. A warm rerun must show hits. |
| Append-only recording holds more entries (18,000 instead of 8,500 at the largest) | Strings are freed per registration. AC8 bounds the peak. |
| The local ratio lands under 3.0 | Phase 3 step 6 is the named fallback, with its own proof |
| #14592 or #14581 merges first | Their hunks in `scripts/test-all.sh` are thousands of lines away from the derive span. Merge main and rerun Phase 4 steps 1 and 3 if the span changed. |

## Test Scenarios

1. Given two suites that share a helper and a missing path, when the path is created, then both re-derive (T13b).
2. Given a poisoned environment variable named like an index slot, when a file is scanned, then its edges do not change.
3. Given a file with 2N variables, when it is scanned, then the trace is at most 2.5 times that of N.
4. Given a warm cache after the change, when the walk reruns, then it reports `misses=0`.
5. Given bash 3.2.57, when the same files are scanned by the old and the new code, then the edge lists match.
