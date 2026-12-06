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

## Overview

Two approved retrospective proposals, shipped as one PR with the CTO amendments of 2026-12-05, the CTO
rulings of 2026-12-06 (Forks 1-10) and the CPO sign-off of 2026-12-06. Every ruling is a row of
`knowledge-base/project/specs/feat-one-shot-guard-deadline-bound-retryable-deny/decision-challenges.md`.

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
- Census checks over `BOUND_SOFT=` assignments (cap classification, unclassified bucket) → cut (DHH and
  Kieran reviews: they red on the correct hook's init lines `BOUND_SOFT=""`, `BOUND_WHY=""` and the §6
  merge line). Kept: Fork 9's census (one raw clock read) plus helper-call floors.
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
(every seam row has a no-seam control); `2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice-…` and
`2026-07-16-five-documented-traps-recurred-…` (each mutant is landing-checked before its red counts);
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

- `plugins/soleur/hooks/destructive-command-guard.sh` — seam, helpers, flags, `deny_deadline`, alarm arm,
  lexer-empty arm, extension clamp, §6 decision, header (incl. a CLOCK AND CAPS block).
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

Edit only the suite; run it; confirm the new and flipped rows fail against the unchanged hook for the right
reason (an `ask bound`, or a seam the hook does not read). Commit as the RED commit.

1.1 `hook_run`: add `-u SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S -u SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD`
    next to `-u SOLEUR_DISABLE_DESTRUCTIVE_GUARD`; a row's explicit `ENV=VAL` extra still wins (it comes after).

1.2 New rows on the LIVE hook. Synthesized fixture:
    `_POLL='for i in 1 2 3; do gh run view 4242 --json status -q ".status"; sleep 1; done'` (a quote, so the
    lexer path; no rm, no push; under every cap). `DL0=SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0`,
    `TR1=SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=1`. `DENY_RX='^This command was NOT run\. '`. Each row
    is a one-`chk` `bound_row` (decision + reason ERE + <5 s) so the stub self-test can drive it.

| Row | Command | Env | Want | Reason ERE / extra check |
|---|---|---|---|---|
| R1 (proposal row 1) | `$_POLL` | DL0 | deny | `${DENY_RX}bound-deadline: the destructive-command guard ran out of time` |
| R1-control | `$_POLL` | none | none | proves the trip came from the seam |
| R1b (must-PASS, non-canonical) | `ls "x"` | DL0 | deny | as R1 |
| R1-text | jqchk on R1 | — | — | contains `ran out of time`, `nothing in the part it read was recognised as destructive`, `Send the same command again once, unchanged`, `split it into smaller commands`, `stop and report the task as blocked`; contains neither `too large` nor `script`; `.systemMessage == .hookSpecificOutput.permissionDecisionReason` |
| R1-seam-named | jqchk on R1 | — | — | contains `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set` and `unset it and restart the session` |
| R2 (proposal row 2) | `rm -rf /; echo "a"; echo "b"` | TR1 | deny | `${DENY_RX}recursive-delete-home: ` |
| R2-reorder | `echo "a"; rm -rf /; echo "b"` | TR1 | deny | `${DENY_RX}bound-deadline: ` and (jqchk) names `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set` |
| R2-control | `echo "a"; rm -rf /; echo "b"` | none | deny | `${DENY_RX}recursive-delete-home: ` |
| R2-zero | `rm -rf /; echo "a"` | DL0 | deny | `${DENY_RX}bound-deadline: ` (nothing read) |
| R2-ask | `terraform destroy; echo "a"` | TR1 | ask | `^${ASK_LEAD_RX}infra-destroy: .*too large to check in full` |
| R3 (proposal row 3) | `rm -rf <4097-byte word>; echo "a"` | TR1 | ask | `^${ASK_LEAD_RX}bound: .*word longer than 4096` (the cap, not the clock, is named) |
| R3-degraded | `ls "x"` | DL0 + `PATH=$WORK/farm-nojq` | ask | `bound: .*while scanning` (degraded scans never deny, CTO Fork 1) |
| R4 (loop) | `$_POLL` | `…DEADLINE_S=` each of `6`, `abc`, `-1`, `0x0`, ` 0`, `05`; `…TRIP_AT_RECORD=` each of `0`, `abc`, `10` | none | one helper over one value list (CTO devex review); `abc` would read as 0 under bash arithmetic |
| R4-five (must-PASS, accepted no-op) | `$_POLL` | `…DEADLINE_S=5` | none | a valid value that changes nothing on a fast command |
| R4-inject | `$_POLL` | `…DEADLINE_S=a[$(touch $WORK/seam-pwned)]` | none | plus a `chk` that `$WORK/seam-pwned` does not exist |
| R4-lower-only | hook copy with `DEADLINE_S=0` (`hook_edit`) | `…DEADLINE_S=5` | deny | `${DENY_RX}bound-deadline: ` (the seam cannot raise a lower deadline) |
| R5-strip | `$_POLL`; `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0` exported around one `env_row` call, then unset | none passed | none | `hook_run` strips a value left in the shell |

