# CLO rulings, 2026-12-30: PR #15032 (migration 216) and the draft pull request for the public texts

These are internal draft positions of the CLO agent; no outside counsel has reviewed them. I changed no file. The branch moved from 4bb042bdc1 to a726062b60 while I read. I checked the migration diff between the two and it changes no ruling here.

**Four results that differ from the plan:**
- The LIA needs two markers, not one.
- Seven audits need a pointer, not only #14924's.
- In the DPIA memo, only section 15 item 10 becomes out of date. Section 16 item 5, which the plan does not name, also needs a marker. Section 15 item 14, section 16 item 3 and section 17 item 8 need none.
- In the register, only PA-43 row (c) changes. Rows (b) and (g) stay true.

---

## 1. LIA markers, merged with change (a)

**Ruled by CLO agent, 2026-12-30: two markers.** The sentence about reading all members stands in two places, and a reader of section 2 alone would be misled. Both markers depend on 216 being live in production, not on the merge.

**File:** `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`

**1a. Section 11**, directly under the bullet "Data and persons.", with a blank line before and after:

```markdown
  > **Superseded 2026-12-30 (#13946, Ref #11637; takes effect when migration 216 (PR #15032) is applied in production, and holds only while that version of the check is the live one; void if PR #15032 does not merge), as to "and, as built (migration 203), the user ids of all members of that workspace" and, under "Necessity", "Reading the member ids is a side effect of a function written for admission":** for a workspace that is not on the list, the check looks for the workspace id in the list, finds no entry and answers. It reads no row of the workspace's members, of the personnel list or of the notice records. It still receives the workspace id (in a solo workspace this is the owner's user id), the requesting user's id and the repository; for such a workspace it does not use the last two. For a workspace that is on the list, it reads the members as before. The outcome below and its two conditions stand as written. This marker does not say that condition (1) is fulfilled: that is decided on a reading of production and recorded separately. Ruled by CLO agent, 2026-12-30.
```

**1b. Section 2**, directly after the last line of the marker of 2026-12-29, with no blank line between:

```markdown
  >
  > **Superseded 2026-12-30 (#13946, Ref #11637; takes effect when migration 216 (PR #15032) is applied in production, and holds only while that version of the check is the live one; void if PR #15032 does not merge), as to "and reads the user ids of all members of that workspace" in the marker above:** from then on this is so only for a workspace that is on the list. See the marker of 2026-12-30 in section 11. Ruled by CLO agent, 2026-12-30.
```

- **Section 3 (ii) needs no marker.** The check still receives the requesting user's id, so "reads ids of persons in other workspaces" stays true.
- **Section 7:** no trigger fires.
- **Plan, "Domain Review", Legal:** "the condition that this migration meets" becomes "the condition that this migration is written for". Otherwise AC8 ("no text says condition (1) is met") fails on the plan itself.

---

## 2. Audits whose trigger change (a) fires

**Ruled by CLO agent, 2026-12-30: seven fire, all on the merge.** Each is answered in `2026-12-counsel-review-11637-pr15032.md`, and no outcome changes. The signed bodies stay as they are. Append the text inside the closing quote of the existing `later_review` value.

| Audit | Trigger | Answer |
|---|---|---|
| `2026-12-counsel-review-11637-pr14924.md` | 1: the admission function in the database, and a legal text of its section 2 (the LIA) | The function reads less; no answer changes |
| `2026-12-counsel-review-11637-pr3c.md` | 1: a file under `knowledge-base/legal/` alters an internal legal disclosure | Admission, retention, erasure and row security do not change |
| `2026-12-counsel-review-11637-pr3e.md` | 2: the LIA changes a legal statement | Nothing is refused less, attached to more, sent more or logged more |
| `2026-12-counsel-review-14892-pr1.md` | 1: "changes a legal statement" | LIA markers only |
| `2026-12-counsel-review-14892-pr4.md` | 1: the same limb | LIA markers only |
| `2026-12-counsel-review-14893-phase1.md` | 1: the same limb | LIA markers only |
| `2026-12-counsel-review-14436-repin.md` | 1: "a licence or legal statement", by its letter only | The pin, recipe, image and licences do not change |

