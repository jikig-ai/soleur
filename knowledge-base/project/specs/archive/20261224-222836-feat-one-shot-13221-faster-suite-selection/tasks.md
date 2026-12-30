# Tasks: cheaper affected-suite selection pre-pass (#13221)

Plan: `knowledge-base/project/plans/archive/20261224-222836-2026-12-23-perf-affected-prepass-cpu-cost-plan.md`
Lane: cross-domain (no spec.md on this branch, fail-closed default)

Load rules: one capped command at a time (`systemd-run --user --scope -q -p MemoryMax=1500M -p CPUQuota=100% -p MemorySwapMax=0 timeout …`). Never start the
ratchet lane, the full battery, an `--affected` run (this diff turns it into the full battery) or the full bench. Never stop a process you did not start.

## 1. Failing tests first

- [x] 1.1 Revert `scripts/lib/test-affected-derive-cache.sh` to `HEAD`. The patch stays in `.soleur/prof/prototype-shared-tier.patch`.
- [x] 1.2 Add T13b to T13e to `scripts/test-affected-derive-cache.test.sh`. Confirm the rows the plan marks "RED today" are RED.
- [x] 1.3 Add the work-count and recording rows to `scripts/test-affected-derive.test.sh`. Confirm they are RED.
- [x] 1.4 Add the normpath oracle rows and the index safety rows.
- [x] 1.5 Raise `MIN_CASES` in both suites.

## 2. Remove the quadratic costs (one commit each, re-time after each)

- [x] 2.0 Create `measurements.md` in the spec directory.
- [x] 2.1 Append-only recording, poison marker in the slice, slice building with `printf -v`, dedupe and shape check in `_adc_store`, hash count by array split, remove `_ADC_REC_PSET`.
- [x] 2.2 Memo index with a path check and linear fallback. Clear inherited slots at load.
- [x] 2.3 Variable index, filled from last to first, with a flag for "index exists". No `${!name}`.
- [x] 2.4 Correct the stale comments the plan lists, in these commits (two are inside the hashed code).

## 3. Remove the constant costs, then the cost gate

- [x] 3.1 Fork-free `_affected_normpath`, with `sed` kept for non-ASCII input.
- [x] 3.2 Three prefilters in `_affected_edge_token`.
- [x] 3.3 One existence probe per token instead of two.
- [x] 3.4 Cost gate, CI first: push and take one provisional reading. While above 2.2, add the other two prefilters, then the assignment-line parser with its own line-by-line
      comparison, reading CI after each.
- [x] 3.5 Cost gate, local: one full walk per side in alternating one-minute slices, at least 3.0.
- [x] 3.6 (not needed: both targets met) If a target is still missed after the parser: stop, do not merge, ask the CTO agent for a new ruling.

## 4. Prove identity (the derive span and cache lib are frozen; any later edit repeats this section)

- [x] 4.1 Per-file differential on bash 5 (edges and probe sets), in one-minute slices, UTF-8 for all files and `C` for a sample.
- [x] 4.2 One base and one head stream in two throwaway worktrees of the PR head, `--compare-only` exits 0, head `hits=0`; then one warm head pass.
- [x] 4.3 Compare the stored records of the two worktrees, then remove the worktrees.
- [x] 4.4 bash 3.2.57 container: per-file differential, then both derive suites with the merge-base control (one slow harness line replaced in both scratch copies).
- [x] 4.5 Apply each Guard Contract mutation once and record the row that went RED.
- [x] 4.6 Record peak memory for both sides. Finish `measurements.md`.

## 5. Record and ship

Tasks 5.3 to 5.5 run on the final commit, so they cannot be ticked here without changing it. Their results are in pull request #14605.

- [x] 5.1 Amend ADR-242 decisions 16, 18 and 21. Correct the bench recipe comment.
- [x] 5.2 Run the two derive suites directly, capped (4.4 s and 1.4 s in CI), and the credential-trace lint on the changed files.
- [ ] 5.3 Push and rely on CI's required `test` check on the pushed head.
- [ ] 5.4 Take three CI readings on the final head before arming auto-merge. Median above 2.2: do not merge. Otherwise decide `Closes` or `Ref` per AC10.
- [ ] 5.5 Put both ratios, every run id, the identity counts and peak memory in the PR body.
