---
lane: single-domain
plan: knowledge-base/project/plans/2026-12-01-chore-bastion-rehearsal-m2-without-live-archive-plan.md
---

# Tasks: feat-one-shot-13286-bastion-m2-hermetic

## 1. M2 (red first)

- [ ] 1.1 `assert_M2`: `eacces80` helper, its offline row and the attribution assertion; fatal narrowed to `apt_update,apt_install`; `ROW_CASES[M2]` 5
- [ ] 1.2 Run `BRH_ROWS=M2`, record the red for the PR body
- [ ] 1.3 `boot_once`: `ip rule` for `M2|B2`, failure writes `f/harness` and returns 1
- [ ] 1.4 `fact rules 'ip rule show'`; B2's status assertion requires the rule and its label names it
- [ ] 1.5 `flush_row`: `[ "$ROW" = M2 ] && stg=designed`
- [ ] 1.6 Offline decline self-test after `reprobe()` (F1 declined, M2 failed)

## 2. Fixture build

- [ ] 2.1 `recipe/https.sources` (trailing slash kept) and `recipe/apt-https.conf` in `write_helpers`, both in the `IMG_MIN` hash
- [ ] 2.2 Host CA bundle copied dereferenced; modes for `_apt`; not hashed
- [ ] 2.3 `APT_CONFIG` exported inside both `bash -c`; `/recipe` mounted in the cloud build
- [ ] 2.4 `apt-config` check in both builds, exit 94
- [ ] 2.5 `APT_BUDGET_S=270`, `BUILD_CAP_S=300`

## 3. Counts and text

- [ ] 3.1 `STATIC_CASES` 83, `MIN_CASES` 139 and its comment
- [ ] 3.2 Header: ROWS entry, one divergence row
- [ ] 3.3 `infra-validation.yml` comment only

## 4. Verification

- [ ] 4.1 shellcheck, the six sibling suites
- [ ] 4.2 Full local PASS (139) from a cold build; `BRH_ARCHIVE_PIN=192.0.2.1 BRH_ROWS=M2` green with cached images
- [ ] 4.3 Both Guard Contract matrices on a scratch copy
- [ ] 4.4 CI job PASS with no skipped row

## 5. Merge and close-out

- [ ] 5.1 PR body: `Closes #13286`; `Ref #12867`, `Ref #9421`, `Ref #12008`
- [ ] 5.2 One commit body line exactly `[skip-web-platform-apply]`; AC10 checks before queueing
- [ ] 5.3 AC11 read-back; AC12 comment on #12867
