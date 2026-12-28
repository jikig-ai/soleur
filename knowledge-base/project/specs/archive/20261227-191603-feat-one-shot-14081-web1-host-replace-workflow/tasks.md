# Tasks — `feat-one-shot-14081-web1-host-replace-workflow` (`Ref #14081`)

- [x] Extend `scripts/lib/command-manifest.py` with closed semantic allowlists for `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, and `UNPAUSE` (keeping `LISTENER_HANDOFF` fail-closed) + attestation/evidence cross-bindings.
- [x] Extend `tests/scripts/test-command-manifest.sh` with positive, negative, non-reuse, and `cmp -s`-verified mutation tests for the 4 new phases + `LISTENER_HANDOFF` fail-closed test, raising `MIN_CASES=185`.
- [x] Create `.github/workflows/web1-host-replace.yml` (manual `workflow_dispatch`-only, AP-024 `preview` + read-only `verify`, zero `secrets.*`, zero Terraform/SSH, G8-compliant live freeze containment, Vehicle #2 gate wiring + post-R semantic plan gates, `if: always()` scratch shredding).
- [x] Create `tests/scripts/test-web1-host-replace-workflow.sh` (structural + `cmp -s` mutation + real extracted YAML step behavioral tests across all 9 phases, `MIN_CASES=62`).
- [x] Register `tests/scripts/web1-host-replace-workflow` in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `.github/workflows/infra-validation.yml`.
- [x] Update `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` (§3.4 & Gate G4 status).
- [x] Run full local test & lint battery + multi-seat review + CLO M6 compliance re-review + fix-round verification, archive KB artifacts, and ship PR `#14826`.
