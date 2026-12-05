---
title: "fix(ship): apply the five #13543 retro proposals (conflicting wait, tsc gate, archive evidence, queue heartbeat, fetch-error tolerance)"
date: 2026-12-05
slug: fix-retro-13543-five-proposals
branch: feat-one-shot-retro-13543-five-proposals
issue: none
pr: 13578
closes: none
type: fix
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(ship): apply the five #13543 retro proposals

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

One PR applies five operator-approved session-retrospective proposals from the PR #13543 retrospective
(merged 2026-12-04 as 85543cf3b7). Each one fixes a defect in the ship pipeline's own scripts, references
or Phase 7 poll that cost that session wall-clock time, tokens or a hand-invented route:

1. `ci-head-verdict.sh wait-ready-run` waits its whole budget on a conflicting PR instead of stopping with
   `reason=conflicting` (proposal `13543-wait-ready-run-conflicting`).
2. The pre-ready guard list chains `tsc --noEmit` before the repo-wide vitest pair and runs it on diffs with
   no type-check input (`13543-pre-ready-tsc-gate`).
3. Ship Phase 6.45's archive commit always lands after the Review-Evidence head, and no route covers it
   (`13543-archive-commit-evidence`).
4. The Phase 7 poll heartbeats every 3rd tick during a merge-queue wait, waking the agent about 50 times
   (`13543-phase7-queue-heartbeat-wakeups`, which also implements the duplicate
   `sk-phase7-queue-heartbeat-cadence`).
5. The Phase 7 poll ends on one transient state-read failure and restarts its 90-minute clock
   (`13543-phase7-fetch-error-tolerance`).

The proposal bodies at `/data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals/<id>.md`
(status `approved`, decided 2026-12-05) are the spec. All five defects were re-verified on `origin/main`
65abb56c22 during this planning run (see Research Insights, Premise Validation). Plan revised after a
5-reviewer plan review plus a sharp-edges pass; every technical fork they raised was re-ruled by the CTO agent
(G1-G6 in decision-challenges.md).

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality on origin/main 65abb56c22 | Plan response |
|---|---|---|
| Item 4: queue position comes from "the existing --queue-state read" | `sync-pr-behind.sh --queue-state` prints `<queued\|not_queued\|dequeued> <state> <armed\|disarmed> removal=<reason\|none>`; its GraphQL selects `mergeQueueEntry { state }`, no `position`. Three internal reads split it with `read -r v st am rm` / `read -r verdict st am rm` (`dq_candidate`, `queue_gate`, the queue-wait read); every other consumer (both fences, `monitor-pr-checks.sh in_queue`, `pre-merge-rebase.sh`) reads by prefix, and the removal reason is sanitized to `[A-Za-z0-9_-]` | CTO G1: add `position` to the one existing query (no new call) and ALWAYS append ` pos=<N\|->` as the last token; end the three internal reads in a `_` sink. The fence's queued line already prints `($qs)`, so the position reaches it with no fence text |
| Item 4: "once `queued_reported`=1" switches the cadence | `queued_reported` latches at the first queued sighting and resets on every re-arm | CTO F7 / G6-r12: cadence keyed on the latest `$qs` reading `queued*` with `QUEUE_RULE=1` |
| Item 5: "count consecutive state-read failures… print every `fetch-error:` line as today" | The print condition `[[ "$s" != "$prev" ]] \|\| (( i % 3 == 1 ))` suppresses a second identical `fetch-error:` line; the post-sync re-read prints nothing | Add a `fetch-error*` arm to the print condition; the post-sync re-read prints its own fetch-error line (CTO F3) |
| Item 3: predicate "EV..H has exactly one non-merge commit" | Ship's own new `conflicting` route (item 1) merges `origin/main` after the archive commit; the arm check passes that merge (`--first-parent --no-merges`) | CTO G4: `git rev-list --first-parent --no-merges EV..H` lists exactly one commit C, and C has one parent; purity is judged on `C^..C` |
| Item 3: "only content changes are archive-kb's `](` link-depth rewrites" | archive-kb.sh rewrites with two perl programs (lone file; depth-aware inside a moved dir) and never commits | CTO G3: no transform copy — for `.md` pairs strip the `(\./\|\.\./)*` run right after each `](` on both sides, then byte-compare; every non-`.md` pair byte-identical; archive-kb.sh not edited |
| Item 3: timestamp | archive-kb.sh `TIMESTAMP=$(date +%Y%m%d-%H%M%S)`: `20261204-171612` | `<TS>` matches `^[0-9]{8}-[0-9]{6}$` everywhere in this plan |
| Item 2: "Update any test pinning that text" | No test pins `tsc --noEmit &&` (searched the whole tree; one learning quotes it) | Nothing to update; AC records the negative search |
| Duplicate proposal: "align MAX_POLL_MIN with the Monitor's 30m expiry" | Not in the approved 13543 body | CTO F6: out of scope; tracked as #13583 |

## Research Insights

### Premise Validation

Checked on origin/main 65abb56c22 (fetched this run):

- PR #13543 is MERGED (85543cf3b7). Draft PR #13578 is OPEN on this branch. No GitHub issue backs any of
  the five proposals (they are retro proposal files), so the plan closes no issue.
- Defect 1 holds: `wait_once()` in `plugins/soleur/scripts/ci-head-verdict.sh` reads `PR_MSTATE` through
  `read_pr` and never consults it (`[[ -n "$RUN_ID" ]] || return 1` is the no-run exit); `cmd_verdict` maps the
  same state to `reason=conflicting` (row `row_V23`, mutants M34/M35/M36). The wait reason enum in the header
  and in `usage` lacks `conflicting`.
- Defect 2 holds: the `## Before \`gh pr ready\`` code block in ready-run-wait.md runs
  `(cd apps/web-platform && bunx tsc --noEmit && bunx vitest run test/repo-wide-containment.test.ts test/plugin-root-anchoring.test.ts)`.
  Dry run of the planned pathspec predicate (`git diff --quiet <c>^ <c> -- <pathspecs>`): 85543cf3b7 → rc 0
  (skip), a4f8275875 → rc 1 (run), a bad ref → rc 128 (runs tsc: fail closed).
- Defect 3 holds: review-evidence-comment.md lists only the main-sync merge as passing the arm check; evidence
  commit 0419a90bf1 has shape R099 (plan, 2 changed lines) plus 3 × R100 (spec dir files), all into
  `knowledge-base/project/{plans,specs}/archive/20261204-171612-…`.
