---
title: "docs(encryption-posture): record why the Inngest host root disk is not encrypted"
date: 2026-12-22
slug: docs-inngest-root-disk-ledger-row
branch: feat-one-shot-8620-inngest-root-disk-ledger-row
issue: 14388
closes: 14388
type: docs
priority: p2-medium
domain: legal
lane: cross-domain
brand_survival_threshold: none
---

## Enhancement Summary

**Deepened on:** 2026-12-22. **Agents:** CTO, CLO (two rounds), learnings-researcher, functional-discovery, code-simplicity-reviewer, architecture-strategist. The full deepen-plan agent fan-out was not run: the change is two records, and none of the skipped seats covers a surface it touches. All deepen-plan halts were checked and none fired.

Changes made by the deepening pass:

1. False clause removed: D1 called tang/clevis the pending unlock route. ADR-341 rejected it for git-data and built keyward, which is not wired to this host.
2. Invented motive removed: D1 and D3 implied each rebuild had a recorded reason. The reasons were never written to the ledger until now.
3. Standing sentences in the LUKS row and PA-13 (g)(13) that count only two passphrase copies are now marked superseded.
4. `attestation_url` and `retrieved_on` are omitted: copied from the model row, they would cite a git-data ADR.
5. AC2, AC3 and AC4 were too weak and are tightened. Each fails on today's files and passes on the drafted ones.

## Overview

Records-only change. The encryption-posture ledger gets one row for the credentials held on the dedicated Inngest host's unencrypted system disk, and the Article 30 register gets the matching residual leg.

The disk holds the passphrase of the LUKS volume attached to the same host. That fact, and the reason no rebuild since the 2026-11-07 ruling changed it, is missing from the ledger as a row of its own and missing from the register altogether.

## Research Insights

**Premise validation (read 2026-12-22 on `origin/main` `0ecfabfd7a`).** #8620, #10390, #14388, #14370, #14371, #11816, #11817 and #13620 are open; PR #14358 is merged; PR #8626 is an open draft and stays untouched. The only open PR carrying this work is our own draft, #14560. No ledger row or register sentence for the Inngest system disk exists yet. Two premises in the brief did not hold:

1. **Five rebuilds happened since the ruling, not four.** The brief, and the 2026-12-07 comment on #8620, omit run 43115757996.
2. **The boot token can no longer write the passphrase.** Both records still name `inngest-boot` as a writer.

**Rebuilds since the ruling of 2026-11-07T17:46Z.** Source: `gh run list` over every `workflow_dispatch` run of `apply-web-platform-infra.yml` since 2026-11-07 (49 runs), then `gh run view --log` on each run whose `inngest_host_replace` job was not skipped. The server ids form an unbroken chain, so no rebuild is missing in between.

| Run | Destroyed / created (log, UTC) | Server id | Head |
|---|---|---|---|
| 43115757996 | 2026-11-11 22:57 | 173558533 to 175746057 | `2079876348` |
| 43265237672 | 2026-11-12 17:04 | 175746057 to 175859399 | `1ed4e1805d` |
| 46858174199 | 2026-12-02 10:11 | 175859399 to 178644626 | `a1677013c7` |
| 47266976435 | 2026-12-04 04:31 | 178644626 to 178926546 | `3981b26b7e` |
| 48119625540 | 2026-12-08 17:36 | 178926546 to 179600116 | `672a4fcef4` |

Three more dispatches on 2026-12-01 (46605370885, 46606690524, 46608299362) failed before any destroy and are not rebuilds. At all five heads `cloud-init-inngest.yml` has one non-comment `cryptsetup luksFormat`, aimed at the data volume, and stages `/etc/default/inngest-luks`. The server image is the stock `ubuntu-24.04` at all five heads and on `main`.

**Credentials on the system disk (each read in the file named).**

