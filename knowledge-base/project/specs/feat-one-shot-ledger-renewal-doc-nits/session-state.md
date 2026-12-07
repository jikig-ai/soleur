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
- Superseded at review and in cb829f6846 (2026-12-07): a main-added file is a `C` hit only when at least 5% similar to a file the same diff changed; the bullet is now five steps (list the sync merges and keep the newest, attribute each guard pair to a commit, check each merge pair, rebase onto the newest merge's `^2`, then require both `same` and `based`).
- Superseded in e49f24501c (2026-12-07): step 1 keeps the newest SYNC merge (its `^2` on `origin/main`) as a literal SHA and checks HEAD is the red run's head; step 4 records `<pre>` and stops on any non-zero rebase; step 5 compares and resets against `<pre>` and pushes with the lease pinned to it.
- Superseded after the full panel (2026-12-07): a sync merge is one whose `^2` is on `main`'s first-parent line; step 4 rebases with `--no-autostash`; step 5's `based` check is replaced by `git cherry origin/main HEAD` showing no `-` line, because `based` reused the pasted SHA and could not fail; a refused push resets to `<pre>`.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, technical-ruling-gate.sh

## Operator Constraints

- constraint: no prod apply, no workflow dispatch, no credential change; never read secrets; never open doppler.json.
- ci-is-the-gate: owner ruled 2026-12-07 to rely on CI, markdown-only diff, local affected gate memory-contended

## Review Dedup Ledger (fix round 1, 2026-12-07)

dedup: 17 raw → 10 unique (fix range 6398c37eb2..0ed1198a71)

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| third 2026-09 learning still prescribes the label | sweep-incomplete: label advice survivor | pattern-recognition-specialist, code-quality-analyst | cb829f6846 |
| step 5 `based` reuses step 4's merge; newest not re-derivable after rebase | unpinned-newest-merge | agent-native-reviewer, security-sentinel, code-quality-analyst | cb829f6846 |
| step 4 conflict labelled real after step 3 proved main's | conflict-verdict-mislabel | agent-native-reviewer, code-quality-analyst | cb829f6846 |
| no undo / no do-not-push when step 5 fails | missing-undo-on-failed-check | agent-native-reviewer, security-sentinel | cb829f6846 |
| pair matched by name passes a PR-made pair a merge also lists; stale guard base adds main's pairs | pair-attribution-by-name | security-sentinel, code-quality-analyst | cb829f6846 |
| step 3 is-ancestor against a stale origin/main | stale-origin-main | code-quality-analyst | cb829f6846 |
| plan AC2 grep has literal backslashes (0 vs 1) | ac2-unrunnable | git-history-analyzer, code-quality-analyst | cb829f6846 |
| plan AC3 keeps a removed command | ac3-stale | code-quality-analyst | cb829f6846 |
| secret-scanning.md "main's own renames and copies"; plan Files-to-Edit and session-state decisions keep old texts | stale-wording-own-artifacts | pattern-recognition-specialist | cb829f6846 |
| 2026-12-07 sync-by-merge learning presents tree check alone as proof | sweep-incomplete: tree-check survivor | pattern-recognition-specialist | cb829f6846 |

Wontfix: "main's own renames" in `review/references/risk-tier-and-fix-rounds.md` and two learnings is pre-existing and true (renames on main are re-attributed, the subject of #8348); it omits copies but prescribes nothing wrong.

## Review Dedup Ledger (fix round 2, 2026-12-07)

dedup: 16 raw → 11 unique (fix range 0ed1198a71..cb829f6846). A third round was needed, so the full class panel reviews the cumulative fix diff 6398c37eb2..HEAD next.

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| `$newest` lost between Bash calls; empty `^2` then reset drops the merge | newest-not-carried | agent-native-reviewer, git-history-analyzer, code-quality-analyst (P3) | e49f24501c |
| step-5 reset to stale ORIG_HEAD when the rebase never ran (dirty tree) | reset-without-rebase | agent-native-reviewer | e49f24501c |
| step 1 `--merges -1` picks a merge that is not a sync merge | non-sync-newest | security-sentinel | e49f24501c |
| 2026-09-26 trailer-key learning prescribes the trailer for this case | sweep-incomplete: trailer survivor | pattern-recognition-specialist | e49f24501c |
| 2026-09-18 item 28 and security-issues 2026-09-28 item 20 record the trailer recovery | sweep-incomplete: trailer survivor | pattern-recognition-specialist | e49f24501c |
| local HEAD not checked against the red run's head; lease follows the fetched ref | head-not-pinned | security-sentinel, agent-native-reviewer | e49f24501c |
| plan AC3 stacked amendments contradict the lead sentence | ac3-stacked | git-history-analyzer, code-quality-analyst, pattern-recognition-specialist | e49f24501c |
| 2026-09-19 pointer over-generalizes the guard's copy detection | pointer-overbroad | git-history-analyzer | e49f24501c |
| plan Files-to-Edit note dated "at review" only; AC5 "same pointer" | stale-wording-own-artifacts | git-history-analyzer | e49f24501c |
| plan Observability line uses the unpinned `<merge>^2 HEAD` | stale-wording-own-artifacts | pattern-recognition-specialist | e49f24501c |
| tasks.md 1.3 has no superseded note | stale-wording-own-artifacts | pattern-recognition-specialist | e49f24501c |

Wontfix: `2026-09-27-a-log-line-is-evidence-about-the-step-that-printed-it.md` item 5 records a past linear rebuild and prescribes nothing. Deferred: the guard's own error text names the label and trailer with no sync-merge caveat; that is a code change, recorded on #8348.

## Review Dedup Ledger (full panel over 6398c37eb2..e49f24501c, 2026-12-07)

Seats: git-history-analyzer, pattern-recognition-specialist, security-sentinel, code-quality-analyst, agent-native-reviewer. dedup: 17 raw → 13 unique.

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| a merge of a branch `main` also merged prints `on-main` and is taken as newest | sync-filter-too-wide | git-history-analyzer | full-panel fix |
| `based` reuses the pasted SHA, so it cannot catch a wrong step-1 pick | based-circular | code-quality-analyst | full-panel fix |
| reset after autostash discards re-applied edits | autostash-loss | agent-native-reviewer | full-panel fix |
| refused pinned-lease push has no rule | push-refused-no-rule | agent-native-reviewer | full-panel fix |
| "`gh pr checks` returns neither" is false (`--json link`) | false-claim-run-id (pre-existing) | agent-native-reviewer | full-panel fix |
| headSha compared as JSON; `<branch>` undefined | head-check-awkward | code-quality-analyst | full-panel fix |
| step 3 "no `same`" reason overstated | step3-reason | code-quality-analyst | full-panel fix |
| step 4 report has no destination | report-destination | code-quality-analyst | full-panel fix |
| missing pair dismissed even when git skipped rename detection | rename-limit-skip | security-sentinel | full-panel fix |
| 2026-12-07 learning pointer: rebase target and `based` claim | stale-wording-own-artifacts | code-quality-analyst, git-history-analyzer | full-panel fix |
| amendment notes labelled "fix round 2" for e49f24501c | round-labels | git-history-analyzer | full-panel fix (notes now cite commit SHAs) |
| round-1 summary says five steps, lists four | stale-wording-own-artifacts | git-history-analyzer | full-panel fix |
| three 2026-10-11/2026-12-06 learnings record "rebase onto origin/main" | rebase-record-survivor (pre-existing) | pattern-recognition-specialist, security-sentinel | wontfix |

Wontfix: the 2026-10-11 and 2026-12-06 learnings record a rebase onto `origin/main`; they prescribe no override, their prevention agrees with the bullet, and the guard rescans every rebased commit (same reasoning as the 2026-09-27 item 5 wontfix).

## Verification pass (2026-12-07, HEAD b295f1317e)

- Verifier seat (code-quality-analyst): VERIFIED, no P1/P2; all 12 full-panel rows closed. Three P3s deferred to #13673 (a fix after the verification pass would escalate to another full panel).
- `gh pr checks 13657 --required`: 13 pass, 1 fail = `test`, the draft-light red by design (5 `SKIPPED — the leg did not run` lines + `draft: full battery owed at ready`), not a diagnosis target.
- Lead's affected gate (`scripts/test-all.sh --affected`): NOT RUN TO COMPLETION — killed by Claude Code's low-memory reaper during `scripts/lint-orphan-test-suites`; not restarted (owner asked to restart only on request). Owed before the fix-round trailer.
- Next: affected gate → `emit-review-trailer.sh --fix-round --since 6398c37eb2` → Review-Evidence comment → `## Review Phase Complete` → qa → compound → ship → postmerge.

## Affected gate replaced by CI (2026-12-07)

- `scripts/test-all.sh --affected` re-run stopped by the owner's call ("rely on CI instead"): memory contended (3 sibling runs, ~5 GB available). Partial log: 1699 passing lines, no failure except the expected self-test negative controls. The diff is markdown only; CI's full battery at ready is the test evidence.
