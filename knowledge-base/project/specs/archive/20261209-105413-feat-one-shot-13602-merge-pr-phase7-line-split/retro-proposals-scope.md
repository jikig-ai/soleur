# Added scope: 13 retrospective proposals (operator go 2026-12-08)

Operator go, verbatim: "go on the 13 proposals as amended in the same PR as 13602".
Proposal bodies: `.soleur/retrospective-proposals/<id>.md` in the shared repo root
(`/data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals/`). The amendments below
are the CTO ruling of 2026-12-08 and override the proposal text where they differ.

Ruled by CTO agent, 2026-12-08.

## In this PR

1. **13614-fix-agent-foreground-clause-mandatory** — State the exact clause once in
   `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` ("Run every command in the
   foreground with `timeout`. Never use Monitor or run_in_background. Do not end your turn until you
   have each exit code."); one-shot and work link to it, never copy it. The lead's deadline is one
   bounded Monitor until-loop (`hr-monitor-not-run-in-background-for-polling`).
2. **13614-floor-check-requires-full-count-run** — General wording: "the suite's full run, or its
   count-only mode where one exists (for example `GUARD_FAST_COUNT=1`)". Place beside the existing
   "A fix agent's suite green covers only the files it was given" bullet in the same file. Named as a
   "rely on CI" exception in item 5.
3. **13614-queued-merge-group-startup-failure-watch** — Add an explicit `--event merge_group` mode to
   `required-absent-startup-failure.sh` (keep its input cleaning; no second script) plus a fixture
   row in `required-absent-startup-failure.test.sh`. Guidance in `ship/references/queue-mode.md` /
   `merge-queue-dequeue.md`. The 20-minute AWAITING_CHECKS bound only routes to the required-set
   read; it never pushes. Open issue #13693 (failed QUEUE_RULE read at poll start) is a different
   bug in the same Phase 7 poll area — do not fix it here; avoid conflicting edits.
4. **13614-rely-on-ci-token-scope** — Scope text goes in
   `plugins/soleur/skills/one-shot/references/operator-constraints.md`, NOT `ship/SKILL.md` (171 B
   headroom). Exceptions to the token: the pre-ready guards (approved 13441-o1), count-only floor
   checks (item 2), syntax checks. Keep "a local run that timed out once under the token is not
   retried". Drop "operator picks the mechanism". No new glossary entry (ci-is-the-gate token already
   exists). Full CI on draft is a separate issue (filed), not this PR.
5. **rename-guard-sync-merge-false-positive** — Fix #8348 here (`Closes #8348`):
   `apps/web-platform/scripts/rename-guard.sh` uses `--diff-merges=remerge` for EVERY merge commit
   (not only sync merges) so an evil merge still fires (TS-9 stays red); fail closed when the second
   parent's reachability or the git version cannot be confirmed; add TS-10 (sync merge bringing
   main's allowlisted rename exits 0) and the b6e1f412a3 replay to `scripts/rename-guard.test.sh`.
   #9028 and #8575 are closed as duplicates. Required secret guard: review needs a
   security-sentinel seat.
6. **no-presync-of-green-pr-on-merge-queue** — Extend `queue-mode.md`'s no-sync rule to "armed, OR
   green and held only for an operator merge go"; mirror it in `sync-pr-behind.sh`'s standalone
   guard with a fixture. DROP the merge-pr Phase 2 rebase/--force-with-lease part.
7. **resume-brief-reacquires-worktree-lease** — A fixed `acquire_lease` call in go.md's existing
   session-start preamble bash block, plus once when postmerge starts; not prose. Use the same name
   cleanup-merged checks (`_safe_worktree_name "$branch"`). Do NOT release at go exit; release after
   postmerge's last command or let it expire. go.md is eval-gated: run soleur:eval-harness and keep
   the verdict JSON (the proposal's approval is recorded only with `"accept": true`).
8. **postmerge-worktree-is-reapable** — Part 2 only: one Sharp Edge in
   `plugins/soleur/skills/postmerge/SKILL.md`: after MERGED, run every Monitor and gh/git command
   from the repo root; on `CAUSE=gh_failed` or a vanished cwd, check `git worktree list` before
   treating it as transient. Ledger-copy part dropped (already covered by `_relocate_run_ledgers`).
9. **unkept-promise-hook-ci-wait-false-positive** — In `plugins/soleur/hooks/unkept-promise-hook.sh`
   exempt a parked sentence only when the object of waiting on/for in the same sentence is
   CI/checks/a run/a workflow/the merge queue. Do NOT add a `your (approved|recorded) (go|merge)`
   exemption. Tests in `plugins/soleur/test/unkept-promise-hook.test.sh`: the quoted sentence passes;
   "Paused: awaiting your merge." still blocks. Pending fx-13414-p1 edits the same file later.
10. **retro-13659-session-hold-hook** + 11. **retro-13659-planless-hold** (land together) — One
   session-hold record: an `Operator-authorizes:` line (operator-holds.md grammar) in a file outside
   the worktree, keyed by branch, written the moment the owner states the merge rule.
   `.claude/hooks/pre-merge-rebase.sh` refuses `gh pr merge` (except --disable-auto, --help) while a
   record exists unless the owner's latest genuine human message (reuse unkept-promise-hook's filter:
   `origin.kind == "human"`, not isMeta / isCompactSummary / task-notification; PreToolUse input has
   `transcript_path`) starts with `go` and contains that exact command. A delegation never satisfies
   it. Refusal text: "session hold: ask the owner for a typed go naming this exact command." Test rows
   in `.claude/hooks/pre-merge-rebase.test.sh`. Planless: text in `ship/references/operator-holds.md`
   section 3 — the hold evaluator reads the record when no plan exists; never read holds from
   conversation or a compaction summary; add nothing to `ship/SKILL.md`. The
   `hr-menu-option-ack-not-prod-write-auth` "never hook-gated" body edit goes in its own commit, id
   unchanged (`cq-rule-ids-are-immutable`).
12. **retro-13659-deploy-arm-skipped-final** — In `plugins/soleur/scripts/deploy-arm.sh` evaluate()
   fast path: an exact candidate with `skipped` deploy emits a final
   `ARM=<id> MATCH=exact DEPLOY=skipped` line and exits 0 only on attempt 1 with
   `C_CREATED >= ci_started_e` (Rule 3's condition). Add a fixture where a descendant also deployed;
   confirm both postmerge consumers accept the new verdict.

## Filed as issues (not in this PR)

- 13614-floor-delta-lint — new-component issue (p3).
- Item 4's full-CI-on-draft override — new issue.
