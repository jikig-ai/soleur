# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-stage0-cloud-init-self-shred/knowledge-base/project/plans/2026-12-30-fix-stage0-cloud-init-self-shred-plan.md
- Status: complete

### Errors
None

### Decisions
- Parameterize `cleanup()` (`startup` vs `exit`) skipping `[ "$${_f}" -ef "$0" ]` during startup shred, register `trap 'cleanup exit' EXIT`, and wrap runtime body in `main() { ... }; main "$@"` while staying strictly `< 8192` bytes.
- Capture `node "$${RUNNER}"` stderr to `"$${WORK_ROOT}/runner.err"` and emit sanitized `detail=` (`<= 200` bytes, `[A-Za-z0-9._:=/ -]`, pure-bash `BS_TOKEN` stripping with zero child-argv exposure) on `emit benchmark fatal`.
- Add real bash execution regression tests in `infra/stage0-cpx32-conformance/main.test.sh` verifying happy path, pre-`apt-get` shred, post-`EXIT` full shred, and failure-path sanitization + zero secret leak.

### Components Invoked
- `soleur:plan`
- `lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `technical-ruling-gate.sh`, `probe-verb-gate.sh`

## Operator Constraints
- Keep `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `FLAG_CREDENTIAL_BROKER=0` untouched.
- Do not edit frozen Stage-3 legal files (`TC_VERSION = "2.6.2"`) or `opencode-stage3-wbs-v2.5.md`.
- Keep ADR-355 at `status: proposed` until Stage-0 concludes.
- Keep `#9773`, `#9842`, `#9844`, `#9854`, `#9859`, `#14404`, and `#14941` OPEN (use `Ref`, never `Closes`).
- Never dispatch `mode=run` without explicit per-command operator authorization naming the command.
