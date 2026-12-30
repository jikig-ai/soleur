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

## Enhancement Summary

**Deepened on:** 2026-12-24. **Reviewers:** simplicity, architecture, test design, performance, a consistency audit, and two CTO rounds. No more than four agents ran at a
time, because of the operator's load limit, so the skill's "run every agent" step was not followed.

What changed:

1. The cost gates were re-derived. The first lever set would probably have missed the CI limit, so three small levers were added.
2. The local ratio is now one full walk per side. The sampled estimate was biased low.
3. The stream comparison uses two trees with identical text, so no difference has to be explained away.
4. A poisoned extraction is remembered inside the memo slice. The first design could have missed a second poisoned file.
5. The prototype's `${!name}` reads would have failed a CI lint. The plan says what to use instead.
6. The bash 3.2 route was tried for real: the new constructs and both existing suites run on 3.2.57.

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

**Not claimed:** no log shows that the lane caused the machine restarts. The measured problem is CPU, not memory (about 60 to 120 MB peak for one pass, file cache included).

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
| Variable scan in `_affected_resolve_vars` | About 9.5M possible steps over 94,831 assignment lines. On the file sample, 3.4 s fell to 0.8 to 1.1 s with an index (separate runs, not interleaved). | variables × tokens, per file |
| Memo scan of `_FE_FILES` in `_affected_file_edges` | 6,193 lookups in a list that reaches 2,022 files, at about 15 µs per step. The brief's 45 s trace covered only 56 registrations, so it could not show this. | files² |
| Regex compile on every token | About 225 µs per `[[ =~ ]]` in a UTF-8 locale, 40 µs in the C locale | constant |
| `sed` fork in `_affected_normpath` | 400 fuzz inputs through the committed function: about 6 CPU-s in forks | constant |

Eight registrations took 888 s of the committed run's 1,691 s wall. The four largest recorded probe sets are among them:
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
- The prototype diff was kept beside this plan until Phase 2 replaced it. It is in the branch history as `prototype-diff.md`.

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
- Mutation arms pin exact source lines. In the functions edited here these are the `2[>](/dev/null|&1)` group and the line
  `    if [[ "$_cdt" != *'$'* ]]; then` (exact indentation) in `_affected_edge_token`, and `_inv_words=`. None may change.
- The R2, R3, R3c, R3d and R3e rows set `_vn` and `_vv` directly and have no index. They must pass unedited.
- **No `${!name}` anywhere in the runner.** That form puts `scripts/test-all.sh` in scope of `scripts/lint-shell-trace-credential-refusal.py`, which CI runs on
  changed files and which the runner would then fail. The prototype uses it at every slot read, so do not copy those lines.
- `_adc_init` hashes the derive code from the repo root, not from the runner being run. Two runners in one worktree therefore share cache keys, and
  the second can replay the first one's records. An identity check done that way proves nothing.
- `scripts/test-all.sh` is on the CI oracle surface, so the PR needs the admin review that `oracle-review-required` checks.
- **No `${big//pattern/}` on long strings in new code.** It is quadratic: 20 ms for 200 hashes on bash 5, and more than 60 s for a 20 KB string on 3.2.
- An `always_on` registration makes no probe at all (103 of the 639 stored records). An empty probe list is normal and must still be stored.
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
| Any runner edit flushes the derive cache | Only edits inside the derive span, to `_affected_classify`, or to the three libs do | No cache schema bump needed |

## Acceptance target

Two ratios bind. Absolute CPU-seconds do not (ruling D3).

1. **CI:** in the `test-scripts` job that runs `scripts/test-affected-kb-consumers`, `select+enum / tail` is at most **2.2** on the PR head.
   - `select+enum` runs from the log line `--- scripts/test-affected-kb-consumers ---` to `== test-affected-kb-consumers: dropped-consumer ratchet ==`. It is one cold
     pass plus the 1 s enumerate.
   - `tail` runs from there to `[ok] scripts/test-affected-kb-consumers`. This change does not touch that code, so it cancels runner speed.
   - On main it is 281.3 s / 39.0 s = 7.2 at this branch's base (run 51379084922, read from the log). Seven main runs range from 5.5 to 7.3.
