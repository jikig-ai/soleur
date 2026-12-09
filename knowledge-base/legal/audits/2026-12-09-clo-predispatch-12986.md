---
title: "CLO pre-dispatch re-evaluation — web-2 weight>0 serve (#12986, #13351)"
type: clo-predispatch
date: 2026-12-09
issue: 12986
pr: 13821
read_utc: 2026-12-09T11:14:47Z
external_counsel: declined-by-owner 2026-12-02
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1; conditioned on merge of PR #13821; single-use)"
signed_off_by: "soleur:legal:clo agent"
brand_survival_threshold: single-user incident
---

# CLO pre-dispatch re-evaluation — web-2 weight>0 serve (#12986, #13351)

> **Draft material for counsel review, not legal advice.** Conditioned on the merge of PR `#13821` on `2026-12-09` UTC within the 12-hour gate window (`<= 2026-12-09T23:14:47Z`). Void if unmerged, if the UTC date rolls past `2026-12-09`, if `now - read_utc > 12h`, or after any `cf-lb-overlay.yml` `mode=serve` run names this path (single-use path rule per `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`, "Legal condition for every web-2 weight>0 dispatch (#13173)").

## 1. Minimised production account classification read (condition (b))

- **Read timestamp (UTC):** `2026-12-09T11:14:47Z` (12-hour mechanical gate window closes at `2026-12-09T23:14:47Z`).
- **Source:** Production Supabase database (`soleur` / `prd`, `DATABASE_URL_POOLER`, read-only query; hash computed inside Postgres using `extensions.hmac(u.id::text, :'pepper', 'sha256')` keyed on `SENTRY_USERID_PEPPER`, returning only the 8-hex prefix and UTC `YYYY-MM` creation month; zero raw user IDs, emails, or names were printed by the read query, logged, or committed).
- **Query text:**

```sql
SELECT
  left(encode(extensions.hmac(u.id::text, :'pepper', 'sha256'), 'hex'), 8) AS hash_prefix,
  to_char(u.created_at AT TIME ZONE 'UTC', 'YYYY-MM') AS created_month
FROM auth.users u
WHERE u.deleted_at IS NULL
ORDER BY u.created_at ASC, 1 ASC;
```

- **Population summary:** **23** non-deleted accounts in `auth.users` (identical population to `2026-12-02`; zero new accounts created since `2026-11`; zero accounts with `cohort_key = 'alpha'`):
  - **3** `owner` accounts (`ed86d6d6`, `0b53517b`, `133b3805`)
  - **16** `owner's alias` accounts (`511fee92` plus the 15 owner-confirmed test accounts below)
  - **4** `team member` accounts (`aaedd895`, `27bb07d9`, `7bfce131`, `45323ff5`)
  - **0** external customer / alpha-tester accounts; **0** rows pending owner classification.

| hash prefix | created | class |
|---|---|---|
| `6b6b143b` | 2026-03 | owner's alias |
| `44c8d3b5` | 2026-03 | owner's alias |
| `ed86d6d6` | 2026-03 | owner |
| `0b53517b` | 2026-03 | owner |
| `bc16a825` | 2026-04 | owner's alias |
| `7f59f4f2` | 2026-04 | owner's alias |
| `75bb1f9f` | 2026-04 | owner's alias |
| `0f3d645b` | 2026-04 | owner's alias |
| `6d8711eb` | 2026-04 | owner's alias |
| `9d26ead2` | 2026-04 | owner's alias |
| `c356cdfa` | 2026-05 | owner's alias |
| `3df924ba` | 2026-05 | owner's alias |
| `3ecd8445` | 2026-05 | owner's alias |
| `648425c2` | 2026-06 | owner's alias |
| `133b3805` | 2026-06 | owner |
| `64f3cb2f` | 2026-08 | owner's alias |
| `aaedd895` | 2026-10 | team member |
| `055315ee` | 2026-10 | owner's alias |
| `b4058095` | 2026-11 | owner's alias |
| `27bb07d9` | 2026-11 | team member |
| `511fee92` | 2026-11 | owner's alias |
| `7bfce131` | 2026-11 | team member |
| `45323ff5` | 2026-11 | team member |

### Provenance of classifications

