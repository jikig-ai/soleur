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

## Enhancement Summary

**Deepened on:** 2026-12-08 (headless, after plan review and CTO rulings R1-R11)
**Sections enhanced:** Research Insights (Premise Validation), Phase 0, Phase 1, Phase 2, Phase 4, Phase 6, Phase 8,
Sharp Edges
**Research agents used:** repo-research-analyst x2 (implementation realism: Phase 7 poll fence; lane, preflight,
review and queue scripts), git-history-analyzer (citation, SHA, label and negative-claim verification). Mechanical
gates 4.6-4.13 run inline: User-Brand Impact, Observability, PAT sweep (no hit), UI wireframe (not a UI plan),
encryption posture (no store), Guard Contract lint (8 guards, rc 0), Scope Check structure, task design (no new
autonomous task); one truncated rule-id citation fixed.

### Key Improvements
1. Phase 1 names the fixture plumbing the new rows need and that does not exist today: `MOCK_ARMED_FALSE_AT` for the
   raw disarmed read, new `merged`/`closed` GQL modes, a recording `sleep` shadow, a per-row block helper that
   substitutes `<armed-by-this-run>`, and a Q-row fetch-error knob.
2. Phase 6 states that `--mode reduced` needs both a new accepted value and an explicit derive-block exemption, and
   that the eligibility script holds the FIFTH `SENSITIVE_PATH_RE` copy (four exist today).
3. Phase 8 states `apply` and the `applied` status are new and that `decide`'s headless refusal stays.
4. Citations corrected: the replay SHAs are pre-squash commits (not on origin/main), #13441 dropped from the
   anchoring claim, the push-site count qualified, and ship/SKILL.md headroom re-measured at 11 bytes on current
   origin/main.

### New Considerations Discovered
- origin/main moved since the branch base: ship/SKILL.md is now 273944 of 273955. Rebase before Phase 0 and treat the
  Required-set move as a precondition for every Phase 1 byte.
- The dequeued line copied verbatim prints `$qs`; the confirming read stores into `$q`.
- `SR_DISARM` pins the sentence start "Before 4a edits any file", so the step-4 wording and the pin change together.
- `pre-push-ratchet-lane.sh` must run inside a git worktree, needs no argument and reads no stdin, so the detached
  `bash "$LANE"` launch form is sufficient.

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
- **#13597** is OPEN; the deferral reason was ship/SKILL.md byte headroom (CTO R3 on #13578).
- **#13439** OPEN, **#13578/#13657/#13586/#13111** MERGED (as the proposals state). Collision pre-check:
  #13597 and #13439 have no open PR; #13707 is this PR (self-hit).
