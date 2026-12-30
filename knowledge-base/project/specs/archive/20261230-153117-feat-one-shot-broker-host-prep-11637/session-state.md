# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-feat-broker-host-prep-core-pattern-memory-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-broker-host-prep-11637-20261230T093824Z

### Errors

None blocking. Not run: the advisory gdpr-gate and a separate spec-flow seat. The script sketch passed 8 stubbed scenarios and has not run on a real Ubuntu host.

### Decisions

- Crash dumps: one script sets kernel.core_pattern to /nonexistent/core, stops and masks apport, and reads the value back; Terraform twins for running hosts, the same baked script for fresh hosts.
- Memory line: container_memory_probe, once per deploy after the canary, in a subshell; it never fails a deploy.
- The merge is the held act: it applies to both web hosts by itself.
- CTO rulings R1 to R12 are in decision-challenges.md.

### Components Invoked

soleur:plan, soleur:deepen-plan, and the CTO, CPO, simplicity, architecture, Terraform, observability and test-design agents.

## Operator Constraints

- constraint: the broker stays off everywhere until I give a typed go for that exact step.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent. Use Ref, not Closes, for 11637, 13946 and 13618.
- constraint: Never touch PR 9051 or its worktrees. PRs 14803 and 14811 stay postponed.
- constraint: 14883 and 14893 belong to other sessions.
- constraint: Ask me before the apply on the web hosts.
- ci-is-the-gate: Rely on CI for heavy tests.

## Environment reads for the fr_s2_probe removal

Read with `gh api -i repos/jikig-ai/soleur/environments/<name>` just before the commit that removes the four lines (plan Phase 4).

- 2026-12-30T10:46:25Z `environments/fr-s2-probe`: `HTTP/2.0 404 Not Found`
- 2026-12-30T10:46:26Z `environments/infra-privileged`: `HTTP/2.0 200 OK`
