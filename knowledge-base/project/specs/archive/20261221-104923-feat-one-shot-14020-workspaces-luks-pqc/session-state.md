# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14020-workspaces-luks-pqc/knowledge-base/project/plans/2026-12-21-chore-promote-workspaces-luks-pqc-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14020-workspaces-luks-pqc-20261221T083436Z

### Errors
None

### Decisions
- MINIMAL 1-file surgical ledger promotion of `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` and `pqc_status: "symmetric-256-grover-safe"` citing live `workspaces-luks-verify.yml` runs `48904602323` and `50613085740`.
- Keep `web_host.container_writable_layer` and `hcloud_volume.workspaces` at `pqc_status: "unverified"` (ADR-343 C1 weakest-row parity).
- Keep `disclosed_as` unchanged and zero edits to `docs/legal/**`.
- Use merge-base delta ACs, backticks around `[luks-monitor] OK:` log line, surgical 1-space indent JSON edit, and unquoted `web-1` (no `10.0.1.10`) to preserve `web-hosts-generic.test.sh` ratchets.

### Components Invoked
- `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`, `soleur:spec-templates`

## Operator Constraints
- Never run a host replace, terraform apply on prd, or any production-mutating command without explicit per-command go-ahead.
- Never git stash.
- Review seats never read prd credentials or run gh/doppler/ssh.
- No PQC overclaim: a ledger row flips only on measured evidence (probe output, run id).
- Out of scope: at-rest umbrella #6893 (#6897, #8620).
