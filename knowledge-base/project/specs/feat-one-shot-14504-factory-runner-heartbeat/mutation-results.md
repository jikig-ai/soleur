# Mutation results — F23 heartbeat guards (#14504 part 1)

Driven once on 2026-12-22 against the working tree. Each row mutated one file from a pristine copy, ran
`bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` and restored the file. Unmutated baseline:
`Summary: 264 passed, 0 failed` (main: 262; the two new rows make 264, `RS_MIN_CASES` 262 -> 264).
Before the `.tf` existed, the name row was RED (`tf-missing-or-empty`) and the arm-list row GREEN.

## Guard 1 — the `.tf` name equals the scripts' literal, born paused, paused ignored

| # | Mutation | Result | Failing rows (verdict) |
|---|---|---|---|
| 1 | `.tf` `name` -> `soleur-factory-runner-stg2` | RED 263/1 | name row `[name-soleur-factory-runner-stg2-differs-from-script-soleur-factory-runner-stg]` |
| 2 | `create-betterstack-source.sh` `NAME=` -> `...-stgx` | RED 246/18 | name row `[name-...-differs-from-script-...-stgx]` + 17 existing rows (apply, betterstack, decommission, pin, census) |
| 3 | `runner-apply.sh` preflight `select(... == "...")` literal only | RED 262/2 | existing `preflight host` and `preflight host-replace` rows; new check stays ok (as designed) |
| 4 | `REARM_FORM` `--arm-one` name only | RED 263/1 | existing `apply: the re-arm step is the whole runnable --arm-one command` row |
| 5a | resource block deleted (file emptied) | RED 263/1 | `[tf-missing-or-empty]` |
| 5b | `name = local.x` | RED 263/1 | `[name-not-a-plain-literal]` |
| 6a | `ignore_changes = [paused]` dropped | RED 263/1 | `[paused-not-ignored]` |
| 6b | `paused = false` | RED 263/1 | `[not-born-paused]` |
| H | harness: `name` moved last + header comment naming another heartbeat (must PASS) | PASS 264/0 | — |

Row 3 and 4 confirm the plan's claim that the script-side literals are already pinned by existing fixtures, so no
extra literal was added to the new check.

## Guard 2 — never on the per-merge arm list

| # | Mutation | Result | Verdict |
|---|---|---|---|
| 1 | add `arm_one 'betteruptime_heartbeat.factory_runner_stg' 'factory-runner-stg' 200 \|\| rc=1` | RED 263/1 | `[factory-runner-stg-on-the-arm-list]` |
| 2 | add an indented line arming by the live name `"soleur-factory-runner-stg"` | RED 263/1 | `[factory-runner-stg-on-the-arm-list]` |
| 3a | add a comment line naming the heartbeat only (must stay GREEN) | PASS 264/0 | `ok` |
| 3b | comment line + a real `arm_one` line for it | RED 263/1 | `[factory-runner-stg-on-the-arm-list]` |
| 4 | arm script emptied | RED 263/1 | `[arm-script-missing-or-empty]` |

## Addendum — 2026-12-22 (review panel on 5b4ccc4)

The panel found the arm guard vacuous on a bash shape the matrix above never tried (test-design TD-1/TD-2/TD-4,
pattern PAT-1, structural S1/S2): the HCL comment strip read a bash `/*` glob or `${#x}` as a comment, the
positive control was met by the indented `--arm-one` dispatcher, and an address built from a variable passed.
The rows above stand as measured against 5b4ccc4. The rewritten block replaces them with committed fixture rows
that drive both helpers in both directions inside the suite: five `.tf` fixtures (unmodified, `paused = false`,
paused only in a comment, `ignore_changes` dropped, renamed), a second file reusing the name, and five arm-script
fixtures (unmodified, listed, listed after a glob and `${#x}`, variable address, extra indented call). Measured:
`runner-scripts.test.sh` 275 passed, 0 failed; `RS_MIN_CASES` 264 -> 275.

## Addendum — 2026-12-22 (fix round 1 on cbaffe9)

The fix round found the rewritten arm guard still a spelling scan (structural S-B1..S-B6, test-design FR1-1/FR1-2,
security FR1-SEC-B, pattern PAT-5): a brace group, `eval`, a built or split-quoted address, a fourth positional id or
a direct `hb_patch_paused` armed the heartbeat with the guard green. The guard now RUNS `arm-heartbeats.sh --arm`
under a fake `curl` with this heartbeat as the only resource in state and fails on any request (its id, or any request
at all). The NAME check counts every non-read mention of `NAME` in the script and the libs it sources, and the
runner-apply.sh token check matches any case, separator or ending. Every `hb_tf_verdict` reason now has a row.
Measured: `runner-scripts.test.sh` 281 passed, 0 failed; `RS_MIN_CASES` 275 -> 281. Three mutations of the new
helpers each went red (the id check off: 3 FAIL; the any-request check off: 2 FAIL; the `/` filter replaced: 1 FAIL).

Residual, by design: an arm path outside the per-merge `--arm` run (another script, a workflow step) is not run by
this guard; the workflow invokes only `--arm` and `--sweep`, and `--sweep` acts only on ids already on the books.

## Addendum — 2026-12-22 (fix round 2 on f9ece94)

Round 2 showed the run alone misses arm code gated on an environment value, a state shape, a clock or an earlier
successful request, and that the "script appends to NAME" row passed only because its lib was absent. Ruled by CTO
agent, 2026-12-22: the threat model is accidental drift; ship the run hardened (`env -i`, the workflow's push-to-main
`GITHUB_*` values, a full state record) plus a literal check that no non-comment line of `arm-heartbeats.sh` names
the factory runner. Name side: `${NAME:=x}` counts as a write, libs are found by `.` or `source` with `$SCRIPT_DIR`
or `${SCRIPT_DIR}` at any indent, `script-NAME-*` names its branch, and the script rows run beside the real lib with
an unmodified-copy row that must pass. Measured: `runner-scripts.test.sh` 288 passed, 0 failed; `RS_MIN_CASES`
281 -> 288. Five mutations each went red on exactly the row named for them (the one-write count off, the literal
check off, `:=` read as a read, the lib-unreadable branch off, the lib-write branch off).

Accepted residuals (deliberate evasion, a review matter per the ruling): a split-literal address behind an env,
state, clock or post-success gate; curl reached outside PATH; obfuscated NAME writes (`printf -v 'NA''ME'`, nested
sourcing) and jq-concatenated names, which fail closed at runtime (create-betterstack-source.sh refuses at A1 and
runner-apply.sh's preflight refuses when no heartbeat matches).
