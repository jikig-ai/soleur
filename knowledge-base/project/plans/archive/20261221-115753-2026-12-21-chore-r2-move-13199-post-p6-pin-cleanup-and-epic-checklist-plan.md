---
title: "chore(infra): #13199 post-P6 cleanup - re-gate the legacy R2 pin to P7, fix the index-8 validator, rewrite the epic checklist"
type: chore
date: 2026-12-21
slug: chore-r2-move-13199-post-p6-pin-cleanup-and-epic-checklist
branch: feat-one-shot-13199-r2-account-pin-cleanup
issue: 13199
closes: none
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# chore(infra): #13199 post-P6 cleanup - re-gate the legacy R2 pin to P7, fix the index-8 validator, rewrite the epic checklist

PR: draft #14475 (already open for this branch; do not open another). PR body uses `Ref #13199` and
`Ref #14140`, never a closing keyword: this PR must not close #13199.

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** 4 (P7 Issue Body, Guard Contract, Implementation Phases, Acceptance Criteria)
**Research used:** the halt gates (4.6, 4.7, 4.8, 4.11 via `scripts/lint-guard-contract.py` rc 0, 4.12;
4.5, 4.9, 4.10, 4.13 and 4.55 not triggered), a name census by id and by name over the repo, and direct
reads of `scripts/r2-state-move.sh` and its suite. The plan-review panel (architecture-strategist,
code-simplicity-reviewer, CTO devex seat) and an advisor consult had already run in this session, so no
second all-agent fan-out was spawned: it would have re-reviewed the same six-file diff.

### Key Improvements
1. The P7 legacy-token list now names every consumer the census found, including
   `test-infra-privileged-tier-census.sh` (`TIER_B_NAMES`, G8 opt-in), the remint bootstrap test seed and the
   `workspaces-luks-header.tf` comment, with the census command to re-run before the P7 PR.
2. Verified the output shapes the ACs assert: `say "inventory$IDX key_class=$1 ..."`
   (`r2-state-move.sh`, the `inventory` say line) and the native line
   `say "inventory index=... key_class=native"`; the duplicate-pin check is the suite's TD4 assertion over
   `dup_pins`.
3. #13505 is tied to the drift-arm retirement: it narrows to the Soleur token at P7.

### New Considerations Discovered
- The suite's census seeds `CF_API_TOKEN_R2` under `soleur-infra-privileged` too, so the P7 Doppler removal
  must check that config (names only) as well as `soleur-r2-account-tokens/prd`.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

P3 to P6 of the R2 move to the Soleur Cloudflare account are merged and receipted. This plan covers
the post-P6 cleanup slice the operator asked for:

