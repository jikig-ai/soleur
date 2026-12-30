# CLO rulings, 2026-12-29 (#13322, #13946, #11627)

Internal draft position of the CLO agent; no outside counsel. Saved unchanged from the agent's report. Found afterwards: the owner typed the go for the `credential-broker` switch on 2026-12-07 and it was created on 2026-12-08 (#13160).

Rulings on L1 to L4 (Ruled by CLO agent, 2026-12-29). They are internal, binding and draft; no outside counsel reviewed them. I changed no file and no GitHub state.

**Two facts to correct first**

- **#13322's premise is out of date.** `reusable-release.yml` has set `provenance: false` since #11087 (2026-10-25), and `build-inngest-config-bundle.yml` sets it too.
- **The Flagsmith switch already exists.** `flag-list` today shows `credential-broker` (id 317934), default off, with dev and prd segments empty. Doppler reads 0 in dev and prd. The list on #11637 says it does not exist; correct that and re-check #13160.

## L1 (#13322)

**Ruling.** This is a new activity, PA-44, not an amendment of PA-12. PA-12 records "none of substance" as personal data, and its balancing covers only the operator.

**What I read at GHCR today** (field names only):

| Image | Result |
|---|---|
| Our web app, 16 releases sampled | 9 sampled between v0.121.1 and v0.358.17 carry login, id, names and emails. The 5 earlier and 2 later ones carry no attestation. |
| `soleur-inngest-bootstrap` v1.1.77 | Small attestation, no person in it |
| `soleur-inngest-config` v6 | None |
| Upstream v0.56.0 | Both platforms carry the maintainers' data. The package list also names one package maintainer. |
| `v0.65.0-soleur.1` | None: built with `--provenance=false --sbom=false`, and the run log reads `attestations=0` |

- **Signature of the new image.** The certificate names the workflow, commit and run URL. It holds no login, name or email. The run URL and commit lead to public GitHub pages that show who acted, so it identifies someone only indirectly. The log entry is permanent.
- **Upstream copy versus ours.** The upstream data belongs to strangers and was already published on Docker Hub. It leaves with the owner's decision. Ours concerns our own contributors, and nothing reads it, so keeping it is not necessary. I set 2027-03-31 as the deletion date, on the owner's go.
- **Link to #7389 (open).** The same old layers record the `SENTRY_AUTH_TOKEN` build argument.
- **Published texts:** no change. Collection stopped, no product user is concerned, and the remainder is due for deletion. If it is not deleted by 2027-03-31, one sentence in each of the three documents becomes owed.

**Closing.** #13322 can close once the text is merged and the deletion issue exists. #14829 item 3 still leaves open whether and when the v0.56.0 copies are deleted. Move the "#13322" pointers in `iron-proxy-rebuild.md` and the dependency review to #14829, after #14883 merges.

**Dissent.** A new activity normally updates all three public documents, and a stricter reader would add the sentence now.

**Text 1a: insert after PA-43, before "Register Maintenance"** (replace `#NNN` with the deletion issue)

```markdown
## Processing Activity 44 — Build attestations and signatures of container images (#13322)

> **Scope note.** Drafted, not counsel-reviewed. Takes effect on the merge of the pull request that carries it. It records processing that began before this entry: our own images from June 2026, the upstream copy on 2026-12-02. It covers build and signing metadata of images only and says nothing about what any image does in production.

| Art. 30(1) limb | Entry |
|---|---|
| **(a) Controller** | Jikigai SARL (see Section 0). |
| **(b) Purposes** | Software supply-chain integrity: keep an exact, verifiable copy of third-party images we depend on, and show which workflow and commit produced an image we run. No other use. |
| **(c) Categories of data subjects** | (i) Persons who triggered, pushed or authored the commit behind a build of our own images (Jikigai personnel and repository contributors). (ii) Maintainers of third-party software whose image we copy unchanged. No Web Platform user as such. |
| **(c) Categories of personal data** | **SLSA provenance attestation:** GitHub login and numeric id of the triggering account, its public profile links, and names, usernames and email addresses of the pusher and of commit authors and committers. **Package list (SBOM) of a third-party image:** names of package maintainers. **Signature certificate:** workflow, repository, commit and run address; no login, name or email address, but the run and commit pages are public and show who acted. **Measured 2026-12-29 at GHCR (field names only):** `soleur-web-platform` releases sampled from v0.121.1 to v0.358.17 carry the attestation data; the sampled releases up to v0.111.1 and from v0.361.9 on carry no attestation. `iron-proxy:v0.56.0` (upstream) carries it for both platforms. `iron-proxy:v0.65.0-soleur.1` (our build, published 2026-12-29) and `soleur-inngest-config:v6` carry no attestation. `soleur-inngest-bootstrap:v1.1.77` carries one that names no person. |
| **Special categories (Art. 9 / 10)** | None. |
| **Lawful basis** | Art. 6(1)(f). Inline balancing. *Purpose:* integrity of the software we run. *Necessity:* a third-party image is pinned by digest, and removing its attestation would change the digest; a signature must name its workflow. For our own images the attestation was a build-tool default that no check reads, so it is **not necessary**: it was switched off on 2026-10-25 (#11087), and the copies left are to be deleted (see (f)). *Balance:* professional data its subjects already published in public repositories, held in private registries, never used to contact, assess or profile anyone. **Art. 14:** for third-party maintainers, Art. 14(5)(b) (disproportionate effort for a small amount of already public data). |
| **(d) Recipients** | GitHub Inc (GHCR, private packages); Hetzner Online GmbH (host of our private zot registry). Signatures only: the public Sigstore transparency log, readable by anyone. |
| **(e) Third-country transfers + safeguards** | GitHub Inc (US): DPF + SCCs, as in the Vendor Mapping. zot: EU. The Sigstore log is a worldwide publication of the certificate fields in (c), which hold no direct identifier. |
| **(f) Retention** | **Our own images with attestation data:** no deletion rule existed. Ruled by CLO agent, 2026-12-29: delete by 2027-03-31, on the owner's go (#NNN). **Upstream `v0.56.0` copies:** until the owner decides (#14829, item 3), asked before the first production use of the feature that needs the image. **zot:** configured to keep the five newest version tags per repository; its contents were not read for this entry. **Signature log entries:** permanent; they cannot be erased. |
| **(g) TOMs (Art. 32)** | (1) `provenance: false` in `reusable-release.yml` and `build-inngest-config-bundle.yml`; `--provenance=false --sbom=false` in `scripts/iron-proxy-build.sh`. (2) Private packages; the iron-proxy workflow reads the visibility before and after a push and stops if it is not `private`. (3) Signing with the workflow's identity, never a person's. (4) TLS in transit to GHCR. |
| **(h) DSAR (Art. 15 / 17 / 21)** | Manual route, <legal@jikigai.com>. Attestations can be searched by login or email address. Erasure means deleting the image version. A signature log entry cannot be erased. |
| **DPIA (Art. 35)** | Not required: no WP248 criterion is met. |
| **Status** | Live. Re-open if an attestation is published, a package reads public, a build again records personal data, or the data is used for anything beyond supply-chain integrity. |

---
```

