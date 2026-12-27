# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3b2-iron-proxy-carrier-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-credential-broker-pr3b2-11637-20261210T213321Z

### Errors
- One Python edit batch failed on an anchor mismatch (AC-L17) and was re-run; CTO request re-sent once after an empty payload; deepen-plan ran a reduced fan-out (negative-claim check + architecture review) after a seven-reviewer plan-review panel; hard gates 4.6-4.13 pass.
- Unmeasured, assigned to Phase 1.5 probe: iron-proxy v0.56.0 unix-socket listen; bwrap visibility of /dev/shm.
- Follow-up #13946 filed before plan review; Task 0.3 updates it.

### Decisions
- No separate router process (CTO R1/R18/R19): per-session egress forwarder gains the GitHub route, armed by one stdin line; injector-only per-chain credential to the egress gateway; chain-dead answers 503 for the four GitHub hosts only.
- Credential rules match host+method only (R13); path-scoped G16 revoked; CLO L15 not reopened.
- Injector binary pulled by digest from private GHCR mirror, offline signature verify + committed sha256, Dockerfile re-checks (R17, CLO L13).
- Chain lifecycle R2/R3/R10/R20/R21: immediate teardown, quiet token-expiry end, globalThis registry, cleanup kills injector after hook death.
- PR stays draft until Phase 11; each phase dispatches ci.yml (R15). Merge hold stands; Ref #11637; flag stays 0.

### Components Invoked
- soleur:plan (7-reviewer plan-review), soleur:deepen-plan, soleur:spec-templates; agents cto, clo, cpo, architecture-strategist, advisor consult, general-purpose negative-claim check.

run_health_dir: .soleur/runs/feat-credential-broker-pr3b2-11637-20261210T213321Z

## Operator Constraints

- constraint: Keep the PR-3b1 constraints, the adapter stays thin, no iron-proxy or gRPC type enters server credential-broker or server approval, both adapters share one policy, and the conformance table still runs through both harnesses.
- constraint: Route each fork to the CTO, CLO or CPO, never to me. Narrowing any refusal refuses less and reopens the CLO 8.1 re-screen. PR-3b2 needs its own CLO diff re-screen before merge.
- constraint: Ships dark, FLAG_CREDENTIAL_BROKER stays 0 in dev and prd, and no change to public or legal wording.
- constraint: Operator-authorizes merging PR-3b2, stop at the arm step and show me the exact merge block. Ref 11637, never Closes.
- constraint: Mark the PR ready early, or run the CI-only suites locally.
- constraint: The host is often contended, prefer CI over local full batteries, and never npm ci under load.
- ci-is-the-gate: The host is often contended, prefer CI over local full batteries, and never npm ci under load.
cto_spawns=2
cto_spawns=3 (2026-12-11 ship Phase 5.5: one batched spawn ratified five bad-ruling-shape rows. It exceeded the two-spawn cap of technical-ruling-delegation; recorded, not hidden.)
