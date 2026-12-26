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
to the shared dev project, so every schema change of this round ships as migration
`196_workspace_tree_erasure_retained_and_paging`. The shared dev project then applied 196 too, so
the schema changes of rounds 2 to 4 ship as migration 197 (item 23).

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
9. **Paging (CTO D3).** `list_workspace_tree_erasure_open` filters owner-gone itself and pages by a
   keyset cursor `(requested_at, workspace_id)`. 196 wrote the user-row check as inline anti-joins.
   Since 197 it is the helper `workspace_tree_erasure_user_rows_gone` (item 27) plus a
   `workspace_members` anti-join. Postgres does not inline that helper (it is SECURITY DEFINER, has a
   `SET search_path` clause and is STRICT), so it runs once per row in `list_open`, `open_ages` and
   finalize's retain mark: a per-row call, cheap at the ledger's size. The cursor is held in process memory and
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

These take precedence over items 1 to 12 where they differ. Their schema changes were first written
into migration 196 and moved to migration 197 in round 4 (item 23); the text below names 197.

13. **R2-1: a member who joins mid-deletion keeps the tree.** Item 7's intent is that a workspace
    with a live member is never reaped. A member that a peer host sees can only have joined after
    account-delete's first read.
    - Migration 197 adds `NOT EXISTS (workspace_members)` to the non-retained branch of `owner_gone`,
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
      privilege revoked. It records when each host last ran a tick (the heartbeat of item 18, its
      only writer since round 4: `mark_workspace_tree_erasure_done` keeps its 195 body, item 27).
      Finalize never deletes it, and it is seeded from the existing done rows.
    - Finalize refuses while a host outside the roster has `last_seen_at` in the last 24 h, that is,
      while that host is running ticks. This holds even when that host's own requests were already
      finalized.
    - The 197 down migration drops the table. A retired host's row is never deleted by the code; it
      ages out of the 24 h window, and the runbook's "Retiring a web host" step can delete it early on
      the operator's go.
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
- The `(requested_at, workspace_id)` index is partial: `WHERE retained_reason IS NULL` (migration
  197 drops 196's full index and re-creates it partial under the same name).

### Review amendments, round 3 (PR #13387, 2026-12-03)

These take precedence over items 1 to 17 where they differ. Their schema changes ship in migration 197
(item 23).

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
    - A failure adds `heartbeat_failed` to the tick line and the tick goes on. (Round 4, item 28: a
      missing function reads `heartbeat_absent`, and both words page `tick-failed` hourly with a
      cause.)
    - The finalize guard window stays 24 h.
19. **R3-2: a paused tick still reads the ages.** Step 5 (the age read, the 20-day and 28-day
    escalations and `request-stale-owner`) is read-only, so it runs on paused ticks too. The
    escalation's `last_reason` tag is the sorted, comma-joined union of the tick's reason words and
    `paused` (for example `paused`, `flag_unavailable,paused` or `paused,roster_invalid`), and the paused tick line
    prints the real `oldest_open_age_s`. A paused tick still lists, proves, reaps, marks and
    finalizes nothing.
20. **R3-3: escalations reach the status probe.** While an escalation or the stale-owner condition
    holds, the tick line's `reasons=` carries `escalation_20d` or `escalation_28d` (the higher only)
    and `stale_owner`, on every tick, even when the Sentry event is throttled. The probe then reads
    DEGRADED, or PAUSED on a paused tick, never OK.
21. **R3-5: a member who joins after the last membership read.**
    - (a) Migration 090's `accept_workspace_invitation` locks the invitation row and returns `revoked`
      for a revoked one. Round 3 added a separate revoke RPC, called in the solo case only, right
      before the item 13 re-read. Round 4 (item 24) replaced it with one call that revokes and reads
      in the same transaction, `revoke_invitations_and_read_members`; round 5 (item 29) keeps it on
      the solo path only. An accept that committed first shows in the read; a later accept of a
      revoked invitation is refused.
    - The residue: a member an owner adds directly (migrations 058/063), or an invitation created and
      accepted after the call. Only an owner can do either, and in the solo case that is the person
      being deleted. (b) catches it.
    - (b) Finalize, after its roster validation and before the outside-host guard, marks
      `workspace_has_members` on every non-retained request whose owner user rows are gone while a
      `workspace_members` row exists. The request leaves listing, ages, finalize and the counter, and
      `request-stale-owner` stops for it. Hosts that already reaped keep their done rows as the
      record. A host with an empty or invalid roster does not call finalize.
    - (c) The 197 down migration (moved from 196's down in round 4) takes a SHARE lock on
      `workspace_members` and refuses while a non-retained request has another user's member row. It
      restores the 196 function bodies, then drops the 197-only functions before the hosts table.
22. **R3-6: one "production web run" predicate.** host-identity exports `isProdHostRun(env)`
    (`NODE_ENV=production` and `SOLEUR_PROXY_BIND=0.0.0.0`), and `hostIdentityBootReport` composes it
    with its source check. The reconciler decides "production web run" from `isProdHostRun` alone, so a
    production host whose verified key is not `web-N` (for example `hetzner-3`) pages
    `identity-unverified` and writes a tick line every tick (under the `web-N` key it claims in
    `SOLEUR_HOST_KEY`, or `host=unverified`), instead of staying silent. The
    deploy canary and dev print one stdout line.

Smaller round-3 changes: with no database client the tick line says `root=skipped` (it said
`root=ok`), next to `reasons=service_unavailable`.

### Review amendments, round 4 (PR #13387, 2026-12-03)

These take precedence over items 1 to 22 where they differ.

23. **R4-1: migration 196 is immutable; rounds 2 to 4 ship as 197.** The shared dev project applied
    196 at commit 6497744e57 (blob a643a659), and an applied migration is never edited, merged or
    not (`dev-ledger-parity.sh`).
    - `196_workspace_tree_erasure_retained_and_paging.sql` is restored to its applied body: the
      retained column, the keyset `list_open`, `open_ages` owner-gone first, the finalize roster guard
      over done rows, and the full `(requested_at, workspace_id)` index.
    - `197_workspace_tree_erasure_hosts_and_late_members.sql` holds every later schema change: the
      hosts table and its heartbeat, the member-row checks of item 13, the retain mark of item 21 (b),
      the revoke-and-read RPC, the user-rows helper, the partial indexes, and the new finalize return
      type. Its verify file asserts one `pg_proc` per name for every function it defines, their
      grants and their `search_path`.
    - Rollback runs 197's down, then 196's, then 195's, and deletes three `_schema_migrations` rows,
      one per down that exited 0. Each down refuses while the next migration is applied, so 196's
      down refuses while 197 is applied. The co-member refusal of item 21 (c) is in 197's down. The
      195 down header sets its counter override inside the session, never through `PGOPTIONS`.
24. **R4-2: one call revokes and reads** (solo path only since round 5, item 29).
    `revoke_invitations_and_read_members(p_workspace_id) RETURNS TABLE (revoked integer,
    member_user_ids uuid[])`, SECURITY DEFINER, service role only. account-delete calls it at step
    3.0. A database error rolls the revoke back. A failure refuses the deletion
    (`membership-read-failed`, `phase=pre-reap`, `cause` one of `revoke_read_absent`,
    `revoke_read_malformed`, `revoke_read_rpc_error`, `revoke_read_threw`). The NULL-email accept
    bypass in 090 predates this PR and has its own issue (#13453).
    - The direct-add path is `invite_workspace_member` (migration 058, redefined in 063). It is
      granted to `authenticated`, so a browser can call it over PostgREST with no server caller; its
      SQL check that the caller holds `role = 'owner'` is what keeps that path narrow.
    - The sentinel `workspace-direct-member-add-sentinel.test.ts` (round 5) requires each RPC it names
      to exist as a `CREATE FUNCTION` in the migrations. It allows the name only in its wrapper
      (`server/workspace-membership.ts`, which has no caller yet) and forbids
      `.from("workspace_members").insert|upsert` in every source root. It also pins the owner check
      in the latest `invite_workspace_member`. The source scan covers new server-side callers only.
      Round 4's sentinel named a function no migration defines (`add_workspace_member_attestation`);
      round 5 dropped it.
25. **R4-3: the owner-gone proof runs again after the drain.** `reapIfOwnerGone` re-checks
    `owner_gone` after aborting and draining the workspace's sessions and before the lease check and
    the reap, so a member who joins during a peer's drain keeps that peer's copy.
26. **R4-4, R4-5: retained requests in finalize.** Finalize returns
    `(finalized, mismatch_host_keys, retained)`; the return type changes, so 197 drops the 196
    function first. The done-row arm of the mismatch report ignores done rows of retained requests:
    item 21 (b) is the one path that gives a retained request done rows, and they are kept. When
    `retained` is above 0 the reconciler adds `retained_late_member` to the tick line and emits
    `request-retained-late-member` (hourly, a count only).
27. **R4-6: one writer for the hosts table, one helper, two indexes.** The heartbeat is the only
    writer of `workspace_tree_erasure_hosts`; `mark_workspace_tree_erasure_done` keeps its 195 body.
    A STABLE STRICT SQL helper `workspace_tree_erasure_user_rows_gone(uuid)` replaces the four inline
    user-row checks. A partial index on `workspace_invitations (workspace_id)` over pending rows
    serves the revoke.
28. **R4-7: reconciler reporting.**
    - A paused tick with an invalid roster adds `roster_invalid` (without `roster-empty`).
    - The heartbeat failure carries a closed word: `heartbeat_absent` when the function is missing
      (197 not applied), `heartbeat_failed` otherwise. Both page `tick-failed` under the hourly
      throttle with `extra.cause`.
    - A production web run whose identity fell back, while `SOLEUR_HOST_KEY` claims a `web-N` key,
      still heartbeats under that key. A heartbeat can only make finalize refuse, so this fails safe.
      The deploy canary does not.
    - The `request-stale-owner` message names both causes: live user rows, or a member row awaiting
      finalize's retain mark.

### Review amendments, round 5 (PR #13387, 2026-12-03)

These take precedence over items 1 to 28 where they differ.

29. **R5-1: the revoke runs on the solo path only.** A workspace can have several owners (ADR-073,
    migration 117), and migration 075 lets any owner invite, role `owner` included. 197's revoke
    covers every pending invitation of the workspace, so on the kept-workspace path it would cancel
    co-owners' invitations; item 24's premise that they are all the deleted owner's was false.
    - account-delete calls `revoke_invitations_and_read_members` only when the first read (step 1.2)
      found no other member. The call revokes every pending invitation of the workspace, and that is
      correct because the workspace is being erased, not because every invitation is the deleting
      user's. "No other member" is measured at step 1.2, so a co-owner who joins during the drain
      loses the invitations they sent in that window, and a former co-owner's still-pending
      invitations are revoked too (no migration revokes a removed member's invitations).
    - The kept-workspace path makes no step-3.0 call. Its request is already retained at step 1.3
      and nothing on it is reaped, so `phase=pre-reap` and the 24 h `request-stale-owner` warning
      concern solo-path deletions only.
    - The invitations the deleting user sent to the kept workspace stay pending, anonymised
      (invitee email and invitee user nulled). The accept-invite route refuses such an invitation
      (round 6), and it is the only caller of `accept_workspace_invitation`, which migration 090
      grants to `service_role` only, so no one can accept one through the app. The function's own
      NULL-email gap remains, and its fix (defence in depth) is #13453.
    - The co-member erasure follow-up (#13418) must require `workspace_tree_erasure_user_rows_gone`
      before it erases a retained workspace, and must also cover a retained request whose workspace
      has no member left.
30. **Frozen text that overclaims.** Migrations 195, 196 and 197 are applied on the shared dev
    project, so their forward files are frozen, comments included (R5-0, R6-12); a correction ships
    as a new migration. Each migration test pins its forward file's git blob id through the
    `blobId` test helper (`test/helpers/git-blob-id.ts`): 195 at `16f99aaa`, 196 at `a643a659`,
    197 at `86d0e9b5`. The down and verify files are not frozen.
    - The 196 header is historical. It describes 196's own bodies of `list_open`, `open_ages`,
      `owner_gone` and finalize; 197 replaced every one of them (the inline user-row anti-joins
      became the item 27 helper, and the done-row roster guard became the hosts-table guard of item
      14). The 197 header and this ADR describe the live objects.
    - 197's header item 8 says account-delete calls the revoke on the kept-workspace path too. Item 29
      supersedes that.
    - The database COMMENT on `revoke_invitations_and_read_members` says it runs "so no invitation
      accepted later can add a member to a workspace being erased". It overclaims: an invitation
      created after the call, or an owner's direct add, can still add one, and finalize's retain mark
      (item 21 b) catches it. The call also runs on the solo path only (item 29).
    - account-delete's step-3.0 comment and the ledger JSDoc give item 29's reason (the workspace is
      being erased), not "every invitation is the deleting user's" (R6-10).
    - Two edits to the unfrozen 196 files that item 23 (R4-1) does not list (R7-16):
      `verify/196_workspace_tree_erasure_retained_and_paging.sql` dropped its row for the composite
      `(requested_at, workspace_id)` index, because every verify file runs against the live state
      after every migration and 197 re-creates that index partial; the check is now a row of
      `verify/197_workspace_tree_erasure_hosts_and_late_members.sql`. And
      `196_workspace_tree_erasure_retained_and_paging.down.sql` gained a refusal while 197 is
      applied (`workspace_tree_erasure_hosts` or `workspace_tree_erasure_user_rows_gone` exists),
      so the downs run 197, then 196.
31. **R5-4, R6-2: retiring a host does not erase its disk.** A web-N host (N >= 2) keeps
    `/workspaces` on `hcloud_volume.workspaces["web-N"]` (`apps/web-platform/infra/server.tf`),
    which carries `prevent_destroy`. Destroying the server leaves the volume and every tree on it.
    Item 4's rule (a host leaves the roster only after a destruction record for its disk is filed)
    therefore needs the volume, not the server, and it is the only gate for the roster drop:
    - the server and its volume are destroyed together in the retirement change (which lifts
      `prevent_destroy`);
    - the volume is confirmed gone: Terraform state holds no `hcloud_volume.workspaces["web-N"]` and
      the Hetzner project no `soleur-web-platform-data-web-N` volume;
    - the destruction record is filed in the shape of
      `knowledge-base/legal/audits/workspaces-plaintext-destruction-record.md`.

    A detached volume, or one removed from Terraform state, is not destroyed. That every open
    owner-gone request has the host's done row is no longer a gate (round 5 had made it one): the
    volume still holds every other user's copy, so that read only goes into the record, taken
    before the destroy. Retiring a web host is not supported until #13458 ships a reviewed dispatch
    target that plans on the PR head before the merge, derives the destroy and replace set from that
    plan, handles the tunnel connector, runs the confirm reads and files the record (R8-1); until then
    the key stays on the roster, requests stay open and escalate, and Condition A of `lb-weight-gate.sh`
    (every roster key must be a committed `var.web_hosts` key) keeps every pooling flip shut with
    `A_roster_key_not_web_host`. The runbook's "Retiring a web host" section states the invariant and
    holds the record's ledger read and the roster edit, the last step.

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
  The order (a read of what the volume still owes, the server and volume destroyed together, the
  volume confirmed gone, the record filed, then the roster change, then up to 24 h of
  `roster_mismatch`) is item 31; the destroy, the confirm reads and the record wait for the #13458
  dispatch target, and the runbook's "Retiring a web host" section holds the ledger read and the
  roster change.
- The orphan sweep cannot cure anything until #13388; trees left between 2026-11-08 and the merge stay
  until the reap is authorized. **[Amended 2026-12-09 (item 32, #13388, PR #13821): opt-in reap arm landed, default OFF (`report_only`) until operator authorizes `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` on production.]**
- The DPD 10.3(b) qualification is reverted only in a later docs PR, after the CLO L2 evidence.
- Session continuity across hosts is unaffected: transcripts are never copied between hosts (CTO Q5,
  #13389).

## Cost Impacts

None. Four small Supabase tables (the three ledger tables and the hosts table) and an in-process loop
on hosts that already run; no new vendor.

## NFR Impacts

- **NFR-040 (Data Retention Policy):** improves; host-local tenant copies now have a deletion path on
  every host with a recorded clock, instead of "until the next redeploy".
- **NFR-001 (Logging) / NFR-003 (Service-Level Monitoring):** a per-host tick line and sweep line in Better
  Stack, and `kind`-tagged events under an existing Sentry rule; no new rule for erasure.
- **NFR-027 (Encryption At-Rest):** unchanged. The working copy, the transcripts and the export temp dirs
  stay on the unencrypted root disk until #13365 (recorded as one `plaintext-exception` row).

## Principle Alignment

- **AP-009 (Never delete user data):** deliberate, scoped exception. The reconciler deletes only data the
  subject asked to erase, only after the owner-gone proof, and the sweep defaults to `report_only` and
  deletes only when `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` through the same `reapIfOwnerGone`
  chokepoint (item 32).
- **AP-002 (No SSH state mutation):** aligned; no host is reached over SSH, and the reap runs in the
  application on each host.
- **AP-013 (Process-local state for runner sessions) / ADR-068:** aligned; the cross-host channel is the
  database, not process state.
- **AP-024 (A verification surface does not actuate):** aligned in default `report_only` mode; in opt-in
  `mode=reap` (item 32, `#13388`), actuation is explicitly authorized by `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true`,
  gated by the shared emergency pause flag and root proof, and routed solely through `reapIfOwnerGone`.

### Amendment 2026-12-09 (#13388, #13418, PR #13821)

32. **Opt-in orphan-sweep reap arm (supersedes item 5's report-only-only boundary; CTO rulings TF-1 to TF-5, CLO LF-3/LF-4).**
    `apps/web-platform/server/workspace-tree-orphan-sweep.ts` now supports an opt-in reap mode gated strictly on
    `process.env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` (default `false` → `mode=report_only`, leaving all
    existing report-only behavior and stdout format untouched).
    - **Single chokepoint & `#13418` item 2:** `workspace-tree-erasure-reconciler.ts` exports `ReapDeps`,
      `defaultReapDeps()`, and `readErasurePauseFlag()`, narrowing `reapIfOwnerGone` to `ReapDeps` while keeping
      Guard 5 (`reapWorkspaceTenantArtifacts` importer census) completely unchanged. In `mode=reap`, the sweep
      enforces `WORKSPACE_TREE_ERASURE_HOST_KEY_RE` (`^web-[0-9]+$`), the shared Flagsmith kill switch
      `workspace-tree-erasure-reconciler-paused` (R2-4 held-pause fail-closed), `proveReapRoots()`,
      `ORPHAN_MIN_AGE_MS` (1 h), per-pass lowercased cross-root `handledIds` deduplication, and routes every
      deletion solely through `reapIfOwnerGone` (which checks migration 197 `workspace_tree_erasure_owner_gone`
      — requiring both no `auth.users`/`public.users` row and no `workspace_members` row per `#13418` item 2 —
      before and after session abort/drain, then `holdsWorktreeLeaseFor`).
    - **Observability:** `mode=reap` stdout lines use distinct keys `root=<workspaces|worktree>` and
      `root_proof=<ok|unverified|skipped>` alongside counts (`reaped`, `skipped_live`, `not_gone`, `reap_failed`,
      `errors`, `paused`) and 8-hex peppered `hash_prefixes` only. Failures emit hourly-throttled Sentry events
      under the existing op `workspace-tree-erasure` (`root-unverified`, `tick-failed` with closed `extra.cause`).
    - **Activation boundary:** Production stayed `mode=report_only` on PR `#13821` merge; on `2026-12-09`, following
      explicit operator authorization on `#13388`, `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` was set in Doppler `prd`
      and redeployed (`web-platform-release.yml` run `48384052986`), verified live in Better Stack across all 4
      `(web-1|web-2) x (workspaces|worktree)` pairs (`mode=reap`, `root_proof=ok`, `paused=0`, `owner_gone=0`,
      `reaped=0`, `reap_failed=0`, `errors=0`), Step 3 CLO destruction note appended to
      `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`, and the temporary `#13844` follow-through probe
      retired.

### Amendment 2026-12-26 (#14597, PR #14725)

33. **The erasure also removes the private copies of approved pushes.** *(Fires on the merge of PR #14725.)*
    `reapWorkspaceTenantArtifacts` ends the workspace's approved pushes that have not started, waits for a started one inside its
    deadline, and removes every `WORKTREE_ROOT/.soleur-push/run-<id>-<uuid>` of that workspace, without following a link. A push
    that does not end before the deadline makes the erasure fail under the label `approved-push`, so it is tried again. The host
    reap in `infra/ci-deploy.sh` removes `.soleur-push` together with `.dsar-export-*` in a generation it keeps. The decision and
    its bounds are in the ADR-309 addendum of 2026-12-26.

## Diagram

The reconciler is modeled as a component inside the web application
(`platform.webapp.erasureReconciler` in `knowledge-base/engineering/architecture/diagrams/model.c4`), with
its edges to Supabase (record / mark done / finalize) and the account-delete description extended to
every web host.
