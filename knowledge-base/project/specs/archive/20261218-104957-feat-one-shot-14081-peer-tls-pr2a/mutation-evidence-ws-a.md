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

## Review fix round, 2026-12-18 (TD-1/SS-3, P2-1 census, TD-2)

Prior measurement: `=== Results: 869/869 passed, 0 failed ===` (the full `ci-deploy.test.sh` run that set `CI_DEPLOY_ASSERT_FLOOR=869`).

Receipt (2026-12-18, head `5a86aa620c` plus the uncommitted fix round): `timeout 590 bash apps/web-platform/infra/ci-deploy.test.sh` did not finish. It ran twice and timed out both times (rc 124), at load 34 and then 18-22 on 16 cores. Neither run printed a `Results:` line. Both runs reached test-02 with 0 FAIL lines before the timeout. `CI_DEPLOY_ASSERT_FLOOR` is 869 -> 870 (computed, not measured): +1 row, T-14081-i. T-9795-1 and T-14081-h changed in place.

The fan-out slice of test-06 ran on its own, the same way as the Method above. It covered `# #9795 (lint Rule E` through `T-9795-2`, plus the `T-14081` block through (i), with `DEPLOY_SCRIPT` set to the tree under test. Result: `13/13 passed, 0 failed`, rc 0.

Mutants ran in an allocated sandbox (`scripts/soleur-sandbox.sh new fix-scripts-tests`), against that slice. Each row edited one sandbox file and restored it from the worktree with `cp`. The worktree was never mutated.

| Mutant (sandbox copy) | Result | Red rows |
|---|---|---|
| (a) `ci-deploy.sh`: `-s -o /dev/null` -> `-sk -o /dev/null` in `fan_out_to_peers` | RED, rc 1 | T-9795-1 (exact argv, forbidden token); T-14081-h (`curl-insecure`) |
| (b) `ci-deploy.sh`: a trailing `--tlsv1.2 --proto '=all'` after `--data-binary` | RED, rc 1 | T-9795-1 |
| `ci-deploy.sh`: a new line `curl -k "https://${ip}:9443/hooks/deploy-peer"` | RED, rc 1 | T-14081-h (`curl-insecure`, `peer-port`) |
| `scripts/cutover-inngest.sh`: a new `curl -s "http://${host}:9000/hooks/deploy"` line | RED, rc 1 | T-14081-h (`http`) |
| a new `apps/web-platform/infra/zz-new-dialer.sh` that dials `https://${x}:9443/hooks/deploy-peer` | RED, rc 1 | T-14081-h: the file joined the census on its own (files=21, `peer-port`) |

## Fix round 1, structural P2-1 / NEW-1 (2026-12-18)

T-14081-h census, rewritten:
- The hook ids now come from `hooks.json.tmpl`.
- The scan covers any depth under `infra/` and `scripts/`, over logical lines with backslash continuations joined.
- Three allowlisted dials, each counted exactly once.
- A must-fire control row runs before the real tree is judged.

Measured on the live tree: PASS over 11 files. All three sandbox mutants turn it red:
1. A new `https://…:9443/hooks/deploy-peer` dialer in `infra/scripts/`: rc 1.
2. The `-k` predicate disabled: rc 1, because the control row no longer fires.
3. A new hook id with an `http://` dialer under `scripts/sub/`: rc 1.

The control run is rc 0. Residuals not seen by the census are listed in the row's header.

CI census C8 (web-hosts-generic) now follows `name = local.web_host_name[each.key]` to the local's ternary. Measured: 87/87 on the tree. Extraction probe on mutated `server.tf` copies:
- A prefix change carries through to the resolve_host_key round-trip.
- A mismatched loop variable fails the shape check.

The ci-deploy.sh floor stays a computed 870: `timeout 1500` hit rc 124 with 0 FAIL lines under host load. The CI `deploy-script-tests` shards are the measurement.

## Rollback dry run (task 4.5, 2026-12-18, head 62a365404b)

Done in a scratch index (`GIT_INDEX_FILE`), so neither the branch nor the worktree changed: `git read-tree HEAD`, then `git diff --binary origin/main...HEAD | git apply -R --cached`, then `git write-tree`.

The resulting tree is `7fb74d869a`. That is byte-identical to the tree of the merge base, 17e35e35a1 (#14293). On that commit, `infra-validation.yml` and `Apply web-platform infra` both concluded success.

So a revert of this PR is clean and restores a tree whose suites CI already measured green. A revert applied on a later main inherits main's own state.

## CI measurement (2026-12-18, head 62a365404b)

Run 50248163950: the `deploy-script-tests` shards 1/4 through 4/4 report `PASS apps/web-platform/infra/ci-deploy.test.sh`, along with `cat-deploy-state.test.sh` and `web-hosts-generic.test.sh`.

The suite enforces `CI_DEPLOY_ASSERT_FLOOR=870` with no root skips on CI. So the full assembled ci-deploy suite ran at least 870 assertions with 0 failures there. That replaces the computed-only note above.

## Verifier P3s V-1 to V-3 (2026-12-18)

**V-1, census.** Two arms are restored, the scheme-less `${var}:9000|9443` arm and an optional quote around `-k`. Message lines are exempt from the dial arm only:
- an `echo`, `printf` or `logger` command line
- the body of a `cat >&2 <<TAG` heredoc.

The control rows (11 lines) pin both new arms and show that both exemptions fire nothing. Live tree: PASS over 11 files. Sandbox mutants in `cat-deploy-state.sh`, with control rc 0:
- `U="${p}:9000"`: rc 1
- `curl -s "-k" "$U"`: rc 1

The contract sentence is narrowed to the two trees, and dialers outside them are listed as residuals.

**V-2, key validation.** The rule is now `^[a-z][a-z0-9-]*$` (SQL-safe), no longer `^web-[0-9]+$`. `terraform test -filter=tests/jump-holder-role.tftest.hcl`: 11/11. With the `bastion` validation deleted in a sandbox, it goes red (1 failed), so the bastion test pins its own rule again.

**V-3, ca_missing annotation.** Two `assert_step_code_once` pins plus the `prg_row` `ca_missing-lever-blames-peer`. Peer-gate: 109/109, self-test rows 23.