1.3 Flip the existing rows whose answer changes (all to deny `bound-deadline`), and add them to the RED list:
    - The 9 `deadline_row` calls (reading, judging, deciding, rm-targets, git-options, git-flags, git-refs,
      git-dests, lexer-empty): `tree_row … ask` → `deny`; label "asks instead of finishing" → "denies
      bound-deadline instead of finishing"; the `jqchk` asserts the prefix
      `^This command was NOT run\. bound-deadline: ` AND the row's own site phrase (`while reading the lexer
      output`, `while checking the commands`, `while checking a command`, `the targets of rm`, `the options of
      git`, `the flags of git push`, `the refs of git push`, `the destinations of git push`, `whether the
      lexer dropped a command`), so a neutering edit that silently fails and lets an earlier site trip cannot
      pass (CTO Fork 10). Keep the `HE_OK` landing check. Update every `_DL_*` anchor to the new site text
      (`clock_tripped` in place of the raw test). `DEADLINE_S=6` stays a unique line.
    - `slow_lexer slow-none` ("nothing matched before the deadline passed asks") and `slow-rec-empty` ("a
      record cut before its first word … bound ask"), with their `reason_has "$ASK_LEAD bound: "` rows →
      deny, `This command was NOT run. bound-deadline: ` (Kieran finding 1; `slow-rec-empty` is the only row
      over the frame-loop site).
    - `stub_lexer alarm` row → deny; `reason_has … 'lexer alarm'` → `the parser's 2 s time limit`; its tail
      `jqchk` → contains `Send the same command again once` and not `fix its quoting`.
    - `_RID_EXPECT`: add `bound-deadline`.
    - Every row that catches a matrix mutant gets a `# catches M-x (ADR-277 addendum 2026-12-06)` comment.

1.4 Census (Guard 1 assembly, CTO Fork 9), over the comment-stripped code (the `_hcode` recipe): the raw
    text `SECONDS >= DEADLINE_S` occurs exactly once, inside `clock_tripped`; at least one call each of
    `clock_tripped`, `record_trip` and `cap_bound` exists (a census over an empty or gutted file cannot pass).
    On failure it prints the offending lines AND the fix: "read the clock only through `clock_tripped` (or
    `record_trip`); send every size cap through `cap_bound`; see CLOCK AND CAPS in the hook header" (CTO
    devex review). The self-test drives the census function with fixture files: compliant → ok; a raw clock
    read outside the helper → bad; an empty file → bad.

1.5 Stub self-test (CTO amendment, P7), inside the existing `if [[ -z "$FAST" ]]` block. New stubs in
    `$WORK/selftest/`: `ask-bound.sh` (ask, `…bound: … word longer than 4096 …`), `ask-destroy.sh` (ask,
    `…infra-destroy: … too large to check in full …`), `deny-deadline.sh` (deny,
    `This command was NOT run. bound-deadline: the destructive-command guard ran out of time …`),
    `deny-home.sh` (deny, `This command was NOT run. recursive-delete-home: …`). Drive:
    - R1, R1b: `deny-deadline` ok; `ask-bound` bad; `deny-home` bad.
    - R2, R2-control: `deny-home` ok; `deny-deadline` bad.
    - R2-reorder, R2-zero: `deny-deadline` ok; `deny-home` bad.
    - R2-ask: `ask-destroy` ok; `deny-deadline` bad; `ask-bound` bad.
    - R3: `ask-bound` ok; `deny-deadline` bad; `ask-destroy` bad.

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
SEAM_FIX="; the person must unset it and restart the session, until then commands are refused this way"
case "${SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S-}" in
  [0-5]) if (( SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S < DEADLINE_S )); then
           DEADLINE_S="$SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S"; LIMIT_S="$DEADLINE_S"
           SEAM_NOTE=" (the test variable SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set${SEAM_FIX})"
         fi ;;
esac
TRIP_AT_REC=0
case "${SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD-}" in
  [1-9]) TRIP_AT_REC="$SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD"
         SEAM_NOTE="${SEAM_NOTE} (the test variable SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set${SEAM_FIX})" ;;
esac
# CLOCK AND CAPS. The hook reads its clock ONLY through clock_tripped (and the test seam record_trip), which flag the trip where
# it is decided; every lexer-path size cap goes through cap_bound. The decision denies `bound-deadline` only when a clock tripped
# and no cap did. A new clock read or cap that bypasses these helpers reds the suite's census.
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
  (( DEADLINE_S > 9 )) && DEADLINE_S=9   # inside the harness's 10 s kill: a trip detected at 8 s or later leaves the judging one second or none
