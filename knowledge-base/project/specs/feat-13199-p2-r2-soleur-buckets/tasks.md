# Tasks — feat-13199-p2-r2-soleur-buckets

Plan: `knowledge-base/project/plans/2026-12-02-feat-r2-soleur-account-buckets-p2-plan.md`
Issue: Ref #13199 (P2), Ref #12931. Draft PR #13416. Never `Closes`.

## Phase 0 — Pre-flight (read-only)

- [ ] 0.1 Working tree clean on `feat-13199-p2-r2-soleur-buckets`.
- [ ] 0.2 Tier-B name check + single-line full-match shape check (python one-liner printing 0/1) for `CF_API_TOKEN_R2_SOLEUR` (value never printed); else record `unverified locally` citing #13199 comment 7358108628.

## Phase 1 — Guards first (RED)

- [ ] 1.1 Write `apps/web-platform/infra/r2-soleur-account.test.sh` (Guard 1: sibling `block_of`/`attr` helpers, mutation rows 1-9, must-PASS H2, floor) → RED.
- [ ] 1.2 Add drift-scanner test row A2c → RED.
- [ ] 1.3 Add `infra-credentials.test.sh` fixture key and the row-3 `TF_VAR_cf_api_token_r2_soleur` assertion.
- [ ] 1.4 After 2.1, run `lint-encryption-posture.py --repo-sweep` → RED (unledgered stores).

## Phase 2 — Implementation (GREEN)

- [ ] 2.1 `r2-soleur-account.tf` (3 buckets, WEUR caveat, `prevent_destroy`); `main.tf` alias `cloudflare.r2_soleur`; `variables.tf` `cf_api_token_r2_soleur` + `cf_account_id` description.
- [ ] 2.2 `apply-web-platform-infra.yml`: three `-target=` lines in the default push-apply block.
- [ ] 2.3 `infra-validation.yml`: placeholder printf + `--preserve-env` entry; stale comments (four→five, two→three, four→five, "40 chars of [a-z0-9]" → provider rule).
- [ ] 2.4 `web-hosts-eu-pin.tftest.hcl`: 40-char dummy.
- [ ] 2.5 `encryption-posture-ledger.json`: three rows (`does_not_defend`: token = read/write/delete on all Soleur-account R2 via derived S3 creds; re-evaluate at cutover).
- [ ] 2.6 Census `TIER_B_NAMES` += `CF_API_TOKEN_R2_SOLEUR`.
- [ ] 2.7 Drift scanner `*R2_SOLEUR*` arm before `*R2*` + header comment.
- [ ] 2.8 Runbook `infra-credential-tiers-8209.md` Tier-B list; `admin-ip-refresh` SKILL.md credential list (File 14).
- [ ] 2.9 Raise drift-test floor (126 → 127) and `MIN_ASSERTIONS` (175 → 176), dated comments.
- [ ] 2.10 Run Guard 2 mutation rows 1-4 once as scratch mutations; record results in the PR body.

## Phase 3 — Local verification

- [ ] T1-T11, T13-T15 from the plan's Phase 3 table, output bounded (T5: 15 tftest runs).

## Phase 4 — Go evidence (read-only)

- [ ] 4.1 Push first; run the Phase 4 script as one invocation with the scratchpad path (set -euo pipefail, `timeout 480` + tool timeout >= 600000 ms, TF_LOG* unset, `doppler run --no-fallback`, EXIT-trap deletion, boxed-error filter, plan exit code, jq-only extraction, evidenced head SHA).
- [ ] 4.2 Record `Plan: 3 to add, 0 to change, 0 to destroy`, three `create` on `cloudflare.r2_soleur`, account `66d4f93f` — or `fallback evidence: <reason>`.

## Phase 5 — Blast-radius read

- [ ] 5.1 Read latest web-platform drift comment on #10835; `grep -F` against the default `-target=` block + one-hop `git grep`; name `registry-host-replace-dispatch.yml`; one PR-body line; re-read at go time.

## Phase 6 — Follow-ups and PR body

- [ ] 6.1 Re-check duplicates, then file ONE issue: Tier-B drift-scanner coverage of `CF_API_TOKEN_R2` + `CF_API_TOKEN_R2_SOLEUR`, #13086 `expires_on` AC, milestone Post-MVP / Later, "Re-evaluate by 2027-02-01".
- [ ] 6.2 Comment on #13086 noting the 2027-03-02 expiry.
- [ ] 6.3 PR body: production-mutation first line; `Ref #13199`, `Ref #12931`; Go evidence + head SHA; blast-radius line; same-names note; follow-up issue; go command `gh pr merge 13416 --squash`.
- [ ] 6.4 `gh pr ready 13416` and stop: no `--auto`, no merge.

## Operator holds (never agent-run)

- Merge of #13416 (= the apply) only on the owner's typed go naming `gh pr merge 13416 --squash`; the agent then checks the PR head equals the evidenced SHA and runs that command byte-identical.
- No auto-merge, no `terraform apply`, no dispatch, no Doppler/Cloudflare/GitHub-secret writes.
