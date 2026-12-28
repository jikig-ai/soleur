# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261227-192300-2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-14436-iron-proxy-self-build-20261227T082033Z

run_health_dir: .soleur/runs/feat-one-shot-14436-iron-proxy-self-build-20261227T082033Z

### Errors
- None blocking. The first two prototype builds gave different digests because of file times; the recipe fixes them.
- Not run: the functional-overlap search and the separate advisor consult. Deepen-plan ran two targeted reviews.

### Decisions
- Build unmodified upstream commit aa1d2c01 with Go 1.27.5 on distroless; tag v0.65.0-soleur.1.
- PR 1 adds the build and publish path; PR 2 moves the pin after the owner-approved run; PR 3 routes the alert.
- cto_spawns=1 after planning (flag-off threshold ruled).

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan

## Operator Constraints

- constraint: Read the latest comment on 14436 first.
- constraint: Ask me before the mirror run.
- constraint: The broker flag stays off.
- constraint: Use Ref, not Closes, for 14436, 11637 and 13946.
- constraint: Build our own version first and then propose it to the iron-proxy project instead of a public request.

## Review Phase (PR 14790)

Panel at `4f4ff71a17`: 14 of 14 seats returned, 0 P1. `dedup: 80 raw → 67 unique`. Every finding is from this pull request and is fixed in it, or ruled by the CTO or CLO. Planned commits: **C1** scan and watcher, **C2** publish chain, **C3** guard tests, **C4** runbook, C4 model and records.

Structural-cause roll-up: four causes give 24 of the 80. (1) A guard lists the bad forms it knows instead of the one reviewed form (dockerfile, public copy, step fields, scan call). (2) An unreadable or unlisted value is read as the healthy one (fix state, reviewed tag, BuildKit name, ignored findings). (3) A sentence says more than the code does (withdrawal, canary, exit codes, records). (4) One fact is written in two places and nothing ties them (upstream repository, approval environment, rulings against code).

| Canonical defect | Raw findings | Seats | Fix |
|---|---|---|---|
| grype-config-hides-findings | SEC-2, S1, TD-1 | security, structural, test-design | C1 |
| fix-state-unlisted-reads-unfixed | DI-2 | data-integrity | C1 |
| reviewed-tag-typo-reads-healthy | DI-1 | data-integrity | C1 |
| canary-java-only | SEC-3 | security | C1 |
| older-line-patch-skipped | DI-3 | data-integrity | C1 |
| review-clock-invisible | DI-4 | data-integrity | C1 |
| distro-without-version | DI-5 | data-integrity | C1 |
| split-sum-cannot-fire | S3 (simplicity) | simplicity | C1 |
| scan-does-not-check-layout | CQ-2 | code-quality | C1 |
| build-exit-contract | CQ-5, PAT-6 | code-quality, pattern | C1 |
| build-failure-advice, base-pull-unbounded | PERF-3, PERF-4 | performance | C1 |
| buildkit-name-miss-silent | TD-9 | test-design | C1 |
| build-refusals-untested | TD-3 | test-design | C1 |
| suite-weight-stale | TD-10 | test-design | C1 |
| job-limits-below-inner-limits | PERF-1, PERF-2 | performance | C1, C2 |
| upstream-repository-not-tied | SEC-1, PAT-5 | security, pattern | C2 |
| rehearse-compares-unchecked-digest | PAT-1 | pattern | C2 |
| withdrawal-not-rechecked-before-push | CQ-1, A1, S5 | code-quality, architecture, structural | C2, C4 |
| other-workflows-can-write-the-package | S2 | structural | C2 |
| branch-copy-can-push-unsigned | S4 | structural | ruling |
| admin-bypass-live-check | A2, PAT-4, CQ-4 | architecture, pattern, code-quality | ruling |
| ancestry-check-scope | CQ-3, S6 | code-quality, structural | ruling |
| run-name, notify | PAT-2, PAT-3 | pattern | C2 |
| unused-cosign, duplicate-verify-job, unused-upstream-repo | S1, S2, S4 (simplicity) | simplicity | C2 |
| policy-pages | TD-5 | test-design | C2 |
| comments-overclaim | CQ-6 | code-quality | C2 |
| red-checks | L1, L2 (lead) | lead | C2, C3 |
| public-copy-guard-lists-bad-forms | S3, TS-3, TD-2, TD-6 | structural, typescript, test-design | C3 |
| step-ids-unpinned | TS-1 | typescript | C3 |
| dockerfile-guard-lists-bad-forms | TS-2, TD-7 | typescript, test-design | C3 |
| git-env-copy, row-floors, terraform-values | TS-4, TD-8, TD-4 | typescript, test-design | C3 |
| runbook-failure-steps | AN1, AN2, AN3, AN4, AN6, AN7, AN9, AN10, A4 | agent-native, architecture | C4 |
| runbook-watcher-rows | AN8, CQ-7, UI-4 | agent-native, code-quality, user-impact | C4 |
| runbook-flag-off | AN5, UI-1, UI-2, UI-3 | agent-native, user-impact | C4 |
| c4-write-edge | A3 | architecture | C4 |
| docker-hub-pulls-until-repin, visibility-check-named | F1, F2 | git-history | C4 |
| legal-records | L1 to L9 | legal | C4 |

