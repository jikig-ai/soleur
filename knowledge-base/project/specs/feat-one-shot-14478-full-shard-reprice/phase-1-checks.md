# Phase 1 checks, 2026-12-26 (#14478)

"Main" is the log of merge-queue run 51834174175 (commit `4a04fc8093`). The changed suites are
identical there and on `origin/main` at the time of the merge into this branch. "Now" is this branch,
run locally, three suites at a time. All 18 suites exit 0.

| Suite | Rows on main | Rows now |
|---|---|---|
| registry-gate-mutation-battery | 80 | 80 |
| argv-bearer-sweep | 835 | 835 |
| lint-shell-trace-credential-refusal | 670 | 674 (P1 to P4 are new) |
| git-data-birth-readiness-gate | 326 | 326 |
| pre-push-ratchet-lane | 387 | 387 |
| ready-ratchet-lane-fence | 223 | 223 |
| infra-credentials-loader | 614 | 614 |
| r2-state-move | 865 | 865 |
| pr-fanout-ledger | 311 | 311 |
| lint-encryption-posture | 469 | 469 |
| git-data-wipe-wedge | 22 | 22 |
| git-data-root-token-census | 59 | 59 |
| lint-workflow-local-action-checkout | 127 | 127 |
| lint-workflow-errexit-capture | 39 | 39 |
| verification-scaffold/generator | 44 | 44 |
| registry-pull-path-health | 63 | 63 |
| registry-restore-from-ghcr | 123 | 123 |
| worktree-manager-bare-in-dotgit-layout | 144 | 144 |

The counts are lines that report a verdict, after masking temp paths, hashes, line numbers and
durations. The labels are identical except for text that depends on the environment or on live files:

- curl's exit code and its version-dependent `-u` oracle text (this host against the runner);
- 1403 against 1402 `run:` bodies, and 9225 against 9233 committed files;
- two words GitHub masks in its own log;
- the failure count printed by birth-readiness row M0c (11 against 1), because the mutant now stops at
  its first FAIL. The floor in that row is 1.

## One-off proofs

Each ran in a scratch clone.

- **Guard 1.** The battery's per-label verdicts equal main's, and main has no early stop. With
  `REGISTRY_SUITE_STOP_ON_FIRST_FAIL=1` inherited, both registry suites exit 0 when clean and 1 with an
  induced failure.
- **Guard 2.** Four changes each turn `v1-ok` red on ` waits`: `sleep 60` to `sleep 6`, the wait skipped
  after read 2, a fourth wait, and a stub that records nothing. The control does not. Only fragment 01
  was live in these clones, so the driver's own floor is red in all five runs.
- **Guard 3.** The worktree suite exits 1 with its floor wrapped in `if false`, with a Case 23 count of 0,
  and with Case 23 really deleted (`only 133 assertion(s) ran, expected >= 140`). A renamed posture marker
  fails `mutation must land`. A hook that needs another guard's file fails only the `neverci` rows. The
  poll cap is mutated inside the suite itself (row GU15). Installs with and without `gitleaks` on the path
  write identical files and modes for three guard sets (8, 12 and 7 files), once the fixture path is masked.
- **Guard 4.** The lint's plain and `--census` output over 2434 files is byte-identical before and after.
