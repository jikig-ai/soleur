# Mutation evidence — workstream B (`cat-deploy-state.sh` Edit 2)

Ref #14081 PR 2a. This covers Guard 1 rows 2, 3 and 7 plus harness row (a), and Guard 2 rows 1-8 plus harness row (a), from the plan's Guard Contract.

Each mutation was applied to the real file in the worktree. A pristine `cp` backup was taken first. The suite then ran (`TMPDIR=/var/tmp bash apps/web-platform/infra/cat-deploy-state.test.sh`, rc captured with `> log 2>&1; rc=$?`). The file was restored with `cp`, and `diff -q` against the backup confirmed the restore after every run. All 13 restores read `restored=yes`. At the end, both files also matched the separate pristine copies taken before the first mutation.

## Baseline

| State | Result | rc |
|---|---|---|
| HEAD script and HEAD test (before any edit) | 167/167 | 0 |
| New test against the UNMODIFIED script (RED) | 162/195, 33 failed | 1 |
| New test with Edit 2 (GREEN, real tree) | 194/195, 1 failed (rc-set literal parity only) | 1 |
| New test with Edit 2, in a scratch infra copy whose `ci-deploy.sh` carries the plan's rc set | 195/195 | 0 |

The single real-tree failure is the literal-parity row. It reads `ci=''` because the `ci-deploy.sh` `fan_out_to_peers` edit, owned by another workstream, has not landed yet. Every mutation below is judged by the rows it turns red *beyond* that baseline failure.

> **Superseded 2026-12-18 (fix round 2, H-2):** the `194/195, 1 failed` real-tree row and the note that the `ci-deploy.sh` `fan_out_to_peers` edit "has not landed yet" are no longer true. That edit has landed, so the rc-set literal-parity row is green on the real tree. See the receipt under "Review fix round, 2026-12-18" below: `timeout 280 bash apps/web-platform/infra/cat-deploy-state.test.sh` printed `=== Results: 207/207 passed, 0 failed ===`, rc 0, with `MIN_ASSERTIONS` at 207. The rows above are kept as the dated record of the RED/GREEN sequence.

The RED run against the unmodified script failed for these reasons:
- The per-peer slot rows and the decoy row: the mock keys fixtures off `https://` only, so the HEAD `http://` dial finds none.
- The ARGV and census rows: there was no `https://…:9443` URL, and no `--proto`, `--tlsv1.3` or `--cacert` flag.
- The 16 rc-table rows: they carry no `curl_rc`, and there is no `tls_error` class.
- The parity row: the script has no `35|…` pattern.
- The CA-absent, symlink and precedence rows: there is no `ca_missing` and no CA precheck.

The `bad_peer` precedence row and the python3-shim positive control were green on HEAD as well. Neither depends on the change.

## Guard 1 — peer clients dial only verified TLS 1.3 :9443