- **8 prior rows (`ed86d6d6`, `0b53517b`, `133b3805`, `511fee92`, `aaedd895`, `27bb07d9`, `7bfce131`, `45323ff5`):** Owner classifications recorded in `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` section 2 and the `#12983` CPO/CLO re-ruling (`issuecomment-7342716040`, `2026-12-02`). `133b3805` is the Soleur-owned synthetic live-verify principal (ADR-064).
- **15 test-account rows (`6b6b143b`, `44c8d3b5`, `bc16a825`, `7f59f4f2`, `75bb1f9f`, `0f3d645b`, `6d8711eb`, `9d26ead2`, `c356cdfa`, `3df924ba`, `3ecd8445`, `648425c2`, `64f3cb2f`, `055315ee`, `b4058095`):** Owner's own typed message in session on `2026-12-09` (not a menu choice, and not inferred from any email domain or proxy), after reviewing the 15 sign-in addresses in-session without saving or committing any address:

  > each of those are tests accounts and can be either deleted or are from the owner itself

  Recorded as `owner's alias` (the closed vocabulary value in `scripts/cf-lb-predispatch-audit-check.sh` representing owner-controlled accounts/aliases) with this provenance note. None of the 23 rows was inferred from an email domain or other heuristic.

### External counsel posture & D31 scope qualifier

- On `2026-12-02` (`#13351` `issuecomment-7359691100`), the owner typed in session (not a menu choice):

  > We can skip counsel to serve traffic from web-2

- Frontmatter carries `external_counsel: declined-by-owner 2026-12-02` for `#13351` traceability alongside a corresponding Active Compliance Items row in `knowledge-base/legal/compliance-posture.md`.
- **D31 scope qualifier (CLO LF-1):** Because the `2026-12-09T11:14:47Z` classification read shows **zero** external customer or alpha-tester accounts in production (only owner, owner-controlled test/alias accounts, and team members), external counsel is not required for this dispatch under ruling D31. The `2026-12-02` owner decline is recorded for this `#12986` dispatch only and does **not** prospectively waive D31 or `#13350` for any future dispatch once a first external customer or alpha-tester account exists.

## 2. Disposition of findings A and B, product blocker, and live preconditions (condition (c))

- **Finding A (`#13365`, ruling D27 — `WORKTREE_ROOT` / transcripts / export staging on LUKS):** **DISCHARGED via route (c)(1).** Issue `#13365` is `CLOSED` (`2026-12-08T01:21:08Z`, PR-3a `#13677`, PR-3b `#13701`, and docs PR-C `#13704` reverting the public at-rest sentences under dated notes and re-pinning `LEGAL_DOC_SHAS`, verified live on both `soleur-web-platform` and `soleur-web-2`). Standing D38 historical root-disk residue end-event (next server replace per host) remains tracked non-blockingly in `knowledge-base/legal/compliance-posture.md`.
- **Finding B (`#13364`, ruling D28 — cross-host workspace-tree erasure):** **DISCHARGED via route (c)(1).** Issue `#13364` is `CLOSED` (`2026-12-07T13:12:23Z`, PR `#13387` migrations 195–197 + docs PR-A `#13664`), with `RECONCILER_OK` verified on both hosts, D39 recorded (`soleur-web-2` container swap `2026-11-18T16:07:28Z`), and report-only orphan sweep showing `owner_gone=0, errors=0` on both hosts (`2026-12-04` and re-verified `2026-12-09T10:49Z`/`10:51Z`).
- **DSAR export completeness (`#13366`, `#13390`):** **CLOSED** (`2026-12-07`, PR `#13678`).
- **Product blocker (`#13389`, CPO C1(a) — cross-host session continuity):** **CLOSED** (`2026-12-09T09:17:06Z`, PR `#13755`), deployed via `Web Platform Release` run `48269700373` (`completed/success`).
- **Soak floor (`#12933`):** **CLOSED**; zero below-floor `*_SOAK_DAYS` overrides present in Doppler `prd`.
- **Live read-only serve preconditions verified on `2026-12-09` (no SSH):**
  - Per-instance LUKS soak grader (`scripts/followthroughs/web2-luks-live-6931.sh`, `W2L_REQUIRE_BOOT_JOIN=1`): `PASS` — 9 distinct days of GREEN probe rows since readiness (251 h ago), fresh `boot_id=92594029-0ac2-4ebd-aebc-7ece7f8d7e07`.
  - Better Stack `relay_probe`: `proxy_state=listening addr=0.0.0.0 port=8443` live on both `soleur-web-platform` and `soleur-web-2` (`11:12Z`/`11:13Z`).
  - Better Stack `relay_peer_probe`: `soleur-web-platform` → `peer=10.0.1.11 result=ok` (`10:40:03Z`) and `soleur-web-2` → `peer=10.0.1.10 result=ok` (`10:41:38Z`).
  - Better Stack `host_key`: `host_key resolved=web-1` (`10:38:38Z`) and `host_key resolved=web-2` (`10:40:06Z`).
  - Better Stack `workspace_tree_orphan_sweep` (`10:49Z`/`10:51Z`, build `ddc74c9c53`): `web-1` `workspaces scanned=10 owner_gone=0 errors=0`, `worktree scanned=0 owner_gone=0 errors=0`; `web-2` both roots `scanned=0 owner_gone=0 errors=0` (`mode=report_only`).