**Text 1b: append to the activity-list cell of two Vendor Mapping rows**

```markdown
**[2026-12-29 (#13322; takes effect on the merge of the pull request that carries it): add activity 44 — container images whose build attestations hold personal data.]**
```

Rows: **GitHub Inc** (after "33") and **Hetzner Online GmbH** (end of the list).

**Text 1c: new issue, to open before closing #13322**

```markdown
Title: Delete old web-platform images whose build attestation holds names and email addresses (by 2027-03-31)

Releases of `soleur-web-platform` built between #5051 (2026-06-08) and #11087 (2026-10-25) carry a build attestation with contributors' names and email addresses. The same layers record the `SENTRY_AUTH_TOKEN` build argument (#7389). Nothing reads them.

- [ ] List every version whose index has an attestation, and check each digest against the pins and restore sets in the repository
- [ ] The owner's typed go, naming the list
- [ ] Delete the versions at GHCR and read the result back
- [ ] Check that zot holds none
- [ ] Update PA-44 (f) in the Article 30 register

Deletion cannot be undone. It does not replace the token rotation in #7389.
```

**Text 1d: comment for #13322**

```markdown
**Ruled by CLO agent, 2026-12-29 (internal draft position, no outside counsel).** Build-attestation data is its own processing activity: Article 30 register, Processing Activity 44.

- **Correction to this issue.** Our two release workflows no longer attest: `provenance: false` since 2026-10-25 in `reusable-release.yml` (#11087), and also set in `build-inngest-config-bundle.yml`. Older web-platform images still do: sampled releases from v0.121.1 to v0.358.17 hold login, id, names and email addresses.
- **Upstream v0.56.0:** both platforms carry the maintainers' data. The arm64 copy, unread until now, is the same.
- **Our `v0.65.0-soleur.1`:** no attestation. Its public signature names the workflow, the commit and the run, not a person.
- **Basis:** legitimate interest. For our own old images, keeping the data is not necessary: delete by 2027-03-31 (#NNN).
- **Public legal texts:** no change.

Still open elsewhere: deleting the v0.56.0 copies is the owner's decision (#14829, item 3). This issue closes with the merge of the register text.
```

## L2 (#13946)

**Ruling.** The edit is allowed now and should ship now. I grant a narrow A-4 exception for removing the token and nothing else. A-4 stops new broker statements, and this one removes a stale label. Memo sections 17 (item 8) and 18 (item 11) already order it for the GDPR Policy and DPD. I extend it to the Privacy Policy, which names the token too.

**Deadline.** It must be live before the trial, not only before Jikigai's workspace. Gate B-0 requires B-11 for the B-2 run, so notice rows come first.

**Version and notice.** No `TC_VERSION` bump, no user notice, no "Last Updated" change and no in-document note (a note would republish the token). No purpose, data or right changes, and you report 0 notice rows.

**Dissent.** House practice is a dated note in the document. I put it in `compliance-posture.md` instead.

**Exact replacements.** Canonical and mirror lines are byte-identical, with 5 occurrences per surface.

