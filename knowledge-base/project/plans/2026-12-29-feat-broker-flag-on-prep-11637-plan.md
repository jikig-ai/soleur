---
title: "feat(broker): first preparation pull request for the credential broker in Jikigai's own workspace"
date: 2026-12-29
slug: feat-broker-flag-on-prep-11637
branch: feat-broker-flag-on-prep-11637
issue: 11637
refs: [11637, 13946, 13618]
closes: [13322]
pr: 14924
type: feature
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(broker): first preparation pull request for the credential broker in Jikigai's own workspace

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-29. **Seats:** CPO (sign-off), CTO (two rounds), CLO (marker texts), simplicity reviewer, data-integrity guardian, security sentinel. The brief asked
for a modest number, because the design was already ruled.

1. Migration 214 runs on a throwaway database before its first push, because dev freezes it on the same push that would test it.
2. The battery gets 11 rows instead of 16, all in one commit, and the arm boundary moves.
3. The legal texts for item 2 are in this pull request: three memo markers, three register texts, one assessment marker.
4. The 72-hour rule now says what a completed scan is, how the live digest is known, and when the clock starts for a new pin.
5. Several places that would have broken a commit are named: the literal `537` in the battery, the ids in the real-factory suite, the floor in `rls-authz-fuzz.yml`.

## Overview

Seven small changes that must be in place before the credential broker can run in Jikigai's own workspace. The broker stays off:
`FLAG_CREDENTIAL_BROKER` stays 0 in dev and prd, and no Flagsmith or Doppler value changes. Ref #11637, Ref #13946, Ref #13618
(never `Closes`). Closes #13322.

1. The store remembers that an approval was already used, also after a second card has expired or was denied.
2. A failed flag read while the mirror is 1 no longer takes GitHub away from a workspace that is not in the broker's list.
3. The inbox does less work per load and lets other requests run in between.
4. The test battery checks the six body rules of the REST write.
5. The runbook says when the broker goes off because the image was not scanned.
6. Two decision records say what changed and cite the right rulings.
7. The legal texts are put right: a register entry for the personal data in image build records, an old version label taken out of three public
   documents, one line of the claim ledger, and the marker in the data protection memo that item 2 needs. All wording comes from the CLO agent.

Items 1 to 4 are code. Item 1 changes a database function that nothing calls while the flag is off. Item 2 runs only while the
mirror is 1, and it is 0 everywhere. Live on merge are item 3, for every user, and the public texts of item 7.

## Research Insights

### Premise validation

