---
title: "git-data nightly encrypted off-provider backups with a tested restore"
status: proposed
date: 2026-12-27
issue: 14799
related: [8571, 13350, 13633, 14711, 14712, 14762, 14796, 14804, 14810, 14811]
related_adrs: [ADR-068, ADR-117, ADR-140, ADR-198, ADR-239, ADR-248, ADR-282, ADR-283, ADR-329, ADR-338, ADR-341, ADR-343, ADR-344]
related_runbooks: [git-data-luks-cutover-5274.md]
brand_survival_threshold: single-user incident
---

# ADR-356: git-data nightly encrypted off-provider backups with a tested restore

> **Status: proposed, and postponed by the owner on 2026-12-28.** The design is finished, but nothing is being built and no step below may start. **Pick it up again before any step that could remove the web hosts' working copies, such as replacing web-1 (#14081).** It then needs about a month of lead time for the notice to users, plus the build. Until then, the build phase of the Soleur workflow is to push after each commit, so that less work exists only on our servers.
>
> **Why it can wait.** The web hosts keep each workspace's working copy on their own volumes, so losing the git-data volume alone should lose little or nothing. The last recorded count (2026-12-02) found no account of an outside user. **What stays at risk:** both copies are at Hetzner, a user can skip connecting GitHub, and the automatic sync sends only `knowledge-base/` there.
>
> **Nothing described here exists yet:** no bucket, key, script, alert or host change. Every step in "Order of work" marked "go" needs its own typed go from the owner. The CTO set this rule: `accepted` only after step 12 has passed and one full 28-day cycle has been measured.

**Sources.** On 2026-12-27: issue #14799 and its three comments (CTO agent design, CLO agent ruling, the owner's acceptance of two risks), then one ruling by each agent on the first draft. On 2026-12-28, after two reviews of PR #14803: two more by the CTO and three by the CLO. Where they differ, the later one holds. Code claims were read on `origin/main` at `06f0974c78`, and those new on 2026-12-28 at `a8c24414d9` and `800912415c`. Vendor claims were read on 2026-12-27.

**Who decided what.** The points in "Rulings" are ruled, each with its date. Everything else in "Decision" is the design as drafted; the build may change it with a note here, unless a CLO list names it. Still open: three decisions with the owner, and condition C5 with the CTO. **The owner has not yet agreed to the new Cloudflare account, so it is written here as proposed.**

## Context