- Defects 4 and 5 hold in both fences: `(( i % 3 == 1 ))` heartbeat, `queued_reported` latch,
  `echo "$s" | grep -qE "^(MERGED|CLOSED|fetch-error)" && break` after the per-tick read and after the post-sync
  re-read; ship prose "heartbeat every 3rd poll" and "`fetch-error:` (a `gh` API failure) breaks the loop so the
  outage surfaces"; merge-pr §5.2 prose "`[ship.phase7.queued]` prints once"; ship "Queue mode" prose
  "`[ship.phase7.queued]` once".
- Budget: `python3 scripts/lint-skill-body-budget.py --base $(git merge-base HEAD origin/main)` → OK;
  ship/SKILL.md 273855 / 273955 (100 bytes headroom); merge-pr/SKILL.md has no ceiling row.
- Collision pre-check (`collision-precheck.sh 13543`): only this branch's own PR #13578 names #13543; one
  foreign `test-all.sh` process belongs to another worktree (unrelated). Known file overlaps (not scope
  collisions; do not touch those PRs): #13545 (ship/merge-pr poll fences and the fixture, same
  `[ship.phase7.queued]` echo), #13268 (ship/SKILL.md), #13272 (ship/SKILL.md, archive-kb.sh), #13287
  (ready-run-wait.md).
- Code-review overlap: none of the 100 open `code-review` issues names a planned file (re-queried at limit 1000).

### Property List (Phase 0.6b)

- P1. A `wait-ready-run` on a PR whose `mergeable_state` is `dirty` ends on the first poll after the ready
  event with `result=fail … reason=conflicting` (exit 1), and the outcome table routes it to a merge, never to
  `--undo`.
- P2. The repo-wide vitest pair's pass/fail is observable whatever tsc does, and tsc runs unless the diff
  provably holds no type-check input, with a visible line when it is skipped.
- P3. An agent can tell, from one deterministic command, whether the only non-merge commit after the evidence
  head is a pure archive-kb move, and re-post evidence only then; any other commit still routes to
  `soleur:review`, and the arm check itself does not change.
- P4. While the latest queue read says queued, the poll emits a state line only on a change or every 15th
  tick, and the queued line carries the queue position, re-printed when the queue answer changes.
- P5. One or two consecutive failed state reads never end the poll; the third does, and each failure is printed.

### Cut List (Phase 0.6b and plan review)

- Marker printed by `archive-kb.sh` itself → P3 → cut: archive-kb.sh does not commit, so its stdout cannot
  describe the commit that lands.
- A new GraphQL read, or an opt-in `--with-position` flag, for the queue position → P4 → cut: the existing
  query gains one field and the token is always printed (CTO G1); the version-skew probe change (F8) is
  withdrawn (G2).
- A copy of archive-kb's perl link transform plus a byte-parity row → P3 → cut: a prefix-normalized compare
  answers "no reviewable change" with no copy to drift (CTO G3).
- A new archive test suite plus 6 registration edits → P3 → cut: the existing archive-kb suite takes the rows
  (CTO G5).
- Mutant flipping `dirty` → `clean` → P1 → cut: row W16 already kills it with the drop-arm mutant.
- MAX_POLL_MIN alignment (duplicate proposal) → no property in the approved body → cut, #13583.

### Relevant files (content anchors)

- `plugins/soleur/scripts/ci-head-verdict.sh` — header wait contract (`reason=<run-created|…>` line), `usage`
  heredoc, `wait_once()`, `cmd_wait()`, `cmd_verdict`'s `"$PR_MSTATE" == dirty ]]; then rs=` arm.
- `plugins/soleur/test/ci-head-verdict.test.sh` — `row_W1`..`row_W15`, the `run_row` registry, `mutant M<n>`
  lines (highest M131), `MIN_ASSERTIONS=` / `MIN_MUTANTS=` floors.
- `plugins/soleur/skills/ship/references/ready-run-wait.md` — `## Before \`gh pr ready\`` guard block,
  `## Outcomes` table (`exit 1, \`no-run\`` row), the `--queue-state` output-shape sentence.
- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` — its `--queue-state` output-shape sentence.
- `plugins/soleur/skills/review/references/review-evidence-comment.md` — `## Arm check` code block (`EV=…`),
  the "On an `ARM_CHECK refused` line, run `soleur:review`" sentence, the main-sync bullet.
- `plugins/soleur/skills/archive-kb/scripts/archive-kb.sh` — `TIMESTAMP=$(date +%Y%m%d-%H%M%S)`,
  `archive_artifact`, `rewrite_relative_links` (read only, not edited).
- `plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh` — the suite that takes the new rows.
- `scripts/lib/test-affected-paths.sh` — `AFFECTED_PLUGINS_SOLEUR_SKILLS_ARCHIVE_KB_TEST_ARCHIVE_KB_PARTIAL_RUN_TEST_SH_PATHS`.
- `plugins/soleur/scripts/sync-pr-behind.sh` — `usage`, `queue_state_read()` (`mergeQueueEntry { state }`,
  `jqp=`), `dq_candidate()`, `queue_gate`, the queue-wait read, the `--queue-state` mode's `printf '%s\n' "$QS_OUT"`.
