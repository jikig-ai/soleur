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

## Trial dispatch

Run 51931029361, commit `8b642eee41`, all 15 legs green. It is not part of the pricing window.

| Suite | Median before | Trial |
|---|---|---|
| registry-gate-mutation-battery | 1114 s | 188 s |
| argv-bearer-sweep | 476 s | 122 s |
| git-data-birth-readiness-gate | 243 s | 109 s |
| ready-ratchet-lane-fence | 192 s | 98 s |
| pre-push-ratchet-lane | 185 s | 141 s |
| infra-credentials-loader | 116 s | 67 s |
| pr-fanout-ledger | 113 s | 16 s |
| r2-state-move | 95 s | 115 s (no gain visible on this runner) |
| git-data-root-token-census | 61 s | 5 s |
| lint-encryption-posture | 43 s | 36 s |

`pr-fanout-ledger` at 16 s shows the C YAML loader is present on the runners. The whole light group
measured 16230 s and heavy 1166 s. `test-all-infra-coverage-notice` measured 203 s.

The trial's drift gate refused two suites: `r2-state-move`, which is on the list, and
`sync-pr-behind.test.sh` (115 s to 199 s), which is not. Over ten runs `sync-pr-behind` has a median of
about 169 s against a refusal line of 173 s. `jump-flip-preflight` crossed the 600 s cap in 3 of 10
runs. `dev-ledger-parity`, `operator-9321-stages` and `bastion-host-replace-workflow` have medians within
10% of their refusal lines. A refusal costs a whole new window, so all of these were made faster before S.

## Second round of speed-ups

Seven more suites, each run on this branch after the change and compared with the trial run's CI log. Local
wall times come from a shared, loaded host, so they show direction only; the second trial prices them.

| Suite | Rows before | Rows after | Main cost removed |
|---|---|---|---|
| jump-flip-preflight | 752 assertions | 752 | one process per stub call, pure-Python YAML loading; independent rows run up to 4 at a time |
| sync-pr-behind | 301 | 301 | an origin and clone built per row, now copied from two checksummed templates |
| operator-9321-stages | 120 | 120 | the tier census's own mutation matrix, which is a registered suite already |
| dev-ledger-parity | 257 | 257 | two independent halves ran one after the other; several processes per scanned file |
| bastion-host-replace-workflow | 616 | 616 | each mutation row replayed steps its check does not read |
| lint-legal-registers | same labels | same labels | a corpus and git repository built per case, now one checksummed template |
| worktree-manager-bare-in-dotgit-layout | 140 | 140 | cases 1 to 26 and 27 to 37 ran one after the other |

Label differences: two `jump-flip-preflight` rows print a live call count, and one `dev-ledger-parity`
label reads 29 keyword rows instead of 28, because a backslash row was added.

Three scripts under test changed, for speed only:

- `jump-flip-preflight.sh`: stdout, stderr and exit code identical over all 487 acts of the suite.
- `lint-legal-registers.sh`: identical over the suite's 120 guard runs and on the real registers.
- `dev-ledger-reconcile.sh --scan-down`: identical over every migration and 11 edge files. Outside those
  inputs, an unreadable file no longer prints grep's extra line, and a bare name starting with `-` works.

Breakages made by hand, all red: a template copy that still points at the template, a row that writes to a
template, a row whose subshell dies, rows sharing one fixture, a half that is killed, stops early or
leaves a malformed count, a census that dies before its verdict, and a harmless mutant (reported as
survived). Turning off the backslash check of `--scan-down` was green at first; the added row makes it red.

## Second trial dispatch

Run 51963697314, commit `a930b9c2a8`, all 15 legs green. Not part of the pricing window. This run's
runners were about 5% slower than the median of eleven runs.

