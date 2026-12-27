---
title: "git-data nightly encrypted off-provider backups with a tested restore"
status: adopting
date: 2026-12-27
issue: 14799
related: [13350, 13633, 14711, 14712, 14762, 14796]
related_adrs: [ADR-068, ADR-117, ADR-140, ADR-198, ADR-239, ADR-282, ADR-283, ADR-329, ADR-338, ADR-341, ADR-343, ADR-344]
related_runbooks: [git-data-luks-cutover-5274.md]
brand_survival_threshold: single-user incident
---

# ADR-356: git-data nightly encrypted off-provider backups with a tested restore

> **Status: adopting. Nothing described here exists yet.** No bucket, key, script, alert or host change has been made. This record fixes the design so that it can be reviewed first. Every production step in "Order of work" needs its own typed go from the owner. The status moves to `accepted` only after a real restore rehearsal has passed and one full 28-day cycle has been measured.

Sources: issue #14799 and its three comments (CTO agent design, CLO agent ruling, and the owner's acceptance of two risks, all dated 2026-12-27). Code claims were read on `origin/main` at `06f0974c78`. Vendor claims were read on 2026-12-27 and are linked under "Sources read".

**Who decided what.** "Ruled" marks a ruling already on #14799. "Proposed" marks something this draft adds because the design did not cover it, or because the code or the vendor documentation contradicts the design. Proposed items take effect only when their owner in "Open decisions" agrees.

## Context

The git-data store holds one bare repository per workspace on a single encrypted Hetzner volume (`hcloud_volume.git_data_luks`, 10 GB). It has no second copy. The audit of 2026-12-23 (`knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md`) read zero Hetzner snapshots and zero Hetzner backups. Hetzner server backups would not help, because they skip attached volumes. If the volume is lost, so is every piece of saved work that is not also on GitHub.

Constraints that shaped the design:

- **The provider must differ.** A second Hetzner volume fails together with the Hetzner project or account.
- **The host is a hostile place to keep power.** It accepts pushes from every workspace, so a break-in there must not be able to destroy the backups.
- **Deletion must still work.** A deleted user's copy has to disappear on a fixed schedule, and a restore must not bring it back.
- **The boot configuration is nearly full.** Hetzner caps it at 32,768 bytes. `git-data-userdata-budget.sh` measures 644 bytes of headroom on `origin/main`, and PR #14796 reports 600. CI already fails below 512 (`--min-headroom 512`), so the usable room is 132 bytes today and 88 after #14796.

### Where the code or the vendor documentation contradicts the design

| Design statement | What was found | Consequence |
| --- | --- | --- |
| One git bundle per repository is a backup of it | Repositories in the store are normally **shallow**: workspaces push from depth-1 clones and the host accepts that (`receive.shallowUpdate=true` in `git-data-transport-wrapper.sh`; `git-data-refs-assert.sh` calls the `shallow` file "EXPECTED"). A bundle does not carry that file. Measured on git 2.56.1 with a synthetic repository: `git bundle verify` said "The bundle records a complete history", the fetch into an empty repository then failed and restored **zero refs**, and `git fsck` on that empty result exited 0. With the `shallow` file copied in first, the same bundle restored fully. | The backup unit is the bundle **plus** the `shallow` file. Neither `bundle verify` nor `fsck` counts as proof of a restore; the refs must be compared. |
| The host key cannot delete objects | R2 tokens are not that narrow. The narrowest writing token is `Workers R2 Storage Bucket Item Write` on one bucket: it can also read and list, and Cloudflare lists `DeleteObject` among the write actions. | The **bucket lock** prevents deletion, not the token. See "The host's key". |
| The pinned provider may not manage an EU bucket | Confirmed. The web-platform root is locked to `cloudflare/cloudflare` 4.52.7, whose `cloudflare_r2_bucket` has no `jurisdiction` and which has no lock or lifecycle resource. The newest 4.x release, 4.52.12, has none of them either. | A separate Terraform root on 5.30, as `apps/factory-orchestrator/infra` and `apps/keyward/infra` already use. |
| "About 650 bytes left" for a pinned download | The CI floor leaves 132 bytes, or 88 after #14796. The three liveness files each cost a URL and a hash. | One pinned archive for all backup files, and probably for the liveness files too, so that the change frees room instead of using it. |
| The LUKS header goes in the same set | #13633 is promoted from optional to required if "any LUKS header copy is found outside the keyward escrow bucket". This backup creates such a copy. | The CTO must amend that trigger before the first header backup. |
| (ADR-282, 2026-10-28, CLO draft ruling for Inngest) A ciphertext copy "must not sit in the Cloudflare account that holds the Terraform state" | The CLO ruling on #14799 puts this bucket in exactly that account. The older reason was that the state holds a second copy of the volume passphrase. Here everything, the header included, is first encrypted to a key that no Cloudflare or Terraform store holds, so the reason does not carry over. | The CLO confirms that the two rulings stand together. |

