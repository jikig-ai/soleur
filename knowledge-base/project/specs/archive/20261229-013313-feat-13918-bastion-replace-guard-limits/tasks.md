# Tasks: close the replace guard's known limits (#13918, PR #14902)

Plan: `knowledge-base/project/plans/2026-12-28-fix-bastion-replace-guard-limits-plan.md`. Rows, texts and mutants are defined there.
Rulings: `decision-challenges.md` beside this file. `Ref #13918`, never `Closes`.

## 1. Rows red
- [x] 1.1 Extend the stand-ins ("Stand-ins to extend first"): the state stub logs `state $*`; an opt-in clock log in `cglive` for bastion rows; `cg_at` logs `date`; `cgread` keeps stderr
- [x] 1.2 Add the F8 rows of "Test Scenarios"; rewrite F8-31; update the bastion call lists; F8-R1, F8-R3 and F8-T1-M7 to `72h`
- [x] 1.3 Confirm each new row fails on today's guard for its own reason

## 2. Guard (`tests/scripts/lib/bastion-host-replace-gate.sh`)
- [x] 2.1 D1 `_bhrg_cg_count`, used by the verdict and the judge
- [x] 2.2 D2 `_bhrg_cg_server_state` and the shared server-list helper
- [x] 2.3 D3 the verdict order and the `<server-state>` argument; per-entry `run_at` check, `// empty` removed
- [x] 2.4 D5 `ra >= bt`
- [x] 2.5 D8 the `run_at` log line
- [x] 2.6 D4 `statsPeriod=72h` and `columns_missing`, with the row in `scripts/sentry-events-dataset-pins.test.sh`
- [x] 2.7 D7 guard messages and the F8 header
- [x] 2.8 Handle `conns_missing` above the unchanged line that G4-M1 anchors on
- [x] 2.9 D6 `id_timer_check`; the mutants marked S; `MIN_CASES` and the F8-H1 floor

## 3. Wording outside the guard
- [x] 3.1 `scripts/lib/bastion-boot-verify.sh`: refused_connector_guard texts and the two "power off" texts, rows first; raise its `MIN_CASES`
- [x] 3.2 `scripts/jump-flip-preflight.sh` header and token; S1, S4 and the `columns_missing` row

## 4. Documents
- [x] 4.1 Find the documented read that returns the bastion's sent ids (`sentry-issue.sh` cannot) Settled: the organization events read with `SENTRY_ISSUE_RO_TOKEN` over 90 days, now in the runbook (13 rows, two servers, read 2026-12-28)
- [x] 4.2 Runbook: both tables, the power-off paragraph, "Not-ready birth", "Cancelled mid-run", "The drain"
- [x] 4.3 ADR-327 addendum; ADR-289 dated note

## 5. Checks
- [x] 5.1 One at a time: gate suite (recorded 56 s; over 300 s at load 50), boot-verify (13 s), dataset pins (2 s), `shellcheck`, `c4-count-parity`
- [x] 5.2 `scripts/jump-flip-preflight` (last measured 509 s): once, in the background, after its last edit; or CI's required `test` check on the pushed head
- [x] 5.3 The acceptance criteria greps (AC5 to AC7)

## 6. At ship (owner's typed go for every merge)
- [ ] 6.1 PR body: `Ref #13918`, no closing keyword  (checked on the live PR after this file is archived)
- [ ] 6.2 One comment on #13918: what landed, the "Left out" list, the workflow texts due in #12868 PR 1, the three census page texts that say 48 h (`scheduled-inngest-health.yml` 2141, 2168, 2234)
- [x] 6.3 Carried into #12868 PR 1, which edits the same files, and named in the 6.2 comment (review of #14902: V-1 to V-3 from the verification pass, P3 wording; V-4 to V-7 from the final completeness check):
  - V-1: the runbook explains `?` in the guard's `run_at` line (an entry without one readable client_id, which may be the live connector listed again, so the refusal prints `run_at unread`); ADR-327 lists that refusal under "Accepted false refusals"
  - V-2: `_BBV_ADVICE` and its test drop "still" from "web-2's connector is still live"
  - V-3: "Restoring web-2's connector" gives the drain's full command (`cf-lb-overlay.yml`, `confirm=UPDATE-GA-LB-POOL`; it is in `cf-lb-a-record-gaplessness-verify.md`)
  - V-4 (P2, before the replace): a web host replace passes on a 90-day exact match of the live id from the current bastion server; the circular remedy texts go. Design and tests: `cto-ruling-2026-12-28-review.md`, addendum 2026-12-29
  - V-5 (before the replace): the two unreadable-census refusals offer the power-off only when every live entry shows a full id and each passes the check, else the owner
  - V-6 (before the replace): after 25 h without a send, `IDENTITY STALE` and its row name the power-off section
  - V-7 (before the replace): the 90-day check's control uses the oldest sent id, and `SHOWN` also needs that row to predate the live connector's `run_at`, unless proof 1 holds