| Suite | Trial 1 | Trial 2 |
|---|---|---|
| jump-flip-preflight | 638 s | 254 s |
| bastion-host-replace-workflow | 234 s | 87 s |
| sync-pr-behind | 199 s | 84 s |
| operator-9321-stages | 113 s | 52 s |
| dev-ledger-parity | 50 s | 29 s |
| lint-legal-registers-unit | 10.6 s | 3.4 s |
| worktree-manager-bare-in-dotgit-layout | 10.1 s | 6.5 s |

Heavy: legs 254 to 310 s, spread 55 s. Light: legs 1359 to 1422 s, spread 63 s.

Refused on this single run: `r2-state-move` and `lint-encryption-posture` (both listed), plus
`admin-merge-ready-wiring`, `operator-agent-runnable`, `orphan-process-reaper-mutations` and
`cf-account-migration-scope`. The first two of those four have eleven-run medians of 21 s and 19 s,
under their lines of 26 s and 25 s, so a five-run median does not refuse them. The last two stepped up
four runs ago and sit within 10% of their lines, as does `cloudflare-readonly` (median 394 s, line
433 s), so these three are made faster before S. The fast tier was over on
`lint-supabase-deprecated-endpoints-unit` (10.3 s) and the census total was 475 s against 450 s.

## Third round of speed-ups

Six suites, for the reasons in the section above. All six ran green on the tree merged with main
(`db5f4ba40d`), with the row counts below. CPU is user plus system time on a loaded machine, before and after.

| Suite | CPU before | CPU after | Rows |
|---|---|---|---|
| cloudflare-readonly | about 4700 s (partly extrapolated) | 1200 to 1457 s | 3116, 300 of 300 mutants caught |
| orphan-process-reaper-mutations | over 1134 s | 774 to 918 s | 612, all 36 mutants with unchanged failing labels |
| test-cf-account-migration-scope | 101 s | 44 s | 87 |
| test-lint-supabase-deprecated-endpoints | 37 s | 16 s | 46 |
| test-jump-holder-gate | 178 s | 100 s | 379 |
| test-trio-baseline-census | 229 s | 166 to 201 s | 685 |

- `scripts/lint-supabase-deprecated-endpoints.sh` changed too. Old and new print the same bytes with the
  same exit code over 192 fixture comparisons and over the real repository (26 call sites, 3 waived).
- In `cloudflare-readonly`, 123 mutants now run only the row groups they were seen to break. A row added
  later to another group is not run by those mutants; the row each mutant names must still fail.
- In `test-trio-baseline-census`, no row covers the "HEAD moved" check in `landed_dir`. That was so before
  this change. The edit skips the check only when the copy is already known to differ.
- `test-trio-baseline-census` keeps the pure-Python YAML loader: in a fuzz test the C loader accepted
  input that the pure one rejects.
- The three `argv-bearer-sweep` fragments landed on main first, through #14752, byte for byte the same.

## Third trial dispatch, and the size of the pricing window

Run 52015060891, commit `58d439b9c1`, all 15 legs green. Not part of the pricing window.

| Suite | Trials 1 and 2 | Trial 3 |
|---|---|---|
| cloudflare-readonly | 427, 394 s | 117 s |
| orphan-process-reaper-mutations | 123, 149 s | 76 s |
| jump-holder-gate | 44, 45 s | 31 s |
| cf-account-migration-scope | 31, 38 s | 12 s |
| trio-baseline-census | 29, 38 s | 24 s |
| lint-supabase-deprecated-endpoints-unit | 8.8, 10.3 s | 2.8 s |

Light: legs 1249 to 1313 s, spread 64 s, total 15411 s. Heavy: legs 204 to 311 s, spread 107 s. Fast tier
green. Census 371 s of 450 s. G2 red only on the registry exemption row that Phase 4 deletes.

This single run refused `r2-state-move` (listed) and seven unlisted suites. Six of the seven share leg
12/12, whose runner was about 1.2 times slow in that run. The seventh, `token-sweep-registry`, is on leg
11/12 and did get slower: about 1.23 times its merge-queue median after correcting for leg speed.
Corrected the same way, no unlisted suite has a normal cost over its line.