**`...-11637-pr14924.md`:**
```text
; knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR, because migration 216 changes the admission function in the database and the LIA gains two markers; no answer of the function changes; answered there. Conditions B1 and B2 above are not declared met by that merge)
```
**`...-11637-pr3c.md`:**
```text
; knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR, for two markers in the LIA; migration 216 replaces the admission function of migrations 202 and 203 and widens no admission; answered there)
```
**`...-11637-pr3e.md`:**
```text
; knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 2 above fires on the merge of that PR, on 'changes a legal statement' only, for two markers in the LIA; answered there)
```
**`...-14892-pr1.md`, `...-14892-pr4.md` and `...-14893-phase1.md` (same text in each):**
```text
; knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only, for two markers in the LIA; answered there)
```
**`...-14436-repin.md`:**
```text
; knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR by its letter only, on 'a legal statement', for two markers in the LIA; the pin, the recipe, the image and the licences do not change; answered there)
```

**Close, but not fired:**
- `...-11637-pr3b2.md`, 1 and 2: no `server/` file and no refusal condition changes.
- `...-11637-pr3b1.md`, 2 and 3: neither the interceptor nor the Guard 3 constants change.
- `...-11637.md`, 3: 216 redefines none of the three functions it names.
- `...-14436.md`, 3: the LIA is not a record of its section 2.
- `...-13872.md`, 1: limited to commits in PR #14747.
- `...-11534.md`, `...-14595.md` and `...-14596.md`, 1: `server/approval/` is untouched.
- `2026-10-counsel-review-6107.md`: no attested file changes.
- `2026-10-counsel-review-4672.md`, `2026-10-29-approval-queue-b-canary-record.md` and `...-14420.md`, 3: `docs/legal/` is untouched.
- DPIA memo section 9, r1 to r10: none fires.

**Change (b) fires more, to be answered in its own attestation:**
- All seven above, plus this pull request's own audit.
- `4672`, the canary record and `14420`, because `docs/legal/` changes.
- `6107`, if the register or posture file changes.
- `2026-12-counsel-review-12668.md` must be checked once #14988 is on main.

---

## 3. Public texts, change (b)

**Ruled by CLO agent, 2026-12-30: the wording of 2026-12-29 is replaced.** It had five faults:
- It did not say what happens to a workspace that is on the list.
- It mentioned only the workspace identifier, although the user id and repository name are sent too.
- It sat inside a bracket "conditioned on the first row written", but the check does not depend on a row.
- The next sentence, "describes only those internal stores", would have become untrue.
- It gave no lawful basis or right to object.

### 3a. Body text, the same in canonical and mirror

**Edit 1, once in each of the six files.** Old:
```text
apply strictly to Jikigai personnel in Jikigai-owned internal-test workspaces, and never apply to customer workspaces or non-Jikigai users.
```
New:
```text
and hold records only about Jikigai personnel and Jikigai-owned internal-test workspaces, never about customer workspaces or non-Jikigai users.
```

**Edit 2, the sentence after it:**

| Document | Old | New |
|---|---|---|
| Privacy Policy 4.19 | `This section describes only those internal eligibility and prior-information notice record stores;` | `This section describes only those internal eligibility and prior-information notice record stores and the one check described below;` |
| GDPR Policy 3.21 | `This section describes only those internal stores;` | `This section describes only those internal stores and the one check described below;` |
| DPD 2.3(am) | `This item describes only those internal stores;` | `This item describes only those internal stores and the one check described below;` |

**Edit 3, new text:**
```markdown
**One check can concern any workspace.** While the internal test runs, our server may be unable to read, when a session starts, whether the test feature is on for that session's workspace. It then asks our database, by workspace identifier, whether the workspace is on the internal-test list. The request also carries the user's account identifier and the name of the connected repository, if there is one. If the workspace is not on the list, the answer comes from the list alone: no record of its members is read, the account identifier and the repository name are not used, and the session keeps its usual GitHub access. If the workspace is on the list, it is a Jikigai-owned workspace: the check also compares its members with the personnel list and the notice records, and the commands of that session get no GitHub credential from us. The commands of any session also get none if the check cannot be made or fails. The check itself stores nothing. Its lawful basis is our legitimate interest (Article 6(1)(f) GDPR) in keeping a session's usual GitHub access without weakening the limits of the internal test. You can object to it (Article 21 GDPR) via <legal@jikigai.com>.
```
- **Privacy Policy and GDPR Policy:** a paragraph of its own, directly after the bracketed italic paragraph.
- **DPD:** inline, one space on each side, between `credential brokering is live.)*` and `**Data processed at rest`.