| Document | Replace | With |
|---|---|---|
| Privacy Policy 4.19 | ``delivered to you (e.g. `b11-v1` — only the version token, never the prose of the notice)`` | `delivered to you (only the version token, never the prose of the notice)` |
| GDPR Policy 3.21, "What it is" | `` `notice_version` token only such as `b11-v1` — never notice prose`` | `` `notice_version` token only — never notice prose`` |
| GDPR Policy 3.21, "Lawful basis" | ``(`knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `b11-v1`)`` | ``(`knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`)`` |
| DPD 2.3(am), item (2) | `` `notice_version` token only (e.g. `b11-v1`, never notice prose)`` | `` `notice_version` token only (never notice prose)`` |
| DPD 2.3(am), LIA sentence | `` `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, `b11-v1`)`` | `` `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`)`` |

Re-pin the three hashes in `legal-doc-shas.ts` and add to `compliance-posture.md`:

```markdown
<!-- 2026-12-29: #13946 (Ref #11637; takes effect on the merge of the pull request that carries it) — Privacy Policy 4.19, GDPR Policy 3.21 and DPD 2.3(am), canonical and mirror, no longer name a version of the internal notice; they read `b11-v1` before. Narrow Gate A-4 exception (CLO ruling L2, 2026-12-29): removal of the token only, no statement about credential brokering. This discharges the duty in memo section 17 item 8 and section 18 item 11, and extends it to the Privacy Policy. TC_VERSION and "Last Updated" unchanged; LEGAL_DOC_SHAS re-pinned. No new data, purpose, recipient or transfer. -->
```

## L3 (claim ledger I7)

**Ruling.** The status becomes `dark`, and "do not claim" stays `yes`. The ledger's legend requires a dated flag read for `dark`; the row carries mine.

**When it changes again**

1. At the trial and at Jikigai's flag-on, only the evidence changes. Internal use stays `dark`, with the segment named.
2. After B-2 passes, I rule on a separate, narrow `measured` row.
3. The first external workspace ends `dark`.

**Dissent.** None.

```markdown
| I7 | Credential broker for web-egress-entitled hosted sessions | Per-session injector and approval hook on the egress hop, behind a runtime flag; built, off everywhere, never used in production | dark | `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` `knowledge-base/engineering/architecture/decisions/ADR-311-credential-broker-mechanism-measured-before-built.md`; `apps/web-platform/server/egress-chain.ts` `apps/web-platform/server/credential-broker/b1-seam.ts` `.github/workflows/egress-chain-measure.yml`; `gh:issue/11637` `gh:issue/13946`; flag credential-broker read 2026-12-29: Flagsmith default off, dev and prd segments empty, Doppler dev and prd 0; [prod-unmeasured: enabled-state behaviour in production not run]; **[Superseded 2026-12-29 (#13946; takes effect on the merge of the pull request that carries it), as to the status `not-shipped` and "No broker built; mechanism measurement only, recorded in the owning decision record".]** | yes |
```

## L4 (State B: what the CLO still owes, in order)

| # | Owed | Trigger |
|---|---|---|
| 1 | L1 to L3 merged; I read the final diff | This pull request |
| 2 | Marker on memo section 15 items 10 and 14 for the new flag-lookup rule, and a check of notice 1.1. It belongs in the PR that changes the behaviour, not the third one. | The P6-b change |
| 3 | Final read of #14883 (its M7) and the re-check on the live injector version | M1 to M6 met |
| 4 | Re-screen of #14908 and the GraphQL reads; the notice says GraphQL is refused | Before each merges |
| 5 | Re-screen of #14893. Pushes without a card contradict the notice ("writes require explicit Workspace Owner approval") and touch trigger r8. | Before it merges |
| 6 | r3 check of the `lfs-get` failure signal, the daily refusal alert and any new log field | Each change |
| 7 | **Freeze the notice (B-11).** Send one final version, record its blob hash, then write a row per member. The owner states in writing who is Jikigai personnel. Add a PA-43 status marker at the first row. | Items 2 to 6 merged, **before the trial** |
| 8 | Pre-trial check: every B-gate except B-2 and B-8. B-3 is not met today (crash dumps). B-9 counts on green CI rows, then is read in production with B-2. The trial uses only Jikigai test repositories without third-party data. The three measurements and the v0.56.0 question are answered. Added by the review (2026-12-29): the store check answers for a workspace that is not listed without reading its members, and the corrected public texts are live; both bind before the mirror first reads 1 in production. | Before the owner's go for the trial |
| 9 | Read the B-2 result, then **B-8**: PA-2, PA-8, PA-37 and PA-38 amended, conditioned on flag-on, covering memo sections 17 and 18 and the GraphQL reads | B-2 passes; merged before Jikigai's flag-on |
| 10 | With B-8: the `t3_rescreen` pointer and markers in the 2026-10-05 memo, the marker on DPA Schedule 4 item 18(v), and I7's evidence | Same PR as 9 |
| 11 | Re-check after any change of injector, hook or policy (r7) | Standing |

**#11627**

- **Superseded by #11637:**
  - the flag name `egress-credential-broker` (now `credential-broker`) and its runbook, which does not exist
  - the DPIA addendum (now the 2026-11-18 memo)
  - the register list (B-8 governs; PA-17 is not on it)
  - binding a vend to an approved action (built)