fi
```

A real trip already has `SECONDS >= DL_PRE`, so its behaviour is unchanged; the constants row's two
literals stay.

2.5 Tail and deny function next to `ask_bound` (CTO Fork 6, spec-flow finding 1, architecture finding 2):

```bash
# a wall clock ran out on a command where nothing matched: deny (never run), and the AGENT can act on it without a person
DEADLINE_TAIL="${AMARK} Send the same command again once, unchanged; if it is refused this way again, split it into smaller commands and send them one at a time; if you cannot split it, or the parts are refused too, stop and report the task as blocked.${PERSON_TAIL}"
deny_deadline() { # <why>: a clock alone stopped the check, and nothing the guard decides on was found in what it read
  # emit_fixed, not emit: the body holds no quote, backslash or control character, and skipping jq saves time on a busy machine
  emit_fixed deny "bound-deadline: the destructive-command guard ran out of time while checking this command (${1}), most likely because this machine is busy; nothing in the part it read was recognised as destructive, and the rest was not checked.${SEAM_NOTE}${DEADLINE_TAIL}"
  exit 0
}
```

`ask_bound` appends `${SEAM_NOTE}` the same way, and `BOUND_NOTE` gains `${SEAM_NOTE}` at its end (Kieran
finding 7; an append, not the rewording Fork 7 ruled out).

2.6 `ask_parse`: a `"lexer alarm")` arm calling `deny_deadline "the parser's 2 s time limit was reached"`
    before the tail selection; depth, budget and crash keep the ask.

2.7 `lexer_empty_hit` caller:
    `[[ "$LE_CLOCK" -eq 1 ]] && deny_deadline "the ${LIMIT_S} s time limit was reached while checking whether the lexer dropped a command"`
    (reached only with no record and `BOUND_SOFT` empty — CTO Fork 2).

2.8 §6 decision, inside the existing `BEST_RANK == 0` arm only:

```bash
if [[ -n "$BOUND_WHY" && "$BEST_RANK" -lt 2 ]]; then
  if (( BEST_RANK == 0 )); then
    (( BOUND_CLOCK == 1 && BOUND_CAP == 0 )) && deny_deadline "$BOUND_WHY"
    ask_bound "${CAP_WHY:-$BOUND_WHY}"   # a cap followed by a clock trip names the cap the person must split (spec-flow finding 5)
  fi
  BOUND_NOTE=" The guard also stopped checking the rest of this command because it is too large to check in full (${BOUND_WHY}), so other parts of it were not checked.${SEAM_NOTE}"