## Considered Options

| Option | Verdict |
| --- | --- |
| **A. One encrypted object per repository in a locked EU R2 bucket** | **Chosen (ruled).** Another provider, no delete rights needed on the host, each night's copies expire by themselves, and one repository can be restored alone. |
| B. A second Hetzner volume | Rejected (ruled). It fails together with the first one. |
| C. Hetzner Object Storage | The named **fallback** if Cloudflare is refused. It avoids the new recipient and the transfer, but costs EUR 6.49 a month and leaves both copies with one provider and account. Its lock and expiry support is unconfirmed. |
| D. Hetzner Storage Box | Rejected (ruled). Dearer, same provider, and the CLO did not confirm a deletion lock. |
| E. Hetzner server backups | Rejected (ruled). They skip attached volumes. |
| F. restic | Rejected (ruled). Its clean-up needs delete rights, and shared chunks would mix users in one object. |
| G. A raw copy of the encrypted disk | Rejected (ruled). No expiry per user, a torn copy while saves are running, and it can be opened by any volume passphrase that was ever valid. |
| H. Upload through a small Cloudflare Worker, or with temporary credentials limited to `PutObject` | Deferred (proposed). This is the only way to a truly write-only host. Temporary credentials must be signed somewhere other than the host, because the parent secret must never be on it, so either route adds a component that can stop the backup. Take it up again if the residual below is refused. |
| I. Move the web-platform root to provider 5.x | Rejected (proposed). It would put every Cloudflare resource through a major upgrade to gain one bucket. |

## Decision

### 1. What is copied

Every night the host writes one **set**. A set contains:

1. **One object per repository.** It holds the git bundle of all refs, the `shallow` file if there is one, and the save-ordering counters (`fence/*.gen`). The counters are not in a bundle, and without them a stale writer could overwrite newer work after a restore. They are read from the repository directory; the backup writes nothing there.
2. **The LUKS header**, from `cryptsetup luksHeaderBackup`, written only to memory (`/dev/shm`) before encryption. It is never stored beside its passphrase. It helps when the volume survives but its header is damaged. It does not help when the volume is lost; the bundles cover that.
3. **The file list**, one object. For each repository: the workspace id, the object name, its size and SHA-256, the refs with their commit ids as the bundle itself records them, and the shallow boundaries. It also holds the LUKS UUID, the time, and the count of repositories found, copied and empty.

An empty repository is recorded in the list and has no object, because git refuses to write an empty bundle. The root disk is never copied.

**Encryption.** Each object is encrypted on the host with `age` before it is uploaded. Plaintext goes straight from git into `age` through a pipe and never touches the root disk, which is not encrypted. Only ciphertext may wait on disk. git runs as the `git` account, not as root, because that account can write to the repositories' own configuration. The upload key is never in git's environment.

**Names.** `daily/<set id>/<random>.age` and `weekly/<set id>/<random>.age`. The random part is new every night, so nothing links one night's object to the next by name. Cloudflare still sees the number of objects, their sizes and their times, and a stable size can hint that two objects belong together.

**Weekly copy.** On Sunday the same ciphertext is uploaded a second time under `weekly/`. It is never copied from an older daily object, because that would keep content longer than 28 days.

### 2. A consistent copy while saves are running