## 3. `#13418` re-evaluation trigger disposition (CLO LF-4)

- Issue `#13418` sets a re-evaluation trigger before `#13388`'s reap PR merges or before `team-workspace-invite` is enabled for any non-Jikigai organisation.
- PR `#13821` implements the opt-in reap arm in `apps/web-platform/server/workspace-tree-orphan-sweep.ts` gated strictly OFF by default (`WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"`), routing every deletion exclusively through `reapIfOwnerGone` → migration 197 `workspace_tree_erasure_owner_gone` (which checks both `workspace_tree_erasure_user_rows_gone` and `NOT EXISTS (workspace_members)` before and after session drain, verified by unit tests in `workspace-tree-erasure-reconciler.test.ts`).
- **Disposition:** `#13418` item 2 is satisfied and trigger limb 1 is discharged for PR `#13821` merge. `#13418` items 1 & 3 (automatic erasure once a retained shared workspace's last member leaves, plus published-text replacement and `mark_workspace_tree_erasure_done` retained check) remain OPEN on `#13418` (`Ref #13418`), and trigger limb 2 (`team-workspace-invite` for any non-Jikigai organisation) remains armed.

## 4. Standing re-evaluation triggers

- **Single-use & 12-hour window:** This file authorizes at most ONE `cf-lb-overlay.yml` `arm=ga-pool-update mode=serve` dispatch on `2026-12-09` UTC at or before `2026-12-09T23:14:47Z`. Any later dispatch or re-dispatch after a failed/refused run requires a fresh classification read and a new `-r<n>` or new-date audit file on `main`.
- **First external customer or alpha-tester account (D31 / `#13350`):** Before any future `mode=serve` dispatch once an external account exists in `auth.users`, external counsel review on `#13350` (Q1–Q4 of `2026-12-counsel-review-13173.md`) or a fresh owner decline scoped to that external population is required.
- **Post-flip orphan sweep (`#13388`):** Production remains `mode=report_only` on merge of PR `#13821`. Enabling `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` in Doppler `prd` and redeploying remains operator-authorized on `#13388`, followed by the Step 3 CLO destruction note once `owner_gone=0` is verified in `mode=reap`.
- **Operator authorization (`#12986`):** This audit discharges the legal pre-dispatch condition (`#13351`). The `cf-lb-overlay.yml mode=serve` dispatch itself and the AC13 owner chat turn remain explicit per-command operator authorizations on `#12986`.

## 5. CLO attestation

- **Verdict:** **SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1; conditioned on merge of PR `#13821` on `2026-12-09` UTC `<= 2026-12-09T23:14:47Z`; single-use).**
- **Attested by:** `soleur:legal:clo` agent (`2026-12-09`, rulings LF-1 through LF-5).
- **Attestations:** (1) Every non-deleted production account as of `2026-12-09T11:14:47Z` (23/23) carries an owner-provenanced classification with zero domain/proxy inference; (2) the query returned only 8-hex peppered hash prefixes and `YYYY-MM` creation months, with zero raw IDs, emails, or names written to this file or any repository artifact; (3) Findings A (`#13365`) and B (`#13364`) are discharged under route `(c)(1)` (`CLOSED` with fixes and public-text updates merged and verified live), and `#13389` is `CLOSED`; (4) `#13418` trigger limb 1 is discharged for PR `#13821` while `#13418` stays open for items 1 & 3; (5) `docs/legal/*` and `2026-12-counsel-review-13173.md` remain untouched.