- `plugins/soleur/test/sync-pr-behind.test.sh` — the `--queue-state` rows ending in `removal=…$`, the gh mock.
- `plugins/soleur/skills/ship/SKILL.md` — `phase-7-poll-block:start` … `:end` and the prose after it ("Each
  event (first tick, state change, heartbeat every 3rd poll)", "Queue mode").
- `plugins/soleur/skills/merge-pr/SKILL.md` — §5.2 mirror fence and its `[ship.phase7.queued]` prose.
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` — block extractor, parity token lists, `GQL_GH` and
  `QGH` mocks, scenario 19 and the rows pinning `\(dequeued OPEN armed removal=`, `row_H4*`, the
  `[H-ship]`/`[H-merge-pr]` read-shape checks (`n_redir`), `WANTH`.

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-05-25-ship-phase-7-state-machine-extension.md` — every poll exit is a
  branch of one state machine, mirrored into merge-pr §5.2 and verified by the fixture that runs both.
- `knowledge-base/project/learnings/2026-04-10-foreground-sleep-blocks-polling-in-claude-code-skills.md` —
  every Monitor line is a notification (an agent turn); the heartbeat is the cost lever.
- `knowledge-base/project/learnings/2026-07-23-ci-guard-test-must-assert-enforcement-not-just-presence.md` —
  each new guard leg gets a mutant that makes it inert and a row that kills it.
- `knowledge-base/project/learnings/2026-05-07-tsc-not-source-grep-enumerates-exhaustiveness-rails.md` — the
  tsc gate is sound only because it keys on ANY type-check input in the diff, never on which TS file changed.
- `knowledge-base/project/learnings/2026-04-02-ship-review-evidence-coupling.md` — Review-Evidence has several
  detectors; the re-posted comment reuses the template line, so each detector reads it unchanged.
- ready-run-wait.md (existing guidance) — keep ≥ 50 bytes under each budgeted SKILL.md ceiling at ready;
  never feed a producer into `grep -q` through a pipe (`.claude/hooks/grep-q-pipe-guard.test.sh`).

### CLAUDE.md / AGENTS.md conventions

- `hr-technical-fork-is-not-an-operator-question`: every fork went to the CTO agent (decision-challenges.md,
  gated by `technical-ruling-gate.sh --branch`).
- `cq-write-failing-tests-before`: each code change lands after its RED row.
- `cq-test-fixtures-synthesized-only`: the archive replay is a synthesized repo of 0419a90bf1's SHAPE.
- `cq-cite-content-anchor-not-line-number`: this plan cites anchors, not line numbers.
- `hr-never-run-commands-with-unbounded-output`: run the long suites with `tail`-bounded output and a timeout.

### External research

Skipped: strong local context, no new external API. One external fact (GraphQL `MergeQueueEntry.position`, a
non-null `Int`) was verified by the CTO agent by schema introspection. Its base (0 or 1) is unverified, so the
line prints the raw `pos=N` and never words it as an ordinal.

## Decisions (technical rulings)

All in `knowledge-base/project/specs/feat-one-shot-retro-13543-five-proposals/decision-challenges.md`
(18 rows; `technical-ruling-gate.sh --branch` passes). In force: rows r10-r12 (operator brief, ratified by the
CTO agent; r12 restated per F7), F2, F3, F4, F6, F7, and G1-G5 (G1 supersedes F1; G2 withdraws F8; G3/G5
supersede F5's content check and suite placement; G4 supersedes F5b).

## Implementation Phases

Order: RED row first, then the change, for every item (`cq-write-failing-tests-before`).

### Phase 1 — `wait-ready-run` stops on a conflicting PR (item 1)

1. RED in `plugins/soleur/test/ci-head-verdict.test.sh`, after `row_W15`:
   - `row_W16`: W5's shape (`setready "$d" "$(iso_at -3600)" "$T_ISO"; addrun "$d" 6 completed failure -900`)
     plus `jqf "$d" pr.json '.mergeable_state = "dirty"'`; `wait-ready-run "$PR" --before-count 1 --timeout 30`;
     assert `rc_is 1`, `w_is fail conflicting none`, `polls "$d" 1`, `nsleeps "$d" 0`, `nomiss`.
   - `row_W16b`: same with `.mergeable_state = "clean"` → `w_is fail no-run none`, `polls "$d" 3`.
   - `row_W16c`: dirty with a post-T run (`addrun "$d" 8 queued null 2`) → `w_is ok run-created 8`.
   - `row_W16d`: dirty while the ready event is not yet visible (count == K) → `w_is fail no-ready-event none`
     after the budget.
   - Register with `run_row`; mutants (each one exact-once substring swap, the harness's rule):
     `M132` replaces `[[ "$PR_MSTATE" == dirty ]] && { WAIT_REASON="conflicting"; return 2; }` with `:` → killed
     by `row_W16`; `M133` inserts that arm after the unique
     `too many ready events to count" >&2; return 1; }` (ahead of the ready-event test) → killed by `row_W16d`.
     Raise `MIN_MUTANTS` / `MIN_ASSERTIONS` by exactly the rows and mutants added.
2. GREEN in `wait_once()`: replace `[[ -n "$RUN_ID" ]] || return 1` with
   `if [[ -z "$RUN_ID" ]]; then [[ "$PR_MSTATE" == dirty ]] && { WAIT_REASON="conflicting"; return 2; }; return 1; fi`.
   Add `conflicting` to the wait reason enum in the header and in `usage`, with one header sentence: a
   conflicting PR ends the wait at once (GitHub builds no run for it).
3. ready-run-wait.md `## Outcomes`: add the row
   `| exit 1, \`conflicting\` | the PR conflicts with main, and GitHub builds no run for a conflicting PR | merge \`origin/main\`, resolve, push; then \`ci-head-verdict.sh verdict PR_NUMBER\` until \`pending-full\`, then arm through the arm check. Never \`--undo\`: undo and ready do not create a merge ref |`
   and start the `exit 1, \`no-run\`` row's Do cell with "first run `ci-head-verdict.sh verdict PR_NUMBER`; on
   `reason=conflicting` follow the `conflicting` row."

### Phase 2 — tsc gated on a type-check-input diff (item 2)

Replace the one guard line with the vitest pair alone and add a second fenced block directly after it; the
sentence introducing the guards says "both blocks below":

```bash
(cd apps/web-platform && bunx vitest run test/repo-wide-containment.test.ts test/plugin-root-anchoring.test.ts)
```

```bash
git diff --quiet origin/main...HEAD -- '*.ts' '*.tsx' '*.mts' '*.cts' '*.js' '*.mjs' '*.cjs' '*.json' '*bun.lock*' '*yarn.lock' '*pnpm-lock.yaml'; rc=$?
if [ "$rc" -eq 0 ]; then echo "tsc skipped: the diff has no type-check input (.ts .tsx .mts .cts .js .mjs .cjs .json, a lockfile)"; else (cd apps/web-platform && bunx tsc --noEmit); fi
```

Reason sentence after it: "CI's typecheck job still runs on the ready run, and a diff with no type-check input
cannot change its verdict; a failed diff read (rc above 1) runs tsc. On a loaded host give tsc its own Bash call
with `timeout: 600000`; rc 124 there is unmeasured, never a pass or a failure." (Pathspec `*` crosses `/`, so
`*.json` covers `tsconfig*.json`, `package.json` and `package-lock.json`; no pipe, so the grep-q guard does not
apply.)

### Phase 3 — archive-commit checker and the evidence route (item 3)

1. RED: new rows in the EXISTING suite `plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh`
   (CTO G5; same harness, constructed git env, call-site `cases` counter and floors; header comment updated to
   say it also covers the archive-commit check). Every row asserts the FULL last line
   (`ARCHIVE_COMMIT_PURE=<0|1> commit=<sha|-> …`) and the rc:
   - A1 pure archive, replay of 0419a90bf1's SHAPE: a plan `.md` with two relative links plus a spec dir with
     three files; run the REAL `archive-kb.sh`, commit; check `EV=<pre> H=<post>` →
     `ARCHIVE_COMMIT_PURE=1 commit=<C> renames=4 rewrites=1`, rc 0.
   - A1b lone plan with no relative links (`rewrites=0`) → PURE=1 (non-canonical must-pass).
   - A2 A1 plus one added prose line in the archived plan → `reason=content-change`, rc 1.
   - A3 A1 plus an unrelated `knowledge-base/project/learnings/x.md` in the same commit → `reason=not-archive-path`.
   - A4 two non-merge commits after EV → `reason=not-one-commit`.
   - A5 archive commit, then a main-sync merge (`git merge` of a side branch) → PURE=1, `commit=` names the
     archive commit (CTO G4).
   - A5b two non-merge commits with a merge between them → `reason=not-one-commit`.
   - A6 a rename into `archive/` whose name is `20261204171612-<old>` (no hyphen) → `reason=not-archive-path`.
   - A7 a never-committed artifact archived (an unpaired `A` under `<kind>/archive/<TS>-…`) → `reason=not-rename`.
   - A8 a non-`.md` file renamed into archive with one changed byte → `reason=content-change`.
   - A10 usage: no args, one arg → rc 2 `reason=usage`; a non-ancestor `EV` → rc 2 `reason=not-ancestor`.
2. GREEN: `plugins/soleur/skills/archive-kb/scripts/archive-commit-check.sh <EV> <H>` (bash + git + perl only):
   - `git merge-base --is-ancestor EV H` else rc 2 `not-ancestor`.
   - `C=$(git rev-list --first-parent --no-merges EV..H)` is exactly one line and
     `git rev-list --parents -n1 C` shows one parent; else `not-one-commit`.
   - `git diff-tree -r --no-renames --name-status C^ C`: each `D` must be under
     `knowledge-base/project/{plans,specs,brainstorms}/` (not under `archive/`) and pair with exactly one `A` by
     the archive mapping (`<kind>/<rest>` ↔ `<kind>/archive/<TS>-<rest>` for a lone file;
     `<kind>/<dir>/<rel>` ↔ `<kind>/archive/<TS>-<dir>/<rel>` for a moved dir), one shared `<TS>` matching
     `^[0-9]{8}-[0-9]{6}$`. Reason rule: any path outside the three KB kinds, or a destination that breaks the
     mapping, is `not-archive-path`; an unpaired `A` that does follow the mapping (no matching `D`) is
     `not-rename`; any `M`/`T`/other status is `not-archive-path`.
   - Per pair: a `.md` pair is equal after both sides have the `(\./|\.\./)*` run right after every `](` stripped
     (one perl substitution applied to both blobs); any other pair is byte-identical. Else `content-change`.
     `rewrites=` counts `.md` pairs whose raw bytes differ.
   - Last stdout line `ARCHIVE_COMMIT_PURE=1 commit=<sha> renames=<N> rewrites=<M>` (rc 0) or
     `ARCHIVE_COMMIT_PURE=0 commit=<sha|-> reason=<token>` (rc 1); rc 2 for `usage|not-ancestor|git-error`.
     `--help` prints the contract, including the token list.
   - Link it from `plugins/soleur/skills/archive-kb/SKILL.md` as
     `[archive-commit-check.sh](./scripts/archive-commit-check.sh)` with one sentence.
3. Registration: add `plugins/soleur/skills/archive-kb/scripts/archive-commit-check.sh` to
   `AFFECTED_PLUGINS_SOLEUR_SKILLS_ARCHIVE_KB_TEST_ARCHIVE_KB_PARTIAL_RUN_TEST_SH_PATHS` in
   `scripts/lib/test-affected-paths.sh`; re-measure the suite's `scripts/suite-durations.tsv` row only if it moves
   materially. No other registration surface changes (the suite is already registered).
4. review-evidence-comment.md (prose only; the arm-check code block is unchanged):
   - The refusal sentence becomes: "On an `ARM_CHECK refused` line, first try the archive-commit bullet below;
     otherwise run `soleur:review`, which posts fresh evidence, then run the check again."
   - One bullet directly after the main-sync bullet: ship Phase 6.45's archive commit lands after the evidence
     head and refuses the check. In the next call, run the checker with the refusal line's `evidence=` value and
     the PR head read in that call; on `ARCHIVE_COMMIT_PURE=1`, post a new comment that copies the latest
     evidence line with only `head=` changed to the marker's commit, plus the marker line, then re-run the arm
     check; on anything else run `soleur:review`. Same "Not covered" limit as the main-sync bullet (a merge and
     its conflict resolution pass unchecked). One Bash call:

     ```bash
     M=$(bash "${CLAUDE_PLUGIN_ROOT}/skills/archive-kb/scripts/archive-commit-check.sh" "<evidence= value>" "$(gh pr view PR_NUMBER --json headRefOid --jq .headRefOid)" | tail -1) \
       && C=$(sed -n 's/^ARCHIVE_COMMIT_PURE=1 commit=\([0-9a-f]*\) .*/\1/p' <<<"$M") && [ -n "$C" ] \
       && L=$(gh pr view PR_NUMBER --json comments --jq '[.comments[].body|select(test("^\\s*review-evidence:";"i"))]|last|split("\n")[0]') \
       && gh pr comment PR_NUMBER --body "$(sed "s/head=[0-9a-f]*/head=$(git rev-parse --short "$C")/" <<<"$L")
     $M" || echo "ARCHIVE_ROUTE refused: ${M:-checker did not run}; run soleur:review"
     ```

     The arm check still decides: the new comment only names a head, and the next arm-check call re-reads
     everything from GitHub.

### Phase 4 — queue position in the `--queue-state` answer (item 4, sync side)

1. RED in `plugins/soleur/test/sync-pr-behind.test.sh`: the gh mock drops `.mergeQueueEntry.position` unless the
   query text contains `position` (so a GREEN that forgets the field fails); rows: a queued answer ends
   ` pos=3`; a not_queued answer ends ` pos=-` (CTO G1); a query lacking `position` yields ` pos=-` for a queued
   PR (mock-gap row); `dq_candidate` still reads a not_queued + `removal=none pos=-` PR as not dequeued
   (`--step` row). Update the end-anchored `removal=…$` pins to the new last token.
2. GREEN in `plugins/soleur/scripts/sync-pr-behind.sh`: `mergeQueueEntry { state position }`; `jqp` appends
   `+ " pos=" + ((.mergeQueueEntry.position // "-") | tostring)` after the removal clause; the three 4-field
   reads become `read -r v st am rm _` / `read -r verdict st am rm _`; the `usage` `--queue-state` line, the
   `queue_state_read` comment, and the output-shape sentences in ready-run-wait.md and merge-queue-dequeue.md
   name the `pos=` token. No new flag.
3. Fixture mocks in `ship-phase-7-poll-fixtures.test.sh`: `GQL_GH`/`QGH` serve nested `mergeQueueEntry` with
   `"position":N` (dropped unless the query names `position`), and a `MOCK_QPOS_SEQ` knob changes it between
   reads. Re-pin the rows matching `\(dequeued OPEN armed removal=…\)` (scenario 19 and its sibling) to include
   ` pos=-`.

### Phase 5 — the poll fence (items 4 and 5), ship first, then the merge-pr mirror

0. Byte plan first: draft the new fence in the scratchpad, measure the delta against the current block with
   `wc -c`, and pick trims that cover it plus ≥ 50 bytes, before touching ship/SKILL.md. Trim pool (fence
   comments no test pins; re-verify by grepping the fixture for each): the "Worktree precondition" comment,
   the "BEHIND cap exhausted" comment, the required-check scan comment, the auto-sync comment. If the pool
   cannot cover it, stop and ask the CTO agent (extracting the loop into a script is an architecture change).
1. RED fixture rows (all through `run_scenario_both`):
   - Q13 (item 4): `QGH` with `MOCK_RULES=queue`, `MOCK_ARMED=true`, `MOCK_CHECKS=pending`,
     `MOCK_GQL_SEQ=queued`, `MOCK_MSS=UNKNOWN`, `MOCK_MERGED_AT=31` → state lines at exactly `[1/90]`,
     `[4/90]`, `[16/90]` (the first queue read is at tick 5, after that tick's print) and none at
     `[7|10|13|19|22|25|28/90]`; exactly one `[ship.phase7.queued]` line, carrying `pos=`; then `MERGED`.
   - Q13b: Q13 with `MOCK_QPOS_SEQ=3,2` → exactly two queued lines, the second with `pos=2`.
   - Q13c: `MOCK_GQL_SEQ=queued,not_queued` with `removal=none` (no dequeue), non-BEHIND `MOCK_MSS` → a state
     line at `[13/90]` (back to every 3rd tick), no `[ship.phase7.dequeued]`, no `removed`.
   - H4a: new per-tick knob `MOCK_PV_FAIL_TICKS=1` with `MOCK_MSS=CLEAN`, `MOCK_MERGED_AT=4` → one
     `fetch-error: gh: HTTP 502` line, then `[2/90]` and the merge; poll does not break on the failure.
   - H4 (three failures): `MOCK_PV_FAIL=502` → three `fetch-error: gh: HTTP 502` lines, the last line of the run
     is the `[3/90]` fetch-error line, no `[4/90]`, never the hint. H4b/H4d/H4e keep their hint-exclusion and rc
     assertions, re-shaped to three failures (forbid `\[4/90\]`).
   - H4c: post-sync re-read fails and every later read fails → `[1/90]` post-sync fetch-error line printed by the
     post-sync site, `[2/90]` and `[3/90]` fetch-error lines, break with no `[4/90]` (a separate counter would
     reach `[4/90]`).
   - H4f: `MOCK_PV_FAIL_TICKS=1,2,4,5`, `MOCK_MSS=CLEAN`, `MOCK_MERGED_AT=7` → reaches MERGED (counter resets on
     success).
   - Update `WANTH` for the new H rows.
   - Static checks per block (census, not one spelling): exactly 1 line in the block matching
     `gh pr view .*--json [a-zA-Z,]*\bstate\b` (inside `st_read`), 1 `st_read() {` definition, exactly 2 call
     lines matching `(^|[;{[:space:]])st_read(;|[[:space:]]*$)`; `n_redir` 2 → 1. Parity tokens: add `st_read`,
     `(( fe >= 3 )) && break`, `hb=15`, `"$qs" != "$qlast"`; replace the old `'|| s="fetch-error: $(gh_err_line $?)"'`
     token if its spelling moves. The `--fence` probe and its rows 13/13d are unchanged (G2).
2. Fence changes (both blocks, identical code):
   - Init beside the `QUEUE_RULE=0;…` line: `qs=""; qlast=""; fe=0`, and drop `queued_reported=0`.
   - `st_read() { s=$(gh pr view "$PR" --json state,mergeStateStatus --jq '"\(.state) \(.mergeStateStatus)"' 2>"${GH_ERR:-/dev/null}") || s="fetch-error: $(gh_err_line $?)"; if [[ "$s" == fetch-error* ]]; then fe=$((fe+1)); else fe=0; fi; }`
     defined once before the loop (`$?` read inside the capture's own `||`).
   - Per tick: `st_read`; `hb=3; [[ "$QUEUE_RULE" -eq 1 && "$qs" == queued* ]] && hb=15`; print when
     `[[ "$s" != "$prev" || "$s" == fetch-error* ]] || (( i % hb == 1 ))`; then
     `[[ "$s" == MERGED* || "$s" == CLOSED* ]] && break; (( fe >= 3 )) && break`.
   - Queued line: `[[ "$QUEUE_RULE" -eq 1 && "$qs" == queued* && "$qs" != "$qlast" ]] && { qlast="$qs"; echo … ($qs) …; }`
     (its text unchanged otherwise; re-prints when the position, armed bit or removal token changes — the queue
     entry's own state is not in `$qs`). An older sync copy prints no `pos=`; the line still prints (G2).
   - Post-sync re-read (exit-0 arm of the sync case):
     `st_read; [[ "$s" == fetch-error* ]] && echo "$(date +%H:%M:%S) [${i}/${MAX_POLL_MIN}] PR $PR ${s}"; [[ "$s" == MERGED* || "$s" == CLOSED* ]] && break; (( fe >= 3 )) && break ;;`
   - The timeout tail's plain `--queue-state` call is unchanged.
   - Apply the trims from step 0 in the same edit; run `lint-skill-body-budget.py` in the same Bash call.
3. Prose (ship/SKILL.md after the fence): "Each event (first tick, state change, heartbeat every 3rd poll, every
   15th while queued) …"; replace the `fetch-error:` sentence with "A single `fetch-error:` line is
   informational; 3 consecutive failed reads (the post-sync re-read counts) break the loop so the outage
   surfaces." "Queue mode": "`[ship.phase7.queued]` once" → "`[ship.phase7.queued]` (with `pos=`; again when the
   queue answer changes)". merge-pr §5.2 prose: the same two facts.

## User-Brand Impact

- **If this lands broken, the user experiences:** a `soleur:ship` or `soleur:merge-pr` run whose Phase 7 poll
  ends early, never ends on a dead API, or goes quiet in the merge queue; a `wait-ready-run` that reports
  `conflicting` on a mergeable PR; or a Review-Evidence comment re-posted for a commit that was not a pure
  archive move (the plugin's own pipeline running on a user's repository).
- **If this leaks, the user's workflow is exposed via:** an auto-merge armed over an unreviewed commit if the
  archive checker accepted a non-archive change. The arm check itself is unchanged, and the checker fails closed
  on any path, content or commit-count mismatch.
- **Brand-survival threshold:** `none` — threshold: none, reason: internal ship-pipeline tooling with no user
  data, credentials or production surface; every new arm fails closed or toward today's behaviour.

## Observability

```yaml
liveness_signal:
  what: "stdout markers read by the agent and streamed by the Monitor tool: SOLEUR_CI_WAIT_READY_RUN reason=conflicting, ARCHIVE_COMMIT_PURE=<0|1>, and the Phase 7 poll's [i/90] state, fetch-error and [ship.phase7.queued] (… pos=N) lines"
  cadence: "per invocation (wait, checker); per poll tick (Phase 7, one tick per 60 s)"
  alert_target: "the agent session running soleur:ship / soleur:merge-pr (Monitor notification per stdout line)"
  configured_in: "plugins/soleur/scripts/ci-head-verdict.sh (wait_marker), plugins/soleur/skills/archive-kb/scripts/archive-commit-check.sh, plugins/soleur/skills/ship/SKILL.md phase-7-poll-block"
error_reporting:
  destination: "stdout marker lines plus process exit codes on the operator's own CLI (plugin code; observability layer 7: no Sentry on a customer's self-hosted CLI)"
  fail_loud: "wait exit 1 reason=conflicting; checker rc 1 ARCHIVE_COMMIT_PURE=0 reason=<token> or rc 2 reason=usage|not-ancestor|git-error; the evidence route prints ARCHIVE_ROUTE refused; poll prints every fetch-error line and its last line is the 3rd consecutive one"
failure_modes:
  - mode: "wait-ready-run on a dirty PR"
    detection: "SOLEUR_CI_WAIT_READY_RUN result=fail reason=conflicting on the first post-ready poll"
    alert_route: "agent follows the ready-run-wait.md conflicting row (merge, push, verdict)"
  - mode: "archive commit carries non-archive content"
    detection: "ARCHIVE_COMMIT_PURE=0 reason=<token>, rc 1, then ARCHIVE_ROUTE refused"
    alert_route: "agent runs soleur:review (review-evidence-comment.md bullet)"
  - mode: "chronic GitHub API outage during Phase 7"
    detection: "three consecutive [i/90] PR N fetch-error: <gh error> lines, the last line of the poll"
    alert_route: "agent surfaces the outage named on the last fetch-error line"
  - mode: "tsc gate cannot read the diff"
    detection: "git diff rc above 1, so the tsc block runs tsc rather than printing tsc skipped"
    alert_route: "agent reads tsc's own result"
logs:
  where: "the Monitor tool's output file and the session transcript"
  retention: "the session's lifetime (transcript retained per Claude Code settings)"
discoverability_test:
  command: "bash plugins/soleur/skills/archive-kb/scripts/archive-commit-check.sh --help"
  expected_output: "ARCHIVE_COMMIT_PURE"
```

## Guard Contract

### Guard 1 — archive-commit purity checker

**Property.** `ARCHIVE_COMMIT_PURE=1` is printed only when the first-parent non-merge range `EV..H` holds
exactly one single-parent commit C whose every change is an archive-kb move of a KB artifact, each `.md` pair
equal after `](`-prefix normalization and every other pair byte-identical.

**Assembly.** One chokepoint: the checker's final verdict line, reached only after four sequential gates —
ancestry, commit count (`--first-parent --no-merges` + parent count), path pairing (every `diff-tree
--no-renames` entry paired by the archive mapping with one `^[0-9]{8}-[0-9]{6}$` timestamp), and content.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Content gate always passes (drop the compare) | RED (A2, A8) |
| 2 | Checker prints `ARCHIVE_COMMIT_PURE=1` before any gate (zero pairs checked still "pure") | RED (A3, A7) |
| 3 | Path gate stops after the first compliant pair | RED (A3) |
| 4 | Count without `--no-merges` (a later main-sync merge counts) | RED (A5) |
| 5 | Parent check dropped (C itself a merge) | RED (A5b) |
| 6 | Timestamp pattern loosened to any digits (`[0-9-]+`) | RED (A6) |
| 7 | Normalization strips more than the `(\./|\.\./)*` run (e.g. the whole link target) | RED (A2 variant with a changed link target) |

Harness rows: (H1) an empty range (fixture commit identical to EV) must RED via A1's `renames=4`; (H2) A1b is
the must-PASS non-canonical input; (H3) the suite's `PASS + FAIL == cases` conservation and row floor are
literals. **Anchor.** The checker reads only git objects the commit carries; a weakening must edit the checker
or the suite, both in the required CI shard.

### Guard 2 — conflicting arm in `wait-ready-run`

**Property.** When the ready event is visible and no post-T run exists for the head, a `dirty` PR ends the wait
on that poll with exit 1 and `reason=conflicting`; any other state keeps today's behaviour.

**Assembly.** One site: `wait_once()`'s no-run branch, after the ready-event test; `cmd_wait` maps return 2 to
`wait_marker fail; exit 1`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the dirty arm (M132) | RED (W16) |
| 2 | Arm inserted ahead of the ready-event test (M133) | RED (W16d) |
| 3 | Arm fires even with a run present | RED (W16c) |

Harness rows: W16b is the must-PASS non-canonical input (clean → today's `no-run` after the full budget); the
suite's `MIN_MUTANTS` floor counts the new mutants.

### Guard 3 — consecutive fetch-error counter in the Phase 7 poll

**Property.** The poll exits on a failed state read only when it is the third consecutive failed read
(post-sync re-reads included), and every failed read is printed once.

**Assembly.** One chokepoint: `st_read`, the only state read in each fence (census: one `gh pr view … state`
line per block, two call sites), owning the counter; the break test follows each call site. Two fences —
every row runs both.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Break threshold 3 → 1 | RED (H4a, H4f) |
| 2 | Counter never resets on success | RED (H4f) |
| 3 | Post-sync call site keeps its own break-on-first-failure (or its own counter) | RED (H4c) |
| 4 | A third state read added outside `st_read`, any `--json` spelling | RED (static census) |
| 5 | Print condition loses the `fetch-error*` arm | RED (H4: three lines expected) |
| 6 | Fix applied to ship's fence only | RED (every row's `:merge-pr` half; parity tokens) |

Harness rows: H4f is the must-PASS non-canonical input; `run_scenario`'s `X_STATE_SHAPE` check requires ≥ 1
state line, so "every line matches" cannot pass on zero.

### Guard 4 — queue heartbeat cadence

**Property.** While the latest queue read says `queued` (queue rule on), state lines appear only on a change or
every 15th tick; otherwise every 3rd tick; the queued line re-prints exactly when the queue answer changes.

**Assembly.** The print condition and the queued-line condition, one each per fence; `hb` is set from `$qs`
immediately before the print.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `hb=15` → `hb=3` | RED (Q13: line at `[7/90]`) |
| 2 | No heartbeat while queued (`hb` huge) | RED (Q13: `[16/90]` missing) |
| 3 | `hb` latched (never returns to 3) | RED (Q13c: `[13/90]` missing) |
| 4 | Queued line printed once only | RED (Q13b: 2 lines expected) |
| 5 | Queued line printed every read | RED (Q13: exactly one) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] 13543-wait-ready-run-conflicting — … set WAIT_REASON=conflicting and return terminal (2), like awaiting-approval. Add `conflicting` to the reason enum (header + usage). Add an `exit 1, conflicting` row … and have the no-run row run verdict first. Tests: W16 … + companion clean row + a mutant dropping the dirty arm" | Phase 1 | mapped |
| 2 | "[brief] 13543-pre-ready-tsc-gate — ready-run-wait.md line 21: split `tsc --noEmit && vitest ...` into the always-run repo-wide vitest pair and a tsc line gated on a diff predicate … with a visible skip line and a one-sentence reason; tsc under load gets its own Bash call (rc 124 = unmeasured). Update any test pinning that text." | Phase 2 | mapped |
| 3 | "[brief] 13543-archive-commit-evidence — RULED option (b): a deterministic predicate in script form … Add one bullet beside the main-sync bullet … NO pointer in ship/SKILL.md. Tests: pure archive qualifies (replay of commit 0419a90bf1's shape), an added prose line does not, an unrelated staged KB file does not." | Phase 3 | mapped |
| 4 | "[brief] 13543-phase7-queue-heartbeat-wakeups … print state lines only on change or every 15th tick; non-queue keeps i % 3 == 1; queue position on the [ship.phase7.queued] line, re-printed on position change, using the existing --queue-state read. Update the \"heartbeat every 3rd poll\" prose. Fixture row … (30 queued ticks -> <=3 state lines + 1 queued line)." | Phases 4-5 | mapped |
| 5 | "[brief] 13543-phase7-fetch-error-tolerance — … count consecutive state-read fetch-errors (reset on success), print each, break at 3; MERGED/CLOSED still break at once; RULED: the post-sync BEHIND re-read site routes through the same counter. Restore chronic-only prose. Split fixture H4 …" | Phase 5 | mapped |
| 6 | "[brief] ship/SKILL.md is at 273855 of 273955 bytes — items 4 and 5 must be funded by trims in the same edit; run lint-skill-body-budget.py with each edit." | Phase 5 steps 0 and 2 | mapped |
| 7 | "[brief] Ship and merge-pr poll mirrors must stay in parity" | Phase 5 (both fences, parity tokens) | mapped |
| 8 | "[proposal sk-phase7-queue-heartbeat-cadence] align MAX_POLL_MIN with the Monitor's 30m expiry" | — | descoped — justification: approved only as a duplicate implemented by the 13543 body, which lacks it; CTO F6; tracked #13583 |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ci-head-verdict.sh arm + W16/W16b + M132 | ask 1 | asked |
| W16c/W16d, M133 | — | inferred — justification: Guard 2 rows 2-3 (a one-mutant battery cannot see a hoisted or over-broad arm) |
| ready-run-wait.md Outcomes + guard block | asks 1-2 | asked |
| archive-commit-check.sh, rows A1-A3 | ask 3 | asked |
| rows A1b, A4-A8, A10, affected-paths entry, archive-kb SKILL.md link | — | inferred — justification: Guard 1 mutation rows (fail-closed gates), the affected-paths CI selector, and the skill-compliance link rule |
| review-evidence-comment.md bullet + refusal sentence | ask 3 | asked (refusal sentence: inferred — justification: an agent reading top-down would otherwise reach `soleur:review` before the bullet) |
| sync-pr-behind.sh `pos=` token + its tests + output-shape docs | ask 4 ("queue position on the [ship.phase7.queued] line … using the existing --queue-state read") | asked (mechanism ruled by CTO G1) |
| ship/merge-pr fence + prose edits | asks 4-7 | asked |
| `st_read` refactor | — | inferred — justification: CTO F4; one counter site for the ruled shared counter, and it funds bytes (ask 6) |
| Fence comment trims | ask 6 | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur/scripts`, `plugins/soleur/skills` (ship, merge-pr, review,
  archive-kb), `plugins/soleur/test` + `scripts/lib`
- Planned files: 16 | Estimated changed lines: ~520
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (the operator asked for ONE PR)

## Files to Edit

- `plugins/soleur/scripts/ci-head-verdict.sh`
- `plugins/soleur/test/ci-head-verdict.test.sh`
- `plugins/soleur/skills/ship/references/ready-run-wait.md`
- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`
- `plugins/soleur/skills/review/references/review-evidence-comment.md`
- `plugins/soleur/skills/archive-kb/SKILL.md`
- `plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh`
- `scripts/lib/test-affected-paths.sh` (and `scripts/suite-durations.tsv` only if the suite's time moves)
- `plugins/soleur/scripts/sync-pr-behind.sh`
- `plugins/soleur/test/sync-pr-behind.test.sh`
- `plugins/soleur/skills/ship/SKILL.md`
- `plugins/soleur/skills/merge-pr/SKILL.md`
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`

## Files to Create

- `plugins/soleur/skills/archive-kb/scripts/archive-commit-check.sh`

## Open Code-Review Overlap

None (checked all 100 open `code-review` issues against every planned path).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled F1-F8 and re-ruled G1-G6 after plan review (decision-challenges.md). Plan review
panel: DHH, Kieran, code-simplicity, CTO (devex lens); scoped advisor consult. Pipeline-internal tooling; no
product, legal, marketing, finance, sales, support or operations surface. No UI file in the Files lists (the
Product/UX gate does not fire). No infrastructure, persistent store, regulated data, new autonomous task
surface or architectural decision (the change extends existing contracts in place).

## Acceptance Criteria

- [ ] AC1 `bash plugins/soleur/test/ci-head-verdict.test.sh` passes with rows W16, W16b, W16c, W16d and mutants
  M132-M133 killed; W16 shows `reason=conflicting`, rc 1, 1 poll.
- [ ] AC2 `bash plugins/soleur/scripts/ci-head-verdict.sh --help | grep -c conflicting` prints ≥ 1 (run as a
  capture, not `grep -q`), and the header's wait reason enum names `conflicting`.
- [ ] AC3 ready-run-wait.md `## Outcomes` has an `exit 1, \`conflicting\`` row whose Do cell says never
  `--undo`, and the `no-run` row's Do cell starts with running `verdict`.
- [ ] AC4 `grep -c 'tsc --noEmit &&' plugins/soleur/skills/ship/references/ready-run-wait.md` prints 0;
  `grep -c 'bunx tsc --noEmit' …` prints ≥ 1; the file contains `tsc skipped:` and `rc 124`. The predicate gives
  rc 0 on `85543cf3b7^ 85543cf3b7`, rc 1 on `a4f8275875^ a4f8275875`, and rc > 1 on a missing ref.
- [ ] AC5 `bash plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh` passes, including A1-A10
  (A1 `ARCHIVE_COMMIT_PURE=1`; A2 and A3 `ARCHIVE_COMMIT_PURE=0`), and
  `git diff --quiet origin/main...HEAD -- plugins/soleur/skills/archive-kb/scripts/archive-kb.sh` exits 0.
- [ ] AC6 `git diff origin/main...HEAD -- plugins/soleur/skills/review/references/review-evidence-comment.md`
  has no removed line from the `EV=` arm-check code block; the file has one new bullet after the main-sync
  bullet naming `archive-commit-check.sh`, `ARCHIVE_COMMIT_PURE=1` and `soleur:review`;
  `grep -c archive-commit-check plugins/soleur/skills/ship/SKILL.md` prints 0.
- [ ] AC7 `bash plugins/soleur/test/sync-pr-behind.test.sh` passes, including the `pos=3`, `pos=-` and
  mock-gap rows.
- [ ] AC8 `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` passes for both fences, including Q13
  (state lines exactly at `[1/90]`, `[4/90]`, `[16/90]`; one `[ship.phase7.queued]` line with `pos=`), Q13b,
  Q13c, H4a, H4, H4b/H4d/H4e, H4c, H4f and the static census.
- [ ] AC9 `grep -c 'every 15th while queued' plugins/soleur/skills/ship/SKILL.md` ≥ 1;
  `grep -c '3 consecutive failed reads' plugins/soleur/skills/ship/SKILL.md` ≥ 1;
  `grep -cE 'ship\.phase7\.queued\]` (prints )?once' plugins/soleur/skills/ship/SKILL.md plugins/soleur/skills/merge-pr/SKILL.md`
  prints 0 for each file.
- [ ] AC10 `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` passes and
  `wc -c < plugins/soleur/skills/ship/SKILL.md` ≤ 273905 on the head that is readied.
- [ ] AC11 `bash scripts/lint-orphan-test-suites.sh` and `bash scripts/guard-vacuity-floor.test.sh` pass.
- [ ] AC12 `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0.

## Test Scenarios

- `ci-head-verdict.test.sh`: dirty/no-run → conflicting in 1 poll; clean/no-run → no-run after the budget;
  dirty + run → run-created; dirty before the ready event → no-ready-event.
- `archive-kb-partial-run.test.sh`: pure archive (0419a90bf1 shape) and a link-free lone plan qualify; archive
  then main-sync merge qualifies; prose line, unrelated staged file, two commits, commit-merge-commit, wrong
  timestamp shape, never-committed artifact, changed non-`.md` byte do not; usage and non-ancestor.
- `sync-pr-behind.test.sh`: `pos=N` on queued, `pos=-` on not_queued, `pos=-` when the query lacks `position`;
  `dq_candidate` unchanged.
- `ship-phase-7-poll-fixtures.test.sh`: queued cadence (exact ticks), position re-print, dequeue-free return to
  every 3rd tick; fetch-error 1 / 3 / post-sync / reset; census; every existing row green on both fences.

## Dependencies & Risks

- Open PR #13545 edits the same `[ship.phase7.queued]` echo and the merge-pr mirror: whichever lands second
  re-runs the poll fixture after rebasing, not only the text merge.
- ship/SKILL.md has 100 bytes of headroom: Phase 5 step 0 settles the trims before any fence edit.
- Existing rows pinning the dequeued line's `($qs)` or an end-anchored `removal=…` change with `pos=`; re-pin
  them explicitly, never loosen a regex.
- `MergeQueueEntry.position` base (0 or 1) is unverified: print `pos=N` raw.
- The suites are long-running: run them with a Bash timeout and bounded output.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold
  will fail `deepen-plan` Phase 4.6.
- `gh_err_line $?` must stay inside the `|| s=…` of the capture itself, so it reads gh's rc, not the function's.
- `(( fe >= 3 )) && break` is errexit-safe only as an `&&` list; never a bare `(( … ))` statement.
- `qs` is assigned only on the every-5th-tick read when `$s` is `OPEN*`; a failed read leaves `qs=""` (the
  `|| true` capture), which drops `hb` back to 3 — the safe direction.
- The archive checker pairs by path mapping, never by `-M` similarity (a heavily linked plan can fall below the
  threshold).
- `sync-pr-behind.sh` adds a token to a line other repos' hooks may parse; the only in-repo 4-field reads are
  the three it owns, all sunk with `_` (CTO G1 census).
