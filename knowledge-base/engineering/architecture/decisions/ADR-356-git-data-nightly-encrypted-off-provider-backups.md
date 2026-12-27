---
title: "git-data nightly encrypted off-provider backups with a tested restore"
status: adopting
date: 2026-12-27
issue: 14799
related: [13350, 13633, 14711, 14712, 14762, 14796, 14810]
related_adrs: [ADR-068, ADR-117, ADR-140, ADR-198, ADR-239, ADR-282, ADR-283, ADR-329, ADR-338, ADR-341, ADR-343, ADR-344]
related_runbooks: [git-data-luks-cutover-5274.md]
brand_survival_threshold: single-user incident
---

# ADR-356: git-data nightly encrypted off-provider backups with a tested restore

> **Status: adopting. Nothing described here exists yet.** No bucket, key, script, alert or host change has been made. This record fixes the design so that it can be reviewed first. Every production step in "Order of work" needs its own typed go from the owner. The status moves to `accepted` only after a real restore rehearsal has passed and one full 28-day cycle has been measured.

Sources: issue #14799 and its three comments (CTO agent design, CLO agent ruling, and the owner's acceptance of two risks), then the CTO agent's and the CLO agent's rulings on the first draft of this record, and the CLO agent's confirmation. All are dated 2026-12-27. Code claims were read on `origin/main` at `06f0974c78`. Vendor claims were read on 2026-12-27 and are linked under "Sources read".

**Who decided what.** Every design point below is ruled by the CTO agent and every legal point by the CLO agent, on 2026-12-27; "Rulings" lists them. "Drafting note" marks a point found while writing the rulings down, which the build must respect. Four of them are conditions (C1 to C4) that the CTO must answer before the step they affect; see "Conditions on the build". Three things are left to the owner; see "Still open". **The owner has not yet agreed to the new Cloudflare account, so it is written here as proposed.**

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
| The host key cannot delete objects | R2 tokens are not that narrow. The narrowest writing token is `Workers R2 Storage Bucket Item Write` on one bucket: it can also read and list, and Cloudflare lists `DeleteObject` among the write actions. | The **bucket lock** prevents deletion, not the token. The CLO ruled that this satisfies list A. See "The host's key". |
| The pinned provider may not manage an EU bucket | Confirmed. The web-platform root is locked to `cloudflare/cloudflare` 4.52.7, whose `cloudflare_r2_bucket` has no `jurisdiction` and which has no lock or lifecycle resource. The newest 4.x release, 4.52.12, has none of them either. | A separate Terraform root on 5.30, as `apps/factory-orchestrator/infra` and `apps/keyward/infra` already use. |
| "About 650 bytes left" for a pinned download | The CI floor leaves 132 bytes, or 88 after #14796. The three liveness files each cost a URL and a hash. | One pinned archive for the backup files, `age`, the timers and the liveness files. The CTO measured this on a scratch copy: headroom rises from 640 to 752 bytes, so 240 are usable, or about 196 after #14796. (The measurement varies by a few bytes per render.) |
| The LUKS header goes in the same set | #13633 is promoted from optional to required if "any LUKS header copy is found outside the keyward escrow bucket". The design would have created such a copy, and old passphrases would open it. | The header is **left out** and #13633 stays as written. |
| The backups are off-provider, so one failure cannot take both copies | The shared infrastructure apply job loads the Hetzner token together with `CF_API_TOKEN_R2_SOLEUR`, which can remove a lock on any bucket of the Soleur account. One takeover of that job could have deleted the volume **and** the backups. | A separate Cloudflare account that no CI job can write to (proposed; section 3). |
| A restore brings back only repositories whose workspace still exists | After a database restore, that check passes for users who deleted their account since the database copy was made. No complete record of removals exists outside the database. | Removal records kept beside the backups (section 1). |
| (ADR-282, 2026-10-28, CLO draft ruling for Inngest) A ciphertext copy "must not sit in the Cloudflare account that holds the Terraform state" | The first CLO ruling on #14799 put this bucket in exactly that account. The older reason was that the state holds a second copy of the volume passphrase. Here everything is first encrypted to a key that no Cloudflare or Terraform store holds, so the reason does not carry over. | Ruled by the CLO: the bar does not carry over, and ADR-282 stays unchanged for Inngest. With the proposed separate account the question does not arise. |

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
| H. Upload through a small Cloudflare Worker, or with temporary credentials limited to `PutObject` | Deferred (ruled). This is the only way to a truly write-only host. Temporary credentials must be signed somewhere other than the host, because the parent secret must never be on it, so either route adds a component that can stop the backup. The CLO does not require it. |
| I. Move the web-platform root to provider 5.x | Rejected (ruled). It would put every Cloudflare resource through a major upgrade to gain one bucket. |
| J. The bucket on the existing Soleur account | The CLO allows it for list A. The CTO rejected it, because list B asks that no single job or stored credential can delete both copies, and today one can. If the owner declines a new account, this is the starting point again, and the powers must then be separated some other way before the first real backup. |
| K. The bucket on the `Soleur Keyward` account | Rejected (CTO and CLO). One takeover there could block the disk unlock and delete the backups. |
| L. The LUKS header in the nightly set | Left out (CTO). It would trip #13633, and old passphrases would open that copy. A damaged header is repaired by restoring the bundles to a new volume, at a cost of up to a day of saves. Adding a header later needs a new CLO ruling. |