- **Customers only:** toggle copy (C-4), the three public documents (C-5), the DPA template (C-6) and the paging alert for external workspaces.
- **Not legal gates for State B:** the #9601 preconditions (#10195 and #10194, still open). The CTO decides whether they bind as engineering conditions.
- **Overdue but not blocking State B:** the PA-38 screening and its legitimate-interest assessment (C-9). I found no such assessment in the folder.

**Dissent.** Item 7 could wait for Jikigai's flag-on, because the trial's members are operators. I reject that: the memo exempts only B-2 and B-8.

**Not verified:** zot's contents, the 0-row counts (your reading), and web-platform releases outside the 16 sampled.

## Markers for PR #14924 (table L4, row 2)

A second report of the CLO agent, 2026-12-29, added by the planning agent. Internal draft position; no outside counsel. The texts are pasted as they stand.

**Memo** `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`. No frontmatter key and no new section.

M1. Section 15 item 10, directly above the item's first marker (the one that begins "Superseded 2026-12-26, as to "The chain does not spawn unless"):

```markdown
    > **Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "If the read fails or falls back while the mirror reads 1, the session is refused at stage `flag-unreadable`":** the session is refused at that stage unless the B-1 store answers that its workspace is not listed. The dispatcher calls the B-1/B-11 admission function once, with the workspace id, the requesting user's id and the session's repository, whether or not web access is on. Only the store's own answer `workspace-not-listed` gives the session today's installation token. Every other answer refuses: any other failed condition, an admitting answer, or a store that is absent, unreadable, throws or does not answer within 3 seconds. A session whose workspace id is malformed is refused without that call. The call can never admit a session to the broker, so gate A-2 holds. While the mirror reads 0, nothing changes. "A refused session gets no GitHub token in its sandbox" stands. See the marker under item 14.
    >
```

M2. Section 15 item 14, after its first paragraph (which ends "#13946 tracks the check that the per-workspace flip sets the mirror.") and before "The dispatcher-side GitHub tools", with a blank line before and after:

```markdown
   > **Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "The exception is closed only while the mirror reads 1 whenever any production workspace has the flag on, because a failed or fallen-back read then refuses at stage `flag-unreadable`" and "While the mirror reads 1, every session that runs the repository lifecycle and is cold-dispatched while reads fail or fall back is refused at stage `flag-unreadable`, in every production workspace. That includes workspaces whose flag is off and workspaces outside gate B-1's per-org list":** while the mirror reads 1, such a session is refused unless the B-1 store answers `workspace-not-listed` (item 10). A session of a workspace that is not on the list then keeps today's installation token. So, for a workspace whose flag is on, the exception is closed only while the mirror reads 1 and the workspace is on the list. The order is therefore: list the workspace first, then turn its flag on; turn the flag off first, then take the workspace off the list. In the wrong order, a failed read could give a session of a workspace whose flag is on today's unscoped token. Accepted residual: if Flagsmith and the database fail together, sessions of workspaces that are not enrolled are still refused. While the mirror reads 1, the Sentry event `flag-unreadable` (item 4) is sent only when a session was refused by this rule, and at server start as before. No tag, field or log line is added.
```

M3. Section 16, after item 3, for its limb (v), with a blank line before and after:

```markdown
   > **Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "zero DB reads occur when the broker flag or web access is off (Gate A-1)":** there is one case in which the store is read whether or not web access is on, and whatever the workspace's own flag is: the flag read fails or falls back while the mirror reads 1 (section 15 item 10). When the flag reads off, or reads on with web access off, the store is still not read. Gate A-1 stands: that read creates no session CA, router, iron-proxy process or hook session.
```

**Register** `knowledge-base/legal/article-30-register.md`, PA-43.

M4. Row (b) Purposes, end of the cell:

```markdown
 **[Added 2026-12-29 (#11637; takes effect on the merge of PR #14924): while the mirror `FLAG_CREDENTIAL_BROKER` reads 1 and the flag cannot be read, the Gate B-1 check has a second use. It tells whether a session's workspace is on the list, so that a session of a workspace that is not listed keeps its usual GitHub access. It cannot admit a session to the broker.]**
```

M5. Row (c) Categories of data subjects, end of the cell:

```markdown
 **[Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "Zero external customer users or non-Jikigai workspaces are in scope": in the case added in (b), the check also receives the workspace id, the requesting user's id and the repository of a session in any workspace, customers included. It compares them with the stores and writes nothing. The stores still hold Jikigai personnel only.]**
```

M6. Row (g) TOMs, item (5), right after "(Gate A-1).":

```markdown
 **[Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "zero DB reads occur when flag or web access is off (Gate A-1)": the store is also read, whether or not web access is on, when the flag read fails or falls back while the mirror reads 1. When the flag reads off, or reads on with web access off, it is still not read.]**
```

**LIA** `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`.

M7. Section 2, under the bullet "Zero DB reads occur when…", with a blank line before it:

```markdown
  > **Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "Zero DB reads occur when `credential-broker` flag or workspace web access is off (Gate A-1)" and, in section 3 (v), "0 DB reads while flag or web access is off":** the store is also read, whether or not web access is on, when the flag read fails or falls back while the mirror reads 1. The check then receives the workspace id, the requesting user's id and the repository of a session in any workspace, customers included. It writes nothing, and its only effect for a workspace that is not listed is that the session keeps its usual GitHub access. **Outcome unchanged.** No trigger in section 7 fires: no such workspace or user is proposed for admission. Ruled by CLO agent, 2026-12-29.
```

**No marker needed:** memo section 15 item 4 (both event bullets), section 18 items 5 and 9, gates A-1 and A-2; notice section 1.2; PA-43 (d) and (e); the public documents.

**Notice section 1.1:** stays true as written; `b11-v3` stays the current version. It covers enrolled workspaces only, and for a listed workspace the store never answers `workspace-not-listed`.

**Conditions**

- The store's `condition` is not logged on a `flag-unreadable` refusal; that line keeps `session` and `stage` only (r3).
- The enrolment order must be in the enrolment runbook before the first flag-on.

**Ruling.** Ruled by CLO agent, 2026-12-29: PR #14924 carries the three memo markers, the three PA-43 texts and the one LIA marker above, with no frontmatter key, no new section and no new notice version - the change narrows a refusal, admits no one to the broker, stores nothing new and adds no recipient, but the store is now also read with web access off and for customers' sessions, so the "zero DB reads" and "zero external users" sentences must not stand unmarked. Dissent: the LIA says it does not assess any non-Jikigai data subject, so a stricter reader would want a separate assessment of the customer lookup, or a call that sends only the workspace id, before the mirror is set to 1.

## Final read and re-screens, 2026-12-29 (table L4, rows 1 and 4)

> **Superseded 2026-12-29, as to row 1 (approval of the legal files at 855e10d42f):** withdrawn by the CLO agent the same day, because the check reads every member of a workspace. The corrected files are approved at 0a7647fbbe, see "Rulings on the review" below. The texts M1, M2, M5 and M7 above are the record of what was ruled first; the files carry the corrected wording.

A third report of the CLO agent, shortened. Internal draft position; no outside counsel. The two owed texts are pasted as they stand.

- **Row 1, PR #14924:** Ruled by CLO agent, 2026-12-29: the legal files are approved at head 855e10d42f - they match the rulings and the code. Dissent: the separate customer-lookup assessment noted with M1 to M7 stays unwritten.
- **Row 4, PR #14908 (head a74b22ba20):** Ruled by CLO agent, 2026-12-29: it may merge as it stands; both texts below follow by row 7, before the first notice row and the trial - it adds no recipient, credential or log field. Dissent: a strict reader of "No request body … is persisted outside the closed set" would want the memo text in #14908.
- **Row 4, PR #14903 (head 88c66da601):** Ruled by CLO agent, 2026-12-29: it may merge without a marker - it measures and enables nothing. Its App-token run (#13946) must pass before any flag-on, dev included; add it to row 8. Dissent: none.
- **PR #14894:** allows GraphQL reads, so the notice's "Refuse … including GraphQL" and memo section 18 item 1 become false. It needs a re-screen before it merges, and carries its own markers and notice version.

Owed by row 7, memo section 17, after item 1, blank line before and after:

```markdown
   > **Clarified 2026-12-29 (#14892; takes effect on the merge of PR #14908, and describes production only from the first flag-on), as to "One copy is stored":** this means the approval record. To open a pull request, the agent is told to write the description to a file first. That file is not part of the approval record, and the 30-day removal does not reach it.
```

Owed by row 7, the final notice (a new version, never an edit of `b11-v3`), section 1.2 item 2, end of the "REST write" bullet:

```markdown
To open a pull request, your agent first writes the description to a file. That file is not part of this record, and the 30-day removal below does not reach it.
```

Not verified by the CLO agent: the live flag values, CI on the three heads, the run logs behind #14903, and where the description file is stored and for how long.

## Rulings on the review of PR #14924, 2026-12-29

Read by the CLO agent at 7d5a38a514 and 0a7647fbbe; internal draft position, no outside counsel. The seat reports it names (LEGAL-1 to LEGAL-7, UI-1) are summarised in the ledger of `session-state.md`.

M1, M5 and M7 are not merged yet, so their wording is replaced in place, with no marker on a marker.

### 1. LEGAL-1: the check reads the ids of every member

Ruled by CLO agent, 2026-12-29: correct M1, M5 and M7, add an assessment of the lookup to the LIA now (section 10), and require before the mirror first reads 1 in production that the check answers for a workspace that is not on the list without reading its members - the records must name all persons whose ids are processed, and the answer needs only the workspace id (Art. 5(1)(c) and 25(1) GDPR). Dissent: nothing is stored, returned or logged and the ids are already in the same database, so a stricter condition than the corrected text could be called excessive.

**Does this change my answer on a separate assessment? Yes.** I had left it as a dissent. The LIA says that its outcome "does not cover any external customer or non-Jikigai user", so "Outcome unchanged" cannot carry the members of customer workspaces. Section 10 below is that assessment. A separate document is not needed. No full DPIA follows: nobody is admitted to the broker.

The CTO chooses the mechanism (for example a migration that returns `workspace-not-listed` before the members are read). If he finds that it cannot be done, section 10 comes back to me before the mirror is 1.

