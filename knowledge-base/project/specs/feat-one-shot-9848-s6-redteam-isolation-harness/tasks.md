# Tasks — `feat-one-shot-9848-s6-redteam-isolation-harness`

Plan: `knowledge-base/project/plans/2026-12-29-chore-s6-two-tenant-redteam-isolation-harness-plan.md`

- [x] **T0:** CTO binding technical rulings (`T0`–`T5`) recorded in `decision-challenges.md`
- [x] **T1:** Lock `S6-1..S6-8` pre-run criteria into `ADR-355` (keeping `status: proposed`)
- [x] **T2:** Fetch & SHA-256-verify pinned `runsc release-20261226.0` locally (`$0.00`)
- [x] **T3:** Implement quarantined S6 modules & TDD unit tests (`apps/web-platform/test/s6-redteam-isolation-spike/`)
  - [x] `runsc-pin.ts`, `canary-scanner.ts`
  - [x] `oci-and-substrates.ts` (in-process baseline + `runsc` + `bwrap` identical red-team payload)
  - [x] `claim-and-replay.ts` + `claim-and-replay.test.ts` (`T10` claim/snapshot + `T11` real `StreamReplayBuffer`)
  - [x] `repo-attacks.ts`, `broker-isolation.ts`, `kata-parked-probes.ts` + `repo-and-kata-probes.test.ts`
  - [x] `s6-evaluator.ts` + `s6-evaluator.test.ts`
  - [x] `run-s6-live.ts` (full live 3-substrate + live `claude` + `run-s5-live.ts` CLI driver)
  - [x] `boundary-guard.test.ts` + `test/helpers/real-sdk-files.ts` registration
- [x] **T4:** Run offline Vitest suite (`< 15 s`) and live `$0.00` S6 conformance suite (`runsc` + `bwrap` + `in-process` + `run-s5-live.ts`)
- [x] **T5:** Write `knowledge-base/project/s6-two-tenant-isolation-harness-results.md`, update `ADR-355` S6 measured outcome row, capture learning
- [ ] **T6:** Multi-agent review, fix findings, QA & local CI parity checks, archive KB plan/spec, ship & merge PR