1. The legacy R2 account pin (`var.cf_r2_account_id`, its validation, Doppler `prd_terraform`
   `CF_R2_ACCOUNT_ID`, and the token-drift script's `CF_VERIFY_R2_ACCOUNT`).
2. Two read-only status checks on open epic items (leftover state objects; the LUKS restore proof).
3. A rewrite of the #13199 checklist from the receipts.

The consumer grep changed the shape of item 1. `var.cf_r2_account_id` is not unused: it still feeds
three legacy-copy buckets under `prevent_destroy`, so it can be neither retargeted nor deleted with an
unchanged plan. The CTO agent ruled to keep it until P7 (rulings below). What ships in this PR is
small: a stale comment fix in the drift script, one validator re-pin in `scripts/r2-state-move.sh`
that a plan-time read found broken by P6, the epic checklist rewrite, a P7 tracking issue, and
issue comments that record the rulings and the read-only results.

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (measured 2026-12-21) | Plan response |
|---|---|---|
| "Retarget [cf_r2_account_id] to the Soleur account, or delete them where nothing uses them" | Three live consumers: `infra-privileged-environment.tf:123` (`cloudflare_r2_bucket.terraform_state_privileged`), `workspaces-luks-header.tf:43` (`workspaces_luks_header`), `workspaces-luks-header-web.tf:56` (`workspaces_luks_header_web`), all legacy-copy buckets with `prevent_destroy = true` on provider `cloudflare.r2`. `account_id` forces replacement. | Neither is possible with "the terraform plan must show no change". CTO Q1: keep until P7. |
| The variables.tf validation is a stale pin to remove | It is the guard that keeps those three resources on the legacy account until their T+30 deletions. ADR-329's P5 and P6 amendments say the variable, the `cloudflare.r2` alias and the drift script "stay pinned until P7 (cleanup)"; #14259's P7 handoff (CTO P5-5) names the same. | Unchanged in this PR. Its false wording ("where R2 stays", "builds the LUKS header escrow endpoint") is swept at P7 (CTO Q1). |
| `CF_VERIFY_R2_ACCOUNT` can be retargeted or deleted | Load-bearing: `verify_account_for` sends `*R2*` keys (other than `*R2_SOLEUR*`) to the legacy account; the legacy `CF_API_TOKEN_R2` still lives in `soleur-r2-account-tokens/prd` until P7. | Keep; fix only the stale header comment (CTO Q2). |
| Doppler `CF_R2_ACCOUNT_ID` can be deleted now | The variable has no default (ADR-065); deleting the key breaks every plan of `apps/web-platform/infra`. Current value is the legacy id. | P7 act, last, owner go (CTO Q3). Listed under Operator Holds. |
| P7 will "remove the legacy-bucket removed{destroy=false} blocks" | No `removed {}` block for the three legacy buckets exists yet. #14259's handoff says P7 ADDS them (forget) once the deletions verify `KeyCount=0`; the existing tombstones to remove at P7 are `apps/cla-evidence/infra/removed-legacy-tokens.tf` (#14317). | The P7 issue states both acts precisely. |
| "P6 receipt posted on #13199" | No `<!-- r2-move-13199-p6-receipt -->` marker; the P6 completion record is the `p6_step=11` post-cutover verification comment (2026-12-20T21:05Z, `worm=ok`) after the merge at 20:39Z. | The checklist cites that comment. |
| (not in the brief) | `scripts/r2-state-move.sh inventory --group shared --side soleur` now exits 1 with `refused reason=validator index=8`: the index-8 pin names `cloudflare_api_token.cla_evidence_object_write`, which P6 removed from state. #14140's gate (b) would refuse a healthy object. | Re-pin in this PR (CTO Q5). |

## Research Insights

**Premise Validation (Phase 0.6).** Checked: #13199 OPEN (title and body read); P6 merge
`7af5e8a279` is an ancestor of `origin/main` (PR #14284 merged 2026-12-20T20:39Z); #14104, #14140,
#14259, #14317 all OPEN with the earliest dates the brief gives; every follow-up the brief lists
(#14459, #14451, #14209, #14169, #14143, #14142, #13505, #13086, #13475, #7813, #14361) OPEN;
#13201, #13198 OPEN; #14141 CLOSED by P6. Draft PR #14475 is this branch's own (collision precheck:
the only PR naming #13199 is #14475; two foreign `test-all.sh` processes belong to the main checkout,
unrelated). Stale premise: "delete where nothing uses them" (see Reconciliation). ADR corpus check:
the proposed mechanism (remove the pin now) is the alternative ADR-329's P5/P6 amendments sequence to
P7; this plan follows the ADR.

**Property List (Phase 0.6b).**
- P1: No Terraform plan of `apps/web-platform/infra` changes because of this PR.
- P2: The live legacy `CF_API_TOKEN_R2` keeps verifying LIVE in the drift scanner until it is revoked.
- P3: Every comment this PR touches is true after it merges.
- P4: #14140 gate (b) (fresh Soleur-side inventory, every index validator-valid) can pass on a healthy
  bucket and still refuses a swapped index-8 body.
- P5: The #13199 checklist matches the receipts, lists every remaining act with its gate, and the
  issue stays open.
- P6: The re-gated `cf_r2_account_id` item and the rest of P7 have a tracking issue with the full
  inventory, so nothing depends on memory.

**Cut List (Phase 0.6b).**
- Retarget `var.cf_r2_account_id` to the Soleur id → P1 → violated (replace refused by `prevent_destroy`).
- Delete `var.cf_r2_account_id` now via `removed {}` → P1 → violated (3 forgets); P7 already owns it.
- Retarget or delete `CF_VERIFY_R2_ACCOUNT` → P2 → violated.
- Delete Doppler `CF_R2_ACCOUNT_ID` now → P1 → violated (every plan fails).
- Comment corrections under `apps/web-platform/infra/` → P3 → covered by P7 at no extra release (CTO Q1).
- A consumer-inventory test → P6 → covered by `terraform validate` at P7 plus the P7 issue (CTO Q4).

**Value-proposition measurement (0.6c).** Not applicable: no cost or performance claim.

**Read-only checks run at plan time (2026-12-21).**
- Doppler names only: `soleur-r2-account-tokens/prd` holds `CF_API_TOKEN_R2` and
  `CF_API_TOKEN_R2_SOLEUR`; `soleur/prd_terraform` holds `CF_ACCOUNT_ID` (= Soleur id) and
  `CF_R2_ACCOUNT_ID` (= legacy id; both non-secret ids read with `--plain`).
- Soleur-side shared inventory (documented launch shape, Tier-A read pair, `key_prefix=83d6221c`):
  listing is exactly indices 1-9 plus native index 11; no index 10 (`telegram-bridge`), no unknown key,
  every `pii` count 0; `refused reason=validator index=8`, rc 1.
- `terraform state list` on `apps/cla-evidence/infra` (init from this checkout, Tier-A read pair,
  `TF_DATA_DIR` in the scratchpad, removed afterwards): `cloudflare_r2_bucket.cla_evidence`,
  `null_resource.cla_evidence_object_lock`. This is CTO Q5's precondition read.
- AC-M2 (P3, due 2026-12-21): `apply-deploy-pipeline-fix` run 50338978136 (2026-12-18) annotation
  `source=tier_b`, `r2_account_tokens=delivered`.
- Legal checklist item (CLO 2026-12-02): `Jikigai, France` entity read 2026-12-13 present in both
  `compliance-posture.md` and `article-30-register.md`; the three legal docs carry the Cloudflare DPA
  line `verified 2026-12-13` (the remaining `2026-03-19` lines are Stripe's, unrelated).

**Answers to the brief's two open items.**
- Leftover state: the orphan `telegram-bridge/terraform.tfstate` is still in the LEGACY
  `soleur-terraform-state` bucket (P4 step-0 inventory index 10, `key_class=excluded`; the legacy write
  pairs were revoked at the P4 T0, so nothing has deleted it since). It was never copied: the Soleur
  bucket holds no index 10. Its deletion is already in #14140's scope. `pre-cf-account-migration-*`:
  gone, deleted 2026-12-02 (#12931 comment 7357760505); the P4 legacy inventory would have stopped on
  any such key as `unknown` and found none (CTO ruling 2026-12-14 in the archived P4
  `decision-challenges.md`), and today's Soleur inventory found none. A live legacy-side re-read is not
  possible without an owner mint (legacy pairs revoked); #14140 does that read under its own gate.
- LUKS restore from the new bucket: proven at P5. The P5 receipt records `restore_proof=ok` on both
  buckets pre-cutover (staged) and post-cutover (live), each object with `header_restore=ok
  uuid_match=equal passphrase_test=ok neg_control=refused`; runbook
  `r2-soleur-account-move-13199.md` steps 2 and 7 define those proofs. No open item to file.

**Relevant files.**
- `apps/web-platform/infra/variables.tf:586-624` (`cf_account_id`, `cf_r2_account_id`), not edited.
- `scripts/check-cloudflare-token-drift.sh:121-143` header (ACCOUNT BINDING), `:167`, `:1072-1077`, `:1109`.
- `scripts/check-cloudflare-token-drift.test.sh:1130-1175` rows A1-A2c (pin URLs, not comment text).
- `scripts/r2-state-move.sh:83-100` (`SHARED_VALIDATORS`, comment at `:87-88`).
- `plugins/soleur/test/r2-state-move.test.sh:126-143` (`S_VALID`), `:1490-1501` (parity row), `:1785-1830`
  (G8/G15 and `s_val_case` validator rows).
- `apps/cla-evidence/infra/bucket.tf:1`, `removed-legacy-tokens.tf:4-19`.

**Workflows the diff reaches.** `apply-web-platform-infra.yml` (`apps/web-platform/infra/**`) and
`web-platform-release.yml` (`apps/web-platform/**`) are NOT reached: no file under `apps/` is edited.
`infra-validation.yml` runs on the pull request for `scripts/check-cloudflare-token-drift.sh`
(`:128`). CI's test jobs run the two affected suites.

**Institutional learnings applied.**
- `2026-12-14-r2-p3-pilot-leak-free-mint-and-unmeasured-runbook-claims.md`: grep a secret's name and its
  Terraform variable before any revoke or delete; quoted in the P7 hold precondition.
- `2026-12-03-a-comment-only-sweep-of-one-stale-state-needs-the-subject-grep-not-the-edited-lines.md` and
  `2026-07-19-a-false-comment-correction-carried-two-new-false-claims.md`: the drift-script comment fix
  re-reads the whole ACCOUNT BINDING block and every claim the new text makes is checked against code.
- `2026-12-02-a-cleanup-pr-deletes-the-only-check-for-states-nobody-listed.md`: this PR deletes no check;
  it keeps the pin and repairs a validator rather than waiving it.
- `2026-05-11-plan-r6-closes-after-apply-deferral-pattern.md`, `2026-02-22-github-issue-auto-close-syntax.md`:
  `Ref`, never a closing keyword, in the PR body and every commit message.
- `2026-12-14-r2-p4-review-one-cause-three-seats-and-restated-literals.md`: the epic body cites receipts
  by link rather than restating values that can drift.

**CLAUDE.md conventions.** Read before edit; no `git stash`; `Ref #N` for issues that stay open;
production writes need the owner's per-command go; `hr-menu-option-ack-not-prod-write-auth`.

## Stack Skills

- soleur:typescript-node (repo matches via `tsconfig.json`; this plan edits no TypeScript, so nothing to apply)
- soleur:nextjs-react (`stack=nextjs`, `app_dirs=apps/web-platform`; this plan edits nothing under it)

Mastra detector: `stack=none`. No AI chat surface.

## Technical Rulings

All five were ruled by the CTO agent on 2026-12-21; full text in
`knowledge-base/project/specs/feat-one-shot-13199-r2-account-pin-cleanup/decision-challenges.md`.

- **Q1** Ruled by CTO agent, 2026-12-21: keep `var.cf_r2_account_id` and its validation unchanged until
  P7; move all comment corrections under `apps/web-platform/infra/` into the P7 PR - retargeting is a
  refused replace, deleting now is 3 forgets that drop `prevent_destroy` before the T+30 gates, and a
  comment edit there costs a production apply and release for text P7 rewrites.
- **Q2** Ruled by CTO agent, 2026-12-21: keep `CF_VERIFY_R2_ACCOUNT` and the `*R2*` arm; fix only the
  stale header comment; no test change, re-run the suite.
- **Q3** Ruled by CTO agent, 2026-12-21: no Doppler write now; deleting `CF_R2_ACCOUNT_ID` is the last
  P7 act, after the variable is gone.
- **Q4** Ruled by CTO agent, 2026-12-21: no inventory test; record the inventory on #13199 and the P7 issue.
- **Q5** Ruled by CTO agent, 2026-12-21: re-pin `SHARED_VALIDATORS` index 8 to
  `populated cloudflare_r2_bucket.cla_evidence` in this PR, with a Guard 2 row and the suite constant;
  precondition read done at plan time.

## Implementation Phases

### Phase 1: failing test first (index-8 validator)

1. In `plugins/soleur/test/r2-state-move.test.sh`, change the suite oracle `S_VALID` index 8
   (`:141`) to `"populated cloudflare_r2_bucket.cla_evidence"` and the parity row message at `:1501`
   ("8 the cla-evidence token") to name the bucket. Update the oracle comment at `:127-129` with a
   dated P6 re-pin note.
2. Add one Guard 2 row next to G8/G15 (`:1791-1804`): index 8 seeded with the pre-P6 shape (the two
   `cloudflare_api_token.cla_evidence_*` resources, no bucket) is refused with
   `refused reason=validator index=8`, with the PUT count of the members before it (7).
3. Add one POSITIVE row with a literal fixture, not generated from `S_PIN` (advisor consult, 2026-12-21:
   `S_PIN` is derived from the wrapper's `W_VALID`, so every generated index-8 fixture follows the string
   under test and a mistyped pin would still go green). The fixture holds exactly
   `cloudflare_r2_bucket.cla_evidence` and `null_resource.cla_evidence_object_lock` (the live 2026-12-21
   shape, hand-written JSON); `inventory --side soleur` must exit 0 AND print
   `inventory index=8 key_class=root` (a positive line, so an unseeded index 8 or an early exit cannot pass
   it by printing nothing), with no `refused` line. No `bucket.tf` read in the suite: `apps/cla-evidence/infra/`
   is not in the suite's `test-affected-paths.sh` block, so such a check would not run when that file changes
   (plan review, 2026-12-21); the live pre-merge inventory (Phase 2 step 5) ties the pin to real state.
4. Run the suite: the parity row, the new index-8 refusal row and the literal positive row fail against the
   unchanged wrapper (RED).
5. AC2 counts the full pin string once per file: the parity-row message and the oracle comment name the
   bucket without repeating the whole `populated cloudflare_r2_bucket.cla_evidence` string.

### Phase 2: the re-pin

1. `scripts/r2-state-move.sh:98`: `"populated cloudflare_r2_bucket.cla_evidence"  # 8 apps/cla-evidence/infra/bucket.tf`.
2. `scripts/r2-state-move.sh:87-88`: append a dated note: "Re-pinned at P6 (2026-12-21 Tier-A
   `terraform state list` of apps/cla-evidence/infra: the bucket and `null_resource.cla_evidence_object_lock`;
   the two `cloudflare_api_token.cla_evidence_*` resources were forgotten by
   apps/cla-evidence/infra/removed-legacy-tokens.tf). The pre-P6 legacy copy no longer validates at index 8."
3. Confirm no other index pins `cloudflare_r2_bucket.cla_evidence` (the no-shared-pin rule at `:85`).
4. Run `plugins/soleur/test/r2-state-move.test.sh` to green (last measured 28 s, `scripts/suite-durations.tsv:343`).
5. Live pre-merge gate (read-only, advisor consult): from this branch, run
   `inventory --group shared --pair tier-a --side soleur` in the documented launch shape (the plan-time
   command in Research Insights); expect rc 0, nine `key_class=root` lines for indices 1-9, one
   `inventory index=11 key_class=native` line, no `refused`. An rc 1 here costs a fix commit instead of a
   second PR. Post the result once on #14140 (Phase 4 step 4).

### Phase 3: drift-script comment

1. `scripts/check-cloudflare-token-drift.sh:134-135`: replace "where CF_API_TOKEN_R2 is minted and the
   CLA-evidence bucket stays until #13199 P6" with "where the legacy CF_API_TOKEN_R2 is still minted;
   this arm is retired with that token at #13199 P7".
2. Leave `:141` ("the R2 endpoint literal carries the legacy one") as it is: it refers to the verify-endpoint
   id in `CF_VERIFY_R2_ACCOUNT` (`:167`), which is still the legacy id (plan review, 2026-12-21).
3. No code change. Run `scripts/check-cloudflare-token-drift.test.sh` (rows A1-A2c included) to green.

### Phase 4: tracking and records (GitHub writes; no production write)

1. File the P7 tracking issue (title: `infra(r2): #13199 P7 - retire the legacy R2 account leftovers`),
   body from `## P7 Issue Body` below, labels `priority/p3-low,type/chore,domain/operations` (the set #14259
   carries, verified 2026-12-21), then `gh issue edit <P7> --add-blocked-by 14104,14140,14259,14317`
   (flag verified in `gh issue edit --help`).
2. Replace `#P7_ISSUE` in `knowledge-base/project/specs/feat-one-shot-13199-r2-account-pin-cleanup/epic-13199-body.md`
   with the new number and commit it in this PR. The #13199 body itself is edited after merge (Phase 5),
   because it states what PR #14475 did.
3. Comment on #13199 with the verified `cf_r2_account_id` inventory only (CTO Q4); link
   `decision-challenges.md` for the rulings instead of restating them (the read-only answers live in the body).
4. One comment on #14140, next to gate (b): the index-8 re-pin (PR #14475); the pre-merge Soleur-side
   inventory result (Phase 2 step 5); that, because the pre-P6 legacy copy holds the tokens and not the bucket,
   legacy-side `inventory` reports `refused reason=validator index=8` (rc 1; every key is still listed), while `delete-destination` reads the legacy validator only when the Soleur copy is invalid or not newer, `copy-and-prove` refuses a non-empty destination before its per-index loop (into an empty one it would copy indices 1-7 and then refuse at index 8), and `state-meta`, `verify` and the probes never act on the validator's verdict (corrected 2026-12-21 after review), while gate (b) itself is the Soleur-side inventory the re-pin fixes (corrected 2026-12-21: #14140 gate (b) requires every index validator-valid).

### Phase 5: after merge (GitHub write; no production write)

1. `grep -c '#P7_ISSUE' knowledge-base/project/specs/feat-one-shot-13199-r2-account-pin-cleanup/epic-13199-body.md`
   prints 0; re-read every link in the file, then `gh issue edit 13199 --body-file <that file>`.
2. Straight after the edit, read the body back with `gh issue view 13199 --json body --jq .body` and diff it
   against the file (one diff, right after the write).
3. No post-merge inventory re-run: it would run the same script bytes against the same state as the
   pre-merge gate, and #14140 gate (b) takes its own fresh inventory on 2027-01-14 (plan review, 2026-12-21).

## Files to Edit

- `scripts/r2-state-move.sh` (index-8 pin, comment at `:87-88`)
- `plugins/soleur/test/r2-state-move.test.sh` (oracle `S_VALID`, parity row message, one new Guard 2 row,
  one literal positive row)
- `scripts/check-cloudflare-token-drift.sh` (header comment `:134-135`)
- `knowledge-base/project/specs/feat-one-shot-13199-r2-account-pin-cleanup/epic-13199-body.md` (fill `#P7_ISSUE`)

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-13199-r2-account-pin-cleanup/epic-13199-body.md` (created at plan time; the new #13199 body)
- `knowledge-base/project/specs/feat-one-shot-13199-r2-account-pin-cleanup/decision-challenges.md` (created at plan time)

No file under `apps/` is edited (CTO Q1).

## Open Code-Review Overlap

1 open scope-out touches these files: #14169 (two P3s on the same suite block this PR edits).

- **#14169 — Acknowledge.** The brief lists #14169 among the follow-ups to "list on the epic, do not
  work", so this PR does not fold it in (an earlier draft did; plan review, 2026-12-21, found V-4 adds a pin
  on a jq call site P7 deletes, and the brief's scope wins). Phase 1 edits `S_VALID[8]` only and does not
  move the `S_PII_ALLOW` block. #14169 stays open and listed on the epic; P7 retires the suite it names.

## P7 Issue Body

Filed as #14482 on 2026-12-21; the live issue body is the source of truth from then on, and this copy is the
filed text, kept for the record.

```markdown
## What

The last step of #13199. After the four legacy-copy deletions verify `KeyCount=0`, retire everything
that still points at the legacy Cloudflare account (`4d5ba6f096b2686fbdd404167dd4e125`) for R2.

## Blocked by

#14104 (not before 2027-01-13), #14140 (2027-01-14), #14259 (2027-01-15), #14317 (2027-01-19).

## Inventory (verified 2026-12-21 on origin/main d9692fff4d)

Terraform, `apps/web-platform/infra` (one PR; any edit here fires a production push-apply):
- [ ] Forget the three legacy-copy buckets with `removed { lifecycle { destroy = false } }` in a normal
      `.tf` file: `cloudflare_r2_bucket.terraform_state_privileged` (infra-privileged-environment.tf),
      `cloudflare_r2_bucket.workspaces_luks_header` (workspaces-luks-header.tf),
      `cloudflare_r2_bucket.workspaces_luks_header_web` (workspaces-luks-header-web.tf). Check whether the
      push-apply `-target=` list needs the addresses for the forget to plan.
- [ ] Delete `variable "cf_r2_account_id"` and both validations (variables.tf) and `provider "cloudflare" { alias = "r2" }`
      (main.tf). First verify that Terraform can forget the three buckets once the provider configuration
      they were created under is gone; if it cannot, forget them in one apply and delete the alias and the
      variable in a second.
- [ ] tftest lines: `tests/web-hosts-eu-pin.tftest.hcl` (the `cf_r2_account_id` input and the three
      `expect_failures = [var.cf_r2_account_id]` runs), `tests/bastion-jump-locals.tftest.hcl`,
      `tests/jump-holder-role.tftest.hcl`.
- [ ] Suites: `r2-soleur-account.test.sh` (the rule that every bucket outside r2-soleur-account.tf stays on
      `var.cf_r2_account_id`, and its mutation rows), `workspaces-luks-header-web.test.sh` (`account_id` pin),
      `workspaces-luks-header.test.sh` H21.
- [ ] Stale comments to sweep in the same PR (CTO Q1, 2026-12-21): `variables.tf` `cf_account_id`
      description and error message; `main.tf` comments above the `r2` and `r2_soleur` aliases;
      `r2-soleur-account.tf` header ("still point at the legacy account until P5 ... and P6");
      `bastion-identity.tf` ("moves with it at P4").
- [ ] Expected apply: exactly 3 forgets, 0 add, 0 change, 0 destroy.
- [ ] Follow-up to file with that PR: remove the new `removed {}` file and its closed-set pins in
      `terraform-target-parity.test.ts` and G4a once the forgets have applied and settled (the same tombstone
      class as `removed-legacy-tokens.tf`).
- [ ] Pin the forgets as a closed set over every Terraform file loaded, reusing the `FIX B handed` describe in
      `plugins/soleur/test/terraform-target-parity.test.ts` and Guard G4a in
      `tests/scripts/test-infra-privileged-tier-census.sh`, not a search for the labels.
- [ ] Retirement census by id as well as by name: grep the legacy account id `4d5ba6f096b2686fbdd404167dd4e125`,
      the legacy endpoint host and the legacy token's id prefix across `scripts/`, fixtures and population files,
      and run `tests/scripts/test-infra-privileged-tier-census.sh` against the planned forgets. Keep the guards that
      REJECT the legacy id (cla-evidence `variables.tf`, factory-orchestrator `FORBIDDEN_LEGACY_ACCOUNT_ID`).

The legacy R2 token `CF_API_TOKEN_R2` and `var.cf_api_token_r2` (second PR, after the owner acts below):
- [ ] The credential loader demands exactly both token names, so code and Doppler move together:
      `.github/actions/infra-credentials/action.yml` (`R2_NAMES`, the unexpected-keys and missing-keys
      refusals) with `infra-credentials.test.sh`; `scripts/lib/doppler-read.sh` with `doppler-read.test.sh`;
      the `TF_VAR_cf_api_token_r2` lines in `.github/workflows/infra-validation.yml`;
      `tests/scripts/test-break-glass-git-data-refusal.sh`; `r2-account-tokens-project.tf`;
      `scripts/encryption-posture-ledger.json`; `plugins/soleur/skills/admin-ip-refresh/SKILL.md`; the
      `TIER_B_NAMES` list and the G8 opt-in check in `tests/scripts/test-infra-privileged-tier-census.sh`;
      the synthetic `CF_API_TOKEN_R2` seed in `tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`;
      the `var.cf_api_token_r2` comment in `workspaces-luks-header.tf`; the `variable "cf_api_token_r2"`
      declaration in `apps/web-platform/infra/variables.tf`; the three tftest `cf_api_token_r2` inputs
      (`tests/bastion-jump-locals.tftest.hcl`, `tests/jump-holder-role.tftest.hcl`,
      `tests/web-hosts-eu-pin.tftest.hcl`); the G3 row-7 mutation in `r2-soleur-account.test.sh`. The
      `api_token = var.cf_api_token_r2` line in `main.tf` goes away with the `r2` provider alias in the
      Terraform PR. This list is a snapshot (the census returned 20 files on 2026-12-21); the census is the
      authority. Re-run the census first:
      `git grep -l 'CF_API_TOKEN_R2\b\|cf_api_token_r2\b' -- . ':!knowledge-base'` (the `\b` keeps the
      `_SOLEUR` names out) and a names-only read of every Doppler config that may hold the key, since the
      census suite seeds it under `soleur-infra-privileged` as well as `soleur-r2-account-tokens`. Removing the
      Doppler key first makes every push-apply refuse (missing key); dropping the name from code first fails
      the unexpected-keys check. Ship either one PR whose merge is immediately followed by the Doppler
      removal, or a transitional loader that accepts either set.
- [ ] `scripts/check-cloudflare-token-drift.sh`: drop `CF_VERIFY_R2_ACCOUNT` and the `*R2*` arm after
      `CF_API_TOKEN_R2` is out of Doppler and revoked; update test rows A2, A2b, A2c. The `*R2_SOLEUR*` arm
      stays, and #13505 (drift coverage and expiry warning for both R2 tokens) narrows to the Soleur token.

Other surfaces:
- [ ] Retire `scripts/r2-state-move.sh`, `scripts/r2-luks-header-move.sh`, `scripts/r2-cla-evidence-move.sh`,
      their suites under `plugins/soleur/test/`, and their rows in `scripts/lib/test-affected-paths.sh`,
      `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- [ ] Remove `apps/cla-evidence/infra/removed-legacy-tokens.tf` once its forgets have applied and settled (#14317).
- [ ] Note before any legacy-side use of `r2-state-move.sh`: since PR #14475 the index-8 pin is the Soleur bucket, so
      legacy-side `inventory` reports `refused reason=validator index=8` (rc 1; every key is still listed), while `delete-destination` reads the legacy validator only when the Soleur copy is invalid or not newer, `copy-and-prove` refuses a non-empty destination before its per-index loop (into an empty one it would copy indices 1-7 and then refuse at index 8), and `state-meta`, `verify` and the probes never act on the validator's verdict (the pre-P6 legacy copy holds the tokens, not the bucket). Nothing after P6 needs those modes; the script retires here.
- [ ] CLO L5: `[Updated <date>]` brackets in `knowledge-base/legal/compliance-posture.md` and
      `knowledge-base/legal/article-30-register.md`.
- [ ] ADR-329 R2 amendment leaves `adopting`; `model.c4` drops "leaving only the shared legacy R2 pins".

## Order

1. Terraform PR (the list above); its `apply-web-platform-infra.yml` run concludes `success` with exactly
   3 forgets and 0 add, change or destroy.
2. Owner go: `doppler secrets delete CF_R2_ACCOUNT_ID -p soleur -c prd_terraform --yes > /dev/null`.
   Precondition: `git grep -l 'cf_r2_account_id\|CF_R2_ACCOUNT_ID' -- apps .github scripts` on main prints
   exactly `apps/cla-evidence/infra/main.test.sh` and `apps/cla-evidence/scripts/bootstrap-r2-probe.test.sh`
   (the tests that refuse to read the key). Verify: `doppler secrets get CF_R2_ACCOUNT_ID -p soleur -c
   prd_terraform --plain >/dev/null 2>&1` exits non-zero. Rollback, only if the Terraform PR is reverted:
   re-create the key in `soleur/prd_terraform` with the legacy id above (a non-secret account id), on the
   owner's go.
3. Second PR (the legacy R2 token list above), and in the same session, owner go: remove `CF_API_TOKEN_R2`
   from `soleur-r2-account-tokens/prd`
   (`doppler secrets delete CF_API_TOKEN_R2 -p soleur-r2-account-tokens -c prd --yes > /dev/null`: the
   delete prints the remaining secrets, `CF_API_TOKEN_R2_SOLEUR` among them; then confirm
   `doppler secrets get CF_API_TOKEN_R2 -p soleur-r2-account-tokens -c prd --plain >/dev/null 2>&1` now fails), then revoke the token by id. Removing before revoking keeps the
   drift scanner from grading a revoked key that Doppler still lists as DEAD.
4. Retire the move scripts and the drift-script arm (Other surfaces), then the tombstone follow-ups.
5. Shut #13199 (issue close, never a PR keyword), which unblocks #13201 and #13198.

Ref #13199.

Mandated-By: wg-when-deferring-a-capability-create-a
```

## Operator Holds

None for this PR. A hold binds the PR whose plan carries it, and the act below can only run after
this PR merges, so recording it here would block this PR's merge forever (ship
`operator-holds.md` section 1). It is carried to P7 by #14482 (item 2, owner go) and becomes a hold of
the P7 Terraform PR's plan. Recorded here for reference only:

- Carried to #14482, Operator-authorizes (owner go): `doppler secrets delete CF_R2_ACCOUNT_ID -p soleur -c prd_terraform --yes > /dev/null`
  - When: P7, after the P7 Terraform PR (forget the three legacy buckets, delete the variable, its
    validation and the `cloudflare.r2` alias) has merged and its `apply-web-platform-infra.yml` run
    concluded `success` with exactly 3 forgets and 0 add, change or destroy.
  - Precondition: `git grep -l 'cf_r2_account_id\|CF_R2_ACCOUNT_ID' -- apps .github scripts` on main
    prints exactly `apps/cla-evidence/infra/main.test.sh` and
    `apps/cla-evidence/scripts/bootstrap-r2-probe.test.sh` (the tests that refuse to read the key).
  - Rollback, only if the P7 Terraform PR is reverted: re-create the key in `soleur/prd_terraform` with the
    legacy id `4d5ba6f096b2686fbdd404167dd4e125` (non-secret), on the owner's go.
  - Output: `doppler secrets delete` prints every remaining secret of the config on stdout, hence
    `> /dev/null`. Verify with a separate call whose exit code is the answer:
    `doppler secrets get CF_R2_ACCOUNT_ID -p soleur -c prd_terraform --plain >/dev/null 2>&1` exits non-zero.

Deferred, so it does not block marking the PR ready (`wg-block-pr-ready-on-undeferred-operator-steps`):
the P7 issue is its tracker.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A wrong index-8 pin would make
  #14140's pre-delete gate refuse a healthy state (the deletion of stale legacy state copies is
  delayed) or, if it pinned a resource every state holds, accept a swapped cla-evidence state body
  before the legacy copies are deleted. A wrong drift-script edit would only change a comment.
- **If this leaks, the user's data is exposed via:** no new vector. The plan-time reads printed only
  resource addresses, indices, sizes, ETags, serials and lineages, the same fields the P4 receipt
  already published; no state body or credential value entered the session.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the diff moves, reads, writes or deletes no user data and
  changes no production configuration; the only behavioural change is a validator that fails closed.
- `threshold: none, reason: the diff edits a comment and one read-only validator pin in operator
  tooling used before a later, separately gated deletion; it touches no production config, no user
  data path, and a wrong pin refuses rather than admits a body it does not recognise.`

## Observability

```yaml
liveness_signal:
  what: the r2-state-move.sh inventory verdict lines (inventory index=<n>, refused reason=<r> index=<n>) posted on #14140
  cadence: per run - before merge (Phase 2 step 5) and at #14140 gate (b)
  alert_target: the issue comment the operator session posts; a refused line stops the gate
  configured_in: scripts/r2-state-move.sh (say/inventory mode)
error_reporting:
  destination: stdout verdict lines and the exit code of r2-state-move.sh (no Sentry surface; operator tool)
  fail_loud: "refused reason=validator index=8" and exit 1
failure_modes:
  - mode: index-8 pin names a resource the live state does not hold
    detection: inventory prints refused reason=validator index=8 and exits 1
    alert_route: the #14140 gate (b) comment; the gate does not pass
  - mode: the new pin collides with another index's pin
    detection: the suite's no-shared-pin and parity rows in plugins/soleur/test/r2-state-move.test.sh fail in CI
    alert_route: required CI test check on the PR
logs:
  where: GitHub issue comments on #13199 and #14140; CI logs for the suites
  retention: issue comments indefinite; CI logs 90 days
discoverability_test:
  command: grep -c "populated cloudflare_r2_bucket.cla_evidence" scripts/r2-state-move.sh
  expected_output: "1"
```

## Guard Contract

### Guard 1 — r2-state-move.sh shared index-8 validator pin

**Property.** A state body at index 8 (`cla-evidence/terraform.tfstate`) is accepted by `inventory` and
`copy-and-prove`, and its legacy body by `delete-destination`, only if it holds exactly one instance of
`cloudflare_r2_bucket.cla_evidence`, a resource no other index pins. (`verify` and `state-meta` never read
the validator.)

**Assembly.** The chokepoint is the `SHARED_VALIDATORS` array (`scripts/r2-state-move.sh:90-100`), read
only through `set_index` (`:598`) into the slot every mode validates (`O_VALIDATOR` checks at
`:1020`, `:1068`, `:1203`, `:1212`, `:1347`). Its oracle is the suite's `S_VALID` array, compared
element by element (`r2-state-move.test.sh:1490-1501`). The pinned resource must exist in
`apps/cla-evidence/infra/*.tf` with no `count`/`for_each` (`bucket.tf:1`).

**Mutation matrix.**

| # | Mutation (design-derived) | Expected |
|---|---|---|
| 1 | Restore index 8 to `populated cloudflare_api_token.cla_evidence_object_write` in the wrapper only | parity row RED |
| 2 | Seed index 8 with the pre-P6 body (two token resources, no bucket) | new Guard 2 row: `refused reason=validator index=8`, rc 2, 7 PUTs |
| 3 | Pin index 8 to a resource another index pins (for example index 7's `cloudflare_zone.rundevoo_run`) in both wrapper and oracle | the suite's TD4 assertion over `dup_pins` RED |
| 4 | Seed a correct index 8, then a second member (index 9) without its pin | G8 still RED at index 9 after 8 copied (the check does not stop at the first compliant member) |
| 5 | Make `set_index` skip the validator for index 8 (own dispatch) | the new Guard 2 row RED (a body with no bucket is accepted) |

**Harness rows.**
- Suite edit that must go RED: delete the new Guard 2 row's `assert_out "refused reason=validator index=8"`
  line and change its expected rc to 0; the row must then fail against the wrapper (it proves the
  assertion is load-bearing).
- Must-PASS non-canonical input: a hand-written index-8 body holding the bucket plus
  `null_resource.cla_evidence_object_lock` (the live 2026-12-21 shape, two resources, NOT generated from
  `S_PIN`) validates, while the generated canonical fixture holds the pinned resource alone. This row is the
  only one independent of the wrapper's string: generated fixtures follow `W_VALID`.

**Anchor.** The pin and its oracle can both move in one diff, so they prove consistency only. What
outside the commit must also move: the live Soleur-side state, read at plan time with
`terraform state list` (recorded in `decision-challenges.md` Q5), and checked again from the PR branch
before merge (AC11b): nine `key_class=root` lines for 1-9, one `inventory index=11 key_class=native` line,
no `refused`. The literal positive row is the in-suite anchor independent of the wrapper's string.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Remove the legacy R2 account pin (epic item \"cf_r2_account_id\"). Retarget these to the Soleur account 66d4f93f7397f196544e9fe84c3557c2, or delete them where nothing uses them" [brief] | Technical Rulings Q1-Q3; P7 issue | descoped — justification: the consumer grep found three live consumers under `prevent_destroy`; neither retarget nor delete keeps "the terraform plan must show no change" (CTO Q1, re-gated to P7 with a tracking issue) |
| 2 | "the validation in apps/web-platform/infra/variables.tf that forces cf_r2_account_id to be the legacy account" [brief] | Q1; P7 issue Terraform list | descoped — justification: it guards the three legacy-copy buckets until P7 (CTO Q1) |
| 3 | "CF_VERIFY_R2_ACCOUNT and the stale \"bucket stays until #13199 P6\" comment in scripts/check-cloudflare-token-drift.sh, plus its test" [brief] | Phase 3; Q2 | mapped (comment fixed; constant kept and test unchanged per CTO Q2, suite re-run) |
| 4 | "Doppler prd_terraform CF_R2_ACCOUNT_ID (a production write: needs the operator's per-command go — Operator-authorizes)" [brief] | Operator Holds; P7 issue | mapped (hold sequenced to P7, CTO Q3) |
| 5 | "Grep every consumer of cf_r2_account_id / CF_R2_ACCOUNT_ID first; the terraform plan must show no change." [brief] | Research Reconciliation; Files to Edit (no `apps/` file) | mapped |
| 6 | "Keep the guards that REJECT the legacy account (cla-evidence variables.tf, factory-orchestrator FORBIDDEN_LEGACY_ACCOUNT_ID, the tftest fixtures)." [brief] | Files to Edit (none of them touched) | mapped |
| 7 | "is the leftover telegram-bridge state, and any pre-cf-account-migration-* backup, still in the R2 buckets?" [brief] | Research Insights, answers; `epic-13199-body.md` | mapped |
| 8 | "was a LUKS header restore from the new bucket proven at P5? ... If not proven, file it as an open item." [brief] | Research Insights, answers (proven; nothing to file) | mapped |
| 9 | "Rewrite the #13199 checklist from the P3-P6 receipts: tick what is done, and list as open the T+30 deletions, P7 retirement and the follow-ups below." [brief] | Phase 5; `epic-13199-body.md` | mapped |
| 10 | "this PR must NOT close #13199 — use \"Ref #13199\", never \"Closes\"" [brief] | PR line under the title; AC9 | mapped |
| 11 | "The plan must contain an `## Operator Holds` section with the Doppler prd_terraform CF_R2_ACCOUNT_ID change" [parent notes] | Operator Holds | mapped |
| 12 | "The plan must decide (via the CTO agent ...) whether cf_r2_account_id is retargeted to the Soleur account or deleted outright, based on the consumer grep." [parent notes] | Technical Rulings Q1 | mapped (neither: kept until P7) |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/check-cloudflare-token-drift.sh` `:134-135` | asks 3 | asked |
| `scripts/r2-state-move.sh` index-8 pin + comment | — | inferred — justification: found by the read-only inventory ask 7 required; without it #14140 gate (b), a listed open item of ask 9, cannot pass on a healthy object (CTO Q5) |
| `plugins/soleur/test/r2-state-move.test.sh` oracle + Guard 2 row | — | inferred — justification: the suite's parity oracle must move with the pin or the required test check goes red; the new row is the mutation proof (Guard Contract) |
| `epic-13199-body.md` | asks 9 | asked |
| `decision-challenges.md` | asks 12 | asked |
| P7 tracking issue | — | inferred — justification: `wg-when-deferring-a-capability-create-a` requires a tracker for the re-gated ask 1; ask 9 lists "P7 retirement" as open, and the issue is its link |
| Comment on #13199 (inventory only) | — | inferred — justification: CTO Q4 ruled the inventory is recorded there instead of in a test |
| Comment on #14140 (re-pin, pre-merge inventory) | — | inferred — justification: gate (b)'s executor must know the legacy index-8 copy no longer validates (CTO Q5) |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 6 | Estimated changed lines: ~250 (most in the two new spec files)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- AC1: `git diff --name-only origin/main...HEAD -- apps/` prints nothing.
- AC2: `scripts/r2-state-move.sh` and `plugins/soleur/test/r2-state-move.test.sh` each contain
  `populated cloudflare_r2_bucket.cla_evidence` exactly once and no longer contain
  `populated cloudflare_api_token.cla_evidence_object_write`.
- AC3: `bash plugins/soleur/test/r2-state-move.test.sh` passes, including the new index-8 Guard 2 row
  (`refused reason=validator index=8`) and the literal positive row (rc 0 and
  `inventory index=8 key_class=root`); before the wrapper edit, those two rows and the parity row fail.
- AC3b: The PR body carries no closing keyword for #14169 (acknowledged, not folded in).
- AC4: `bash scripts/check-cloudflare-token-drift.test.sh` passes; `git diff origin/main...HEAD --
  scripts/check-cloudflare-token-drift.sh` changes only `#` comment lines, and `grep -n 'until #13199 P6'
  scripts/check-cloudflare-token-drift.sh` prints nothing.
- AC5: `readonly CF_VERIFY_R2_ACCOUNT="4d5ba6f096b2686fbdd404167dd4e125"` and the `*R2*)` arm are unchanged.
- AC6: `apps/web-platform/infra/variables.tf`, Doppler `prd_terraform` and every legacy-reject guard
  (cla-evidence `variables.tf`, factory-orchestrator `FORBIDDEN_LEGACY_ACCOUNT_ID`, the tftest fixtures)
  are untouched (AC1 covers the files; no Doppler write runs; the read pair's `doppler run` is a read).
- AC7: CI's required test check is green on the pushed head.
- AC8: The P7 tracking issue exists with the body above and is marked blocked by #14104, #14140, #14259, #14317.
- AC9: The PR body and every commit message contain `Ref #13199` and no closing keyword followed by
  `#13199` (`gh pr view 14475 --json body`, `git log origin/main..HEAD --format=%B`).
- AC10: `epic-13199-body.md` on the PR head has `grep -c '#P7_ISSUE'` = 0 and lists #14169 among the open
  follow-ups.
- AC11: Comments posted: #13199 (the `cf_r2_account_id` inventory) and one on #14140 (re-pin, legacy-side
  refusal, pre-merge inventory result).
