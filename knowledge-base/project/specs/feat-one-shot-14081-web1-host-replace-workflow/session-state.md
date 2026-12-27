# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14081-web1-host-replace-workflow/knowledge-base/project/plans/2026-12-27-feat-web1-host-replace-workflow-plan.md
- Status: complete

### Errors
None

### Decisions
- PR-2 delivers manual-only AP-024 `.github/workflows/web1-host-replace.yml` (`preview` + read-only `verify`, zero `secrets.*`, zero Terraform/SSH) and `scripts/lib/command-manifest.py` semantic allowlists for `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, and `UNPAUSE` while keeping `LISTENER_HANDOFF` fail-closed.
- Zero edits to `apps/web-platform/infra/**` or `apply-web-platform-infra.yml` push-trigger paths while HOLD is active.
- Always reference `Ref #14081` (never close Epic `#14081`).

## Operator Constraints
- Keep all live cloud and production mutations on strict HOLD unless explicitly authorized per command (`hr-menu-option-ack-not-prod-write-auth`).
- Always use `Ref #14081` in PR titles, bodies, and commits.
