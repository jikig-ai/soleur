---
title: GitHub App callback URL audit runbook
date: 2026-05-04
owners: engineering/ops
applies_to:
  - https://github.com/organizations/jikig-ai/settings/apps/soleur-customer
  - apps/web-platform/server/inngest/functions/cron-oauth-probe.ts
  - apps/web-platform/test/oauth-probe-contract.test.ts
related_issues: [1784, 3183, 14428]
related_prs: [3181]
---

# GitHub App callback URL audit runbook

Since `#14428` (`ADR-350` Amendment `2026-12-23`), user GitHub OAuth is decoupled
off the privileged internal ops App (`soleur-ai`) onto the public least-privilege
customer App `soleur-customer` (client_id `Iv23lifGzTlhd7BKUF8c`), so `soleur-ai`
can be restricted to Private ("Only on this account") without locking out external
founders. `soleur-customer` serves **both** of our GitHub OAuth flows:

- **Flow A — Supabase-mediated SSO.** `signInWithOAuth({provider:"github"})`.
  Effective `redirect_uri` is whatever Supabase advertises:
  - `https://api.soleur.ai/auth/v1/callback` (custom-domain, healthy state)
  - `https://ifsccnjhymdmidffkzhl.supabase.co/auth/v1/callback`
    (canonical, advertised during custom-domain re-provisioning)
- **Flow B — `/api/auth/github-resolve`.** App-direct OAuth used by
  email-only users on `/connect-repo` to discover their GitHub username.
  `redirect_uri` = `https://app.soleur.ai/api/auth/github-resolve/callback`.

Therefore the App's "Callback URL" textarea MUST contain ALL THREE
entries, one per line. Losing any one entry breaks the corresponding
flow with a GitHub-rendered error page:

> The `redirect_uri` is not associated with this application.

Both healthy and failing states return HTTP 200 — only the response body
distinguishes them. The Inngest cron `cron-oauth-probe`
(`apps/web-platform/server/inngest/functions/cron-oauth-probe.ts`) greps
for `redirect_uri is not associated` against every registered URL every
hour; this runbook is the operator-side companion to that probe.

## Required callback URLs (production)

```text
https://app.soleur.ai/api/auth/github-resolve/callback
https://api.soleur.ai/auth/v1/callback
https://ifsccnjhymdmidffkzhl.supabase.co/auth/v1/callback
```

For local-dev convenience the textarea MAY also include
`http://localhost:3000/api/auth/github-resolve/callback` and
`http://localhost:54321/auth/v1/callback`. These are NOT required for
prod and are flagged by the probe as "noise but not failure" if absent.

## Audit procedure

### 1. Read the current state (Playwright MCP first; xdg-open as fallback)

The read step is fully agent-driveable — only the Update click needs an
operator (CSRF). Try Playwright MCP first per `hr-never-label-any-step-as-manual-without`:

```text
1. mcp__playwright__browser_navigate
   url: https://github.com/organizations/jikig-ai/settings/apps/soleur-customer
2. mcp__playwright__browser_snapshot — confirm "Identifying and authorizing
   users" heading is visible
3. mcp__playwright__browser_evaluate — capture the textarea contents:
   () => document.querySelector('textarea[name="integration[callback_urls]"]').value
4. Compute byte count: contents.length (UTF-8) or wc -c via shell
5. Post both verbatim contents AND byte count to the tracking issue
```

If Playwright MCP is unavailable (CLI session, sandboxed environment),
fall back to operator-manual via:

```bash
xdg-open 'https://github.com/organizations/jikig-ai/settings/apps/soleur-customer'
```

Navigate to **Identifying and authorizing users → Callback URL** and
capture the textarea contents verbatim. Paste into the tracking issue
along with the byte count: `wc -c <<<"$contents"`.

The byte count is the forensic anchor — future drift comparisons use it
to detect whitespace/case-only changes that visual review would miss.

### Required Doppler prd secrets (Probe + audit dependencies)

