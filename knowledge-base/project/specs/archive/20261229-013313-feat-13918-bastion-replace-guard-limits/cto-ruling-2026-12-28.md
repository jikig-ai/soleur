# CTO ruling, 2026-12-28: work before the next bastion replace

Read at origin/main 36216b4000. Replaces the unrecorded 2026-12-27 ruling (one replace, item 4 aboard, lookback first).

## Order
1. PR G (guard PR, Ref #13918): 72 h lookback, replace-guard limits 1 to 5, limit 6 message, matching runbook and bastion-boot-verify.sh wording.
2. PR 1 (#12868): origins, start rule, probe record, alert, replace-route checks, ClientAliveInterval 300/2. Built on PR G.
3. Bastion replace: plan_only, then real. Owner's typed go on the exact command each time.
4. PR 2, then PR 3, as planned.
5. Separate bastion PR before 2027-01-17: #14823, plus item 6b if its test exists.

Why separate: PR 1's revert path is a second replace, and reverting PR 1 must not remove the stronger guard.

## PR G
- 72 h: fix. statsPeriod, abort text, runbook, jump-flip-preflight wording, tests. Tighten the timer check so one lost send still fits (2 x 24 h + 1 h < lookback).
- Limit 1 (no id): fix, not a plain refusal (ADR-327 keeps re-birth of a bastion with a dead connector possible; _bbv_connector_guard uses the same guard before powering off a not-ready new server). For a bastion target with 2+ holders, one live connector and no id, PASS only if Hetzner reports the pinned server `off`, or the live connector's run_at is before that server's Hetzner `created`. Otherwise, or if either value is unreadable, refuse as IDENTITY UNKNOWN. Check `off` before the Sentry read (also the way out of limit 6). Rewrite row F8-31, which pins today's PASS.
- Limit 2 (listed twice): fix. If all ids are readable, count distinct ids in both _bhrg_cg_judge and bastion_connector_guard; one distinct id is judged as one connector. Two entries with an unreadable id still pass (F8-18).
- Limit 3 (no conns): fix in the guard only, not the shared classifier. If the count is 0 or 1 and any entry lacks a conns array, refuse as CENSUS UNREADABLE. `conns: []` stays not live.
- Limit 4 (missing columns): fix. A returned row with missing or null stage, host_name, host_id, timestamp or detail gives unread, cause=columns_missing. A present detail without an id is still skipped (F8-R4).
- Limit 5 (same second): fix. `ra > bt` becomes `ra >= bt`, plus a tie row.
- Limit 6 (100+ sends): accept; it refuses. Name the restart loop and the power-off remedy in the message.
- Accepted: a dead connector still listed under a different id; vendor clock skew.
- Verify while building: Cloudflare's live answer carries run_at.

## Item 4 (metrics): out of PR 1, and no longer gates the after-read
Off-host proof exists: web-1's SOLEUR_WEBHOOK_TLS_HEALTH row logs peer_sessions=<ip>:<n>. After-read: run READY; new connector_id is one of exactly two live ids; versions_ok and pq_strict; tunnel_origin_probe for the new host_id names nothing missing; no connector warnings; 10 dials each of deploy., ssh., registry.; at least one web-1 row 17+ minutes after READY shows 10.0.1.70:<n>. PR 2 waits for that row. It proves deploy. only.

## Riders
6b out. #14823 out, and it must not merge between PR 1's merge and the replace. ClientAliveInterval in (PR 1).

## PR 1 plan corrections
- bastion-runcmd-rehearsal.test.sh C1_PROBE_WANT follows the new record format, within 200 bytes.
- bastion.test.sh probe_ok: keep "every origin in the lock is dialled", change the output check.
- bastion-connector.test.sh: registry-only-down becomes a pass with a named warning.
- bastion-jump-locals.tftest.hcl: with no web-1 the origins count is 4, not 1; DEPLOY_ORIGIN must render safely when web-1 is absent.
- Replace-route connector checks run as a step after READY: they fail the run but never power off a READY host.
- The replace also delivers cloudflared 2026.12.0; CI never starts the real binary.

## Before the real replace
PR G and PR 1 on main with green applies; plan_only passed on that commit; two distinct live ids, one equal to the bastion's latest sent id; web-1 :9443 and :22 and web-2 :9443 healthy; jump on web-1; no release, redeploy, apply or host replace running, and none merged until the census reads two again; owner's typed go.

## Not verified
run_at in the live Cloudflare answer; web-2 :9443 from the bastion; the real cloudflared 2026.12.0 starting on the bastion.
