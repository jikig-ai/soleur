# PR 2a baseline readback (AC5b, plan P.3)

Date: 2026-12-13, read at 19:07Z. Read-only. No production write.

## What landed

- PR #14086 merged at 2026-12-13T18:29:38Z as `1c60db16573d6b7f05513cca0f6fea64269e95b5`.
- Deploy arm 49147494431: `DEPLOY=success CI=success MATCH=exact`. `deploy-arm.sh served` returned `CONTAINS`, and `/health`
  reports `build_sha=1c60db1657…` with `supabase=connected`.
- Apply run 49147136746 (`apply-web-platform-infra.yml`, push on the merge commit): success. `terraform_data.webhook_tls_install`
  was replaced through `reinstall_generation` (`1 added, 0 changed, 1 destroyed`). The log has
  `WEBHOOK_TLS_INSTALL_OK bind=10.0.1.10:9443 fetch_rc=0` at 2026-12-13T18:34:20Z.
- `WEBHOOK_TLS_WEB2_VERIFY_OK` does not appear in that run, so the anchor is the install marker alone: 18:34:20Z. No other
  apply ran between the anchor and this read. The window for baseline rows opens at 18:51:20Z (anchor + 17 min).

## Readback

The runbook's pinned raw SQL (`betterstack-log-query.md` §"`peer_sessions` and `self_sessions`"), run under
`doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh`, with
`dt >= '2026-12-13 18:51:20'` (fixed time), `host_name = 'soleur-web-platform'` and
`SYSLOG_IDENTIFIER = 'webhook-tls-health'`. These are the first 3 rows on or after the window opened:

| dt (UTC) | nrestarts | tls13_ok | tls12_refused | peer_sessions | self_sessions |
|---|---|---|---|---|---|
| 18:54:31 | 0 | 1 | 1 | none | 4 |
| 18:59:33 | 0 | 1 | 1 | none | 4 |
| 19:04:34 | 0 | 1 | 1 | none | 4 |

`SOLEUR_WEBHOOK_TLS_REFUSED` rows on `soleur-web-platform` since 18:30Z: 0.

Rows before the window are context only, not baseline. They are the two rows a reinstall writes at the same moment
(18:34:19, `self_sessions=1`; 18:34:28, `2`), then 18:39 (`3`), 18:44 (`4`) and 18:49 (`5`). Every one has
`peer_sessions=none`.

## Verdict

PASS. All three rows have `tls13_ok=1`, `self_sessions>=2` and `peer_sessions=none`. The parser matches this host's real
stunnel 5.72 output, and no non-self peer completed a session before the cutover. PR 2b can rebase on `origin/main`.
