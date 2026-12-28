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

- B-1/B-2: `class=several readers round=1 class-fix=landed run-time-binding=no: GitHub evaluates the expressions, no local tool parses a workflow into its secrets`
- TD-1, TD-2, TD-3: `class=stand-in reader round=1 class-fix=landed run-time-binding=yes: the script itself refuses a backend that is not local, and prints the value it read`
- CQ-1: `class=sibling shapes round=1 class-fix=landed run-time-binding=yes: Terraform fails the plan when an unlisted file is missing; the suite compares the list with the code`

Declined, with reason: removing `continue-on-error` and "Fail job" (ADR-170 owns them), redundant pins (S3), `unread_tf_json` (kept as a refusal, now tested), `/usr/bin/bash` in the relays (Linux operator host, pinned text), the rest of S7. DI-5 and the scan gate's ignored semgrep timeout (security S4) predate this PR.