Chance that a window refuses at least one unlisted suite, from resampling 13 merge-queue runs and the
three trials: 55 to 61% with five runs as things stand, and 4 to 9% with nine runs once the eight closest
suites cost at most 0.75 of their lines. Both are model estimates from the same 16 runs.

**window = 9**, written down on 2026-12-27 before the first pricing dispatch (ruling R8).

## Fourth round of speed-ups (ruling R8)

Local CPU (user+sys), old against new. CI prices are estimates until the window closes. "Now" is the cost
corrected for leg speed. Row counts and sorted output are identical before and after in every suite.

| Suite | Now | Target | CPU saved | Expected on CI | Rows |
|---|---|---|---|---|---|
| dispatch-recovery-sweeper-11211 | 59.4 s | 49.0 s | about 30% | 42 s | 277 |
| lint-ratchet | 25.0 s | 20.4 s | 39% (pairs of 54% and 16%) | 15 to 21 s | 320 tests |
| ship-unpushed-commits-gate | 75.7 s | 63.7 s | 22.5% | 59 s | 279 |
| token-drift-workflow-causes | 22.7 s | 18.9 s | 23 to 28% | 17 s | 413 |
| inngest-luks-keeper-dark-11265 | 78.4 s | 66.0 s | about 28% | 56 s | 292 |
| hook-input-classification-mutation | 70.7 s | 59.2 s | 15 to 24% | 54 to 60 s | 13 mutants |
| token-sweep-registry | 36.9 s | 31.1 s | 25 to 31% | 26 to 28 s | 58 |
| registry-delivery-change-mutation-battery | 44.6 s | 38.7 s | 26% per inner run, 5 to 12% for the whole battery | 33 to 42 s | 23 |

The last row and `hook-input-classification-mutation` may miss their targets. R8 allows that; neither is near
its refusal line (52 s and 79 s) at the expected cost.

- Raw savings of the two follow-through suites were 56% and 41%. The table discounts them, because `rm` is a
  slow wrapper on the machine that measured them and not on CI.
- `lint-ratchet`: `adopt()` builds a user repository live once per distinct starting point and restores it from
  memory after that. One-off proof: 76 of 76 restored repositories equal a live build, and stay equal after the
  previous copy was damaged. Four breaks in the gate gave the same failing lines with the old and new file
  (90, 31, 14 and 3). What is lost: an `adopt()` that fails only now and then gets 2 live runs, not 76.
- `ship-unpushed-commits-gate`: rows start from a private copy of a template repository. Six hand-made
  breakages were red. The hook itself was not edited.
- `hook-input-classification-mutation`: the sandbox leaves out `knowledge-base/` and `apps/`, and the suite it
  reruns, `.claude/hooks/hook-input-contract.test.sh` (111 rows), starts fewer processes. Two of its rows now
  read the decision and the exit code from one hook run instead of two.
- `token-sweep-registry` grew without a cause in this branch: the suite and everything it reads are
  byte-identical to main. All three trials had it on slow legs, and it was still about 28% above the slow-leg
  queue median. Look at its price again when the window closes.

## First nine-run window (S = `d07c3142f6`): refused

Nine dispatched, nine qualified, no replacement used: 52028516916, 52028520266, 52035024900, 52035236612,
52039373284, 52040588596, 52044715016, 52045035167 and 52048356521. The window was closed before any price
was read, and every run was used.

- **Heavy** was accepted: total 836489 ms, legs 232.4, 241.8 and 362.2 s, spread 129.8 s.
- **Light** was refused on seven rows. Two are listed (`r2-state-move`, `lint-encryption-posture`). Five are
  not, so R8 applies: no extra or dropped run, no acknowledgement, those suites get faster, new S, new window.

