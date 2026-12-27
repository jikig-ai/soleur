# Tasks: bastion connector test hardening (#13918)

Plan: `knowledge-base/project/plans/2026-12-27-test-bastion-connector-test-hardening-plan.md`. Derived from the plan; the plan wins on any difference.
Rows first, then code. Commit after each phase. No live-byte file changes.

## 1. Item 3, probe/lock parity
- [ ] 1.1 `bastion.test.sh`: extract the on-render nft, fake `cloudflared` and `setpriv`, `probe_ok`, PASS row and G3 mutants 1-7 and 9
- [ ] 1.2 `bastion-runcmd-rehearsal.test.sh`: `warning_is` mode, one PASS and four RED self-tests, `STATIC_CASES` and `MIN_CASES`
- [ ] 1.3 `assert_C1` matches the exact detail built from the lock; harness error when empty or over 200 bytes
- [ ] 1.4 Item 8d: both wave comments

## 2. Items 1, 2, 7 and 8b, the gate
- [ ] 2.1 F8-T1 timer row and G1 mutants
- [ ] 2.2 F8-T2 sender/reader row and G2 mutants
- [ ] 2.3 F8-N1..N4 retry rows (red first), then `--retry 2 --retry-max-time 60` on both reads, with the comment
- [ ] 2.4 `cgread` control row; fold F8-24 and `r_f824`; notes on F8-9 and F8-23
- [ ] 2.5 `MIN_CASES` from a measured run; two new affected-path entries

## 3. Item 5, the holders lock
- [ ] 3.1 `bastion.test.sh`: reader-agreement rows (red on today's regex)
- [ ] 3.2 `bastion-jump-locals.tftest.hcl`: the strict expression

## 4. Item 6a, sandbox pins
- [ ] 4.1 `sandbox_ok`, PASS rows and G5 mutants; `MIN_CASES` from a measured run

## 5. Items 8a, 8e and 9
- [ ] 5.1 `scheduled-inngest-health.yml` comment
- [ ] 5.2 `bastion-connector.test.sh`: host-independent `not_installed` row and its control
- [ ] 5.3 `tunnel-connector-census.test.sh`: `census_callers`, four-file list, G7 mutants; affected-path classification

## 6. Finish
- [ ] 6.1 Run the suites named in the acceptance criteria
- [ ] 6.2 PR body: Item Table, live-bytes statement, merge effects, `Ref #13918`
- [ ] 6.3 Post the deferred comment on #13918 and link it from #12868
- [ ] 6.4 Do not merge or arm auto-merge until the operator's typed go for the merge
