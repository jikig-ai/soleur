# Runbook: Hosted OpenCode Cap Ledger & Reconciliation (`W09`)

- **Owner:** Data Engineering & CFO (`ARCH-07` / `OD-10`)
- **Status:** Stage-2 PR C — dark behind `FLAG_OPENCODE_OPENROUTER_BYOK=0`
- **Observability Layer Citation:** Layer 2 (`public.opencode_cap_reservations`, `public.opencode_cap_events`, `public.opencode_usage_events`), Layer 3 (`server/opencode-cap-ledger.ts` -> Sentry `feature=opencode-cap-ledger`).

## Canonical Cap Equation (`ARCH-07`)

- Settled monthly exposure contribution: `A` (`actual_micro_usd`).
- Above-reservation component within `A`: `A - R` (`above_reservation_micro_usd`).
- Headroom delta: `R - A = -(A - R)` (`headroom_delta_micro_usd`).
- Double-counting `A + (A - R)` is structurally prohibited by SQL `CHECK` constraint `opencode_cap_reservations_cfo_equation_chk` in migration `211`.

## Reconciliation States (`T29`)

1. **`RESERVED` -> `RELEASED`:** Only permitted pre-dispatch (`release_opencode_cap`). Never releases after upstream dispatch.
2. **`DISPATCHED` -> `UNKNOWN_EXPOSURE`:** Triggered when post-dispatch cost is `unavailable` or commit status is unknown. Retains `effective_exposure_micro_usd = reserved_micro_usd` and blocks subsequent new requests for the affected workspace (`unknown_exposure_blocked`) until settled.
3. **`DISPATCHED` / `UNKNOWN_EXPOSURE` -> `SETTLED`:** Calls `settle_opencode_cap` with integer micro-USD actual cost, writing the sole financial usage record in `public.opencode_usage_events`.
4. **Late Correction:** Re-invoking `settle_opencode_cap` on a `SETTLED` reservation appends a `LATE_CORRECTION` row in `opencode_usage_events` attributed to the original `billing_period_yyyymm`.

## No-SSH Diagnosis

All investigation runs read-only through Sentry, GitHub Actions, and the Supabase pooler without host logins:

```bash
# Inspect cap-ledger Sentry alerts (read-only)
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event <issue-id>

# Check recent release workflow status for migration 211 / cap-ledger deploys
gh run list --workflow web-platform-release.yml --event workflow_run --limit 5

# Read-only query for workspaces held in UNKNOWN_EXPOSURE
doppler run -p soleur -c prd -- sh -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "
  SET default_transaction_read_only = on;
  SELECT id, workspace_id, status, reserved_micro_usd, effective_exposure_micro_usd, created_at
  FROM public.opencode_cap_reservations
  WHERE status = '\''UNKNOWN_EXPOSURE'\''
  ORDER BY created_at DESC
  LIMIT 25;
"'
```
