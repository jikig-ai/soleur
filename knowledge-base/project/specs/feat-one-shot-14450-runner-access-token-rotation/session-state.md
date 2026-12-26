# Session State

- run_health_dir: .soleur/runs/feat-one-shot-14450-runner-access-token-rotation-20261226T135940Z

## Operator Constraints

- constraint: The machine is contended, so rely on CI for the full battery and keep local runs light (systemd-run, 2 cores, 4 GB); never drop a test to save time.
- constraint: Run the ratchet lane only through the launcher in ship's ready-run-wait.md.
- constraint: Run scripts/battery-tag-authorship.test.sh before marking a PR ready.
- constraint: CI pins Terraform 1.10.5.
- constraint: Post Review-Evidence in the machine format.
- constraint: Technical forks go to soleur:engineering:cto.
- constraint: Review seats run no gh, doppler or ssh.
- constraint: Holds of issue 14503 stand. Prepare and verify only; each production command needs its own explicit go in the session.
- constraint: A Doppler probe uses an invalid token (dp.st.invalid...) against a non-existent name.
- constraint: The full duration regeneration must merge before any PR that edits runner-scripts.test.sh.
- ci-is-the-gate: the machine is contended, so rely on CI for the full battery and keep local runs light

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-26-feat-factory-runner-access-token-rotation-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

### Errors
- None blocking. Not provable offline: whether the live PUT returns client_secret, whether it accepts a past expiry, whether /rotate moves the version counter.

### Decisions
- One apply is enough: a version bump plans two update rows (token and Doppler secret). Proven with the locked providers on Terraform 1.10.5 and 1.17.3 against a loopback mock.
- Neither version attribute is set at A1 (the brief's literal 1 fails terraform validate alone); ruled by the CTO agent.
- token-rotation is admitted at access, host and tunnel_up; the version must rise; the wrapper compares the secret after the apply.
- Merge gate: PR 14706 first. SHIP-3 is done as the brief lists it.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto (2 rounds), review and research seats

## Work Phase
- Status: complete at c7c689e2f4. Local battery NOT executed per operator constraint; CI test is the gate.
- Full local runs before the last comment fix: main.test.sh 345 of 345, runner-scripts.test.sh 532 of 534 (both failures were a comment word; census rows re-run green). Repo-wide ratchets timed out locally: unmeasured, CI decides.