## Decision

### 1. What is copied

Every night the host writes one **set**:

1. **One object per repository:** the git bundle of all refs, the `shallow` file if there is one, and the save-ordering counters (`fence/*.gen`). The counters are not in a bundle, and without them a stale writer could overwrite newer work after a restore.
2. **The file list,** one object. For each repository: the workspace id, the object name, its size and SHA-256, the refs with their commit ids, the shallow boundaries and the counters. It also holds the time and the number of repositories found, copied and empty.

The root disk is never copied.

**A nightly trial restore proves each bundle before it is uploaded.** The host makes a new empty repository, puts the `shallow` file in place, and fetches every ref from the bundle. All of these must hold: the fetch exits 0, at least one ref arrives, the names and commit ids equal the file list, and `shallow` is identical. `git fsck` comes last and is never enough alone. The trial uses scratch space on the encrypted volume, outside `repositories/`, wiped at the start and the end of each run. It stops, and the run fails, if free space is low.

**An empty repository** has no object, because git refuses to write an empty bundle. It counts as empty only if it has no loose and no packed refs.

**The file list is signed** with the host's SSH key (`ssh-keygen -Y sign`) and then encrypted. A restore checks the signature. `age` does not prove who wrote a file, so without this anyone holding a stolen upload key could plant a forged set.

- It does not stop a broken-into host, which holds the key.
- Drafting note (condition C3): the private half is also in Terraform state and in the host's boot configuration (the comment on `tls_private_key.git_data_host_ssh` in `git-data.tf` says so), so a reader of either can sign too.
- Drafting note (condition C3): this key changes with every host replacement, and the published copy is overwritten. Old public keys must be archived on purpose for 30 days, or the sets made before a replacement can no longer be checked.

**Encryption.** Each object is encrypted on the host with `age` before upload. Plaintext never touches the root disk, which is not encrypted; only ciphertext may wait there. git runs as the `git` account, not as root, because that account can write to the repositories' own configuration. The upload key is never in git's environment.

**Names.** `daily/<set id>/<random>.age`, `weekly/<set id>/<random>.age` and `removed/<random>.age`. No name contains a workspace id. The random part is new every time, so nothing links one night's object to the next by name. Cloudflare still sees the number of objects, their sizes and their times.

**Weekly copy.** On Sunday the same ciphertext is uploaded a second time under `weekly/`. It is never copied from an older daily object, because that would keep content longer than 28 days.

**Removal records.** A restore has to know what was removed, from a source that is not the database.

- A small root timer on the host runs every 5 minutes. It compares the repository folders, by name and inode, with the list it last saw. For each one that is gone it uploads one encrypted record: the workspace id and the time it noticed, and nothing else.
- The last-seen list lives on the encrypted volume. It moves on only after the upload succeeds, so a failure is retried. It alerts if a record has waited for 1 hour.
- **A missing or unverified store never counts as a removal.**
- Records are locked and expire at **35 days** (CLO). That covers the 29-day copies and the 7-day database backups. If the database backup window grows, the CLO rules again.
- **Until day 30 of the notice the timer covers only the owner's own workspaces,** because each record sends an identifier to Cloudflare.
- `git-data-remove.sh` does not change, and every way of removing a repository is caught. If the volume is lost, removals from the last 5 minutes or so can be missed.
- Drafting note: the ruling signs the file lists, not these records. A forged record made with a stolen upload key could therefore hold back a restore, but not delete or restore anything.
- **It cannot see a removal that never happened.** Section 7 covers that case.
- Drafting note (condition C4): if the last-seen list is ever moved to a new volume together with the repositories, every inode differs, and the timer would record them all as removed. The list must carry the filesystem's UUID and start afresh when it does not match.

