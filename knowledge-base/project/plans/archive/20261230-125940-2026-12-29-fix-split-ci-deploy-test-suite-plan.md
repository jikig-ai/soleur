---
title: "fix(ci): split ci-deploy.test.sh into sixteen independently runnable registered suites"
date: 2026-12-29
slug: fix-split-ci-deploy-test-suite
branch: feat-one-shot-13062-split-ci-deploy-suite
issue: 13062
closes: 13062
type: fix
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(ci): split ci-deploy.test.sh into independently runnable registered suites

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

> **Update 2026-12-30 (#13062): twelve suites, 894 rows.** The first CI run (52629698212) put four of the eight parts over
> the 180 s bar, so each was cut once more under ruling P4: `ci-deploy-container-run` (fragment 16) from `ci-deploy`,
> `ci-deploy-sdk-smoke-ledger` (14 and 15) from `ci-deploy-sdk-smoke`, `ci-deploy-key-overlay-lifecycle` (17) from
> `ci-deploy-key-overlay-refusal`, and `ci-deploy-ghcr-retirement` (06) from `ci-deploy-relay-hostkey`. The sections below
> describe the eight-suite design; the Acceptance Criteria carry the new counts.
>
> **Second update 2026-12-30: sixteen suites, 895 rows.** Run 52643955207, on slower runners, put two of the twelve parts over
> 180 s (state-file 221 s, key-overlay-refusal 181 s) and relay-hostkey close to it (166 s). Cut again under P4:
> `ci-deploy-sandbox-diag` (fragments 18 and 19) and `ci-deploy-kernel-denial` (18 and 20) from `ci-deploy-state-file`,
> `ci-deploy-key-overlay-refusal-edges` (21) from `ci-deploy-key-overlay-refusal`, and `ci-deploy-kb-probe` (22) from
> `ci-deploy-relay-hostkey`. Four of the sixteen sit on leg 1 (kb-probe, kernel-denial, refusal-edges, sandbox-diag) and twelve on
> leg 2, so the "Expected effect" table below, which leaves leg 1 unchanged, is the forecast of the eight-suite design.
>
> **Third update 2026-12-30 (review of PR 14957).** The CTO amended P3b and P3c: the EXIT trap is the first act of fragment 01, the
> footer checks the whole family structure and not only orphans, and all four rows that a root run skips are counted. Guards 1
> and 2 below carry the added rows. Beyond the moved bytes, the fix also changed fragments 02 and 05 (skip arms), 09 (a repeated
> row id is a FAIL) and 22 (a dead branch removed), and it cut the change log of the old single count out of fragment 13.

## Enhancement Summary

**Deepened on:** 2026-12-29. **Reviewers:** architecture-strategist, code-simplicity-reviewer, test-design-reviewer,
pattern-recognition-specialist, one advisor consult, CTO for every technical fork.

1. The grep-q pipe guard does need one small edit. It would have gone red: the kept driver sources one of the three
   `docker` stubs that its row pins. Reproduced with the guard's own functions.
2. A part that never reaches the shared footer would have ended green with failing rows. The EXIT trap of fragment 01
   now rejects that.
3. The "before" side of the proof expires when main edits a fragment. It is refreshed after every merge of main.
4. The generator reads suites from `HEAD`: commit the entrypoints before the table step, or the new rows vanish
   without an error.
5. The deliberate red CI run comes first, so a further cut cannot void green runs. The table step is one generator
   run, not two.

## Overview

`apps/web-platform/infra/ci-deploy.test.sh` runs seven sourced fragments one after another in one shell: 892
counted rows, 531 to 873 s in the last ten green CI runs, against a 900 s bound. On slow runners it is killed
while green. This plan cuts it into eight registered suites that can run at the same time, each expected at
65 to 130 s against the default 360 s bound. The test rows move as they are. The 900 s bound entry goes away.

**What this does not do.** It does not bring Infra Validation under 300 s. After the split the longest leg is
bound by one other suite, `workspaces-boot-unlock.test.sh` (p50 794 s alone, tracked on #11679). See
"Expected effect".

PR: #14957 (this branch's draft).

## Research Insights

**Premise Validation.** #13062 is OPEN with an empty body; #11556, #14345 and #11679 are OPEN. The entrypoint,
the seven fragments, the 900 s bound (`_SUITE_BOUNDS` and `suite-bounds-baseline.tsv`), the 878000 ms price and
leg 2 all hold on `origin/main` at fc01e6611d. The collision check reports only PR 14957, which is this branch's
own draft. No ADR rejects the split. Two facts in the brief needed correction, see Research Reconciliation.

**Where the time goes.** CI holds no per-row timestamps: the runner captures each suite's output in a file, and
the job log shows one PASS line per suite. Per-part seconds are therefore estimates until the split runs in CI.
They come from: the number of `ci-deploy.sh` runs per section (counted with the script stubbed), the unit cost
of an early-reject, a full and a traced deploy (0.57, 3.1 and 2.7 s on a loaded host, used only as ratios), and
three CI kill points. The sum is scaled to the measured p50 of 701 s.

| Source today | Rows | Deploy runs counted | Estimate at p50 |
|---|---|---|---|
| fragment 02, core deploy and canary | 140 | 116 | 95 to 110 s |
| fragment 03 up to the state section (SDK smoke 94, userns 1, env cleanup 2) | 97 | 86 | 75 to 95 s |
| fragment 03 "Deploy state file" | 127 | at least 76 | 75 to 95 s |
| fragment 04, restart, quiesce, pull policy | 131 | 82, mostly cheap restart and quiesce runs | 60 to 70 s |
| fragment 05, retry, login, credentials | 105 | about 60, plus one 200-input fuzz row | 55 to 80 s |
| fragment 06, #8036 1c (20) and #6428 (17) | 37 | 38 | 35 to 45 s |
| fragment 06, Guard 7 key overlay | 130 | about 63 mutant and 45 control runs on ci, about as many cheaper boot runs | 140 to 255 s |
| fragment 06, fan-out rows | 22 | 0 | 5 to 10 s |
| fragment 07, relay, host key, KB probe | 103 | 56 | 45 to 70 s |
| **Total** | **892** | | **701 s measured** |

A reviewer mapped all 892 row names onto the cut points and got the same counts as the Design table.

Kill points that agree with Guard 7 being the heaviest block: run 40951090093 stopped at 540 s in row
`7.15-bare`; run 52110451073 (monitor) stopped at 900 s in row `7.15/path`; run 50081621602 attempt 1 stopped at
900 s in row `KB-4 rc=143`.

The suite is busy, not idle: `sleep` is mocked by default for every deploy, so the remedy is a split and not a
stub (learning `2026-12-26-the-slow-suite-was-waiting-not-working-and-i-filed-a-split.md`).

**State that crosses a fragment boundary today** (static scan over functions and top-level variables, each hit
read by hand):

| Name | Set in | Used in | Handling |
|---|---|---|---|
| `assert_fixture_dir` | 02 | 03, 05, 06, 07 | move to 01 |
| `run_deploy_doppler` | 02 | 03, 05 | move to 01 |
| `assert_state_contains` | 03 | 04 | move to 01 |
| `GCFG_AUTH_CANARY` | 05 | 06 (1c rows) | move to 01 |
| `CI_DEPLOY_ROOT_SKIPS` | 06 (fan-out rows) | footer in 07 | start at 0 in 01; both stay in one suite |
| sleep-cap marker check | 05 | rows of 02 to 05 | move to the shared footer, so it covers every suite |
| `IL_CERT_OK`, `IL_GOOD_B64` | 02 | 07 (`kb_tls_deploy`) | nothing to do: 07 already makes its own certificate when they are unset |

Every fragment starts with `set -euo pipefail`, so a shell option left off by one fragment does not reach the
next. The curl-profile sentinel row lives in 02 and covers 02 only, as it does today.

**Property List.**
1. No part of the ci-deploy family comes near its time bound, on normal and on slow runners.
2. Every one of the 892 assertions still runs in CI with the same text. Only row 7.13 runs twice, each time over
   its own part's rows.
3. A part that loses rows, or a fragment that no suite runs, turns CI red.
4. No bound rises; the 900 s entry is removed.
5. Every reader that finds the suite by name or by shape still reads the same bytes, or is updated here.

**Cut List.**
- Selector variable (one file, run by section) → property 1 → cut: it can skip rows silently (CTO ruling P2b).
- Full repack of the infra shard table → property 1 → cut: same longest leg in the simulation, and it re-prices
  unrelated suites.
- Sum check (893) and "sourced exactly once" check → property 3 → already covered by the exact per-suite counts.
- New rows in `.claude/hooks/grep-q-pipe-guard.test.sh` → property 5 → not needed: the kept name still owns every
  fragment there, so `PJ_TRIPLES=514` and all nine rows stay. One resolver function does need an edit, see Files to
  Edit.

**Relevant learnings.**
- `workflow-patterns/2026-11-29-a-moved-test-file-leaves-every-guard-that-selects-by-name.md`: a split must run
  every suite that selects by name or shape, and compare derived sets with main rather than re-pin a count.
- `2026-11-15-byte-identical-row-is-not-a-clean-hunk-and-push-runs-carry-no-timings.md`: a claim that two PRs
  do not conflict needs a merge run.
- `2026-09-25-matrix-k-cannot-split-an-atomic-suite.md`: the longest leg cannot be shorter than its heaviest suite.

**Existing pattern to copy.** `ci-deploy-flush.test.sh` and `worktrees-luks-deploy.test.sh` already source
fragment 01 and run beside the big suite, so running the shared mocks in parallel is proven. The fragments use
no fixed writable path and no fixed listening port outside fragment 07, which stays in one suite.

**Functional overlap.** No registry skill or agent covers this. Community and stack discovery: bash is covered
by built-in agents.

## Research Reconciliation — Spec vs. Codebase

| Brief said | Measured | Plan response |
|---|---|---|
| Per-row timestamps from CI logs or artifacts are the cheap source | None exist, and a green leg uploads no per-suite log at all | Estimates now; real per-suite times from the first CI run of the split; one deliberate red run supplies the logs for the by-name proof |
| PR 14866 edits the infra tables and the grep-q guard | It also edits both `scripts/` tables and `infra-validation.yml` | Same order rule; recorded below |
| Sweep list of consumers | Also `scripts/suite-weight-exemptions.tsv`, `scripts/lint-trap-tempfile-ownership.py`, two baselines and a runbook | Added to Files to Edit |
| No scripts/ table edit expected | True for `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` | This PR edits neither. It does remove one row from `scripts/suite-weight-exemptions.tsv` |

## Hypotheses

The word "timeout" in the brief matches the network-outage trigger. This is a test-suite time bound, not a
connectivity fault, so the four layers were checked only for relevance:

- **L3 firewall allow-list:** not applicable. The killed process is a local bash suite on a hosted runner.
- **L3 DNS and routing:** not applicable. The suite's `curl`, `docker`, `doppler` and `getent` are mocks.
- **L7 TLS and proxy:** not applicable, same reason.
- **L7 application:** verified. `rc=124` comes from the runner's own `timeout -k 30 900` around the suite.

Hypothesis: the kills come from serial length times runner slowdown. Confirmed by the ten green durations and
the three kill points above.

## Design

### The eight suites

Each entrypoint is a thin executable file: `set -euo pipefail`, `SCRIPT_DIR`, one `CI_DEPLOY_EXPECTED_ROWS=<n>`
line, then `source` lines. It defines no function, no stub and no floor test of its own.

| # | Suite (`apps/web-platform/infra/`) | Fragments sourced, in order | Rows | Estimate |
|---|---|---|---|---|
| 1 | `ci-deploy.test.sh` (kept name, family index) | 01, 02, 13 | 140 | 105 s |
| 2 | `ci-deploy-sdk-smoke.test.sh` | 01, 03, 13 | 97 | 95 s |
| 3 | `ci-deploy-state-file.test.sh` | 01, 08, 13 | 127 | 90 s |
| 4 | `ci-deploy-replica-restart.test.sh` | 01, 04, 13 | 131 | 65 s |
| 5 | `ci-deploy-login-hygiene.test.sh` | 01, 05, 13 | 105 | 70 s |
| 6 | `ci-deploy-key-overlay-decision.test.sh` | 01, 09, 10, 12, 13 | 50 | 80 s |
| 7 | `ci-deploy-key-overlay-refusal.test.sh` | 01, 09, 11, 12, 13 | 81 | 130 s |
| 8 | `ci-deploy-relay-hostkey.test.sh` | 01, 06, 07, 13 | 162 | 95 s |
| | **Family** | | **893** | |

893 = 892 + 1. Row 7.13 checks that every both-site mutation row of the same process went red on both sites, so
each Guard 7 suite runs it over its own rows. No row is removed.

### Fragments after the split

Existing names stay, because four guards and one baseline name them. New files keep the
`ci-deploy-test-NN-<name>.sh` shape and mode 100644.

| Fragment | Content | Origin (anchor) |
|---|---|---|
| 01 | as today, plus the three helpers, `GCFG_AUTH_CANARY`, `CI_DEPLOY_ROOT_SKIPS=0`, `CI_DEPLOY_FOOTER_TOTAL=` and the check in the EXIT trap | helpers from 02 and 03, variable from 05 |
| 02 | as today, less two helpers | |
| 03 | up to, not including, the line `echo "--- Deploy state file (#2185 observability) ---"` | |
| 04 | unchanged | |
| 05 | as today, less the sleep-cap block and `GCFG_AUTH_CANARY` | |
| 06 | `#8036 1c`, `#6428` and the fan-out rows (`#9795` comment to the end) | Guard 7 leaves |
| 07 | relay, host key, KB probe rows | footer leaves |
| `ci-deploy-test-08-deploy-state.sh` | the "Deploy state file" section | 03 |
| `ci-deploy-test-09-key-overlay-setup.sh` | Guard 7 heading, fixtures, checkers and row runner, up to and including `GAK_BOTH="ci boot"` | 06 |
| `ci-deploy-test-10-key-overlay-decision-rows.sh` | rows 7.st to 7.c4 (49 rows) | 06 |
| `ci-deploy-test-11-key-overlay-refusal-rows.sh` | from `# (d) runtime-hijack refusal` to 7.p9, then the `ADR-350` customer rows 7.c1 to 7.c3 per site (80 rows) | 06 |
| `ci-deploy-test-12-key-overlay-close.sh` | row 7.13, then `rm -rf "$GAK_FIX"` and the closing `unset` | 06 |
| `ci-deploy-test-13-footer.sh` | the shared footer | 07, 05 |

The only order change is that the six customer-key rows now run before 7.13 instead of after it. 7.13 reads only
the `gak_row` ledgers, which those rows do not write.

### The shared footer

```bash
# shellcheck shell=bash
set -euo pipefail
: "${CI_DEPLOY_EXPECTED_ROWS:?the entrypoint must state how many counted rows its fragments print}"

# A fragment that no entrypoint sources would drop its rows with every suite still green.
_cid_orphans=""
for _cid_f in "$SCRIPT_DIR"/ci-deploy-test-[0-9][0-9]-*.sh; do
  grep -qxF "source \"\$SCRIPT_DIR/${_cid_f##*/}\"" "$SCRIPT_DIR"/ci-deploy*.test.sh || _cid_orphans+=" ${_cid_f##*/}"
done
[[ -z "$_cid_orphans" ]] || { printf 'FAIL: no ci-deploy*.test.sh sources:%s\n' "$_cid_orphans"; exit 1; }

# <the sleep-cap block of fragment 05, moved verbatim, comment and rm -f included>

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

(( CI_DEPLOY_ROOT_SKIPS <= 1 )) || { printf 'FAIL: CI_DEPLOY_ROOT_SKIPS=%s exceeds the one root-skippable row\n' "$CI_DEPLOY_ROOT_SKIPS"; exit 1; }
_cid_want=$((CI_DEPLOY_EXPECTED_ROWS - CI_DEPLOY_ROOT_SKIPS))
if [[ "$TOTAL" -ne "$_cid_want" || $((PASS + FAIL)) -ne "$TOTAL" ]]; then
  printf 'FAIL: row count: TOTAL=%s (PASS+FAIL=%s), expected exactly %s. A row was lost, added or miscounted; update CI_DEPLOY_EXPECTED_ROWS in the entrypoint only for a row you added or removed.\n' \
    "$TOTAL" "$((PASS + FAIL))" "$_cid_want"
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
CI_DEPLOY_FOOTER_TOTAL=$TOTAL   # read by the EXIT trap of fragment 01
```

Only the footer turns a FAIL row into a red exit, so a part that never reaches it must not end green. Fragment 01
resets `CI_DEPLOY_FOOTER_TOTAL` to empty next to `TOTAL=0`, and its existing EXIT trap (kept on one line, because
`lint-trap-tempfile-ownership.py` reads it by line) gains the check:

```bash
trap '_cid_rc=$?; rm -f "$MOCK_SLEEP_CAP_MARKER"; rm -rf "$INNGEST_LINK_TEST_DIR" "${CANARY_PROBE_TMPDIR:?}"; if [[ "$_cid_rc" -eq 0 && "$CI_DEPLOY_FOOTER_TOTAL" != "$TOTAL" ]]; then echo "FAIL: the suite ended without the shared footer, or rows ran after it"; _cid_rc=1; fi; exit "$_cid_rc"' EXIT
```

No later fragment sets an EXIT trap at top level; the inner ones are in subshells. The two other users of fragment
01, `ci-deploy-flush.test.sh` and `worktrees-luks-deploy.test.sh`, set their own trap after sourcing it, so nothing
changes for them.

The long history comment above today's floor moves with it, plus one entry for this split (892 rows, 893 with
the second 7.13). `CI_DEPLOY_ROOT_SKIPS` is set to 0 in 01 and raised only in 06, so an inherited value cannot
lower a count, and only suite 8 can use a root skip.

### Table rows

The tables are written by `scripts/regenerate-shard-manifest.py`, never by hand. This exact command was run while
planning, on an isolated copy of the tree with the seven new suite files in place: 233 rows pinned, 7 added,
0 moved, all seven on leg 2. In the durations table only the `ci-deploy.test.sh` row changed. The drift gate
prints a note about that row (`measured→estimate`) and does not refuse.

```bash
I=apps/web-platform/infra; T="$(mktemp -d)"
cp $I/suite-durations.tsv "$T/seed.tsv"
# in the scratch seed only: set ci-deploy.test.sh to 105000 estimate, append the seven new
# "label<TAB>ms<TAB>estimate" lines from the table below
python3 scripts/regenerate-shard-manifest.py --group infra --incremental \
  --durations "$T/seed.tsv" --durations-out $I/suite-durations.tsv --write
```

The seeds do not steer placement: the generator places each new label at its 4000 ms floor, so all seven go to
leg 2, which is the lightest leg.

| New row in `suite-durations.tsv` | First seed (ms) | `suite-shard-legs.tsv` | Bound entry | Weight exemption |
|---|---|---|---|---|
| `ci-deploy.test.sh` | 105000 `estimate` (was 878000 `measured`) | 2 | 900 removed, default 360 | removed |
| `ci-deploy-sdk-smoke.test.sh` | 95000 `estimate` | 2 | none | none |
| `ci-deploy-state-file.test.sh` | 90000 `estimate` | 2 | none | none |
| `ci-deploy-replica-restart.test.sh` | 65000 `estimate` | 2 | none | none |
| `ci-deploy-login-hygiene.test.sh` | 70000 `estimate` | 2 | none | none |
| `ci-deploy-key-overlay-decision.test.sh` | 80000 `estimate` | 2 | none | none |
| `ci-deploy-key-overlay-refusal.test.sh` | 130000 `estimate` | 2 | none | none |
| `ci-deploy-relay-hostkey.test.sh` | 95000 `estimate` | 2 | none | none |

The seeds are replaced by the CI medians in Phase 5 with the same command. Leg 2 then carries about 1908 s of
suite time. The others carry 2003, 2369 and 2303 s, so it stays the lightest.

### Expected effect (simulated on ten real green runs, four slots per leg)

| | leg 1 | leg 2 | leg 3 | leg 4 | longest leg, p50 / max |
|---|---|---|---|---|---|
| today | 561 | 701 | 424 | 794 | 832 / 895 s |
| this plan | 561 | about 575 | 424 | 794 | 794 / 895 s |
| this plan plus a full repack | 794 | 563 | 522 | 507 | 794 / 895 s |

Bound headroom for the family rises from 1.03x at the worst green run (873 of 900 s) to about 2.8x at p50 for the
heaviest part (130 of 360 s).

## Implementation Phases

### Phase 1: move the bytes

1. Record the "before" side and the main commit it comes from: `git show origin/main:<fragment>` for all seven into a scratch directory, and
   `row-names-before.txt` (already committed in the spec directory: 892 unique normalised row names from run
   52554348040, identical to run 52418843450).
2. Cut the fragments at the anchors in the Design table. Move bytes with a script, not by retyping. Each new
   fragment starts with `# shellcheck shell=bash` and `set -euo pipefail`. Carry the `gitleaks:allow` marker with
   the synthesized key line in `_gak_pem`. Two small additions keep per-file scanners right: fragments 11 and 12
   start with `assert_fixture_dir "$GAK_FIX"`, because they delete or write under a path that fragment 09 sets;
   and the "Re-run as non-root" message in 05 names `ci-deploy-login-hygiene.test.sh`.
3. Write the footer and the eight entrypoints (mode 100755). The header of `ci-deploy.test.sh` lists which
   sibling runs which fragment and says that a comment elsewhere naming `ci-deploy.test.sh` means the family.
4. Conservation check, offline, about a second. Every cut section is contiguous, so rebuild each old fragment by
   joining its pieces in the old order and run a plain ordered `diff` against the old file. An ordered diff also
   sees a line that moved, for example a reset of a capture file that would make a "no event was sent" row pass
   on an empty file. Write the expected hunks down first and require exactly those. Lines that go: in 07 the
   `CI_DEPLOY_ASSERT_FLOOR=` line, the `-lt` test with its message, the two `${CI_DEPLOY_ROOT_SKIPS:-0}` uses and
   the last `if [[ "$FAIL" -gt 0 ]]` block; in 05 the one skip message that names `ci-deploy.test.sh`. Lines that
   come: file headers, the new footer lines, `CI_DEPLOY_ROOT_SKIPS=0`, `CI_DEPLOY_FOOTER_TOTAL=` and the longer trap line in 01, the two
   `assert_fixture_dir "$GAK_FIX"` lines and the corrected skip message. Blocks that move to 01 or to the footer
   (three helpers, `GCFG_AUTH_CANARY`, the sleep-cap block) are each compared byte for byte with their old text.
5. `bash -n` on every changed file, and ShellCheck on each of the thirteen fragments with a 30 s bound (ADR-324).

### Phase 2: update every reader

Do the edits in "Files to Edit", except the two shard tables, and **commit**. The runner and the generator list
suites from `git ls-tree HEAD`: run on an uncommitted tree, the generator drops the seven new rows without an
error, and CI does not notice a suite that has no row. Then:

```bash
bash apps/web-platform/infra/run-registered-suites.sh --enumerate | grep -c '/ci-deploy'   # 12: 5 today + 7
# now the generator command from "Table rows", then:
grep -c '/ci-deploy' apps/web-platform/infra/suite-durations.tsv apps/web-platform/infra/suite-shard-legs.tsv   # 12 each
python3 scripts/lint-trap-tempfile-ownership.py --check-highwater
python3 scripts/lint-shell-capture-exit.py --baseline scripts/lint-shell-capture-exit.baseline.txt
bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline   # then review the row deltas
bash plugins/soleur/test/fixture-dir-operand-assert.test.sh
git grep -nF 'ci-deploy.test.sh'   # classify every remaining hit: family pointer, history, or fix it
```

`fixture-relative-assert` works file by file. A trial cut gave 37 family sites against 34 today, because
fragments 11 and 12 use `$GAK_FIX` without binding it. The two `assert_fixture_dir` lines from Phase 1 clear
those, so the family total must end at 34 or lower.

### Phase 3: prove the footer (mutation matrix)

Run the Guard Contract rows on a scratch copy of the directory with tiny stand-in fragments, so each row takes
milliseconds. Put the results in the PR body.

### Phase 4: CI evidence

Heavy suites run in CI only. The red run comes first, because a part that must be cut again would void every
green run made before it.

1. **First push: by-name proof and first times, in one red run.** Push the split with `exit 1` as the last line
   of the footer. The runner still runs every suite after a failure, uploads each suite's complete output only
   when a leg is red, and uploads the times on every leg. Wait until
   `infra-suite-logs-1` (leg 2, the index starts at 0) exists before pushing again, because a new push cancels the
   run. Download the logs and check, in this order: eight
   `=== Results:` lines in the family, their totals sum to 893, 0 failed; then the name diff below; then the two
   raw numbers in the 7.13 rows, which must be 12 in the decision part and 31 in the refusal part (43 today).
2. **Settle the cut.** Read each part's time from `suite-timings-infra-*`. A part over 180 s is cut again at a
   section heading now, never given a bound entry, and step 1 is repeated. Next cuts, in order: suite 7 at
   `# Atomic merge, abort on failure`; suite 1 at the line `echo "--- Inngest link on docker run`; suite 2 at its
   row group SBS-8.
3. **Remove the `exit 1` line.** That commit changes this one line and nothing else. Its run is green run 1.
4. **Durations.** At least three Infra Validation runs of that final split, all with the family green: the pull-request run, then
   `gh workflow run infra-validation.yml --ref <branch>` one at a time (dispatches group by commit, and a third
   queued run cancels the pending one). Count every run
   that has a `suite-timings-infra-*` artifact, also one that is red for another reason. A family time over 180 s or
   an `rc=124` in any of them goes back to step 2.
5. **Monitor.** One `gh workflow run main-health-monitor.yml --ref <branch> -f dry_run=true`. Every part must
   finish inside 360 s there. Judge the family's rows only: the monitor's infra job has been red for other
   reasons.

The last rule drops the user part of a URL: one row title holds a synthesized database URL, and the secret scan
rejects it in a committed file.

```bash
norm() { grep -aE '^ *(PASS|FAIL):' "$@" -h | sed -E 's/^ *//; s/ — mutant.*$//; s/tmp\.[A-Za-z0-9]{6,}/tmp.X/g;
  s/ \([0-9]+s\)$/ (Ns)/; s/(each of the )[0-9]+( both-site)/\1N\2/;
  s#://[^/ ]*@#://#' | LC_ALL=C sort; }
norm <the eight downloaded logs> > after.txt
diff row-names-before.txt after.txt   # exactly one line: "> PASS: 7.13 dispatch ..." (the second copy)
```

### Phase 5: prices and order

1. Set the sixteen rows in a fresh scratch seed to the median of the Phase 4 green runs, class `estimate`, and run the
   same command. Replace the rows; do not append a second copy.
2. List the open and queued PRs that edit the tables and apply the order rule:

| PR | State on 2026-12-29 | Touches | Rule |
|---|---|---|---|
| 14866 | open, auto-merge armed | infra tables, `scripts/` tables, grep-q guard, `infra-validation.yml`, `ghcr-blocked-alert.test.sh` | Whoever is second takes main's two infra tables whole, and main's version of the guard before adding the resolver edit, and re-runs the command. Auto-merge is armed on 14866, so plan for this PR to be second and to wait for it. |
| 14883 | draft | `scripts/` tables only | no shared file |
| 14954 | open, auto-merge armed | `scripts/` tables only | no shared file |
| 14899 | open, conflicts with main | `scripts/` tables only | no shared file |
| 14943 (draft), 7390 | open | `fixture-relative-assert.baseline.txt` | whoever is second re-runs `--write-baseline` |

3. **Refresh the "before" side.** Fragments 02 to 07 had 9 commits on main in the last 30 days. After every merge
   of main, and once more just before auto-merge is armed, run:

   ```bash
   git fetch -q origin main
   git diff --stat <commit of the "before" side> origin/main -- 'apps/web-platform/infra/ci-deploy-test-0[1-7]-*.sh' apps/web-platform/infra/ci-deploy.test.sh
   ```

   Empty output means that the proof still holds. If it is not empty, port the change into the new fragment, take
   the "before" side again from the new main, and repeat the ordered diff, the counts and the name run. Resolving
   such a conflict by keeping the deletion would lose a row while every check here stays green.
4. Re-check the PR list at the same moment. On 2026-12-29 no open PR edits a ci-deploy fragment (all 41
   open PRs read, the two with more than 100 files in full).

### Phase 6: after the merge

1. Comment before and after numbers on #11556: suite times, leg walls, bound headroom, and that
   `workspaces-boot-unlock.test.sh` now sets the longest leg.
2. Comment on #11679: the next full infra regen (`--group infra --runs 5 --write`) prices the sixteen `estimate`
   rows once five main runs carry them.

## Files to Create

- `apps/web-platform/infra/ci-deploy-sdk-smoke.test.sh`
- `apps/web-platform/infra/ci-deploy-state-file.test.sh`
- `apps/web-platform/infra/ci-deploy-replica-restart.test.sh`
- `apps/web-platform/infra/ci-deploy-login-hygiene.test.sh`
- `apps/web-platform/infra/ci-deploy-key-overlay-decision.test.sh`
- `apps/web-platform/infra/ci-deploy-key-overlay-refusal.test.sh`
- `apps/web-platform/infra/ci-deploy-relay-hostkey.test.sh`
- `apps/web-platform/infra/ci-deploy-test-08-deploy-state.sh`
- `apps/web-platform/infra/ci-deploy-test-09-key-overlay-setup.sh`
- `apps/web-platform/infra/ci-deploy-test-10-key-overlay-decision-rows.sh`
- `apps/web-platform/infra/ci-deploy-test-11-key-overlay-refusal-rows.sh`
- `apps/web-platform/infra/ci-deploy-test-12-key-overlay-close.sh`
- `apps/web-platform/infra/ci-deploy-test-13-footer.sh`

## Files to Edit

| File | Change |
|---|---|
| `apps/web-platform/infra/ci-deploy.test.sh` | suite 1 and family index |
| `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` | receives the helpers |
| `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` | two helpers leave |
| `apps/web-platform/infra/ci-deploy-test-03-sdk-bash-smoke-state.sh` | state section and helper leave |
| `apps/web-platform/infra/ci-deploy-test-05-retry-login-credential-hygiene.sh` | sleep-cap block and one variable leave; one skip message names its new suite |
| `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` | Guard 7 leaves |
| `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` | footer leaves |
| `apps/web-platform/infra/run-registered-suites.sh` | remove the `ci-deploy.test.sh=900` entry and its comment; in the `jq` tool table say "ci-deploy family" |
| `apps/web-platform/infra/suite-bounds-baseline.tsv` | remove the 900 row (the ratchet reds if only one of the two is tightened) |
| `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv` | generator output only |
| `scripts/suite-weight-exemptions.tsv` | remove the `ci-deploy.test.sh` row: a row for a suite under the 600 s cap is itself red |
| `apps/web-platform/infra/sandbox-canary-soak.test.sh` | the retired-canary tokens move from 03 to 08: replace the 03 exclude with 08 and correct the comment |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt` | regenerate with `--write-baseline`; add a dated note like the ADR-324 one |
| `.claude/hooks/grep-q-pipe-guard.test.sh` | `pj_sourced`: for the kept name, return every tracked `ci-deploy-test-[0-9]*.sh` fragment, the alias the pair derivation already uses, plus two probe rows: a fragment the driver does not source is returned, one with another owner is not. Each fragment is printed once. Without it the row `ci-deploy.test.sh \| docker \| drains \| 3` finds 1 definition and the guard is red. Checked with the guard's own functions: 3 today, 1 after the split, 3 with the alias. The pin and all rows stay |
| `plugins/soleur/skills/work/references/work-scratch-sandboxes.md`, `scripts/followthroughs/ghcr-read-retired-8036.test.sh` | one comment each: `CI_DEPLOY_ASSERT_FLOOR` becomes `CI_DEPLOY_EXPECTED_ROWS` |
| `scripts/lint-trap-tempfile-ownership.py` | the driver is one of sixteen, and each sources fragment 01, which holds the EXIT trap: rule (c) reads fragment 01 and the file's own lines, and no longer the driver |
| `.github/workflows/restart-inngest-server.yml` | two comments: the poll-budget guard is now `ci-deploy-replica-restart.test.sh` |
| `.github/workflows/infra-validation.yml` | one comment, same pointer |
| `knowledge-base/engineering/operations/runbooks/canary-probe-set.md` | three pointers: core rows, Guard 7 suites, KB rows |

**Checked, no edit needed.**

- `.github/scripts/test/test-infra-suite-registration-mutations.sh` (M20, M29, M30): the label stays registered.
- `scripts/lint-shell-trace-credential-refusal.py` and its test, `scripts/lint-trap-tempfile-ownership.test.sh`:
  match `ci-deploy-test-*.sh` by shape, or name fragment 07, which stays.
- `apps/web-platform/test/sdk-bash-probe-parity.test.ts` (fragment 03, SDK smoke section stays there) and the
  two `zot-image-staleness` suites (fragment 05, the claim stays there).
- Affected-path selection: `scripts/lib/test-affected-paths.sh` and `scripts/lib/infra-triggers.sh` match the
  `apps/web-platform/infra/` prefix. There is no per-suite edge to add.
- `.gitleaksignore`: fingerprints name a past commit and stay valid.
- About 16 comments in `apps/web-platform/infra/ci-deploy.sh` and one in `soleur-host-bootstrap.sh`: they name the
  family index, which stays. Editing those files would redeliver them to the hosts.
- `scripts/cutover-inngest.sh`: do not touch its "drift-guarded by ci-deploy.test.sh" comment. A row in
  `cutover-inngest-workflow.test.sh` greps for that exact text.
- `knowledge-base/legal/article-30-register.md` names the suite as the place of two redaction rows. Those rows move
  to `ci-deploy-login-hygiene.test.sh`; the family index leads there, so the register stays as it is.
- Other comment pointers (`test-all.sh`, `disk-monitor.test.sh`,
  `inngest-link-resolver.test.sh`, `workspaces-luks-harness.sh`, `canary-bundle-claim-check.test.sh`,
  `curl-w-profiles.sh`, `ghcr-blocked-alert.test.sh`, vitest files, ADR-079, ADR-087, `work/SKILL.md`): the name is still
  a real suite and its header routes the reader.

## Open Code-Review Overlap

1 open review issue names a file in this plan.

- #14354 (an early `exit 0` in an infra suite skips its rows and its floor and still passes) names
  `run-registered-suites.sh`. **Acknowledge:** the gap is in the runner and exists for every suite. This plan
  closes it for the ci-deploy family only, through the trap in fragment 01; the runner-wide gap stays open and its
  reporting is a separate PR by instruction. PR body: `Ref #14354`.

## Architecture Decision (ADR/C4)

No new decision. ADR-252 (presence is registration, matrix legs) and ADR-240 (generated shard data) are used as
written, and ADR-324's scan budget still holds because the fragments only get smaller. C4 is not touched: the
change adds no actor, system, container or data store, only test files run by an existing CI job.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly. The risk is indirect: a lost assertion over
`ci-deploy.sh` could let a bad deploy of the web app through.

**If this leaks, the user's data is exposed via:** no path. The change moves test text and synthesized fixtures;
it reads no secret and no user data.

- **Brand-survival threshold:** none

- threshold: none, reason: only test files, test tables and comments change; no production script, image or
  Terraform input is edited, and the ordered diff and the row-name comparison show that no assertion is lost.

## Observability

```yaml
liveness_signal:
  what: one PASS or RED line per ci-deploy suite in the deploy-script-tests legs, with its time in suite-timings-infra-N
  cadence: every Infra Validation run and every main-health-monitor run
  alert_target: the existing main-health-monitor issue and the Infra Validation failure notice
  configured_in: .github/workflows/infra-validation.yml and .github/workflows/main-health-monitor.yml
error_reporting:
  destination: GitHub Actions annotations per suite, printed by run-registered-suites.sh
  fail_loud: true
failure_modes:
  - mode: a part loses or gains rows
    detection: exact row count in the shared footer
    alert_route: red suite on its leg
  - mode: a fragment is sourced by no suite
    detection: orphan check in the shared footer, in every part
    alert_route: red suite on its leg
  - mode: a part grows toward its bound
    detection: runner kill at 360 s with rc 124, and the suite-timings artifact before that
    alert_route: red suite on its leg, by name
logs:
  where: infra-suite-logs-N artifact on a red leg, suite-timings-infra-N on every leg
  retention: 14 days for the logs
discoverability_test:
  command: grep ci-deploy-key-overlay-refusal apps/web-platform/infra/suite-shard-legs.tsv
  expected_output: "ci-deploy-key-overlay-refusal.test.sh"
```

## Guard Contract

Both guards live in `ci-deploy-test-13-footer.sh` and in the EXIT trap of fragment 01. While planning, that code was
run on stand-in fragments against Guard 1 rows 1 to 13 and Guard 2 rows 1, 2, 3 and 5, plus the must-pass cases:
all 24 verdicts were as listed. Phase 3 repeats it on the committed footer.

### Guard 1 — exact row count per part

**Property.** A part passes only if it counted exactly the number of rows its entrypoint states, less the rows it
reported as skipped for root, and none failed.

**Assembly.** Every part sources fragment 01 first, and every exit of the shell runs 01's EXIT trap. The trap accepts
a zero exit only if fragment 13 ran its count check and no row ran after it. `PASS`, `FAIL`, `TOTAL`,
`CI_DEPLOY_ROOT_SKIPS` and `CI_DEPLOY_FOOTER_TOTAL` are reset only in fragment 01.

**Threat model.** accidental drift: a row lost, added or miscounted while editing, a footer line forgotten, or an
early `exit 0`. Accepted residual: a later fragment that replaces the EXIT trap at top level.

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | one counted row removed from a fragment | RED, count one short |
| 2 | one counted row added after compliant rows, count not updated | RED, count one over (today's floor stays green) |
| 3 | a row fragment sourced twice | RED |
| 4 | a `source` line of a row fragment removed from an entrypoint | RED |
| 5 | `CI_DEPLOY_EXPECTED_ROWS` line removed (the guard's own dispatch) | RED, names the variable |
| 6 | a row that raises `TOTAL` but neither `PASS` nor `FAIL` | RED |
| 7 | `CI_DEPLOY_ROOT_SKIPS=1` exported by the caller, one row removed | RED, because 01 resets it |
| 8 | the sleep-cap marker is non-empty | RED, and the cap message comes before the count message |
| 9 | right count, one row FAIL | RED |
| 10 | the footer's `source` line removed or commented out in one entrypoint, or in all eight | RED, from the trap |
| 11 | a counted row placed after the footer line | RED, from the trap |
| 12 | an early top-level `exit 0` in a fragment, before or after its first row | RED, from the trap |
| 13 | `CI_DEPLOY_FOOTER_TOTAL` exported by the caller, footer line removed | RED, because 01 resets it |
| 14 | a root skip reported by a run that is not root; three skips as root | RED |
| 15 | an `exit 0` above the first `source` line of an entrypoint | that suite is green, every other suite RED and names it |
| 16 | an `exit 0` in fragment 01 after its trap line | RED in every suite, from the trap |
| 17 | a declared count of 0 | RED, not an allowed line |
| 18 | an `exit 0` at the top of fragment 01, above its trap line | RED in every suite, from the entrypoint's own trap |
| 19 | an entrypoint without its trap line | RED in all parts, names it |

**Harness rows.** Must pass: a part with a different, correct count; a root run with one reported skip; an inherited `CANARY_PROBE_TMPDIR` that the trap leaves alone;
a comment after the footer line. An `exit 3` in a fragment stays 3.
Must fail, to show that the harness can see a dead guard: the footer reduced to its last line gives wrong verdicts on
rows 1 to 9 and on Guard 2; the trap check removed gives wrong verdicts on rows 10 to 13.

**Anchor.** The eight counts can be edited in the same diff as the rows. What stands outside that diff is
`row-names-before.txt`, taken from two runs of main before this change, compared by name and not by number.

### Guard 2 — the family structure (first ruled as "no orphan fragment", amended 2026-12-30)

**Property.** Every ci-deploy fragment in the directory is sourced by a suite; every suite holds only the listed entrypoint lines
and sources 01, exactly the fragments of its index row, then 13; index and suites match in both directions.

**Assembly.** The file glob `ci-deploy-test-*.sh`, against exact whole-line `source` statements in
`ci-deploy*.test.sh`. A file of that glob that is executable by the runner is registered by presence (ADR-252).

**Threat model.** accidental drift: a fragment added or an entrypoint removed without its counterpart. Accepted
residual: deleting a fragment together with its only entrypoint and its index row, which is visible as two deleted files.

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | a new `ci-deploy-test-14-x.sh` that nobody sources | RED in all eight parts |
| 2 | an entrypoint deleted | RED in the seven others, names its fragments |
| 3 | a `source` line turned into a comment | RED, the match is the whole line |
| 4 | first fragment compliant, second orphaned | RED, names the second (the loop does not stop early) |
| 5 | the glob matches nothing (directory variable wrong) | RED: the index cannot be read |
| 6 | an orphan named `05b-` or `100-` | RED in all parts |
| 7 | a suite missing from the index, or listed with another fragment | RED in all parts |
| 8 | an index row whose suite is gone | RED in all parts |
| 9 | a sibling suite lost its footer line | RED, names it |

**Harness rows.** Must pass: a fragment sourced by two entrypoints (01 and 13 are). Must fail: rows 1 to 5 when the
loop body is emptied, which the harness must report.

**Anchor.** The glob reads the directory, not a list, so a weakening has to edit the footer itself, which every
part shares and every review of this family sees.

## Domain Review

**Domains relevant:** none beyond engineering

Internal test tooling. No product surface, no user-facing file, no vendor, cost, legal or marketing effect. The
CTO ruled on every technical fork: `knowledge-base/project/specs/archive/20261230-125940-feat-one-shot-13062-split-ci-deploy-suite/decision-challenges.md`.

## Test Scenarios

- Given the split, when each entrypoint runs alone with `bash <file>`, then it exits 0 with its exact row count.
- Given a fragment that nobody sources, when any part runs, then it exits 1 and names the fragment.
- Given a slow runner at twice the p50, when the family runs, then every part finishes inside 360 s.
- Given PR 14866 merges first, when this branch takes main's tables and re-runs the generator command, then only the
  sixteen family rows differ from main.

## Sharp Edges

- `grep -qxF` in the footer reads files, not a pipe, so the grep-q pipe guard does not apply. Keep it that way.
- The Guard 7 setup caches controls per process, so some controls run in both Guard 7 suites. The 180 s bar
  includes that cost.
- The sleep-cap check now also covers fragments 06 and 07. A hit there is a real finding, not a reason to exempt.
- Two PRs that each add a row to the same part can turn main red until the count is corrected. The message says
  what to edit.
- A root run of suite 5 is red by one row, because its mode-000 skip is not counted as a root skip. It is red today
  for the same reason. CI does not run as root.
  > **Superseded 2026-12-30 (review):** all four rows that a root run skips now raise the root-skip count. A green root run
  > of the whole family has not been shown.
- `--runs 5` on main must not price the family before five main runs carry the new suites: older runs still hold
  a 700 s `ci-deploy.test.sh`.
- The first push is red on purpose. Say so in the PR body until the `exit 1` line is gone.
- The sleep cap counts calls inside one deploy run, not over the suite, so checking it in eight footers widens
  nothing. Its block prints a row only when the cap fired, so it is not part of any expected count.
- The drift gate reports `measured→estimate` for `ci-deploy.test.sh` until the next full regen prices it.
- `tenant-integration` is required and flaky under overlap: re-run it once at most and never raise its timeout.
  Merge without admin rights.
- Issue numbers in the PR body: `Closes #13062`; every other number uses `Ref`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "split apps/web-platform/infra/ci-deploy.test.sh into independently runnable registered suites" [brief] | Design, Phase 1 | mapped |
| 2 | "no part comes near its time bound" [brief] | Phase 4 steps 2, 4 and 5 | mapped |
| 3 | "the infra legs of Infra Validation get shorter" [brief] | Expected effect, Phase 5, Phase 6 | mapped |
| 4 | "how the cases divide (measured time per fragment or section, not line counts" [brief] | Research Insights table | mapped |
| 5 | "which sections depend on state set by earlier fragments" [brief] | state table | mapped |
| 6 | "how any assertion floor/count check is split without losing an assertion (prove before = after by count and by name)" [brief] | footer, Phase 4 step 1 | mapped |
| 7 | "the table rows for each new suite" [brief] | Table rows | mapped |
| 8 | "Every consumer that names ci-deploy.test.sh must be swept" [brief] | Files to Edit, "Checked, no edit needed" | mapped |
| 9 | "Regenerate shard tables with the generator, never by hand." [brief] | Table rows commands | mapped |
| 10 | "open and queued PRs that edit these tables must be listed and an order agreed" [brief] | Phase 5 | mapped |
| 11 | "If this change needs no scripts/ table edit, say so." [brief] | Research Reconciliation | mapped |
| 12 | "Keep the design simple" and "Do not rewrite test cases." [brief] | verbatim moves, Cut List | mapped |
| 13 | "report_orphans in run-registered-suites.sh is a SEPARATE next PR; do not include it." [brief] | excluded, see Open Code-Review Overlap | mapped |
| 14 | "before and after numbers are commented on #11556" [brief] | Phase 6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Eight entrypoints and six new fragments | "independently runnable registered suites" | asked |
| Exact count | "without losing an assertion" | asked |
| Footer check in the EXIT trap | — | inferred — justification: only the footer makes a FAIL row red, and the split turns one such line into eight; without the check a part can lose it and stay green; the CTO ruled it in |
| Resolver edit in the grep-q guard | "Every consumer that names ci-deploy.test.sh must be swept" | asked |
| Orphan-fragment check | — | inferred — justification: a split creates a new way to lose rows, a fragment that no suite sources; the CTO ruled it in |
| Bound, baseline and exemption rows removed | "bounds may only shrink" | asked |
| Fixture baseline and runbook pointers | "Every consumer that names ci-deploy.test.sh must be swept" | asked |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform/infra`, `scripts`, `.github/workflows`, `plugins/soleur`, `.claude/hooks`
- Planned files: 34 | Estimated changed lines: about 9,500 by diff, of which about 250 are new; the rest is moved
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The moved bytes, the bound rows, the tables and the readers must change together,
  because each half alone is red. Review effort goes to the conservation check and about 250 new lines.

## Acceptance Criteria

### Pre-merge

- [x] AC1. `bash apps/web-platform/infra/run-registered-suites.sh --enumerate` shows the sixteen family suites, and `git ls-files -s` gives mode
      100755 for each.
- [x] AC2. The ordered diff of each rebuilt old fragment equals the expected hunks written in Phase 1, against the main
      commit that is the merge base of the final head.
- [x] AC3. Row names: `diff row-names-before.txt after.txt` prints exactly three added lines, all row 7.13.
- [x] AC4. Row counts: the sixteen parts report 83, 57, 53, 44, 31, 48, 48, 131, 105, 50, 15, 17, 51, 59, 86 and 17 (order of the
      family index), sum 895, 0 failed, in CI.
- [x] AC5. Over every Infra Validation run of the final split that uploaded times, at least three, no family part is over
      180 s and none ended with `rc=124`.
- [x] AC6. In one monitor dry run on the branch, every part finishes inside 360 s. Run 52735466717: all sixteen parts
      passed, and none has its own bound, so each was inside the 360 s kill limit. That job uploads no time per suite.
      It went red on five suites this PR does not touch.
- [x] AC7. `ci-deploy.test.sh` has no entry in `_SUITE_BOUNDS`, in `suite-bounds-baseline.tsv` or in
      `suite-weight-exemptions.tsv`, and no other bound changed; `suite-bounds-ratchet.test.sh` and
      `test-all-corpus-weight-budget.test.sh` are green in CI.
- [x] AC8. Against main, the infra tables differ only in the sixteen family rows, and each table has all sixteen; `scripts/suite-durations.tsv` and
      `scripts/suite-shard-legs.tsv` do not differ.
- [x] AC9. `.claude/hooks/grep-q-pipe-guard.test.sh` is green in CI. Its diff is the resolver function and its probe
      rows; the `drains | 3` pin is unchanged, and `PJ_TRIPLES` equals the value derived on the final merge base.
- [x] AC10. Every row of both mutation matrices gives the expected verdict on the stand-in directory.
- [x] AC11. Row 7.13 prints 12 both-site rows in the decision suite, and the refusal, refusal-edges and lifecycle suites together print 31.
- [x] AC12. `apps/web-platform/infra/ci-deploy.sh` and `soleur-host-bootstrap.sh` are not in the diff.
- [ ] AC13. The order with PR 14866 is applied and the open-PR list is re-checked just before auto-merge is armed.

### Post-merge

- [ ] AC14. Before and after numbers are commented on #11556, including which suite now sets the longest leg.
- [ ] AC15. #11679 carries the note on the next full infra regen.