| Unlisted row | Old price | New median | Refusal line |
| --- | --- | --- | --- |
| `real-sdk-ask-probe-workflow` | 279.2 s | 477.5 s | 418.8 s |
| `inngest-luks-sole-copy` | 24.7 s | 37.2 s | 37.0 s |
| `ci-kb-archive-gate` | 22.8 s | 34.6 s | 34.2 s |
| `lint-shell-capture-exit-live` | 14.7 s | 27.0 s | 24.7 s |
| `test-suite-lanes` | 4.8 s | 14.9 s | 14.8 s |

- All five run on leg 12, which drew a slow runner (1.29 to 1.32x) in five of the nine runs, so the median
  itself came from a slow runner. The four other runs of that leg were at 0.90 to 1.11x.
- With the light table written anyway in a scratch clone, the fast tier passes, the consumer census is
  387912 ms of 450000, and the corpus budget is red only on the registry battery's exemption row, which this
  change deletes. `test-all-infra-coverage-notice` prices at 183.9 s and `token-sweep-registry` at 23.5 s.

## Fifth and sixth rounds of speed-ups (after the refusal)

The five refused suites, the eight closest to their refusal lines, and then the five that a model using each
leg's own speed history still put at risk. CPU time, old to new, medians of local pairs:

| Suite | Old | New | Cut |
| --- | --- | --- | --- |
| `real-sdk-ask-probe-workflow` | 300 s | 33 s | 89% |
| `lint-shell-capture-exit-live` | 21.6 s | 11.5 s | 47% |
| `test-suite-lanes` | 19.2 s | 10.5 s | 46% |
| `inngest-luks-sole-copy` | 46.8 s | 21.9 s | 53% |
| `ci-kb-archive-gate` | 36.7 s | 27.7 s | 24% |
| `image-cve-verdict` | 60.5 s | 44.6 s | 26% |
| `cto-interface-selector` | 37.1 s | 7.4 s | 80% |
| `cf-lb-overlay-gate` | 46.2 s | 30.1 s | 35% |
| `operator-agent-runnable` | 47.5 s | 30.5 s | 36% |
| `lint-trap-tempfile-ownership` | 27.5 s | 19.0 s | 31% |
| `admin-merge-ready-wiring` | 30.2 s | 11.7 s | 61% |
| `learning-retrieval-bench` | 46.2 s | 26.9 s | 42% |
| `changed-path-readers` | 40.4 s | 29.3 s | 27% |
| `lint-gh-argv-arg-live` | 12.3 s | 0.6 s | 95% |
| `no-tofu-ssh-mutation` | 130 s | 79 s | 39% (28% in wall time) |
| `guard-vacuity-floor` | 66 s | 27 s | 59% |
| `apply-delivery-gap-follower` | 107.5 s | 69.2 s | 36% (18% in wall time on four cores) |
| `guardrails` | 44.9 s | 34.1 s | 24% |

- Row counts are unchanged, except that the unit suites of `lint-shell-capture-exit` and `lint-gh-argv-arg`
  gain two and three rows for the new shortcuts. Their floors rise with them, to 135 and 32.
- Four tested tools changed: `lint-shell-capture-exit.py`, `lint-trap-tempfile-ownership.py`,
  `lint-gh-argv-arg.py` and `learning-retrieval-bench.sh`. Old and new output is identical over the
  repository, the benchmark's apart from its timestamp.
- `operator-agent-runnable` skips the undeclared-stage probes for a must-fail row that already failed for its
  named reason. A violation is never taken back, so the verdict cannot change.
- `no-tofu-ssh-mutation` empties files the guard has no interest in, after both scanners have read the full
  copy. On every run the guard's output over the slim copy must equal its output over the full copy.
- `guardrails` reuses one hook run when a verdict row and its reason twin share a command. That is nine
  reuses, none of a command that reads repository state. After its self-test the hook inherits a shell
  `dirname`, which is compared with the real program at start-up.