### 2. A consistent copy while saves are running

- **Per repository: consistent, with no pause in saving.** Read `shallow`, create the bundle, read `shallow` again. The ref list comes from the bundle itself (`git bundle list-heads`) and is matched to the store's refs. If a save landed meanwhile and something differs, try again, up to 3 times, then fail the run. Any error output from git fails that repository. Objects dropped by a forced push stay for two weeks (`git-data-gc.sh`, `--unpack-unreachable` and `prune --expire`), far longer than a bundle takes.
- **Across the store: not one moment in time.** Two repositories in a set can be minutes apart, and neither matches the database exactly. Repositories do not refer to each other, so this is accepted.
- **Weekly maintenance.** The backup and `git-data-gc` must not overlap. The existing lock sits in that unit's own runtime directory (`/run/git-data-gc/lock`), which systemd removes when the unit stops, so both units need a shared lock at a path that lasts.
- **Deletion during a run.** The script checks that the repository still exists after bundling and just before upload, and discards the object if it is gone. It must not hold `.init.lock` while bundling, because that would block account deletions. A deletion in the last seconds can still leave one copy, which expires on the normal schedule.
- **A frozen or unverified store.** If the `.cutover-freeze` marker exists, or the store is not the verified encrypted device (the check that `git-data-gc.sh` already makes), the run stops and counts as failed.

### 3. The account and the bucket

**A new Cloudflare account that holds only the backups (ruled by the CTO, preferred by the CLO, not yet agreed by the owner).**

- **Why:** no CI job gets a write or admin token for it, so no job can delete both the Hetzner volume and the backups. The Terraform root is applied attended, with a short-lived token.
- **What it costs:** $0 a month at today's size, at the same prices. R2 needs its own subscription checkout with a payment card. The $5 Workers plan is not needed.
- **What the owner does in person:** open the account in Jikigai's name, enter the card, and set up a second factor separate from the other accounts.
- **Terms:** the same standard terms and data processing terms, with no separate contract to sign. The first account's acceptance does not carry over, so the acceptance is recorded for this one (list A in section 9).
- **What remains:** whoever holds the owner's login to both Cloudflare and Hetzner can still delete both copies.

**The bucket** is dedicated, with `jurisdiction = "eu"`, which cannot be changed later. EU jurisdiction fixes where the bytes are stored. It is not the legal safeguard for the transfer; encryption before upload is.

| Prefix | Lock | Expiry |
| --- | --- | --- |
| `daily/` | 7 days | 7 days |
| `weekly/` | 28 days | 28 days |
| `removed/` | 35 days | 35 days |
| whole bucket, catch-all | none | 35 days, so that an object under an unexpected name cannot stay for ever. Not 28, which would delete removal records early. |

No lock is ever "indefinite". A lock wins over an expiry rule and also blocks overwriting. Cloudflare removes an expired object "typically within 24 hours", which is why the limit for copies is stated as about 29 days, not 28.

**Terraform route.** A new small root pinned to `cloudflare/cloudflare` `~> 5.30`, using `cloudflare_r2_bucket`, `cloudflare_r2_bucket_lifecycle` and `cloudflare_r2_bucket_lock`. All three take `jurisdiction`. The first two are already used this way in `apps/factory-orchestrator/infra/storage.tf`; the lock resource is new to this repository and does not support `terraform import`. The bucket carries `prevent_destroy`. The root is never applied by a merge.

### 4. The host's key

One R2 key, for this bucket only, with "Object Read & Write" (`Workers R2 Storage Bucket Item Write`).

| It must not be able to | Is that so? |
| --- | --- |
| Change lock or expiry rules | Yes. That needs the account-level `Workers R2 Storage Write`. |
| Delete or overwrite a copy inside its lock period | Yes. The lock answers `409 ObjectLockedByBucketPolicy`. |
| Reach another bucket | Yes. The token names one bucket. |
| Delete at all | **No.** Between the end of the lock and Cloudflare's own removal, about a day, it could delete a copy that is due for deletion anyway. |
| Read | **No.** It can list and download ciphertext, which it cannot open. |

**Ruled by the CLO: the lock satisfies list A.** What matters is that the host cannot destroy a copy before it expires. These answers come from the documentation. Before the first real backup they are measured with synthetic objects: an early delete, an overwrite and a rule change by the host's key must each be refused.

