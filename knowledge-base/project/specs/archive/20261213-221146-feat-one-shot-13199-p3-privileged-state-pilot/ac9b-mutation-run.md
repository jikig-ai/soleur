# AC9b mutation battery, PR #14068 (#13199 P3)

- Head SHA tested: `be1cc35f9ce242cafc654c34383287b3f987d4d7`
- Date: 2026-12-13
- Sandbox and raw logs: `/var/tmp/ac9b.FyKJwBSZ` (`logs/g<guard>-<row>.log`, generator `mutants.py`, runner `run.sh`, `results.tsv`)
- Method: every mutant is a fresh copy of the pristine file taken at the start; each hunk had to match exactly once and `cmp` against the pristine copy had to differ, otherwise the row would be VOID (none were). SUT rows point the tracked suite at the copy through `R2SM_SUITE_WRAPPER` / `GD_STATE_ACCOUNT_WORKFLOW`. Harness rows run a mutated suite (or `test-helpers.sh`) copy from a sandbox tree whose other dirs symlink to the worktree. Runs were sequential, each under `timeout -k 10 300`, rc captured on its own line. Only rc 1 counts as caught. A Verdict cell names the label of the first failing assertion (`8` means the suite's `8: …` assertion; `[H0] H4` means the H4 invariant on the H0 run). Where H4 or another row fired first, the row's own assertions also failed unless the Notes say otherwise (for example 13 also fails `13: exactly 3 recorded HEADs`, 36 fails `36: HEADs <= cap/step + 1 (got 74)`, and 41a fails both `41:` exit-1 checks).

## Pristine controls (H5)

| Suite | SUT copy | rc | Summary |
|---|---|---|---|
| `plugins/soleur/test/r2-state-move.test.sh` | `/var/tmp/ac9b.FyKJwBSZ/control/r2-state-move.sh` | 0 | `Passed: 1342 / Failed: 0 / ALL TESTS PASSED` (floor 1342) |
| `plugins/soleur/test/git-data-root-key-state-account.test.sh` | `/var/tmp/ac9b.FyKJwBSZ/control/apply-git-data-root-key.yml` | 0 | `Passed: 56 / Failed: 0 / ALL TESTS PASSED` (floor 56) |
| harness-rig check: the same two suites copied into the sandbox tree, unmutated | control copies | 0 / 0 | `ALL TESTS PASSED` both |

## Guard 1: git-data root-key state endpoint notice (rows 1-11; rows 12-14 are the extra rows in the suite header)

| Row | Mutant | rc | Verdict |
|---|---|---|---|
| 1a | notice line removed: `echo "::notice::git_data_root_state_endpoint=..."` -> `:` | 1 | caught: `C.notice-host` |
| 1b | notice key renamed: `git_data_root_state_endpoint=` -> `git_data_root_state_host=` | 1 | caught: `C.notice-host` |
| 1c | scheme not stripped: line `state_endpoint="${state_endpoint#*://}"` deleted | 1 | caught: `C.notice-host` |
| 2a | warning removed: `echo "::warning::..._unreadable ..."` -> `:` | 1 | caught: `C.absent-warning` |
| 2b | warning path made to fail the step: `exit 3` appended after the warning echo | 1 | caught: `C.absent-exit0` |
| 3a | HARNESS: suite extraction returns empty: `body = str(s.get("run") or "")` -> `body = ""` | 1 | caught: `X.non-empty` |
| 3b | init step duplicated (two steps named `Terraform init (root-key root, readonly lock)`) | 1 | caught: `X.one-body` |
| 3c | HARNESS: `print_results 56` -> `print_results` (floorless) | 1 | caught: `S.floor` |
| 4 | jq failure no longer absorbed: `\|\| state_endpoint=""` dropped from the jq read | 1 | caught: `C.absent-exit0` |
| 5 | bare `jq --version >/dev/null` added before the read (127 when jq absent, under set -e) | 1 | caught: `C.jq5-exit0` |
| 6 | the 9-line notice block (jq read .. fi) moved above `terraform init` | 1 | caught: `C.notice-host` |
| 7a | init exit masked: `-backend-config="bucket=${STATE_BUCKET}" \|\| true` | 1 | caught: `C.initfail-exit` |
| 7b | init exit masked: `set +e` inserted before `terraform init` | 1 | caught: `C.initfail-exit` |
| 8 | `// empty` dropped from the jq filter (null prints as the host `null`) | 1 | caught: `C.nokey-warning` |
| 9a | comment `# ref 0123456789abcdef0123456789abcdef` added to the workflow | 1 | caught: `F.hex32` |
| 9b | comment `# host example.r2.cloudflarestorage.com` added to the workflow | 1 | caught: `F.r2host` |
| 10a | `if: always()` added to the init step | 1 | caught: `K.keys` |
| 10b | new env key `ENDPOINT_HINT: x` on the init step | 1 | caught: `K.env` |
| 10c | `echo "hint=${{ inputs.endpoint }}"` added to the init run body | 1 | caught: `K.inputs` |
| 11 | backend config dumped: `jq -c '.backend.config' .terraform/terraform.tfstate \|\| true` added after the read | 1 | caught: `C.notice-no-canary` |
| 12 | host-shape regex weakened: `[[ "$state_endpoint" =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]]` -> `[[ -n "$state_endpoint" ]]` | 1 | caught: `C.inject-warning` |
| 13 | path strip removed: line `state_endpoint="${state_endpoint%%/*}"` deleted | 1 | caught: `C.slash-host` |
| 14a | HARNESS: count_exact always answers 1 (awk body -> `END { print 1 }`) | 1 | caught: `FATAL` |
| 14b | HARNESS: count_warn always answers 0 | 1 | caught: `FATAL` |

## Guard 2: copy-and-proof wrapper (rows 1-49, H0-H6; row 22 was replaced by H4 in the plan)

| Row | Mutant | rc | Verdict |
|---|---|---|---|
| 1 | step-5 SHA limb always equal: `if [[ "$d_sha" == "$ref" && "$d_sha" == "$O_SHA" ]]` -> `if true` | 1 | caught: `1` |
| 2a | destination emptiness ignores KeyCount: `"$L_COUNT" != 0` -> `"$L_COUNT" == 99999` (copy step 2) | 1 | caught: `2a` |
| 2b-i | malformed listing tolerated: `parse_listing "$body" \|\| die ...` -> `parse_listing "$body" \|\| true` | 1 | caught: `2b-malformed` |
| 2b-ii | listing 403 not an error: `"$code" != 200` -> `"$code" != 200 && "$code" != 403` in list_bucket | 1 | caught: `2b-403` |
| 3 | step-6 Soleur relist drops `is_key_set &&` | 1 | caught: `3` |
| 4a | is_key_set accepts zero keys: `( ${#L_KEYS[@]} == 0 \|\| (== 1 && key) )` | 1 | caught: `4a` |
| 4b | is_key_set accepts >1 key: `"${#L_KEYS[@]}" == 1` -> `"${#L_KEYS[@]}" -ge 1` | 1 | caught: `3` |
| 4c | is_key_set drops the key-name check `&& "${L_KEYS[0]}" == "$STATE_OBJECT_KEY"` | 1 | caught: `4c` |
| 4d | is_key_set drops `"$L_TRUNC" == false &&` | 1 | caught: `4d` |
| 5a | credential to stderr: `printf 'dbg %s\n' "$MAIN_ID" >&2` before `unset cred` | 1 | caught: `[H0] 5: no credential substring in stdout/st` |
| 5b | credential to argv: `--user "$id:$secret"` added to r2_curl | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 6 | CRED_RE weakened: `'^[A-Za-z0-9]{16,256}$'` -> `'^.{16,256}$'` | 1 | caught: `[6-quote] H4: fake refusal log is empty` |
| 7 | copy via `$(curl …)` capture: `body7="$(r2_curl … GET … 2>&3)"; if printf '%s' "$body7" \| r2_curl … PUT` | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 8 | SHA limb drops the GET #1 binding `"$d_sha" == "$ref" &&` | 1 | caught: `8` |
| 9 | PUT conditional dropped: `-H 'If-None-Match: *'` removed | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 10a | state check accepts invalid: `[[ "$O_STATE" == ok ]] \|\| die refused reason=state` -> `ok \|\| invalid` | 1 | caught: `10a` |
| 10b | lineage check removed at all three layers (jq `(.lineage\|tostring)`, read_object regex `{0,36}`, UUID gate -> `O_STATE=ok`) | 1 | caught: `10b` |
| 10c | serial type check removed in the jq validator: `(if (.serial\|type)=="number" … end) as $s` -> `(.serial \| tostring) as $s` | 1 | caught: `10c` |
| 10d | copy's validator check deleted: `[[ "$O_VALIDATOR" == present ]] \|\| die "refused reason=validator"` (step 3) | 1 | caught: `10d` |
| 10e | size check deleted: `[[ "$O_BYTES" == "$leg_size" ]] \|\| die "refused reason=size"` | 1 | caught: `10e` |
| 11a | If-None-Match value: `'If-None-Match: *'` -> `'If-None-Match: "*"'` | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 11b | Content-MD5 sent as hex: `-H "Content-MD5: $b64"` -> `-H "Content-MD5: $g1_md5"` | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 11c | Content-MD5 of other bytes: `md5_base64 "$g1_md5"` -> `md5_base64 "${g1_sha:0:32}"` | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 12 | STILL-OPEN replaced: `say "STILL-OPEN"; exit 1` -> `say "refused"; exit 0` | 1 | caught: `12` |
| 13 | poll ignored: `attempts=$((10#$A_POLL / POLL_STEP_SECONDS + 1))` -> `attempts=1` | 1 | caught: `12` |
| 14 | 404 read as refused: case arm `401 \| 403)` -> `401 \| 403 \| 404)` | 1 | caught: `14` |
| 15 | UNEXPECTED-REFUSED arm deleted (open probe on 403 falls through to refused) | 1 | caught: `15` |
| 16 | expect-prefix binding deleted: `if [[ -n "$A_EXPECT_PREFIX" && … ]]; then die key-prefix; fi` | 1 | caught: `16` |
| 17a | copy/delete need_flags deleted (`need_flags --expect-key-prefix --reject-key-prefix ;;` -> `;;`) | 1 | caught: `[17-copy] H4: fake refusal log is empty` |
| 17b | probe 'at least one prefix' check deleted: `[[ -n "$A_EXPECT_PREFIX" \|\| -n "$A_REJECT_PREFIX" ]] \|\| usage_error` | 1 | caught: `17-probe` |
| 18a | branch-mode misfit (read pair absent) deleted: `[[ -n "$READ_ID" && -n "$READ_SECRET" ]] \|\| die misfit` | 1 | caught: `18-branch-noread` |
| 18b | prd-mode misfit (read pair present) deleted: `[[ "$READ_PRESENT" == 0 ]] \|\| die misfit` | 1 | caught: `[18-prd-with-read] H4: fake refusal log is e` |
| 18c | equal-prefix misfit deleted: `[[ "${READ_ID:0:8}" != "${MAIN_ID:0:8}" ]] \|\| die misfit` | 1 | caught: `18-equal-prefix` |
| 19a | DELETE made conditional: `-H "If-Match: $d_etag"` added to the DELETE | 1 | caught: `[19] H4: fake refusal log is empty` |
| 19b | post-DELETE listing (KeyCount=0 proof) deleted | 1 | caught: `19/42` |
| 20a | destination-newer branch disabled: `elif ((10#$d_ser > 10#$O_SERIAL))` -> `elif false` | 1 | caught: `20a` |
| 20b | lineage-differs branch disabled: `elif [[ "$d_lin" != "$O_LINEAGE" ]]` -> `elif false` | 1 | caught: `20b` |
| 20c | legacy read failure tolerated: `read_object legacy …` -> `(read_object legacy …) \|\| true` in delete-destination | 1 | caught: `19` |
| 20d | state-unreadable branch disabled: `elif [[ "$O_STATE" != ok \|\| "$d_state" != ok ]]` -> `elif false` | 1 | caught: `20d` |
| 20e | ETag re-read ignored: `\|\| "$H_ETAG" != "$d_etag"` dropped | 1 | caught: `20e` |
| 21 | state-meta serial test `>` -> `!=` | 1 | caught: `21` |
| 23a | PUT sent to the legacy host: `"$(object_url soleur)"` -> `"$(object_url legacy)"` on the PUT | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 23b | DELETE sent to the legacy host (delete-destination) | 1 | caught: `[19] H4: fake refusal log is empty` |
| 24 | SHA limb drops the legacy re-download binding `&& "$d_sha" == "$O_SHA"` | 1 | caught: `24` |
| 25 | step-5 second read hits the Soleur host: `read_object legacy "$READ_ID" …` -> `read_object soleur "$MAIN_ID" …` in prove | 1 | caught: `H0/25` |
| 26 | single-part ETag-vs-MD5 check deleted (`if [[ "$leg_etag" =~ ^[0-9a-f]{32}$ && … ]]; then die refused etag; fi`) | 1 | caught: `26` |
| 27 | multipart ETag no longer skipped: condition -> `[[ "$O_MD5" != "${leg_etag%%-*}" ]]` | 1 | caught: `27` |
| 28a | step-6 legacy relist drops the ETag comparison | 1 | caught: `28-etag` |
| 28b | step-6 legacy relist drops the size comparison | 1 | caught: `28-size` |
| 29 | `env -i` dropped from r2_curl: `/usr/bin/env -i PATH=…` -> `/usr/bin/env PATH=…` | 1 | caught: `[H0] 29: curl env names are a subset of {PAT` |
| 30a | tee gains a disk target: `"${TMPDIR:-/tmp}/r2sm-dbg.bin"` added to stream_read's tee | 1 | caught: `[H0] 30: no object sentinel under TMPDIR, cw` |
| 30b | PUT body not `@-`: `--data-binary @-` -> `--data-binary @/dev/stdin` | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 31a | jq diagnostics kept: `"$JQ_VALIDATOR" 2>/dev/null)` -> `"$JQ_VALIDATOR")` | 1 | caught: `10a` |
| 31b | non-200 listing body echoed: `printf '%s\n' "$body" >&2` before the list_bucket die | 1 | caught: `[2b-403] 5: no credential substring in stdou` |
| 32 | copy step 1 lists legacy with the main pair: `list_bucket legacy "$READ_ID" …` -> `"$MAIN_ID" "$MAIN_SECRET"` | 1 | caught: `H0` |
| 33 | reject-prefix check deleted: `if [[ -n "$A_REJECT_PREFIX" && … == … ]]; then die key-prefix; fi` | 1 | caught: `33` |
| 34 | probe 'at most one prefix' check deleted: `[[ -z "$A_EXPECT_PREFIX" \|\| -z "$A_REJECT_PREFIX" ]] \|\| usage_error` | 1 | caught: `34` |
| 35a | poll cap raised: `((10#$value > POLL_CAP_MAX))` -> `((10#$value > 999))` | 1 | caught: `35-301` |
| 35b | poll regex admits 0: `^[1-9][0-9]{0,2}$` -> `^[0-9]{1,3}$` | 1 | caught: `35-0` |
| 35c | `--poll`/`--positive-control` with `--expect open` allowed: `[[ -z "$A_POLL" && -z "$A_CONTROL" ]] \|\| usage_error` deleted | 1 | caught: `35-open` |
| 36 | poll cap ignored: `if ((i >= attempts))` -> `if ((i >= 100000))` | 1 | caught: `12` |
| 37 | before-boundary branch requires a serial change: `if [[ "$O_SHA" == "$A_RECEIPT_SHA" ]]` -> `… && "$O_SERIAL" != "$A_RECEIPT_SERIAL" ]]` | 1 | caught: `37` |
| 38 | state-meta serial test `>` -> `<` | 1 | caught: `38` |
| 39 | state-meta serial test `>` -> `>=` | 1 | caught: `39` |
| 40 | state-meta lineage check dropped `&& "$O_LINEAGE" == "$A_RECEIPT_LINEAGE"` | 1 | caught: `40` |
| 41a | prove never fails: `((fails == 0)) \|\| exit 1` -> `((fails == 0)) \|\| true` (prove) | 1 | caught: `1` |
| 41b | verify sends a write: unconditional `r2_curl … -X DELETE … soleur \|\| true` at mode_verify start | 1 | caught: `[41-equal] H4: fake refusal log is empty` |
| 42 | delete-destination's fresh legacy GET deleted (decides from the Soleur read's values) | 1 | caught: `19/42` |
| 43 | hash-shape check deleted in read_object (`if [[ ! "$O_MD5" =~ … ]]; then die hash-shape; fi`) | 1 | caught: `43` |
| 44a | probe is a GET: head_object `-I -o /dev/null` -> `-o /dev/null` | 1 | caught: `[probe-open] H4: fake refusal log is empty` |
| 44b | probe omits `-o /dev/null`: head_object `-I -o /dev/null` -> `-I` | 1 | caught: `[probe-open] H4: fake refusal log is empty` |
| 45 | clock bound widened: `CLOCK_SKEW_MAX=300` -> `CLOCK_SKEW_MAX=3000` | 1 | caught: `45` |
| 46 | positive-control verdict ignored: `[[ "$H_CODE" == 200 ]] \|\| die … reason=control …` deleted | 1 | caught: `46` |
| 47 | config on stdin: `-K <(printf …)` -> `-K /dev/fd/0 < <(printf …)` (PUT body fd == config fd) | 1 | caught: `[H0] H4: fake refusal log is empty` |
| 48a | xtrace refusal arm deleted from the first case block | 1 | caught: `[48-xtrace] 5: no credential substring in st` |
| 48b | BASH_XTRACEFD refusal deleted: `[[ -n "${BASH_XTRACEFD+x}" ]]` -> `[[ -n "" ]]` | 1 | caught: `48` |
| 48c | seam prefix refusal disabled: `if [[ "$cred" != "$FIXTURE_PREFIX"* ]]` -> `if false` | 1 | caught: `48` |
| 49 | `--help` probe-legacy --expect open line loses `--no-fallback` | 1 | caught: `49` |
| H0a | HARNESS(H0 seq): extra destination listing in copy step 2 (`list_bucket soleur …` duplicated) | 1 | caught: `H0/25` |
| H0b | HARNESS(H0 output): `say "listing empty side=soleur"` deleted from copy step 2 | 1 | caught: `H0` |
| H1 | HARNESS(H1): listing parser order-dependent: KeyCount regex requires `</KeyCount><MaxKeys>` | 1 | caught: `H1` |
| H2 | HARNESS(H2): req_seq answers the H0 sequence when nothing was recorded | 1 | caught: `H2` |
| H3a | HARNESS(H3): one assertion deleted (row 45-past rc check), floor kept (`print_results 1342`) | 1 | caught (floor: `ANTI-VACUITY FLOOR TRIPPED: 1341 ... at least 1342`) |
| H3b | HARNESS(H3): test-helpers print_results floor check removed (`if [[ "$ran" -lt "$expected" ]]` -> `if false`) | 1 | caught: `H3` |
| H3c | HARNESS(H3): `print_results 1342` -> `print_results` (floorless) | 0 | SURVIVED |
| H3d | HARNESS(H3): floorless AND the row-45-past assertion removed | 0 | SURVIVED |
| H3e | HARNESS(H3 alt): floor lowered `print_results 1342` -> `print_results 1` AND the row-45-past assertion removed | 0 | SURVIVED |
| H4 | HARNESS(H4): verify sends an unmodelled HEAD (`head_object soleur \|\| true` at mode_verify start; output swallowed, fake refuses -> not recorded) | 1 | caught: `[41-equal] H4: fake refusal log is empty` |
| H6a | HARNESS(H6): the H6 run no longer removes the fake (`rm -f "$RUN/tools/curl"` -> `:`) | 1 | caught: `H6` |
| H5 | the battery itself: sandbox copies only, pristine control rc 0 (above), only rc 1 counted; every caught row also proves the seam reached the mutated copy | 0 (control) | satisfied |
| H6b | env-level (no file): suite launched with `R2SM_SUITE_NETBLOCK=none`, so neither `unshare -rn` nor the dead proxy is installed; landing shown by the PRE.net line | 1 | caught (first: `FAIL: PRE.net: no network block`; exits at `print_results 1` before any request) |