Class ledger:

- class=scan-call-pinned-whole round=1 class-fix=landed run-time-binding=yes — the watcher suite compares each whole scan command; the canary and `ignored_findings` check it at run time
- class=public-copy-allow-list round=1 class-fix=landed run-time-binding=n/a — `INJECTOR_ACTIONS` in Guard B3, two lists since round 2
- class=dockerfile-reviewed-lines round=1 class-fix=landed run-time-binding=n/a — `DOCKERFILE_LINES` in Guard B1
- class=step-fields-pinned round=1 class-fix=landed run-time-binding=n/a — `stepProblems` compares ids and repeated steps
- class=package-write-allow-list round=1 class-fix=landed run-time-binding=n/a — `PACKAGE_WRITERS` in Guard B3

### Fix round 1 (`4f4ff71a17..a34cd15300`)

14 of 14 seats returned: 0 P1, 5 P2, 33 P3 (`dedup: 38 raw → 28 unique`). Every first-round finding reads closed, or closed by ruling. All 28 are fixed in the commit after this round.

| Defect | Raw findings | Fix |
|---|---|---|
| foreign signature or other bytes sent past the tamper steps | R2-AN1, R2-AN2, R2-AN5, PAT-R2-1 | the engine's lines and the runbook both say "possible tamper" |
| a public or deleted package hides the zot copy | R2-AN3, B1, CQR2-3 | `verify` reads both copies and still fails |
| another package's public reading leads to our deletion steps | R2-AN4 | runbook row and section name the package |
| later registry reads without a reason | CQR2-4, PAT-R2-2 | `reason=infra` or `reason=incomplete` |
| zot logins, `stage=approval`, Grype version, `(empty)` | R2-AN6 to R2-AN9, UI-5 | runbook |
| a 0 printed next to an untrusted scan | CQR2-1 | a 0 reads `error`; a real count stays |
| the scan accepts another digest without saying so | CQR2-2 | `digest=checked` or `digest=not_checked` |
| Go's own library not in the canary | DI2-1 | `stdlib` match required (measured: 7 matches with Grype 0.119.0) |
| a system past its end of life reads clean | DI2-2 | `system_alert` (measured on Debian 9 and 10; our image has none) |
| a release wrongly marked as a prerelease | DI2-3 | it counts as unreviewed |
| the scanner's own exclusions | DI2-4 | runbook row |
| SBOM trigger | L10 | dated marker in the dependency review |
| job limits | PERF-5, PERF-6 | Sentry monitor 30 minutes, `rehearse` 110 minutes |
| fan-out ledger | S5 | six jobs |
| a job with the default token | SEC-6, R3, TD2-2, TS-5 | listed as a package writer (the repository default is `read` today) |
| the release's fetched binary | R1 | `releaseCopyProblems` |
| a push through `outputs` | R2, TD2-1, TS-7 | refused |
| the bridge to zot in the measurement | R4 | one action list for each workflow |
| `measure.test.sh`, the developer's git settings | TS-6, TS-8 | matched; cleaned |
| build refusals, reviewer team | TD2-3, TD2-4 | five build rows, one assertion |

- class=injector-actions-per-workflow round=2 class-fix=landed run-time-binding=n/a — `MIRROR_ACTIONS` and `MEASURE_ACTIONS` in Guard B3
- class=untrusted-scan-never-prints-zero round=2 class-fix=landed run-time-binding=yes — the watcher suite checks all eleven counts for each problem word

Nine edits to the scan, the watcher and the build script were each seen red in a sandbox before the commit.

CI on `a34cd15300` was red for reasons no seat reported. All are fixed before the verification pass: `lint-bot-statuses` (the watcher suite used `find` on the repository), `quality-guards` (two code blocks without a blank line in the runbook), `test-bun` and `tenant-integration` (runbook `gh api` reads without `--paginate`), CodeQL alerts 423 and 424 (unanchored host patterns in the pin test).

### Verification pass (`530ce1e5af`)

One fresh seat: 0 P1, 2 P2, 3 P3. The watcher suite (691) and the pin suite (511) passed there. The local affected gate did not finish: it reached its 40-minute limit on a machine at load 25 to 60, with 1133 suites ok and one suite red because one of its 39 leaves timed out (`tests/scripts/scratch-residue`, `sh-ship-unpushed`), which this branch does not touch. CI is the gate.