- **CTO ruling comment 7493468762** (A1-A7) read in full; the replay objects it names exist locally but are pre-squash branch commits, NOT ancestors of origin/main
  (their content landed through the #13657 squash 73590392b4 and the #13111 squash 73904a4b4d), so a CI checkout may
  lack them and each replay has a counted SKIP plus a synthesized twin: 77ac470c4e (`M` one `.md`, `(CI red)`
  subject; it adds words and also strips markdown link syntax), 5f073f2417 (`M` one `.md`, adds words; exact counts
  are re-measured at implementation with the script's own word-diff), #13111's third fix is
  `f914b39541` (two `scripts/*.tsv` plus `tests/scripts/test-bastion-host-replace-workflow.sh`, 524 added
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
6. P5: a diff's added and removed lines are mapped to the closed-set sweep suites that read them, and those suites run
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
- A new `coverage=reduced` value in the Review-Evidence grammar -> property 5 -> the `Reviewed-Fix-Round: reduced`
  trailer attests the round and the comment's `seats=` lists what ran; the Arm check text and every arm site stay
  untouched (ruled D15, field cut by R7).
- Running the Arm check at post time (the proposal's literal p3(b) mechanism) -> property 9 -> a format-only parse of
  the comment read by id; the trailer head is unpushed at post time, so the Arm check would refuse honest posts (R1).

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
  what: "stdout markers read by the agent: [ship.phase7.disarmed] (Phase 7 poll, streamed by the Monitor tool), RATCHET_LANE verdict=<v> (pre-ready step), ci-red-reduced: eligible|ineligible:<reason> (eligibility script), TOKEN_SWEEP suite=<path> lines (preflight), the evidence self-check's format-failure report"
  cadence: "per poll tick (Phase 7, one tick per 60 s); per invocation for the scripts and the pre-ready step"
  alert_target: "the agent session running soleur:ship / soleur:merge-pr / soleur:review (Monitor notification per stdout line)"
  configured_in: "plugins/soleur/skills/ship/SKILL.md phase-7-poll-block (and the merge-pr mirror), plugins/soleur/scripts/token-sweep-preflight.sh, plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh, plugins/soleur/skills/ship/references/ready-run-wait.md"
error_reporting:
  destination: "stdout marker lines plus process exit codes on the operator's own CLI (plugin code; observability layer 7: no Sentry on a customer's self-hosted CLI)"
  fail_loud: "poll exits on [ship.phase7.disarmed]; the pre-ready step prints its refusal reason and does not run gh pr ready; the eligibility script prints ineligible:<reason> (rc 1) or a usage line (rc 2); the preflight exits 2 on an unreadable diff or registry instead of printing an empty suite list"
failure_modes:
  - mode: "agent disarms for a red-check fix while the Phase 7 poll still runs on a merge-queue base"
    detection: "[ship.phase7.disarmed] line, the poll's last line; no auto-sync line"
    alert_route: "agent follows the red-check fix steps (Monitor already stopped)"
  - mode: "ratchet lane did not run (pre-commit-only hooksPath) or did not pass"
    detection: "pre-ready step prints a refusal naming the lane's last verdict line, its state-file reason, or its absence; gh pr ready is not run"
    alert_route: "agent re-runs the guard (ABORT, head mismatch), fixes the red member on the branch, or follows red-on-main-quarantine.md when main is red on that suite"
  - mode: "a late CI-red fix claims the reduced round without qualifying"
    detection: "ci-red-reduced: ineligible:<reason> from the eligibility script"
    alert_route: "agent runs the full class panel (risk-tier-and-fix-rounds.md item 4)"
  - mode: "a diff adds a token a closed-set sweep reads"
    detection: "token-sweep-preflight.sh prints the suite; the verification seat and the ready guards run it"
    alert_route: "agent runs the printed suite before review closes and before ready"
  - mode: "a posted Review-Evidence comment does not parse"
    detection: "the post-time format-only parse (read by comment id) fails"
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
(D1-D15 plus D2a, D2b, D2c-1, D2c-2, D14a, E1-E4, F1-F11, the plan-review rulings R1-R11 and two taste rows;
`technical-ruling-gate.sh --branch`: `[PASS] … 48 rows examined`). Summary:

- **D1:** #13597 is folded in on both fences (fetch-error ticks neither add to nor reset `qidle` or `rs_hold`).
- **D2/D2b:** the disarm exit uses an `aseen` latch set only from existing reads and a fresh gated `--queue-state`
  confirming read; an unreadable confirming read exits too (no push). D2c: a `dequeued` confirming answer stops on the existing
  dequeue line (the read consumed the marker), and the raw read keeps today's `qwait_expired == 0` guard. F1-F5/R8: the
  confirming read runs before the `if`-chain and a `dq=skip` arm sits first after the qwait branch; a MERGED/CLOSED
  confirm skips the sync for that tick (still sleeps); a substituted `ASEEN0` placeholder seeds the latch when this run
  armed; one disarmed arm prints `raw=$amr queue-state=${q:-unreadable}`, and queue-mode.md handles the outage form. Q6h stays unchanged. **Non-goal (D2a):** the
  `pre-merge-rebase.sh` sync of a disarmed BEHIND PR during the agent's own fix push; it rides a push that restarts CI.
- **D3:** the Required-set read paragraph moves to `ready-run-wait.md`, freeing about 1.1 kB.
- **D4/D5/D15/R6/R7:** P4 is a sibling script (`--head <F>` only; it anchors on the latest `Reviewed-Coverage: full`
  first-parent commit, else `no-full-panel`) with 15 `REASONS` tokens, five parity pins, and attestation via
  `--mode reduced` (fix-round only); no new comment field (R7); the Arm check text does not change.
  **Deviation from A6, ruled:** the trailer carries `local-pass=<F^{tree}>` rather than a commit sha, because a
  commit cannot name its own sha.
- **D6/D7/D8/R3/R4:** one repo-level registry (`scripts/token-sweep-registry.tsv`, columns
  `id ere scope_ere suite anchor runner`, added and removed lines scanned for every row), a plugin preflight
  (`--base` or `--commit`) that reads it, a drift suite; ship-battery-owed.test.sh runs when the preflight selects it; the ship ready guard runs every selected
  suite (binding), the review verification seat runs them before deferring a P3 (prose).
- **D9/R2:** B-p2 reuses `monitor-pr-checks.sh --interval 60 --max-polls 25` and routes on its terminal line, not its
  exit code: `CHECKS SETTLED WITH NON-PASS` -> one batched push; any other line -> no push, follow its recovery.
- **D10/E1/E4/F7/R5/R9/R10:** B-p1 is a fence at the end of ship's ready guards; PASS is
  `^RATCHET_LANE verdict=PASS( |$)` plus rc 0; the lane runs detached on one path, writing a state file, and is waited
  on by a Monitor; no automatic reruns (ABORT and head mismatch refuse; a fetch-failed PASS is accepted as
  `stale-base`); a RED that main also shows routes to `red-on-main-quarantine.md`; ADR-242 is amended (the lane gates
  ship's ready, never merge); merge-pr's and drain-prs's ready sites are residuals tracked in #13718.
- **D11/D14a/F10/R1:** every Review-Evidence post is self-checked by a format-only parse of the comment read by the id
  the post returned; re-post once only on a format failure. The Arm check is not run at post time (the trailer head
  is not pushed yet; R1 records this as a technical correction of the proposal's literal mechanism).
- **R11:** the rely-on-CI reply is its own reference, `ship/references/rely-on-ci-reply.md`.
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
   ship/SKILL.md (273784 of 273955 at the branch base; current origin/main is 273944, 11 bytes of
   headroom, so rebase first and re-measure; Phase 0 must free the bytes before any Phase 1 addition).
2. Move the paragraph starting `**Required-set read (#11544).**` (ship/SKILL.md, Phase 7, after the DIRTY bullets)
   verbatim into a new `## Required-set read in the Phase 7 poll (#11544)` section of `ready-run-wait.md`; rebase its
   relative link from `../../scripts/required-set-report.sh` to `../../../scripts/required-set-report.sh` (the doc is
   one level deeper), and rewrite its link to `ready-run-wait.md` ("A green verdict that never enqueues") as
   'the section "A green verdict that never enqueues" below' (it would otherwise link to its own file). Leave a pointer
   of 160 bytes or fewer in SKILL.md.
3. Grep plugins, apps, scripts and .claude for three distinctive phrases of the moved paragraph; re-pin any hit
   explicitly (CTO found none). Re-measure: expected headroom about 1250 bytes before Phase 1.

### Phase 1 — P1 disarm exit + #13597 (D1, D2, D2b, D2c, F1-F4, R8), both fences

1. Fixture rows first (`ship-phase-7-poll-fixtures.test.sh`, `q_both` so each runs ship and merge-pr):
   - `Q14-armed-then-disarmed-behind-exits-no-push`: queue rule, armed pending BEHIND (qwait ticks latch `aseen`),
     then a raw disarmed read on a later BEHIND tick with the confirming `--queue-state` read answering
     `not_queued OPEN disarmed` (the GQL mock's `dequeued` mode: `autoMergeRequest` null, no seen-queued marker) ->
     exactly one `[ship.phase7.disarmed]` line, the poll exits, the stub records no `git merge` and no `git push`, and
     no "auto-sync attempt" line is printed.
   - `Q14b-unreadable-confirm-exits-no-push`: same, confirming read `fail` -> `[ship.phase7.disarmed] raw=false
     queue-state=unreadable`, no push. `Q14b-errexit`: the same row with the host shell under `set -e` (the confirming
     read uses `|| true`, so a failed read still reaches the marker line).
   - `Q14c-never-armed-syncs-as-today`: `MOCK_ARMED=false` and every queue read answering `not_queued OPEN disarmed`
     (never ` armed `, so `aseen` stays 0) -> today's sync, no disarmed line. `Q4d-queue-unarmed-dequeued-syncs`: Q4's
     shape with `MOCK_GQL_SEQ=dequeued`, kills the "no `aseen`" mutation.
   - `Q14d-no-queue-armed-then-disarmed-syncs`: no merge-queue rule, `ASEEN0` substituted to `1`, armed then disarmed
     BEHIND -> today's auto-sync (the capture guard's `QUEUE_RULE == 1` keeps `amr` empty).
   - `Q14f-confirm-reads-dequeued-no-push` (D2c-1): latched, then the confirming read prints `dequeued OPEN armed …`
     (seen-queued marker present) -> the existing `[ship.phase7.dequeued]` line, no merge, no push, poll ends.
   - `Q14g-expired-then-behind-syncs-no-extra-queue-read` (D2c-2): queue wait expires, then BEHIND ticks -> the
     `queue_wait_expired` fallback sync; `--queue-state` call count and `MOCK_GQL_SEQ` consumption identical to Q6.
   - `Q14h-confirm-reads-merged-or-closed-skips-tick` (F2): one row looping over `MERGED` and `CLOSED` confirming
     answers -> no sync and no disarmed line that tick, the tick still sleeps (the mocked `sleep` is called) and the
     next tick's state read ends the poll through the normal MERGED/CLOSED path.
   - `Q14j-aseen0-seeds-latch` (F3): the fence's `ASEEN0` placeholder substituted to `1`, armed on ticks 1-4 with no
     qwait or `$qs` tick, disarmed, then BEHIND -> `[ship.phase7.disarmed]`, no push. `Q14j-unset`: the placeholder
     substituted to `0` -> syncs (the residual, asserted).
   - `Q6i-fetch-error-does-not-reset-queue-idle` (#13597 i): armed BEHIND with one fetch-error tick inside the queue
     wait -> expiry lands exactly one tick after Q6's (the error tick neither counts nor resets), never back at the
     start of a fresh grace window.
   - `Q6j-fetch-error-does-not-reset-rs-dwell` (#13597 ii): one fetch-error tick inside the 10-tick BLOCKED dwell ->
     the required-set read runs at tick 15 (one tick after the error-free tick 14), never later.
   - Fixture plumbing the rows need (none exists today): the raw disarmed read is served by `MOCK_ARMED_FALSE_AT=<tick>`
     (not GQL); add `merged` and `closed` GQL modes (every current mode hard-codes `"state":"OPEN"`); replace the
     no-op `sleep() { return 0; }` shadow with one that appends the tick to a call log; add a per-row block helper that
     copies the extracted fence and `sed`-substitutes `<armed-by-this-run>` (today only `<number>` is substituted and
     `q_both` hard-wires `BLOCK_FILE`); add a Q-row fetch-error knob to the QGH `pr view` arm (`MOCK_PV_FAIL_TICKS`
     exists only in the H_WRAP layer).
   - Each new row's `MOCK_GQL_SEQ` carries one entry per GraphQL call (the every-5th `$qs` read and the confirming
     read can fall on the same tick).
   - Append the new row names to `WANTQ` in run order; raise `MIN_VERDICTS` once, in Phase 9, to the measured count
     (never lower). Add `[ship.phase7.disarmed]`, `aseen=1`, the `ASEEN0=` placeholder line and the confirming-read
     form to both parity token lists.
   - Q4 and Q6h stay unchanged and green (Q6h's confirming read gets the default `not_queued` -> ` armed `), and no
     existing multi-element `MOCK_GQL_SEQ` row (eight of them) changes its consumption.
2. Fence edits (ship `phase-7-poll-block`, then the identical merge-pr §5.2 mirror):
   - A substituted line next to `PR="<number>"`: `ASEEN0="<armed-by-this-run>"; [[ "$ASEEN0" =~ ^[01]$ ]] ||
     ASEEN0=0` (F3; shell state does not survive into the Monitor's fresh shell, so an `export` would never arrive).
     The agent substitutes `1` only when this run armed auto-merge. The fixture substitutes it like `<number>`.
   - `aseen=$ASEEN0` at loop entry; `aseen=1` inside the `qwait=1` branch and inside the every-5th-tick `$qs` block
     when `$qs` is `queued*` or contains ` armed `.
   - Capture the raw read (D2c-2): each tick `amr=""`, then `(( real_behind == 1 && QUEUE_RULE == 1 &&
     qwait_expired == 0 )) && amr=$(gh pr view "$PR" --json autoMergeRequest --jq '.autoMergeRequest != null'
     2>/dev/null || echo ERR)`; the qwait test reads `[[ "$amr" == true ]]` (same guard, same call count as today).
     Today the read is inline in the qwait test with `|| true`; `|| echo ERR` is deliberate: once `aseen=1`, a `gh`
     error reaches the confirming read, which alone decides (armed/queued -> today's path).
   - Confirming read, BEFORE the qwait/sync `if`-chain (bash cannot leave an `elif` and run a later one):
     `dq=""; if (( aseen == 1 )) && [[ -n "$amr" && "$amr" != true ]]; then q="$(bash "$SYNC_SNAP" "$PR" --queue-state
     2>/dev/null || true)"; case "$q" in *" MERGED "*|*" CLOSED "*) dq=skip ;; queued*|"not_queued "*" armed "*) ;;
     dequeued*) <the existing [ship.phase7.dequeued] line, printing `$q` (the confirming read) instead of `$qs`>; break ;; *) echo "… [ship.phase7.disarmed] raw=$amr
     queue-state=${q:-unreadable} …"; break ;; esac; fi` (MERGED/CLOSED tested first; stdout only, never `2>&1`).
     The disarm condition carries only `aseen`, non-empty `amr` and `amr != true`: `amr` is non-empty only when the
     capture guard (`real_behind`, `QUEUE_RULE`, `qwait_expired`) held.
   - Then, as the first arm after `if [[ "$qwait" -eq 1 ]]` (F1, ahead of the ci_cycles gate, `behind_syncs++`, the
     attempt line and every sync / no-sync arm): `elif [[ "$dq" == skip ]]; then :` — no sync this tick; the loop
     falls through to its cap check and `sleep 60` (F2: never `continue`, which would skip both).
   - A DIRTY-derived BEHIND keeps today's push (F4; the capture needs `real_behind == 1`, so `amr` stays empty).
   - #13597: `(( qwait == 1 )) || [[ "$s" == fetch-error* ]] || qidle=0`; `rs_hold` reset becomes
     `elif [[ "$s" != fetch-error* ]]; then rs_hold=0`.
3. Prose: in queue-mode.md add a "Disarmed after armed" paragraph: what the tag means; the residual (queued at poll
   start, `ASEEN0=0`, disarmed before tick 5); what to do next (E2): "If this session disarmed (a pre-fix disarm, a
   startup_failure recovery step, a dequeue recovery), continue the steps it disarmed for and re-arm only through the
   arm check. Otherwise (operator or unknown), report the tag in chat and do not re-arm, sync or re-invoke the poll.";
   and for `raw=ERR queue-state=unreadable` (F5, R8): nothing is known to be disarmed, re-invoke the poll once and
   start no red-check steps; a second identical exit is reported to the operator. In ship/SKILL.md qualify "Every
   unreadable answer falls toward today's sync" with the disarm exception (about 40 bytes); tell the agent to
   substitute `ASEEN0` (one clause next to the existing `PR` substitution instruction); reword fix step 4's disarm
   sentence: the `SR_DISARM` pin starts at "Before 4a edits any file", so reword that sentence to make "stop the Phase 7
   Monitor (TaskStop), then disarm" one ordered step and update the pin in the same edit.
   merge-pr gets a one-line pointer next to its mirror note.

### Phase 2 — B-p2 batched CI fix push (D9, R2)

1. Add a `## One fix push per settled run` section to `ci-run-diagnosis.md`: stop the Phase 7 Monitor -> disarm until
   `autoMergeRequest` reads `false` -> arm a Monitor on `bash <plugin-root>/scripts/monitor-pr-checks.sh <PR>
   --interval 60 --max-polls 25` (the file already resolves `${CLAUDE_PLUGIN_ROOT}`; keep its root-delivery notice)
   -> prepare the fix locally (commit allowed, no push) -> read the monitor's TERMINAL LINE, not its exit code (exit 1
   and exit 0 each cover several unrelated states):
   - `CHECKS SETTLED WITH NON-PASS — …` -> fix every listed red in ONE push.
   - any other terminal line -> no push; report the line and follow the recovery it names.
   After the push: the review fix round -> the arm check -> re-arm -> restart Phase 7; a later red is the next
   `fix_attempt_count`. One batched push counts as one `fix_attempt_count`. The Phase 7 poll still exits at the first
   failing required check; this wait belongs to step 4a after that exit.
2. Add a pointer of 150 bytes or fewer in ship/SKILL.md fix step 4. Add no `git push` line anywhere
   (`ship-prepush-secret-scan.test.sh` pins four non-exempt push sites besides the exempt Phase 6 push).

### Phase 3 — P5 registry, preflight, drift test (D6, D7, D8, R3, R4) and P3 part 3

1. Tests first in `plugins/soleur/test/token-sweep-registry.test.sh`, two sections:
   - `preflight`:
     - a synthesized twin of 2c2e7e2d03 (a `plugins/soleur/skills/review/references/*.md` hunk adding
       `${CLAUDE_PLUGIN_ROOT}/scripts/...` and `gate-or-skip.sh`, plus a knowledge-base hunk with the same tokens) ->
       exactly two `TOKEN_SWEEP suite=` lines naming `apps/web-platform/test/plugin-root-anchoring.test.ts` and
       `plugins/soleur/test/ship-battery-owed.test.sh`, then `TOKEN_SWEEP selected=2`; the knowledge-base hunk alone
       selects nothing (scope);
     - a docs commit with no registered token -> `TOKEN_SWEEP selected=0`;
     - a hunk that REMOVES `gate-or-skip` from a T19h-scope file, and a commit that DELETES such a file (path taken
       from the `diff --git` header, since the `+++` side reads `/dev/null`) -> both select ship-battery-owed;
     - a `+++ b/<path>` header whose path contains a token selects nothing; a binary hunk adds 0 lines;
     - registry absent (and no `origin/main` ref, and a `--base` that cannot resolve) -> `TOKEN_SWEEP registry=absent`
       + `selected=0`, rc 0 (the absent check runs right after the usage check, before any ref resolution);
     - a registered suite path missing -> `status=missing`, rc 1; an unresolvable `--base` with the registry present
       -> rc 2 with no `selected=` line; neither `--base` nor `--commit` -> rc 2;
     - a `--base` row on a branch behind a moved main proves the diff is merge-base(ref, HEAD)..HEAD (main's own new
       commits select nothing);
     - the real 2c2e7e2d03 replay (`--commit`) runs when `git cat-file -e 2c2e7e2d03` succeeds and prints a counted
       SKIP otherwise.
   - `drift`: every registry row's suite exists, `grep -F -- "$anchor" "$suite"` hits, `printf %s "$anchor" | grep -E
     -- "$ere"` matches, the ERE compiles, and `runner` is one of the two validated forms (`bash <suite>` or
     `cd apps/web-platform && ./node_modules/.bin/vitest run <path-under-apps/web-platform>`); a header-only or empty
     registry fails (floor); every failure prints the row `id` and "update the `anchor` column in
     `scripts/token-sweep-registry.tsv`"; plus sandbox mutants (Guard 3).
2. Create `scripts/token-sweep-registry.tsv` with columns `id ere scope_ere suite anchor runner` (R3: every row scans
   added AND removed lines). Seed exactly four rows:
   - `w4-plugin-root`: `\$\{CLAUDE_PLUGIN_ROOT\}/`, scope `^plugins/soleur/skills/.*\.md$` (selecting a SKILL.md
     hunk too costs one extra vitest run, accepted under R3), suite
     `apps/web-platform/test/plugin-root-anchoring.test.ts`, runner
     `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts`;
   - `t19h-gate-or-skip`: `gate-or-skip|--token-only`, scope
     `^(plugins/soleur/skills|plugins/soleur/scripts|\.github/workflows)/`, suite and runner
     `plugins/soleur/test/ship-battery-owed.test.sh`;
   - `a2b-arm-check-refused`: `ARM_CHECK refused`, suite `plugins/soleur/test/arm-check-sites.test.sh`;
   - `cpr-name-only`: `--name-only|--name-status`, suite `plugins/soleur/test/changed-path-readers.test.sh`;
   each with an anchor copied from its suite's own matcher. A seed that cannot pass the drift checks is dropped and
   named in the PR body; no other rows are added in this PR.
3. Create `plugins/soleur/scripts/token-sweep-preflight.sh (--base <ref> | --commit <sha>)`: usage check first, then
   the registry-absent check (`$(git rev-parse --show-toplevel)/scripts/token-sweep-registry.tsv`; absent ->
   `TOKEN_SWEEP registry=absent`, `TOKEN_SWEEP selected=0`, rc 0, before any ref is resolved or fetched), then
   `--base B` diffs `$(git merge-base B HEAD)..HEAD`, `--commit S` diffs `S^ S` (R4 keeps both). It reads
   `git -c core.quotePath=false diff --unified=0 --no-color --no-ext-diff --no-renames --ignore-submodules=none`
   (stdout only; a failed diff is rc 2, never an empty selection), takes each hunk's path from the `diff --git` header,
   skips `+++ ` / `--- ` header lines, keeps `+` and `-` lines per path, applies each row's `scope_ere` then `ere`, and
   prints one `TOKEN_SWEEP suite=<path> token=<id> hits=<n> run=<command>` line per selected suite (`run=` LAST: the
   command contains spaces) and `TOKEN_SWEEP selected=<n>` last. `--help` names `TOKEN_SWEEP`. The script never
   contains the literal tokens it selects on (they live in the registry, outside T19h's scope).
4. Wire it: `ready-run-wait.md` guard list gains a "closed-set token sweeps" step: `git fetch origin main` (a fetch
   failure blocks only when the registry exists), run the preflight with `--base origin/main`, then run each printed
   `run=` value as `( cd "$(git rev-parse --show-toplevel)" && bash -c "$run" )`. A preflight rc other than 0, a
   missing `TOKEN_SWEEP selected=` line, any `status=missing` line, or a red suite blocks ready; only `selected=0` with
   rc 0 means nothing to run. The new fence must not start with `OUT=$(mktemp)` and must not contain
   `git diff --quiet origin/main...HEAD` (R11 and W16t take the first matching block in this file); add one sentence at
   the top of ready-run-wait.md naming both extraction patterns. No file in T19h's scope (`plugins/soleur/skills`,
   `plugins/soleur/scripts`, `.github/workflows`) gains `gate-or-skip` or `--token-only` in this PR: ready-run-wait.md
   names the suite only by path. This step is where ship-battery-owed.test.sh runs when a diff adds or removes its
   token (P3 part 3, D6). `risk-tier-and-fix-rounds.md` item 5 (verification-seat brief) gains: run the preflight over
   the fix range (`--base <start of the fix range>`); before deferring a P3 that names a selected token, run that suite
   and report `token-sweep: <suite> <pass|fail>`. That prose uses `<plugin-root>` and relative links only: no
   `${CLAUDE_PLUGIN_ROOT}/`, no `gate-or-skip` (D5, D8).

### Phase 4 — P3 part 2: the rely-on-CI reply (R11)

Create `plugins/soleur/skills/ship/references/rely-on-ci-reply.md` (no `${CLAUDE_PLUGIN_ROOT}/` token; relative links
only) and link it with one line from the header of ready-run-wait.md's guard section. Content: when the operator asks
about relying on CI while guards run, reply visibly before stopping anything; name each guard not yet run with its
measured local cost (the anchoring pair about 20 s; each selected sweep from `scripts/suite-durations.tsv` when that
file is present); cite #13657 (anchoring suite red in CI after its local run was skipped); offer exactly two
options, "finish the cheap guards (recommended)" and "stop all"; a "stop all" answer is recorded as the
`ci-is-the-gate:` token per `affected-gate-contract.md`, never only in thinking.

### Phase 5 — B-p1 ratchet lane PASS before ship's ready (D10, E1, E4, F7, R5, R9, R10)

The lane's default budget is 1800 s (`LANE_BUDGET="${PREPUSH_LANE_BUDGET:-1800}"`), above the 600 s cap on one
foreground Bash call, so the fence is two marker-delimited blocks on ONE path (R10): a launcher, a Monitor wait, and a
verdict block.

1. Test first: `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` extracts both blocks verbatim between
   `<!-- ready-ratchet-lane-launch:start -->` / `:end` and `<!-- ready-ratchet-lane-verdict:start -->` / `:end` in
   ready-run-wait.md (a missing or empty extraction is a FAIL, never a skip), substitutes the literal `PR_NUMBER` as
   R11 does, and runs launch, a bounded wait for the state to settle, then verdict, in a scratch repo whose
   `core.hooksPath` holds only `pre-commit` (git via `git_fixture_env`), with a mock `gh` and stub lanes. Rows:
   - PASS with trailing fields (`PASS members=0 red=0 … merge=skipped:no-diff`) -> pass; bare `PASS` -> pass;
     `PASS … merge=skipped:fetch-failed` -> pass with a `stale-base` note;
   - RED, MERGE_CONFLICT, no verdict line -> refuse; member `RATCHET_LANE member=… PASS` lines then a terminal RED ->
     refuse; PASS with rc 1 -> refuse; ABORT -> refuse printing its `reason=` (no rerun, R5);
   - RED with the red member also red on main (mock `gh run list --branch main` + failed log) -> refuse naming
     `red-on-main-quarantine.md`; RED with main green on that suite -> refuse naming the branch fix (R9);
   - a killed run (state `launched`, no rc file after the lane process is gone) -> refuse "no verdict line";
   - a stale rc file from an earlier head -> ignored (the launcher clears this head's files; the verdict block checks
     the recorded head equals HEAD);
   - HEAD != headRefOid -> state `refused:push-first`, the verdict block refuses "push first, then re-run this guard",
     lane stub never called (call log empty); unreadable headRefOid -> `refused:headRefOid-unreadable`;
   - lane absent -> state `skipped-absent`, the wait ends at once, verdict passes with `RATCHET_LANE absent — skipped`;
   - run from a subdirectory with the lane present -> the lane IS called (path resolved from the top level);
   - `setsid` absent from `PATH` -> the launcher's fallback still detaches.
2. Launch block: `PR="PR_NUMBER"`; `D="$(git rev-parse --git-dir)/ratchet-ready"`; `mkdir -p "$D"`; `rm -f
   "$D"/state "$D"/out "$D"/rc`; read `headRefOid` with `gh pr view "$PR" --json headRefOid -q .headRefOid
   2>/dev/null`; empty -> write `refused:headRefOid-unreadable` to `$D/state`; differs from `git rev-parse HEAD` ->
   write `refused:push-first`; lane path `"$(git rev-parse --show-toplevel)/scripts/pre-push-ratchet-lane.sh"` absent
   -> write `skipped-absent`; else write `launched head=<sha>` and start the lane truly in the background with an
   atomic rc file: `( setsid bash -c 'bash "$1" >"$2" 2>&1; echo $? >"$3.tmp" && mv "$3.tmp" "$3"' _ "$LANE" "$D/out"
   "$D/rc" </dev/null & )`, using a `command -v setsid` fallback to `nohup` (precedent:
   `plugins/soleur/hooks/version-banner.sh`). Never `/tmp`. The block must not start with `OUT=$(mktemp)` and must not
   contain `git diff --quiet origin/main...HEAD` (R11/W16t extractors).
3. Wait with a Monitor (never a foreground Bash call) until `$D/rc` exists OR `$D/state` is not `launched*`, bounded
   at `PREPUSH_LANE_BUDGET + 120` s.
4. Verdict block: read `$D/state` first: `skipped-absent` -> pass with `RATCHET_LANE absent — skipped`; `refused:*` ->
   refuse with that reason; `launched head=<sha>` with `<sha>` != HEAD -> refuse "head moved, re-run this guard"; no rc
   file -> refuse "no verdict line (killed or reaped)". Otherwise take the LAST `^RATCHET_LANE verdict=` line; it must
   match `^RATCHET_LANE verdict=PASS( |$)` and rc must be 0, else refuse with that line (or "no verdict line") and do
   not run `gh pr ready`. ABORT refuses with its `reason=` (R5: the agent re-running the guard is the retry). A PASS with
   `merge=skipped:fetch-failed` passes with `stale-base` noted in the ready status line (the lane prints this form:
   `MERGE_STATE="skipped:fetch-failed"` feeds its PASS line). On RED (R9): for each red member, check main's latest CI
   result for that suite (`gh run list --branch main` plus the run's failed log); red on main -> follow
   `red-on-main-quarantine.md`, ready waits for the quarantine or the fix on main; otherwise fix it on the branch.
5. Rewrite ship/SKILL.md Phase 4 bullet "**Push time runs a ratchet lane (#9400):**" to say the lane must print
   `verdict=PASS` before ship's ready on every path, linking ready-run-wait.md. Add no second `gh pr ready` command in
   SKILL.md (the ready-count chain is pinned). merge-pr's and drain-prs's `gh pr ready` sites are residuals (E1),
   tracked in #13718.
6. ADR-242 amendment (R9): the lane gates ship's `gh pr ready`, never merge; the required `test` context stays the merge
   gate; a RED that comes from main routes to `red-on-main-quarantine.md`.

### Phase 6 — P4 CI-red reduced round (A1-A7, D4, D5, D15, R6, R7) — own commit group

1. Tests first: `plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh` builds scratch repos
   (`git_fixture_env`) with a `refs/remotes/origin/main` ref, a main-panel commit carrying `Reviewed-Coverage: full`,
   a full-round `review-fix-round:` commit carrying `Reviewed-Fix-Round: full` and `Reviewed-Fix-Range: a..b`, then one
   candidate commit per row: one eligible row; one RED row per reason (`no-full-panel` plus the 13 D4 reasons); a usage
   row (rc 2); a git-error row; a sync-merge row (main's commits inside the range do not trigger `uncovered-commit`,
   first-parent walk); a "second CI-red fix after a reduced round" row (-> `uncovered-commit`); a two-panels row (two
   `Reviewed-Coverage: full` commits, eligible only because the anchor is the latest); synthesized twins of
   77ac470c4e and 5f073f2417 (subject ending `(CI red)`, one `.md` with added words -> `added-words`), of f914b39541
   (`(P2)` subject, `.tsv` + test -> `closes-finding`) and c45b5c187f (`(P3)` -> `closes-finding`); real-SHA replays
   run when the objects exist and print a counted SKIP otherwise; the real verdicts go in the PR body.
2. Create `plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh --head <F>`, with `V := F^1` (the caller
   passes neither V nor a panel, R6). Order: usage (rc 2); `no-full-panel` (no first-parent commit in
   `merge-base(origin/main, F)..F` whose trailer matches `^Reviewed-Coverage: full( |$)`; the LATEST such commit is the
   anchor); then the D4 reasons (first failure wins), with `uncovered-commit` walking
   `git rev-list --first-parent --no-merges <anchor>..V`. It holds `REASONS` (15 tokens: `no-full-panel`, the 13 D4
   reasons, `git-error`) and the prohibition-word array as single constants, the byte-pinned 5th copy of
   `SENSITIVE_PATH_RE`, the changed-path read `git -c core.quotePath=false diff --name-status -z --no-renames
   --ignore-submodules=none V F`, and the word read `--word-diff=porcelain --word-diff-regex='[^[:space:]]+'
   --no-renames`, counting added words only from `^\+` lines that are not `^\+\+\+ ` headers (measured on 77ac470c4e:
   4 `+` lines, one of them the `+++ b/…` header).
3. `emit-review-trailer.sh --mode reduced`: accepted only with `--fix-round` (rc 2 otherwise), emits
   `Reviewed-Fix-Round: reduced`, never `Reviewed-Coverage:`. Today `--mode` accepts only
   `full|degraded|inline-fallback|sequential-fallback` and the derive block overwrites every mode except
   `sequential-fallback` when counts are given: add `reduced` to the accepted set AND an explicit `reduced` exemption
   in the derive block, so N/N seats cannot rewrite it to `full`. Rows in `emit-review-trailer.test.sh`.
4. `risk-tier-and-fix-rounds.md` item 4 ("Cap two targeted rounds"), as a new sub-paragraph appended to that item: the CI-red reduced round (when, who: one fresh verification seat plus the
   path-map seats, the `CI-Red-Fix:` trailer form, the `ineligible:<reason>` vocabulary, A5's full-panel return on any
   P1/P2, attestation `--mode reduced`), linking the script relatively. The Review-Evidence comment after a reduced
   round keeps `coverage=full` (defined as the branch panel's coverage), takes `unresolved-P1-P2` from the reduced
   round, and its `seats=` lists only the seats the reduced round ran (R7: no new comment field). A second CI-red fix
   after a reduced round is always `uncovered-commit`.
5. `review-tier-parity.test.ts`: the five D5 pins; pin 3 compares the script's 15 `REASONS` tokens with the
   `ineligible:<reason>` tokens written in item 4; pin 2's failure message lists all five `SENSITIVE_PATH_RE` sites (`preflight/SKILL.md` twice,
   `deepen-plan/SKILL.md`, `review/scripts/fix-round-seats.sh`, the new script)
   and the line to copy (T2).
6. ADR-267: an `## Addendum 2026-12-08: CI-red reduced round` section recording the exception, its A1-A7 bounds, the
   `coverage=` definition above and the rejected alternatives (see Architecture Decision below).

### Phase 7 — B-p3(b) Review-Evidence self-check (D11, F10, R1)

1. Test first: a new section of `arm-check-sites.test.sh` extracts the format-only parse fence from
   `review-evidence-comment.md` (between markers; missing extraction = FAIL) and runs it on: a valid full comment
   (pass), a degraded honest comment (pass), a comment whose `head=` is an unpushed local trailer commit (pass: the parse
   never reads the remote head), a two-`coverage=` comment (fail), a short-sha head (fail), a head that differs from
   the reviewed head (fail), an empty first read followed by a good re-read (pass), and a newer malformed comment
   posted after the good one (pass: the parse reads the posted id, not the latest comment).
2. In `## The comment`: right after posting, read the comment BY THE ID in the URL `gh pr comment` returned (`gh api
   repos/{owner}/{repo}/issues/comments/<id>`; re-read once on empty) and run the format-only parse on its first line
   (`^Review-Evidence: head=[0-9a-f]{40}; `, exactly one `coverage=`, exactly one `unresolved-P1-P2=`, `head=` equal to
   the reviewed head). Re-post from the template once only when it fails; a second format failure stops with a report.
   The Arm check itself is not run here (R1: the trailer head is not pushed yet, so it would refuse honest posts); it
   still runs at every arm site. Do not copy the refusal echo literal (A2b) and add no `${CLAUDE_PLUGIN_ROOT}` (W4).

### Phase 8 — `proposal-queue.sh apply` (D12, D13, E3)

1. Rows in `proposal-queue.test.sh`: apply an approved proposal (status `applied`, audit event `applied` with pr and
   rationale), refuse from `pending-operator`, refuse from `rejected`, refuse an already-applied one, refuse a missing
   `--pr`, `list --status applied` lists it, `HEADLESS_MODE=true` apply on an approved proposal succeeds and on a
   `pending-operator` one is refused with the status reason (E3).
2. Implement the verb (new: today the script has `enqueue|list|show|decide|--discover` and statuses
   `pending-operator|approved|rejected`; `applied` is a new status that `list --status` must accept). `apply` is not
   `decide`: `decide`'s headless approval refusal stays, and `apply` runs headless because it only records a merged
   PR against an operator-approved proposal (E3). Update `--help`; reword `decide`'s "terminal status" wording now that `approved` can move to
   `applied`.

### Phase 9 — registration and gates

Register the three new suites (`token-sweep-registry.test.sh`, `ci-red-reduced-eligible.test.sh`,
`ready-ratchet-lane-fence.test.sh`) in `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv` and
`scripts/suite-shard-legs.tsv`; in `test-affected-paths.sh` also map `scripts/token-sweep-registry.tsv`, the preflight
script and every registered suite path to `token-sweep-registry.test.sh`. Measure the poll fixture's verdict count and
set `MIN_VERDICTS` to it once; record the fixture's runtime in the PR body. Run `bash scripts/lint-orphan-test-suites.sh`,
`bash scripts/guard-vacuity-floor.test.sh`, `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base
origin/main HEAD)"`, the changed-path-readers census (add an exemption row only if it reds),
`bash plugins/soleur/test/ci-head-verdict.test.sh` (R11, W16t, L2 must still pick their own blocks), the
plugin-root-anchoring vitest, `token-sweep-preflight.sh --base origin/main` on this PR itself (dogfood: expect
plugin-root-anchoring selected and ship-battery-owed NOT selected; run whatever it selects) and
`technical-ruling-gate.sh --branch`.

### Post-merge (agent-run, no operator step)

After `gh pr view 13707 --json state` reads `MERGED`, and before worktree cleanup, run `proposal-queue.sh apply` for:

- Set A, `--queue-dir "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/.soleur/retrospective-proposals"`
  (the main checkout's gitignored queue; the default relative path finds nothing from a worktree):
  `phase7-poll-exit-on-disarm`, `ready-guards-cheap-first-and-rely-on-ci-reply`, `ci-red-minimal-fix-reduced-panel`,
  `closed-set-token-sweep-preflight` (`--pr 13707`), and `phase7-poll-transient-fetch-retry` (`--pr 13578`, D13).
- Set B, `--queue-dir "$(git rev-parse --path-format=absolute --git-common-dir)/soleur-session-state/retrospective-proposals"`:
  `pr13586-p1`, `pr13586-p2`, `pr13586-p3` (`--pr 13707`; p3 rationale names part (b) applied and part (a) in
  #13439).

Find each with `list --status approved` on its dir first. A proposal not in `approved` is reported in the session
summary and never decided by the agent (F11).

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
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`
- `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`

## Files to Create

- `plugins/soleur/scripts/token-sweep-preflight.sh`
- `scripts/token-sweep-registry.tsv`
- `plugins/soleur/test/token-sweep-registry.test.sh`
- `plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh`
- `plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh`
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md`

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
**Assessment:** the CTO agent ruled D1-D15 (plus D2a-D2c, D14a, E1-E4, F1-F11) and the plan-review rulings R1-R11.
Pipeline-internal tooling for the ship, merge-pr and review skills plus one repo-level registry; no product, legal,
marketing, finance, sales, support or operations surface; no UI file in the Files lists (the Product/UX gate does not
fire); no infrastructure, persistent store, regulated data or new autonomous task. Two ADR amendments: ADR-267 (the
narrow reduced-round exception) and ADR-242 (the ratchet lane gates ship's ready).

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-267** (review panel scales to the declared risk tier; fix commits get targeted seats) with an
  `## Addendum 2026-12-08: CI-red reduced round` section, matching the file's two existing addenda: a fix made after
  the verification pass still escalates to the full class panel, except a CI-red fix that
  `ci-red-reduced-eligible.sh` prints `eligible` for (A1-A7: word deletions only, `.md` only, every other commit
  since the latest `Reviewed-Coverage: full` commit already covered by a full `Reviewed-Fix-Round`, no finding closed,
  prohibition words kept); it gets one fresh verification seat plus the path-map seats, is attested
  `Reviewed-Fix-Round: reduced`, and any P1/P2 returns it to the full panel. On a Review-Evidence comment posted after
  a reduced round, `coverage=` means the branch panel's coverage and `seats=` lists only the seats the reduced round
  ran. A second CI-red fix after a reduced round is always `uncovered-commit`. Alternatives considered (recorded in the
  addendum): a mode of `fix-round-seats.sh` (rejected: git reads would break its pure argv map), a `coverage=reduced`
  Review-Evidence value (rejected: changes the one pinned Arm check and every arm site). Task: Phase 6 step 6, via
  `soleur:architecture`.
- **Amend ADR-242** (the local gate defaults to affected suites and always-on ratchets; its 2026-10-01 amendment,
  #9400, calls the lane "the cheap local net in front of" the merge gate) with a 2026-12-08 amendment (R9): the lane
  now gates ship's `gh pr ready`, never merge; the required `test` context stays the only merge gate; a lane RED that
  main's own CI also shows routes to `red-on-main-quarantine.md`. Task: Phase 5 step 6.

### C4 views

No C4 change. All three files read in full (`model.c4`, `views.c4`, `spec.c4`). The elements the plan touches already
exist: `founder`, `platform.plugin` with its `skills` container, `review` (its description already cites ADR-267
and targeted fix-commit seats), `ship` ("manages merge lifecycle") and `github` (CI included). Relationships relied
on: `oneshot -> review` / `ship` and `founder <-> github`. The `plugin -> github` edge describes release lookup and
read-only delegation reads, so it does NOT model ship's and merge-pr's PR writes (comment, ready, disarm, arm, push).
That missing write edge predates this plan and this plan adds no new kind of write; it is recorded here as an
existing gap, not fixed. External actors and systems enumerated: the operator, GitHub (PRs, checks, merge queue,
GraphQL), GitHub Actions (folded into `github`), local agent harnesses; no new data store, external system, credential
or access relationship. The proposal queue's `apply` verb extends an existing plugin script that already writes the
same local queue files, so it adds no user-machine write surface.

### Sequencing

None: both amendments are true when their phases land, in the same PR.

## Guard Contract

### Guard 1 — disarm exit in the Phase 7 poll (both fences)

**Property.** On a merge-queue base, a poll whose latch is set (by its own qwait or `$qs` reads, or by `ASEEN0=1`
substituted because this run armed) never syncs or pushes on a real BEHIND tick whose raw read is not `true`, unless a
fresh `--queue-state` read says `queued*` or `not_queued … armed` (then it syncs as today). A MERGED/CLOSED answer
skips the sync for that tick; a `dequeued*` answer stops on the existing dequeue line; any other answer, unreadable
included, stops the poll with `[ship.phase7.disarmed]`. A non-queue base, a never-armed poll and a DIRTY-derived
BEHIND keep today's sync.

**Assembly.** The confirming read sits just before the BEHIND `if`-chain inside `phase-7-poll-block` (ship) and its
§5.2 mirror (merge-pr), and the `dq=skip` arm is the first arm after the qwait branch, ahead of the ci_cycles gate, the
sync counter, the attempt line and every sync / no-sync arm, so every path that could sync on a real BEHIND tick
passes it first. The fixture runs every Q row on both extracted fences (`q_both`), and the parity token lists hold
`[ship.phase7.disarmed]`, `aseen=1`, the `ASEEN0=` placeholder line and the confirming-read form on both.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Drop the exit (always fall through to sync) | Q14, Q14b |
| 2 | Treat an unreadable confirming read as armed | Q14b |
| 3 | Remove the `aseen` condition from the disarm test | Q14c, Q4d |
| 4 | Drop `QUEUE_RULE == 1` from the raw-read capture guard | Q14d (`ASEEN0=1`, no queue rule) |
| 5 | Edit only the merge-pr mirror back (second member) | Q14 on the merge-pr fence + parity token check |
| 6 | Fixture's own fence extraction returns empty (harness row) | extract_block fingerprint FAIL, not a green run |
| 7 | Send a `dequeued … armed` confirming answer down today's path | Q14f (push recorded) |
| 8 | Drop `qwait_expired == 0` from the raw-read capture guard | Q14g (extra `--queue-state` call), Q6 family |
| 9 | Run the confirming read after the attempt line is printed | Q14 (an "auto-sync attempt" line appears) |
| 10 | `continue` (or `break`) on a MERGED/CLOSED confirm instead of the `dq=skip` fall-through | Q14h (mocked `sleep` not called that tick, or wrong terminal report) |
| 11 | Ignore `ASEEN0` | Q14j |
| 12 | Default an unsubstituted or invalid `ASEEN0` to 1 | Q14j-unset |
| 13 | Drop `|| true` from the confirming read | Q14b-errexit (no marker line) |

### Guard 2 — fetch-error neutrality of the idle and dwell counts (#13597)

**Property.** A `fetch-error*` tick neither adds to nor resets `qidle` or `rs_hold`.

**Assembly.** The two counter-update statements in the fence (the `qidle=0` reset and the `rs_hold` else-arm), both
fences, exercised by rows that inject fetch errors through the shared `st_read` path.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Revert the `qidle` guard | Q6i (expiry restarts a fresh grace window) |
| 2 | Revert the `rs_hold` guard | Q6j (required-set read later than tick 15) |
| 3 | Let a fetch-error tick increment `qidle` | Q6i (expiry lands on Q6's tick, not one later) |
| 4 | Apply the guard on the ship fence only | Q6i/Q6j on the merge-pr fence |

### Guard 3 — token-sweep registry drift and preflight selection

**Property.** Every registry row's suite exists and still contains the row's anchor, the anchor matches the row's
ERE, the row's runner has a validated form, and the preflight selects exactly the suites whose scoped ERE hits an added
or removed line of the diff; with no registry it selects nothing and exits 0.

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
| 5 | Drop `scope_ere` filtering in the preflight | knowledge-base-only hunk selects a suite |
| 6 | Map an unresolvable `--base` to an empty selection | bad-ref row (expects rc 2, no `selected=` line) |
| 7 | Scan only `+` lines | removed-`gate-or-skip` row |
| 8 | Take the path from the `+++` line | deleted-file row (`/dev/null` path selects nothing) |
| 9 | Diff `ref..HEAD` instead of the merge-base | moved-main `--base` row |
| 10 | Match `+++ b/<path>` headers | header-token row |
| 11 | Resolve refs before the registry-absent check | absent-registry, no-`origin/main` row (rc 2 instead of 0) |
| 12 | Accept a runner outside the two validated forms | drift: runner-form sandbox row |

### Guard 4 — ratchet lane PASS before `gh pr ready`

**Property.** Ship's ready step never proceeds unless the launcher recorded `launched head=<HEAD>` (HEAD equal to
`headRefOid`), the rc file exists with rc 0, and the lane's last `^RATCHET_LANE verdict=` line matches
`^RATCHET_LANE verdict=PASS( |$)`; or the launcher recorded `skipped-absent`. No automatic rerun (R5). merge-pr's and
drain-prs's ready sites are outside this property (E1, #13718).

**Assembly.** Two marker-delimited blocks (launch, verdict) in ready-run-wait.md, the only path ship's ready site links
before `gh pr ready`, sharing one state file under `$(git rev-parse --git-dir)/ratchet-ready`; the suite executes the
extracted blocks themselves (not copies), so the doc and the test cannot diverge.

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
| 9 | Launcher does not clear an earlier head's rc file | stale-rc row |
| 10 | Verdict block skips the recorded-head check | stale-rc row |
| 11 | Wait only for the rc file (ignore the state file) | lane-absent row (the wait does not end at once) |
| 12 | Accept ABORT | ABORT row |
| 13 | Skip main's CI check on RED | RED-on-main row (quarantine reference missing) |
| 14 | Treat a `merge=skipped:fetch-failed` PASS as a refusal | fetch-failed row |
| 15 | Call `setsid` unconditionally | setsid-absent row |

### Guard 5 — CI-red reduced-round eligibility

**Property.** `ci-red-reduced: eligible` is printed only when every A1-A7 predicate holds; any failure prints the first
failing reason, and any git failure prints `ineligible:git-error`.

**Assembly.** One script, reasons checked in one ordered sequence against a single `REASONS` constant (15 tokens); the
parity test pins that constant to item 4's vocabulary, the prohibition array to the A3 list, and the regex copy to
`fix-round-seats.sh`.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Skip the added-words check | 77ac470c4e and 5f073f2417 twins |
| 2 | Skip the `(P[1-3])` subject check | f914b39541 and c45b5c187f twins |
| 3 | Drop one prohibition word from the array | prohibition-word row + parity pin |
| 4 | Drift the `SENSITIVE_PATH_RE` copy by one byte | parity pin |
| 5 | Skip uncovered-commit | uncovered-commit row, second-reduced-round row |
| 6 | Map a git failure to eligible | git-error row |
| 7 | Walk anchor..V without `--first-parent` | sync-merge row (false `uncovered-commit`) |
| 8 | Skip the `no-full-panel` check | no-full-panel row |
| 9 | Count the `+++ b/…` header as an added word | eligible control row turns ineligible |
| 10 | Anchor on the earliest `Reviewed-Coverage: full` commit | two-panels row (false `uncovered-commit`) |

### Guard 6 — Review-Evidence format self-check

**Property.** A posted comment, read back by the id its post returned, is re-posted once only when its first line
fails the format-only parse; a second failure stops with a report. The parse never reads the remote head, so an
honest comment on an unpushed trailer head passes.

**Assembly.** One marker-delimited parse fence in `review-evidence-comment.md` `## The comment`, after the single post
site; arm-check-sites.test.sh executes the extracted fence.

**Mutation matrix.** Each row must go RED:

| # | Mutation | Expected RED |
|---|---|---|
| 1 | Accept two `coverage=` fields | two-coverage row |
| 2 | Accept a short sha | short-sha row |
| 3 | Skip the head-equals-reviewed-head check | wrong-head row |
| 4 | Fail the parse on a degraded comment | degraded-honest row |
| 5 | Parse the latest comment instead of the posted id | latest-not-posted row |
| 6 | Add the remote-head ancestry check to the self-check | unpushed-trailer-head row |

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
| `aseen` latch from existing reads, Q14c, Q4d, Q14j-unset residual row, unreadable-exits rule, queue-mode.md prose | — | inferred — justification: CTO D2/D2b; the raw read is null on a queued PR (#11789), so the proposal's literal first-tick read would false-exit; the residual row asserts the known limit |
| Required-set paragraph move | ask 10 | asked |
| Q6i/Q6j and the two counter guards | ask 11 | asked (D1) |
| ci-run-diagnosis.md section + step-4 pointer | ask 7 | asked |
| Rely-on-CI reply reference (`rely-on-ci-reply.md`, R11) | ask 2 | asked |
| Registry, preflight, drift suite, ready-guard step, verification-seat prose | asks 3, 5 | asked |
| Eligibility script, item 4 prose, parity pins, test suite | ask 4 | asked |
| `emit-review-trailer.sh --mode reduced` | — | inferred — justification: A6 requires the round be attested "as reduced, never as full" and the trailer grammar has no such mode (D15; the comment field was cut, R7) |
| ADR-267 amendment | — | inferred — justification: ADR-267 states the escalation rule P4 carves an exception from; an ADR that omits it misdescribes the system |
| ADR-242 amendment and the RED-on-main route | — | inferred — justification: R9; ADR-242 calls the lane a local net, not a gate, and the lane merges origin/main first, so a red on main would otherwise read as a branch defect |
| Ratchet-lane fence + suite + Phase 4 bullet rewrite | ask 6 | asked |
| Evidence self-check + test section | ask 8 | asked |
| `proposal-queue.sh apply` + tests | ask 12 | asked (verb ruled D12: no applied status exists today) |
| Marking Set A proposal 2 applied | — | inferred — justification: CTO D13; it shipped in #13578 and leaving it `approved` makes the queue misreport |
| Suite registration rows | — | inferred — justification: the orphan-suite lint and the CI selector fail a suite that is not registered |
| Confirming-read placement, MERGED/CLOSED skip, `ASEEN0` placeholder, rows Q14b-errexit, Q14f-Q14j | ask 1 | asked (mechanism hardening ruled F1-F5, R8) |
| Two-arm terminal-line routing of the batched wait | ask 7 | asked (R2) |
| Detached lane launch with a state file, `setsid` fallback, top-level lane path, no automatic rerun | ask 6 ("on every path") | asked (E4, F7, R5, R10) |
| Tracking issue #13718 (merge-pr and drain-prs ready sites) | — | inferred — justification: E1 narrowed the property to ship, and wg-when-deferring-a-capability-create-a requires an issue for the deferred sites |
| Both-direction scan for every row, merge-base diff, `--commit` replay flag | ask 5 | asked (R3, R4, F8) |
| `no-full-panel` anchor on the latest `Reviewed-Coverage: full` commit, first-parent walk | ask 4 | asked (R6, F9) |
| Self-check is a format-only parse of the comment read by id (the Arm check is not run at post time) | ask 8 | asked, mechanism corrected (R1: the literal Arm check would refuse every honest post because the trailer head is unpushed) |
| `apply` runs headless; git-common-dir queue path | ask 12 | asked (E3, F11) |

### Split Assessment

- Subsystems touched: 5 — `plugins/soleur/scripts`, `plugins/soleur/skills` (ship, merge-pr, review,
  session-retrospective-compound), `plugins/soleur/test`, `scripts/`, `knowledge-base/engineering`
- Planned files: 26 (19 edits, of which three are registration files; 7 creates) | Estimated changed lines: ~1500
  (after the plan-review cuts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines — all three exceeded
- Recommendation: single PR — the operator asked for "ONE follow-up PR"; the CTO's split flag (D14) is recorded, and
  Phase 6 (P4) lands as its own commit group so a revert can target it.

## Acceptance Criteria

Run every command from the worktree root with a Bash timeout, output to a `/var/tmp` file, then read the file. A
`grep -c` result is read as the printed count, never as an exit code. `MB` below is `$(git merge-base origin/main HEAD)`.

### Preconditions (true before this PR; checked, not produced, by it)

- P1 `gh issue view 13439 --json comments --jq '[.comments[].body | select(test("pr13586-p3"))] | length'` prints
  >= 1 (p3(a) evidence already posted; this diff carries no code for it).
- P2 `gh issue view 13718 --json state --jq .state` prints `OPEN` (the E1 tracking issue).

### Pre-merge

- [ ] AC1 `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` exits 0 and its output names every row below on
  BOTH fences: Q14, Q14b, Q14b-errexit, Q14c, Q4d, Q14d, Q14f, Q14g, Q14h, Q14j, Q14j-unset, Q6i, Q6j. Q4 and Q6h are
  unchanged: for each of `Q4` and `Q6h`, `diff <(git show "$MB":plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh |
  sed -n '/^# <row> —/,/^done/p') <(sed -n '/^# <row> —/,/^done/p' plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh)`
  prints nothing and the extracted block is non-empty. `grep -n '^MIN_VERDICTS=' plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`
  shows a value above 3257. The fixture's runtime is in the PR body.
- [ ] AC2 `grep -c 'ship.phase7.disarmed'` and `grep -c 'ASEEN0="<armed-by-this-run>"'` each print >= 1 on both
  `plugins/soleur/skills/ship/SKILL.md` and `plugins/soleur/skills/merge-pr/SKILL.md`;
  `plugins/soleur/skills/ship/references/queue-mode.md` contains the E2 sentence "report the tag in chat and do not
  re-arm, sync or re-invoke the poll" and the string `queue-state=<answer|unreadable>` (amended at ship: the P2
  fix 715a881f8f removed the `raw=ERR queue-state=unreadable` outage branch the old literal pinned; a failed read after
  the latch is now a no-op tick, and the doc names both values the read can report).
- [ ] AC3 `grep -c 'stop the Phase 7 Monitor' plugins/soleur/skills/ship/SKILL.md` prints >= 1, and the fixture's
  extended `SR_DISARM` pin passes (part of AC1).
- [ ] AC4 `grep -c '^## One fix push per settled run' plugins/soleur/skills/ship/references/ci-run-diagnosis.md`
  prints 1; that section contains `CHECKS SETTLED WITH NON-PASS`, `--max-polls 25` and `TaskStop`;
  `bash plugins/soleur/test/ship-prepush-secret-scan.test.sh` exits 0 (it pins four non-exempt push sites).
- [ ] AC5 `bash plugins/soleur/test/token-sweep-registry.test.sh` exits 0; its 2c2e7e2d03 twin row asserts exactly two
  `TOKEN_SWEEP suite=` lines (plugin-root-anchoring and ship-battery-owed) and `TOKEN_SWEEP selected=2`; its no-token
  docs row asserts `TOKEN_SWEEP selected=0`; `grep -cv '^id' scripts/token-sweep-registry.tsv` prints 5 (amended at ship: the P2 fix 7d202a0c12
  added the `a6-exempt-tombstone` row, so the sweep covers what `arm-check-sites.test.sh` scans; any dropped seed is
  named in the PR body); the Guard 3 sandbox mutation table (12 rows, every row red, control green)
  is in the PR body.
- [ ] AC6 `bash plugins/soleur/scripts/token-sweep-preflight.sh --help > /var/tmp/tsp-help.txt; grep -c TOKEN_SWEEP
  /var/tmp/tsp-help.txt` prints >= 1; `bash plugins/soleur/scripts/token-sweep-preflight.sh; echo rc=$?` prints
  `rc=2` (neither `--base` nor `--commit`).
- [ ] AC7 `plugins/soleur/skills/ship/references/rely-on-ci-reply.md` exists, contains
  `Run the quick checks now and mark it ready when they pass (recommended)`, `Stop now and leave the pull request as
  a draft` and `ci-is-the-gate:` (amended at ship: CTO ruling RV7 replaced the planned options, neither of which may
  skip the quick checks), and holds 0 `CLAUDE_PLUGIN_ROOT`; in
  `plugins/soleur/skills/ship/references/ready-run-wait.md`: `grep -c 'rely-on-ci-reply.md'` prints >= 1,
  `grep -c 'ready-ratchet-lane-launch:start'` prints 1, `grep -c 'ready-ratchet-lane-verdict:start'` prints 1,
  `grep -c 'token-sweep-preflight.sh'` prints >= 1, `grep -c 'red-on-main-quarantine.md'` prints >= 1; in
  `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`: `grep -c 'token-sweep:'` prints >= 1,
  `grep -c 'CLAUDE_PLUGIN_ROOT'` prints 0 and `grep -c 'gate-or-skip'` prints 0.
- [ ] AC8 `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` exits 0 with every Phase 5 row named in its
  output (18 rows), including the subdirectory, killed-run, stale-rc, ABORT, RED-on-main, lane-absent, setsid-absent
  and HEAD-mismatch rows.
- [ ] AC9 `bash plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh` exits 0: one eligible row; one RED
  row per reason (`no-full-panel` plus the 13 D4 reasons); the usage, git-error, sync-merge, second-reduced-round and
  two-panels rows; the four replay twins with 77ac470c4e/5f073f2417 -> `added-words` and f914b39541/c45b5c187f ->
  `closes-finding`. The real-SHA verdicts (or their counted SKIP) are in the PR body.
- [ ] AC10 `bun test plugins/soleur/test/review-tier-parity.test.ts` (from the repo root) passes with the five D5
  pins; `bash plugins/soleur/skills/review/test/emit-review-trailer.test.sh` exits 0 with the `--mode reduced` rows.
- [ ] AC11 `git diff -U0 "$MB" HEAD -- plugins/soleur/skills/review/references/review-evidence-comment.md |
  grep -E '^-' | grep -vE '^--- (a/|/dev/null)'` prints nothing (additions only);
  `grep -c 'CLAUDE_PLUGIN_ROOT' plugins/soleur/skills/review/references/review-evidence-comment.md` prints 0;
  `bash plugins/soleur/test/arm-check-sites.test.sh` exits 0 including the self-check section (7 rows).
- [ ] AC12 `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` exits 0 including
  the apply and headless rows.
- [ ] AC13 `python3 scripts/lint-skill-body-budget.py --base "$MB"` exits 0;
  `wc -c < plugins/soleur/skills/ship/SKILL.md` prints <= 273905 on the readied head;
  `git diff --quiet "$MB" HEAD -- plugins/soleur/test/skill-body-budget.json` exits 0.
- [ ] AC14 `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/guard-vacuity-floor.test.sh`,
  `bash plugins/soleur/test/changed-path-readers.test.sh`, `bash plugins/soleur/test/ci-head-verdict.test.sh` and
  `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts` each exit 0;
  the `AFFECTED_<LABEL>_PATHS` array for the token-sweep-registry registration in `scripts/lib/test-affected-paths.sh`
  lists `scripts/token-sweep-registry.tsv`, `plugins/soleur/scripts/token-sweep-preflight.sh` and every suite path the
  registry names (`grep -c` on each path inside that array's block prints >= 1).
- [ ] AC15 `bash plugins/soleur/test/ship-battery-owed.test.sh` exits 0 (T19h: no new caller in its scope);
  `git grep -lE 'gate-or-skip|--token-only' "$MB" -- plugins/soleur/skills plugins/soleur/scripts .github/workflows | sed 's/^[^:]*://' | sort`
  and the same command with `HEAD` in place of `"$MB"` print identical lists (the `sed` strips the `<tree>:` prefix
  git grep adds).
- [ ] AC16 `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0.
- [ ] AC17 `gh pr view 13707 --json body --jq .body | grep -c 'Closes #13597'` prints >= 1 before ready.
- [ ] AC18 `grep -c '2026-12-08' knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`
  prints >= 1 and that amendment names `red-on-main-quarantine.md`; ADR-267 has `## Addendum 2026-12-08: CI-red reduced round`.

### Post-merge (agent)

- [ ] AC19 Each `proposal-queue.sh apply` call in the Post-merge phase printed `applied` with rc 0, or its id is named
  in the session summary as not approved beforehand.

## Test Scenarios

- Phase 7 poll: armed->disarmed BEHIND exits (confirm says disarmed / unreadable, also under errexit); a dequeued
  confirm stops on the dequeue line; a MERGED/CLOSED confirm skips the sync and still sleeps; `ASEEN0` seeds the latch
  (and its unset form syncs); never-armed, no-queue, post-expiry and DIRTY-derived paths sync as today; raw-read flap
  (Q6h) still syncs; fetch errors leave `qidle` and `rs_hold` untouched (each error tick delays by exactly one); no
  existing multi-element GQL row shifts.
- Batched CI fix: routing by terminal line is prose (ci-run-diagnosis.md), checked by AC4's anchors.
- Preflight: 2c2e7e2d03 twin selects two suites; knowledge-base-only, header-only and binary hunks select nothing; a
  removed `gate-or-skip` and a deleted T19h-scope file select T19h; moved-main base; absent registry (also with no
  `origin/main`), missing suite, bad ref, no base.
- Registry drift: each row's suite/anchor/ERE/runner form; empty registry; sandbox mutants.
- Ratchet-lane fence: PASS forms, fetch-failed PASS with `stale-base`, every non-PASS verdict, no verdict, member
  lines, rc mismatch, ABORT refusal, RED on main vs RED on the branch only, killed run, stale rc file, HEAD mismatch,
  unreadable headRefOid, subdirectory, lane absent, no `setsid`, under a pre-commit-only hooksPath.
- Eligibility: one row per reason, `no-full-panel`, sync merge, two panels, second reduced round, eligible control,
  replays, usage and git-error.
- Trailer: `--mode reduced` with and without `--fix-round`, N/N seats.
- Evidence self-check: valid, degraded honest, unpushed trailer head, malformed forms, wrong head, empty first read,
  latest not the posted comment.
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
- The ratchet lane can run up to 1800 s: it runs detached (with a `command -v setsid` fallback, since stock macOS has
  no `setsid`) and is waited on by a Monitor, never a foreground call.
- Registry drift reds will reach PRs that edit a registered suite for unrelated reasons; every drift failure names the
  row `id` and says to update the `anchor` column.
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
  `gate-or-skip` mention adds a caller to T19h's closed `WANT_CALLERS19` (the two CI reds 2c2e7e2d03 caused, fixed by 77ac470c4e and 5f073f2417).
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
- `continue` inside the poll loop skips its cap check and `sleep 60`; the MERGED/CLOSED skip is a no-op `dq=skip`
  arm that falls through, never `continue`.
- Bash cannot leave an `elif` branch and then run a later one: the confirming read runs before the `if`-chain and sets
  `dq`; only the no-op arm sits inside the chain.
- The Monitor runs the poll in a fresh shell, so `ASEEN0` reaches it only as a substituted literal in the fence text,
  never as an exported variable.
- The lane's rc file is written to `rc.tmp` and renamed, so a Monitor never reads an empty rc file; the launcher clears
  this head's state, output and rc files before it writes `launched`.
- The Review-Evidence comment is posted while the trailer commit is still local: any post-time check that reads the
  remote head refuses honest comments (R1).
