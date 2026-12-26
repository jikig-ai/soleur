# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-26-feat-credential-broker-pr3e-read-surface-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-11637-pr3e-broker-read-surface-20261226T140741Z
- Plan artifact: complete (selector=branch)

### Errors
None blocking. Skipped on purpose: registry search (would send a security design outside), the full deepen-plan roster, a separate advisor consult.

### Decisions
- A third verdict, forward, sends a read with every credential removed; the token attaches only where the hook wrote the session stand-in. Path rules are the second control.
- Git LFS downloads are new, not preserved: a small image script, git-lfs off PATH.
- Refused sessions with web access on and an installation keep the network of today, without a token.
- The log scrubber reads the real injector line shape; no new field.
- One PR. Merge order: #14744, #14436, merge main, green live run, full review, CLO attestation, merge.

### Components Invoked
soleur:plan, soleur:deepen-plan, CTO, CLO and CPO rulings (several rounds each), plan reviewers.

## Operator Constraints

- constraint: Dependency: another session is moving iron-proxy off v0.56.0 (#14436). Start with rulings, plan, classifier work and legal text. Prove the path rules on the new version, and do not merge before that update is on main.
- constraint: Technical forks go to the CTO and legal ones to the CLO, not to me. The broker flag stays off everywhere. Ask me before any production write other than the merge itself. Use Ref, not Closes, for #11637, #13946 and #13618.
- constraint: CI is the gate for the full battery only; the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run. The host has 16 cores and is shared with other sessions.
- ci-is-the-gate: CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run
- operator message, 2026-12-26: "shall we rely on CI given the machine is contended?" Answered yes: CI runs the broad suites, the full type check and the neighbour suites (a draft skips `test-webplat`, so `ci.yml` is dispatched on the branch). Local: red/green runs on edited files, mutation checks, the pre-ready checks and the ratchet lane.

## Run Ledger

run_health_dir: .soleur/runs/feat-one-shot-11637-pr3e-broker-read-surface-20261226T140741Z

## Merge of PR #14747 (issue #13872), as its session announced it on 2026-12-26

It will probably reach main first. When it does, on the merge here:
- `notice_version` becomes `b11-v2` there. Ruled by CLO agent, 2026-12-26: ours is then `b11-v3` and our memo section 18; AC 13 changes with it. The steps, in order, are in `rulings/clo-review-ruling.md`, "PR #14747" (rename 17 to 18 in our own text BEFORE merging main). Dated version-token markers in the PA-43 LIA and the register are then allowed, for that only.
- The DPIA memo's section 17 is theirs; ours becomes section 18, with every pointer to it (notice, ADR-325, attestation).
- Two Agent rows (`body-too-large, body-over-card-cap`; `invalid-action, body-not-showable`) and card rows for the REST body arrive signed by the CPO only: the copywriter signs them here before #13618 part 1 is ticked.
- Conflicts: `classify.ts`, `intercept.ts`, `vend-agent-text.ts`, `approval-copy.ts`, ADR-325, `credential-broker-alerts.md`, the freeze list.

cto_spawns=2 (Git LFS lock listing; batch ruling on the review), 2026-12-26

## Review state (2026-12-26)

- Panel at `3879433913`, fix round 1 read up to `6f6ae041fa` (14 seats, no P1). Its fixes are `2eab8a5d49` to `e956ea53b8`.
- The single verification pass waits until #14744 and #14436 are on main and merged here, because the `require_tls` test and the
  `session-rows.ts` merge still change code, and a fix after that pass escalates. `emit-review-trailer.sh --fix-round` runs after
  that pass: before it, the range would name commits no seat has read.
- #14744 conflicts only in `session-rows.ts`: keep both sides' blocks (`withLogLines`, the stub data).
- Drafts in the run directory (not committed): `pr-body-draft.md`, `comment-13946-draft.md`.
