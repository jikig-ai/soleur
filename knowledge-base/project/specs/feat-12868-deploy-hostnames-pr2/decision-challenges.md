# Decisions, #12868 step 4 PR 2 (PR #15026)

| Question | Class | Ruling |
|---|---|---|
| R1: a per-host red skipped the SSH stage, which repairs web-2 and delivers to web-1 | technical | Ruled by CTO agent, 2026-12-30: the per-host checks run in their own step `tunnel_verify_hosts`, after the SSH stage and before the heartbeat step, only when `tunnel_verify` succeeded. They still fail the job. No reason stops the SSH stage. |
| R2: a half-finished first apply leaves Access births pending, and later applies halt without `[ack-deploy-policy]` | technical | Ruled by CTO agent, 2026-12-30: document the recovery (a reviewed commit touching an apply path, with the ack alone on a line). No ack input on the dispatch. A tainted Access object needs a new ruling. |
| R3: `web1-host-replace.yml` accepted exactly four ingress rules | technical | Ruled by CTO agent, 2026-12-30: fix both copies here: six rules, exact hostnames, each on its own host with `deploy.`'s TLS checks. Not covered by the #14408/#14414 hold. |
| R4: static app-per-hostname check, a tokenless read of `deploy.`, and retries | technical | Ruled by CTO agent, 2026-12-30: add all three. Tokenless 000/5xx retries to the time limit, then `unreachable`. A signed read may repeat once per host, only for 000 or a `machine-` id. |
| R5: the ADR-346 rollback names only `deploy.` | technical | Ruled by CTO agent, 2026-12-30: dated amendment: the rollback removes both per-host rules and their checks. Re-cutting the stale branch is #15029 and blocks PR 3. |