- AC11b: Run from the PR branch before merge (Phase 2 step 5): the Soleur-side inventory exits 0 with
  nine `key_class=root` lines for indices 1-9, one `inventory index=11 key_class=native` line and no `refused`.

### Post-merge (agent-run GitHub write; no production write)

- AC12: #13199's body equals `epic-13199-body.md` (read back and diffed straight after the edit, Phase 5).
- AC13: #13199 is still OPEN after the merge.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled Q1-Q5 (Technical Rulings). Infrastructure stays as is until P7; the only
behavioural change is the index-8 validator re-pin in operator tooling, verified against the live state
before the edit.

No Product/UX surface: no UI file in Files to Edit or Files to Create. Legal: the PR changes no legal
document or processing; the epic checklist only ticks the CLO 2026-12-02 item on evidence already merged
(checked at plan time). Encryption posture: no new store or connection, and no `.tf`, migration,
cloud-init or compose file in the file lists. Infrastructure (IaC): no new infrastructure; the Doppler
delete is an existing key's P7 retirement, held for the owner. Architecture: no new decision; this plan
follows ADR-329's P5/P6 amendments (pins stay until P7), and `model.c4`'s Cloudflare description
("leaving only the shared legacy R2 pins (var.cf_r2_account_id, cloudflare.r2) for #13199 P7 cleanup")
stays accurate. GDPR gate: no regulated-data surface; the issue comments publish only metadata already
published in the P4 receipt.

