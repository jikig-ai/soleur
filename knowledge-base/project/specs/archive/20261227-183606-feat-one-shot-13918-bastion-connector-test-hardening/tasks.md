# Tasks: bastion connector test hardening (#13918)

Plan: `knowledge-base/project/plans/2026-12-27-test-bastion-connector-test-hardening-plan.md`. Derived from the plan; the plan wins on any difference.
Rows first, then code. Commit after each phase. No live-byte file changes.

## 1. Item 3, probe/lock parity

- [x] 1.1 `bastion.test.sh`: extract the on-render nft, fake `cloudflared` and `setpriv`, `probe_ok`, PASS row and G3 mutants 1-5 (set `BCN_ENV` and `BCN_IID` too)
- [x] 1.2 `bastion-runcmd-rehearsal.test.sh`: `warning_is` mode, one PASS and four RED self-tests, `STATIC_CASES` and `MIN_CASES`
- [x] 1.3 `assert_C1` matches the exact detail built from the lock; harness error when empty or over 200 bytes
- [x] 1.4 Item 8d: both wave comments, and the one in `infra-validation.yml` (13 rows, 14 boots; 4, 4 and 5)

## 2. Items 1, 2, 7 and 8b, the gate

- [x] 2.1 F8-T1 timer row (exact `[Timer]` keys) and G1 mutants
- [x] 2.2 F8-T2 sender/reader row through `cgread`, and G2 mutants 1, 4 and 5
- [x] 2.3 F8-N1..N3 retry rows per read (red first; 503s carry the valid body), F8-R12 for `{"data":{}}`, then
      `--retry 2 --retry-max-time 60` on both reads, with the comment; the EXIT trap stops the server
- [x] 2.4 three `cgread` control lines (URL, output, rc); fold F8-24 and `r_f824`; notes on F8-9 and F8-23
- [x] 2.5 `MIN_CASES` from a measured run; two new affected-path entries

## 3. Item 5, the holders lock

- [x] 3.1 `bastion.test.sh`: rows evaluating the tftest's own expression on four fixture locks (red on today's regex);
      one `lockcase` for `02` in `tunnel-connector-census.test.sh`
- [x] 3.2 `bastion-jump-locals.tftest.hcl`: the strict expression

## 4. Item 6a, sandbox pins

- [x] 4.1 extend `tok_ok` with the four directives and the drop-in check; G5 mutants; `MIN_CASES` from a measured run

## 5. Items 8a, 8e and 9

- [x] 5.1 `scheduled-inngest-health.yml` comment
- [x] 5.2 `bastion-connector.test.sh`: host-independent `not_installed` row
- [x] 5.3 `tunnel-connector-census.test.sh`: the `git grep` caller row, four-file list, G7 mutants;
      per-directory `glob:` edges in `test-affected-paths.sh` (not `ALWAYS_ON_SUITES`)

## 6. Finish

- [x] 6.1 Run the suites named in the acceptance criteria (`scripts/jump-flip-preflight.test.sh` runs in CI only: the owner chose CI over this contended machine)
- [ ] 6.2 PR body: Item Table, live-bytes statement, merge effects, `Ref #13918`
- [ ] 6.3 Post the deferred comment on #13918 and link it from #12868
- [ ] 6.4 Do not merge or arm auto-merge until the operator's typed go for the merge
