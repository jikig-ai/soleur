# Session State

## Operator Constraints

- constraint: Every merge, dispatch and production act needs the owner's typed go naming the exact command. Hold before marking ready with auto-merge or merging. No workflow dispatch and no host replace.
- constraint: Technical forks go to the CTO agent.
- constraint: The machine and the CI runners are contended. Split slow suites, run only what the change needs locally, and avoid needless pushes.
- constraint: Open PRs 14706 and 14870 edit the jump-flip preflight script or its test. Do not touch their branches. Whichever lands second rebases.

## Run health

run_health_dir: .soleur/runs/feat-13918-bastion-replace-guard-limits-20261228T205109Z
