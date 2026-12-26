# Decision challenges: #14450 runner Access token rotation

Plan: `knowledge-base/project/plans/2026-12-26-feat-factory-runner-access-token-rotation-plan.md`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1. Form of the version attribute at A1. The brief says "a literal client_secret_version = 1"; alone it fails `terraform validate` | technical | Ruled by CTO agent, 2026-12-26: neither attribute until the first bump - the create request then equals the one the sibling token proved live; both are literals when present |
| D2. Content and stages of the set | technical | Ruled by CTO agent, 2026-12-26: two update rows, admitted at `access`, `host`, `tunnel_up`, refused at `none`, plus a static guard derived from `client_secret` references - Guard 1 fails closed, the derived guard makes the PR of #14327 red early |
| D3. Version rule | technical | Ruled by CTO agent, 2026-12-26: `after > before` in `runner-plan-shape.sh`, not exactly +1; a past expiry is reported, not refused - the shape script judges both runs, and a repair after case F needs a step of 2 |
| D4. Check after the apply | technical | Ruled by CTO agent, 2026-12-26: compare the secret in state with the reviewed plan's, exit 1 when equal or unreadable - Cloudflare documents no `client_secret` in the PUT answer, so success alone proves nothing |
| D5. Repair after a failed or empty rotation | technical | Ruled by CTO agent, 2026-12-26: bump again for F and G; for E build a replace set - bumping again cannot help if the PUT never returns the secret |
| D6. New attempt after `acknowledged_before_erase` | technical | Ruled by CTO agent, 2026-12-26: fall through to the existing backoff inside the instance, one receipt step name per attempt - bounded by the deadline and replay-stable, and no person has to act |
| D7. Fields of `runner_purge_acknowledged` for an earlier receipt | technical | Ruled by CTO agent, 2026-12-26: `{ tenantIdHash, attempts: stored.attempts, receipt: "earlier" }` - the event describes the stored receipt |
| D8. Result file | technical | Ruled by CTO agent, 2026-12-26: one new file per `--apply` run in the work directory, `say` and `die` append to it, never deleted by the script - an overwritten file would lose the earlier slug |
| D9. SHIP-3 on a backend without a lock | operator (scope) | Default applied: done as the brief lists it, `-lock-timeout=5m` with a comment that it is inert. The CTO agent recommended cutting it, because `use_lockfile = false` means that no lock can be held |
| D10. Replace set now or later | technical | Ruled by CTO agent, 2026-12-26: later, only if the rehearsal shows an unchanged secret - nothing uses the token before #14327 |
| D11. One rehearsal rotation at `access`, required before #14327 | operator (production-mutating authorization) | The runbook adds the step under its own hold. Default without an authorization: the path stays "unproven live" and Apply B waits |
