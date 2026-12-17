# Guard 1 mutation evidence: `ci-deploy.sh` `fan_out_to_peers` (#14081 PR 2a, workstream A)

Rows 1, 4, 5, 6, 8 and 9 of the plan's Guard 1 mutation matrix. Rows 2, 3 and 7 mutate `cat-deploy-state.sh` and belong to the peer-read workstream.

## Method

- The pristine post-Edit-1 `apps/web-platform/infra/ci-deploy.sh` was copied to a backup. Each mutation was applied by an anchored, count-asserted string replacement (each anchor must occur exactly once) to a scratch copy of that backup, as the plan's "Mutation (scratch copy)" column says. The tracked file was never edited. After the last row, `cmp` against the backup confirmed it was byte-identical.
- Suite: the fan-out section of `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh`, from `# #9795 (lint Rule E` through the end of the `T-14081` block. It ran with `DEPLOY_SCRIPT` pointed at the mutated copy; every row in that section reads the script through `$DEPLOY_SCRIPT`, including the awk extraction and the census. `assert_fixture_dir` was taken from test-02. `TMPDIR=/var/tmp`.
- Must-PASS control (Guard 1 harness row b): the unmodified tree runs `TOTAL=21 PASS=21 FAIL=0`.

## Rows

| # | Mutation (scratch copy) | Observed RED line (truncated) | Result |
|---|---|---|---|
| 1 | Delete `--cacert "$ca_file"` from the fan-out curl | `FAIL: T-9795-1 fan-out argv ... is not TLS 1.3 :9443 against the pinned CA, or the request/log shape is wrong (rc=0 argv: --disable --noproxy * -s -o /dev/null -w %{http_code} --` (`TOTAL=21 PASS=20 FAIL=1`) | RED |
| 4 | Add a second plaintext `curl ... "http://${peer}:9000/hooks/deploy-status"` after the compliant fan-out curl | `FAIL: T-14081-h ci-deploy.sh census: https :9443 deploy-peer sites=1 (want 1); :9000/hooks hits: 640:    curl --disable --noproxy '*' -s -o /dev/null "http://${peer}:9000/hooks/deploy-status" \|\| true`. Also red: T-9795-1 (two argv lines), T-9799-2, T-9294-1 (`curl_calls=2`) and T-14081-f (`TOTAL=21 PASS=16 FAIL=5`) | RED |
| 5 | Rename `fan_out_to_peers()` to `fan_out_to_peers_renamed()` | `FAIL: T-9795-1 ... (rc=127 argv:  log: )`: the awk extraction yields an empty `fn.sh`, so `-s fn.sh` and the one-argv-line condition both fail. Every other fan-out row is also red (`TOTAL=21 PASS=2 FAIL=19`) | RED |
| 6 | Move the CA precheck after the secret read (just before `local payload sig`) | `FAIL: T-14081-a fan-out with the CA absent did not refuse before the secret read (rc=1 curl_calls=0 jq_calls=1 log=-t fanout-test FANOUT: webhook secret unavailable (.../no-such-hooks.json) — cannot forwar)`. Rows b, c and d are red the same way (`TOTAL=21 PASS=17 FAIL=4`) | RED |
| 8 | Move the CA precheck above the self filter (F2's original order) | `FAIL: T-14081-e self-only peer list is not a silent no-op (rc=1 curl_calls=0 jq_calls=0 log=-t fanout-test FANOUT: webhook TLS CA unavailable (.../no-such-ca.pem) — cannot forward to)` (`TOTAL=21 PASS=20 FAIL=1`) | RED |
| 9 | Drop the ` via=https:9443` suffix from the accepted line | `FAIL: T-9795-1 ... the request/log shape is wrong` and `FAIL: T-14081-g3 ... (want rc 0 and 'FANOUT: peer 10.9.9.9 accepted deploy (HTTP 202) via=https:9443'; got rc=0 ... accepted deploy (HTTP 202))` (`TOTAL=21 PASS=19 FAIL=2`) | RED |

All six rows are RED, each for the reason the plan names. The tracked `ci-deploy.sh` was byte-identical to its backup afterwards (`cmp` exit 0).

## RED before GREEN (TDD record, same section against `HEAD`'s `ci-deploy.sh`)

On `git show HEAD:apps/web-platform/infra/ci-deploy.sh`, before Edit 1, the edited section ran `TOTAL=21 PASS=10 FAIL=11`. Each new or changed row was red for its named reason:

- **T-9795-1:** the argv is `-X POST http://10.9.9.9:9000/hooks/deploy-peer`, with no `--proto`, `--tlsv1.3` or `--cacert`.
- **T-14081-a/b/c/d:** the log reads `FANOUT: webhook secret unavailable`, with `jq_calls=1`. The secret was read because no CA precheck exists.
- **T-14081-e:** the self-only list returns 1 with `webhook secret unavailable`, because the secret is read before the self filter.
- **T-14081-f:** the log reads `NOT accepted (HTTP 000000)`, with no `curl_rc=` or `class=`.
- **T-14081-g1:** the log reads `(HTTP 403)`, with no `curl_rc`/`class`.
- **T-14081-g2:** the log reads `(HTTP 502000)`.
- **T-14081-g3:** the row expects the accepted line but gets `NOT accepted (HTTP 202000)`.
- **T-14081-h:** `sites=0`, and `:9000/hooks` hits line 609.

The test-02 row "fanout_peers persisted for a fan-out deploy (reason ok on a 202 accept)" was red against `HEAD`'s script: `want reason='ok', got 'ok_peer_fanout_degraded'`. The test-01 mock's peer arm matches only the `https://...:9443` URL, so `HEAD`'s `http://...:9000` dial fell through to the generic 200.
