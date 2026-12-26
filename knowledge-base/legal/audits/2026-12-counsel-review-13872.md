---
title: "Counsel review audit — PR #14747 (Closes #13872): the credential broker's approval card shows the request body; DPIA memo section 17, internal notice b11-v2"
type: counsel-review
date: 2026-12-26
issue: 13872
pr: 14747
related: [11637, 13618, 13946, 13948]
status: SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)
signed_off_at: 2026-12-26
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "c096e6ed01354c67aae2436eb9c83b1002f05df8"
merge_base: "604bce31e2d713365250de60d3b3b9bcd1e7420a"
recheck_2026_12_26: "Re-checked after a merge of main, at commit 32b4866442ae74aa1e04b59d80ed614e2fd9fcfc. Conclusions unchanged; both CI runs still pending; new accepted-head rule. See the section 'Re-check, 2026-12-26'."
disposition: "DISCHARGED for the merge of PR #14747 (void if unmerged), provided the merge conditions under 'Pending before merge' are met. It does not cover flag-on: #13946 stays open."
brand_survival_threshold: single-user incident
re_evaluation_triggers: "1. a later commit in PR #14747 changes the legal texts, the stored fields, who receives the body, or the two removal paths (the N1 correction is already covered), OR 2. the live-database test fails, OR 3. the body text reaches a model, an agent, analytics or a support tool, OR 4. a third REST endpoint is allowed, OR 5. the broker flag is to be turned on, OR 6. external counsel: the first arms-length user in a shared workspace, a data subject outside the EEA, or a customer in a regulated industry"
---

# Counsel review audit — PR #14747 (#13872)

Internal CLO-agent attestation. It is draft material, not legal advice, and no outside counsel has reviewed it.

**Scope.** The approval record of a GitHub REST write (create a pull request, or comment on an issue or pull request) now keeps the exact text of the request body, and the approval card shows it. The review read the legal diff and the code it describes at the reviewed head, against rulings L1 to L15 (`knowledge-base/project/specs/archive/20261226-185219-feat-one-shot-13872-vend-card-write-body/decision-challenges.md`). No test was run and GitHub was not queried.

## Artifact 1 — DPIA memo, section 17 and its markers

**File:** `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`

| Statement | Checked against | Result |
|---|---|---|
| The row holds the exact text, tied to `body_sha256`; pushes and GraphQL store none | `VEND_SCHEMA`, `isVendRestWrite` in `canonical.ts` | True |
| At most 65,536 bytes of the whole JSON body | `VEND_REST_BODY_CAP_BYTES`; checked in `classifyRequest` and in the schema | True |
| Shown to an Owner or the verified requester only | `canSeeAction` in `reemitLiveApprovals`; first frame to the session's own user; the approval page reads under the Owner-only policy `approval_request_owner_select` | True |
| Nothing returns the text to the hook | `projectLiveApproval` copies ids, status, hash and count | True |
| A refused body leaves only a closed-set subreason | `body-over-card-cap` and `body-not-showable` in `classifyRequest` and the interceptor, before any approval read | True |
| Not in logs, Sentry, email, push, inbox or the agent's reply | the cases of `vend-body-no-leak.test.ts`, read, not run | The cases cover each sink named |

The markers stand at section 2, Q-1, B-5, R1, R4, section 12 (two) and section 15 item 2, as the frontmatter key says. Each is conditioned on the merge and leaves the older text as written.

**Verdict:** approved. See N1.

## Artifact 2 — Internal notice `b11-v2`

**File:** `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`

- **Version.** The frontmatter `notice_version` and `B11_NOTICE_VERSION` both read `b11-v2`. `b11-notice-version.test.ts` compares the two, and `b1-seam.ts` passes the constant to the admission check.
- **Section 1.2.** The tool name, `decided_by`, `revoked_by` and `shown_action_sha256` match `CREDENTIAL_VEND_TOOL` and migrations 180 and 198. The memory bullet names the reads for the hook's list and for the inbox entry, as L14 was amended. It makes no claim about the app's core-dump settings.
- **Covenant.** Section 1.3 has no diff.

**Verdict:** approved. The notice remains a draft pending external counsel, as it says.

