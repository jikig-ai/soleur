---
title: The review's own fix commits introduced new defects, and the lane I killed still named the real red
date: 2026-12-09
category: workflow-issues
module: review, postmerge, ratchet-lane
tags: [review, fix-round, postmerge, ratchet-lane, subagents]
pr: 13813
---

# Learning: fix commits are new code, and a killed check can still leave a useful log

## Problem

PR #13813 implements eight retrospective proposals. Two things went wrong.

The design pass found a P1. Postmerge Phase 5.85 ran plan-authored lines through `bash -c`, and it set no `HEADLESS_MODE`. So a step written in the plan, `proposal-queue.sh decide --decision approve`, recorded an operator approval with no typed go. The main panel then found about 17 more P2s on the fixed tree. The fix round found two P2s that the fix commits themselves had introduced:

- **FR-1:** a new comment strip ran after continuation lines were joined. A `\` at the end of a comment therefore swallowed the next line, and a `terraform apply` step disappeared from the report.
- **FR-2:** I rewrote a hint to follow a CTO ruling. The new text said heredoc bodies are scanned, which is true of the `-f` arm but false of the `ps` arm I put it in.

Separately, I wrapped the repo-wide ratchet lane in an outer `timeout`, and that timeout killed it twice. The lane printed `verdict=ABORT reason=unguarded-exit`, which says nothing about whether the checks passed. But its per-member retained logs (`.git/ratchet-lane/<ts>-<member>.log`) already held a real RED. `fixture-relative-assert` had flagged 4 new relative write sites in the new suite. The suites I had picked by which files they reference could never have found that.

## Solution

- **Phase 5.85 runs plan steps as argument lists.** `plan-agent-steps.sh --run` word-splits each line with no glob expansion and execs it with `HEADLESS_MODE=true` and stdin from `/dev/null`. Each marked script has an allowed-subcommand list (proposal-queue.sh allows only `list`, `show` and `apply`). `apply` must name the main queue and this PR's number. A census of `# postmerge-safe` markers, using the classifier's own header check, is pinned to a fixed list. With no `bash -c` left in SKILL.md, the skill-security-scan verdict went from HIGH-RISK to LOW-RISK.
- **The pkill guard is back to main's checking logic.** The O(L²) lexer was removed (a 60 KB line took 40 s, and a timed-out hook fails open). Only the hint text changed.
- **The two fix-round P2s were fixed** with rows that go red when the fix is reverted.
- **The four relative-path sites got `assert_fixture_dir` guards.** I fixed the code rather than regenerating the baseline.

## Key Insight

Treat a review fix commit as new code and review it on its own. A fix written from a ruling's wording inherits that wording's premises, so check each sentence against the code path it lands in. The same goes for checks you stop early. An aborted ratchet lane is not a verdict, but it is not empty either: read each member's retained log before rerunning. Earlier learnings on fix commits reopening defects: `2026-12-02-the-fix-commits-reintroduced-the-classes-they-closed-and-the-rollback-op-only-re-armed-the-defect.md` and `2026-12-06-two-fixes-reopened-the-defects-they-were-written-to-close.md`.

## Session Errors

