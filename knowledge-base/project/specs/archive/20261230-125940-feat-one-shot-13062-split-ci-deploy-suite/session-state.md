# Session State

run_health_dir: .soleur/runs/feat-one-shot-13062-split-ci-deploy-suite-20261229T212436Z

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261230-125940-2026-12-29-fix-split-ci-deploy-test-suite-plan.md
- Status: complete
- cto_spawns=1 (planning phase)

### Errors
None open. The gitleaks hook blocked one commit on a synthesized database URL in a row title; the user part was scrubbed.

### Decisions
- Eight registered suites, rows moved verbatim, ci-deploy.test.sh kept as suite 1 and family index; 892 to 893 rows.
- Exact row count per suite, plus an EXIT trap that fails a part which never reaches the shared footer.
- The 900 s bound entry is removed; no bound rises.
- Infra Validation stays over 300 s after this PR (longest leg is workspaces-boot-unlock, #11679).
- PR 14866 goes first; the infra tables are regenerated on main's version.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: NEVER fix a slow test by raising its timeout or bound.
- constraint: Before arming a PR that edits the shard tables, list other open and queued PRs that edit them and agree an order with their sessions. Never merge the tables by hand.
- constraint: tenant-integration - re-run at most once, in a quiet moment, never raise the timeout.
- constraint: Technical forks go to the CTO agent, not to me. Do not use an admin merge.
- constraint: After each merge, comment the before and after numbers on 11556.
- ci-is-the-gate: This machine is often overloaded - heavy suites run in CI, only light guards run here.

## Review Phase (panel on ceb78ee93b, 13 of 13 seats, 2026-12-30)

P1 0, P2 4, P3 about 45 before dedup. Structural cause: the footer's checks started and ended inside one suite (SEC-1 is separate).

| Findings | Sev | Disposition |
|---|---|---|
| SEC-1 hook allowed merges in `function NAME {` / `coproc NAME {` bodies; TD-4 untested `{` half | P2 | fixed: both forms stay candidates, `{` exemption dropped, T49/T50 rows |
| STR-1 orphan glob; TD-1 exit before the trap; A1, STR-3, S4 index unchecked; AN-3 message | P2 | fixed: trap first, one structure check (CTO, P3b amended) |
| AN-1 ledger rows after ship; AN-2, CQ-8 | P2 | fixed in one-shot/SKILL.md and run-health-schema.md |
| A2, CQ-4 uncounted root skips | P3 | fixed (CTO, P3c amended) |
| S1 footer change log; S2, PAT-1 trap lint; TD-2 repeated row id; TD-3, A3, SEC-3 dead branch; TD-5 soak exclusions; TD-6 case floor; A4 docker dir | P3 | fixed |
| AN-4, AN-5, PAT-2, S7 index text; PAT-3, S5; PAT-4; PAT-6, CQ-7; TS-1; GH-3; CQ-1, CQ-2; AN-6, S8; STR-4; CQ-5, CQ-6, GH-4, PERF-2 | P3 | fixed (text, one workflow path) |
| STR-2 a new row that never runs, a swap | P3 | stated in the footer; the old floor had the same gap |
| S6 numbers in prose | P3 | the footer's copies are gone; the plan's are dated |
| SEC-2 control row D8 only in the sandbox-diag suite | P3 | no change: both suites run in every run, the family still has it |
| CQ-3 empty reply with rc 0 | P3 | no change: `gh --jq` with interpolation always prints; older than the PR |
| SEC-4 two fixture directories outside the trap | P3 | no change: older than the PR, only leaks on an aborted run |
| S3, S9 shorter guard code | P3 | no change: same behaviour, a rewrite would need new mutation evidence |
| PERF-1 margin on a 2.5x slower runner | P3 | no change: worst of three runs 128 s, bar 180 s, bound 360 s |
| PERF-3, PERF-4 fixed waits, a repeated baseline | P3 | no change: rows stay verbatim (P2b) |
| GH-1, GH-2, PAT-5 | P3 | checked, no defect: row (f) is in 06, the caller in 15 declares the local |

Class ledger, round 1:
- SEC-1: class=hand-written lexer round=1 class-fix=not run-time-binding=no (no real shell can judge a command before it runs). Property: a brace group is exempt only when its contents are lexed as their own records. Structural path (split both forms in `shell-argv.pl`) not taken: other hooks share that lexer. Chosen: records headed by `function` or `coproc` lose the exemption. Residual: the forms that the hook already allowed without braces.
- STR-1, TD-1, A1: class=stand-in reader round=1 class-fix=landed (closed grammar for entrypoints, one check over the directory in place of one per shape) run-time-binding=yes, the EXIT trap. feeders=mutation battery (40 verdicts), all sixteen suites in CI.
- AN-1: class=none (prose order) round=1 class-fix=n/a run-time-binding=n/a

### Fix round 1 (8 of 8 seats on ab6964ecfc: P1 0, P2 3, P3 13 before dedup)

| Findings | Sev | Disposition |
|---|---|---|
| SEC-5 three more glued records (`} then`, `time -p {`, `for ((..)) {`) | P2 | fixed as a class: a record with a bare brace and other words stays a candidate; T49 and T50 +3 commands each |
| F1-1 `exit 0` at the top of fragment 01 | P2 | fixed: provisional EXIT trap in every entrypoint, required by the footer |
| FX-1, AF-3 a queued PR prints `false` in the sharding runbook | P2 | fixed: read `--queue-state` for each `false` |
| F1-2, FX-3 digit in a suite name; AF-2 orphan message; FX-4 footer cause; F1-4, FX-6 index text; FX-2 lint comment; FX-5 heartbeat wording; FX-7 plan row; AF-1 ledger read | P3 | fixed |
| SEC-6 mentions in function and coproc records refused again | P3 | no change: same as main, and the safe side |
| F1-3 no committed row for the repeated-id refusal | P3 | no change: a counted row would break the before = after proof of the names; shown by hand in round 1 |
| PERF-F1 skip the four other suites in the footer | P3 | no change: 0.17 s per suite, and the filter is one more list |

- SEC-5: class=hand-written lexer round=2 class-fix=landed (rule on the record, no keyword list) run-time-binding=no (a command is judged before any shell runs it). feeders=ship-unpushed-commits-gate.test.sh. Compared on 336 generated strings with 9c6d8d517c, ceb78ee93b and ab6964ecfc: refused -> allowed 0 against both PR heads; against main 22 rows with merge text, all of them an `echo` or a commit message that only mentions one.
- F1-1: class=stand-in reader round=2 class-fix=landed run-time-binding=yes, the shell's own EXIT trap from the first line that can source anything. Battery 44 verdicts, 0 wrong.

### Fix round 2 (7 of 7 seats on 33abc72b3a: P1 0, P2 1 found by two seats, P3 2)

| Findings | Sev | Disposition |
|---|---|---|
| FQ-1, SEC-7 a quoted brace argument (`tr -d '}'`) counted as a shell brace, so a read was refused | P2 | fixed: only an unquoted brace counts; T49 +2 commands |
| SEC-8 a merge word split by a line continuation or an escape inside such a record | P3 | fixed: the lexed words of the record count as evidence; T50 +1 command |
| FQ-2 the runbook command wraps before its flag | P3 | fixed: own code block, and the text says what the flag prevents |
| `fi }` and `done }` with merge text are refused, main allows them | note | no change: two closing words in one record, rare, the safe side, `fi; }` passes |

- SEC-7, SEC-8: class=hand-written lexer round=3 class-fix=landed run-time-binding=no (a command is judged before any shell runs it). feeders=ship-unpushed-commits-gate.test.sh (300/0). Compared on 408 generated strings with 9c6d8d517c, ceb78ee93b, ab6964ecfc and 33abc72b3a. In these strings no real merge is newly allowed against main; against 33abc72b3a the 24 rows newly allowed are the two `tr -d` reads.
- Earlier evidence that had missed SEC-7: the 336 strings of round 1 had no brace as a plain argument.

### Verification pass (one fresh seat on 8db4efcb87: P1 0, P2 0, P3 3, all about sentences in this ledger)

Every P2 it tested is closed. Its corrections, none of which needs code:
- V-1: the evidence from the lexed words also refuses a glued record without a merge when a word such as `mergeable` is split over
  two lines. Main refuses the same command.
- V-2: an unquoted brace argument (`tr -d }`) after a read that names `mergeable` is refused, and main allows it. It belongs beside
  `fi }` in the "no change" note of round 2: the safe side, and quoting the brace avoids it.
- V-3: "no real merge is newly allowed" holds for the generated strings only. A brace group that sends a merge to another host as one
  quoted argument is newly allowed, as the same command without the group always was.