- `apply-delivery-gap-follower` stops a mutant's child run at its first failed assertion.
- `guard-vacuity-floor` misses two hand-made breakages (`((x++))` counters ignored, `$(...)` lines carried
  into a mutant). Main's version misses them too.

The second window is again nine runs, fixed here before the first dispatch, under the same R8 rules.

## Second nine-run window (S = `e4960b94e5`): accepted

Nine dispatched, nine qualified, no replacement used: 52089540677, 52089545919, 52093831063, 52094451358,
52098407734, 52097729854, 52104546535, 52106278700 and 52110451073. Closed at 2026-12-27T13:55:23Z, before any
price was read. The legs, totals and acknowledged rows are in the runbook's `#14478` entry.

> **Corrected 2026-12-31 (#14480):** for this window that is the runbook as it stood at `3e07d0873e`, a commit of PR
> #14706, which was squashed, so it is not on main. The entry on main has the third window.

- **Heavy** was accepted without `--allow-growth`.
- **Light** was refused on two rows, both on the R3 list, and written with `--allow-growth`:

```text
ERROR: weight drift refusal — committed durations table exceeds thresholds vs merge-base:
  per-suite drift 'plugins/soleur/test/r2-state-move.test.sh': 28236ms → 93871ms (>1.5x AND >10000ms delta)
  per-suite drift 'scripts/lint-encryption-posture': 24118ms → 37322ms (>1.5x AND >10000ms delta)
```

- The fast tier passes, the consumer census is 342193 ms of 450000, and the corpus budget passes once the
  registry battery's exemption row is deleted.
- Run 52089540677 concluded `failure` because `web-platform-build` could not reach github.com. The monitor
  runs' `test-infra` job failed on two suites that fail on main too (#13929). All 15 scripts legs were green in
  all nine runs, which is what the qualifying list checks.

## Review fixes, and a third window

The review panel found no lost check. Its smaller findings are fixed in this PR or listed below as accepted, and
the fixes touch priced suites. By the "After S" rule in ADR-240 that means a new S and a fresh window. (Main's own later edits, such as
the one to `jump-flip-preflight`, would not have required it.)

- `apply-delivery-gap-follower`: the control children now run under the early stop too. Arming it too early turns
  44 lines red in a scratch copy; before, nothing noticed. `fgrepq` hands a file with a NUL byte to `grep`.
- `worktree-manager-bare` and `dev-ledger-parity`: a run that is stopped prints what its background half had so
  far. 15 of 15 stopped runs did.
- `apply-delivery-gap-follower`, `ship-unpushed-commits-gate`, `token-sweep-registry`, `pre-push-ratchet-lane`,
  `operator-agent-runnable` and `orphan-process-reaper`: the shared fixture template is checksummed (contents,
  names, modes and links), and a change to it fails the suite. A planted change turned each one red in a scratch
  copy: a stray file, a stray directory (`orphan-process-reaper`) or a changed mode (`operator-agent-runnable`); for
  `pre-push-ratchet-lane` the check ran on its extracted code. `lint-legal-registers.test.sh` now checks names, modes
  and links too (with `cksum`, no longer `sha256sum`: it guards against accidents, not attacks), and the ship gate checks its cached graph before each copy.
- A commit, or a push into a bare repository, starts a detached `git maintenance run`. It holds a lock file for a
  moment, and a checksum taken then would turn the suite red for no reason. That was never seen in a suite; the lock
  was there after the commit in 11 of 150 builds. It is now off before the first commit or push in the six suites that
  checksum or keep a built repository: `ship-unpushed-commits-gate`, `pre-push-ratchet-lane`, `token-sweep-registry`,
  `sync-pr-behind`, `lint-legal-registers` and `test_lint_ratchet.py`. The same goes for the main fixture of five suites
  whose rows copy or clone one: `changed-path-readers`, `test-git-data-birth-readiness-gate`, `trio-baseline-census`,
  `learning-retrieval-bench` and `worktree-manager-bare`. One small repository in the birth-readiness gate (`_HCD`)
  still has it on; a full gate run sits between its commit and its copy. A copy taken right after a commit failed in 1 of 150 and in
  14 of 100 stand-in tries, and in none with background git off.
- `dev-ledger-reconcile.sh`: `check` and `scan` now share one decode-and-judge function.
- `lint-workflow-errexit-capture.py` refuses a workflow nested too deep to walk (rc 2) instead of ending in a
  traceback. Two rows are new there (floor 40) and one in `lint-workflow-local-action-checkout` (floor 126), for
  the TAB after a key that libyaml reads and PyYAML's own loader refuses.
- `image-cve-verdict`: a "stays green" row also needs all 66 checker rows, so a checker that dies is not green.
- `jump-flip-preflight.sh`: up to eight run ids each get their own worker again; a longer list is split evenly.
- `test-git-data-birth-readiness-gate`: each harness mutant (M0a to M0d) must now fail at the row it targets (R1, R12,
  S2, ILS). Before, any failure counted, on main too.
- Reverted because they bought little: all of `lint-legal-registers.sh`, the parse cache of
  `cf-account-migration-scope`, and small guards in `trio-baseline-census` and `sync-pr-behind`.

Accepted as they are:

- A stop signal waits for the running command. A suite stopped inside a nested `timeout` and then killed by
  `timeout -k` loses its last lines and leaves its temp directory. The run is red either way.
- `changed-path-readers`, `jump-flip-preflight`, `trio-baseline-census`, `lint-workflow-local-action-checkout`,
  `test-git-data-birth-readiness-gate`, `worktree-manager-bare`, `r2-state-move`, `lint-encryption-posture` and
  `inngest-luks-sole-copy` had unchecked templates before this PR and still do.
  No row in them was found to write to one.
- The ship gate checks its cached graph before each copy and not at the end: a change after the last copy reaches no row.
- A failed template check names the suite, not the file that changed. Running the suite again shows it.
- `orphan-process-reaper-mutation` runs one control in the worker layout for all rows instead of one per row. When it is
  red, every row that mutates the suite fails.
- Four reductions are not named in the plan's Guard 3: that shared control, the smaller tree in
  `hook-input-classification-mutation`, the census stop in `operator-9321-stages` and the `jq` memo in
  `cloudflare-readonly`.
- The runbook entry keeps the run ids and leg predictions, because acceptance criterion AC11 asks for them there.

The third window is nine runs, fixed here before the first dispatch, under the same R8 rules. The R3 list is
unchanged: `r2-state-move`, `pre-push-ratchet-lane` and `lint-encryption-posture`.

## Third nine-run window (S = `345b057ac2`): accepted

Nine qualified: 52299849565, 52311984019, 52312074518, 52321587612, 52324736747, 52330819835, 52336950594,
52342945983 and 52350394752. One replacement of the four allowed: 52299840441, whose `test-scripts (1/12)` runner
stopped answering. Closed at 2026-12-28T18:37:07Z, before any price was read. The legs, totals and acknowledged rows are in the
runbook's `#14478` entry.

- **Heavy** was accepted without `--allow-growth`.
- **Light** was refused on two rows, both on the R3 list, and written with `--allow-growth`:

```text
ERROR: weight drift refusal — committed durations table exceeds thresholds vs merge-base:
  per-suite drift 'plugins/soleur/test/r2-state-move.test.sh': 28236ms → 99648ms (>1.5x AND >10000ms delta)
  per-suite drift 'scripts/lint-encryption-posture': 24118ms → 43376ms (>1.5x AND >10000ms delta)
```

- The corpus budget and the fast tier pass. The consumer census is 342975 ms of 450000.
- Run 52350394752 concluded `cancelled` because `detect-changes` hung and hit its 15 min limit. That skipped only the
  critical-CSS check. All 15 scripts legs were green in all nine runs, which is what the qualifying list checks.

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