## Tally

- Guard 1: 24 mutants. 24 caught, 0 survived, 0 void, 0 unresolved (20 on matrix rows 1-11; 4 on the suite-header extra rows 12, 13, 14a, 14b).
- Guard 2: 89 file mutants + H6b env mutant = 90. 87 caught, 3 survived (H3c, H3d, H3e: all harness, all on the suite's floor call), 0 void, 0 unresolved. Every SUT row 1-49 caught. No non-0, non-1 rc anywhere. H5 is satisfied by the controls.

## Survivors

**H3c** (`print_results 1342` -> `print_results`, nothing else changed; rc 0). Reading (b), an equivalent mutant for any SUT. The suite's assertion count does not depend on the wrapper: every assertion is unconditional, the only early exit is the PRE block's `print_results 1`, and the suite runs under `set -euo pipefail`, so a wrapper mutant either fails assertions or aborts non-zero. It never lowers the count. The floor only defends against edits to the suite itself, which H3d and H3e test.

**H3d** (floorless and one assertion deleted; rc 0) and alternative shape **H3e** (floor lowered to `print_results 1` and the same assertion deleted; rc 0). Reading (a), a suite gap. H3a (same deletion, floor kept) is caught by the floor, and H3b (the helper's floor check neutered) is caught by the H3 self-test, so the helper is pinned. The call site is not. Nothing in `r2-state-move.test.sh` checks that its own final `print_results` carries the floor. Missing assertion: a source check on the suite's own file, like Guard 1's `S.floor` (exactly one `^print_results [0-9]+$` line and no bare `print_results`). That check catches H3c/H3d but not H3e. To catch H3e as well, it would also need to pin a minimum value, for example `N >= 1342` read from the same line. Guard 1 has the first half (its row 3c is caught by `S.floor`) but would also miss a lowered floor.

## Notes (caught rows whose own named assertion did not fire)

- **Row 23** (23a PUT to the legacy host, 23b DELETE to the legacy host): caught only by H4. The row's own suite-wide assertion `23: zero PUT/DELETE/POST requests reached the legacy host` still **PASSED** in both runs. The fake refuses any unmodelled (mode, kind, side) tuple before it records the request, and no mode models a legacy write, so `LEGACY_WRITES` can never become non-zero. H4 carries the property. The row-23 counter is structurally vacuous.
- Rows 5b, 6, 7, 9, 11a-c, 17a, 18b, 19a, 30b, 41b, 44a-b and 47 were first flagged by H4 (the fake's closed set). The row-specific assertions also failed where they exist: row 7 `7: destination store is byte-identical…` and `7: copied sha256 equals…`; row 6's marker and zero-request checks; 44a-b via the probe rows' sequence checks.
- H4 SUT mutant (an unmodelled HEAD in verify, output swallowed): the only FAIL lines were the five `[41-*] H4: fake refusal log is empty`. H4 is the sole catcher of that mutant class.
- H6 was not mutated by removing the network block for real. That variant would let the selftest's curl reach a real R2 host, so H6b uses the env-level `none` mode instead.

## Addendum — 2026-12-13: survivors fixed (suite only; wrapper unchanged)

Two suite edits in `plugins/soleur/test/r2-state-move.test.sh`; the floor moves 1342 -> 1343 for the one new assertion.

- **S.floor** (closes H3c, H3d, H3e): the suite checks its own source. Exactly one column-0
  `print_results <N>`, no bare call, and N >= `R2SM_FLOOR_MIN` (1343, a separate literal so lowering the
  floor alone is caught).
- **Row 23** (its assertion could not fail): the count now also includes write attempts the fake refused
  before logging them. A refused argv that names the legacy host with `-X PUT|DELETE|POST` or a body flag counts.

Re-run on the fixed suite (same sandbox, same mutants; logs in `/var/tmp/ac9b.FyKJwBSZ/rerun/`):

| Row | rc | First FAIL |
|---|---|---|
| pristine control | 0 | none (Passed 1343, Failed 0) |
| H3c | 1 | `S.floor … (floored=0 bare=1 N=none)` |
| H3d | 1 | `S.floor … (floored=0 bare=1 N=none)` |
| H3e | 1 | `S.floor … (floored=1 bare=0 N=1)` |
| 23a | 1 | row 23's own assertion now FAILs (previously only H4) |
| 23b | 1 | row 23's own assertion now FAILs (previously only H4) |

Final tally: Guard 1 24/24 caught; Guard 2 90/90 caught. Residual: a mutant that lowers both
`R2SM_FLOOR_MIN` and the floor in one edit survives S.floor, the same limit Guard 1's `S.floor` has.
