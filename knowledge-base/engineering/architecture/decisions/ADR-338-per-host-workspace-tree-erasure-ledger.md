---
title: "ADR-338: Per-host workspace-tree erasure: request ledger, in-process reconciler, report-only orphan sweep"
status: active
date: 2026-12-02
issue: 13364
refs: [13387, 13388, 13365, 12919, 12986, 9066, 8211]
---

# ADR-338: Per-host workspace-tree erasure: request ledger, in-process reconciler, report-only orphan sweep

## Context

Account deletion (`apps/web-platform/server/account-delete.ts`) reaps a workspace's host-local trees
through `deleteWorkspace`, which touches only the web host that handles the request. Since ADR-068's
multi-host layer went live, a workspace can have host-local state on more than one web host: the
`/workspaces/<id>` tree, the working copy under `WORKTREE_ROOT/<id>` and its `*.orphaned-<ts>`
move-aside siblings, the CLI session transcripts under `$HOME/.claude/projects/<slug>`, and (from PR
#13387) the DSAR export temp dirs `WORKTREE_ROOT/.dsar-export-<id>-<uuid>`. A deletion handled by web-1
never reached web-2 (#13364, Finding B of `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`).
The interim cure was a redeploy of the other host.

Forces:

- **Art. 17 / Art. 12(3).** An erasure must complete on every host within one month. A durable record of
  the request is the clock; a best-effort fan-out has none.
- **Inngest reaches one host.** The self-hosted Inngest server calls one SDK URL
  (`https://app.soleur.ai`), so the load balancer delivers each step to one web host. A cron cannot fan
  out to every host.
- **The roster is hand-maintained.** The web-host roster lives in Doppler until #12919. A host missing
  from it when a deletion happens must still be re-driven later.
- **A wrong reap is data loss.** A reconciler that deletes a live user's tree is a reportable incident
  for that one user (single-user-incident threshold).
- **No volume-level shortcut.** The git-data erasure (`git_data_erasure_pending`, migration 182, #8211)
  covers the store, not the host-local copies.

## Considered Options

- **Option A: synchronous peer fan-out.** Account-delete calls every other web host over the private
  network (proxy TLS) and waits. Pros: immediate. Cons: a host that is down or draining loses the
  request; no durable Art. 12(3) clock; account-delete would read the roster, which is incomplete until
  #12919; a new authenticated inter-host endpoint.
- **Option B: an Inngest cron per host.** Pros: reuses the job substrate. Cons: Inngest calls one SDK
  URL, so it reaches one host; per-host crons would need per-host SDK URLs and a second serve
  registration. Rejected on that constraint.
- **Option C: a one-time wipe of web-2's volume.** Pros: removes what is there now. Cons: does nothing
  for the next deletion; irreversible and operator-reserved; ruled unnecessary.
- **Option D: reuse `git_data_erasure_owner_gone`.** Pros: an existing, reviewed owner-gone proof. Cons:
  its provenance arm keys on a `git_data_erasure_pending` row, which is deleted seconds after a
  successful git-data erasure, so a peer asking minutes later gets FALSE for every ex-solo workspace
  with a promoted co-member and would never reap. Rejected.
- **Option E (chosen): a request ledger with per-host confirmation rows, drained by an in-process
  reconciler on every web host, plus a report-only orphan sweep.**

## Decision

Option E (CTO rulings Q2, T1, A-P1 to A-P3, B-1 to B-3, B-7 and B-10 of 2026-12-02; CLO ruling L1 and its
re-confirmation).

1. **Ledger** (migration `195_workspace_tree_erasure_ledger`, the migration 182 posture):
   `workspace_tree_erasure_requests(workspace_id, requested_at)`, one row per deletion;
   `workspace_tree_erasure_done(workspace_id, host_key, done_at)`, one row per (request, host), written
   by that host only after it reaped; `workspace_tree_erasure_counts(month, bucket, count)`, a
   non-identifying counter. RLS on, no policy, every table privilege revoked; access only through
   service-role `SECURITY DEFINER` RPCs pinned to `search_path = public, pg_temp`. No foreign key, so the
   row outlives the cascade it records. No claim stamp, attempts column or `SKIP LOCKED`: one reconciler
   per host and an idempotent reap (B-3).
2. **Write path.** Account-delete records the request row before its own local reap, retries three times,
   and fails the deletion closed if the row cannot be written (B-10). It never reads the roster (A-P1).
3. **Reconciler.** An in-process `setInterval` loop on every web host whose identity resolves from the
   verified roster key (the canary skips it). Each tick lists the requests lacking this host's
   confirmation row, proves the owner gone (`workspace_tree_erasure_owner_gone`: FALSE while an
   `auth.users` or `public.users` row holds the id, then the request-row provenance, A-P2), reaps every
   root including the transcripts (T1) and the export temp dirs, and writes its confirmation row. A
   missing entry counts as success only after a root proof (A-P3). A runtime pause flag read every tick
   stops it without a redeploy (B-7).
4. **Finalize.** A request is deleted with its confirmation rows, and the counter bumped, only when the
   runtime roster is non-empty and every roster key has a confirmation row. **A host may leave the
   roster only after a destruction record for its disk is filed** (CLO), because finalize closes a
   request once every host still on the roster has confirmed.
5. **Report-only orphan sweep.** A separate slower loop lists UUID-named trees older than one hour whose
   owner is proven gone and writes counts and hash prefixes. It ships with no reap code and no reap flag
   (B-1); the reap arm is a separate reviewed PR under #13388, after an operator-authorized read of the
   report-only counts on both hosts.
6. **Observability.** Every failure mode emits under the existing Sentry op `workspace-tree-erasure`
   (rule `art17_workspace_tree_erasure_incomplete`) with a `kind` tag (B-2). The tick and sweep lines are
   plain stdout so Vector ships them to Better Stack. Only 8-hex hash prefixes of the workspace id leave
   the host (CLO L1).

### Review amendments (PR #13387 review, 2026-12-02)

These take precedence over the items above where the two differ. Migration 195 was already applied
to the shared dev project, so every schema change ships as migration
`196_workspace_tree_erasure_retained_and_paging`.

7. **Co-members (CLO ruling, overrides CTO D1 for this case).** If the deleting user's workspace still
   has another `workspace_members` row:
   - account-delete reaps nothing (tree, store copy, transcripts or logo);
   - it drains only the user's own sessions;
   - it writes the request with the terminal `retained_reason = 'workspace_has_members'`, which every
     read, finalize, the counter and escalation exclude.

   If the membership read fails, the deletion is refused before anything is deleted. Erasing a kept
   workspace once its last member leaves is #13418. A solo workspace follows D1: the reconciler no
   longer checks members, and it aborts and drains the workspace's sessions before reaping.
8. **Root proof (CTO D2, amends A-P3).** The root must be a real directory, the write probe must pass,
   and either:
   - the root holds a workspace dir; or
   - its own `/proc/self/mountinfo` entry is backed by `/dev/mapper/workspaces`, or by a `/dev/dm-N`
     whose dm name is `workspaces`.

   An idle or fresh host can therefore confirm. `root-unverified` is throttled hourly.
9. **Paging (CTO D3).** `list_workspace_tree_erasure_open` filters owner-gone with inline anti-joins
   and pages by a keyset cursor `(requested_at, workspace_id)`. The cursor is held in process memory and
   reset on a short page, so stuck rows cannot starve newer ones. `open_ages` puts owner-gone rows
   first. The old signatures are dropped before the new ones are created, and verify/196 asserts
   exactly one function per name.
10. **Roster drift (CTO D4, amended by R2-2 below).** Finalize finalizes nothing while a host outside
    the roster was seen in the last 24 h.
11. **Hash prefix (CTO D4).** `idHashPrefix` is the first 8 hex of the peppered `hashUserId`, never
    an unkeyed sha256. Without a pepper it reports `pepper-unset` once and returns `pepper_unset`.
12. **Failure visibility.** Whole-tick and per-row failures page through `kind=tick-failed`, hourly
    per reason. A retained deletion is one plain stdout line, not a Sentry event, because the rule
    filters on the op alone. It is not a pino INFO line either: Vector drops pino JSON below level 40,
    so an INFO line would never reach Better Stack.

### Review amendments, round 2 (PR #13387, 2026-12-03)

These take precedence over items 1 to 12 where they differ. All schema changes stay in migration 196.

13. **R2-1: a member who joins mid-deletion keeps the tree.** Item 7's intent is that a workspace
    with a live member is never reaped. A member that a peer host sees can only have joined after
    account-delete's first read.
    - Migration 196 adds `NOT EXISTS (workspace_members)` to the non-retained branch of `owner_gone`,
      to the `list_open` anti-joins and to `open_ages`' owner-gone flag. Item 3's request-row
      provenance shortcut is gone: owner-gone now means no user row and no member row.
    - Account-delete re-reads membership right before its own local reap and store removal. If
      members are now present, it re-records the request as retained and reaps nothing. If the
      re-read fails, it refuses the deletion (`membership-read-failed`, `phase=pre-reap`); nothing
      has been deleted at that point.
    - The re-read only moves solo to retained, never back.
14. **R2-2: roster-drift evidence outlives finalize** (amended by R3-1, item 18). Item 10 read done
    rows, which finalize deletes.
    - New table `workspace_tree_erasure_hosts(host_key, last_seen_at)`: RLS on, no policy, every
      privilege revoked. It records when each host last ran a tick (the heartbeat of item 18) or
      confirmed a reap (`mark_workspace_tree_erasure_done`). Finalize never deletes it, and it is
      seeded from the existing done rows.
    - Finalize refuses while a host outside the roster has `last_seen_at` in the last 24 h, that is,
      while that host is running ticks. This holds even when that host's own requests were already
      finalized.
    - The 196 down migration drops the table.
15. **R2-3: canary detection** (superseded by R3-6, item 22). The reconciler decides "deploy
    canary, stay quiet" through the host-identity module, never through an empty
    `SOLEUR_HOST_PRIVATE_IP`. A production host with an empty IP and no canary marker pages
    `identity-unverified`.
16. **R2-4: pause read on a Flagsmith blip.** The reconciler holds the last value Flagsmith answered.
    If no value is known and Flagsmith does not answer, the tick is paused and the line says
    `paused=1 reasons=flag_unavailable`. A paused tick prints `root=skipped`, because the root proof
    did not run. The held value has no time limit, so during a Flagsmith outage a flip does not reach
    a running host; the stop then is a redeploy, whose fresh process starts paused (runbook,
    Emergency stop). A paused tick still reads the ages (R3-2, item 19).
17. **R2-5: `RECONCILER_OK` cannot hide a fault.**
    - `roster_invalid`, `roster_mismatch` and `identity_unverified` appear in the tick line's
      `reasons=`.
    - An unverified host still writes a tick line every tick, under the key it claims.
    - The status probe prints every other non-OK verdict as an `also:` line under the top verdict.

Smaller round-2 changes:

- The list cursor is dropped on a list error.
- `open_ages` reads owner-gone and owner-present rows in two separate bounded windows.
- The keyset filter uses the index-usable `COALESCE` row comparison.
- The `(requested_at, workspace_id)` index is partial: `WHERE retained_reason IS NULL`.

### Review amendments, round 3 (PR #13387, 2026-12-03)

These take precedence over items 1 to 17 where they differ. Schema changes stay in migration 196.

18. **R3-1: a heartbeat, not a reap, makes a host visible.** Item 14 wrote `last_seen_at` only on a
    reap, so a host that reaped nothing in 24 h (a new host, a paused or root-unverified one, or a
    quiet day) was invisible to the finalize guard, and a stale roster could finalize a request that
    host was never asked about.
    - New service-role RPC `touch_workspace_tree_erasure_host(p_host_key)`. It runs a plain `UPDATE`
      only when the row is older than 1 h, then `INSERT ... ON CONFLICT DO NOTHING`, so each host
      writes at most once an hour.
    - The reconciler calls it first in every tick once the host identity is verified and the key
      matches `^web-[0-9]+$`: before the pause read, the roster checks and the root proof. Paused,
      root-unverified and invalid-roster ticks therefore heartbeat too.
    - A failure adds `heartbeat_failed` to the tick line and the tick goes on. There is no Sentry
      event for it.
    - The finalize guard window stays 24 h.
19. **R3-2: a paused tick still reads the ages.** Step 5 (the age read, the 20-day and 28-day
    escalations and `request-stale-owner`) is read-only, so it runs on paused ticks too. The
    escalation's `last_reason` tag is `paused` or `flag_unavailable,paused`, and the paused tick line
    prints the real `oldest_open_age_s`. A paused tick still lists, proves, reaps, marks and
    finalizes nothing.
20. **R3-3: escalations reach the status probe.** While an escalation or the stale-owner condition
    holds, the tick line's `reasons=` carries `escalation_20d` or `escalation_28d` (the higher only)
    and `stale_owner`, on every tick, even when the Sentry event is throttled. The probe then reads
    DEGRADED, or PAUSED on a paused tick, never OK.
21. **R3-5: a member who joins after the last membership read.**
    - (a) Migration 090's `accept_workspace_invitation` locks the invitation row and returns `revoked`
      for a revoked one. New service-role RPC `revoke_workspace_invitations_for_erasure(p_workspace_id)`
      sets `revoked_at` on every pending invitation of the workspace, expired ones included, and
      returns the count. In the solo case only, account-delete calls it after the session drains and
      right before the item 13 re-read. An accept that committed first shows in the re-read; a later
      accept is refused. A revoke failure refuses the deletion like a failed re-read
      (`membership-read-failed`, `phase=pre-reap`, `cause=invitation_revoke_*`). When members are
      present at the first read, nothing is revoked.
    - The residue: an invitation created and accepted after the re-read. In the solo case only an
      owner member can create one, and that is the person being deleted. (b) catches it.
    - (b) Finalize, after its roster validation and before the outside-host guard, marks
      `workspace_has_members` on every non-retained request whose owner user rows are gone while a
      `workspace_members` row exists. The request leaves listing, ages, finalize and the counter, and
      `request-stale-owner` stops for it. Hosts that already reaped keep their done rows as the
      record. A host with an empty or invalid roster does not call finalize.
    - (c) The 196 down migration takes a SHARE lock on `workspace_members` and also refuses while a
      non-retained request has another user's member row. It drops both new functions before the
      hosts table.
22. **R3-6: one "production web run" predicate.** host-identity exports `isProdHostRun(env)`
    (`NODE_ENV=production` and `SOLEUR_PROXY_BIND=0.0.0.0`), and `hostIdentityBootReport` composes it
    with its source check. The reconciler decides "production web run" from `isProdHostRun` alone, so a
    production host whose verified key is not `web-N` (for example `hetzner-3`) pages
    `identity-unverified` and writes a tick line every tick (under the `web-N` key it claims in
    `SOLEUR_HOST_KEY`, or `host=unverified`), instead of staying silent. The
    deploy canary and dev print one stdout line.

Smaller round-3 changes: with no database client the tick line says `root=skipped` (it said
`root=ok`), next to `reasons=service_unavailable`.

Operator procedures (status probe, emergency stop, Sentry kinds, rollback order) are in
`knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md`.

## Consequences

- Erasure on a peer host no longer depends on a redeploy. The ledger is the Art. 12(3) clock, and the
  oldest-open-request age reader drives the 20-day and 28-day escalations.
- A host added to the roster later still drains every open request, because account-delete never reads
  the roster.
- A host that does not reap (down, mis-keyed, paused or root-unverified) holds every request open; that
  is the intended fail-closed direction. A down host shows as `RECONCILER_STALE`, a mis-keyed one as
  `identity_unverified` (or STALE), a paused one as `RECONCILER_PAUSED` and a root-unverified one as
  `RECONCILER_ROOT_UNVERIFIED` in the status probe. Every running host, paused ones included, still
  reads the ages, so the 20-day and 28-day escalations fire and their reason words keep the probe off
  OK (R3-2, R3-3).
- Removing a host from the roster is now a legal step (a destruction record), not only an infra step.
- The orphan sweep cannot cure anything until #13388; trees left between 2026-11-08 and the merge stay
  until the reap is authorized.
- The DPD 10.3(b) qualification is reverted only in a later docs PR, after the CLO L2 evidence.
- Session continuity across hosts is unaffected: transcripts are never copied between hosts (CTO Q5,
  #13389).

## Cost Impacts

None. Three small Supabase tables and an in-process loop on hosts that already run; no new vendor.

## NFR Impacts

- **NFR-040 (Data Retention Policy):** improves; host-local tenant copies now have a deletion path on
  every host with a recorded clock, instead of "until the next redeploy".
- **NFR-001 (Logging) / NFR-003 (Service-Level Monitoring):** a per-host tick line and sweep line in Better
  Stack, and `kind`-tagged events under an existing Sentry rule; no new rule for erasure.
- **NFR-027 (Encryption At-Rest):** unchanged. The working copy, the transcripts and the export temp dirs
  stay on the unencrypted root disk until #13365 (recorded as one `plaintext-exception` row).

## Principle Alignment

- **AP-009 (Never delete user data):** deliberate, scoped exception. The reconciler deletes only data the
  subject asked to erase, only after the owner-gone proof, and the sweep deletes nothing.
- **AP-002 (No SSH state mutation):** aligned; no host is reached over SSH, and the reap runs in the
  application on each host.
- **AP-013 (Process-local state for runner sessions) / ADR-068:** aligned; the cross-host channel is the
  database, not process state.
- **AP-024 (A verification surface does not actuate):** aligned for the sweep, which senses and reports
  only.

## Diagram

The reconciler is modeled as a component inside the web application
(`platform.webapp.erasureReconciler` in `knowledge-base/engineering/architecture/diagrams/model.c4`), with
its edges to Supabase (record / mark done / finalize) and the account-delete description extended to
every web host.