"The commands of that session" is deliberate, because our server-side GitHub tools keep their own token. The other "apply strictly to Jikigai personnel" sentences speak of rows and stay: Privacy Policy section 7 or its equivalent, GDPR Policy 5.3, DPD 5.3(a) and 10.3(m).

### 3b. Dated note and "Last Updated"

**Ruled by CLO agent, 2026-12-30: a new "Last Updated" date in all three documents.** In canonical and mirror, replace the start of the line, `**Last Updated:** December 25, 2026 *(`, with the text below. Everything after it stays word for word.

```markdown
**Last Updated:** [PUBLICATION DATE] *({SECTION} said that the internal-test tables "never apply to customer workspaces or non-Jikigai users". It now says that they hold records only about Jikigai personnel and Jikigai-owned internal-test workspaces, and it describes one check of the internal-test list that can concern a session in any workspace while the internal test runs. On this date the internal test had not started and no such check had run. **This adds one purpose to an existing internal check. No new category of data, sub-processor, recipient or international transfer is introduced, and Terms & Conditions (`TC_VERSION` 2.6.2) are unchanged.** Ref #11637, #13946.)* Previous: December 25, 2026 *(
```
- `{SECTION}` is `Section 4.19`, `Section 3.21` or `Section 2.3(am)`.
- In each mirror, the hero line becomes `<p>Effective February 20, 2026 | Last Updated [PUBLICATION DATE]</p>`.
- If another change has moved the date by then, "Previous:" carries that newer date.
- The old phrase remains once per file, in this note only. A search for it must expect 1, not 0.

### 3c. The date

**Ruled by CLO agent, 2026-12-30: the date is the UTC day on which change (b) merges**, because that merge publishes the site.
- While it is a draft, `[PUBLICATION DATE]` stands in all nine places: three canonical lines, three mirror lines and three hero lines.
- **Do not re-pin the three hashes in `legal-doc-shas.ts` until the date is in.** The date test skips a document without a real date, so it would pass on the placeholder. The hash check is then what stays red and stops a merge by mistake. Confirm that it is red on the draft.
- On the merge day: enter the date, re-pin, run the three legal checks, merge the same day. If the day changes, repeat.

**Conditions for merging (b):**
1. 216 is shown live by the production reading of plan phase 5, step 2.
2. The mirror reads 0 in dev and prd, with no Flagsmith override and no row in the PA-43 tables. The note's "had not started" rests on this.
3. No `[` placeholder is left.
4. The CLO attestation of (b) is signed.

The flip waits until all three pages have been read on soleur.ai with the new text.

### 3d. `TC_VERSION` and advance notice

**Ruled by CLO agent, 2026-12-30: `TC_VERSION` stays 2.6.2.** The bump policy applies to edits of the Terms, and they are not touched.

**Ruled by CLO agent, 2026-12-30: the 30-day notice in DPD 13.2 for "material changes" is not triggered.**
- **Why:** the check stores nothing, reads no member records of a customer workspace, adds no recipient, and exists to keep the user's access.
- **To compensate:** publish (b) as soon as 216 is live, not just before the flip. Put one line in the release note. Record on #13946 how many days lie between publication and flip.
- **Dissent:** the change narrows a promise to customers and adds a purpose, so a strict reader would wait 30 days. This is the point outside counsel is most likely to test. The owner can veto it; waiting 30 days before the flip removes the doubt.

---

## 4. Internal records in change (b)

Fill `[216-DATE]` with the UTC date on which 216 was applied in production, and `[PR-B]` with the number of the pull request.

### 4a. DPIA memo

**Ruled by CLO agent, 2026-12-30: two markers, no new section and no frontmatter key.**

| Place | Marker? | Reason |
|---|---|---|
| Section 15 item 10 | **Yes** | Its marker of 2026-12-29 says the function reads all members "on the list or not" |
| Section 15 item 14 | No | It says when a session is refused, not what is read |
| Section 16 item 3 | No | It says when the store is read. The list is still read, so it stays true |
| Section 16 item 5 | **Yes** | It limits the Gate A-4 exception to disclosing the two stores; (b) also discloses a check |
| Section 17 item 8 | No | It is about the notice version, and that duty is met |