| Premise | Checked how | Result |
|---|---|---|
| #11637, #13946, #13618 are open | `gh issue view`, 2026-12-29 | all OPEN |
| Migration number 214 is free | `git ls-tree` over every `origin/*` ref, and every worktree; 213 is present in the same listing, so the listing is not empty | free; the dev ledger is still to be read (task 1.1) |
| The create function reports only the newest settled card | `198_approval_request_vend_surfaces.sql`, `SELECT status INTO v_prev … LIMIT 1` | holds |
| `readB1Admission` answers `workspace-not-listed` for a malformed id | `server/credential-broker/b1-store.ts`, first line of the function | holds |
| `enrichApprovalInboxRows` builds a view it never uses | `server/approval/inbox-enrich.ts` reads only `read.action` | holds |
| ADR-309 cites rulings up to CLO L13, CTO T30, CPO P11 | addendum "2026-12-26 (Closes #13872 …)" against the archived rulings file | the file runs to L15, T35, P14 |
| #13322 is open and its deletion task exists | `gh issue view`, 2026-12-29 | #13322 OPEN; #14930 OPEN |
| The `credential-broker` switch exists in Flagsmith | #13160 (closed); the CLO's flag read of 2026-12-29 | it exists since 2026-12-08: default off, dev and prd segments empty |
| The CLO's five replacement texts match the documents | each old text counted in the three documents and their three mirrors | each occurs exactly once per file, and nothing else there names `b11-v1` |
| No open pull request edits the files of this one | `gh pr list --json files` | only ADR-325 (#14883, #14903), `dev-ledger-parity.test.sh` (#14706, #9051), `migration-rollback.md` (#9051), `ci.yml` (#7390), and the C4 folder (#14883 and others) overlap. For item 7: #14870 and #14811 edit the three public documents, their mirrors, `legal-doc-shas.ts` and the register (#14811 also `compliance-posture.md`); #14883 edits the memo |

Collision pre-check: #14883, #14903 and #14908 name the same issues. They are the sessions the brief names; none does these items.

### Findings that shape the work

- **Migration 199 is the pattern for item 1.** It also only replaced a function: an edit list, a test that applies the list to the old
  body and compares byte for byte, a down file with the old body, and a verify file. *(Changed by the review on 2026-12-29: one row that looks for the whole statement in the live body.)*
- **`verify/198` keeps checking the live function.** Definer, `search_path`, grants, the vend name and the second deny check are read
  from the catalog on every release, whichever migration wrote the body. `verify/214` therefore checks only what is new.
- **The approval section of `migration-rollback.md` has a pinned heading**, "Approval-request migrations (180, 189, 198, 199)". Frozen up
  files cite it, so it stays as it is and the new down cites the same text.
- **An up file is frozen once dev has applied it, comments included** (learnings
  `knowledge-base/project/learnings/2026-09-24-editing-an-already-applied-migration-during-review-breaks-the-dev-ledger.md` and
  `knowledge-base/project/learnings/2026-11-29-an-unmerged-migration-is-frozen-once-the-dev-lane-applied-it.md`). The SQL is reviewed
  before its first push. A later fix goes into the down, the verify file, the ADR or a new migration.
- **The last battery arm is nearly full.** The step limit is 20 minutes. Over ten recent merge-queue runs the arm `344-543` took 824 to
  1,110 s, `203-343` took 600 to 857 s and `1-202` took 703 to 856 s. Its first 20 rows take about 133 s (`gh api …/actions/jobs/<id>/logs`,
  two runs). So the boundary moves by 20 rows; see task 2.5.
- **A reader scan exists.** `test/approval/reattach-vend-row.test.ts` finds every reader of a stored approval by name. A new exported
  read function must be added to its pattern, or it is a reader nobody counts.
- **Supersession must reach the sentence itself**
  (`knowledge-base/project/learnings/2026-11-18-a-supersession-note-on-top-does-not-reach-the-line-a-reader-acts-on.md`). ADR-325 already
  uses dated in-text markers.
- **Every caller that can never pass a refusing gate must be listed**
  (`knowledge-base/project/learnings/2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it.md`). Here: every
  workspace that is not in the list. That is the defect item 2 repairs.

### Property list

1. After an approval for an action was used once in a conversation, every later create for the same action in that conversation says so, while the hash key
   is unchanged (a rotation of the key gives the same action a new hash; `previous_status` has that limit too).
2. Old and new app work with the old and the new function.
3. While the mirror is 1, an unreadable flag read refuses a session unless the store itself says the workspace is not listed.
4. Such a session is exactly today's session, with web access off or on.
5. The mirror-1 alert fires only when a session was refused (or at boot, unchanged).
6. An inbox load never renders a card, and never blocks the server for more than ten approval rows at a time.
7. Removing any one of the six body rules turns the battery red.
8. The runbook names one number for "not scanned", and the open item is ticked.
9. The decision records match the code and the rulings.
10. The register covers personal data in image build records and signatures.
11. No public document names a version of the internal notice.
12. The claim ledger says that the broker is built and off.
13. The memo, the register and the assessment are true for the behaviour item 2 ships, from the same merge on.

### Cut list

| Cut | Property | Already covered by |
|---|---|---|
| Grant, definer and `search_path` rows in `verify/214` | 1 | `verify/198`, read on every release |
| A new index for `used_before` | 1 | `approval_request_conv_hash_idx` on `(conversation_id, action_sha256)` |
| A copy of the not-listed rule in TypeScript | 3 | `b1Admit`, the one reader of the list |
| A fourth battery arm | 7 | moving one boundary keeps every arm under its limit |
| A cache of verified inbox rows | 6 | ruled out of this item: the small fix is enough (T22) |

## Research Reconciliation — Spec vs. Codebase

| Brief | Code | What the plan does |
|---|---|---|
| "migration 198 … new migration" | 198 used `CREATE FUNCTION`; the new file needs `CREATE OR REPLACE` | the header line is the first entry of the edit list |
| "Document the enrolment order" | the runbook that would hold it, `credential-broker-alerts.md`, is off limits | the order goes into ADR-325 and the code comment now, the runbook text into the third pull request |
| "tick the matching line" | the list in `iron-proxy-rebuild.md` has plain bullets, no boxes | the line is marked "Done (2026-12-29)" with the rule and where it stands |
| "`flag.ts` … stay unchanged" | two comments there say an unreadable read at mirror 1 always refuses | they become inaccurate; the comments are corrected in the third pull request |
| "The DPIA memo text follows in the third pull request" | the CLO wants it in the pull request that changes the behaviour (L4, row 2) | it is in phase 7; the brief's sentence is replaced |
| the CLO's text 1a holds `#NNN` | the deletion issue is #14930 | `#NNN` becomes `#14930` |
| the CLO asks to move the "#13322" pointers in `iron-proxy-rebuild.md` and the dependency review to #14829 "after #14883 merges" | #14883 is a draft | third pull request |
| the C4 view says the store is read only with flag and web access on | item 2 adds one more case | two labels in `views.c4` and one in `model.c4` change, and the generated model with them |

## Implementation Phases

One commit per phase. All battery rows and counts are in phase 2.

### Phase 1 — A used approval stays remembered (#13618, note 2)

- **1.1** Probe the number again: `origin/main`, every `origin/*` ref, every worktree, and dev's `_schema_migrations`. 213 must appear in the
  answer. If 214 is taken, use the next free number and rename everywhere in this plan's files.
- **1.2** Tests first (red): `test/supabase-migrations/214-approval-request-vend-used-before.test.ts` with `214-body-edits.ts`, in the shape of
  the 199 pair. It checks: 198's function plus the edits equals 214's, byte for byte; 198 is the only earlier migration that defines
  the function; the down holds 198's body with only the header changed to `CREATE OR REPLACE`; `lock_timeout` first, no top-level
  `BEGIN`/`COMMIT` in the up; an unlisted change of the body is red, as in 198's test; one function per file; REVOKE and GRANT restated; both files name the rollback section; the ordered
  `LIKE` of the verify file matches 214's body and not 198's, with the `THEN 0 ELSE 1` direction pinned.
- **1.3** `supabase/migrations/214_approval_request_vend_used_before.sql`. Precondition block (198's function must exist), then the function with
  four edits against 198: the header, one declaration (`v_used boolean;`), this block after `v_prev` is read, and one key in the answer:

  ```sql
  -- Whether ANY earlier request for this exact action was already used, however many cards were settled since. An EXISTS is
  -- never NULL. Served by approval_request_conv_hash_idx.
  v_used := EXISTS (
    SELECT 1 FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND tool_name = 'mcp__soleur_platform__credential_vend'
       AND status = 'consumed'
  );
  ```

  The key is `'used_before', v_used`. `previous_status` stays.
- **1.4** `214_….down.sql`: one transaction with 198's body. It raises first if `create_vend_approval_request` does not exist: 198's down drops that function, and
  a `CREATE OR REPLACE` run after it would bring the function back, so that the 180 down then refuses. The 214 test pins this check. Also `supabase/verify/214_….sql` (two rows: the function exists; the ordered `LIKE` over the
  four conditions and the `used_before` key).
- **1.5** App. `server/approval/service.ts`: `usedBefore?: boolean`; a `used_before` that is present and not a boolean (null included) is
  `bad_payload`; absent stays absent. `server/credential-broker/vend-create.ts`:
  `afterUsedApproval: out.usedBefore ?? out.previousStatus === "consumed"`. The agent's text does not change.
- **1.6** Tests. `test/approval/service.test.ts`: true, false, absent, and each wrong type, null included. `test/credential-broker/vend-create.test.ts`: two new
  cases (`used_before: true` with `expired`; `false` with `consumed`, which follows the new field); its existing table covers the absent field. The same file
  reads the argument names from migration 198's text: it must read 214 and match `CREATE OR REPLACE FUNCTION`. `test/credential-broker/conformance/world.ts`:
  every answer of its create carries `used_before`, computed from its rows. Its row 13 already carries the "already used once" text end to end.
- **1.7** `test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts`, on the real database: used, then a denied second card, then a third
  create gives `used_before: true` and `previous_status: "rejected"`; the same with an expired second card; never used gives false; used
  in another conversation or for another hash gives false; a live card (`created: false`) also carries the field. A denied card blocks a new one for 3,600 s
  (AP431), so the test sets its `decided_at` further back than that and gives the three rows different `created_at` values, as its existing `forge` calls do.
  Raise the floor `numPassedTests >= 38` in `.github/workflows/rls-authz-fuzz.yml` by the number of cases added.
- **1.8** `docs/migration-rollback.md`: 214 in the opening list, the order (214, 199, 198, 189, 180), a table row, the snapshot step ("before the
  first down (214)"), the re-apply list, and the sentence on transactions. The heading stays. `scripts/dev-ledger-parity.test.sh`: the new down in
  `PIN_LATER` and in the loop of files that must cite the section. The comments of the 180, 189 and 198 downs name the full order; add 214 there (down files
  are not frozen).
- **1.9** Before the first push that contains 214, review the SQL and run the 1.7 cases green on a throwaway database: `scripts/supabase-local.sh start`, the
  migrations, then the suite with `RLS_FUZZ_LOCAL=1`. If that stack does not run on the machine, push a branch without a pull request and start
  `rls-authz-fuzz.yml` on it with `gh workflow run`. In the pull request, `tenant-integration.yml` applies 214 to dev on the same push that runs those cases, so
  the proof would come after the freeze.

### Phase 2 — The battery: six body rules (T16 on #13946) and five rows for phase 1

All eleven rows and every count are in this one commit, so the totals move once. No product code changes. No row anchors on `classify.ts`.

- **2.1** The six body rules, each killed by an existing named unit test:

| Row | File | The mutant | Killed by |
|---|---|---|---|
| `G1-CV24` hash equality | `canonical.ts` (`isVendRestWrite`) | the comparison with `body_sha256` removed | "a valid body under another body's fingerprint throws", "one changed character throws" |
| `G1-CV25` cap | `canonical.ts` | counts characters instead of bytes | "the cap is 65,536 bytes, not characters; over it nothing is parsed" |
| `G1-CV26` required body | `canonical.ts` (`VEND_SCHEMA`) | `body` optional, and the refinement passes when it is missing | "a body field is required on rest and throws on git-push (#13872)" |
| `G1-VRB1` closed member set | `vend-rest-body.ts` | an unknown member is accepted, and left out before the `.map` | "an unknown member is refused", "a pull request member is refused" |
| `G1-VRB2` duplicate members | `vend-rest-body.ts` | the count comparison removed | "the same spelling is refused", "an escaped spelling is refused" |
| `G1-VRB3` storable text | `vend-rest-body.ts` | `isStorable` not asked | "a U+0000 escape is refused", "a lone surrogate escape is refused" |

- **2.2** A mutant must accept what the rule refuses. One that only throws a `TypeError` proves that the test runs, not that the rule holds. So `G1-CV26` and
  `G1-VRB1` have two edits each.
- **2.3** Five rows for phase 1: *(G214-2 now makes the verify file accept every body.)* `G214-1` `used_before` is always false; `G214-2` the ordered `LIKE` removed from the verify file; `G1-VC6` the app ignores the
  field; `G1-VC7` no fallback to `previous_status`; `G1-SV1` the type is not checked. The byte-for-byte test kills every other edit of the SQL, and 1.7
  covers its behaviour, so more SQL rows would prove nothing new.
- **2.4** `FLOOR` entries, with measured counts, for `test/supabase-migrations/214-approval-request-vend-used-before.test.ts` and
  `test/approval/vend-rest-body.test.ts`. A file without an entry stops the battery.
- **2.5** Move the counts and the arms:

| Place | Now | After |
|---|---|---|
| `DECLARED_TOTAL`, `MIN_MUTANTS` | 543 | 554 |
| `MIN_KILLED`, and the literal in `if [ "$MUST_KILL_ROWS" != 537 ]` with its message | 537 | 548 |
| `MIN_UNCONDITIONAL_CHECKS` (one per new test file and per new row) | 622 | 635 |
| `MIN_CHECKS` | 1167 | 1191 |
| arms | 1-202, 203-343, 344-543 | 1-202, 203-363, 364-554 |

The arms and totals are repeated in: `.github/workflows/ci.yml`; `.github/workflows/main-health-monitor.yml` (matrix and `EXPECTED_LEGS`);
`scripts/test-all-webplat-gate.test.sh`; `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` (also the out-of-range case `1-544`, which becomes
`1-555`, the tiling check with its tuples and text, and `MIN_UNCONDITIONAL_CHECKS=622`); `plugins/soleur/test/main-health-monitor-workflow.test.sh`; `plugins/soleur/test/scripts-shard-totality-mutations.sh` (also `DECLARED_TOTAL`, its
off-by-one row, `345-543`, which becomes `365-554`, and "row 344" in its texts; `DECLARED_TOTAL=375` there belongs to another case
and stays). The battery's own comments "543 rows today" and "1167 = 622 …" change too. Afterwards this prints nothing but history comments:
`git grep -nE '203-343|34[45]-543|1-54[34]|\(203, 343\)|\(344, 543\)|(DECLARED_TOTAL|MIN_MUTANTS)=54[34]|MIN_KILLED=537|!= 537|=(622|1167)\b' -- .github scripts plugins apps`.
The numbers above are computed; the battery's own output is the authority. If the third arm passes 1,100 s in CI, it is split (CTO).

### Phase 3 — A failed flag read while the mirror is 1 (P-1, P-2, Q8)

- **3.1** Tests first (red) in `test/credential-broker/b1-seam.test.ts`, for both unreadable subreasons:

| Mirror | Workspace id | Store answers | Result | Error event | Store reads |
|---|---|---|---|---|---|
| 0 (or the mirror read throws) | any | not asked | off | none (warning only for a failed read, as today) | 0 |
| 1 | malformed, or empty (unit only: in production the reader answers `no-workspace` for an empty id, which is off) | not asked | refused | yes | 0 |
| 1 | valid | `workspace-not-listed` | off | **none** | 1 |
| 1 | valid | each other refusal, read from `B1_REFUSAL_CONDITIONS` | refused | yes | 1 |
| 1 | valid | `admit: true` | refused, never admitted | yes | 1 |
| 1 | valid | throws | refused | yes | 1 |

  "Not listed" and `admit: true` run with web access on and off and give the same result. A store that does not answer within 3 s is an unreadable store: that
  limit is inside `readB1Admission`, which this suite replaces, and `b1-store.test.ts` tests it. The existing test "refused flag-unreadable, zero DB reads" changes to one
  read.

- **3.2** `server/credential-broker/b1-seam.ts`. A private helper asks the store and answers one question, so nothing in this branch can hold an
  admission:

  ```ts
  /** True only when the store itself says this workspace is not in the B-1 list. A malformed id is asked nowhere:
   *  `readB1Admission` answers `workspace-not-listed` for one, which here would clear the session. */
  async function storeSaysNotListed(s: BrokerSessionInput): Promise<boolean> {
    if (!isUuid(s.workspaceId)) return false;
    try {
      const decision = await b1Admit({
        workspaceId: s.workspaceId,
        requesterUserId: s.requesterUserId,
        repositories: sessionRepoScope(s.repoUrl)?.repositories ?? [],
      });
      return !decision.admit && decision.condition === "workspace-not-listed";
    } catch {
      return false;
    }
  }
  ```

  In `resolveBrokerPosture`: definitively off stays off; unreadable at mirror 0 reports as today and is off; unreadable at mirror 1 is off when
  `storeSaysNotListed`, otherwise it reports and refuses `flag-unreadable`. The store's `condition` is not logged there: the log line keeps `session` and
  `stage` only (CLO condition, r3), and a test pins it.
- **3.3** Correct the text that the change makes wrong: the file header, the comment "the posture makes no read itself", the comment of `resolveBrokerPosture` and of
  `reportBrokerFlagUnreadable`, the event's message ("repo-lifecycle sessions get no GitHub credential" becomes "repo-lifecycle sessions of a
  workspace that is or may be enrolled get no GitHub credential"; the boot check sends the same text, and it is true
  there too; it is pinned nowhere), and the call-site comment in
  `server/cc-dispatcher.ts`. The boot check `verifyBrokerMirrorBootPosture` is unchanged.
- **3.4** Through the real factory, in `test/cc-dispatcher-real-factory.test.ts`, with the real flag library, a cold cache, a configured Flagsmith
  client whose first read fails, and `FLAG_CREDENTIAL_BROKER=1`. The store's answer comes from a fake `rpc`, not from a mocked seam:
  - not listed, web access off: prompt, environment and allowed domains equal those of a flag-off session, the token is minted, and no `flag-unreadable`
    event is sent;
  - not listed, web access on: the same against a flag-off session with web access on;
  - `admit: true`: no credential of any kind. 3.1 covers the other refusing answers, and the dispatcher treats every refused session alike.

  The suite needs this first: UUIDs for the user and the workspace (it uses `user-1`, which the new check refuses), an `rpc` on the `createClient` mock, a mock
  of `flagsmith-nodejs` with its key set, and `__resetFeatureFlagsForTests`. The user id and its hash occur in the flag-off literals, so the comparison is with a
  flag-off control session on the same ids, whose own values are checked against the literals for everything but the id. Each test asserts that Flagsmith and
  the `rpc` were each called. This path gives `fell-back`; `read-failed` is covered in 3.1.
- **3.5** *(Replaced on 2026-12-29 by the CTO ruling on the review: the switch-on order now includes the mirror and a release; ADR-325 has it.)* Enrolment order, in the ADR (phase 6) and in the comment of the helper: **list the workspace first, then turn its flag on; turn the flag off
  first, then take it off the list.** Between the wrong order's two steps a failed read would give a session with the flag on today's unscoped token.
  The order protects new sessions only. A web process keeps a flag answer for up to 30 s, and a session that started as off keeps its token. So after flag-on: wait
  30 s, then end the sessions of that workspace that are already open. This is not new, but the order would otherwise read as complete protection.

### Phase 4 — Inbox cost (T22 on #13946)

- **4.1** Record the cost before the change: `INBOX_COST_REPORT=1` on the 100-row test in `test/approval/inbox-surfaces.test.tsx`, three runs.
- **4.2** *(In Sentry the op reads `approval-inbox-enrich-failed`; `inboxEnrichFailed` is its key in the code.)* Tests first (red): the card renderer is not called on an inbox load; other work gets a turn at least once every ten approval rows; order,
  titles and the static fallbacks are unchanged; a title that cannot be built keeps the static title for that row only, and the load reports it once with the
  existing op `inboxEnrichFailed`, however many rows fail; `readStoredApproval` still answers `unverifiable`, cause `shape`, when the card renderer throws.
- **4.3** `server/approval/view-model.ts`: split `readStoredApproval` into `verifyStoredApproval` (every check of today, no view) and the view on top of
  it. The view keeps its own `catch` that answers `shape`; without it the approval page would throw. `server/approval/inbox-enrich.ts` uses the first, puts
  `renderApprovalInboxTitle` in a `try` per row, and gives way (`setImmediate`) after every tenth approval row.
- **4.4** Add `verifyStoredApproval` to the reader pattern in `test/approval/reattach-vend-row.test.ts`, with a must-match case.
- **4.5** Record the cost after the change, three runs. The total stays above the 250 ms line, and so does the 6 to 12.5 MB database read; both stay on #13946.

### Phase 5 — When the broker goes off because nothing was scanned (Q5)

`knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`:

- **5.1** In "Flag on: turning the broker off", replace the sentence on a missing check-in: on the first missed day the agent starts the watcher by hand
  (`gh workflow run scheduled-egress-injector-watch.yml`); once **72 hours** have passed since the last **completed** scan of the **live** digest, the
  broker goes off, and it stays off until such a scan has completed. The 24-hour rule for a finding stands beside it. Three definitions go with it:
  - *Completed:* the run's final `EGRESS_INJECTOR_WATCH` line shows `cve_canary=ok` and a number, not `error`, in every other `cve_*` field and in
    `ghsa_open_count`, and the run has no `EGRESS_INJECTOR_WATCH_CVE status=` line. This says what must be there; a list of bad outcomes would miss some. A
    failed release, review or visibility check does not make the image unscanned. The 72 hours run from the start (`createdAt`) of the last completed run.
    `fix_state_unknown` alone counts only from the moment that finding has been read by hand and recorded on #13946; it starts the 24 hours only if the
    reading shows a fixable critical. A finding starts the 24 hours even in a run that is not completed. The earlier deadline wins.
  - *Live digest:* the watcher prints no digest. The digest in `apps/web-platform/infra/iron-proxy-image.provenance.md` at the run's `headSha` must equal the one at
    the deployed commit (`build_sha` from `https://app.soleur.ai/health`).
  - *New pin:* while the flag is on, no pin goes live, an undo included, without a completed scan of its own digest from the day of the merge, run on the
    branch (section 4, step 2 of the runbook already asks for that scan). Its 72 hours start at that scan, not at the deploy.
- **5.2** Four table rows point to that rule: `ignored_findings`, `system_alert`, the row of `canary_...`, `scan_error`, `jq_error` and `unclassified_rows`, and
  "any other error line … or no line at all". The last one says "count the day as unscanned" for every error line without counts, release and review errors
  included; limit it to the scan and the advisory check. The row of `fix_state_unknown` gets the reading rule of 5.1.
- **5.3** In "Before the flag is ever turned on", mark the line on unscanned days as done, with date and ruling.

### Phase 6 — Decision records

- **6.1** ADR-309, new addendum "2026-12-29 (Ref #13618, Ref #13946)": `used_before` and why `previous_status` was not enough; migration 214, its
  rollback section and the fallback; that a rotation of the hash key makes the store forget a used approval, which narrows the sentence that the key must be stable
  only for the life of a live row; the residual (the Owner's card still does not say that an earlier approval was used, #14893); that the battery
  rows left out on 2026-12-26 under (h) are now in the battery, without repeating its totals; and the corrected ruling ranges.
- **6.2** At the citation itself in the addendum "2026-12-26 (Closes #13872 …)", an in-text marker: "*(corrected 2026-12-29: the file runs to CLO L15, CTO
  T35, CPO P14)*". The original text stays.
- **6.3** ADR-325, new amendment "2026-12-29", placed after the last amendment: the rule of phase 3, the enrolment order, what stays accepted (if
  Flagsmith and the database fail together, workspaces that are not enrolled are refused too), and which sentences it supersedes. Three dated
  in-text markers, original words kept: the refusal at an unreadable flag, "error level while the mirror reads 1" (both of 2026-12-11), and "Zero DB reads occur
  when the broker flag or web access is off" (2026-12-15). Keep it short: #14883 and #14903 append to the same file.
- **6.4** `views.c4`, the two labels of the admission edge in `egressChainFlagOn`: also read when the flag is unreadable and the mirror is 1, where it can
  only refuse or leave today's path. The same correction in `model.c4`, in the `api -> supabase` label that says "zero reads when flag or web access is off".
  Then regenerate `model.likec4.json` with `plugins/soleur/scripts/render-c4-model.sh`.

### Phase 7 — Legal texts (L1, L2, L3, and L4 row 2)

Source: `knowledge-base/project/specs/feat-broker-flag-on-prep-11637/clo-rulings-2026-12-29.md`. The wording is pasted as it stands; the implementer writes
no legal text.

- **7.1** (L1) `knowledge-base/legal/article-30-register.md`: text 1a, with `#14930` for `#NNN`, after PA-43 and before "Register Maintenance"; text 1b at the
  end of the activity cell of the GitHub Inc row and of the Hetzner Online GmbH row of the Vendor Mapping. It goes below the
  horizontal rule that ends PA-43, and brings its own.
- **7.2** (L2) The five replacements, in `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and in the three files of the same name under
  `plugins/soleur/docs/pages/legal/`. Then the three SHA-256 values in `apps/web-platform/lib/legal/legal-doc-shas.ts`, computed from the files under
  `docs/legal/`, and the note in `knowledge-base/legal/compliance-posture.md` with its `last_updated` date. `TC_VERSION` and "Last Updated" stay; the pull
  request text says so, as `legal-doc-shas.ts` asks.
- **7.3** (L3) `knowledge-base/legal/public-security-claim-ledger.md`: row I7 is replaced by the CLO's row. The flag read in it is dated 2026-12-29. If the merge is
  on a later day, the read stays as dated.
- **7.4** (L4 row 2) The seven texts M1 to M7 of the rulings file, section "Markers for PR #14924", each at the place named there: three markers in the memo
  `2026-11-18-dpia-rescreen-egress-credential-injector.md` (section 15 items 10 and 14, section 16 item 3), three additions in PA-43 of the register, and one marker
  in the legitimate-interest assessment `2026-12-credential-broker-b1-b11-stores-lia.md`. The CLO found that the sentences "zero DB reads" and "zero external
  users" would otherwise be false. Pure additions; no frontmatter key, no new section. Notice section 1.1 stays true, so `b11-v3` stays the current version.
- **7.5** Checks: `bash apps/web-platform/scripts/check-tc-document-sha.sh`; `test/legal-doc-shas-guard.test.ts`, `test/legal-doc-consistency.test.ts`;
  `git grep -n 'b11-v1' -- docs/legal plugins/soleur/docs` is empty.
- **7.6** After a rebase over #14870 or #14811, compute the three hashes again; never take either side of a conflict in `legal-doc-shas.ts`. After a rebase over
  #14883, keep both sets of memo markers, #14883's own text unchanged.
- **7.7** Before the merge the CLO agent reads the final diff of the legal files (L4, row 1).

### Moved to the third pull request

They need a file this one may not touch, or must wait for #14883. At ship time, list them in one comment on #13946.

- `credential-broker-alerts.md`: the sections on `flag-unreadable` say every session is refused; add the new meaning and the enrolment
  order. The CLO wants that order in the runbook before the first flag-on.
- The "#13322" pointers in `iron-proxy-rebuild.md` and `2026-12-01-iron-proxy-dependency-review.md` move to #14829, once #14883 has merged (CLO, L1).
- Comments that become inaccurate: `flag.ts` (header), `lib/feature-flags/server.ts` (the `credential-broker` entry, which also
  still calls the creation of the Flagsmith switch an open step), `egress-chain.ts` (the
  `flag-unreadable` stage), `infra/sentry/issue-alerts.tf` (`egress_chain_flag_unreadable`; a comment there starts an infrastructure run).
- `egress-chain-measure.yml` does not list `approval/vend-rest-body.ts` in its path filter.

## Files to Create

- `apps/web-platform/supabase/migrations/214_approval_request_vend_used_before.sql`
- `apps/web-platform/supabase/migrations/214_approval_request_vend_used_before.down.sql`
- `apps/web-platform/supabase/verify/214_approval_request_vend_used_before.sql`
- `apps/web-platform/test/supabase-migrations/214-approval-request-vend-used-before.test.ts`
- `apps/web-platform/test/supabase-migrations/214-body-edits.ts`

## Files to Edit

- `apps/web-platform/server/approval/service.ts`
- `apps/web-platform/server/credential-broker/vend-create.ts`
- `apps/web-platform/server/credential-broker/b1-seam.ts`
- `apps/web-platform/server/cc-dispatcher.ts` (one comment)
- `apps/web-platform/server/approval/view-model.ts`
- `apps/web-platform/server/approval/inbox-enrich.ts`
- `apps/web-platform/docs/migration-rollback.md`
- `apps/web-platform/supabase/migrations/180_approval_request.down.sql` (one comment)
- `apps/web-platform/supabase/migrations/189_approval_request_credential_vend.down.sql` (one comment)
- `apps/web-platform/supabase/migrations/198_approval_request_vend_surfaces.down.sql` (one comment)
- `apps/web-platform/scripts/dev-ledger-parity.test.sh`
- `apps/web-platform/test/approval/service.test.ts`
- `apps/web-platform/test/approval/inbox-surfaces.test.tsx`
- `apps/web-platform/test/approval/reattach-vend-row.test.ts`
- `apps/web-platform/test/credential-broker/vend-create.test.ts`
- `apps/web-platform/test/credential-broker/b1-seam.test.ts`
- `apps/web-platform/test/credential-broker/conformance/world.ts`
- `apps/web-platform/test/cc-dispatcher-real-factory.test.ts`
- `apps/web-platform/test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts`
- `apps/web-platform/test/approval-guard1-mutation.test.sh`
- `.github/workflows/ci.yml`
- `.github/workflows/rls-authz-fuzz.yml`
- `.github/workflows/main-health-monitor.yml`
- `scripts/test-all-webplat-gate.test.sh`
- `plugins/soleur/test/ci-webplat-mutations-skip.test.sh`
- `plugins/soleur/test/main-health-monitor-workflow.test.sh`
- `plugins/soleur/test/scripts-shard-totality-mutations.sh`
- `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`
- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (generated)
- `docs/legal/privacy-policy.md`
- `docs/legal/gdpr-policy.md`
- `docs/legal/data-protection-disclosure.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`
- `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/public-security-claim-ledger.md`
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`

## Open Code-Review Overlap

None. 105 open `code-review` issues searched for every planned path on 2026-12-29.

## User-Brand Impact

**If this lands broken, the user experiences:** an inbox (`/dashboard/inbox`) that shows a wrong or missing approval title or does not load (item 3 is live on
merge); after the broker is on, a customer's agent that suddenly cannot reach GitHub, or an agent that posts the same comment on GitHub twice.

**If this leaks, the user's GitHub access is exposed via:** a session of an enrolled workspace that gets today's unscoped GitHub token because a failed flag
read was taken for "not enrolled". The agent could then write to every repository the installation covers without an approval. In the inbox, an Owner could
read a title that was not checked against the bound hash, if the split of phase 4.3 lost a check.

**Also named by the review (2026-12-29):** a session that was open before the flag went on keeps its unscoped token until it ends (closed by the release in the
switch-on order, ADR-325); once the mirror is 1, a failed flag read looks up a customer's workspace in the internal-test list, and as built that reads the ids of its
members (both fixed before the mirror is 1: a new migration and corrected public texts, third pull request).

**Brand-survival threshold:** single-user incident

| Live at merge | Dark until a mirror or the flag is on |
|---|---|
| the inbox (item 3); three public documents without the `b11-v1` label (item 7) | the approval answer (item 1); the failed flag read (item 2) |

Once the mirror is 1, a session start in a workspace that is not enrolled can take up to 3 s longer while Flagsmith fails.

Signed off by the CPO agent on 2026-12-29, with changes that are written into this plan (row "Plan sign-off" of `decision-challenges.md`). Item 2 meets P-1 and the test
part of P-2.
`soleur:engineering:review:user-impact-reviewer` runs at review.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (rulings on file)

### Engineering

**Status:** reviewed
**Assessment:** design ruled by the CTO agent on 2026-12-29 (Q4, Q5, Q8, grouping). Plan-time forks and their rulings are rows in
`knowledge-base/project/specs/feat-broker-flag-on-prep-11637/decision-challenges.md`.

### Legal

**Status:** reviewed
**Assessment:** the pull request creates no new personal data, purpose, recipient or retention. Item 2 reads the same list for one more reason, only while the
mirror is 1; the memo that describes this branch gets its markers here (phase 7.4). L1 records processing that already exists (PA-44) and sets 2027-03-31 for the
deletion of our own old copies (#14930, on the owner's go). L2 is a narrow exception to gate A-4: it takes a stale label out and adds no statement. L3 changes one
internal ledger row. No version bump and no user notice (L2). The CLO agent reads the final diff before the merge.

### Product/UX Gate

No interface file changes. The inbox shows the same titles as before. One failure gets better: today a title that cannot be built fails the whole inbox (HTTP 500);
afterwards only that row keeps its static title. Three public documents lose the label `b11-v1`, without a notice to users (CLO ruling L2).

## Architecture Decision (ADR/C4)

### ADR

Two existing records are extended, none is new: ADR-309 (what the create function answers) and ADR-325 (who is refused when the flag cannot be
read). Both are written in phase 6 of this pull request.

### C4 views

All three model files were read for this feature. Actors: the founder and the agent, both modelled. Systems: Flagsmith (`webapp -> flagsmith`), GitHub,
Supabase, all modelled. Stores: `approvalStore`, unchanged. Access: `api -> supabase` for the admission check exists in `model.c4`; its label in the
dynamic view `egressChainFlagOn` says "flag & web access ON" and "zero DB reads when flag or web access is off", which item 2 makes incomplete.
The label in `model.c4` says the same. So three labels change and no element or edge is added. `plugins/soleur/test/c4-count-parity.test.sh` passes today (13 of 13) and runs again after.

### Sequencing

The rule is true from the merge on and is reached only once a mirror is 1.

## Observability

```yaml
liveness_signal:
  what: "GET /api/inbox answers for signed-in users; the broker paths are dark"
  cadence: "per request"
  alert_target: "sentry_alert.egress_chain_flag_unreadable for item 2; none for the inbox read, whose warnings do not page"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "Sentry (server/observability.ts): egress-chain/flag-unreadable, approval-queue/approval-inbox-enrich-failed"
  fail_loud: "yes: a refused session at mirror 1 sends one error event per process, subreason and 5 minutes"
failure_modes:
  - mode: "flag unreadable at mirror 1, workspace enrolled, or the store cannot say"
    detection: "in the web container: error event egress-chain-flag-unreadable with tags mirror=1 and subreason; per session an info line with stage flag-unreadable"
    alert_route: "sentry_alert.egress_chain_flag_unreadable (email)"
  - mode: "flag unreadable at mirror 1, workspace not listed"
    detection: "no session is hurt, so no broker event; the flag library warns with op flagsmith.getIdentityFlags when the fetch failed (fell-back); a cleared read-failed leaves no trace"
    alert_route: "none by design (Q8)"
  - mode: "the create function answers a used_before of the wrong type"
    detection: "ApprovalServiceError bad_payload, refused as approval-unavailable by the vend audit line"
    alert_route: "the existing vend refusal audit event"
  - mode: "migration 214 is not the live function"
    detection: "verify/214 reads bad=1 and stops the release"
    alert_route: "web-platform-release.yml, job verify-migrations"
  - mode: "an inbox title cannot be built"
    detection: "feature:approval-queue op:approval-inbox-enrich-failed (extra cause=title and the number of rows); the row keeps its static title"
    alert_route: "none: a warning in Sentry, which emails nobody; read after the deploy (AC19)"
logs:
  where: "pino to Better Stack, as for every web container line"
  retention: "as configured for that source"
discoverability_test:
  command: "grep -o 'name *= \"egress-chain-flag-unreadable\"' apps/web-platform/infra/sentry/issue-alerts.tf"
  expected_output: "egress-chain-flag-unreadable"
```

No soak is needed: nothing in this pull request closes an issue after a waiting time.

## Encryption Posture

No new store and no new connection. The migration replaces a function over the existing table `approval_request`.

```yaml
at_rest:
  - store: supabase.prd
    mechanism: "provider-managed:supabase-postgres-aes256"
    evidence: "scripts/encryption-posture-ledger.json, store supabase.prd (attestation https://supabase.com/docs/guides/security)"
    defends_against: "physical-media compromise of the managed Postgres storage"
    does_not_defend: "a leaked service-role key or any query over a legitimate connection"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable: tracked by #6911, as in the ledger"
in_transit:
  - connection: "web container to Supabase (existing)"
    tls: "HTTPS to the project's REST endpoint"
    cert_verification: on
    does_not_defend: "a caller that already holds the service-role key"
    disclosed_as: "unchanged by this pull request"
```

## GDPR gate

The migration touches a table with personal data. It adds no column, no row and no reader. `used_before` is a yes or no answer derived from rows that are
already there, returned to the server that already reads them. Erasure and the export are unchanged. No critical finding. The register gains PA-44, which has
nothing to do with the migration: it records image build data that already exists (phase 7.1).

## Guard Contract

### Guard 1 — The live create function is the reviewed one

**Property.** In the repository, `create_vend_approval_request` is 198's function plus exactly the reviewed edits; in every database, the live function holds the
fragments that `verify/214` and `verify/198` list.

**Assembly.** The function has one definition per migration, and the last one wins. The chokepoints are the edit list applied to 198's text (the
repository side) and `pg_proc.prosrc` read by `verify/214` and `verify/198` on every release (the live side). A later migration that defines the function
again must bring its own edit list.

**Threat model.** Accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `v_used` is a constant | RED (`G214-1`, by the byte-for-byte test) |
| 2 | any condition of the new `EXISTS`, the new key, or the second deny check is changed or dropped | RED (the same test; 1.7 for the behaviour) |
| 3 | the verify file's own pattern is removed, so it reports 0 for any body | RED (`G214-2`) |
| 4 | an earlier migration besides 198 defines the function | RED ("198 is the only earlier migration …") |

**Harness rows.** The pattern must match 214's body and must not match 198's. Must pass: 198's `verify` rows on the new body.

**Anchor.** 198's file is frozen by the ledger check, so the base text cannot move in the same diff.

### Guard 2 — An unreadable flag at mirror 1 refuses unless the store clears the workspace

**Property.** While the mirror is 1 and the flag cannot be read, a session is treated as not enrolled only when the store itself answered
`workspace-not-listed` for a well-formed id, and it is never admitted.

**Assembly.** One function decides the posture (`resolveBrokerPosture`), one helper asks the store, one function reads it (`b1Admit`). The dispatcher
mints the unscoped token only at posture `off`. The answers are taken from `B1_REFUSAL_CONDITIONS`, not from a list in the test.

**Threat model.** Accidental widening: a new condition, or a changed answer for a malformed id.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the id check removed | RED: a malformed id would be cleared |
| 2 | any refusal clears the session (`!decision.admit`) | RED for six conditions |
| 3 | an admitting answer clears the session, or admits it | RED |
| 4 | the `catch` answers true | RED |
| 5 | the web-access check moved in front of the branch | RED: the row "not listed, web access off" |
| 6 | the event is sent before the store is asked | RED: "not listed" must send none |
| 7 | the store is also asked at mirror 0 | RED: zero reads |
| 8 | a condition is added to `B1_REFUSAL_CONDITIONS` | the matrix grows by itself and expects a refusal |

**Harness rows.** The matrix fails when `B1_REFUSAL_CONDITIONS` yields fewer than 7 rows. The dispatcher test asserts that Flagsmith and the store were
each asked, so a cached or mocked read cannot pass it. Must pass: not listed with web access on.

### Guard 3 — The six body rules

**Property.** Removing any one of the six rules turns the battery red at a test that names the rule.

**Assembly.** Every body passes through `isVendRestWrite` and `parseVendRestBody`; the rows sit on those two functions and on the schema field.

**Threat model.** Accidental removal. The battery proves the tests see the rule, not that the rule list is complete.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | each rule removed, one row each (phase 2 table) | RED, by the named test |
| 2 | a row deleted from the table | RED: `DECLARED_TOTAL` |
| 3 | the last arm still ends at 543 | RED: the arms no longer cover the table |
| 4 | the named test renamed | RED: the control run does not find it |

**Harness rows.** The battery's own control and no-op rows run in every arm. Must pass: the unedited files.

**Anchor.** The totals are repeated in six other files, which their own suites compare.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] Used approval remembered … add used_before = EXISTS a consumed vend row for the same conversation and action hash, keep previous_status" | Phase 1 | mapped |
| 2 | "[brief] Either deploy order must work (old app + new function, new app + old function)" | 1.5, 1.6 | mapped |
| 3 | "[brief] Failed flag read at mirror 1 … Only `workspace-not-listed` returns the off posture (today's session)" | Phase 3 | mapped |
| 4 | "[brief] Send the mirror-1 flag-unreadable error event only when a session is refused" | 3.1, 3.2 | mapped |
| 5 | "[brief] Document the enrolment order: list the workspace before its flag goes on, turn the flag off before delisting" | 3.5, 6.3 | mapped |
| 6 | "[brief] Inbox cost (T22 on #13946): do not build the unused view in inbox-enrich.ts; yield every 10 rows" | Phase 4 | mapped |
| 7 | "[brief] Body rules of the REST write … hash equality, closed member set, duplicate members, storable text, cap, required body" | Phase 2 | mapped |
| 8 | "[brief] the broker goes off once 72 hours have passed since the last completed scan of the live digest; scan by hand on the first missed day; the 24-hour rule for findings stands; tick the matching line" | Phase 5 | mapped |
| 9 | "[brief] ADR-309's addendum of 2026-12-26 cites rulings up to CLO L13, CTO T30, CPO P11 … Record items 1 and 2 as dated addenda in the ADR that owns each" | Phase 6 | mapped |
| 10 | "[brief] L1: Article 30 register PA-44 plus the two Vendor Mapping additions (texts 1a, 1b)" | 7.1 | mapped |
| 11 | "[brief] L2: remove the `b11-v1` token in the three public documents and their three mirrors, re-pin the three hashes … add the compliance-posture note. No TC_VERSION bump" | 7.2 | mapped |
| 12 | "[brief] L3: claim ledger row I7" | 7.3 | mapped |
| 13 | "[brief] the marker on memo section 15 items 10 and 14 … and a check of notice section 1.1 in the SAME pull request as item 2, not in the third one" | 7.4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Migration 214, its down, verify file, body-edit list and test | "New migration at the next free number … Down file restores 198's body verbatim; verify SQL file; … body-edit list" | asked |
| `service.ts`, `vend-create.ts` and their tests | "usedBefore ?? previousStatus === \"consumed\"; a wrong type is bad_payload" | asked |
| `migration-rollback.md`, `conformance/world.ts`, the rls-fuzz test, battery rows | "apps/web-platform/docs/migration-rollback.md … world.ts, rls-fuzz integration test, approval-guard1-mutation.test.sh rows" | asked |
| The comments of the 180, 189 and 198 downs | — | inferred — justification: they name the full rollback order, which is wrong without 214 |
| `rls-authz-fuzz.yml` | — | inferred — justification: its floor on passed cases would let the new cases disappear unseen |
| `dev-ledger-parity.test.sh` | — | inferred — justification: it pins the set of down files that use `CREATE OR REPLACE` and fails on a new one |
| `ci.yml`, `main-health-monitor.yml`, `test-all-webplat-gate.test.sh`, three files under `plugins/soleur/test/` | — | inferred — justification: they repeat the battery's row ranges and fail when the table grows |
| `b1-seam.ts`, its test, the real-factory test | "In resolveBrokerPosture … on an unreadable read at mirror 1, call b1Admit"; "a non-enrolled workspace with web access off keeps today's GitHub access" | asked |
| `cc-dispatcher.ts` (comment) | — | inferred — justification: the comment at the call site states the old rule |
| `inbox-enrich.ts`, `view-model.ts`, their test | asks 6 | asked |
| `reattach-vend-row.test.ts` | — | inferred — justification: its reader scan goes by name and would miss the new function |
| `iron-proxy-rebuild.md`, ADR-309, ADR-325 | asks 8–9 | asked |
| The twelve legal files of phase 7 | asks 10–13 | asked |
| `views.c4`, `model.c4`, `model.likec4.json` | — | inferred — justification: plan rule 2.10 requires the model to match, and three labels become incomplete |

### Split Assessment

- Subsystems touched: 6 — `apps/web-platform`, `.github`, `scripts`, `plugins/soleur`, `knowledge-base`, `docs`
- Planned files: 50 | Estimated changed lines: 1,400 (about 550 are two copies of one SQL function)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the seam would be items 1 and 4 (approvals, battery) against items 2, 3, 5, 6 and 7. Not taken: the CTO ruled on 2026-12-29 that
  the remaining work is three pull requests and that items 1 to 6 are the first, and the coordinator added item 7, whose memo marker the CLO ties to
  item 2. Six files only repeat a number and seven change by a few words, and each item is its own commit, so
  each can be reviewed alone.

## Test Scenarios

- Given an approval was used and a second card expired, when the same request comes a third time, then the agent is told the approval was already used
  (unit, and integration on the real database).
- Given an old app and the new function, when a card is created, then the app ignores the extra field (unit: today's fixtures plus one extra key).
- Given a new app and the old function, when a card is created, then the old rule applies (unit).
- Given the mirror is 1 and the first flag read of the process fails, when a workspace that is not listed starts a session with web access off, then the
  session equals a flag-off control session (integration, real factory).
- Given the same and an enrolled workspace, or a store that cannot answer, then the session has no GitHub credential and one error event is sent
  (integration and unit).
- Given 100 approval rows at the body cap, when the inbox loads, then no card is rendered and other work gets a turn at least nine times (unit).
- Given one row whose title cannot be built, when the inbox loads, then that row keeps its static title and the others are unchanged (unit).

Commands: `cd apps/web-platform && ./node_modules/.bin/vitest run <files>`, `./node_modules/.bin/tsc --noEmit`,
`bash test/approval-guard1-mutation.test.sh --check-anchors`, `--only '^G214-|^G1-VC[67]-|^G1-SV1-|^G1-CV2[456]|^G1-VRB'`, and
`bash scripts/dev-ledger-parity.test.sh`. `node_modules` is missing in this worktree, so `npm ci` in `apps/web-platform` comes first. The full battery and the
suites run as CI's required `test` check on the pushed head.

## Risks and Mitigations

| Risk | Mitigation |
|---|---|
| The up file is frozen on its first dev run | SQL review and a green run on a throwaway database before the first push (1.9); later fixes go elsewhere |
| 214 is taken by another branch before merge | probe again right before the merge |
| Another pull request changes the battery's totals first | conflicts are in the same few lines; recompute from the table's own count |
| The last arm runs into its 20-minute limit | the boundary moves; expected at most about 1,085 s against 1,200 s |
| #14883 and #14903 append to ADR-325, #14883 edits the C4 folder | one short amendment and three labels; the model file is regenerated on conflict |
| The new label or comment text claims too much | "is or may be enrolled": the store's silence also refuses |
| #14870 (ready to merge) or #14811 lands first and moves the same three documents | hashes computed again after every rebase (7.6); the old texts are matched, not line numbers |
| #14883 edits the same memo | our change only adds markers, away from its lines (7.4) |
| Changing files under `plugins/soleur/` starts a plugin release at merge | known (T16); test files and three document mirrors |

**Same pattern elsewhere in the repository.** SQL: 214 against 199 (replace one function, edit list, down with the old body, ordered `LIKE`): same shape.
RPC rights: REVOKE from PUBLIC, anon, authenticated and service_role, then GRANT to service_role, as in 198 and 199. A refusal unless a closed answer clears
it: `decideVend` and `vendGate`; the difference is that here the clearing answer means "less protection needed", which is why only one literal is accepted.

**Offline time.** None. `CREATE OR REPLACE FUNCTION` takes no table lock, and the release applies the migration before the new app starts.

**How long a session start can take when Flagsmith fails** (only at mirror 1): the flag read as today, up to about 3.7 s, then the store read, at most 3 s.

## Sharp Edges

- `===` binds tighter than `??`, so the fallback needs no brackets. A linter may ask for them; keep the meaning.
- `used_before: null` is a wrong type, not an absent field.
- Do not touch `classify.ts`, `session-scope.ts`, `vend-agent-text.ts`, `egress-chain.ts`, `session-rows.ts`, `egress-chain-measure.yml`,
  `credential-broker-alerts.md` or the copy deck.
- `b1-seam.ts` may not contain an admitting literal, `process.env` or the word `supabase`, comments included; a test scans the text.
- A test title that extends another row's named test breaks that row's exact count. Search the battery for a title before adding it.
- A plan whose `## User-Brand Impact` section is empty or without a threshold fails `soleur:deepen-plan` Phase 4.6.

## Acceptance Criteria

### Before merge

- [x] **AC1** 214's function is 198's plus the edit list, byte for byte; its down restores 198's body; both cite the unchanged rollback heading.
- [x] **AC2** On the real database, a third create after a used approval answers `used_before: true` when the second card was denied and when it expired,
      and false for another conversation, another action and a never-used one.
- [x] **AC3** The app follows `used_before` when present and `previous_status` when absent; every wrong type is `bad_payload`.
- [x] **AC4** At mirror 1 with an unreadable flag, only `workspace-not-listed` for a well-formed id gives posture `off`. Every other answer refuses, and no
      answer admits. At mirror 0 the store is not read.
- [x] **AC5** Through the real factory with a failing first Flagsmith read, a workspace that is not listed gets the same session as with the flag off,
      with web access off and on.
- [x] **AC6** The mirror-1 `flag-unreadable` event is sent for a refused session and not for a cleared one. The boot check is unchanged.
- [x] **AC7** An inbox load renders no card and gives way after every ten approval rows. Titles, order and static fallbacks equal today's, and every check of
      `readStoredApproval` still runs before a title is shown. The median of three cost runs is not higher than before; both costs are in
      the pull request text. *(The review measured again: the total time shows no reliable difference, the longest block is 5 to 7 times
      shorter. The pull request text says that instead.)*
- [ ] **AC8** The battery has 554 rows, 548 of them killed, in three arms that cover the table; each of the 11 new rows is killed by the test it names. No old
      range or total is left outside `knowledge-base/`.
- [x] **AC9** The runbook states the 72-hour rule, the scan by hand on the first missed day and the unchanged 24-hour rule; the matching line is marked done.
- [x] **AC10** ADR-309 and ADR-325 carry the dated entries and the in-text markers; the three C4 labels and the generated model match; `c4-count-parity` passes.
- [x] **AC11** `git diff --name-only origin/main...HEAD` lists none of the files named in "Sharp Edges" as off limits, nor `flag.ts`, `b1-store.ts` or
      `lib/feature-flags/server.ts`. `soleur:flag-list --json` still shows `credential-broker` off in dev and prd with no override, as on 2026-12-29.
- [x] **AC12** The pull request text uses `Ref` for #11637, #13946 and #13618, and `Closes` only for #13322.
- [x] **AC13** The register holds PA-44 with `#14930` and no `#NNN`, and the two Vendor Mapping rows name activity 44.
- [x] **AC14** `b11-v1` occurs in no file under `docs/legal/` or `plugins/soleur/docs/`; the three hashes match the documents (`check-tc-document-sha.sh` passes on
      the final head); `TC_VERSION` and "Last Updated" are unchanged.
- [x] **AC15** Ledger row I7 reads `dark` with the dated flag read and `yes`. The texts M1 to M7 stand at their places, and no existing line of the memo is
      changed.
- [x] **AC16** The CLO agent has read the final diff of the legal files, M1 to M7 included, and its answer is in the pull request.

### After merge

- [ ] **AC17** The release's `migrate`, `verify-migrations`, `deploy` and `verify-peer-deploy` jobs pass, so every web host runs this version. Read them on the `workflow_run`
      run that deploys the merge commit (the push run skips them; find it with ship's `deploy-arm.sh find <full merge SHA>`, not by `head_sha`); if a newer release superseded its deploy, read the same four jobs there and check that its commit
      contains the merge. The run log shows bad=0 for the row of `verify/214` and for the `create_vend_approval_request` rows of `verify/198` (grants). The
      `deploy-docs.yml` run for the merge commit is green, so the public legal texts are live.
- [ ] **AC18** One comment on #13946 lists what moved to the third pull request, adds the two conditions that bind before the mirror first reads 1 (LIA section 10) and ticks the T16 and T22 parts that are done; one on #13618 says note 2 is
      fixed; text 1d, with `#14930`, is on #13322, which this merge closed. No other issue is closed.
      One on #11637 says that P-2's first two parts are met and the third (web access on at the flip) is open, and corrects its list: the
      `credential-broker` switch has existed since 2026-12-08, off.
- [ ] **AC19** Two Sentry counts, `feature:approval-queue op:approval-inbox-enrich-failed` and `feature:inbox op:list`, for the 24 hours before the deploy and
      for the first full 24 hours after it, go on #13946. Read them together: a title that throws moves from the second to the first with this change. A sum
      or a list count above the first window fails. Zero is weak evidence, because nobody may have opened an inbox with approval rows.
