# Tasks: zot registry arc residuals and epic #10205 reconciliation

Plan: `knowledge-base/project/plans/2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md`
Lane: cross-domain (no spec.md; default) · Threshold: none · PR-A: this branch (draft #13658) · PR-B: `feat-one-shot-13134-remove-v0415-shim`
Legend: [x] done · [ ] todo.

## Phase 0 - Rulings and records

- [x] 0.1 CTO/CLO rulings recorded in `decision-challenges.md` (technical-ruling-gate PASS)

## Phase 1 - PR-A commit 1: #10464 level FAIL before the span gate

- [x] 1.1 RED: add cases A-G with the exact SPECs in plan Phase 1.1 (A 85% boundary FAIL; B three-segment reclaim FAIL `_fit_from_reclaim`; C 84% TRANSIENT `span=`; D 2-post-drop TRANSIENT `span=2.0h_of_history`; E SPEC-built newest-outlier FAIL `last=10`, not GLITCH; F stale TRANSIENT `newest_sample_60min_old`; G 40s/99s TRANSIENT `span=`); record A, B, E failing on the unmodified probe
- [x] 1.2 GREEN: hoist the whole `tail=`..`ends` block above the span gate; early FAIL needs trailing-12 median AND trailing-3 median >= `PCENT_MAX`
- [x] 1.3 Update the breach issue wording in `scheduled-zot-restart-loop.yml`
- [x] 1.4 Ratchet `MIN_CHECKS` from 35 (A-G now, H-I in commit 2); keep the conservation check exact (done: 35 -> 42 in commit 1, 42 -> 46 in commit 2)
- [x] 1.5 Update the probe header comment

## Phase 2 - PR-A commit 2: #10463 one shared parse

- [x] 2.1 RED: create `scripts/lib/zot-telemetry-parse.test.sh` (well-formed; sentinel-plus-tail spoofs `pcent=-1`/tail `pcent=99` and `boot_id=unknown`/tail `boot_id=deadbeef`; oversize pcent; naive dt; two boots; empty input; `zot_trusted_region` pin); add probe cases H (spoof row dropped) and I (AC3 grep as counted case)
- [x] 2.2 GREEN: append the function to `scripts/lib/zot-telemetry-parse.sh`; probe sources it via `PARSE_LIB` with the `declare -F` load check and a call-site rc check, both headerless exits (RED case: stub function exits 1); delete private copy, "MIRRORS" and "NOT sourced" comments
- [x] 2.3 Existing probe harness green with no case edited
- [x] 2.4 Consumer suites green (`scripts/zot-restart-loop-alarm.test.sh`, `scripts/zot-restart-loop-alarm-scrub.test.sh`, htpasswd-stdin-10119, last-err-redact-7500, registry-luks-live-8386, registry-boot-guard)

## Phase 3 - PR-A commits 3a/3b: #10462 standing name

- [x] 3.1 (3a) `git mv` probe and test to `zot-fill-rate-probe{,.test}.sh`
- [x] 3.2 (3a) Sweep the 17 non-KB citation files; content anchor in `lint-betterstack-emitter-read.sh`
- [x] 3.3 (3a) Suite id `scripts/zot-fill-rate-probe` in `test-all.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`
- [x] 3.4 (3a) Live KB: ADR-096 amendment paths, ADR-184 citation
- [x] 3.5 (3b) Header token `zot-fill-rate[#7341]:` -> `zot-fill-rate:` in probe, four workflow sites, standing-wiring test (real-probe-through-real-regex case)
- [ ] 3.6 Run the Phase 3.6 suites and `bash scripts/test-all.sh --affected`; bump `BASELINE_DECLARED_PROBES` if needed

## Phase 4 - PR-A docs

- [x] 4.1 Amend ADR-096 fill-rate amendment in place (seam resolved, rename superseded, pins) (done as an appended Superseded block: the dated amendment is append-only)

## Phase 5 - After PR-A merges

- [ ] 5.1 Verify push-apply planned no changes and the next restart-loop run logged one `zot-fill-rate:` header
- [ ] 5.2 File the R1 re-home issue (registry readiness loop + stale citation)
- [ ] 5.3 Close #7079 and #7521 with evidence summaries
- [ ] 5.4 Hand the parent the epic #10205 target state

## Phase 6 - PR-B: #13134 shim removal

- [ ] 6.1 Create branch/worktree `feat-one-shot-13134-remove-v0415-shim`
- [ ] 6.2 RED: T7 replacement (four executable evaluations anchored like T7, local name compared, `-input=false` kept, plus a `terraform console ... host_scripts` sweep over .github/apps/scripts) fails on main
- [ ] 6.3 GREEN by hand (not `git revert`): server.tf locals, preflight script, two workflow console calls, break-glass hint :793, image_tag description, hints; runbook paragraphs summarized without `v0.415.0`/digest tokens; keep test-affected-paths entries still read; run `scripts/lint-orphan-test-suites.sh`
- [ ] 6.4 Assert no live input carries `bc3e411c3c3a`
- [ ] 6.5 Merge gate (primary): `terraform console` value check on scratch copies with a local-backend override (command in plan 6.5), plus v0.415.0 digest sanity run and the two direct checks, recorded in PR body
- [ ] 6.6 Drift guard (secondary): plan shows no change for `hcloud_server.web`; post-merge applies show no change; any verifier re-push traced to pre-existing drift

## Owner (Operator-reserved, legal-risk)

- [ ] O.1 Owner gives the CLO-drafted sentence for the zot accepted-risk record (#10136); then an agent relays it in A7 format and updates the record file and two ledger justifications
