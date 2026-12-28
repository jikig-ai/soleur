# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-28-security-stateless-pr-plan-tier-b-relays-plan.md
- Status: complete
- Draft PR: #14866
- cto_spawns: 0 since planning (rulings F1 to F6, P1 to P3 and R1 to R4 were made inside the planning run)

run_health_dir: .soleur/runs/feat-one-shot-14331-inngest-tokens-out-of-state-20261228T121202Z

### Errors

- The cold plan was measured with a local stub, not against the real Hetzner catalogue. The draft PR's own CI run measures it.
- 0/0/0 on the apply that the merge starts is expected, not verified.

### Decisions

- Keyward: the preflight reads no remote state (CTO ruling F1). This replaces "reads the Tier-B pair".
- The plan job compares PR base and head without state and posts names only. `infra/rundevoo-run` leaves the matrix by exact name.
- Both relays read state with the Tier-B pair from a clean shell. The write relay moves to `apps/web-platform/infra/scripts/`.
- One PR, although the scope check suggests a split: the design ruling fixes PR A as one slice.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:product:cpo, four review agents, functional-discovery

## Operator Constraints

- constraint: No relay stage, host replace, op resume, op rollback or workflow dispatch without the operator typed go naming the exact command.
- constraint: A merge that moves, rotates or destroys a credential or state needs the operator typed go.
- constraint: Do not run cleanup-merged across other sessions worktrees and leave those worktrees alone.
- constraint: Do not add the infra-credentials loader to any apply workflow on.push.paths.
- constraint: Never re-run an old apply run.
- constraint: Always export PU-TIERB 0 for local test runs.
- constraint: PRs use Ref, never Closes, for 14331, 12158, 9927 and 10390.
- constraint: Split slow commands into independent parts run at the same time, keep every check, and do not overload the machine.

## Review Phase

Panel of 14 seats on `45ca96e95b`, all returned: 0 P1. Rulings V1 to V9 are in `decision-challenges.md`. The table holds the P2 findings; P3s are in the seat reports.

| canonical defect key | reporting seats | planned fix commit |
|---|---|---|
| false header sentence for hosts that only a dispatch applies (UI-1) | user-impact-reviewer | fix round 1 |
| quiet headline for code the projection cannot see (C-1, ARCH-1) | structural-enumeration, architecture-strategist | fix round 1 |
| files read from outside the root are neither compared nor named (CQ-1) | code-quality-analyst | fix round 1 |
| one relay verdict for several causes, no runbook branch (AN-1, UI-2, DI-4, PAT-6) | agent-native-reviewer, user-impact-reviewer, data-integrity-guardian, pattern-recognition-specialist | fix round 1 |
| texts that a cold plan makes false (PAT-1 to PAT-4, ARCH-4) | pattern-recognition-specialist, architecture-strategist | fix round 1 |
| the credential guard matches three literal strings (B-1, B-2) | structural-enumeration | fix round 1 |
| a head that does not plan names no next step (AN-2) | agent-native-reviewer | fix round 1 |
| weak or missing rows in the comparison suite (TD-1 to TD-8) | test-design-reviewer, data-integrity-guardian | fix round 1 |
| missing `actions: read` for an import (GH-1) | git-history-analyzer | refuted: every import block is stripped, and the PR's own run passed |

Class ledger (the suites declare accidental drift as their threat model):

- B-1/B-2: `class=several readers round=3 class-fix=landed (round 1 matched secret names; round 2 refuses every expression that is not on a closed list; round 3 pins the step that holds the token, so an edit of its run block or its env is red (not of continue-on-error, which opens no way to the token); what an earlier step writes to GITHUB_ENV or GITHUB_PATH is a stated residual) run-time-binding=no: GitHub evaluates the expressions, no local tool parses a workflow into its secrets`
- TD-1, TD-2, TD-3: `class=stand-in reader round=1 class-fix=landed run-time-binding=yes: the script itself refuses a backend that is not local, and prints the value it read`
- CQ-1: `class=sibling shapes round=1 class-fix=landed run-time-binding=partly: Terraform fails the plan when a file() target is missing, but fileexists() only answers false; the census in the suite covers that, and reports every ../ that it cannot resolve; it does not see an absolute path or a read made by a script inside the root`

Fix round 1 was reviewed by 11 report-only seats (the scan seat also covers shellcheck) on `45ca96e95b..87ea01ef8b`: 0 P1, 2 P2, the rest P3.

| canonical defect key | reporting seats | planned fix commit |
|---|---|---|
| the credential guard misses a second secret and `format()` in one expression (S1, R2-ARCH-1, SEC-1, TDR-1) | structural-enumeration, architecture-strategist, security-sentinel, test-design-reviewer | fix round 2 |
| `output_unreadable` sends a recovery to an unrelated red apply first (UI-5, AN-10) | user-impact-reviewer, agent-native-reviewer | fix round 2 |

Declined in round 2, with reason: a changed-hosts sentence beside a non-empty count (UI-6: the header and the file list say it), a drift reading that can be up to 12 hours old (UI-3: accepted in AC 14; the PR body gives the age of the run), `[ack-destroy]` releases every pending delete (UI-4: pre-existing, in the PR body), a nested `to` key in an import (CQ2-5: a wrong name in a list, nothing hidden), the suite weights (TDR-4, PERF-5: the generator owns the tables and measures them on its next run).

Fix round 2 was reviewed by 8 report-only seats on `87ea01ef8b..8f19388bfb`: 0 P1, 1 P2, the rest P3. Rulings W1 to W6 (`decision-challenges.md`) put all of them into
one third commit, which the full panel reads (escalated round).

| canonical defect key | reporting seats | planned fix commit |
|---|---|---|
| code that the credentials step starts holds the token unseen (SEC-3, S5) | security-sentinel, structural-enumeration | fix round 3 |

Declined, with reason: removing `continue-on-error` and "Fail job" (ADR-170 owns them), redundant pins (S3), `unread_tf_json` (kept as a refusal, now tested), `/usr/bin/bash` in the relays (Linux operator host, pinned text), the rest of S7. DI-5 and the scan gate's ignored semgrep timeout (security S4) predate this PR.

Fix round 3 was reviewed by the full panel (14 of 14 report-only seats, escalated round) on `45ca96e95b..65b6251c9c`: 0 P1, 0 P2, all "ready". Ten seats wrote a findings file; git-history, performance, user-impact and semgrep-sast answered in their reply only. Rulings X1 to X5 (`decision-challenges.md`) send its P3s to PR B (list in `tasks.md`) and put one comment-only commit in this PR.

Deferred, with reason: the functions that both relays carry twice (simplicity S4, SIM-2): not merged before O4, because the relays are pinned by their suites until the owner has used them.

The message of `65b6251c9c` says that the relays carry the rule "stop, keep the token, escalate". Only the write relay's runbook section does (AN-14, PAT-11).

Verification pass on `a77e35dd1a` (one seat): ready, 0 P1, 0 P2, 2 P3 about sentences in this file, corrected above. Rulings Y1 to Y3 amend AC 14: the drift run is not clean (#10835), and no pending change is one that this merge applies.
