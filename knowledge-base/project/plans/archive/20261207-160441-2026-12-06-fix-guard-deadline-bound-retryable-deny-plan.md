---
title: "fix(hooks): destructive-command guard denies retryably when only the clock tripped on an unmatched command"
date: 2026-12-06
slug: fix-guard-deadline-bound-retryable-deny
branch: feat-one-shot-guard-deadline-bound-retryable-deny
type: fix
lane: single-domain
domain: engineering
priority: p2
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
pr: 13614
closes: none
related: ["#13233"]
sources:
  - .soleur/retrospective-proposals/guard-deadline-bound-small-command-denies-retryable.md
  - .soleur/retrospective-proposals/guard-deadline-bound-test-rows.md
---

# fix(hooks): destructive-command guard denies retryably when only the clock tripped on an unmatched command

## Enhancement Summary

**Deepened on:** 2026-12-06
**Sections enhanced:** 9 (Phase 1 rows, census, stub self-test, Phase 2.1/2.5/2.6, Guard Contract, Acceptance
Criteria, User-Brand Impact, Scope Check, Risks)
**Gates run:** User-Brand Impact (4.6), Observability (4.7), PAT (4.8), UI wireframe (4.9, not triggered),
Encryption (4.10, not triggered), Guard Contract (4.11, `lint-guard-contract.py` green, assembly structural),
Scope Check (4.12, rewritten to the schema), Task Design (4.13, not triggered).
**Agents used:** verify-the-negative and stale-symbol sweep, test-design-reviewer, security-sentinel,
user-impact-reviewer; live probes of the unchanged hook on `origin/main`.

### Key Improvements

1. The R4 seam-rejection rows were mostly vacuous (a fast 4-record command cannot show a wrongly accepted
   value through the decision). They now pair each bad value with a forcing value on the other seam and read
   acceptance from `SEAM_NOTE`; R4-five proves acceptance without a 4 s real-time wait.
2. The census is a closed list of reviewed lines for `SECONDS` and `BOUND_SOFT=`, so other clock spellings and
   the two resolver path caps cannot bypass `clock_tripped` / `cap_bound`.
3. `deny_deadline` (through `checked_emit`) checks its body at run time and falls back to `emit` (jq) for a double quote, backslash or
   control character (R6, M-n): malformed JSON would be an implicit allow.
4. Deterministic R7 for the extension clamp (M-l) replaces a load-dependent check.
5. The RED list is corrected from probes: R2-ask and the R4 rows are RED on the unchanged hook; R2, R3 are
   characterization rows.

### New Considerations Discovered

- The parser alarm can fire on an idle machine for a hard-to-parse command; its deny now says "busy or the
  command is hard to parse".
- A person at the keyboard can no longer approve a clock-only trip; an unattended run under load now ends
  with a blocked report instead of stalling. Both are stated in User-Brand Impact.
- The seam is settable through a repository's settings `env` block, the same trust boundary as the ADR-277 D5
  kill switch (scoped out with reason).

## Overview

Two approved retrospective proposals, shipped as one PR with the CTO amendments of 2026-12-05, the CTO
rulings of 2026-12-06 (Forks 1-10) and the CPO sign-off of 2026-12-06. Every ruling is a row of
`knowledge-base/project/specs/archive/20261207-160441-feat-one-shot-guard-deadline-bound-retryable-deny/decision-challenges.md`.

The destructive-command guard (`plugins/soleur/hooks/destructive-command-guard.sh`, ADR-277) asks a person,
under rule id `bound`, whenever its 6 s wall clock runs out. Under host load (load average 44) that turned a
read-only `gh run view` poll loop into a 24.7 h stall in a 35 h run: an `ask` waits for a human, and the
guard's own "split it into smaller commands" hint reaches the human, not the agent.

This change:

1. Makes a **clock-only trip on a command where nothing matched** a `deny` under a new rule id
   `bound-deadline`, whose agent tail says send it again once unchanged, then split, then report blocked.
   A deny never runs the command.
2. Folds in the perl lexer's own 2 s wall-clock alarm (`command-not-parsed` "lexer alarm"), the same load
   symptom under another rule id (CTO Fork 3).
3. Keeps every other shape: a size, record, word, word-length or path cap keeps the bare `bound` ask (also
   when a clock trip follows it, and that ask now names the cap, not the clock); a clock trip after an
   ask-class match keeps that ask; a deny found in the part read keeps its own rule id; the degraded (jq- or
   perl-missing) scans keep their `bound` ask.
4. Adds a test-only environment seam that can only make a trip happen **earlier** (a lower deadline, or a
   trip once N records are read), so the new rows are deterministic and never depend on machine load.

It does **not** close #13233 (unattended asks on `unresolved-cd-before-destructive` and every other ask
class). The shapes that still stall a run nobody can answer are listed under Observability and in the
ADR-277 Residuals, and the ship phase comments them onto #13233.

## Research Reconciliation — Spec vs. Codebase

| Proposal claim | Reality on `origin/main` (7ce06e96fb) | Plan response |
|---|---|---|
| "any `bound` trip … asks unless a deny was found" | True for the lexer path (§6 decision, `ask_bound`). The degraded scans (`scan_narrow`) ask `bound` too and exit before §6. | Change only the lexer path; degraded scans stay `bound` asks (CTO Fork 1). |
| "If no seam exists, the row needs a stated design choice first" | No env seam in this hook. The suite forces trips through hook COPIES: 9 `deadline_row` calls (`DEADLINE_S=6` edited to 0, other clock sites neutered) and 6 `slow_lexer` rows (`DEADLINE_S=2` plus a stub lexer that naps). `review-seat-guard.sh` has the precedent env seam (`SOLEUR_REVIEW_SEAT_GUARD_DEADLINE_S`, `case … in [0-5])`, ADR-339). | Keep and flip the copy rows whose answer changes; add the env seam for the new rows (CTO Fork 5), mirroring the review-seat `case` validation. |
| Row 3: "segment over 16 KiB still asks bare `bound`" | The 16 KiB segment cap exists only in the degraded scans. Lexer-path caps: records, words, word bytes, path length, path components; their rows already assert `^<ASK_LEAD>bound: `. | Row 3 becomes "cap, then a clock trip, keeps the bare `bound` ask naming the cap", plus a degraded-scan clock row that stays a `bound` ask. |
| "re-send unchanged or as a short script file" | CTO amendment: no script-file hint. | Tail per CTO Fork 6 (Phase 2.5). |

## Research Insights

**Premise Validation.** Checked 2026-12-06: #13233 is OPEN and stays out of scope. Draft PR #13614 is OPEN
(this branch, auto-created draft body). Collision pre-check for #13233: no open PR names it; three foreign
`test-all.sh` processes belong to the unrelated worktree `feat-one-shot-12867-host-edit-pr-b`. Open PRs
#13272, #13267, #9051 match a text search but touch none of the files below. Both target files exist on
`origin/main`. The branch was rebased onto `origin/main` (7ce06e96fb) at plan time; the remote branch still
holds the pre-rebase init commit, so the first push uses `--force-with-lease`.

**Property List (Phase 0.6b).**

