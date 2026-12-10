# Tasks — feat-one-shot-13623-census-r2-repoint

Plan: `knowledge-base/project/plans/2026-12-10-chore-census-r2-repoint-plan.md` (Ref #13623, PR #13873).
Hard limits: no Doppler write, no workflow dispatch, no apply, no secret write, no revoke, no token value printed,
never arm auto-merge. `TMPDIR=/var/tmp`.

## 1. Setup

- [ ] 1.1 Read `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md` (`## 2. Facts`,
  `## 9. Origin CA and R2`) and the R2-O4 row of `infra-credential-tiers-8209.md` before editing.

## 2. Core implementation

- [ ] 2.1 Census fence: repoint the `case "$at"` arm to `soleur-r2-account-tokens/prd/CF_API_TOKEN_R2) r2="$u" ;;`.
- [ ] 2.2 Census fence: add `case "$seen" in *" soleur-r2-account-tokens/prd "*) ;; *) stop "config not listed soleur-r2-account-tokens/prd" ;; esac`
  after the `soleur-infra-privileged/prd` listing line (same two-space indent).
- [ ] 2.3 Census fence: rename the stop to `stop "soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is $r2"`.
- [ ] 2.4 (folded into 2.5 after plan review: no separate below-fence sentence.)
- [ ] 2.5 R2 bullet (holder = isolated project; broad copy listed, no value asserted, read failures and the
  `34acd675` scan still apply, absence after R2-O4 not a stop), `## 2. Facts` `bb4a334a` row Holder(s) cell, and Holder-search-scope paragraph (dated append).
- [ ] 2.6 8209 runbook R2-O4 row: append `*Amended 2026-12-10 (#13873): ...*` sentence; nothing else in that file.
- [ ] 2.7 Literal ban: no new text contains the broad path immediately followed by `)`.

## 3. Testing (scratch only)

- [ ] 3.1 Rebuild the stub `doppler`/`curl` harness (plan Phase 2.2); run pre-R2-O4, post-R2-O4, unlisted-project and isolated-`denied` worlds.
- [ ] 3.2 Positive control: the origin/main block stops with `CF_API_TOKEN_R2 is absent` in the post-R2-O4 world.
- [ ] 3.3 Guard Contract rows M1, M3, M4 and harness row H1 behave as stated.
- [ ] 3.4 AC1/AC2 greps; `git grep -qF 'soleur-infra-privileged/prd/CF_API_TOKEN_R2)' HEAD -- <remint runbook>` returns 1.
- [ ] 3.5 `TMPDIR=/var/tmp bash tests/scripts/test-cf-old-login-token-remint-browser.sh` → `0 failed`.
- [ ] 3.6 AC5/AC6 diff-scope checks against `origin/main...HEAD`.

## 4. Ship

- [ ] 4.1 PR body `Ref #13623` (not Closes); leave PR ready for the owner; do not arm auto-merge.