- **Per repository: consistent, with no pause in saving.** Creating a bundle reads the refs once and then packs what those refs reach. A save that lands meanwhile only adds objects; it is caught the next night. Objects dropped by a forced push stay for two weeks (`git-data-gc.sh`, `--unpack-unreachable` and `prune --expire`), far longer than a bundle takes.
- **Across the store: not one moment in time.** Two repositories in a set can be minutes apart, and neither matches the database exactly. Repositories do not refer to each other, so this is accepted.
- **Weekly maintenance.** The backup and `git-data-gc` must not overlap. The existing lock sits in that unit's own runtime directory (`/run/git-data-gc/lock`), which systemd removes when the unit stops, so the backup needs a lock path both units can rely on.
- **Deletion during a run.** The script checks that the repository still exists after bundling and just before upload, and discards the object if it is gone. It must not hold `.init.lock` while bundling, because that would block account deletions. A deletion in the last seconds can still leave one copy, which expires on the normal schedule.
- **A frozen or unverified store.** If the `.cutover-freeze` marker exists, or the store is not the verified encrypted device (the check that `git-data-gc.sh` already makes), the run stops and counts as failed.

### 3. The bucket

A new, dedicated bucket on the Soleur Cloudflare account, `jurisdiction = "eu"`, which cannot be changed later. EU jurisdiction fixes where the bytes are stored. It is not the legal safeguard for the transfer; encryption before upload is.

| Rule | Prefix | Period |
| --- | --- | --- |
| Lock | `daily/` | 7 days |
| Lock | `weekly/` | 28 days |
| Expiry | `daily/` | 7 days |
| Expiry | `weekly/` | 28 days |
| Expiry, catch-all (proposed) | whole bucket | 28 days, so that an object under an unexpected name cannot stay for ever |

No lock is ever "indefinite". A lock wins over an expiry rule and also blocks overwriting. Cloudflare removes an expired object "typically within 24 hours", which is why the limit is stated as about 29 days, not 28.

**Terraform route (proposed).** A new small root pinned to `cloudflare/cloudflare` `~> 5.30`, using `cloudflare_r2_bucket`, `cloudflare_r2_bucket_lifecycle` and `cloudflare_r2_bucket_lock`. All three take `jurisdiction`. The first two are already used this way in `apps/factory-orchestrator/infra/storage.tf`; the lock resource is new to this repository and does not support `terraform import`. The bucket carries `prevent_destroy`. The root is applied attended with a short-lived token, never by a merge.

### 4. The host's key

One R2 key, for this bucket only, with "Object Read & Write" (`Workers R2 Storage Bucket Item Write`).

| It must not be able to | Is that so? |
| --- | --- |
| Change lock or expiry rules | Yes. That needs the account-level `Workers R2 Storage Write`. |
| Delete or overwrite a copy inside its lock period | Yes. The lock answers `409 ObjectLockedByBucketPolicy`. |
| Reach another bucket | Yes. The token names one bucket. |
| Delete at all | **No.** Between the end of the lock and Cloudflare's own removal, about a day, it could delete a copy that is due for deletion anyway. |
| Read | **No.** It can list and download ciphertext, which it cannot open. |

These answers come from the documentation. They are measured on the new bucket with synthetic objects before the first real backup.

Residuals:

- **A broken-into host can write junk.** It cannot destroy good copies inside their lock, but from that day its new copies cannot be trusted, and the last good one expires after 28 days. It can also upload a lot of data that stays locked and billed.
- **`age` does not prove who wrote a file.** Anyone with write access to the bucket can encrypt a forged set to our public key. Proposed: the host signs the file list and the restore checks the signature.
- **Account-level tokens beat the lock.** `CF_API_TOKEN_R2_SOLEUR` and the factory deploy token carry R2 edit rights on the whole Soleur account and can remove a lock. The same infrastructure apply job loads the first of them together with the Hetzner token, so a takeover of that job could delete the volume **and** the backups. See "Open decisions".

