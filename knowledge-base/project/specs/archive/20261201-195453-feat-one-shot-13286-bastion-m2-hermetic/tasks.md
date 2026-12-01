---
lane: single-domain
plan: knowledge-base/project/plans/2026-12-01-chore-bastion-rehearsal-m2-without-live-archive-plan.md
---

# Tasks: feat-one-shot-13286-bastion-m2-hermetic

## 1. M2 (red first)

- [x] 1.1 `assert_M2`: `eacces80` helper, its offline row and the attribution assertion; fatal narrowed to `apt_update` (review amendment); `ROW_CASES[M2]` 5
- [x] 1.2 Run `BRH_ROWS=M2`, record the red (`/var/tmp/brh13286/red.log`)
- [ ] 1.2b Put the red in the PR body (AC5)
- [x] 1.3 `boot_once`: `ip rule` for `M2|B2`, failure writes `f/harness` and returns 1
- [x] 1.4 `fact rules` (review: `ip route get` for the archive's port 80, `closed80`, also checked at every boot); B2's status assertion requires it
- [x] 1.5 `flush_row`: `[ "$ROW" = M2 ] && stg=designed`
- [x] 1.6 Offline decline self-test after `reprobe()` (review: `_decline`, seven cases: F1 and B2 declined, M2 failed)

## 2. Fixture build

- [x] 2.1 `recipe/https.sources` (trailing slash kept) and `recipe/apt-https.conf` in `write_helpers`, in the `IMG_MIN` hash with `https-check.sh`, `lib/apt-bounded.sh` and `declare -f build_images` (review); one stanza (CTO row 9)
- [x] 2.2 Host CA bundle copied dereferenced; modes for `_apt`; not hashed
- [x] 2.3 `APT_CONFIG` exported inside both `bash -c`; `/recipe` mounted in the cloud build
- [x] 2.4 `https-check.sh` in both builds, exit 94; review hardened it (exact values, reasons, verify-off via apt's own boolean parse)
- [x] 2.5 `APT_BUDGET_S=270`, `BUILD_CAP_S=300`

## 3. Counts and text

- [x] 3.1 `STATIC_CASES` 87, `MIN_CASES` 143 (review added the job-timeout, TLS-fault, deleted-predicate and https-check rows) and its comment
- [x] 3.2 Header: ROWS entry, one divergence row
- [x] 3.3 `infra-validation.yml` comment only

## 4. Verification

- [x] 4.1 shellcheck, the six sibling suites
- [x] 4.2 Full local PASS (143) from a cold build; `BRH_ARCHIVE_PIN=192.0.2.1 BRH_ROWS=M2` green with cached images
- [x] 4.3 Both Guard Contract matrices on a scratch copy
- [ ] 4.4 CI job PASS with no skipped row

## 5. Merge and close-out

- [ ] 5.1 PR body: `Closes #13286`; `Ref #12867`, `Ref #9421`, `Ref #12008`
- [ ] 5.2 One commit body line exactly `[skip-web-platform-apply]`; AC10 checks before queueing
- [ ] 5.3 AC11 read-back; AC12 comment on #12867
