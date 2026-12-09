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

## Review Phase

- Panel SHA: `eeb0fe3e29e68329adaf4cd73360d9ac43564920`
- Classification: `code` | Risk tier: `none` (`plan`) | Design-risk: `no` | Coverage: `full` (8/8 seats + `shellcheck` receipt)
- Dedup: 26 raw -> 10 unique (all fixed inline under cost-of-filing gate)

### Dedup-Before-Fixing Ledger

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| `_gd_apt_open_state` leaves `lists/*`, `archives/*`, `budget`, `spent` `0666` + `chmod -R a+rwX` TOCTOU + `budget` before chmod + `_gd_apt_spent` non-int | `D1:state-dir-and-cache-hardening` (P1) | `security-sentinel`, `structural-enumeration` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| Missing `mirrors.txt` half-armed check (`rc=98` vs `100`) | `D2:mirrors-txt-half-armed-rc98` (P1) | `architecture-strategist`, `pattern-recognition-specialist`, `structural-enumeration` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `G4-11` warm truncation assertion vacuous | `D3:g4-11-non-vacuous-truncation` (P1) | `test-design-reviewer` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `ci-path-gating.test.sh` A6/B4b job scoping, `member_slice` step boundary, B2/B4a `if:` + `\|\|` + opt-out coverage, B3 list `needs:` | `D4:ci-path-gating-guard-tightening` (P1) | `structural-enumeration`, `test-design-reviewer` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `ship-battery-refusal-wait.test.sh` R11 residual 0.3s sleep race | `D5:r11-deterministic-sync-gate` (P1) | `structural-enumeration`, `test-design-reviewer` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `_gd_apt_write_sources` caller `IFS`, embedded `\r`, duplicate `max_prio`, `local LC_ALL=C`, `[ -f ]`, YAGNI `GD_APT_MIRROR_MOUNT` | `D6:write-sources-locale-ifs-cr-dedup` (P2) | `code-simplicity-reviewer`, `code-quality-analyst`, `security-sentinel`, `pattern-recognition-specialist`, `architecture-strategist`, `structural-enumeration` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `G4-13` early-exit `sed \| head`, `G4-5`/`G4-7` `find \| head`, `AllowInsecureRepositories/b`, `sourceparts`, `_apt` readability | `D7:g4-13-pipe-free-and-real-apt-checks` (P2) | `pattern-recognition-specialist`, `test-design-reviewer`, `architecture-strategist`, `git-history-analyzer`, `code-quality-analyst` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `apt-bounded.test.sh` ambient env scrub, `G4-12`/`G4-14` edge cases, `arm_state` cleanup, `set -eu`, `_cache_apt` `*=*` | `D8:apt-bounded-test-isolation-and-edges` (P2) | `test-design-reviewer`, `code-quality-analyst`, `pattern-recognition-specialist` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| `ADR-188` & `lib/apt-bounded.sh` `#13577` idle-socket timeout alignment + 6-file/sticky docblocks | `D9:adr188-and-docblock-parity` (P2) | `git-history-analyzer`, `architecture-strategist`, `code-quality-analyst` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
| Duplicated `apt-get install` branch in `_gd_apt_install_bounded_cycle` | `D10:single-install-call-path` (P3) | `code-simplicity-reviewer` | `review: harden state/cache permissions, guards, and tests (P1-P3)` |
