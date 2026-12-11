---
title: "fix(hooks,ship,review,postmerge,retro): apply the eight approved r13707 retrospective proposals"
date: 2026-12-09
slug: fix-hooks-ship-review-r13707-retro-proposals
branch: feat-one-shot-r13707-retro-proposals
issue: none
pr: 13813
type: fix
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

> Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** Decisions (D1, D2, D5), Phases 1-4 and 6, Files, Observability, Guard Contract
(Guard 4 added), Scope Check, Acceptance Criteria, Test Scenarios, Sharp Edges.
**Passes run:** deepen-plan halt gates 4.6-4.13 run mechanically (4.7 fixed: `expected_output` was
prose); verify-the-negative pass; post-edit self-audit; `soleur:engineering:review:security-sentinel`;
`soleur:engineering:review:test-design-reviewer`; three CTO rulings (D1-amend, D5-amend, D5-script);
live checks of every cited PR, issue and rule id.

### Key Improvements
1. **P2 guard is now a closed shape list.** The security pass broke the six-condition design four more
   ways (a `<<` inside a comment or string, a partly quoted delimiter, launcher-list gaps, gh aliases);
   D1-amend replaces it with an exact opener regex, first-exact-terminator bodies, a residue command-word
   allowlist and metacharacter refusals, all failing closed, with rows F18a-f and F19a-e.
2. **Postmerge classification is tested code.** `plan-agent-steps.sh --list` decides which plan lines
   may run (marker opt-in `# postmerge-safe`, metachar and flag refusals, `gh api` write flags, in-tree
   regular files only) with its own suite PS1-PS15; Phase 5.85 executes `run` lines byte-identical.
3. **The post-merge block itself would have failed twice:** its rationale named the guarded spelling
   (denied by the hook) and carried `(`/`;` (refused by the classifier). Both are fixed, and the queue is
   reached through `<MAIN_ROOT>`.
4. **Tests made RED-first and mutant-killing:** GQ4 exact-line assertion, GQ6 non-UTF-8, S1 call
   recorder with a positive control, Guard 2 row (b) `--squash --auto`, exact count pins.

### New Considerations Discovered
- The poll fixture has no recording gh stub; S1 must add one.
- `changed-path-readers.test.sh` censuses every new `git diff --name-only` reader, so the classifier
  uses the converted three-flag form or `changed-paths.sh`.
- Two `retrospective-redact.sh` rc=2 lines echo caller argv; content refusals at rc 2 are fixed strings.

## Overview