**Creating the key.** Cloudflare now documents that the S3 secret is the SHA-256 of the API token value, which would let Terraform create the key. The repository's learning of 2026-05-18 (`2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`) measured that exact derivation failing. Test it on the synthetic bucket. If it fails, use the dashboard route that the LUKS header buckets already use. The upload key lives in the host's own Doppler config, `prd_git_data`, and is read with `--only-secrets`. If Terraform creates it, a copy is also in Terraform state.

### 5. The recovery key

- **Type:** a post-quantum hybrid recipient (`age1pq1…`, ML-KEM-768 with X25519), the type keyward already uses. A copy taken today could otherwise be opened by a future quantum computer. It needs `age` 1.3 or newer. Ubuntu 26.04, which the host runs, packages 1.2.1, so `age` ships as a pinned binary.
- **A new key, not keyward's.** Losing or exposing one must not affect the other.
- **Made offline** by the owner on a machine with no network connection.
- **Two copies, both in the EEA, in two places.** None in Doppler, Cloudflare, GitHub or any service run by a US company. This includes a cloud password manager run by a US company.
- **The public half** (1,959 characters for keyward's key of the same type) does not fit in the boot configuration. It is committed to the repository and shipped inside the hash-pinned download, so replacing it silently would need a reviewed change.
- **Losing both copies** makes every existing backup permanently unreadable. The live store is not affected, but there is no backup until a new key is made and a new set has run. Nobody, Cloudflare included, can help. The quarterly rehearsal uses copy 1 and copy 2 in turn, so that a lost or damaged copy is noticed within six months.
- **Rotation:** once a year, and at once if a copy may have been seen. The new public key reaches the host through a new pinned download, which means a host replacement. Keep the old private key until every set made with it has expired (28 days plus removal time), then destroy it. After suspected exposure, also use the early-deletion route for the old sets.

### 6. Early deletion (owner only)

Normal account deletion does not use this route; those copies expire. It is for a court or authority order, unlawful content, or serious harm.

1. The CLO records the ground and the affected workspace on a private record. No workspace id goes into a public issue.
2. Remove the repository from the live store first. Otherwise the next night copies it again.
3. The owner opens the file list of every live set offline (normally 11) with the recovery key and writes down the object names.
4. The owner creates a Cloudflare token with `Workers R2 Storage Write` and a one-hour expiry. Cloudflare offers no bucket-level version of this right, so for that hour the token reaches every R2 bucket on the account, Terraform state included.
5. Save the current lock rules. Then lift the lock as narrowly as possible: replace the prefix rules with one rule for each set that is **not** affected (a bucket allows 1,000 rules).
6. Delete the named objects and read back that each one is gone.
7. Restore the original lock rules, read them back, and check that a Terraform plan shows no change.
8. Revoke the token and record the times.

Not during a nightly run, and never while a break-in on the host is suspected, because the host's key could delete unlocked copies in that window. This is rehearsed once on synthetic objects before the switch-on.

The file lists still name the deleted workspace until they expire. Rewriting a list would restart its clock. Whether they may stay is a CLO question.

### 7. Restore

**Rules for every restore**

- Restore only a repository whose workspace still exists.
- **After a database restore, no repository is restored until later deletions have been applied again**, from a source outside that database. Otherwise the restored database shows a deleted user as present.
- **No complete source exists today.** `git_data_erasure_pending` and the ledger of ADR-338 live in the same database, and the first is deleted seconds after success. The markers on the web hosts exist only on the host that handled the deletion, and an aborted deletion can leave a false one (#14712). Proposed: compare the encrypted file lists. A workspace in one night's list and missing from the next was removed in between. That still misses deletions after the last list, so the removal step also needs a small record outside the database. Supabase keeps 7 daily copies (measured 2026-12-23), so up to 7 days of deletions can be involved.
- **After a loss, stop the clock first.** The remaining copies keep expiring while you work. Download the newest good sets to an encrypted EU host before anything else.
- **A header restore** checks the LUKS UUID and uses only the newest header. An old header is dangerous after a key change, and destroys access after the re-encryption of #13633.

**Steps for one repository:** decrypt in memory, check the SHA-256 against the list, create an empty repository, put the `shallow` file in place, fetch all refs from the bundle, put the counters back, compare. If the database was restored too, its counters may be older than those in the backup, and the host would then reject every save as stale. The restore script needs a rule for this case.

**Rehearsal**

1. **Synthetic, before the first real backup.** On a throwaway encrypted host in the EU, using the existing rung-2 rehearsal root (`apps/web-platform/infra/rung2-rehearsal/`), with made-up repositories. It must include a shallow repository, an empty one, one with tags, one with several worktrees, and one deleted between two runs.
2. **Real, before any public promise, then every quarter.** A throwaway encrypted EU host, destroyed the same day. The private key is held in memory only and never passes through GitHub Actions, Doppler or Cloudflare in a readable form.

**What is compared:** the number of repositories restored against the list; for each repository, the full set of ref names and commit ids; the shallow boundaries; the counters; and `git fsck`. A repository with zero refs fails unless the list says it was empty. Nobody opens user files. The run also records how long the restore took.

### 8. Failure detection

Follow ADR-117 and ADR-283. A dedicated Better Stack heartbeat, `soleur-git-data-backup-prd`, with `period = 86400` as `betteruptime_heartbeat.workspaces_luks` already has, and a proposed grace of 4 hours, to be corrected once a real run has been timed. It is born paused, and armed only after a measured ping, in a separate step the owner approves. The host reads the URL at run time from `prd_git_data`, so a rehearsal host cannot ping production.

- **Missed run:** no ping, so it pages at most about 28 hours after the last good run.
- **Partial run:** one failed repository is enough to withhold the ping. The script also reports the failure to the heartbeat's `/fail` address, so the page comes at once. A repository deleted during the run is not a failure.
- **Why it failed:** counts and a reason word through the existing `git-data-emit` channel, never a repository name, because the name is the user id.
- Better Stack sends **email only** unless the paid escalation policy is on (`var.betterstack_paid_tier`).

| A green heartbeat proves | It does not prove |
| --- | --- |
| The script ran to the end within the last day or so | That a backup can be restored |
| Every repository it found has an object in the bucket with the expected size, plus a header and a file list | That the recovery key still exists and works |
| The store was the verified encrypted device | That lock and expiry rules are still in place |
| | That the host is honest: a broken-into host can ping and upload junk |
| | That each repository was already up to date, or that a deleted user's repository did not come back (#14711) |

Because the first witness is the host itself, a second check is proposed from outside. A scheduled read-only job counts the sets and their ages, and compares the lock and expiry rules with the committed ones. The rehearsal covers the rest.

**If the alarm is ignored, every backup is gone after 28 days**, because expiry does not wait for new copies. If the runs cannot be repaired within 14 days, the owner decides with the CLO whether to pause the weekly expiry rule.

### 9. Retention and erasure

- 7 daily and 4 weekly copies. A daily copy expires after 7 days, a weekly copy after 28, plus Cloudflare's removal time of typically up to 24 hours.
- **The clock starts when the store confirms the removal**, not when the user clicks delete. The owner accepted on 2026-12-27 that a deleted user's repositories stay, encrypted, for up to about 29 days after that.
- **#14711** (a save already under way can re-create a deleted repository) does not block the build. It blocks any public promise, because each re-created repository is copied again every night. Repositories without an owner are counted and erased before the first real backup, and a scheduled sweep must exist before the promise.
- **#14712** (an aborted deletion leaves a false marker) does not block the promise. It must be fixed before a restore relies on those markers, or a live user's work could be skipped.
- **Wording:** "within 30 days after our repository store confirms the removal", never "of your request".
- The legal gates are lists A, B and C on #14799. They are not repeated here, so that they cannot drift.

## Consequences

**Better:** losing the volume, the server or the Hetzner account no longer loses users' saved work. At most about one day of saves is lost, if the last run was good. #13633 gets the verified backup it is waiting for.

**Worse:**

- Cloudflare, a US-owned company, becomes a processor for repository content in encrypted form. The owner accepted this on 2026-12-27 while the EU-US Data Privacy Framework is under appeal.
- The owner must look after a key that nobody can replace.
- Changing the script, its schedule or the public key needs a new pinned download, a rehearsal and a host replacement.
- Header copies stay useful to anyone who has the recovery key, the disk and an old volume passphrase. Passphrases retired by keyward slice C keep opening older header copies until those expire.

**Not covered:** the web hosts' working copies, the database, the Inngest store (ADR-282 decides that one separately), and work that was never saved to the store.

## Cost Impacts

Prices read on **2026-12-27** from Cloudflare's R2 pricing page. Standard storage is changing from $0.015 to **$0.0185** per GB-month: from 2027-01-01 for new subscriptions, and from 2027-03-15 for existing ones. The first 10 GB are free, shared by all buckets on the account. Downloads are free. The first million write operations a month are free.

Eleven copies are kept (7 daily and 4 weekly), each a full copy, with no sharing between nights.

| Store size | Stored | At $0.015 | At $0.0185 |
| --- | --- | --- | --- |
| 0.4 GB (today, inferred from the figure on #14799, not measured) | 4.4 GB | $0 | $0 |
| 4 GB | 44 GB | $0.51 | $0.63 |
| 100 GB | 1,100 GB | $16.35 | $20.17 |

- These match the figures the owner approved, which already used the new price. While expired copies wait for removal there can briefly be 13, which makes the last row at most $23.87.
- The volume itself is 10 GB, so the last row also assumes a bigger volume.
- The heartbeat adds nothing if a slot is free: the ledger records 17 active, with 20 paid for.
- Each rehearsal costs a few cents of server time.
- `knowledge-base/operations/expenses.md` gets its row when the bucket is created. Its existing R2 row still quotes $0.015.

## NFR Impacts

- **NFR-031 (Periodic Backup & Recovery):** today "Not Implemented" for the server volumes. It moves to Partial for git-data at the switch-on and to Implemented after the first real rehearsal. The register is not changed by this ADR.
- **NFR-026 and NFR-027 (encryption):** new rows for the bucket and the upload connection go into `scripts/encryption-posture-ledger.json` with the Terraform change (ADR-140, ADR-343).

## Principle Alignment

- **AP-001 (Terraform only):** aligned. The early-deletion route is a documented owner-only exception that ends with a plan showing no change.
- **AP-003 (R2 state backend):** aligned. The new root uses the shared backend.
- **AP-008 (Doppler for all secrets):** **deviation**, on purpose, for the recovery key only. Keeping it in Doppler would put it with a US company and beside the credentials it must survive.
- **AP-009 (Never delete user data):** the expiry rules delete copies, never the live store.
- **AP-012 (New vendor checklist):** Cloudflare is an existing vendor with a new role; the CLO lists cover it.

## Order of work

**The host replacement for #14762 (PR #14796) does not wait for this work.** The issue text suggested doing both together; the owner's later comment settles it. That replacement therefore runs without a backup, as every earlier one did.

"Go" means a separate typed go from the owner, naming that step.

| # | Step | Go | Needs first |
| --- | --- | --- | --- |
| 1 | This ADR reviewed and merged | no | |
| 2 | Legal texts, notice and records prepared (CLO lists A and B) | no | |
| 3 | Owner makes the recovery key offline and stores two copies | the owner's own act | 1 |
| 4 | Terraform root merged, not applied | no | 1 |
| 5 | **Create the bucket, its rules and the host's key**; read everything back; test the limits in section 4 | **go** | list A, 3, 4 |
| 6 | Backup and restore scripts, pinned download and paused heartbeat merged | no | 1 |
| 7 | **Synthetic rehearsal** on a throwaway host, including the early-deletion drill | **go** | 5, 6 |
| 8 | **Replace the git-data host** to install the job, switched off | **go** | 7 |
| 9 | **Publish the legal texts and send the notice**; the 30 days start | **go** | 2 |
| 10 | **Switch on, header only** | **go** | list A, 8, the #13633 trigger amended |
| 11 | **Switch on for the owner's own workspaces** | **go** | 8, 9, list B |
| 12 | **Arm the heartbeat** after a measured ping | **go** | 10 or 11 |
| 13 | **Switch on for everyone**, day 30 at the earliest | **go** | 11, 12, all of list B |
| 14 | **Real rehearsal**, then every quarter | **go** | 13 |
| 15 | **Public promise** | **go** | list C, 14, one measured 28-day cycle |

Steps 10, 11 and 13 need a switch with three positions that the host reads at run time. Otherwise each would cost a host replacement.

## Open decisions

| # | Question | Who decides | Proposed answer |
| --- | --- | --- | --- |
| 1 | Is "the lock prevents deletion" enough, given that no R2 token excludes delete and read? | CLO for list A, CTO for the design | Yes. Option H if not. |
| 2 | Same Cloudflare account as Terraform state, or a separate one as keyward has? | CTO, then CLO because list A names the Soleur account; the owner for any cost | Start on the Soleur account. Decide before step 5, because moving later means a new bucket. A separate account would close the "one takeover deletes both" residual. |
| 3 | Do the ADR-282 draft ruling on the state account and the #14799 ruling stand together? | CLO | Yes, because of the encryption before upload. |
| 4 | Amend the #13633 trigger for header copies encrypted to the recovery key | CTO | Yes. Also let old header copies expire before the re-encryption counts as complete. |
| 5 | The record of deletions kept outside the database | CTO builds, CLO approves its content | File-list comparison plus a small record written at removal |
| 6 | May the encrypted file lists keep naming an early-deleted workspace until they expire? | CLO | Yes, at most 28 days plus removal time |
| 7 | How the private key reaches the rehearsal host's memory | CTO | Streamed from the owner's machine over SSH, never written to disk |
| 8 | Sign the file list | CTO | Yes |
| 9 | Save-ordering counters when the database is restored too | CTO | Settle it in the restore script, with a test |
| 10 | Terraform-made or dashboard-made upload key | CTO, by measurement at step 5 | Terraform if the derivation works |
| 11 | One pinned archive, and moving the liveness files into it | CTO | Yes |
| 12 | Where the two key copies are kept | Owner | Two places in the EEA |
| 13 | Pausing expiry when runs cannot be repaired | Owner, with the CLO | Decide by day 14 of a failure |

## Dissents

- **CLO, strict view:** a lock that blocks deleting one person's copy fails "without undue delay" (GDPR Art. 17). Regulators have not settled this. Accepted because the period is short, an early-deletion route exists, and the store has no other copy.
- **CLO, opposite view:** encrypted data is not personal data for Cloudflare. Not relied on.
- **CLO, refused:** "never deleted early" as an absolute. This is why section 6 exists.
- **From drafting this record:** the lock protects the copies against the host, not against the Cloudflare account. The design calls the backups "off-provider", which is true for Hetzner, but one infrastructure job currently holds the power to delete both sides. Open decision 2 deserves an answer before the bucket exists.

## Diagram

The C4 model gains the planned bucket (`gitDataBackupStore`), marked as not built, with one connection from the git-data store and one from the owner. The view is `containers` in `knowledge-base/engineering/architecture/diagrams/views.c4`.

## Sources read (2026-12-27)

- R2 [API tokens](https://developers.cloudflare.com/r2/api/tokens/), [temporary credentials](https://developers.cloudflare.com/r2/api/s3/temporary-credentials/), [bucket locks](https://developers.cloudflare.com/r2/buckets/bucket-locks/), [object lifecycles](https://developers.cloudflare.com/r2/buckets/object-lifecycles/), [data location](https://developers.cloudflare.com/r2/reference/data-location/), [pricing](https://developers.cloudflare.com/r2/pricing/)
- Terraform provider `cloudflare/cloudflare` documentation at tags [v4.52.7](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.7/docs/resources), [v4.52.12](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.12/docs/resources) and [v5.30.0](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v5.30.0/docs/resources)
- `age` [v1.4.0](https://github.com/FiloSottile/age/tree/v1.4.0) manual, and the Ubuntu 26.04 package version from Launchpad

**Not verified:** the behaviour of a real R2 key against a real lock, the size of the store today, how long a run takes on the host, Hetzner Object Storage's lock support, and the bundle test on the host's own git version.