**Section 15 item 10**, directly under the marker of 2026-12-29 (#11637), joined to it with a `>` line (four-space indent):
```markdown
    >
    > **Superseded [216-DATE] (#13946, Ref #11637; recorded on the merge of PR #[PR-B]), as to "As built (migration 203), the function also reads the user ids of all members of that workspace, on the list or not" and "Before the mirror first reads 1 in production, the function must answer for a workspace that is not on the list without reading its members" in the marker above:** since migration 216 (PR #15032) was applied in production on [216-DATE], the function answers for a workspace that is not on the list from the list alone and reads no member, personnel or notice row. For a workspace that is on the list, it reads them as before. No answer changed. This holds only while that version of the function is the live one, which is read again right before the mirror first reads 1. Ruled by CLO agent, 2026-12-30.
```

**Section 16 item 5**, directly under the item, with a blank line before and after:
```markdown
   > **Superseded [216-DATE] (#13946, Ref #11637; takes effect on the merge of PR #[PR-B]), as to "strictly limited to disclosing those two empty internal Jikigai-personnel stores and their Art. 15 export":** a second narrow exception to Gate A-4 is granted for Privacy Policy 4.19, GDPR Policy 3.21 and DPD 2.3(am), canonical and mirror. They also describe the one check of the internal-test list that can concern a session in any workspace (section 15 item 10). They make no claim that credential brokering is live. The rest of Gate A-4 stands, and `TC_VERSION` stays 2.6.2. Ruled by CLO agent, 2026-12-30.
```

### 4b. LIA, conditions (1) and (2)

**Ruled by CLO agent, 2026-12-30:** section 11, directly under the bullet "Outcome", with a blank line before and after:
```markdown
  > **Status of the two conditions, [216-DATE] (#13946, Ref #11637; recorded on the merge of PR #[PR-B]).** Condition (1) is met since [216-DATE], when migration 216 was applied in production. The evidence is on PR #15032 and #13946: the migration job was green, every row of verify/216 and verify/203 read 0, and the live body equals the file on main. It stays met only while that version is live, so the same reading is made again right before the mirror first reads 1. Condition (2) is met only from the moment the corrected texts have been read on the public site in all three documents; that reading goes on #13946. Ruled by CLO agent, 2026-12-30.
```
If the production reading shows anything else, this text is not used and the matter comes back to me.

### 4c. Register, not now

**Ruled by CLO agent, 2026-12-30:** this follows after #14988 has merged and 216 is live. Put it in (b) if #14988 merges first, otherwise in a small follow-up. It is due before the mirror first reads 1. Until then the row overstates what is read, which harms nobody.

`knowledge-base/legal/article-30-register.md`, PA-43 row (c), end of the cell, before the closing ` |`:
```markdown
 **[Superseded [216-DATE] (#13946, Ref #11637; since migration 216 (PR #15032) was applied in production on that date), as to "and reads the user ids of all members of that workspace" and "Before the mirror first reads 1 in production, the check must answer for a workspace that is not on the list without reading its members (LIA section 11)": for a workspace that is not on the list, the check answers from the list alone and reads no member, personnel or notice row. For a workspace that is on the list, it reads the members as before. This holds only while that version of the check is the live one.]**
```

### 4d. `compliance-posture.md`, same timing

#14988 edits this file too. Set the "Last Updated" cells of the three public documents to the publication date, and the register's cell to the day of 4c. Add this comment at the top:
```markdown
<!-- [PUBLICATION DATE]: #13946 (Ref #11637; PR #[PR-B], conditioned on its merge) — Privacy Policy 4.19, GDPR Policy 3.21 and DPD 2.3(am), canonical and mirror, no longer say that the internal-test tables never apply to customer workspaces; they describe the one check of the internal-test list that can concern any workspace. True since migration 216 (PR #15032) is live in production. Second narrow Gate A-4 exception (CLO ruling, 2026-12-30). "Last Updated" moved, LEGAL_DOC_SHAS re-pinned, TC_VERSION unchanged. DPD 13.2 ruled not triggered. No new category of data, recipient or transfer. -->
```

**So that 4c and 4d are not lost:** you keep #13946, so please add this open box to its flag-on list: "PA-43 row (c) and the posture dates corrected after #14988 (CLO rulings of 2026-12-30, 4c and 4d)". Save this report in the spec directory.

---

## 5. CLO read of the draft, PR #15038 (later the same day)

**Ruled by CLO agent, 2026-12-30.** The draft of section 3 was not yet right as published wording. The check also runs when the flag reads on, so the paragraph named only one of its two cases, and it did not mention the log entry. The texts below replace those of sections 3 and 4 where they differ. After they were put in, the CLO agent read head `8d1faf79d8` of PR #15038 again: right as it stands, and marker 5d stays in that pull request. The merge conditions are in the text of PR #15038.

| Case | Workspace that is not on the list |
|---|---|
| Flag unreadable, mirror 1 | The session keeps its usual access; nothing is reported [superseded 2026-12-31, section 7: the broker reports nothing, but the shared flag reader can report the failed read with the workspace id] |
| Flag reads on, web access on | The session is refused (`b1-refused`); conversation id, workspace id and condition go to Sentry and the log. Only a mistake of ours can cause it |

### 5a. The check paragraph, all six files (replaces Edit 3 of section 3a)

```markdown
**One check can concern any workspace.** While the internal test runs, our server can ask our database, when a session starts, whether that session's workspace is on the internal-test list. It does so in two cases: (1) it cannot read whether the test feature is on for the workspace, or (2) it reads the feature as on. The check looks the workspace up by its identifier. The request also carries the user's account identifier and the name of the connected repository, if there is one. **If the workspace is not on the list,** the answer comes from the list alone: the check reads no record of the workspace's members and does not use the account identifier or the repository name. In case (1) the session then keeps its usual GitHub access. Case (2) can reach such a workspace only through a mistake of ours, because the feature may be switched on only for Jikigai-owned workspaces on the list; the test then does not start for that session, and its commands get no GitHub credential from us. **If the workspace is on the list,** it is a Jikigai-owned workspace, and the check also compares its members with the personnel list and the notice records. In case (1) the commands of that session get no GitHub credential from us. The commands of any session also get none if the check cannot be made or fails. The check itself stores nothing. If a session gets no credential for one of these reasons, our operational logs or error reports record the conversation identifier and a fixed reason and, in case (2), the workspace identifier, which for a solo workspace is its owner's account identifier; this is a further exception to the pseudonymisation described in {TELEMETRY SECTION}. The lawful basis of the check is our legitimate interest (Article 6(1)(f) GDPR) in confining the internal test to Jikigai and in keeping the usual GitHub access of all other sessions. You can object to it (Article 21 GDPR) via <legal@jikigai.com>.
```

`{TELEMETRY SECTION}` is `Section 5.10` (Privacy Policy), `Section 3.7` (GDPR Policy) or `Section 2.3(m)` (DPD).

### 5b. Two phrases in DPD 2.3(am), canonical and mirror

For a solo workspace, the workspace id is a member's account id, so "zero member UUIDs" and "non-PII" are not accurate.

| Old | New |
|---|---|
| `closed-set refusal telemetry emits zero member UUIDs, emails, repository names, or database error text` | `closed-set refusal telemetry emits no list of members, email, repository name, or database error text; it can carry the workspace identifier, which for a solo workspace equals its owner's account identifier` |
| `closed-set non-PII Sentry/Better Stack operational telemetry only` | `the closed-set Sentry/Better Stack operational telemetry described above only` |

### 5c. The dated note, all six files

Replace this:

```text
On this date the internal test had not started and no such check had run.
```

with this:

```text
On this date the internal test is not switched on, so this check does not run. The same section now also says what is logged when a session gets no GitHub credential for one of these reasons.
```

### 5d. The assessment, one more marker

Directly under the opening paragraph of section 11, with a blank line before and after:

```markdown
> **Clarified 2026-12-30 (#13946, Ref #11637; takes effect on the merge of PR #15038), as to when the check reads ids of persons in other workspaces:** it also runs when the flag reads on for a workspace and web access is on. For a workspace that is not on the list, that can happen only through a mistake of ours, because the flag may be switched on only for Jikigai-owned workspaces on the list. The check receives the same data and gives the same answer. The purpose is then the one in section 1 item 1: to keep that session out of the internal test. The session is refused and its sandbox gets no GitHub credential from Soleur. The refusal reports the conversation id, the workspace id (in a solo workspace the owner's user id) and the fixed condition to Sentry and the application log (DPIA memo, section 16 item 1). The balance holds: losing the credential for that session weighs less than having its GitHub traffic decrypted without a DPIA. Such an event is corrected at once and brought to the CLO. The outcome below and its two conditions apply to this case too. Ruled by CLO agent, 2026-12-30.
```

### 5e. Register text 4c, still deferred

Replace its last sentence `This holds only while that version of the check is the live one.]**` with:

```text
This holds only while that version of the check is the live one. The check also runs when the flag reads on and web access is on; for a workspace that is not on the list, that can only follow from a mistake, and its session then gets no GitHub credential.]**
```

### 5f. Protection memo, section 16 item 5

The exception is granted by the ruling, not by the migration. In that marker only, `**Superseded [216-DATE] (` becomes `**Superseded 2026-12-30 (`.

---

## 6. Final texts of PR #15038, 2026-12-31

**Ruled by CLO agent, 2026-12-31**, after migration 216 went live (2026-12-31, 09:56:02 UTC) and #14988 was merged.

- **The "one exception" sentences go into PR #15038** (condition B4). They were untrue before any flag-on: many server reports carry a workspace id itself, and only user-id keys are hashed (#14662, open, due 2027-01-08). The new sentences give examples and no count, so they are true with the broker off, with it on, and after the code fix.
- **"Ship empty" becomes "were created empty"** in the notes on the internal-test tables, because the present tense misleads once the first row exists.
- **The dated note names both corrections.** The check paragraph no longer says "a further exception"; it says that the pseudonymisation does not cover the workspace identifier.
- **Register PA-8 (c)** gets a correction marker, and the posture comment one sentence. #14662 stays open for the code.
- **#14988:** no sentence in the three documents becomes untrue through the read-only shell token.
- **Privacy Policy 4.15:** with the broker on, its list of actions lacks GitHub comments for the enrolled workspace. That concerns Jikigai personnel only, who get the internal notice first. No change here; it stays with the later public wording (Gate A-4).
- `TC_VERSION` stays 2.6.2, and DPD 13.2 is not triggered: this corrects the description of existing processing.
- **For the owner before the merge:** the note publicly admits an earlier incomplete statement. Without it, this set is left out except the "created empty" sentences, the note is shortened to match, and B4 is met through #14662 before the mirror first reads 1.

## 7. The report of a failed flag read, 2026-12-31

Ruled by CLO agent, 2026-12-31, on a finding of the review of PR #15038.

- **Finding, confirmed in the code.** When the call to Flagsmith fails, `fetchRuntimeFlagsFromFlagsmith` reports `role` and `orgId` to the log and to Sentry. For the broker flag `orgId` is the raw workspace id. This happens today, also with the broker off and also when the session keeps its usual access. "Nothing is reported" in section 5 covered only the broker's own reports.
- **Public sentence, added in all six files after "does not cover that identifier.":** "Separately, if our server cannot read whether the feature is on for a workspace, the log entry and the error report of that failure can also carry the workspace identifier itself, even if the session keeps its usual access and even while the internal test is not running."
- **Same pull request:** the Sentry row of `compliance-posture.md`, and markers in PA-43 (d) and (g)(6) and in the assessment.
- **Later:** what Flagsmith receives (Privacy Policy 5.15, GDPR Policy 2.2 and the places that repeat it), by 2027-01-08 and before the mirror first reads 1, with its own decision of the owner; the internal notice in its next version, before the first delivery; the data processing agreement template before it is first sent out.
- **The dated note, the date, `TC_VERSION` and the ruling on DPD 13.2 do not change.** The note already says that other reports can carry a workspace identifier.

---

## Not verified

- I read the SQL and the server code. I ran no SQL, test suite or legal check. I tested only the layout of the LIA markers with markdownlint, using dummy text.
- I did not read the live state: Flagsmith, Doppler, the PA-43 row counts, or which function is live in production.
- I searched all 181 audit files for triggers by pattern and read in full the triggers that could apply. A trigger worded unusually could have escaped, so I will search again for the attestation.
- I read #14988 only in its legal files, and it is still open.
- I did not test that the hash check goes red with the placeholder in place. That follows from reading the workflow.

**For the attestation I need:** the final head, the review results, and confirmation that texts 1a and 1b were pasted unchanged.
