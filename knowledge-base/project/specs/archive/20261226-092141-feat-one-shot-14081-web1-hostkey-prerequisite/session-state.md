# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14081-web1-hostkey-prerequisite/knowledge-base/project/plans/2026-12-25-feat-web1-hostkey-prerequisite-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14081-web1-hostkey-prerequisite-20261225T105256Z

### Errors
None

### Decisions
- Multi-kind manifest isolation (`hostkey_verify`): extend `scripts/lib/command-manifest.py` with `SANCTIONED_COMMAND_KINDS += {"hostkey_verify"}`, closed semantic allowlists for `HOSTKEY_PREP` and `HOSTKEY_CAPTURE`, and `--attestation-file` / `--evidence-file` JCS SHA-256 bindings; pin `--expected-kind hostkey_verify` in `.github/workflows/web1-hostkey-capture.yml`.
- AP-024 read-only workflow credential architecture: `.github/workflows/web1-hostkey-capture.yml` is strictly `workflow_dispatch`-only with credential-free `preview` separated from reviewer-gated read-only `verify` (`environment: web-platform-infra-apply`, `permissions: { contents: read, pull-requests: read, actions: read }`, zero write/Terraform/SSH/TOFU).
- Dynamic 28 web-1 / 10 web-2 HCL census derivation across all `apps/web-platform/infra/*.tf` (`ci-ssh-key.tf`, `server.tf`, `workspaces-luks.tf`) with exact set equality and 5-axis web-2 anti-substitution.
- Canonical pin-shape delegation to `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` + H1 `# fingerprint:` parity + `scripts/capture-web-1-host-key.sh` invariants; exact repo-wide CI census registrations and `BASELINE_DECLARED_PROBES` bump `128 -> 129`.
- Non-destructive prerequisite boundary: zero edits under `apps/web-platform/**`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, runtime `plugins/soleur/`, `docs/legal/**`, or `scripts/encryption-posture-ledger.json`.

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`

## Operator Constraints

- constraint: Delegate all technical forks to soleur engineering cto and legal to soleur legal clo, do not ask the operator technical questions.
- constraint: Never trigger live apply-web-platform-infra.yml push applies on merge for non-destructive prerequisite PRs, and do not touch apps/web-platform/infra/tunnel.tf while PR 14397 is open.
- constraint: Mandatory CLO compliance re-review on every future implementation PR diff before merge.
- constraint: Rely on CI for the full battery after running pre-ready repo-wide guards, token-sweep, and the pre-push ratchet lane.
- ci-is-the-gate: Rely on CI for the full battery after running pre-ready repo-wide guards, token-sweep, and the pre-push ratchet lane.
