---
title: "git-data nightly encrypted off-provider backups with a tested restore"
status: adopting
date: 2026-12-27
issue: 14799
related: [8571, 13350, 13633, 14711, 14712, 14762, 14796, 14804, 14810, 14811]
related_adrs: [ADR-068, ADR-117, ADR-140, ADR-198, ADR-239, ADR-248, ADR-282, ADR-283, ADR-329, ADR-338, ADR-341, ADR-343, ADR-344]
related_runbooks: [git-data-luks-cutover-5274.md]
brand_survival_threshold: single-user incident
---

# ADR-356: git-data nightly encrypted off-provider backups with a tested restore

> **Status: adopting. Nothing described here exists yet.** No bucket, key, script, alert or host change has been made. This record fixes the design so that it can be reviewed first. Every production step in "Order of work" that is marked "go" needs its own typed go from the owner. The CTO set this rule: `accepted` only after step 12 has passed and one full 28-day cycle has been measured.

**Sources.** On 2026-12-27: issue #14799 and its three comments (CTO agent design, CLO agent ruling, the owner's acceptance of two risks), then the CTO agent's and the CLO agent's rulings on the first draft. On 2026-12-28: a second ruling by each, after the review of PR #14803. Code claims were read on `origin/main` at `06f0974c78`, and those new on 2026-12-28 at `a8c24414d9`. Vendor claims were read on 2026-12-27 and are linked under "Sources read".

**Who decided what.** The points in "Rulings" are ruled, each with its date. Everything else in "Decision" is the design as drafted; the build may change it with a note here, unless a CLO list names it. Three decisions are open with the owner, three points are open with the CLO, and one build condition (C5) is open with the CTO. **The owner has not yet agreed to the new Cloudflare account, so it is written here as proposed.**

## Context

