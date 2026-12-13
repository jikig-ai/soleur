# Phase 0.2 readback: `webhook_tls_probe_silent` host pin and scalar replay

Date: 2026-12-13, about 11:33Z. Read-only. Command shape:
`doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh "<raw SQL>"`, hot table
UNION ALL the s3 archive arm. No production write.

## (a) Split count, last 3 h, rows whose `raw` mentions `SOLEUR_WEBHOOK_TLS`

```json
{"n_rows":35,"n_health_ident":35,"hosts":["soleur-web-platform"],"msg_types":["String"],"idents":["webhook-tls-health"]}
```

- `host_name` is `soleur-web-platform`. The D5 pin stands as written.
- `JSONType(raw,'message')` is `String`, not `Object`. The alert SQL therefore reads
  `JSONExtractString(raw, 'message')` directly, with no `JSONType(...) = 'Object'` filter.
- Every matching row in the window carried `SYSLOG_IDENTIFIER = webhook-tls-health` (no
  `doppler` quoting rows in this 3 h window).

## (b) Alert scalar over the last four 900 s windows (expected 0)

The alert's exact WHERE clause:
`SYSLOG_IDENTIFIER = 'webhook-tls-health' AND host_name = 'soleur-web-platform' AND startsWith(message, 'SOLEUR_WEBHOOK_TLS_HEALTH ')`,
scalar `greatest(toInt64(1) - toInt64(count(DISTINCT host_name)), 0)`.

| window (UTC) | value | rows |
|---|---|---|
| 11:17:56 - 11:32:56 | 0 | 3 |
| 11:02:58 - 11:17:58 | 0 | 3 |
| 10:48:00 - 11:03:00 | 0 | 3 |
| 10:33:01 - 10:48:01 | 0 | 3 |

## (c) Same scalar with an impossible conjunct (`host_name = 'impossible-host-zz9'`), expected 1

| window (UTC) | value | rows |
|---|---|---|
| 11:18:03 - 11:33:03 | 1 | 0 |
| 11:03:05 - 11:18:05 | 1 | 0 |
| 10:48:07 - 11:03:07 | 1 | 0 |
| 10:33:08 - 10:48:08 | 1 | 0 |

A fully dark window evaluates to 1 (the aggregate without `GROUP BY` always returns one row).
This proves the SQL half of P4. Evaluator delivery is inherited from ADR-218, not measured here.

## Phase 0.3 to 0.6 findings (PR 2b work phase, 2026-12-13)

- **0.3 overlap:** #14048, #14049 and #13944 are open and unmerged. PR 2a is not merged yet, so this branch rebases
  after it. The `reinstall_generation` remediation that the `webhook_tls_probe_silent` runbook row names lands with PR 2a.
- **0.4 `:9000` census:** 84 hits in 39 files. The must-change set (tunnel, verify script and its fixtures,
  `bastion.tf` origin row, `bastion-connector-origins.lock`, the bastion connector and holder-swap tests, the argv-bearer
  fixture, the workflow email and the two ledger rows) moved to `:9443`. Every must-stay hit is the web-host peer
  fan-out (`ci-deploy.sh` / `cat-deploy-state.sh`), `webhook.service`, the terminator's own `connect 127.0.0.1:9000`,
  the `firewall-9000-deny` suite, or comments about them. Those are #14081's scope. The remaining numeric `9000` hits
  are unrelated (timeouts, ports of other services).
- **0.5 web-2 replace behaviour (Risk 4):** `hcloud_server.web` has no `create_before_destroy`, and the replace
  workflow destroys before it creates, so the old web-2 is not kept. A replacement that fails `STAGE=webhook_tls_ca`
  now exits 1 before cloudflared starts. The boot trail records the fatal stage event, and the recovery is another
  web-host replace. The deploy route survives because the F8 `connector-guard` refuses to replace the sole live
  connector. No new issue was filed (see the PR 2b report's deviations).
- **0.6 bastion-host-create gate:** `tests/scripts/lib/bastion-host-birth-gate.sh` (and the replace gate) count only
  actions other than `no-op` / `read` as out of scope. The unchanged `webhook_tls` resources plan `no-op` in a bastion
  dispatch, and existing rows (birth gate H2, replace gate 3c) already cover unrelated no-ops. No new gate row is needed.
  Residual: a non-no-op change to a `webhook_tls` resource would block a bastion dispatch, which is the intended behaviour.

## Bastion off-render identity (D4)

The connector-off render of `bastion-cloud-init.yml` is byte-identical to the render at
`git merge-base origin/main HEAD` (`454c622548`). Both templates, with every `%{ if bastion_tunnel_connector ~}` block
stripped by `bastion.test.sh`'s own `strip_blocks` regex, `cmp` equal (6 blocks each). Guard 1 (`off_ok`) proves the off
render equals the stripped template's render, and `CONN_ART` now bans `webhook-tls-ca` from the off render. A committed
merge-base `cmp` row was not added, because it would red every later PR that legitimately changes the off render.

## Rollback rehearsal (CPO-6)

A scratch detached worktree at the PR 2b head, with the partial revert applied (`tunnel.tf`, the verify script, the
lib, their fixtures, the argv-bearer fixture, the bastion origin row and lock, and the holder-swap fixtures restored to
the merge-base) and the alert pair and fail-closed bootstrap kept:

- `verify-tunnel-ingress-origin-infradir.test.sh`: rc=0 (`OK`). The pre-cutover `http://…:9000` verify script and
  its fixtures stand on their own once the cutover hunks are reverted.
- `betterstack-alert-structure.test.sh`: the census rows passed (24 alerts, 24 explorations, floors 24), and the run
  then hit the 500 s `timeout` (rc=124) on a host at load average 30-50. The suite reads only
  `betterstack-logs-alerts.tf` and the workflow, both unchanged by the partial revert. On the PR 2b head the full suite
  exits 0. So the kept alert pair stays valid after the revert.
- The revert touches 11 files (+38 / -308) at `c27cc98907`. The kept files are the alert pair with its `-target` lines
  and the fail-closed `STAGE=webhook_tls_ca` (`WTLS_ABSENT` count 0). The ledger, ADR and C4 hunks were committed after
  that head, so the rehearsal did not cover them. A real revert restores them as text only (no test reads them for
  behaviour; `lint-encryption-posture.py` accepts both row shapes).