1. **The pkill guard denied 3 planning commands containing the `-f` spelling.** Recovery: reworded them. **Prevention:** the deny now names the bracket form and Write tool plus `--body-file` (this PR).
2. **The deepen gate rejected a prose `expected_output`.** Recovery: rewrote it as the single bracket word. **Prevention:** already gate-enforced; one-off.
3. **The rulings gate rejected rows D3a and D4b over their wording.** Recovery: the CTO agent ruled both. **Prevention:** already gate-enforced.
4. **A commit mixing an env change with `git add` was blocked.** Recovery: split into separate calls. **Prevention:** already hook-enforced.
5. **The ratchet fixture went red, and T93 timing rows failed under host load.** Recovery: commit 531ae92669 guarded three fixture directories and rooted one `git mv`, and b9aec2bdf0 added four guard calls on the two directories left, `WORK` and `AR` (item 14), and T93 was recorded as a load artifact. **Prevention:** see item 14.
6. **The operator refused the full local battery.** Recovery: CI became the test gate, recorded in session-state. **Prevention:** none needed; this was an operator decision.
7. **CI lint-bot-statuses went red** on plan prose describing a refused `terraform apply`. Recovery: wrapped that prose in `lint-infra-ignore` regions. **Prevention:** run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` before the first push of a plan that quotes refused infra commands.
8. **CI skill-security-scan went red** (`shell-spawn-c-flag`) on the `bash -c` in SKILL.md. Recovery: R-585 replaced it with an argument-list run. **Prevention:** run `SKILL_SECURITY_SCAN_OFFLINE=1 bash plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh < <SKILL.md>` on every edited SKILL.md before pushing.
9. **The job-log fetch needed `--allow-escape-sequences`, and `gh run view --log-failed` refuses on an in-progress run.** Recovery: used `gh api .../jobs/<id>/logs` and stripped the ANSI codes. **Prevention:** one-off tooling quirk.
10. **The P1: plan text reached execution with no headless guard.** Recovery: R-585. **Prevention:** when an agent executes text from a reviewed artifact, give it the same headless flag and subcommand allowlist that agent-initiated actions get. The plan review asked "is this safe to run?" when it should have asked "what can this text make an agent do?"
11. **The pkill lexer was O(L²) on a hook that runs before every Bash call.** Recovery: R-S2 reverted it. **Prevention:** a PreToolUse hook change needs a long-input timing row before review. The performance seat's 24 KB and 60 KB probes are the template.
12. **The review's own fix commits introduced FR-1 and FR-2.** Recovery: a fix-round seat over `4aa7448..bd60289`, then fix commit bd040e4. **Prevention:** already covered by review's "a fix commit is the least-audited surface" rule. Always run the fix round, and for any hint or claim text a fix writes, run the input that would prove it false (for FR-2, a heredoc through the `ps` arm).
13. **A fix agent stalled midway through a whole-file Write of a 370-line script** (600 s watchdog). Recovery: resumed it with SendMessage and told it to use targeted Edits. **Prevention:** the fix-agent brief text now says to change an existing file with Edit, never Write, and to create a large new file in parts (risk-tier-and-fix-rounds.md).
14. **The ratchet lane aborted twice** because my outer timeouts (580 s, 1700 s) killed it under host load. Recovery: the retained per-member logs named the RED member, I fixed the code (b9aec2bdf0), and the next full lane run passed that member. **Prevention:** do not wrap `pre-push-ratchet-lane.sh` in a shorter outer timeout. On `verdict=ABORT`, grep the run's `member=… verdict=RED` lines and read each `retained-log=` before deciding anything.
15. **fixture-dir-operand-assert went red locally** because `$HOME/.git` exists on this host. Recovery: recorded it as host-specific and left the verdict to CI. **Prevention:** before reading a local RED from a "non-repository resolves as repository" row as a regression, check for a stray `.git` in `$HOME`.
16. **The `/tmp` tmpfs quota ran out** and broke seat sandboxes and suite runs. Recovery: ran with `TMPDIR=/var/tmp`. **Prevention:** export `TMPDIR=/var/tmp` for suite runs on this host, and tell seats to do the same.
17. **A commit was blocked with "staging could not be simulated (copy-failed)".** Recovery: `git add` as one call and the commit as a second, as the deny said. **Prevention:** already hook-guided. The cause was the tmpfs quota (item 16).
18. **`review-scan-gate.sh` was given its paths on stdin** and reported `skip files=0`. Recovery: passed the paths as arguments. **Prevention:** filed on #13818. The gate should refuse an empty argument list when stdin is not a terminal.
19. **My main-panel brief was made by `sed` from the design-pass brief and lost the finding-heading clause (AN-3).** Recovery: none needed this round, because seats used headings anyway. **Prevention:** #13818 tracks a script that emits the reply contract verbatim instead of hand copies.
20. **A second ratchet-lane RED, `test-affected-kb-consumers` rows 2 and b1, surfaced after the guard fix.** The new `plan-agent-steps.test.sh` assigned `knowledge-base/project/plans` to a variable with no fixture word on that line, so the oracle read it as a real read, though every use points into the suite's temp repository. Recovery: first a baseline row (9d8c25ea98); review then replaced it by renaming the variable `FIXTURE_PLANS` (a fixture word on the line, which the oracle's `FIXTURE` pattern skips) and dropping the row. A rerun at 17:43 lost its temp directory mid-run (an environment fault); the final lane run, on the tree with the baseline row, printed `member=test-affected-kb-consumers … verdict=PASS seconds=530`, and its one RED was item 15; after the rename the member suite, run directly, passed 32/32. **Prevention:** a lane run that aborted may not have reached every member (this one is last in lane order; only non-PASS logs are kept, so that is inferred, not recorded). After fixing a RED found in an aborted run, rerun the whole lane before calling it green.

## Tags

category: workflow-issues
module: review