## Artifact 3 — LIA note, register and posture rows

- **LIA section 8.** It is the re-run that section 7 asks for. The three PA-43 stores gain no column, purpose, reader or retention change, so the balance stands.
- **Article 30 register.** Four markers, for the version token only: PA-43 scope note, (b) and (g)(4), and Maintenance 20(b). PA-43 (c), PA-2, PA-8, PA-37 and PA-38 are untouched.
- **Compliance posture.** Two rows updated. They name the pointers owed in the GDPR Policy and the Data Protection Disclosure, and the public wording owed later.

**Verdict:** approved.

## Artifact 4 — Public legal documents

`git diff --name-only origin/main...HEAD` prints nothing for `docs/legal` or for `plugins/soleur/docs/pages/legal`. The GDPR Policy and the Data Protection Disclosure still point to `b11-v1`. That is accepted until the first notice row is written (L11).

**Verdict:** no change needed for this merge.

## Legal assessment

- **Lawful basis.** Requester: Art. 6(1)(b), or Art. 6(1)(f) for Jikigai personnel. People named in the text: Art. 6(1)(f). The balance is in section 17 item 3, and holds for state B only.
- **Retention.** `sweep_approvals` clears `canonical_action`, which holds the body, once 30 days have passed since the terminal state.
- **Erasure.** `anonymise_approval_request` clears it when the requester's account is deleted, and a failure of that call stops the deletion. Copies in database logs and backups last until their own retention passes; the texts say so.
- **Evidence for both removals.** The AC-A18 case in `approval-request-vend-surfaces.integration.test.ts` creates two rows with a body of exactly 65,536 bytes, checks that the sweep keeps one before 30 days and clears it after, and that erasure clears the other. **Its CI run on the reviewed head is pending, not passed.**
- **Access requests.** The table stays out of the self-serve export. The manual route now includes the body.
- **Full DPIA.** Not needed for state B (L8).

## Rulings

| Ruling | Result |
|---|---|
| L1 storage, kind `rest` only | Met: sha256 equality in the schema, same keyed hash, third-party balance in section 17 |
| L2 hook to dispatcher | Met: marker at section 15 item 2; nothing returns the text |
| L3 browser | Met: same audience check, plain text, hidden characters shown as codes, whole text in a scroll box with its size outside (T5 replaced the fold) |
| L4 retention and erasure | Met in code and text; database run pending |
| L5 minimisation | Met: 64 KiB; `encodeFrame` checks the frame size before it is written (T19); one stored copy |
| L6 legal texts | Met, as amended by L11 and L12; this file is the attestation |
| L7 section number | Met: section 17 is free at the merge base; the frontmatter key carries the issue number |
| L8 no full DPIA | Met: triggers in section 17 item 7 |
| L9 no operator item | Met: none raised |
| L10 conformance verdicts | Met: the frozen file has no diff; row 7b keeps a null subreason, now on an address that is no REST write |
| L11 where `b11-v1` stays | Met here; the public pointers are open |
| L12 notice count | Moved to flag-on; open |
| L13 audience sentence | Met: `bodyBlock.intro` speaks of anyone who can open the repository, never "only" |
| L14 notice section 1.2 | Met, with the later amendment |
| L15 LIA re-run, DPIA wording | Met |

## Pending before merge

1. A green CI run of the live-database test on an accepted head.
2. A green `egress-chain-measure.yml` run on an accepted head (section 17 item 9).
3. The broker flag is off in dev and prd, with zero overrides (section 17 item 9). **Met by the lead's read of 2026-12-26, not the CLO agent's:** `FLAG_CREDENTIAL_BROKER` is `0` in Doppler dev and prd, and Flagsmith `credential-broker` is false by default with zero overrides.

**Accepted head (CLO ruling, 2026-12-26).** This also says how to read "on the reviewed head" in section 17 item 9. An accepted head is `c096e6ed01354c67aae2436eb9c83b1002f05df8`, or a later head of PR #14747 for which both limbs hold:

- `git diff --name-only c096e6ed01354c67aae2436eb9c83b1002f05df8..<head>` lists nothing outside `knowledge-base/`; and
- inside `knowledge-base/legal/` and `knowledge-base/engineering/architecture/decisions/`, the only changes are this file and the N1 correction.

