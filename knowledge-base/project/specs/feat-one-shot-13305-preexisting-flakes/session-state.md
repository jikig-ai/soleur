# Session State

## Plan Phase

- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13305-preexisting-flakes/knowledge-base/project/plans/2026-12-09-fix-preexisting-ci-test-flakes-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13305-preexisting-flakes-20261209T092751Z

### Errors

None

### Decisions

- Flake 1 (#13305, `plugins/soleur/test/ci-path-gating.test.sh`): Reproduced 12/15 local SIGPIPE/EPIPE failures in `member_slice()`; rewrite to `<<< "$ADV"` + EOF-draining `f=0; done=1; next` and replace line 67 `fetch_line` `| head -1` with direct-file `awk`.
- Flake 2 (`plugins/soleur/test/ship-battery-refusal-wait.test.sh` G R11): Reproduced 2/25 `STILL-GREEN` flakes; compare `head -n 1 "$log"` against synchronous `wait.argv` line count instead of async `aff.argv`, and allocate monotonic per-invocation `$RECROOT/rec-$REC_SEQ` while keeping lines 90–91 and `print_results 226` intact.
- Flake 3 (#12549, `apps/web-platform/infra/lib/apt-bounded.sh` + `apt-bounded.test.sh` + `ADR-188`): CTO-ruled Option 1A-http (`http://`-only sanitized `mirrors.txt` with `\tpriority:<n>` + `ubuntu.sources` gated on `APT_CONFIG` unset + Ubuntu `noble` + `x86_64|i686|i386`, `rc=98` if missing), Option 2A amended (`Acquire::http::Timeout=15`, `Acquire::https::Timeout=15`, `Acquire::Retries=1`), Option 3A (pre-created `$dir/updated` warm-lists skip on `try == 1`, outer-cycle write after `update && install` rc 0, truncate on non-zero rc), Option 4A (leave `bastion-runcmd-rehearsal.test.sh` & `git-data-runcmd-rehearsal.test.sh` untouched), and inline ADR-188 amendment.

### Components Invoked

- `soleur:plan`, `soleur:deepen-plan`, `soleur:spec-templates`
- Subagents: `Codebase and Guard Researcher`, `CTO Architecture Arbiter`, `SpecFlow & Precedent-Diff Reviewer`, `Apt/Shell Security & Edge-Case Deepener`, `Cross-File Invariant & Verify-Negative Reviewer`

## Operator Constraints

- constraint: Fix all three pre-existing flakes (ci-path-gating.test.sh SIGPIPE #13305, ship-battery-refusal-wait.test.sh G R11, and apt-mirror starvation #12549) in one PR.
