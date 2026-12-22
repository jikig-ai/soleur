---
title: "Counsel review audit — #14388 / #8620 (Inngest host system disk): Article 30 register PA-13 (g)(13) and PA-14 (f) markers, and the encryption-posture ledger rows, 2026-12-22"
type: counsel-review
date: 2026-12-22
issue: 14388
pr: 14560
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-22
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto)"
disposition: "DISCHARGED for the merge of PR #14560, with three in-PR conditions (C1 to C3) and four later corrections (T1 to T4, see \"Third look\"), all applied. Internal sign-off, not external legal advice. No user-facing legal document changes (zero diff under docs/legal/, plugins/soleur/docs/pages/legal/ and apps/web-platform/lib/legal/)."
owner_acceptance: "NOT needed before merge. Needed by 2027-03-13. The residual is recorded as open, not accepted."
in_pr_conditions:
  - "C1 (applied) — scripts/encryption-posture-ledger.json, row hcloud_volume.inngest_redis_luks: the marker superseding 'unreadable without the Doppler-held LUKS passphrase' sat in does_not_defend while the sentence stood unmarked in defends_against. Moved into defends_against, beside the sentence it corrects."
  - "C2 (applied) — knowledge-base/legal/article-30-register.md, PA-14 (f), the 2026-12-22 marker: extended to the statement that the Art. 32 exposure of the system disk is bounded by two network controls. Those bound network access only and do not protect a copy of the unencrypted disk."
  - "C3 (applied) — this file, with its waiver in scripts/lint-legal-registers.sh and its row in knowledge-base/legal/breach-register.md."
non_blocking:
  - "N1 (applied) — LUKS row: 'reviewed with' read as already reviewed; now 'review due with'."
  - "N2 (applied) — the PR body says the PA-14 marker corrects two statements."
  - "N3 — Data Protection Disclosure 2.3(o) omits the diagnostic boot from the SQLite fail-safe wording. Not changed in this PR; recorded on #9073, which already tracks that clause."
re_evaluation_triggers: "1. Any apply that replaces the Inngest host, #14370's included: update ledger row inngest.baked_credentials_on_host before closing the carrying issue, and ask the owner for the acceptance decision then. 2. A measured result for the Doppler CLI fallback file (#14370). 3. #11816 or #11817 closes, or the volume unlock stops keeping the passphrase on the system disk. 4. Any compromise of the Inngest host, or a copy of its system disk outside the controller's control: breach-notice triage. 5. 2027-03-13 at the latest: a date-only extension is not allowed; either the owner accepts in their own words or the risk is removed. External counsel re-review is reserved for the first arms-length user, EEA-out, or a regulated-industry customer."
---

# Counsel review audit — #14388 / #8620 (Inngest host system disk)

Pre-merge review by the CLO agent of commit `47fb057122` on PR #14560. The review judged the committed text on its own and checked it against the implementing files. C1, C2 and N1 were pre-approved as verbatim replacements and applied as such. The CLO agent then confirmed this file, its waiver and its breach-register row as committed in d24db1aa7b.

## Rulings

These are the rulings on commit `47fb057122`. Later changes are ruled on under "Third look".

| Artifact | Ruling |
|---|---|
| Ledger row `inngest.baked_credentials_on_host` | Accurate where checked; no change. |
| Ledger row `hcloud_volume.inngest_redis_luks` | Accurate; one marker moved to the field it corrects (C1). |
| Register PA-13 (g)(13) marker | Accurate and well placed; no change. |
| Register PA-14 (f) marker | Accurate but incomplete; extended (C2). |
| Register PA-21 (f) and PA-22 (f) | No marker needed. "A LUKS container whose passphrase is held in Doppler" is true and does not claim Doppler is the only place. The PA-13 marker names both activities. |
| Public documents | No contradiction and no disclosure duty. LUKS is claimed only for the workspace volumes and the repository store; nothing claims encryption at rest for the Inngest Redis store. |
| `Closes #14388`; `Ref #8620` and `Ref #10390` | Correct. The last two stay open. |

**Limit on what may be said:** nobody may tell a customer that this store's encryption resists seizure of the host.