**What remains.** A broken-into host cannot destroy good copies inside their lock, but from that day its new copies cannot be trusted, and the last good one expires after 28 days. It can also upload junk that stays locked and billed for up to 28 days, or 35 under `removed/`. The outside check in section 8 watches for that.

**Creating the key.** The owner creates it in the Cloudflare dashboard, it is tested, and it is then written to the host's own Doppler config, `prd_git_data`, where the scripts read it with `--only-secrets`. Cloudflare now documents a way to derive the S3 secret from an API token, which the repository's learning of 2026-05-18 (`2026-05-18-cla-evidence-r2-s3-creds-not-derived.md`) saw fail. It is not used, because it would leave a copy of the key in Terraform state.

### 5. The recovery key

- **Type:** a post-quantum hybrid recipient (`age1pq1…`, ML-KEM-768 with X25519), the type keyward already uses. A copy taken today could otherwise be opened by a future quantum computer. It needs `age` 1.3 or newer. Ubuntu 26.04, which the host runs, packages 1.2.1, so `age` ships as a pinned binary.
- **A new key, not keyward's.** Losing or exposing one must not affect the other.
- **Made and stored offline** by the owner, on a machine with no network connection. "Offline" covers making and storing the key. A rehearsal or a real restore has to use it on a connected machine (section 7).
- **Two copies, both in the EEA, in two places.** None in Doppler, Cloudflare, GitHub or any service run by a US company. This includes a cloud password manager run by a US company.
- **The public half** (1,959 characters for keyward's key of the same type) does not fit in the boot configuration. It is committed to the repository and shipped inside the hash-pinned download, so replacing it silently would need a reviewed change.
- **Losing both copies** makes every existing backup permanently unreadable. The live store is not affected, but there is no backup until a new key is made and a new set has run. Nobody, Cloudflare included, can help. The quarterly rehearsal uses copy 1 and copy 2 in turn, so that a lost or damaged copy is noticed within six months.
- **Rotation:** once a year, and at once if a copy may have been seen. The new public key reaches the host through a new pinned download, which means a host replacement. Keep the old private key until every set made with it has expired (28 days plus removal time), then destroy it. After suspected exposure, also use the early-deletion route for the old sets.

### 6. Early deletion (owner only)

Normal account deletion does not use this route; those copies expire. It is for a court or authority order, unlawful content, or serious harm.

1. The CLO records the ground and the affected workspace on a private record. No workspace id goes into a public issue.
2. Remove the repository from the live store first. Otherwise the next night copies it again.
3. The owner opens the file list of every live set offline (normally 11) with the recovery key and writes down the object names.
4. The owner creates a Cloudflare token with `Workers R2 Storage Write` and a one-hour expiry. Cloudflare offers no bucket-level version of this right. On the separate account it reaches only the backups; on the Soleur account it would reach every R2 bucket there, Terraform state included.
5. Save the current lock rules. Then lift the lock as narrowly as possible: keep the `removed/` rule and replace the two set rules with one rule for each set that is **not** affected (a bucket allows 1,000 rules).
6. Delete the named objects and read back that each one is gone.
7. Restore the original lock rules, read them back, and check that a Terraform plan shows no change.
8. Revoke the token and record the times. The private record marks the workspace **"do not restore"** until the last list that names it has expired (CLO, list A).

Not during a nightly run, and never while a break-in on the host is suspected, because the host's key could delete unlocked copies in that window. This is rehearsed once on synthetic objects before the switch-on.

**Ruled by the CLO:** the file lists may keep naming the workspace until they expire, because rewriting them would restart the clock or damage other users' backups. If the order covers identifiers, or a branch name is itself the unlawful or harmful content, stop and ask the CLO for a ruling on that case.

### 7. Restore

**Rules for every restore**

- Restore only a repository whose workspace still exists.
- **After a database restore, no repository is restored until later deletions have been applied again**, from a source outside that database. Otherwise the restored database shows a deleted user as present.
- **That source is the removal records** (section 1). `git_data_erasure_pending` and the ledger of ADR-338 cannot serve, because they are in the same database. The markers on the web hosts cannot either: each exists only on the host that handled the deletion, and an aborted deletion can leave a false one (#14712). Supabase keeps 7 daily copies (measured 2026-12-23), so up to 7 days of removals can be involved.
- **Also check the Sentry events for unconfirmed removals** (kept 90 days). The timer cannot see a removal that failed, and the database restore can lose the row that says it is still pending.
- **A match is held for a decision,** and the repository stays unrestored until then. A match never deletes anything by itself, because of #14712.
- **For the owner's own workspaces,** the owner also confirms each one by hand after a database restore.
- **Not covered here:** the records are about repositories, not accounts. Deleting those *accounts* again after a database restore is a gap that exists today. It is outside this ADR and is tracked in #14810. It does not block the backups.
- **After a loss, stop the clock first.** The remaining copies keep expiring while you work. Download the newest good sets to an encrypted EU host before anything else.

**Steps for one repository:** decrypt in memory, check the list's signature and the object's SHA-256, create an empty repository, put the `shallow` file in place, fetch all refs from the bundle, set the counters, compare.

**The counters: one rule for every restore.** Saving is stopped first. For each worktree, G is the higher of the database value and the backup value, plus 1. Write G to both, creating the database row if it is missing. Set the lease holder to a dummy name and expire the lease. The next save then takes G+1. A counter is never lowered. This needs a test.

Drafting note (condition C1): `acquire_worktree_lease` does raise the counter when an expired lease has another holder, so the rule works as the code stands. But "every older writer is refused" is only true if no session from before the restore is still running. When both the database copy and the backup are older than the last lease, such a session can hold a number above G. The store would accept its save and then refuse the new ones. "Saving is stopped" therefore has to include ending those sessions.

**Rehearsal**

1. **Synthetic, before the first real backup.** On a throwaway encrypted host in the EU, using the existing rung-2 rehearsal root (`apps/web-platform/infra/rung2-rehearsal/`), with made-up repositories and a throwaway key. It must include a shallow repository, an empty one, one with tags, one with several worktrees, one deleted between two runs, and one replay of a removal record after a pretended database restore.
2. **Real, before any public promise, then every quarter.** A throwaway encrypted EU host, destroyed the same day. The owner's machine streams the private key over SSH, with post-quantum key exchange, to a host whose key is pinned. It is held in memory only, with swap and core dumps off, and never passes through GitHub Actions, Doppler or Cloudflare in a readable form.

Drafting note (condition C2): that rehearsal root refuses every inbound connection today (`hcloud_firewall.rehearsal` has no rules), so streaming a key to such a host needs a narrow, temporary way in.

**What is compared:** the number of repositories restored against the list; for each repository, the full set of ref names and commit ids; the shallow boundaries; the counters; and `git fsck` last. A repository with zero refs fails unless the list says it was empty. Nobody opens user files. The run also records how long the restore took.

### 8. Failure detection

Follow ADR-117 and ADR-283. A dedicated Better Stack heartbeat, `soleur-git-data-backup-prd`, with `period = 86400` as `betteruptime_heartbeat.workspaces_luks` already has, and a proposed grace of 4 hours, to be corrected once a real run has been timed. It is born paused, and armed only after a measured ping, in a separate step the owner approves. The host reads the URL at run time from `prd_git_data`, so a rehearsal host cannot ping production.

- **Missed run:** no ping, so it pages at most about 28 hours after the last good run.
- **Partial run:** one failed repository or trial restore is enough to withhold the ping. The script also reports the failure to the heartbeat's `/fail` address, so the page comes at once. A repository deleted during the run is not a failure.
- **Removal record stuck:** alerts after 1 hour.
- **Why it failed:** counts and a reason word through the existing `git-data-emit` channel, never a repository name, because the name is the user id.
- Better Stack sends **email only** unless the paid escalation policy is on (`var.betterstack_paid_tier`).

| A green heartbeat proves | It does not prove |
| --- | --- |
| The script ran to the end within the last day or so | That the uploaded copy can be restored |
| Every repository switched on was found, restored on the host from its bundle with the same refs, and has an object in the bucket with the expected size | That the recovery key still exists and opens the copy: the host cannot decrypt what it uploads |
| The store was the verified encrypted device | That lock and expiry rules are still in place |
| | That the host is honest: a broken-into host can ping and upload junk |
| | That each repository was already up to date, or that a deleted user's repository did not come back (#14711) |

**A check from outside the host is required** (CTO and CLO), because the first witness is the host itself. A scheduled job with an "Admin Read only" token alerts on the number and age of sets, on the total size, and on any difference between the live lock and expiry rules and the committed ones. That token can read ciphertext but change nothing.

**If the alarm is ignored, every backup is gone after 28 days**, because expiry does not wait for new copies. If the runs cannot be repaired within 14 days, the owner decides with the CLO whether to pause the weekly expiry rule.

### 9. Retention and erasure

- 7 daily and 4 weekly copies. A daily copy expires after 7 days, a weekly copy after 28, plus Cloudflare's removal time of typically up to 24 hours.
- **The clock starts when the store confirms the removal**, not when the user clicks delete. The owner accepted on 2026-12-27 that a deleted user's repositories stay, encrypted, for up to about 29 days after that.
- **#14711** (a save already under way can re-create a deleted repository) does not block the build. It blocks any public promise, because each re-created repository is copied again every night. Repositories without an owner are counted and erased before the first real backup, and a scheduled sweep must exist before the promise.
- **#14712** (an aborted deletion leaves a false marker) does not block the promise. It must be fixed before a restore relies on those markers, or a live user's work could be skipped.
- **A removal record** expires 35 days after it was made, plus removal time.
- **Wording:** "within 30 days after our repository store confirms the removal", never "of your request".
- The legal gates are lists A, B and C on #14799, **with these CLO changes of 2026-12-27:**

| List | Change |
| --- | --- |
| A | Host key, new text: "The host's key is limited to this one bucket and cannot change its rules. The bucket lock stops it deleting or overwriting a copy before the copy's lock period ends." |
| A | Account, new text: "on the Soleur account, or on a separate Jikigai account that holds neither Terraform state nor the LUKS key release". Its admin token stays out of the shared apply job. |
| A | Recorded for a new account, in `cloudflare.md`, the `compliance-posture.md` note and the PA-36 vendor row: account id; contracting entity and country from the billing profile; acceptance date; terms version; DPA version (6.4 when the CLO read it); and that the account holds only this bucket. Cloudflare's updated terms take effect on 2027-01-15: read them again then, and before the first real backup if that is later. |
| A | `removed/` locked and expiring at 35 days, the catch-all expiry at 35, no workspace id in object names; and the early-deletion mark "do not restore" (section 6) |
| A | The line that let a header-only backup start early is gone. |
| B | The three refusals in section 4 are shown with synthetic objects, and the outside check runs. |
| B | No single job or stored credential can delete both the Hetzner volume and the backups. |
| B | Removal records: a missing or unverified store never counts as a removal; the last-seen list lives on the encrypted volume; a failed upload is retried and alerts; until day 30 only the owner's own workspaces; the restore procedure also checks Sentry for unconfirmed removals; one synthetic replay passes. |
| C | The removal record is automatic. The timer meets this. |

## Consequences

**Better:** losing the volume, the server or the Hetzner account no longer loses users' saved work. At most about one day of saves is lost, if the last run was good. #13633 can be looked at again once a restore has passed. It does not become mandatory, and any copy of the LUKS header is decided there.

**Worse:**

- Cloudflare, a US-owned company, becomes a processor for repository content in encrypted form. The owner accepted this on 2026-12-27 while the EU-US Data Privacy Framework is under appeal.
- The owner must look after a key that nobody can replace.
- Changing the script, its schedule or the public key needs a new pinned download, a rehearsal and a host replacement.
- There is one more Cloudflare account to protect and not to lose, if the owner agrees to it.
- **Other users' work has no backup until day 30 after the notice.** The earlier idea of starting with the LUKS header alone is gone. It would not have saved anyone's work from losing the volume.
- The nightly trial restore needs free space and disk time on the volume it protects.

**Not covered:** the web hosts' working copies, the database, the Inngest store (ADR-282 decides that one separately), and work that was never saved to the store.

## Cost Impacts

Prices read on **2026-12-27** from Cloudflare's R2 pricing page. Standard storage is changing from $0.015 to **$0.0185** per GB-month: from 2027-01-01 for new subscriptions, and from 2027-03-15 for existing ones. The first 10 GB are free on each account, and a new account has them to itself. Downloads are free. The first million write operations a month are free.

Eleven copies are kept (7 daily and 4 weekly), each a full copy, with no sharing between nights.

| Store size | Stored | At $0.015 | At $0.0185 |
| --- | --- | --- | --- |
| 0.4 GB at most (today: 4% of the 10 GB volume, 4 repositories; maintenance log of 2026-12-27 03:32 UTC, read by the CTO agent) | 4.4 GB | $0 | $0 |
| 4 GB | 44 GB | $0.51 | $0.63 |
| 100 GB | 1,100 GB | $16.35 | $20.17 |

- These match the figures the owner approved, which already used the new price. While expired copies wait for removal there can briefly be 13, which makes the last row at most $23.87.
- The new account costs $0 a month at today's size. Removal records are too small to matter.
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
- **AP-007 (Automate before manual steps):** **deviation.** The account sign-up needs the owner's card and second factor, and the upload key is made by hand to keep it out of Terraform state.
- **ADR-329 (Cloudflare resources on the Soleur account):** outside its scope, as keyward is: there is no zone, and the separation is the point.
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
| 5 | **Open the new Cloudflare account** and record the items in list A | **the owner's own agreement and own hands** (sign-up, card, second factor) | 1 |
| 6 | **Create the bucket, its rules and the host's key**; read everything back; test the three refusals in section 4 | **go** | list A, 3, 4, 5 |
| 7 | Backup, restore and removal-record scripts, the pinned archive, the outside check and the paused heartbeat merged | no | 1; **C1, C3 and C4 answered** |
| 8 | **Synthetic rehearsal** on a throwaway host, including the early-deletion drill and the removal replay | **go** | 6, 7; **C2 answered**; C1 and C4 tested here |
| 9 | **Replace the git-data host** to install the jobs, switched off | **go** | 8; **the C3 archive in place**, because this step changes the key |
| 10 | **Publish the legal texts, W12 included, and send the notice**; the 30 days start | **go** | 2 |
| 11 | **Switch on for the owner's own workspaces**, removal records first | **go** | 9, 10, list B |
| 12 | **Arm the heartbeat** after a measured ping | **go** | 11 |
| 13 | **Switch on for everyone**, day 30 at the earliest | **go** | 12, all of list B |
| 14 | **Real rehearsal**, then every quarter | **go** | 13; **C2 confirmed for the real key** |
| 15 | **Public promise** | **go** | list C, 14, one measured 28-day cycle |

The host reads a switch at run time with three positions: off, the owner's workspaces, everyone. Backups and removal records follow the same switch. Without it, steps 11 and 13 would each cost a host replacement.

### Conditions on the build

The code contradicts or limits four of the CTO's rulings. **The CTO owns each condition. The step named here does not start until the CTO's answer is written into this ADR.** An owner's go for a step does not replace that answer.

| # | What the code shows | What the CTO must settle | Blocks |
| --- | --- | --- | --- |
| C1 | The counter rule refuses every older writer only if no session from before the restore is still running (section 7) | How a restore ends every such session and proves it before the counters are written. The test includes an old session holding a number above G. | Step 7; tested in step 8 |
| C2 | The rehearsal host refuses every inbound connection, so the key cannot be streamed to it (section 7) | How the way in is opened: from which address, for how long, and how its closing is checked | Step 8, and step 14 for the real key |
| C3 | The key that signs the file lists is also in Terraform state and in the host's boot configuration, and every host replacement changes it (section 1) | Whether this key is still acceptable or a separate signing key is needed, and where old public keys are archived for at least 30 days | Step 7; the archive must exist before step 9 |
| C4 | Moving the last-seen list to a new volume would record every repository as removed (section 1) | That the list is tied to its filesystem's UUID and starts afresh on a mismatch, with a test | Step 7; tested in step 8 |

**Where the rulings differ, the stricter one is used.** The CLO lets the owner's own workspaces start without a removal record. The CTO makes it a condition of step 11, because adding it later costs another host replacement.

## Rulings

All made on 2026-12-27. The numbers are those of the first draft's open decisions.

| # | Question | Ruled by | Ruling |
| --- | --- | --- | --- |
| 1 | Is "the lock prevents deletion" enough? | CTO (design), CLO (list A) | Yes. Option H stays deferred. |
| 2 | Which Cloudflare account? | CTO; the CLO allows either and prefers a separate one | A new account for the backups only. **Proposed until the owner agrees.** |
| 3 | Does the ADR-282 bar carry over? | CLO | No. ADR-282 is unchanged for Inngest. |
| 4 | The LUKS header and #13633 | CTO, confirmed by the CLO | No header; #13633 is not amended. The header item of #13350 is met this way. |
| 5 | Record of removals outside the database | CTO (mechanism), CLO (content and retention) | The 5-minute timer. Workspace id and time, nothing else. 35 days, which replaces the CTO's 28. Condition C4. |
| 6 | May file lists keep naming an early-deleted workspace? | CLO | Yes, until they expire, with the exception in section 6. |
| 7 | How the key reaches the rehearsal host | CTO | Streamed over SSH from the owner's machine into memory only. Condition C2. |
| 8 | Sign the file list | CTO | Yes, with the host's SSH key; old public keys kept 30 days. Condition C3. |
| 9 | Counters after a restore | CTO | One rule: the higher value plus 1, written to both sides. Condition C1. |
| 10 | How the upload key is made | CTO | In the dashboard |
| 11 | One pinned archive with the liveness files | CTO | Yes |

## Still open with the owner

The four build conditions above are with the CTO. These three are with the owner:

1. **Agree to the new Cloudflare account and open it.** Only the owner can do this: sign-up, card and second factor. $0 a month at today's size.
2. **Where the two copies of the recovery key are kept:** two places in the EEA.
3. **Whether to pause expiry if the runs stay broken:** decide by day 14 of a failure, with the CLO.

## Changes to the drafted legal texts

Ruled by the CLO on 2026-12-27. W1 to W11 are the drafts named on #14799. They go into the PR that changes the texts; nothing is published by this ADR.

- **W2 and W6,** one sentence added after the contact address for early deletion: "After such an early deletion, encrypted lists that name the workspace by its identifier stay until they expire."
- **W3 and W10:** "Repository content and history, encrypted before upload" becomes "Repository content and history, workspace identifiers and removal times, encrypted before upload". The legal-basis cell of W3 gains "; legal obligation (Article 6(1)(c)) for removal records".
- **W11 (d):** "repository bundles" becomes "repository bundles, file lists and removal records". A matching PA-39 marker names Cloudflare, Inc. as recipient of the encrypted removal records.
- **W12, new,** for DPD 2.3(ai), Privacy Policy 4.16 and GDPR Policy 3.18, in the same 30-day notice:

> **Removal record for restores.** So that restoring a backup does not bring back a deleted repository, our repository server checks every few minutes which repository copies have been removed. For each one it makes a record of the workspace identifier and the time it noticed the removal, and nothing else. The record is encrypted on that server and stored with the backup copies at Cloudflare, Inc., which does not hold the key (Data Protection Disclosure, Section 10.3(n)). It expires 35 days after it was made and is then removed, typically within 24 hours. If we restore our database, we use these records to decide which repositories must not be restored. Legal basis: Article 6(1)(c) GDPR.

## Dissents

- **CLO, strict view:** a lock that blocks deleting one person's copy fails "without undue delay" (GDPR Art. 17). Regulators have not settled this. Accepted because the period is short, an early-deletion route exists, and the store has no other copy.
- **CLO, opposite view:** encrypted data is not personal data for Cloudflare. Not relied on.
- **CLO, refused:** "never deleted early" as an absolute. This is why section 6 exists.
- **CTO, on the separate account:** a fourth account is one more login to protect and lose, and the lock alone already stops a hacked host. Chosen all the same, because moving later means a new bucket.

**What the first design got wrong,** as recorded by the CTO: that a bundle alone is a backup; that checking the bundle every night is enough; that the host's key can be write-only; that the header belongs in the set; that nobody saw one job reaching both copies; and that "the workspace exists in the live database" is a sufficient filter for a restore. The CLO recorded that "cannot delete" in list A went further than R2 tokens allow.

## Diagram

The C4 model gains the planned bucket (`gitDataBackupStore`), marked as not built and on its own proposed account, with connections from the git-data store (sets and removal records) and from the owner. The outside check gets its own connection when the build decides where it runs. The view is `containers` in `knowledge-base/engineering/architecture/diagrams/views.c4`.

## Sources read (2026-12-27)

- R2 [API tokens](https://developers.cloudflare.com/r2/api/tokens/), [temporary credentials](https://developers.cloudflare.com/r2/api/s3/temporary-credentials/), [bucket locks](https://developers.cloudflare.com/r2/buckets/bucket-locks/), [object lifecycles](https://developers.cloudflare.com/r2/buckets/object-lifecycles/), [data location](https://developers.cloudflare.com/r2/reference/data-location/), [pricing](https://developers.cloudflare.com/r2/pricing/)
- Terraform provider `cloudflare/cloudflare` documentation at tags [v4.52.7](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.7/docs/resources), [v4.52.12](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v4.52.12/docs/resources) and [v5.30.0](https://github.com/cloudflare/terraform-provider-cloudflare/tree/v5.30.0/docs/resources)
- `age` [v1.4.0](https://github.com/FiloSottile/age/tree/v1.4.0) manual, and the Ubuntu 26.04 package version from Launchpad

**Not verified:** the behaviour of a real R2 key against a real lock, how long a run and its trial restore take on the host, Hetzner Object Storage's lock support, and the bundle test on the host's own git version.