## Test Scenarios

- T1: `bash plugins/soleur/test/r2-state-move.test.sh` - parity row and new index-8 row fail before
  Phase 2, pass after; every pre-existing row stays green.
- T2: `bash scripts/check-cloudflare-token-drift.test.sh` - unchanged result before and after Phase 3.
- T3: `git diff origin/main...HEAD -- scripts/check-cloudflare-token-drift.sh | grep '^[+-][^+-]' | grep -v '^[+-]#'`
  prints nothing (comment-only diff).
- T4 (pre-merge, read-only): the Phase 2 step 5 Soleur-side inventory, rc 0.

## Dependencies & Risks

- The pre-P6 legacy copy of index 8 no longer validates (accepted by CTO Q5; #14140's delete uses a listing).
- False sentences in `apps/web-platform/infra` stay until P7 (CTO Q1 dissent); the P7 issue lists them.
- Red main on "Tenant integration (dev-Supabase)" predates this work (operator note); not ours.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- Do not edit any file under `apps/` in this PR: it would fire `apply-web-platform-infra.yml` and the
  release (CTO Q1).
- No closing keyword next to `#13199` anywhere: PR title, body, and commit messages (squash-merge carries them).
- `doppler secrets delete` prints every remaining secret of the config: the P7 hold carries `> /dev/null`.
- Never print a state body or a credential: run `r2-state-move.sh` only in the launch shape its `--help`
  prints, and `terraform state list` only (never `state pull` or `show`).

## References

- #13199 receipts: P2 7419418531, P3 7683540848, P4 7735619195, P5 7784970575, P6 7894529462 (issue comments).
- ADR-329 amendments (P4, P5, P6 sections).
- Runbook `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`.
- T+30 issues #14104, #14140, #14259, #14317.
