---
title: "fix(inngest-health): name the inherited-done state awaiting-resume and stop false gate-witness alerts"
date: 2026-12-07
slug: fix-inngest-health-awaiting-resume-and-witness-alerts
branch: feat-one-shot-inngest-health-awaiting-resume-witness
issue: 13534
closes: [13534, 13660]
refs: [10390]
type: bug
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix(inngest-health): name the inherited-done state awaiting-resume and stop false gate-witness alerts

`lane: cross-domain` is the fail-closed default: this branch has no `spec.md` to take a lane from.

## Enhancement Summary

**Deepened on:** 2026-12-07. **Sections enhanced:** Proposed Solution (A1, A2, A4, B3, B4),
Files to Edit, Observability, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies &
Risks, Scope Check.

**Agents used:**
- `soleur:engineering:review:architecture-strategist`
- `soleur:engineering:review:test-design-reviewer`
- `soleur:engineering:review:observability-coverage-reviewer`
- `soleur:engineering:research:repo-research-analyst` (precedent diff)
- A verify-the-negative and post-edit self-audit pass.

The deepen-plan halt gates were all run mechanically:
- 4.6, 4.7, 4.8, 4.11 and 4.12 pass.
- 4.9, 4.10 and 4.13 do not fire.

### Key Improvements

1. **The direct-execution mode is written so it cannot break the heartbeat feeder.** It must be an
   `if … fi` block. A `[[ … ]] && { … }` tail returns 1 when sourced, and the feeder fails closed on
   a non-zero `source`.
2. **The cutover workflow's injection guard is accounted for.** It is
   `cutover-inngest-workflow.test.sh` L2, which counts `${{ inputs.op` references. The plan also
   corrects its earlier "only trigger" claim: the workflow has a push trigger, scoped to its own
   path, whose job executes nothing.
3. **A failing `--file-refusal` helper now fails loudly.** It emits an `::error::` and exits 1 after
   writing its outputs, so the crash filer reports it. Previously it fell back to `false`
   silently.
4. **The stubs are strict and match the real shapes.**
   - The guard-read and `gh` stubs refuse unmodeled argv.
   - The `gh run list` shape was captured live.
   - The BLOCK-then-exit-1 stub gives the rc check real weight.
   - New rows cover a 4-argument call, a foreign `host_name`, and title-filter collisions.
5. **The CI `paths:` filter and the Observability layer citations are corrected.** The checkout
   row now says no Sentry check-in is sent without a checkout. The storage issue also closes once
   the flag is terminal `done`.

### New Considerations Discovered

- **The W-C2 scenario cannot pin the `!cancelled()` producers.** Under a cancelled job,
  `!cancelled()` is already false, so W-C1 (checkout failure) is the scenario that pins them.
- **The emitter lint classifies whole files.** It says nothing about the new read, so Guard 1
  mutations 2, 2b and 3 are the proof that the read is emitter- and host-selected.

## Overview

Two defects in `.github/workflows/scheduled-inngest-health.yml` (the 15-minute inngest health
watchdog), batched as one hygiene PR under epic #10390, theme "health-check wording and witness
alerts". Two false witness alerts were closed on 2026-12-07 because of exactly these defects.

1. **#13534, dedicated-host arm.** After a host replace, the new host inherits
   `INNGEST_CUTOVER_FLIP=done` from Doppler but has no root-disk done-owner marker, so
   `inngest-server-flip-guard.sh` refuses every start and the unit sits in `activating`. This
   is the documented inherited-`done` state, and its recovery is one `cutover-inngest.yml
   -f op=resume` dispatch plus approval of the `inngest-cutover` environment. The arm
   currently grades it `not-serving` and writes "NOT serving and UNEXPLAINED ... a genuine
   diagnosis". On 2026-12-04 that wording was posted for 3.5 hours while the resume run sat
   waiting for approval, and five releases were refused meanwhile. Fix: a new verdict,
   `awaiting-resume`, backed by evidence. Its detail names the recovery, and names a waiting
   `op=resume` run when one exists. It files through the existing dedicated-host issue.
2. **#13660, execute-gate witness arm.**
   - (a) A streak-storage failure (fetch, seal, assert or upload) files under the refusal-streak
     title and body ("refused 0 consecutive runs").
   - (b) The refusal issue closes only on `satisfy`, which can never happen once the flag is
     terminal `done`, because the witness is then permanently `suppressed`.
   - (c) A failed or cancelled checkout makes the `always()` witness and crash steps run
     without the repository and file "witness consumer is broken". In the same run
     (44143377825), the dedicated arm's crash step also filed a false issue.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue/brief) | Codebase reality | Plan response |
