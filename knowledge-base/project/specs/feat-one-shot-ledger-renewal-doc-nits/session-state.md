# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-07-docs-ledger-renewal-review-wording-nits-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-ledger-renewal-doc-nits-20261207T081045Z
- cto_spawns=1

### Errors

- markdownlint code-span trailing space in plan/tasks.md (fixed).
- deepen-plan fan-out scoped to required checks 4.6-4.13 (2-line docs change).

### Decisions

- Ruled by CTO agent, 2026-12-07: edit the archived decision-challenges note in place.
- (b) wording: guard's 5% copy detection reports a main-added file as a copy (C).
- (c) add `<merge>^1..<merge>^2` log + content check + rebase onto newest sync merge's ^2.
- Replace broken `git diff --quiet <merge> HEAD` with `git diff --quiet ORIG_HEAD HEAD`.
- Superseded at review and fix round 1 (2026-12-07): a main-added file is a `C` hit only when at least 5% similar to a file the same diff changed; the bullet is now five steps (attribute each guard pair to a commit, check each merge pair, rebase onto the newest merge's `^2`, then require both `same` and `based`).
- Superseded at fix round 2 (2026-12-07): step 1 keeps the newest SYNC merge (its `^2` on `origin/main`) as a literal SHA and checks HEAD is the red run's head; step 4 records `<pre>` and stops on any non-zero rebase; step 5 compares and resets against `<pre>` and pushes with the lease pinned to it.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, technical-ruling-gate.sh

## Operator Constraints

- constraint: no prod apply, no workflow dispatch, no credential change; never read secrets; never open doppler.json.

## Review Dedup Ledger (fix round 1, 2026-12-07)

dedup: 17 raw → 10 unique (fix range 6398c37eb2..0ed1198a71)

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| third 2026-09 learning still prescribes the label | sweep-incomplete: label advice survivor | pattern-recognition-specialist, code-quality-analyst | fix round 1 |
| step 5 `based` reuses step 4's merge; newest not re-derivable after rebase | unpinned-newest-merge | agent-native-reviewer, security-sentinel, code-quality-analyst | fix round 1 |
| step 4 conflict labelled real after step 3 proved main's | conflict-verdict-mislabel | agent-native-reviewer, code-quality-analyst | fix round 1 |
| no undo / no do-not-push when step 5 fails | missing-undo-on-failed-check | agent-native-reviewer, security-sentinel | fix round 1 |
| pair matched by name passes a PR-made pair a merge also lists; stale guard base adds main's pairs | pair-attribution-by-name | security-sentinel, code-quality-analyst | fix round 1 |
| step 3 is-ancestor against a stale origin/main | stale-origin-main | code-quality-analyst | fix round 1 |
| plan AC2 grep has literal backslashes (0 vs 1) | ac2-unrunnable | git-history-analyzer, code-quality-analyst | fix round 1 |
| plan AC3 keeps a removed command | ac3-stale | code-quality-analyst | fix round 1 |
| secret-scanning.md "main's own renames and copies"; plan Files-to-Edit and session-state decisions keep old texts | stale-wording-own-artifacts | pattern-recognition-specialist | fix round 1 |
| 2026-12-07 sync-by-merge learning presents tree check alone as proof | sweep-incomplete: tree-check survivor | pattern-recognition-specialist | fix round 1 |

Wontfix: "main's own renames" in `review/references/risk-tier-and-fix-rounds.md` and two learnings is pre-existing and true (renames on main are re-attributed, the subject of #8348); it omits copies but prescribes nothing wrong.

## Review Dedup Ledger (fix round 2, 2026-12-07)

dedup: 16 raw → 11 unique (fix range 0ed1198a71..cb829f6846). A third round was needed, so the full class panel reviews the cumulative fix diff 6398c37eb2..HEAD next.

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| `$newest` lost between Bash calls; empty `^2` then reset drops the merge | newest-not-carried | agent-native-reviewer, git-history-analyzer, code-quality-analyst (P3) | fix round 3 |
| step-5 reset to stale ORIG_HEAD when the rebase never ran (dirty tree) | reset-without-rebase | agent-native-reviewer | fix round 3 |
| step 1 `--merges -1` picks a merge that is not a sync merge | non-sync-newest | security-sentinel | fix round 3 |
| 2026-09-26 trailer-key learning prescribes the trailer for this case | sweep-incomplete: trailer survivor | pattern-recognition-specialist | fix round 3 |
| 2026-09-18 item 28 and security-issues 2026-09-28 item 20 record the trailer recovery | sweep-incomplete: trailer survivor | pattern-recognition-specialist | fix round 3 |
| local HEAD not checked against the red run's head; lease follows the fetched ref | head-not-pinned | security-sentinel, agent-native-reviewer | fix round 3 |
| plan AC3 stacked amendments contradict the lead sentence | ac3-stacked | git-history-analyzer, code-quality-analyst, pattern-recognition-specialist | fix round 3 |
| 2026-09-19 pointer over-generalizes the guard's copy detection | pointer-overbroad | git-history-analyzer | fix round 3 |
| plan Files-to-Edit note dated "at review" only; AC5 "same pointer" | stale-wording-own-artifacts | git-history-analyzer | fix round 3 |
| plan Observability line uses the unpinned `<merge>^2 HEAD` | stale-wording-own-artifacts | pattern-recognition-specialist | fix round 3 |
| tasks.md 1.3 has no superseded note | stale-wording-own-artifacts | pattern-recognition-specialist | fix round 3 |

Wontfix: `2026-09-27-a-log-line-is-evidence-about-the-step-that-printed-it.md` item 5 records a past linear rebuild and prescribes nothing. Deferred: the guard's own error text names the label and trailer with no sync-merge caveat; that is a code change, recorded on #8348.
