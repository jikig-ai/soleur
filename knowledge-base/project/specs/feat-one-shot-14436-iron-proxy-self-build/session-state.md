# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md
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
- class=public-copy-allow-list round=1 class-fix=landed run-time-binding=n/a — `INJECTOR_ACTIONS` in Guard B3
- class=dockerfile-reviewed-lines round=1 class-fix=landed run-time-binding=n/a — `DOCKERFILE_LINES` in Guard B1
- class=step-fields-pinned round=1 class-fix=landed run-time-binding=n/a — `stepProblems` compares ids and repeated steps
- class=package-write-allow-list round=1 class-fix=landed run-time-binding=n/a — `PACKAGE_WRITERS` in Guard B3