## Third look

After the code review, the CLO agent reviewed the further changes to these records as committed in 8e95ff11e3: the PA-13 (g)(13) marker, the `compliance-posture.md` marker, this file and the two ledger rows. It ruled them accurate and acceptable with four corrections, all applied: PA-16 and PA-17 are named (T1); the marker states the reach to the Redis password and, from the disk alone, to the Postgres store (T2); the breach screening cites the earlier records that bear on access, not one (T3); and the sentence for the owner covers that wider reach (T4). The `compliance-posture.md` marker now points to the ledger for the review date. The acceptance ruling and the breach-screening result did not change. The ADR-282 addendum and the runbook edits were read for consistency only; they are engineering text.

**Confirmation:** the CLO agent confirms these records as committed in 8e95ff11e3 with the edits above applied verbatim. Any other wording needs a new review.

## Owner acceptance

Not needed before this merge. The PR creates no risk and extends no acceptance: it records an existing state as open, and holding it back would leave the register less accurate. The owner's 2026-12-06 acceptance covers the git-data host only. "accepted 2026-10-15, #10018" in the PA-13 (g)(13) heading is the status of ADR-282, not an acceptance of this leg.

It is needed by 2027-03-13. The recommended moment is the dispatch of the #14370 host replace, which boots another host with the key on its disk. Sentence to put to the owner then:

> "The Inngest server's unencrypted disk holds the key to the encrypted volume that stores in-flight jobs, including user prompts and agent output. Anyone with copies of both can read that data. Until its access tokens are revoked, a copy of the disk alone also opens the separate database of past job records, and any program running on that server can get the same keys. I accept this until the design changes."

## Breach screening

Not a determination. No access to the disk, the key or the volume is known or suspected. That rests on there being no record or signal of one, not on a log review. Three earlier records bear on this, and none establishes access to this disk, the key or the volume. (i) The 2026-09-25 firewall determination (#8754, with its 2026-09-27 addendum) found no successful SSH login on this host in the logs read for 2026-08-12 to 2026-09-27, when the firewall was restored; later SSH logs were not read for this review. It is inconclusive for 2026-07-09 to 2026-07-31 and provisional on the July 2026 key exposure (#8867); both periods end before the code that puts the passphrase on this disk landed (2026-09-04). (ii) The breach register's 2026-09-23 row (#8209) records that credentials able to read every Doppler project, or to control any host, were reachable from this repository's CI. It is a provisional, reachability-only assessment, and its evidence limbs are inconclusive. (iii) In the 2026-11-07 record on the LUKS key material, the owner states no awareness of external access to it. This list is not presented as complete. The unencrypted disk is a gap in a technical measure, not a personal data breach under Art. 4(12), so Art. 33 and Art. 34 are not triggered.

## Checked against source

- **Rebuilds:** the logs of all five runs (43115757996, 43265237672, 46858174199, 47266976435, 48119625540) show the server destroyed and recreated, in an unbroken chain of server ids ending at 179600116. All five heads use the stock `ubuntu-24.04` image and one `luksFormat` call, on the data volume.
- **Tokens:** `inngest-boot` is read-only; `inngest-flip`, the arm token and `inngest-cutover-write` are read/write. PR #11815 is in all five heads, and run 43115757996 recreated the boot token.
- **Files on the disk:** the credential paths and modes in the ledger evidence match the code. The TLS key and the working copy of the Better Stack token live in `/run`; first boot also writes that token to `/tmp/bstok` and deletes it at once.
- **Boot behaviour:** the unlock unit reads the cached passphrase and is not ordered after the network. The SQLite conditions match `inngest-bootstrap.sh`.

## Not checked

- The live host: file contents and modes, the Doppler fallback file, and what the SQLite directory holds.
- The 2026-11-17 date of the `inngest-cutover-write` environment secret.
- The provider documentation claim for servers (only the locked version, 1.63.0, was confirmed), and vTPM availability at Hetzner.
- That there are only five rebuilds. The CLO confirmed the five; the full count is the PR author's, 49 runs scanned on 2026-12-22.