| Path | Mode | Holds | Written by |
|---|---|---|---|
| `/etc/default/inngest-luks` | 0600 root:root | `INNGEST_REDIS_LUKS_KEY` in plaintext, plus the active volume id | `cloud-init-inngest.yml`, `STAGE=luks_key_stage` |
| `/etc/default/inngest-doppler` | 0600 root | boot token `inngest-boot`, read-only on `soleur-inngest/prd` | runcmd |
| `/etc/default/inngest-server` | 0640 root:deploy | the same boot token | runcmd; preserved by `inngest-bootstrap.sh` |
| `/etc/default/inngest-flip` | 0600 root | flip token `inngest-flip`, read/write on the same config | runcmd |
| `/etc/default/inngest-probe` | 0600 root:root | `INNGEST_REDIS_PASSWORD` | runcmd |
| `/etc/default/soleur-zot-read` | 0600 root | registry pull user and token | runcmd |
| `/root/.docker/config.json` | docker default | the same pull credential | `docker login` in `soleur-inngest-provision` |
| `/etc/default/soleur-sentry-dsn` | 0600 | Sentry DSN | `write_files` |
| `/var/lib/cloud/instance/` | root-only | cloud-init's copies of `user_data`: both Doppler tokens, the pull token, the Sentry DSN, the Better Stack Logs token | cloud-init |

The passphrase and the Redis password are not in `user_data`; first boot fetches them from Doppler. The Better Stack token's working copy and the TLS key live on tmpfs (`/run`).

**Leads checked.** `/etc/default/inngest-luks`: true. Two Doppler tokens: true (one read-only, one read/write). `/var/lib/inngest` SQLite: `inngest-bootstrap.sh` calls `--sqlite-dir` "load-bearing in the SQLite form, vestigial-but-harmless in the durable form"; residual content is not measured. Fallback file: PR #14358 is merged, but the live host was born on 2026-12-08 from the earlier render, and the image-staged calls still lack `--no-fallback` (#14370).

**Stale writer claim.** `doppler_service_token.inngest` became `access = "read"` in PR #11815 (`b9deac6de5`). Run 43115757996 delivered it: its log replaces that token and creates `doppler_service_token.inngest_flip` (`read/write`). A second read/write token, `inngest-cutover-write` (`inngest-arm-write-token.tf`; environment secret dated 2026-11-17), is in neither list. Ledger row `hcloud_volume.inngest_redis_luks` and register PA-13 (g)(13) still list the host boot token as one of three writers. The new row would contradict both unless they are corrected here.

**One more inaccuracy in the same register sentence.** PA-13 (g)(13) calls the Doppler value "the only copy of the passphrase the host reads". `inngest-luks-open.service` reads the cached file at every reboot.

**Public wording: no contradiction found.** The public documents claim LUKS for the web servers' workspace volumes and the repository store only, each already qualified by the host-held-passphrase sentence. None claims encryption at rest for the Inngest Redis store. DPD section 2.3 says it sits "on an attached volume" and that the SQLite fail-safe sits "on the host root disk". Both stay true.

**Mismatch in PA-14, corrected here by CLO ruling (D3b).** PA-14 says the SQLite fail-safe is used "only when the Postgres backend is not ready". The code uses it when Redis is not ready or on a diagnostic boot. The DPD says "only when Redis is not ready", which omits the diagnostic boot; the CLO rated that a non-blocking follow-up, so it is reported in the PR body and not changed.

**Conventions that bind this change.** `scripts/lint-encryption-posture.py` allows at most 90 days on `expires_on`, one `^#[0-9]+$` tracker, and no `exception` block on a LUKS row. The register is append-only: dated markers, no rewriting. The ledger does not round-trip through `json.dumps`, so edits are textual. Recorded text goes past tense only for facts already true, and is merge-conditioned otherwise.

**Property List.**

