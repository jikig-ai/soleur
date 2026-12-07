# Tasks: zot registry arc residuals and epic #10205 reconciliation

Plan: `knowledge-base/project/plans/2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md`
Lane: cross-domain (no spec.md; default) · Threshold: none · PR-A: this branch (draft #13658) · PR-B: `feat-one-shot-13134-remove-v0415-shim`
Legend: [x] done · [ ] todo.

## Phase 0 - Rulings and records

- [x] 0.1 CTO/CLO rulings recorded in `decision-challenges.md` (technical-ruling-gate PASS)

## Phase 1 - PR-A commit 1: #10464 level FAIL before the span gate

- [ ] 1.1 RED: add the 2 h/90% FAIL case, the post-reclaim (100 -> ~10, ~24 samples at 90 over 2 h) FAIL case and the controls (50% span TRANSIENT, 2-post-drop-beat NOT FAIL, 1-post-drop accepted FAIL, full store with one low newest outlier FAIL, stale history TRANSIENT `newest_sample_`, ten 40s + two 99s NOT FAIL); record both FAIL cases failing on the unmodified probe
- [ ] 1.2 GREEN: hoist the whole `tail=`..`ends` block above the span gate; early FAIL needs trailing-12 median AND trailing-3 median >= `PCENT_MAX`
- [ ] 1.3 Update the breach issue wording in `scheduled-zot-restart-loop.yml`
- [ ] 1.4 Ratchet `MIN_CHECKS`; keep the conservation check exact
- [ ] 1.5 Update the probe header comment

## Phase 2 - PR-A commit 2: #10463 one shared parse

- [ ] 2.1 RED: create `scripts/lib/zot-telemetry-parse.test.sh` (well-formed, spoofed tail, unknown boot, oversize pcent, sentinel, naive dt, two boots, empty input; `zot_trusted_region` pin)
- [ ] 2.2 GREEN: append the function to `scripts/lib/zot-telemetry-parse.sh`; probe sources it via `PARSE_LIB` with the `declare -F` load check (no header line before it); delete private copy, "MIRRORS" and "NOT sourced" comments
- [ ] 2.3 Existing probe harness green with no case edited
- [ ] 2.4 Consumer suites green (`scripts/zot-restart-loop-alarm.test.sh`, `scripts/zot-restart-loop-alarm-scrub.test.sh`, htpasswd-stdin-10119, last-err-redact-7500, registry-luks-live-8386, registry-boot-guard)

## Phase 3 - PR-A commits 3a/3b: #10462 standing name

- [ ] 3.1 (3a) `git mv` probe and test to `zot-fill-rate-probe{,.test}.sh`
- [ ] 3.2 (3a) Sweep the 17 non-KB citation files; content anchor in `lint-betterstack-emitter-read.sh`
- [ ] 3.3 (3a) Suite id `scripts/zot-fill-rate-probe` in `test-all.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`
- [ ] 3.4 (3a) Live KB: ADR-096 amendment paths, ADR-184 citation
- [ ] 3.5 (3b) Header token `zot-fill-rate[#7341]:` -> `zot-fill-rate:` in probe, four workflow sites, standing-wiring test (real-probe-through-real-regex case)
- [ ] 3.6 Run the Phase 3.6 suites and `bash scripts/test-all.sh --affected`; bump `BASELINE_DECLARED_PROBES` if needed

## Phase 4 - PR-A docs

- [ ] 4.1 Amend ADR-096 fill-rate amendment in place (seam resolved, rename superseded, pins)

## Phase 5 - After PR-A merges

- [ ] 5.1 Verify push-apply planned no changes and the next restart-loop run logged one `zot-fill-rate:` header
- [ ] 5.2 File the R1 re-home issue (registry readiness loop + stale citation)
- [ ] 5.3 Close #7079 and #7521 with evidence summaries
- [ ] 5.4 Hand the parent the epic #10205 target state

## Phase 6 - PR-B: #13134 shim removal

- [ ] 6.1 Create branch/worktree `feat-one-shot-13134-remove-v0415-shim`
- [ ] 6.2 RED: T7 replacement (four occurrences, one local) fails on main
- [ ] 6.3 GREEN: revert server.tf locals, preflight script, two workflow console calls, hints, runbook paragraphs; keep test-affected-paths entries still read; run `scripts/lint-orphan-test-suites.sh`
- [ ] 6.4 Assert no live input carries `bc3e411c3c3a`
- [ ] 6.5 Merge gate (primary): `terraform console` value check recorded in PR body
- [ ] 6.6 Merge gate (secondary): plan shows no change for `hcloud_server.web`; post-merge applies show no change

## Owner (Operator-reserved, legal-risk)

- [ ] O.1 Owner gives the CLO-drafted sentence for the zot accepted-risk record (#10136); then an agent relays it in A7 format and updates the record file and two ledger justifications