2. **Local:** base CPU / head CPU is at least **3.0** over one full walk of every registration per side, cold, recording on.
   - Cut both walks into the same one-minute slices and alternate base and head. The binding number is the sum over all slices.
   - Carry the file memo (all `_FE_*` arrays, and the `_fx_` slots on the head side) from slice to slice. A fresh process per slice would extract shared files again and
     report about 2.7x for code whose true ratio is 3.1x.
   - Read `usage_usec` from the scope's own `cpu.stat`, after the state is restored and again at the end. `/proc/self/schedstat` leaves out child processes.
   - Both sides start with an empty derive cache and end with `hits=0`, one miss per registration and the same set of extracted files. If a slice is interrupted,
     rerun that slice on both sides.

**CI readings.** Take exactly three on the final head by rerunning only that job. The median counts, and all are quoted. A reading is invalid, and replaced, only if row 1
of the suite prints `cache=hit`, the log has a `[parallel] mode engaged` line, or the job did not finish the suite. Take all three before auto-merge is armed. They
survive a later commit only if the derive span, `scripts/lib/test-affected-*.sh`, `scripts/lib/test-relevance-paths.sh` and the suite itself are unchanged.

**Why this is reachable.** Only two figures here are measured: the committed total (1,266 CPU-s, 639 registrations, not finished) and the prototype's
309 CPU-s for the same registrations. The rest are estimates.
The CI limit is the stricter one: from 7.2, a ratio of 2.2 needs `select+enum` to shrink 3.3 times.

| Part | Committed (s) | After (s) | Basis |
|---|---|---|---|
| Probe recording | about 400 | about 5 | 5.3 GB of string scanning, computed from the stored records, times the measured cost per byte |
| Memo scan | 50 to 90 | about 2 | up to 6M steps at 15 µs |
| Text scan and edge replay | about 700 | about 300 | committed: what is left over; after: the prototype walk, which included the assignment parser |
| Key and store forks | about 100 | about 100 | assumed; the prototype walk left them out |
| Total | about 1,266 | about 410 | |

That is 3.1x and would give a CI ratio of about 2.3, a miss. The three extra levers in ruling D18 should save another 27 to 39 s, which gives 3.3x to 3.4x and a CI ratio of 2.1
to 2.2. So a pass is likely but has almost no margin, and a second round (Phase 3 step 7) is plausible. The targets are not lowered for that (rulings D17 and D18).

