# Tasks: AC14 monitor baseline (Ref #12911)

lane: cross-domain
Plan: knowledge-base/project/plans/archive/20261201-094138-2026-12-01-chore-sentry-uptime-ac14-monitor-baseline-plan.md

## 1. Core Implementation

- [x] 1.1 Append the two monitor names to `BETTERSTACK_MONITORS` in `apps/web-platform/infra/cutover-verify.sh` (AC1)
- [x] 1.2 Delete the now-false "NOT listed yet" comment sentence (AC2)
- [x] 1.3 Regenerate `cutover-monitor-baseline.txt` with the script's capture command under `doppler run -p soleur -c prd_terraform` (AC3, AC4)

## 2. Testing

- [x] 2.1 `bash -n` and both `www-apex-canonicalizer` suites (AC2, AC5)
- [x] 2.2 Diff-scope check (AC6)

## 3. Ship

- [ ] 3.1 PR body with `Ref #12911`, capture output; mark ready; do not arm auto-merge (AC7)
- [ ] 3.2 Arm only after the hold probe prints a `deploy=success` line (AC8)
- [ ] 3.3 After merge: comment AC14 on #12911 with cited rows; leave it open (AC7)
