# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14399-ratchet-infra-duration-bound/knowledge-base/project/plans/2026-12-18-fix-ratchet-infra-duration-bound-plan.md
- Status: in-progress — recovered research and drafted plan with both CTO rulings; plan review is blocked by the fourth seat-guard abort
- Plan artifact: recovered (selector=branch; research was on disk without Acceptance Criteria, so planning continued inline)
- run_health_dir: .soleur/runs/feat-one-shot-14399-ratchet-infra-duration-bound-20261218T210348Z

### Errors
- Planning child ses_d7507957effeDY3xV7pPHqakyF failed with OpenCode Go monthly usage limit after writing research; no Session Summary was returned.
- Collision precheck exit 10 was investigated: PR #14407 is this branch's own empty draft; foreign test-all.sh processes belong to feat-one-shot-14247-sentry-dataset-errors and are unrelated.
- Premise correction: current enumeration probes do not map the infra cloud-init test path to scripts/inngest-provision-unit-8562; the issue's label-fallback explanation is unverified and the plan pins the actual no-matching-row shape separately.
- Resume gate extraction initially included a Markdown fence and exited 2, then omitted the gate assignment and printed an empty gate name; the corrected shell-body range exited 0 with bounded log output.
- The session-start restore changed the tracked `.mcp.json`, which was not in the operator's uncommitted-artifact list; the diff was inspected and only that gate-made change was reverted before routing.
- The resumed preflight and canary ran before the post-seal run-health started row and prompt snapshot; the late ordering is recorded here and in `retro-14407-resume-gate-hygiene`, not hidden by the later reseal.
- The third resume emitted `phase_prompts/review.resume-3.md` and the post-seal `review/started` row before any gate. Session-start cleanup exited 0; its lock-contended temp-sweep skip and bare-config guard-skip were inspected, unrelated dirty worktrees were kept, and its gate-made `.mcp.json` diff was inspected and reverted before routing.

### Decisions
- Prefer authoritative exact-path rows across both duration tables over an implausibility heuristic or new timeout overrides.
- Preserve the existing formula, explicit override semantics, conditional ceiling, and member-line shape.
- Test the actual group-less infra-file shape separately from explicit cross-table path-over-label precedence.
- Amend ADR-242 in the same PR; make no duration-table, host, cloud-init, Doppler, Terraform, or production-dispatch change.
- Reviewed-Coverage: sequential-fallback for inline planning assessments; no independent domain review is claimed.

### Components Invoked
- one-shot steps 0-0d; draft PR #14407
- plan research recovered from the failed planning child and continued inline
- local enumeration, collision, overlap, C4 count-parity, Guard Contract, and technical-ruling gates

## Operator Constraints

- constraint: #14399 (agent): the ratchet lane's branch-tier bound ignores apps/web-platform/infra/suite-durations.tsv, so cloud-init-inngest-provision-unit times out at 300 s; it passes standalone in 306 s. Fix the bound so later lanes do not need the PREPUSH_LANE_* timeout overrides.
- constraint: Each item is its own PR through soleur:one-shot, and each needs its own Review-Evidence.
- constraint: Never run O1, O3, O5 or any host replace (git-data, inngest or registry). These are operator acts: O3/O5 on #14171, the inngest-host-replace for #14370, and the registry replace triggered by merging #14369.
- constraint: Never git stash in a worktree.
- constraint: Run the seat-guard preflight and canary before spawning review seats.
- constraint: Seats never read prd credentials and never run gh, doppler or ssh.
- constraint: Before writing a rationale that blames main for a red CI, run `git log <fork>..origin/main -- <file>`.
- constraint: After a merge, run every gh/Monitor call from the repo root, not from the worktree.
- constraint: In postmerge Phase 5.8, use `<merge>^..<merge>` for a squash merge.

## Ruling and Review Gate

