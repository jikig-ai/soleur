# Tasks: cheaper affected-suite selection pre-pass (#13221)

Plan: `knowledge-base/project/plans/2026-12-23-perf-affected-prepass-cpu-cost-plan.md`
Lane: cross-domain (no spec.md on this branch, fail-closed default)

Load rules: one capped command at a time (`systemd-run --user --scope -q -p MemoryMax=1500M -p CPUQuota=100% -p MemorySwapMax=0 timeout …`). Never start the
ratchet lane, the full battery, an `--affected` run (this diff turns it into the full battery) or the full bench. Never stop a process you did not start.

## 1. Failing tests first

- [ ] 1.1 Revert `scripts/lib/test-affected-derive-cache.sh` to `HEAD`. The patch stays in `.soleur/prof/prototype-shared-tier.patch`.
- [ ] 1.2 Add T13b, T13c and T13d to `scripts/test-affected-derive-cache.test.sh`. Confirm T13b is RED.
- [ ] 1.3 Add the work-count and recording rows to `scripts/test-affected-derive.test.sh`. Confirm they are RED.
- [ ] 1.4 Add the normpath oracle rows and the index safety rows.

## 2. Remove the quadratic costs (one commit each, re-time after each)

- [ ] 2.1 Append-only recording, dedupe and shape check in `_adc_store`, remove `_ADC_REC_PSET`, mark poisoned extractions untracked.
- [ ] 2.2 Memo index with a checked slot and linear fallback.
- [ ] 2.3 Variable index with a checked slot, a completeness count and linear fallback.

## 3. Remove the constant costs (one commit each)

- [ ] 3.1 Fork-free `_affected_normpath`, with `sed` kept for non-ASCII input.
- [ ] 3.2 Prefilters in `_affected_edge_token`.
- [ ] 3.3 Only if AC1 or AC2 is missed: the assignment-line parser, with its own line-by-line comparison.

## 4. Prove identity and cost

- [ ] 4.1 Per-file differential on bash 5 (edges and probe sets), in one-minute slices, UTF-8 for all files and `C` for a sample.
- [ ] 4.2 Per-registration comparison of class, ordered edges and probe supersets.
- [ ] 4.3 One base and one head stream in two worktrees, compared with `affected-prepass-bench.sh --compare-only`; head `hits=0`.
- [ ] 4.4 Per-file differential on bash 3.2.57, plus 40 registrations cold and warm.
- [ ] 4.5 Sum base and head CPU over alternating slices. Record peak memory.
- [ ] 4.6 Apply each Guard Contract mutation once and record that its row went RED.
- [ ] 4.7 Write `measurements.md`.

## 5. Record and ship

- [ ] 5.1 Amend ADR-242 decisions 16 and 21.
- [ ] 5.2 Run the two derive suites directly, capped (4.4 s and 1.4 s in CI).
- [ ] 5.3 Push and rely on CI's required `test` check on the pushed head.
- [ ] 5.4 Read `select+enum` and `tail` from the CI log and decide `Closes` or `Ref` per AC10.
