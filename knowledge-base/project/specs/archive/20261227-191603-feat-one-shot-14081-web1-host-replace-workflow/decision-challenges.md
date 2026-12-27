# Decision Challenges — `feat-one-shot-14081-web1-host-replace-workflow`

| Item | Class | Ruling |
|---|---|---|
| Gate G4 PR-1 / PR-2 non-mutating delivery split and read-only AP-024 scope for `web1-host-replace.yml` | technical | Ruled by CTO agent, 2026-12-27: Deliver Gate G4 as two sequential non-mutating PRs with zero `apps/web-platform/infra/**` edits; PR-2 lands manual-only AP-024 `.github/workflows/web1-host-replace.yml` (`preview` + read-only `verify`, zero `secrets.*`, zero Terraform apply) plus `scripts/lib/command-manifest.py` allowlists for `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, and `UNPAUSE` while keeping `LISTENER_HANDOFF` fail-closed until post-replacement Gate G7. |
| Exclusion of live `HCLOUD_TOKEN` `stock_preflight_web1_evidence_gate` network call from zero-secret `web1-host-replace.yml` | technical | Ruled by CTO agent, 2026-12-27: AP-024 read-only `web1-host-replace.yml` holds zero `secrets.*` and verifies offline stock/placement/volume evidence metadata plus all offline Vehicle #2 replacement/recovery/freeze gates; live Hetzner stock API calls remain gated to future Tier-B actuation after G1 Layer 2 + G2 + G5 + G6 discharge. |
| Production/cloud mutation HOLD and live actuation authorization | operator (production-mutating) | Held pending verbatim per-command operator authorization after G1 Layer 2, G2, G5, and G6 discharge. |
