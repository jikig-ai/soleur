# Tasks — Stage 0 Spike S3 (`#9845`)

- [x] **T0:** Worktree `feat-one-shot-9845-s3-credential-broker`, Draft PR `#14795`, pipeline tally, run-health init, CTO rulings `S1`/`S2`/`T1`–`T4`, and plan + `decision-challenges.md`.
- [ ] **T1:** Lock pre-run numeric thresholds `S3-1`..`S3-8` into `ADR-355` (`status: proposed`, `#9854` OPEN) BEFORE running live measurements (checking if PR `#14791` has merged and rebasing cleanly if so).
- [ ] **T2:** Implement self-contained quarantined S3 spike modules under `apps/web-platform/test/s3-credential-broker-spike/` (`runsc-pin.ts`, `oci-bundle.ts`, `x509-ca.ts`, `model-broker.ts`, `egress-broker.ts`, `jwt-refresh-broker.ts`, `secret-scanner.ts`, `s3-evaluator.ts`, `run-s3-live.ts`).
- [ ] **T3:** Implement offline always-on unit, integration, and Guard 1 AST quarantine/hygiene test suites (`boundary-guard.test.ts`, `model-broker.test.ts`, `jwt-refresh-broker.test.ts`, `egress-broker.test.ts`) and verify 100% pass.
- [ ] **T4:** Execute live `$0.00` `runsc` `release-20261226.0` (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`) measurement suite (`run-s3-live.ts`) on dm-crypt `ext4` `/data` and record verbatim scoreboard + broker design note in `knowledge-base/project/s3-credential-broker-spike-results.md` and `ADR-355`.
- [ ] **T5:** Run multi-seat code review, fix every P1/P2/P3 finding, and verify fix round.
- [ ] **T6:** Capture durable learning (`soleur:compound`), run full pre-push guards/ratchets/typecheck/lint/secret-scan, archive planning artifacts (`archive-kb`), and ship via `main` merge queue (`Closes #9845`, `Ref #9842, #9854`).
- [ ] **T7:** Verify deployment (`deploy-arm.sh`) and `soleur:postmerge` from a detached `origin/main` worktree, post Epic `#9842` go/no-go summary, and seal run-health ledger.
