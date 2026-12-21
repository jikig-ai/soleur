---
title: "Tasks: #13199 post-P6 cleanup"
plan: knowledge-base/project/plans/2026-12-21-chore-r2-move-13199-post-p6-pin-cleanup-and-epic-checklist-plan.md
branch: feat-one-shot-13199-r2-account-pin-cleanup
lane: cross-domain
---

# Tasks: #13199 post-P6 cleanup (Ref #13199, never Closes)

## 1. Setup

- [x] 1.1 Confirm no file under `apps/` will be edited (CTO Q1) and no Doppler write runs (CTO Q3).

## 2. Failing tests first (Phase 1)

- [x] 2.1 `plugins/soleur/test/r2-state-move.test.sh`: oracle `S_VALID[8]` -> `populated cloudflare_r2_bucket.cla_evidence`; parity-row message names the bucket; dated re-pin note on the oracle comment (do not repeat the full pin string, AC2 counts it once).
- [x] 2.2 Add the Guard 2 row: index 8 seeded with the pre-P6 shape (two `cloudflare_api_token.cla_evidence_*`, no bucket) -> `refused reason=validator index=8`, 7 PUTs.
- [x] 2.3 Add the literal positive row: hand-written index-8 body (bucket + `null_resource.cla_evidence_object_lock`), `inventory --side soleur` rc 0 and `inventory index=8 key_class=root`, no `refused`.
- [x] 2.4 Run the suite: parity, Guard 2 and positive rows RED against the unchanged wrapper.

## 3. Core implementation

- [x] 3.1 `scripts/r2-state-move.sh` index 8 -> `"populated cloudflare_r2_bucket.cla_evidence"  # 8 apps/cla-evidence/infra/bucket.tf`; dated note at the `SHARED_VALIDATORS` comment.
- [x] 3.2 Confirm no other index pins the bucket.
- [x] 3.3 `plugins/soleur/test/r2-state-move.test.sh` green (last measured 28 s).
- [x] 3.4 `scripts/check-cloudflare-token-drift.sh:134-135` header comment only; leave `:141` and `CF_VERIFY_R2_ACCOUNT`; `scripts/check-cloudflare-token-drift.test.sh` green.

## 4. Live pre-merge gate (read-only)

- [x] 4.1 From the branch: `r2-state-move.sh inventory --group shared --pair tier-a --side soleur` in the documented launch shape -> rc 0, nine `key_class=root` (1-9), one `index=11 key_class=native`, no `refused`.

## 5. Tracking (GitHub writes, no production write)

- [x] 5.1 File the P7 issue from the plan's `## P7 Issue Body`, labels `priority/p3-low,type/chore,domain/operations`; `gh issue edit <P7> --add-blocked-by 14104,14140,14259,14317`.
- [x] 5.2 Replace `#P7_ISSUE` in `epic-13199-body.md`; `grep -c '#P7_ISSUE'` = 0; commit.
- [x] 5.3 Comment on #13199: the verified `cf_r2_account_id` inventory, link to `decision-challenges.md`.
- [x] 5.4 One comment on #14140: re-pin, legacy-side refusal at index 8 (inventory, copy-and-prove, delete-destination), pre-merge inventory result.

## 6. Testing and ship

- [ ] 6.1 CI's required `test` check green on the pushed head.
- [ ] 6.2 PR #14475 body: `Ref #13199`; no closing keyword for #13199 or #14169.

## 7. Post-merge (agent-run GitHub write)

- [ ] 7.1 `gh issue edit 13199 --body-file epic-13199-body.md`; read back and diff straight after; #13199 stays OPEN.

## Operator Holds (not in this PR; carried by the P7 issue)

- Carried to #14482, Operator-authorizes (owner go): `doppler secrets delete CF_R2_ACCOUNT_ID -p soleur -c prd_terraform --yes > /dev/null` (P7, after the Terraform PR's apply).