**1a. File:** `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, section 15 item 10, first marker (M1). Old text:

```text
The dispatcher calls the B-1/B-11 admission function once, with the workspace id, the requesting user's id and the session's repository, whether or not web access is on.
```

New text:

```text
The dispatcher calls the B-1/B-11 admission function once, with the workspace id, the requesting user's id and the session's repository, whether or not web access is on. As built (migration 203), the function also reads the user ids of all members of that workspace, on the list or not, and compares them with the personnel list and the notice records. This happens inside the database, and only the fixed answer leaves it. Before the mirror first reads 1 in production, the function must answer for a workspace that is not on the list without reading its members (section 10 of the PA-43 legitimate-interest assessment).
```

**1b. File:** `knowledge-base/legal/article-30-register.md`, PA-43 row (c) Categories of data subjects (M5). Old text:

```text
the check also receives the workspace id, the requesting user's id and the repository of a session in any workspace, customers included. It compares them with the stores and writes nothing. The stores still hold Jikigai personnel only.]**
```

New text:

```text
the check also receives the workspace id, the requesting user's id and the repository of a session in any workspace, customers included, and reads the user ids of all members of that workspace. It compares them with the stores inside the database, returns only a fixed answer and writes nothing. The stores still hold Jikigai personnel only. Before the mirror first reads 1 in production, the check must answer for a workspace that is not on the list without reading its members (LIA section 10).]**
```

**1c. File:** `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`, marker in section 2 (M7). Old text:

```text
The check then receives the workspace id, the requesting user's id and the repository of a session in any workspace, customers included. It writes nothing, and its only effect for a workspace that is not listed is that the session keeps its usual GitHub access. **Outcome unchanged.** No trigger in section 7 fires: no such workspace or user is proposed for admission.
```

New text:

```text
The check then receives the workspace id, the requesting user's id and the repository of a session in any workspace, customers included, and reads the user ids of all members of that workspace. It writes nothing, and its only effect for a workspace that is not listed is that the session keeps its usual GitHub access. **Outcome for Jikigai personnel unchanged;** the persons in other workspaces are assessed in section 10. No trigger in section 7 fires: no such workspace or user is proposed for admission.
```

**1d. File:** the same LIA, new section at the end of the file, after section 9 (with `---` between, as between sections 8 and 9):

```markdown
### 10. The lookup for workspaces that are not listed, 2026-12-29 (#11637, PR #14924)

Takes effect on the merge of PR #14924 and describes production only from the moment the mirror `FLAG_CREDENTIAL_BROKER` first reads 1. Sections 1 to 3 assess Jikigai personnel only. This section assesses the persons in other workspaces, customers included, whose ids the check reads when the flag read fails or falls back while the mirror reads 1 (marker in section 2).

- **Data and persons.** The workspace id, the requesting user's id and the repository of the session, and, as built (migration 203), the user ids of all members of that workspace. All of it is read inside the database that already holds the accounts and memberships. Only one of a fixed set of answers leaves it. Nothing is stored, and the answer is not logged.
- **Purpose.** Keep the usual GitHub access of a session whose workspace is not in the internal test, without giving a session of an enrolled workspace a token that is not limited to its repository.
- **Necessity.** Without the lookup, every failed flag read would take GitHub access from every customer's repository session. The workspace id is enough for the answer. Reading the member ids is a side effect of a function written for admission and is **not necessary** here.
- **Balance.** The effect is in the user's favour, no person is assessed, and no new recipient, processor or transfer is added. Accepted residual: if the lookup fails too, the session gets no GitHub credential.
- **Outcome (draft, provisional, CLO agent v1 position):** Art. 6(1)(f) is met on two conditions, both due before the mirror first reads 1 in production: (1) the check answers for a workspace that is not on the list without reading its members; (2) the corrected public texts on these tables are live (Privacy Policy 4.19, GDPR Policy 3.21, DPD 2.3(am)). Art. 21 objections go to <legal@jikigai.com>.