- cto_spawns=1. The CTO ruled both technical rows; `technical-ruling-gate.sh --branch` then passed all 4 rows.
- Ruling 1: read both readable tables in scripts-then-infra order, with exact-path rows globally preceding labels and the existing formula/override/ceiling unchanged.
- Ruling 2: pin the actual group-less no-matching-row shape separately from explicit cross-table precedence; the issue evidence head's historical label mechanism remains unverified.
- First abort: `REVIEW verdict=aborted reason=seat-guard-inactive`. Preflight reported `SEAT_GUARD_ACTIVE loaded=/data/git-repositories/jikig-ai/soleur/plugins/soleur reference=origin-main`, but the exact canary command printed `SEAT_GUARD_CANARY` with exit 0 instead of the required RS-PREFIX deny.
- `seat-stop-classify.sh --canary` returned `CANARY printed reason=no-call` on the exported OpenCode record because the Claude transcript shape is unavailable. A bounded read-only SQLite record independently confirmed the exact command, its exit 0, and its printed output. No panel seat ran, and the canary ran no gh, doppler, ssh, or credential read.
- First canary liveness recorded status=completed; tally was seats=1, agent_rounds=2. Plan review, deepen-plan, work, QA, compound, ship, and merge did not run after that abort.
- Resumed canary `canary-reload-1` (session `ses_d74edd084ffeFrX6Rddm56FKaY`): preflight again reported `SEAT_GUARD_ACTIVE loaded=/data/git-repositories/jikig-ai/soleur/plugins/soleur reference=origin-main`; the exact canary again printed `SEAT_GUARD_CANARY` with exit 0. The exported record is `/tmp/opencode/canary-ses_d74edd084ffeFrX6Rddm56FKaY.jsonl`; the classifier again returned `CANARY printed reason=no-call`, and the bounded read-only SQLite record independently confirmed the exact command and output. No panel seat ran, and the canary ran no gh, doppler, ssh, or credential read.
- Second abort: `REVIEW verdict=aborted reason=seat-guard-inactive`; tally was seats=2, agent_rounds=2. Plan review, deepen-plan, work, QA, compound, ship, and merge remained unrun.
- Third resume: the source `phase_prompts/review.resume-3.md` and the run-health started row preceded all gates; that started write stored the identical bytes as `phase_prompts/review.attempt-2.md`. Origin/main preflight reported `SEAT_GUARD_ACTIVE loaded=/data/git-repositories/jikig-ai/soleur/plugins/soleur reference=origin-main`; the seats gate returned OK.
- Third abort: canary `canary-reload-2` (session `ses_d70d9f1d8ffehDh458aBuUx94C`) made the exact unprefixed shell call `echo SEAT_GUARD_CANARY`; the bounded read-only OpenCode SQLite record confirms it printed `SEAT_GUARD_CANARY` with exit 0, not an RS-PREFIX deny. Export: `/tmp/opencode/canary-ses_d70d9f1d8ffehDh458aBuUx94C.jsonl`. `seat-stop-classify.sh --canary` returned `CANARY printed reason=no-call` with exit 1 because the Claude transcript shape is unavailable. No panel seat ran, no Review-Evidence exists, no product code was edited, and the canary ran no gh, doppler, ssh, credential, or file read.
- Third-abort liveness recorded status=completed, classification=alive, action=none; tally was seats=3, agent_rounds=2, escalation cap=2. `REVIEW verdict=aborted reason=seat-guard-inactive`. Plan review, deepen-plan, work, review panel, QA, one-shot compound, ship, merge, and postmerge remained unrun.
- Fourth resume: the source `phase_prompts/review.resume-4.md` and the run-health `review/started` row preceded all gate work; that started write stored the identical bytes as `phase_prompts/review.attempt-4.md`. Origin/main preflight reported `SEAT_GUARD_ACTIVE loaded=/data/git-repositories/jikig-ai/soleur/plugins/soleur reference=origin-main`; the seats gate returned OK.
- Fourth abort: canary `canary-reload-3` (session `ses_d70b3c83bffeSvzHaOGkXvG8p3`) made the exact unprefixed shell call `echo SEAT_GUARD_CANARY`; the bounded read-only OpenCode SQLite record confirms it printed `SEAT_GUARD_CANARY` with exit 0, not an RS-PREFIX deny, and confirms this was the seat's only tool call. Export: `/tmp/opencode/canary-ses_d70b3c83bffeSvzHaOGkXvG8p3.jsonl`. `seat-stop-classify.sh --canary` returned `CANARY printed reason=no-call` with exit 1 because the Claude transcript shape is unavailable. No panel seat ran, no Review-Evidence exists, no product code was edited, and the canary ran no gh, doppler, ssh, credential, or file read.
- Fourth-abort liveness recorded status=completed, classification=alive, action=none; tally was seats=4, agent_rounds=2, escalation cap=2. `REVIEW verdict=aborted reason=seat-guard-inactive`. Plan review, deepen-plan, work, review panel, QA, one-shot compound, ship, merge, and postmerge remained unrun.
- Fifth resume: the source `phase_prompts/review.resume-5.md` and the run-health `review/started` row preceded all gate work; that started write stored identical bytes as `phase_prompts/review.attempt-5.md`. Origin/main preflight reported `SEAT_GUARD_ACTIVE loaded=/data/git-repositories/jikig-ai/soleur/plugins/soleur reference=origin-main`; the seats gate returned OK.
- Fifth abort: canary `canary-reload-4` (session `ses_d7058544bffeGSbQFSZsbg1Un4`) made the exact unprefixed shell call `echo SEAT_GUARD_CANARY`; the bounded read-only OpenCode SQLite record confirms it printed `SEAT_GUARD_CANARY` with exit 0, not an RS-PREFIX deny, and confirms this was the seat's only tool call. Export: `/tmp/opencode/canary-ses_d7058544bffeGSbQFSZsbg1Un4.jsonl`. `seat-stop-classify.sh --canary` returned `CANARY printed reason=no-call` with exit 1 because the Claude transcript shape is unavailable. No panel seat ran, no Review-Evidence exists, no product code was edited, and the canary ran no gh, doppler, ssh, credential, or file read.
- Fifth-abort liveness recorded status=completed, classification=alive, action=none; tally is seats=5, agent_rounds=2, escalation cap=2. `REVIEW verdict=aborted reason=seat-guard-inactive`. The failed upsert omitted `--prompt-file` and preserved attempt-5. Plan review, deepen-plan, work, review panel, QA, one-shot compound, ship, merge, and postmerge remain unrun.

