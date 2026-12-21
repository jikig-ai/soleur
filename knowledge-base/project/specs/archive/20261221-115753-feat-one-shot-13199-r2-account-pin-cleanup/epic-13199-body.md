## What

Move the five R2 buckets from the legacy Cloudflare account to the Soleur account. ADR-329 decided R2 stays on the legacy account (option C rejected for risk, "for no user-visible benefit"). Closing that account reverses the decision, so the ADR amendment comes first.

Do not start any write before #12931 Phase 3 step 6 is recorded green and its freeze has lifted.

## Inventory (read 2026-11-30)

| Bucket | Objects | Bytes | Object lock |
|---|---|---|---|
| `soleur-terraform-state` | 10 | 1,898,511 | none |
| `soleur-terraform-state-privileged` | 1 | 6,357 | none |
| `soleur-workspaces-luks-header` | 2 | 33,554,432 | none |
| `soleur-workspaces-luks-header-web` | 1 | 16,777,216 | none |
| `soleur-cla-evidence` | 27 | 49,933 | 10-year age lock, whole bucket |

## Status (rewritten 2026-12-21 from the P3 to P6 receipts)

All five buckets are live on the Soleur account (`66d4f93f7397f196544e9fe84c3557c2`). The legacy account (`4d5ba6f096b2686fbdd404167dd4e125`) keeps read-only stale copies until the four dated deletions below, then P7 retires the leftovers. This issue stays open until P7 is done.

## Work

### Done

- [x] Amend ADR-329 (CTO). Dated amendment sections in `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`: the target amendment, then one per phase from P3 to P6.
- [x] P1 guard: `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, PR #13291 (`524bec542c`). Its `LIVE` list is now empty: no Terraform backend, remote-state reader or generator names the legacy endpoint.
- [x] P2: the three target buckets on the Soleur account, PR #13416 (`a74035757c`). [Receipt](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7419418531).
- [x] Legal ruling on `soleur-cla-evidence` before any copy (CLO): [ruling](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7279103731); P6 CLO rulings L6-1 to L6-5b; `knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md`.
- [x] Legal checklist item ([CLO, 2026-12-02](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7360880788)): Soleur-account contracting entity read `Jikigai, France` on 2026-12-13 (CLO L6-1), recorded on the Cloudflare rows of `compliance-posture.md` and `article-30-register.md`; the Cloudflare "DPA self-executing via Self-Serve Agreement" date is `verified 2026-12-13` in `docs/legal/gdpr-policy.md`, `privacy-policy.md` and `data-protection-disclosure.md`.
- [x] Terraform state, P3 (git-data root-key state, `soleur-terraform-state-privileged`): PR #14068 (`0c0881807e`). [Receipt](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7683540848).
- [x] Terraform state, P4 (the nine shared roots, including `apps/keyward/infra`; `factory-orchestrator` was already native): PR #14137 (`b6a9003d69`), per-object digest, serial and lineage match, exact baseline plans. [Receipt](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7735619195).
- [x] `pre-cf-account-migration-*` backup: deleted 2026-12-02 (#12931 comment 7357760505). The P4 step-0 legacy inventory found no key outside the copy set and `telegram-bridge` (0 unknown), and a read-only Soleur-side inventory on 2026-12-21 lists only indices 1-9 and the native key.
- [x] LUKS header backups: copied and digest-checked, endpoint and keys repointed, P5 PR #14210 (`a92e3038b1`). A LUKS header restore from the new buckets is proven: `restore_proof=ok` on both buckets before cutover (2026-12-16T12:08Z) and after it (2026-12-16T20:30Z), with `luksHeaderRestore`, UUID match, passphrase test and a refused negative control on every object. [Receipt](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7784970575).
- [x] CLA evidence bucket, P6: PR #14284 (`7af5e8a279`), 10-year Lock Rule `worm=ok`, live config `soleur-cla-evidence-prd,prd_cla`. [Post-cutover verification](https://github.com/jikig-ai/soleur/issues/13199#issuecomment-7894529462).
- [x] Other consumers: `provision-cloudflare.sh`, `provision-doppler.sh` and `provision-github.sh`, the backends and the sentry remote-state read name the Soleur account since P4; the CLA workflows and scripts since P6. What still names the legacy account on purpose is listed under P7.
- [x] P3 AC-M2: `apply-deploy-pipeline-fix` run 50338978136 (2026-12-18) annotated `source=tier_b` and `r2_account_tokens=delivered`.

### Open: dated deletions of the legacy copies (each needs an owner mint, a typed go and a token delete afterwards; see that issue's Gate)

- [ ] #14104: the legacy copy of the git-data root-key state. Not before 2027-01-13.
- [ ] #14140: the legacy copies of the nine shared states and the orphan `telegram-bridge/terraform.tfstate` (never copied to the Soleur bucket). Not before 2027-01-14.
- [ ] #14259: the legacy LUKS header copies, both buckets. Not before 2027-01-15.
- [ ] #14317: the legacy CLA evidence copy (Lock Rule override, CLO-gated). Not before 2027-01-19.

### Open: P7 retirement (after all four deletions)

- [ ] #14482 holds the full inventory and the order (Terraform forget PR, Doppler `CF_R2_ACCOUNT_ID` delete, legacy R2 token PR plus Doppler removal and revoke, script retirement). `cf_r2_account_id` is re-gated there (Ruled by CTO agent, 2026-12-21): it still feeds the three legacy-copy buckets under `prevent_destroy`, so it cannot be retargeted or removed with an unchanged plan before their deletions.

### Open follow-ups (tracked separately, not blocking P7 unless their issue says so)

#14459, #14451, #14209, #14169, #14143, #14142, #13505, #13086, #13475, #7813, #14361.

PR #14475 re-pinned `scripts/r2-state-move.sh` index 8 to `cloudflare_r2_bucket.cla_evidence` (P6 had forgotten the token the old pin named, so #14140's gate (b) would have refused a healthy state) and fixed the token-drift script's stale header comment. Since then legacy-side `inventory` reports `refused reason=validator index=8` (rc 1; every key is still listed), while `delete-destination` reads the legacy validator only when the Soleur copy is invalid or not newer, `copy-and-prove` refuses a non-empty destination before its per-index loop (into an empty one it would copy indices 1-7 and then refuse at index 8), and `state-meta`, `verify` and the probes never act on the validator's verdict.

## Done when

- [x] Every live consumer reads the Soleur account (P3 to P6).
- [x] Plans are unchanged across each cutover (the receipts above).
- [x] A LUKS header restore is proven from the new bucket (P5).
- [x] The legal ruling on the evidence bucket is applied (P6).
- [ ] No legacy endpoint or account id remains outside archived documents and the guards that reject it on purpose (P7: the move scripts, the drift script and the `cf_r2_account_id` validation in `apps/web-platform/infra/variables.tf` name it until then).

Closing this issue unblocks #13201 (close the legacy account) and #13198.

Mandated-By: wg-when-deferring-a-capability-create-a