fi
```

2.9 Header: the `bound` bullet in WHAT IT DECIDES gains the `bound-deadline` deny; BOUNDS names it; the
    CLOCK AND CAPS block (2.1); REASONS (the new tail); FAILURE POSTURE (the lexer alarm denies); DEGRADED MODES
    (degraded scans still ask on the clock, and why).

2.10 `scripts/verify-agent-security-slice1.sh` `guard_says`: add
     `unset SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD` next to
     `unset SOLEUR_DISABLE_DESTRUCTIVE_GUARD`; run `bash scripts/verify-agent-security-slice1.test.sh`.

2.11 Run the full suite, `shellcheck` on the three shell files, the mutation suite and
     `shell-argv-parity.test.sh`. Compare the suite wall time to Phase 0; a growth over 10% is investigated
     before the PR is marked ready (CTO devex review).

### Phase 3 — Docs, decision record, matrix

3.1 `.claude/hooks/README.md`: the guard's roster row lists `bound-deadline` with the denies ("a clock-only
    trip on a command where nothing matched denies under `bound-deadline` and tells the agent to send it
    again once; if it keeps recurring on an idle machine, report the command at the issues URL" — no advice
    to turn the guard off); two env-table rows for the seam variables ("tests only; never set it in a session:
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
(1.4) quantifies over the code shape (one raw clock read, helper-call floors), not over today's member list,
so a new clock read that bypasses the helper reds; a new cap that bypasses `cap_bound` is caught by R3's
shape (cap then clock → ask) only for the long-word site, which is a stated limit of the census.

**Mutation matrix** (executed at work time on a landing-checked copy; table in the PR body and the ADR):

| # | Mutation | Must red |
|---|---|---|
| M-a | `clock_tripped` no longer sets `BOUND_CLOCK` | R1, R1b, 8 `deadline_row` rows (lexer-empty decides through `LE_CLOCK`), `slow-none`, `slow-rec-empty` |
| M-a2 | a raw `(( SECONDS >= DEADLINE_S ))` read added or restored outside `clock_tripped` (census dispatch) | census |
| M-b | the decision drops `&& BOUND_CAP == 0` | R3 |
| M-c | the long-word cap assigns `BOUND_SOFT` directly instead of calling `cap_bound` | R3 |
| M-d | the `deny_deadline` test moves outside the `BEST_RANK == 0` arm | R2-ask |
| M-e | seam validation replaced by `(( v < 6 ))` arithmetic | R4 (`abc`), R4-inject |
| M-f | the seam assigns without the `< DEADLINE_S` clamp | R4-lower-only |
| M-g | the `record_trip` term dropped from the read check | R2-reorder (REORDER row: R2 alone stays green) |
| M-h | `deny_deadline` emits `ask` (the pre-change behaviour) | R1, the 9 `deadline_row` rows, `slow-none`, `slow-rec-empty` |
| M-i | the `ask_parse` alarm arm removed | lexer seam alarm row |
| M-k | `hook_run` no longer strips the seam variables | R5-strip |
| M-l | the extension clamp (2.4) removed | R2 under a judging-loop row with a nap stub (work-time: confirm R2 reds on a loaded run, else add a slow_lexer row with TR1) |
| M-m | `ask_bound` gets `$BOUND_WHY` instead of `${CAP_WHY:-$BOUND_WHY}` | R3 (`word longer than 4096`) |
| M-c2 | `cap_bound` clears `BOUND_CLOCK` | none: an EQUIVALENT mutant — `BOUND_CAP=1` alone blocks the deny; recorded, no row |

**Harness rows.** The stub self-test (1.5) drives each new row with stubs that answer right and wrong
(decision or rule id) and requires exactly one pass or one fail; the census function is driven with an empty
fixture (a census that sees nothing reds). Must-PASS non-canonical inputs: R1b (`ls "x"`), R4-five (an
accepted value that changes nothing on a fast command).

**Anchor.** No stored value is compared to the thing it protects; the census is a shape count over the
shipped file.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] The RED commit (Phase 1) exists before the GREEN commit; its run shows R1, R1b, R2-reorder, R2-zero,
      R3, R4-lower-only, R1-text, R1-seam-named, the 9 flipped `deadline_row` rows, `slow-none`,
      `slow-rec-empty` and the alarm row failing against the unchanged hook.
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
implicit allow); in milder cases, every busy-machine command is refused and the agent stops early, or a
cap-tripped command that should ask is refused.

**If this leaks, the user's workflow is exposed via:** no data path. A seam variable left set in a person's
shell refuses every Bash call that reaches the parser (fail-closed; the reason names the variable and the
fix). The resend the tail asks for is one more call that the harness could kill at 10 s under the same load,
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

| Ask | Plan item | Provenance |
|---|---|---|
| Proposal 1: a deadline-only trip on a small command denies retryably | Phase 2.1-2.8 | stated |
| CTO: flag the clock at each clock site, not by message text | `clock_tripped` / `record_trip`, census 1.4 | stated |
| CTO: ask-class match + deadline keeps the ask; caps keep bare `bound` | 2.8, R2-ask, R3 | stated |
| CTO: reason says resend unchanged or split; no script hint | 2.5 | stated |
| Proposal 2 rows 1-3 | R1, R2 (+reorder, control), R3 | stated |
| CTO: lower-only seam, clamped, non-numeric ignored | 2.1, R4 loop, R4-inject, R4-lower-only | stated |
| CTO: record-count-keyed seam proves row 2's delete was read | 2.2, R2-reorder | stated |
| CTO: GUARD_HOOK stub self-test | 1.5 | stated |
| CTO: seam design in the PR body; failing test first | Phase 1, 3.3 | stated |
| Lexer alarm folds into `bound-deadline` | 2.6 | inferred — CTO Fork 3 (2026-12-06): the same wall-clock stall under another rule id |
| Roster row, env-table rows, ADR-277 addendum | 3.1-3.2 | inferred — the suite's two-place roster edit and plan Phase 2.10 |
| `hook_run` strip; slice1 verifier strip | 1.1, 2.10 | inferred — CTO Fork 5 constraint; architecture review finding 3 |
| Extension clamp, cap-named ask, seam note, alarm-free jq emit | 2.4, 2.8, 2.1, 2.5 | inferred — plan-review findings (Kieran 3, spec-flow 5, CPO 2, architecture 2) |
| #13233 comment | 3.4 | inferred — spec-flow finding 6 |

Split assessment: one PR, as the ask states; the hook, suite, verifier and their two doc consumers move
together (the suite's roster check fails otherwise).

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
- `deny_deadline` uses `emit_fixed`, so its body must never carry a quote, backslash or control character:
  every interpolated piece (`BOUND_WHY` site texts, `LIMIT_S`, `SEAM_NOTE`, `PERSON_TAIL`) is the hook's own
  text.
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- `#13233` must not be closed by this PR.