- P1. A command whose check stopped ONLY because a wall clock ran out (the hook's `DEADLINE_S` or the
  lexer's 2 s alarm), with nothing matched in what was read, gets `deny` rule `bound-deadline` and a
  retry-once, then split, then stop tail the agent can act on without a person.
- P2. No decision path yields an allow that did not before. One pre-existing residual gains exposure: a
  hook the harness kills at 10 s is not a decision (ADR-277 Residuals), and the resend the tail asks for is
  one more call under the same load. Recorded, not hidden (architecture review finding 2).
- P3. A rank-2 match keeps its own deny id; a rank-1 match plus a clock trip keeps its ask with the bound note.
- P4. Any cap trip, alone or followed by a clock trip, keeps the bare `bound` ask, and the ask names the cap.
- P5. The new rows are deterministic and the seam can only make a trip happen earlier.
- P6. Row 2 proves the delete sat in the part read before the trip (an ORDER property: needs a reorder row).
- P7. Each new row is shown non-vacuous by the `GUARD_HOOK` stub self-test.

**Cut List.**

- Env seam → P5/P7 → the copy-edit rows cover per-site trips but cannot be judged by a `GUARD_HOOK` stub
  (`mk_hook_tree` copies `$GUARD_HOOK`); NOT cut (CTO Fork 5).
- New mutation-suite M-row → P1/P3 → covered by hook rows the work-time mutation matrix proves red; cut
  (CTO risk 3). The matrix table goes in the PR body AND the ADR-277 addendum, and each catching row carries
  a `# catches M-x` comment (CTO devex review).
- Rewording `BOUND_NOTE` for a rank-1 + clock trip → cut (CTO Fork 7).
- Script-file hint and a wait/sleep hint in the tail → cut (CTO amendment; CTO Fork 6: a foreground sleep
  is blocked in the harness).
- Dropping `BOUND_CLOCK` in favour of "any bound with no cap is a clock" (simplicity review) → declined:
  the CTO amendment requires the clock to be flagged at its site, and a third trip kind added later must
  default to the ask, not to the deny.
- Census checks over `BOUND_SOFT=` assignments as a cap/clock classifier with an unclassified bucket → cut
  (DHH and Kieran reviews: that form red on the correct hook's init and merge lines). Replaced at deepen-plan
  by a closed list of reviewed lines (1.4), which lists the init line explicitly (test-design review: without
  it, a resolver path cap that bypasses `cap_bound` is invisible).
- `env-cap.sh` stub → cut (R1 deny + R1-control none + R1-seam-named already prove the exact name reaches
  the hook; `env` would also dump unrelated variables).
- R2-residual rows → cut (a record trip at 2 on a two-record command never fires: Kieran finding 6); the
  residual goes into the ADR addendum text.

**Relevant code (content anchors).**

- Clock reads, lexer path: frame loop `(FRN & 1023) == 0 && SECONDS >= DEADLINE_S`; per-record read
  `…time limit was reached while reading the lexer output"; BOUND_READ=1; break`; `lexer_empty_hit`
  (`LE_CLOCK=1`); `rule_rm` "the targets of rm"; `rule_git` options / flags / refs / destinations;
  `decide_walk` "checking a command"; main loop "checking the commands". Degraded: `scan_narrow` "while scanning".
- Caps, lexer path: `more than ${MAX_RECORDS} simple commands`, `more than ${MAX_WORDS} words`,
  `long_word_judged "$F" && BOUND_SOFT=`, `a path longer than ${MAX_WORD_BYTES} bytes`,
  `a path with more than ${MAX_PATH_COMPONENTS} components`. Envelope and degraded-segment caps call
  `ask_bound` at once (unchanged).
- Overwrite hazard (why the cause is a flag, not message text): the long-word cap sets `BOUND_SOFT` without
  `break`, so a later per-record clock trip overwrites it; a judging clock trip's `BOUND_WHY` shadows a
  read-time cap through `[[ -z "$BOUND_WHY" ]] && BOUND_WHY="$BOUND_SOFT"`.
- Read-time extension: `DEADLINE_S=$((SECONDS + 2))`, capped at 9 (both literals pinned by a constants row).
  A record-seam trip at SECONDS≈0 would LOWER the deadline from 6 to 2 through this line (Kieran finding 3);
  Phase 2.4 clamps it.
- Lexer alarm: `shell-argv.pl` `alarm $ALARM_S` (2); records are printed only after a full parse, so an
  `E alarm` frame arrives with no record. The hook routes it through `ask_parse "lexer ${SAW_E}"`, keyed on
  the explicit `E alarm` frame (not on empty output).
- Suite mechanics: `hook_run` passes `ENV=VAL` extras through `env` and strips
  `SOLEUR_DISABLE_DESTRUCTIVE_GUARD`; `bound_row` checks decision + reason ERE + <5 s in ONE `chk`;
  `_st_call <stub> ok|bad <fn> …` requires exactly one pass or one fail; `_RID_EXPECT` is the literal roster
  (two-place edit with `.claude/hooks/README.md`); `MIN_CASES=1276`.
- Other consumer: `scripts/verify-agent-security-slice1.sh` `guard_says` inherits the caller's environment
  (it unsets only `GIT_*` and the kill switch), so a leaked seam value would flip its probes.

**Institutional learnings applied.** `2026-08-02-a-fix-that-closes-an-rce-can-leave-the-guard-evaded.md`
(every seam row has a no-seam control); `2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice-in-one-pr-and-the-two-producer-count-that-fixed-it.md`
and `2026-07-16-five-documented-traps-recurred-and-a-perturbing-instrument-is-not-evidence.md` (each mutant is landing-checked before its red counts);
`2026-05-15-deterministic-permissions-empirical-probes-and-review-gaps.md` (an env name is a contract: the
seam rows prove the exact names); `2026-03-15-env-var-post-guard-defense-in-depth.md` (the seam is inert
unless set, stripped by `hook_run`, documented tests-only);
`2026-10-08-a-fix-that-covers-the-instance-and-a-cap-that-asks-about-what-it-never-expands.md` (grep every
consumer of the changed branch).

**Conventions.** `cq-write-failing-tests-before`, `cq-test-fixtures-synthesized-only`,
`cq-cite-content-anchor-not-line-number`, `hr-type-widening-cross-consumer-grep` (new rule id → every roster
consumer), bash 3.2 portability (the suite's `BASH4_RE` gate), no `eval` and no arithmetic on raw input
(ADR-156).

## Files to Edit

- `plugins/soleur/hooks/destructive-command-guard.sh` — seam, helpers (with the CLOCK AND CAPS comment above
  them, after `LIMIT_S`), flags, `deny_deadline`, alarm arm, lexer-empty arm, extension clamp, §6 decision,
  header (the BOUNDS section points to CLOCK AND CAPS).
- `plugins/soleur/test/destructive-command-guard-hook.test.sh` — new rows, flipped rows, `hook_run` strip,
  `_RID_EXPECT`, census, stub self-test, `MIN_CASES`.
- `scripts/verify-agent-security-slice1.sh` — `guard_says` also unsets both seam variables.
- `.claude/hooks/README.md` — the guard's roster row; two env-table rows for the seam variables.
- `knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md` — addendum
  amending D3 and D6, inline amended notes, Residuals, server-side section.

## Files to Create

None.

Checked and not edited: `plugins/soleur/README.md` (nothing about the deadline or `bound`; pinned sentences
stay true), `plugins/soleur/hooks/lib/shell-argv.pl` (unchanged; its other consumers are unaffected),
`plugins/soleur/test/destructive-command-guard-mutation.test.sh` (no anchor on the clock sites),
`apps/web-platform/test/plugin-pretooluse-hooks-web-parity.test.ts` and `destroy-ask-hook-parity.test.ts`
(explicit environments; they count ask and deny alike), the public security claim ledger A5 ("asks or
denies" stays true), the C4 model (see Architecture Decision).

## Implementation Phases

### Phase 0 — Baseline

0.1 Time one full run of the unchanged suite (`bash plugins/soleur/test/destructive-command-guard-hook.test.sh`)
    and record the wall time and the machine load for the PR body (CTO devex review).

### Phase 1 — RED: failing rows first (`cq-write-failing-tests-before`)

Edit only the suite; run it; confirm the rows on the AC's RED list fail against the unchanged hook for the
right reason (an `ask bound`, or a seam the hook does not read), and that the characterization rows pass.
Commit as the RED commit. Probed 2026-12-06 on `origin/main`: `$_POLL` and `ls "x"` answer none (lexer path,
no match); `terraform destroy; echo "a"` asks; `echo "a"; rm -rf /; echo "b"` denies `recursive-delete-home`;
a copy with `DEADLINE_S=0` asks `bound` on `ls "x"` (the per-record read check trips at the first record, so
nothing is read).

1.1 `hook_run`: add `-u SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S -u SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD`
    next to `-u SOLEUR_DISABLE_DESTRUCTIVE_GUARD`; a row's explicit `ENV=VAL` extra still wins (it comes after).

1.2 New rows on the LIVE hook. Synthesized fixture:
    `_POLL='for i in 1 2 3; do gh run view 4242 --json status -q ".status"; sleep 1; done'` (a quote, so the
    lexer path; no rm, no push; under every cap). `DL0=SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0`,
    `TR1=SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=1`. `DENY_RX='^This command was NOT run\. '`. Each row
    is a one-`chk` `bound_row` (decision + reason ERE + <5 s) so the stub self-test can drive it. The fixtures
    (`_POLL`, `DENY_RX`, the 4097-byte word) and each self-tested row's arguments are defined ONCE, as arrays
    placed before the stub self-test block, so the self-test and the live row cannot drift (test-design review).
    The real lexer turns `$_POLL` into 4 records.

| Row | Command | Env | Want | Reason ERE / extra check |
|---|---|---|---|---|
| R1 (proposal row 1) | `$_POLL` | DL0 | deny | `${DENY_RX}bound-deadline: the destructive-command guard ran out of time` |
| R1-control | `$_POLL` | none | none | proves the trip came from the seam |
| R1-misspelled | `$_POLL` | `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE=0` | none | only the exact name is read |
| R1b (must-PASS, non-canonical) | `ls "x"` | DL0 | deny | as R1 |
| R1-text | jqchk on R1 | — | — | contains `ran out of time`, `nothing in the part it read was recognised as destructive`, `Send the same command again once, unchanged`, `split it into smaller commands`, `in their original order, stopping at the first one that fails`, `never inside quotes, brackets, a pipe, an \|\| list`, `Start every part with cd to the literal absolute path`, `never a relative cd`, `do not copy or move such a line into another part`, `stop and report the task as blocked`, `which parts already ran`; contains none of `keep each cd or variable assignment`, `too large`, `script`; `.systemMessage == .hookSpecificOutput.permissionDecisionReason` |
| R1-seam-named | jqchk on R1 | — | — | contains `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set` and `unset it and restart the session` |
| R2 (proposal row 2) | `rm -rf /; echo "a"; echo "b"` | TR1 | deny | `${DENY_RX}recursive-delete-home: ` |
| R2-reorder | `echo "a"; rm -rf /; echo "b"` | TR1 | deny | `${DENY_RX}bound-deadline: ` and (jqchk) names `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set` |
| R2-control | `echo "a"; rm -rf /; echo "b"` | none | deny | `${DENY_RX}recursive-delete-home: ` |
| R2-zero | `rm -rf /; echo "a"` | DL0 | deny | `${DENY_RX}bound-deadline: ` (nothing read) |
| R2-ask | `terraform destroy; echo "a"` | TR1 | ask | `^${ASK_LEAD_RX}infra-destroy: .*stopped checking the rest of this command because it ran out of time` (fix round, CTO ruling F5: a clock-only trip says "ran out of time"; a jqchk also requires no "too large") |
| R3 (proposal row 3) | `rm -rf <4097-byte word>; echo "a"` | TR1 | ask | `^${ASK_LEAD_RX}bound: .*word longer than 4096` (the cap, not the clock, is named) |
| R4 (loop, rejected values) | `$_POLL` | a bad `…DEADLINE_S=` value (`6`, `abc`, `-1`, `0x0`, ` 0`, `05`) paired with TR1; a bad `…TRIP_AT_RECORD=` value (`0`, `abc`, `10`) paired with DL0 | deny | `${DENY_RX}bound-deadline: `, and (jqchk) the reason does NOT contain `<bad variable's name> is set`: rejection is read from `SEAM_NOTE`, because a fast 4-record command cannot show it through the decision (test-design review P1). One helper over one value list (CTO devex review) |
| R4-five (must-PASS, accepted value) | `$_POLL` | `…DEADLINE_S=5` + TR1 | deny | `${DENY_RX}bound-deadline: ` and (jqchk) names `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set`: proves 5 is accepted without waiting 4 s for a real trip (a DL5-alone row would flake under load) |
| R4-inject | `$_POLL` | `…DEADLINE_S=a[$(touch $WORK/seam-pwned)]` + TR1 | deny | the reason does not name the deadline variable; `chk`s that `$WORK/seam-pwned` is absent before and after the run, and an instrument check: in the suite shell `( v='a[$(touch $WORK/seam-ctl)]'; (( v < 6 )) )` DOES create `seam-ctl` (the payload would fire if the hook did arithmetic on the raw value) |
| R4-lower-only | hook copy with `DEADLINE_S=0` (`hook_edit`) | `…DEADLINE_S=5` | deny | `${DENY_RX}bound-deadline: ` (the seam cannot raise a lower deadline) |
| R5-strip | `$_POLL`; `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0` exported inside a subshell around one `env_row` call (`( export …=0; env_row … )`), so a `harness_die` cannot leave it set | none passed | none | `hook_run` strips a value left in the shell |
| R7 (extension clamp) | hook copy: `DEADLINE_S=$((SECONDS + 2))` edited to `DEADLINE_S=$((SECONDS - 1))` (`hook_edit`, `HE_OK`); command `rm -rf /; echo "a"` | TR1 | deny | `${DENY_RX}recursive-delete-home: ` — with the clamp the judging keeps the 6 s deadline and judges the delete; without it the first judging clock check trips and the answer is `bound-deadline` (deterministic, no load) |
| R6 (body check) | hook copy: `DEADLINE_S=0` and the read-site text `while reading the lexer output` edited to `while reading the \"lexer\" output` (`hook_edit`, `HE_OK` landing check) | none | deny | `jqchk` parses the output (valid JSON) and its reason starts `This command was NOT run. bound-deadline: ` and contains `"lexer"` |

1.3 Flip the existing rows whose answer changes (all to deny `bound-deadline`), and add them to the RED list:
    - The 9 `deadline_row` calls (reading, judging, deciding, rm-targets, git-options, git-flags, git-refs,
      git-dests, lexer-empty): `tree_row … ask` → `deny`; label "asks instead of finishing" → "denies
      bound-deadline instead of finishing"; the `jqchk` asserts the prefix
      `^This command was NOT run\. bound-deadline: ` AND the row's own site phrase (`while reading the lexer
      output`, `while checking the commands`, `while checking a command`, `the targets of rm`, `the options of
      git`, `the flags of git push`, `the refs of git push`, `the destinations of git push`, `whether the
      lexer dropped a command`), so a neutering edit that silently fails and lets an earlier site trip cannot
      pass (CTO Fork 10). Keep the `HE_OK` landing check. The lexer-empty row's second `jqchk` (the "whether the lexer dropped a
      command" text) folds into the per-site check. Update every `_DL_*` anchor to the new site text
      (`clock_tripped` in place of the raw test). `DEADLINE_S=6` stays a unique line.
    - `slow_lexer slow-none` ("nothing matched before the deadline passed asks") and `slow-rec-empty` ("a
      record cut before its first word … bound ask"), with their `reason_has "$ASK_LEAD bound: "` rows →
      deny, `This command was NOT run. bound-deadline: ` (Kieran finding 1; `slow-rec-empty` is the only FLIPPED row over
      the frame-loop site — `slow-rec-flag` and `slow-rec-text` trip it too and keep their deny).
    - `stub_lexer alarm` row → deny; `reason_has … 'lexer alarm'` → `the parser's 2 s time limit`; its tail
      `jqchk` → contains `Send the same command again once` and `hard to parse`, and not `fix its quoting`.
    - `_RID_EXPECT`: add `bound-deadline`.
    - The existing degraded-clock rows (a `DEADLINE_S=1` copy scanning 30000 segments, jq-less and perl-less)
      stay `ask` `bound`: they are must-PASS rows proving the degraded scans never deny (CTO Fork 1), so no
      seam-based degraded row is added.
    - Every row that catches a matrix mutant gets a `# catches M-x (ADR-277 addendum 2026-12-06)` comment.

1.4 Census (Guard 1 assembly, CTO Fork 9, tightened by the test-design review), over the comment-stripped code
    (the `_hcode` recipe), as two CLOSED lists of reviewed lines:
    - every code line that mentions `\bSECONDS\b` is one of: the reset `SECONDS=0`, the body of `clock_tripped`,
      the read-time extension `DEADLINE_S=$((SECONDS + 2))`. Any other spelling of a clock read
      (`SECONDS>=DEADLINE_S`, `$SECONDS -ge`, `DEADLINE_S <= SECONDS`, `SECONDS > LIMIT_S`) is a new line and reds.
    - every code line that assigns `BOUND_SOFT=` is one of: the init `BOUND_SOFT=""`, the body of `cap_bound`, the
      two read-time clock lines (frame loop and per-record check, "while reading the lexer output"). The two
      resolver path caps and the record, word and long-word caps must therefore call `cap_bound`. The init lines
      are entries in the list, which answers the plan-review objection to the earlier census.
    - floors: at least one call each of `clock_tripped`, `record_trip` and `cap_bound` in the code.
    On failure it prints the offending lines AND the fix: "read the clock only through `clock_tripped` (or
    `record_trip`); send every size cap through `cap_bound`; see the CLOCK AND CAPS comment above
    `clock_tripped`" (CTO devex review). Self-test fixtures, driven through the census function: compliant → ok;
    each other clock spelling → bad; a direct cap `BOUND_SOFT=` → bad; helper calls that appear only in comments
    → bad (proves the comment strip); the raw read moved to another function with `clock_tripped` reduced to
    `return 1` → bad; an empty file → bad.

1.5 Stub self-test (CTO amendment, P7), inside the existing `if [[ -z "$FAST" ]]` block. New stubs in
    `$WORK/selftest/`: `ask-bound.sh` (ask, `…bound: … word longer than 4096 …`), `ask-destroy.sh` (ask,
    `…infra-destroy: … too large to check in full …`), `deny-deadline.sh` (deny,
    `This command was NOT run. bound-deadline: the destructive-command guard ran out of time …`),
    `deny-home.sh` (deny, `This command was NOT run. recursive-delete-home: …`), and the two most likely wrong
    answers: `ask-destroy-nonote.sh` (what the unchanged hook says for R2-ask: `infra-destroy` with no bound
    sentence) and `ask-bound-clock.sh` (what M-m says for R3: `bound: the 6 s time limit …`). Drive:
    - R1, R1b: `deny-deadline` ok; `ask-bound` bad; `deny-home` bad.
    - R2, R2-control: `deny-home` ok; `deny-deadline` bad.
    - R2-reorder, R2-zero: `deny-deadline` ok; `deny-home` bad.
    - R2-ask: `ask-destroy` ok; `ask-destroy-nonote` bad; `ask-destroy-large` (the pre-F5 "too large" text) bad; `deny-deadline` bad; `ask-bound` bad.
    - R3: `ask-bound` ok; `ask-bound-clock` bad; `deny-deadline` bad; `ask-destroy` bad.

1.6 `MIN_CASES`: raise by the exact number of new `chk` calls counted from the run (the floor stays a literal
    directly above its `if`).

### Phase 2 — GREEN: the hook

2.1 Seam and flags, directly after `LIMIT_S="$DEADLINE_S"` (keep the literal line `DEADLINE_S=6` exactly once):

```bash
# TEST SEAMS (tests only; never set in a session). The harness process environment, never the command, may only make a
# trip happen EARLIER: a deadline of 0-5 s (applied only when below the current one), or a trip at the per-record read check
# once N (1-9) records have been read. Validated by case patterns: no arithmetic reads a raw value (ADR-156). SEAM_NOTE is set
# when a valid seam value is present, and every bound reason carries it, so a value left in a shell is traceable.
SEAM_NOTE=""
SEAM_FIX="; the person must unset it and restart the session, until then the guard stops early on commands that reach that point"
case "${SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S-}" in
  [0-5]) SEAM_DL="$SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S"   # copied after the match: arithmetic never reads the variable by name
         if (( SEAM_DL < DEADLINE_S )); then
           DEADLINE_S="$SEAM_DL"; LIMIT_S="$DEADLINE_S"
           SEAM_NOTE=" (the test variable SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set${SEAM_FIX})"
         fi ;;
esac
TRIP_AT_REC=0
case "${SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD-}" in
  [1-9]) TRIP_AT_REC="$SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD"
         SEAM_NOTE="${SEAM_NOTE} (the test variable SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set${SEAM_FIX})" ;;
esac
# CLOCK AND CAPS. Every clock CHECK goes through clock_tripped (or the test seam record_trip, which counts records rather than
# reading the clock), and each sets the trip flag where it is decided; the one other SECONDS read is the read-time extension
# below (DEADLINE_S=SECONDS+2), which only moves the deadline; every lexer-path size cap goes through cap_bound. The decision denies `bound-deadline` only when a clock tripped
# and no cap did. A new clock read or cap that bypasses these helpers, a new write of BOUND_CLOCK, BOUND_CAP or CAP_WHY, or a new
# deny_deadline call reds the suite's census.
BOUND_CLOCK=0; BOUND_CAP=0; CAP_WHY=""
clock_tripped() { (( SECONDS >= DEADLINE_S )) || return 1; BOUND_CLOCK=1; }
record_trip() { (( TRIP_AT_REC > 0 && ${#REC_N[@]} >= TRIP_AT_REC )) || return 1; BOUND_CLOCK=1; }
cap_bound() { BOUND_SOFT="$1"; CAP_WHY="$1"; BOUND_CAP=1; }   # never clears BOUND_CLOCK
```

2.2 Per-record read check: `if clock_tripped || record_trip; then BOUND_SOFT="the ${LIMIT_S} s time limit was reached while reading the lexer output"; BOUND_READ=1; break; fi`
    (the only site the record seam touches; it sets the same variables a real trip sets).

2.3 Every other clock read uses `clock_tripped`: frame loop keeps the cheap mask first
    (`if (( (FRN & 1023) == 0 )) && clock_tripped; then`), `rule_rm`, the four `rule_git` loops, `decide_walk`,
    the main loop, `lexer_empty_hit` (still sets `LE_CLOCK=1` for its caller) and `scan_narrow` (its trip
    still ends in `ask_bound`; degraded scans never reach the decision). The five lexer-path caps go through
    `cap_bound "<why>"`; the record and word caps keep their `break`.

2.4 Read-time extension clamp (Kieran finding 3): the extension may lengthen the judging, never shorten it.

```bash
if [[ "$BOUND_READ" -eq 1 ]]; then
  DL_PRE="$DEADLINE_S"
  DEADLINE_S=$((SECONDS + 2))
  (( DEADLINE_S < DL_PRE )) && DEADLINE_S="$DL_PRE"   # a record-seam trip at 0 s must not cut the judging from 6 s to 2 s
  (( DEADLINE_S > 9 )) && DEADLINE_S=9   # the hook's own 9 s cap, well inside the harness's 30 s kill: a trip detected at 8 s or later leaves the judging one second or none
fi
```

A real trip already has `SECONDS >= DL_PRE`, so its behaviour is unchanged; the constants row's two
literals stay.

2.5 Tail with the other `*_TAIL` constants (right after `PERSON_TAIL`, so it is defined before any function that
    reads it under `set -u`), and the deny function next to `ask_bound` (CTO Fork 6, spec-flow finding 1,
    architecture finding 2, security review 2026-12-06):

```bash
# a wall clock ran out on a command where nothing matched: deny (never run), and the AGENT can act on it without a person
DEADLINE_TAIL="${AMARK} Send the same command again once, unchanged; if it is refused this way again, split it into smaller commands and send them one at a time, in their original order, stopping at the first one that fails. Split only where parts are joined by && or ; or a line break, never inside quotes, brackets, a pipe, an || list, a loop, an if, a case or a heredoc. Start every part with cd to the literal absolute path of the directory it would have run in under the original command, followed by &&, never a relative cd. Do not split where a later part uses a variable, export, function or shell option that an earlier part sets, and do not copy or move such a line into another part. If you cannot split it this way, or the parts are refused too, stop and report the task as blocked, saying which parts already ran.${PERSON_TAIL}"
```

```bash
# checked_emit <ask|deny> <body>: emit_fixed (no jq: a jq fork costs time on a busy machine) when the composed text is safe to print
# unescaped, else emit (jq, then emit_fallback, which keeps the decision). emit_fixed prints the body into JSON as it is: a double quote,
# a backslash or a control character (a future site text built from input, a second AMARK) would make the output invalid, which the
# harness reads as no decision. Checked at run time with a pattern match, no process.
checked_emit() {
  compose "$1" "$2"
  if [[ "$COMPOSED" == *[![:print:]]* || "$COMPOSED" == *[\"\\]* ]]; then emit "$1" "$2"; else emit_fixed "$1" "$2"; fi
}
deny_deadline() { # <why> [<likely cause>]: a clock alone stopped the check, and nothing the guard decides on was found in what it read
  checked_emit deny "bound-deadline: the destructive-command guard ran out of time while checking this command (${1}), most likely because ${2:-this machine is busy}; nothing in the part it read was recognised as destructive, and the rest was not checked.${SEAM_NOTE}${DEADLINE_TAIL}"
  exit 0
}
```

`ask_bound` appends `${SEAM_NOTE}` the same way and also prints through `checked_emit ask` (its text is fixed apart from the
hook's own `BOUND_WHY`/`CAP_WHY` strings, so no jq fork near the deadline), and `BOUND_NOTE` gains `${SEAM_NOTE}` at its end (Kieran
finding 7; an append, not the rewording Fork 7 ruled out).

The seam block, the flags and `DEADLINE_TAIL` sit at top level before the first function that reads them
(`scan_narrow`, `ask_bound`), so no `set -u` unbound-variable exit (status 1, a non-blocking error the
harness treats as no decision) is possible. Every `bound-deadline` row parses the output with `jqchk`
    (a `jq -e` parse), so malformed JSON reds the row, not only a wrong reason.

2.6 `ask_parse`: a `"lexer alarm")` arm calling
    `deny_deadline "the parser's 2 s time limit was reached" "this machine is busy or the command is hard to parse"`
    before the tail selection, and `"lexer alarm"` is removed from the shared depth/budget/crash arm (no dead
    pattern left); depth, budget and crash keep the ask. (The alarm also fires on an idle machine for
    a hard-to-parse command, so its lead must not blame load alone — user-impact review finding 3. The
    apostrophe in "parser's" is not a JSON metacharacter, so `emit_fixed` stays safe.)

2.7 `lexer_empty_hit` caller:
    `(( LE_CLOCK == 1 && BOUND_CLOCK == 1 && BOUND_CAP == 0 )) && deny_deadline "the ${LIMIT_S} s time limit was reached while checking whether the lexer dropped a command"`
    (reached only with no record and `BOUND_SOFT` empty — CTO Fork 2).

2.8 §6 decision, inside the existing `BEST_RANK == 0` arm only:

```bash
if [[ -n "$BOUND_WHY" && "$BEST_RANK" -lt 2 ]]; then
  if (( BEST_RANK == 0 )); then
    (( BOUND_CLOCK == 1 && BOUND_CAP == 0 )) && deny_deadline "$BOUND_WHY"
    ask_bound "${CAP_WHY:-$BOUND_WHY}"   # a cap followed by a clock trip names the cap the person must split (spec-flow finding 5)
  fi
  BOUND_NOTE=" The guard also stopped checking the rest of this command because it is too large to check in full (${CAP_WHY:-$BOUND_WHY}), so other parts of it were not checked.${SEAM_NOTE}"
fi
```

2.9 Header: the `bound` bullet in WHAT IT DECIDES gains the `bound-deadline` deny; BOUNDS names it; the
    pointer to the CLOCK AND CAPS comment (2.1); REASONS (the new tail); FAILURE POSTURE (the lexer alarm denies); DEGRADED MODES
    (degraded scans still ask on the clock, and why). The suite pins header text with `head -n 200`
    (the `restart` and other header pins): after the header grows, confirm every pinned sentence is still in the
    first 200 lines, or move the new text below them.

2.10 `scripts/verify-agent-security-slice1.sh` `guard_says`: add
     `unset SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD` next to
     `unset SOLEUR_DISABLE_DESTRUCTIVE_GUARD`; run `bash scripts/verify-agent-security-slice1.test.sh`.

2.11 Run the full suite, `shellcheck` on the three shell files, the mutation suite and
     `shell-argv-parity.test.sh`. Compare the suite wall time to Phase 0; a growth over 10% is investigated
     before the PR is marked ready (CTO devex review).

### Phase 3 — Docs, decision record, matrix

3.1 `.claude/hooks/README.md`: the guard's roster row lists `bound-deadline` with the denies ("a clock-only
    trip on a command where nothing matched denies under `bound-deadline`", then the deny's actual text: the
    `DEADLINE_TAIL` instructions to the agent, followed by `PERSON_TAIL`, the person's part every reason carries
    (own terminal, the kill switch, the issues URL); amended 2026-12-07 from an earlier wording the row did not
    match); two env-table rows for the seam variables ("tests only; never set it in a session:
    every Bash call that reaches the parser would be refused, and the reason names the variable").

3.2 ADR-277 addendum `## Addendum 2026-12-06 — clock-only trips deny (bound-deadline): amends D3 and D6`:
    Decision; inline "Amended 2026-12-06" notes under the D3 and D6 bullets (the existing "Superseded in part"
    style); the CPO sign-off of 2026-12-06 cited as the new sign-off the ADR requires for a D-change; that a
    person at the prompt can no longer approve a clock-only trip; the degraded-scan exception; the alarm
    fold-in and its caveat (an alarm can also mean a hard-to-parse command; the one-retry limit stops a loop);
    the seam design; rejected alternatives (keep the ask; reuse `bound`; script hint; wait hint; reword the
    note; degraded-scan deny; drop the clock flag); the mutation-matrix table. Residuals: replace "a loaded
    machine can push a path … into a `bound` ask" with the `bound-deadline` deny; add the 10 s kill exposure
    of the resend; add the record-trip residual (a rank-1 match before an unread rank-2 command asks, as any
    load trip does); list the shapes that still stall a run nobody can answer (a cap trip, a rank-1 match plus
    a clock trip, the degraded scans: #13233's scope). Server-side scheduled agents section: one sentence that
    the clock-only case is now a deny the agent can act on.

3.3 Run the mutation matrix below on a temp copy (each mutant landing-checked with `cmp` + `bash -n`), paste
    the result table into the PR body with the seam design (CTO amendment), and copy it into the ADR addendum.

3.4 Ship-phase task: comment on #13233 naming the three still-stalling shapes (PR body says the clock-only
    case only; no `Closes`).

## Guard Contract

### Guard 1 — clock-only trip denies `bound-deadline`; every other bound shape keeps its decision

**Property.** On the lexer path, a Bash command whose check stopped only because a wall clock ran out
(`DEADLINE_S` or the lexer's alarm), with no rule matched in what was read, receives `deny` with rule id
`bound-deadline`; a cap trip (alone or followed by a clock trip) receives the bare `bound` ask naming the cap;
a match keeps its own decision; nothing that asked or denied before is allowed now.

**Assembly.** Structural: the hook reads its clock in exactly one place (`clock_tripped`, plus the test-only
`record_trip`); every lexer-path size cap goes through `cap_bound`; the lexer alarm enters through the
`ask_parse` alarm arm; the decision is taken at two sites (`lexer_empty_hit`'s caller and §6). The census
(1.4) quantifies over the code shape, not over today's member list: every code line that mentions `SECONDS`
and every `BOUND_SOFT=` assignment must be one of a short reviewed set (the helpers' bodies, the reset, the
extension, the init line, the two read-time clock lines), so a new clock read in any spelling, or a new cap
that sets `BOUND_SOFT` without `cap_bound`, adds an unreviewed line and reds. A cap that sets some OTHER
variable and never reaches `BOUND_SOFT` is outside the census; it would also be outside the bound decision.

**Mutation matrix** (executed at work time on a landing-checked copy; table in the PR body and the ADR):

| # | Mutation | Must red |
|---|---|---|
| M-a | `clock_tripped` no longer sets `BOUND_CLOCK` | R1, R1b, R2-zero, 8 `deadline_row` rows, and the `deadline_row lexer-empty` row goes red too: its condition also reads BOUND_CLOCK, which M-a stops setting; `slow-none`, `slow-rec-empty` |
| M-a2 | `decide_walk` reads `(( SECONDS >= DEADLINE_S ))` directly instead of `clock_tripped` | census |
| M-a3 | `record_trip` no longer sets `BOUND_CLOCK` | R2-reorder, R4 loop (TRIP-paired rows) |
| M-b | the decision drops `&& BOUND_CAP == 0` | R3 |
| M-c | the long-word cap assigns `BOUND_SOFT` directly instead of calling `cap_bound` | R3, census |
| M-d | the `deny_deadline` test moves outside the `BEST_RANK == 0` arm | R2-ask |
| M-e | seam validation replaced by `(( v < 6 ))` arithmetic on the raw value | R4 (`abc`, `-1`, `0x0`, ` 0`), R4-inject |
| M-f | the seam assigns without the `< DEADLINE_S` clamp | R4-lower-only |
| M-g | the `record_trip` term dropped from the per-record read check | R2-reorder (REORDER row: R2 alone stays green) |
| M-h | `deny_deadline` emits `ask` | R1, R1b, R1-text, R2-reorder, R2-zero, R4 loop, R4-five, the 9 `deadline_row` rows, `slow-none`, `slow-rec-empty`, the alarm row |
| M-i | the `ask_parse` alarm arm removed | lexer seam alarm row |
| M-k | `hook_run` no longer strips the seam variables (suite mutant) | R5-strip |
| M-l | the read-time extension clamp removed | R7 |
| M-m | `ask_bound` gets `$BOUND_WHY` instead of `${CAP_WHY:-$BOUND_WHY}` | R3 (`word longer than 4096`) |
| M-n | `checked_emit` always calls `emit_fixed` (the run-time body check removed) | R6 |
| M-c2 | `cap_bound` also clears `BOUND_CLOCK` | none: an EQUIVALENT mutant — `BOUND_CAP=1` alone blocks the deny; recorded, no row |

**Harness rows.** The stub self-test (1.5) drives each new row with stubs that answer right and wrong
(decision or rule id) and requires exactly one pass or one fail; the census function is driven with an empty
fixture (a census that sees nothing reds). Must-PASS non-canonical inputs: R1b (`ls "x"`), R4-five (an
accepted value that changes nothing on a fast command).

**Anchor.** No stored value is compared to the thing it protects; the census is a shape count over the
shipped file.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] The RED commit (Phase 1) exists before the GREEN commit; its run shows R1, R1b, R1-text, R1-seam-named,
      R2-reorder, R2-zero, R2-ask, R4 loop, R4-five, R4-inject, R4-lower-only, R6, the 9 flipped `deadline_row`
      rows, `slow-none`, `slow-rec-empty`, the alarm row and the census rows failing against the unchanged hook
      (R2-ask: the unchanged hook ignores TR1 and adds no bound sentence). R1-control, R1-misspelled, R2,
      R2-control, R3, R5-strip and R7 are characterization rows: green before and after (the unchanged hook
      ignores the seam and the cap or match alone gives the same answer); their non-vacuity comes from the stub
      self-test (1.5) and the matrix (M-b, M-c, M-k, M-l, M-m).
- [ ] `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` exits 0 at full gate (no `DCG_ROWS`),
      `MIN_CASES` raised to the new literal.
- [ ] `bash plugins/soleur/test/destructive-command-guard-mutation.test.sh`,
      `bash plugins/soleur/test/shell-argv-parity.test.sh` and
      `bash scripts/verify-agent-security-slice1.test.sh` exit 0.
- [ ] `shellcheck` is clean on the three edited shell files; the suite's `BASH4_RE` count is 0.
- [ ] `grep -c '^DEADLINE_S=6$' plugins/soleur/hooks/destructive-command-guard.sh` prints `1`.
- [ ] The census rows pass and the census self-test reds on its two bad fixtures.
- [ ] The suite wall time before and after (and the load) are in the PR body; growth over 10% is explained.
- [ ] `.claude/hooks/README.md` roster row lists `bound-deadline`; the env table has both seam rows.
- [ ] ADR-277 carries the 2026-12-06 addendum (amends D3 and D6, matrix table) and the edited Residuals and
      server-side section.
- [ ] The PR body records the seam design and the matrix result table, says #13233 stays open (no `Closes`),
      has a `## Changelog` section; label `semver:patch`.
- [ ] `bash scripts/markdown-lint.sh` is clean on every edited `.md` outside `knowledge-base/project/` (`.claude/hooks/README.md`, ADR-277); plan and tasks sit under the `.markdownlintignore` exclusion of `knowledge-base/project/` (#7927).
- [ ] `git diff --name-only origin/main...HEAD | grep -c 'mcp.json'` prints `0`.

### Post-merge

- [ ] The #13233 comment naming the three still-stalling shapes is posted (ship phase, Phase 3.4).

## Domain Review

**Domains relevant:** engineering, product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings 2026-12-05 (amendments) and 2026-12-06 (Forks 1-10, five risks, devex review)
are folded in. The change is local to the plugin hook, its suite, one verifier script and two docs; no
runtime surface, data store or connection is added.

### Product (CPO sign-off, `requires_cpo_signoff: true`)

**Status:** reviewed
**Assessment:** CPO sign-off 2026-12-06: approved-with-conditions. (1) The retry stops: one unchanged resend,
then split, then report blocked; the tail carries it and R1-text pins each phrase (the hook is stateless and
writes no file, so it cannot count retries). (2) An active test seam is named in the reason, with the fix
(`SEAM_NOTE`, R1-seam-named). (3) The deny reads as a timeout, not a blocked dangerous command ("ran out of
time … nothing in the part it read was recognised as destructive"); #13233 stays open and linked.

No marketing, legal, sales, finance, operations or support implications: no UI, no copy outside the
agent-facing reason text, no data, money or vendor surface. The public security claim ledger row A5 ("asks or
denies") stays accurate.

## User-Brand Impact

**If this lands broken, the user experiences:** in the worst case, a recursive delete of their home directory
or `/` that the guard used to deny runs, because a bug in the new decision branch exits 0 with no output (an
implicit allow), or because `emit_fixed` prints malformed JSON the harness reads as no decision (the R1-text,
flipped `deadline_row` and alarm rows parse every deny with `jqchk`); in milder cases, a cap-tripped command
that should ask is refused, or a clock trip after a real match is refused instead of asked.

**Intended behaviour the user will notice (deepen-plan user-impact review, 2026-12-06):**

- Under sustained load an unattended run now ENDS with a blocked report (resend once, split, then stop)
  instead of stalling until someone approves. That replaces the 24.7 h stall with a stop the person must
  notice and restart; the Phase 0 / 2.11 load and wall-time figures go in the PR body so the frequency is
  stated, not guessed.
- A run that is relaunched fresh (/loop, a --bg task, a scheduled cron run) does not see the earlier refusal or the blocked report: it starts over, may resend and split again, and can repeat parts that already ran; the report of which parts ran reaches only the run that wrote it. This stays a deny, never an allow, and is tracked with the unattended-run gap in #13233.
- A person at the keyboard can no longer approve a clock-only trip. What they do instead is in the tail they
  see (`PERSON_TAIL`): run the command in their own terminal, start the session with SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1, or report it at the issues URL. ADR-277
  records this as an amended decision (D3, D6).
- The parser's 2 s alarm can also fire on an idle machine for a hard-to-parse command. Its deny names the
  parser's limit and says "most likely because this machine is busy or the command is hard to parse" (2.6);
  the one-resend cap means a deterministic alarm costs one extra call before the agent splits or stops.
- The "once" in the tail is advisory: the hook keeps no state and no test can enforce it. An agent that
  ignores it keeps resending; each resend is refused the same way and can cost up to ~9 s.
- The deadline deny, like every guard reason, names the session-wide kill switch as a human route; for a load
  timeout the person should prefer running the command in their own terminal.

**Scoped out, with reason:** a repository's `.claude/settings.json` `env` block (or any other route into the
harness environment) can set the seam variables for a session; with `..._TRIP_AT_RECORD=1`,
`terraform destroy; rm -rf ~` reads only the first command and asks `infra-destroy` (the reason carries the
seam note naming the variable). This is the same trust boundary as ADR-277 D5: whoever can set the hook's
environment can already set `SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1` and turn the guard off entirely, which is
strictly worse; the seam adds no new vector, only a weaker form of an existing one.

**If this leaks, the user's workflow is exposed via:** no data path. A leftover SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0 refuses nearly every Bash call; a value of 1 to 5, or SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD, refuses only commands that run that long or hold that many simple commands; every such refusal names the variable and says to unset it and restart the session. The resend the tail asks for is one more call that the harness could kill at 30 s under the same load,
and a killed hook is not a decision (the pre-existing ADR-277 residual).

**Brand-survival threshold:** single-user incident

`soleur:engineering:review:user-impact-reviewer` runs at review time. The deny paths for rank-2 matches are
unchanged, and the only decision change is in the stricter direction (ask → deny); the suite's oracle rows
and the mutation suite keep the allow-regression coverage.

## Observability

```yaml
liveness_signal:
  what: the hook's decision envelope; a clock-only trip prints permissionDecision deny with a reason starting "This command was NOT run. bound-deadline:" and the same text in systemMessage
  cadence: per Bash tool call that reaches the lexer path
  alert_target: the agent transcript and the person's session view (systemMessage is shown on a deny)
  configured_in: plugins/soleur/hooks/destructive-command-guard.sh
error_reporting:
  destination: hook stdout JSON read by the harness (the plugin runs on the user's machine and sends nothing off it, ADR-277; observability layer 7)
  fail_loud: a deny always carries systemMessage; the bound-deadline deny is printed without jq, so a missing or slow jq cannot drop it
failure_modes:
  - mode: clock-only trip under load
    detection: bound-deadline deny in the transcript, naming the limit and the phase that ran out
    alert_route: the agent resends once, then splits, then reports the task blocked
  - mode: SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S left set in a session
    detection: every lexer-path call refused; the reason names the variable and says to unset it and restart
    alert_route: the person sees systemMessage; the env-table row in .claude/hooks/README.md names the variable
  - mode: SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD left set in a session
    detection: only commands with at least N simple commands are refused (or asked after a rank-1 match); the reason or the bound note names the variable
    alert_route: as above
  - mode: a run nobody can answer meets a cap trip, a rank-1 match plus a clock trip, or a degraded scan
    detection: an unanswered ask (unchanged by this PR; #13233's scope)
    alert_route: the #13233 comment lists these shapes
logs:
  where: the Claude Code session transcript on the user's machine
  retention: the harness's session retention
discoverability_test:
  command: printf '%s' '{"tool_name":"Bash","tool_input":{"command":"ls \"x\""},"cwd":"/tmp"}' | SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0 bash plugins/soleur/hooks/destructive-command-guard.sh
  expected_output: "bound-deadline"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-277 in this PR (Phase 3.2): the addendum amends D3 ("deny only where no legitimate use exists …
everything else ask") and D6 ("a lexer bound trip … all ask") for the clock-only, nothing-matched case on the
lexer path, with inline amended notes, the CPO sign-off, the seam, the residuals and the matrix table. No new
ADR: this narrows two of ADR-277's own decisions.

### C4 views

No C4 impact. Checked `model.c4`, `views.c4`, `spec.c4`: no element or relationship models the guard's
per-rule decisions. The only guard text is the web API container description in `model.c4` ("the
destructive-command guard is active there and an ask blocks"), which stays true (asks still block; this adds a
deny). No external actor, external system, container or access relationship changes; no `.c4` file is
edited, so no derived count moves.

### Sequencing

None; the addendum describes the shipped state.

## Test Scenarios

The row table (1.2), the flipped rows (1.3), the census (1.4) and the stub self-test (1.5) are the scenario
list; the mutation matrix is the guard scenario list.

## Open Code-Review Overlap

None. Queried 2026-12-06: open `code-review` issues (limit 200) whose body names
`plugins/soleur/hooks/destructive-command-guard.sh`, `plugins/soleur/test/destructive-command-guard-hook.test.sh`,
`.claude/hooks/README.md`, `ADR-277` or `destructive-command-guard`: zero matches.

## Scope Check

Brief: the one-shot task (ship the two retrospective proposals as one PR) and the
CTO amendments of 2026-12-05 carried in each proposal's `decision_rationale`.

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "For a trip caused only by the deadline on a command under the size caps, return `deny` with a distinct reason token (for example `bound-deadline`)" | Phase 2.1-2.8 | mapped |
| 2 | "Deny only when the clock is the sole trip cause and nothing matched; flag the clock trip at each clock site (not by message text)" | 2.1-2.3 (`clock_tripped`, `record_trip`, `cap_bound`), 2.8, census 1.4 | mapped |
| 3 | "deadline after an ask-class match keeps the ask; size/record/word caps keep bare bound ask" | 2.8, R2-ask, R3 | mapped |
| 4 | "reason text says re-send unchanged or split into smaller commands (no script-file hint)" | 2.5, R1-text | mapped |
| 5 | "Separate from #13233" | Overview, AC (no `Closes`), 3.4 | mapped |
| 6 | "Force a deadline trip with a short command, no rm, no push, under every size cap. The decision is not `ask`." | R1, R1b, R1-control | mapped |
| 7 | "Force a deadline trip on a command that contains a recursive delete in the part read before the trip. The decision stays `deny`" | R2, R2-reorder, R2-control | mapped |
| 8 | "A size-cap trip (segment over 16 KiB) still asks with the bare `bound` rule id." | R3 (lexer-path cap; the 16 KiB segment cap exists only in the degraded scans, see Research Reconciliation); the existing degraded-clock rows stay `bound` asks | mapped |
| 9 | "Add a test-only seam that can only lower the deadline (clamped <=6 s, non-numeric ignored)" | 2.1, R4 loop, R4-five, R4-inject, R4-lower-only, R7 | mapped |
| 10 | "row 2 proves the delete sat in the read part (record-count-keyed seam)" | 2.2, R2-reorder | mapped |
| 11 | "record the seam design in the PR" | 3.3, AC | mapped |
| 12 | "GUARD_HOOK stub self-test proves the new rows non-vacuous" | 1.5 | mapped |
| 13 | "Failing test first." | Phase 1 (RED commit), AC | mapped |
| 14 | "Ships with guard-deadline-bound-test-rows in one PR." | the whole plan | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Hook seam, helpers, decision (2.1-2.8) | "Deny only when the clock is the sole trip cause and nothing matched" | asked |
| New and flipped suite rows (1.2, 1.3) | "Force a deadline trip with a short command" | asked |
| Stub self-test (1.5) | "GUARD_HOOK stub self-test proves the new rows non-vacuous" | asked |
| Lexer alarm folds into `bound-deadline` (2.6) | — | inferred — justification: CTO Fork 3 (2026-12-06): the lexer's 2 s alarm is the same wall-clock load stall under another rule id, and leaving it an ask keeps the 24.7 h stall shape open |
| Roster row, env-table rows (3.1) | — | inferred — justification: the suite's `_RID_EXPECT` roster check is a two-place edit with `.claude/hooks/README.md`, so a new rule id reds the suite without the README row |
| ADR-277 addendum (3.2) | — | inferred — justification: the change amends ADR-277 D3 and D6, and the ADR's own rule requires a recorded sign-off for a D-change |
| `hook_run` strip (1.1), slice1 verifier strip (2.10) | — | inferred — justification: a seam value left in the environment would flip unrelated rows and the slice1 probes (safety; architecture review finding 3) |
| Extension clamp, cap-named ask, seam note, `emit_fixed` (2.4, 2.8, 2.1, 2.5) | — | inferred — justification: without the clamp the new rows are load-dependent; the others are CPO condition 2 and plan-review safety findings |
| #13233 comment (3.4) | "Separate from #13233" | asked |

### Split Assessment

- Subsystems touched: 4 — `plugins/soleur`, `scripts`, `.claude`, `knowledge-base`
- Planned files: 5 | Estimated changed lines: ~470 (hook ~120, suite ~260, README ~10, ADR ~80, verifier ~2)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the root count reaches 4 only through two doc files and a two-line verifier edit; the brief asks for one PR, and splitting would land a rule id the suite's roster check rejects without its README row.

## Plan Review (2026-12-06)

Panel: DHH, Kieran, code-simplicity, architecture-strategist, spec-flow-analyzer (single-user-incident
escalation) and the CTO devex lens. Applied (mechanical): census narrowed to Fork 9's form; 9 not 10
`deadline_row` rows; `slow-none` and `slow-rec-empty` flipped; extension clamp; cap-named ask (`CAP_WHY`);
R4-five; R2-residual rows cut; `env-cap` stub cut; `ask-destroy` stub named; `SEAM_NOTE` comment fixed and
the fix added to its text; `SEAM_NOTE` appended to `BOUND_NOTE`; lead text "nothing in the part it read was
recognised as destructive, and the rest was not checked"; `emit_fixed` for the deny; ADR addendum amends D3
and D6; slice1 verifier strip; residual and #13233 follow-through; census failure message and header block;
matrix table in the ADR plus row comments; R4 as one loop; baseline and after wall time. Declined, with
reason: dropping `BOUND_CLOCK` (CTO amendment, fail toward ask for an unknown trip kind); a wait/sleep hint in
the tail (CTO Fork 6: a foreground sleep is blocked in the harness); a separate seam tail (the seam note now
carries the fix, and the normal tail ends in three rounds).

## Risks and Sharp Edges

- `hook_edit` anchors: every `_DL_*` anchor is a whole site line; replacing the raw clock test with
  `clock_tripped` changes all of them in the same PR, and `DEADLINE_S=6` must stay a unique line.
- The record seam's term is OR-ed inside the existing read check so it sets `BOUND_READ`; the 2.4 clamp keeps
  the judging at the pre-trip deadline (without it, a seam trip at 0 s shortens the judging to 2 s and R2,
  R2-ask and R3 can flip under load).
- `deny_deadline` (through `checked_emit`) prefers `emit_fixed`; a run-time check routes any body with a double quote, backslash or control
  character through `emit` (jq) instead. Today every interpolated piece (`BOUND_WHY` site texts, `LIMIT_S`,
  `SEAM_NOTE`, `PERSON_TAIL`) is the hook's own text, so the check never fires and no row can red its removal:
  it is defense in depth against a future site text built from input (security review, Medium). R6 forces it
  on a hook copy whose read-site text carries a quote, and M-n proves R6 reds when the check is removed.
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- `#13233` must not be closed by this PR.