| Finding | Fix |
|---|---|
| V1 (P2) two visibility lines advised a deletion without the zot check, one of them on an unreadable answer | `refuse_visibility`: `public` names the runbook's section; any other value says delete nothing |
| V2 (P2) "Gone from both" skipped GitHub's restore | the runbook tries the restore first, as ruled |
| V3 (P3) a failed visibility read fell under "possible tamper" | it is "no verdict yet"; `public` has its own case |
| V4 (P3) an overdue release marked as a prerelease could not be cleared | one list of releases for both checks |
| V5 (P3) a 0 next to other untrusted results | every problem but `gating` and `unclassified_rows`, and a failed canary, turns a 0 into `error` |

### Escalated round (`6f6213858d`)

`fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`

Fourteen of 14 seats: 0 P1, 2 P2, 32 P3, many of them the same finding from several seats.

| Finding | Ids | Fix |
|---|---|---|
| after a public package is deleted, the lost-copy steps restore it from GitHub (P2) | AN3-1, C1, L11, PAT-R3-1, UI2-1 | the public section has its own steps; step 3 excludes it; visibility is read after every restore |
| a first `reason=incomplete` reads as a possible tamper (P2) | AN3-2, UI2-2 | only the three proven signs go there |
| a package created again is not linked to the repository | C2, SEC-7, AN3-6 | step 4 says so; "reads absent" has a check that tells the two apart |
| rows for a failed upstream read, other visibility values, `http_code=`; a candidate; lines that are no verdict | AN3-3, AN3-4, AN3-5, AN3-6, PAT-R3-3 | one ordered list, first match wins |
| flag-off: dashboard fallback, planned mirror value, unscanned days | UI2-3, UI2-4, UI2-5 | text; the number of days is a CTO ruling due before flag-on |
| licence read at the tag, not at the commit | L12 | runbook and dependency review |
| `mirror-zot` overwrites other bytes at our zot tag | T2 | `assert_tag_free` reads zot too |
| the release job's actions were matched by name pattern | T1, TS-9, TD3-2 | closed list, each fetch step exactly once |
| six severity counts still read 0 | T3, DI3-1, PAT-R3-2, CQR3-1 | all eleven counts |
| untested words `reason=incomplete` and `digest=checked` | TD3-1, S6 | five rows |
| stale comments, a literal, a narrowed negative, a missed host form | CQR3-2, PERF-7, GH-1, GH-2, GH-3 | corrected |

GH-4 is a commit message; it stays. The user-impact seat could not read the flag script (a guard refused it) and finished from an excerpt.
Its open question is settled by reading the script: `prd off` keeps the mirror at `1` on every failed lookup.

### Second escalated round (`28c8c2ea2b`)

`fix-round-cap: escalate escalations=1 cap=2 source=tally shas=39652a4634 post_cap=0`

Fourteen of 14 seats: 0 P1, 2 P2, 23 P3. One seat's model request hung for two hours; it was stopped and resumed once. The fixes get one
verification seat: `fix-round-cap: capped escalations=2 cap=2 source=tally shas=57ec940eef,39652a4634 post_cap=0`.

| Finding | Ids | Fix |
|---|---|---|
| a lost or unsigned pin read as "not published yet, nothing is lost" (P2) | SEC-8, UI3-1, DI4-2 | that case is for a candidate only, and names the new dispatch |
| nothing at the restore step says why the package was deleted (P2) | GH-1, L13 | the deletion is recorded on #14436; step 3 asks first, and an unknown reason goes to the copy from zot; the CLO ruling is named in steps 4 and 5 |
| "no verdict" hid "cannot be read" | D1, AN4-1, DI4-1, PAT-R4-1, SEC-10, GH-2 | order changed; 404 counts only with the owner's token |
| public and tampered at once; evidence overwritten at zot; a published candidate forgotten | AN4-2, SEC-9, UI3-2 | text |
| the image was copied before the new package's visibility was read | L14 | two commands, the reading between them |
| table rows: scan words, `mirror-zot` states, error lines, writers at zot | AN4-3, L15, CQR4-2, PAT-R4-2, PAT-R4-3 | text |
| the build's scan still printed 0 for unmeasured counts | DI4-3 | `error`, as in the watcher |
| Guard B3: image tags, local actions, jobs that inherit `packages: write` | ST-1, ST-2, ST-3 | three closed lists |
| `${X-docker.io}`; broken reads matched by the command word only | TS-10, TD4-1 | rows name the whole call |
| comments, one ledger line | CQR4-1, GH-3 | corrected |

CI on `28c8c2ea2b`: `guards-ruleset` was red because `main` moved to a newer Claude SDK and the gate compares with `main`. This branch changes no
version; taking in `main` clears it.

### Verification after the cap (`319c581816`)

One seat (security-sentinel) read the fix commit `376a3b6b2a` and walked five recovery cases: 0 P1, 1 P2, 3 P3. Both P2s of the round before
are closed. The rules after the cap file a P2 or P3 and do not fix it here: all four are in #14828. Its first item, a missing CLO ruling before
GHCR is written again after a public package was deleted, must be on `main` before the owner is asked for the first `mode=mirror` run.
The CLO ruled the deferral acceptable with that condition, and also before any write to the package by hand (row in `decision-challenges.md`).