Since TR9 PR-3 (#4211) migrated the probe to the Inngest substrate, these
inputs are sourced from Doppler `prd` (not GitHub workflow secrets):

| Doppler secret | Sourced from | Set via |
|---|---|---|
| `OAUTH_PROBE_GITHUB_CLIENT_ID` | Doppler `prd.GITHUB_CLIENT_ID` | `doppler secrets get GITHUB_CLIENT_ID -p soleur -c prd --plain \| doppler secrets set OAUTH_PROBE_GITHUB_CLIENT_ID -p soleur -c prd --no-interactive` |
| `SUPABASE_PROJECT_REF` | CNAME of `api.soleur.ai` (canonical 20-char ref) | `dig +short +time=3 +tries=2 CNAME api.soleur.ai \| sed -E 's/\.supabase\.co\.?$//' \| head -1 \| doppler secrets set SUPABASE_PROJECT_REF -p soleur -c prd --no-interactive` |

Use direct pipe (no `printf '%s' "$(...)"` wrapper) so the value never
appears in `/proc/<pid>/cmdline` or shell history.

### 2. Diff against the required list

The required list is in this runbook (above). Compare line-by-line:

- **Trailing slash matters.** GitHub treats `…/callback` and
  `…/callback/` as different URLs (path-prefix matching is from the
  registered URL forward, not the other direction).
- **Scheme matters.** `http://` ≠ `https://` even on localhost.
- **Host case matters** in some setups; preserve the source-of-truth
  spelling.

### 3. Apply the diff (operator click)

Add any missing entries — one per line. Confirm "Request user
authorization (OAuth) during installation" is checked. Click **Update**
(CSRF-protected; agent shells cannot auto-submit).

### 4. Verify via probe

Trigger the Inngest manual-retry event over HTTP (no SSH — see `soleur:trigger-cron`):

```bash
TOKEN=$(doppler secrets get INNGEST_MANUAL_TRIGGER_SECRET -p soleur -c prd --plain)
curl -sS -X POST https://app.soleur.ai/api/internal/trigger-cron \
  -H "Authorization: Bearer $TOKEN" -H 'content-type: application/json' \
  -d '{"event":"cron/oauth-probe.manual-trigger"}' -w '\n%{http_code}\n'
unset TOKEN

# Watch the Sentry monitor for the resulting heartbeat (≤2 min).
curl -s -H "Authorization: Bearer $SENTRY_AUTH_TOKEN" \
  "https://de.sentry.io/api/0/organizations/jikigai-eu/monitors/scheduled-oauth-probe/checkins/?limit=2" \
  | jq -r '.[] | "\(.dateCreated) \(.status)"'
```

The most-recent check-in status must be `ok`. If it's `error`, the
`[ci/auth-broken] Synthetic OAuth probe failed` tracking issue body will
name the specific URL still failing — re-open the dashboard and double-
check that line for invisible characters (Unicode hyphens, NBSP, zero-
width joiners — common when copy-pasting from chat).

### 5. Close the tracking issue

Per `/ship` Phase 7 Step 3.5 callback-URL audit anchor, the closing
comment MUST contain ALL THREE fields:

1. The verbatim `redirect_uri` value(s) verified — paste each registered
   callback URL byte-for-byte.
2. The workflow run ID showing the probe ran green AFTER the dashboard
   change (URL of the form
   `https://github.com/jikig-ai/soleur/actions/runs/<id>`).
3. The byte count of the GitHub App's Callback URL textarea contents.

A close attempt without all three fields is workflow non-compliance per
`wg-when-fixing-a-workflow-gates-detection`. This is the gate that was
absent for #1784 (closed without verified second remediation) and led
to recurrence in #3183.

## Rollback

GitHub does not version the Callback URL field. Rollback is "remove the
new entry, re-add the previous one verbatim from the issue body
forensic snapshot, click Update, re-run probe."

## Common operator mistakes

| Mistake | Symptom | Fix |
|---|---|---|
| Trailing slash inconsistency | Probe fails on one URL only | Match the source-of-truth spelling exactly |
| Pasted with leading/trailing whitespace | Same | GitHub trims, but the byte count tells you if a manual edit drifted |
| Removed the canonical `supabase.co` URL "because we have a custom domain" | Flow A breaks during the next custom-domain CNAME re-provision (silent until then) | Restore. The custom-domain advertisement is not guaranteed; canonical is the durable fallback. |
| Rotated `GITHUB_CLIENT_SECRET` "to be safe" | None — secret rotation does not affect callback URL registration | Rolling the secret is harmless but extends MTTR. Do not cargo-cult. |
| Edited the wrong App (an old OAuth App vs. `soleur-customer`) | Probe stays red after Update | Verify via `soleur-customer` App-JWT `GET /app` — `client_id` must match `Iv23lifGzTlhd7BKUF8c` |

## Zero-downtime OAuth decoupling & ops App Make-private sequence (`#14428`, O1)

1. In `soleur-customer` settings (GitHub sudo-mode 2FA, no REST API), register all three canonical callback URLs above, verify Account permission **Email addresses** matches `soleur-ai`'s live setting (without granting extra keys that diverge from `apps/web-platform/infra/github-app-customer-manifest.json`), generate an OAuth client secret, and spot-check the `Soleur Customer` authorize screen.
2. Update Doppler `soleur/prd` (`GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`, `OAUTH_PROBE_GITHUB_CLIENT_ID`), apply the Supabase Auth GitHub provider update via `doppler run -p soleur -c prd -- env PROJECT_REF=ifsccnjhymdmidffkzhl apps/web-platform/supabase/scripts/configure-auth.sh --github-oauth-only`, redeploy/restart `web-platform` via the standard CI deploy workflow (no SSH) so Flow B (`/api/auth/github-resolve`) and `cron-oauth-probe` load the updated env vars, trigger BOTH `cron/oauth-probe.manual-trigger` and `cron/github-app-drift-guard.manual-trigger` via `POST https://app.soleur.ai/api/internal/trigger-cron` (`soleur:trigger-cron`), confirm both monitors report green (`client_id_mismatch` and `github_oauth_supabase_client_id_mismatch` cleared), and confirm live Flow A (private-email GitHub login) and Flow B (`/api/auth/github-resolve`) succeed.
3. Run `scripts/restrict-ops-github-app.sh --stage audit`, then with explicit authorization run `--stage prune-external --apply`, followed by `--stage pre-private-check` (must exit `0` before proceeding).
4. In `soleur-ai` Advanced settings (GitHub sudo-mode 2FA), select **Make private** ("Only on this account"), then run `scripts/restrict-ops-github-app.sh --stage verify-private` (must exit `0`) and trigger both `cron/github-app-drift-guard.manual-trigger` and `cron/oauth-probe.manual-trigger` via `POST https://app.soleur.ai/api/internal/trigger-cron` (`soleur:trigger-cron`).

## Cross-references

- `/ship` Phase 7 Step 3.5 — Callback URL audit anchor and closure gate
  (`plugins/soleur/skills/ship/SKILL.md`).
- `apps/web-platform/test/oauth-probe-contract.test.ts` — sentinel
  string + required-paths assertions; refresh in lockstep with this
  runbook if GitHub rewords its error page.
- `oauth-probe-failure.md` — runbook for `github_oauth_*_unregistered`
  and adjacent failure modes.
- `knowledge-base/project/learnings/integration-issues/2026-05-04-github-app-callback-url-three-entries.md`
  — the underlying invariants (single client_id, three callback URLs,
  body-grep load-bearing).
