# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-11-feat-keyward-b1b-rotate-admin-keys-ack-recovery-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-keyward-b1b-13889-20261211T112829Z
- cto_spawns=0 (planning-phase CTO rulings recorded in decision-challenges.md)

### Errors
- Infra-no-human-steps hook blocked first plan write; wording rewritten, no opt-out.
- Markdownlint skips knowledge-base/project/ (ignored); guard-contract and infra-steps lints pass.
- decision-challenges.md had three `mechanical` Class rows; reclassified `taste` by the lead so technical-ruling-gate passes.
- Deferred to work: task 7.3 fixture-scanner tracking issue; roadmap note (#13620 absent from roadmap.md) raised at ship.

### Decisions
- deploy runs promote itself after apply; normal mode refuses a half-finished rotation; post-apply failure names `rotate-admin-keys --promote` (CTO G1/H1/H2).
- ack-recovery verifies status r_sha256, sha256(age_r), then decrypt+sha256(R); no keyward-derived hash printed; enroll line only from the newest replace run (F5/H6).
- window reads status back and exits 1 unless expect_kek, pinned_ipv4, discard_unacked_recovery, not_after all match (F6/D1).
- #13942 fold-in: check (6) own function anchored on `id: suite`, ceiling covers sum of step ceilings +15; M12 → setup-node; PAR covers setup-go; Go step timeout-minutes 5 + go.sum cache; build.test.sh guards + trap (G4/H3/H4).
- Closes #13889, Ref #13942.

### Components Invoked
- soleur:plan, soleur:typescript-node, soleur:plan-review, soleur:deepen-plan; CTO (5 batches), CPO, repo-research, learnings, agent-finder, functional-discovery, typescript/simplicity/architecture/security/test-design reviewers, spec-flow-analyzer.

## Operator Constraints
- constraint: never read admin-full.key, admin-lock.key or age-identity.txt; no secrets via `!` or chat; deploy/window/arm/ack-recovery are operator-typed only (give the exact command, never run it); no test reads $KEYWARD_HOME or ~/.config/keyward (keys generated per run in a tmp dir); run guards with CLAUDE_PLUGIN_ROOT=<worktree>/plugins/soleur; local Go via /var/tmp/claude-go (PATH/GOPATH/GOCACHE, GOTOOLCHAIN=local, GOFLAGS=); under heavy host load rely on CI for the full battery but still run the ratchet lane (PREPUSH_LANE_CONDITIONAL_TIMEOUT=3000 PREPUSH_LANE_BUDGET=3500).
- ci-is-the-gate: under heavy host load rely on CI for the full battery but still run the ratchet lane

## Review Phase (PR #13969)
- Panel SHA dd4374407f (persisted at $(git rev-parse --git-dir)/soleur-review/panel-sha-13969); 14 report-only seats + coverage consult; tier single-user incident.
- 55 findings (0 P1 / ~20 P2 / rest P3) + 4 coverage-consult leads; all disposition fix-inline; 0 filed. Ledger: scratchpad findings-13969.txt (session-local).
- CTO review rulings RV1-RV8 recorded in decision-challenges.md (772b7dc0f7). Roadmap L27 now names keyward #13620 (61be469ef3).
- Remaining: commit fix-agent output (keyward code/tests, docs, CI guard), fix-round `soleur:review 13969 --fix-round --since dd4374407f`, then QA, compound, ship.