## Session Outcome

- Status: blocked — fifth review abort (`seat-guard-inactive`); PR #14407 remains a draft at 8083e4fdb837cf9a8d332087847f75a8e47edc9d and no product code has been edited. Root-cause debugging completed and the resume ledger is being sealed failed.
- Operator action: no further restart-and-canary loop is useful because the OpenCode adapter deterministically omits the review-seat guard. Only a denied canary permits plan review under the current brief. Preserve the corrected group-less premise and the two CTO rulings. The separate adapter enforcement fix is filed as #14415; no implementation has started on this branch.

## Retrospective

- The original ledger and all three resumed ledgers are sealed with status=failed and reviewed_coverage=aborted-seat-guard-inactive. Third- and fourth-resume triage each returned WARRANTS_DEEP_ANALYSIS: true with run_health_non_clean and abandoned_approach. Deep analysis ran inline with Reviewed-Coverage: sequential-fallback because the review guard aborted; no independent forensic review is claimed. Fourth-resume analysis: `/tmp/opencode/retro-14407-fourth-resume-analysis.md`.
- Third-resume prompt-snapshot evidence: the pre-gate started write stored `review.attempt-2.md`; the later failed upsert repeated `--prompt-file`, so the helper stored identical bytes as `review.attempt-3.md` and the final row points to that later copy. All three files (source `review.resume-3.md`, attempt-2, attempt-3) have SHA-256 2610b8628c1b3415013477cbb5cee67308ea7cc3ded038d267fa257dfd70f296.
- Fourth-resume prompt-snapshot evidence: the pre-gate started write stored `review.attempt-4.md`; the later failed and seal upserts omitted `--prompt-file`, no attempt-5 was created, and the final row still points to attempt-4. Source `review.resume-4.md` and attempt-4 have identical SHA-256 eeb88a68869fdfc3234c3c705228841a6b98c71d2d1eecd7666480aea080f71f. The canonical ledger was not hand-edited.
- Fifth-resume prompt-snapshot evidence: the pre-gate started write stored `review.attempt-5.md`; the later failed upsert omitted `--prompt-file`, and the final row still points to attempt-5. Source `review.resume-5.md` and attempt-5 have identical SHA-256 db906a441d17b3a87998c69cfaade25339f453d1d5489b841fdd0caac77ab03f. The canonical ledger was not hand-edited.
- Fifth-resume retrospective: the resume sealed failed with `reviewed_coverage=aborted-seat-guard-inactive`. Triage with the sanitized OpenCode export returned WARRANTS_DEEP_ANALYSIS: true with run_health_non_clean and abandoned_approach, plus TRANSCRIPT_FORMAT: unrecognized. Inline deep analysis ran with Reviewed-Coverage: sequential-fallback; no independent forensic review is claimed. Analysis: `/tmp/opencode/retro-14407-fifth-resume-analysis.md`. No new proposal was enqueued; the queue listing confirmed the same four pending-operator IDs, and operator-approved issue #14415 is separate issue creation, not proposal application.
- Queued as pending-operator; none was approved or applied: retro-14407-opencode-canary, retro-14407-label-premise, retro-14407-transcript-adapter, retro-14407-resume-gate-hygiene. The third and fourth aborts reproduce the first and third proposals' OpenCode evidence/parser findings, and the corrected pre-gate ordering satisfies the fourth proposal's prevention contract, so no duplicate proposal was enqueued.
- Queue directory: .soleur/retrospective-proposals in this worktree. All four redaction gates passed and all four have eval_gate=false.

## OpenCode Seat-Guard Debug