Reason: such a head runs the same code, tests, migrations and workflows, so the runs prove the same thing. The second limb is needed because the texts attested here are themselves under `knowledge-base/`. A skipped or cancelled run is not green. A merge of `main` that brings in other files fails the first limb: both runs are then needed on the new head, and this attestation needs a re-check.

> **Superseded 2026-12-26 (PR #14747, after a merge of `main`), as to the accepted-head rule:** the rule in "Re-check, 2026-12-26" at the end of this file applies. A skipped or cancelled run is still not green.

## Open before the flag is turned on (#13946)

The lead reports that the L10 to L12 items are on #13946 (comment 8097074492). The CLO agent did not read the issue.

- Drop the `b11-v1` pointers in the GDPR Policy and the Data Protection Disclosure, canonical and mirror, before the first notice row (L11).
- Count `credential_broker_b11_notices`, and record `b11-v2` for every member. A member with only `b11-v1` is refused (L12).
- Settle the denied text that promises an hour (P11): the same content can be asked again with other white space (T29).
- Turn the flag on only when every web host runs this release, and off before a rollback past it (T20).
- The other engineering items: the agent prompt (T15), battery rows (T16), inbox cost (T22) and the split refusal token (T31).

State C, any workspace Jikigai does not own, stays closed until its own gates are met.

## Notes, not blocking

- **N1 — DPIA memo, section 17, first line.** It cited "rulings L1 to L13", but L14 and L15 also shaped these texts. Applied by the lead as "rulings L1 to L15" and checked by the CLO agent on 2026-12-26 in the working tree, before its commit. It is the only change to that memo since the reviewed head.

## Sign-off

| Reviewer | Date | Channel | Sign-off | Comment |
|---|---|---|---|---|
| CLO agent (Soleur-as-tenant-zero v1; not outside counsel) | 2026-12-26 | ship counsel-review gate, PR #14747 | Yes | DISCHARGED for the merge of PR #14747, subject to the two CI runs still pending |

## Re-check, 2026-12-26: after the merge of `main`

Ruled by the CLO agent. Baseline: `32b4866442ae74aa1e04b59d80ed614e2fd9fcfc`, the local merge of `ef6ea486ab9fbd75de9f257c9fd3d9c811fecab3` into `c4eb8e4ef7274df83465c99ac9f15bf4c115b1a3`, not pushed at the time of this entry.

**Result: no conclusion above changes. DISCHARGED stands, on the conditions below.**

Checked with git by the CLO agent:

- The merge brought in two commits, `9530d3ac01` (#14727) and `ef6ea486ab` (#14744). No file was changed on both sides, and this PR's diff against `main` is the same before and after the merge.
- The 56 files this PR changes outside `knowledge-base/` are identical at the reviewed head and at the baseline. All are under `apps/web-platform/`.
- The two commits change nothing in `knowledge-base/legal/`, the public legal documents, the decision records or the migrations. The one new file in `server/`, `executor-remote-query-contract.ts`, is imported by nothing in `server/`, `app/`, `lib/` or `components/`.
- Since the reviewed head, the DPIA memo and ADR-309 also had the path of the rulings file changed to its archive folder (`c4eb8e4ef7`). N1 above calls the "L1 to L15" edit the only change to that memo; that is no longer exact. The path change is accepted.

**N2 — a counsel draft on `main` describes the older record.** The D7-02 draft (`knowledge-base/project/specs/archive/20261226-131352-feat-d7-9773-per-tenant-executor-wbs/evidence/d7-02-counsel-brief-and-dpia-draft.md`) lists the fields of an approval row in flow F6 and in its draft TOM 18(vi) item 3. For a REST write it names the path, the query and a hash, not the body text, and it does not cite section 17 of the DPIA memo. Once PR #14747 merges, both places, and the brief's Q-1, must be brought in line with section 17 before the draft goes to outside counsel or its text is published. This does not block the merge: the draft is marked as pending outside review, and it describes a broker that is off.

### Accepted head, from this entry on

This replaces the earlier rule and says how to read "on the reviewed head" in section 17 item 9 of the DPIA memo. The head that merges, `H`, needs all of these:

1. **Same reviewed content.** This prints nothing:
   `git diff --name-only 32b4866442ae74aa1e04b59d80ed614e2fd9fcfc H -- apps/web-platform .github/workflows/egress-chain-measure.yml .github/workflows/rls-authz-fuzz.yml docs/legal plugins/soleur/docs/pages/legal knowledge-base/legal 'knowledge-base/engineering/architecture/decisions/ADR-309-*' 'knowledge-base/engineering/architecture/decisions/ADR-325-*' ':!knowledge-base/legal/audits/2026-12-counsel-review-13872.md'`
2. **No new area in this PR.** After a fetch, this prints nothing:
   `git diff --name-only origin/main...H -- . ':!knowledge-base' ':!apps/web-platform'`
3. **Both CI runs green.** "RLS authz fuzz" and "Egress chain measure" each ended in `success`, every job included, on `H` or on an earlier head `E` that is the baseline or a descendant of it and for which `git diff --name-only E H -- . ':!knowledge-base'` prints nothing.
4. **Flag off,** as in item 3 of "Pending before merge".

A later merge of `main` that passes 1 and 2 needs no new CLO re-check. If it changes any file outside `knowledge-base/`, it still needs both runs again. If 1 or 2 prints a file, a CLO re-check is needed first. The list in 1 is wide on purpose: any change to the web app could move where the body text goes, and a list of "safe" app files could miss one. The re-evaluation triggers in the frontmatter still apply.

### The two CI runs: both still required

| Run | On `c4eb8e4ef7` (read by the CLO agent with `gh run view`) | On the new head |
|---|---|---|
| RLS authz fuzz | 51985685726: success | Not run yet |
| Egress chain measure | 51985685854: cancelled; `session-rows` was cancelled, the other four jobs passed | Not run yet |

Neither result carries over, because the merge changed files outside `knowledge-base/`. The egress run matters most: #14744 changed the `session-rows` harness, which computes the approval hash with this PR's `canonicalizeVendAction`, and the CLO agent has seen no green `session-rows` job with this PR's code.

**Relied on the lead for, not checked:** on the merged tree, `tsc` exit 0 and 3860 passing tests in 82 files (`test/approval`, `test/credential-broker`); and the flag read of 2026-12-26.

| Reviewer | Date | Channel | Sign-off | Comment |
|---|---|---|---|---|
| CLO agent (Soleur-as-tenant-zero v1; not outside counsel) | 2026-12-26 | re-check after a merge of `main`, PR #14747 | Yes | DISCHARGED for the merge of PR #14747, subject to the four conditions above; both CI runs pending |

## Second re-check, 2026-12-26: one import line in `canonical.ts`

Ruled by the CLO agent, under condition 1 of "Accepted head, from this entry on".

**Result: no conclusion changes. DISCHARGED stands. The new baseline is `7539f608fad9e4a8d3186a74e8faf5e2f0c1f521`.** In conditions 1 and 3 above, read it in place of `32b4866442ae74aa1e04b59d80ed614e2fd9fcfc`; conditions 2 and 4 are unchanged.

- **The change.** Outside `knowledge-base/`, only `apps/web-platform/server/approval/canonical.ts` differs from the old baseline. The `node:crypto` import is split in two, and `isVendRestWrite` calls `createHash` under the alias `bodyDigest`. It is the same function on the same input, so the stored text, the `body_sha256` check, the readers and the removal paths are as attested.
- **CI on the previous head, `f1faf5b125208cf112fef0303383f8cc15e8856b`** (read by the CLO agent with `gh run view`): "RLS authz fuzz" 52002031435 and "Egress chain measure" 52002031465 both ended in success, every job included, `session-rows` too. That head has the code of the old baseline. The results do not carry over, because the new baseline changes a file outside `knowledge-base/`.
- **Both runs are pending on `7539f608fad9e4a8d3186a74e8faf5e2f0c1f521`,** and condition 3 needs both green.
- **Relied on the lead for, not checked:** the type check (exit 0), 3860 passing tests in 82 files, and mutation row G1-K3 killed again.
