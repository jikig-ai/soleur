---
title: "Counsel review audit — PR #14722 (Ref #12158): the unused Inngest arm token leaves the Terraform config; Article 30 register PA-13 (g)(13) and one encryption-posture ledger row amended"
type: counsel-review
date: 2026-12-26
issue: 12158
pr: 14722
related: [10390, 11817, 12229, 13790, 14331, 14370, 14388, 14686]
status: SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)
signed_off_at: 2026-12-26
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "4cad539a024332263dfeacb986bb287817aea734"
merge_base: "003294080eb09bc8a1ef54b8bf8d744ec99b08aa"
disposition: "DISCHARGED for the merge of PR #14722 (void if unmerged). No in-PR condition. This is not a record that the token is revoked: that record is the apply result to be logged on #12158."
brand_survival_threshold: single-user incident
re_evaluation_triggers: "1. The apply that follows the merge fails, is skipped, or logs anything other than the destroy of doppler_service_token.inngest_arm_write, OR 2. PR #14722 is reverted, or the arm token is declared again, OR 3. a later commit in PR #14722 changes either sentence, or the set of tokens on soleur-inngest/prd, OR 4. any sign that the token, or a value read with it, was used by someone else: breach triage starts at once, OR 5. external counsel: the first arms-length user, a data subject outside the EEA, or a customer in a regulated industry"
---

# Counsel review audit — PR #14722 (#12158)

Internal CLO-agent attestation. It is draft material, not legal advice, and no outside counsel has reviewed it.

**Scope.** The PR deletes two Terraform blocks: `doppler_service_token.inngest_arm_write` and `github_actions_secret.doppler_token_inngest_arm`. The apply that the merge starts is meant to destroy both. Until that apply has logged the destroy, the token is live, and nothing here says otherwise. The legal diff is two dated markers, one in the Article 30 register and one in the encryption-posture ledger. No public legal document changes. The review read both markers against the code and re-checked rulings L1, L2 and L3 (`decision-challenges.md` in the spec folder `feat-one-shot-12158-arm-token-revoke`).

## Artifact 1 — Article 30 register, PA-13 (g)(13), marker of 2026-12-26

**File:** `knowledge-base/legal/article-30-register.md`

| Statement | Checked against | Result |
|---|---|---|
| It supersedes the arm token as a writer "in the original sentence and in (ii) above" | the same item: both places name the arm token as able to write the Doppler copy | True. No other place in the register names it |
| It takes effect only once #12158 logs that the apply following the merge destroyed the token; until then the list stands | `apply-web-platform-infra.yml`: a push to `main` that touches the infra folder starts the apply; both `-target` lines are kept, so a block gone from config is planned as a destroy; without `[ack-destroy]` the apply stops | True, and correctly conditional. A merge whose apply stops leaves the list in force |
| From that apply the token "can no longer read or write `soleur-inngest/prd`" | the deleted block: `access = "read/write"`, on that one config | True once the condition is met. Losing "read" matters too: a Doppler token reads the whole config, passphrase included |
| "The other writers named in (ii) are unchanged" | `inngest_cutover_write` and `inngest_flip` are both `read/write` and only comments near them change; `DOPPLER_TOKEN_TF` and the `DOPPLER_TOKEN_INFRA_PRIVILEGED` route are untouched, and #13790 is open | True |
| `inngest-boot` is not a writer (from (ii), relied on here) | `doppler_service_token.inngest`: `access = "read"` | True |
| "The passphrase is not rotated by this change" | `inngest-redis-luks.tf` is not in the diff; `random_password.inngest_redis_luks` and `doppler_secret.inngest_redis_luks_key` carry `prevent_destroy` | True |
| "the revoke does not undo any earlier read of it" | follows from the line above | True |
| "The residuals in this item stand" | the volume, the passphrase copies, the system disk and the missing restore capability are untouched | True |