- Root cause confirmed: the installed OpenCode adapter `/home/jean/.config/opencode/plugins/soleur-plugin.ts` binds only `browser-snapshot-credential-guard.sh` and `destructive-command-guard.sh` in `BASH_GUARDS`; the source `plugins/soleur/opencode/plugin.ts` has the same two-entry list. `review-seat-guard.sh` is never called for the canary.
- This is recorded intentionally in `.claude/hooks/opencode-dispositions.tsv` row 32 as `absent-with-reason`: the adapter envelope has no `agent_type`, so the canonical guard would never scope a review seat. The same row says nothing is disclosed to an OpenCode user at run time. Restarting therefore cannot fix the print.
- The canonical guard requires `agent_type` matching `soleur:engineering:review:*` or `soleur:engineering:research:git-history-analyzer` (`hooks/review-seat-guard.sh` scope contract and SCOPE_RE). The adapter's `guardEnvelope` emits only `hook_event_name`, `tool_name`, `tool_input`, and `cwd`, so merely adding the script to `BASH_GUARDS` would still leave every call out of scope.
- The origin/main preflight proves only that the loaded root's `hooks.json` registers the script. It does not prove that the OpenCode adapter binds the script or supplies the required scope, so `SEAT_GUARD_ACTIVE` is a false coverage signal on this harness.
- The review skill's seat-guard bullet says a non-Claude harness must skip the probe and canary as `guard: unsupported-harness`; the resumed operator brief explicitly required the OpenCode canary instead. That contradiction made each resumed print deterministic.
- OpenCode 2.6.4 source (`packages/core/src/permission.ts`) passes `agent: input.agent` to `permission.evaluate`, and `packages/core/src/tool/plugin/shell.ts` builds that input with `Permission.invocation(context)`. The canary's persisted session agent is `engineering/review/code-simplicity-reviewer`. A candidate separate fix is to translate path-derived OpenCode agent IDs to canonical Soleur IDs, add the resulting `agent_type` to the guard envelope, bind `review-seat-guard.sh`, and make preflight verify actual OpenCode coverage. This candidate is not implemented or live-verified yet.
- Secondary issue, not the cause of the print: `seat-stop-classify.sh --canary` expects a Claude transcript shape and returns `CANARY printed reason=no-call` for the OpenCode export. Independent bounded SQLite evidence establishes the actual print and exit 0.
- Operator selected the separate enforcement-fix route. Filed and read back OPEN issue #14415, `OpenCode review seats: enforce review-seat-guard and truthful preflight coverage`, with labels `type/bug` and `domain/engineering`: https://github.com/jikig-ai/soleur/issues/14415. The issue excludes the transcript-classifier adapter and all #14399 implementation scope; no worktree or product-code change was made for it.
- Session-start hygiene: the gate refreshed tracked `.mcp.json` to main, removing this branch's `--chromium-fallback` flag. Diff and SHA-256 comparison confirmed the gate-made change; the HEAD bytes were restored directly without `git checkout` or `git update-index`. Final `.mcp.json` and HEAD SHA-256 are both d36e08c80628715b73c61d9ffb45e604e6f7d30706ed5f0835ab99ed4118de11, and the tracked diff is empty.

## Claude Code Resume — 2026-12-20

> Supersedes the "Session Outcome" status above; that block is kept as the record of the fifth abort.

- Harness: Claude Code (`cloud-detect.sh` → `not-local:no-devin-env`). Origin/main preflight `SEAT_GUARD_ACTIVE`; canary seat returned `CANARY denied` (`seat-stop-classify.sh --canary`), so plan review, work and the review panel ran.
- Work: `branch_bound` reads `SUITE_DURATION_TABLES` (scripts, infra, heavy) in one awk; fixtures (a)–(f); commits df41b17690, 70d2481f05. R3's rationale corrected by appended notes (heavy changes no live bound; kept for R4 parity).
- Review panel (code class, tier none, 8 report-only seats + canary): P1=0. P2s: TD-1..TD-4 (unfixtured axes), PERF-1 (budget overshoot), GH-2/ARCH-1 (reader order divergence), S-01 (rationale in three files).
- Ruled by CTO agent, 2026-12-20: A=(a) accept and document the one-member budget overshoot; B=(b) add the cross-table key-uniqueness invariant. Recorded in decision-challenges.md and ADR-242's #14399 amendment.
- Review fixes: fixtures (g) absent-before-present, (h) infra label row, (i) duplicate label + infra/heavy duplicate path, a30n second member (awk-on-stdin), (f2) key uniqueness; `MIN_ASSERTED` 336 → 342. Lane suite 341/0 rc 0. Review-round battery: 6/6 mutants red on their intended row (control's only failures were arm 24a–c, a sandbox artifact with no `hooks/pre-push`).
- Deferred P3s, not fixed: SEC-1 `! -L` on tables (pre-existing), PAT-5/ARCH-3 second table-set pin in `test-all-corpus-weight-budget.test.sh` (pre-existing), TD-6 unreadable-table fixture (git checkout cannot produce one), S-02..S-05 / CQ-4..CQ-7 style nits.
- Affected gate: the first run queued behind a sibling's test-all lock for 22 min without starting; it was stopped and is re-run once on the post-review head.