The git-data store holds one bare repository per workspace on a single encrypted Hetzner volume (`hcloud_volume.git_data_luks`, 10 GB). It has no second copy. The audit of 2026-12-23 (`knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md`) read zero Hetzner snapshots and zero Hetzner backups. Hetzner server backups would not help, because they skip attached volumes. Since 2026-12-28 (#14804) the volume is protected against deletion, but that is not a copy. If the volume is lost, so is every piece of saved work that is not also on GitHub.

Constraints that shaped the design:

- **The provider must differ.** A second Hetzner volume fails together with the Hetzner project or account.
- **The host is a hostile place to keep power.** It accepts pushes from every workspace, so a break-in there must not be able to destroy the backups.
- **Deletion must still work.** A deleted user's copy has to disappear on a fixed schedule, and a restore must not bring it back.
- **The boot configuration is nearly full.** Hetzner caps it at 32,768 bytes. Measured again on 2026-12-28 with #14796 merged (`254bbb0db0`), `git-data-userdata-budget.sh` reports 600 to 604 bytes of headroom; it varies by a few bytes per render. CI fails below 512 (`--min-headroom 512`), so about 88 bytes are usable.

### Where the code or the vendor documentation contradicts the design

| Design statement | What was found | Consequence |
| --- | --- | --- |
| One git bundle per repository is a backup of it | Repositories in the store are normally **shallow**: workspaces push from depth-1 clones and the host accepts that (`receive.shallowUpdate=true` in `git-data-transport-wrapper.sh`; `git-data-refs-assert.sh` calls the `shallow` file "EXPECTED"). A bundle does not carry that file. Measured on git 2.56.1 with a synthetic repository: `git bundle verify` said "The bundle records a complete history", the fetch into an empty repository then failed and restored **zero refs**, and `git fsck` on that empty result exited 0. With the `shallow` file copied in first, the same bundle restored fully. | The backup unit is the bundle **plus** the `shallow` file. Neither `bundle verify` nor `fsck` counts as proof of a restore; the refs must be compared. |
| The host key cannot delete objects | The narrowest R2 token that can write can also read, list and delete. | The **bucket lock** prevents deletion, not the token (section 4). |
| The pinned provider may not manage an EU bucket | Confirmed. The web-platform root is locked to `cloudflare/cloudflare` 4.52.7, whose `cloudflare_r2_bucket` has no `jurisdiction` and which has no lock or lifecycle resource. The newest 4.x release, 4.52.12, has none of them either. | A separate Terraform root on 5.30, as `apps/factory-orchestrator/infra` and `apps/keyward/infra` already use. |
| "About 650 bytes left" for a pinned download | Too little (see above). The three liveness files each cost a URL and a hash. | One pinned archive for the backup files, `age`, the systemd units and the liveness files. On 2026-12-27 the CTO measured on a scratch copy that this frees 112 bytes. That figure predates #14796 and must be measured again before step 7. |
| The LUKS header goes in the same set | #13633 is promoted from optional to required if "any LUKS header copy is found outside the keyward escrow bucket". The design would have created such a copy, and old passphrases would open it. | The header is **left out** and #13633 stays as written. |
| The backups are off-provider, so one failure cannot take both copies | The shared infrastructure apply job loads the Hetzner token together with `CF_API_TOKEN_R2_SOLEUR`, which can remove a lock on any bucket of the Soleur account. | A separate Cloudflare account (proposed; section 3). |
| A restore brings back only repositories whose workspace still exists | Account deletion keeps the `workspaces` row on purpose (migrations 065 and 182), so this check passes for a deleted user. After a database restore, no database check can be trusted. | A different check, and a hold after a database restore (section 7). |
| (ADR-282, 2026-10-28, CLO draft ruling for Inngest) A ciphertext copy "must not sit in the Cloudflare account that holds the Terraform state" | The older reason was that the state holds a second copy of the volume passphrase. Here everything is first encrypted to a key that no Cloudflare or Terraform store holds. | Ruled by the CLO: the bar does not carry over, and ADR-282 stays unchanged for Inngest. |

## Considered Options

| Option | Verdict |
| --- | --- |
| **A. One encrypted object per repository in a locked EU R2 bucket** | **Chosen (ruled).** Another provider, no delete rights needed on the host, each night's copies expire by themselves, and one repository can be restored alone. |
| B, E. A second Hetzner volume, or Hetzner server backups | Rejected (ruled). The volume fails together with the first one; server backups skip attached volumes. |
| C. Hetzner Object Storage | The named **fallback** if Cloudflare is refused. It avoids the new recipient and the transfer, but costs EUR 6.49 a month and leaves both copies with one provider and account. Its lock and expiry support is unconfirmed. |
| D. Hetzner Storage Box | Rejected (ruled). Dearer, same provider, and the CLO did not confirm a deletion lock. |
| F. restic | Rejected (ruled). Its clean-up needs delete rights, and shared chunks would mix users in one object. |
| G. A raw copy of the encrypted disk | Rejected (ruled). No expiry per user, a torn copy while saves are running, and it can be opened by any volume passphrase that was ever valid. |
| H. Upload through a small Cloudflare Worker, or with temporary credentials limited to `PutObject` | Deferred (ruled). This is the only way to a truly write-only host. Temporary credentials must be signed somewhere other than the host, because the parent secret must never be on it, so either route adds a component that can stop the backup. The CLO does not require it. |
| I. Move the web-platform root to provider 5.x | Rejected (ruled). It would put every Cloudflare resource through a major upgrade to gain one bucket. |
| J. The bucket on the existing Soleur account | Allowed by the CLO for list A, rejected by the CTO (section 3). If the owner declines a new account, this is the starting point again, and the powers must then be separated some other way before the first real backup. |
| K. The bucket on the `Soleur Keyward` account | Rejected (CTO and CLO). One takeover there could block the disk unlock and delete the backups. |
| L. The LUKS header in the nightly set | Left out (CTO). A damaged header is repaired by restoring the bundles to a new volume, at a cost of up to a day of saves. Adding a header later needs a new CLO ruling. |

## Decision

### 1. What is copied

Every night the host writes one **set**:

1. **One object per repository that is switched on:** the git bundle of all refs, the `shallow` file if there is one, and the save-ordering counters (`fence/*.gen`). The counters are not in a bundle, and without them a stale writer could overwrite newer work after a restore.
2. **The file list,** one object. For each of those repositories: the workspace id, the object name, the size and SHA-256 of the encrypted object, the refs with their commit ids, the shallow boundaries, the counters, and any failure. It also holds the time and the number of repositories found, copied and empty.

The root disk is never copied.

**A nightly trial restore proves each bundle before it is uploaded.** The host makes a new empty repository, puts the `shallow` file in place, and fetches every ref from the bundle. All of these must hold: the fetch exits 0, at least one ref arrives, the names and commit ids equal the file list, and `shallow` is identical. `git fsck` comes last and is never enough alone. The trial uses scratch space on the encrypted volume, outside `repositories/`, wiped at the start and the end of each run. It stops, and the run fails, if free space is low.

**An empty repository** has no object, because git refuses to write an empty bundle. It counts as empty only if it has no loose and no packed refs.

**A repository that disappears is an alarm.** The host keeps a small state file on the encrypted volume: which repositories the last good run found, and which of them had at least one ref. It covers the whole store, whatever the switch says. A run counts as failed if it finds no repositories; if a repository from the state file is missing; if a repository that had refs has none; or if there is no state file, as on a new volume or the first run. The set is still uploaded, and the state file does not move on. Only counts leave the host.

**An honest removal passes by being accepted.** The owner confirms, and the failed run's set id is written to `GIT_DATA_BACKUP_ACCEPT` in `prd_git_data`. The next run then takes the state that run recorded as the new starting point. Each value works once. Before the owner is asked, an agent compares the number found with the live accounts in the database. If that does not settle it, the owner opens the last two file lists with the recovery key, which shows the name.

**A "good set"** is a complete set from a run with no failure, or one whose changes were accepted. A set that raised an alarm is never the reference for a restore.

**One failed repository never stops the others.** The set and its list are still uploaded, the list names the failure, and the run counts as failed.

**Names and completeness.** The set id is the UTC start time. Objects are `daily/<set id>/<random>.age`. The file list is `list.age`, uploaded last, after every other object is confirmed. A set without `list.age` is incomplete and counts as failed. No name contains a workspace id. The random part is new every night, so nothing links one night's object to the next by name. Cloudflare still sees the number of objects, their sizes and their times.

**Weekly copy.** The weekly copy, under `weekly/`, is the same ciphertext with the same set id and names; only the prefix differs. The list stores names without the prefix. A weekly copy is written when the newest one is seven or more days old. If the newest one came from a failed run, the next good run writes another. It is never copied from an older daily object, because that would keep content longer than the weekly period.

**The file list is not signed.** When a run ends, the host reports the set id and the SHA-256 of `list.age` through `git-data-emit`. The outside check (section 8) compares that with the object in the bucket and prints both in its own run log. A restore uses only a set whose digest matches one of these records. If neither record can be read, the owner decides; the set is not refused automatically. This stops a set planted with a stolen upload key. It does not stop a broken-into host, and signing did not either. The digest records are kept 90 days, longer than any set can live (60 days).

**Encryption.** Each object is encrypted on the host with `age` before upload. Plaintext never touches the root disk, which is not encrypted; only ciphertext may wait there. git runs as the `git` account, not as root, because that account can write to the repositories' own configuration. The upload key is never in git's environment.

### 2. A consistent copy while saves are running

- **Per repository: consistent, with no pause in saving.** Read `shallow`, create the bundle, read `shallow` again. The ref list comes from the bundle itself (`git bundle list-heads`) and is matched to the store's refs. If a save landed meanwhile and something differs, try again, up to 3 times, then count that repository as failed. Any error output from git fails it too. Objects dropped by a forced push stay for two weeks (`git-data-gc.sh`, `--unpack-unreachable` and `prune --expire`), far longer than a bundle takes.
- **Across the store: not one moment in time.** Repositories do not refer to each other, so this is accepted.
- **Weekly maintenance.** The backup and `git-data-gc` must not overlap. The existing lock sits in that unit's own runtime directory (`/run/git-data-gc/lock`), which systemd removes when the unit stops, so both units need a shared lock at a path that lasts.
- **Deletion during a run.** The script checks that the repository still exists after bundling and just before upload, and discards the object if it is gone. The loss check in section 1 then applies. The script must not hold `.init.lock` while bundling, because that would block account deletions. A deletion in the last seconds can still leave one copy, which expires on the normal schedule.
- **A frozen or unverified store.** If the `.cutover-freeze` marker exists, or the store is not the verified encrypted device (the check that `git-data-gc.sh` already makes), the run stops and counts as failed.

### 3. The account, the bucket and the periods

**A new Cloudflare account that holds only backup buckets (ruled by the CTO, preferred by the CLO, not yet agreed by the owner).**

- **Why:** no CI job gets a write or admin token for it, so no job can delete both the Hetzner volume and the backups. The Terraform root is applied attended, with a short-lived token.
- **What the owner does in person:** open the account in Jikigai's name, enter a card (R2 needs its own subscription checkout; the $5 Workers plan is not needed), and set up a second factor separate from the other accounts. The terms are the same standard ones, but they are accepted and recorded again for this account (list A in section 9).
- **What remains:** whoever holds the owner's login to both Cloudflare and Hetzner can still delete both copies.

**The bucket** is dedicated, with `jurisdiction = "eu"`, which cannot be changed later. EU jurisdiction fixes where the bytes are stored. It is not the legal safeguard for the transfer; encryption before upload is. No lock is ever "indefinite". A lock wins over an expiry rule and also blocks overwriting.

| Prefix | Lock | Expiry |
| --- | --- | --- |
| `daily/` | 7 days | 7 days |
| `weekly/` | 28 days | 28 days |
| whole bucket, catch-all | none | 30 days, so that an object under any other name cannot stay for ever |

| What follows from these rules | Period |
| --- | --- |
| Copies kept | 7 daily and 4 weekly, normally 11 sets |
| Longest life of a copy after its repository was removed | 28 days plus Cloudflare's removal time ("typically within 24 hours"), so about 29 days |
| The last good copy, if every later run fails | gone 22 to 28 days after the last good run, depending on the weekday |
| One set kept longer, if the owner agrees (section 8) | at most 30 more days, and never more than 60 days after it was made |

**A second bucket** on the same account, `…-rehearsal`, holds only synthetic data. It has the same rules with one-day periods and its own key, which is written to the rehearsal config.

**Terraform route.** A new small root for both buckets, pinned to `cloudflare/cloudflare` `~> 5.30`, using `cloudflare_r2_bucket`, `cloudflare_r2_bucket_lifecycle` and `cloudflare_r2_bucket_lock`. All three take `jurisdiction`. The first two are already used this way in `apps/factory-orchestrator/infra/storage.tf`; the lock resource is new to this repository and does not support `terraform import`. The real bucket carries `prevent_destroy`. The root is never applied by a merge.

### 4. The host's key

One R2 key, for this bucket only, with "Object Read & Write" (`Workers R2 Storage Bucket Item Write`).

| It must not be able to | Is that so? |
| --- | --- |
| Change lock or expiry rules | Yes. That needs the account-level `Workers R2 Storage Write`. |
| Delete or overwrite a copy inside its lock period | Yes. The lock answers `409 ObjectLockedByBucketPolicy`. |
| Reach another bucket | Yes. The token names one bucket. |
| Delete at all | **No.** Between the end of the lock and Cloudflare's own removal, about a day, it could delete a copy that is due for deletion anyway. It could also delete from a prefix without a lock. |
| Read | **No.** It can list and download ciphertext, which it cannot open. |

**Ruled by the CLO: the lock satisfies list A.** What matters is that the host cannot destroy a copy before it expires. These answers come from the documentation. Before the first real backup, three refusals are measured with synthetic objects: an early delete, an overwrite and a rule change.

**What remains.** A broken-into host cannot destroy good copies inside their lock, but from that day its new copies cannot be trusted, and the last good one expires on the schedule in section 3. It can also upload junk that stays locked and billed until it expires. The outside check in section 8 watches for that.

**Creating the key.** The owner creates it in the Cloudflare dashboard, it is tested, and it is then written to the host's own Doppler config, `prd_git_data`, where the scripts read it with `--only-secrets`. Cloudflare now documents a way to derive the S3 secret from an API token, which the repository's learning of 2026-05-18 (`2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`) saw fail. It is not used, because it would leave a copy of the key in Terraform state.

### 5. The recovery key

- **Type:** a post-quantum hybrid recipient (`age1pq1…`, ML-KEM-768 with X25519), the type keyward already uses. A copy taken today could otherwise be opened by a future quantum computer. It needs `age` 1.3 or newer. Ubuntu 26.04, which the host runs, packages 1.2.1, so `age` ships as a pinned binary.
- **A new key, not keyward's.** Losing or exposing one must not affect the other.
- **Made and stored offline** by the owner, on a machine with no network connection, as **two copies in two buildings, both in the EEA**. Not acceptable to the CLO: any online service (password managers, cloud drives, email, chat, phone photos), the owner's everyday computer or phone, and Hetzner, Cloudflare, Doppler or GitHub. The exact places are open with the owner. A rehearsal or a real restore has to use the key on a connected computer, under the conditions in section 7.
- **The public half** (1,959 characters for keyward's key of the same type) does not fit in the boot configuration. It is committed to the repository and shipped inside the hash-pinned download, so replacing it silently would need a reviewed change. The script accepts another recipient only when the configured bucket is not the real one.
- **Losing both copies** makes every existing backup permanently unreadable. The live store is not affected, but there is no backup until a new key is made and a new set has run. Nobody, Cloudflare included, can help. The quarterly rehearsal uses copy 1 and copy 2 in turn, so that a lost or damaged copy is noticed within six months.
- **Rotation:** only if a copy may have been seen or a storage place changes. The new public key reaches the host through a new pinned download, which means a host replacement. Keep the old private key until every set made with it is gone, then destroy it. After suspected exposure, also use the early-deletion route for the old sets.

### 6. Early deletion (owner only)

Normal account deletion does not use this route; those copies expire. It is for a court or authority order, unlawful content, or serious harm. Click-level detail goes to a runbook when the build writes one.

1. The CLO records the ground and the affected workspace on a private record. No workspace id goes into a public issue.
2. Remove the repository from the live store first. Otherwise the next night copies it again.
3. The owner opens the file list of every live set with the recovery key, under the conditions in section 7, and writes down the object names.
4. The owner creates a Cloudflare token with `Workers R2 Storage Write` and a one-hour expiry. Cloudflare offers no bucket-level version of this right. On the separate account, if agreed, it reaches only the backups; on the Soleur account it would reach every R2 bucket there, Terraform state included.
5. Normally every live set is affected. Revoke the host's key first. Save the lock rules, then remove the two set rules. Until they are back, only the owner's one-hour token can delete.
6. Delete the named objects and read back that each one is gone.
7. Restore the original lock rules, read them back, and check that a Terraform plan shows no change. Then create a new host key and store it in `prd_git_data`.
8. Revoke the token and record the times. The private record marks the workspace **"do not restore"** until the last list that names it has expired (CLO, list A).

Not during a nightly run, and never while a break-in on the host is suspected. This is rehearsed once on synthetic objects before the switch-on.

**Ruled by the CLO:** the file lists may keep naming the workspace until they expire, because rewriting them would restart the clock or damage other users' backups. If the order covers identifiers, or a branch name is itself the unlawful or harmful content, stop and ask the CLO for a ruling on that case.

### 7. Restore

**Rules for every restore**

- Without a database restore, restore only if `git_data_erasure_owner_gone` answers false for the workspace and no `git_data_erasure_pending` row names it. The `workspaces` row is not evidence, because it survives account deletion.
- **After a loss, stop the clock first.** The remaining copies keep expiring while you work. The way to do it is the command in section 8, under the same two conditions: the owner agrees, and the published texts allow it.
- **Not covered here:** deleting *accounts* again after a database restore. That gap exists today, is tracked in #14810 and does not block the backups.

**After a database restore, every repository is held.** This applies to every set made before that restore.

- A repository that the newest good file list (section 1) does not name is not restored, unless there is written evidence that it was lost and not removed.
- A repository that the list does name is restored only after its user asks for it, signed in or from the account's email address. For the owner's own workspaces, the owner's confirmation is enough.
- The restored database is not evidence that a workspace still exists. Neither is the absence of a deletion log line.
- A deletion log line, or a Sentry event for an unconfirmed removal, means the repository is not restored.
- The owner may send one factual email to the held accounts. It contains no marketing. No answer means no restore.
- Copies downloaded for the restore are deleted once the repository is restored or refused, and at the latest 30 days after the download.
- Holding a repository never deletes anything in the live store (#14712).

**Where a real restore decrypts.** On the owner's computer, under the rehearsal conditions. The recovery key never goes to a server. The new store host makes a one-time `age` key. Its public half is read over the existing pinned root route, never from the log. The owner's computer opens each object in memory, encrypts it again to that key and uploads it to `handover/`. The host fetches it, restores and compares. `handover/` is emptied afterwards; it has no lock, and the catch-all covers it.

**Steps for one repository:** check the digest of the file list (section 1) and the SHA-256 of the encrypted object, decrypt in memory, create an empty repository, put the `shallow` file in place, fetch all refs from the bundle, set the counters, compare.

**The counters: one rule for every restore.** Saving is stopped first, and every older session is ended (condition C1). For each worktree, G is the higher of the database value and the backup value, plus 1,000,000. Write G to both, creating the database row if it is missing. Set the lease holder to a dummy name and expire the lease. The next save then takes G+1 (`acquire_worktree_lease`). A counter is never lowered. The large step is there because a session from before the restore can hold a number above both values; the store refuses any number below G.

**Rehearsal**

1. **Synthetic, before the first real backup.** On a throwaway encrypted host in the EU, using the existing rung-2 rehearsal root (`apps/web-platform/infra/rung2-rehearsal/`) and the rehearsal bucket, with made-up repositories. The throwaway key is made on the rehearsal host itself. It must include a shallow repository, an empty one, one with tags, one with several worktrees, one deleted between two runs, and the cases in step 8.
2. **Real, before any public promise, then every quarter.** On a computer controlled by the owner, physically in the EEA. The set is downloaded as ciphertext and decrypted, restored and compared in memory only. Conditions, checked and recorded each time:
   - The disk is fully encrypted. Swap is off or in memory only. Hibernation and core dumps are off.
   - No AI agent, remote-control, screen-sharing, cloud-sync or backup program runs while the key or decrypted content is in memory, and neither is ever placed in a synced folder.
   - Nobody opens user files. Only counts, ref names, commit ids and check results are compared. The saved record holds only counts, pass or fail, and times.
   - The key is read from its offline copy and never saved on the computer. The computer is restarted afterwards.
   - If a set does not fit in memory, or a condition is not met, use a throwaway encrypted EU host, reached as in "Where a real restore decrypts".

The same conditions apply when file lists are opened for an early deletion (section 6). Which computer will be used is recorded and checked before the first use: the GDPR Policy and the Article 30 register say that the workstation is not fully encrypted, and the CLO could not confirm that this is still true.

**What is compared:** the number of repositories restored against the list; for each repository, the full set of ref names and commit ids; the shallow boundaries; the counters; and `git fsck` last. A repository with zero refs fails unless the list says it was empty.

### 8. Failure detection

**One alarm, fed from outside the host** (ADR-117, ADR-283). An hourly GitHub Actions job, started by the web watchdog clock (ADR-248) like the existing heartbeat feeders, reads the bucket with an "Admin Read only" token and the host's result rows from Better Stack. It pings `soleur-git-data-backup-prd` (period 3600, grace 7200, born paused) only if all of these hold:

- the newest good set is at most 26 hours old, and the newest weekly set at most 8 days;
- its object count and the `list.age` digest match the host's row;
- there is no unexpected set, and the total size is below the committed limit;
- the live lock and expiry rules equal the committed ones.

If a check fails, it pings the heartbeat's `/fail` address. If the job itself stops, the heartbeat times out. A missed run therefore pages at most about 29 hours after the last good run started. While the alarm is open, the job keeps one GitHub issue open, so that it does not rest on one email. The repository is public: the log and the issue show only a verdict, a set id and a digest, never counts. The host does not ping, and holds no heartbeat URL.

The host sends counts and a reason word through the existing `git-data-emit` channel, never a repository name, because the name is the user id. Better Stack sends **email only** unless the paid escalation policy is on (`var.betterstack_paid_tier`).

| A green heartbeat proves | It does not prove |
| --- | --- |
| A good set was made within the last 26 hours, and a weekly one within 8 days | That the uploaded copy can be restored |
| By the host's report, no repository went missing or lost all its refs, and every one switched on was restored on the host from its bundle with the same refs | That a repository's content is undamaged, or that no single branch was lost inside a repository that still has others |
| The bucket holds the number of objects and the file list that the host reported | That the recovery key still exists and opens the copy: the host cannot decrypt what it uploads |
| The live lock and expiry rules are the committed ones | That the host is honest: a broken-into host can report a good run and upload junk |
| | That each repository was already up to date, or that a deleted user's repository did not come back (#14711) |

**If the alarm is ignored, every backup is gone** on the schedule in section 3, because expiry does not wait for new copies.

**Keeping one set longer, if the owner agrees.** If the runs are not repaired by day 14, when as little as 8 days may remain, the owner decides whether to keep the newest good set longer. Only that set, once per failure, for at most 30 more days and never more than 60 days after it was made. Objects of removed workspaces are deleted from it at the start and then weekly. The expiry rules for all other sets are never paused. This is not allowed until the published texts say so. Each use is recorded: the owner's decision, the reason, the set and the end date.

**How.** An agent prepares one command, and the owner runs it on the computer described in section 7, with a one-day "Object Read & Write" token for this bucket. The command opens the file list, leaves out removed workspaces, and copies the other encrypted objects to `kept/<set id>/`. `kept/` has no lock, and the 30-day catch-all ends it. No rule changes and nothing is paused. If a break-in on the host is suspected, revoke the host's key first, because it could delete from `kept/`. After a loss, this command is also how the clock is stopped.

### 9. Retention and erasure

- The periods are in section 3. **The clock starts when the store confirms the removal**, not when the user clicks delete. The owner accepted on 2026-12-27 that a deleted user's repositories stay, encrypted, for up to about 29 days after that.
- **#14711** (a save already under way can re-create a deleted repository) does not block the build. It blocks any public promise, because each re-created repository is copied again every night. Repositories without an owner are counted and erased before the first real backup, and a scheduled sweep must exist before the promise.
- **#14712** (an aborted deletion leaves a false marker) does not block the promise. No restore may rely on those markers until it is fixed.
- **Wording:** "within 30 days after our repository store confirms the removal", never "of your request".
- The legal gates are lists A, B and C on #14799, **with these CLO changes** (2026-12-27 unless dated otherwise):

| List | Change |
| --- | --- |
| A | Host key, new text: "The host's key is limited to this one bucket and cannot change its rules. The bucket lock stops it deleting or overwriting a copy before the copy's lock period ends." |
| A | Account, new text: "on the Soleur account, or on a separate Jikigai account that holds neither Terraform state nor the LUKS key release". Its admin token stays out of the shared apply job. |
| A | Recorded for a new account, in `cloudflare.md`, the `compliance-posture.md` note and the PA-36 vendor row: account id; contracting entity and country from the billing profile; acceptance date; terms version; DPA version (6.4 when the CLO read it); and that the account holds only backup buckets (2026-12-28, open with the CLO). Cloudflare's updated terms take effect on 2027-01-15: read them again then, and before the first real backup if that is later. |
| A | The catch-all expiry at 30 days (2026-12-28), no workspace id in object names, and the early-deletion mark "do not restore" (section 6). The line that let a header-only backup start early is gone. |
| B | The three refusals in section 4 are shown with synthetic objects, and the outside check runs. No single job or stored credential can delete both the Hetzner volume and the backups. |
| B | 2026-12-28: "The hold rule in section 7 is written, and one synthetic replay passes: a workspace deleted after the newest list is not restored after a pretended database restore." |
| C | The public promise also needs condition C5 (CTO, 2026-12-28). #14711 and the sweep stay in this list. |

## Consequences

**Better:** losing the volume, the server or the Hetzner account no longer loses users' saved work. At most about one day of saves is lost, if the last run was good. #13633 can be looked at again once a restore has passed. It does not become mandatory, and any copy of the LUKS header is decided there.

**Worse:**

- Cloudflare, a US-owned company, becomes a processor for repository content in encrypted form. It holds no key. The owner accepted this on 2026-12-27 while the EU-US Data Privacy Framework is under appeal.
- The owner must look after a key that nobody can replace, and has to be there in person for a real restore.
- Every honest removal of a repository fails a run until the owner accepts it. After a database restore, users get their repository back only when they ask for it.
- Changing the script, its schedule or the public key needs a new pinned download, a rehearsal and a host replacement.
- **Other users' work has no backup until day 30 after the notice.**
- The nightly trial restore needs free space and disk time on the volume it protects.

**Not covered:** the web hosts' working copies, the database, the Inngest store (ADR-282 decides that one separately), and work that was never saved to the store.

## Cost Impacts

Prices read on **2026-12-27** from Cloudflare's R2 pricing page. Standard storage is changing from $0.015 to **$0.0185** per GB-month: from 2027-01-01 for new subscriptions, and from 2027-03-15 for existing ones. The first 10 GB are free on each account, and a new account has them to itself. Downloads are free. The first million write operations a month are free.

Each of the 11 sets is a full copy, with no sharing between nights.

| Store size | Stored | At $0.015 | At $0.0185 |
| --- | --- | --- | --- |
| 0.4 GB at most (today: 4% of the 10 GB volume, 4 repositories; maintenance log of 2026-12-27 03:32 UTC, read by the CTO agent) | 4.4 GB | $0 | $0 |
| 4 GB | 44 GB | $0.51 | $0.63 |
| 100 GB | 1,100 GB | $16.35 | $20.17 |

- These match the figures the owner approved, which already used the new price. While expired copies wait for removal there can briefly be 13, which makes the last row at most $23.87. A set kept longer adds one more copy while it lasts. The volume itself is 10 GB, so the last row also assumes a bigger volume.
- The heartbeat adds nothing if a slot is free: the ledger records 17 active, with 20 paid for. Each synthetic rehearsal costs a few cents of server time.
- `knowledge-base/operations/expenses.md` gets its row when the bucket is created. Its existing R2 row still quotes $0.015.

## NFR Impacts

- **NFR-031 (Periodic Backup & Recovery):** today "Not Implemented" for the server volumes. It moves to Partial for git-data at the switch-on (step 11) and to Implemented after the first real rehearsal (step 12). The register is not changed by this ADR.
- **NFR-026 and NFR-027 (encryption):** new rows for the buckets and the upload connection go into `scripts/encryption-posture-ledger.json` with the Terraform change (ADR-140, ADR-343).

## Principle Alignment

- **AP-001 (Terraform only), AP-003 (R2 state backend), AP-009 (Never delete user data):** aligned. The early-deletion route is a documented owner-only exception that ends with a plan showing no change. The expiry rules delete copies, never the live store.
- **AP-008 (Doppler for all secrets):** **deviation**, on purpose, for the recovery key only. Keeping it in Doppler would put it with a US company and beside the credentials it must survive.
- **AP-007 (Automate before manual steps):** **deviation.** The account sign-up needs the owner's card and second factor, the upload key is made by hand to keep it out of Terraform state, and only the owner may use the recovery key.
- **ADR-329 (Cloudflare resources on the Soleur account):** outside its scope, as keyward is: there is no zone, and the separation is the point. **AP-012 (New vendor checklist):** Cloudflare is an existing vendor with a new role; the CLO lists cover it.

## Order of work

The host replacement for #14762 does not wait for this work (owner, 2026-12-27); its change, PR #14796, is merged. "Go" means a separate typed go from the owner, naming that step. "Own act" means that only the owner can do it.

| # | Step | Go | Needs first |
| --- | --- | --- | --- |
| 1 | This ADR reviewed and merged | no | |
| 2 | Legal texts ready in #14811 | no | |
| 3 | Owner makes the recovery key, stores two copies, and encrypts and decrypts a test file with each of the two copies | own act | 1 |
| 4 | Terraform root for both buckets merged, not applied | no | 1 |
| 5 | Open the Cloudflare account, if the owner agrees, and record the items in list A | own act | 1 |
| 6 | Create both buckets, their rules, two upload keys and the "Admin Read only" token for the outside check; read everything back. The three refusals in section 4 are shown in the rehearsal bucket, then once more with the host's key on one synthetic object under `daily/`. | **go** | list A, 3, 4, 5 |
| 7 | Scripts, pinned archive, outside check (not scheduled yet) and paused heartbeat merged | no | 1, 3 |
| 8 | Synthetic rehearsal: a restore through `handover/`, the C1 test, an emptied store, a missing repository, a new volume, the hold-rule replay and the early-deletion drill | **go** | 6, 7 |
| 9 | Replace the git-data host to install the jobs, switch `off` | **go** | 8; fresh rung-2 boot evidence for the changed template merged (`git_data_rung2_rehearsal_gate`) |
| 10 | Merge #14811, which publishes the legal texts, and send the notice; the 30 days start | **go** | 2 |
| 11 | Switch on for the owner's workspaces: turn on the outside check, accept the first run's count, arm the heartbeat after a measured ping | **go** | 9, 10, list B |
| 12 | First real rehearsal, on the owner's own set; then every quarter | own act | 11 |
| 13 | Switch on for everyone, day 30 at the earliest | **go** | 12, all of list B |

The public promise is not a step here. It is in list C on #14799, and it also needs C5.

**The switch.** The host reads one value at run time: `off`, a list of workspace ids, or `all`. The owner supplies the ids of their own workspaces. A missing, empty, unreadable or unknown value, or an id with no repository in the store, fails the run and never counts as a position. Without the switch, steps 11 and 13 would each cost a host replacement.

### Conditions on the build

Answered by the CTO on 2026-12-28. The missing numbers belonged to mechanisms that are gone (rulings 5 and 8).

| # | Status | Content | Blocks |
| --- | --- | --- | --- |
| **C1** | **Answered; test open** | How a restore ends every older session. Turn the store flag off and redeploy both web hosts. Each must report `git_data_store=disabled` in a row newer than the redeploy. The deploy stops and removes the old container (`ci-deploy.sh`), which ends its sessions. If the flag was already off, use `mode=redeploy` and read the rows separately, because that mode does not check them. The large step in section 7 then refuses a surviving session by arithmetic. | Test in step 8: a session holding a number above the backup's value is refused. |
| **C2** | **Replaced and answered; test open** | No recovery key is sent to any host. A real restore uses `handover/` (section 7). | Test in step 8 with synthetic data. |
| **C5** | **Open; owner: CTO** | A reviewed way to turn on a store refilled from backup. Today `mode=flip` refuses a store that is not empty with `store_not_empty` (`git-data-cutover.sh`). The new way accepts one only if the restore comparison passed. Track it with #8571. | The public promise (list C), not the switch-on. Waiting would leave users with no backup at all. |

## Rulings

Rulings 1 to 11 were made on 2026-12-27; four of them were changed on 2026-12-28. Rulings 12 to 19 were made on 2026-12-28.

| # | Question | Ruled by | Ruling |
| --- | --- | --- | --- |
| 1 | Is "the lock prevents deletion" enough? | CTO (design), CLO (list A) | Yes. Option H stays deferred. |
| 2 | Which Cloudflare account? | CTO; the CLO allows either and prefers a separate one | A new account for the backups only. **Proposed until the owner agrees.** |
| 3 | Does the ADR-282 bar carry over? | CLO | No. ADR-282 is unchanged for Inngest. |
| 4 | The LUKS header and #13633 | CTO, confirmed by the CLO | No header; #13633 is not amended. The header item of #13350 is met this way. |
| 5 | How a restore knows what was removed | CTO and CLO | **Reversed 2026-12-28:** no removal records; the hold rule in section 7 applies. The first ruling was a timer on the host that uploaded a record of each removal. It covered about a day, missed a repository that was removed and re-created at once, and sent Cloudflare a new entry about each person who left. |
| 6 | May file lists keep naming an early-deleted workspace? | CLO | Yes, until they expire, with the exception in section 6. |
| 7 | Where a real set is decrypted | CTO and CLO | **Reversed 2026-12-28:** on the owner's computer. The first ruling sent the recovery key to a throwaway host. |
| 8 | How a planted set is recognised | CTO | **Reversed 2026-12-28:** by the digest in section 1. The first ruling signed the file list with the host's SSH key, which covered the same case but needed an archive of old public keys. |
| 9 | Counters after a restore | CTO | One rule: the higher value plus a step, written to both sides. **Amended 2026-12-28:** the step is 1,000,000, not 1. |
| 10 | How the upload key is made | CTO | In the dashboard |
| 11 | One pinned archive with the liveness files | CTO | Yes |
| 12 | Nightly trial restore | CTO | Yes (section 1) |
| 13 | Weekly copy | CTO | A separate upload of the same ciphertext (section 1) |
| 14 | Lost or emptied repositories | CTO | The loss check, and acceptance by the owner (section 1) |
| 15 | Alarm | CTO | One, fed from outside the host (section 8) |
| 16 | Switch | CTO | One value; anything unclear fails the run ("Order of work") |
| 17 | Where the rehearsal uploads | CTO | A separate rehearsal bucket (section 3) |
| 18 | Rotation of the recovery key | CTO | Not on a calendar, only for cause (section 5) |
| 19 | Keeping one set longer | CLO (limits), CTO (mechanism) | One set, through `kept/`; the expiry rules are never paused (section 8). **Only if the owner agrees.** |

## Still open with the owner

1. **Open a separate Cloudflare account?** The CTO recommends yes: it costs $0 a month at today's size, and with the existing account one of our automated jobs could delete both the data and its backups. The CLO allows either and also prefers a separate one.
2. **Where do the two copies of the recovery key live?** The CTO recommends one sealed printout in a locked safe at home or the office, and one in a bank safe-deposit box in another building, both in the EEA. The CLO recommends the same, and also accepts a USB stick protected by a passphrase kept elsewhere, or a sealed envelope with a notary or lawyer in the EEA.
3. **Keep one good set longer when new backups keep failing?** The CTO and the CLO both recommend yes, but only the newest good set and only within the limits in section 8. They advise deciding now, because users must be told before it is ever used. If the answer is no, the backups expire on schedule.

## Open with the CLO

Raised by the CTO on 2026-12-28, not yet answered:

1. The account would hold two buckets, one of them synthetic. The list A record therefore says "only backup buckets" instead of "only this bucket".
2. The early-deletion step now removes both lock rules, with the host's key revoked first (section 6).
3. The state file (section 1) names a removed workspace on the encrypted volume until the removal is accepted. `handover/` (section 7) briefly holds re-encrypted copies.

## Legal texts

The public wording, the register entries and the DPA template are in draft PR #14811, and only there. Merging that PR publishes them and starts the 30-day notice, so it needs its own typed go (step 10). This ADR publishes nothing. If this design changes what is stored, where, for how long or who can open it, #14811 changes first and the CLO reviews it again. That applies now: #14811 must carry the CLO's changes of 2026-12-28 before step 10.

## Dissents

- **CLO, strict view:** a lock that blocks deleting one person's copy fails "without undue delay" (GDPR Art. 17). Regulators have not settled this. Accepted because the period is short, an early-deletion route exists, and the store has no other copy. **Opposite view:** encrypted data is not personal data for Cloudflare. Not relied on.
- **CLO, refused:** "never deleted early" as an absolute. This is why section 6 exists.
- **CTO, on the separate account:** a fourth account is one more login to protect and lose, and the lock alone already stops a hacked host. Recommended all the same, because moving later means a new bucket.

## Diagram

The C4 model gains the planned bucket (`gitDataBackupStore`), marked as not built and on its own proposed account, with connections from the git-data store (nightly sets), from the owner, and from GitHub (the outside check, read only). The view is `containers` in `knowledge-base/engineering/architecture/diagrams/views.c4`.

## Sources read (2026-12-27)

- R2 [API tokens](https://developers.cloudflare.com/r2/api/tokens/), [temporary credentials](https://developers.cloudflare.com/r2/api/s3/temporary-credentials/), [bucket locks](https://developers.cloudflare.com/r2/buckets/bucket-locks/), [object lifecycles](https://developers.cloudflare.com/r2/buckets/object-lifecycles/), [data location](https://developers.cloudflare.com/r2/reference/data-location/), [pricing](https://developers.cloudflare.com/r2/pricing/)
- Terraform provider `cloudflare/cloudflare` documentation at tags [v4.52.7](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.7/docs/resources), [v4.52.12](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.12/docs/resources) and [v5.30.0](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v5.30.0/docs/resources)
- `age` [v1.4.0](https://github.com/FiloSottile/age/tree/v1.4.0) manual, and the Ubuntu 26.04 package version from Launchpad

**Not verified:** how a real R2 bucket behaves (lock refusals, whether a copy into `kept/` restarts the 30 days, how fast a revoked key stops working, whether the read-only token can read the lock rules); how long a run and its trial restore take on the host; the 90-day log retention, which was read in `variables.tf` and not from the live service; whether the database can give the exact number of live accounts with a stored repository; the counter step and `handover/`, which come from reading the code; Hetzner Object Storage's lock support; and the bundle test on the host's own git version.