| # | Mutation (real file) | Suite | New red rows |
|---|---|---|---|
| 2 | `--tlsv1.3 -k --cacert "$ca_file"` in `_peer_fetch` | 193/195 | 1: "no ARGV record carries http://, :9000, -k or --insecure" |
| 3 | `_peer_fetch` URL back to `"http://${p}:9000/hooks/deploy-status"` | 168/195 | 26: the ARGV `https://<ip>:9443` row, the census row, the no-http/:9000 row, the per-peer slot rows, the decoy row and the tls_error table rows |
| 7 | CA precheck moved below the secret/HMAC block (that block's gate becomes `if true`) | 192/195 | 2: "CA path absent → no peer curl and no python3" and "CA path is a symlink → no peer curl and no python3". The python3 PATH shim recorded the HMAC call. |
| H(a) | Test mock ignores the URL (`ip="10.9.9.1"`, always answers from that peer's fixtures) | 174/195 | 20: per-peer slot rows (10.9.9.2-5) and every rc-table row. This shows the mock reads the scheme and host. |

## Guard 2 — slot taxonomy

| # | Mutation (real file) | Suite | New red rows |
|---|---|---|---|
| 1 | Drop rc 60 from the `tls_error` set | 193/195 | 1: "000 with curl rc 60 (10.9.9.10)". The parity value also changes to `cds='35\|51\|58\|59\|66\|…'`. |
| 2 | Delete the `[[ -f … && -r … && ! -L … ]] \|\| ca_ok=0` precheck | 189/195 | 5: both CA-absent rows, both symlink rows, and the ca_missing-over-unsigned precedence row |
| 3 | Swap the `ca_missing` and `unsigned` arms | 191/195 | 3: CA-absent slots, symlink slots, and the "CA absent AND hooks.json absent → ca_missing" row |
| 4 | `tls_error` only for `[[ $p == 10.9.9.6 ]]` | 185/195 | 9: rc 51/58/59/60/66/77/83/90/91. The first member (rc 35, 10.9.9.6) stays green, as designed. |
| 5 | `peers_json` prints `{}` and returns right after `local peers_csv` | 162/195 | 32: every per-peer slot row, the wire/ARGV rows, the decoy row, the no-secret row and every rc-table row (no `peers` key) |
| 6 | Drop rc 91 from `cat-deploy-state.sh`'s list only | 193/195 | 1 on the real tree: "000 with curl rc 91 (10.9.9.15)". The parity row was already red there (`ci=''`), so its specific red is proven in the scratch copy below. |
| 7 | Check the code before the rc (a `200` branch first) | 193/195 | 1: "200 with curl rc 63 → not_json with curl_rc 63". The mutant trusted the well-formed body of the failed transfer. |
| 8 | Drop `curl_rc` from the `tls_error` slot | 184/195 | 10: all ten tls_error table rows |
| H(a) | Test mock exits 0 instead of the fixture rc (both paths) | 177/195 | 17: the rc-7 unreachable row, all 14 rc-table rows, the 200/rc-63 row and the 502/rc-56 row |

### Literal-parity row, proven in isolation (scratch copies of `apps/web-platform/infra/`)

The real `ci-deploy.sh` does not carry the rc set yet. So the parity row was exercised on two scratch copies of the infra directory, each made under `/var/tmp`. In each copy, one non-comment line was appended to the copied `ci-deploy.sh`: `_parity_fixture() { case "$1" in <set>) : ;; esac; }`.

| Copy | `ci-deploy.sh` set | Suite | rc | Parity row |
|---|---|---|---|---|
| match | `35\|51\|58\|59\|60\|66\|77\|83\|90\|91` | 195/195 | 0 | PASS |
| drop91 | `35\|51\|58\|59\|60\|66\|77\|83\|90` | 194/195 | 1 | FAIL, and it is the only failure (`cds=…\|91`, `ci=…\|90`) |

The real tree's `ci-deploy.sh` was never touched.

## Other checks

- `bash -n apps/web-platform/infra/cat-deploy-state.sh`: rc 0.
- `shellcheck apps/web-platform/infra/cat-deploy-state.sh`: one SC2064 warning on the `peers_json` slot-dir `trap`. That line is unchanged, and HEAD has the same warning. The early expansion is intended: it is the `lint-trap-ownership` (#6734) subshell trap.
- `shellcheck -S warning` on the test file: the same 5 SC2034 warnings as HEAD. There are no new ones.
- `web-hosts-generic.test.sh`: PASS, 87 assertions, rc 0. The IP ratchet reads 292 <= 292 and the key ratchet 437 <= 437. Neither ceiling changed.
- `scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`: rc 0, but it scanned 0 files because the changes are uncommitted. Re-run on the two paths explicitly: rc 0, 2 files scanned.

## Review fix round, 2026-12-18 (TD-1/SS-3, TD-2, TD-4, CQA-4, S7)

Receipt (2026-12-18, head `5a86aa620c` plus the uncommitted fix round): `timeout 280 bash apps/web-platform/infra/cat-deploy-state.test.sh` printed `=== Results: 207/207 passed, 0 failed ===`, rc 0. `MIN_ASSERTIONS` is 195 -> 207 (+12 rows).

Mutants ran in an allocated sandbox (`scripts/soleur-sandbox.sh new fix-scripts-tests`). Each row edited one sandbox file, ran the suite and restored the file from the worktree with `cp`. The worktree was never mutated.

| Mutant (sandbox copy of `cat-deploy-state.sh`) | Result | First red rows |
|---|---|---|
| (a) `-s -w` -> `-sk -w` in `_peer_fetch` | RED, rc 1 | exact-argv equality; forbidden-token scan |
| (b) trailing `--tlsv1.2 --proto '=all'` after the URL | RED, rc 1 | exact-argv equality; forbidden-token scan; `--proto=2` in the exactly-once row |
| (c) an `insecure` line ahead of the header in `_peer_fetch`'s stdin config | RED, rc 1 | the exact stdin `--config` row |
| default CA path typo (`.pem` -> `.crt`) | RED, rc 1 | default-CA-path parity with the installer |
| CA predicate drops `! -L` | RED, rc 1 | symlink ca_missing rows; CA predicate parity |
| the empty-body `not_json` guard removed | RED, rc 1 | S7 empty-body row; the non-JSON-body row |
