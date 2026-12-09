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
| P7: postmerge "Sharp Edges" | postmerge has no Sharp Edges section (Notes / Graceful Degradation); budget 48,000 vs 41,260 | New phase + one Notes bullet |
| P2: arm 2 strips heredocs via `strip_heredocs` | True (`readonly_arm`); `incidents.sh` is sourced lazily inside `readonly_arm` only, so the `-f` arm has no `strip_heredocs` today | Source the lib in the `-f` arm, fail-soft to the raw command |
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
- PL2: Writing about or searching for the `pkill -f` spelling (heredoc body, quoted search literal) is
  not mistaken for running it, and the refusal says how to write it (P2).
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
  review/SKILL.md copy of the seat path (R5); the postmerge skipped-step follow-through and the duplicate Notes bullet (R3); the "PR worktree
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
  **Revised ruling.** Ruled by CTO agent, 2026-12-09: the `-f` arm ignores heredoc bodies only when ALL
  hold, else the raw scan decides (today's deny): (1) every heredoc delimiter is quoted (`<<'X'`,
  `<<"X"`, `<<-'X'`); (2) on every opener line the text after the delimiter is only whitespace,
  redirections (`>f`, `>>f`, `2>&1`) or the closing `)`/`"` of a `"$(cat <<'X'` form - checked on the
  RAW command; (3) the command word owning each heredoc is a non-executing sink: `cat`, `tee`,
  `git commit` (`-F-` / `-F -`), `gh` with `--body-file -` / `-F -` / `--body "$(cat`; (4) the stripped
  residue holds no interpreter or launcher word (`bash sh zsh dash ksh source . eval exec python python3
  node perl ruby ssh xargs sudo env nohup setsid timeout command builtin nice stdbuf flock watch script
  unshare chroot parallel at awk`); (5) a sink's stdout is not piped (`|`) to anything but `tee <file>`;
  (6) the stripped residue no longer matches the trigger. Any helper error, regex failure or time-budget
  overrun takes the raw scan: this arm never fails open. The logic is a helper LOCAL to the guard;
  `strip_heredocs` semantics do not change for its other consumers (`strip_command_bodies`,
  `guardrails.sh`, `readonly_arm`). P2 lands in its own commit so it can be reverted alone - a shared
  stripper cannot decide alone for a command that signals processes; a narrow sink allowlist that falls
  back to deny is the stricter default, and F1/F2 (prose in a file or a commit message, the common false
  deny) still get relief.
- **D2 (P3, rc taxonomy; revised at plan review).** Ruled by CTO agent, 2026-12-09 (R4, replacing the
  first four-arm ruling and its traceback arm): only rc 2 forwards stderr, as ONE line (the last
  non-empty one) passed through `CTRL_RE` and cut to 300 characters:
  `redaction gate unavailable (rc=2): <line>`. Every other outcome prints a fixed string with nothing
  forwarded: rc 1 -> `rejected content (rc=1)`; any other non-zero rc -> `redaction gate unavailable
  (rc=N)`; rc 0 with no output file -> `redaction gate unavailable (rc=0): no output written`. Exit 1 in
  every case. Rationale: the proposal asks only that rc=2's configuration cause be named; Python's
  uncaught exceptions exit 1, which already never forwards, so a separate traceback arm guards a
  hypothetical. The cut stays because rc 2 can also come from bash or python3 themselves, not only from
  the script's fixed lines. Hidden assumption made explicit: `retrospective-redact.sh`'s unknown-flag rc=2
  line echoes `$1`, which is safe only because `proposal-queue.sh` builds that argv itself.