**Confirming each hot spot untraced.** Before each lever, read CPU time around the function (`/proc/self/schedstat` if it forks nothing, the scope's `cpu.stat` if it does) in a harness
that sources the extracted derive span, and run committed and new code alternately on the same input. Do not use `bash -x` timings: tracing inflates cheap lines.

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
  alert_target: "the person or agent running the gate (stderr of that run)"
  configured_in: "scripts/test-all.sh, the walk's cache telemetry line"
error_reporting:
  destination: "stderr of the run; cache degradation prints one [affected-cache] note per process"
  fail_loud: "AFFECTED_UNRESOLVED on stdout with exit 4, or fallback=enumerate-unavailable"
failure_modes:
  - mode: "a record is refused at store time (malformed probe entry or awk failure)"
    detection: "misses on a warm rerun rises above the known refusals (2: the suites that read .claude/hooks/devin-dispositions.tsv)"
    alert_route: "scripts/test-affected-derive-cache fails in CI"
  - mode: "the walk becomes slow again"
    detection: "the work-count rows in scripts/test-affected-derive.test.sh"
    alert_route: "required CI test check on the pull request"
logs:
  where: "stderr of the run. CI prints the per-row results of the two derive suites"
  retention: "GitHub Actions log retention"
discoverability_test:
  command: grep -cF 'AFFECTED_DERIVE_CACHE\tstate=%s' scripts/test-all.sh
  expected_output: "1"
```

## Files to Edit

- `scripts/test-all.sh`: `_affected_probe`, `_affected_buf_add` (a second parameter), `_affected_normpath`, `_affected_edge_token`, `_affected_resolve_vars`, `_affected_file_edges`, `_affected_file_edges_uncached`,
  the slot reset beside `_FE_FILES=()`, and one new helper, `_affected_memo_key`. All inside the derive span. Also two comments that call the full bench
  mandatory: above `_AC_CLASS=""` and above `_RV=""`.
- `scripts/lib/test-affected-derive-cache.sh`: `_adc_store` (dedupe and shape check), `_affected_classify_cached` and the slot declarations (drop
  `_ADC_REC_PSET`), and the header comment about two shadow sets. Revert the uncommitted prototype first.
- `scripts/test-affected-derive.test.sh`: normpath oracle rows, index safety rows, work-count and recording rows, `MIN_CASES`, the header line about
  the bench.
- `scripts/test-affected-derive-cache.test.sh`: T13b to T13e and `MIN_CASES`.
- `scripts/affected-prepass-bench.sh`: one comment. Its re-runnable recipe runs both sides in one worktree, so the second can replay the first one's
  records. Prefix the command with `SOLEUR_AFFECTED_DERIVE_CACHE=0`, and add no new path to the comment, because file text can mint edges.
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`: amendment.
- `knowledge-base/project/specs/archive/20261224-222836-feat-one-shot-13221-faster-suite-selection/measurements.md` (created before the first measurement): run identifiers, counts and hashes.

Not edited: `scripts/lib/test-affected-paths.sh` (open PR #14592 touches it; its comment on the bench contract stays as it is),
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
2. In `scripts/test-affected-derive-cache.test.sh`, next to T13, with one shared fixture helper:
   - **T13b, RED today.** `suite.test.sh` sources `lib/a.sh` then `lib/b.sh`; `other.test.sh` sources only `lib/b.sh`. Both libs hold `source lib/missing.sh`. Classify
     both suites in one `cache_run`, `suite` first. A warm run of `other` must hit (control). Create `lib/missing.sh`. `other` must then re-derive and gain the edge.
   - **T13c, RED today.** `lib/bad.sh` holds `load 'lib/x<TAB>y.sh'`, `lib/good.sh` is clean. Suite 1 sources bad then good, suite 2 only bad, suite 3 only good, all in
     one process. The record count after each must be 0, 0, 1. Today it is 0, 1, 2. The last 1 shows that a poisoned file does not stop clean ones from caching.
   - **T13d.** Call `_adc_store` directly. It must refuse a valid entry followed by a two-field one (RED today), a slice whose second line is short, one path with two
     different results (RED today), and a valid entry while `awk` is stubbed to return 2 (RED today). It must store one valid entry, and a two-line slice (RED today).
   - **T13e.** An `always_on` label stores a record and hits when warm.
3. In `scripts/test-affected-derive.test.sh`:
   - **Work count, RED today.** Count trace lines with a `PS4` prefix, not `wc -l`, and trace only the call. Limit: growth of at most 2.5x, compared in integers, plus a
     minimum count so an empty trace fails.
     - Variables: N assignments and N lookups of the last one, all resolving to one existing file, at N = 40 and 80. Committed 3.1x, indexed 2.0x. With a fixed
       number of lookups the committed code passes too, so lookups must scale.
     - Memo: N new files, then N replays of the last, at N = 60 and 120, with the extraction stubbed. Committed 3.4x, indexed 2.0x. Do not fill `_FE_FILES` by hand.
     - Store: `_adc_store` with 100 and 200 probes, growth at most 1.2x.
   - **Recording, RED today.** With recording on, probing one path twice leaves two entries, and replaying one memo entry adds exactly one element. This checks the
     behaviour, so a renamed dedupe string fails too. Also assert that `_ADC_REC_PSET` is gone from the runner and the lib.
   - **Normpath oracle.** The old `sed` body and a literal expected value for each row:
     - structure: `../../x`, `//../x`, `a/././b/../c`, `a/b/..`, `a//../b`, `a/b/c/../../../x` (the committed answer is `a/b/x`, and it must stay so), and one path eight levels up;
     - pattern characters: `a/*/../b`, `a/[ab]/../b`, `a/b\c/../d`, `a/m&n/../b`;
     - the invalid byte `a/\xff/../b` in a UTF-8 locale;
     - a counting `sed` stub: called for non-ASCII input, not called for ASCII.
   - **Index safety.** Export the bad values before the span is loaded.
     - `_vx_NAME` and the `_fx_` key of a scanned file, each holding `a[$(touch PWN)]`, for a name that is referenced but never assigned. No `PWN` file may appear. An
       assigned name would not test anything, because the fill overwrites its slot.
     - X assigned twice: the first value wins.
     - `a-b.sh` and `a_b.sh` keep their own edges.
     - A non-ASCII name does not abort. This needs a locale where it matches, else `skip_or_fail`.
     - Put `set -euo pipefail` inside the snippet and end it with a marker, because the helper does not set `-e`.
4. Raise `MIN_CASES` in both suites by the number of rows added.

### Phase 2: the three quadratic costs (one commit each)

Start from the prototype diff, but not from its slot reads or its trust in inherited slots. Re-time after each commit.

1. **Recording.** `_affected_probe` appends every probe. The memo replay appends the saved slice as one element. Remove `_ADC_REC_PSET`.
   - A slice is now everything the extraction probed, which fixes the bug.
   - **Poison travels with the slice.** On a tab or newline operand, keep `_ADC_REC_BAD=1` and also append a one-field marker entry. The slice carries it, a replay copies
     it, and the store refuses it. `_FE_RECTRACKED` does not change. (Marking the memo entry instead was the first design. The flag covers a whole registration, so it
     would either miss a second poisoned file or mark clean files as poisoned.)
   - **The store.** Before the temp file is opened and before the hash fork, and only when the list is not empty, pipe it through one `LC_ALL=C awk -F'\t'` in a subshell
     that sets `pipefail` itself. The awk fails on a line without exactly three fields, and on one kind and path with two different results (the tree moved during the
     walk). It prints each distinct line once. Any failure refuses the record. This replaces both per-probe loops.
   - **Slice building.** Replace the one-append-per-probe loop with `printf -v _fe_ps '%s\n' "${_ADC_REC_PROBES[@]:$_fe_ps_start}"`, only when
     `${#_ADC_REC_PROBES[@]}` is greater than the start. An empty slice would otherwise become one blank entry and the record would be refused.
   - **Hash count without a fork.** In `_adc_store`, split the hash output once with a local default `IFS` (`_rh=( $_rhashes )`), refuse the record unless the count equals the
     number of reads, and write the `read` lines from that array. This drops the `wc` and `tr` forks. The label `tr` in `_affected_classify` stays.
2. **Memo index.** `_affected_memo_key` turns a path into an identifier under `LC_ALL=C`, and `printf -v` stores the array index under `_fx_<key>`. Every append to `_FE_FILES`
   also sets its slot, so an empty slot means "not seen yet" and needs no scan. A slot counts only if `"${_FE_FILES[$i]-}"` equals the path. A slot that names another
   path (two paths with one key) falls back to the scan.
3. **Variable index.** After `_affected_file_edges_uncached` has collected `_vn`, one loop from the last index to the first sets a function-local `_vx_<name>`, so the first
   definition wins as today.
   - Keep the loop in that function. In a helper, the locals would vanish on return.
   - Skip names matching `*[![:ascii:]]*`. `_affected_resolve_vars` matches under `LC_ALL=C` and can never ask for one.
   - An index flag tells `_affected_resolve_vars` that an index exists. Without it (rows R2 to R3e) the scan runs as today. With it, an empty slot means the
     name is not defined. A hit still checks `"${_vn[$i]-}"` against the name.
4. **Both indexes.**
   - Read a slot with `eval "_vi=\${_vx_$_want-}"`, never `${!name}`. The name is already restricted to letters, digits and `_`.
   - Clear inherited slots once at load, beside `_FE_FILES=()`: `unset -v $(compgen -v _vx_) $(compgen -v _fx_) || true`, plus the flag. This is what makes slots safe to trust,
     so no digit, range or completeness checks are needed. The flag's name must not start with either prefix.
   - Checked on bash 3.2.57 and 5.3 with a small script: the clear (with and without inherited slots), the backward fill, the `eval` read, the non-ASCII test and
     the store's awk behave the same on both.
5. **Comments.** Correct the comments listed in Files to Edit in these commits, not later. Two of them are inside the hashed code, and Phase 3 freezes it.

### Phase 3: the two constant costs, then the cost gate

4. **Normpath without a fork.** Pure bash for single-line ASCII input. The committed `sed` stays for anything else.
5. **Three prefilters in `_affected_edge_token`.** A plain string test in front of an existing pattern, only where that literal must be present for the pattern to match: `$(cd`,
   `$`, and "no slash and a dot" before the dotted-module regex. No pattern is changed or removed.
6. **One existence probe per token, not two.** `_affected_edge_token` probes a path and `_affected_buf_add` probes it again at once. Shape (ruling D18):

   ```bash
   if [[ -n "$_p" ]]; then
     if _affected_probe e "$_p"; then
       _affected_buf_add "$_p" 1        # known to exist: no second probe
     elif <no slash, has a dot> && [[ <committed dotted-module regex> ]]; then
       _p=<committed rewrite>
       _affected_buf_add "$_p"          # a new path: must probe
     fi
   fi
   ```

   `_affected_buf_add` must still set `_EB_HIT=1` before its duplicate check. Otherwise a duplicate would trigger the D1 rerun below it.
7. **Cost gate.** Push to the draft PR and read the CI ratio once. This reading is provisional. While it is above 2.2, add one of these and read again, in this order:
   1. the other two prefilters (`$(dirname "$` and `" || `);
   2. the assignment-line parser from the prototype. It replaces two regexes with a second parser, so it needs its own line-by-line comparison against them over
      every assignment line in the tree, including the 221 files with non-ASCII ones.

   Then run the local walk. If it is under 3.0, continue down the same list. If either target is still missed after the parser, the PR does not merge and the CTO agent rules
   again. Once both pass, the derive span and the cache lib are frozen. Any later edit to them reruns Phase 4.

   **Outcome (2026-12-24).** The first local walk read 2.60, so all three went in: five prefilters in total and the assignment-line parser. The next
   walk read 3.11 (`measurements.md`).

   Run the local walk in the two throwaway worktrees of Phase 4 step 2, with the runner's environment and shell options. The base stream can then resume from
   the walk's records if the commit has not changed. The head stream must start from an emptied cache.

### Phase 4: prove identity without the full local bench

Ruling D5. Write run ids, counts and hashes to `measurements.md`. **One unexplained difference stops the work, and the full bench then runs before merge.**

1. **Per file, bash 5.** Committed functions against new ones over every file the walk reaches (about 2,020) on the same tree, in resumable one-minute slices.
   - Compare the ordered edge list, and the deduplicated `(kind, rc, path)` probe set starting from empty state. Leave the poison marker out of the comparison.
   - Run all files in the host's UTF-8 locale and a sample under `LC_ALL=C`.
   - A path that is normalised wrongly but does not exist changes no edge. It does corrupt the cache record, which is why probes are compared.
2. **Whole stream.** Two throwaway worktrees of the PR head commit, so both sides read identical text. Never use this feature worktree.
   - Copy each side's `scripts/test-all.sh` and `scripts/lib/*.sh` to a scratch directory and run that copy from its own worktree root. The runner finds its libs from its own path.
   - One base pass and one head pass of `--print-selection --paths=README.md`, in the same environment, `SOLEUR_SELECTION_CACHE=0`, `SOLEUR_ENUM_DEADLINE_S` raised (the default
     killed the planning run). Head must report `hits=0`. Base may resume from its own worktree's records.
   - `scripts/affected-prepass-bench.sh --compare-only` must exit 0. There are no allowed differences. It runs no pass itself.
   - Then one warm head pass: `derived=0`, the same stream, and `misses=0` apart from labels that have no record on the base side either.
   - This is the only step that runs the new code under the runner's own `set -euo pipefail`.
3. **Records.** Compare the two worktrees' `.rec` files. No extra walk is needed.
   - The file names must be the same set. Explain any name found on one side only.
   - Class, suite file, ordered edges and read lines must be equal. Shared probes must have equal results.
   - An extra probe on the head side must appear in step 1's probe set for a file that record reads.
4. **bash 3.2.57**, in the `bash:3.2` container with `--cpus=1` and the repository mounted read-only.
   - Per-file comparison as in step 1, over every file with a `/..` path (1,044), a non-ASCII assignment line (221) or more than 100 assignments (261). The groups
     overlap. Record the container's locale. It must have a UTF-8 one. The container cannot `source <(…)`, so extract the span to a file first.
   - Run the two derive suites there on a writable tmpfs. They need git (with `safe.directory`), python3, and GNU awk, comm, grep and sed. Leave `CI` unset.
   - The control works. During planning the merge-base versions passed in this container: the cache suite 20 of 20 in 4.5 s, the derive suite 138 with one skipped row in 21 s.
   - The derive suite needs one harness line replaced in the scratch copy first, on both sides: `"${_blk/"$_g_old"/    if true; then}"` over the 38 KB block does not finish
     on 3.2. A `python3` string replace does the same job. The committed line stays, because existing rows are not edited.
   - Use `timeout -s KILL` inside the container and give it a name. The suites trap TERM, and a killed `docker run` client leaves its container running.
   - T1, T13 to T13e and every other new row must pass on the head.
5. **Mutations.** Apply each Guard Contract mutation once to a scratch copy, after the unmutated suite has passed. Record the edit, the row and its message.

Remove the throwaway worktrees at the end. Record peak memory for both sides of step 2.

**Where the full bench belongs.** It stays an operator-run tool with no CI job. It is still the contract for changes that are meant to alter selection
(`--leaf-files` mode) and for changes with no function-level oracle.

### Phase 5: record the decision and ship

1. Amend ADR-242 (see below).
2. Run `scripts/test-affected-derive.test.sh` and `scripts/test-affected-derive-cache.test.sh` directly, capped. CI measures them at 4.4 s and 1.4 s. Everything else
   runs in CI on the pushed head.
3. Take the three CI readings on the final head.
4. Put both ratios, the run id and the identity counts in the PR body.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-242 with a dated section (#13221):

- **Decision 16:** a pre-pass change that keeps selection identical may be certified without the full bench, on four conditions: every walked file is compared and not
  a sample, probe sets are compared as well as edges, both sides read identical tree text, and any unexplained difference brings the full bench back. Record two
  traps: runners started in one worktree share cache keys, and the bench's median mixes warm repeats with its one cold run.
- **Decision 18** says the bench stays the contract "for every non-narrowing change". Point it at the amended decision 16.
- **Decision 21:** the per-worktree cache stands. The shared tier was considered again and rejected, with the reasons in the Overview. Recording is append-only and
  deduplicated at store time, and a memo slice carries every probe its extraction made. Correct the two claims this bug disproves: that the
  slice already covered memo consumers, and that the cache "can never narrow a selection".

### C4 views

No C4 change. The change stays inside a local developer script. It adds no external person, no vendor, no data store and no access path. `model.c4`,
`views.c4` and `spec.c4` have no element for the test runner, the ratchet lane or the selection cache (all three checked for those names; `contributor` in `model.c4` covers PR authors in CI and is unaffected). The model's
embedded counts do not move, because no workflow, monitor or skill is added. `plugins/soleur/test/c4-count-parity.test.sh` passes, 13 of 13.

### Sequencing

The amendment ships in this PR.

## Guard Contract

Threat model: accidental drift by a later edit. A deliberate evader can edit the tests too, and is out of scope.

### Guard 1: lookup and recording work grows linearly

**Property.** Doubling the variables and lookups in a file, the files in a walk, or the probes in a record at most about doubles the work done on them. The edge and read
sets (`_AC_ESET`, `_ADC_REC_RSET`), the per-file edge buffer `_FE_BUF` and the closure set `_sset` are outside this property. They stay small (under 2 s over a whole walk) and
are not changed (ruling D2).

**Assembly.** The loops and string searches over the three accumulators in the property: the variable map, the file memo and the recorded probe
list. The entry points are the two lookup functions, the one probe function, the memo replay and the store. The derive span is extracted by content anchor,
so a helper added inside it is covered.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Make the variable lookup always take the scan | RED: variable work count |
| 2 | Make the memo lookup always take the scan | RED: memo work count |
| 3 | Bring back a growing dedupe string in the probe function, under a new name | RED: recording row, two entries expected |
| 4 | Keep the probe function clean and put the string in the memo replay, the second member | RED: recording row, one element per replay |
| 5 | Put a per-probe loop back into the store | RED: store work count |
| 6 | Point the extraction at an anchor that matches nothing | RED: the suite's extraction floor, not "0 checked" |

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
| 2 | Do not append the poison marker | RED: T13c, second count |
| 3 | Mark every file extracted after a poisoned one as poisoned too | RED: T13c, third count |
| 4 | Drop the three-field check in the store | RED: T13d |
| 5 | Ignore the awk exit status in the store | RED: T13d, stubbed awk |
| 6 | Keep the first result when one path has two | RED: T13d |
| 7 | Run the shape check on an empty list | RED: T13e |
| 8 | Take the slice's start position after the extraction instead of before it (reorder) | RED: T13 and T13b |

**Harness rows.** Removing the step that creates the missing file must turn T13b RED, because it asserts a re-derive. Must pass: T13b's control, a warm hit before
the file is created.

**Anchor.** T13 and the census row T10 predate this change and stay unedited.

### Guard 3: the fork-free normaliser equals the `sed` it replaces

**Property.** For every input, `_affected_normpath` returns what the committed `sed` chain returned.

**Assembly.** The single normaliser function. Both call sites in `_affected_edge_token` go through it.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Skip the empty-segment case (`//../x`) | RED: oracle table |
| 2 | Refuse to remove a `..` segment, so `../../x` stays as it is (the committed answer is `x`) | RED: oracle table |
| 3 | Leave out the trailing `/..` step | RED: oracle table |
| 4 | Drop the quotes around the removed segment, so `*` or `[ab]` acts as a pattern | RED: oracle table |
| 5 | Collapse every level instead of stopping where the committed code stops | RED: the three-level and eight-level rows |
| 6 | Send non-ASCII input through the bash branch, the second branch | RED: the invalid-byte row and the `sed` stub |
| 7 | Leave the committed `sed` in place for ASCII | RED: the `sed` stub |

**Harness rows.** Replacing the oracle body with a call to the function under test must leave the literal expected values to catch a fault, so mutation 1 must still be
RED. Must pass: `a/b/c.sh`, which neither implementation changes.

**Anchor.** The literal expected values come from the committed `sed`, and Phase 4 step 1 compares against the merge base itself.

### Guard 4: an index never changes a lookup's result

**Property.** For every file and every environment, an indexed lookup returns what the linear scan returned: the first definition, or nothing.

**Assembly.** The two slot families, each with one place that clears it, one that fills it and one that reads it.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Do not clear inherited slots at load | RED: index safety, the `PWN` rows for both families |
| 2 | Fill from first to last, so the last definition wins | RED: index safety, repeated name |
| 3 | Drop the path check on a memo hit, the second family | RED: the `a-b.sh` / `a_b.sh` row |
| 4 | Ignore the index flag and trust an empty slot | RED: existing rows R2, R3c, R3d and R3e |
| 5 | Do not skip non-ASCII names | RED: the non-ASCII row, which aborts |
| 6 | Treat an empty memo slot as a mismatch, so every new file scans | RED: Guard 1's memo work count |

**Harness rows.** Exporting the slot after the span is loaded must turn the row's own precondition check RED. Must pass: a file whose names are all different.

**Anchor.** R2 to R3e predate this change and stay unedited. The name check on a variable hit is a second line of defence. While slots are cleared at load, no row can reach
it, because the slot name is the variable name.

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
| Under-recorded slice fix (T13b to T13e) | — | inferred — justification: the recording change rewrites these exact lines, and leaving the bug would keep a route to stale, narrower selection |
| Tests in the two derive suites | ask 5 | asked |
| Work-count rows | — | inferred — justification: without them a later edit can bring back the quadratic scan unnoticed, as #13221 did |
| ADR-242 amendment | — | inferred — justification: decision 16 names the full bench as the contract, and this PR proves identity another way |
| Bench recipe comment | — | inferred — justification: the recipe is the retained contract, and as written its second side can replay the first side's records |
| `measurements.md` | "Selection output must be byte-identical before and after" | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 7 | Estimated changed lines: 450
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (CI cost).** On the final PR head, the median of three valid readings of `select+enum / tail` for `scripts/test-affected-kb-consumers` is at most 2.2. The PR body quotes
      every reading with its run id.
- [ ] **AC2 (local cost).** Summed base CPU / head CPU over one full walk per side, in alternating slices, is at least 3.0.
- [ ] **AC3 (identity, bash 5).** Zero differences in ordered edges and probe sets over every file the walk reaches. `affected-prepass-bench.sh --compare-only` exits 0 on the
      stream pair with head `hits=0`. The record comparison and the warm pass hold as described in Phase 4 steps 2 and 3.
- [ ] **AC4 (identity, bash 3.2.57).** Zero differences over the file groups in Phase 4 step 4, and both derive suites pass in the container apart from rows that also fail on the merge base.
- [ ] **AC5 (cache bug).** T13b, T13c and the T13d cases marked RED fail on the merge base. T13b to T13e pass on the head.
- [ ] **AC6 (no regrowth).** The variable, memo, store and recording rows fail on the merge base and pass on the head. `measurements.md` lists every Guard Contract mutation with the row that went RED.
- [ ] **AC7 (nothing weakened).** No existing row in the two derive suites, `scripts/test-all-affected.test.sh` or `scripts/test-affected-kb-consumers.test.sh` is edited or removed. `MIN_CASES` only goes up.
- [ ] **AC8 (memory).** Peak memory for one pass is recorded for base and head in the PR body (base: 66 to 115 MB over three walks).
- [ ] **AC9 (lint).** `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` passes.
- [ ] **AC10 (issue link).** If either ratio is missed, the PR does not merge. `Closes #13221` only if AC1 to AC4 hold and `select+enum` in the median reading is at most 135 s. If the ratios hold and
      the seconds do not, use `Ref #13221` and leave the issue open. `Ref #14170` in either case.

## What stays with #14170

- The `test-affected-kb-consumers` member's 900 s bound, whether it is refitted or justified.
- The timeout teardown that deletes the suite's scratch tree while the suite is still running.

This PR makes the timeout less likely by making the pass cheaper. It does not change the bound or the teardown, and must not claim to.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on every technical fork (`decision-challenges.md`, D1 to D21). The risks it raised are carried into Phase 2 and the table below.

No other domain is affected. This is a local developer tool with no UI, no regulated data, no new infrastructure and no new data store.

## Risks

| Risk | Mitigation |
|---|---|
| A slot inherited from the environment is trusted | Slots are cleared once at load, and a memo hit must name the same path (Guard 4) |
| A replayed slice contains newlines, which the current store check refuses, so nothing would be cached | The shape check moves into the store's awk and the old loop goes. T13d stores a two-line slice, and the warm pass must show hits. |
| Append-only recording holds more entries (18,000 instead of 8,500 at the largest) | The record's list is freed per registration. The memo slices stay for the whole run, about 10 MB. AC8 records the peak. |
| A ratio is missed at the first reading (plausible) | Phase 3 step 7 names what to add, in order, before the identity proof runs |
| #14592 merges first | Its hunk in `scripts/test-all.sh` is thousands of lines away from the derive span. Merge main and rerun Phase 4 if the span or the cache lib changed. |

## Test Scenarios

1. Given two suites that share a helper and a missing path, when the path is created, then both re-derive (T13b).
2. Given a poisoned environment variable named like an index slot, when a file is scanned, then its edges do not change.
3. Given a file with 2N variables and 2N lookups, when it is scanned, then the trace is at most 2.5 times that of N and N.
4. Given a warm cache after the change, when the walk reruns, then it reports `misses=0` apart from labels that never had a record.
5. Given bash 3.2.57, when the same files are scanned by the old and the new code, then the edge lists match.
