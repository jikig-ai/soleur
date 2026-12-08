---
title: "fix(ship,review): apply seven approved retrospective proposals (disarm exit, rely-on-CI reply, CI-red reduced round, token-sweep preflight, ratchet-lane PASS before ready, batched CI fix push, evidence self-check)"
date: 2026-12-08
slug: fix-ship-review-seven-retro-proposals
branch: feat-one-shot-retro-followup-seven-proposals
issue: none
pr: 13707
closes: 13597
type: fix
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(ship,review): apply seven approved retrospective proposals

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

One follow-up PR that applies seven operator-approved retrospective proposals to the ship and
review skills: a Phase 7 poll exit when auto-merge goes from armed to disarmed on a merge-queue
base; a reply template plus a guard-list addition for an operator who asks about relying on CI
mid-guard; a narrow reduced review round for a removal-only CI-red fix under the CTO's A1-A7
amendments; a closed-set token-sweep preflight script and registry; an explicit ratchet-lane PASS
before `gh pr ready`; a batched CI-fix push after the run settles; and a post-time self-check of
the Review-Evidence comment against the arm check's parser.

## Research Insights

### Premise Validation

- **Set A proposal 2 (fetch-error retry) landed** in `06b6ae568c` (#13578): `st_read()` in the ship
  fence counts consecutive `fetch-error` reads and breaks at 3 (`(( fe < 3 )) || s+=" (3 in a row: poll stops)"`).
  Not redone.
- **Set A proposal 3 part 1 landed** in `06b6ae568c`: in `ready-run-wait.md` "Before `gh pr ready`: the
  repo-wide guards", the vitest containment/anchoring pair sits in the first fence and tsc is alone in a
  second fence, gated on a type-check-input diff and unchained. Parts 2 and 3 are not on `main`.
- **Set B p3(a)** belongs to open #13439; its evidence comment is already posted there ("More evidence from
  PR #13586 (retrospective proposal pr13586-p3, part a ...)", counted 1 matching comment). No code here.
- **#13597** is OPEN; the deferral reason was ship/SKILL.md byte headroom only (CTO R3 on #13578).
- **#13439** OPEN, **#13578/#13657/#13586/#13111** MERGED (as the proposals state). Collision pre-check:
  #13597 and #13439 have no open PR; #13707 is this PR (self-hit).
- **CTO ruling comment 7493468762** (A1-A7) read in full; the replays it names are reachable: 77ac470c4e
  (`M` one `.md`, 19 added words), 5f073f2417 (`M` one `.md`, 13 added words), #13111's third fix is
  `f914b39541` (two `scripts/*.tsv` plus `tests/scripts/test-bastion-host-replace-workflow.sh`, 4777 added
  words; identified by `8b7012551a` "Supersedes f6c4248997, whose full 4/4 covered f914b39541 unread").
- **B-p1 root cause confirmed on this host:** `git config core.hooksPath` = `~/.local/share/soleur/git-hooks`,
  which holds only `pre-commit`, so lefthook's `pre-push: ratchet-lane` (`lefthook.yml` `ratchet-lane:
  run: bash scripts/pre-push-ratchet-lane.sh`) never runs.
- **Capability gap:** `proposal-queue.sh` has `enqueue|list|show|decide` with `--decision approve|reject`
  only; there is no `applied` status, so "mark each implemented proposal applied through
  proposal-queue.sh" needs a new verb (ruled D12).

### Property List (Phase 0.6b)

1. P1a: a Phase 7 poll that saw the PR armed never auto-syncs it after it is disarmed on a merge-queue base;
   it stops with a named tag instead. P1b: a non-queue base keeps today's BEHIND auto-sync.
2. P1c: the agent stops the Phase 7 Monitor before it disarms for a red-check fix.
3. P3-2: an operator question about relying on CI mid-guard gets a visible reply naming the unrun guards,
   their cost and the precedent, with two options, before anything is stopped.
4. P3-3: the T19h closed-set suite runs before ready whenever the diff could trip it.
5. P4: a CI-red fix that only deletes words from `.md` files, with every other commit in the range already
   read by a full round, gets a reduced round; every other late fix still escalates; a script decides.
6. P5: a diff's added lines are mapped to the closed-set sweep suites that read them, and those suites run
   before review closes and before ready; a registered suite that loses its pattern fails a drift test.
7. B-p1: `gh pr ready` never runs without a `RATCHET_LANE verdict=PASS` taken on the exact pushed head.
8. B-p2: a red required check produces one fix push per completed CI run.
9. B-p3(b): a malformed Review-Evidence comment is caught by the poster, not by the next arm.
10. Post-merge: each implemented proposal is recorded as applied in its queue.

### Cut List (Phase 0.6b)

- Proposal-literal "record on its first tick whether auto-merge was armed" (a new tick-1 read) -> property P1a
  -> an `aseen` latch set from reads the poll already makes (every `qwait=1` tick, and the every-5th-tick
  gated `--queue-state` read); no new GraphQL call, so no fixture sequence shifts (ruled D2, amended D2b).
- A new required-only CI wait loop for B-p2 -> property 8 -> `monitor-pr-checks.sh --max-polls 25` already
  waits until no check is pending (non-empty floor: `tot > 0 && pend == 0`) and prints every red in one
  terminal line (ruled D9).
- A PreToolUse hook to enforce B-p1 -> property 7 -> a fenced, test-executed step at the end of the guard list
  the ready site already links (ruled D10).
- A deferral-time hook for P5's "no P3 deferral without the suite" -> property 6 -> prose in the verification
  seat brief, made binding by ship's ready guard that runs every selected suite (ruled D8).
- Adding ship-battery-owed.test.sh to the guard list unconditionally (P3 part 3, option one) -> property 4 ->
  the P5 preflight selects it only when a diff adds its token (ruled D6).
- A new `coverage=reduced` value in the Review-Evidence grammar -> property 5 -> a separate
  `fix-round=reduced` field leaves the Arm check text and every arm site untouched (ruled D15).

### Relevant files (content anchors)

- `plugins/soleur/skills/ship/SKILL.md` — Phase 7 fence `phase-7-poll-block:start/end`; queue wait arm
  (`qwait=0` / `.autoMergeRequest != null`); `(( qwait == 1 )) || qidle=0`; `rs_hold` reset; fix step 4
  sentence "Before 4a edits any file, ..."; Phase 4 bullet "**Push time runs a ratchet lane (#9400):**";
  Phase 6.5 "### CI Status Check" (the only `gh pr ready` command site, the ready-count chain).
- `plugins/soleur/skills/merge-pr/SKILL.md` §5.2 — mirror fence (token parity, every fixture row runs both).
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` — `q_mocks`/`q_both`, `MOCK_ARMED`,
  `MOCK_ARMED_FALSE_AT` (single tick), `WANTQ` exact ordered row set, parity token lists, `MIN_VERDICTS`,
  `SR_DISARM` whole-file pin, row `Q6h-armed-flap-restarts-the-idle-count` (pins a SYNC on a disarmed
  tick: contradicts P1), control `Q4-queue-but-armed-is-false-syncs-as-today`.
- `plugins/soleur/scripts/sync-pr-behind.sh` `--queue-state` — prints
  `<queued|not_queued|dequeued> <state> <armed|disarmed> removal=.. pos=..`, armed GATED on the queue
  verdict (#11789: a queued PR's raw `autoMergeRequest` reads null).
- `plugins/soleur/scripts/monitor-pr-checks.sh` — waits until no check is pending; terminal
  `CHECKS SETTLED WITH NON-PASS — <every red>`; `--max-polls`, `--interval`; per-PR lock (exit 4).
- `plugins/soleur/skills/ship/references/ready-run-wait.md` — "Before `gh pr ready`: the repo-wide guards"
  (two extractors read this file by "first matching block": `ci-head-verdict.test.sh` R11 takes the first column-0
  `bash` block starting `OUT=$(mktemp)`, W16t the first indented fence containing `git diff --quiet origin/main...HEAD`;
  L2 pins the ready-count chain).
- `scripts/pre-push-ratchet-lane.sh` — terminal `RATCHET_LANE verdict=PASS|RED|MERGE_CONFLICT|ABORT`
  (exit 0/1/2/2), per-member lines carry `member=`; always gates local HEAD vs origin/main.
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` — item 4 "Cap two targeted rounds"
  and "A fix made AFTER the verification pass is that third round"; item 5 verification pass; `## Briefing
  fix agents and seats`. Not a Read-surface doc (77ac470c4e): no `${CLAUDE_PLUGIN_ROOT}/` token allowed.
- `plugins/soleur/skills/review/scripts/fix-round-seats.sh` — pure argv->stdout seat map;
  `SENSITIVE_PATH_RE` at `:85`, byte-pinned to preflight Check 6.
- `plugins/soleur/test/review-tier-parity.test.ts` — source-text parity of the reference, the workflow and
  the script; `review.workflow.js` refuses `--fix-round`/`--since` (no fix-round logic).
- `plugins/soleur/skills/review/references/review-evidence-comment.md` — template and `## Arm check` (the
  only copy; `arm-check-sites.test.sh` A2b allows `echo "ARM_CHECK refused:` there only).
- `apps/web-platform/test/plugin-root-anchoring.test.ts` W4a/W4b — `${CLAUDE_PLUGIN_ROOT}/` by `includes`.
- `plugins/soleur/test/ship-battery-owed.test.sh` T19h — `grep -rlE 'gate-or-skip|--token-only'` over
  `plugins/soleur/skills plugins/soleur/scripts .github/workflows`, closed `WANT_CALLERS19`; 34.8 s.
- `plugins/soleur/test/changed-path-readers.test.sh` — census of `git diff --name-only|--name-status`
  sites in scripts and closed `PROSE_FILES`; a new reader needs `--ignore-submodules=none` plus `-z` or
  `--no-renames`.
- `scripts/always-on-justifications.tsv` + `scripts/always-on-ledger.test.sh` — registry + two-direction
  drift test precedent.
- `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` (+ its
  `test/proposal-queue.test.sh`, 1.5 s floor).

### Institutional learnings applied

- `2026-11-27-extending-read-surface-references-across-lifecycle-skills-hits-w4-and-byte-ceilings.md` —
  measure `lint-skill-body-budget.py --base origin/main` before any lifecycle SKILL.md edit; keep
  `${CLAUDE_PLUGIN_ROOT}/` out of non-Read-surface references.
- `2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md` — fit the form where the
  content is written; re-check text pins after any compression.
- `knowledge-base/project/learnings/workflow-issues/2026-11-03-draft-prs-fail-the-test-aggregate-by-design-and-ceiling-raises-ship-alone.md` — a ceiling
  raise ships alone, so this PR moves prose instead.
- `test-failures/2026-11-30-a-closed-set-with-an-exclusion-is-open-pin-the-constant.md` — compare a closed
  constant whole; an exclusion needs its own mutant; read text with `LC_ALL=C grep -a`.
- `2026-12-04-the-operator-asked-to-rely-on-ci-and-i-answered-only-in-my-thinking.md` and
  `2026-12-03-operator-ci-directive-must-be-written-as-token.md` — a mid-run operator message gets a
  visible answer; a CI directive binds only as the `ci-is-the-gate:` token.
- `2026-10-30-the-required-set-check-passed-review-with-no-p1-and-its-own-fixes-needed-two-more-rounds.md`
  — a fix batch is where the next defects appear; say a reduced panel is reduced.
- `workflow-issues/2026-11-28-a-cli-hint-on-stderr-switched-off-every-open-arm-of-the-merge-poll.md` —
  read gh stdout only in the poll; never `2>&1`.
- monitor-hygiene.md "A poll whose population can SHRINK needs a floor" — applies to the B-p2 wait.

### CLAUDE.md / AGENTS.md conventions

- `hr-technical-fork-is-not-an-operator-question`: every fork below ruled by the CTO agent.
- `cq-write-failing-tests-before`, `cq-assert-anchor-not-bare-token`, `cq-cite-content-anchor-not-line-number`.
- Plugin AGENTS.md: reference files linked from their SKILL.md; new `*.test.sh` registered in every runner
  surface (orphan-suite lint); test git via `gitFixtureEnv`/`git_fixture_env`.

### External research

None: internal tooling with strong local precedent (functional-discovery found no overlapping community
artifact; recommendation: build in-house).

## User-Brand Impact

- **If this lands broken, the user experiences:** a `soleur:ship` or `soleur:merge-pr` Phase 7 poll that stops
  on a PR it should keep watching (a false `[ship.phase7.disarmed]`), or still auto-syncs a disarmed PR; a
  `gh pr ready` refused on a healthy head (a ratchet-lane mis-read) or allowed on an unchecked one; a review fix
  round that runs a reduced panel on a fix that needed the full one; a token-sweep preflight that names no suite
  for a diff that will turn a sweep red in CI (the plugin's own pipeline running on a user's repository).
- **If this leaks, the user's workflow is exposed via:** a substantive late fix merged after a reduced review
  round. The eligibility script fails closed (any unreadable input, added word, non-`.md` path, sensitive or legal
  path, test edit, prohibition word or uncovered commit prints `ineligible:<reason>`), and any P1/P2 from the
  reduced round restores the full panel (A5).
- **Brand-survival threshold:** `none` — threshold: none, reason: internal ship/review pipeline tooling with no
  user data, credentials or production surface; every new arm fails closed or toward today's behaviour.
- **Threshold decision (challengeable):** `none` rather than `aggregate pattern` because the only relaxation (P4)
  is scoped by the CTO's A1-A7 to word deletions in `.md` files after a full panel read the rest of the range, and
  is decided by a script with one RED fixture per predicate.

## Observability

```yaml
liveness_signal:
  what: "stdout markers read by the agent: [ship.phase7.disarmed] (Phase 7 poll, streamed by the Monitor tool), RATCHET_LANE verdict=<v> (pre-ready step), ci-red-reduced: eligible|ineligible:<reason> (eligibility script), TOKEN_SWEEP suite=<path> lines (preflight), ARM_CHECK refused: (evidence self-check)"
  cadence: "per poll tick (Phase 7, one tick per 60 s); per invocation for the scripts and the pre-ready step"
  alert_target: "the agent session running soleur:ship / soleur:merge-pr / soleur:review (Monitor notification per stdout line)"
  configured_in: "plugins/soleur/skills/ship/SKILL.md phase-7-poll-block (and the merge-pr mirror), plugins/soleur/scripts/token-sweep-preflight.sh, plugins/soleur/skills/review/scripts/ci-red-reduced-eligibility.sh, plugins/soleur/skills/ship/references/ready-run-wait.md"
error_reporting:
  destination: "stdout marker lines plus process exit codes on the operator's own CLI (plugin code; observability layer 7: no Sentry on a customer's self-hosted CLI)"
  fail_loud: "poll exits on [ship.phase7.disarmed]; the pre-ready step prints its refusal reason and does not run gh pr ready; the eligibility script prints ineligible:<reason> (rc 1) or a usage line (rc 2); the preflight exits 2 on an unreadable diff or registry instead of printing an empty suite list"
failure_modes:
  - mode: "agent disarms for a red-check fix while the Phase 7 poll still runs on a merge-queue base"
    detection: "[ship.phase7.disarmed] line, the poll's last line; no auto-sync line"
    alert_route: "agent follows the red-check fix steps (Monitor already stopped)"
  - mode: "ratchet lane did not run (pre-commit-only hooksPath) or did not pass"
    detection: "pre-ready step prints a refusal naming the lane's last verdict line or its absence; gh pr ready is not run"
    alert_route: "agent fixes the red member or reruns the lane"
  - mode: "a late CI-red fix claims the reduced round without qualifying"
    detection: "ci-red-reduced: ineligible:<reason> from the eligibility script"
    alert_route: "agent runs the full class panel (risk-tier-and-fix-rounds.md item 4)"
  - mode: "a diff adds a token a closed-set sweep reads"
    detection: "token-sweep-preflight.sh prints the suite; the verification seat and the ready guards run it"
    alert_route: "agent runs the printed suite before review closes and before ready"
  - mode: "a posted Review-Evidence comment does not parse"
    detection: "ARM_CHECK refused: line from the post-time self-check"
    alert_route: "agent re-posts from the template per review-evidence-comment.md"
logs:
  where: "the Monitor tool's output file and the session transcript"
  retention: "the session's lifetime (transcript retained per Claude Code settings)"
discoverability_test:
  command: "bash plugins/soleur/scripts/token-sweep-preflight.sh --help"
  expected_output: "TOKEN_SWEEP"
```

## Decisions

All rulings are rows of `knowledge-base/project/specs/feat-one-shot-retro-followup-seven-proposals/decision-challenges.md`
(D1-D15 plus D2a, D2b, D2c-1, D2c-2, D14a, E1-E4 and F1-F11; `technical-ruling-gate.sh --branch`: `[PASS] … 35 rows
examined`). Summary:

- **D1:** #13597 is folded in on both fences (fetch-error ticks neither add to nor reset `qidle` or `rs_hold`).
- **D2/D2b:** the disarm exit uses an `aseen` latch set only from existing reads and a fresh gated `--queue-state`
  confirming read; an unreadable confirming read exits too (no push). D2c: a `dequeued` confirming answer stops on the existing
  dequeue line (the read consumed the marker), and the raw read keeps today's `qwait_expired == 0` guard. F1-F5: the
  check is the first `elif` after the qwait branch; a MERGED/CLOSED confirm skips the tick; `ASEEN0=1` seeds the latch
  when this run armed; both reads failing is reported as an outage. Q6h stays unchanged. **Non-goal (D2a):** the
  `pre-merge-rebase.sh` sync of a disarmed BEHIND PR during the agent's own fix push; it rides a push that restarts CI.
- **D3:** the Required-set read paragraph moves to `ready-run-wait.md`, freeing about 1.1 kB.
- **D4/D5/D15:** P4 is a sibling script with 13 ordered reasons, five parity pins, and attestation via
  `--mode reduced` (fix-round only) plus a `fix-round=reduced` comment field; the Arm check text does not change.
  **Deviation from A6, ruled:** the trailer carries `local-pass=<F^{tree}>` rather than a commit sha, because a
  commit cannot name its own sha.
- **D6/D7/D8:** one repo-level registry (`scripts/token-sweep-registry.tsv`), a plugin preflight that reads it, a
  drift suite; ship-battery-owed.test.sh runs when the preflight selects it; the ship ready guard runs every selected
  suite (binding), the review verification seat runs them before deferring a P3 (prose).
- **D9/F6:** B-p2 reuses `monitor-pr-checks.sh --interval 60 --max-polls 25` and routes on its terminal line, not its
  exit code; one batched push per settled run.
- **D10/E1/E4/F7:** B-p1 is a fence at the end of ship's ready guards; PASS is `^RATCHET_LANE verdict=PASS( |$)` plus
  rc 0; the lane runs detached and is waited on by a Monitor; merge-pr's and drain-prs's ready sites are residuals
  tracked in #13718.
- **D11/D14a/F10:** every Review-Evidence post is self-checked by the comment id the post returned; re-post once only
  on a format failure.
- **D12/D13/E3/F11:** `proposal-queue.sh apply` (approved -> applied, runs headless); Set A proposal 2 is marked
  applied with `--pr 13578`; a non-approved proposal at post-merge is reported, never decided.
- **D14 (operator, scope):** the CTO flagged P4 + D15 as a candidate split; the operator's brief asks for ONE PR, so
  it stays one PR and P4 lands as its own commit group (Phase 6) so a revert can target it.

## Non-Goals

- The `pre-merge-rebase.sh` hook's sync on the agent's own fix push (D2a).
- Proposal p3(a) slim fix-round entry: belongs to #13439; its evidence comment is already posted there.
- Set A proposal 2 (fetch-error retry) and proposal 3 part 1 (guard reorder): already on `main`.
- Raising any skill body byte ceiling.
- The ratchet-lane fence at merge-pr's and drain-prs's `gh pr ready` sites (E1; tracked in #13718).

## Implementation Phases

Write each phase's failing test first (`cq-write-failing-tests-before`). Redirect long suite output to a file under
`/var/tmp` and read it with the Read tool (the host `/tmp` quota was exhausted during planning).

### Phase 0 — bytes first (D3)

1. `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` and `wc -c` on
   ship/SKILL.md (273784 of 273955 at plan time).
2. Move the paragraph starting `**Required-set read (#11544).**` (ship/SKILL.md, Phase 7, after the DIRTY bullets)
   verbatim into a new `## Required-set read in the Phase 7 poll (#11544)` section of `ready-run-wait.md`; rebase its
   relative link from `../../scripts/required-set-report.sh` to `../../../scripts/required-set-report.sh` (the doc is
   one level deeper), and rewrite its link to `ready-run-wait.md` ("A green verdict that never enqueues") as
   'the section "A green verdict that never enqueues" below' (it would otherwise link to its own file). Leave a pointer
   of 160 bytes or fewer in SKILL.md.
3. Grep plugins, apps, scripts and .claude for three distinctive phrases of the moved paragraph; re-pin any hit
   explicitly (CTO found none). Re-measure: expected headroom about 1250 bytes before Phase 1.

### Phase 1 — P1 disarm exit + #13597 (D1, D2, D2b, D2c), both fences

1. Fixture rows first (`ship-phase-7-poll-fixtures.test.sh`, `q_both` so each runs ship and merge-pr):
   - `Q14-armed-then-disarmed-behind-exits-no-push`: queue rule, armed pending BEHIND (qwait ticks latch `aseen`),
     then a raw disarmed read on a later BEHIND tick with the confirming `--queue-state` read answering
     `not_queued OPEN disarmed` (the GQL mock's `dequeued` mode: `autoMergeRequest` null, no seen-queued marker) ->
     exactly one `[ship.phase7.disarmed]` line, the poll exits, the stub records no `git merge` and no `git push`.
   - `Q14b-unreadable-confirm-exits-no-push`: same, confirming read `fail` -> `[ship.phase7.disarmed]` with
     `queue-state: unreadable`, no push.
   - `Q14c-never-armed-syncs-as-today`: `MOCK_ARMED=false` and every queue read answering `not_queued OPEN disarmed`
     (never ` armed `, so `aseen` stays 0) -> today's sync, no disarmed line (mirrors Q4).
   - `Q14d-no-queue-armed-then-disarmed-syncs`: no merge-queue rule, armed then disarmed BEHIND -> today's auto-sync.
   - `Q14e-queued-at-start-disarmed-before-tick-5-syncs` (the D2b residual, asserted): queued at poll start (raw read
     null), disarmed before tick 5, then BEHIND -> syncs as today. Name the limit in the row comment.
   - `Q14f-confirm-reads-dequeued-no-push` (D2c-1): latched, then the confirming read prints `dequeued OPEN armed …`
     (seen-queued marker present) -> the existing `[ship.phase7.dequeued]` line, no merge, no push, poll ends.
   - `Q14g-expired-then-behind-syncs-no-extra-queue-read` (D2c-2): queue wait expires, then BEHIND ticks -> the
     `queue_wait_expired` fallback sync; `--queue-state` call count and `MOCK_GQL_SEQ` consumption identical to Q6.
   - `Q14h-confirm-reads-merged-skips-tick` and `Q14i-confirm-reads-closed-skips-tick` (F2): the confirming read
     answers `… MERGED …` / `… CLOSED …` -> no sync and no disarmed line this tick; the next tick's state read ends the
     poll through the normal MERGED/CLOSED path.
   - `Q14j-aseen0-seeds-latch` (F3): `ASEEN0=1`, armed on ticks 1-4 with no qwait or `$qs` tick, disarmed, then BEHIND
     -> `[ship.phase7.disarmed]`, no push; the same row without `ASEEN0` syncs (the residual, asserted).
   - `Q14k-dirty-derived-behind-pushes-as-today` (F4): `aseen=1`, disarmed, a DIRTY-derived BEHIND -> today's push.
   - `Q14l-both-reads-unreadable-reports-outage` (F5): raw read `ERR` and confirming read empty ->
     `[ship.phase7.disarmed] raw=ERR queue-state=unreadable`, no push.
   - `Q6i-fetch-error-does-not-reset-queue-idle` (#13597 i): armed BEHIND with a fetch error every 5th tick still
     expires at the same tick as Q6.
   - `Q6j-fetch-error-does-not-reset-rs-dwell` (#13597 ii): a fetch error inside the 10-tick BLOCKED dwell does not
     delay the tick-14 required-set read.
   - Each new row's `MOCK_GQL_SEQ` carries one entry per GraphQL call (the every-5th `$qs` read and the confirming
     read can fall on the same tick).
   - Append all fourteen names to `WANTQ` in run order; raise `MIN_VERDICTS` by the new verdict count (never lower).
   - Add `[ship.phase7.disarmed]`, `aseen=1` and the confirming-read form to both parity token lists.
   - Confirm Q4 and Q6h stay green unchanged (Q6h's confirming read gets the default `not_queued` -> ` armed `), and
     that no existing multi-element `MOCK_GQL_SEQ` row (eight of them) changes its consumption.
2. Fence edits (ship `phase-7-poll-block`, then the identical merge-pr §5.2 mirror):
   - `aseen=${ASEEN0:-0}` at loop entry (F3: ship's and merge-pr's Phase 7 entry export `ASEEN0=1` only when this run
     armed auto-merge); `aseen=1` inside the `qwait=1` branch and inside the every-5th-tick `$qs` block when
     `$qs` is `queued*` or contains ` armed `.
   - Capture the raw read (D2c-2): each tick `amr=""`, then `(( real_behind == 1 && QUEUE_RULE == 1 &&
     qwait_expired == 0 )) && amr=$(gh pr view "$PR" --json autoMergeRequest --jq '.autoMergeRequest != null'
     2>/dev/null || echo ERR)`; the qwait test reads `[[ "$amr" == true ]]` (same guard, same call count as today).
   - Disarm check (F1): the first `elif` after `if [[ "$qwait" -eq 1 ]]`, so it runs before the ci_cycles gate,
     `behind_syncs++`, the "auto-sync attempt N" line and the sync_ok / behind_no_sync / exhausted branches. Condition:
     `real_behind == 1`, `QUEUE_RULE == 1`, `qwait_expired == 0`, `aseen == 1`, non-empty `amr`, `amr != true`. One
     fresh `bash "$SYNC_SNAP" "$PR" --queue-state 2>/dev/null` read (stdout only, never `2>&1`), branched:
     `queued*` -> today's path; `not_queued*` containing ` armed ` -> today's path; `* MERGED *` or `* CLOSED *` ->
     `continue` (F2); `dequeued*` -> the existing `[ship.phase7.dequeued]` line and stop, no push (D2c-1: the read
     consumed the seen-queued marker); empty with `amr == ERR` -> `[ship.phase7.disarmed] raw=ERR
     queue-state=unreadable` and stop (F5); anything else -> `[ship.phase7.disarmed] … queue-state: ${q:-unreadable}`
     plus a pointer to queue-mode.md, and `break` with no sync. A DIRTY-derived BEHIND keeps today's push (F4).
   - #13597: `(( qwait == 1 )) || [[ "$s" == fetch-error* ]] || qidle=0`; `rs_hold` reset becomes
     `elif [[ "$s" != fetch-error* ]]; then rs_hold=0`.
3. Prose: in queue-mode.md add a "Disarmed after armed" paragraph: what the tag means; the residual (queued at poll
   start and disarmed before tick 5 without `ASEEN0`); what to do next (E2): "If this session disarmed (a pre-fix
   disarm, a startup_failure recovery step, a dequeue recovery), continue the steps it disarmed for and re-arm only
   through the arm check. Otherwise (operator or unknown), report the tag in chat and do not re-arm, sync or re-invoke
   the poll."; and for `raw=ERR queue-state=unreadable` (F5): nothing is known to be disarmed, re-invoke the poll once
   and start no red-check steps; a second identical exit is reported to the operator. In ship/SKILL.md qualify "Every unreadable answer falls toward today's sync" with the
   disarm exception (about 40 bytes); prefix fix step 4's disarm sentence with "stop the Phase 7 Monitor (TaskStop),
   then" and extend the `SR_DISARM` pin to the new wording. merge-pr gets a one-line pointer next to its mirror note.

### Phase 2 — B-p2 batched CI fix push (D9)

1. Add a `## One fix push per settled run` section to `ci-run-diagnosis.md`: stop the Phase 7 Monitor -> disarm until
   `autoMergeRequest` reads `false` -> arm a Monitor on `bash <plugin-root>/scripts/monitor-pr-checks.sh <PR>
   --interval 60 --max-polls 25` (the file already resolves `${CLAUDE_PLUGIN_ROOT}`; keep its root-delivery notice)
   -> prepare the fix locally (commit allowed, no push) -> route on the monitor's TERMINAL LINE, not its exit code (F6;
   exit 1 and exit 0 each cover several unrelated states):
   - `CHECKS SETTLED WITH NON-PASS — …` -> fix every listed red in ONE push.
   - any other exit-1 line (READY RUN STALLED, CONFLICTING, AWAITING APPROVAL, CLOSED WITHOUT MERGE, left the merge
     queue, BEHIND/DIRTY/DRAFT/BLOCKED) -> follow that line's own recovery; push nothing.
   - `CHECKS SETTLED, ALL GREEN, AUTO-MERGE NOT ARMED` (exit 0) -> no push; re-arm through the arm check.
   - exit 2 (`TIMEOUT`) -> fix the known reds and name the pending ones.
   - exit 3 (usage) -> fix the invocation.
   - exit 4 (`DUPLICATE MONITOR`) -> `TaskStop` only a Monitor this session started; if the lock is held elsewhere,
     wait (bounded) for its terminal line, then re-arm the wait. Never kill another session's watch.
   After the push: the review fix round -> the arm check -> re-arm -> restart Phase 7; a later red is the next
   `fix_attempt_count`. One batched push counts as one `fix_attempt_count`. The Phase 7 poll still exits at the first
   failing required check; this wait belongs to step 4a after that exit.
2. Add a pointer of 150 bytes or fewer in ship/SKILL.md fix step 4. Add no `git push` line anywhere
   (`ship-prepush-secret-scan.test.sh` counts four push sites).

### Phase 3 — P5 registry, preflight, drift test (D6, D7, D8) and P3 part 3

1. Tests first in `plugins/soleur/test/token-sweep-registry.test.sh`, two sections:
   - `preflight`: a synthesized twin of 2c2e7e2d03 (a `plugins/soleur/skills/review/references/*.md` hunk adding
     `${CLAUDE_PLUGIN_ROOT}/scripts/...` and `gate-or-skip.sh`, plus a knowledge-base hunk with the same tokens) ->
     exactly two `TOKEN_SWEEP suite=` lines naming `apps/web-platform/test/plugin-root-anchoring.test.ts` and
     `plugins/soleur/test/ship-battery-owed.test.sh`, `TOKEN_SWEEP selected=2`; the knowledge-base hunk alone selects
     nothing (scope); a docs commit with no registered token -> `TOKEN_SWEEP selected=0`; registry absent ->
     `TOKEN_SWEEP registry=absent` + `selected=0`, rc 0; a registered suite path missing -> `status=missing`, rc 1;
     an unreadable diff (bad ref) -> rc 2 with no `selected=` line; neither `--base` nor `--commit` -> rc 2; a hunk
     that REMOVES `gate-or-skip` from a T19h-scope file selects ship-battery-owed (`dir=both`); a hunk removing
     `${CLAUDE_PLUGIN_ROOT}/` selects nothing (`dir=add`); a `+++ b/<path>` header whose path contains a token selects
     nothing; a binary hunk adds 0 lines; a `SKILL.md` hunk adding `${CLAUDE_PLUGIN_ROOT}/` selects nothing
     (`scope_exclude_ere`); a `--base` row on a branch behind a moved main proves the diff is
     merge-base(ref, HEAD)..HEAD (main's own new commits select nothing); the real 2c2e7e2d03 replay (`--commit`) runs
     when `git cat-file -e 2c2e7e2d03` succeeds and prints a counted SKIP otherwise.
   - `drift`: every registry row's suite exists, `grep -F -- "$anchor" "$suite"` hits, `printf %s "$anchor" | grep -E
     -- "$ere"` matches, and the ERE compiles; a header-only or empty registry fails (floor); plus sandbox mutants
     (Guard 3).
2. Create `scripts/token-sweep-registry.tsv` (`id dir ere scope_ere scope_exclude_ere suite anchor runner`; `dir` is
   `add` or `both`, `both` rows also scan removed lines (F8); `scope_exclude_ere` may be `-` for none): seed
   `w4-plugin-root` (`add`, `\$\{CLAUDE_PLUGIN_ROOT\}/`, scope `^plugins/soleur/skills/.*\.md$`, exclude
   `(^|/)SKILL\.md$`, suite `apps/web-platform/test/plugin-root-anchoring.test.ts`, runner
   `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts`) and
   `t19h-gate-or-skip` (`both`, `gate-or-skip|--token-only`, scope
   `^(plugins/soleur/skills|plugins/soleur/scripts|\.github/workflows)/`, exclude `-`, suite
   `plugins/soleur/test/ship-battery-owed.test.sh`, runner `bash plugins/soleur/test/ship-battery-owed.test.sh`), then each other closed-set sweep from Research Insights
   (`ARM_CHECK refused` -> arm-check-sites.test.sh; `--name-only|--name-status` -> changed-path-readers.test.sh) that
   passes the drift checks; a candidate that cannot pass is dropped and named in the PR body.
3. Create `plugins/soleur/scripts/token-sweep-preflight.sh (--base <ref> | --commit <sha>)`: `--base B` diffs
   `$(git merge-base B HEAD)..HEAD`, `--commit S` diffs `S^ S`, neither -> usage, rc 2 (F8). It reads
   `git -c core.quotePath=false diff --unified=0 --no-color --no-ext-diff --no-renames --ignore-submodules=none`
   (stdout only; a failed diff is rc 2, never an empty selection), skips `+++ ` / `--- ` header lines, keeps `+` lines
   per path (and `-` lines for `both` rows), applies each row's `scope_ere`, then `scope_exclude_ere`, then `ere`, prints one `TOKEN_SWEEP suite=… run=… token=<id>
   hits=<n>` line per selected suite and `TOKEN_SWEEP selected=<n>` last; registry path from
   `git rev-parse --show-toplevel`; `--help` names `TOKEN_SWEEP`.
4. Wire it: `ready-run-wait.md` guard list gains a "closed-set token sweeps" step: `git fetch origin main`, run the
   preflight with `--base origin/main`, then every printed `run=` command. A preflight rc other than 0, a missing
   `TOKEN_SWEEP selected=` line, any `status=missing` line, or a red suite blocks ready; only `selected=0` with rc 0
   means nothing to run. The new fence must not start with `OUT=$(mktemp)` and must not contain
   `git diff --quiet origin/main...HEAD` (R11 and W16t take the first matching block in this file).
   No file in T19h's scope (`plugins/soleur/skills`, `plugins/soleur/scripts`, `.github/workflows`) gains
   `gate-or-skip` or `--token-only` in this PR: ready-run-wait.md names the suite only by path, and the preflight
   script and its `--help` read the token from the registry (under `scripts/`, outside that scope). This step is
   where ship-battery-owed.test.sh runs when a diff adds or removes its token (P3 part 3, D6).
   `risk-tier-and-fix-rounds.md` item 5 (verification-seat brief) gains: run the preflight over the fix range; before deferring a P3 that names a selected token, run that suite and
   report `token-sweep: <suite> <pass|fail>`. That prose uses `<plugin-root>` and relative links only: no
   `${CLAUDE_PLUGIN_ROOT}/`, no `gate-or-skip` (D5, D8).

### Phase 4 — P3 part 2: the rely-on-CI reply

Add to `ready-run-wait.md`'s guard section a "When the operator asks about relying on CI mid-guard" block: reply
visibly before stopping anything; name each guard not yet run with its measured local cost (the anchoring pair about
20 s; each selected sweep from `scripts/suite-durations.tsv` when that file is present); cite #13441 and #13657 (anchoring suite red in CI after
its local run was skipped); offer exactly two options, "finish the cheap guards (recommended)" and "stop all"; a
"stop all" answer is recorded as the `ci-is-the-gate:` token per `affected-gate-contract.md`, never only in thinking.

### Phase 5 — B-p1 ratchet lane PASS before ship's ready (D10, E1, E4, F7)

The lane's default budget is 1800 s (`LANE_BUDGET="${PREPUSH_LANE_BUDGET:-1800}"`), above the 600 s cap on one
foreground Bash call, so the fence is two marker-delimited blocks: a launcher run once, and a verdict block run after
the lane exits.

1. Test first: `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` extracts both blocks verbatim between
   `<!-- ready-ratchet-lane-launch:start -->` / `:end` and `<!-- ready-ratchet-lane-verdict:start -->` / `:end` in
   ready-run-wait.md (a missing or empty extraction is a FAIL, never a skip), substitutes `PR_NUMBER` as R11 does, and
   runs them in a scratch repo whose `core.hooksPath` holds only `pre-commit` (git via `git_fixture_env`), with a mock
   `gh` and stub lanes. Rows:
   - PASS with trailing fields (`PASS members=0 red=0 … merge=skipped:no-diff`) -> pass; bare `PASS` -> pass;
   - RED, MERGE_CONFLICT, no verdict line -> refuse; member `RATCHET_LANE member=… PASS` lines then a terminal RED ->
     refuse; PASS with rc 1 -> refuse;
   - ABORT then PASS -> pass after one rerun; ABORT twice -> refuse, printing the `reason=` value;
   - `PASS … merge=skipped:fetch-failed` then PASS -> pass; fetch-failed twice -> pass with a `stale-base` note;
   - a killed run (rc file missing) -> refuse as "no verdict line";
   - HEAD != headRefOid twice -> refuse "push first", lane stub never called (call log empty); mismatch then match
     after the retry -> lane runs; unreadable headRefOid -> refuse `headRefOid unreadable`;
   - run from a subdirectory with the lane present -> the lane IS called (path resolved from the top level);
   - lane absent -> `RATCHET_LANE absent — skipped`, pass.
2. Launch block: `PR="${PR:?}"` (set from `PR_NUMBER`); read `headRefOid` with `gh pr view "$PR" --json headRefOid
   -q .headRefOid 2>/dev/null`; empty -> refuse `headRefOid unreadable`; differs from `git rev-parse HEAD` -> wait
   10 s, re-read once, still different -> refuse "push first" and do not launch; lane path
   `"$(git rev-parse --show-toplevel)/scripts/pre-push-ratchet-lane.sh"`, absent -> print `RATCHET_LANE absent —
   skipped` and pass; else launch it detached (`setsid nohup … > "$OUT" 2>&1; echo $? > "$RCF"`) with `OUT`/`RCF`
   under `$(git rev-parse --git-dir)/ratchet-ready/`, never `/tmp`. The block must not start with `OUT=$(mktemp)` and
   must not contain `git diff --quiet origin/main...HEAD` (R11/W16t extractors).
3. Wait with a Monitor (never a foreground Bash call) until `$RCF` exists, bounded at `PREPUSH_LANE_BUDGET + 120` s.
4. Verdict block: no rc file -> refuse "no verdict line (killed or reaped)"; take the LAST `^RATCHET_LANE verdict=`
   line; it must match `^RATCHET_LANE verdict=PASS( |$)` and rc must be 0, else refuse with that line (or "no verdict
   line") and do not run `gh pr ready`; `ABORT` -> rerun once (the attempt count lives in the same git-dir folder), a
   second ABORT refuses with its `reason=`; a PASS with `merge=skipped:fetch-failed` -> rerun once, a second one passes
   with `stale-base` noted in the ready status line (the lane prints this form: `MERGE_STATE="skipped:fetch-failed"`
   feeds its PASS line).
5. Rewrite ship/SKILL.md Phase 4 bullet "**Push time runs a ratchet lane (#9400):**" to say the lane must print
   `verdict=PASS` before ship's ready on every path, linking ready-run-wait.md. Add no second `gh pr ready` command in
   SKILL.md (the ready-count chain is pinned). merge-pr's and drain-prs's `gh pr ready` sites are residuals (E1),
   tracked in #13718.

### Phase 6 — P4 CI-red reduced round (A1-A7, D4, D5, D15) — own commit group

1. Tests first: `plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh` builds scratch repos
   (`git_fixture_env`) with a full-round `review-fix-round:` commit carrying `Reviewed-Fix-Round: full` and
   `Reviewed-Fix-Range: a..b`, then one candidate commit per row: one eligible row, one RED row per reason (13), a
   usage row (rc 2), a git-error row, two `panel-invalid` rows (non-ancestor PANEL; no `Reviewed-Coverage: full` in
   range), a sync-merge row (main's commits inside PANEL..V do not trigger `uncovered-commit`); synthesized twins of 77ac470c4e and 5f073f2417 (subject ending `(CI red)`, one
   `.md` with added words -> `added-words`), of f914b39541 (`(P2)` subject, `.tsv` + test -> `closes-finding`) and
   c45b5c187f (`(P3)` -> `closes-finding`); real-SHA replays run when the objects exist and print a counted SKIP
   otherwise; the real verdicts go in the PR body.
2. Create `plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh --panel <PANEL_SHA> --head <F>`, with
   `V := F^1` (the caller never passes V). Order: usage (rc 2), then `panel-invalid` (F9: PANEL is not an ancestor of F,
   or no commit in `merge-base(origin/main, F)..F` carries the main panel's `Reviewed-Coverage: full` trailer), then the
   D4 reasons (first failure wins); `uncovered-commit` walks `git rev-list --first-parent --no-merges PANEL..V` so a
   sync merge's main commits never count (F9). It holds `REASONS` and the prohibition-word array as single constants, the byte-pinned
   4th copy of `SENSITIVE_PATH_RE`, the changed-path read `git -c core.quotePath=false diff --name-status -z
   --no-renames --ignore-submodules=none V F`, and the word read `--word-diff=porcelain
   --word-diff-regex='[^[:space:]]+' --no-renames`, counting added words only from `^\+` lines that are not
   `^\+\+\+ ` headers (measured on 77ac470c4e: 4 `+` lines, one of them the `+++ b/…` header).
3. `emit-review-trailer.sh --mode reduced`: accepted only with `--fix-round` (rc 2 otherwise), emits
   `Reviewed-Fix-Round: reduced`, never `Reviewed-Coverage:`, and is excluded from derive-mode so N/N seats cannot
   rewrite it to `full`. Rows in `emit-review-trailer.test.sh`.
4. `risk-tier-and-fix-rounds.md` item 4: the CI-red reduced round (when, who: one fresh verification seat plus the
   path-map seats, the `CI-Red-Fix:` trailer form, the `ineligible:<reason>` vocabulary, A5's full-panel return on
   any P1/P2, attestation `--mode reduced`), linking the script relatively.
5. `review-evidence-comment.md`: one-line description of the optional `fix-round=reduced` field, outside
   `## Arm check`. A reduced round posts `coverage=full` (the branch panel's coverage, unchanged) plus
   `fix-round=reduced`, with `unresolved-P1-P2` from the reduced round; the round itself is attested
   `Reviewed-Fix-Round: reduced`, never `full` (A6, D15).
6. `review-tier-parity.test.ts`: the five D5 pins.
7. ADR-267: an `## Addendum 2026-12-08: CI-red reduced round` section recording the exception, its A1-A7 bounds and
   the two rejected alternatives (see Architecture Decision below).

### Phase 7 — B-p3(b) Review-Evidence self-check (D11)

1. Test first: a new section of `arm-check-sites.test.sh` extracts the format-only parse fence from
   `review-evidence-comment.md` (between markers; missing extraction = FAIL) and runs it on: a valid full comment
   (pass), a degraded honest comment (format pass), a `fix-round=reduced` comment (format pass), a two-`coverage=`
   comment (fail), a short-sha head (fail), a head that differs from the reviewed head (fail), an empty first read
   then a good re-read (pass), and a mock where the latest comment is not the posted id (report, no re-post).
2. In `## The comment`: after posting, run the Arm check's first statement by reference; on refusal run the
   format-only parse on the comment read BY THE ID in the URL `gh pr comment` returned (`gh api
   repos/{owner}/{repo}/issues/comments/<id>`; re-read once on empty) (F10); if the latest comment is not the posted
   one, report it and do not re-post; re-post from the template once only when it fails; a passing parse means an honest refusal
   (report the refusal line, no re-post); a second format failure stops with a report. Do not copy the refusal echo
   literal (A2b) and add no `${CLAUDE_PLUGIN_ROOT}` (W4).

### Phase 8 — `proposal-queue.sh apply` (D12, D13)

1. Rows in `proposal-queue.test.sh`: apply an approved proposal (status `applied`, audit event `applied` with pr and
   rationale), refuse from `pending-operator`, refuse from `rejected`, refuse an already-applied one, refuse a missing
   `--pr`, `list --status applied` lists it, `HEADLESS_MODE=true` apply on an approved proposal succeeds and on a
   `pending-operator` one is refused with the status reason (E3).
2. Implement the verb; update `--help`; reword `decide`'s "terminal status" wording now that `approved` can move
   to `applied`.

### Phase 9 — registration and gates

Register the three new suites (`token-sweep-registry.test.sh`, `ci-red-reduced-eligible.test.sh`,
`ready-ratchet-lane-fence.test.sh`) in `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv` and
`scripts/suite-shard-legs.tsv`; run `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/guard-vacuity-floor.test.sh`,
`python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`, the changed-path-readers
census (add an exemption row only if it reds), `bash plugins/soleur/test/ci-head-verdict.test.sh` (R11, W16t, L2 must
still pick their own blocks), the plugin-root-anchoring vitest, `token-sweep-preflight.sh --base origin/main` on this
PR itself (dogfood: expect plugin-root-anchoring selected and ship-battery-owed NOT selected; run whatever it selects)
and `technical-ruling-gate.sh --branch`.

### Post-merge (agent-run, no operator step)

After `gh pr view 13707 --json state` reads `MERGED`, run `proposal-queue.sh apply` for:
`phase7-poll-exit-on-disarm`, `ready-guards-cheap-first-and-rely-on-ci-reply`, `ci-red-minimal-fix-reduced-panel`,
`closed-set-token-sweep-preflight` (`--queue-dir` the main checkout's `.soleur/retrospective-proposals`, `--pr 13707`),
`phase7-poll-transient-fetch-retry` (`--pr 13578`, D13), and `pr13586-p1`, `pr13586-p2`, `pr13586-p3` (queue dir
`$(git rev-parse --git-common-dir)/soleur-session-state/retrospective-proposals`, which resolves to the main repo's
`.git` from a worktree; p3 rationale names part (b) applied and part (a) in #13439). Find each with
`list --status approved` on both dirs first; run this before worktree cleanup. A proposal not in `approved` is reported
in the session summary and never decided by the agent (F11).

## Files to Edit

- `plugins/soleur/skills/ship/SKILL.md`
- `plugins/soleur/skills/merge-pr/SKILL.md`
- `plugins/soleur/skills/ship/references/queue-mode.md`
- `plugins/soleur/skills/ship/references/ready-run-wait.md`
- `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`
- `plugins/soleur/skills/review/references/review-evidence-comment.md`
- `plugins/soleur/skills/review/scripts/emit-review-trailer.sh`
- `plugins/soleur/skills/review/test/emit-review-trailer.test.sh`
- `plugins/soleur/test/review-tier-parity.test.ts`
- `plugins/soleur/test/arm-check-sites.test.sh`
- `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh`
- `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-267-review-panel-scales-to-risk-tier-targeted-fix-rounds.md`
- `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`

## Files to Create

- `plugins/soleur/scripts/token-sweep-preflight.sh`
- `scripts/token-sweep-registry.tsv`
- `plugins/soleur/test/token-sweep-registry.test.sh`
- `plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh`
- `plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh`
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`

## Open Code-Review Overlap

Checked all 100 open `code-review` issues against the planned paths. Two hits:

- **#13673** (ship: three P3s in the rename-guard sync-merge recovery steps) names `ci-run-diagnosis.md`.
  Disposition: **acknowledge**. Phase 2 adds a separate section and does not touch the rename-guard recovery steps;
  folding three unrelated P3s into a seven-proposal PR widens review. Stays open.
- **#13490** (hooks: five more merge gates still refuse a `--disable-auto` disarm) names `.claude/hooks/lib/incidents.sh`,
  not a planned file, but shares the disarm step that Phases 1-2 reorder. Disposition: **acknowledge**; the plan's
  disarm wording follows the existing `review-evidence-comment.md` disarm guidance and does not depend on #13490.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled D1-D15 (plus D2a-D2c, D14a, E1-E4, F1-F11). Pipeline-internal tooling for the ship, merge-pr
and review skills plus one repo-level registry; no product, legal, marketing, finance, sales, support or operations
surface; no UI file in the Files lists (the Product/UX gate does not fire); no infrastructure, persistent store,
regulated data or new autonomous task. One ADR amendment (ADR-267) records the narrow reduced-round exception.

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-267** (review panel scales to the declared risk tier; fix commits get targeted seats) with an
  `## Addendum 2026-12-08: CI-red reduced round` section, matching the file's two existing addenda: a fix made after
  the verification pass still escalates to the full class panel, except a CI-red fix that
  `ci-red-reduced-eligible.sh` prints `eligible` for (A1-A7: word deletions only, `.md` only, every other commit
  already covered by a full `Reviewed-Fix-Round`, no finding closed, prohibition words kept); it gets one fresh
  verification seat plus the path-map seats, is attested `Reviewed-Fix-Round: reduced`, and any P1/P2 returns it to
  the full panel. Alternatives considered (recorded in the addendum): a mode of `fix-round-seats.sh` (rejected:
  git reads would break its pure argv map), a `coverage=reduced` Review-Evidence value (rejected: changes the one
  pinned Arm check and every arm site). Task: Phase 6 step 7, via `soleur:architecture`.

### C4 views

No C4 change. All three files read in full (model.c4 1241 lines, views.c4 164, spec.c4 54). Elements the plan
touches already exist: `founder` (model.c4:101), `platform.plugin` (:253) with `skills` (:256), `review` (:298, its
description already cites ADR-267 and targeted fix-commit seats) and `ship` (:306, "manages merge lifecycle"), and
`github` (:503, CI included). Relationships relied on: `plugin -> github` (:825), `oneshot -> review` / `ship`
(:1182/:1184), `founder <-> github` (:686/:1158). External actors and systems enumerated: the operator, GitHub (PRs,
checks, merge queue, GraphQL), GitHub Actions (folded into `github`), local agent harnesses; no new data store,
external system, credential or access relationship. The proposal queue's `apply` verb extends an existing
plugin script that already writes the same local queue files, so it adds no user-machine write surface.

### Sequencing

None: the amendment is true when Phase 6 lands, in the same PR.

## Guard Contract

### Guard 1 — disarm exit in the Phase 7 poll (both fences)

**Property.** On a merge-queue base, a poll that has seen the PR armed (by its own reads) never syncs or pushes on a
real BEHIND tick whose raw read is not `true` unless a fresh gated `--queue-state` read says `queued*` or ` armed `;
every other answer, unreadable included, stops the poll with `[ship.phase7.disarmed]`. A non-queue base and a
never-armed poll keep today's sync.

**Assembly.** The BEHIND branch inside `phase-7-poll-block` (ship) and its §5.2 mirror (merge-pr): the check is the
first `elif` after the qwait branch, ahead of the ci_cycles gate, the sync counter and every sync / no-sync arm, so
every path that could sync on a real BEHIND tick passes it first; the fixture runs every Q row on both extracted fences (`q_both`) and the parity token lists hold
`[ship.phase7.disarmed]` and `aseen=1` on both.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Drop the exit (always fall through to sync) | Q14, Q14b |
| 2 | Treat an unreadable confirming read as armed | Q14b |
| 3 | Remove the `aseen` latch condition (exit whenever raw is not true) | Q14c, Q6h, Q4 |
| 4 | Drop `QUEUE_RULE==1` from the condition | Q14d |
| 5 | Edit only the merge-pr mirror back (second member) | Q14 on the merge-pr fence + parity token check |
| 6 | Fixture's own fence extraction returns empty (harness row) | extract_block fingerprint FAIL, not a green run |
| 7 | Send a `dequeued … armed` confirming answer down today's path | Q14f (push recorded) |
| 8 | Drop the `qwait_expired == 0` guard from the raw-read capture | Q14g (extra `--queue-state` call), Q6 family |
| 9 | Move the check after `behind_syncs++` | Q14 (an "auto-sync attempt" line appears) |
| 10 | `break` instead of `continue` on a MERGED/CLOSED confirm | Q14h, Q14i (wrong terminal report) |
| 11 | Ignore `ASEEN0` | Q14j |

### Guard 2 — fetch-error neutrality of the idle and dwell counts (#13597)

**Property.** A `fetch-error*` tick neither adds to nor resets `qidle` or `rs_hold`.

**Assembly.** The two counter-update statements in the fence (the `qidle=0` reset and the `rs_hold` else-arm), both
fences, exercised by rows that inject fetch errors through the shared `st_read` path.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Revert the `qidle` guard | Q6i |
| 2 | Revert the `rs_hold` guard | Q6j |
| 3 | Let a fetch-error tick increment `qidle` | Q6i (expiry tick moves) |
| 4 | Apply the guard on the ship fence only | Q6i/Q6j on the merge-pr fence |

### Guard 3 — token-sweep registry drift and preflight selection

**Property.** Every registry row's suite exists and still contains the row's anchor, the anchor matches the row's
ERE, and the preflight selects exactly the suites whose scoped ERE hits an added line.

**Assembly.** The registry file is the one source both the preflight and the drift section iterate (no second list);
the drift section loops over every data row with a non-empty floor; the preflight's selection is one loop over the
same rows.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Remove the anchor literal from a sandbox copy of a registered suite | drift: anchor-not-found |
| 2 | Point a row at a missing suite path | drift + preflight `status=missing` row |
| 3 | Break a row's ERE so the anchor no longer matches | drift: anchor-vs-ere |
| 4 | Empty the registry to its header | drift floor |
| 5 | Drop `scope_ere` filtering in the preflight | preflight knowledge-base-only row selects a suite |
| 6 | Make the preflight swallow a failed `git diff` | unreadable-diff row (expects rc 2) |
| 7 | Scan only `+` lines for a `both` row | removed-`gate-or-skip` row |
| 8 | Drop `scope_exclude_ere` | SKILL.md row selects the W4 suite |
| 9 | Diff `ref..HEAD` instead of the merge-base | moved-main `--base` row |
| 10 | Match `+++ b/<path>` headers | header-token row |

### Guard 4 — ratchet lane PASS before `gh pr ready`

**Property.** Ship's ready step never proceeds unless HEAD equals `headRefOid` and the lane's last `^RATCHET_LANE
verdict=` line matches `^RATCHET_LANE verdict=PASS( |$)` with rc 0 (after at most one rerun for ABORT or a
fetch-failed PASS), or the lane script is absent. merge-pr's and drain-prs's ready sites are outside this property
(E1, #13718).

**Assembly.** Two marker-delimited blocks (launch, verdict) in ready-run-wait.md, the only path ship's ready site links
before `gh pr ready`; the suite executes the extracted blocks themselves (not copies), so the doc and the test cannot
diverge.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Match the first verdict line instead of the last | member-PASS-then-RED row |
| 2 | Require the exact line `RATCHET_LANE verdict=PASS` | trailing-fields PASS row |
| 3 | Ignore rc | PASS-with-rc-1 row |
| 4 | Run the lane before the HEAD check | HEAD-mismatch row (stub call log not empty) |
| 5 | Treat a missing verdict line as pass | no-verdict row |
| 6 | Delete the markers (harness row) | extraction FAIL, not skip |
| 7 | Resolve the lane path relative to the cwd | subdirectory row (lane not called) |
| 8 | Treat a missing rc file as pass | killed-run row |
| 9 | Accept ABORT on the second attempt | ABORT-twice row |

### Guard 5 — CI-red reduced-round eligibility

**Property.** `ci-red-reduced: eligible` is printed only when every A1-A7 predicate holds; any failure prints the first
failing reason, and any git failure prints `ineligible:git-error`.

**Assembly.** One script, reasons checked in one ordered sequence against a single `REASONS` constant; the parity test
pins that constant to item 4's vocabulary, the prohibition array to the A3 list, and the regex copy to
`fix-round-seats.sh`.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Skip the added-words check | 77ac470c4e and 5f073f2417 twins |
| 2 | Skip the `(P[1-3])` subject check | f914b39541 and c45b5c187f twins |
| 3 | Drop one prohibition word from the array | prohibition-word row + parity pin |
| 4 | Drift the `SENSITIVE_PATH_RE` copy by one byte | parity pin |
| 5 | Skip uncovered-commit | uncovered-commit row |
| 6 | Map a git failure to eligible | git-error row |
| 7 | Walk PANEL..V without `--first-parent` | sync-merge row (false `uncovered-commit`) |
| 8 | Skip `panel-invalid` | non-ancestor PANEL row |
| 9 | Count the `+++ b/…` header as an added word | eligible control row turns ineligible |

### Guard 6 — Review-Evidence format self-check

**Property.** A posted comment is re-posted only when its first line fails the format-only parse; an honest refusal
(degraded, P1/P2, unreviewed commits) is reported, never re-posted.

**Assembly.** One marker-delimited parse fence in `review-evidence-comment.md` `## The comment`, after the single post
site; arm-check-sites.test.sh executes the extracted fence.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Accept two `coverage=` fields | two-coverage row |
| 2 | Accept a short sha | short-sha row |
| 3 | Skip the head-equals-reviewed-head check | wrong-head row |
| 4 | Fail the parse on a degraded comment | degraded-honest row |
| 5 | Parse the latest comment instead of the posted id | latest-not-posted row (re-posts) |

### Guard 7 — `--mode reduced` is fix-round only

**Property.** `emit-review-trailer.sh --mode reduced` exits 2 without `--fix-round`, never writes
`Reviewed-Coverage:`, and is never rewritten to `full` by derive-mode.

**Assembly.** The single `--mode` validation site and the derive-mode block in `emit-review-trailer.sh`.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Accept `reduced` without `--fix-round` | no-fix-round row |
| 2 | Let derive-mode run for `reduced` | N/N-seats row expects `reduced` |
| 3 | Emit `Reviewed-Coverage: reduced` | coverage-absent row |

### Guard 8 — `proposal-queue.sh apply` transitions

**Property.** Only `approved` -> `applied` is allowed, with an audit event carrying the PR.

**Assembly.** The single status-transition function the `apply` verb calls.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Allow apply from `pending-operator` | refusal row |
| 2 | Skip the audit event | audit row |
| 3 | Accept a missing `--pr` | usage row |
| 4 | Inherit `decide`'s headless refusal | HEADLESS_MODE=true approved row |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "phase7-poll-exit-on-disarm.md: the Phase 7 poll records on its first tick whether auto-merge was armed; on a merge-queue base, a later disarmed+BEHIND tick emits `[ship.phase7.disarmed]` and exits without auto-sync. Ship's red-check guidance makes \"stop the Phase 7 Monitor, then disarm\" one ordered step. Fixture: queue repo armed+BEHIND then disarmed+BEHIND exits with the tag, no git merge/push; a non-queue repo keeps today's auto-sync." | Phase 1 (mechanism per D2/D2b) | mapped |
| 2 | "ready-guards-cheap-first-and-rely-on-ci-reply.md, PARTS 2 AND 3 ONLY ... (2) a reply template for an operator who asks mid-guard about relying on CI ..." | Phase 4 | mapped |
| 3 | "(3) add ship-battery-owed.test.sh to the pre-ready guard list or have the token-sweep preflight (item 5) select it." | Phase 3 step 4 (preflight selects, D6) | mapped |
| 4 | "ci-red-minimal-fix-reduced-panel.md, implemented with the CTO amendments A1-A7 exactly as ruled in issue comment 7493468762" | Phase 6 | mapped |
| 5 | "closed-set-token-sweep-preflight.md: new plugins/soleur/scripts/token-sweep-preflight.sh plus a (token regex, suite) registry ... a drift test asserts each registered suite still contains its regex." | Phase 3 | mapped |
| 6 | "p1. Ship: right before `gh pr ready`, after HEAD equals headRefOid, run scripts/pre-push-ratchet-lane.sh on every path; require RATCHET_LANE verdict=PASS" | Phase 5 | mapped |
| 7 | "p2. Ship Phase 7 step 4a: on a red required check, wait via Monitor (max 25 min) until no required check is pending, then make one batched fix push" | Phase 2 | mapped |
| 8 | "p3(b) only: review fix rounds run the Arm check block on the posted Review-Evidence comment immediately after posting and re-post from the template on refusal." | Phase 7 (scope and re-post condition per D11/D14a) | mapped |
| 9 | "(p3(a), slim fix-round load, belongs to open issue #13439: add evidence there only, no code.)" | Premise Validation (evidence comment already on #13439; precondition P1 below) | mapped |
| 10 | "move content to references/ as the existing pattern does rather than raising the ceiling" | Phase 0 (D3) | mapped |
| 11 | "Open issue #13597 covers adjacent Phase 7 poll gaps; fold it in only if the CTO rules it fits this PR." | Phase 1 (D1) | mapped |
| 12 | "After merge, mark each implemented proposal applied through proposal-queue.sh." | Phase 8 + Post-merge | mapped |
| 13 | "(Proposal 2 of this set, the transient fetch-error retry, already landed; do not redo it.)" | Non-Goals; D13 marks it applied | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Fence exit, Q14/Q14b/Q14d rows, step-4 ordered stop | ask 1 | asked |
| `aseen` latch from existing reads, Q14c, Q14e residual row, unreadable-exits rule, queue-mode.md prose | — | inferred — justification: CTO D2/D2b; the raw read is null on a queued PR (#11789), so the proposal's literal first-tick read would false-exit; the residual row asserts the known limit |
| Required-set paragraph move | ask 10 | asked |
| Q6i/Q6j and the two counter guards | ask 11 | asked (D1) |
| ci-run-diagnosis.md section + step-4 pointer | ask 7 | asked |
| Rely-on-CI reply block | ask 2 | asked |
| Registry, preflight, drift suite, ready-guard step, verification-seat prose | asks 3, 5 | asked |
| Eligibility script, item 4 prose, parity pins, test suite | ask 4 | asked |
| `emit-review-trailer.sh --mode reduced`, `fix-round=reduced` field | — | inferred — justification: A6 requires the round be attested "as reduced, never as full" and the trailer grammar has no such mode (D15) |
| ADR-267 amendment | — | inferred — justification: ADR-267 states the escalation rule P4 carves an exception from; an ADR that omits it misdescribes the system |
| Ratchet-lane fence + suite + Phase 4 bullet rewrite | ask 6 | asked |
| Evidence self-check + test section | ask 8 | asked |
| `proposal-queue.sh apply` + tests | ask 12 | asked (verb ruled D12: no applied status exists today) |
| Marking Set A proposal 2 applied | — | inferred — justification: CTO D13; it shipped in #13578 and leaving it `approved` makes the queue misreport |
| Suite registration rows | — | inferred — justification: the orphan-suite lint and the CI selector fail a suite that is not registered |
| Disarm-check placement, MERGED/CLOSED skip, `ASEEN0`, DIRTY pin, outage line, rows Q14h-Q14l | ask 1 | asked (mechanism hardening ruled F1-F5) |
| Terminal-line routing and exit-4 handling of the batched wait | ask 7 | asked (F6) |
| Detached lane launch, rerun rules, headRefOid retry, top-level lane path | ask 6 ("on every path") | asked (E4, F7) |
| Tracking issue #13718 (merge-pr and drain-prs ready sites) | — | inferred — justification: E1 narrowed the property to ship, and wg-when-deferring-a-capability requires an issue for the deferred sites |
| Registry `dir` and `scope_exclude_ere` columns, merge-base diff | ask 5 | asked (F8) |
| `panel-invalid`, first-parent walk | ask 4 | asked (F9) |
| Self-check reads the posted comment by id | ask 8 | asked (F10) |
| `apply` runs headless; git-common-dir queue path | ask 12 | asked (E3, F11) |

### Split Assessment

- Subsystems touched: 5 — `plugins/soleur/scripts`, `plugins/soleur/skills` (ship, merge-pr, review,
  session-retrospective-compound), `plugins/soleur/test`, `scripts/`, `knowledge-base/engineering`
- Planned files: 24 (18 edits, of which three are registration files; 6 creates) | Estimated changed lines: ~1600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines — subsystem and line thresholds
  exceeded (24 files is under the file threshold)
- Recommendation: single PR — the operator asked for "ONE follow-up PR"; the CTO's split flag (D14) is recorded, and
  Phase 6 (P4) lands as its own commit group so a revert can target it.

## Acceptance Criteria

Run every command from the worktree root with a Bash timeout, output to a `/var/tmp` file, then read the file. A
`grep -c` result is read as the printed count, never as an exit code.

### Preconditions (true before this PR; checked, not produced, by it)

- P1 `gh issue view 13439 --json comments --jq '[.comments[].body | select(test("pr13586-p3"))] | length'` prints
  >= 1 (p3(a) evidence already posted; this diff carries no code for it).
- P2 `gh issue view 13718 --json state --jq .state` prints `OPEN` (the E1 tracking issue).

### Pre-merge

- [ ] AC1 `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` exits 0 and its output names every row below on
  BOTH fences: Q14, Q14b, Q14c, Q14d, Q14e, Q14f, Q14g, Q14h, Q14i, Q14j, Q14k, Q14l, Q6i, Q6j. Q4 and Q6h are
  unchanged: `git diff origin/main...HEAD -- plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh | grep -cE '^[-+].*"Q(4|6h)-'`
  prints 0. `grep -n '^MIN_VERDICTS=' plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` shows a value above 3257.
- [ ] AC2 `grep -c 'ship.phase7.disarmed' plugins/soleur/skills/ship/SKILL.md` prints >= 1 and the same count on
  `plugins/soleur/skills/merge-pr/SKILL.md` prints >= 1; `grep -c 'ASEEN0' plugins/soleur/skills/ship/references/queue-mode.md`
  prints >= 1 and that file contains the E2 sentence "report the tag in chat and do not re-arm, sync or re-invoke the poll".
- [ ] AC3 `grep -c 'stop the Phase 7 Monitor' plugins/soleur/skills/ship/SKILL.md` prints >= 1, and the fixture's
  extended `SR_DISARM` pin passes (part of AC1).
- [ ] AC4 `grep -c '^## One fix push per settled run' plugins/soleur/skills/ship/references/ci-run-diagnosis.md`
  prints 1; that section contains `CHECKS SETTLED WITH NON-PASS`, `ALL GREEN, AUTO-MERGE NOT ARMED`, `--max-polls 25`
  and `TaskStop`; `bash plugins/soleur/test/ship-prepush-secret-scan.test.sh` exits 0 (it counts four push sites).
- [ ] AC5 `bash plugins/soleur/test/token-sweep-registry.test.sh` exits 0; its 2c2e7e2d03 twin row asserts exactly two
  `TOKEN_SWEEP suite=` lines (plugin-root-anchoring and ship-battery-owed) and `TOKEN_SWEEP selected=2`; its no-token
  docs row asserts `TOKEN_SWEEP selected=0`; the Guard 3 sandbox mutation table (10 rows, every row red, control
  green) is pasted in the PR body.
- [ ] AC6 `bash plugins/soleur/scripts/token-sweep-preflight.sh --help > /var/tmp/tsp-help.txt; grep -c TOKEN_SWEEP
  /var/tmp/tsp-help.txt` prints >= 1; `bash plugins/soleur/scripts/token-sweep-preflight.sh; echo rc=$?` prints
  `rc=2` (neither `--base` nor `--commit`).
- [ ] AC7 In `plugins/soleur/skills/ship/references/ready-run-wait.md`: `grep -c 'finish the cheap guards (recommended)'`
  prints >= 1, `grep -c 'stop all'` prints >= 1, `grep -c 'ready-ratchet-lane-launch:start'` prints 1,
  `grep -c 'ready-ratchet-lane-verdict:start'` prints 1, `grep -c 'token-sweep-preflight.sh'` prints >= 1; in
  `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`: `grep -c 'token-sweep:'` prints >= 1,
  `grep -c 'CLAUDE_PLUGIN_ROOT'` prints 0 and `grep -c 'gate-or-skip'` prints 0.
- [ ] AC8 `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` exits 0 with every Phase 5 row named in its
  output (17 rows), including the subdirectory, killed-run, ABORT-twice, fetch-failed-twice and HEAD-mismatch rows.
- [ ] AC9 `bash plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh` exits 0: one eligible row; one RED
  row per reason (13 D4 reasons plus `panel-invalid` x2); the sync-merge row; the four replay twins with
  77ac470c4e/5f073f2417 -> `added-words` and f914b39541/c45b5c187f -> `closes-finding`. The real-SHA verdicts (or
  their counted SKIP) are in the PR body.
- [ ] AC10 `bun test plugins/soleur/test/review-tier-parity.test.ts` (from the repo root) passes with the five D5 pins; `bash plugins/soleur/skills/review/test/emit-review-trailer.test.sh` exits 0 with
  the `--mode reduced` rows.
- [ ] AC11 `git diff -U0 origin/main...HEAD -- plugins/soleur/skills/review/references/review-evidence-comment.md |
  grep -E '^-' | grep -vE '^--- (a/|/dev/null)'` prints nothing (additions only);
  `grep -c 'CLAUDE_PLUGIN_ROOT' plugins/soleur/skills/review/references/review-evidence-comment.md` prints 0;
  `bash plugins/soleur/test/arm-check-sites.test.sh` exits 0 including the self-check section.
- [ ] AC12 `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` exits 0 including
  the apply and headless rows.
- [ ] AC13 `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` exits 0;
  `wc -c < plugins/soleur/skills/ship/SKILL.md` prints <= 273905 on the readied head;
  `git diff --quiet origin/main...HEAD -- plugins/soleur/test/skill-body-budget.json` exits 0.
- [ ] AC14 `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/guard-vacuity-floor.test.sh`,
  `bash plugins/soleur/test/changed-path-readers.test.sh`, `bash plugins/soleur/test/ci-head-verdict.test.sh` and
  `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts` each exit 0.
- [ ] AC15 `bash plugins/soleur/test/ship-battery-owed.test.sh` exits 0 (T19h: no new caller in its scope);
  `git grep -lE 'gate-or-skip|--token-only' origin/main -- plugins/soleur/skills plugins/soleur/scripts .github/workflows | sed 's/^[^:]*://' | sort`
  and the same command with `HEAD` in place of `origin/main` print identical lists (the `sed` strips the
  `<tree>:` prefix git grep adds).
- [ ] AC16 `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0.
- [ ] AC17 `gh pr view 13707 --json body --jq .body | grep -c 'Closes #13597'` prints >= 1 before ready.

### Post-merge (agent)

- [ ] AC18 For each proposal in the Post-merge phase, `proposal-queue.sh list --status applied --queue-dir <dir>`
  lists its id; any proposal not in `approved` beforehand is named in the session summary instead.

## Test Scenarios

- Phase 7 poll: armed->disarmed BEHIND exits (confirm says disarmed / unreadable / both reads failing); a dequeued
  confirm stops on the dequeue line; a MERGED/CLOSED confirm skips the tick; `ASEEN0` seeds the latch; never-armed,
  no-queue, post-expiry and DIRTY-derived paths sync as today; queued-at-start residual syncs; raw-read flap (Q6h)
  still syncs; fetch errors leave `qidle` and `rs_hold` untouched; no existing multi-element GQL row shifts.
- Batched CI fix: routing by terminal line is prose (ci-run-diagnosis.md), checked by AC4's anchors.
- Preflight: 2c2e7e2d03 twin selects two suites; knowledge-base-only, header-only, SKILL.md-only and binary hunks
  select nothing; a removed `gate-or-skip` selects T19h; moved-main base; absent registry, missing suite, bad ref,
  no base.
- Registry drift: each row's suite/anchor/ERE; empty registry; sandbox mutants.
- Ratchet-lane fence: PASS forms, every non-PASS verdict, no verdict, member lines, rc mismatch, ABORT rerun,
  fetch-failed rerun, killed run, HEAD mismatch and retry, unreadable headRefOid, subdirectory, lane absent, under a
  pre-commit-only hooksPath.
- Eligibility: one row per reason, `panel-invalid`, sync merge, eligible control, replays, usage and git-error.
- Trailer: `--mode reduced` with and without `--fix-round`, N/N seats.
- Evidence self-check: valid, degraded honest, reduced, malformed forms, wrong head, empty first read, latest not the
  posted comment.
- Queue: apply transitions, refusals, headless.

## Dependencies & Risks

- ship/SKILL.md budget: Phase 0 frees about 1.1 kB; fence and pointer additions are estimated at 800-1000 bytes. If
  Phase 9 shows < 50 bytes left, move the admin-hatch paragraph (about 1.1 kB) to a reference after grepping its pins;
  never raise the ceiling in this PR.
- The fixture is large and slow; run it with a Bash timeout and bounded output to a `/var/tmp` file.
- Real replay SHAs may be absent in a shallow CI checkout: each replay has a synthesized twin that always runs.
- The preflight's own registry seeds must survive their drift checks; a dropped seed is named in the PR body.
- Dogfood: this PR adds `${CLAUDE_PLUGIN_ROOT}/` text to Read-surface references, so the preflight on this PR is
  expected to select plugin-root-anchoring only; it must NOT select ship-battery-owed, because no file in T19h's scope
  gains `gate-or-skip` or `--token-only` (AC15).
- The ratchet lane can run up to 1800 s: it runs detached and is waited on by a Monitor, never a foreground call.
- Two existing doc extractors (R11, W16t) take the first matching block in ready-run-wait.md: the new blocks avoid
  their start patterns, and `ci-head-verdict.test.sh` runs in Phase 9.
- #13673 and #13597's neighbours: whichever PR touching the fence lands second re-runs the poll fixture after rebase.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6. This plan's threshold is `none` with a reason.
- `MOCK_GQL_SEQ` is consumed per GraphQL call, not per tick: any new `--queue-state` call in the fence shifts every
  multi-element sequence row on both fences. D2b avoids a tick-1 call; the confirming read runs only on the disarm
  branch. Re-check the eight multi-element rows if the branch condition changes.
- The ratchet lane's real PASS line carries trailing fields; anchor on `^RATCHET_LANE verdict=PASS( |$)`, never an
  exact line, and take the LAST `verdict=` line (member lines start `RATCHET_LANE member=`).
- `risk-tier-and-fix-rounds.md` is not a Read-surface doc: one `${CLAUDE_PLUGIN_ROOT}/` token there reds W4a/W4b, and a
  `gate-or-skip` mention adds a caller to T19h's closed `WANT_CALLERS19` (the two CI reds of 2c2e7e2d03).
- The moved Required-set paragraph links to `ready-run-wait.md` itself; rewrite that link to "the section … below" or
  it becomes a self-link.
- `ready-run-wait.md` is read by first-match extractors (R11: first column-0 `bash` block starting `OUT=$(mktemp)`;
  W16t: first indented fence containing `git diff --quiet origin/main...HEAD`): a new block placed above theirs must
  not match either pattern.
- `pre-push-ratchet-lane.sh` has an 1800 s default budget; a foreground Bash call dies at 600 s and leaves no verdict
  line. Launch detached; wait with a Monitor.
- `monitor-pr-checks.sh` exit 1 and exit 0 each cover several unrelated states; route on the terminal line.
- `review-evidence-comment.md` holds the only copy of the Arm check and is the only file A2b allows to echo the
  refusal literal: reference the first statement, never copy it.
- In the poll, read `gh` and `--queue-state` stdout only (`2>/dev/null`), never `2>&1`: a stderr hint once switched off
  every open arm of the merge poll.
- The moved Required-set paragraph's relative link must be rebased (`../../../scripts/...`) or the link breaks.