- P1. A reader of the ledger can see which credentials sit in plaintext on the Inngest system disk.
- P2. A reader can see that the passphrase sits beside the volume it unlocks, and what that defeats.
- P3. A reader can see why none of the five rebuilds changed that.
- P4. The register and both ledger rows say the same thing.
- P5. The unmeasured fallback file has a named tracker.
- P6. The CLO has ruled on the text and on owner acceptance before merge.

**Cut List.** A new lint or guard for the row (P1, already covered by the existing sweep). A `non_iac_stores` entry (the two sibling rows have none). Host-root-disk rows for every host (#8626 owns them). A new tracker issue for the fallback file (#14370 already owns the replace that settles it).

**Discovery.** Stack detectors: `stack=none`; no TypeScript is touched. Code-review overlap: none.

## Draft Record Text

The work phase uses this text as ruled by the CLO and CTO.

### D1. New ledger row `inngest.baked_credentials_on_host`

- **store / kind:** `inngest.baked_credentials_on_host` / `secret-store`; `mechanism: plaintext-exception`; `pqc_status: plaintext-exception`; `disclosed_as: not-publicly-claimed`. Omit `attestation_url` and `retrieved_on`: both are optional for this mechanism, `bastion.baked_credentials_on_host` omits them, and the git-data row's values cite a git-data-only ADR
- **evidence:** "apps/web-platform/infra/inngest-host.tf, resource \"hcloud_server\" \"inngest\", boots the stock image ubuntu-24.04, and nothing in cloud-init-inngest.yml encrypts the system disk: its one luksFormat call targets the data volume. Credentials our code puts on that disk (read 2026-12-22): /etc/default/inngest-luks (0600 root:root) holds INNGEST_REDIS_LUKS_KEY in plaintext, on the disk beside hcloud_volume.inngest_redis_luks, the volume it unlocks; /etc/default/inngest-doppler (0600 root) and /etc/default/inngest-server (0640 root:deploy) hold the Doppler boot token inngest-boot, read-only on soleur-inngest/prd; /etc/default/inngest-flip (0600 root) holds the Doppler flip token inngest-flip, read/write on the same config; /etc/default/inngest-probe (0600 root:root) holds INNGEST_REDIS_PASSWORD; /etc/default/soleur-zot-read (0600 root) holds the registry pull credential, which docker login also stores in /root/.docker/config.json; /etc/default/soleur-sentry-dsn (0600 root) holds the Sentry DSN. cloud-init's root-only copies of user_data under /var/lib/cloud/instance hold both Doppler tokens, the registry pull token, the Sentry DSN and the Better Stack Logs ingest token. The passphrase and the Redis password are not in user_data: first boot fetches them from Doppler. The host's own SSH host keys, generated at first boot, are also in /etc/ssh (standard image behaviour, not read on the host). The possible Doppler CLI fallback file is recorded in hcloud_volume.inngest_redis_luks does_not_defend and not repeated here."
- **defends_against:** "nothing at rest. On the running host, the 0600 modes stop only a direct read of those files by an account that is neither root nor root-equivalent, not the metadata-endpoint route in does_not_defend; deploy is root-equivalent there (#11816) and can also read /etc/default/inngest-server directly."
- **does_not_defend:** "a seized, RMA'd or snapshot-imaged system disk, which yields every credential listed in evidence. Taken together with hcloud_volume.inngest_redis_luks, that disk opens the volume offline, so the volume's LUKS does not defend against a joint seizure of the two. Revoking the Doppler tokens does not change that, because the passphrase itself is on the disk. Re-keying the volume protects only against a volume copy taken afterwards; an earlier copy still opens with the old passphrase. A host replace does not change the passphrase, so a surviving copy of an earlier host's disk opens the volume too. While valid, the boot token also reads the whole of soleur-inngest/prd, including INNGEST_REDIS_LUKS_KEY, INNGEST_REDIS_PASSWORD, INNGEST_POSTGRES_URI (store supabase.inngest), the signing and event keys and INNGEST_TLS_KEY; the flip token can also overwrite them, INNGEST_REDIS_LUKS_KEY included. Any local process, root or not, can read user_data from the Hetzner metadata endpoint (#11817), and so both Doppler tokens and, through them, the passphrase. This row's exception covers, until expires_on, the PRESENCE of these credentials on the disk, the passphrase included; it records no owner acceptance. Their REACH to the encrypted store is recorded in hcloud_volume.inngest_redis_luks does_not_defend, as open and not accepted, with review due by the same date. Not covered by this row, though on the same disk: the Inngest SQLite directory /var/lib/inngest, used when Redis is not ready or on a diagnostic boot and otherwise vestigial, whose residual content is not measured; and the persistent journal and the files under /var/log, which may hold credentials echoed in error output (the redaction in vector.toml covers only the copy sent off the host), also not measured."
- **live_verification:** "unavailable:no probe reads these files from outside the host; the live host was born 2026-12-08 (run 48119625540, server 179600116)"
- **exception.justification:** "WHY THE DISK IS NOT ENCRYPTED. Ruled RECORD-WHY-NOT by the CTO on 2026-11-07 (#8620). The host has been rebuilt five times since: 2026-11-11 (run 43115757996), 2026-11-12 (run 43265237672), 2026-12-02 (run 46858174199), 2026-12-04 (run 47266976435) and 2026-12-08 (run 48119625540). None encrypted the disk: each ran a cloud-init with no step that does so. The two reasons below follow that ruling, with facts updated to 2026-12-22; they were not written to this ledger when the rebuilds ran and are recorded here on that date. (1) No mechanism is built: the hcloud provider has no encryption attribute for volumes (ADR-140) or servers (v1.63.0 resource docs, read 2026-12-22), the host boots a stock image, and encrypting its root would need a custom image or a rescue-mode install that the repository does not have. (2) No unlock route available today is acceptable: a console unlock needs a person at every reboot of the only scheduler, a key in user_data is readable from the metadata endpoint, no vTPM is available, and no network-bound unlock is built for this host: tang and clevis were rejected for git-data (ADR-341), and keyward, the key-release service built there instead (#13620), is not wired to this host. Moving the passphrase off the disk was not done either: inngest-luks-open.service runs before the network, so it reads the cached copy; a reopen that fetches the key after the network, as the git-data host does, is possible but not built, and the boot token on the same disk could still fetch the key while valid."
- **exception.tracking_issue / expires_on:** `#8620` / `2027-03-13`
- **exception.reevaluate_when:** "any apply that replaces the Inngest host, #14370's included (whoever dispatches it opens a PR updating this row before closing the carrying issue, stating whether the disk was encrypted and, if not, why); #11816 or #11817 closes; the volume unlock stops keeping the passphrase on this disk; Hetzner offers a vTPM or remote unlock, or a network-bound unlock is built for this host; or expires_on, whichever comes first. At expires_on a date-only extension is not allowed (CLO, 2026-12-22): either the owner accepts in their own words or the risk is removed"
- **records:** PA-13 (g)(13), the 2026-12-22 marker

### D2. Appended to `hcloud_volume.inngest_redis_luks` `does_not_defend`

The CLO's diff review (2026-12-22) moved one marker, on "unreadable without the Doppler-held LUKS passphrase", from here into the row's `defends_against`, beside the sentence it corrects: "SUPERSEDED 2026-12-22 (#14388), as to 'unreadable without the Doppler-held LUKS passphrase': the copies in Terraform state and on the host's system disk open the volume too; see does_not_defend."

"ADDED 2026-12-22 (#14388, #8620): whether the running host holds a Doppler fallback file is tracked on #14370. The passphrase is held in plaintext on the system disk beside this volume, so a joint seizure of the disk and this volume defeats this encryption, with or without a valid Doppler token. Not accepted by the owner; review due by the expires_on of inngest.baked_credentials_on_host; inngest.baked_credentials_on_host lists what that disk holds and why it is not encrypted. SUPERSEDED 2026-12-22 (#14388), as to 'the host boot token inngest-boot' as a writer of the Doppler copy: since the host replace of 2026-11-11 (run 43115757996, PR #11815) that token is read-only. The writers of the Doppler copy now include the arm token, the token inngest-cutover-write (its environment secret dates from 2026-11-17), DOPPLER_TOKEN_TF, any DOPPLER_TOKEN_INFRA_PRIVILEGED holder until #13790 and the on-host flip token inngest-flip; the boot token still reads the passphrase. SUPERSEDED 2026-12-22 (#14388), as to 'the only copy of the passphrase the host reads': the host also keeps the cached copy in /etc/default/inngest-luks and reads it at every reboot. SUPERSEDED 2026-12-22 (#14388), as to 'losing both passphrase copies is the same': while the host's system disk survives, its cached copy is a third; it is not a backup, because a host replace destroys it."

### D3. Register PA-13 (g)(13), appended directly after "(the enumeration reads the live store, not Postgres)." (CLO text, verbatim)

**[Added 2026-12-22 (#14388, #8620; takes effect on the merge of the PR that carries it): system-disk leg. Open, not accepted:** the label "Accepted residual, not mitigated" does not cover this leg, and no owner acceptance of it is recorded; review due by 2027-03-13. The at-rest encryption of this store does not resist root on the running Inngest host, any local process there (it can read both Doppler tokens from the metadata endpoint, #11817, and with them the passphrase and the Redis password), or a holder of a copy of that host's system disk together with a copy of the volume. That disk is not encrypted and holds `INNGEST_REDIS_LUKS_KEY` in plaintext at `/etc/default/inngest-luks`, so revoking Doppler tokens does not close this case. While those tokens are valid, a copy of the disk alone, without the volume, also reaches the run-history and event records in the separate Postgres store (ledger row `supabase.inngest`), because the boot token can read its connection string. Re-keying protects only volume copies taken afterwards, and a host replace does not change the passphrase. Until #14370 reaches a replaced host, the disk may also hold the Doppler CLI's encrypted fallback file beside the token that decrypts it; whether it does is not measured (tracked #14370). Other activities rely on the same volume, among them PA-14, PA-16, PA-17, PA-21, PA-22, PA-27 and PA-31 (not a closed list). The host was rebuilt five times between 2026-11-11 and 2026-12-08 without encrypting the disk; why it is not encrypted, and the other credentials on it, are recorded in the encryption-posture ledger row `inngest.baked_credentials_on_host`. **Superseded in the same item:** (i) as to "the only copy of the passphrase the host reads": the host also keeps the copy named above and reads it at every reboot; (ii) as to "the three credentials able to write the Doppler copy": since 2026-11-11 (run 43115757996) `inngest-boot` is read-only, and the credentials able to write that copy now include the arm token, `inngest-cutover-write`, `DOPPLER_TOKEN_TF`, any `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder until #13790 and the on-host flip token `inngest-flip`; (iii) as to "copies of the key sit in Doppler and in Terraform state": a copy also sits on the system disk; (iv) as to "both passphrase copies" and "one opener the host reads": the system-disk copy is a third copy and a second opener. It is not a backup: a host replace destroys it. "accepted 2026-10-15, #10018" in this item's heading is the status of ADR-282, not an acceptance of this leg.]

### D3b. Register PA-14 (f), appended directly after "used only when the Postgres backend is not ready" and its parenthesis (CLO text)

**[Superseded 2026-12-22 (#14388), as to "used only when the Postgres backend is not ready": the fail-safe is used when Redis is not ready, or on a deliberate diagnostic boot (`inngest-bootstrap.sh`); and as to "the Art. 32 exposure is bounded by the host-local nftables chain and the `hcloud_firewall.inngest` boundary recorded at PA-13 (e)": those controls bound network access only. They do not protect a copy of the system disk, which is not encrypted; what the SQLite directory holds is not measured.]**

### D4. Item added to #14370, and to its close criterion

"Fallback-file evidence for the Inngest host (not built). The image PR adds a boot-time marker, in an image-staged script, reporting present or absent only (never contents) for `/tmp/.doppler/fallback`, `/root/.doppler`, `/home/deploy/.doppler` and the `.doppler/fallback` directory in each `PrivateTmp` unit's private `/tmp`. After the replace, record the result here, whichever it is, and update ledger rows `hcloud_volume.inngest_redis_luks` and `inngest.baked_credentials_on_host`. If the old host's file was not measured before the replace, record that too (#14388)."

## User-Brand Impact

- **If this lands broken, the user experiences:** no change in the product. The Article 30 register, which the CNIL can request, would misstate how in-flight job data is protected.
- **If this leaks, the user's data is exposed via:** nothing new. The records name file paths and token names that are already in this repository's cloud-init file, and no secret value.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** `none`, because the diff changes records, runbooks and diagram text and no runtime, credential or user-facing text. The residual it records would itself rate `single-user incident`, which is why the CLO gate below is mandatory at any threshold.
- `threshold: none, reason: records-only change to an internal ledger and register; no runtime, schema, credential or public-document change`

## Gate Applicability

- **Encryption posture:** no new store or connection. The ledger row is itself the posture record for an existing disk.
- **Observability, infrastructure, guard contract, task design, downtime, UI:** not triggered. No code, infrastructure, guard, scheduled task or UI changes, and merging does not start an apply: neither edited file is under `apps/web-platform/infra/`.
- **ADR/C4:** no architectural decision. The decision recorded here (record, do not encrypt) was made on 2026-11-07. ADR-282 and two C4 descriptions stated superseded facts and are corrected.
- **GDPR gate:** the CLO reviewed the regulated text directly, twice by plan.

## Files to Edit

- `scripts/encryption-posture-ledger.json`: insert D1 after `git_data.baked_credentials_on_host`; append D2 to the LUKS row
- `knowledge-base/legal/article-30-register.md`: insert D3 and D3b
- `scripts/lint-legal-registers.sh`, `knowledge-base/legal/breach-register.md`, `scripts/test-affected-kb-consumers.baseline.txt`: the entries that register the audit file (added at the CLO's diff review, condition C3)
- Added at code review, 2026-12-22, because they stated the claims D2 and D3 supersede: `knowledge-base/legal/compliance-posture.md` (one marker), ADR-282 (one marker and an addendum), `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md`, `knowledge-base/engineering/operations/runbooks/inngest-server.md` (the replace duty), `knowledge-base/engineering/architecture/diagrams/model.c4` and `model.likec4.json`

## Files to Create

- `knowledge-base/legal/audits/2026-12-counsel-review-14388.md`: the CLO's diff review

Pipeline-written: this plan, `knowledge-base/project/specs/feat-one-shot-8620-inngest-root-disk-ledger-row/*`, `knowledge-base/INDEX.md`, and a learning if compound writes one.

## Open Code-Review Overlap

None. No open `code-review` issue names either file (200 issues searched).

## Implementation Phases

### Phase 1. Refresh the facts

1. Merge `origin/main` if it moved, then re-run the rebuild count below. If a sixth replace has run, add it to D1 and D3 and tell the CLO.

   ```bash
   gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch \
     --created '>=2026-11-07' -L 300 --json databaseId -q '.[].databaseId' \
     | xargs -P 10 -I{} sh -c 'gh run view {} --json databaseId,jobs -q "select(any(.jobs[]; .name==\"inngest_host_replace\" and .conclusion==\"success\"))|.databaseId"' | sort
   ```

   Measured 2026-12-22: 43115757996, 43265237672, 46858174199, 47266976435, 48119625540.
2. Re-check that #14370 is open and that no other open PR edits either file for the Inngest host.

### Phase 2. Write the records

1. Edit the ledger textually (it does not round-trip through a JSON writer). Add D1 and D2 as ruled.
2. Add D3 and D3b to the register. Change no existing character in either cell.
3. Run the ledger lint and the register lints.

### Phase 3. Name the tracker

1. Add D4 to #14370's body and to its close criterion, before merge. `Closes #14388` depends on it.

### Phase 4. CLO gate (required before merge)

1. Spawn `soleur:legal:clo` on the committed diff, with this plan and the plan-time ruling. It confirms the text and rules again on owner acceptance.
2. Record the outcome in the audit file and in the decision table.
3. **If the CLO rules at this review that the owner's written acceptance is needed before merge, stop.** Leave the PR unmerged and name that one owner action, quoting the sentence the owner must accept. Do not infer acceptance from any earlier answer; the 2026-12-06 acceptance covers git-data only.
4. Any later edit to either record sends the changed text back to the CLO.

### Phase 5. Ship

1. PR body: `Closes #14388`, `Ref #8620`, `Ref #10390`. Name the fifth rebuild, the stale-writer correction and the DPD wording follow-up.
2. After merge, comment on #8620 that the Inngest leg is recorded and its residual is open, not accepted, with review due by 2027-03-13. Correct the earlier "three times" count there. Do not tick or close anything else.

## Domain Review

**Domains relevant:** Legal, Engineering

### Legal

**Status:** reviewed (soleur:legal:clo, 2026-12-22, plan-time)
**Assessment:** May proceed. Owner acceptance is not needed before merge, because the PR records an existing risk and adds none; the records must say "open, not accepted", and the owner should be asked by 2027-03-13. D3 rewritten. PA-14 (f) needs a marker; PA-21 (f) and PA-22 (f) do not. No public document contradicts the record and no disclosure is needed. Second round, same day: five wording changes from the fact check confirmed or corrected, all applied; "accepted 2026-10-15, #10018" in the PA-13 heading is ADR-282's status, not an owner acceptance, and must not be called one in the PR or the audit file. `Closes #14388` is correct once D2 and D3 are in the diff and D4 is on #14370. A short audit file is required. This is internal sign-off, not external legal advice.

### Engineering

**Status:** reviewed (soleur:engineering:cto, 2026-12-22)
**Assessment:** Row id, presence/reach split, tracker (#14370) and expiry approved. Ten text corrections, all applied in D1, D2 and D4. The main ones: ADR-140 covers volumes only, re-keying does not protect volume copies already taken, and the first draft of D4 assumed a probe that does not exist. Dissent on record: this PR reduces no risk; a reopen that fetches the key after the network is up would take the passphrase off the disk.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add ONE Inngest baked-credentials row to scripts/encryption-posture-ledger.json" | D1 / Phase 2.1 | mapped |
| 2 | "State plainly that the passphrase sits on the root disk beside the volume it unlocks" | D1 evidence and does_not_defend | mapped |
| 3 | "Record why each rebuild since the 2026-11-07 ruling did not encrypt the disk" | D1 justification / Phase 1.1 | mapped |
| 4 | "Update the matching Article 30 record" | D3 / Phase 2.2 | mapped |
| 5 | "`stores[8]` (`hcloud_volume.inngest_redis_luks`) must name a tracker for the unmeasured fallback file" | D2, D4 / Phases 2.1 and 3 | mapped |
| 6 | "The new row must agree with it and not duplicate or contradict it" | D2 writer and copy corrections | mapped |
| 7 | "Check public privacy wording for contradictions too" | Research Insights; reported in Phase 5.1 | mapped |
| 8 | "CLO review (soleur:legal:clo) is REQUIRED before merge" | Phase 4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| D1, D2, D3, D4 | "add ONE Inngest baked-credentials row", "names the exact gap, a suggested text, and a second item" | asked |
| D3b (PA-14 marker) | — | inferred — justification: CLO ruling L3; without it the new row contradicts PA-14 about the same disk |
| Writer and key-copy corrections | "must agree with it and not duplicate or contradict it" | asked |
| Comment on #8620 (Phase 5.2) | — | inferred — justification: that issue's 2026-12-07 comment counts three rebuilds; left alone it contradicts the new row |
| Audit file | "CLO review (soleur:legal:clo) is REQUIRED before merge" | asked |

### Split Assessment

- Subsystems touched: 3 (`knowledge-base/engineering/` added at code review) — `scripts/`, `knowledge-base/legal/`
- Planned files: 12 plus pipeline files | Estimated changed lines: about 150
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Risks

- **`main` moves under the register cells.** PA-13 (g) is one 20,000-character line, so any sibling edit to it conflicts. Resolve by keeping both markers, then re-run AC4.
- **The expiry becomes a repo-wide failure.** `lint-encryption-posture.py` fails every PR after 2027-03-13. Next planned Inngest window is about 2027-01-08; the renewal belongs there.
- **A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.** It is filled above.

## Acceptance Criteria

- [x] AC1. `python3 scripts/lint-encryption-posture.py` prints `0 failing checks -> PASS`, with one more store than the merge base. (Dry run of this row on 2026-12-22: 30 stores, PASS.)
- [x] AC2. The new row exists once, names all credentials and all rebuilds:

  ```bash
  jq -e '[.stores[]|select(.store=="inngest.baked_credentials_on_host")] as $r | ($r|length)==1 and
    all(("/etc/default/inngest-luks","/etc/default/inngest-doppler","/etc/default/inngest-server","/etc/default/inngest-flip","/etc/default/inngest-probe","/etc/default/soleur-zot-read","/root/.docker/config.json","/etc/default/soleur-sentry-dsn","/var/lib/cloud/instance"); . as $p|$r[0].at_rest.evidence|contains($p)) and
    all(("43115757996","43265237672","46858174199","47266976435","48119625540"); . as $p|$r[0].at_rest.exception.justification|contains($p)) and
    ($r[0].at_rest.evidence|contains("holds INNGEST_REDIS_LUKS_KEY in plaintext")) and
    ($r[0].at_rest.does_not_defend|contains("that disk opens the volume offline")) and
    $r[0].at_rest.exception.expires_on=="2027-03-13"' scripts/encryption-posture-ledger.json
  ```
- [x] AC3. `jq -e '.stores[8]|.store=="hcloud_volume.inngest_redis_luks" and (.at_rest.does_not_defend|contains("is tracked on #14370") and contains("Not accepted by the owner") and contains("that token is read-only") and contains("reads it at every reboot")) and (.at_rest.defends_against|contains("SUPERSEDED 2026-12-22 (#14388)"))' scripts/encryption-posture-ledger.json` exits 0.
- [x] AC4. The register edit only inserts text: deleting the D3 and D3b markers from the changed register reproduces the merge-base file byte for byte, and each of these prints 1:

  ```bash
  grep -cF '[Added 2026-12-22 (#14388, #8620;' knowledge-base/legal/article-30-register.md
  grep -cF '[Superseded 2026-12-22 (#14388), as to "used only when' knowledge-base/legal/article-30-register.md
  ```
- [x] AC5. `git diff --name-only origin/main...HEAD` lists only the files named under Files to Edit, Files to Create and Pipeline-written.
- [x] AC6. `bash scripts/lint-legal-registers.sh` exits 0.
- [x] AC7. #14370's body carries D4 and its close criterion names the fallback-file result, before merge.
- [x] AC8. The audit file records the CLO's diff review and its owner-acceptance ruling. If that ruling is "needed before merge", the PR is not merged.
- [x] AC9. The PR body has `Closes #14388`, `Ref #8620` and `Ref #10390`, and no closing keyword before #8620 or #10390.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).
