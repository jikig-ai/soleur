---
title: "CLO Counsel-Review Attestation — Read-Only Count of Unsaved Workspace Copies (#12870, PR 1)"
type: counsel-review
date: 2026-12-28
issue: 12870
related_issues: [12870, 9421]
pr: 14870
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-28
signed_off_by: "CLO agent function (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto; not external counsel)"
disposition: "DISCHARGED for the merge of PR #14870 (void if unmerged), after one correction (section 3). No count on a production host before the corrected pages are live. Not external counsel."
re_evaluation_triggers: "1. The count logs a new field, or its lines reach a new recipient OR 2. PR 2 or later of #12870 stores a snapshot of unsaved work OR 3. First arms-length user, or external counsel review for another reason"
brand_survival_threshold: single-user-incident
---

> **INTERNAL V1 CLO ATTESTATION — DRAFT MATERIAL FOR FUTURE COUNSEL REVIEW, NOT LEGAL ADVICE.**
> First review on `2026-12-28` at commit `8bc0173f53`: blocked. Second review the same day, of the correction only, before it was committed;
> the GDPR Policy it covers has the SHA-256 pin that starts with `8862c89321f9`. No external lawyer has read this.

# CLO Attestation — count of unsaved work (`Ref #12870`)

## 1. What was checked

| Published or recorded claim | Checked against | Result |
|---|---|---|
| The container reads the copies and changes nothing | `flush_count_root` in `ci-deploy.sh` (read-only mount); `countRoot` in `worktree-flush-count.ts` | True |
| One line per copy, with the listed fields and no content, names or raw identifier | `TreeRow` and `emitRow`; `idHashPrefix` in `workspace-tree-erasure-ledger.ts` | True |
| The lines take the application container's route to Better Stack | `app_container_journald` to `pii_scrub_string` in `vector.toml` | True: same level filter, three scrub steps and sink |
| 90 days at Better Stack; bounded by size in the host journal | PA-8 (f) (figure last read 2026-09-04, not read again here); `journald-soleur.conf` | Consistent |
| Rows do not go to Sentry; events there carry no breadcrumbs | The event processor in `worktree-flush.ts`; `mirrorToSentry` in `logger.ts` | True |
| Failure events hold fixed texts and closed reason words | `listGitDataStore`, `reportMarkerIo`, `readTree` | True; an unexpected error sends its message and stack, as the register says |
| The public workflow log shows totals only | `flush_count_render`; `track.sh` | True |
| For a solo workspace the id is the owner's user id | Migration 053 | True |
| Four `docker run --log-driver journald` sites, three in `ci-deploy.sh` | `ci-deploy.sh`, `cloud-init.yml` | True; the runbook's trigger list was updated to match |
| No count had run | The workflow and the `flush-count` action are not on `main` | Consistent |

Mirrors: the added lines are identical in `docs/legal/` and `plugins/soleur/docs/pages/legal/` for all three documents. The mirror-drift
lint, the scope-block lint and the SHA pin check each exit 0, again after the correction.

## 2. Verdict per document

| Document | Verdict |
|---|---|
| Privacy Policy 5.14 | Accurate |
| Data Protection Disclosure 2.3(m) and 4.2 | Accurate |
| GDPR Policy 4.2 | Accurate |
| GDPR Policy 3.7 | Wrong at first review; accurate after the correction in section 3 |
| Article 30 register, PA-8 (b), (c) and (f) | Accurate; (b) and (f) completed after the first review (section 4) |
| `legal-doc-shas.ts` | Pins match, with the new `gdpr-policy` pin |

## 3. What was wrong, and the correction

At first review the balancing test in GDPR Policy 3.7 said that "processing is limited to error and breadcrumb signals, timing data for about 2 in 100 server
requests, and pseudonymous identifiers necessary to attribute an incident to a user lifecycle". The count made that untrue: `emitRow` logs
**every** copy at `warn`, clean ones included, and no incident is involved. The Disclosure points back to the general basis, so the count had
no balancing test anywhere. The same sentence had been extended on 2026-12-24 when the timing sample was added (#14646).

Corrected as asked, word for word, on both surfaces, with a new pin for `gdpr-policy`:

1. After "timing data for about 2 in 100 server requests," the text now has: "the lines of a count of unsaved work (balanced at the end of this bullet),".
2. At the end of the same bullet, it now has: "**Count of unsaved work (added December 28, 2026, ref #12870).** Before we retire a web server, a count
   writes one log line for every workspace copy on it, including copies with nothing unsaved. DPD §2.3(m) describes the line. The basis is
   legitimate interest (Article 6(1)(f)) alone: that no unsaved work is lost when the server is retired. Balancing: a count runs only when we
   start one; the line carries a shortened keyed hash and no file content, file or folder names, or raw identifier; the data is not used for
   advertising or profiling; and Better Stack keeps it for 90 days. You may object under Article 21 by contacting <legal@jikigai.com>."

## 4. Lawful basis, notice and remaining condition

- **Lawful basis:** Article 6(1)(f) fits. The interest protects the users' own work, the data is minimal, and the recipient is unchanged.
- **`TC_VERSION` stays `2.6.2`.** `terms-and-conditions.md` is untouched, and no right, fee, recipient or period changes. No separate user
  notice is needed, because the published pages tell users first.
- **Condition that stays:** no count on a production host before the corrected pages are live. `tasks.md` of this feature
  records it. No code enforces it; the owner's go for each dispatch does.
- **Two gaps in the register, closed after the first review:** PA-8 (b) now names this purpose as (ix). PA-8 (f) now says that a killed
  container leaves index copies with file names in its scratch folder on the encrypted volume until the next root or the next count, as
  `ci-deploy.sh` and ADR-358 have it.