- **D3 (P6, one findings-file convention).** Ruled by CTO agent, 2026-12-09: use
  `<run-dir>/seats/<seat>-<sha7>.md` (absolute: `$(git rev-parse --show-toplevel)/.soleur/runs/${RUN_ID:-default}/seats/...`);
  rewrite the `/var/tmp/review-<pr>-<seat>.md` bullet to it; the full contract (1,500-character reply
  format; fix agents: SHA, suites with rc, at most 5 lines) lives in `risk-tier-and-fix-rounds.md`;
  review/SKILL.md changes only the "EMPTY final result" Sharp Edge, net <= +1 byte; `WROTE <path>` stays.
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
  frontmatter at the merge SHA, zero matches -> `no plan found`, more than one -> run nothing.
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
    pass absolute paths (this plan's `--queue-dir` is absolute).
  - **Reporting (R3).** In-phase `step=<n> rc=<rc>` / `step=<n> skipped=<why>` lines; only FAILED steps go
    into Phase 5.9 `blocking_failures` (skips do not); one Phase 7 summary line that also counts skips. No
    follow-through filing: every skip is already in the report.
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

Order: tests first (RED on origin/main), then code. One commit per phase.

### Phase 1 — P3 + P4: redaction-gate cause and `apply` result line

1. RED rows in `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`, beside
   AP1..AP11 (each builds its own queue via `ap_queue`):
   - **AP1b** `apply` stdout is exactly `applied ap-ok pr=4242` (stdout captured apart from stderr).
   - **GQ1** `SOLEUR_REDACT_ENGINE_PATH="$TMP/gq1-no-such-engine.py"` + `apply`: rc != 0, stderr contains
     `redaction gate unavailable (rc=2)` and `redact-engine.py`, proposal file byte-identical (`cmp`
     against a copy taken before the call), and no `applied` audit row.
   - **GQ2** content rejection (the Case 13 base64-secret body through `enqueue`): stderr contains
     `rejected content (rc=1)` and does NOT contain `post-scrub verification failed` (the child's line).
   - **GQ3** stub redact script via the existing seam `SOLEUR_RETROSPECTIVE_REDACT_SH`: exits 127 after
     printing a canary line; stderr says exactly `redaction gate unavailable (rc=127)` with nothing after
     it, and the canary is absent (fixed string on every rc but 2, D2).
   - **GQ4** stub exits 2 with a last line of 400 characters carrying an ESC byte: the forwarded text is
     at most 300 characters after the `(rc=2): ` prefix and carries no control byte.
   - **GQ5** stub exits 0 and writes no output: `redaction gate unavailable (rc=0): no output written`.
   - Bump the final pin `[[ "$passes" -eq 169 && ... ]]` by the number of new `pass` rows.
   - `ap_queue`'s setup `apply` call: send stdout to `/dev/null` so the new line does not litter the log.
2. RED row in `test/retrospective-redact.test.sh`: run with `SOLEUR_REDACT_ENGINE_PATH="$TMP/missing-engine.py"`;
   rc 2 and stderr contains that exact path and `SOLEUR_REDACT_ENGINE_PATH`. Bump `[[ "$passes" -eq 20 ]]`.
3. Code, `scripts/retrospective-redact.sh`: the missing-engine line becomes
   `retrospective-redact: ADR-095 redact-engine.py not found or unreadable at $REDACT_ENGINE (set SOLEUR_REDACT_ENGINE_PATH, or run from a full checkout)`.
4. Code, `scripts/proposal-queue.sh` `scrub_file`: implement D2. Only on rc 2, take the last non-empty
   stderr line, apply `CTRL_RE.sub(" ", ...)`, cut to 300 and append it after `(rc=2): `; every other
   outcome prints its fixed string. Keep `capture_output=True` (never merge the child's streams). Exit 1
   unchanged. Add a one-line comment that rc 2 is forwarded because this script builds the child's argv.
5. Code, `apply`: after `append_audit(...)`, `print(f"applied {prop_id} pr={pr_number}")`, then `sys.exit(0)`.
6. Header usage comment for `apply`: say it prints `applied <id> pr=<N>` on success.

### Phase 2 — P1: merge-gate refusals name the bare disarm

1. RED rows:
   - `.claude/hooks/pre-merge-rebase.test.sh`, new `t_d3_disarm_hint` on the T-D1 `work2` fixture shape
     (reviewed branch + dirty tracked file, so the review-evidence deny cannot mask the uncommitted-changes
     deny): (a) `gh pr merge 7 --disable-auto 2>&1 | grep -v x` -> deny, reason contains
     `as a command of its own` and `Uncommitted changes detected`; (b) `gh pr merge 7 --squash` -> deny,
     reason does NOT contain `as a command of its own`; (c) the bare disarm stays allowed (T-D1 already
     pins it; cite it, do not duplicate). Bump `EXPECTED_CASES=83`.
   - `.claude/hooks/ship-unpushed-commits-gate.test.sh`, new `t18_disarm_hint` on `_t16_unpushed_fixture`:
     the same (a)/(b) pair against `local commit(s) not pushed`. Bump `EXPECTED_CASES=49`.
2. Code, `.claude/hooks/lib/incidents.sh`: add `merge_disarm_hint <raw-command>` directly below
   `merge_disarm_only`. It prints, with a leading space,
   `` A disarm passes this gate only as a command of its own: `gh pr merge <N> --disable-auto` (optionally `-R owner/repo`, `>/dev/null`, `2>&1`). No pipe, no quotes, no other command on the line. Run that alone first; do not commit or push to get past this. ``
   (the proposal's verbatim sentence). Plan review (Kieran) noted `merge_disarm_only` refuses any `$` in
   its `tr` precheck, so `gh pr merge $PR --disable-auto` is still refused, and asked to add "a literal PR
   number, no `$VAR`"; sharp-edges asked to phrase the hint as a branch so it does not contradict the
   base reason's "commit/push" act. Both change the approved wording and are recorded as User-Challenges
   in decision-challenges.md; the plan uses the verbatim sentence. Add row (c') to both suites anyway
   (behaviour, not wording): `gh pr merge $PR --disable-auto` on the dirty fixture -> deny, reason
   carries the sentence - so the `$VAR` case is pinned whichever wording the operator later picks.
   when `grep -qF -- '--disable-auto' <<<"$1"` matches (herestring, never a pipe), and nothing otherwise.
   No `*...*` glob on the raw command (the lib's own comment: quadratic in bash).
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
   - **F5** `cat <<'EOF' | bash` + the same body -> deny (condition 5).
   - **F6** an F1-shaped heredoc FOLLOWED by an unquoted executed `pkill` + `-f foo` line -> deny (second
     member after a compliant first).
   - **F7** a `grep -rn` with the bracket form (`-[f]`) -> allow (the form the hint teaches).
   - **F8** lib-missing fallback: copy only the hook into a temp dir with no `lib/incidents.sh`, feed F1
     -> deny (raw scan, today's behaviour).
   - **F9a/F9b/F9c** opener-tail (D1 shape A): `cat > f <<'EOF'` followed on the SAME line by `; `,
     `&& ` and `| ` and an executed `pkill` + `-f node` -> deny each (condition 2).
   - **F10** unquoted delimiter (shape B): `cat <<EOF` + `$(` executed `pkill` + `-f node` `)` + `EOF` ->
     deny (condition 1).
   - **F11** write-then-run (shape C): `cat > x.sh <<'EOF'` + an executed-looking body line + `EOF` +
     `bash x.sh` -> deny (condition 4).
   - **F12a/F12b/F12c** non-sink owners: `python3 - <<'EOF'`, `sudo bash <<'EOF'` and
     `timeout 5 bash <<'EOF'` with the spelling in the body -> deny (conditions 3/4).
   - **F15** (Guard 1 mutation 3's row; no existing row has this shape) an F1-shaped heredoc whose body
     names the spelling, then a read-only count stage `n=$(ps -eo args | grep -c test-all.sh)` -> deny
     through arm 2 (proves the helper-0 branch falls through to `readonly_arm` instead of allowing).
     Write it so the `grep-q-pipe-guard.test.sh` pin for this file stays `= | 4` (that guard counts
     `grep -q` pipes; `grep -c` inside a fixture string must be checked against the pin, not assumed).
   - **F13** `tee >(bash) <<'EOF'` + the spelling -> deny (condition 4: `bash` in the residue).
   - **F14** `gh pr comment 1 --body-file - <<'EOF'` with the spelling in the body -> allow (third sink).
   - **F12d/F12e** `env bash <<'EOF'` and `/bin/bash <<'EOF'` with the spelling -> deny (condition 3).
   - **F16** `$(cat <<'EOF'` + the spelling + `EOF` + `)` used as the COMMAND WORD (not the value of
     `--body`, `-m` or `-F`) -> deny. Condition (3) therefore allows the `"$(cat <<'X'` form only as the
     value of `gh ... --body` or `git commit -m`; anywhere else it is a raw scan.
   - **F17** `cat <<'EOF' | \` + newline + `bash` + body -> deny (condition 5 across a line continuation).
   - Bump `MIN_ASSERTIONS=139` by the number of new assertions. D11 still passes (the reason's opening line
     is unchanged).
2. Code, `.claude/hooks/pkill-self-match-guard.sh`:
   - Keep the raw trigger as the fast path. Only when it matches AND the command contains `<<` (bash
     regex test, not a glob) call a guard-local helper `_pk_heredoc_prose_only "$CMD"` that implements
     D1 conditions (1)-(6) and returns 0 only when all hold. It sources `lib/incidents.sh` fail-soft
     (reuse `readonly_arm`'s existing lazy-source line, do not write a second one) and calls
     `strip_heredocs` for the residue; a missing lib, a non-zero helper rc, or a perl/grep failure
     returns 1 (raw scan). If it returns 0, take the negative path (`readonly_arm`) exactly as an
     unmatched command does.
   - Condition (2) is checked on the RAW command, per opener line: after the quoted delimiter only
     `[[:space:]]*`, redirections, `)` or `"` may follow. That alone closes shape A, because
     `strip_heredocs` blanks the opener tail.
   - Condition (3) reads the command word of the pipeline segment that owns each `<<`: `cat`, `tee`,
     `git commit` with `-F-`/`-F -`, or `gh` with `--body-file -`/`-F -`/`--body "$(cat`. Anything else is
     a raw scan. Do not edit `strip_heredocs` or `_incidents_heredoc_re` (shared with
     `strip_command_bodies`, `guardrails.sh`, `readonly_arm`).
   - P2 is its own commit (D1), so a revert takes it out alone.
   - Append to the `-f` reason: `\n\nSearching for or writing this text, not running it? Break the token so it no longer matches (a bracket around the flag letter in a grep pattern), or put prose in a quoted heredoc or a \`--body-file\`.`
   - Header: replace "its behaviour and reason text are unchanged by #8330" and "byte-identical to its
     pre-#8330 form (plan AC6 diffs the reason string)" with a note on this change; add an accepted-gap
     entry stating the `-f` arm does NOT share arm 2's executed-heredoc gap (A17) and why.

### Phase 4 — P5: the `shard_red` line says disarm first

1. RED rows in `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`: update the `sr_bad=` shape regex
   and the S1 literal row to the new tail (fixture PR `4387`); keep the name charset
   `[A-Za-z0-9 ._/(),-]{0,100}` and the per-row line counts. The census expectation `1 gh pr merge`
   stays as it is and must stay green. D4b amendment (CTO): S1 also asserts, through the fixture's
   recording gh stub, that a shard_red tick makes ZERO `pr merge` calls - the text census alone does not
   prove the disarm text never runs.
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
   result": "a scratchpad file" -> "its seat file" (-4 bytes; R5, Ruled by CTO agent, 2026-12-09). The
   path and the contract live only in `risk-tier-and-fix-rounds.md`; the skill body points, it does not
   repeat (the literal path would be about +60 bytes against 1 byte of headroom). Measure with `wc -c`.
4. Seats see only their spawn prompt, and the review spawn text sits past the 20,000-character
   re-injection cutoff (P8), so after a compaction the cap reaches a seat only if the lead re-reads the
   reference. This PR does not enforce the cap; file one follow-up issue in the work phase (a script line
   the lead runs, e.g. a `--brief` from `fix-round-seats.sh`, that prints the contract with the absolute
   findings path) and cite it in the reference bullet, so the cap is not mistaken for enforced.

### Phase 6 — P7: postmerge runs the plan's agent-run post-merge steps

`plugins/soleur/skills/postmerge/SKILL.md` (ceiling 48,000, now 41,260):

1. New `## Phase 5.85: Plan agent-run post-merge steps`, before Phase 5.9, implementing D5 as amended:
   - **Locate the plan** (CTO-ruled D5-lookup). First the plan files the merge itself ADDED or RENAMED:
     `git diff --name-only --diff-filter=AR <merge-sha>^1 <merge-sha> -- knowledge-base/project/plans`
     (ship archives the plan inside the PR, so the archived path appears here; a plan the PR merely
     edited does not count). Only when that yields none, fall back to the
     `branch:` key read inside the leading frontmatter block only (the frontmatter-bounded shape plan
     Phase 0.7 uses) across `plans/*.md` and `plans/archive/*.md`. The 0/1/many rule applies to whichever
     set is used: 0 -> `no plan found`; more than 1 -> run nothing and print the candidate paths. (Measured at plan review: 7 duplicate `branch:` values already
     exist and about 1,056 of 2,974 archived plans have no `branch:` key, so the diff-first lookup is what
     keeps a reused branch name from silently dropping the steps.)
   - **Sections:** headings whose text contains both `post-merge` and `agent-run` (case-insensitive).
   - **Steps:** each non-comment line of a ```bash fence in that section, backslash continuations joined,
     each run as its own `bash -c` (no state between steps). Substitute `<N>` with the merged PR number;
     any other `<...>` left -> `step=<n> skipped=unresolved-placeholder`.
   - **Allowlist:** runnable only `bash <repo-relative path>` or a direct repo-relative script under
     `plugins/`, `scripts/` or `.claude/`; read-only `gh` verbs (`view`, `list`, `checks`, `api` without
     `-X`); read-only `git` verbs. Anything else -> `step=<n> skipped=not-allowlisted`.
   - **Where:** always `git worktree add --detach <tmp> <merge-sha>`, run every step from `<tmp>`, and
     remove it in a `trap` (also on failure). Steps must use absolute paths for anything that lives only
     in the main checkout (a gitignored queue, for instance).
   - **Report:** print `step=<n> rc=<rc>` or `step=<n> skipped=<why>` per step. A non-zero rc (a failure,
     not a skip) goes into Phase 5.9's `blocking_failures` and makes `status` `fail`.
   - **Deferral** only with a resume line naming a runnable full-tree location, verbatim: "create a
     detached worktree of origin/main and run from it; never extract single files, because scripts
     resolve sibling skills by relative path". Never rely on the PR worktree, which session-start cleanup
     reaps.
   - **Scope note** (one sentence in the phase): 5.85 runs only plans written in this shape - a
     `### Post-merge (agent-run, ...)` heading with one runnable command per fence line; other post-merge
     sections are reported, not run.
2. Phase 7 report: ONE summary line, `Plan agent-run post-merge steps: <ran=<k> failed=<f> skipped=<s> | none | no plan found>`.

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
  `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`.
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

## Files to Create

- `knowledge-base/project/learnings/2026-12-09-after-compaction-only-the-first-20000-characters-of-a-skill-come-back.md` (P8)

No new test file is created, so suite registration (test-affected-paths, suite durations, shard legs)
does not change: every new row lands in an already-registered suite.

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
  fail_loud: "BLOCKED: ... reason text; 'proposal-queue: redaction gate unavailable (rc=N): <cause>'; postmerge 'step=<n> rc=<rc>' lines and Phase 5.9 blocking_failures"

failure_modes:
  - mode: "pkill guard lib missing (incidents.sh absent) so heredoc stripping cannot run"
    detection: "fail-soft to the raw scan: the command is denied exactly as before (suite row F8)"
    alert_route: "in-session deny reason"
  - mode: "redaction engine missing (partial tree)"
    detection: "stderr names redact-engine.py, the path tried and SOLEUR_REDACT_ENGINE_PATH (GQ1)"
    alert_route: "in-session stderr, rc 1"
  - mode: "a plan agent-run post-merge step fails"
    detection: "postmerge prints step=<n> rc=<rc> and records it in the Phase 5.9 artifact blocking_failures"
    alert_route: "postmerge Phase 7 report and the verification artifact"

logs:
  where: "the Claude Code session transcript; .claude/.rule-incidents.jsonl for the merge-gate denies"
  retention: "session transcript lifetime; incidents ledger per log-rotation"

discoverability_test:
  # The flag letter is supplied by printf's %s so the probe's own command text does not trip the guard
  # when an agent runs it through the Bash tool (a JSON f escape does not survive: the tool-call
  # layer decodes it first, measured 2026-12-09). Verified today: the hook prints a deny envelope.
  command: "printf '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"pgrep -%sa x\"}}' f | bash .claude/hooks/pkill-self-match-guard.sh"
  expected_output: "a bracket around the flag letter"
```

## Guard Contract

### Guard 1 — pkill `-f` arm: a non-executed heredoc body does not trigger, an executed one does

**Property.** The `-f` arm denies every command in which a `pkill`/`pgrep` with `-f` can execute, and
stops denying only commands whose sole occurrences of the spelling sit inside quoted-delimiter heredoc
bodies owned by a non-executing sink (`cat`, `tee`, `git commit -F-`, `gh --body-file -`), with no
executable opener tail, no launcher in the residue and no pipe out of the sink. Any helper failure is a
deny.

**Assembly.** One chokepoint: the `-f` trigger test in `.claude/hooks/pkill-self-match-guard.sh` (the
`grep -qE "\b(pkill|pgrep)\b[^|;&]*[[:space:]]-[a-zA-Z]*f"` line). The raw `$CMD` decides unless the
guard-local helper `_pk_heredoc_prose_only` returns 0; that helper is the only switch, and it reads
`strip_heredocs "$CMD"` from `.claude/hooks/lib/incidents.sh` (shared `_incidents_heredoc_re`, unchanged)
for its residue checks (4) and (6), and the raw command for (1), (2), (3) and (5). Any other place that
tests the spelling (the reason's `TOOL_USED` extraction) reads the raw command and does not decide.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop condition (4), the residue launcher check (always strip when the sink checks pass) | RED: F11, F13 allow |
| 2 | Run the trigger over `strip_command_bodies` (quotes blanked) instead of `strip_heredocs` | RED: F3 allows |
| 3 | Dispatch: the helper-0 branch exits 0 (allow) instead of taking the negative path, so arm 2 never runs for a stripped command | RED: F15 allows |
| 4 | Second member: the helper checks only the FIRST heredoc / opener line | RED: F6 allows |
| 5 | Lib-missing branch returns 0 (fail open) instead of 1 | RED: F8 allows |
| 6 | Reason paragraph dropped | RED: F3 reason assertion |
| 7 | Drop condition (2), the raw opener-tail check | RED: F9a, F9b, F9c allow |
| 8 | Drop condition (1), accept unquoted delimiters | RED: F10 allows |
| 9 | Condition (3) widened to any command word | RED: F12a, F12b, F12c allow |
| 10 | Condition (5) dropped (sink piped anywhere) | RED: F5 allows |

Harness rows: (H1) delete the F4 `run_case` line — `MIN_ASSERTIONS` floor goes RED; (H2) must-PASS
inputs that are not canonical fixtures: `git commit -F- <<'EOF'` (F2) and `gh ... --body-file -` (F14),
allowed only because of the change.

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
| 4 | Drop the 300-character cut or the CTRL_RE pass | RED: GQ4 |
| 5 | Second member: the `apply` caller path (`scrub_text`) bypasses `scrub_file` | RED: GQ1 (apply arm) |

Harness rows: (H1) GQ1 must assert the proposal file is byte-identical, not only rc (a write-then-fail
mutant passes an rc-only check); (H2) must-PASS: AP1 (clean rationale) still applies with rc 0.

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
| Phase 6 / plan lookup, step allowlist, placeholder skip, `blocking_failures` wiring | — | inferred — justification: the proposal says "run each step ... Report each step's rc"; running arbitrary plan lines unattended needs a lookup and a bounded runnable set (D5, CTO-ruled R1-R3) |
| Phase 5 step 4 / follow-up issue for an enforced seat contract; Phase 7 / follow-up issue for `13751-06` | — | inferred — justification: wg-when-deferring-a-capability-create-a (plan-review CTO devex F3/F4) |
| Phase 7 / new learning | asks 1-2 (r13707-learning-skill-tail-lost-after-compaction) | asked |
| Post-merge (agent-run) section | ask 3 | asked |

### Split Assessment

- Subsystems touched: 3 — `.claude`, `plugins/soleur`, `knowledge-base`
- Planned files: 18 code/skill/learning files + 4 pipeline files (this plan,
  `specs/feat-one-shot-r13707-retro-proposals/{decision-challenges,session-state,tasks}.md`) = 22 |
  Estimated changed lines: ~550
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (also the operator's explicit instruction, ask 1)

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1 (P1) `bash .claude/hooks/pre-merge-rebase.test.sh` and
  `bash .claude/hooks/ship-unpushed-commits-gate.test.sh` exit 0 with the new rows: a dirty / unpushed
  tree plus `gh pr merge 7 --disable-auto 2>&1 | grep -v x` is denied and the reason contains the FULL
  hint sentence (both suites assert the whole sentence, per D7, not only `as a command of its own`);
  `gh pr merge 7 --squash` is denied and the reason does not contain it; `gh pr merge $PR --disable-auto`
  is denied and the reason contains it (row c'); the bare disarm stays allowed (T-D1, T16 unchanged and
  green).
- [ ] AC2 (P1) `grep -c 'as a command of its own' .claude/hooks/lib/incidents.sh` prints `1`, and neither
  hook file carries its own copy of the sentence.
- [ ] AC3 (P2) `bash .claude/hooks/pkill-self-match-guard.test.sh` exits 0 with F1-F17: sink heredoc
  bodies allowed (F1, F2, F14); executed heredocs denied (F4, F5, F12a-e, F13, F16, F17); a quoted
  search literal denied with the bracket hint (F3); the bracket form allowed (F7); a trailing executed
  line after a compliant heredoc denied (F6); the lib-missing fallback denies (F8); opener-tail (F9a-c),
  unquoted-delimiter (F10) and write-then-run (F11) shapes denied; a stripped command still reaches the
  read-only arm (F15). D11 still green. P2 is a commit of its own (`git log --format=%s origin/main..HEAD`
  shows one commit touching only the guard and its suite).
- [ ] AC4 (P2) `bash .claude/hooks/grep-q-pipe-guard.test.sh` exits 0 with its pkill-suite pin unchanged
  (`= | 4`).
- [ ] AC5 (P3/P4) `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
  exits 0 with AP1b and GQ1-GQ5, and each of AP1b, GQ1, GQ3, GQ4, GQ5 was observed RED on origin/main
  before the code change (record the RED run's rc in the commit body). GQ2 passes on both (a
  regression pin). GQ3 asserts the rc=127 message is exactly the fixed string (nothing forwarded).
- [ ] AC6 (P3/P4) `bash plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`
  exits 0 with the missing-engine row asserting the resolved path and `SOLEUR_REDACT_ENGINE_PATH`.
- [ ] AC7 (P5) `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` exits 0: S1 prints
  `... poll continues. If this red is PR-introduced ... run 'gh pr merge 4387 --disable-auto' as its own command (ship 4a). ...`
  on the first `shard_red` line for both blocks, the shape regex keeps the name charset and 100-char
  bound, the gh census still reads `1 gh pr merge`, and the recording gh stub logs zero `pr merge` calls
  for a shard_red tick.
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
  prints 1; the phase names the allowlist, `skipped=not-allowlisted`, `skipped=unresolved-placeholder`,
  `git worktree add --detach` and the diff-first plan lookup; the Phase 7 report block carries
  `Plan agent-run post-merge steps:`.
- [ ] AC12 (P8) The learning file exists at the proposal's `target_file` path with
  `category: workflow-patterns`, the four measured sizes, the three numbered rules, the proposal's
  transcript line citations, the "records, does not fix" sentence and a link to the `13751-06` tracking
  issue filed in the work phase.
- [ ] AC13 `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-09-fix-hooks-ship-review-r13707-retro-proposals-plan.md`
  exits 0 and reports 3 entries.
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
  Phase 5.85 substitutes it; a manual run must substitute it too - left literal, bash reads `<N` as a
  redirect from a file named `N`.
- Every line is self-contained (5.85 runs each line as its own `bash -c`; nothing carries between lines)
  and passes the absolute `--queue-dir`, because the queue is gitignored and exists only in the main
  checkout, not in the detached worktree.

```bash
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --status approved --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-merge-gate-refusal-names-bare-disarm --pr <N> --rationale "Merge-gate denies now name the bare disarm form (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-pgrep-f-arm-search-literal-hint --pr <N> --rationale "pkill -f arm skips sink-owned heredoc bodies and gives the bracket hint (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-redaction-gate-names-cause-and-apply-prints --pr <N> --rationale "Redaction gate failures name their cause; apply prints its result line (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-test-queue-gate-cause-and-apply-stdout --pr <N> --rationale "AP1b and GQ1-GQ5 pin the gate cause and apply stdout (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-shard-red-line-names-disarm-first --pr <N> --rationale "Phase 7 shard_red line tells the agent to disarm before any edit (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-seat-report-size-cap --pr <N> --rationale "Seat replies capped at 1,500 chars with findings in the run-dir seat file (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-postmerge-runs-plan-agent-steps-before-handoff --pr <N> --rationale "postmerge Phase 5.85 runs a plan's agent-run post-merge steps (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id r13707-learning-skill-tail-lost-after-compaction --pr <N> --rationale "Learning on the 20,000-char skill re-injection cutoff added (PR <N>)" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh list --status applied --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals
```

Each `apply` must print `applied <id> pr=<N>` and exit 0; the final `list` must show all eight
`r13707-` ids. Any id not in `approved` before its `apply` is named in the session summary and not decided
by the agent. These are local writes to the gitignored queue in the main checkout (allowlisted by D5: a
repo script under `plugins/`); no production write, dispatch or credential is involved.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled all six technical forks (D1-D6) and named five risks, each now
carried in the plan: unescaped backticks running the disarm (D4b), the pkill reason pin (Phase 3 header
edit; D11 unaffected), the shared `default` run-dir (D3 accepted gap), the #13709 overlap (rebase note,
re-run budget and poll fixtures after rebase), and the plan lookup cardinality (D5: 0 -> report, >1 -> run
nothing).

**Plan review (2026-12-09).** DHH, Kieran, code-simplicity, a CTO devex lens, a scoped advisor and a
sharp-edges pass reviewed the plan. Applied: D1 revised to a sink allowlist after three false allows were
measured (CTO re-ruling); D2 reduced to rc-2-only forwarding (R4); D5 amended with a step allowlist,
detached merge-commit worktree, placeholder skip and single report line (R1-R3), plus the diff-first
plan lookup (Kieran); the review/SKILL.md pointer shrunk to `its seat file` (R5); the post-merge block
made self-contained and run-once; new pkill rows F9-F17; follow-up issues for the unenforced seat cap and
`13751-06`. Kept against reviewers (User-Challenges, recorded in decision-challenges.md): the proposal's
verbatim merge-queue sentence in the echo, the verbatim P1 hint sentence, the `redaction gate
unavailable (rc=2)` wording and the learning's `target_file` path.

No Product/UX gate: no file in Files to Edit/Create matches a UI-surface path; the change is agent
tooling and skill prose.

## Test Scenarios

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
| T12 | postmerge on this PR, whose plan has `### Post-merge (agent-run, no operator step)` (the fixture is this plan's own block) | Phase 5.85 runs from a detached worktree of the merge commit, finds the main-checkout queue through the absolute `--queue-dir`, prints `step=<n> rc=0` for all 10 lines and `ran=10 failed=0 skipped=0` in the Phase 7 report |
| T13 | a plan step `gh workflow run x.yml` or `terraform apply` | `step=<n> skipped=not-allowlisted`, not in `blocking_failures` |
| T14 | a plan step carrying `<SOME_VALUE>` | `step=<n> skipped=unresolved-placeholder` |
| T15 | `cat > f <<'EOF'; ` + an executed `pkill` + `-f` (opener tail) | deny |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- **The pkill guard reads Bash command text, heredoc bodies included, until Phase 3 lands.** Every test
  fixture and doc line naming the `-f` spelling must be written with the Write/Edit tools; a `cat <<EOF`
  or a grep for it is denied (reproduced during this planning run).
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