The marker names writers only. It does not claim to list who can still **read** the config, and it should not be read that way. From the code, the readers left after the destroy include the writers above, `inngest-boot` and the read-only `inngest_flip_read`. The keys of the declared tokens, and the passphrase itself, also sit in Terraform state that pull-request jobs can read, until #14331.

**Verdict:** approved.

## Artifact 2 — Encryption-posture ledger, row `hcloud_volume.inngest_redis_luks`

**File:** `scripts/encryption-posture-ledger.json`, field `does_not_defend`

| Statement | Checked against | Result |
|---|---|---|
| Same condition, same token, same scope as Artifact 1 | Artifact 1 | True, and the two agree |
| "the list above" | the 2026-12-22 marker directly before it, which names the arm token, `inngest-cutover-write`, `DOPPLER_TOKEN_TF`, the `DOPPLER_TOKEN_INFRA_PRIVILEGED` route and `inngest-flip` | True. Both read/write tokens that stay in config are in it |
| The passphrase is not rotated, and an earlier read is not undone | as in Artifact 1 | True |

`scripts/lint-encryption-posture.py` passes at the reviewed head.

**Verdict:** approved.

## Artifact 3 — Legal records left unchanged

- **`compliance-posture.md`.** The row on the destroyed plaintext backstop still names the arm token as a writer. Its 2026-12-22 marker sends the reader to PA-13 (g)(13) for the current writers, so the new marker is found from there. No change needed.
- **`2026-12-counsel-review-14388.md`.** It says the arm token is read/write. That was true on its date. No change needed.
- **Public documents** (`docs/legal/` and its mirrors). A search found no mention of the arm token. No change needed, and `TC_VERSION` is unchanged.

**Verdict:** no change needed.

## Earlier rulings, re-checked

| Ruling | Result |
|---|---|
| L1: one conditional marker in PA-13 (g)(13), no edit after the apply | Stands. The marker switches on by itself through the record on #12158, so that record must exist and must name `doppler_service_token.inngest_arm_write`, the run, and the result |
| L2: no change to `compliance-posture.md` or to the dated audit | Stands. See Artifact 3 |
| L3: no notification, impact assessment or outside counsel for removing a credential | Stands. **This is not a finding that the token was never misused.** This review did not look at access logs and makes no breach determination |

## Legal assessment

- **Lawful basis.** Does not arise: no processing starts, stops or changes purpose.
- **Retention.** Does not arise: no personal data is kept for longer or shorter.
- **Art. 6(1)(f) balancing.** Does not arise: no new interest is relied on.
- **Security (Art. 32).** Improved once the destroy is logged: one idle read/write credential fewer. Not improved before that.

## Residuals

- Until the destroy is logged, anyone who can push a branch can read the arm token from the repo secret, and with it read and change the config.
- The passphrase, the database connection string and the signing keys are not rotated. Someone who read them earlier still holds them.
- Terraform state stays readable from pull-request jobs until #14331. The revoke closes one path to the passphrase, not all of them.
- The system-disk leg of (g)(13) stays open and not accepted, with its review due by 2027-03-13.
- A revert of PR #14722 mints a new read/write token. Both markers would then mislead, and must be corrected in the revert itself.

## What this review did not check

- No apply, plan, Doppler or GitHub secret was run or read. Whether the token exists today rests on the record of 2026-12-26 on #12158.
- That destroying the resource makes Doppler refuse the key at once was not tested. It rests on how the provider works.
- Access logs, and any past use of the token, were not reviewed.
- The plan file was read for its User-Brand Impact section only, while another process was editing it.

## Sign-off

| Reviewer | Date | Channel | Sign-off | Comment |
|---|---|---|---|---|
| CLO agent (Soleur-as-tenant-zero v1; not outside counsel) | 2026-12-26 | ship counsel-review gate, PR #14722 | Yes | DISCHARGED for the merge of PR #14722 (void if unmerged). Not a record of the revoke |