|---|---|---|
| "on a host generation that has not reached its done-owner marker" (#13534) | The probe row (`probe_schema=10`, `inngest-bootstrap.sh:1450`) has **no** done-owner field. The only off-host evidence is the flip guard's journald lines under `SYSLOG_IDENTIFIER=inngest-server-flip-guard` (`inngest-server-flip-guard.sh:61`), shipped by Vector's `include_units` because the guard is `inngest-server.service`'s ExecStartPre. The guard logs `BLOCK: cutover flag='done' but this host carries no done-owner marker ...` (`:156`) on each refused start, two other `BLOCK:` kinds (`:97`, `:113`), and `ALLOW: is_prod=… flag=…` (`:169`) on each allowed start. | Evidence comes from a second, conditional Better Stack read of the flip-guard rows (CTO ruling F1). `seen` requires the **newest** flip-guard row for this host to be the done-owner BLOCK (ruling R5), so a host whose resume was already approved is not told to resume again. |
| "any `cutover-inngest.yml` run already waiting" | `cutover-inngest.yml` has no `run-name`, so `displayTitle` is the workflow name and the `op` is invisible. `rollback` also waits behind the same `inngest-cutover` gate. No code reads this workflow's run name today (`git grep 'Cutover Inngest'` hits only its `name:` line). | Add `run-name: cutover-inngest ${{ inputs.op }}` and keep only waiting runs whose `displayTitle` is exactly `cutover-inngest resume` (ruling R4). |
| "Skip both [witness, crash] when checkout did not succeed" (#13660 item 3) | Run 44143377825 had checkout `cancelled`. The `always()` witness and the dedicated arm both crashed, and both crash steps filed issues. The crash filers key on `outcome != 'success' && outcome != 'skipped'` (`:1110`, `:1495`); every other consumer keys on a producer's outcome or output. | Gate the six producers (`dedicated`, `witness-fetch`, `witness`, `witness-seal`, `witness-assert`, `witness-upload`) on `steps.checkout.outcome == 'success'`. A skipped producer makes every consumer false. A test pins the consumer shapes that keep this true (ruling R2). |
| "the close step fires only on `action == 'satisfy'`" | Confirmed (step "Auto-close gate-witness issue"). The crash issue has **no** close at all, so a false crash filing also never closes. | Add closes for the refusal issue (suppressed + done), the new storage issue and the crash issue (rulings F4 iv, R6). |
| Existing tests for the witness steps | Only text-level `grep` asserts (`inngest-gate-witness-classify.test.sh:150-165`). No test evaluates a witness `if:` or executes a witness filing body. | Add an `if:` evaluation matrix using `plugins/soleur/test/lib/gha-expr.py`, plus an executed storage-filer body with a stubbed `gh`. |

## Research Insights

**Premise validation (Phase 0.6).** #13534, #13660 and #10390 are all OPEN, with no closing PR
(`gh issue view`, 2026-12-07). No open PR touches the planned files. #13557 and #13640 match the
workflow search, but `gh pr view --json files` shows no overlap. `collision-precheck.sh` exited
10 for both issues on foreign `test-all.sh` processes from an unrelated worktree
(`feat-one-shot-ledger-renewal-doc-nits`). That is a process-name match, not a duplicate of this
work. Cited runs were checked with `gh run view`:

- 44143377825: checkout `cancelled`, witness `failure`, crash step `success`. "Dedicated-host
  consumer crashed" also ran with `success`.
- 47581484883: fetch `failure`, assert `failure`, file step `success`.

The cited symbols exist on this branch (forked from main at `d1f7389320`). ADR corpus grep for
`done-owner|inherited done|gate witness|streak`: the hits are ADR-100 and ADR-296. Neither
rejects the proposed mechanisms. ADR-296 is the artifact carrier, and this plan does not change
it.

**Property List (Phase 0.6b).**

- P1: When the dedicated host is refusing to start on an inherited `done`, the watchdog says so and
  names the one recovery and any waiting `op=resume` run. It does not call the state unexplained.
- P2: A dedicated host that is not serving for any other reason is still reported as
  `not-serving`/unexplained. The new label is never applied without evidence that the guard is
  the cause **now**.
- P3: A streak-storage failure is reported as a storage failure, naming the failed step. It is
  never reported as a refusal streak.
- P4: Every witness issue class closes itself on the first run that measures its condition
  cleared, including after the cutover flag reaches terminal `done`.
- P5: A run whose checkout did not succeed files no witness or dedicated-host issue. The checkout
  failure stays visible elsewhere (Sentry check-in, red run).

**Cut List (Phase 0.6b and plan review).**

- A `done_owner=` probe field → P1 → cut. The guard rows already on the warehouse carry the
  same fact, and a new field needs an image rebuild, a host replace and a `probe_schema` bump
  across every schema consumer (ruling F1).
- Feeder changes → P1 → cut. The feeder keeps `fail_beat`, because its 4-argument call stays
  `not-serving` (ruling F2).
- A separate awaiting-resume filer step and title → P1 → cut at plan review (ruling R1). The
  existing filer already carries `action-required` + `priority/p1-high`; the DETAIL arm alone
  removes the UNEXPLAINED wording, and one issue per outage avoids a second issue opening when
  the state flips.
- The checkout conjunct on all 17 family steps → P5 → cut to the six producers (ruling R2).
- Extending `gha-expr.py` with relational operators → test of P3 → cut. The threshold moves into
  the classifier script (rulings F6, R3).
- Runbook edit at `:3032-3036` (feeder routing) → no property: the feeder is unchanged, so the
  text stays true. Cut at plan review.

**Value-proposition measurement (0.6c).** No cost or performance claim. The one cost property is
that the extra Better Stack read runs only on `activating` + `done` rows. It is pinned by an
argv-count assertion (Test T-D9).

**Relevant files** (line numbers on `d1f7389320`):

- `scripts/inngest-dedicated-host-classify.sh:37-58`: the classifier.
- `.github/workflows/scheduled-inngest-health.yml`:
  - `:77`: checkout step, no `id`.
  - `:895-1043`: the `dedicated` step. The probe read uses `PROBE_LIMIT=500` because `--grep` is
    a substring match (#8846), and the newest row is the last one (`tail -1`), so the reader
    returns rows oldest-first. The DETAIL case is at `:1031-1043`.
  - `:1051-1158`: brake note, filer (literal `TITLE=` at `:1068`, label-only dedupe at `:1081`,
    labels `action-required` + `priority/p1-high` at `:1093-1094`), crash (`:1110`), healthy
    close (`:1146`).
  - `:1165-1210`: `nolive`, unchanged.
  - `:1267-1526`: witness family. Refusal filer `if:` at `:1447`, crash filer at `:1495`.
  - `:1528-1556`: Sentry final check-in.
- `.github/workflows/cutover-inngest.yml:22-25`: `name:` and `on: workflow_dispatch` (the only
  trigger). No `run-name`. Precedent for `run-name:` with inputs: `inngest-key-rotate.yml:50`.
- `apps/web-platform/infra/inngest-server-flip-guard.sh`: `LOG_TAG` `:61`, BLOCK lines `:97`,
  `:113`, `:156`, ALLOW `:169`. Each refused start also writes an `ERROR:` stderr line (`:164`)
  that matches the substring but not the emitter.
- `scripts/betterstack-query.sh:410-475`: `--grep` may repeat, and the terms are OR-combined as
  `raw LIKE '%…%'`. The newest `--limit` rows are kept (`:484-501`).
- `scripts/inngest-gate-witness-classify.sh`: verdict→action table. CLI `<token> [flag]` and
  `--selftest`. It dispatches on `case "${1:-}"`, and its `*)` arm treats any unknown argument
  as a token.
- `scripts/monitor-streak-state.sh:205`: seal dies on an empty verdict, so a crashed witness also
  fails seal.
- `scripts/inngest-probe-heartbeat-feeder.sh:351` (4-arg call) and `:466-473` (case arms).
  Unchanged.
- `scripts/lib/bs-emitter-row.sh`: the shared emitter-selection jq defs (`BS_EMITTER_MARKER_ROW_JQ`,
  `bs_emitter_marker_row($e;$m)`, with a selftest and load contract). `lint-betterstack-emitter-read.sh`
  counts a source of it as an emitter-selected reader.
- `apps/web-platform/infra/inngest-dedicated-host-classify.test.sh`:
  - `c_case` table at `:53-89`.
  - Verdict-token no-restart loop at `:107`.
  - `always()` count regex `^ *if: always\(\) && steps\.dedicated\.` (>=4), in the block starting near `:173` (anchor: the regex itself).
  - Exact `!= 'stopped-by-brake'` text assert near `:185` (anchor: `grep -qF "steps.dedicated.outputs.verdict != 'stopped-by-brake'"`).
  - `run_arm` with the stub reader at `:223-258`; it re-exports the step's `env:` by hand
    (`PROBE_WINDOW` at `:251`) and the arm body runs `set -u`. `arm_case` starts at `:262`.
  - `nolive_case` rows at `:603-635`.
  - `EXPECTED_ASSERTIONS=134` at `:661`.
- `apps/web-platform/infra/inngest-gate-witness-classify.test.sh`: text-level wiring asserts at
  `:150-165`, `EXPECTED_ASSERTIONS=52` (`:170`). The file is in `guard-vacuity-floor`'s
  PROMOTED_FILES.
- `apps/web-platform/test/server/watchdog-workflow-idempotence.test.ts:86-118`. It counts
  title-filtered `EXISTING=$(gh issue list` lookups in steps that create issues (20 of 22 today;
  the label-only two are the dedicated-host and no-live-scheduler filers) and pairs each with the
  nearest preceding literal `TITLE="..."` (regex `^\s*(?:ISSUE_TITLE|TITLE)="([^"$]*)"\s*$`).
- `plugins/soleur/test/lib/gha-expr.py`: Actions `if:` evaluator (`== != ! && || ()` plus status
  functions; no relational operators). Job status is `success` unless the context sets
  `__job_status`. The docstring says only `sole-copy-drift-check.test.sh` imports it.
- `scripts/lib/test-affected-paths.sh:2700-2713`: the hand-declared edge block that names
  `gha-expr.py` for `sole-copy-drift-check`, because derived edges cannot reach it.
- `scripts/alarm-issue-filing-guard.test.sh`: every issue-filing step needs a status function,
  and closes on "empty means good" need a producer-liveness guard.
- `scripts/lint-gh-dedupe-shape.py`: an `EXISTING=$(gh issue list …)` capture needs an outside
  `|| { echo "::error::…"; EXISTING=""; }` disposition. It currently reports
  `unclassified: 0`.
- `scripts/lint-workflow-errexit-capture.py`: rc must be captured with `|| rc=$?`, never
  swallowed.
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`:
  - `:36-91`: the inherited-done section. `:82-86` (anchor: the sentence containing "UNEXPLAINED") literally says the watchdog reports this as
    `not-serving` "UNEXPLAINED" (#13534).
  - `:1148-1150`: the dedicated-host arm paragraph.

**Institutional learnings applied:**

- `2026-07-30-the-guard-i-wrote-for-the-failure-path-could-not-run-on-the-failure-path.md`: every
  new filer keeps `always()`. A bare condition inherits `success()` and skips on the runs it
  exists for.
- `2026-08-09-the-monitor-reported-success-and-i-read-the-field-that-cannot-say-otherwise.md`:
  closes key on step **outcomes** or non-empty equality, never on empty outputs.
- `2026-11-10-a-closed-allow-list-that-pins-names-leaves-the-deny-list-one-level-down.md`: the
  `gha-expr.py` harness diverges from the runner. `!` binds looser than `==`, and unmodelled
  contexts read null. Write `if:` strings without bare `!x == y` shapes, and pin the exact
  expressions as well as evaluating them.
- `2026-08-09-my-suites-were-hermetic-so-they-certified-a-gate-reached-through-a-dead-read.md`:
  exact assertion floors are derived from a green run and never guessed.
- `2026-07-08-inngest-cutover-authoring-review-and-observability-allowlist.md`: a `logger -t` tag
  is invisible off-box unless Vector ships it. The flip-guard tag rides `include_units =
  ["inngest-server.service", …]` (`vector.toml:112`).
- `2026-09-27-the-recovery-procedure-i-wrote-to-stop-a-double-fire-could-cause-one.md`: check the
  recovery we tell the operator to run against the hazard it guards. This is why `awaiting-resume`
  requires the newest guard row to be the done-owner BLOCK. `op=resume` writes `flushed`, which
  must never be recommended to a host that is already resumed or crash-looping for another reason.

**CLAUDE.md / AGENTS conventions:**

- `hr-type-widening-cross-consumer-grep` / `cq-union-widening-grep-three-patterns`: a new verdict
  token means sweeping every consumer. Sweep done: the workflow DETAIL case, the filer `if:`
  (admits any non-`healthy`, non-brake verdict, so `awaiting-resume` files without an `if:`
  change), `nolive` (regex `^[a-z-]{0,32}$` admits the token, and any non-`healthy` verdict
  alarms, which is correct), the feeder (unchanged, 4-arg), the runbook, and
  `heartbeat-manifest.ts:369` (comment only, still true).
- `hr-observability-layer-citation`: run annotations (layer 6), GitHub issues harvested by
  operator-digest (`action-required`), Sentry cron monitor `scheduled-inngest-health`.
- `cq-assert-anchor-not-bare-token`: new text asserts anchor on full `if:` conjunctions and
  titles, not bare tokens.
- `cq-test-fixtures-synthesized-only`: every guard-row and probe fixture is synthesized with
  `row_json`.

**Functional overlap / community discovery (1.5, 1.5b).** Skipped, with this reason. This is a
repo-internal watchdog bug fix with no community-registry analogue. The stack (bash and GitHub
Actions) is covered by the built-in agents, and nothing is to be installed.

**External research (1.6).** Skipped. The codebase has the established patterns: extracted pure
classifiers, executed `run:` bodies under stubs, `gha-expr.py`, and the shared emitter-row lib.
The `gh run list --status` enum was checked locally: `gh run list --help` lists
`{queued|completed|in_progress|requested|waiting|pending|action_required|…}`.

## Proposed Solution

### Part A — `awaiting-resume` (#13534)

**A1. Classifier** (`scripts/inngest-dedicated-host-classify.sh`). Signature becomes
`classify_dedicated_host rows active code flag [owner_evidence]`. The new arm runs **after** the
`healthy` check and before the brake case:

```bash
# scripts/inngest-dedicated-host-classify.sh — new arm (sketch)
if [[ "$active" == "activating" && "$flag" == "done" && "${5:-}" == "seen" ]]; then
  echo "awaiting-resume"; return 0
fi
```

- The arm requires **exactly** `seen`. An absent 5th argument (the feeder's call), `none`,
  `unread` and any other value fall through to the existing table, so `activating`+`done`
  without evidence stays `not-serving`.
- The evidence vocabulary is three values (ruling R8): `seen`, `none` (the read worked and the
  newest guard row is not the done-owner BLOCK, or there is none), `unread` (the read or its
  selector could not run). `unread` is OUTSIDE the positive set by construction.
- Update the header's verdict list and the ordering note. Explain why evidence is required:
  `op=resume` writes `flushed` (runbook `:93-98`), and it must only be recommended when the guard
  is provably the cause now.
- Add a direct-execution mode (ruling R8), in exactly this form as the file's last block:

  ```bash
  if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    classify_dedicated_host "$@"
    exit 0
  fi
  ```

  It must be an `if … fi`, never a `[[ … ]] && { … }` tail. When sourced, the tail form returns 1,
  and the feeder treats a non-zero `source` as an unloadable lib (`if ! source "$_ic_lib" || …`
  in `inngest-probe-heartbeat-feeder.sh`, the `_ic_lib` block). It would then stop beating and
  open a heartbeat incident. "Mirroring" `scripts/inngest-gate-witness-classify.sh` means the CLI
  shape only: that script is never sourced, and its unconditional `case` exits 2 on an empty
  argument, so its dispatcher must not be copied. This gives the `discoverability_test` a
  pipe-free, `$`-free command that asserts the verdict itself.

**A2. Workflow `dedicated` step**:

- **Gate.** The `if:` becomes `always() && steps.checkout.outcome == 'success'` (producer gate,
  ruling R2).
- **New env:** `GH_TOKEN: ${{ github.token }}`, `GH_REPO: ${{ github.repository }}`,
  `OWNER_WINDOW: 30m`, `OWNER_LIMIT: 500`. Comment on `OWNER_WINDOW`: with `RestartSec=300` the
  guard logs at least six rows per window; a quieter guard fails safe to `not-serving`.
- **Evidence block.** It runs after `ACTIVE`/`CODE`/`FLAG` are extracted, and only when
  `ACTIVE == activating && FLAG == done`.
  1. Load `scripts/lib/bs-emitter-row.sh` per its load contract:
     - `unset BS_EMITTER_ROW_JQ BS_EMITTER_MARKER_ROW_JQ` first.
     - Default path `${BS_EMITTER_ROW_LIB:-$GITHUB_WORKSPACE/scripts/lib/bs-emitter-row.sh}`.
     - Prove the loaded def with `bs_emitter_row_selftest`.
     - On failure: set `OWNER=unread`, emit
       `::warning::#13534 dedicated-host arm: selector_unavailable lib=<path> — inherited-done
       evidence not read; grading not-serving`, and do **not** exit 1. The primary measurement
       succeeded, so a missing evidence lib degrades to today's verdict instead of crashing the
       arm.
  2. `OWNER_ROWS="$(bash "$GITHUB_WORKSPACE/scripts/betterstack-query.sh" --since "$OWNER_WINDOW"
     --grep 'inngest-server-flip-guard' --limit "$OWNER_LIMIT" 2>"$OWNER_ERR")" || OWNER_RC=$?`.
     One query returns every flip-guard row kind (BLOCK, ALLOW, DIAGNOSTIC) plus noise rows that
     quote the tag; the emitter clause below discards the noise. The rc is captured, and stderr
     goes to a temp file that is removed afterwards. Same discipline as the primary read,
     including `returned=<n>/<limit>` in the detail so a saturated window is visible.
  3. On rc≠0: set `OWNER=unread` and emit a `::warning::` with the rc (and the
     `bs_read_classify` class when the classifier lib loads, as the primary read does).
  4. On rc=0, select with jq, newest last (the reader returns rows oldest-first, the same
     assumption the probe read's `tail -1` makes):
     - `jq -R -r "$BS_EMITTER_MARKER_ROW_JQ"' fromjson? | .raw? | fromjson? |
       select(bs_emitter_marker_row("inngest-server-flip-guard"; "BLOCK:") or
       bs_emitter_marker_row("inngest-server-flip-guard"; "ALLOW:")) | select(.host ==
       env.DEDICATED_HOST and .host_name == env.DEDICATED_HOST_NAME) | .message' | tail -1`
     - The jq rc is captured. A jq failure sets `OWNER=unread`. It does not crash.
     - `OWNER=seen` only when that newest message starts with `BLOCK: ` and contains
       `no done-owner marker`. An `ALLOW:` row, either other `BLOCK:` kind, or no row at all
       gives `OWNER=none`.
- **Classify.** `VERDICT="$(classify_dedicated_host "$N" "$ACTIVE" "$CODE" "$FLAG" "$OWNER")"`.
  The log line gains `owner_evidence=$OWNER`.
- **Waiting-run lookup.** Only when `VERDICT == awaiting-resume`:
  - `WAIT_JSON="$(gh run list --repo "$GH_REPO" --workflow cutover-inngest.yml --status waiting
    --limit 10 --json databaseId,url,displayTitle,createdAt 2>"$WAIT_ERR")" || WAIT_RC=$?`.
    On rc≠0, emit `::warning::#13534 waiting-run lookup failed rc=<n> stderr_bytes=<n>`. Do not
    echo the raw stderr text. Remove the temp file afterwards. The real output is a JSON array,
    newest first, with exactly the requested keys. It was captured on 2026-12-07; today every
    `displayTitle` is `Cutover Inngest (durable-backend Phase 2)`, which is why A4 is needed.
  - Keep only runs whose `displayTitle` is exactly `cutover-inngest resume` (ruling R4). A
    waiting `rollback` is never offered for approval. Do not list `in_progress`: such a run is
    already approved.
  - Render the matching URLs through `strip_log_injection`.
  - On a match the detail says `Approve <url>`. With no match, or when the list fails, it says
    `Dispatch: gh workflow run cutover-inngest.yml -f op=resume` with the runs-page link, and on
    failure adds `(waiting runs could not be listed, gh rc=<n>)`. Runs dispatched before this PR
    show the old display title and fall back to the safe "Dispatch" wording.
- **DETAIL arms.** `case "$VERDICT"` gains an `awaiting-resume` arm:
  > NOT serving, and the cause is known: this host generation inherited
  > `INNGEST_CUTOVER_FLIP=done` without its done-owner marker, so inngest-server-flip-guard
  > refuses every start (newest guard row within ${OWNER_WINDOW} is the done-owner BLOCK;
  > server_active=activating). This is the documented post-replace state, not a fault. Next step:
  > <Approve <url> | Dispatch: gh workflow run cutover-inngest.yml -f op=resume, then approve the
  > `inngest-cutover` environment>. Releases are refused at the `inngest_link` self-gate until the
  > host serves; after it serves, re-run the newest refused release's deploy (`gh run rerun
  > <run-id> --failed`). Runbook: inngest-server.md § Inherited `done` after a host replace.

  - The `not-serving` arm keeps the word UNEXPLAINED. When the evidence read ran (that is,
    activating + done), it appends `(inherited-done check: owner_evidence=<none|unread>)`. This
    tells the reader the known cause was checked and not found, or could not be checked.
  - The `*` arm keeps today's text.
- **Outputs.** The `$GITHUB_OUTPUT` block is unchanged apart from the verdict value; the evidence
  value travels in the log line and the detail. The arm still never writes `failure_mode`
  (asserted near test `:113-116`; anchor: the `failure_mode` assertion).

**A3. Workflow issue routing** (ruling R1: one issue per host outage):

- The "File or comment dedicated-host issue" `if:` is **unchanged** and byte-identical. It
  already admits any verdict other than empty, `healthy` and `stopped-by-brake`, so
  `awaiting-resume` files or comments through it with its own DETAIL.
- Its dedupe becomes title-filtered on its existing literal
  `TITLE="[ci/inngest-dedicated-host] Dedicated inngest host is not serving"`, matching the crash
  step's form. Today the label-only lookup can comment on the crash step's "consumer is broken"
  issue, which shares the label.
  `EXISTING=$(gh issue list … --limit 100 --json number,title 2>/dev/null | jq -r --arg t "$TITLE" '[.[] | select(.title | contains($t))][0].number // empty' 2>/dev/null) || { echo "::error::…"; EXISTING=""; }`.
- The brake note, crash step and healthy close are unchanged. A skipped `dedicated` step leaves
  `verdict` empty and outcome `skipped`, so each is false.

**A4. Cutover run name** (ruling R4). `.github/workflows/cutover-inngest.yml` gains, after
`name:`, `run-name: cutover-inngest ${{ inputs.op }}`. It is display-only. Nothing reads this
workflow's run name: the in-flight pollers in `scripts/key-rotate.sh` and
`scripts/inngest-key-rotate.sh` list its runs by `databaseId`, and `scripts/cutover-inngest.sh`
and `apply-web-platform-infra.yml` only print `gh run list` commands for the operator. `run-name`
is not a shell context, so it adds no injection path.

- **Triggers.** Besides `workflow_dispatch`, the workflow has a `push` trigger on `main`, scoped to
  its own path. That trigger exists to register the workflow. Its only job is gated
  `if: github.event_name == 'workflow_dispatch'`, so a push run executes nothing. On a push run
  `inputs.op` is empty and the title reads `cutover-inngest ` (with a trailing space), which never
  equals `cutover-inngest resume`. Merging this PR fires one such no-op push run.
- **Existing guard.** `apps/web-platform/infra/cutover-inngest-workflow.test.sh` assertion L2
  counts `${{ inputs.op` across the whole file and requires exactly 1, the `env: OP:` line, as
  an injection guard. Update it to require exactly two references: the `OP:` line, plus one line
  that is exactly `run-name: cutover-inngest ${{ inputs.op }}`. Keep the "no other occurrence"
  intent. Do not dodge the regex with `format(...)`: that weakens the guard without saying so.
- **Pin.** The dedicated suite pins the exact line, because the A2 filter depends on it.

### Part B — gate-witness alerts (#13660)

**B1. Checkout id.** The probe job's checkout becomes
`- id: checkout` / `uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1`.
The SHA pin is unchanged. This lands **first** (Phase 1), because A2 and B4 reference it.

**B2. Threshold helper** (`scripts/inngest-gate-witness-classify.sh`, ruling R3). Add the
subcommand `--file-refusal <action> <streak>`, dispatched in the `case` **before** the `*)`
token arm. It prints `true` iff `action == refusal` and `streak` is a decimal
`>= IGW_REFUSAL_FILE_STREAK`. That constant is **new**, set to 8 (today's literal in the
workflow `if:`). Otherwise it prints `false`, and a non-decimal streak gives `false`. Add
`--selftest` rows: refusal 8 → true, refusal 7 → false, suppressed 12 → false, refusal `''` →
false, and an assertion that `--file-refusal` output is always `true` or `false` (never a token
such as `refusal`). Update the usage line.

**B3. Witness body.** After the streak bookkeeping:
`FILE_REFUSAL="$(bash "$GITHUB_WORKSPACE/scripts/inngest-gate-witness-classify.sh" --file-refusal "$ACTION" "$NEW_STREAK")" || FILE_REFUSAL=false`,
capturing the rc. The `||` sits on the assignment itself, so the step's `bash -e` cannot abort the
witness before its outputs are written. Then `echo "file_refusal=$FILE_REFUSAL"` goes into the
outputs block.

The fallback must not be silent (`cq-silent-fallback-must-mirror-to-sentry`). If the helper's rc
is non-zero, or its output is anything other than `true` or `false`, the step:

1. writes `file_refusal=false`;
2. writes every other output (so seal still gets its verdict);
3. emits `::error::#13660 file-refusal helper failed rc=<n> output_ok=false`;
4. exits 1 as its **last** statement.

The existing crash filer then files "witness consumer is broken" with the cause, and the new crash
close clears it on the next good run. Without this, a misdispatched helper (for example one that
prints a token through the `*)` arm) would stop all refusal filing for good, with no signal. The
storage filer stays false here, because it requires witness `success`.

**B4. Step conditions.** Only the producers gain the checkout conjunct (ruling R2):

| Step | New `if:` |
|---|---|
| witness-fetch, witness-seal, witness-assert | `${{ !cancelled() && steps.checkout.outcome == 'success' }}` |
| witness | `always() && steps.checkout.outcome == 'success'` |
| witness-upload | existing `${{ … }}` + `&& steps.checkout.outcome == 'success'` |
| refusal filer (renamed "File or comment gate-witness refusal issue (#8080, streak >= 8)") | `always() && github.ref == 'refs/heads/main' && steps.witness.outputs.file_refusal == 'true'` |
| **new** storage filer "File or comment gate-witness storage-failure issue (#13660)" | `always() && github.ref == 'refs/heads/main' && steps.witness.outcome == 'success' && steps.witness.outputs.flag != 'done' && (steps.witness-fetch.outcome == 'failure' \|\| steps.witness-seal.outcome == 'failure' \|\| steps.witness-assert.outcome == 'failure' \|\| steps.witness-upload.outcome == 'failure')` |
| refusal close | `always() && github.ref == 'refs/heads/main' && (steps.witness.outputs.action == 'satisfy' \|\| (steps.witness.outputs.action == 'suppressed' && steps.witness.outputs.flag == 'done'))` |
| **new** storage close "Auto-close gate-witness storage-failure issue (streak store healthy, #13660)" | `always() && github.ref == 'refs/heads/main' && ((steps.witness-fetch.outcome == 'success' && steps.witness-seal.outcome == 'success' && steps.witness-assert.outcome == 'success' && steps.witness-upload.outcome == 'success') \|\| (steps.witness.outputs.action == 'suppressed' && steps.witness.outputs.flag == 'done'))` |
| crash filer | unchanged |
| **new** crash close "Auto-close gate-witness crash issue (witness ran, #13660)" | `always() && github.ref == 'refs/heads/main' && steps.witness.outcome == 'success'` |

- The storage filer requires `steps.witness.outcome == 'success'`. A crashed witness leaves
  `flag` null (null `!= 'done'` is true) and makes seal die on an empty verdict
  (`monitor-streak-state.sh:205`). Without the conjunct one crash would file both the crash issue
  and a false storage issue.
- The storage close's `suppressed && done` arm matches the refusal close and the storage filer's
  `flag != 'done'`. Once the flag is terminal `done`, the refusal streak that the store exists to
  carry is retired, so an issue opened before the flip would otherwise stay open while the store
  stays broken. Its comment says so instead of "store healthy". With flag `done`, a still-failing
  streak step stays visible as a failed step and a red run (layer 6), and it files no issue (ruling
  F4 iii).
- A comment above the gated producers states the invariant the consumers rely on: every consumer
  keys on a producer's outcome (`success`/`failure`, or `!= 'success' && != 'skipped'`) or on a
  non-empty output value, so a skipped producer makes it false. The R2 test enforces this.

**B5. Bodies.**

- **Refusal filer.** The title is unchanged. The body drops the storage clause from the
  `::error::` line. It now fires only on a real streak, so "refused N consecutive runs" is always
  true.
- **Storage filer.**
  - Env: `FETCH_OUTCOME`, `SEAL_OUTCOME`, `ASSERT_OUTCOME`, `UPLOAD_OUTCOME` from
    `steps.<id>.outcome`, plus `TOKEN`, `FLAG`, `RUN_URL`.
  - Build `FAILED` from the ids whose outcome is `failure`, in step order.
  - `TITLE="[ci/inngest-gate-witness] streak storage failed"`, with the same labels as the
    refusal filer (`ci/inngest-gate-witness`, `action-required`, `priority/p2-medium`) and a
    title-filtered fail-open dedupe.
  - `::error::#13660 gate-witness streak storage failed (steps: ${FAILED}) — the refusal streak
    was not measured or persisted this run. Run: ${RUN_URL}`.
  - The body names the failed step(s) and says this is **not** an execute-gate refusal. It
    explains that the ADR-296 artifact carrier (`scripts/monitor-streak-state.sh`) could not
    fetch, seal, assert or upload. One action, stated first (ruling R7): **no action unless this
    issue is still open after 1 hour (4 runs)**; it auto-closes on the next run whose four streak
    steps succeed. If it is still open, reseed with `gh workflow run scheduled-inngest-health.yml
    --ref main -f bootstrap=true`. The body includes the gate token and flag as context.
- **Refusal close.** The comment depends on `ACTION`/`FLAG` from env:
  - satisfy: "satisfied on a cron witness run (token=dark)".
  - suppressed+done: "the cutover flag is terminal `done`, so the witness is retired (suppressed)
    and this refusal can no longer be measured; a rollback re-arms it".
- **Storage close.** Loops over open `ci/inngest-gate-witness` issues whose title contains
  `streak storage failed`. **Crash close** does the same for `witness consumer is broken`. Both
  use the `for n in $(gh issue list … | jq … || true)` form that the existing close uses.

**B6. Tests**: see Test Scenarios.

## Files to Edit

- `scripts/inngest-dedicated-host-classify.sh`: optional 5th arg, `awaiting-resume` arm, header,
  and a direct-execution mode (prints the verdict when executed, stays inert when sourced).
- `.github/workflows/scheduled-inngest-health.yml`: checkout `id`; producer conjuncts on
  `dedicated` and the five witness producers; dedicated evidence block, waiting-run lookup and
  DETAIL arm; title-filtered not-serving dedupe; witness `file_refusal`; refusal filer `if:` and
  body; storage filer; three closes.
- `.github/workflows/cutover-inngest.yml`: one `run-name:` line.
- `apps/web-platform/infra/cutover-inngest-workflow.test.sh`: assertion L2 allows exactly the `OP:`
  line plus the exact `run-name:` line (A4).
- `scripts/inngest-probe-heartbeat-feeder.test.sh`: one row pinning that the feeder's 4-argument
  grading of `activating 000 done` stays `serving=not-serving`. The suite has no such row today;
  its nearest is the `unknown` flag row.
- `.github/workflows/infra-validation.yml`: add to its `paths:` filter, with comments in the
  style of the existing `(#7674)` entry:
  - `plugins/soleur/test/lib/gha-expr.py`
  - `scripts/lib/bs-emitter-row.sh`
  - `scripts/inngest-dedicated-host-classify.sh`
  - `scripts/inngest-gate-witness-classify.sh`

  Skip any path that another workflow already uses to trigger these suites
  (`git grep -n '<path>' .github/workflows/`). The `test-affected-paths.sh` declarations only
  choose which tests run locally; they do not trigger CI.
- `scripts/inngest-gate-witness-classify.sh`: `--file-refusal` subcommand, `IGW_REFUSAL_FILE_STREAK`,
  selftest rows, usage.
- `apps/web-platform/infra/inngest-dedicated-host-classify.test.sh`:
  - `c_case` rows.
  - `run_arm`: stub reader routed on `--grep`, a `gh` stub on PATH, a `bs-emitter-row.sh` copy,
    and exports of `OWNER_WINDOW`, `OWNER_LIMIT`, `GH_REPO`, `GH_TOKEN` (the arm runs `set -u`).
  - New `arm_case` rows and the evidence-argv assertion.
  - Verdict-loop token.
  - `nolive_case` row.
  - Dedicated-family `if:` evaluation via `gha-expr.py`, and the cutover `run-name:` pin.
  - Census of 5-arg callers.
  - `EXPECTED_ASSERTIONS`, re-derived from a green run.
- `apps/web-platform/infra/inngest-gate-witness-classify.test.sh`:
  - `--file-refusal` table.
  - The witness-family `if:` evaluation matrix and the consumer-shape check.
  - Storage-filer body executed under a `gh` stub.
  - Updated wiring asserts.
  - `EXPECTED_ASSERTIONS`, re-derived from a green run.
- `apps/web-platform/test/server/watchdog-workflow-idempotence.test.ts`: the title-filtered count
  goes 20 → 22 (+storage filer, +not-serving converted to a title filter), and the label-only
  comment is updated (only no-live-scheduler stays label-only).
- `scripts/lib/test-affected-paths.sh`: declared edges so both suites are selected when
  `plugins/soleur/test/lib/gha-expr.py` changes, and the dedicated suite when
  `scripts/lib/bs-emitter-row.sh` or `.github/workflows/cutover-inngest.yml` changes. Follow the
  `sole-copy-drift-check` block's form; let the census name any missing declaration.
- `plugins/soleur/test/lib/gha-expr.py`: docstring only. The witness and dedicated suites now
  also import it.
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`:
  - `:82-86` (anchor: the sentence containing "UNEXPLAINED"): the watchdog now reports `awaiting-resume` with the recovery and any waiting
    `op=resume` run.
  - `:1148-1150`: list the arm's verdicts, including `awaiting-resume` and its newest-guard-row
    evidence requirement.
- `.claude/hooks/grep-q-pipe-guard.test.sh`: only if the guard reports a new `gh` stub triple for
  either suite (`PJ_TRIPLES`). The dedicated suite already carries `curl` and `jq` triples.
- `scripts/alarm-issue-filing-guard.highwater`: only if the guard reports a changed population
  count. Re-derive the number; never hand-edit it to green.

## Files to Create

None. New test rows live in the existing suites.

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` (102 issues) has no body naming any
planned file.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The surfaces are operator
  alarms. The indirect path: if the dedicated-host arm stopped filing a real `not-serving` (for
  example, the new arm wrongly absorbed it), a dead scheduler would stop paging. Reminders and
  crons would then silently not fire for users until another signal caught it. The heartbeat
  feeder's `/fail` incident and the `nolive` alarm are independent backstops and are unchanged,
  and `awaiting-resume` still files the same p1 issue.
- **If this leaks, the user's data / workflow / money is exposed via:** no new exposure vector.
  The new Better Stack read uses the existing reader script and credentials. Issue bodies carry
  only run URLs, step ids and the fixed guard text, all passed through `strip_log_injection`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** both changes re-label or re-route operator alerts. A
  wrong `awaiting-resume` fails toward `not-serving` by design, and both file the same p1 issue.
  No path in the diff suppresses a not-serving page.
- `threshold: none, reason: the touched apps/web-platform/infra/ paths are test suites for the
  watchdog, and the workflow change re-routes operator-facing GitHub issues without touching any
  user data path, credential, or serving component.`

## Observability

```yaml
liveness_signal:
  what: Sentry cron monitor scheduled-inngest-health (the final check-in step) plus per-run ::error:: annotations from the dedicated and witness arms
  cadence: every 15 minutes (cron */15)
  alert_target: Sentry monitor failure page; GitHub issues labelled action-required (harvested by operator-digest) under ci/inngest-dedicated-host and ci/inngest-gate-witness
  configured_in: .github/workflows/scheduled-inngest-health.yml (Sentry check-in (final), dedicated and witness steps)
error_reporting:
  destination: GitHub issues [ci/inngest-dedicated-host] Dedicated inngest host is not serving (now carrying the awaiting-resume detail), [ci/inngest-gate-witness] streak storage failed, plus the existing classes; Sentry monitor slug scheduled-inngest-health
  fail_loud: "::error::#7674 dedicated inngest host verdict=awaiting-resume and ::error::#13660 gate-witness streak storage failed (steps: <ids>)"
failure_modes:
  - mode: inherited-done evidence read fails (Better Stack rc != 0, jq failure, emitter lib unavailable)
    detection: "layer 6, workflow run log annotation: ::warning::#13534 naming the rc or selector_unavailable; verdict falls back to not-serving with owner_evidence=unread in the detail"
    alert_route: existing p1 not-serving issue under ci/inngest-dedicated-host (GitHub issue, harvested by operator-digest via action-required)
  - mode: waiting cutover-inngest.yml runs cannot be listed
    detection: "layer 6, workflow run log annotation: ::warning::#13534 waiting-run lookup failed rc=<n>; the awaiting-resume detail says Dispatch and that the waiting runs could not be listed"
    alert_route: the same p1 dedicated-host issue, with the recovery command
  - mode: the --file-refusal helper fails or prints a non-boolean
    detection: "layer 6, workflow run log annotation: ::error::#13660 file-refusal helper failed; the witness step exits 1 after writing its outputs"
    alert_route: the existing witness crash issue (witness consumer is broken, action-required), auto-closed by the new crash close
  - mode: checkout fails or is cancelled
    detection: "the six producers are skipped, so every dedicated and witness consumer is false; the Sentry final check-in uses the local ./.github/actions/sentry-heartbeat action, which cannot load without a checkout, so no check-in is sent; a single failure is visible only as a red run (layer 6)"
    alert_route: Sentry monitor scheduled-inngest-health pages on the missed check-in after its interval plus checkin_margin_minutes (cron-monitors.tf) if the failure persists
  - mode: witness streak store unreadable or unwritable
    detection: "layer 6, workflow run log annotation: ::error::#13660 gate-witness streak storage failed naming the failed step ids; the failed step itself also reddens the run"
    alert_route: "[ci/inngest-gate-witness] streak storage failed (action-required, p2), auto-closed on the next fully healthy store run or once the flag is terminal done; with flag done no issue is filed and the failed step is the signal"
logs:
  where: GitHub Actions run logs for scheduled-inngest-health.yml (job probe)
  retention: the repository's Actions log retention (GitHub default 90 days)
discoverability_test:
  command: bash scripts/inngest-dedicated-host-classify.sh 1 activating 000 done seen
  expected_output: awaiting-resume
```

## Guard Contract

### Guard 1 — awaiting-resume is evidence-gated

**Property.** The watchdog grades the dedicated host `awaiting-resume` only when the newest probe
row reads `server_active=activating` and `cutover_flag=done`, and the newest flip-guard row in
the window that is both host-isolated (`host` + `host_name`) and emitter-anchored is the
done-owner BLOCK. Any other input, including a newer ALLOW row, another BLOCK kind, or a failed,
empty or unloadable evidence read, grades exactly as before this change.

**Assembly.** The chokepoint is the 5th argument of `classify_dedicated_host`
(`scripts/inngest-dedicated-host-classify.sh`). It has exactly one producer of the value `seen`:
the evidence block in the `dedicated` step of `.github/workflows/scheduled-inngest-health.yml`.
There are two callers. That step passes 5 arguments. `scripts/inngest-probe-heartbeat-feeder.sh`
(the `SERVING=` line) passes 4 and must keep grading `activating`+`done` as `not-serving`. The
evidence selection is one jq program built on `BS_EMITTER_MARKER_ROW_JQ`
(`scripts/lib/bs-emitter-row.sh`) plus the host clause and the newest-row rule.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Classifier returns `awaiting-resume` for `activating`+`done` without testing the 5th argument | RED (`c_case` 4-arg `activating 000 done` → `not-serving`; `arm_case` with an empty guard read → `not-serving`) |
| 2 | Evidence jq drops the `host` clause | RED (`arm_case` BLOCK row from host `soleur-web-platform` → `not-serving`) |
| 2b | Evidence jq drops only the `host_name` clause | RED (`arm_case` BLOCK row with the right `host` and a foreign `host_name` → `not-serving`) |
| 3 | Evidence jq drops the emitter clause (substring match only) | RED (`arm_case` doppler event-log row quoting the BLOCK text → `not-serving`) |
| 4 | Evidence read's rc ignored (stub prints a valid newest done-owner BLOCK row, then exits 1) | RED (→ `not-serving` AND detail carries `owner_evidence=unread`; a mutant that ignores rc would read `seen`) |
| 4b | The waiting-run lookup or the guard read drops a modeled flag (`--status waiting`, `--workflow cutover-inngest.yml`, `--since "$OWNER_WINDOW"`, `--limit "$OWNER_LIMIT"`) | RED (the strict stubs refuse unmodeled argv with exit 64 and a refusal log line, and the suite asserts that log is empty) |
| 5 | The dispatch itself: the evidence block runs for every row, or the classify call is severed (`VERDICT=not-serving`) | RED (argv count: a `healthy` row makes exactly 1 reader call; the canonical awaiting row → `awaiting-resume`) |
| 6 | A SECOND caller starts passing a literal `seen` (the feeder after the compliant workflow arm) | RED (census: exactly one non-test call site of `classify_dedicated_host` passes a 5th argument; the feeder-suite row `activating 000 done` → `serving=not-serving`) |
| 6b | The classifier defaults a missing 5th argument to `seen` (`${5-seen}`, or `(( $# < 5 ))` → `awaiting-resume`) | RED (the T-D1 row that calls with exactly 4 arguments → `not-serving`) |
| 7 | Evidence uses "any done-owner BLOCK in the window" instead of the newest guard row | RED (`arm_case` BLOCK then a newer ALLOW → `not-serving`) |
| 8 | Harness: the stub reader ignores `--grep` and serves the probe fixture to the guard read | RED (the canonical awaiting row then reads `none` → `not-serving`, so the T-D3 must-PASS row fails) |
| 9 | Harness must-PASS (non-canonical, permitted difference): older ALLOW, then two BLOCK rows whose trailing path text differs, plus one doppler row | PASS (`awaiting-resume`) |

### Guard 2 — gate-witness issue routing and lifecycle

**Property.** Each witness issue class is filed only for the condition its title names, and is
closed by the first run that measures that condition cleared:

- Refusal streak: files when `action=refusal` and streak ≥ 8. Closes on `satisfy`, or on
  `suppressed` with `flag=done`.
- Storage: files when the witness ran, a streak step failed, and the flag is not `done`. Closes
  when all four streak steps succeed.
- Crash: files when the witness step failed after a successful checkout. Closes when the witness
  step succeeds.
- No witness or dedicated-host issue files when checkout did not succeed.

**Assembly.**

- The eleven witness-family step `if:` expressions in job `probe` of
  `.github/workflows/scheduled-inngest-health.yml`: the five producers (fetch, witness, seal,
  assert, upload), the refusal, storage and crash filers, and the refusal, storage and crash
  closes. The `dedicated` producer and its four consumers on the dedicated side.
- The producer-gate invariant: six producers carry `steps.checkout.outcome == 'success'`, and
  every consumer keys on an outcome or a non-empty output in a skip-safe shape.
- The threshold chokepoint `--file-refusal` in `scripts/inngest-gate-witness-classify.sh`.
- The title literals each filer writes and each close matches.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Refusal filer `if:` re-adds `steps.witness-fetch.outcome == 'failure'` | RED (scenario W-S1 storage failure: refusal filer must be false) |
| 2 | The `witness` producer drops its checkout conjunct | RED (W-C1: checkout `failure`, job status `failure`: witness must be false; producer-conjunct check) |
| 3 | A SECOND member: `witness-fetch` drops its checkout conjunct while `witness` keeps it | RED (W-C1: checkout `failure` with job status `failure` leaves `!cancelled()` true, so only the conjunct makes fetch false. W-C2 cannot catch this, because with job status `cancelled` `!cancelled()` is already false; W-C2 covers only the `always()` producers, `witness` and `dedicated`) |
| 4 | A consumer is rewritten to `steps.witness.outcome != 'success'` without `!= 'skipped'` | RED (consumer-shape check; W-C1: crash filer false with witness skipped) |
| 5 | Storage filer drops `steps.witness.outcome == 'success'` | RED (W-S3: witness failure + seal failure: storage filer must be false) |
| 6 | Refusal close loses the `suppressed && done` arm | RED (scenario W-D1) |
| 7 | Refusal close fires on `suppressed` with flag `armed` | RED (scenario W-D2) |
| 8 | `--file-refusal` threshold 8 → 7 | RED (refusal 7 → `false`) |
| 9 | Storage filer body reuses the refusal title, omits the failed step ids, or hard-codes all four ids | RED (executed body under a `gh` stub: the failed ids are present and the ids that did not fail are absent) |
| 9b | A filer's title filter is dropped (label-only dedupe returns) | RED (executed body: with an open sibling issue under the same label, the storage filer, and the not-serving filer facing an open "consumer is broken" issue, must call `gh issue create`, not comment) |
| 9c | B3 swallows a failed `--file-refusal` silently | RED (executed witness body with a stub helper printing `refusal`: step rc 1, `::error::#13660 file-refusal helper failed`, and `file_refusal=false` still written) |
| 10 | Dispatch: a witness step renamed so the matrix's step lookup finds fewer than 11 steps | RED (anti-vacuity: the lookup must resolve all 11 by name) |
| 11 | Harness: a deliberately wrong expectation in the `if:` matrix | RED (canary row, subtracted) |
| 12 | Harness must-PASS (non-canonical): refusal at streak 12 with the flag `rolled-back` | PASS (refusal filer true, storage filer false) |

**Anchor.** Both suites' `EXPECTED_ASSERTIONS` are stored counts. They are anchored outside the
commit by `scripts/guard-vacuity-floor.test.sh`'s PROMOTED_FILES census, and by review of the
re-derived number against a green run's dispatched count.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add an `awaiting-resume` verdict for `server_active=activating` + `cutover_flag=done` on a host generation that has not reached its done-owner marker" [brief, issue #13534] | A1 classifier arm, A2 evidence block | mapped |
| 2 | "its detail names the recovery (`cutover-inngest.yml -f op=resume` plus approval of the `inngest-cutover` environment) and any `cutover-inngest.yml` run already waiting" [brief] | A2 DETAIL arm + waiting-run lookup, A4 run name | mapped |
| 3 | "the workflow wording ... must not call it unexplained" [brief] | A2 DETAIL arm (the filer posts DETAIL verbatim) | mapped |
| 4 | "keep `not-serving` for truly unexplained cases" [brief] | A1 exact-`seen` requirement, A2 newest-row rule and fallback arms | mapped |
| 5 | "pin with rows in `apps/web-platform/infra/inngest-dedicated-host-classify.test.sh`" [brief] | Tests T-D1..T-D14 | mapped |
| 6 | "give streak-storage failures (witness-fetch/seal/assert/upload) their own issue title and body naming the failed step instead of the refusal text" [brief, issue #13660 item 1] | B4 storage filer, B5 body | mapped |
| 7 | "auto-close the witness issue when action is `suppressed` with `flag=done` (or stop filing once the flag is done)" [brief, issue #13660 item 2] | B4 refusal close, B4 storage filer `flag != 'done'` | mapped |
| 8 | "skip the witness and crash steps when checkout did not succeed" [brief, issue #13660 item 3] | B1 checkout id, B4 producer conjuncts | mapped |
| 9 | "Add or extend the workflow's existing tests for each." [brief] | Tests T-W1..T-W9, T-D10 | mapped |
| 10 | "Closes #13534, Closes #13660. Ref #10390." [brief] | PR body | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/inngest-dedicated-host-classify.sh` edit | asks 1, 4 | asked |
| workflow dedicated evidence block | asks 1, 2, 4 | asked |
| `cutover-inngest.yml` `run-name:` | ask 2 ("any `cutover-inngest.yml` run already waiting") | asked. Without the op in the run name, a waiting `rollback` is indistinguishable from a waiting `resume` (ruling R4). |
| not-serving dedupe title filter | — | inferred — justification: the label-only lookup can comment on the crash step's issue under the same label, so the awaiting-resume detail could land on a "consumer is broken" issue (ruling R1). |
| checkout conjunct on the `dedicated` producer | — | inferred — justification: run 44143377825 shows the dedicated crash step filing the same false "consumer is broken" issue as the witness. That is the exact defect ask 8 names, in the sibling arm of the same run (rulings F5, R2). |
| checkout conjunct on the five witness producers | ask 8 | asked (with a failed, not cancelled, checkout the `!cancelled()` fetch would otherwise file a storage alert) |
| `scripts/inngest-gate-witness-classify.sh --file-refusal` | ask 9 | asked (makes the threshold unit-testable, rulings F6, R3) |
| storage close and crash close steps | ask 7 ("auto-close the witness issue") | asked. Issue #13660's title is "files false alerts ... and never auto-closes them", and without these closes the new and false issue classes never close (ruling R6). |
| `watchdog-workflow-idempotence.test.ts` count | — | inferred — justification: enforcement contract. The suite pins the exact count of title-filtered lookups and goes red otherwise. |
| `cutover-inngest-workflow.test.sh` L2 update | — | inferred — justification: enforcement contract. Its injection guard counts `${{ inputs.op` references and goes red on the A4 line otherwise. |
| feeder-suite row | — | inferred — justification: Guard 1 row 6. The feeder's 4-argument `activating`+`done` grading has no row today, so the "feeder stays not-serving" claim would rest on a grep census alone. |
| `infra-validation.yml` `paths:` entries | — | inferred — justification: enforcement contract. Without them a PR editing only `gha-expr.py`, `bs-emitter-row.sh` or a classifier skips the suites that now depend on it. |
| `test-affected-paths.sh` declarations | — | inferred — justification: enforcement contract. Without them a change to `gha-expr.py` or `bs-emitter-row.sh` would not select the suites that now depend on it. |
| `gha-expr.py` docstring | — | inferred — justification: the docstring claims a single importer, which this PR falsifies. |
| runbook edits | ask 3 | asked (the runbook at `:82-86` (anchor: the sentence containing "UNEXPLAINED") quotes the UNEXPLAINED wording this PR removes) |
| `alarm-issue-filing-guard.highwater` | — | inferred — justification: enforcement contract, edited only if the guard's population count moves. |

### Split Assessment

- Subsystems touched: 3. `.github/workflows/`, `scripts/` (classifiers and the affected-paths
  lib), and tests/docs (`apps/web-platform/infra/` suites, `apps/web-platform/test/`,
  `plugins/soleur/test/lib/`, runbook).
- Planned files: 13 (+2 conditional) | Estimated changed lines: ~560 (about 175 workflow, 40
  classifiers, 240 tests, 30 docs and declarations).
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines.
- Recommendation: single PR. One watchdog workflow, as the brief asks ("one PR closing both").

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1: `classify_dedicated_host 1 activating 000 done seen` prints `awaiting-resume`. With the
      5th argument absent, `none` or `unread` it prints `not-serving`.
      `classify_dedicated_host 1 activating 000 rolled-back seen` prints `stopped-by-brake`.
      `classify_dedicated_host 1 active 200 done seen` prints `healthy`.
      Called with exactly 4 arguments, `classify_dedicated_host 1 activating 000 done` prints
      `not-serving`. `bash scripts/inngest-dedicated-host-classify.sh 1 activating 000 done seen`
      prints `awaiting-resume`. Sourcing the file from a `set -e` script whose own `"$@"` is
      non-empty returns 0 and prints nothing.
- [ ] AC2: The executed dedicated arm (stub reader routed on `--grep`) writes:
  - `verdict=awaiting-resume` for an `activating`/`done` probe row whose newest flip-guard row is
    a valid done-owner BLOCK.
  - `verdict=not-serving` for each of:
    - no guard rows;
    - a BLOCK followed by a newer ALLOW;
    - a newest `BLOCK: prod Postgres URI …` row;
    - a BLOCK row from host `soleur-web-platform`;
    - a BLOCK row with the right `host` and a foreign `host_name`;
    - a doppler row quoting the BLOCK text;
    - a guard read that prints a valid BLOCK row and then exits 1, which must also carry
      `owner_evidence=unread`.

  With a waiting run titled `cutover-inngest resume`, the awaiting-resume `detail=` contains
  `Approve` and that run's URL. With only a waiting `cutover-inngest rollback` run, or none, it
  contains `Dispatch: gh workflow run cutover-inngest.yml -f op=resume` and not `Approve`. The
  `Approve` check is a case-sensitive grep, because the Dispatch text contains a lowercase
  "approve the `inngest-cutover` environment". Neither detail contains `UNEXPLAINED`. Both stubs'
  refusal logs are empty (no unmodeled argv).
- [ ] AC3: The reader stub is invoked exactly once for a `healthy` row and exactly twice for an
      `activating`/`done` row.
- [ ] AC4: The not-serving filer's `if:` is byte-identical to `d1f7389320`, evaluates true under
      `gha-expr.py` for `verdict=awaiting-resume`, and its dedupe pairs with the literal
      `TITLE="[ci/inngest-dedicated-host] Dedicated inngest host is not serving"`.
      `.github/workflows/cutover-inngest.yml` carries exactly
      `run-name: cutover-inngest ${{ inputs.op }}`.
- [ ] AC5: Under `gha-expr.py`:
  - The six producers' `if:`s are false with `steps.checkout.outcome` set to `cancelled` (job
    status `cancelled`) and to `failure` (job status `failure`), and each carries the literal
    conjunct `steps.checkout.outcome == 'success'`.
  - With every producer `skipped` and its outputs null, every dedicated and witness consumer
    evaluates false. The steps are named explicitly: the 11 witness-family steps, plus
    `dedicated` and its four consumers (brake note, filer, crash, healthy close). `nolive`, its
    filer and close, and the Sentry final check-in are outside both families. A job-wide sweep
    would wrongly flag them (`always()`, `!= 'true'`).
  - Every `steps.<id>` referenced in a job `probe` `if:` names a step declared in that job, and
    `checkout` is the probe job's checkout (not the `connector_census` job's).
  - No named consumer uses `failure()`, or `!= 'success'` without `!= 'skipped'`.
- [ ] AC6: Under `gha-expr.py` the witness matrix holds:
  - storage failure with witness success: the storage filer is true and the refusal filer false.
  - storage failure with `flag=done`: the storage filer is false.
  - witness failure plus seal failure: the storage filer is false and the crash filer true.
  - `file_refusal=true`: the refusal filer is true.
  - suppressed + done: the refusal close is true.
  - suppressed + armed: the refusal close is false.
  - all four storage outcomes success: the storage close is true.
  - witness success: the crash close is true.
- [ ] AC7: `bash scripts/inngest-gate-witness-classify.sh --file-refusal refusal 8` prints `true`.
      With streak `7` it prints `false`, and `--file-refusal suppressed 12` prints `false`.
      `--selftest` prints `inngest-gate-witness-classify selftest: ok`.
- [ ] AC8: The storage filer body, executed with `FETCH_OUTCOME=failure ASSERT_OUTCOME=failure`
      under a `gh` stub with no open issues, calls `gh issue create` with the title
      `[ci/inngest-gate-witness] streak storage failed`. The body contains `witness-fetch`,
      `witness-assert` and `still open after 1 hour`. It contains neither `witness-seal` nor
      `witness-upload`, and does not contain `consecutive`. Run again with the stub returning one
      open refusal-titled issue, it still calls `gh issue create`. The not-serving filer, facing an
      open `[ci/inngest-dedicated-host] Dedicated-host probe consumer is broken` issue, also calls `gh issue create`.
      An executed witness body whose `--file-refusal` stub prints `refusal`:
      - exits 1;
      - emits `::error::#13660 file-refusal helper failed`;
      - still writes `file_refusal=false` and `action=`.
- [ ] AC9: These all pass:
  - `bash apps/web-platform/infra/inngest-dedicated-host-classify.test.sh` and
    `bash apps/web-platform/infra/inngest-gate-witness-classify.test.sh`, each at its re-derived
    exact `EXPECTED_ASSERTIONS`.
  - `bash scripts/inngest-probe-heartbeat-feeder.test.sh`, with its one new row. The feeder
    script itself is unchanged.
  - `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh`, with L2 updated to allow the
    exact `run-name:` line.
  - `bash scripts/alarm-issue-filing-guard.test.sh`.
  - `python3 scripts/lint-gh-dedupe-shape.py`, which reports `unclassified: 0`.
  - `bash scripts/lint-betterstack-emitter-read.sh`. It classifies whole files, and this workflow
    already passes it through the probe read. It therefore says nothing about the new guard read:
    Guard 1 mutations 2, 2b and 3 are the proof that read is emitter- and host-selected.
  - `python3 scripts/lint-workflow-errexit-capture.py`.
  - `bash scripts/guard-vacuity-floor.test.sh`.
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`.
  - The vitest file `apps/web-platform/test/server/watchdog-workflow-idempotence.test.ts`.
  - `actionlint` on both edited workflows, as a hard gate (run it the way `ci.yml` does; a bare
    local run on `scheduled-inngest-health.yml` hung past 60 s at plan time, see Sharp Edges).
- [ ] AC10: `grep -c 'UNEXPLAINED' .github/workflows/scheduled-inngest-health.yml` is unchanged,
      because the not-serving arm keeps it. Runbook `:82-86` (anchor: the sentence containing "UNEXPLAINED") no longer says the watchdog reports
      the inherited-done state as `not-serving`.
- [ ] AC11: The PR body carries `Closes #13534`, `Closes #13660` and `Ref #10390`, with a
      `## Changelog` section and the `semver:patch` label.

### Post-merge (operator-free, automated)

- [ ] AC12: This is a smoke check, not a deterministic gate: whether the artifact API or Better
      Stack has a transient fault is outside the diff, so the pre-merge ACs carry the proof. In the
      first scheduled `scheduled-inngest-health.yml` run on main after merge, check two things:
  - The witness log line reads `action=suppressed` with `flag=done`, and the step's outputs include
    `file_refusal=false`.
  - Every witness or dedicated-host issue the run filed or commented on carries the title that
    matches the condition its step outcomes show. A storage title is allowed only with a failed
    streak step.

  Read it with `gh run view <id> --log` filtered on `#8080 gate-witness token=`.
- [ ] AC13: The `awaiting-resume` path is exercised live only by the next inngest host replace. No
      replace is triggered for this PR. The executed-arm tests (AC2) are the pre-merge proof, and
      the next replace's watchdog run is the live confirmation.

## Test Scenarios

**Dedicated suite (`inngest-dedicated-host-classify.test.sh`)**:

- T-D1 `c_case` rows:
  - `1 activating 000 done seen` → `awaiting-resume`.
  - `1 activating 000 done ''` → `not-serving` (empty 5th argument).
  - A direct call with exactly 4 arguments, `classify_dedicated_host 1 activating 000 done`
    → `not-serving` (the feeder's real shape; `c_case` always passes a 5th argument, so this row
    is written outside it).
  - `1 activating 000 done none` → `not-serving`.
  - `1 activating 000 done unread` → `not-serving`.
  - `1 inactive 000 done seen` → `not-serving` (the issue specifies `activating`).
  - `1 activating 000 rolled-back seen` → `stopped-by-brake`.
  - `1 active 200 done seen` → `healthy`.
- T-D2 `run_arm` gains:
  - a stub reader that dispatches on its `--grep` argv. Today's stub `cat`s the same rows for
    every call, so it must change. `SOLEUR_INNGEST_SERVER_PROBE` serves the probe fixture, and
    `inngest-server-flip-guard` serves the guard fixture (rows oldest-first, as the real reader
    returns them). A guard-fixture sentinel makes it print the fixture and then exit 1. The stub
    accepts exactly the modeled argv (`--since <window> --grep <term> --limit <n>`, with the
    window and limit matching the step env). Anything else is refused with exit 64 and a line in a
    refusal log, which the suite asserts is empty. The argv file already accumulates every call,
    so T-D9's count works.
  - a strict `gh` stub in a directory passed through `run_arm`'s PATH-prefix argument. Neither
    suite has a `gh` stub today; the probe arm's `curl` stub is the precedent. It accepts exactly
    `run list --repo <r> --workflow cutover-inngest.yml --status waiting --limit 10 --json
    databaseId,url,displayTitle,createdAt`, plus the `issue list`/`issue create`/`issue comment`
    shapes the executed filer bodies use. Anything else exits 64 and is logged. Its `run list`
    output follows the real shape: a JSON array, newest first, `[]` when nothing waits, each object
    carrying exactly the four requested keys. Fixtures: `[]`, one `cutover-inngest resume` run, and
    one `cutover-inngest rollback` run.
  - a copy of `scripts/lib/bs-emitter-row.sh` in the sandbox, next to the `inngest-probe-row.sh`
    copy (and the `nolib` mode for it). Without it the source fails and `seen` can never be
    tested.
  - exports of `OWNER_WINDOW`, `OWNER_LIMIT`, `GH_REPO` and `GH_TOKEN` alongside `PROBE_WINDOW`.
- T-D3 `arm_case`: `R_ACTIVATING_DONE` + newest `R_BLOCK` → `awaiting-resume`; with a waiting
  `cutover-inngest resume` run the detail carries `Approve <url>`.
- T-D4 `arm_case`: `R_ACTIVATING_DONE` + empty guard read → `not-serving`. The detail contains
  `owner_evidence=none`.
- T-D5 `arm_case` host isolation, each → `not-serving`:
  - a BLOCK row whose `host=soleur-web-platform`;
  - a BLOCK row with `host_name` spoofed but `host` foreign;
  - a BLOCK row with the right `host` and a foreign `host_name` (Guard 1 row 2b).
- T-D6 `arm_case`: a doppler event-log row quoting the BLOCK text, with no flip-guard row →
  `not-serving`.
- T-D7 `arm_case`: the guard read prints a valid newest done-owner BLOCK row and then exits 1 →
  `not-serving` with `owner_evidence=unread`. The step rc is 0. A mutant that ignores the rc
  would read `seen`, so the verdict assertion carries real weight.
- T-D8 `arm_case`: emitter lib absent → `not-serving` with `owner_evidence=unread` and a
  `selector_unavailable` warning. The step rc is 0, and no `crash_reason` is written.
- T-D9 argv count: a `healthy` row gives 1 reader call, and `activating`/`done` gives 2.
- T-D10 `gha-expr.py` evaluation of the dedicated family:
  - the `dedicated` `if:` is false with checkout `cancelled` (job `cancelled`) or `failure` (job
    `failure`);
  - with `dedicated` skipped and its outputs null, the brake note, filer, crash and healthy close
    are false;
  - with checkout `success` and `verdict=awaiting-resume`, the filer is true.
- T-D11 `nolive_case "quiesced 2h ago + dedicated awaiting-resume" "$OLD" "awaiting-resume" true`.
- T-D12 census: exactly one non-test file passes a 5th argument to `classify_dedicated_host`. Add
  `awaiting-resume` to the no-restart verdict loop at `:107`.
- T-D13 `arm_case` newest-row rule: BLOCK then a newer ALLOW → `not-serving`; a newest
  `BLOCK: prod Postgres URI …` row → `not-serving`; only a waiting `cutover-inngest rollback` run
  → `awaiting-resume` whose detail says `Dispatch` and not `Approve`.
- T-D14 text pins: the cutover `run-name:` line (AC4), and direct execution (AC1), including
  sourcing from a `set -e` script with non-empty `"$@"` (rc 0, empty stdout).
- T-D15 executed not-serving filer body under the strict `gh` stub. With one open
  `[ci/inngest-dedicated-host] Dedicated-host probe consumer is broken` issue, it calls
  `gh issue create`. With one open `… is not serving` issue, it calls `gh issue comment` on it.

**Feeder suite (`scripts/inngest-probe-heartbeat-feeder.test.sh`)**: one row,
`activating 000 done` → `serving=not-serving` (Guard 1 row 6).

**Cutover suite (`apps/web-platform/infra/cutover-inngest-workflow.test.sh`)**: L2 updated per A4.
A mutation that adds `${{ inputs.op }}` to any `run:` body still turns it red.

**Witness suite (`inngest-gate-witness-classify.test.sh`)**:

- T-W1 `--file-refusal` table: (refusal, 8) → true; (refusal, 7) → false; (refusal, 12) → true;
  (suppressed, 12) → false; (satisfy, 9) → false; (refusal, '') → false; (refusal, `1x`) → false.
  Every output is exactly `true` or `false`.
- T-W2 `if:` matrix harness. `python3 -I` with `yaml.safe_load` extracts job `probe`'s steps by
  name. `gha-expr.py` evaluates each witness step's `if:` in `if` mode. Copy the precedent call
  shape from `plugins/soleur/test/sole-copy-drift-check.test.sh`: either an in-process
  `importlib.util.spec_from_file_location("gha_expr", …)` plus `ge.evaluate("if", expr, ctx)`, or
  the CLI `python3 -I "$EXPRLIB" if "$expr" "$ctx_json"`, which prints `true`/`false` and exits 3
  on unknown syntax. Contexts are flat dicts keyed by dotted paths (`github.ref`, `__job_status`, `steps.checkout.outcome`,
  `steps.witness-*.outcome`, `steps.witness.outcome`,
  `steps.witness.outputs.{action,flag,file_refusal}`). Anti-vacuity: all 11 named steps resolve.
  A canary row with a wrong expectation must FAIL and is subtracted.
- T-W3 scenarios:
  - W-S1: fetch=failure, witness=success, action=suppressed, flag=armed. Storage filer true,
    refusal filer false.
  - W-S2: same as W-S1 with flag=done. Storage filer false, refusal close true.
  - W-S3: witness=failure, seal=failure, flag null. Storage filer false, crash filer true.
  - W-R1: file_refusal=true. Refusal filer true, storage filer false.
  - W-R2: file_refusal=false, action=refusal. Refusal filer false.
  - W-D1: suppressed + done. Refusal close true.
  - W-D2: suppressed + armed. Refusal close false.
  - W-H1: all four storage outcomes success. Storage close true.
  - W-H2: witness success. Crash close true.
  - W-C1: checkout failure, job status failure. The five producers are false; with them
    `skipped` and outputs null, every consumer is false. This is the row that pins the
    `!cancelled()` producers' conjunct (Guard 2 row 3).
  - W-C2: checkout cancelled, job status cancelled. Same expectations. It pins only the
    `always()` producers, because `!cancelled()` is already false here.
  - W-X1: witness failure with checkout success. Crash filer true.
- T-W4 storage filer body executed under the strict `gh` stub (AC8): failed ids present, other
  ids absent, and a create (not a comment) when an open refusal-titled issue exists.
- T-W4b witness body executed with a `--file-refusal` stub that prints `refusal` (AC8, Guard 2
  row 9c).
- T-W5 the refusal filer body no longer contains the phrase `or the streak store failed`.
  Assert it as a COUNT inside the extracted step range (`grep -c` == 0, with a positive
  same-range count on the refusal title as the non-vacuity pair), not as `! grep -q`. A negated
  grep folds rc 2 (a pattern that did not compile) into "no match".
- T-W6 text pins and shape checks:
  - the exact refusal-filer `if:` string;
  - the storage title literal, which also appears in a close step;
  - the `witness consumer is broken` title literal, which appears in both the filer and the
    crash close;
  - the producer-conjunct, declared-id and consumer-shape checks from AC5.
- T-W7 the witness body writes `file_refusal=` via `--file-refusal`, with `|| FILE_REFUSAL=false`
  on the same assignment (anchored on the call shape).
- T-W8 `--selftest` still prints ok.
- T-W9 the exact `EXPECTED_ASSERTIONS`, re-derived from a green run.

**Idempotence suite**: the title-filtered lookup count is exactly 22, and every lookup title
matches `^\[ci/[a-z0-9-]+\] `.

## Implementation Phases

1. **Checkout id and classifiers first (TDD, `cq-write-failing-tests-before`).**
   - Land B1 (`id: checkout`) so every later `steps.checkout` reference resolves.
   - Add the T-D1 and T-W1 rows and watch them fail.
   - Implement A1 and B2.
   - Run both suites.
2. **Dedicated arm.** Extend `run_arm` (T-D2), add T-D3..T-D9 and T-D13 RED, then implement A2
   and A4 (with the cutover suite's L2 update in the same commit). After that, A3 with
   T-D10..T-D12, T-D14 and T-D15. Add the feeder-suite row.
3. **Witness arm.**
   - Build the T-W2 harness.
   - Add scenarios T-W3 RED.
   - Implement B3, B4 and B5, then T-W4..T-W8.
4. **Cross-suite fallout.**
   - Idempotence count.
   - `gha-expr.py` docstring, the `test-affected-paths.sh` declarations, and the
     `infra-validation.yml` `paths:` entries.
   - Run `alarm-issue-filing-guard.test.sh`, `lint-gh-dedupe-shape.py`,
     `lint-betterstack-emitter-read.sh`, `lint-workflow-errexit-capture.py`, the feeder suite,
     `cutover-inngest-workflow.test.sh`, `grep-q-pipe-guard.test.sh`, `guard-vacuity-floor.test.sh`
     and `actionlint`.
   - Re-derive both `EXPECTED_ASSERTIONS` from green runs.
5. **Docs.** Runbook edits (`:82-86` (anchor: the sentence containing "UNEXPLAINED"), `:1148-1150`).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled the six planning forks (F1-F6) and, after plan review, eight
more (R1-R8), four of which overturn or narrow F1, F3, F5 and the cutover-identification ruling.
All are recorded in
`knowledge-base/project/specs/feat-one-shot-inngest-health-awaiting-resume-witness/decision-challenges.md`.
The change stays inside one watchdog workflow, a display-only line in the cutover workflow, and
their extracted classifiers. It adds no infrastructure, store, credential, or new external
connection. The extra Better Stack read reuses the existing reader and is conditional. Product,
Marketing, Legal, Finance, Sales, Operations and Support have no implications: the surfaces are
operator-only alarms, with no user-facing UI, copy, pricing, data processing or vendor change.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Field-only `awaiting-resume` (activating + done, no evidence) | It would recommend a state-changing `op=resume` to a host crash-looping for another reason (CTO F1). |
| "Any done-owner BLOCK in the window" as evidence | The probe row is hourly, so for up to two ticks after an approved resume it would recommend resume again (CTO R5). |
| New `done_owner=` probe field | It needs an image rebuild, a host replace and a `probe_schema` bump across consumers. That is too large for a hygiene PR (CTO F1). |
| Separate awaiting-resume filer and title | The existing filer already carries `action-required` + p1; a second issue opens whenever the state flips (CTO R1, overturning F3). |
| Static runs-page link instead of a filtered lookup | It cannot tell a waiting `rollback` from a waiting `resume`, so the operator must open each run (CTO R4). |
| Keep one witness filer and branch the title at runtime | The idempotence suite pairs each lookup with a literal `TITLE=`, and separate steps keep each `if:` independently evaluable. |
| Extend `gha-expr.py` with `>=`, or compute the threshold inline | The first widens a shared helper for one call site; the second leaves the decision boundary without a unit test (CTO F6, R3). |
| Gate all 17 family steps on checkout | Redundant: a skipped producer makes every consumer false, and the consumer-shape check keeps it so (CTO R2, narrowing F5). |
| File storage failures only after two consecutive failures | Counting needs state, and the failing store is where that state would live (CTO R7). |

No deferrals. Nothing in this plan is postponed to a later issue.

## Dependencies & Risks

- **The storage issue can flap on a transient artifact-API error:** file on one run, close on the
  next. This is intended (rulings F4, R7). The body's one action is "nothing unless still open
  after 1 hour".
- **Newest-row ordering.** The evidence rule takes the last selected row, relying on the reader
  returning rows oldest-first, the same assumption the probe read's `tail -1` already makes. A
  saturated `OWNER_LIMIT` is visible as `returned=<n>/<limit>`.
- **BLOCK cadence.** With `RestartSec=300` there are about 6 BLOCK rows per 30-minute window, and
  more on a host still at the old `RestartSec=5`. If the guard ever logs less often than every
  30 minutes, the verdict fails safe to `not-serving`.
- **Production workflow edit (`cutover-inngest.yml`).** The `run-name:` line is display-only, and
  `git grep` finds no reader of this workflow's run name. Review must still confirm that nothing
  added since reads `displayTitle` for it (CTO R4 dissent). Merging fires one push-triggered run.
  Its job is gated on `workflow_dispatch`, so the run executes nothing. Its title is
  `cutover-inngest ` (with a trailing space).
- **Sourcing contract.** The feeder fails closed when `source` of the classifier returns non-zero.
  A wrong direct-execution form would stop the heartbeat. AC1's `set -e` sourcing row and the
  unchanged feeder suite guard this.
- **`gha-expr.py` divergence from the runner** (`!` precedence, null contexts, job status). The
  `if:` strings use only `!cancelled()`/`always()` at the head and plain `==`/`!=` comparisons,
  scenarios set `__job_status`, and the exact strings are also text-pinned.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits
  the threshold will fail `deepen-plan` Phase 4.6. This one declares `none` with a scope-out
  reason, because the diff touches `apps/web-platform/infra/` test files.
- The not-serving filer's `if:` stays byte-identical. The suite's `>=4` count regex
  (`^ *if: always\(\) && steps\.dedicated\.`) and the exact `!= 'stopped-by-brake'` text assert
  both read it. The `dedicated` step's own `if:` (`always() && steps.checkout.…`) does not match
  that regex, so the count stays 4.
- Every new `TITLE=` must be a literal on its own line, with no `$`. Otherwise the idempotence
  suite's pairing regex cannot see it.
- Every new `EXISTING=$(gh issue list …)` capture uses the fail-open
  `|| { echo "::error::…"; EXISTING=""; }` form outside the substitution. A `|| true` inside
  `$(…)` is not a disposition (`lint-gh-dedupe-shape.py`).
- Never splice the guard's message (which contains `flag='done'`) into a single-quoted bash jq
  program. Match on the stable `BLOCK:`/`ALLOW:` markers through `bs_emitter_marker_row` and the
  `no done-owner marker` substring.
- `EXPECTED_ASSERTIONS` in both suites is derived from a green run's dispatched count, never
  computed by hand.
- `discoverability_test.command` must have no `|`, `;`, `&`, `<`, `>`, `$` or backtick anywhere,
  because preflight Check 10 rejects shell-active bytes. That is why the classifier gains a
  direct-execution mode instead of a `bash -c 'source … && …'` probe.
- A stubbed CLI (`gh run list`, `betterstack-query.sh`) must reproduce the real command's output
  shape: an empty JSON array when nothing matches, and NDJSON rows with a double-encoded `raw`
  for the reader, oldest-first. Capture the real shape before writing the fixture.
- Syntax-check the workflows with `actionlint`, run the way `ci.yml` runs it (pinned version,
  bounded by its hang guard). A bare local `actionlint .github/workflows/scheduled-inngest-health.yml`
  was killed at a 60 s timeout at plan time; see the `#7002 actionlint hang guard` comment in
  `ci.yml`. Check embedded `run:` shell by executing the extracted bodies, never with `bash -n`
  on the YAML file.
- Adding a `gh` stub that receives piped stdin may require a `grep-q-pipe-guard` triple for the
  suite. Run `.claude/hooks/grep-q-pipe-guard.test.sh` before pushing.
- `--file-refusal` must be dispatched before the classifier's `*)` token arm; otherwise it prints
  a token (for example `refusal`) and the `== 'true'` filer never fires.