The git-data store holds one bare repository per workspace on a single encrypted Hetzner volume (`hcloud_volume.git_data_luks`, 10 GB). It has no second copy: the audit of 2026-12-23 (`knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md`) read zero Hetzner snapshots and backups. Since 2026-12-28 (#14804) the volume is protected against deletion, but that is not a copy. The web hosts hold the working copies on their own volumes, so work is lost for good when both the store and the web host's copy are gone and the work is not on GitHub. All of these volumes are at Hetzner.

Constraints that shaped the design:

- **The provider must differ.** A second Hetzner volume fails together with the Hetzner project or account.
- **The host is a hostile place to keep power.** It accepts pushes from every workspace, so a break-in there must not be able to destroy the backups.
- **Deletion must still work.** A deleted user's copy has to disappear on a fixed schedule, and a restore must not bring it back.
- **The boot configuration is nearly full.** Hetzner caps it at 32,768 bytes. Measured on 2026-12-28 with #14796 merged (`254bbb0db0`), `git-data-userdata-budget.sh` reports 600 to 604 bytes of headroom, varying per render. CI fails below 512, so about 88 bytes are usable.

### Where the code or the vendor documentation contradicts the design

| Design statement | What was found | Consequence |
| --- | --- | --- |
| One git bundle per repository is a backup of it | Repositories in the store are normally **shallow** (`receive.shallowUpdate=true` in `git-data-transport-wrapper.sh`), and a bundle does not carry the `shallow` file. Measured on git 2.56.1: `git bundle verify` reported a complete history, the fetch into an empty repository restored **zero refs**, and `git fsck` on that result exited 0. With the `shallow` file copied in first, the same bundle restored fully. | The backup unit is the bundle **plus** the `shallow` file. Only comparing the refs proves a restore. |
| The pinned provider may not manage an EU bucket | Confirmed. The web-platform root is on `cloudflare/cloudflare` 4.52.7, which has no `jurisdiction`, lock or lifecycle support. Neither has the newest 4.x, 4.52.12. | A separate root on 5.30, as `apps/factory-orchestrator/infra` and `apps/keyward/infra` use. |
| "About 650 bytes left" for a pinned download | Too little (see above). The three liveness files each cost a URL and a hash. | One pinned archive for the backup files, `age`, the systemd units and the liveness files. The CTO measured on 2026-12-27 that this frees 112 bytes. That predates #14796 and must be measured again before step 7. |
| One failure cannot take both copies | The shared infrastructure apply job holds the Hetzner token and `CF_API_TOKEN_R2_SOLEUR`, which can remove a lock on any bucket of the Soleur account. | A separate Cloudflare account (proposed; section 3). |
| A restore brings back only repositories whose workspace still exists | Account deletion keeps the `workspaces` row on purpose (migrations 065 and 182), so the check passes for a deleted user. | Another check, and a hold after a database restore (section 7). |
| (ADR-282, CLO draft for Inngest) A ciphertext copy "must not sit in the Cloudflare account that holds the Terraform state" | That state holds a second copy of the volume passphrase. Here no Cloudflare or Terraform store holds the key. | Ruled by the CLO: the bar does not carry over; ADR-282 is unchanged. |

## Considered Options

| Option | Verdict |
| --- | --- |
| **A. One encrypted object per repository in a locked EU R2 bucket** | **Chosen (ruled).** Another provider, no delete rights needed on the host, copies expire by themselves, and one repository can be restored alone. |
| B, E. A second Hetzner volume, or Hetzner server backups | Rejected (ruled). The volume fails together with the first one; server backups skip attached volumes. |
| C. Hetzner Object Storage | The named **fallback** if Cloudflare is refused. No new recipient or transfer, but EUR 6.49 a month and both copies with one provider and account. Lock and expiry support is unconfirmed. |
| D. Hetzner Storage Box | Rejected (ruled). Dearer, same provider, and the CLO did not confirm a deletion lock. |
| F. restic | Rejected (ruled). Its clean-up needs delete rights, and shared chunks would mix users in one object. |
| G. A raw copy of the encrypted disk | Rejected (ruled). No expiry per user, torn while saves are running, and any volume passphrase that was ever valid opens it. |
| H. Upload through a small Cloudflare Worker, or with temporary `PutObject` credentials | Deferred (ruled). The only way to a truly write-only host, but it adds a component away from the host that can stop the backup. The CLO does not require it. |
| I. Move the web-platform root to provider 5.x | Rejected (ruled). A major upgrade of every Cloudflare resource for one bucket. |
| J. The bucket on the existing Soleur account | Allowed by the CLO, rejected by the CTO (section 3). If the owner declines a new account, this is the starting point again, and the powers must be separated some other way before the first real backup. |
| K. The bucket on the `Soleur Keyward` account | Rejected (CTO and CLO). One takeover there could block the disk unlock and delete the backups. |
| L. The LUKS header in the nightly set | Left out (CTO). #13633 becomes required if "any LUKS header copy is found outside the keyward escrow bucket", and old passphrases would open that copy. A damaged header is repaired by restoring to a new volume, at a cost of up to a day of saves. Adding it later needs a new CLO ruling. |

## Decision

### 1. What is copied

Every night the host writes one **set**:

1. **One object per repository that is switched on:** the git bundle of all refs, the `shallow` file if there is one, and the save-ordering counters (`fence/*.gen`). The counters are not in a bundle, and without them a stale writer could overwrite newer work after a restore.
2. **The file list,** one object. For each of those repositories: the workspace id, the object name, the size and SHA-256 of the encrypted object, the refs with their commit ids, the shallow boundaries, the counters, and any failure. It names every such repository that was lost without a normal removal. It also holds the time and the number of repositories found, copied and empty.

The root disk is never copied.

**A nightly trial restore proves each bundle before it is uploaded.** The host makes a new empty repository, puts the `shallow` file in place, and fetches every ref from the bundle. All of these must hold: the fetch exits 0, at least one ref arrives, the names and commit ids equal the file list, and `shallow` is identical. `git fsck` comes last and is never enough alone. The scratch space is on the encrypted volume, outside `repositories/`, and is wiped before and after each run. If free space is low, the run fails.

**An empty repository** has no object, because git refuses to write an empty bundle. It counts as empty only if it has no loose and no packed refs.

**A repository that is lost is an alarm. A normal removal is not.** Every normal removal goes through `git-data-remove.sh`, which notes the workspace id in a small removal log on the encrypted volume. The host also keeps a state file there: which repositories the last complete run found, whether each had at least one ref, and the date it was last found intact. Both cover the whole store, whatever list the switch holds.

A run counts as failed if:

- it finds no repositories;
- a repository from the state file is missing and the removal log does not name it;
- a repository that had refs has none. A normal save never deletes refs, so this is always a fault;
- more repositories were removed since the last run than a small fixed limit; or
- there is no state file, or an empty one, as on a new volume, on the first run or after 28 days without a run.

The set is still uploaded. A log entry explains a missing repository only if it is newer than the start of the last run that found it. After every complete run the state file moves on; every log entry older than the start of that run is deleted. An unexplained loss stays in the state file, and a repository that lost all its refs keeps its mark and its date, so every run fails until the repository and its refs are back or it is removed in the normal way. Nobody can accept a loss to silence it. Only counts leave the host.

**Time limit for names: 28 days.** At the start of every run, entries in either file older than 28 days are deleted, because no copy is left to restore by then. If the job does not run, both files are deleted by hand over the pinned root route, so that no name of a removed workspace is older than 30 days. The nightly alarm for a lost repository ends with its entry. That does not settle the loss: the issue in section 8 stays open until the record below is complete. With the switch `off`, the job deletes both files. The removal script writes only while a state file exists, so no name is kept before the legal texts are published (step 10).

**An unexplained loss is treated as a possible personal data breach from the first failed run** (GDPR Articles 4(12) and 33). The CLO agent's assessment starts the same day. The 72 hours of Article 33(1) count from the moment Jikigai is aware of the loss, not from the end of the assessment. The private record states the repository, the cause, the effect and what was done. The breach register, which is public, gets an entry without an identifier.

**Which repository was lost** is written in the newest file list, which the owner can open with the recovery key. Until step 13 the lists name only the owner's workspaces. For any other repository there is no backup yet, and the name is read from the state file over the pinned root route, never into a run log.

**A "good set"** is a complete set from a run with no failure. It decides the alarm. A restore looks at each repository separately: it uses the newest complete set whose list says that this repository was copied and passed its trial restore. One lost or failed repository therefore does not spoil the set for the others.

**One set a night.** The job never starts a second set in one night, also after a repair: it runs again at its next normal time. A set that a broken run left unfinished fails the check for its own night only.

**One failed repository never stops the others.** The set and its list are still uploaded, the list names the failure, and the run counts as failed.

**Names and completeness.** The set id is the UTC start time. Objects are `daily/<set id>/<random>.age`. The file list is `list.age`, uploaded last, after every other object is confirmed. A set without `list.age` is incomplete and counts as failed. No name contains a workspace id. The random part is new every night, so nothing links one night's object to the next by name. Cloudflare still sees the number of objects, their sizes and their times.

**Weekly copy.** The weekly copy, under `weekly/`, is the same ciphertext with the same set id and names; only the prefix differs. The list stores names without the prefix. A weekly copy is written when there is none, or when the newest one is at least six and a half days old. The half day absorbs a start time that varies. If the newest one came from a failed run, the next good run writes another. It is never copied from an older daily object, because that would keep content longer than the weekly period.

**The file list is not signed.** When a run ends, the host reports the set id and the SHA-256 of `list.age` through `git-data-emit`. The outside check (section 8) compares that with the object in the bucket and prints both in its own run log. A restore uses only a set whose digest matches one of these records. If neither record can be read, the owner decides; the set is not refused automatically. This stops a set planted by someone who has only the upload key. It does not stop someone who can read all of `prd_git_data`, because the token for these reports is in the same config and the recipient is public. Such a set shows up as a second set in the same night, which the outside check refuses. After any suspected leak of that config, restore only from sets made before it. It does not stop a broken-into host either. The digest records are kept 90 days, longer than any set can live (about 29 days).

**Encryption.** Each object is encrypted on the host with `age` before upload. Plaintext never touches the root disk, which is not encrypted; only ciphertext may wait there. git runs as the `git` account, not as root, because that account can write to the repositories' own configuration. The upload key is never in git's environment.

### 2. A consistent copy while saves are running

- **Per repository: consistent, with no pause in saving.** Read `shallow`, create the bundle, read `shallow` again, and match the bundle's own ref list (`git bundle list-heads`) to the store's refs. If a save landed meanwhile, try again, up to 3 times, then count that repository as failed. Any error output from git fails it too. Objects dropped by a forced push stay for two weeks (`git-data-gc.sh`), far longer than a bundle takes.
- **Across the store: not one moment in time.** Repositories do not refer to each other, so this is accepted.
- **Maintenance.** The backup and `git-data-gc` must not overlap. The existing lock (`/run/git-data-gc/lock`) disappears when that unit stops, so both need a shared lock at a path that lasts.
- **Deletion during a run.** The script checks that the repository still exists after bundling and just before upload, and discards the object if it is gone. It must not hold `.init.lock` while bundling, because that would block account deletions. A deletion in the last seconds can leave one copy, which expires as usual.
- **A frozen or unverified store.** If `.cutover-freeze` exists, or the store is not the verified encrypted device (the check in `git-data-gc.sh`), the run stops and counts as failed.

### 3. The account, the bucket and the periods

**A new Cloudflare account that holds only backup buckets (ruled by the CTO, preferred by the CLO, not yet agreed by the owner).**

- **Why:** no CI job gets an admin token for it, or a write token for the real bucket, so no job can delete both the Hetzner volume and the backups. The rehearsal job holds a key for the synthetic bucket only. The Terraform root is applied attended, with a short-lived token.
- **What the owner does in person:** open the account in Jikigai's name, enter a card (R2 needs its own checkout; the $5 Workers plan is not needed), and set up a separate second factor. The terms are the same, but are accepted and recorded again (list A in section 9).
- **What remains:** whoever holds the owner's login to both Cloudflare and Hetzner can still delete both copies.

**The bucket** is dedicated, with `jurisdiction = "eu"`, which cannot be changed later. That fixes where the bytes are stored; the legal safeguard for the transfer is encryption before upload. No lock is ever "indefinite". A lock wins over an expiry rule and also blocks overwriting.

| Prefix | Lock | Expiry |
| --- | --- | --- |
| `daily/` | 7 days | 7 days |
| `weekly/` | 28 days | 28 days |
| `handover/` | none | 7 days |
| whole bucket, catch-all | none | 30 days, so that an object under any other name cannot stay for ever |

| What follows from these rules | Period |
| --- | --- |
| Copies kept | 7 daily and 4 weekly, normally 11 sets |
| Longest life of a copy after its repository was removed | 28 days plus Cloudflare's removal time ("typically within 24 hours"), so about 29 days |
| If every later run fails: work and repositories newer than the last weekly copy | gone 7 days after the last good run |
| If every later run fails: everything else | gone 22 to 28 days after the last good run, depending on the weekday |

**A second bucket** on the same account, `…-rehearsal`, only ever holds synthetic data, also with `jurisdiction = "eu"`. It has the same rules with one-day periods and its own key. Step 6 stores that key in `prd_terraform`, and the rehearsal root copies it into its scratch config for each run. If real content ever reaches this bucket, it is deleted as soon as the one-day lock ends and the CLO is told at once.

**Terraform route.** A new small root for both buckets, pinned to `cloudflare/cloudflare` `~> 5.30`, using `cloudflare_r2_bucket`, `cloudflare_r2_bucket_lifecycle` and `cloudflare_r2_bucket_lock`. The first two are already used this way in `apps/factory-orchestrator/infra/storage.tf`; the lock resource is new to this repository and does not support `terraform import`. The repository already locks one bucket through the API (`apps/cla-evidence/infra/object_lock.tf`), because that root is on provider 4.x, which has no lock resource. On 5.30 Terraform sees a changed rule. The real bucket carries `prevent_destroy`. The root is never applied by a merge.

### 4. The host's key

One R2 key, for this bucket only, with "Object Read & Write" (`Workers R2 Storage Bucket Item Write`).

| It must not be able to | Is that so? |
| --- | --- |
| Change lock or expiry rules | Yes. That needs the account-level `Workers R2 Storage Write`. |
| Delete or overwrite a copy inside its lock period | Yes. The lock answers `409 ObjectLockedByBucketPolicy`. |
| Reach another bucket | Yes. The token names one bucket. |
| Delete at all | **No.** Between the end of the lock and Cloudflare's own removal, about a day, it could delete a copy that is due for deletion anyway. It could also delete from `handover/`, which has no lock. |
| Read | **No.** It can list and download ciphertext, which it cannot open. |

**Ruled by the CLO: the lock satisfies list A,** because the host cannot destroy a copy before it expires. These answers come from the documentation. Before the first real backup, three refusals are measured with synthetic objects: an early delete, an overwrite and a rule change.

**What remains.** From the day of a break-in on the host, its new copies cannot be trusted, and the last good one expires on the schedule in section 3. It can also upload junk that stays locked and billed until it expires; the outside check watches for that.

**Creating the key.** The owner creates it in the Cloudflare dashboard, it is tested, and it is written to `prd_git_data`, where the scripts read it with `--only-secrets`. Deriving the S3 secret from an API token is not used: it failed here before (`2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`) and would leave a copy in Terraform state.

### 5. The recovery key

- **Type:** a post-quantum hybrid recipient (`age1pq1…`, ML-KEM-768 with X25519), as keyward uses, because a copy taken today could be opened by a future quantum computer. It needs `age` 1.3 or newer; Ubuntu 26.04 packages 1.2.1, so `age` ships as a pinned binary. It is a new key, not keyward's.
- **Made and stored offline** by the owner, on a machine with no network connection, as **two copies in two buildings, both in the EEA**. Not acceptable to the CLO: any online service (password managers, cloud drives, email, chat, phone photos), the owner's everyday computer or phone, and Hetzner, Cloudflare, Doppler or GitHub. The exact places are the owner's choice and are not recorded here. Using the key follows the conditions in section 7.
- **The public half** (1,959 characters for keyward's key of the same type) does not fit in the boot configuration. It is committed to the repository and shipped inside the hash-pinned download. The real bucket, its address and the recipient are constants in that download, not settings in Doppler. The script takes other values only when the Doppler config name written on the host at boot is a rehearsal config (`prd_git_data_rehearsal_…`), and it reads that name from the host's own file. On the real host any other bucket or recipient fails the run before git is started.
- **Losing both copies** makes every existing backup permanently unreadable; nobody can help. The live store is not affected, but there is no backup until a new key is made and a new set has run. The quarterly rehearsal uses the two copies in turn, so a lost or damaged one is noticed within six months.
- **Rotation:** only if a copy may have been seen or a storage place changes. The new public key needs a new pinned download and so a host replacement. Keep the old private key until every set made with it is gone, then destroy it. After suspected exposure, also use the early-deletion route for the old sets.

### 6. Early deletion (owner only)

Normal account deletion does not use this route; those copies expire. It is for a court or authority order, unlawful content, or serious harm. Click-level detail goes to a runbook.

1. The CLO records the ground and the affected workspace on a private record. No workspace id goes into a public issue.
2. Remove the repository from the live store first. Otherwise the next night copies it again.
3. The owner opens the file list of every live set with the recovery key, checks `handover/` for copies of the same repository, under the conditions in section 7, and writes down the object names.
4. The owner creates a Cloudflare token with `Workers R2 Storage Write` and a one-hour expiry. Cloudflare offers no bucket-level version of this right. On the separate account, if agreed, it reaches only the backups; on the Soleur account it would reach every R2 bucket there, Terraform state included.
5. Revoke the host's key first, and check that a read with it is refused. Only then save the lock rules and remove the set rules that block a named object; normally that is both. They stay off for as short a time as possible and never longer than one hour. If the work is not finished by then, put the rules back and start again. The hourly check will raise the alarm while the rules are off, and until the next good run because an object is missing. That is expected and is not muted.
6. Delete the named objects and read back that each one is gone.
7. Restore the original lock rules, read them back, and check that a Terraform plan shows no change. Then create a new host key and store it in `prd_git_data`, before the next nightly run. The private record states when each rule was removed and restored.
8. Revoke the token and record the times. The private record marks the workspace **"do not restore"** until the last list that names it has expired (CLO, list A).

Not during a nightly run, and never while a break-in on the host is suspected. This is rehearsed once on synthetic objects before the switch-on.

**Ruled by the CLO:** the file lists may keep naming the workspace until they expire, because rewriting them would restart the clock or damage other users' backups. If the order covers identifiers, or a branch name is itself the unlawful or harmful content, stop and ask the CLO for a ruling on that case.

### 7. Restore

**Rules for every restore**

- Without a database restore, restore only if `git_data_erasure_owner_gone` answers false for the workspace. If it does, but a `git_data_erasure_pending` row names the workspace, hold the repository until its user asks for it: an aborted deletion can leave such a row for a user who is still there. The `workspaces` row is not evidence, because it survives account deletion.
- **After a loss, the remaining copies keep expiring while you work.** Nothing extends them. Restore first and look for the cause afterwards.
- **Not covered here:** deleting *accounts* again after a database restore (#14810). It does not block the backups.

**After a database restore, every repository is held.** This applies to every set made before that restore.

- The newest complete file list made before the loss that led to the database restore decides. Later lists, for example from a new and empty volume, say nothing about who left. A repository that this list does not name is not restored, unless there is written evidence that it was lost and not removed. An entry that says it was lost without a normal removal counts as such evidence. It shows that the repository was lost, not that the workspace still exists, so the next rule applies to it too.
- A repository that the list does name is restored only after its user asks for it, signed in or from the account's email address. For the owner's own workspaces, the owner's confirmation is enough.
- The restored database is not evidence that a workspace still exists. Neither is the absence of a deletion log line.
- A deletion log line, or a Sentry event for an unconfirmed removal, means the repository is not restored.
- If held repositories have to be restored, the owner sends one factual email to those accounts within two days after the database is back. It names the last day on which the work can still be restored. It contains no marketing. No answer means no restore.
- Copies downloaded for a restore stay encrypted until they are opened. They are deleted once the repository is restored or refused, and at the latest when the stored copy would have expired: 28 days after the set was made.
- Holding a repository never deletes anything in the live store (#14712).

**Where a real restore decrypts.** On the owner's computer, under the rehearsal conditions. The recovery key never goes to a server. The new store host makes a one-time `age` key. Its public half is read over the existing pinned root route, never from the log. The owner's computer opens each object in memory, encrypts it again to that key and uploads it to `handover/` with a one-day token. It also uploads a list with the SHA-256 of every object there and the content the restore must match. The SHA-256 of that list goes to the host over the same pinned root route, and the host checks both before it decrypts anything. If a break-in is suspected, the old host key is revoked first. Each object in `handover/` is deleted as soon as its repository passes the comparison, and at once if its workspace is removed in the meantime. It has no lock, and its own rule ends it after 7 days. The private half of the one-time key stays in memory or on the encrypted volume, and is destroyed when the restore ends.

**One repository at a time, while the store stays on.** Nobody else's saving stops. After a total loss, an empty store is put back into service first (condition C5) and is then filled the same way.

**Steps for one repository:** check the digest of the file list (section 1) and the SHA-256 of the encrypted object, and decrypt. Build the repository in a folder on the encrypted volume, outside `repositories/`: create it empty, put the `shallow` file in place, fetch all refs from the bundle, set the counters, compare. Only then move it into place in one step, under the same `.init.lock` that provisioning and removal use. If a repository with content is already there, because the user saved again after the loss, it is never replaced (condition C1).

**The counters: one rule for every restore.** For each worktree, G is the higher of the database value and the backup value, plus 1,000,000. G is written into the prepared repository first. After the move it is written to the database, creating the row if it is missing, with a dummy lease holder and an expired lease. The next save then takes G+1 (`acquire_worktree_lease`). A counter is never lowered. From the move on, the store refuses every session from before the restore, because its number is below G; that work stays in the web copy and goes out with the next save.

**Rehearsal**

1. **Synthetic, before the first real backup.** On a throwaway encrypted host in the EU, using the existing rung-2 rehearsal root (`apps/web-platform/infra/rung2-rehearsal/`) and the rehearsal bucket, with made-up repositories. The throwaway key is made on the rehearsal host itself. For the `handover/` test, a second machine plays the owner's computer and holds that key instead. It must include a shallow repository, an empty one, one with tags, one with several worktrees, one deleted between two runs, and the cases in step 8.
2. **Real, before any public promise, then every quarter.** On a computer controlled by the owner, physically in the EEA. The set is downloaded as ciphertext and decrypted, restored and compared in memory only. Conditions, checked and recorded each time:
   - The disk is fully encrypted. Swap is off or in memory only. Hibernation and core dumps are off.
   - No AI agent, remote-control, screen-sharing, cloud-sync or backup program runs while the key or decrypted content is in memory, and neither is ever placed in a synced folder.
   - Nobody opens user files. Only counts, ref names, commit ids and check results are compared. The saved record holds only counts, pass or fail, and times.
   - The key is read from its offline copy and never saved on the computer. The computer is restarted afterwards.
   - Repositories are opened one at a time, so only the largest one has to fit in memory. If that fails, or a condition is not met, stop and use another computer that meets them all. The recovery key never goes to a server.

The same conditions apply when file lists are opened (section 6). The computer is recorded and checked before the first use: the GDPR Policy and the Article 30 register say that the workstation is not fully encrypted, and the CLO could not confirm that this is still true.

**What is compared:** the number of repositories restored against the list; for each repository, the full set of ref names and commit ids; the shallow boundaries; the counters; and `git fsck` last. A repository with zero refs fails unless the list says it was empty.

### 8. Failure detection

**One alarm, fed from outside the host.** This is unlike ADR-283, where the host pings. The heartbeat is armed as ADR-117 requires. An hourly GitHub Actions job, started by the web watchdog clock (ADR-248) like the existing heartbeat feeders, reads the bucket with an "Admin Read only" token and the host's result rows from Better Stack. It pings `soleur-git-data-backup-prd` (period 3600, grace 7200, born paused) only if all of these hold:

- the newest good set is at most 26 hours old, and the newest weekly set at most 8 days;
- its object count and the `list.age` digest match the host's row;
- each night has at most one set with a `list.age`, every set whose `list.age` was uploaded in the last 26 hours has a row from the host, nothing lies outside `daily/`, `weekly/` and `handover/`, and the total size is below the committed limit;
- the live lock and expiry rules equal the committed ones.

If a check fails, it pings the heartbeat's `/fail` address. If the job itself stops, the heartbeat times out. A missed run therefore pages at most about 29 hours after the last good run started. When the alarm starts, the job opens one GitHub issue, so that it does not rest on one email. It opens another when the newest complete set passes 26 hours while the alarm is already on, because then the copies are running out. A person closes an issue once the private record is complete; the job never does. The repository is public: the log and the issue say only "passed" or "failed", with a set id and a digest. They never show a cause or a count, and nobody adds one, or a workspace id, in a comment. The cause is in Better Stack and in the private record. A normal deletion opens no issue, unless one night has more of them than the limit in section 1. The host does not ping, and holds no heartbeat URL.

The host sends counts and a reason word through `git-data-emit`, never a repository name, because the name is the user id. The CLO refused sending the workspace id of a lost repository to Sentry. A shortened one-way code of the id through `git-data-emit`, matched against the live accounts, would be acceptable, but only after #14811 has one more sentence for it and the CLO has been asked. Until then, only counts leave the host. Better Stack sends **email only** unless the paid escalation policy is on (`var.betterstack_paid_tier`).

| A green heartbeat proves | It does not prove |
| --- | --- |
| A good set was made within the last 26 hours, and a weekly one within 8 days | That the uploaded copy can be restored |
| By the host's report, no repository went missing without a normal removal, none lost all its refs, and every one switched on was restored on the host from its bundle with the same refs | That a repository's content is undamaged, or that no single branch was lost inside a repository that still has others |
| The bucket holds the number of objects and the file list that the host reported | That the recovery key still exists and opens the copy: the host cannot decrypt what it uploads |
| The live lock and expiry rules are the committed ones | That the host is honest: a broken-into host can report a good run and upload junk |
| | That every removal was wanted: whoever can use the removal script can delete repositories, and only an unusual number raises the alarm |
| | That each repository was already up to date, or that a deleted user's repository did not come back (#14711) |

**If the alarm is ignored, every backup is gone** on the schedule in section 3, because expiry does not wait for new copies, and nothing extends it. The target is to repair a failure within 6 days of the last good run, before the newest work leaves the backups. If that is missed, the owner is told the same day which date the last copy goes. While only the backups fail, the live store still holds everything.

### 9. Retention and erasure

- The periods are in section 3. **The clock starts when the store confirms the removal**, not when the user clicks delete. The owner accepted on 2026-12-27 that a deleted user's repositories stay, encrypted, for up to about 29 days after that.
- **#14711** (a save already under way can re-create a deleted repository) blocks any public promise, but not the build, because each re-created repository is copied again every night. Repositories without an owner are counted and erased before the first real backup, and a scheduled sweep must exist before the promise.
- **#14712** (an aborted deletion leaves a false marker) does not block the promise. The markers are the erasure tombstones on the web hosts, not the database rows in section 7. No restore may rely on them until it is fixed.
- **Wording:** "within 30 days after our repository store confirms the removal", never "of your request".
- The legal gates are lists A, B and C on #14799, **with these CLO changes** (2026-12-27 unless dated otherwise):

| List | Change |
| --- | --- |
| A | Host key, new text: "The host's key is limited to this one bucket and cannot change its rules. The bucket lock stops it deleting or overwriting a copy before the copy's lock period ends. During an early deletion the lock is off for at most one hour, and the key is revoked first." |
| A | Account, new text: "on the Soleur account, or on a separate Jikigai account that holds neither Terraform state nor the LUKS key release". Its admin token stays out of the shared apply job. |
| A | Recorded for a new account, in `cloudflare.md`, the `compliance-posture.md` note and the PA-36 vendor row: account id; contracting entity and country from the billing profile; acceptance date; terms version; DPA version, with a link to the text read on that day (on 2026-12-28 the CLO read ["Version 6.4, effective April 3, 2026"](https://www.cloudflare.com/cloudflare-customer-dpa/)); and that the account holds only backup buckets: the real one, and one for rehearsals that only ever holds synthetic data (CLO, 2026-12-28). Cloudflare's updated terms take effect on 2027-01-15: read them again then, and before the first real backup if that is later. |
| A | The catch-all expiry at 30 days (2026-12-28), no workspace id in object names, and the early-deletion mark "do not restore" (section 6). The line that let a header-only backup start early is gone. |
| B | The three refusals in section 4 are shown with synthetic objects, and the outside check runs. The third-party LIA also covers the state file and the removal log (2026-12-28). No single job or stored credential can delete both the Hetzner volume and the backups. |
| B | 2026-12-28, replaces the "Restore rule" line on #14799: "The hold rule in section 7 is written, and one synthetic replay passes: a workspace deleted after the newest list is not restored after a pretended database restore." |
| C | The public promise also needs condition C5 (CTO, 2026-12-28). #14711 and the sweep stay in this list. |

## Consequences

**Better:** losing the volume, the server or the Hetzner account no longer loses users' saved work; at most about one day of saves, if the last run was good. #13633 can be looked at again once a restore has passed. It does not become mandatory.

**Worse:**

- Cloudflare, a US-owned company, becomes a processor for repository content in encrypted form. It holds no key. The owner accepted this on 2026-12-27 while the EU-US Data Privacy Framework is under appeal.
- The owner must look after a key that nobody can replace, and has to be there in person for a real restore.
- After a database restore, users get their repository back only when they ask for it, and only while a copy still exists: at most 28 days after it was made.
- The removal script, which carries out account deletions, gets one more line to maintain.
- Changing the script, its schedule or the public key needs a new pinned download, a rehearsal and a host replacement.
- **Other users' work has no backup until step 13, at least 30 full days after the notice.**
- The nightly trial restore needs free space and disk time on the volume it protects.

**Not covered:** the web hosts' working copies, the database, the Inngest store (ADR-282), and work that was never saved to the store.

## Cost Impacts

Prices read on **2026-12-27** from Cloudflare's R2 pricing page. Standard storage goes from $0.015 to **$0.0185** per GB-month: from 2027-01-01 for new subscriptions, and from 2027-03-15 for existing ones. The first 10 GB on each account, the first million writes a month and downloads are free. Each of the 11 sets is a full copy.

| Store size | Stored | At $0.015 | At $0.0185 |
| --- | --- | --- | --- |
| 0.4 GB at most (today: 4% of the 10 GB volume; maintenance log of 2026-12-27 03:32 UTC, read by the CTO agent) | 4.4 GB | $0 | $0 |
| 4 GB | 44 GB | $0.51 | $0.63 |
| 100 GB | 1,100 GB | $16.35 | $20.17 |

- These match the figures the owner approved. While expired copies wait for removal there can briefly be 13, which makes the last row at most $23.87. That row also assumes a bigger volume.
- The heartbeat adds nothing if a slot is free (17 of 20 used). Each synthetic rehearsal costs a few cents of server time.
- `knowledge-base/operations/expenses.md` gets its row when the bucket is created. Its R2 row still quotes $0.015.

## NFR Impacts

- **NFR-031 (Periodic Backup & Recovery):** today "Not Implemented" for the server volumes. For git-data it moves to Partial at step 11 and to Implemented after step 12. This ADR does not change the register.
- **NFR-026 and NFR-027 (encryption):** new rows for the buckets and the upload connection go into `scripts/encryption-posture-ledger.json` with the Terraform change (ADR-140, ADR-343).

## Principle Alignment

- **AP-001 (Terraform only), AP-003 (R2 state backend), AP-009 (Never delete user data):** aligned. The early-deletion route is an owner-only exception that ends with a plan showing no change. The expiry rules delete copies, never the live store.
- **AP-008 (Doppler for all secrets):** **deviation**, for the recovery key only. Doppler is a US company and holds the credentials the key must survive.
- **AP-007 (Exhaust automation before manual steps):** **deviation.** The account sign-up needs the owner's card and second factor, the upload key is made by hand to keep it out of Terraform state, and only the owner may use the recovery key.
- **ADR-329 (Cloudflare resources on the Soleur account):** outside its scope, as keyward is. **AP-012 (New vendor checklist):** an existing vendor with a new role; the CLO lists cover it.

## Order of work

"Go" means a separate typed go from the owner, naming that step. "Own act" means that only the owner can do it. The host replacement for #14762 does not wait for this work (owner, 2026-12-27).

| # | Step | Go | Needs first |
| --- | --- | --- | --- |
| 1 | This ADR reviewed and merged | no | |
| 2 | Legal texts ready in #14811: the CLO's changes made and compared once more, and the owner's answer on keeping a set longer included | no | |
| 3 | Owner makes the recovery key, stores two copies, and encrypts and decrypts a test file with each of the two copies | own act | 1 |
| 4 | Terraform root for both buckets merged, not applied | no | 1 |
| 5 | Open the Cloudflare account, if the owner agrees, and record the items in list A | own act | 1 |
| 6 | Create both buckets, their rules, two upload keys and the "Admin Read only" token for the outside check; read everything back. The three refusals in section 4 are shown in the rehearsal bucket, then once more with the host's key on one synthetic object under `daily/`. | **go** | list A, 3, 4, 5 |
| 7 | Scripts, pinned archive, outside check (not scheduled yet) and paused heartbeat merged. The archive needs the public key and the new account's id | no | 1, 3, 4, 5 |
| 8 | Synthetic rehearsal: a restore through `handover/`, the C1 test, an emptied store, a normal removal that passes, a lost repository, a new volume, the hold-rule replay and the early-deletion drill | **go** | 6, 7 |
| 9 | Replace the git-data host to install the jobs, switch `off` | **go** | 8; fresh rung-2 boot evidence for the changed template merged (`git_data_rung2_rehearsal_gate`) |
| 10 | Merge #14811, which publishes the legal texts, and send the notice; the 30 days start | **go** | 2 |
| 11 | Switch on for the owner's workspaces: turn on the outside check before the first run, which fails because there is no state file yet. Arm the heartbeat after the second run is good and a ping is measured | **go** | 9, 10, and list B except "the outside check runs", which this step completes |
| 12 | First real rehearsal, on the owner's own set; then every quarter | own act | 11 |
| 13 | Switch on for everyone, on a night when a weekly copy is due, and not before the start day named in the published texts (publication day + 31 days, which gives 30 full days of notice). If the switch-on is later than that day, the date in the texts is corrected first | **go** | 12, all of list B |

The public promise is not a step here. It is in list C on #14799, and it also needs C5.

**The switch.** The host reads one value at run time: `off`, a list of workspace ids, or `all`. With `off` the run deletes the state file and the removal log, reports `off`, uploads nothing and ends. The owner supplies the ids of their own workspaces. A missing, empty, unreadable or unknown value fails the run and never counts as a position. An id with no repository in the store also fails the run, but the others on the list are still copied.

### Conditions on the build

Set by the CTO on 2026-12-28. The missing numbers belonged to mechanisms that are gone (rulings 5 and 8).

| # | Status | Content | Blocks |
| --- | --- | --- | --- |
| **C1** | **Replaced 2026-12-28; test open** | A restore of one repository into a store that stays on. The first answer turned saving off for everyone, and no built route could turn a filled store on again. | Test in step 8: while another repository is being saved, a session from before the restore is refused, the next save is accepted, a removal during the restore wins, and a repository that already has newer saves keeps every one of them and gets only its missing branches added. |
| **C2** | **Replaced and answered; test open** | No recovery key is sent to any host. A real restore uses `handover/` (section 7). | Test in step 8 with synthetic data. |
| **C5** | **Open; owner: CTO** | A reviewed way to put a new, empty volume into service after the old one is lost. The rotate route refuses a store that has ever been live. Filled stores need no route of their own, because repositories are restored one at a time into a store that is already on. Track it with #8571. | The public promise (list C), not the switch-on. Waiting would leave users with no backup at all. |
| **B1** | **New** | The removal script writes its log line before it deletes, also when the repository is already gone. A failed write never stops a removal. The extra line fits the boot configuration, measured after the archive change; if it does not, the CTO rules again. | Step 7 |
| **B2** | **New** | The loss check also notices a repository that was lost and saved again between two runs, by its creation time in nanoseconds. A restore updates that entry. | Step 8 |
| **B3** | **New** | The limit for removals in one night starts at two and is a constant in the archive. | Step 7 |
| **B4** | **New** | Three tests: a removal during a run is not a loss, a removal with a stopped backup job still works, and a real loss after a failed removal is still an alarm. | Step 8 |
| **B5** | **New** | A repository that disappears from `handover/`, or does not match the list there, stops that restore and nothing else. | Step 8 |

## Rulings

Rulings 1 to 11 were made on 2026-12-27; four of them were changed on 2026-12-28. Rulings 12 to 20 were made on 2026-12-28; two of them were changed the same day, in the CTO's second ruling.

| # | Question | Ruled by | Ruling |
| --- | --- | --- | --- |
| 1 | Is "the lock prevents deletion" enough? | CTO (design), CLO (list A) | Yes. Option H stays deferred. |
| 2 | Which Cloudflare account? | CTO; the CLO allows either and prefers a separate one | A new account for the backups only. **Proposed until the owner agrees.** |
| 3 | Does the ADR-282 bar carry over? | CLO | No. ADR-282 is unchanged for Inngest. |
| 4 | The LUKS header and #13633 | CTO, confirmed by the CLO | No header; #13633 is not amended. The header item of #13350 is met this way. |
| 5 | How a restore knows what was removed | CTO and CLO | **Reversed 2026-12-28:** by the hold rule in section 7. The first ruling, a timer that uploaded a record of each removal, missed a repository that was removed and re-created at once. |
| 6 | May file lists keep naming an early-deleted workspace? | CLO | Yes, until they expire, with the exception in section 6. |
| 7 | Where a real set is decrypted | CTO and CLO | **Reversed 2026-12-28:** on the owner's computer, not on a throwaway host. |
| 8 | How a planted set is recognised | CTO | **Reversed 2026-12-28:** by the digest, not by a signature with the host's SSH key, which needed an archive of old keys. **Upheld, claim corrected 2026-12-28 (second ruling):** the digest stops a thief who has only the upload key, not one who read all of `prd_git_data`; a second set in one night shows that one. |
| 9 | Counters after a restore | CTO | One rule: the higher value plus 1,000,000 (before 2026-12-28: plus 1), written to both sides. **Amended 2026-12-28 (second ruling):** saving is no longer stopped for everyone; repositories are restored one at a time into a store that stays on. |
| 10 | How the upload key is made | CTO | In the dashboard |
| 11 | One pinned archive with the liveness files | CTO | Yes |
| 12 | Nightly trial restore | CTO | Yes (section 1) |
| 13 | Weekly copy | CTO | A separate upload of the same ciphertext (section 1) |
| 14 | Lost or emptied repositories | CTO | The loss check (section 1). **Amended 2026-12-28 (second ruling):** it stays, but acceptance by the owner is gone. The removal script records normal removals, and an unexplained loss cannot be waved through. |
| 15 | Alarm | CTO | One, fed from outside the host (section 8) |
| 16 | Switch | CTO | One value; anything unclear fails the run ("Order of work") |
| 17 | Where the rehearsal uploads | CTO | A separate rehearsal bucket (section 3) |
| 18 | Rotation of the recovery key | CTO | Not on a calendar, only for cause (section 5) |
| 19 | Keeping one set longer | CLO (limits), CTO | **Reversed 2026-12-28 (second ruling), if the owner agrees:** nothing is kept longer. |
| 20 | Can a changed setting redirect the backups? | CTO | No: bucket, address and recipient are constants in the pinned download (section 5). |

## Still open with the owner

Not needed while the design is postponed (2026-12-28). They come back when it is picked up again.

1. **Open a separate Cloudflare account?** The CTO recommends yes: it costs $0 a month at today's size, and with the existing account one of our automated jobs could delete both the data and its backups. The CLO allows either and also prefers a separate one.
2. **Where do the two copies of the recovery key live?** Two offline copies in two buildings, both in the EEA. The CTO and the CLO advise the owner directly. The places chosen are recorded privately and never in this repository, which is public. The list A record says only that the condition is met, and on which date.
3. **Keep one good set longer when new backups keep failing?** Not decided; the design above keeps nothing longer. The CTO and the CLO both advise no: while only the backups fail, the live store still holds everything.
   - **Yes costs** up to five sessions with the recovery key, one at the start and one in each of the next four weeks. If one is missed, that set must be deleted. The CTO and the CLO must first rule on the mechanism again.
   - **No costs** the last copy if the backups fail for more than about three weeks without a repair and the store is lost after that. A later yes needs a new 30-day notice.

## Open with the CLO

Nothing. The CLO's changes A1 to A12 and L1 to L6 of 2026-12-28 are ruled and are in the text above; A13 applies only to a yes on question 3.

## Legal texts

The public wording, the register entries and the DPA template are in draft PR #14811, and only there. Merging that PR publishes them and starts the 30-day notice, so it needs its own typed go (step 10). This ADR publishes nothing. If this design changes what is stored, where, for how long or who can open it, #14811 changes first and the CLO reviews it again. That applies now: before step 10, #14811 must carry the CLO's final list of 2026-12-28, and the CLO compares it once.

## Dissents

- **CLO, strict view:** a lock that blocks deleting one person's copy fails "without undue delay" (GDPR Art. 17). Not settled. Accepted because the period is short, an early-deletion route exists, and the store has no other copy. **Opposite view:** encrypted data is not personal data for Cloudflare. Not relied on.
- **CLO, refused:** "never deleted early" as an absolute. This is why section 6 exists.
- **CTO, on the separate account:** a fourth account is one more login to protect and lose, and the lock alone already stops a hacked host. Recommended all the same, because moving later means a new bucket.

## Diagram

`gitDataBackupStore` in the `containers` view (`knowledge-base/engineering/architecture/diagrams/views.c4`), marked as not built, with connections from the git-data store, the owner and GitHub (the outside check, read only).

## Sources read (2026-12-27)

- R2 [API tokens](https://developers.cloudflare.com/r2/api/tokens/), [temporary credentials](https://developers.cloudflare.com/r2/api/s3/temporary-credentials/), [bucket locks](https://developers.cloudflare.com/r2/buckets/bucket-locks/), [object lifecycles](https://developers.cloudflare.com/r2/buckets/object-lifecycles/), [data location](https://developers.cloudflare.com/r2/reference/data-location/), [pricing](https://developers.cloudflare.com/r2/pricing/)
- Terraform provider `cloudflare/cloudflare` documentation at tags [v4.52.7](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.7/docs/resources), [v4.52.12](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.12/docs/resources) and [v5.30.0](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v5.30.0/docs/resources)
- `age` [v1.4.0](https://github.com/FiloSottile/age/tree/v1.4.0) manual, and the Ubuntu 26.04 package version from Launchpad

**Not verified:** how a real R2 bucket behaves (lock refusals, whether the 7-day rule for `handover/` works beside the 30-day one, how fast a revoked key stops working, whether the read-only token can read the lock rules); how long a run and its trial restore take on the host; the 90-day log retention, which was read in `variables.tf` and not from the live service; whether one more line in the removal script fits the boot configuration; the counter step in the database and `handover/`, which come from reading the code; Hetzner Object Storage's lock support; and the bundle test on the host's own git version.