This section admits no one to the broker and is not the State C assessment. Ruled by CLO agent, 2026-12-29.
```

### 2. UI-1 and LEGAL-5: "never apply to customer workspaces or non-Jikigai users"

Ruled by CLO agent, 2026-12-29: no change in PR #14924; the three documents and mirrors must be corrected and live before the mirror `FLAG_CREDENTIAL_BROKER` first reads 1 in production, the trial included, and the change goes into the third pull request - the sentence describes whose records the tables hold and is true while the mirror is 0, but at mirror 1 the check over them can decide whether a customer's session keeps GitHub access, so a customer would then be misled. Dissent: changing it now would remove the risk that the condition is forgotten.

**Reason for "No marker needed" of 2026-12-29:** nothing in the sentence is untrue today. That reason ends at mirror 1; the entry should have said so. **Why not now:** a promise to customers should not be narrowed silently. The correction must say what the check does, and that is not happening yet. It also needs a dated note, which the token removal (L2) did not.

**Text for the third pull request**, in `docs/legal/privacy-policy.md` 4.19, `docs/legal/gdpr-policy.md` 3.21, `docs/legal/data-protection-disclosure.md` 2.3(am) and the three mirrors under `plugins/soleur/docs/pages/legal/` (once in each of the six files). Old text:

```text
apply strictly to Jikigai personnel in Jikigai-owned internal-test workspaces, and never apply to customer workspaces or non-Jikigai users.
```

New text:

```text
and hold records only about Jikigai personnel and Jikigai-owned internal-test workspaces, never about customer workspaces or non-Jikigai users. One check can concern any workspace: if, while the internal test runs, our server cannot read whether the feature is on for a session's workspace, it looks up by workspace identifier whether that workspace is on the internal-test list. If it is not, the session keeps its usual GitHub access. If the lookup fails too, the session gets no GitHub credential from us. The check stores nothing.
```

This text is true only once condition (1) of LIA section 10 is live, so that migration is deployed first. It is a second narrow Gate A-4 exception, with a new "Last Updated" date and a dated note in each document. I expect no `TC_VERSION` bump. The other sentences that say "apply strictly to Jikigai personnel" (retention and access rights) speak of rows and may stay.

**Where the condition stands:** in the flag-on list on #13946, in table L4 step 8 (pre-trial check), and, in PR #14924, as a new last bullet of "Before the flag is ever turned on" in `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`:

```markdown
- the check of the internal-test list answers for a workspace that is not on it without reading that workspace's members, and the corrected
  public texts on the internal-test tables are live (CLO rulings of 2026-12-29 on PR #14924; LIA of PA-43, section 10).
```

Because it follows the current last bullet, change that bullet's final full stop to a semicolon.

### 3. LEGAL-2: two texts still owe the removal of `b11-v1`

Ruled by CLO agent, 2026-12-29: one dated marker in each place, and one correction in the comment I dictated - a duty that is met must not read as open, and an HTML comment is not visible to a reader. Dissent: none.

**3a. File:** `knowledge-base/legal/compliance-posture.md`, PA-43 row (line 289), end of the cell. Old text:

```text
The duty above to drop the token from the GDPR Policy and the DPD stands.**]** |
```

New text:

```text
The duty above to drop the token from the GDPR Policy and the DPD stands.**]** **[Superseded 2026-12-29 (#13946; takes effect on the merge of PR #14924), as to "GDPR Policy and DPD (canonical and mirror) still name `b11-v1` and must drop the token" and "The duty above to drop the token from the GDPR Policy and the DPD stands": these two documents and the Privacy Policy, canonical and mirror, no longer name a version of the notice. The duty is met.]** |
```

**3b. File:** `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, section 17 item 8, after the existing marker of 2026-12-27, with a blank line before and after:

```markdown
   > **Superseded 2026-12-29 (#13946; takes effect on the merge of PR #14924), as to "GDPR Policy and DPD still name `b11-v1`; both must drop the token before the first notice row is written" and, in the marker above, "The duty on the GDPR Policy and the DPD stands":** these two documents and the Privacy Policy, canonical and mirror, no longer name a version of the notice. The duty is met.
```

**3c. File:** `knowledge-base/legal/compliance-posture.md`, the 2026-12-29 comment at the top. Memo section 18 item 11 holds no such duty; my text named the wrong place. Old text:

```text
This discharges the duty in memo section 17 item 8 and section 18 item 11, and extends it to the Privacy Policy.
```

New text:

```text
This discharges the duty in memo section 17 item 8 and its marker, and extends it to the Privacy Policy.
```

### 4. LEGAL-3: zot retention in PA-44 (f)

Ruled by CLO agent, 2026-12-29: state the whole rule - the signature tags hold data that row (c) lists, so their retention belongs in (f). Dissent: none.

**File:** `knowledge-base/legal/article-30-register.md`, PA-44 row (f). Old text:

```text
**zot:** configured to keep the five newest version tags per repository; its contents were not read for this entry.
```

New text:

```text
**zot:** configured to keep, per repository, the tag `latest`, the five newest version tags, the five newest commit tags and the 50 newest `sha256-` tags, which hold signatures; the rule does not delete signatures attached to an image as referrers. Its contents were not read for this entry.
```

### 5. LEGAL-4: "zero external customers" in the LIA

Ruled by CLO agent, 2026-12-29: M7 does not cover it; add one marker and complete the frontmatter - M7 names only the "0 DB reads" sentences, and section 10 now assesses persons whom both places exclude. Dissent: both sentences are true of the stores, which are the LIA's subject.

**5a. File:** `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`, section 3 (ii), directly under the bullet that begins "**Data subjects:** Strictly Jikigai personnel", with a blank line before and after:

```markdown
  > **Superseded 2026-12-29 (#11637; takes effect on the merge of PR #14924), as to "zero external customers":** this is true of the stores. The check described in the marker in section 2 also reads ids of persons in other workspaces, customers included; section 10 assesses it.
```

**5b. File:** the same, frontmatter. Old text:

```text
data_subjects: "Jikigai personnel authorised for State-B internal testing of the credential broker (zero customer users)"
```

New text:

```text
data_subjects: "Jikigai personnel authorised for State-B internal testing of the credential broker (zero customer users in the stores); for the lookup assessed in section 10, also persons in other workspaces, customers included"
```

### 6. LEGAL-6 and LEGAL-7: dates in the ledger and the posture table

Ruled by CLO agent, 2026-12-29: make I7 a named exception to the ledger's date and commit pin, and set the register's date to 2026-12-29 - the other rows were not re-read, so the ledger must not be re-pinned as a whole. Dissent: a full re-pin would be cleaner, but nobody has re-measured the other rows.

**6a. File:** `knowledge-base/legal/public-security-claim-ledger.md`, intro. Old text:

```text
(pinned 2026-11-03); every evidence token
```

New text:

```text
(pinned 2026-11-03), except row I7, which was rewritten on 2026-12-29 and whose repository paths were resolved at origin/main commit 31f3b304600ec3bf42c59f5b04fff0558075f162; every evidence token
```

**6b. File:** the same, intro of Part 1B. Old text:

```text
Flag-state reads were taken on 2026-11-03 by the read-only flag list;
```

New text:

```text
Flag-state reads were taken on 2026-11-03 by the read-only flag list, unless a row gives another date;
```

**6c. File:** `knowledge-base/legal/compliance-posture.md`, document table. Old text:

```text
| Article 30 Register (RoPA) | `knowledge-base/legal/article-30-register.md` | 0.1.0-draft | 2026-12-25 |
```

New text:

```text
| Article 30 Register (RoPA) | `knowledge-base/legal/article-30-register.md` | 0.1.0-draft | 2026-12-29 |
```

The rows of the three public documents stay at 2026-12-25: that is the date the documents themselves carry, at `origin/main` too.

### 7. Collisions with `origin/main`

- **#14870:** no collision in substance. It changes PA-8 texts and the Better Stack paragraphs, not PA-43, PA-44, the two Vendor Mapping cells or the sentences of L2. A trial merge combines the register, the three documents and the mirrors without a conflict, and my five register insertions survive.
- **Conflicts in that trial merge:** `legal-doc-shas.ts` (recompute the three hashes from the merged canonical files; take neither side), `ADR-325` (keep both new sections and all markers) and `model.likec4.json` (generated; not a legal file).
- **After the rebase:** check that no `b11-v` token is left in the six public files, and run the three legal checks again.
- **#14908 and #14903** are merged. The two texts owed for #14908 stay in the third pull request, before the first notice row and the trial.

### Not verified

- The SQL was read, not run. Flag values, zot and GHCR contents were not read.
- That a migration can answer before the members are read without losing the single snapshot that migration 203 was written for. That is the CTO's question.

### 8. Final read at head 0a7647fbbe, and the order in the marker on item 14

#### 8.1 Approval of the legal files

Ruled by CLO agent, 2026-12-29: the legal files of PR #14924 are approved at head 0a7647fbbe, on the one condition that the replacement in 8.2 is made - every text of points 1 and 3 to 6 and the runbook bullet stand as ruled, the three hashes match the rebased documents, no `b11-v` token is left in the six public files, and the SHA, mirror-drift and scope-block checks exit 0. Dissent: none. No new read is needed after 8.2 if that text is pasted unchanged and no other legal sentence changes.

The two conditions of LIA section 10 (check without reading members; corrected public texts live) stay open. They bind before the mirror first reads 1 in production, not this merge. L4 step 8 and the runbook bullet state them correctly.

#### 8.2 The switch-on and switch-off order

Ruled by CLO agent, 2026-12-29: replace the order in the marker with a pointer to ADR-325 - the old order alone no longer protects a flag-on workspace, because a running container keeps its old mirror and an open session keeps its token, and a second copy of the steps would drift. Dissent: a legal record that points to an engineering record changes meaning when that record is amended; the last sentence of the new text therefore keeps the legal point in the memo itself.

**File:** `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, section 15 item 14, marker of 2026-12-29. Old text:

```text
The order is therefore: list the workspace first, then turn its flag on; turn the flag off first, then take the workspace off the list. In the wrong order, a failed read could give a session of a workspace whose flag is on today's unscoped token.
```

New text:

```text
The mirror counts as each running web process reads it, and a session keeps the posture of its cold dispatch. The protection therefore depends on the order in which the list, the mirror, the flag and the release of both web hosts change. The binding order is in ADR-325, "Amendment — 2026-12-29", under "Switch-on order." and "Switch-off order.", as later amended there. The broker counts as on for a workspace only when the switch-on order is complete. Before that, or in the wrong order, a session of a workspace whose flag is on could get or keep today's unscoped token.
```

**Other legal texts:** none repeats the old order. I searched `knowledge-base/legal`, the three public documents and their mirrors. `clo-rulings-2026-12-29.md` still holds the old wording inside M2; it is the record of what was ruled then, so leave that block as it is. This point replaces it.

**My earlier condition** that the enrolment order must be in the enrolment runbook before the first flag-on now means the full order of ADR-325. The bullet "the switch-on order of ADR-325 … is written here as steps with commands" in `iron-proxy-rebuild.md` carries it.

**Taking a workspace off the list at every switch-off** needs no change to PA-43 or the LIA: it starts the two-year period of the notice records, as both texts say, and listing the workspace again clears it for current members (migration 202).

Not verified: no test or SQL was run, and no flag, Doppler or host state was read.