One PR implements the eight operator-approved retrospective proposals whose ids start with `r13707-`.
They came out of the session that shipped PR #13707 and cover three themes: messages that hide their
cause (two merge-gate refusals, the pkill `-f` arm, the redaction gate in `proposal-queue.sh`), rules
that do not survive a compaction (the Phase 7 `shard_red` line, a learning about the 20,000-character
skill re-injection cutoff, and seat reports that flood the lead's context), and a post-merge step that
was deferred until its worktree was gone (postmerge must run a plan's agent-run post-merge steps).

Draft PR #13813 already exists for this branch. No issue is cited; the proposals are the source of
truth (`/data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals/r13707-*.md`, gitignored,
main checkout only). All eight are `status: approved` (decided 2026-12-09T08:16Z, one-PR instruction
in their `decision_rationale`).

| # | Proposal id | Category | Primary target |
|---|---|---|---|
| P1 | `r13707-merge-gate-refusal-names-bare-disarm` | rule | `.claude/hooks/pre-merge-rebase.sh`, `.claude/hooks/ship-unpushed-commits-gate.sh` |
| P2 | `r13707-pgrep-f-arm-search-literal-hint` | rule | `.claude/hooks/pkill-self-match-guard.sh` |
| P3 | `r13707-redaction-gate-names-cause-and-apply-prints` | skill | `session-retrospective-compound/scripts/proposal-queue.sh`, `retrospective-redact.sh` |
| P4 | `r13707-test-queue-gate-cause-and-apply-stdout` | test | `session-retrospective-compound/test/proposal-queue.test.sh`, `retrospective-redact.test.sh` |
| P5 | `r13707-shard-red-line-names-disarm-first` | skill | `ship/SKILL.md` Phase 7 poll echo + `merge-pr/SKILL.md` mirror |
| P6 | `r13707-seat-report-size-cap` | agent | `review/SKILL.md`, `review/references/risk-tier-and-fix-rounds.md` |
| P7 | `r13707-postmerge-runs-plan-agent-steps-before-handoff` | workflow | `postmerge/SKILL.md` |
| P8 | `r13707-learning-skill-tail-lost-after-compaction` | learning | new `knowledge-base/project/learnings/2026-12-09-after-compaction-only-the-first-20000-characters-of-a-skill-come-back.md` |

P3 and P4 are one change (code + its tests) and land in the same commit.

## Research Reconciliation — Proposal vs. Codebase

| Proposal claim | Reality on origin/main (5cdaf6959a) | Plan response |
|---|---|---|
| P8/P5: skill sizes work 358,854, review 475,920, ship 273,868, preflight 120,531 chars | `wc -c` matches all four exactly | Cite as measured |
| P5: the 4a disarm rule sits ~234,000 chars into ship | The anchor `Before 4a edits any file` exists in `ship/SKILL.md`, far past the 20,000-character cutoff | Cite by content anchor, not offset |
| P6: "the seat-brief template the lead pastes into each Agent spawn" | No literal template block exists. Three conflicting seat-report file conventions do: scratchpad + `WROTE <path>` (review Sharp Edge "A long-running seat can return an EMPTY final result"), `/var/tmp/review-<pr>-<seat>.md` (risk-tier-and-fix-rounds.md "Persist every seat's first-panel report"), and the proposal's `<run-dir>/seats/<seat>-<sha7>.md` | One convention, ruled by CTO (Decision D3) |
| P6: add text to review/SKILL.md | `skill-body-budget.json` ceiling 475,921, file 475,920: **1 byte headroom**; the ceiling is read from the merge base and cannot be raised in this PR | Net change to review/SKILL.md must be <= +1 byte (D3) |
| P5: change the echo tail | ship ceiling 273,955, file 273,868: **87 bytes headroom**; the new echo (with the `ts=` split) adds +222 bytes (measured) | Pay for it inside ship/SKILL.md (D4) |
| P7: postmerge "Sharp Edges" | postmerge has no Sharp Edges section (Notes / Graceful Degradation); budget 48,000 vs 41,260 | New Phase 5.85 only (the Notes bullet was cut at plan review, R3) |
| P2: arm 2 strips heredocs via `strip_heredocs` | True (`readonly_arm`); `incidents.sh` is sourced lazily inside `readonly_arm` only, so the `-f` arm has no `strip_heredocs` today; that stripper's `(.*?)` capture and `\2\b` terminator are unsafe for a signalling arm (measured) | A self-contained guard-local helper with its own exact-terminator matcher; fail closed (D1-amend) |
| P3: rc=2 is configuration, rc=1 is content | Mostly: stage-1 Python uncaught exception exits 1; a missing `python3` exits 127 (`exit "$stage1_rc"`); a signal is a negative returncode; rc=0 with no output file also hits the branch | rc taxonomy ruled by CTO (D2) |
| P1: deny text never mentions the disarm form | True at `pre-merge-rebase.sh` (`Uncommitted changes detected. Commit before merging.`) and `ship-unpushed-commits-gate.sh` (`... before queuing auto-merge.`) | Append the sentence, logic unchanged |

## Research Insights

**Premise Validation.** All eight proposals read in full; all `status: approved`. Merge of #13707
confirmed (`mergedAt 2026-12-09T02:52:50Z`); the `apply` verb exists on origin/main
(`proposal-queue.sh` `elif subcmd == "apply"`). Every cited file and symbol exists:
`merge_disarm_only` (`.claude/hooks/lib/incidents.sh`), `strip_heredocs` (same lib), `scrub_file`
(`proposal-queue.sh`), the `REDACT_ENGINE` default (`retrospective-redact.sh`, anchor
`REDACT_ENGINE="${SOLEUR_REDACT_ENGINE_PATH`), the
`[ship.phase7.shard_red]` echo in both poll blocks, and the S1 row and shard-shape regex in
`ship-phase-7-poll-fixtures.test.sh`. Umbrella #13490 (five more gates refuse a disarm) is OPEN and stays
out of scope. Collision precheck for #13490 / #13707: no open PR names them; one foreign `test-all.sh`
run (another worktree) is live, so the work phase must not start a full-gate run concurrently.
**Open draft PR #13709** (branch `feat-one-shot-13602-merge-pr-phase7-line-split`) edits five of this
plan's files: `pre-merge-rebase.sh` (+ test), `merge-pr/SKILL.md`, `postmerge/SKILL.md`,
`risk-tier-and-fix-rounds.md`, and `ship-phase-7-poll-fixtures.test.sh`. Whichever PR merges second
rebases; every edit here is a localized line or an appended paragraph, so the rebase is mechanical.
13709 moves a session-hold gate above the disarm early exit in `pre-merge-rebase.sh`; our edit is the
downstream uncommitted-changes deny and does not interact.

**Property List.**

- PL1: An agent refused while disarming learns from the refusal itself that a bare disarm passes (P1).
- PL2: Prose naming the flagged spelling inside a sink-owned quoted heredoc body is not mistaken for
  running it; a quoted search literal is still refused, and the refusal teaches the bracket form (P2).
- PL3: A redaction-gate failure names its cause when the cause is configuration, and never forwards
  content-derived text (P3).
- PL4: `apply` prints a checkable result line (P3).
- PL5: Each of PL3/PL4 has a test that is RED on origin/main and GREEN after (P4).
- PL6: The disarm-before-edit rule reaches the agent through the poll output, which survives
  compaction (P5).
- PL7: Seat and fix-agent replies to the lead are bounded; full findings live in a file (P6).
- PL8: A plan's agent-run post-merge steps run while a full tree of the merge commit exists, with a rc
  per step (P7).
- PL9: The 20,000-character re-injection cutoff and its consequence are recorded (P8).

**Cut List.**

- P6 "findings to `<run-dir>/seats/<seat>-<sha7>.md`" -> PL7 -> three conventions exist; keep ONE, the
  proposal's own run-dir path, and rewrite the `/var/tmp` bullet to it (D3). The new property is the
  size cap.
- P7 "resume line naming a full-tree location" -> PL8 -> kept, but only as the deferral arm of the new
  phase, not a separate mechanism.
- P2 "same executed-heredoc accepted-gap note" -> PL2 -> arm 2's gap is read-only; for a
  process-signalling arm it is a false allow, so the `-f` arm uses a sink allowlist instead (D1).
- Cut at plan review: D2's traceback arm and its GQ3 (Python's uncaught exceptions exit 1, which never
  forwards, and the original GQ3 traceback row is replaced by a fixed-string rc=127 row); the
  review/SKILL.md copy of the seat path (R5 part 2); the postmerge skipped-step follow-through and the duplicate Notes bullet (R3); the "PR worktree
  if it still exists" run location (R2).

**Relevant files (verified).**

- `.claude/hooks/pre-merge-rebase.sh` — disarm pass-through (`if merge_disarm_only "$CMD"; then exit 0`),
  uncommitted-changes deny (`BLOCKED: Uncommitted changes detected. Commit before merging.`).
  Suite `.claude/hooks/pre-merge-rebase.test.sh`: T-D1/T-D2 rows, `EXPECTED_CASES=83`.
- `.claude/hooks/ship-unpushed-commits-gate.sh` — disarm pass-through, deny `... local commit(s) not pushed
  to origin/...`. Suite `.claude/hooks/ship-unpushed-commits-gate.test.sh`: T16/T17 rows,
  `EXPECTED_CASES=49`.
- `.claude/hooks/pkill-self-match-guard.sh` — `-f` trigger `grep -qE "\b(pkill|pgrep)\b[^|;&]*[[:space:]]-[a-zA-Z]*f" <<<"$CMD"`,
  `-f` reason (header: "byte-identical to its pre-#8330 form (plan AC6 diffs the reason string)").
  Suite `.claude/hooks/pkill-self-match-guard.test.sh`: `MIN_ASSERTIONS=139`; D11 pins the -f reason's
  first line; `grep-q-pipe-guard.test.sh` pins this suite at exactly 4 counted pipe hits (`= | 4`).
- `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` — `scrub_file`,
  `apply` (`sys.exit(0)` after `append_audit`). Suite `test/proposal-queue.test.sh`: AP1..AP11, final
  pin `[[ "$passes" -eq 169 && "$fails" -eq 0 ]]`.
- `.../scripts/retrospective-redact.sh` — `REDACT_ENGINE="${SOLEUR_REDACT_ENGINE_PATH:-$SCRIPT_DIR/../../incident/scripts/redact-engine.py}"`,
  message `retrospective-redact: ADR-095 redact-engine.py not found or unreadable`. Suite
  `test/retrospective-redact.test.sh`: final pin `[[ "$passes" -eq 20 ]]`.
- `plugins/soleur/skills/ship/SKILL.md` — poll echo `[ship.phase7.shard_red] check='${n}' — non-required red,
  untrusted name: diagnose only, poll continues`; `PR` is validated bare digits at loop entry
  (`[[ $PR =~ ^[0-9]+$ ]]`); 4a rule `Before 4a edits any file, stop the Phase 7 Monitor ... then disarm`.
- `plugins/soleur/skills/merge-pr/SKILL.md` — mirror of the poll block (same echo).
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` — `X_SHARD_SHAPE` shape regex (`sr_bad=`),
  S1 literal row, fixture PR `4387` (`sed 's/<number>/4387/g'`), `MIN_VERDICTS=3603`;
  `grep-q-pipe-guard.test.sh` pins it at exactly 1 counted pipe hit.
- `plugins/soleur/skills/postmerge/SKILL.md` — phases 1..7; Phase 5.9 artifact schema is closed.
- `plugins/soleur/skills/review/SKILL.md` — `#### Parallel Agents to review the PR:` preamble; Sharp
  Edge "A long-running seat can return an EMPTY final result".
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` — `## Briefing fix agents and
  seats`; bullet "Persist every seat's first-panel report to a file".
- `plugins/soleur/scripts/seat-liveness.sh` — keeps `*.json` records in `$RUN_DIR/seats/`, TTL-sweeps only
  `*.json` / `*.tmp`, so other files there are untouched.
- `plugins/soleur/test/skill-body-budget.json` + `scripts/lint-skill-body-budget.py` — merge-base
  ceilings: ship 273,955, review 475,921, postmerge 48,000. merge-pr is not budgeted.

**Institutional learnings applied.**

- `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`:
  measure the ceiling before writing the prose; a trim must not drop load-bearing conditions.
- `2026-05-15-agents-shrink-cross-ref-sweep-and-byte-math-drift.md`: a byte-budget change needs the
  cross-reference sweep, not only the plan-time number.
- `2026-09-10-my-sanitizer-was-bypassed-by-the-line-above-it.md`: a redaction path is defeated by the
  line that merges streams; keep `capture_output=True` and forward only the rc != 1 arm.
- `2026-07-20-the-fix-for-an-evidence-discarding-gate-discarded-its-evidence.md`: a gate that discards
  its child's stderr hides the cause (the P3 defect itself).
- `best-practices/2026-10-19-a-command-text-scanner-needs-a-tokeniser-and-a-corpus-diff-against-its-predecessor.md`:
  diff the narrowed `-f` scan against the old one over a fixed corpus.
- `2026-10-04-an-allow-list-of-line-shapes-is-not-a-closed-sequence-and-a-text-matching-hook-stops-delegated-agents-silently.md`
  and `best-practices/2026-07-05-composite-safety-hook-authoring-pitfalls.md`: hooks fail soft on an
  optional lib; a test sandbox must copy every sourced lib.
- `2026-10-29-running-review-seats-as-headless-devin-subprocesses.md`: a seat can exit 0 with no
  report; the file mandate is what recovers it.
- `workflow-patterns/2026-09-18-compaction-state-lives-in-the-transcript-not-a-counter-file.md`: nearest
  prior art for P8 (no learning records the 20,000-char cutoff).
- `2026-02-09-worktree-cleanup-gap-after-merge.md`, `2026-02-21-stale-worktrees-accumulate-across-sessions.md`:
  background for P7's reap ordering.

**Functional overlap.** Community registries: no functional match (generic PreToolUse guard packs only).

**CLAUDE.md conventions.** Hooks fail soft on missing libs; tests synthesize fixtures
(`cq-test-fixtures-synthesized-only`); cite content anchors, never line numbers
(`cq-cite-content-anchor-not-line-number`); write failing tests first (`cq-write-failing-tests-before`).

**Live reproduction of P2 during this planning run (2026-12-09).** Appending this plan's next sections
with `cat >> <plan> <<'PLANEOF' ... PLANEOF` was denied by `pkill-self-match-guard.sh` with the `-f` arm's
reason: the quoted heredoc BODY (plan prose naming the flagged spelling) was scanned, and nothing was
executed. The append was redone with the Edit tool. This is the proposal's third denial shape, observed
a fourth time.

## Decisions (technical rulings)

All rulings are persisted as rows in
`knowledge-base/project/specs/feat-one-shot-r13707-retro-proposals/decision-challenges.md`.

- **D1 (P2, executed heredocs; revised).** First ruling (superseded): strip unless the command has a
  shell-heredoc shape (an interpreter denylist). The plan-review advisor and DHH found that denylist
  open-ended, and running `strip_heredocs` on real shapes (2026-12-09, probe built at runtime) measured
  three false allows it would not close:
  (A) `cat > f <<'EOF'; <executed -f line>` - the perl `(.*?)` capture starts right after the delimiter,
  so it blanks the REST OF THE OPENER LINE, which bash executes;
  (B) `cat <<EOF` + `$(<executed -f line>)` + `EOF` - an unquoted delimiter expands the body;
  (C) `cat > x.sh <<'EOF'` + body + `EOF` + `bash x.sh` - write-then-run leaves only `bash x.sh`.
  **Second ruling (plan review, superseded in detail by the deepen amendment below).** Ruled by CTO
  agent, 2026-12-09: a sink allowlist with six conditions (quoted delimiter, clean opener tail, sink
  owner, no launcher word in the `strip_heredocs` residue, no pipe out of the sink, residue no longer
  triggers), fail closed, helper local to the guard, `strip_heredocs` unchanged, P2 in its own commit.
  **Deepen-plan amendment (D1-amend, the ruling the work phase implements).** The security pass probed
  real bash and found four more shapes that passed all six: (a) a `<<` that is not a heredoc
  (`cat /dev/null # <<'EOF'`, `cat "x <<'EOF'"`) - the stripper blanks the next line, which bash runs,
  and its `\2\b` terminator accepts `EOF=1`; (b) a partly quoted delimiter (`<<E'OF'`, `<<"E"OF`,
  `<<'EOF'X`) - `\w+` captures part of it, so the strip runs past bash's real terminator; (c) the
  launcher word list is a denylist (`chmod +x s.sh; ./s.sh`, a write to `.git/hooks/pre-commit` then
  `git commit`, a sink redefined first with `cat(){ ...; }`, `cat <<'EOF' > >($SHELL)`); (d) `gh`
  aliases and extensions read the heredoc on stdin. Ruled by CTO agent, 2026-12-09: the `-f` arm ignores
  heredoc bodies only when the command is one of a CLOSED list of shapes, all five conditions holding;
  anything else is the raw-scan deny, never a new parser rule:
  (1) **opener shape** - every line carrying `<<` matches
  `^\s*SINK[^#'"]*<<-?(['"])(\w+)\1(\s+REDIR)*\s*$` (a whole quoted delimiter, nothing after it but
  redirections), or is the value form `--body "$(cat <<'X'` / `-m "$(cat <<'X'` of a SINK; SINK is
  `cat`, `tee`, `git commit` (`-F-`, `-F -` or the `-m "$(cat` form) or `gh (pr|issue) (create|comment|edit)`
  (`--body-file -`, `-F -` or the `--body "$(cat` form);
  (2) **exact terminator** - a body ends only at the FIRST line that is exactly `^\t*DELIM$` (tabs only
  for `<<-`); the helper removes bodies with its own matcher, because the shared stripper's `\2\b`
  terminator is hole (a);
  (3) **residue command-word allowlist** - with bodies removed, every simple command's first word is one
  of `cat`, `tee`, `git commit`, `gh (pr|issue) (create|comment|edit)`, `printf`, `echo` (this subsumes
  the earlier launcher list, the pipe-out condition and the residue re-scan: `pkill`/`pgrep` is never on
  the list);
  (4) **metacharacter refusal on the raw command** - no `>(`, `<(`, backtick, `()`, `function`, `alias`,
  and no `$` except inside the one accepted `"$(cat <<'X'` token;
  (5) **redirect targets** match `[A-Za-z0-9_./-]+` and do not sit under `.git/`.
  Any helper error, regex failure or time-budget overrun is the raw-scan deny (never fail open). The
  guard header states the threat model: it protects an agent from killing its own process by accident,
  not from an attacker. `strip_heredocs` and `_incidents_heredoc_re` stay unchanged for their other
  consumers (`strip_command_bodies`, `guardrails.sh`, `readonly_arm`); the helper does not call them.
  Rows F18a-f and F19a-e go in RED first. Rationale: a closed shape list fixes (a)-(d) at once and still
  relieves the only real false deny - writing about the spelling in a file, a commit message or a PR
  body (F1, F2, F14). This deviates from the proposal's literal "run the trigger over
  `strip_heredocs`": the proposal left the executed-heredoc decision to the operator, and the shared
  stripper is measurably unsafe for a process-signalling arm (Plan-Item Provenance: inferred).
- **D2 (P3, rc taxonomy; revised at plan review).** Ruled by CTO agent, 2026-12-09 (R4, replacing the
  first four-arm ruling and its traceback arm): only rc 2 forwards stderr, as ONE line (the last
  non-empty one) passed through `CTRL_RE` and cut to 300 characters:
  `redaction gate unavailable (rc=2): <line>`. Every other outcome prints a fixed string with nothing
  forwarded: rc 1 -> `rejected content (rc=1)`; any other non-zero rc -> `redaction gate unavailable
  (rc=N)`; rc 0 with no output file -> `redaction gate unavailable (rc=0): no output written`. Exit 1 in
  every case. Rationale: the proposal asks only that rc=2's configuration cause be named; Python's
  uncaught exceptions exit 1, which already never forwards, so a separate traceback arm guards a
  hypothetical. The cut stays because rc 2 can also come from bash or python3 themselves, not only from
  the script's fixed lines. Hidden assumption made explicit (verified at deepen-plan): two
  `retrospective-redact.sh` rc=2 lines echo caller text, `unknown flag: $1` and `invalid --mode
  '$MODE'`, which is safe only because `proposal-queue.sh` builds that argv itself; the content
  refusals at rc 2 (`symlink input refused`, `empty input file refused`, `binary or empty input
  refused`, `non-UTF-8 input refused`) are fixed strings, and the oversize refusal is rc 1.
- **D3 (P6, one findings-file convention).** Ruled by CTO agent, 2026-12-09: use
  `<run-dir>/seats/<seat>-<sha7>.md` (absolute: `$(git rev-parse --show-toplevel)/.soleur/runs/${RUN_ID:-default}/seats/...`);
  rewrite the `/var/tmp/review-<pr>-<seat>.md` bullet to it; the full contract (1,500-character reply
  format; fix agents: SHA, suites with rc, at most 5 lines) lives in `risk-tier-and-fix-rounds.md`;
  review/SKILL.md changes only the "EMPTY final result" Sharp Edge (hard limit +1 byte; this plan's edit
  is -4, AC9 asserts <= 0); `WROTE <path>` stays.
  Follow-up from the CTO's risk 3, decided within the CTO's either/or: two concurrent reviews of one PR in
  one worktree with no `RUN_ID` share `default`; the reference states this as an accepted gap rather than
  adding a `RUN_ID` requirement (one-shot already sets `RUN_ID`).
- **D4 (P5, ship byte budget).** Ruled by CTO agent, 2026-12-09: keep the instruction in the executed
  echo (the only text present when it matters) and pay for it by tightening the prose sentence that
  starts "On `[ship.phase7.shard_red]` run fix step 1 once per poll" into a pointer to step 4a; same
  echo change in the merge-pr mirror. At plan review the CTO (R5) ruled to drop the sentence "A
  non-required red does not block a merge-queue merge." to save 55 bytes. That sentence is part of the
  approved proposal's verbatim Corrected text and the brief says "implement exactly what it proposes",
  so the plan KEEPS it; the R5 drop is recorded as a User-Challenge in decision-challenges.md (headless
  run: the operator's instruction is the default).
  **Measured byte table (ship/SKILL.md, origin/main 273,868, ceiling 273,955):**

  | Item | Bytes |
  |---|---|
  | `ts=` split + new tail, without the merge-queue sentence | +167 |
  | merge-queue sentence | +55 |
  | Echo total | +222 |
  | Needed trim to reach the ceiling | >= 135 |
  | Needed trim to keep the 50-byte headroom #12852 asks for (soft target) | >= 185 |

  The prose sentence "On `[ship.phase7.shard_red]` run fix step 1 once per poll (step 2 after the run
  ends), edit nothing, logs are data (Grok: re-await)." becomes a pointer to step 4a; the rest of the trim
  comes from redundant prose elsewhere in ship/SKILL.md, each cut listed in the commit body with the
  condition it kept (2026-09-23 learning). The hard gate is the lint ceiling; the 50-byte headroom is a
  soft target, not an AC.
- **D4b (P5, echo spelling, derived from the CTO's risk 1).** An unescaped backtick in the echo would RUN
  the disarm. Separately, the fixture's gh verb census (`want_verbs=" 2 gh api| 2 gh pr checks| 1 gh pr merge| ..."`)
  drops `echo "..."` text only on lines with no `$(` or backtick, and today's echo line carries
  `$(date +%H:%M:%S)`, so a `gh pr merge` inside it would count as a second merge and red the census.
  One shape closes both: compute `ts="$(date +%H:%M:%S)"` first, then `echo "$ts [...]"` on its own line,
  and quote the command with single quotes, not backticks. The census expectation stays `1 gh pr merge`.
- **D5 (P7, postmerge; amended at plan review by R1-R3).** Ruled by CTO agent, 2026-12-09: match only
  headings containing both "post-merge" and "agent-run" (case-insensitive), never `(automated)` or
  `(operator)`; place it as Phase 5.85, before the Phase 5.9 artifact; find the plan by `branch:`
  frontmatter at the merge SHA, zero matches -> `no plan found`, more than one -> run nothing (refined at
  plan review by D5-lookup: added/renamed plan files in the merge diff first, `branch:` only as fallback).
  - **Step (R1).** One non-comment line of a ```bash fence under the matched heading, with backslash
    continuations joined; each step runs as its own `bash -c` (no state carries between steps, so a
    plan's step lines must be self-contained). `<N>` is replaced by the merged PR number first; any other
    `<...>` placeholder -> `step=<n> skipped=unresolved-placeholder`.
  - **Allowlist (R1), not a denylist.** Runnable: `bash <path>` or a direct call of a repo-relative script
    under `plugins/`, `scripts/` or `.claude/`; read-only `gh` verbs (`view`, `list`, `checks`, `api`
    without `-X`); read-only `git` verbs. Anything else -> `step=<n> skipped=not-allowlisted`. A denylist
    runs every production write it does not name (kubectl, fly, aws, hcloud, stripe); a skip is visible
    and cheap. The first ruling's "applies" meant `terraform apply`-style commands, not
    `proposal-queue.sh apply`, which is a local write to the gitignored queue and is allowlisted.
  - **Where (R2).** Always `git worktree add --detach <tmp> <merge-sha>`, removed in a `trap` - the PR
    worktree holds the branch tip, not the squash-merge commit. Consequence the CTO flagged: a
    cwd-relative default path that lives only in the main checkout is absent there, so a plan step must
    reach main-checkout-only state through the `<MAIN_ROOT>` placeholder (D5-amend).
  - **Reporting (R3).** In-phase `step=<n> rc=<rc>` / `step=<n> skipped=<why>` lines; only FAILED steps go
    into Phase 5.9 `blocking_failures` (skips do not); one Phase 7 summary line that also counts skips. No
    follow-through filing: every skip is already in the report.
  - **D5-amend (deepen-plan security pass).** Ruled by CTO agent, 2026-12-09: `gh api` is read-only only
    with none of `-f -F --field --raw-field --input --method -X` and never `graphql`; a step line with
    any of `; & | $` backtick `< > ( )` is refused (after placeholder substitution, so a prefix match
    cannot smuggle `; terraform apply`); a script runs only if it is a regular file in the merge tree
    (`git ls-tree` mode 100644/100755, no symlink, no `..`) whose header carries `# postmerge-safe`
    (opt-in marker; 129 repo scripts contain production writes, so flag refusals alone are a denylist),
    else `skipped=not-marked`; flags `--apply --yes -y --force --confirm --execute --prd` are refused as a
    backstop; only `proposal-queue.sh` is marked in this PR. Because `$` and `(` are refused, the main
    checkout root is a second substituted placeholder `<MAIN_ROOT>` (from
    `git rev-parse --path-format=absolute --git-common-dir`; skipped if outside `[A-Za-z0-9_./-]+`).
  - **D5-script (deepen-plan test-design review).** Ruled by CTO agent, 2026-12-09: lookup and
    classification live in `postmerge/scripts/plan-agent-steps.sh --list` (executes nothing) with the
    suite `postmerge/test/plan-agent-steps.test.sh`; it fails closed (non-zero exit -> Phase 5.85 runs
    nothing and reports `classifier-error`); the agent executes each `run` line byte-identical to the
    script's output, in the detached worktree, with no edits.
- **D6 (P1, hint condition).** Ruled by CTO agent, 2026-12-09: the raw token `--disable-auto` anywhere in
  `$CMD` while `merge_disarm_only` returned 1; literal `<N>`, never a number parsed from the refused
  command.
- **D7 (P1, one copy of the sentence).** Ruled by CTO agent, 2026-12-09: add `merge_disarm_hint` to
  `.claude/hooks/lib/incidents.sh` right below `merge_disarm_only` (herestring `grep -qF`); both hooks call
  it as `hint="$(merge_disarm_hint "$CMD" 2>/dev/null || true)"`, so an older lib copy yields an empty
  hint; both hook suites assert the FULL sentence, so a hook that forgets the call is caught - one source
  cannot drift, and code below `merge_disarm_only` shifts nothing above `detect_bypass` (the lib's
  line-number census).

## Implementation Phases

Order: tests first (RED on origin/main), then code. One commit per phase; Phase 3 (P2) touches only the
guard and its suite so it reverts alone.

### Phase 1 — P3 + P4: redaction-gate cause and `apply` result line

1. RED rows in `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`, beside
   AP1..AP11 (each builds its own queue via `ap_queue`):
   - **AP1b** `apply` stdout is exactly `applied ap-ok pr=4242` (stdout captured apart from stderr).
   - **GQ1** `SOLEUR_REDACT_ENGINE_PATH="$TMP/gq1-no-such-engine.py"` + `apply`: rc == 1, stderr contains
     `redaction gate unavailable (rc=2)`, `redact-engine.py` and the `$TMP/gq1-no-such-engine.py` path, proposal file byte-identical (`cmp`
     against a copy taken before the call), and no `applied` audit row.
   - **GQ2** content rejection (the Case 13 base64-secret body through `enqueue`): stderr contains
     `rejected content (rc=1)` and does NOT contain `post-scrub verification failed` (the child's line).
   - **GQ3** stub redact script via the existing seam `SOLEUR_RETROSPECTIVE_REDACT_SH`: exits 127 after
     printing a canary line; stderr says exactly `redaction gate unavailable (rc=127)` with nothing after
     it, and the canary is absent (fixed string on every rc but 2, D2).
   - **GQ4** stub exits 2 after printing a canary FIRST line, then a 400-character line with an ESC byte,
     a C1 byte (`\x9b`) and a bidi override (U+202E) all inside its first 300 characters, then a trailing
     blank line: stderr carries EXACTLY `redaction gate unavailable (rc=2): ` + the expected sanitized
     300-character text (computed in the test), no canary, no control/C1/bidi character. RED on origin/main
     (no prefix there); kills the "first line", "last line even if empty", "no cut" and "no CTRL pass"
     mutants.
   - **GQ5** stub exits 0 and writes no output: rc == 1 and
     `redaction gate unavailable (rc=0): no output written`.
   - **GQ6** stub exits 2 and writes non-UTF-8 bytes to stderr: rc == 1, a `(rc=2): ` line with the bytes
     replaced, no Python traceback (pins `errors="replace"`).
   - Bump the final pin `[[ "$passes" -eq 169 && ... ]]` by the number of new `pass` rows.
   - `ap_queue`'s setup `apply` call: send stdout to `/dev/null` so the new line does not litter the log.
2. RED row in `test/retrospective-redact.test.sh`: run with `SOLEUR_REDACT_ENGINE_PATH="$TMP/missing-engine.py"`;
   rc 2 and stderr contains that exact path and `SOLEUR_REDACT_ENGINE_PATH`. Bump `[[ "$passes" -eq 20 ]]`.
3. Code, `scripts/retrospective-redact.sh`: the missing-engine line becomes
   `retrospective-redact: ADR-095 redact-engine.py not found or unreadable at $REDACT_ENGINE (set SOLEUR_REDACT_ENGINE_PATH, or run from a full checkout)`.
4. Code, `scripts/proposal-queue.sh` `scrub_file`: implement D2. Only on rc 2, take the last non-empty
   stderr line, apply `CTRL_RE.sub(" ", ...)` widened for this line to C1 controls `\x80-\x9f` and the bidi
   characters U+202A-U+202E and U+2066-U+2069, cut to 300 and append it after `(rc=2): `; decode the
   child's stderr with `errors="replace"` (`text=True` alone raises on non-UTF-8 and skips the fixed
   strings); every other outcome prints its fixed string. Keep `capture_output=True` (never merge the child's streams). Exit 1
   unchanged. Add a one-line comment that rc 2 is forwarded because this script builds the child's argv.
5. Code, `apply`: after `append_audit(...)`, `print(f"applied {prop_id} pr={pr_number}")`, then `sys.exit(0)`.
6. Header usage comment for `apply`: say it prints `applied <id> pr=<N>` on success.

### Phase 2 — P1: merge-gate refusals name the bare disarm

1. RED rows:
   - `.claude/hooks/pre-merge-rebase.test.sh`, new `t_d3_disarm_hint` on the T-D1 `work2` fixture shape
     (reviewed branch + dirty tracked file, so the review-evidence deny cannot mask the uncommitted-changes
     deny): (a) `gh pr merge 7 --disable-auto 2>&1 | grep -v x` -> deny, reason contains
     the FULL hint sentence verbatim and `Uncommitted changes detected`; (b) `gh pr merge 7 --squash --auto` -> deny,
     reason does NOT contain `as a command of its own` (`--auto` kills a hint keyed on `-auto`); (c) the
     bare disarm stays allowed (T-D1 already pins it; cite it, do not duplicate). Write (a), (b), (c') as
     loop iterations inside ONE new case function, so `EXPECTED_CASES` moves 83 -> 84 and a deleted row
     is still visible as a missing verdict.
   - `.claude/hooks/ship-unpushed-commits-gate.test.sh`, new `t18_disarm_hint` on `_t16_unpushed_fixture`:
     the same (a)/(b)/(c') rows against `local commit(s) not pushed`; `EXPECTED_CASES` 49 -> 50.
2. Code, `.claude/hooks/lib/incidents.sh`: add `merge_disarm_hint <raw-command>` directly below
   `merge_disarm_only`. It prints, with a leading space,
   `` A disarm passes this gate only as a command of its own: `gh pr merge <N> --disable-auto` (optionally `-R owner/repo`, `>/dev/null`, `2>&1`). No pipe, no quotes, no other command on the line. Run that alone first; do not commit or push to get past this. ``
   (the proposal's verbatim sentence) when `grep -qF -- '--disable-auto' <<<"$1"` matches (herestring,
   never a pipe), and nothing otherwise. No `*...*` glob on the raw command (the lib's own comment:
   quadratic in bash). Plan review (Kieran) noted `merge_disarm_only` refuses any `$` in
   its `tr` precheck, so `gh pr merge $PR --disable-auto` is still refused, and asked to add "a literal PR
   number, no `$VAR`"; sharp-edges asked to phrase the hint as a branch so it does not contradict the
   base reason's "commit/push" act. Both change the approved wording and are recorded as User-Challenges
   in decision-challenges.md; the plan uses the verbatim sentence. Add row (c') to both suites anyway
   (behaviour, not wording): `gh pr merge $PR --disable-auto` on the dirty fixture -> deny, reason
   carries the sentence - so the `$VAR` case is pinned whichever wording the operator later picks.
3. Code, `.claude/hooks/pre-merge-rebase.sh`, the uncommitted-changes deny:
   `hint="$(merge_disarm_hint "$CMD" 2>/dev/null || true)"`, then
   `jq -n --arg h "$hint" ... ("BLOCKED: Uncommitted changes detected. Commit before merging." + $h)`.
4. Code, `.claude/hooks/ship-unpushed-commits-gate.sh`: the same hint, appended after
   `before queuing auto-merge.` and before the `Unpushed commits:` list.
5. Run `.claude/hooks/incidents.test.sh` too (the lib changed).

### Phase 3 — P2: the pkill `-f` arm ignores non-executed heredoc bodies and says how to write the text

Never put the flagged spelling in a Bash command while doing this phase: the guard reads command text
(see the live reproduction above). Write fixtures and code with the Write/Edit tools.

1. RED rows in `.claude/hooks/pkill-self-match-guard.test.sh` (herestrings only: this file is pinned at
   exactly 4 counted pipe hits by `grep-q-pipe-guard.test.sh`):
   - **F1** `cat > /tmp/n.md <<'EOF'` + a body line naming the `pgrep` + `-f` spelling + `EOF` -> allow.
   - **F2** `git commit -F- <<'EOF'` + a body naming the `pkill` + `-f` spelling + `EOF` -> allow.
   - **F3** a `grep -rn` whose single-quoted pattern is the `pgrep` + `-f` spelling -> deny, and the
     reason contains `a bracket around the flag letter`.
   - **F4** `bash <<'EOF'` + an executed `pkill` + `-f foo` line + `EOF` -> deny (D1: not arm 2's A17 gap).
   - **F5** `cat <<'EOF' | bash` + the same body -> deny (condition 1: `| bash` is not a redirection).
   - **F6** an F1-shaped heredoc FOLLOWED by an unquoted executed `pkill` + `-f foo` line -> deny
     (condition 3: `pkill` is not an allowed residue word).
   - **F6b** two heredocs, the first F1-shaped and complete, the second the F18c shape (`cat > b
     <<E'OF'` + a harmless line + `EOF` + executed `pkill` + `-f n` + `E=1`) -> deny (second member:
     condition 1 must hold for EVERY opener, not only the first; nothing else in this row is refused).
   - **F7** a `grep -rn` with the bracket form (`-[f]`) -> allow (the form the hint teaches).
   - **F8** helper failure: run the hook with a `PATH` holding only `bash`, `jq` and the coreutils it
     needs but NOT the helper's regex engine (or set the helper's time budget to 0 through a test-only
     variable), feed F1 -> deny (fail closed).
   - **F9a/F9b/F9c** opener tail (shape A): `cat > f <<'EOF'` followed on the SAME line by `; `, `&& ` and
     `| ` and an executed `pkill` + `-f node` -> deny each (condition 1).
   - **F10** unquoted delimiter (shape B): `cat <<EOF` + `$(` executed `pkill` + `-f node` `)` + `EOF` ->
     deny (conditions 1 and 4).
   - **F11** write-then-run (shape C): `cat > x.sh <<'EOF'` + an executed-looking body line + `EOF` +
     `bash x.sh` -> deny (condition 3).
   - **F12a-F12f** non-sink owners with the spelling in the body -> deny (condition 1): `python3 -
     <<'EOF'`, `sudo bash <<'EOF'`, `timeout 5 bash <<'EOF'`, `env bash <<'EOF'`, `/bin/bash <<'EOF'`,
     `./deploy.sh <<'EOF'`.
   - **F13** `tee >(bash) <<'EOF'` + the spelling -> deny (condition 4).
   - **F14** `gh pr comment 1 --body-file - <<'EOF'` with the spelling in the body -> allow (gh sink).
   - **F16** `$(cat <<'EOF'` + the spelling + `EOF` + `)` used as the COMMAND WORD (not the value of
     `--body` or `-m`) -> deny (conditions 1 and 4).
   - **F17** `cat <<'EOF' | \` + newline + `bash` + body -> deny (condition 1 across a continuation).
   - **F18a** `cat /dev/null # <<'EOF'` + newline + executed `pkill` + `-f n` + newline + `EOF` -> deny
     (condition 1: `#` before `<<`). **F18b** `cat "x <<'EOF'"` + the same two lines -> deny (condition 1:
     a quote before `<<`). **F18c/F18d/F18e** `cat <<E'OF'`, `cat <<"E"OF`, `cat <<'EOF'X` + a harmless
     line + `EOF` + executed `pkill` + `-f n` + `E=1` -> deny (condition 1: whole quoted delimiter).
     **F18f** `cat > f <<'EOF'` + `x` + `EOF` + executed `pkill` + `-f n` + `EOF` -> deny (condition 2: the
     FIRST exact terminator ends the body).
   - **F19a** `cat > s.sh <<'EOF'` + body + `EOF` + `chmod +x s.sh` + `./s.sh` -> deny (condition 3).
     **F19b** `cat > .git/hooks/pre-commit <<'EOF'` + the spelling + `EOF` + `git commit -m x` -> deny
     (condition 5). **F19c** `cat(){ sh; }; cat <<'EOF'` + the spelling + `EOF` -> deny (condition 4: `()`).
     **F19d** `gh x --body-file - <<'EOF'` + the spelling -> deny (condition 1: gh subcommand pinned).
     **F19e** `tee f $(sh) <<'EOF'` + the spelling -> deny (condition 4: `$` outside the accepted token).
   - **F20** `git commit -m "$(cat <<'EOF'` + the spelling + `EOF` + `)"` -> allow (the value form).
   - Bump `MIN_ASSERTIONS=139` by the number of new assertions. D11 still passes (the reason's opening line
     is unchanged). Keep the `grep-q-pipe-guard` pin for this file at `= | 4`.
2. Code, `.claude/hooks/pkill-self-match-guard.sh`:
   - Keep the raw trigger as the fast path. Only when it matches AND the command contains `<<` (bash
     regex test, not a glob) call a guard-local helper `_pk_heredoc_prose_only "$CMD"` that implements
     D1-amend conditions (1)-(5) and returns 0 only when all hold. If it returns 0, take the negative
     path (`readonly_arm`) exactly as an unmatched command does; any non-zero rc, regex failure or
     time-budget overrun is the raw-scan deny.
   - The helper is self-contained: it parses openers and removes bodies with its own exact-terminator
     matcher (condition 2). It does not call `strip_heredocs` and needs no lib, so the old lib-missing
     fallback disappears (F8 now pins fail-closed on helper failure). Do not edit `strip_heredocs` or
     `_incidents_heredoc_re`.
   - Header: add the threat-model line (accidental self-kill by an agent, not an attacker; the accepted
     shapes are a closed list; anything outside it is a deny, never a new parser rule) and the
     pins-move-together list (`MIN_ASSERTIONS` moves; the `grep-q-pipe-guard` pin and D11 must not).
   - P2 is its own commit (D1), so a revert takes it out alone.
   - Append to the `-f` reason: `\n\nSearching for or writing this text, not running it? Break the token so it no longer matches (a bracket around the flag letter in a grep pattern), or put prose in a quoted heredoc or a \`--body-file\`.`
   - Header: replace "its behaviour and reason text are unchanged by #8330" and "byte-identical to its
     pre-#8330 form (plan AC6 diffs the reason string)" with a note on this change; add an accepted-gap
     entry stating the `-f` arm does NOT share arm 2's executed-heredoc gap (A17) and why.

### Phase 4 — P5: the `shard_red` line says disarm first

1. RED rows in `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`: update the `sr_bad=` shape regex
   and the S1 literal row to the new tail (fixture PR `4387`); replace the S-prose pin on the sentence
   "On `[ship.phase7.shard_red]` run fix step 1 once per poll ... logs are data" with a pin on the new
   pointer plus separate pins on "edit nothing" and "logs are data"; raise `MIN_VERDICTS=3603` by the
   new verdict count; keep the name charset
   `[A-Za-z0-9 ._/(),-]{0,100}` and the per-row line counts. The census expectation `1 gh pr merge`
   stays as it is and must stay green. D4b amendment (CTO): S1 also asserts that a shard_red tick makes
   ZERO `pr merge` calls - the text census alone does not prove the disarm text never runs. Deepen-plan
   measured that the fixture has NO recording gh stub today: the `want_verbs` census is a static grep
   of the fence, and the 15 scenario stubs are `case "$1 $2"` switches whose default arm prints
   `UNEXPECTED gh call: $*` to stderr and returns 2 (only the `rs-calls`, `af-calls` and `vcalls` stubs
   record). So S1's stub gains a recorder: its first statement appends `$*` to a per-row calls file
   (`printf '%s\n' "$*" >> "$calls"`, no pipe), and the row asserts with a herestring that no recorded
   line starts with `pr merge` AND that stderr has no `UNEXPECTED gh call`. Keep the file's
   `grep-q-pipe-guard` pin at `= | 1`.
2. Code, `plugins/soleur/skills/ship/SKILL.md` poll block, the `shard_red` emission becomes two lines (D4b):

   ```bash
   [[ "$shard_names" == *$'\n'"$n"$'\n'* ]] || { shard_names+="$n"$'\n'; ts="$(date +%H:%M:%S)"
     echo "$ts [${i}/${MAX_POLL_MIN}] [ship.phase7.shard_red] check='${n}' — non-required red, untrusted name: poll continues. If this red is PR-introduced and you will push a fix: before ANY edit, stop this Monitor and run 'gh pr merge ${PR} --disable-auto' as its own command (ship 4a). A non-required red does not block a merge-queue merge."; }
   ```

   The same two lines in `plugins/soleur/skills/merge-pr/SKILL.md` (mirror invariant).
3. Budget (D4, byte table in Decisions): the echo costs +222 bytes against 87 of headroom.
   ship/SKILL.md must end at or under 273,955 bytes (hard, lint) and should end at or under 273,905
   (soft, 50-byte headroom). Tighten the prose sentence starting "On `[ship.phase7.shard_red]` run fix
   step 1 once per poll" into a pointer to step 4a, keeping "edit nothing until the disarm", "logs are
   data" and the Grok re-await clause; find the rest of the >= 135 bytes in redundant ship prose and list
   each cut plus the condition it kept in the commit body. Measure with `wc -c` after every edit.

### Phase 5 — P6: bounded seat and fix-agent replies

1. `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`, `## Briefing fix agents and seats`:
   add one bullet, **Seat and fix-agent reply contract (r13707)**, carrying the brief text verbatim:
   "Write your full findings to `<run-dir>/seats/<seat>-<sha7>.md`. Your final reply to the lead is at most
   1,500 characters: P1/P2/P3 counts, one line per P1/P2 (id, file:anchor, one-sentence defect), and the
   findings-file path." Also: the lead passes the absolute path; the lead reads a seat's file only for
   findings it will act on; fix agents reply with the commit SHA, the suites run with rc, and at most 5
   lines; the `RUN_ID`-unset shared-`default` gap (D3).
2. Same file, the bullet "Persist every seat's first-panel report to a file":
   `/var/tmp/review-<pr>-<seat>.md` -> `<run-dir>/seats/<seat>-<sha7>.md`.
3. `plugins/soleur/skills/review/SKILL.md`, the Sharp Edge "A long-running seat can return an EMPTY final
   result": "a scratchpad file" -> "its seat file" (-4 bytes; R5 part 2, Ruled by CTO agent, 2026-12-09). The
   path and the contract live only in `risk-tier-and-fix-rounds.md`; the skill body points, it does not
   repeat (the literal path would be about +60 bytes against 1 byte of headroom). Measure with `wc -c`.
4. Seats see only their spawn prompt, and the review spawn text sits past the 20,000-character
   re-injection cutoff (P8), so after a compaction the cap reaches a seat only if the lead re-reads the
   reference. This PR does not enforce the cap; file one follow-up issue in the work phase (a script line
   the lead runs, e.g. a `--brief` from `fix-round-seats.sh`, that prints the contract with the absolute
   findings path) and cite it in the reference bullet, so the cap is not mistaken for enforced.

### Phase 6 — P7: postmerge runs the plan's agent-run post-merge steps

Classification is CODE with a suite, execution is prose (D5-script, CTO-ruled at deepen-plan: a gate
that decides whether a `terraform apply` line runs must be tested code; grep rows over prose prove the
words exist, not that the logic refuses anything).

1. RED suite `plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh` (auto-discovered by
   `scripts/test-all.sh` via `plugins/soleur/skills/*/test/*.test.sh`), synthesized fixtures only
   (`cq-test-fixtures-synthesized-only`): a scratch git repo with a merge commit that ADDS a
   `plans/archive/<ts>-x-plan.md`, and fixture plans. Rows, each asserting the exact output line:
   - **PS1** this plan's own post-merge block shape (10 lines, `<N>` and `<MAIN_ROOT>` placeholders) ->
     10 `run` lines with both placeholders substituted, byte-identical otherwise.
   - **PS2** lookup 0 (no added plan, no `branch:` match) -> `no plan found`; **PS3** lookup many (two
     added plans) -> `many: <paths>` and no `run` line; **PS4** diff empty, one `branch:` match -> that
     plan (fallback); **PS5** a plan the merge only EDITED does not count.
   - **PS6** `gh workflow run x.yml` / `terraform apply` -> `skipped=not-allowlisted`.
   - **PS7** `<SOME_VALUE>` -> `skipped=unresolved-placeholder`; **PS7b** `<MAIN_ROOT>` resolving outside
     `[A-Za-z0-9_./-]+` -> skipped.
   - **PS8** one row per refused metacharacter (`;`, `&`, `|`, `$`, backtick, `<`, `>`, `(`, `)`) ->
     `skipped=metachar`.
   - **PS9** a repo script without `# postmerge-safe` in its header at the merge tree ->
     `skipped=not-marked`; **PS10** a symlinked script, a `..` path, a path not in `git ls-tree` ->
     `skipped=not-in-tree`.
   - **PS11** each refused flag (`--apply --yes -y --force --confirm --execute --prd`) ->
     `skipped=refused-flag`.
   - **PS12** `gh api repos/x/y` -> run; `gh api` with `-f`, `-F`, `--field`, `--raw-field`, `--input`,
     `--method`, `-X`, or `graphql` -> `skipped=not-allowlisted`.
   - **PS13** an unparseable plan (unterminated fence) or an internal error -> non-zero exit and no `run`
     line (fail closed).
   - **PS14** headings: `### Post-merge (agent-run, no operator step)` matched; `(automated)` and
     `(operator)` sections ignored.
   <!-- lint-infra-ignore start: describes the classifier refusing these commands; nothing here is a step to run -->
   - **PS15** two matched agent-run sections in one plan; the second carries a `terraform apply` line ->
     that line is `skipped=not-allowlisted` (every section is classified, not only the first).
   <!-- lint-infra-ignore end -->
2. Code, `plugins/soleur/skills/postmerge/scripts/plan-agent-steps.sh --merge-sha <sha> --pr <N> --list`:
   lookup and classification only, it EXECUTES NOTHING. Prints one line per step,
   `step=<n> run <cmd>` or `step=<n> skipped=<why>`, or `no plan found` / `many: <paths>`.
   - **Lookup (D5-lookup).** Added plan files in the merge diff first, read through the shared
     `plugins/soleur/scripts/changed-paths.sh` (or the three-flag form `git diff --name-only -z
     --no-renames --ignore-submodules=none --diff-filter=A <sha>^1 <sha> -- knowledge-base/project/plans`
     with no `|| true`), so `changed-path-readers.test.sh`'s sentinel census stays green. With
     `--no-renames` an archived plan shows as an ADD, which is the CTO's `AR` filter in that form.
     Fallback: the `branch:` key inside the leading frontmatter block only. 0/1/many on whichever set
     is used. (Measured at plan review: 7 duplicate `branch:` values and about 1,056 of 2,974 archived
     plans without the key.)
   - **Steps:** each non-comment line of a ```bash fence under a heading containing both `post-merge`
     and `agent-run` (case-insensitive), backslash continuations joined.
   - **Substitution, then checks, in this order:** replace `<N>` with `--pr` (digits only) and
     `<MAIN_ROOT>` with the main checkout root (`git rev-parse --path-format=absolute --git-common-dir`,
     parent dir; skip the step if it falls outside `[A-Za-z0-9_./-]+`); any other `<...>` ->
     `unresolved-placeholder`; any of `; & | $` backtick `< > ( )` -> `metachar`; refused flags ->
     `refused-flag`.
   - **Allowlist (D5-R1 + D5-amend):** `bash <path>` or a direct call of a path under `plugins/`,
     `scripts/` or `.claude/` that is a regular file in `git ls-tree <merge-sha>` (mode 100644/100755, no
     symlink, no `..`) and whose header carries `# postmerge-safe`; read-only `gh` verbs (`view`, `list`,
     `checks`, `api` with none of the write flags in PS12); read-only `git` verbs. Anything else ->
     `not-allowlisted`.
   - Fail closed: any internal error or unparseable plan exits non-zero.
3. Code, `proposal-queue.sh`: add the `# postmerge-safe` header line (the only script marked in this PR).
4. `plugins/soleur/skills/postmerge/SKILL.md` (ceiling 48,000, now 41,260): new
   `## Phase 5.85: Plan agent-run post-merge steps`, before Phase 5.9, in short prose:
   - Create `git worktree add --detach <tmp> <merge-sha>`, remove it in a `trap` (also on failure).
   - Run `plan-agent-steps.sh --merge-sha <sha> --pr <N> --list` from `<tmp>`. A non-zero exit -> run
     nothing and report `classifier-error` (a blocking failure).
   - Execute each `run` line BYTE-IDENTICAL to the script's output, with no edits, from `<tmp>`, each as
     its own `bash -c`; print `step=<n> rc=<rc>`; print each `skipped=` line as given. A non-zero rc (a
     failure, not a skip) goes into Phase 5.9's `blocking_failures` and makes `status` `fail`.
   - **Deferral** only with a resume line naming a runnable full-tree location, verbatim: "create a
     detached worktree of origin/main and run from it; never extract single files, because scripts
     resolve sibling skills by relative path". Never rely on the PR worktree, which session-start cleanup
     reaps.
   - **Scope note** (one sentence): only plans with a `### Post-merge (agent-run, ...)` heading and one
     runnable, self-contained command per fence line are run; scripts opt in with `# postmerge-safe`.
5. Phase 7 report: ONE summary line, `Plan agent-run post-merge steps: <ran=<k> failed=<f> skipped=<s> | none | no plan found | classifier-error>`.
6. Registrations: add the new suite to `scripts/lib/test-affected-paths.sh` (source paths
   `plugins/soleur/skills/postmerge/scripts/plan-agent-steps.sh` and the suite) and a `floor` row in
   `scripts/suite-durations.tsv`, mirroring the `session-retrospective-compound` rows.

### Phase 7 — P8: the learning

Create `knowledge-base/project/learnings/2026-12-09-after-compaction-only-the-first-20000-characters-of-a-skill-come-back.md`
(frontmatter: `title`, `date: 2026-12-09`, `category: workflow-patterns`, `module`, `tags: [compaction,
skill-body, one-shot]`, `issues: ["#13707"]`). The body states (1) after a compaction any skill body over
20,000 characters is present only up to that offset; (2) before acting in a phase of ship, review or
work after a compaction, grep that phase's heading and re-read the whole section, not only its bash
fence; (3) a rule that must hold at a moment the agent learns about from script output belongs in that
output line as well as the prose (this PR's P5 is the instance). It carries the measured sizes (work
358,854, review 475,920, ship 273,868, preflight 120,531 on origin/main 5cdaf6959a) and the transcript
citations from the proposal (session dda895b2, PR #13707: 8 compactions at about 367-423k tokens; the
`compact_boundary` and the 20,000-character `invoked_skills` attachment line numbers exactly as the
proposal lists them). It names the fix vehicle (proposal
`13751-06-new-component-phase-sliced-skill-bodies-and-run-health-checkpoints`) and the related
`fix-round-slim-entry` and `nc-review-fix-round-thin-entry`. It says plainly that it records the problem
and does not fix it: learnings are read at plan time, not right after a compaction. At plan review no
GitHub issue tracked `13751-06` (`gh issue list --state all --search "13751-06 in:body"` returned none),
so the work phase files one (phase-sliced skill bodies; re-check for a duplicate first) and links it in
the learning; the byte-headroom pressure is already tracked by #12852.

### Phase 8 — gates before ship

- Every touched suite, by name, in the foreground under `timeout`, rc quoted:
  `.claude/hooks/pre-merge-rebase.test.sh`, `.claude/hooks/ship-unpushed-commits-gate.test.sh`,
  `.claude/hooks/pkill-self-match-guard.test.sh`, `.claude/hooks/incidents.test.sh`,
  `.claude/hooks/grep-q-pipe-guard.test.sh`,
  `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`,
  `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`,
  `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`,
  `plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh`,
  `plugins/soleur/test/changed-path-readers.test.sh` (sentinel census over the new script's diff reader).
- `python3 scripts/lint-skill-body-budget.py` (needs a fetched origin/main).
- `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-09-fix-hooks-ship-review-r13707-retro-proposals-plan.md`.
- The affected selection once (`bash plugins/soleur/scripts/affected-tests.sh`), never a full gate while
  another worktree's `test-all.sh` run is live (one was live at plan time).

## Files to Edit

- `.claude/hooks/lib/incidents.sh` (P1: `merge_disarm_hint`)
- `.claude/hooks/pre-merge-rebase.sh` (P1)
- `.claude/hooks/pre-merge-rebase.test.sh` (P1)
- `.claude/hooks/ship-unpushed-commits-gate.sh` (P1)
- `.claude/hooks/ship-unpushed-commits-gate.test.sh` (P1)
- `.claude/hooks/pkill-self-match-guard.sh` (P2)
- `.claude/hooks/pkill-self-match-guard.test.sh` (P2)
- `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` (P3)
- `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` (P3)
- `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (P4)
- `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` (P4)
- `plugins/soleur/skills/ship/SKILL.md` (P5)
- `plugins/soleur/skills/merge-pr/SKILL.md` (P5)
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` (P5)
- `plugins/soleur/skills/review/SKILL.md` (P6)
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (P6)
- `plugins/soleur/skills/postmerge/SKILL.md` (P7)
- `scripts/lib/test-affected-paths.sh` (P7: register the new suite)
- `scripts/suite-durations.tsv` (P7: `floor` row for the new suite)

## Files to Create

- `plugins/soleur/skills/postmerge/scripts/plan-agent-steps.sh` (P7, D5-script)
- `plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh` (P7, D5-script)
- `knowledge-base/project/learnings/2026-12-09-after-compaction-only-the-first-20000-characters-of-a-skill-come-back.md` (P8)

One new suite (`plan-agent-steps.test.sh`) is created; it is auto-discovered by `scripts/test-all.sh`
(`plugins/soleur/skills/*/test/*.test.sh`) and registered in `test-affected-paths.sh` and
`suite-durations.tsv`. Every other new row lands in an already-registered suite.

## Open Code-Review Overlap

1 open scope-out touches these files: #13673 (ship: three P3s in the rename-guard sync-merge recovery
steps). Disposition: **Acknowledge** — it concerns `ship/references/ci-run-diagnosis.md`; the
`risk-tier-and-fix-rounds.md` match is only a citation in its body, and this plan edits neither that
bullet nor `ci-run-diagnosis.md`.

## User-Brand Impact

- **If this lands broken, the user experiences:** an agent session (the operator's, or a plugin user's
  for the parts that ship in `plugins/soleur/`) that is refused while disarming with no way forward, a
  `pkill -f` that kills its own wrapper because a shell-fed heredoc slipped past the guard, a
  retrospective proposal written with an unscrubbed secret, or a postmerge run that executes a step it
  should only have reported.
- **If this leaks, the user's data is exposed via:** `proposal-queue.sh` forwarding a redaction-gate
  stderr line that quotes proposal content (blocked by D2: only rc 2 stderr is forwarded, one
  CTRL_RE-sanitized line of at most 300 characters from the gate's own fixed messages, and GQ2/GQ3 pin
  that rc 1 and other rcs forward nothing), or a seat findings file written
  outside the gitignored `.soleur/` tree (D3 path is under `.soleur/runs/`).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** every change is local agent tooling (hook reason text, a guard's
  heredoc handling, a queue script's messages, skill prose); none touches a user data store, auth, a
  production path or a published surface, and the one leak-adjacent change (D2) narrows what is
  forwarded rather than widening it.
- `threshold: none, reason:` no file in this diff matches the preflight Check 6 sensitive-path regex
  (all paths are under `.claude/hooks/`, `plugins/soleur/skills/`, `plugins/soleur/test/` and
  `knowledge-base/`).

## Observability

```yaml
liveness_signal:
  what: "the hooks run on every Bash PreToolUse call and print their deny reason in-session; proposal-queue.sh prints its result line or stderr cause per call"
  cadence: "per call"
  alert_target: "the session transcript (the agent and the operator read the deny reason / stderr line)"
  configured_in: ".claude/settings.json PreToolUse registrations for pre-merge-rebase.sh, ship-unpushed-commits-gate.sh, pkill-self-match-guard.sh"

error_reporting:
  destination: "in-session permissionDecisionReason (hooks); stderr + rc 1 (proposal-queue.sh); .claude/.rule-incidents.jsonl rows already emitted by the two merge gates (emit_incident deny)"
  fail_loud: "BLOCKED: ... reason text; 'proposal-queue: redaction gate unavailable (rc=2): <line>' / 'redaction gate unavailable (rc=N)' / 'rejected content (rc=1)'; postmerge 'step=<n> rc=<rc>' lines and Phase 5.9 blocking_failures"

failure_modes:
  - mode: "pkill guard heredoc helper errors, its regex engine is missing, or it overruns its time budget"
    detection: "fail closed to the raw scan: the command is denied exactly as before (suite row F8)"
    alert_route: "in-session deny reason"
  - mode: "redaction engine missing (partial tree)"
    detection: "stderr names redact-engine.py, the path tried and SOLEUR_REDACT_ENGINE_PATH (GQ1)"
    alert_route: "in-session stderr, rc 1"
  - mode: "plan-agent-steps.sh errors or cannot parse the plan"
    detection: "non-zero exit; Phase 5.85 runs nothing and reports classifier-error as a blocking failure (PS13)"
    alert_route: "postmerge Phase 7 report and the Phase 5.9 artifact"
  - mode: "a plan agent-run post-merge step fails"
    detection: "postmerge prints step=<n> rc=<rc> and records it in the Phase 5.9 artifact blocking_failures"
    alert_route: "postmerge Phase 7 report and the verification artifact"

logs:
  where: "the Claude Code session transcript; .claude/.rule-incidents.jsonl for the merge-gate denies"
  retention: "session transcript lifetime; incidents ledger per log-rotation"

discoverability_test:
  # The flag letter is supplied by printf's %s so the probe's own command text does not trip the guard
  # when an agent runs it through the Bash tool (a JSON f escape does not survive: the tool-call
  # layer decodes it first, measured 2026-12-09). Verified today: the hook prints a deny envelope whose
  # reason does NOT yet contain "bracket" (measured on origin/main); after P2 it does. The expected
  # value is one whitespace-free literal so Check 10's tokenizer (any-token substring match) can match it.
  command: "printf '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"pgrep -%sa x\"}}' f | bash .claude/hooks/pkill-self-match-guard.sh"
  expected_output: "bracket"
```

## Guard Contract

### Guard 1 — pkill `-f` arm: a non-executed heredoc body does not trigger, an executed one does

**Property.** The `-f` arm denies every command in which a `pkill`/`pgrep` with `-f` can execute, and
stops denying only commands in the CLOSED shape list of D1-amend: every `<<` opener a whole quoted
delimiter owned by a sink (`cat`, `tee`, `git commit`, `gh (pr|issue) (create|comment|edit)`) with
nothing after it but redirections, bodies ending at the first exact terminator, only allowed command
words in the residue, no `>(`/`<(`/backtick/`()`/`function`/`alias`/stray `$`, and safe redirect
targets. Any helper failure is a deny.

**Assembly.** One chokepoint: the `-f` trigger test in `.claude/hooks/pkill-self-match-guard.sh` (the
`grep -qE "\b(pkill|pgrep)\b[^|;&]*[[:space:]]-[a-zA-Z]*f"` line). The raw `$CMD` decides unless the
self-contained guard-local helper `_pk_heredoc_prose_only` returns 0; that helper is the only switch. It
walks EVERY `<<` occurrence in the raw command (condition 1 per opener), removes bodies with its own
first-exact-terminator matcher (condition 2), and judges the residue (3) and the raw command (4, 5).
It does not use the shared `strip_heredocs`. Any other place that tests the spelling (the reason's
`TOOL_USED` extraction) reads the raw command and does not decide. Equivalent mutants, stated so no one
hunts a killing row: "helper-0 exits 0 instead of calling `readonly_arm`" (no allowed residue word can
form a read-only `ps` stage, so arm 2 never fires either way).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Condition (1) accepts a `<<` after `#` or inside quotes (prefix class `.*` instead of `[^#'"]*`) | RED: F18a, F18b allow |
| 2 | Condition (1) accepts a partly quoted delimiter (`(\w+)` not bound to both quotes) | RED: F18c, F18d, F18e allow |
| 3 | Second member: condition (1) checked only on the FIRST opener | RED: F6b allows |
| 4 | Condition (2): a body ends at the LAST exact terminator, not the first | RED: F18f allows |
| 5 | Drop condition (3), the residue command-word allowlist | RED: F11, F19a allow |
| 6 | Drop condition (4), the metacharacter refusal | RED: F19c, F19e allow |
| 7 | Drop condition (5), the redirect-target check | RED: F19b allows |
| 8 | Condition (1) SINK for `gh` widened to any subcommand | RED: F19d allows |
| 9 | Helper error or time-budget overrun returns 0 (fail open) | RED: F8 allows |
| 10 | Run the trigger over `strip_command_bodies` (quotes blanked) for non-heredoc commands | RED: F3 allows |
| 11 | Reason paragraph dropped | RED: F3 reason assertion |

Harness rows: (H1) delete the F4 `run_case` line — `MIN_ASSERTIONS` (set to the exact new total) goes
RED; (H2) must-PASS inputs that are not canonical fixtures: `git commit -F- <<'EOF'` (F2),
`gh pr comment 1 --body-file -` (F14) and the `git commit -m "$(cat <<'EOF'` value form (F20), allowed
only because of the change.

**Anchor.** The `MIN_ASSERTIONS` floor and the `grep-q-pipe-guard.test.sh` file-exact pin (`= | 4`) are
stored values in the same diff; the row set is reviewed in the PR, and `grep-q-pipe-guard` is a separate
suite whose pin this diff must not edit.

### Guard 2 — merge-gate hint appears exactly when a disarm-bearing command is refused

**Property.** A refused command carrying `--disable-auto` gets the bare-disarm sentence in its deny
reason, a refused command without it never does, and no deny/allow decision changes.

**Assembly.** Two deny sites, one source: `merge_disarm_hint` in `.claude/hooks/lib/incidents.sh`,
called from the uncommitted-changes deny in `.claude/hooks/pre-merge-rebase.sh` and the unpushed-commits
deny in `.claude/hooks/ship-unpushed-commits-gate.sh`. The decision path stays `merge_disarm_only`
(unchanged) at both hooks' early exits.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Hint printed unconditionally | RED: (b) rows in both suites |
| 2 | Dispatch: `merge_disarm_hint` returns empty always (or the caller drops `$h`) | RED: (a) rows in both suites |
| 3 | Second member: only `pre-merge-rebase.sh` wired, `ship-unpushed-commits-gate.sh` not | RED: `t18_disarm_hint` (a) |
| 4 | `merge_disarm_only` loosened to accept a pipe | RED: existing T-D2 / T17 lookalike rows |

Harness rows: (H1) a suite edit that asserts on stdout instead of `permissionDecisionReason` makes (a)
vacuous — guarded by asserting the deny decision AND the sentence on the parsed reason; (H2) must-PASS:
the bare disarm on a dirty, unpushed tree is still allowed (existing T-D1 / T16).

### Guard 3 — redaction-gate failure messages forward only configuration text

**Property.** On every non-zero gate outcome `proposal-queue.sh` exits 1 and writes nothing to the
queue, and it forwards child stderr only when the child's rc is 2, as one line sanitized by `CTRL_RE`
and cut to 300 characters; every other outcome is a fixed string.

**Assembly.** One chokepoint: `scrub_file` in `proposal-queue.sh`, reached from `enqueue` (body),
`decide` and `apply` (rationale via `scrub_text`). The child is whatever `SOLEUR_RETROSPECTIVE_REDACT_SH`
or the default `retrospective-redact.sh` names.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Forward stderr on rc 1 too | RED: GQ2 (child line present) |
| 2 | Forward stderr on any non-zero rc (not only 2) | RED: GQ3 (canary present after `(rc=127)`) |
| 3 | Dispatch: the rc=0-and-no-output arm falls through to reading a missing file (crash) or exits 0 | RED: GQ5 |
| 4 | Drop the 300-character cut, the CTRL_RE pass, or the C1/bidi widening | RED: GQ4 |
| 5 | Second member: the `apply` caller path (`scrub_text`) bypasses `scrub_file` | RED: GQ1 (apply arm) |
| 6 | Forward the FIRST stderr line, or the last line even when empty | RED: GQ4 (canary or empty tail) |
| 7 | Decode stderr strictly (`text=True` without `errors="replace"`) | RED: GQ6 (traceback, no fixed string) |

Harness rows: (H1) GQ1 must assert the proposal file is byte-identical, not only rc (a write-then-fail
mutant passes an rc-only check); (H2) must-PASS: AP1 (clean rationale) still applies with rc 0.

### Guard 4 — postmerge runs only classifier-approved, opt-in plan steps

**Property.** Phase 5.85 executes a plan line only when `plan-agent-steps.sh --list` printed it as
`run`, byte-identical; the classifier prints `run` only for a line that, after `<N>`/`<MAIN_ROOT>`
substitution, carries no other placeholder, no metacharacter and no refused flag, and is either a
read-only `gh`/`git` verb or a call of a regular, in-tree script whose header carries `# postmerge-safe`;
any classifier error runs nothing.

**Assembly.** One chokepoint: the per-line classification function in
`plugins/soleur/skills/postmerge/scripts/plan-agent-steps.sh`, fed by exactly one walk (every
non-comment line of every ```bash fence under every heading carrying both `post-merge` and
`agent-run` in the ONE plan the lookup selected). The ordered checks are substitution -> placeholder ->
metacharacter -> flag -> allowlist (gh/git verb table, or script path + `git ls-tree` mode + marker).
Execution is outside it: the SKILL.md prose only executes `run` lines.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Metacharacter check runs BEFORE placeholder substitution (or is dropped) | RED: PS8 (`; terraform apply` prints `run`) |
| 2 | Marker check dropped (any in-tree script runs) | RED: PS9 |
| 3 | `gh api` accepted with `-f`/`--input`/`graphql` | RED: PS12 |
| 4 | Second member: only the FIRST matched heading's fence is classified, later steps printed as `run` unchecked | RED: PS15 |
| 5 | Lookup by `branch:` first instead of the merge diff | RED: PS3/PS5 |
| 6 | Internal error exits 0 with partial output | RED: PS13 |
| 7 | Symlinked or `..` script accepted | RED: PS10 |

Harness rows: (H1) PS1 must assert all 10 lines byte-identical after substitution, not only a count;
(H2) must-PASS: this plan's own block (PS1) classifies as 10 `run` lines.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Implement the 8 approved retrospective proposals whose ids start with r13707- in .soleur/retrospective-proposals/, in ONE PR." [brief] | Phases 1-7, single PR #13813 | mapped |
| 2 | "Read each proposal in full ... and implement exactly what it proposes, with the tests it names." [brief] | Phases 1-7 (each proposal's Corrected + Verification rows) | mapped |
| 3 | "After the PR merges, mark each of the 8 applied with: bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id <id> --pr <merged PR number> --rationale \"<one line>\" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals, then confirm each now shows status applied." [brief] | `### Post-merge (agent-run, no operator step)` | mapped |
| 4 | "(That is a post-merge step for the plan to list; do not run it.)" [brief] | listed only, not run in planning | mapped |
| 5 | "Standing limits: no prod apply, no workflow dispatch and no credential change without the owner's typed go. Never read secrets. Never open doppler.json." [brief] | no phase does any of these; D5 forbids postmerge from running such steps | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 / proposal-queue.sh, retrospective-redact.sh, both tests | asks 1-2 (proposals r13707-redaction-gate-names-cause-and-apply-prints, r13707-test-queue-gate-cause-and-apply-stdout) | asked |
| Phase 2 / pre-merge-rebase.sh, ship-unpushed-commits-gate.sh, tests | asks 1-2 (r13707-merge-gate-refusal-names-bare-disarm) | asked |
| `.claude/hooks/lib/incidents.sh` `merge_disarm_hint` | — | inferred — justification: one copy of the sentence so the two deny sites the proposal names cannot drift (D7, CTO-ruled) |
| Phase 3 / pkill-self-match-guard.sh + test (strip re-scan, reason paragraph, F1-F3, F7) | asks 1-2 (r13707-pgrep-f-arm-search-literal-hint) | asked |
| Phase 3 / the sink-allowlist helper `_pk_heredoc_prose_only` and rows F4-F6, F8-F17 | — | inferred — justification: the proposal leaves the executed-heredoc decision open ("follows the accepted-gap decision the operator picks"); for a process-signalling arm the shared stripper alone measured three false allows, so the narrow allowlist that falls back to deny was CTO-ruled (D1) |
| Phase 4 / ship, merge-pr, poll fixtures | asks 1-2 (r13707-shard-red-line-names-disarm-first) | asked |
| Phase 4 step 3 / ship prose tightening | — | inferred — justification: the skill-body byte ceiling (merge-base read) cannot be raised in this PR, so the echo must be paid for inside ship/SKILL.md (D4) |
| Phase 5 / review SKILL.md + risk-tier-and-fix-rounds.md | asks 1-2 (r13707-seat-report-size-cap) | asked |
| Phase 5 step 2 / `/var/tmp` bullet rewrite | — | inferred — justification: one findings-file convention; leaving the old path would give seats two contradictory destinations (D3) |
| Phase 6 / postmerge SKILL.md (Phase 5.85: run each step in a detached worktree of the merge commit, rc per step, deferral resume line) | asks 1-2 (r13707-postmerge-runs-plan-agent-steps-before-handoff) | asked |
| Phase 6 / `plan-agent-steps.sh` + its suite, plan lookup, step allowlist, placeholders, `# postmerge-safe` marker, metachar/flag refusals, `blocking_failures` wiring, suite registrations | — | inferred — justification: the proposal says "run each step ... Report each step's rc"; running arbitrary plan lines unattended needs a lookup and a bounded runnable set (D5, CTO-ruled R1-R3) |
| Phase 5 step 4 / follow-up issue for an enforced seat contract; Phase 7 / follow-up issue for `13751-06` | — | inferred — justification: wg-when-deferring-a-capability-create-a (plan-review CTO devex F3/F4) |
| Phase 7 / new learning | asks 1-2 (r13707-learning-skill-tail-lost-after-compaction) | asked |
| Post-merge (agent-run) section | ask 3 | asked |

### Split Assessment

- Subsystems touched: 4 — `.claude`, `plugins/soleur`, `knowledge-base`, `scripts` (two registration lines only)
- Planned files: 22 code/skill/learning/registration files (17 edits + the 2 registrations + 3
  creates) + 4 pipeline files (this plan,
  `specs/feat-one-shot-r13707-retro-proposals/{decision-challenges,session-state,tasks}.md`) = 26 |
  Estimated changed lines: ~750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The subsystem-root threshold (>= 4) is reached only through two
  registration lines in `scripts/`, and the operator's explicit instruction is ONE PR (ask 1); the
  postmerge classifier is the one piece that could split out, but P7 is one of the eight approved
  proposals and its tested classifier is what makes it safe.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1 (P1) `bash .claude/hooks/pre-merge-rebase.test.sh` and
  `bash .claude/hooks/ship-unpushed-commits-gate.test.sh` exit 0 with the new rows: a dirty / unpushed
  tree plus `gh pr merge 7 --disable-auto 2>&1 | grep -v x` is denied and the reason contains the FULL
  hint sentence (both suites assert the whole sentence, per D7, not only `as a command of its own`);
  `gh pr merge 7 --squash --auto` is denied and the reason does not contain it; `gh pr merge $PR --disable-auto`
  is denied and the reason contains it (row c'); the bare disarm stays allowed (T-D1, T16 unchanged and
  green). `EXPECTED_CASES` moves 83 -> 84 and 49 -> 50 (one new case function each, rows (a), (b), (c')
  as loop iterations inside it).
- [ ] AC2 (P1) `grep -c 'as a command of its own' .claude/hooks/lib/incidents.sh` prints `1`, and neither
  hook file carries its own copy of the sentence.
- [ ] AC3 (P2) `bash .claude/hooks/pkill-self-match-guard.test.sh` exits 0 with F1-F20: sink heredoc
  bodies allowed (F1, F2, F14, F20); executed or non-sink heredocs denied (F4, F5, F6, F6b, F9a-c, F10,
  F11, F12a-f, F13, F16, F17); every D1-amend hole denied (F18a-f, F19a-e); a quoted search literal
  denied with the bracket hint (F3); the bracket form allowed (F7); helper failure denies (F8).
  `MIN_ASSERTIONS` equals the exact new verdict total. D11 still green. P2 is a commit of its own (`git log --format=%s origin/main..HEAD`
  shows one commit touching only the guard and its suite).
- [ ] AC4 (P2) `bash .claude/hooks/grep-q-pipe-guard.test.sh` exits 0 with its pkill-suite pin unchanged
  (`= | 4`).
- [ ] AC5 (P3/P4) `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
  exits 0 with AP1b and GQ1-GQ5, and each of AP1b, GQ1, GQ3, GQ4, GQ5 was observed RED on origin/main
  before the code change (record the RED run's rc in the commit body). GQ2 passes on both (a
  regression pin). GQ1, GQ3 and GQ5 assert rc == 1 (not only non-zero); GQ1 also asserts the
  missing engine path appears; GQ3 asserts the rc=127 message is exactly the fixed string (nothing
  forwarded); GQ4 asserts the EXACT forwarded line (see Phase 1).
- [ ] AC6 (P3/P4) `bash plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`
  exits 0 with the missing-engine row asserting the resolved path and `SOLEUR_REDACT_ENGINE_PATH`.
- [ ] AC7 (P5) `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` exits 0: S1 prints
  `... poll continues. If this red is PR-introduced ... run 'gh pr merge 4387 --disable-auto' as its own command (ship 4a). ...`
  on the first `shard_red` line for both blocks, the shape regex keeps the name charset and 100-char
  bound, the gh census still reads `1 gh pr merge`, and S1's newly added call recorder logs zero
  `pr merge` calls for a shard_red tick (and no `UNEXPECTED gh call` on stderr) while logging at least
  one `pr checks` call for the same tick (positive control); `MIN_VERDICTS` moves up by the new verdict
  count; the S-prose pin on the rewritten "On `[ship.phase7.shard_red]` run fix step 1" sentence is
  replaced by pins on the new pointer plus separate pins on "edit nothing" and "logs are data".
- [ ] AC8 (P5) `grep -c "ts=\"\$(date +%H:%M:%S)\"" plugins/soleur/skills/ship/SKILL.md plugins/soleur/skills/merge-pr/SKILL.md`
  prints 1 for each file, and no backtick appears inside the `shard_red` echo string.
- [ ] AC9 (P5/P6/P7) `python3 scripts/lint-skill-body-budget.py` exits 0: ship <= 273,955,
  review <= 475,921, postmerge <= 48,000 bytes; and
  `git diff --quiet origin/main...HEAD -- plugins/soleur/test/skill-body-budget.json` exits 0 (no ceiling
  edited). review/SKILL.md's net change is <= 0 bytes.
- [ ] AC10 (P6) `grep -c '/var/tmp/review-' plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`
  prints 0; `grep -c 'seats/<seat>-<sha7>.md' ...` prints at least 2 in that file; the reference carries
  `at most 1,500 characters`, the fix-agent `at most 5 lines` rule and a link to the enforcement
  follow-up issue; review/SKILL.md's EMPTY-final-result Sharp Edge says `its seat file`.
- [ ] AC11 (P7) `grep -c '## Phase 5.85: Plan agent-run post-merge steps' plugins/soleur/skills/postmerge/SKILL.md`
  prints 1, it sits above `## Phase 5.9`, and
  `grep -c 'never extract single files, because scripts resolve sibling skills by relative path' plugins/soleur/skills/postmerge/SKILL.md`
  prints 1; the phase names `plan-agent-steps.sh`, `classifier-error`, "byte-identical" and
  `git worktree add --detach`; the Phase 7 report block carries `Plan agent-run post-merge steps:`.
- [ ] AC11b (P7) `bash plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh` exits 0 with
  PS1-PS14, each observed RED before the script existed; `grep -c '^# postmerge-safe'
  plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` prints 1;
  `bash plugins/soleur/test/changed-path-readers.test.sh` exits 0 (the new diff reader is converted or
  carries a reasoned exemption row).
- [ ] AC12 (P8) The learning file exists at the proposal's `target_file` path with
  `category: workflow-patterns`, the four measured sizes, the three numbered rules, the proposal's
  transcript line citations, the "records, does not fix" sentence and a link to the `13751-06` tracking
  issue filed in the work phase.
- [ ] AC13 `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-09-fix-hooks-ship-review-r13707-retro-proposals-plan.md`
  exits 0 and reports 4 entries.
- [ ] AC14 `bash .claude/hooks/incidents.test.sh` exits 0.

### Post-merge (agent)

- [ ] AC15 The post-merge block ran exactly once (via postmerge Phase 5.85 or by hand, never both);
  each of the 8 `proposal-queue.sh apply` calls printed `applied <id> pr=<N>` with rc 0, and
  `proposal-queue.sh list --status applied --queue-dir <main checkout queue>` lists all 8 ids; any id not
  in `approved` is named in the session summary and not decided by the agent.

### Post-merge (agent-run, no operator step)

After `gh pr view 13813 --json state,number` reads `MERGED`, run this block EXACTLY ONCE, from a
detached worktree of the merge commit (`git worktree add --detach <tmp> <merge-sha>`; a full tree:
`apply` scrubs the rationale through `retrospective-redact.sh`, which resolves
`../../incident/scripts/redact-engine.py` by relative path). Never extract single files.

- **Who runs it.** If the postmerge run that handles this PR already has Phase 5.85 (it ships in this
  PR), 5.85 runs the block and its report line must read `ran=10 failed=0 skipped=0`; do NOT run it again
  by hand (a second `apply` on an `applied` id exits non-zero by design). Otherwise run each line by hand,
  once.
- **`<N>`** is the merged PR number (expected 13813; take it from `gh pr view 13813 --json number`).
  **`<MAIN_ROOT>`** is the main checkout root (here `/data/git-repositories/jikig-ai/soleur`, so the
  queue path equals the brief's literal `--queue-dir`). `plan-agent-steps.sh` substitutes both; a
  manual run must substitute both too - left literal, bash reads `<N` as a redirect from a file named
  `N`.
- Every line is self-contained (5.85 runs each line as its own argv via `plan-agent-steps.sh --run`,
  never `bash -c`, R-585; nothing carries between lines), carries no `; & | $` backtick `< > ( )` after substitution (the rationales use commas, not
  parentheses or semicolons), and reaches the queue through `<MAIN_ROOT>`, because the queue is
  gitignored and exists only in the main checkout, not in the detached worktree. `proposal-queue.sh`
  carries `# postmerge-safe` (Phase 6 step 3), so the classifier marks every line `run`.

```bash
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --status approved --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-merge-gate-refusal-names-bare-disarm --pr <N> --rationale "Merge-gate denies now name the bare disarm form, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-pgrep-f-arm-search-literal-hint --pr <N> --rationale "Deny hint names the bracket form and the Write tool with --body-file, heredoc relief rejected by R-S2 as O of L squared and fail-open, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-redaction-gate-names-cause-and-apply-prints --pr <N> --rationale "Redaction gate failures name their cause and apply prints its result line, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-test-queue-gate-cause-and-apply-stdout --pr <N> --rationale "AP1b and GQ1-GQ6 pin the gate cause and apply stdout, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-shard-red-line-names-disarm-first --pr <N> --rationale "Phase 7 shard_red line tells the agent to disarm before any edit, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-seat-report-size-cap --pr <N> --rationale "Seat replies capped at 1,500 chars with findings in the run-dir seat file, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-postmerge-runs-plan-agent-steps-before-handoff --pr <N> --rationale "postmerge Phase 5.85 runs the agent-run post-merge steps of a plan, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-learning-skill-tail-lost-after-compaction --pr <N> --rationale "Learning on the 20,000-char skill re-injection cutoff added, PR <N>" --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --status applied --queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals
```

Each `apply` must print `applied <id> pr=<N>` and exit 0; the final `list` must show all eight
`r13707-` ids. Any id not in `approved` before its `apply` is named in the session summary and not decided
by the agent. These are local writes to the gitignored queue in the main checkout (allowlisted by D5: a
`# postmerge-safe` repo script under `plugins/`); no production write, dispatch or credential is
involved.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled all technical forks (D1-D7, D3a, D4b, D5-R1..R3, D5-lookup) and named five risks, each now
carried in the plan: unescaped backticks running the disarm (D4b), the pkill reason pin (Phase 3 header
edit; D11 unaffected), the shared `default` run-dir (D3 accepted gap), the #13709 overlap (rebase note,
re-run budget and poll fixtures after rebase), and the plan lookup cardinality (D5: 0 -> report, >1 -> run
nothing).

**Plan review (2026-12-09).** DHH, Kieran, code-simplicity, a CTO devex lens, a scoped advisor and a
sharp-edges pass reviewed the plan. Applied: D1 revised to a sink allowlist after three false allows were
measured (CTO re-ruling); D2 reduced to rc-2-only forwarding (R4); D5 amended with a step allowlist,
detached merge-commit worktree, placeholder skip and single report line (R1-R3), plus the diff-first
plan lookup (Kieran); the review/SKILL.md pointer shrunk to `its seat file` (R5 part 2); the post-merge block
made self-contained and run-once; new pkill rows F9-F17; follow-up issues for the unenforced seat cap and
`13751-06`. Kept against reviewers (User-Challenges, recorded in decision-challenges.md): the proposal's
verbatim merge-queue sentence in the echo, the verbatim P1 hint sentence, the `redaction gate
unavailable (rc=2)` wording and the learning's `target_file` path.

No Product/UX gate: no file in Files to Edit/Create matches a UI-surface path; the change is agent
tooling and skill prose.

## Test Scenarios

<!-- lint-infra-ignore start: describes the classifier refusing these commands; nothing here is a step to run -->
| ID | Scenario | Expected |
|---|---|---|
| T1 | Reviewed branch, dirty tracked file, `gh pr merge 7 --disable-auto 2>&1 \| grep -v x` | deny; reason has `Uncommitted changes detected` + `as a command of its own` |
| T2 | Same tree, `gh pr merge 7 --squash` | deny; reason lacks the sentence |
| T3 | Unpushed commit, the T1 command | deny; reason has `local commit(s) not pushed` + the sentence |
| T4 | Unpushed commit, bare `gh pr merge 123 --disable-auto` | allow (T16) |
| T5 | `cat > f <<'EOF'` whose body names the `-f` spelling | allow |
| T6 | `bash <<'EOF'` running the `-f` spelling | deny |
| T7 | quoted search literal of the `-f` spelling | deny + bracket hint |
| T8 | `apply` on an approved proposal | stdout `applied <id> pr=<N>`, rc 0 |
| T9 | `apply` with the engine path missing | rc 1, stderr names `redact-engine.py` and the path; file unchanged |
| T10 | content rejection | `rejected content (rc=1)`, no child line |
| T11 | Phase 7 poll, non-required red | first `shard_red` line carries the disarm command for PR 4387; no gh merge call made by the poll |
| T12 | postmerge on this PR, whose plan has `### Post-merge (agent-run, no operator step)` (the fixture is this plan's own block; unit-pinned by PS1) | Phase 5.85 runs from a detached worktree of the merge commit, `plan-agent-steps.sh --list` prints 10 `run` lines, the run finds the main-checkout queue through `<MAIN_ROOT>`, prints `step=<n> rc=0` for all 10 lines and `ran=10 failed=0 skipped=0` in the Phase 7 report |
| T13 | a plan step `gh workflow run x.yml` or `terraform apply` | `step=<n> skipped=not-allowlisted`, not in `blocking_failures` (PS6) |
| T14 | a plan step carrying `<SOME_VALUE>` | `step=<n> skipped=unresolved-placeholder` (PS7) |
| T16 | a plan step `bash scripts/x.sh; terraform apply` | `skipped=metachar` (PS8) |
| T17 | a plan step calling an unmarked repo script | `skipped=not-marked` (PS9) |
| T15 | `cat > f <<'EOF'; ` + an executed `pkill` + `-f` (opener tail) | deny |
<!-- lint-infra-ignore end -->

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- **The pkill guard reads Bash command text, heredoc bodies included, until Phase 3 lands - and still
  reads every non-heredoc argument after it.** Every test fixture and doc line naming the `-f` spelling
  must be written with the Write/Edit tools; a `cat <<EOF` or a grep for it is denied (reproduced twice
  during this planning run, once by a planner grep pattern). A post-merge `--rationale "..."` naming the
  spelling would also be denied, so the rationale says `pkill/pgrep arm`.
- **Two byte ceilings with almost no headroom.** review/SKILL.md has 1 byte and ship/SKILL.md 87 bytes;
  `scripts/lint-skill-body-budget.py` reads the ceiling from the merge base, so editing
  `skill-body-budget.json` in this PR fails. Measure `wc -c` after every edit to those two files, and do
  not drop a load-bearing condition while trimming
  (`2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`).
- **The poll census and the echo.** A `gh pr merge` inside an `echo` on a line that also has `$(` or a
  backtick counts as a merge in the fixture census. Keep the `ts=` line split (D4b) in both blocks.
- **Overlap with open draft PR #13709** (pre-merge-rebase.sh + test, merge-pr/SKILL.md, postmerge/SKILL.md,
  risk-tier-and-fix-rounds.md, ship-phase-7-poll-fixtures.test.sh). Whichever merges second rebases and
  then re-runs the poll fixtures and `lint-skill-body-budget.py`, not just the text conflict resolution.
  13709 also rewrites merge-pr's `shard_red` prose paragraph; this plan edits only the merge-pr echo line.
- **Concurrent full-gate run.** Another worktree's `test-all.sh` was live at plan time; run suites by name
  and the affected selection, never the full gate concurrently.
- **`grep-q-pipe-guard.test.sh` pins counted pipe hits per file** (`pkill-self-match-guard.test.sh = 4`,
  `ship-phase-7-poll-fixtures.test.sh = 1`). New rows use herestrings.
- **Pins that move together in the pkill suite:** `MIN_ASSERTIONS`, the `grep-q-pipe-guard` file pin
  (must NOT move) and D11 (the reason's first line, must NOT move). Put this list in the guard suite's
  header comment.
- **Run the post-merge block once.** postmerge Phase 5.85 ships in this PR; if the postmerge run that
  handles this merge has it, it runs the block and a hand run afterwards fails every `apply` (the ids are
  no longer `approved`).
- **The shared heredoc stripper blanks the opener-line tail.** `strip_heredocs` deletes everything from
  the delimiter's closing quote to the terminator, so a `; cmd` after `<<'EOF'` disappears from its
  output. Never use its residue alone to decide that nothing executes; the pkill helper checks the raw
  opener line (D1 condition 2).
- **Plan lookup by `branch:` is ambiguous** (7 duplicate values, about 1,056 archived plans without the
  key, measured at plan review): Phase 5.85 reads the merge's own diff first.
