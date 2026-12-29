# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14823-bastion-cloudflared-egress/knowledge-base/project/plans/2026-12-29-infra-bastion-cloudflared-egress-2026-12-2-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14823-bastion-cloudflared-egress-20261229T102726Z

### Errors
None

### Decisions
- T1 (Option A-baseline-rule — Ruled by CTO agent, 2026-12-29): static `soleur_egress_cf_bootstrap` set + `skuid cloudflared` `tcp/443` rule inside `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-nftables.conf` after `169.254.169.254 drop`, `CF_BOOTSTRAP_HOST=api.cftunnel.com` in `/etc/soleur/bastion-egress.env`, dynamic element-only loading in `bastion-egress.sh`, hardened `bastion-lint.py`.
- T2 (Optional all-or-nothing `SKIP-CF:` — Ruled by CTO agent, 2026-12-29): runtime DNS failure/empty/`bad_answer` admits zero elements, logs `[bastion-egress] SKIP-CF: api.cftunnel.com`, exits 0; config syntax/multiplicity errors `die` before `nft -f`.
- T3 (SNI residual & systemd hardening — Ruled by CTO agent, 2026-12-29): document `skuid cloudflared` shared Cloudflare Anycast SNI residual in ADR-327, `bastion-egress.sh`, and `encryption-posture-ledger.json`; keep 4 Guard-5 directives and open tracked follow-up issue for systemd hardening.
- T4/T4a (Live host rollout — Ruled by CTO agent, 2026-12-29): do not block `#14823` merge; open tracked follow-up issue for ordered live replace (`bastion-host-replace` first verified via `tunnel-connector-census.sh`, then `web-host-replace` on `web-2` + SSH pin re-capture PR; production-mutating authorization split to `T4a`).
- T5 & Pin Target (Cloudflared `2026.12.2` + ADR/C4/Ledger — Ruled by CTO agent, 2026-12-29): bump all 17 pin sites to `2026.12.2` (Go `1.27.5`), rotate `Previous known-good pin` to `2026.12.0`, remove `TUN-11732` holdback, update `ADR-327`, `model.c4` + `model.likec4.json`, and `encryption-posture-ledger.json`.

### Components Invoked
- Skills: `soleur:plan`, `soleur:deepen-plan`
- Subagents: `learnings-researcher`, `terraform-architect`, `security-sentinel`, `cto`, `spec-flow-analyzer`, `code-simplicity-reviewer`, `architecture-strategist`, `observability-coverage-reviewer`, `test-design-reviewer`, `research`

## Operator Constraints

- constraint: Target issue 14823 selected by operator. No ci-is-the-gate token written (silent brief).
